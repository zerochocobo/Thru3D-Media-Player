"""Run production capture scripts in isolated desktop Firefox. No account import.

Firefox/geckodriver are explicit paths; output contains numeric/enum diagnostics only.
This is a desktop parser test, not Android playback or release acceptance.
"""
import argparse
import base64
import hashlib
import http.server
import json
import pathlib
import re
import secrets
import shutil
import socket
import subprocess
import threading
import tempfile
import time
import urllib.request
import urllib.parse

ROOT = pathlib.Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'android/web-browser/src/main/assets/web-browser'

def extension(target, endpoint, native_binding=False):
    target.mkdir(parents=True, exist_ok=True)
    hashes = {}
    for name in ['bilibili.js', 'bilibili-response.js', 'play-button.js', 'direct-return.js', 'network.js', 'media.js']:
        data = (SOURCE / name).read_bytes()
        hashes[name] = hashlib.sha256(data).hexdigest()
        if name == 'media.js':
            old = b'browser.runtime.connectNative("thru3d_video")'
            assert data.count(old) == 1
            data = data.replace(old, b'browser.runtime.connect({name: "thru3d_desktop_media"})')
        (target / name).write_bytes(data)
    bridge = (ROOT / 'tools/web-video-desktop/bridge.js').read_text(encoding='utf8')
    if native_binding:
        bridge = bridge.replace('...summarize(item), document_sequence: sequence', '...summarize(item), document_sequence: sequence, private_media:item')
    (target / 'bridge.js').write_text(bridge.replace('__REPORT_ENDPOINT__', endpoint), encoding='utf8')
    shutil.copyfile(ROOT / 'tools/web-video-desktop/shape.js', target / 'shape.js')
    manifest = {'manifest_version': 2, 'name': 'Thru3D desktop capture test', 'version': '1.0',
                'browser_specific_settings': {'gecko': {'id': 'capture-test@thru3d.local'}},
                'permissions': ['webRequest', 'webRequestBlocking', 'cookies', 'https://*/*', 'http://127.0.0.1/*'],
                'background': {'scripts': ['bridge.js', 'bilibili.js', 'bilibili-response.js', 'network.js', 'shape.js']},
                'content_scripts': [{'matches': ['https://www.bilibili.com/video/*', 'https://www.bilibili.com/bangumi/play/*', 'https://www.bilibili.com/list/*', 'https://www.bilibili.com/medialist/play/*', 'https://live.bilibili.com/*'],
                                     'js': ['bilibili.js', 'play-button.js', 'direct-return.js', 'media.js'], 'run_at': 'document_start'}]}
    (target / 'manifest.json').write_text(json.dumps(manifest), encoding='utf8')
    return hashes

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None

