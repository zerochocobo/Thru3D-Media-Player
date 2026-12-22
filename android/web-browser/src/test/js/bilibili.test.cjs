const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.join(__dirname, '../../main/assets/web-browser');
const page = 'https://www.bilibili.com/video/BV1234567890/';
const identity = { page, id: 'BV1234567890', part: 1, cid: '12345', expected_duration: 120 };
const mediaUrl = (id, cid = '12345') => `https://upos-test.bilivideo.com/upgcxcode/${cid}-${id}.m4s?token=synthetic`;
const raw = (cid = '12345') => ({ code: 0, data: { quality: 80, timelength: 120000, dash: {
  video: [{ id: 80, baseUrl: mediaUrl(80, cid), codecs: 'avc1.640028', width: 1920, height: 1080, frameRate: '30000/1001' },
    { id: 120, baseUrl: mediaUrl(120, cid), codecs: 'avc1.640033', width: 3840, height: 2160, frameRate: '30' }],
  audio: [{ id: 30280, base_url: mediaUrl(30280, cid), codecs: 'mp4a.40.2' }] } } });
const context = vm.createContext({ URL });
vm.runInContext(fs.readFileSync(path.join(root, 'bilibili.js'), 'utf8'), context);
const api = vm.runInContext('Thru3DBilibili', context);

test('playlist entry and bookmark reopening bind the current BV and part, never the collection id', () => {
  const views = [{bvid:identity.id, aid:'1', pages:[{page:1,cid:'12345',duration:120},{page:2,cid:'67890',duration:240}]}];
  for (const route of ['list/watchlater', 'list/ml1234', 'list/1234', 'medialist/play/1234']) {
    const base = 'https://www.bilibili.com/' + route;
    assert.equal(api.page(base).id, '');
    assert.equal(api.viewIdentity(views, base), null);
    assert.equal(api.viewIdentity(views, base + '?bvid=' + identity.id + '&p=2').cid, '67890');
    assert.equal(api.viewIdentity(views, base + '?bvid=BV0987654321'), null);
    assert.equal(api.page(base + '?bvid=' + identity.id + '&bvid=BV0987654321'), null);
    assert.equal(api.page(base + '?p=invalid'), null);
    assert.equal(api.page(base.replace('bilibili.com', 'bilibili.com.evil.test')), null);
    assert.equal(api.sameDocumentPage(base, base + '?bvid=' + identity.id), true);
  }
});

test('pause readiness requires current dimensions and both exactly observed tracks', () => {
  const data = api.normalize(raw(), identity);
  const video = {kind:'file',url:mediaUrl(80)}, audio = {kind:'file',url:mediaUrl(30280)};
  assert.equal(api.ready(data, [video], 1920, 1080), false);
  assert.equal(api.ready(data, [video, {...audio,url:mediaUrl(30280,'999')}], 1920, 1080), false);
  assert.equal(api.ready(data, [video, audio], 3840, 2160), false);
  assert.equal(api.ready(null, [video, audio], 1920, 1080), false);
  assert.equal(api.ready(data, [video, audio], 1920, 1080), true);
});
test('oid bookmarks accept the BV alias only from the observed view mapping', () => {
  const views = [{bvid:identity.id, aid:'1', pages:[{page:1,cid:'12345',duration:120}]}];
  const mapped = api.viewIdentity(views, 'https://www.bilibili.com/list/ml1234?oid=1');
  assert.equal(mapped.id,'av1');
  assert.equal(api.sameIdentity({id:identity.id,avid:'1'},mapped),true);
  assert.equal(api.sameIdentity({id:identity.id,avid:'2'},mapped),false);
  assert.equal(api.sameIdentity({id:'BV0987654321',avid:'1'},mapped),false);
  assert.equal(api.sameIdentity({id:identity.id},{...mapped,bvid:undefined}),false);
  assert.equal(api.sameIdentity({id:'av1'},api.viewIdentity(views,page)),true);
  assert.equal(api.viewIdentity(views,'https://www.bilibili.com/list/ml1234?oid=2'),null);
});
test('normalization keeps SDR representations for observed ABR selection and rational fps', () => {
  const data = api.normalize(raw(), identity);
  assert.equal(data.video.length, 2); assert.equal(data.audio.length, 1);
  assert.equal(data.video[0].height, 1080); assert.equal(data.video[0].fps, 30000 / 1001);
  assert.equal(data.duration, 120);
});
test('rejects previews, DRM, HDR, missing audio, different CID and invalid media addresses', () => {
  const mutations = [d => d.code = -1, d => d.data.is_preview = true, d => d.data.has_drm = true,
    d => d.data.quality = 125, d => d.data.dash.audio = [], d => d.data.timelength = 0,
    d => d.data.dash.video[0].baseUrl = mediaUrl(80, '999'),
    d => d.data.dash.video[0].baseUrl = 'https://user:password@cdn.test/12345-80.m4s',
    d => d.data.dash.video[0].frameRate = '1/0'];
  for (const change of mutations) { const value = raw(); value.data.dash.video.length = 1; change(value); assert.equal(api.normalize(value, identity), null); }
});

