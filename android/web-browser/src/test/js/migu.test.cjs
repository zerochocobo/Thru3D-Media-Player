const assert = require('node:assert/strict');
const fs = require('node:fs');
const test = require('node:test');
const vm = require('node:vm');

const scripts = __dirname + '/../../main/assets/web-browser/';
const adapter = () => vm.runInContext(['clear-hls.js','migu.js'].map(name=>fs.readFileSync(scripts+name,'utf8')).join('\n')+'\nThru3DMigu', vm.createContext({URL}));
const short = '968096380', episode = '965421678', nextEpisode = '965414783';
const page = 'https://www.miguvideo.com/p/detail/965328159';
const declared = id => `http://source.miguvideo.com/stream.m3u8?ProgramID=${id}&signature=EXACT%2b`;
const root = id => declared(id).replace('http:', 'https:')+'&crossdomain=example_callback';
const child = id => `https://cdn.miguvideo.com/host.m3u8?ProgramID=${id}&signature=EXACT`;
const digest = 'a'.repeat(64);

function fixture(href = page, owner = 'wPlayer') {
  const api = adapter(), listeners = new Map(), live = [];
  const view = {location:new URL(href),innerHeight:900,innerWidth:900,getComputedStyle:()=>({}),
    addEventListener:(name,fn)=>listeners.set(name,fn),removeEventListener:name=>listeners.delete(name)};
  view.top = view;
  const box = {id:owner,querySelectorAll:()=>live,contains:v=>live.includes(v)};
  const doc = {defaultView:view,getElementById:id=>id===owner?box:null};
  const tracker = api.tracker(doc,()=>{});
  const video = (source, options={}) => ({isConnected:true,paused:false,currentTime:5,duration:40,readyState:4,
    currentSrc:source,videoWidth:960,videoHeight:540,closest:()=>box,
    getBoundingClientRect:()=>({top:0,left:0,bottom:54,right:96,width:96,height:54}),...options});
  const event = (type,data,extra={}) => listeners.get('message')({source:view,origin:view.location.origin,
    data:JSON.stringify({type:'video_'+type,data,contonairId:'#'+owner}),...extra});
  const selected = (id, info={}) => event('playurl_code',{code:200,playurlCode:200,body:{urlInfo:{
    url:declared(id),mediaWidth:960,mediaHeight:540,trySeeDuration:0,...info}}});
  const start = (id, info) => {event('request_playurl',{});event('type',{contId:id});selected(id,info);event('status','playing');};
  const graph = (id, changes={}) => ({id,root:root(id),url:child(id),duration:40,started:Date.now(),digest,observed:true,...changes});
  return {api,view,live,video,event,selected,start,graph,bind:(target,graphs)=>tracker.binding(target,live,graphs,v=>!!v.mediaKeys)};
}

test('match only the actual secure root and the single same-programme response address',()=>{
  const api = adapter();
  assert.equal(api.matchesRoot(declared(short),root(short)),true);
  for(const bad of [root(short).replace('EXACT','OTHER'),root(short)+'&crossdomain=duplicated',root(nextEpisode),
    root(short).replace('source.miguvideo.com','elsewhere.test'),root(short).replace('ProgramID='+short+'&signature=EXACT%2b','signature=EXACT%2b&ProgramID='+short)])
    assert.equal(api.matchesRoot(declared(short),bad),false);
  assert.equal(api.childAddress(child(short).replace('cdn.miguvideo.com','CDN.miguvideo.com'),root(short)),child(short));
  for(const invalid of [child(nextEpisode),child(short)+'&ProgramID='+short,child(short).replace('https:','http:'),
    'callback('+JSON.stringify(child(short))+')',child(short)+'#fragment'])
    assert.equal(api.childAddress(invalid,root(short)),null);
});

test('protected, partial, repeated and insecure segments cannot form a complete clear leaf',()=>{
  const api=adapter(), base=child(short);
  const body='#EXTM3U\n#EXT-X-TARGETDURATION:10\n#EXTINF:10,\nclip.ts?sig=ORIGINAL\n#EXT-X-ENDLIST\n';
  assert.equal(api.clearLeaf(body,base).duration,10);
  assert.equal(api.clearLeaf(body,base).segments.has('https://cdn.miguvideo.com/clip.ts?sig=ORIGINAL'),true);
  for(const text of [body.replace('#EXTINF','#EXT-X-KEY:METHOD=AES-128,URI="key"\n#EXTINF'),body.replace('#EXT-X-ENDLIST',''),
    body.replace('clip.ts','http://cdn.miguvideo.com/clip.ts'),body.replace('#EXT-X-ENDLIST','#EXTINF:10,\nclip.ts?sig=ORIGINAL\n#EXT-X-ENDLIST')])
    assert.equal(api.clearLeaf(text,base),null);
});

