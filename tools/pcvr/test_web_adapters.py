"""The Gecko-shaped host the shared site adapters run on, checked in Node."""
from pathlib import Path
import shutil
import subprocess
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = r"""
const assert = require('assert');
const make = require(process.argv[1]);
const out = [], seen = [];
const {browser, receive} = make(m => out.push(m));
const all = {urls:['https://*.example.com/*']};
for (const n of ['onBeforeRequest','onSendHeaders','onHeadersReceived','onBeforeRedirect','onCompleted','onErrorOccurred'])
  browser.webRequest[n].addListener(d => seen.push([n, d]), all);
const names = () => seen.map(s => s[0]);
const cdp = (event, params) => receive({tab:1, event, params});
const tick = () => new Promise(r => setImmediate(r));
(async () => {
  receive({tab_open:1, token:'tok'});
  cdp('Page.frameNavigated', {frame:{id:'F', url:'https://www.example.com/', loaderId:'L'}});
  const start = (id, url, more = {}) => cdp('Network.requestWillBeSent', {requestId:id, frameId:'F', loaderId:'L',
    documentURL:'https://www.example.com/', type:'XHR', request:{url, method:'GET', headers:{}}, ...more});

  // Raw headers that overtake the request, and a response that overtakes its raw headers.
  cdp('Network.requestWillBeSentExtraInfo', {requestId:'a', headers:{Cookie:'x=1'}});
  let body = '';
  browser.webRequest.onHeadersReceived.addListener(d => {
    if (d.requestId !== '1:a') return;
    const s = browser.webRequest.filterResponseData(d.requestId);
    s.ondata = e => { body += new TextDecoder().decode(e.data); s.write(e.data); };
    s.onstop = () => { body += '|'; s.close(); };
  }, all);
  start('a', 'https://api.example.com/list');
  cdp('Network.responseReceived', {requestId:'a', type:'XHR', hasExtraInfo:true, response:{status:200, headers:{}}});
  assert.deepEqual(names(), ['onBeforeRequest','onSendHeaders']);
  assert.equal(seen[1][1].requestHeaders[0].value, 'x=1');
  cdp('Network.responseReceivedExtraInfo', {requestId:'a', statusCode:206, headers:{'set-cookie':'p=1\nq=2'}});
  const received = seen[2][1];
  assert.equal(received.statusCode, 206);
  assert.deepEqual(received.responseHeaders.map(h => h.value), ['p=1','q=2']);
  assert.equal(received.type, 'xmlhttprequest');
  assert.equal(received.frameId, 0);
  cdp('Network.loadingFinished', {requestId:'a'});
  const ask = out.find(m => m.method === 'Network.getResponseBody');
  receive({id:ask.call, result:{body:Buffer.from('hello').toString('base64'), base64Encoded:true}});
  await tick(); await tick();
  assert.equal(body, 'hello|');
  assert.equal(names().at(-1), 'onCompleted');
  assert.equal(seen.at(-1)[1].statusCode, 206);

  // The page may ask for what a list names before the adapter has read that list. It is heard afterwards, in order.
  const order = [];
  browser.webRequest.onBeforeRequest.addListener(d => order.push(d.url.split('/').at(-1)), all);
  browser.webRequest.onHeadersReceived.addListener(d => {
    if (!d.url.endsWith('/leaf')) return;
    browser.webRequest.filterResponseData(d.requestId).onstop = () => order.push('read');
  }, all);
  const fetched = id => { start(id, 'https://api.example.com/leaf');
    cdp('Network.responseReceived', {requestId:id, type:'XHR', hasExtraInfo:false, response:{status:200, headers:{}}});
    cdp('Network.loadingFinished', {requestId:id}); };
  const hand = () => receive({id:out.findLast(m => m.method === 'Network.getResponseBody').call, result:{body:'x'}});
  fetched('l1');
  start('k1', 'https://api.example.com/key');
  fetched('l2');
  start('k2', 'https://api.example.com/last');
  assert.deepEqual(order, ['leaf']);
  hand(); await tick(); await tick();
  assert.deepEqual(order, ['leaf','read','key','leaf']);
  hand(); await tick(); await tick();
  assert.deepEqual(order, ['leaf','read','key','leaf','read','last']);
  // A reply that never comes does not stop the page's reports for good.
  fetched('l3');
  start('k3', 'https://api.example.com/late');
  await new Promise(r => setTimeout(r, 1600));
  assert.equal(order.at(-1), 'late');

  // A redirect keeps one request id, and each hop its own headers.
  seen.length = 0;
  start('b', 'https://www.example.com/go');
  cdp('Network.requestWillBeSentExtraInfo', {requestId:'b', headers:{A:'1'}});
  start('b', 'https://cdn.example.com/v.mp4', {redirectResponse:{status:302, headers:{}}, redirectHasExtraInfo:true});
  cdp('Network.responseReceivedExtraInfo', {requestId:'b', statusCode:302, headers:{location:'x'}});
  cdp('Network.requestWillBeSentExtraInfo', {requestId:'b', headers:{A:'2'}});
  assert.deepEqual(names(), ['onBeforeRequest','onSendHeaders','onBeforeRequest','onHeadersReceived','onBeforeRedirect','onSendHeaders']);
  assert.equal(seen[4][1].redirectUrl, 'https://cdn.example.com/v.mp4');
  assert.equal(new Set(seen.map(s => s[1].requestId)).size, 1);
  assert.match(seen[0][1].requestId, /^[A-Za-z0-9_.:-]{1,200}$/); // what WebBrowserNetworkMedia.kt accepts
  cdp('Network.loadingFailed', {requestId:'b'});
  assert.equal(names().at(-1), 'onErrorOccurred');

  // The browser cache: asked for but never sent, and a stored answer behind a 304.
  seen.length = 0;
  start('e', 'https://www.example.com/a.m3u8', {request:{url:'https://www.example.com/a.m3u8', method:'GET', headers:{Referer:'r'}}});
  cdp('Network.responseReceived', {requestId:'e', type:'XHR', hasExtraInfo:false, response:{status:200, headers:{}}});
  assert.deepEqual(names(), ['onBeforeRequest','onSendHeaders','onHeadersReceived']);
  assert.equal(seen[1][1].requestHeaders[0].value, 'r');
  // With what this page really sent for it before, but not that request's range.
  const again = id => { seen.length = 0;
    start(id, 'https://cdn.example.com/c.mp4', {request:{url:'https://cdn.example.com/c.mp4', method:'GET', headers:{Referer:'r'}}}); };
  const sent = () => Object.fromEntries(seen.find(s => s[0] === 'onSendHeaders')[1].requestHeaders.map(h => [h.name, h.value]));
  again('p');
  cdp('Network.requestWillBeSentExtraInfo', {requestId:'p', headers:{referer:'r', cookie:'k=1', range:'bytes=0-'}});
  assert.equal(sent().range, 'bytes=0-');
  again('q');
  cdp('Network.responseReceived', {requestId:'q', type:'Media', hasExtraInfo:false, response:{status:200, headers:{}}});
  assert.equal(sent().cookie, 'k=1');
  assert.equal(sent().range, undefined);
  seen.length = 0;
  start('f', 'https://www.example.com/b.m3u8');
  cdp('Network.requestWillBeSentExtraInfo', {requestId:'f', headers:{A:'1'}});
  cdp('Network.responseReceivedExtraInfo', {requestId:'f', statusCode:304, headers:{}});
  cdp('Network.responseReceived', {requestId:'f', type:'XHR', hasExtraInfo:true, response:{status:200, headers:{'content-type':'x'}}});
  assert.equal(seen.at(-1)[1].statusCode, 200);
  assert.equal(seen.at(-1)[1].responseHeaders[0].value, 'x');

  // Other hosts stay out of a filtered listener.
  seen.length = 0;
  start('c', 'https://example.org/x');
  start('d', 'https://notexample.com/x');
  assert.equal(seen.length, 0);

  // Ports: only the bound name may open one, and it ends with the document.
  let port, gone = 0;
  browser.runtime.onConnect.addListener(p => { port = p; p.onMessage.addListener(m => p.postMessage({echo:m.v})); p.onDisconnect.addListener(() => gone++); });
  const bind = (ctx, payload, name = 'tok') => cdp('Runtime.bindingCalled', {name, executionContextId:ctx, payload:JSON.stringify(payload)});
  const reply = async (method, result) => { const m = out.findLast(o => o.method === method); receive({id:m.call, result}); await tick(); await tick(); };
  const place = async name => { await reply('Runtime.evaluate', {result:{objectId:'o'}}); await reply('DOM.describeNode', {node:{frameId:name}}); };
  bind(7, {open:'site', port:1, url:'https://www.example.com/'}, 'guess');
  assert.equal(port, undefined);
  bind(7, {open:'site', port:1, url:'https://www.example.com/'});
  await place('F');
  assert.equal(port.sender.tab.id, 1);
  bind(7, {port:1, data:{v:5}});
  assert(out.at(-1).params.expression.includes('"echo":5'));
  bind(7, {open:'native', native:true, port:2, url:'https://www.example.com/'});
  await place('F');
  assert.equal(out.at(-1).native, 'open');
  assert.equal(out.at(-1).top, true);
  receive({restart:true});
  assert(out.at(-1).params.expression.includes('"close":true'));
  assert.equal(gone, 0);
  bind(7, {open:'native', native:true, port:3, url:'https://www.example.com/'});
  await place('F');
  // Said again after the binding was renewed: once is enough, and a lost one is made up for.
  const says = () => out.filter(m => m.native === 'message').length;
  bind(7, {port:3, data:{type:'a'}, document:.5, n:1});
  bind(7, {port:3, data:{type:'a'}, document:.5, n:1});
  bind(7, {port:3, data:{type:'b'}, document:.5, n:2});
  assert.equal(says(), 2);
  // Its opening was lost on a busy computer: what came before it is said again and heard then.
  bind(9, {port:1, data:{type:'c'}, document:.6, n:3});
  assert.equal(says(), 2);
  const opening = {open:'native', native:true, port:1, url:'https://www.example.com/', document:.6, n:1};
  const opens = () => out.filter(m => m.native === 'open').length;
  let known = opens();
  bind(9, opening);
  bind(9, opening);
  bind(9, {port:1, data:{type:'c'}, document:.6, n:3});
  await place('F');
  bind(9, opening);
  bind(9, {port:1, data:{type:'c'}, document:.6, n:3});
  assert.equal(opens(), known + 1);
  assert.equal(says(), 3);
  // Closed for good, but another page may have the same number.
  bind(9, {port:1, close:true, document:.6, n:4});
  bind(9, opening);
  bind(9, {...opening, document:.7});
  await place('F');
  assert.equal(opens(), known + 2);
  bind(9, {port:1, close:true, document:.7, n:2});
  // An advert claiming to be another page gets nothing.
  const before = port;
  bind(8, {open:'site', port:1, url:'https://bank.example/'});
  await place('F');
  assert.equal(port, before);
  // A frame of the previous page is seen first, then the page itself.
  receive({tab_open:2, token:'two'});
  receive({tab:2, event:'Page.frameNavigated', params:{frame:{id:'ad', parentId:'old', url:'https://ad.example/', loaderId:'x'}}});
  receive({tab:2, event:'Page.frameNavigated', params:{frame:{id:'top', url:'https://www.example.com/', loaderId:'y'}}});
  receive({tab:2, event:'Runtime.bindingCalled', params:{name:'two', executionContextId:1, payload:JSON.stringify({open:'site', port:1, url:'https://www.example.com/'})}});
  await place('top');
  assert.equal(port.sender.frameId, 0);
  // A frame's own script is placed by asking which frame it runs in; its messages wait for that.
  port = undefined;
  const inner = (payload) => receive({tab:2, event:'Runtime.bindingCalled', params:{name:'two', executionContextId:4, payload:JSON.stringify(payload)}});
  receive({tab:2, event:'Page.frameAttached', params:{frameId:'kid', parentFrameId:'top'}});
  inner({open:'site', port:1, url:'https://player.example.com/'});
  inner({port:1, data:{v:9}});
  assert.equal(port, undefined);
  await place('kid');
  assert(port.sender.frameId > 0);
  assert(out.at(-1).params.expression.includes('"echo":9'));
  gone = 0;
  receive({tab:2, event:'Page.frameDetached', params:{frameId:'kid', reason:'remove'}});
  assert.equal(gone, 1);
  gone = 0;
  port = undefined;
  cdp('Page.frameNavigated', {frame:{id:'F', url:'https://www.example.com/2', loaderId:'M'}});
  assert.equal(gone, 1);
  assert.equal(out.at(-1).native, 'close');
  // Going back: the kept document reports before its navigation is announced.
  bind(9, {open:'site', port:1, url:'https://www.example.com/2'});
  await place('F');
  bind(7, {open:'site', port:4, url:'https://www.example.com/2'});
  await place('F');
  gone = 0;
  cdp('Page.frameNavigated', {type:'BackForwardCacheRestore', frame:{id:'F', url:'https://www.example.com/', loaderId:'L'}});
  assert.equal(gone, 1);
  // A frame with its own process goes away with its session.
  receive({tab:1, session:'S', event:'Runtime.bindingCalled', params:{name:'tok', executionContextId:1, payload:JSON.stringify({open:'site', port:1, url:'https://player.example.com/'})}});
  await place('own');
  gone = 0;
  cdp('Target.detachedFromTarget', {sessionId:'S'});
  assert.equal(gone, 1);
  // Two hops' raw headers can both overtake the request.
  seen.length = 0;
  cdp('Network.requestWillBeSentExtraInfo', {requestId:'g', headers:{A:'1'}});
  cdp('Network.requestWillBeSentExtraInfo', {requestId:'g', headers:{A:'2'}});
  start('g', 'https://www.example.com/go');
  start('g', 'https://www.example.com/end', {redirectResponse:{status:302, headers:{}}, redirectHasExtraInfo:false});
  assert.deepEqual(seen.filter(s => s[0] === 'onSendHeaders').map(s => s[1].requestHeaders[0].value), ['1','2']);
  console.log('ok');
})().catch(e => { console.error(e); process.exit(1); });
"""