test('decorated full-file names bind to the canonical CID directory, never a conflicting part', () => {
  const url = 'https://upos-test.bilivideo.com/upgcxcode/45/23/12345/12345_nb3-1-30280.m4s?token=synthetic';
  assert.equal(api.mediaCid(url), '12345'); assert.equal(api.address(url, '12345'), url);
  assert.equal(api.address(url, '999'), null);
  assert.equal(api.mediaCid(url.replace('/12345/', '/999/').replace('12345_nb3', '12345')), null);
  assert.equal(api.mediaCid(url.replace('upgcxcode', 'arbitrary')), null);
  assert.equal(api.mediaCid(url.replace('bilivideo.com', 'new-cdn.test')), '12345');
  const value = raw(); value.data.dash.audio[0].base_url = url;
  assert.equal(api.normalize(value, identity).audio[0].urls[0], url);
});
test('inline JSON is parsed without evaluating scripts; immutable original CID prevents reuse on part two', () => {
  const state = { cid: 12345, videoData: { bvid: identity.id, aid: 1, cid: 12345,
    pages: [{ page: 1, cid: 12345, duration: 120 }, { page: 2, cid: 67890, duration: 240 }] } };
  const document = { querySelectorAll: () => [
    { textContent: `window.__INITIAL_STATE__=${JSON.stringify(state)};(function(){throw 'must not run'})();` },
    { textContent: `window.__playinfo__=${JSON.stringify(raw())};` }] };
  assert.equal(api.initial(document, page).data.cid, '12345');
  const next = api.initial(document, page + '?p=2');
  assert.equal(next.identity.cid, '67890'); assert.equal(next.data, null);
  assert.equal(api.initial(document, page.replace('BV1234567890', 'BVabcdefghij')), null);
  assert.equal(api.page('https://www.bilibili.com/bangumi/play/ep123').id, 'ep123');
});
test('document-start observer retains only public part mapping when SSR script removes itself before DOM scan', () => {
  let mutation, disconnected = false; const events = {};
  const document = { querySelectorAll: () => [] };
  const c = vm.createContext({ URL, document, location: { href: page },
    MutationObserver: class { constructor(callback) { mutation = callback; } observe() {} disconnect() { disconnected = true; } },
    addEventListener(name, callback) { events[name] = callback; } });
  vm.runInContext(fs.readFileSync(path.join(root, 'bilibili.js'), 'utf8'), c);
  const reader = vm.runInContext('Thru3DBilibili', c);
  assert.equal(reader.initial(document, page), null);
  const value = { cid: 12345, user: { token: 'must-not-be-exported' }, videoData: { bvid: identity.id, aid: 1, cid: 12345,
    pages: [{ page: 1, cid: 12345, duration: 120 }, { page: 2, cid: 67890, duration: 240 }] } };
  // Real 928-episode collection embeds >3 MiB of unrelated episode metadata.
  value.videoData.ugc_season = { sections: [{ episodes: Array.from({ length: 928 }, () => ({ desc: 'x'.repeat(3500) })) }] };
  const node = { nodeName: 'SCRIPT', textContent: `window.__INITIAL_STATE__=${JSON.stringify(value)};(function(){throw 'never execute'})();` };
  assert.ok(node.textContent.length > 3 * 1024 * 1024);
  mutation([{ target: document, addedNodes: [], removedNodes: [node] }]);
  events.DOMContentLoaded(); assert.equal(disconnected, true);
  const result = reader.initial(document, page + '?p=2');
  assert.equal(result.identity.cid, '67890'); assert.equal(result.identity.expected_duration, 240);
  assert.ok(!JSON.stringify(result).includes('must-not-be-exported'));
  assert.ok(!JSON.stringify(result).includes('ugc_season'));
  assert.ok(JSON.stringify(result).length < 1024);
  events.pagehide({ persisted: false }); assert.equal(reader.initial(document, page), null);
});