test('a same-document episode clears the old blob and waits for the new programme after preroll',()=>{
  const f=fixture();
  f.start(episode);
  const first=f.video('blob:first');f.live.push(first);
  const original=f.bind(first,[f.graph(episode)]);
  assert.equal(original.id,episode);
  assert.equal(original.page,page);
  f.start(nextEpisode);
  f.selected(episode); // Late success from the previous programme.
  assert.equal(f.bind(first,[f.graph(episode),f.graph(nextEpisode)]),null);
  const advert=f.video('https://cdn.test/ad.mp4',{duration:40.16,videoWidth:1280,videoHeight:720});
  const second=f.video('blob:second');
  f.live.splice(0,1,advert,second);
  assert.equal(f.bind(second,[f.graph(nextEpisode)]),null);
  f.live.shift();
  const next=f.bind(second,[f.graph(episode),f.graph(nextEpisode)]);
  assert.equal(next.id,nextEpisode);
  assert.notEqual(next.revision,original.revision);
  assert.equal(next.page,page);
});

test('only the visible vertical programme with proof of playback, no trial, and a unique leaf is ready',()=>{
  const f=fixture('https://www.miguvideo.com/p/vertical/'+short,'www-player-wrap1');
  const main=f.video('blob:current');f.live.push(main);
  const graph=f.graph(short);
  f.start(nextEpisode);
  assert.equal(f.bind(main,[f.graph(nextEpisode)]),null);
  f.start(short,{trySeeDuration:30});
  assert.equal(f.bind(main,[graph]),null);
  f.start(short);
  f.event('status','video_update'); // The real SDK emits this for every time report.
  assert.equal(f.bind(main,[{...graph,observed:false}]),null);
  assert.equal(f.bind(main,[graph,{...graph,url:'https://different.test/another.m3u8'}]),null);
  assert.equal(f.bind(main,[{...graph,duration:12}]),null);
  assert.equal(f.bind(main,[graph]).manifest,child(short));
  main.mediaKeys={};
  assert.equal(f.bind(main,[graph]),null);
});

test('the observed unspecified size uses decoded dimensions and retains only a previously playing element',()=>{
  const f=fixture('https://www.miguvideo.com/p/vertical/'+short,'www-player-wrap1');
  f.start(short,{mediaWidth:'20',mediaHeight:'0',truncationTime:'-1'});
  const main=f.video('blob:current',{paused:true,videoWidth:854,videoHeight:480});
  f.live.push(main);
  assert.equal(f.bind(main,[f.graph(short)]),null);
  main.paused=false;
  assert.equal(f.bind(main,[f.graph(short)]).width,854);
  main.paused=true;
  assert.equal(f.bind(main,[f.graph(short)]).height,480);
  f.start(short,{mediaWidth:'21',mediaHeight:'0'});
  main.paused=false;
  assert.equal(f.bind(main,[f.graph(short)]),null);
});

test('the sports player accepts a complete selected highlight and retires it on return to the live event',()=>{
  const game='120000588491',f=fixture('https://www.miguvideo.com/p/live/'+game,'sport-live');
  const stream=f.video('blob:paid-live'),clip=f.video('blob:public-highlight');
  function switchMedia(id,playType,whole,info={}){
    f.event('watch_whole',{watchWhole:whole});
    f.event('status','video_ready');
    f.event('type',{contId:id,playType});
    f.selected(id,info);
    f.event('status','playing');
  }
  f.live.push(stream);
  switchMedia(short,'live',false,{trySeeDuration:300});
  assert.equal(f.bind(stream,[f.graph(short)]),null);
  switchMedia(game,'vod',true);
  assert.equal(f.bind(stream,[f.graph(game)]),null);
  switchMedia(episode,'vod',true);
  assert.equal(f.bind(stream,[f.graph(episode)]),null,'The prior live blob cannot become the highlight');
  f.live.splice(0,1,clip);
  f.selected(short); // A late response from the earlier live programme.
  assert.equal(f.bind(clip,[f.graph(short)]),null);
  assert.equal(f.bind(clip,[f.graph(episode,{observed:false})]),null);
  const selected=f.bind(clip,[f.graph(short),f.graph(episode)]);
  assert.equal(selected.id,episode);assert.equal(selected.play_type,'vod');assert.equal(selected.whole,true);
  f.event('watch_whole',{watchWhole:false});
  assert.equal(f.bind(clip,[f.graph(episode)]),null);
  f.event('type',{contId:short,playType:'live'}); f.selected(short);f.event('status','playing');
  assert.equal(f.bind(stream,[f.graph(short)]),null);
});

