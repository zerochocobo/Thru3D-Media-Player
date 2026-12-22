"""Offline compatibility checks against the exact extractor shipped in the APK."""
import ast
import hashlib
import importlib.util
import io
import json
from pathlib import Path
import sys
import unittest
from unittest.mock import patch
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / 'build/web-video/yt-dlp.zip'
sys.path.insert(0, str(RUNTIME))


class RuntimeCompatibilityTest(unittest.TestCase):
    def test_pinned_archive_identity_and_android_python_syntax(self):
        pin = json.loads((ROOT / 'third_party/web-video/runtime.json').read_text())
        data = RUNTIME.read_bytes()
        self.assertEqual(pin['bytes'], len(data))
        self.assertEqual(pin['sha256'], hashlib.sha256(data).hexdigest())
        from yt_dlp import version
        self.assertEqual(pin['version'], version.__version__)
        self.assertEqual(pin['channel'], version.CHANNEL)
        self.assertEqual(pin['source_commit'], version.RELEASE_GIT_HEAD)
        with zipfile.ZipFile(RUNTIME) as archive:
            for name in archive.namelist():
                if name.endswith('.py'):
                    ast.parse(archive.read(name), filename=name, feature_version=(3, 12))

    def test_bundled_solver_matches_declared_notice(self):
        from yt_dlp_ejs import version
        from yt_dlp_ejs.yt import solver
        notice = (ROOT / 'third_party/web-video/RUNTIME-NOTICE.txt').read_text(encoding='utf-8')
        self.assertIn('yt-dlp-ejs ' + version + ' ', notice)
        self.assertTrue(solver.core())
        self.assertTrue(solver.lib())
        headers = (ROOT / 'third_party/web-video/NOTICE.ejs.txt').read_text(encoding='utf-8')
        with zipfile.ZipFile(RUNTIME) as archive:
            for name in ('core.min.js', 'lib.min.js'):
                path = 'yt_dlp_ejs/yt/solver/' + name
                original = archive.read(path).decode('utf-8').split('*/', 1)[0] + '*/'
                self.assertIn(path + '\n\n' + '\n'.join(line.rstrip() for line in original.splitlines()), headers)

    def test_youtube_keeps_expanded_hls_without_requesting_each_variant(self):
        from yt_dlp.extractor.common import InfoExtractor
        spec = importlib.util.spec_from_file_location('runtime_runner', ROOT / 'android/player-plugin/src/main/assets/web-video/extract.py')
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        master = 'https://cdn.example.test/master.m3u8'
        variants = [
            dict(protocol='m3u8_native', manifest_url=master, url='https://cdn.example.test/audio.m3u8',
                 vcodec='none', acodec='mp4a', format_id='233'),
            dict(protocol='m3u8', manifest_url=master, url='https://cdn.example.test/video.m3u8',
                 width=3840, height=2160, format_id='617', http_headers={'Referer': 'https://www.youtube.com/'}),
        ]
        direct = dict(protocol='https', url='https://cdn.example.test/8k.webm', width=7680)
        with patch.object(InfoExtractor, '_extract_m3u8_formats', return_value=[]) as expand:
            formats = [direct, *variants]
            info = runner.normalize_manifests(dict(extractor_key='Youtube', formats=formats), None)
            expand.assert_not_called()
            self.assertEqual(info['formats'], formats)
            for extractor, item in (
                ('Youtube', dict(protocol='m3u8', url=master)),
                ('Youtube', dict(protocol='m3u8_native', manifest_url=master, url=master)),
                ('Other', variants[0]),
            ):
                with self.subTest(extractor=extractor, url=item['url']):
                    expand.reset_mock()
                    runner.normalize_manifests(dict(extractor_key=extractor, formats=[item]), None)
                    expand.assert_called_once()
                    self.assertEqual(expand.call_args.args[0], item['url'])

    def test_extractor_uses_browser_bypass_on_each_target(self):
        import urllib.request
        from yt_dlp.networking._urllib import ProxyHandler
        spec = importlib.util.spec_from_file_location('runtime_runner', ROOT / 'android/player-plugin/src/main/assets/web-video/extract.py')
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        route = 'http://127.0.0.1:7890'
        proxies = {'http': route, 'https': route, 'no': 'localhost,127.0.0.1,::1,example.test'}
        rules = 'localhost,127.0.0.0/8,[::1],example.test,[2001:db8::1],100.64.0.0/10,[2001:db8:abcd::]/48'
        local = '<local>,192.168.0.0/16,10.0.0.0/8,[fc00::]/7,lan'
        handler = ProxyHandler(proxies)

        def proxied(url):
            request = urllib.request.Request(url)
            handler.proxy_open(request)
            return request.host == '127.0.0.1:7890'

        for lan in (True, False):
            bypass = runner.browser_proxy_bypass(rules + (',' + local if lan else ''))
            with patch.object(urllib.request, 'proxy_bypass_environment', bypass), \
                 patch.object(urllib.request, 'proxy_bypass', bypass):
                for host in ('localhost', '127.0.0.2', '[::1]', '[::1]:8080', '[2001:db8::1]:8443',
                             'example.test', 'CDN.example.test', '100.64.0.1', '100.127.255.255', '[2001:db8:abcd::23]'):
                    self.assertFalse(proxied('https://' + host + '/a'), host)
                for host in ('192.168.2.1', '10.0.0.1', '[fd00::1234]', 'server', 'server.lan'):
                    self.assertEqual(not lan, proxied('http://' + host + ':80/b'), host)
                for host in ('example.test.other', 'otherexample.test', '192.169.2.1', '[2001:db8::1:8443]', '100.128.0.1'):
                    self.assertTrue(proxied('https://' + host + '/b'), host)

    def test_only_public_youtube_vr_retry_skips_manifests(self):
        from yt_dlp.extractor.bilibili import BilibiliBaseIE
        from yt_dlp.globals import plugin_dirs
        spec = importlib.util.spec_from_file_location('runtime_runner', ROOT / 'android/player-plugin/src/main/assets/web-video/extract.py')
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        page = 'https://www.youtube.com/watch?v=2gO7I5bSrhw'
        for url, js, cookies, retry in (
            (page, '', b'[]', True),
            (page, 'libqjs.so', b'[]', False),
            (page, '', b'[{}]', False),
            ('https://www.bilibili.com/video/BV1TQ2ABMET1/', '', b'[]', False),
        ):
            with self.subTest(url=url, js=js, cookies=cookies), \
                    patch.object(sys, 'argv', ['extract.py', str(RUNTIME), js, url]), \
                    patch.object(sys, 'stdin', io.TextIOWrapper(io.BytesIO(cookies))), \
                    patch.object(plugin_dirs, 'value', []), \
                    patch.object(BilibiliBaseIE, 'extract_formats', BilibiliBaseIE.extract_formats), \
                    patch('yt_dlp.YoutubeDL', side_effect=StopIteration) as create:
                with self.assertRaises(StopIteration):
                    runner.main()
                options = create.call_args.args[0]
                self.assertEqual(bool(options['js_runtimes']), bool(js))
                self.assertEqual(options.get('extractor_args'), {'youtube': {'skip': ['hls', 'dash']}} if retry else None)

    def test_production_entrypoint_keeps_output_and_cookie_boundary(self):
        from yt_dlp import YoutubeDL
        from yt_dlp.extractor.bilibili import BilibiliBaseIE
        from yt_dlp.globals import plugin_dirs
        spec = importlib.util.spec_from_file_location('runtime_runner', ROOT / 'android/player-plugin/src/main/assets/web-video/extract.py')
        runner = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(runner)
        result = {'id': 'synthetic', 'title': 'Fixture', 'duration': 4,
                  'formats': [{'format_id': '18', 'url': 'https://cdn.example.test/video.mp4',
                               'ext': 'mp4', 'vcodec': 'avc1', 'acodec': 'mp4a', 'protocol': 'https',
                               'http_headers': {'Cookie': 'must-not-spread'}, 'cookies': 'private'}],
                  'requested_formats': [{'private': 'omit'}]}
        output = io.StringIO()
        payload = io.TextIOWrapper(io.BytesIO(b'[]'), encoding='utf-8')
        with patch.object(sys, 'argv', ['extract.py', str(RUNTIME), '', 'https://www.youtube.com/watch?v=aqz-KE-bpKQ']), \
                patch.object(sys, 'stdin', payload), patch.object(sys, 'stdout', output), \
                patch.object(sys, 'stderr', io.StringIO()), \
                patch.object(plugin_dirs, 'value', []), \
                patch.object(BilibiliBaseIE, 'extract_formats', BilibiliBaseIE.extract_formats), \
                patch.object(YoutubeDL, 'extract_info', return_value=result) as extract_info:
            runner.main()
        extract_info.assert_called_once_with('https://www.youtube.com/watch?v=aqz-KE-bpKQ', download=False)
        decoded = json.loads(output.getvalue())
        self.assertEqual('synthetic', decoded['id'])
        self.assertEqual(1, len(decoded['formats']))
        self.assertNotIn('Cookie', decoded['formats'][0]['http_headers'])
        self.assertNotIn('cookies', decoded['formats'][0])
        self.assertNotIn('requested_formats', decoded)


if __name__ == '__main__':
    unittest.main()