test('large collection SSR keeps bounded parsing and exact video identity', () => {
  const state = { cid: 12345, videoData: { bvid: identity.id, aid: 1, cid: 12345,
    pages: [{ page: 1, cid: 12345, duration: 120 }], collection: 'x'.repeat(3 * 1024 * 1024) } };
  const document = { querySelectorAll: () => [
    { textContent: `window.__INITIAL_STATE__=${JSON.stringify(state)};throw new Error('never execute');` },
    { textContent: `window.__playinfo__=${JSON.stringify(raw())};` }] };
  assert.equal(api.initial(document, page).data.cid, '12345');
  assert.equal(api.initial(document, page.replace('BV1234567890', 'BVabcdefghij')), null);
  state.videoData.collection = 'x'.repeat(8 * 1024 * 1024);
  assert.equal(api.initial(document, page), null);
  state.videoData.collection = 'x'.repeat(3 * 1024 * 1024);
  const scripts = document.querySelectorAll();
  document.querySelectorAll = () => [{ textContent: ' '.repeat(10 * 1024 * 1024) }, ...scripts];
  assert.equal(api.initial(document, page), null);
});
const event = () => { const listeners = []; return { listeners, addListener(fn, filter, flags) { listeners.push({ fn, filter, flags }); },
  fire(d) { listeners.forEach(({ fn }) => fn(d)); } }; };
function fixture(documentPage = page) {
  const streams = new Map(), timers = new Map(); let seq = 0;
  const webRequest = Object.fromEntries(['onBeforeRequest', 'onHeadersReceived', 'onSendHeaders', 'onBeforeRedirect', 'onErrorOccurred', 'onCompleted'].map(k => [k, event()]));
  webRequest.filterResponseData = id => {
    const stream = { written: [], write(bytes) { this.written.push(Buffer.from(bytes)); }, close() { this.closed = true; }, disconnect() { this.disconnected = true; } };
    streams.set(id, stream); return stream;
  };
  const browser = { runtime: { id: 'fixture', onConnect: event() }, webRequest, cookies: { getAll: async () => [] } };
  const c = vm.createContext({ browser, URL, TextDecoder, Uint8Array, Date, setTimeout(fn) { timers.set(++seq, fn); return seq; }, clearTimeout(id) { timers.delete(id); } });
  for (const name of ['bilibili.js', 'bilibili-response.js', 'network.js']) vm.runInContext(fs.readFileSync(path.join(root, name), 'utf8'), c);
  const messages = [], port = { name: 'thru3d_network', sender: { id: 'fixture', tab: { id: 1 }, frameId: 0, url: documentPage, documentId: 'doc' },
    onMessage: event(), onDisconnect: event(), postMessage(m) { messages.push(m); }, disconnect() { this.onDisconnect.fire(); } };
  browser.runtime.onConnect.fire(port);
  const update = (url = page, enabled = true) => port.onMessage.fire({ type: 'context', page: url, enabled: false, bilibili: enabled, reset: true });
  update(documentPage);
  const begin = (cid = '12345', extra = {}) => {
    const d = { requestId: String(++seq), url: `https://api.bilibili.com/x/player/wbi/playurl?bvid=BV1234567890&cid=${cid}`, method: 'GET',
      tabId: 1, frameId: 0, documentId: 'doc', documentUrl: page, type: 'xmlhttprequest', ...extra };
    webRequest.onBeforeRequest.fire(d);
    if (!extra.deferHeaders) webRequest.onHeadersReceived.fire({ ...d, statusCode: 200, responseHeaders: [{ name: 'Content-Type', value: 'application/json; charset=utf-8' }] });
    return { d, stream: streams.get(d.requestId) };
  };
  const finish = (stream, data = raw()) => {
    const body = Buffer.from(JSON.stringify(data));
    for (const chunk of [body.subarray(0, 31), body.subarray(31)]) stream.ondata({ data: chunk.buffer.slice(chunk.byteOffset, chunk.byteOffset + chunk.byteLength) });
    stream.onstop(); assert.deepEqual(Buffer.concat(stream.written), body); assert.equal(stream.closed, true);
  };
  return { webRequest, port, streams, timers, messages, update, begin, finish, last: () => messages.at(-1) };
}
test('only explicit Bilibili API and live CDN patterns use response filters', () => {
  const f = fixture(), capture = f.begin();
  const blocking = f.webRequest.onBeforeRequest.listeners.filter(l => l.flags?.includes('blocking'));
  assert.equal(blocking.length, 2);
  const api = blocking.find(l => l.filter.urls.length === 5);
  assert.ok(api.filter.urls.every(u => /^https:\/\/api\.bilibili\.com\/(?:(?:x\/player\/(?:wbi\/)?|pgc\/player\/web\/v2\/)playurl|ogv\/player\/playview|x\/web-interface\/wbi\/view\/detail)\*$/.test(u)));
  assert.deepEqual(Array.from(blocking.find(l => l !== api).filter.urls),
    ['https://*.bilivideo.com/*.m3u8*', 'https://*.bilivideo.cn/*.m3u8*', 'https://*.smtcdns.net/*.m3u8*']);
  f.finish(capture.stream); assert.equal(f.last().bilibili[0].cid, '12345'); assert.equal(f.timers.size, 0);
});