test('a complete sports highlight can bind the H.264 fallback currently owned by the HLS engine',()=>{
  const f=fixture('https://www.miguvideo.com/p/live/120000588491','sport-live');
  f.event('watch_whole',{watchWhole:true});
  f.event('type',{contId:episode,playType:'vod'});
  f.selected(episode,{url:declared(episode)+'&videocodec=h265'});
  f.event('status','playing');
  const clip=f.video('blob:current',{videoWidth:854,videoHeight:480});
  f.live.push(clip);
  const main=f.graph(episode,{root:root(episode)+'&videocodec=h265'});
  const fallback=f.graph(episode,{root:root(episode).replace('stream.m3u8','fallback.m3u8')+'&videocodec=h264',
    url:child(episode)+'&videocodec=h264'});
  const alternate={...fallback,url:fallback.url.replace('EXACT','OTHER')};
  const engine={media:clip,url:fallback.url,streamController:{fragPlaying:{baseurl:fallback.url}}};
  const actual={playerInfo:{cid:episode,codingType:'H264'},app:{viewMap:{pc_video_view:{video:{hls:engine}}}}};
  assert.equal(f.bind(clip,[main,fallback]),null);
  f.view.wrappedJSObject={miguPlayer:{mPlayer:actual}};
  assert.equal(f.bind(clip,[main,fallback,alternate]).manifest,fallback.url);
  assert.equal(f.bind(clip,[main,fallback]).h264_leaf,fallback.url);
  assert.equal(f.bind(clip,[main,alternate]),null);
  assert.equal(f.bind(clip,[main,{...fallback,observed:false}]),null);
  assert.equal(f.bind(clip,[fallback,{...fallback,root:fallback.root.replace('fallback','other')}]),null);
  engine.streamController.fragPlaying={baseurl:alternate.url};
  assert.equal(f.bind(clip,[main,fallback]),null);
  engine.streamController.fragPlaying={baseurl:fallback.url};
  engine.media=f.video('blob:other');
  assert.equal(f.bind(clip,[main,fallback]),null);
  engine.media=clip;
  clip.mediaKeys={};
  assert.equal(f.bind(clip,[main,fallback]),null);
  delete clip.mediaKeys;
  f.event('watch_whole',{watchWhole:false});
  f.event('type',{contId:episode,playType:'vod'});
  f.selected(episode,{url:declared(episode)+'&videocodec=h265'});
  f.event('status','playing');
  assert.equal(f.bind(clip,[main,fallback]),null);
});

for (const [route, owner] of [['vertical','www-player-wrap1'],['detail','wPlayer']]) {
  test('the visible '+route+' video must own the active H.264 leaf before overriding its HEVC dimensions',()=>{
    const f=fixture('https://www.miguvideo.com/p/'+route+'/'+short,owner);
    const main=f.video('blob:visible',{videoWidth:854,videoHeight:480});
    const preload=f.video('blob:next',{paused:true,currentTime:0,videoWidth:640,videoHeight:480});
    const advert=f.video('https://cdn.example/ad.mp4',{videoWidth:1280,videoHeight:720,duration:65.08});
    f.live.push(main,preload);
    f.start(short,{url:declared(short)+'&videocodec=h265'});
    const original=f.graph(short,{root:root(short)+'&videocodec=h265'});
    const fallback=f.graph(short,{root:root(short).replace('stream.m3u8','fallback.m3u8')+'&videocodec=h264',
      url:child(short)+'&videocodec=h264'});
    const engine={media:preload,url:fallback.url,streamController:{fragPlaying:{baseurl:fallback.url}}};
    f.view.wrappedJSObject={miguPlayer:{mPlayer:{playerInfo:{cid:short,codingType:'H264'},
      app:{viewMap:{pc_video_view:{video:{hls:engine}}}}}}};
    assert.equal(f.bind(main,[original,fallback]),null);
    engine.media=main;
    f.live.push(advert);
    assert.equal(f.bind(main,[original,fallback]),null);
    assert.equal(f.bind(advert,[original,fallback]),null);
    f.live.pop();
    assert.equal(f.bind(main,[original,fallback]).manifest,fallback.url);
    assert.equal(f.bind(main,[original,fallback]).width,854);
    assert.equal(f.bind(preload,[original,fallback]),null);
    engine.streamController.fragPlaying={baseurl:fallback.url.replace('EXACT','OTHER')};
    assert.equal(f.bind(main,[original,fallback]),null);
    engine.streamController.fragPlaying={baseurl:fallback.url};
    f.start(short,{url:declared(short)+'&videocodec=h265',trySeeDuration:20});
    assert.equal(f.bind(main,[original,fallback]),null);
  });
}
