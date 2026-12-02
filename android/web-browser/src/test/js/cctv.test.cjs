const assert = require('node:assert/strict');
const fs = require('node:fs');
const {webcrypto} = require('node:crypto');
const test = require('node:test');
const vm = require('node:vm');

const folder = __dirname + '/../../main/assets/web-browser/';
const {cctv,hls} = vm.runInNewContext(['clear-hls.js','cctv.js'].map(name=>fs.readFileSync(folder+name,'utf8')).join('\n')+
  '\n({cctv:Thru3DCctv,hls:Thru3DClearHls})',{URL,Thru3DPlayButton:{visible:v=>!v.hidden}});
const guid = 'a'.repeat(32), other = 'b'.repeat(32);
const page = 'https://tv.cctv.com/2026/11/24/VIDEPxX4pqvUa6rTpxl7yoQ8261124.shtml';
const directory = `https://example.v.cntv.cn/asp/hls/${guid}/`;
const root = directory + 'index.m3u8?maxbr=1234';
const lower = directory + 'full-a.m3u8', upper = directory + 'full-b.m3u8';

test('take only the public complete CCTV API declaration on the document programme',()=>{
  const body = {status:'001',public:'1',is_preview:'0',is_protected:'0',is_invalid_copyright:'0',
    video:{totalLength:'109.00'},manifest:{hls_h5e_url:root}};
  assert.equal(cctv.page(page),page);
  assert.equal(cctv.page(page.replace('tv.cctv.com','tv.cctv.com.example.test')),null);
  assert.equal(cctv.apiId('https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid='+guid),guid);
  assert.equal(cctv.apiId('https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid='+guid+'&pid='+other),null);
  assert.equal(cctv.declaration('jsonp('+JSON.stringify(body)+');',guid).root,root);
  for (const bad of [{public:'0'},{is_preview:'1'},{is_protected:'1'},{is_invalid_copyright:'1'},
    {manifest:{hls_h5e_url:root.replace(guid,other)}},{manifest:{hls_audio_url:root}}]) {
    assert.equal(cctv.declaration(JSON.stringify({...body,...bad}),guid),null);
  }
});

test('master keeps both same-size representations and leaf rejects preview and foreign segments',()=>{
  const line = '#EXT-X-STREAM-INF:BANDWIDTH=2000000, RESOLUTION=1280x720\n';
  const master = '#EXTM3U\n'+line+'full-a.m3u8\n'+line+'full-b.m3u8\n';
  const entry = cctv.resource(root,'.m3u8');
  assert.equal(cctv.master(master,entry).size,2);
  assert.equal(cctv.master(master.replace('full-b.m3u8',upper.replace(guid,other)),entry),null);
  const leaf = '#EXTM3U\n#EXTINF:10,\nmain.ts\n#EXT-X-ENDLIST\n';
  const segment = candidate=>{
    const item = cctv.resource(candidate,'.ts',lower);
    return item?.id===guid ? item.url : null;
  };
  assert.equal(hls.leaf(leaf,segment).segments.has(directory+'main.ts'),true);
  assert.equal(hls.leaf(leaf.replace('#EXT-X-ENDLIST',''),segment),null);
  assert.equal(hls.leaf(leaf.replace('#EXTINF','#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF'),segment),null);
  assert.equal(hls.leaf(leaf.replace('main.ts',directory.replace(guid,other)+'main.ts'),segment),null);
});