test('live MIME fallback observes a real master, forwards bytes unchanged, and rejects HTML and encrypted HLS', () => {
  const room = 'https://live.bilibili.com/12345', f = fixture(room);
  const url = 'https://test.bilivideo.com/master.m3u8?token=synthetic';
  function receive(requestId, body) {
    const d = {requestId, url, documentUrl:room, tabId:1, frameId:0, documentId:'doc', method:'GET', type:'xmlhttprequest'};
    f.webRequest.onBeforeRequest.fire(d);
    f.webRequest.onSendHeaders.fire({...d, requestHeaders:[{name:'User-Agent',value:'fixture'}]});
    f.webRequest.onHeadersReceived.fire({...d,statusCode:200,responseHeaders:[{name:'Content-Type',value:'text/html'}]});
    const stream = f.streams.get(requestId);
    const bytes=Uint8Array.from(Buffer.from(body));
    stream.ondata({data:bytes.buffer}); stream.onstop();
    assert.equal(Buffer.concat(stream.written).toString(),body);
  }
  receive('html','<html>Not HLS</html>');
  receive('encrypted','#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXT-X-STREAM-INF:BANDWIDTH=100\nchild.m3u8');
  assert.equal(f.last().candidates.length,0);
  receive('master','#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-STREAM-INF:BANDWIDTH=100\nhttps://child.smtcdns.net/child.m3u8?quality=400');
  assert.equal(f.last().candidates[0].live_child,'https://child.smtcdns.net/child.m3u8?quality=400');
  assert.equal(f.last().candidates[0].headers['user-agent'],'fixture');
});
test('next-part response can start before pushState and finish after it, without reusing first-part metadata', () => {
  const f = fixture(); f.finish(f.begin().stream);
  const next = f.begin('67890'); f.update(page + '?p=2'); f.finish(next.stream, raw('67890'));
  assert.equal(f.last().page, page + '?p=2');
  assert.equal(f.last().bilibili.find(d => d.cid === '67890').audio.length, 1);
});