PAGE = r"""
const vm = require('vm'), assert = require('assert'), fs = require('fs');
const source = fs.readFileSync(process.argv[2], 'utf8').replaceAll('THRU3D_TOKEN', '"tok"').replaceAll('THRU3D_SITES', '["a.com"]');
const soon = [], settle = () => { while (soon.length) soon.shift()(); };
const page = (protocol, origin) => {
  const w = {URL, queueMicrotask:f => soon.push(f), location:{protocol, origin, ancestorOrigins:[], href:origin + '/'}};
  w.window = w;
  vm.createContext(w);
  vm.runInContext(source + ';globalThis.link = Thru3DLink', w);
  return w;
};
// Reports wait for the binding, which the page never sees. A renewed one has the open ports and the last few said again.
let w = page('https:', 'https://www.a.com');
const got = [], port = w.link.runtime.connectNative('x');
port.postMessage(1);
w.tok = t => got.push(JSON.parse(t));
assert.deepEqual(got, []); // said during the handover, it would be lost
port.postMessage(2);
settle();
assert.deepEqual(got.map(m => m.n), [1,1,2,3]);
assert.equal(w.tok, undefined);
const other = w.link.runtime.connectNative('y'), third = w.link.runtime.connectNative('z');
other.disconnect();
for (let i = 0; i < 30; i++) port.postMessage(i);
got.length = 0;
w.tok = () => assert.fail();
settle();
assert.deepEqual(got.map(m => m.n), [1,5, ...Array.from({length:24}, (_, i) => i + 13)]);
third.disconnect(); port.disconnect();
w.link.runtime.connectNative('w');
got.length = 0;
w.tok = () => assert.fail();
settle();
assert.equal(got[0].open, 'w');
assert.equal(got.length, 25);
// A document without adapters still hides it.
for (const [protocol, origin] of [['about:', 'null'], ['https:', 'https://b.com']]) {
  w = page(protocol, origin);
  assert.equal(w.link, null);
  w.tok = () => {};
  assert.equal(w.tok, undefined);
  assert(!Object.keys(w).includes('tok'));
}
"""