def decode_pair(media):
    """Bounded anonymous check. No browser headers, credentials or signed URLs in logs."""
    result = {'cid': media['bilibili']['cid'], 'passed': True}
    for kind in ('audio', 'video'):
        allowed = {url for track in media['bilibili'][kind] for url in track['urls']}
        row = next((r for r in reversed(media['network']) if r['url'] in allowed), None)
        if not row: raise RuntimeError('No observed ' + kind + ' track')
        url = urllib.parse.urlsplit(row['url'])
        if (url.scheme != 'https' or url.port not in (None, 443) or url.username is not None
                or not (url.hostname or '').endswith(('.bilivideo.com', '.bilivideo.cn'))):
            raise RuntimeError('Expected a public Bilibili CDN track')
        req = urllib.request.Request(row['url'], headers={
            'Referer':'https://www.bilibili.com/', 'Range':'bytes=0-2097151', 'User-Agent':'Mozilla/5.0'})
        try:
            with urllib.request.build_opener(NoRedirect).open(req, timeout=20) as stream:
                data = stream.read(2097152)
                status = stream.status
        except OSError as error:
            raise RuntimeError(kind + ' read failed: ' + type(error).__name__) from None
        audio = kind == 'audio'
        output = (['-map','0:a:0','-ac','1','-ar','24000','-f','s16le'] if audio
                  else ['-map','0:v:0','-vf','scale=64:36','-pix_fmt','gray','-f','rawvideo'])
        run = subprocess.run(['ffmpeg','-loglevel','error','-protocol_whitelist','pipe','-i','pipe:0','-t','2',*output,'pipe:1'],
                             input=data, capture_output=True, timeout=30, creationflags=subprocess.CREATE_NO_WINDOW)
        count = len(run.stdout) // (2 if audio else 64*36)
        result[kind] = {'status':status, 'bytes':len(data), 'exit':run.returncode, 'nonzero':any(run.stdout),
                        'samples_24k' if audio else 'frames':count}
        result['passed'] &= status in (200, 206) and run.returncode == 0 and any(run.stdout) and count >= (24000 if audio else 8)
    return result

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--firefox', type=pathlib.Path, required=True)
    parser.add_argument('--geckodriver', type=pathlib.Path, required=True)
    parser.add_argument('--profile', type=pathlib.Path, help='Existing persistent test profile under backups/web-beta-browser; disables screenshots and page text')
    parser.add_argument('--url', default='https://www.bilibili.com/video/BV1bK411W797/')
    parser.add_argument('--seconds', type=int, default=12)
    parser.add_argument('--inspect-pgc', action='store_true', help='Collect public DOM/endpoint shapes; this is not a playback pass')
    parser.add_argument('--single', action='store_true', help='Test first load and reload without selecting a second part')
    parser.add_argument('--background-next', action='store_true', help='Pause P1, switch to a blank tab, then select P2 in the hidden document')
    parser.add_argument('--navigate-next', action='store_true', help='With --background-next, load the same video with ?p=2 instead of clicking its P2 card')
    parser.add_argument('--decode-next', action='store_true', help='With --background-next, read and decode up to 2 MiB per P2 track with FFmpeg')
    parser.add_argument('--buttons', action='store_true', help='Click the large in-player Beta button at every checkpoint')
    parser.add_argument('--recommendations', type=int, choices=[0, 1, 2], default=0, help='Click visible sidebar recommendations without reloading')
    parser.add_argument('--playlist-next', action='store_true', help='Select a real next playlist card, then reopen its current URL')
    parser.add_argument('--favorites', action='store_true', help='Follow the signed-in favorites link and its Play all button')
    parser.add_argument('--favorites-folder', type=int, default=0, help='Choose an existing additional favorites folder by index; never creates or edits account data')
    parser.add_argument('--cold-restart', action='store_true', help='Exit Firefox and reopen the exact current page in a fresh process using the same profile')
    parser.add_argument('--native-binding', action='store_true', help='Check the captured pair with the current JVM production parser; raw data stays in memory')
    args = parser.parse_args()
    if args.navigate_next and not args.background_next: parser.error('--navigate-next requires --background-next')
    if args.decode_next and not args.background_next: parser.error('--decode-next requires --background-next')
    if args.background_next and (args.profile or args.single or args.buttons or args.playlist_next or args.favorites or args.recommendations or args.inspect_pgc):
        parser.error('--background-next requires an isolated multi-part run')
    parsed = urllib.parse.urlparse(args.url)
    if parsed.scheme != 'https' or parsed.netloc != 'www.bilibili.com' or not re.fullmatch(r'/(?:video/(BV[A-Za-z0-9]+|av[0-9]+)|bangumi/play/(?:ss|ep)[1-9][0-9]*|list/(?:watchlater|ml[1-9][0-9]*|[1-9][0-9]*)|medialist/play/[1-9][0-9]*)/?', parsed.path):
        parser.error('Use an HTTPS www.bilibili.com video or episode URL')
    if not 1 <= args.seconds <= 60: parser.error('--seconds must be 1..60')
    if args.cold_restart and not args.profile: parser.error('--cold-restart requires a persistent profile')
    if args.profile:
        args.profile = args.profile.resolve()
        if not args.profile.is_dir() or not args.profile.is_relative_to((ROOT / 'backups/web-beta-browser').resolve()):
            parser.error('--profile requires an existing persistent test profile under backups/web-beta-browser')
        if args.inspect_pgc or args.recommendations:
            parser.error('Private profile capture is scoped to the supplied video and its parts')
    run = ROOT / 'build/output/bilibili-desktop' / time.strftime('%Y%m%d-%H%M%S')
    run.mkdir(parents=True)
    reports = []; token = secrets.token_hex(24)
    latest_pair = (None, None)
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *unused): pass
        def do_POST(self):
            nonlocal latest_pair
            length = int(self.headers.get('Content-Length', '0'))
            if self.path != '/' + token or not 0 < length < 256 * 1024:
                self.send_error(400); return
            body = json.loads(self.rfile.read(length))
            media = body.pop('private_media', None)
            latest_pair = (body, media)
            reports.append(body)
            if len(reports) > 256: reports.pop(0)
            self.send_response(204); self.end_headers()
    server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    hashes = extension(run / 'extension', f'http://127.0.0.1:{server.server_port}/{token}', args.native_binding or args.decode_next)
    with socket.socket() as probe:
        probe.bind(('127.0.0.1', 0)); port = probe.getsockname()[1]
    profile_root = ROOT / 'tmp/bilibili-desktop'
    profile_root.mkdir(parents=True, exist_ok=True)
    profiles = tempfile.mkdtemp(prefix='profiles-',dir=profile_root)
    driver_args = [str(args.geckodriver.resolve()), '--allow-system-access', '--profile-root', profiles, '--host', '127.0.0.1', '--port', str(port), '--log', 'fatal']
    if args.profile or args.background_next:
        with socket.socket() as probe:
            probe.bind(('127.0.0.1', 0)); marionette_port = probe.getsockname()[1]
        driver_args += ['--marionette-port', str(marionette_port)]
    driver = subprocess.Popen(driver_args,
                              stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                              creationflags=subprocess.CREATE_NO_WINDOW if hasattr(subprocess, 'CREATE_NO_WINDOW') else 0)
    session = None
    def call(method, path, data=None):
        req = urllib.request.Request(f'http://127.0.0.1:{port}' + path,
                                     data=json.dumps(data).encode() if data is not None else None,
                                     headers={'Content-Type': 'application/json'}, method=method)
        with urllib.request.urlopen(req, timeout=240 if path == '/session' and args.background_next else 120) as response: return json.load(response)['value']
    def command(path, data=None): return call('POST', '/session/' + session + path, data)
    def script(source): return command('/execute/sync', {'script': source, 'args': []})
    evidence = {'source_sha256': hashes, 'scope': 'anonymous desktop Firefox; no Android acceptance', 'stages': [], 'button_stages': []}
    if args.profile:
        evidence['scope'] = 'private desktop Firefox profile in place; no saved screenshots or page text; no Android acceptance'
    def checkpoint(name, part, expected_path=None, previous_cid=None):
        started = time.monotonic()
        while time.monotonic() - started < max(45 if args.background_next else 20, args.seconds):
            latest, captured = latest_pair if reports else (None, None)
            if (latest and (expected_path is None or latest.get('page_path') == expected_path)
                    and latest.get('part') == part and latest.get('ready') and latest.get('cid') != previous_cid
                    and latest.get('captured_video', 0) > 0 and latest.get('captured_audio', 0) > 0):
                break
            time.sleep(.25)
        evidence['stages'].append({'name': name, 'wait_seconds': round(time.monotonic() - started, 2),
                                   'latest': latest})
        if args.native_binding:
            if not captured or not latest.get('ready') or latest.get('part') != part:
                raise RuntimeError('Missing ready capture for requested part')
            runtime = json.loads((ROOT / 'build/output/web-video-desktop-host/runtime.json').read_text(encoding='utf-8-sig'))
            for source, digest in runtime['source_sha256'].items():
                if hashlib.sha256((ROOT / source).read_bytes()).hexdigest() != digest:
                    raise RuntimeError('Native probe sources changed; prepare the current runtime first')
            completed = subprocess.run([runtime['java'], '-cp', runtime['classpath'], runtime['cn_main'], '--bilibili-binding'],
                input=json.dumps(captured), text=True, capture_output=True, timeout=90,
                creationflags=subprocess.CREATE_NO_WINDOW)
            native = json.loads(completed.stdout.strip())
            evidence['stages'][-1]['native_binding'] = native
            if not native.get('passed'): raise RuntimeError('Production native binding rejected the ready capture')
        if (args.decode_next and name == 'hidden_p2' and captured and latest.get('ready') and latest.get('part') == 2
                and latest.get('cid') != previous_cid and latest.get('page_path') == expected_path):
            evidence['desktop_decode'] = decode_pair(captured)
        if previous_cid and (not latest or latest.get('cid') == previous_cid):
            raise RuntimeError('Playlist did not bind a different current video')
        if args.buttons:
            current = reports[-1] if reports else {}
            target = script("""const h=document.querySelector('[data-thru3d-bilibili=beta]');if(!h||h.hidden)return null;
                const r=h.getBoundingClientRect(),x=Math.round(r.x+r.width/2),y=Math.round(r.y+r.height/2),hit=document.elementFromPoint(x,y);
                return {x,y,width:r.width,height:r.height,hit_host:hit===h,hit_tag:hit?.tagName,
                  hit_class:typeof hit?.className==='string'?hit.className.slice(0,120):'',fullscreen:!!document.fullscreenElement};""")
            if not target: raise RuntimeError('Bound Bilibili player button missing')
            if not args.profile:
                (run / ('button-'+name+'.png')).write_bytes(base64.b64decode(call('GET','/session/'+session+'/screenshot')))
            command('/actions', {'actions':[{'type':'pointer','id':'beta','parameters':{'pointerType':'mouse'},'actions':[
                {'type':'pointerMove','duration':100,'x':target['x'],'y':target['y']},{'type':'pointerDown','button':0},{'type':'pointerUp','button':0}]}]})
            deadline = time.monotonic() + 8
            clicked = None
            while time.monotonic() < deadline:
                clicked = next((r for r in reversed(reports) if r.get('document_sequence') == current.get('document_sequence') and
                    r.get('cid') == current.get('cid') and r.get('part') == part and r.get('beta_click',0) > current.get('beta_click',0)),None)
                if clicked: break
                time.sleep(.2)
            evidence['button_stages'].append({'name':name,'target':target,'cid':clicked.get('cid') if clicked else None,
                'passed':bool(clicked) and target['height'] >= 68 and target['width'] >= 180})
            if not evidence['button_stages'][-1]['passed']:raise RuntimeError('In-player Beta click was not bound to the current part')
    def start_browser():
        nonlocal session
        value = call('POST', '/session', {'capabilities': {'alwaysMatch': {'browserName': 'firefox',
            **({'pageLoadStrategy':'eager'} if args.background_next else {}),
            'moz:firefoxOptions': {'binary': str(args.firefox.resolve()), 'args': ['-headless'] + (['--profile', str(args.profile)] if args.profile else []),
                'prefs': {'media.autoplay.default': 0, 'media.autoplay.blocking_policy': 0}}}}})
        session = value['sessionId']; evidence['browser_version'] = value['capabilities']['browserVersion']
        evidence['browser_build_id'] = value['capabilities'].get('moz:buildID')
        if args.profile:
            evidence['profile_in_place'] = pathlib.Path(value['capabilities']['moz:profile']).resolve() == args.profile
            expected = json.loads((ROOT / 'third_party/geckoview/runtime.json').read_text(encoding='utf8'))['version']
            assert evidence['profile_in_place'] and evidence['browser_build_id'] == expected.split('.')[-1]
        command('/moz/addon/install', {'path': str((run / 'extension').resolve()), 'temporary': True})
        command('/window/rect', {'width': 1500, 'height': 1100})
    try:
        for _ in range(100):
            try: call('GET', '/status'); break
            except Exception: time.sleep(.1)
        start_browser()
        command('/url', {'url': args.url})
        time.sleep(args.seconds)
        if args.favorites:
            favorite = script("return [...document.querySelectorAll('a[href]')].find(a=>a.href.includes('/favlist'))?.href || null;")
            if not favorite:
                # The header can defer its personal menu until hover. Only use the
                # already signed-in account identity in memory; never log cookies/UID.
                cookies = call('GET', '/session/' + session + '/cookie')
                owner = next((c['value'] for c in cookies if c['name']=='DedeUserID' and re.fullmatch(r'[1-9][0-9]*',c['value'])), None)
                evidence['signed_in_identity_present'] = bool(owner)
                if owner: favorite = 'https://space.bilibili.com/' + owner + '/favlist'
            if not favorite: raise RuntimeError('Signed-in favorites entry unavailable')
            command('/url', {'url': favorite}); time.sleep(args.seconds)
            if args.favorites_folder:
                # Default is a sibling of the sortable custom-folder list, not
                # its first item. Count both within the actual created section.
                folder_selector = "document.querySelector('.fav-collapse:has(.fav-sortable-list)')?.querySelectorAll('.fav-sidebar-item')"
                evidence['favorites_folder_count'] = script("return (" + folder_selector + ")?.length || 0;")
                if not 0 <= args.favorites_folder < evidence['favorites_folder_count']: raise RuntimeError('Requested existing favorites folder unavailable')
                target = script("const e=(" + folder_selector + ")["+str(args.favorites_folder)+"];e.scrollIntoView({block:'center'});const r=e.getBoundingClientRect();return {x:Math.round(r.x+r.width/2),y:Math.round(r.y+r.height/2)};")
                command('/actions', {'actions':[{'type':'pointer','id':'folder','parameters':{'pointerType':'mouse'},'actions':[
                    {'type':'pointerMove','duration':100,**target},{'type':'pointerDown','button':0},{'type':'pointerUp','button':0}]}]})
                time.sleep(args.seconds)
            target = script("const e=document.querySelector('.playall-btn');if(!e)return null;e.scrollIntoView({block:'center'});const r=e.getBoundingClientRect();return {x:Math.round(r.x+r.width/2),y:Math.round(r.y+r.height/2)};")
            if not target: raise RuntimeError('Actual favorites Play all control missing')
            before = call('GET', '/session/' + session + '/window/handles')
            command('/actions', {'actions':[{'type':'pointer','id':'favorite','parameters':{'pointerType':'mouse'},'actions':[
                {'type':'pointerMove','duration':100,**target},{'type':'pointerDown','button':0},{'type':'pointerUp','button':0}]}]})
            time.sleep(3)
            handles = call('GET', '/session/' + session + '/window/handles')
            added = [h for h in handles if h not in before]
            if added: command('/window', {'handle': added[-1]})
            time.sleep(args.seconds)
        script("document.querySelector('video')?.play().catch(()=>{}); return true;")
        time.sleep(3)
        initial_part = int(script("return new URL(location.href).searchParams.get('p') || '1';")) if args.playlist_next or args.favorites else int(urllib.parse.parse_qs(parsed.query).get('p', ['1'])[0])
        checkpoint('initial', initial_part)
        if args.background_next:
            first = evidence['stages'][0]['latest'] or {}
            if not first.get('ready') or first.get('part') != 1 or not first.get('cid'):
                raise RuntimeError('P1 did not bind')
            original = call('GET', '/session/' + session + '/window')
            evidence['method'] = 'navigate' if args.navigate_next else 'card'
            armed = script('const navigate = ' + json.dumps(args.navigate_next) + ';' + """
                const video = document.querySelector('video');
                const target = [...document.querySelectorAll('a[href]')].find(a => {
                    const u = new URL(a.href, location.href);
                    return u.origin === location.origin && u.pathname === location.pathname && u.searchParams.get('p') === '2';
                }) || document.querySelectorAll('.video-pod__item')[1];
                if ((!target && !navigate) || !video || document.hidden) return false;
                video.pause();
                const proof = window.__partProbe = {targetType:target?.tagName, targetClass:target?.className};
                document.addEventListener('visibilitychange', () => {
                    if (!document.hidden) {proof.visibleAt ||= Date.now(); return;}
                    if (proof.hidden) return;
                    setTimeout(() => {
                        proof.hidden = document.hidden;
                        // The site can resume (or replace) P1 after the first pause.
                        const current = document.querySelector('video');
                        proof.resumed = !!current && !current.paused;
                        if (proof.resumed) current.pause();
                        proof.paused = !!current && current.paused;
                        proof.started = Date.now();
                        if (!proof.hidden || !proof.paused) return;
                        if (navigate) {
                            sessionStorage.setItem('thru3d-probe', JSON.stringify(proof));
                            location.assign(location.pathname + '?p=2');
                            return;
                        }
                        proof.attached = target?.isConnected;
                        if (proof.attached) {
                            target.click();
                            setTimeout(() => {
                                proof.partAfterClick = new URL(location.href).searchParams.get('p') || '1';
                                proof.hiddenAfterClick = document.hidden;
                            }, 2000);
                        }
                    }, 1500);
                });
                return true;
            """)
            if not armed: raise RuntimeError('P2 control unavailable')
            reports.clear()
            blank = command('/window/new', {'type':'tab'})['handle']
            command('/window', {'handle':blank})
            try:
                checkpoint('hidden_p2', 2, first['page_path'], first['cid'])
            finally:
                evidence['foreground_blank'] = script("return location.href==='about:blank' && !document.hidden;")
                command('/window', {'handle':original})
                proof = script("return window.__partProbe || JSON.parse(sessionStorage.getItem('thru3d-probe') || '{}');")
                evidence['switch'] = proof
            second = evidence['stages'][-1]['latest'] or {}
            def received_in_background(request):
                # The response is in the frozen checkpoint taken before foregrounding.
                return (not request['cached'] and request['received'] >= proof['started']
                        and (args.navigate_next or request['received'] < proof.get('visibleAt', 0)))
            evidence['passed'] = bool(evidence['foreground_blank'] and proof.get('hidden') and proof.get('paused')
                and (first['document_sequence'] != second.get('document_sequence')) == args.navigate_next and second.get('part') == 2
                and second.get('page_path') == first['page_path'] and second.get('cid') and second['cid'] != first['cid']
                and all(s['latest'].get('ready') and s['latest'].get('binding') == 'matched'
                    and all(any(r['current_part'] and r[track] and r['status'] in (200,206)
                        and (s['name'] == 'initial' or received_in_background(r))
                        for r in s['latest']['requests'])
                        for track in ('api_video','api_audio')) for s in evidence['stages']))
            if args.decode_next:
                evidence['passed'] = evidence['passed'] and evidence.get('desktop_decode', {}).get('passed', False)
            (run / 'summary.json').write_text(json.dumps(evidence, indent=2), encoding='utf8')
            print('Passed:', evidence['passed'], 'Report:', run / 'summary.json')
            if not evidence['passed']: raise SystemExit(1)
            return
        # Public DOM inventory lets subsequent probes use observed elements, not guessed controls.
        if not args.profile:
            evidence['parts'] = script("return [...document.querySelectorAll('a[href*=\"?p=\"]')].slice(0,25).map(a=>({text:a.textContent.trim().slice(0,60),part:new URL(a.href).searchParams.get('p')}));")
            evidence['part_controls'] = script("return [...document.querySelectorAll('[class*=pod], [class*=episode]')].filter(e=>e.textContent.trim().length<100).slice(0,40).map(e=>({tag:e.tagName,cls:e.className,text:e.textContent.trim().slice(0,80)}));")
        if args.inspect_pgc:
            evidence['pgc_dom'] = script("return [...document.querySelectorAll('a[href*=\"/bangumi/play/ep\"], [class*=numberList], [class*=epList], [class*=Episode]')].filter(e=>e.textContent.trim().length<90).slice(0,80).map(e=>({tag:e.tagName,cls:e.className,text:e.textContent.trim().slice(0,60),ep:/\\/ep(\\d+)/.exec(e.getAttribute('href')||'')?.[1],attrs:[...e.attributes].map(a=>a.name)}));")
            evidence['pgc_scripts'] = script("return [...document.scripts].filter(s=>!s.src&&/playurlSSRData/.test(s.textContent)).map(s=>({length:s.textContent.length,assignment:/(?:window\\.|(?:const|let|var)\\s+)playurlSSRData\\s*=/.test(s.textContent),raw:/\"raw\":/.test(s.textContent)}));")
            clicked_pgc = script("const a=[...document.querySelectorAll('button[class*=PlayerEpisodePanel_episodeRow__]')].find(e=>!e.className.includes('episodeRowActive')); if(a)a.click();return !!a;")
            if clicked_pgc:
                time.sleep(6); checkpoint('pgc_selected', 1)
        clicked = False if args.single or args.recommendations or args.playlist_next else script("const a=[...document.querySelectorAll('a[href*=\"?p=\"]')].find(a=>new URL(a.href).searchParams.get('p')==='2') || document.querySelectorAll('.video-pod__item')[1]; if(a){a.click();return true} return false;")
        if args.playlist_next:
            previous = reports[-1].get('cid')
            target = script("const e=[...document.querySelectorAll('.singlep-list-item-inner')].find(e=>!e.classList.contains('siglep-active'));if(!e)return null;e.scrollIntoView({block:'center'});const r=e.getBoundingClientRect();return {x:Math.round(r.x+r.width/2),y:Math.round(r.y+r.height/2)};")
            if not target: raise RuntimeError('Actual next playlist card missing')
            command('/actions', {'actions':[{'type':'pointer','id':'playlist','parameters':{'pointerType':'mouse'},'actions':[
                {'type':'pointerMove','duration':100,**target},{'type':'pointerDown','button':0},{'type':'pointerUp','button':0}]}]})
            time.sleep(3)
            part = int(script("return new URL(location.href).searchParams.get('p') || '1';"))
            checkpoint('playlist_next', part, previous_cid=previous)
            current_url = script('return location.href;')
            reports.clear(); command('/url', {'url':'about:blank'}); command('/url', {'url':current_url}); time.sleep(3)
            script("document.querySelector('video')?.play().catch(()=>{}); return true;")
            checkpoint('bookmark_reopen', part)
        elif args.recommendations:
            for index in range(args.recommendations):
                reports.clear()
                target = script("const a=[...document.querySelectorAll('a.video-awesome-img')].find(a=>a.getBoundingClientRect().width>0&&new URL(a.href).pathname!==location.pathname); if(!a)return null; a.scrollIntoView({block:'center'});const r=a.getBoundingClientRect();return {path:new URL(a.href).pathname,x:Math.round(r.x+r.width/2),y:Math.round(r.y+r.height/2)};")
                if not target: break
                command('/actions', {'actions':[{'type':'pointer','id':'sidebar','parameters':{'pointerType':'mouse'},'actions':[
                    {'type':'pointerMove','duration':100,'x':target['x'],'y':target['y']}, {'type':'pointerDown','button':0}, {'type':'pointerUp','button':0}]}]})
                checkpoint('recommendation_' + str(index + 1), 1, target['path'])
        elif clicked:
            checkpoint('part_two', 2)
            reports.clear()
            command('/refresh', {})
            time.sleep(2)
            script("document.querySelector('video')?.play().catch(()=>{}); return true;")
            checkpoint('reload_part_two', 2)
        elif args.single:
            reports.clear(); command('/refresh', {}); time.sleep(2)
            script("document.querySelector('video')?.play().catch(()=>{}); return true;")
            checkpoint('reload', int(urllib.parse.parse_qs(parsed.query).get('p', ['1'])[0]))
        if args.cold_restart:
            current_url = script('return location.href;')
            expected_cid = reports[-1].get('cid') if reports else None
            part = int(script("return new URL(location.href).searchParams.get('p') || '1';"))
            call('DELETE', '/session/' + session); session = None
            reports.clear()
            start_browser(); command('/url', {'url': current_url}); time.sleep(args.seconds)
            script("document.querySelector('video')?.play().catch(()=>{}); return true;")
            checkpoint('cold_restart', part)
            evidence['cold_restart_same_cid'] = bool(expected_cid) and reports[-1].get('cid') == expected_cid
        evidence['reports_received'] = len(reports)
        evidence['passed'] = len(evidence['stages']) == (3 if args.playlist_next else 1 + args.recommendations if args.recommendations else 2 if args.single else 3) + int(args.cold_restart) and all(
            stage['latest'] and stage['latest'].get('binding') == 'matched' and
            stage['latest'].get('captured_video', 0) > 0 and stage['latest'].get('captured_audio', 0) > 0
            for stage in evidence['stages'])
        if args.recommendations:
            evidence['passed'] = evidence['passed'] and len({stage['latest'].get('document_sequence') for stage in evidence['stages'] if stage['latest']}) == 1
        if args.playlist_next and len(evidence['stages']) >= 3:
            first, next_video, reopened = [s['latest'] for s in evidence['stages'][:3]]
            evidence['passed'] = evidence['passed'] and first['cid'] != next_video['cid'] == reopened['cid'] and first['document_sequence'] == next_video['document_sequence'] != reopened['document_sequence']
        if args.buttons: evidence['passed'] = evidence['passed'] and all(s['passed'] for s in evidence['button_stages'])
        if args.cold_restart: evidence['passed'] = evidence['passed'] and evidence['cold_restart_same_cid']
        (run / 'summary.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2), encoding='utf8')
        print(json.dumps({'browser_version': evidence['browser_version'], 'passed': evidence['passed'],
                          'stages': [{k: stage['latest'].get(k) for k in ['part', 'binding', 'response_status', 'captured_video', 'captured_audio']}
                                     if stage['latest'] else None for stage in evidence['stages']]}))
        print('Report:', run / 'summary.json')
        if not evidence['passed']: raise SystemExit(1)
    finally:
        if 'passed' not in evidence:
            evidence['passed'] = False
            evidence['last_reports'] = reports[-3:]
            (run / 'summary.json').write_text(json.dumps(evidence, ensure_ascii=False, indent=2), encoding='utf8')
            print('Incomplete probe report:', run / 'summary.json')
        if session:
            try: call('DELETE', '/session/' + session)
            except Exception: pass
        driver.terminate(); driver.wait(timeout=10); server.shutdown()

if __name__ == '__main__': main()