test('recommended-video detail and playurl can straddle pushState in the original document', () => {
  const f = fixture(), id = 'BV0987654321', next = `https://www.bilibili.com/video/${id}/`;
  const play = f.begin('67890', {url:`https://api.bilibili.com/x/player/wbi/playurl?bvid=${id}&avid=2&cid=67890`});
  const view = f.begin('', {url:`https://api.bilibili.com/x/web-interface/wbi/view/detail?bvid=${id}&aid=2`});
  assert.ok(play.stream); assert.ok(view.stream);
  f.update(next);
  f.finish(play.stream, raw('67890'));
  f.finish(view.stream, {code:0,data:{View:{bvid:id,aid:2,pages:[{page:1,cid:67890,duration:120}],owner:{token:'never-export'}},Card:{private:'never-export'}}});
  assert.equal(f.last().bilibili[0].id,id);
  assert.equal(f.last().bilibili_views[0].pages[0].cid,'67890');
  assert.ok(!JSON.stringify(f.last()).includes('never-export'));
  assert.deepEqual(Array.from(f.last().bilibili_requested),['67890']);
  // Further requests keep documentUrl pointing at the initially loaded page.
  const later = f.begin('67890', {url:`https://api.bilibili.com/x/player/wbi/playurl?bvid=${id}&cid=67890`});
  assert.ok(later.stream);
  assert.equal(f.begin('', {url:`https://api.bilibili.com/x/web-interface/wbi/view/detail?bvid=${id}`,documentId:'another'}).stream,undefined);
});

test('detail identity needs matching request IDs, valid public part maps and current page', () => {
  const raw = {code:0,data:{View:{bvid:'BV0987654321',aid:2,pages:[{page:1,cid:67890,duration:120},{page:2,cid:67891,duration:90}]}}};
  const result=api.view(raw,{bvid:'BV0987654321',aid:'2'});
  assert.equal(api.viewIdentity([result],'https://www.bilibili.com/video/BV0987654321/?p=2').cid,'67891');
  assert.equal(api.viewIdentity([result],page),null);
  assert.equal(api.view(raw,{bvid:'BV1234567890'}),null);
  assert.equal(api.view(raw,{bvid:'BV0987654321',aid:'3'}),null);
  raw.data.View.pages[1].page=1; assert.equal(api.view(raw,{aid:'2'}),null);
});

test('public SSR recommendations can bind only their first part, without inheriting old playinfo', () => {
  const state={cid:12345,videoData:{bvid:identity.id,aid:1,pages:[{page:1,cid:12345,duration:120}]},
    related:[{bvid:'BV0987654321',aid:2,cid:67890,duration:200}]};
  const doc={querySelectorAll:()=>[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';window.__playinfo__='+JSON.stringify(raw())+';'}]};
  const next='https://www.bilibili.com/video/BV0987654321/';
  assert.equal(api.initial(doc,next).identity.cid,'67890');assert.equal(api.initial(doc,next).data,null);
  assert.equal(api.initial(doc,next+'?p=2'),null);
  state.related[0].cid=0;assert.equal(api.initial(doc,next),null);
});

test('new signed playurl responses retain declared addresses still used by the same audio track', () => {
  const f=fixture(); f.finish(f.begin().stream);
  const next=raw(); for(const key of ['video','audio']) for(const t of next.data.dash[key]) {
    if(t.baseUrl)t.baseUrl+='&renewed=1'; if(t.base_url)t.base_url+='&renewed=1';
  }
  f.finish(f.begin().stream,next);
  assert.equal(f.last().bilibili[0].audio[0].urls.length,2);
  assert.ok(f.last().bilibili[0].audio[0].urls.includes(mediaUrl(30280)));
  // Rejected/preview data invalidates this CID instead of reviving the older pair.
  const invalid=raw(); invalid.data.is_preview=true; f.finish(f.begin().stream,invalid);
  assert.equal(f.last().bilibili.length,0);
});

test('a body arriving before HTTP metadata is forwarded immediately and validated when headers arrive', () => {
  const f = fixture(), {d, stream} = f.begin('12345', {deferHeaders: true});
  f.finish(stream); assert.equal(f.last().bilibili.length, 0); assert.equal(f.timers.size, 1);
  f.webRequest.onHeadersReceived.fire({...d, statusCode: 200, responseHeaders: [{name: 'Content-Type', value: 'application/json'}]});
  assert.equal(f.last().bilibili.length, 1); assert.equal(f.timers.size, 0);
});

