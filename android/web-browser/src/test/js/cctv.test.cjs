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
const article = 'https://news.cctv.com/2026/01/01/ARTIkuhmDAG68G0hHwnoYcf2260101.shtml';
const directory = `https://example.v.cntv.cn/asp/hls/${guid}/`;
const root = directory + 'index.m3u8?maxbr=1234';
const lower = directory + 'full-a.m3u8', upper = directory + 'full-b.m3u8';
const clearHls = `https://newcntv.qcloudcdn.com/asp/hls/${guid}/main.m3u8`;
const clearFile = `https://vod.cntv.lxdns.com/flash/mp4video/${guid}_720.mp4`;

test('take only the public complete CCTV API declaration on the document programme',()=>{
  const body = {status:'001',public:'1',is_preview:'0',is_protected:'0',is_invalid_copyright:'0',
    video:{totalLength:'109.00',chapters4:[{url:clearFile}],chapters3:[{url:clearFile},{url:clearFile}]},
    manifest:{hls_h5e_url:root},hls_url:clearHls};
  assert.equal(cctv.page(page),page);
  assert.equal(cctv.page(page.replace('tv.cctv.com','tv.cctv.com.example.test')),null);
  assert.equal(cctv.apiId('https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid='+guid),guid);
  assert.equal(cctv.apiId('https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do?pid='+guid+'&pid='+other),null);
  const declaration = cctv.declaration('jsonp('+JSON.stringify(body)+');',guid);
  assert.equal(declaration.root,root);
  assert.equal(declaration.clearHls,clearHls);
  assert.equal(Array.from(declaration.clearFiles).join(),clearFile);
  for (const bad of [{public:'0'},{is_preview:'1'},{is_protected:'1'},{is_invalid_copyright:'1'},
    {manifest:{hls_h5e_url:root.replace(guid,other)}},{manifest:{hls_audio_url:root}},
    {hls_url:root,video:{totalLength:'109.00'}},
    {hls_url:clearHls.replace(guid,other),video:{totalLength:'109.00',chapters4:[{url:clearFile.replace(guid,other)}]}}]) {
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
  const graph = (manifest, revision)=>({id:guid,root,manifest,revision,digest:'c'.repeat(64),observedAt:Date.now(),
    width:1280,height:720,count:11,duration:109.12,clearHls,clearFiles:[clearFile]});
  const two = [graph(lower,'a'),graph(upper,'b')];
  assert.equal(cctv.binding(doc,video,two,()=>false).manifest,upper);
  assert.equal(cctv.binding(doc,video,two,()=>false).clear_hls,clearHls);
  video.seeking = true;
  video.readyState = 1;
  assert.equal(cctv.binding(doc,video,two,()=>false),null);
  assert.equal(cctv.binding(doc,video,two,()=>false,true).manifest,upper);
  video.seeking = false;
  assert.equal(cctv.binding(doc,video,two,()=>false,true),null);
  video.readyState = 4;
  assert.equal(cctv.binding(doc,video,two,()=>false).manifest,upper);
  assert.equal(cctv.binding(doc,video,two.slice(0,1),()=>false),null);
  assert.equal(cctv.binding(doc,video,two,()=>true),null);
  selected = lower;
  assert.equal(cctv.binding(doc,video,two,()=>false).revision,'a');
  video.currentSrc = 'blob:https://tv.cctv.com/replaced';
  assert.equal(cctv.binding(doc,video,two,()=>false),null);
});

test('the news article must own the current Video.js player and declare its programme',()=>{
  const source = 'blob:https://news.cctv.com/current';
  const video = {isConnected:true,readyState:4,currentTime:8,ended:false,currentSrc:source,
    videoWidth:1280,videoHeight:720,duration:196.44,closest:selector=>selector==='#myFlash_player.video-js'?box:null};
  const box = {querySelectorAll:()=>[video]};
  const mount = {contains:node=>node===box};
  const nodes = {myFlash_player:box,myFlash:mount};
  const selected = {endList:true,resolvedUri:upper,segments:new Array(20)};
  const engine = {mediaSourceUrl_:source,playlists:{media:()=>selected}};
  const player = {tech_:{el_:video,hls:engine},currentSrc:()=>root};
  const config = {divId:'myFlash',t:'news',videoCenterId:guid};
  const view = {guid:other,playerParas:config,videojs:{getPlayer:id=>id==='myFlash_player'?player:null}};
  const doc = {location:new URL(article),getElementById:id=>nodes[id],defaultView:{wrappedJSObject:view}};
  const graph = [{id:guid,root,manifest:upper,revision:'1:digest',digest:'c'.repeat(64),observedAt:Date.now(),
    width:1280,height:720,count:20,duration:196.44,clearHls,clearFiles:[clearFile]}];
  assert.equal(cctv.page(article),article);
  for (const address of [article.replace('news.cctv.com','tv.cctv.com'), page.replace('tv.cctv.com','news.cctv.com'),
    article.replace('news.cctv.com','news.cctv.com.example.test'),'https://news.cctv.com/video/','https://tv.cctv.com/live/cctv13/']) {
    assert.equal(cctv.page(address),null);
  }
  assert.equal(cctv.binding(doc,video,graph,()=>false).id,guid);
  for (const configChange of [{videoCenterId:other},{divId:'another'},{t:'live'}]) {
    view.playerParas = {...config,...configChange};
    assert.equal(cctv.binding(doc,video,graph,()=>false),null);
  }
  view.playerParas = config;
  nodes.myFlash = {contains:()=>false};
  assert.equal(cctv.binding(doc,video,graph,()=>false),null);
  nodes.myFlash = mount;
  video.currentSrc = engine.mediaSourceUrl_ = 'blob:https://tv.cctv.com/current';
  assert.equal(cctv.binding(doc,video,graph,()=>false),null);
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
    video:{totalLength:'109'},manifest:{hls_h5e_url:alternateRoot},hls_url:clearHls};
  response(api, JSON.stringify(body));
  response(alternateRoot, '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2000000, RESOLUTION=1280x720\nfull-b.m3u8\n');
  const parts = Array.from({length:9}, (_,i)=>`#EXTINF:10,\npart-${i}.ts\n`).join('');
  response(alternateLeaf, '#EXTM3U\n#EXTINF:10,\nmain.ts\n'+parts+'#EXTINF:9.32,\nlast.ts\n#EXT-X-ENDLIST\n');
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
  assert.equal(result[0].clearHls,clearHls);
  assert.equal(result[0].duration,109.32);
  assert.equal(result[0].count,11);
  assert.match(result[0].digest,/^[a-f0-9]{64}$/);
  for (const totalLength of ['108','109.01']) {
    response(api, JSON.stringify({...body,video:{totalLength}}));
    assert.equal(adapter.graphs(state).length,0);
  }
  response(api, JSON.stringify({...body,is_protected:'1'}));
  assert.equal(adapter.graphs(state).length,0);
  response(api, JSON.stringify({...body,hls_url:root}));
  assert.equal(adapter.graphs(state).length,0);
  for (const lookalike of [`other.${host}`, `${host}.example.test`, 'another.cntv.kfcbest.com']) {
    assert.equal(cctv.resource(alternateLeaf.replace(host,lookalike),'.m3u8'),null);
  }
});