NICONICO = r"""
const assert = require('assert');
globalThis.innerWidth = 1920; globalThis.innerHeight = 1080;
const page = 'https://www.nicovideo.jp/watch/sm9', at = 'https://delivery.example.com/';
const pick = names => {
  const variants = names.map(([video, audio]) => ({video:at + video, audio:at + audio, width:320, height:240, duration:320,
    audio_duration:320, vcodec:'avc1.4d401e', acodec:'mp4a.40.2', resources:[at + video + '.key', at + audio + '.key']}));
  const requests = [{kind:'hls', url:at + 'root'}, ...variants.flatMap(v => [{kind:'hls', url:v.video}, {kind:'hls', url:v.audio},
    ...v.resources.map(url => ({kind:'segment', url}))])];
  const video = {isConnected:true, readyState:4, currentSrc:'blob:https://www.nicovideo.jp/1', duration:320, videoWidth:320, videoHeight:240};
  return Thru3DNiconico.binding(video, [{id:'sm9', root:at + 'root', revision:'1', variants}], requests, page, [video])?.audio;
};
assert.equal(pick([['v','loud']]), at + 'loud');
assert.equal(pick([['v','loud'],['v','small']]), at + 'loud'); // the page tried both sounds of one picture
assert.equal(pick([['v','loud'],['w','loud']]), undefined);     // two pictures: which one shows is not known
"""