test('avid requests retain their identity for independent current-page validation', () => {
  const f = fixture(); const e = f.begin('12345', { url: 'https://api.bilibili.com/x/player/wbi/playurl?avid=1&cid=12345' });
  f.finish(e.stream); assert.equal(f.last().bilibili[0].avid, '1');
});
test('another tab/document is ignored; navigation and disabling disconnect all active filters', () => {
  const f = fixture(); assert.equal(f.begin('12345', { tabId: 2 }).stream, undefined);
  assert.equal(f.begin('12345', { documentId: 'stale' }).stream, undefined);
  let e = f.begin(); f.update(page, false); assert.equal(e.stream.disconnected, true);
  f.update(); e = f.begin(); f.port.disconnect(); assert.equal(e.stream.disconnected, true);
  assert.equal(f.timers.size, 0);
});
test('oversize, timeout, bad HTTP, redirects and failed streams release filters without parsing', () => {
  for (const type of ['oversize', 'timeout', 'status', 'redirect', 'error']) {
    const f = fixture(), { d, stream } = f.begin();
    if (type === 'oversize') stream.ondata({ data: new ArrayBuffer(1024 * 1024 + 1) });
    if (type === 'timeout') [...f.timers.values()].forEach(fn => fn());
    if (type === 'status') f.webRequest.onHeadersReceived.fire({ ...d, statusCode: 403, responseHeaders: [] });
    if (type === 'redirect') f.webRequest.onBeforeRedirect.fire(d);
    if (type === 'error') stream.onerror();
    assert.equal(stream.disconnected, true, type); assert.equal(f.timers.size, 0, type);
    stream.onstop(); assert.equal(f.last().bilibili.length, 0);
  }
});
test('malformed JSON and out-of-order responses cannot restore invalidated metadata', () => {
  const f = fixture(), first = f.begin(), second = f.begin();
  assert.equal(first.stream.disconnected, true); first.stream.onstop();
  second.stream.ondata({ data: new TextEncoder().encode('{bad').buffer }); second.stream.onstop();
  assert.equal(second.stream.closed, true); assert.equal(f.last().bilibili.length, 0);
  assert.equal(f.last().bilibili_requested[0], '12345');
});

// CDN authority (including port) remains part of the exact URL match, not an allowlist of ports.
test('CDN prefixes and any valid HTTPS port are accepted without changing the signed URL', () => {
  for (const port of ['', ':443', ':4483', ':8082', ':19443', ':65535']) {
    const u = `https://upos-test.bilivideo.cn${port}/v1/resource/upgcxcode/45/23/12345/12345_nb3-1-30280.m4s?token=synthetic`;
    assert.equal(api.address(u, '12345'), u);
  }
  for (const port of [':0', ':65536', ':bad', ':-1'])
    assert.equal(api.address(`https://upos-test.bilivideo.cn${port}/upgcxcode/12345-80.m4s`, '12345'), null);
  assert.equal(api.address('https://edge.mountaintoys.cn:19443/upgcxcode/45/23/12345/12345_nb3-1-30280.m4s', '12345') !== null, true);
});
const pgcRaw = () => ({code: 0, result: {play_video_type: 'whole', play_check: {play_detail: 'PLAY_WHOLE'},
  arc: {cid: 12345, aid: 1}, supplement: {ogv_episode_info: {episode_id: 123}, ogv_season_info: {season_id: 456}},
  video_info: raw().data}});