test('the actual tech and concrete selected leaf beat equal dimensions and stale media',()=>{
  const video = {isConnected:true,readyState:4,currentTime:5,ended:false,currentSrc:'blob:https://tv.cctv.com/current',
    videoWidth:1280,videoHeight:720,duration:109.12,closest:()=>box};
  const box = {querySelectorAll:()=>[video]};
  let selected = upper;
  const engine = {mediaSourceUrl_:video.currentSrc,playlists:{media:()=>({endList:true,resolvedUri:selected,segments:new Array(11)})}};
  const tech = {el_:video,vhs:engine};
  const player = {tech_:tech,currentSrc:()=>root};
  const doc = {location:new URL(page),getElementById:()=>box,defaultView:{wrappedJSObject:{guid,videojs:{getPlayer:()=>player}}}};
  const graph = (manifest, revision)=>({id:guid,root,manifest,revision,digest:'c'.repeat(64),observedAt:Date.now(),width:1280,height:720,count:11,duration:109.12});
  const two = [graph(lower,'a'),graph(upper,'b')];
  assert.equal(cctv.binding(doc,video,two,()=>false).manifest,upper);
  assert.equal(cctv.binding(doc,video,two.slice(0,1),()=>false),null);
  assert.equal(cctv.binding(doc,video,two,()=>true),null);
  selected = lower;
  assert.equal(cctv.binding(doc,video,two,()=>false).revision,'a');
  video.currentSrc = 'blob:https://tv.cctv.com/replaced';
  assert.equal(cctv.binding(doc,video,two,()=>false),null);
});

test('CCTV binds the exact alternative CDN from the official declaration through the completed segment', {timeout:2000}, async () => {
  const host = 'dh5wx.cntv.kfcbest.com';
  const alternateRoot = root.replace('example.v.cntv.cn', host);
  const alternateLeaf = upper.replace('example.v.cntv.cn', host);
  const segment = new URL('main.ts', alternateLeaf).href;
  const api = 'https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid=' + guid;
  const delivery = new Map(), listeners = new Map();
  const webRequest = Object.fromEntries(['onBeforeRequest','onHeadersReceived','onBeforeRedirect','onCompleted'].map(name =>
    [name, {addListener(handler, filter) { listeners.set(name, {handler,filter}); }}]));
  webRequest.filterResponseData = requestId => {
    const stream = {write() {}, close() {}, disconnect() {}};
    delivery.set(requestId, stream);
    return stream;
  };
  const context = vm.createContext({browser:{webRequest},URL,TextDecoder,crypto:webcrypto,setTimeout,clearTimeout});
  for (const name of ['clear-hls.js','cctv.js','cctv-response.js'])
    vm.runInContext(fs.readFileSync(folder+name,'utf8'),context);
  const state = {page};
  let onPublish = () => {};
  const adapter = vm.runInContext('Thru3DCctvResponses',context)(request => request.documentUrl===page ? state : null, () => onPublish());
  assert.ok(listeners.get('onBeforeRequest').filter.urls.includes(`https://${host}/*.m3u8*`));
  assert.ok(listeners.get('onCompleted').filter.urls.includes(`https://${host}/*.ts*`));
  function response(url, payload) {
    const detail = {requestId:url, url, method:'GET', documentUrl:page, statusCode:200};
    listeners.get('onBeforeRequest').handler(detail);
    listeners.get('onHeadersReceived').handler(detail);
    const stream = delivery.get(url);
    assert.ok(stream, `No capture for ${new URL(url).hostname}`);
    stream.ondata({data:new TextEncoder().encode(payload).buffer});
    stream.onstop();
  }
  const body = {status:'001',public:'1',is_preview:'0',is_protected:'0',is_invalid_copyright:'0',
    video:{totalLength:'10.00'},manifest:{hls_h5e_url:alternateRoot}};
  response(api, JSON.stringify(body));
  response(alternateRoot, '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2000000, RESOLUTION=1280x720\nfull-b.m3u8\n');
  response(alternateLeaf, '#EXTM3U\n#EXTINF:10,\nmain.ts\n#EXT-X-ENDLIST\n');
  assert.equal(adapter.graphs(state).length,0);
  const published = new Promise(resolve => {
    onPublish = () => {
      const graphs = adapter.graphs(state);
      if (graphs.length) resolve(graphs);
    };
  });
  listeners.get('onCompleted').handler({url:segment,method:'GET',documentUrl:page,statusCode:200});
  const result = await published;
  assert.equal(result.length,1);
  assert.equal(result[0].manifest,alternateLeaf);
  assert.equal(result[0].root,alternateRoot);
  assert.match(result[0].digest,/^[a-f0-9]{64}$/);
  for (const lookalike of [`other.${host}`, `${host}.example.test`, 'another.cntv.kfcbest.com']) {
    assert.equal(cctv.resource(alternateLeaf.replace(host,lookalike),'.m3u8'),null);
  }
});