SPORTS = """
const assert = require('assert'), at = 'https://v.sports.qq.com/#/', read = u => Thru3DTencent.sportsPage(u);
for (const [route, set] of [['page/i41023skhi3', false], ['cover/mzc0020071vogbk/i41023skhi3', true]])
  assert.deepEqual(read(at + route), {id:'i41023skhi3', cover:'', sports:'clip', set});
for (const route of ['cover/i41023skhi3', 'cover/mzc0020071vogbk', 'cover/mzc0020071vogbk/i41023skhi3/more', 'cover/../i41023skhi3', 'other/mzc0020071vogbk/i41023skhi3'])
  assert.equal(read(at + route), null, route);
assert.equal(read('https://v.sports.qq.com.example/#/cover/mzc0020071vogbk/i41023skhi3'), null);
"""


class WebAdapterTest(unittest.TestCase):
    @unittest.skipUnless(shutil.which("node"), "Node is not installed")
    def test_niconico_with_two_sounds(self):
        import web_adapters
        code = web_adapters.adapt("niconico.js", (web_adapters.SHARED / "niconico.js").read_text(encoding="utf8"))
        done = subprocess.run(["node", "-"], input=code + NICONICO, capture_output=True, text=True, encoding="utf8", timeout=60)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    @unittest.skipUnless(shutil.which("node"), "Node is not installed")
    def test_tencent_sports_clip_in_a_set(self):
        import web_adapters
        code = web_adapters.adapt("tencent.js", (web_adapters.SHARED / "tencent.js").read_text(encoding="utf8"))
        done = subprocess.run(["node", "-"], input="const Thru3DTencent=" + code.split("const Thru3DTencent =", 1)[1] + SPORTS,
                              capture_output=True, text=True, encoding="utf8", timeout=60)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    @unittest.skipUnless(shutil.which("node"), "Node is not installed")
    def test_background_host(self):
        done = subprocess.run(["node", "-", str(ROOT / "app/pcvr/web/background.js")], input=SCRIPT.replace("process.argv[1]", "process.argv[2]"),
                              capture_output=True, text=True, encoding="utf8", timeout=60)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    @unittest.skipUnless(shutil.which("node"), "Node is not installed")
    def test_page_link(self):
        done = subprocess.run(["node", "-", str(ROOT / "app/pcvr/web/content.js")], input=PAGE,
                              capture_output=True, text=True, encoding="utf8", timeout=60)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_bundles_build_from_shared_adapters(self):
        import web_adapters
        import web_kotlin
        self.assertTrue(web_kotlin.assemble("package x\n"))
        if shutil.which("node"):
            for text in (web_adapters.background(), web_adapters.content()):
                done = subprocess.run(["node", "--check", "-"], input=text, capture_output=True, text=True, encoding="utf8", timeout=60)
                self.assertEqual(done.returncode, 0, done.stderr)


if __name__ == "__main__":
    unittest.main()