test('PGC requires explicit whole status and current episode/season; full length alone is not enough', () => {
  const identity = {page: 'https://www.bilibili.com/bangumi/play/ss456', ep: '123'};
  assert.equal(api.normalizePgc(pgcRaw(), identity).ep, '123');
  assert.equal(api.normalizePgc({status: 'success', data: pgcRaw()}, identity).whole, true);
  for (const change of [d => d.result.play_video_type = 'preview', d => delete d.result.play_check,
    d => d.result.play_check.play_detail = 'PLAY_PREVIEW', d => d.result.video_info.is_drm = true,
    d => d.result.video_info.is_preview = true, d => d.result.supplement.ogv_episode_info.episode_id = 124,
    d => d.result.supplement.ogv_season_info.season_id = 457]) {
    const value = pgcRaw(); change(value); assert.equal(api.normalizePgc(value, identity), null);
  }
  const doc = {querySelector: () => ({href: 'https://www.bilibili.com/bangumi/play/ep123'}),
    querySelectorAll: () => [{textContent: `window.playurlSSRData=${JSON.stringify({status: 'success', data: pgcRaw()})};`}]};
  assert.equal(api.initial(doc, identity.page).data.cid, '12345');
  doc.querySelector = () => ({href: 'https://www.bilibili.com/bangumi/play/ep124'});
  assert.equal(api.initial(doc, identity.page).data, null); // stale SSR after switching episodes
});
test('PGC observes only exact v2 playurl and keys responses by requested episode', () => {
  const f = fixture(), page = 'https://www.bilibili.com/bangumi/play/ss456'; f.update(page);
  const extra = {documentUrl: page, url: 'https://api.bilibili.com/pgc/player/web/v2/playurl?ep_id=123'};
  const e = f.begin('12345', extra); assert.ok(e.stream); f.finish(e.stream, pgcRaw());
  assert.equal(f.last().bilibili[0].ep, '123');
  const wrong = f.begin('12345', {...extra, url: extra.url.replace('123', '124')});
  f.finish(wrong.stream, pgcRaw()); assert.equal(f.last().bilibili_status, 'unsupported_data');
  assert.equal(f.begin('12345', {...extra, url: extra.url.replace('/playurl?', '/playurl/unknown?')}).stream, undefined);
});

test('PGC SSR accepts lexical JSON declarations without executing page script', () => {
  for (const prefix of ['window.', 'const ', 'let ', 'var ']) {
    const doc = {querySelector: () => ({href: 'https://www.bilibili.com/bangumi/play/ep123'}),
      querySelectorAll: () => [{textContent: `${prefix}playurlSSRData = ${JSON.stringify({status: 'success', data: pgcRaw()})}; throw new Error('never execute');`}]};
    assert.equal(api.initial(doc, 'https://www.bilibili.com/bangumi/play/ss456').data.ep, '123');
    doc.querySelectorAll = () => [{textContent: `${prefix}playurlSSRData = (() => { throw new Error('never execute'); })();`}];
    assert.equal(api.initial(doc, 'https://www.bilibili.com/bangumi/play/ss456').data, null);
  }
});

test('OGV playview binds whole responses to the requested episode without a legacy play_check', () => {
  const value = {code: 0, data: pgcRaw().result}; delete value.data.play_check;
  const first = 'https://www.bilibili.com/bangumi/play/ep122';
  const f = fixture(); f.update(first);
  const extra = {documentUrl: first, url: 'https://api.bilibili.com/ogv/player/playview?ep_id=123&season_id=456'};
  const e = f.begin('12345', extra);
  f.update('https://www.bilibili.com/bangumi/play/ep123'); f.finish(e.stream, value);
  assert.equal(f.last().bilibili[0].ep, '123'); assert.equal(f.last().bilibili[0].whole, true);
  for (const change of [d => d.data.play_video_type = 'preview', d => d.data.play_check = {play_detail: 'PLAY_PREVIEW'},
    d => d.data.video_info.is_drm = true, d => d.data.supplement.ogv_episode_info.episode_id = 124]) {
    const bad = JSON.parse(JSON.stringify(value)); change(bad);
    const next = f.begin('12345', {...extra, documentUrl: 'https://www.bilibili.com/bangumi/play/ep123'});
    f.finish(next.stream, bad); assert.equal(f.last().bilibili.length, 0);
  }
  assert.equal(f.begin('12345', {...extra, url: extra.url.replace('/playview?', '/playview/unknown?')}).stream, undefined);
  assert.equal(api.normalizePgc(value, {page: first.replace('122', '123')}), null);
});

test('Bilibili-declared new CDN hosts and opaque paths need no domain or port whitelist', () => {
  const value = raw();
  const video = 'https://new-edge.example:19443/opaque/video.m4s?token=synthetic';
  const audio = 'https://other-edge.example:23456/opaque/audio.m4s?token=synthetic';
  value.data.dash.video[0].baseUrl = video; value.data.dash.audio[0].base_url = audio;
  const result = api.normalize(value, identity);
  assert.equal(result.video[0].urls[0], video); assert.equal(result.audio[0].urls[0], audio);
  assert.equal(api.page('https://www.bilibili.com.attacker.test/video/BV1234567890/'), null);
});

test('PGC response started before SPA navigation survives but stays bound to its requested episode', () => {
  const f = fixture(), first = 'https://www.bilibili.com/bangumi/play/ep122'; f.update(first);
  const e = f.begin('12345', {documentUrl: first, url: 'https://api.bilibili.com/pgc/player/web/v2/playurl?ep_id=123'});
  f.update('https://www.bilibili.com/bangumi/play/ep123'); f.finish(e.stream, pgcRaw());
  assert.equal(f.last().bilibili[0].ep, '123'); assert.equal(f.last().bilibili[0].id, 'ep123');
});

test('Bilibili follows an observed CDN redirect without replaying dispatcher credentials', () => {
  const f = fixture(), source = mediaUrl(30280);
  const target = 'https://edge.example:8443/v1/resource/upgcxcode/45/23/12345/12345-30280.m4s?cdn=2';
  const d = {requestId:'audio', url:source, method:'GET', tabId:1, frameId:0,
    documentId:'doc', documentUrl:page, type:'xmlhttprequest'};
  f.webRequest.onSendHeaders.fire({...d, requestHeaders:[{name:'Cookie',value:'synthetic'}]});
  f.webRequest.onHeadersReceived.fire({...d,statusCode:302,responseHeaders:[]});
  f.webRequest.onBeforeRedirect.fire({...d, redirectUrl:target});
  f.webRequest.onSendHeaders.fire({...d, url:target, requestHeaders:[{name:'Referer',value:page}]});
  f.webRequest.onHeadersReceived.fire({...d, url:target, statusCode:206,
    responseHeaders:[{name:'Content-Type',value:'audio/mp4'}]});
  f.webRequest.onCompleted.fire({...d,url:target});
  f.finish(f.begin().stream);
  const {candidates,bilibili} = f.last();
  const bound = api.bindRedirects(bilibili[0],candidates);
  assert.ok(bound.audio[0].urls.includes(target));
  assert.equal(candidates[0].original_url,source);
  assert.equal(candidates[0].url,target);
  assert.equal(candidates[0].headers.referer,page);
  assert.equal(candidates[0].headers.cookie,undefined);
});

test('Bilibili cache hits cannot replace observed credentials or nominate a headerless alternate', () => {
  const f = fixture();
  const d = {requestId: 'media', url: mediaUrl(30280), method: 'GET', tabId: 1, frameId: 0,
    documentId: 'doc', documentUrl: page, type: 'xmlhttprequest'};
  const response = extra => f.webRequest.onHeadersReceived.fire({...d, statusCode: 206,
    responseHeaders: [{name: 'Content-Type', value: 'video/mp4'}], ...extra});
  f.webRequest.onSendHeaders.fire({...d, requestHeaders: [{name: 'User-Agent', value: 'observed-agent'}, {name: 'Referer', value: page}]});
  response({}); f.webRequest.onCompleted.fire(d);
  f.finish(f.begin().stream);
  const first = f.last().candidates[0]; assert.equal(first.headers.referer, page);
  response({requestId: 'cache', fromCache: true});
  response({requestId: 'alternate-cache', url: d.url.replace('upos-test.bilivideo.com', 'new-cdn.example:8082'), fromCache: true});
  // A redirect placeholder is not evidence of headers sent to the destination.
  f.webRequest.onSendHeaders.fire({...d, requestId: 'redirect', requestHeaders: [{name: 'Cookie', value: 'synthetic'}]});
  const target = d.url.replace('upos-test.bilivideo.com', 'other-cdn.example');
  f.webRequest.onBeforeRedirect.fire({...d, requestId: 'redirect', redirectUrl: target});
  response({requestId: 'redirect', url: target});
  f.finish(f.begin().stream);
  assert.equal(f.last().candidates.length, 1);
  assert.equal(f.last().candidates[0].headers.referer, page);
  assert.equal(f.last().candidates[0].at, first.at);
});
