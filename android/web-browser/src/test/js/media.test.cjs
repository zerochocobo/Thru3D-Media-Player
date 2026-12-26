const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const script = fs.readFileSync(path.join(__dirname, '../../main/assets/web-browser/media.js'), 'utf8');
function fixture(count = 1, blob = true, options = {}) {
  const event = () => { const listeners = []; return { addListener(f) { listeners.push(f); }, fire(value) { listeners.forEach(f => f(value)); } }; };
  const port = () => ({ messages: [], onMessage: event(), onDisconnect: event(), postMessage(m) { this.messages.push(JSON.parse(JSON.stringify(m))); }, disconnect() { this.onDisconnect.fire(); } });
  const native = port(), network = port(); const timers = []; const events = {}, observers = [], resourceObservers = [],observedRoots=[];
  const videos = Array.from({ length: count }, (_, i) => ({ currentSrc: blob ? `blob:video-${i}` : 'https://cdn.test/movie.mp4', isConnected: true,
    parentElement: {},
    videoWidth: 3840, videoHeight: 2160, paused: false, ended: false, readyState: 4, currentTime: 3, duration: 100,
    events: {}, closest() { return null; }, addEventListener(name, f) { (this.events[name] ||= []).push(f); },
    emit(name) { (this.events[name] || []).forEach(f => f()); }, pause() { this.paused = true; },
    play() { this.playCalls = (this.playCalls || 0) + 1; if (!options.deferPlay) { this.paused = false; this.emit('play'); } return Promise.resolve(); } }));
  const document = { nodeType: 9, querySelector: selector => selector === 'meta[property="og:type"]' ? (options.pageType ? {content: options.pageType} : null) :
    selector === '#live-player video' && options.biliLive ? videos[0] :
    options.canonical ? {href: options.canonical} : null, querySelectorAll(s) { return s === 'dl8-video' ? options.spatialPlayers || [] : s === 'video' ? videos : s === '*'?options.customHosts||[]:s === 'rbup-video-tv-streaming'?options.shadowHosts||[]:s === 'script:not([src])' ? options.scripts || [] : []; }, fullscreenElement: options.fullscreen === false ? null : videos[0] };
  document.getElementsByTagName = name => document.querySelectorAll(name);
  if(options.siteState)document.defaultView={wrappedJSObject:options.siteState};
  if(options.elementFromPoint)document.elementFromPoint=options.elementFromPoint;
  if (options.biliLive) {
    const video = videos[0];
    video.duration = Infinity;
    video.currentSrc = 'blob:https://live.bilibili.com/current';
    video.seekable = {length: 0};
    video.getVideoPlaybackQuality = () => ({totalVideoFrames: 100});
    document.defaultView = {wrappedJSObject: {
      __NEPTUNE_IS_MY_WAIFU__: {roomInitRes:{code:0,data:{
        room_id:12345,encrypted:false,is_locked:false,is_hidden:false,live_status:1}}},
      livePlayer: {getVideoEl:()=>video,getPlayerInfo:()=>options.biliLive},
    }};
  }
  if(options.tencent||options.niconico||options.tiktok||options.instagram||options.twitch||options.dailymotion){document.body={append(node){node.parentElement=this;}};document.createElement=()=>({style:{},dataset:{},remove(){this.parentElement=null;}});}
  const location = { href: options.page || 'https://page.test/watch' }, clock = {now:Date.now()};
  const context = vm.createContext({ document, location, navigator: { userAgent: 'Fixture' }, URL, Date:class extends Date {static now(){return clock.now;}},
    browser: { runtime: { connectNative: () => native, connect: () => network } }, MutationObserver: class { constructor(callback) { observers.push(callback); } observe(root) {observedRoots.push(root);} disconnect() {} },
    performance: { now: () => 100 }, PerformanceObserver: class {constructor(callback){resourceObservers.push(callback);} observe(){}},
    setTimeout(f) { timers.push(f); }, addEventListener(name, f) { (events[name] ||= []).push(f); } });
  if (options.detachedSpatial) {
    const video = videos.pop();
    context.HTMLVideoElement = class {};
    context.XPCNativeWrapper = value => value;
    Object.setPrototypeOf(video, context.HTMLVideoElement.prototype);
    Object.assign(video, {isConnected:false, ownerDocument:document, nodeType:1, matches:s=>s==='video',
      querySelectorAll:s=>s===':scope > source[src]' ? options.detachedSpatial : []});
    options.spatialPlayers[0].wrappedJSObject = {contentElement:video};
  }
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../../main/assets/web-browser/bilibili.js'), 'utf8'), context);
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../../main/assets/web-browser/plex.js'), 'utf8'), context);
  if(options.tencent)vm.runInContext(fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/tencent.js'),'utf8')+';globalThis.tencent=Thru3DTencent;',context);
  let selectWeibo;
  const playButtons=[];
  let presentationVisible=true;
  if(options.playButtons)context.Thru3DPlayButton={setPresentationVisible:value=>{presentationVisible=value;},visible:()=>true,create:(_,box,site,click)=>{
    const control={box,site,click,host:{dataset:{}}};
    control.interactive=()=>presentationVisible&&control.ready&&!control.host.hidden;
    control.enabled=value=>{control.ready=value;};control.dispose=()=>{control.disposed=true;};
    playButtons.push(control);return control;
  }};
  if (options.weibo) context.Thru3DWeibo = {
    documentPage:()=>true,visible:v=>!!v.visible,
    controls:(_,choose)=>{selectWeibo=choose;return {sync(){}};},
    binding:(v,requests)=>requests.some(r=>r.kind==='file'&&r.url===v.currentSrc) ? {page:v.publicPage||'https://weibo.com/123456/ABCDE',id:'ABCDE',source:v.currentSrc} : null
  };
  if(options.iqiyi)context.Thru3DIqiyi={page:()=>({id:'v_current'}),matches:()=>false,transport:data=>data,fitMediaReport:report=>report,
    observeFeedPlayer:()=>null,playerBox:video=>video.closest?.('#outlayer'),
    capture:()=>({ready:true,id:'v_current',revision:'a1',page:location.href,src:videos[0].currentSrc}),
    binding:(video,data)=>video===videos[0]&&video.currentSrc===data.src?data:null,
    restore:(_,video,data,time,play)=>{video.currentTime=time;if(play)video.play();else video.pause();return true;}};
  if(options.tiktok){
    const v=videos[0],id='6742501081818877190',file='https://related.test/current-file';
    v.currentSrc='blob:https://www.tiktok.com/current';
    v.presented=true;
    v.getBoundingClientRect=()=>({left:100,top:100,right:900,bottom:700,width:800,height:600});
    context.Thru3DTikTok={documentPage:()=>true,page:()=>({id}),declaration:()=>({id}),read:video=>video.presented?{urls:[file]}:null,
      binding:(video,requests)=>video===v&&v.presented&&requests.some(r=>r.url===file)?{id,page:location.href,revision:'a1'}:null};
  }
  if(options.niconico){
    context.innerWidth=1600;context.innerHeight=1000;context.getComputedStyle=()=>({});
    videos[0].currentSrc='blob:https://www.nicovideo.jp/current';
    videos[0].getBoundingClientRect=()=>({left:100,top:100,right:900,bottom:700,width:800,height:600});
    vm.runInContext(fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/niconico.js'),'utf8'),context);
  }
  const navigationEvents = {};
  if (options.twitch || options.mango || options.odysee || options.instagram || options.tiktok || options.iqiyi || options.spatialPlayers) {
    context.window = { navigation: { addEventListener(name, fn) { (navigationEvents[name] ||= []).push(fn); } } };
    context.window.top = options.subframe ? {} : context.window;
    context.innerWidth = 1600; context.innerHeight = 1000;
    if (videos[0]) videos[0].getBoundingClientRect = () => ({left:100,top:100,right:900,bottom:700,width:800,height:600});
    for (const site of ['twitch','mango']) if (options[site]) {
      vm.runInContext(fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/'+site+'.js'),'utf8'),context);
    }
  }
  if (options.instagram) {
    for (const [index, video] of videos.entries()) {
      Object.assign(video, {paused:true,currentSrc:`blob:https://www.instagram.com/${index}`,instagramId:`ReelCode${index}`,
        visible:index===0,top:100,getBoundingClientRect(){return {left:100,top:this.top,width:360,height:640};}});
    }
    const read=video=>video.visible?{id:video.instagramId}:null;
    context.Thru3DInstagram={documentPage:value=>new URL(value).hostname==='www.instagram.com',read,
      binding:(video,requests,url,live)=>read(video)&&!live.some(other=>other!==video&&other.visible)&&
        requests.some(r=>r.url===`https://media.test/${video.instagramId}.mp4`)?{id:video.instagramId,revision:'a1',
          page:new URL(url).pathname==='/reels/'?`https://www.instagram.com/reel/${video.instagramId}/`:url}:null};
  }
  if (options.odysee) {
    document.location = location;
    const video = videos[0], claim = '1' + 'a'.repeat(39);
    const source = 'https://related.test/v6/streams/' + claim + '/abcdef.mp4';
    const owner = {claimId:claim, uri:'lbry://@Public#2/Clip#1', claimValues:{video:{duration:100}},
      isLivestreamClaim:false, isProtectedContent:false};
    Object.assign(video, {
      currentSrc:source, src:source, hasAttribute:name=>name==='src',
      __reactProps$test:{src:source}, parentElement:{__reactProps$test:{children:{props:owner}}},
      load() {
        this.loadCalls = (this.loadCalls || 0) + 1;
        this.currentTime = 0; this.readyState = 0; this.currentSrc = ''; this.error = null;
      },
    });
    for (const asset of ['tiktok','streamable','odysee']) {
      vm.runInContext(fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/'+asset+'.js'),'utf8'),context);
    }
  }
  if(options.dailymotion){
    const video=videos[0],id='x5kesuj',page='https://www.dailymotion.com/video/'+id;
    const source='blob:https://geo.dailymotion.com/current',root='https://related.test/current.m3u8';
    video.currentSrc=source;video.getBoundingClientRect=()=>({left:10,top:10,width:800,height:450});
    context.Thru3DDailymotion={frame:value=>value.startsWith('https://geo.dailymotion.com/player/'),
      documentPage:value=>/^https:\/\/(?:www\.)?dailymotion\.com(?:\/|$)/.test(value||''),
      page:value=>/^https:\/\/www\.dailymotion\.com\/video\/([A-Za-z0-9]+)$/.exec((value||'').split('?',1)[0])?.[1],
      declaration:()=>({id}),read:()=>({id}),binding:(v,requests,doc,live,bodies)=>v===video&&v.currentSrc===source&&
        !live.some(other=>other.advertising)&&requests.some(r=>r.url===root)&&bodies.length===1?{id,page,revision:'a1'}:null};
  }
  if(options.redbull)context.Thru3DRedBull={documentPage:value=>value.startsWith('https://www.redbull.tv/'),read:()=>null,binding:()=>null};
  vm.runInContext(fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/direct-return.js'),'utf8'),context);
  vm.runInContext(fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/spatial-player.js'),'utf8'),context);
  vm.runInContext(script, context);
  const flush = () => { for (let n = 0; timers.length && n < 10; n++) timers.splice(0).forEach(f => f()); };
  const report = () => native.messages.filter(m => m.type === 'media').at(-1)?.videos;
  const capture = (url = 'https://cdn.test/movie.mp4', original_url) => network.onMessage.fire({ type: 'network', page: 'https://page.test/watch',
    candidates: [{ url, original_url, kind: 'file', at: Date.now(), headers: { authorization: 'Bearer synthetic' } }] });
  const addVideo = (values = {}) => {
    const v = {...videos[0], events:{}, nodeType:1, matches:s=>s==='video', querySelectorAll:()=>[], ...values};
    videos.push(v); observers.forEach(f=>f([{addedNodes:[v],removedNodes:[]}])); flush(); return v;
  };
  flush(); return { videos, native, network, capture, flush, report, location, addVideo, clock, selectWeibo, playButtons,tencent:context.tencent,observedRoots,
    navigate(next) { location.href = next; (navigationEvents.currententrychange || []).forEach(f => f()); },
    resources(entries) { resourceObservers.forEach(f=>f({getEntries:()=>entries})); },
    emit(name,value={}) { (events[name] || []).forEach(f=>f(value)); } };
}

test('a declared spatial file follows the player gesture only on its original page', () => {
  const page = 'https://astalavr.com/videos/demo/example';
  const attrs = {src:'https://cdn.test/movie.mp4', type:'video/mp4; codecs="avc1"', format:'STEREO_180_TB'};
  const source = {src:attrs.src, getAttribute:key => attrs[key] || null};
  const player = {getAttribute:() => 'STEREO_360_LR', querySelectorAll:() => [source]};
  const f = fixture(1, false, {page, spatialPlayers:[player], fullscreen:false});
  const current = () => { f.native.onMessage.fire({action:'snapshot'}); return f.report()[0]; };
  assert.equal(current().layout, 'STEREO_180_TB');
  assert.equal(current().spatial_playing, false);
  f.emit('pointerdown', {isTrusted:false, composedPath:()=>[player]});
  assert.equal(current().spatial_playing, false);
  f.emit('pointerdown', {isTrusted:true, composedPath:()=>[player]});
  assert.equal(current().spatial_playing, true);
  const v = f.videos[0];
  v.paused = true; assert.equal(current().spatial_playing, false); v.paused = false;
  v.mediaKeys = {}; assert.equal(current().spatial_playing, false); v.mediaKeys = null;
  v.currentSrc += '?preview'; assert.equal(current().spatial_playing, false); v.currentSrc = source.src;
  attrs.compatibility = '2d'; assert.equal(current().spatial_playing, false); delete attrs.compatibility;
  f.location.href = 'https://astalavr.com/ja/videos/Ab123/%E6%98%A0%E7%94%BB?from=home#t=2';
  assert.equal(current().spatial_playing, false);
  f.emit('pointerdown', {isTrusted:true, composedPath:()=>[player]});
  assert.equal(current().spatial_playing, true);
  f.location.href = 'https://astalavr.com/ja?next=/videos/Ab123/demo';
  assert.equal(current().spatial_playing, false);
  f.location.href = 'https://astalavr.com/'; assert.equal(current().spatial_playing, false);
  f.location.href = page.replace('.com/', '.com.example/'); assert.equal(current().spatial_playing, false);
});

test('a spatial component without a visible video offers its declared HLS for manual playback', () => {
  const page = 'https://astalavr.com/videos/demo/example';
  const attrs = {src:'https://cdn.test/movie.m3u8', type:'application/vnd.apple.mpegurl'};
  const player = {getAttribute:() => 'STEREO_180_LR', querySelectorAll:() => [{src:attrs.src, getAttribute:key => attrs[key] || null}]};
  const f = fixture(0, false, {page, spatialPlayers:[player], fullscreen:false});
  const item = f.report()[0];
  assert.equal(item.source, attrs.src);
  assert.equal(item.layout, 'STEREO_180_LR');
  assert.equal(item.playing, false);
  assert.match(item.id, /^spatial-/);
  attrs.src = 'https://cdn.test/next.m3u8';
  f.native.onMessage.fire({action:'snapshot'});
  assert.notEqual(item.id, f.report()[0].id);
});

function checkSpatialCover(page, pageType) {
  const attrs = {src:'https://cdn.test/movie.mp4', type:'video/mp4'};
  const source = {src:attrs.src, getAttribute:k=>attrs[k] || null};
  let clicks = 0, covered = true;
  const button = {getBoundingClientRect:()=>({left:20,top:20,width:50,height:50}),
    contains:target=>target===button, click:()=>clicks++};
  const player = {getAttribute:()=>'STEREO_180_LR', querySelectorAll:s=>s==='button.dl8-play-button'?[button]:[source]};
  const f = fixture(0, false, {page, pageType, spatialPlayers:[player], elementFromPoint:()=>covered?null:button});
  const prepare = (url=page)=>f.native.onMessage.fire({action:'prepare_spatial', page:url, token:21});
  prepare();
  f.native.onMessage.fire({action:'network_policy',enabled:true}); f.flush();
  prepare();
  assert.equal(clicks, 0);
  covered = false;
  prepare(page+'/other');
  assert.equal(clicks, 0);
  prepare(); prepare();
  assert.equal(clicks, 1);
}

test('one toolbar press initializes only the visible play control on the current spatial cover',
  () => checkSpatialCover('https://astalavr.com/videos/demo/example'));
test('a localized spatial cover accepts the toolbar action',
  () => checkSpatialCover('https://astalavr.com/ja/videos/Ab123/example', 'video.movie'));
test('the toolbar can initialize the same player on an unrelated host without page metadata',
  () => checkSpatialCover('https://other.test/zh-Hant/watch/Ab123'));

test('automatic VR handoff on a marked video page requires one top-level player', () => {
  const attrs = {src:'https://cdn.test/movie.mp4', type:'video/mp4'};
  const player = {getAttribute:()=>'STEREO_180_LR', querySelectorAll:()=>[{src:attrs.src, getAttribute:k=>attrs[k]}]};
  const playing = (page, pageType, extra={}) => fixture(1, false, {page, pageType, spatialPlayers:[player], ...extra}).report()[0].spatial_playing;
  assert.equal(playing('https://astalavr.com/fr-CA/watch/Ab123', 'video.movie'), true);
  assert.equal(playing('https://astalavr.com/ja/videos/trending', 'website'), false);
  assert.equal(playing('https://other.test/watch?id=Ab123', 'video.movie'), true);
  assert.equal(playing('https://other.test/watch', 'video.movie', {subframe:true}), false);
  assert.equal(playing('https://other.test/watch', 'video.movie', {spatialPlayers:[player,player]}), false);
  assert.equal(playing('http://other.test/watch', 'video.movie'), false);
});

test('comparing two movie files requires actual playback in one unprotected blob',()=>{
  const f=fixture(), v=f.videos[0];
  f.native.onMessage.fire({action:'network_policy',enabled:true});f.flush();
  const send=()=>{
    f.network.onMessage.fire({type:'network',page:f.location.href,candidates:['a','b'].map(id=>({url:'https://cdn.test/'+id+'.mp4',at:f.clock.now,kind:'file'}))});
    f.flush();
    return f.report()[0].rendered_blob_files;
  };
  v.played={length:0};assert.equal(send(),false);
  v.played={length:1};assert.equal(send(),true);
  v.emit('encrypted');assert.equal(send(),false);
});

test('generic segment evidence requires one unprotected blob in its current load epoch',()=>{
  const f=fixture(), page=f.location.href;
  f.native.onMessage.fire({action:'network_policy',enabled:true});f.flush();
  const at=f.clock.now;
  const send=()=>{
    f.network.onMessage.fire({type:'network',page,candidates:['a','b'].map(id=>({url:'https://cdn.test/'+id+'.m3u8',at:f.clock.now,kind:'hls'})),
      hls_segments:[{url:'https://cdn.test/0.ts',at:at-60000},{url:'https://cdn.test/1.ts',at}]});f.flush();
  };
  send();assert.deepEqual(f.report()[0].hls_segments,[{url:'https://cdn.test/1.ts',at}]);
  f.clock.now+=1000;f.videos[0].currentSrc='blob:next';f.videos[0].emit('loadstart');send();
  assert.deepEqual(f.report()[0].hls_segments,[]);
  f.videos[0].emit('encrypted');send();assert.equal(f.report()[0].hls_segments,undefined);
  const pair=fixture(2);
  pair.native.onMessage.fire({action:'network_policy',enabled:true});
  pair.network.onMessage.fire({type:'network',page:pair.location.href,
    candidates:['a','b'].map(id=>({url:'https://cdn.test/'+id+'.m3u8',at:pair.clock.now,kind:'hls'})),
    hls_segments:[{url:'https://cdn.test/1.ts',at:pair.clock.now}]});pair.flush();
  assert.equal(pair.report().length,2);
  for(const video of pair.report())assert.equal(video.hls_segments,undefined);
});

test('Delight keeps playing a detached video with the source nodes moved onto it', () => {
  const page = 'https://astalavr.com/videos/demo/example';
  const player = {getAttribute:()=>'STEREO_180_LR', querySelectorAll:()=>[]};
  const sources = ['movie','other-quality'].map(name => {
    const src = 'https://cdn.test/' + name + '.mp4';
    return {src, getAttribute:key=>({src,type:'video/mp4'})[key] || null};
  });
  const f = fixture(1, false, {page, pageType:'video.movie', spatialPlayers:[player], detachedSpatial:sources, fullscreen:false});
  const video = player.wrappedJSObject.contentElement;
  const item = f.report()[0];
  assert.equal(item.spatial_playing, true);
  assert.equal(item.layout, 'STEREO_180_LR');
  f.native.onMessage.fire({action:'pause_media',token:1});
  assert.equal(video.paused, true);
  f.native.onMessage.fire({action:'release_pause_media',token:1,play:false});
  const restore = time=>f.native.onMessage.fire({action:'restore_direct',id:item.id,epoch:item.network_epoch,source:item.source,time,play:false});
  restore(46);
  assert.equal(video.currentTime, 46);
  player.wrappedJSObject.contentElement = null;
  restore(70);
  assert.equal(video.currentTime, 46);
  f.native.onMessage.fire({action:'snapshot'});
  assert.equal(f.report().length, 0);
});

test('only a manifest observed for the current shadow player supplies its stereo layout', () => {
  const page = 'https://astalavr.com/videos/demo/example';
  const attrs = {src:'https://cdn.test/current.m3u8', type:'application/x-mpegURL'};
  const player = {getAttribute:() => 'STEREO_360_TB', closest:() => player,
    querySelectorAll:() => [{src:attrs.src, getAttribute:key => attrs[key] || null}]};
  const f = fixture(1, true, {page, spatialPlayers:[player], fullscreen:false});
  f.videos[0].getRootNode = () => ({host:player});
  f.native.onMessage.fire({action:'network_policy', enabled:true}); f.flush();
  assert.equal(f.report()[0].layout, '');
  f.network.onMessage.fire({type:'network', page, candidates:[{url:attrs.src, kind:'hls', at:f.clock.now, headers:{}}]});
  f.flush();
  assert.equal(f.report()[0].layout, 'STEREO_360_TB');
  assert.equal(f.report()[0].spatial_playing, false);
  f.videos[0].getRootNode = () => ({});
  f.native.onMessage.fire({action:'snapshot'});
  assert.equal(f.report()[0].layout, '');
});

test('Mango autoplay publishes the new observation route before the next periodic report', () => {
  const home='https://www.mgtv.com/b/822501/24669848.html',next='https://www.mgtv.com/b/822501/24661392.html';
  const f=fixture(1,true,{page:home,mango:true,fullscreen:false});
  const context=()=>f.network.messages.filter(message=>message.type==='context').at(-1);
  assert.equal(context().page,home);assert.equal(context().mango,true);
  f.navigate(next);
  assert.equal(context().page,next);assert.equal(context().mango,true);assert.equal(context().reset,true);
});

test('Twitch Clip observation tracks the current history entry before the native button policy arrives', () => {
  const channel = 'https://www.twitch.tv/creator/clips';
  const clip = 'https://www.twitch.tv/creator/clip/CurrentClip';
  const f = fixture(1, false, {page:channel,twitch:true,playButtons:true,fullscreen:false});
  const file = f.videos[0].currentSrc;
  const lastContext = () => f.network.messages.filter(m => m.type === 'context').at(-1);
  const policy = twitch => f.native.onMessage.fire({action:'network_policy',twitch});
  const capture = () => {
    f.network.onMessage.fire({type:'network',page:clip,candidates:[{url:file,kind:'file',at:f.clock.now,headers:{}}],
      twitch:[{id:'CurrentClip',source:file,expected_duration:100,qualities:[2160],revision:'a1'}]});
    f.flush();
  };

  policy(false);
  assert.equal(lastContext().twitch, false);
  f.navigate(clip);
  assert.equal(lastContext().page, clip);
  assert.equal(lastContext().twitch, true);
  capture();
  assert.equal(f.report()[0].twitch_ready, true);
  assert.equal(f.playButtons.length, 0);

  policy(true); f.flush();
  const first = f.playButtons.at(-1);
  first.click(); f.flush();
  assert.equal(f.report()[0].twitch_request, 1);

  f.location.href = channel;
  first.click();
  f.navigate(channel);
  assert.equal(first.disposed, true);
  assert.equal(lastContext().twitch, false);
  f.flush();
  assert.equal(f.report()[0].twitch_ready, false);

  f.navigate(clip); f.flush();
  assert.equal(lastContext().twitch, true);
  assert.equal(f.report()[0].twitch_ready, false);
  capture();
  assert.equal(f.playButtons.length, 1);
  policy(true); f.flush();
  const second = f.playButtons.at(-1);
  assert.notEqual(second, first);
  second.click(); f.flush();
  assert.equal(f.report()[0].twitch_request, 2);
});

test('Twitch retains and restores the selected clip when its list range changes in the same document', () => {
  const clip = 'https://www.twitch.tv/creator/clip/CurrentClip';
  const f = fixture(1, false, {page:clip,twitch:true,fullscreen:false});
  const video = f.videos[0];
  const report = () => f.native.messages.filter(m => m.type === 'media').at(-1);
  const command = message => { f.native.onMessage.fire(message); f.flush(); };
  f.network.onMessage.fire({type:'network',page:clip,
    candidates:[{url:video.currentSrc,kind:'file',at:f.clock.now,headers:{}}],
    twitch:[{id:'CurrentClip',source:video.currentSrc,expected_duration:100,qualities:[2160],revision:'a1'}]});
  f.flush();
  const selected = report().videos[0];
  assert.equal(selected.twitch_ready, true);

  command({action:'pause_media',token:4});
  command({action:'suspend',keep_pause:true,pause_token:4});
  f.navigate(clip+'?range=7d'); f.flush();
  assert.equal(report().pause_token, 4);
  assert.equal(report().videos[0].twitch.revision, selected.twitch.revision);
  assert.equal(report().videos[0].twitch.page, clip+'?range=7d');

  command({action:'resume'});
  assert.equal(report().pause_held, true);
  command({action:'release_pause_media',token:4,play:false});
  const restore = {action:'restore_twitch',page:clip,id:String(selected.id),epoch:selected.network_epoch,
    revision:selected.twitch.revision,time:19,play:false};
  command({...restore,revision:'stale'});
  assert.equal(video.currentTime, 3);
  command({...restore,page:clip+'?quality=source'});
  assert.equal(video.currentTime, 3);
  command(restore);
  assert.equal(video.currentTime, 19);
  assert.equal(video.paused, true);

  command({action:'pause_media',token:5});
  f.navigate(clip+'?range=7d&quality=source'); f.flush();
  assert.equal(report().pause_token, 0);
  assert.equal(report().videos[0].twitch_ready, false);
});

test('Bilibili Live binds the declared rendition, retires the old click after a tier change and keeps the paused room clock', () => {
  const page = 'https://live.bilibili.com/12345';
  const cdn = 'https://test.bilivideo.com/live.m3u8';
  const info = {playurl:cdn+'?first=1',quality:400,hdrType:0,eotf:0,liveStatus:1};
  const f = fixture(1, true, {page, biliLive:info, playButtons:true, fullscreen:false});
  const v = f.videos[0];
  const request = url => ({url,kind:'hls',at:f.clock.now,headers:{'user-agent':'fixture'}});
  const network = (...candidates) => { f.network.onMessage.fire({type:'network',page,candidates}); f.flush(); };
  network(request(cdn+'?other=1'));
  assert.equal(f.report()[0].bilibili_ready, false);
  f.native.onMessage.fire({action:'network_policy',bilibili:true});
  const child = 'https://child.smtcdns.net/live.m3u8?child=1';
  const master = {...request(info.playurl),live_child:child,headers:{'user-agent':'master'}};
  network(master, request(cdn+'?other=1'));
  assert.equal(f.report()[0].bilibili_ready, false);
  network(master, request(child));
  assert.equal(f.report()[0].bilibili_ready, false);
  network(master, {...request(child),live_leaf:true}, request(cdn+'?other=1'));
  assert.equal(f.report()[0].network.length, 2);
  assert.equal(f.report()[0].network[0].url, child);
  assert.equal(f.report()[0].network[0].headers['user-agent'],'fixture');
  assert.equal(f.report()[0].bilibili_live.quality, 400);
  const old = f.playButtons.at(-1);
  old.click(); f.flush();
  assert.equal(f.report()[0].bilibili_request, 1);
  const option = {textContent:'720P 超清', classList:{contains:()=>false}, closest:()=>null};
  f.emit('click',{isTrusted:true,target:{closest:()=>option}});
  assert.equal(f.report()[0].bilibili_ready, false);
  assert.equal(f.report()[0].bilibili_request, 0);
  info.quality = 250; info.playurl = cdn+'?second=1';
  old.click(); f.flush();
  assert.equal(f.report()[0].bilibili_request, 0);
  network(request(info.playurl));
  assert.equal(f.report()[0].bilibili_ready, false);
  v.videoWidth = 1280; v.videoHeight = 720; v.emit('resize'); f.flush();
  f.playButtons.at(-1).click(); f.flush();
  const current = f.report()[0];
  assert.equal(current.bilibili_live.quality, 250);
  assert.equal(current.bilibili_request, 2);
  f.native.onMessage.fire({action:'pause_media',token:42,playing_ids:[String(current.id)]});
  f.native.onMessage.fire({action:'suspend',keep_pause:true,pause_token:42});
  f.native.onMessage.fire({action:'resume'});
  f.native.onMessage.fire({action:'release_pause_media',token:42});
  f.native.onMessage.fire({action:'restore_bilibili_live',id:String(current.id),epoch:current.network_epoch,
    revision:current.bilibili_live.revision,source:v.currentSrc,room:'12345',page,time:9000});
  v.play(); f.flush();
  assert.equal(v.paused, true);
  assert.equal(v.currentTime, 3);
});

test('Bilibili Live binds a seamless switch to its newly observed stream and tier when the SDK keeps the initial URL', () => {
  const page = 'https://live.bilibili.com/12345';
  const initial = 'https://first.bilivideo.com/live/live_hd/index.m3u8?qn=400';
  const current = 'https://second.bilivideo.com/live/live_sd/index.m3u8?qn=250&sign=current';
  const info = {playurl:initial,streamName:'live_hd',quality:400,hdrType:0,eotf:0,liveStatus:1};
  const f = fixture(1, true, {page,biliLive:info,playButtons:true,fullscreen:false});
  const v = f.videos[0];
  v.videoWidth = 1920;
  v.videoHeight = 1080;
  f.native.onMessage.fire({action:'network_policy',bilibili:true});
  const observe = (url, at=f.clock.now) => ({url,at,kind:'hls',live_leaf:true,headers:{'user-agent':'fixture'}});
  const network = (...candidates) => { f.network.onMessage.fire({type:'network',page,candidates}); f.flush(); };
  const old = observe(initial);
  const prefetched = observe(current+'-prefetch');
  network(old,prefetched);
  const previous = f.report()[0];
  f.clock.now += 10;
  const switchAt = f.clock.now;
  const option = {textContent:'720P 超清',classList:{contains:()=>false},closest:()=>null};
  f.emit('click',{isTrusted:true,target:{closest:()=>option}});
  info.quality = 250;
  info.streamName = 'live_sd';
  f.clock.now += 10;
  const request = observe(current);
  network(old,prefetched,request);
  assert.equal(f.report()[0].bilibili_ready,false,'The decoded frame is still 1080P');
  f.clock.now += 10;
  v.videoWidth = 1280;
  v.videoHeight = 720;
  v.emit('resize');
  const wrongStream = observe(current.replace('live_sd/','live_sd_other/'));
  const wrongTier = observe(current.replace('qn=250','qn=400'));
  network(prefetched,observe(initial),wrongStream,wrongTier,{...request,live_leaf:false});
  assert.equal(f.report()[0].bilibili_ready,false);
  network(prefetched,wrongStream,request,observe(current+'-another'));
  assert.equal(f.report()[0].bilibili_ready,false,'Ambiguous matching renditions remain unready');
  network(prefetched,observe(initial),wrongStream,wrongTier,request);
  f.playButtons.at(-1).click();
  f.flush();
  const selected = f.report()[0];
  assert.equal(selected.id,previous.id);
  assert.equal(selected.network_epoch,previous.network_epoch);
  assert.equal(selected.bilibili_live.url,current);
  assert.equal(selected.bilibili_live.stream,'live_sd');
  assert.equal(selected.bilibili_live.switch_at,switchAt);
  assert.equal(selected.bilibili_request,1);
});

test('direct file return seeks only its original live element and media epoch',()=>{
  const f=fixture(1,false),video=f.videos[0],current=f.report()[0];
  const command={action:'restore_direct',id:String(current.id),epoch:current.network_epoch,source:video.currentSrc,time:42,play:false};
  f.native.onMessage.fire(command);
  assert.equal(video.currentTime,42);assert.equal(video.paused,true);
  video.play();assert.equal(video.paused,true,'Seek-completion autoplay stays paused on return');
  f.emit('pointerdown',{isTrusted:true,composedPath:()=>[video]});video.play();assert.equal(video.paused,false,'A real video gesture can resume playback');
  video.currentTime=5;
  for(const change of [{epoch:command.epoch+1},{source:'https://cdn.test/other.mp4'},{id:'another'},{time:-1}]){
    f.native.onMessage.fire({...command,...change});assert.equal(video.currentTime,5);
  }
  video.mediaKeys={};f.native.onMessage.fire(command);assert.equal(video.currentTime,5);
  video.mediaKeys=null;video.isConnected=false;f.native.onMessage.fire(command);assert.equal(video.currentTime,5);
});

test('direct return survives tab suspension, holds delayed autoplay and rejects unrelated gestures',()=>{
  const f=fixture(1,false),video=f.videos[0],current=f.report()[0];
  const restore={action:'restore_direct',id:String(current.id),epoch:current.network_epoch,source:video.currentSrc,time:42,play:false};
  f.native.onMessage.fire(restore);f.native.onMessage.fire({action:'suspend'});f.native.onMessage.fire({action:'resume'});
  f.clock.now+=60000;video.play();assert(video.paused,'Returning later still requires user playback intent');
  f.emit('pointerdown',{isTrusted:true,composedPath:()=>[{}]});video.play();assert(video.paused);
  f.emit('keydown',{isTrusted:true,composedPath:()=>[video]});video.play();assert.equal(video.paused,false);
  f.native.onMessage.fire(restore);f.native.onMessage.fire({action:'pause_media',token:9,playing_ids:['1']});
  f.emit('pointerdown',{isTrusted:true,composedPath:()=>[video]});video.play();assert(video.paused,'A fresh native hold cannot be released by a page gesture');
});

test('a correlated snapshot reads the suspended pause lease without activating or releasing it',()=>{
  const f=fixture(1,false);
  f.native.onMessage.fire({action:'pause_media',token:9,playing_ids:['1']});
  f.native.onMessage.fire({action:'suspend',keep_pause:true,pause_token:9});
  f.native.onMessage.fire({action:'snapshot',snapshot_request:'probe_123'});
  const report=f.native.messages.at(-1);
  assert.equal(report.snapshot_request,'probe_123');assert.equal(report.suspended,true);
  assert.equal(report.pause_token,9);assert.equal(report.pause_held,true);assert(f.videos[0].paused);
  f.native.onMessage.fire({action:'snapshot',snapshot_request:'invalid request'});assert.equal(f.native.messages.at(-1).snapshot_request,undefined);
});

test('Red Bull discovers a root attached after all initial scans from an existing snapshot',()=>{
  const host={isConnected:true,shadowRoot:null},f=fixture(1,true,{redbull:true,page:'https://www.redbull.tv/en_US/',shadowHosts:[host]});
  const late={...f.videos[0],events:{},videoWidth:1280,videoHeight:720},root={nodeType:11,querySelectorAll:s=>s==='video'?[late]:[]};
  host.shadowRoot=root;f.native.onMessage.fire({action:'snapshot'});f.flush();
  assert.equal(f.report().filter(v=>v.width===1280).length,1);
  f.native.onMessage.fire({action:'snapshot'});f.flush();
  assert.equal(f.observedRoots.filter(v=>v===root).length,1);
});

test('late Red Bull discovery waits while suspended and resumes without a new page or pointer',()=>{
  const host={isConnected:true,shadowRoot:null},f=fixture(1,true,{redbull:true,page:'https://www.redbull.tv/en_US/',shadowHosts:[host]});
  f.native.onMessage.fire({action:'suspend'});f.flush();
  const late={...f.videos[0],events:{},videoWidth:1280,videoHeight:720},root={nodeType:11,querySelectorAll:s=>s==='video'?[late]:[]};host.shadowRoot=root;
  f.native.onMessage.fire({action:'snapshot'});f.flush();assert.equal(f.observedRoots.includes(root),false);
  f.native.onMessage.fire({action:'resume'});f.flush();assert.equal(f.observedRoots.includes(root),true);
});

test('unrelated documents do not observe a Red Bull-shaped host',()=>{
  const root={nodeType:11,querySelectorAll:()=>[]},host={isConnected:true,shadowRoot:root};
  const f=fixture(1,true,{redbull:true,page:'https://other.test/',shadowHosts:[host]});
  f.native.onMessage.fire({action:'snapshot'});f.flush();assert.equal(f.observedRoots.includes(root),false);
});

test('existing custom-element discovery still publishes video from a closed shadow root',()=>{
  const video={currentSrc:'blob:closed',isConnected:true,videoWidth:1280,videoHeight:720,duration:120,currentTime:5,readyState:4,paused:true,
    addEventListener(){},closest(){return null;},getBoundingClientRect:()=>({left:10,top:10,right:810,bottom:460,width:800,height:450})};
  const root={nodeType:11,querySelectorAll:s=>s==='video'?[video]:[]},host={localName:'archive-player',openOrClosedShadowRoot:root};
  const f=fixture(0,true,{customHosts:[host],fullscreen:false});
  assert.equal(f.report().filter(v=>v.width===1280&&v.duration===120).length,1);
  assert.equal(f.observedRoots.filter(v=>v===root).length,1);
});

function dailymotionFixture(owner='https://www.dailymotion.com/video/x5kesuj'){
  const f=fixture(1,true,{page:'https://geo.dailymotion.com/player/official.html',dailymotion:true,playButtons:true,fullscreen:false});
  f.native.onMessage.fire({action:'network_policy',dailymotion:true,dailymotion_owner:owner});
  f.network.onMessage.fire({type:'network',page:f.location.href,dailymotion_bodies:[{}],candidates:[{url:'https://related.test/current.m3u8',kind:'hls',at:Date.now()}]});f.flush();return f;
}
test('presentation messages hide only page actions and preserve capture, readiness, epoch and playback',()=>{
  const f=dailymotionFixture(),button=f.playButtons.find(b=>b.site==='dailymotion');
  const before=JSON.stringify(f.report()),requests=f.network.messages.length,video=f.videos[0];
  const playing=video.paused,source=video.currentSrc;
  f.native.onMessage.fire({action:'page_beta_visibility',visible:false});f.flush();
  assert.equal(button.interactive(),false);
  const click={isTrusted:true,composedPath:()=>[button.host],preventDefault(){throw Error('hidden action intercepted page');},stopImmediatePropagation(){throw Error('hidden action intercepted page');}};
  f.emit('click',click);f.flush();
  assert.equal(JSON.stringify(f.report()),before);assert.equal(f.network.messages.length,requests);
  assert.equal(video.paused,playing);assert.equal(video.currentSrc,source);
  f.native.onMessage.fire({action:'page_beta_visibility',visible:true});f.flush();
  assert.equal(button.interactive(),true);assert.equal(JSON.stringify(f.report()),before);
  f.emit('click',{...click,preventDefault(){},stopImmediatePropagation(){}});f.flush();
  assert.equal(f.report()[0].dailymotion_request,1);
});

test('Dailymotion hosted action binds the native parent and accepts only a real click on the current video',()=>{
  const f=dailymotionFixture(),button=f.playButtons.find(b=>b.site==='dailymotion');assert.ok(button?.ready);
  assert.equal(f.report()[0].dailymotion_ready,true);
  const click={composedPath:()=>[button.host],preventDefault(){},stopImmediatePropagation(){}};
  f.emit('click',{...click,isTrusted:false});f.flush();assert.equal(f.report()[0].dailymotion_request,0);
  f.emit('click',{...click,isTrusted:true});f.flush();assert.equal(f.report()[0].dailymotion_request,1);
  f.videos[0].currentSrc='blob:https://geo.dailymotion.com/replacement';f.videos[0].emit('loadstart');f.flush();
  assert.equal(f.report()[0].dailymotion_ready,false);assert.equal(f.report()[0].dailymotion_request,0);
  const other=dailymotionFixture('https://www.dailymotion.com/video/another');
  assert.equal(other.report()[0].dailymotion_ready,false);assert.equal(other.playButtons.length,0);
});
test('a homepage-preloaded Dailymotion frame observes early media but exposes no Beta until the native parent ID matches',()=>{
  const f=dailymotionFixture('https://www.dailymotion.com/');assert.equal(f.report()[0].dailymotion_ready,false);assert.equal(f.playButtons.length,0);
  assert.equal(f.network.messages[0].dailymotion,true);
  f.native.onMessage.fire({action:'network_policy',dailymotion:true,dailymotion_owner:'https://www.dailymotion.com/video/x5kesuj'});f.flush();
  assert.equal(f.report()[0].dailymotion_ready,true);assert.ok(f.playButtons.find(b=>b.site==='dailymotion')?.ready);
  f.native.onMessage.fire({action:'network_policy',dailymotion:true,dailymotion_owner:'https://www.dailymotion.com/video/another'});f.flush();
  assert.equal(f.report()[0].dailymotion_ready,false);
});
test('Dailymotion needs a new click after the parent visits another video and comes back',()=>{
  const f=dailymotionFixture(),original='https://www.dailymotion.com/video/x5kesuj';
  const parent=owner=>{f.native.onMessage.fire({action:'network_policy',dailymotion:true,dailymotion_owner:owner});f.flush();};
  f.playButtons.at(-1).click();f.flush();
  assert.equal(f.report()[0].dailymotion_request,1);
  parent(original+'?tracking=kept');
  assert.equal(f.report()[0].dailymotion_request,1);
  parent('https://www.dailymotion.com/video/another');
  assert.equal(f.report()[0].dailymotion_ready,false);
  parent(original);
  assert.equal(f.report()[0].dailymotion_ready,true);
  assert.equal(f.report()[0].dailymotion_request,0);
  f.playButtons.at(-1).click();f.flush();
  assert.equal(f.report()[0].dailymotion_request,2);
});

test('Dailymotion does not carry a Beta click through a newly visible advert',()=>{
  for (const advertBeforeClick of [true,false]) {
    const f=dailymotionFixture(), advert=f.addVideo({ended:true,advertising:true});
    advert.ended=!advertBeforeClick;
    f.playButtons.at(-1).click();
    advert.ended=false;advert.emit('playing');f.flush();
    assert.equal(f.report()[0].dailymotion_ready,false);
    advert.ended=true;advert.emit('ended');f.flush();
    assert.equal(f.report()[0].dailymotion_ready,true);
    assert.equal(f.report()[0].dailymotion_request,0);
    f.playButtons.at(-1).click();f.flush();
    assert.equal(f.report()[0].dailymotion_request,advertBeforeClick?1:2);
  }
});

test('Dailymotion return rejects stale identity and preserves the paused position until a real page gesture',()=>{
  const f=dailymotionFixture(),v=f.videos[0],message={action:'restore_dailymotion',id:'1',epoch:1,page:'https://www.dailymotion.com/video/x5kesuj',revision:'a1',time:50,play:false};
  for(const change of [{revision:'stale'},{epoch:2},{page:'https://www.dailymotion.com/video/another'}]){
    f.native.onMessage.fire({...message,...change});assert.equal(v.currentTime,3);
  }
  f.native.onMessage.fire(message);assert.equal(v.currentTime,50);assert.equal(v.paused,true);
  v.play();assert.equal(v.paused,true);f.emit('pointerdown',{isTrusted:false});v.play();assert.equal(v.paused,true);
  f.emit('pointerdown',{isTrusted:true});v.play();assert.equal(v.paused,false);
});

function niconicoFixture(){
  const f=fixture(1,true,{page:'https://www.nicovideo.jp/watch/sm9',niconico:true,playButtons:true,fullscreen:false});
  const root='https://related.test/root.m3u8',video='https://related.test/video.m3u8',audio='https://related.test/audio.m3u8';
  const data={id:'sm9',root,revision:'a1',variants:[{video,audio,width:3840,height:2160,duration:100,audio_duration:100,resources:[],vcodec:'avc1.640033',acodec:'mp4a.40.2'}]};
  f.native.onMessage.fire({action:'network_policy',niconico:true});
  f.network.onMessage.fire({type:'network',page:f.location.href,niconico:[data],candidates:[root,video,audio].map(url=>({url,kind:'hls',at:Date.now()}))});f.flush();return f;
}
test('Niconico real action requires a trusted click and revalidates a replaced blob before handoff',()=>{
  const f=niconicoFixture(),button=f.playButtons.find(b=>b.site==='niconico');assert.ok(button.ready);assert.equal(f.report()[0].niconico_ready,true);
  const click={composedPath:()=>[button.host],preventDefault(){},stopImmediatePropagation(){}};
  f.emit('click',{...click,isTrusted:false});f.flush();assert.equal(f.report()[0].niconico_request,0);
  f.emit('click',{...click,isTrusted:true});f.flush();assert.equal(f.report()[0].niconico_request,1);
  f.videos[0].currentSrc='blob:https://www.nicovideo.jp/replacement';f.videos[0].emit('loadstart');f.flush();assert.equal(f.report()[0].niconico_request,0);
});
test('Niconico paused return rejects old revisions and holds delayed site autoplay only until real user input',()=>{
  const f=niconicoFixture(),v=f.videos[0],message={action:'restore_niconico',id:'1',epoch:1,page:f.location.href,revision:'a1',time:50,play:false};
  f.native.onMessage.fire({...message,revision:'obsolete'});assert.equal(v.currentTime,3);
  f.native.onMessage.fire(message);assert.equal(v.currentTime,50);assert.equal(v.paused,true);
  v.play();assert.equal(v.paused,true);f.emit('pointerdown',{isTrusted:false});v.play();assert.equal(v.paused,true);
  f.emit('pointerdown',{isTrusted:true});v.play();assert.equal(v.paused,false);
});

function instagramFixture() {
  const page='https://www.instagram.com/reels/';
  const f=fixture(2,true,{page,instagram:true,playButtons:true,fullscreen:false});
  const capture=(address=page)=>{
    f.network.onMessage.fire({type:'network',page:address,candidates:f.videos.map(video=>({kind:'file',
      url:`https://media.test/${video.instagramId}.mp4`,at:f.clock.now}))});
    f.flush();
  };
  f.native.onMessage.fire({action:'network_policy',instagram:true});
  capture();
  return {...f,page,capture};
}

test('Instagram overlay follows a paused Reel and switches cards when only the viewport scrolls',()=>{
  const f=instagramFixture(), [first,second]=f.videos;
  const old=f.playButtons.at(-1);
  assert.equal(old.box.style.top,'100px');
  first.top=55;
  f.emit('scroll');f.flush();
  assert.equal(old.box.style.top,'55px');

  first.visible=false;second.visible=true;
  f.emit('scroll');f.flush();
  assert.equal(old.disposed,true);
  assert.match(f.playButtons.at(-1).host.dataset.thru3dInstagramPage,/ReelCode1/);
  f.playButtons.at(-1).click();f.flush();
  assert.equal(f.report()[0].instagram_request,0);
  assert.equal(f.report()[1].instagram_request,1);
});

test('Instagram retires the previous card as soon as a same-document Reel route changes',()=>{
  const f=instagramFixture(), [first,second]=f.videos;
  const old=f.playButtons.at(-1), detail='https://www.instagram.com/reel/ReelCode1/';
  old.click();f.flush();
  assert.equal(f.report()[0].instagram_request,1);
  first.visible=false;second.visible=true;
  f.navigate(detail);
  assert.equal(f.network.messages.filter(m=>m.type==='context').at(-1).page,detail);
  assert.equal(old.disposed,true);
  f.flush();
  assert.equal(f.report()[1].instagram_ready,false);
  f.capture(detail);
  assert.equal(f.report()[1].instagram_ready,true);
  assert.equal(f.report()[1].instagram_request,0);
  f.playButtons.at(-1).click();f.flush();
  assert.equal(f.report()[1].instagram_request,2);
});

test('Instagram ignores a click on an overlay whose Reel already left the viewport',()=>{
  const f=instagramFixture(), [first,second]=f.videos;
  const old=f.playButtons.at(-1);
  first.visible=false;second.visible=true;
  old.click();
  f.emit('scroll');f.flush();
  first.visible=true;second.visible=false;
  f.emit('scroll');f.flush();
  assert.equal(f.report()[0].instagram_ready,true);
  assert.equal(f.report()[0].instagram_request,0);
});

function tiktokFixture() {
  const page='https://www.tiktok.com/explore';
  const f=fixture(1,true,{page,tiktok:true,playButtons:true,fullscreen:false});
  f.native.onMessage.fire({action:'network_policy',tiktok:true});
  f.network.onMessage.fire({type:'network',page,candidates:[{kind:'file',url:'https://related.test/current-file',at:f.clock.now}]});
  f.flush();
  assert.equal(f.report()[0].tiktok_ready,true);
  return f;
}

test('TikTok ignores a click on the old overlay before the next report catches a viewport change',()=>{
  const f=tiktokFixture(),video=f.videos[0];
  video.presented=false;
  f.playButtons.at(-1).click();
  video.presented=true;
  f.flush();
  assert.equal(f.report()[0].tiktok_request,0);
  f.playButtons.at(-1).click();f.flush();
  assert.equal(f.report()[0].tiktok_request,1);
});

test('TikTok retires a click after the viewport loses the target and when the document route changes',()=>{
  const f=tiktokFixture(),video=f.videos[0],old=f.playButtons.at(-1);
  old.click();f.flush();
  assert.equal(f.report()[0].tiktok_request,1);
  video.presented=false;
  f.emit('scroll');f.flush();
  assert.equal(f.report()[0].tiktok_ready,false);
  assert.ok(old.disposed);
  video.presented=true;
  f.emit('resize');f.flush();
  assert.equal(f.report()[0].tiktok_ready,true);
  assert.equal(f.report()[0].tiktok_request,0);
  const current=f.playButtons.at(-1),next='https://www.tiktok.com/@test/video/6742501081818877190';
  f.navigate(next);
  assert.ok(current.disposed);
  assert.equal(f.network.messages.filter(m=>m.type==='context').at(-1).page,next);
  f.flush();
  assert.equal(f.report()[0].tiktok_ready,false);
});

test('TikTok paused return verifies revision, resists delayed autoplay and releases for a user or changed source',()=>{
  const make=()=>{
    const f=fixture(1,true,{page:'https://www.tiktok.com/@test/video/6742501081818877190',tiktok:true,playButtons:true,fullscreen:false});
    f.native.onMessage.fire({action:'network_policy',tiktok:true});
    f.network.onMessage.fire({type:'network',page:f.location.href,candidates:[{kind:'file',url:'https://related.test/current-file',at:Date.now()}]});f.flush();return f;
  };
  const message={action:'restore_tiktok',id:'1',epoch:1,page:'https://www.tiktok.com/@test/video/6742501081818877190',revision:'a1',time:50,play:false};
  const f=make(),v=f.videos[0];
  f.native.onMessage.fire({...message,revision:'old'});assert.equal(v.currentTime,3);
  f.native.onMessage.fire(message);assert.equal(v.currentTime,50);assert(v.paused);
  v.play();assert(v.paused);f.emit('pointerdown',{isTrusted:false});v.play();assert(v.paused);
  f.emit('pointerdown',{isTrusted:true});v.play();assert.equal(v.paused,false);
  const g=make();g.native.onMessage.fire(message);g.videos[0].currentSrc='blob:https://www.tiktok.com/replacement';
  g.videos[0].play();assert.equal(g.videos[0].paused,false);
});

function odyseeReturnFixture() {
  const page = 'https://odysee.com/@Public:2/Clip:1';
  const f = fixture(1,false,{page,odysee:true}), video = f.videos[0];
  f.network.onMessage.fire({type:'network',page,candidates:[{kind:'file',url:video.src,at:f.clock.now}]});
  f.flush();
  const item = f.report()[0];
  assert.equal(item.odysee.binding,'rendered_file');
  const command = {action:'restore_odysee',id:String(item.id),epoch:item.network_epoch,page,
    revision:item.odysee.revision,time:40,play:false};
  return {f,video,command};
}

test('Odysee retries a failed decoder once on the same file and restores a new media epoch paused',()=>{
  const {f,video,command} = odyseeReturnFixture();
  video.error = {code:3};
  f.native.onMessage.fire(command);
  assert.equal(video.loadCalls,1);
  assert.equal(video.currentTime,0);
  video.currentSrc = video.src;
  video.emit('loadstart');
  video.readyState = 1;
  video.emit('loadedmetadata');
  assert.equal(video.currentTime,40);
  video.play();
  assert.equal(video.paused,true,'Automatic site playback remains paused after the reload');
  video.readyState = 4;
  video.emit('seeked');
  f.flush();
  assert.ok(f.report()[0].network_epoch > command.epoch);
  assert.equal(f.report()[0].odysee.revision,command.revision);
  f.native.onMessage.fire({...command,time:55});
  assert.equal(video.currentTime,40,'The old media selection cannot seek the reopened element');
  assert.equal(video.loadCalls,1);
  f.emit('pointerdown',{isTrusted:true});
  video.play();
  assert.equal(video.paused,false);
});

test('Odysee aborts a decoder reload return on navigation, another source, protection or another load',()=>{
  for (const change of [
    ({f,command})=>{f.navigate(command.page.replace('Clip','Other'));f.navigate(command.page);},
    ({video})=>{video.currentSrc += '?other=1';},
    ({video})=>{video.parentElement.__reactProps$test.children.props.isProtectedContent = true;},
    ({video})=>{video.mediaKeys = {};},
    ({video})=>video.emit('loadstart'),
    ({f})=>f.emit('keydown',{isTrusted:true}),
  ]) {
    const state = odyseeReturnFixture(), {f,video,command} = state;
    video.error = {code:3};
    f.native.onMessage.fire(command);
    video.currentSrc = video.src;
    video.emit('loadstart');
    change(state);
    video.readyState = 1;
    video.emit('loadedmetadata');
    assert.equal(video.currentTime,0);
    assert.equal(video.loadCalls,1);
  }
});

test('Odysee healthy return seeks directly and preserves pause for the rendered declaration',()=>{
  const {f,video,command} = odyseeReturnFixture();
  f.native.onMessage.fire(command);
  assert.equal(video.loadCalls,undefined);
  assert.equal(video.currentTime,40);
  video.play();
  assert.equal(video.paused,true);
});

test('retained suspension preserves the exact pause lease and failure restores original playing videos', async()=>{
  const f=fixture(2);f.videos[1].pause();
  f.native.onMessage.fire({action:'pause_media',token:91,playing_ids:['1']});
  f.native.onMessage.fire({action:'suspend',keep_pause:true,pause_token:91});
  assert.equal(f.native.messages.at(-1).pause_token,91);
  assert.equal(f.native.messages.at(-1).suspended,true,'The native start barrier can observe actual content suspension');
  assert(f.videos.every(v=>v.paused));
  f.native.onMessage.fire({action:'release_pause_media',token:90,play:true});
  assert.equal(f.native.messages.at(-1).pause_token,91,'An old return cannot release this lease');
  f.native.onMessage.fire({action:'resume'});
  assert.equal(f.native.messages.at(-1).suspended,false);
  f.native.onMessage.fire({action:'release_pause_media',token:91,play:true});
  await Promise.resolve();
  assert.equal(f.videos[0].playCalls,1);
  assert.equal(f.videos[1].playCalls,undefined,'An originally paused neighbour stays paused');
  assert.equal(f.native.messages.at(-1).pause_token,0);
});

test('ordinary or stale-token suspension never retains a pause lease',()=>{
  for(const message of [{action:'suspend'},{action:'suspend',keep_pause:true,pause_token:90}]){
    const f=fixture();f.native.onMessage.fire({action:'pause_media',token:91,playing_ids:['1']});
    f.native.onMessage.fire(message);
    assert.equal(f.native.messages.at(-1).pause_token,0);
  }
});

test('iQIYI paused return survives delayed SDK autoplay but yields to real user input and replacements',()=>{
  const make=()=>{const f=fixture(2,true,{page:'https://www.iqiyi.com/v_current.html',iqiyi:true});
    f.native.onMessage.fire({action:'restore_iqiyi',id:'1',epoch:1,page:f.location.href,revision:'a1',time:50,play:false});return f;};
  const f=make(),v=f.videos[0];assert.equal(v.currentTime,50);assert(v.paused);
  v.play();assert(v.paused,'SDK autoplay during seek must preserve the paused return');
  v.paused=false;v.emit('playing');assert(v.paused);
  f.videos[1].play();assert.equal(f.videos[1].paused,false,'An unrelated preview is not held');
  f.emit('pointerdown',{isTrusted:false});v.play();assert(v.paused);
  f.emit('pointerdown',{isTrusted:true});v.play();assert.equal(v.paused,false,'Normal page play remains available');
  for(const mutate of [f=>{f.clock.now+=30001;},f=>{f.location.href+='?next';},f=>{f.videos[0].currentSrc='blob:replacement';},f=>{f.videos[0].emit('loadstart');}]){
    const g=make();mutate(g);g.videos[0].play();assert.equal(g.videos[0].paused,false,'Stale return intent cannot hold a replacement');
  }
});

test('Tencent player button selects its exact main stream, survives pause and retires on replacement',()=>{
  const page='https://v.qq.com/x/page/q326831cny0.html',source='https://new-related.test/opaque.mp4?token=synthetic';
  const f=fixture(2,false,{page,tencent:true,playButtons:true,fullscreen:false}),v=f.videos[0],box={getBoundingClientRect:()=>({left:0,top:0,width:600,height:400})};
  Object.assign(v,{currentSrc:source,videoWidth:1280,videoHeight:720,duration:216,closest:s=>['#main-player .txp_videos_container','#main-player'].includes(s)?box:null});
  assert.equal(f.network.messages[0].tencent,true,'The initial context observes metadata before asynchronous Android policy');
  v.emit('loadstart');
  const data=f.tencent.normalize({code:0,preview:216,vl:{vi:[{vid:'q326831cny0',enc:'0',drm:0,isprevid:0,vw:1280,vh:720,td:216,fn:'opaque.mp4',ul:{ui:[]}}]}});
  f.network.onMessage.fire({type:'network',page,tencent:[data],candidates:[{url:source,kind:'file',at:f.clock.now}]});f.flush();
  f.native.onMessage.fire({action:'network_policy',tencent:true});f.flush();
  const main=f.report().find(i=>i.tencent_ready);assert(main);assert.equal(f.report().filter(i=>i.tencent_ready).length,1);
  const button=f.playButtons.find(b=>b.site==='tencent');assert(button.ready);button.click();f.flush();
  assert.equal(f.report().find(i=>i.id===main.id).tencent_request,1);
  let reserved=false;
  f.emit('click',{isTrusted:true,composedPath:()=>[button.host],preventDefault(){},stopImmediatePropagation(){reserved=true;}});f.flush();
  assert(reserved);assert.equal(f.report().find(i=>i.id===main.id).tencent_request,2);
  f.native.onMessage.fire({action:'pause_media',token:7});f.flush();
  assert.equal(f.report().find(i=>i.id===main.id).tencent_request,2);
  f.native.onMessage.fire({action:'release_pause_media',token:7,play:false});f.flush();
  v.currentSrc=source.replace('opaque.mp4','replacement.mp4');v.emit('loadstart');f.flush();
  assert(button.disposed);assert(f.report().every(i=>!i.tencent_request));
  f.native.onDisconnect.fire();assert(f.playButtons.every(b=>b.disposed));
});

function tencentReturnFixture(){
  const page='https://v.qq.com/x/page/q326831cny0.html',source='https://related.test/opaque.mp4';
  const f=fixture(2,false,{page,tencent:true,playButtons:true,fullscreen:false}),video=f.videos[0];
  const box={getBoundingClientRect:()=>({left:0,top:0,width:600,height:400})};
  Object.assign(video,{currentSrc:source,videoWidth:1280,videoHeight:720,duration:216,closest:s=>['#main-player .txp_videos_container','#main-player'].includes(s)?box:null});
  video.emit('loadstart');
  const raw={code:0,preview:216,vl:{vi:[{vid:'q326831cny0',enc:'0',drm:0,isprevid:0,vw:1280,vh:720,td:216,fn:'opaque.mp4',ul:{ui:[]}}]}};
  const publish=()=>{f.network.onMessage.fire({type:'network',page,tencent:[f.tencent.normalize(raw)],candidates:[{url:source,kind:'file',at:f.clock.now}]});f.flush();};
  publish();f.native.onMessage.fire({action:'network_policy',tencent:true});f.flush();
  const item=f.report().find(i=>i.tencent_ready);assert(item);
  const command={action:'restore_tencent',id:String(item.id),epoch:item.network_epoch,page:item.tencent.page,revision:item.tencent.revision,time:87.625,play:false};
  return {f,video,raw,publish,command};
}

test('Tencent return writes the native position and holds SDK autoplay until a real gesture',()=>{
  const {f,video,command}=tencentReturnFixture();
  f.native.onMessage.fire(command);assert.equal(video.currentTime,87.625);assert(video.paused);
  video.play();assert(video.paused);
  video.paused=false;video.emit('seeked');assert(video.paused,'Delayed SDK seek completion stays paused');
  f.videos[1].play();assert.equal(f.videos[1].paused,false,'An unrelated preview is not held');
  f.emit('pointerdown',{isTrusted:false});video.play();assert(video.paused);
  f.emit('pointerdown',{isTrusted:true});video.play();assert.equal(video.paused,false);
  const playing=tencentReturnFixture();playing.f.native.onMessage.fire({...playing.command,play:true});
  assert.equal(playing.video.currentTime,87.625);assert.equal(playing.video.paused,false);
});

test('Tencent return rejects stale documents, sources, epochs, protected media and invalid positions',()=>{
  const mutations=[
    ({command})=>{command.id='missing';},({command})=>{command.epoch+=1;},
    ({command})=>{command.page='https://v.qq.com/x/page/a326831cny0.html';},({command})=>{command.revision='old';},
    ({f})=>{f.location.href='https://v.qq.com/x/page/a326831cny0.html';},
    ({video})=>{video.currentSrc='https://related.test/replacement.mp4';},
    ({video})=>{video.emit('loadstart');},({video})=>{video.isConnected=false;},
    ({video})=>{video.mediaKeys={};},({video})=>{video.emit('encrypted');},
    ...[-1,NaN,Infinity].map(time=>({command})=>{command.time=time;})
  ];
  for(const mutate of mutations){const x=tencentReturnFixture();mutate(x);x.f.native.onMessage.fire(x.command);assert.equal(x.video.currentTime,3,'Rejected restore cannot seek another timeline');}
});

test('Tencent paused return expires and never holds replacement or protected media',()=>{
  for(const mutate of [
    ({f})=>{f.clock.now+=30001;},({f})=>{f.location.href+='?changed';},
    ({video})=>{video.currentSrc+='?replacement';},({video})=>{video.emit('loadstart');},
    ({video})=>{video.mediaKeys={};},({video})=>{video.emit('encrypted');},
    ({raw,publish})=>{raw.vl.vi[0].td=217;publish();}
  ]){const x=tencentReturnFixture();x.f.native.onMessage.fire(x.command);mutate(x);x.video.play();assert.equal(x.video.paused,false,'Stale paused intent must yield');}
});

test('Tencent site-processed metadata needs its observed envelope and a fresh source binding; flow changes retire the click',()=>{
  const page='https://v.qq.com/x/page/q326831cny0.html',id='q326831cny0',source='https://related.test/opaque.mp4';
  const raw={code:0,preview:216,vl:{vi:[{vid:id,enc:'0',drm:0,isprevid:0,vw:1280,vh:720,td:216,fn:'opaque.mp4',ul:{ui:[]}}]}};
  const first='synthetic-flow-00000000001',second='synthetic-flow-00000000002';
  const site={__VINFO_DATA__:{flowid:first,playInfo:{vid:id},proxyhttp:{vinfo:JSON.stringify(raw)}}};
  const f=fixture(1,false,{page,tencent:true,playButtons:true,fullscreen:false,siteState:site}),v=f.videos[0],box={getBoundingClientRect:()=>({left:0,top:0,width:600,height:400})};
  Object.assign(v,{currentSrc:source,videoWidth:1280,videoHeight:720,duration:216,closest:s=>['#main-player .txp_videos_container','#main-player'].includes(s)?box:null});v.emit('loadstart');
  const legacy=f.tencent.normalize(raw);
  const publish=(hints,http=[legacy])=>{f.network.onMessage.fire({type:'network',page,tencent:http,tencent_envelopes:hints,candidates:[{url:source,kind:'file',at:f.clock.now}]});f.flush();};
  publish([],[]);assert(f.report().every(i=>!i.tencent_ready),'Page state alone cannot supply a Beta target');
  publish([{id,flowid:first}]);const ready=f.report().find(i=>i.tencent_ready);assert(ready);
  const old=f.playButtons.at(-1);old.click();f.flush();assert.equal(f.report()[0].tencent_request,1);
  site.__VINFO_DATA__.flowid=second;publish([{id,flowid:first},{id,flowid:second}]);
  assert(old.disposed);assert(f.report()[0].tencent_ready);assert.equal(f.report()[0].tencent_request,0);
  assert.notEqual(ready.tencent.revision,f.report()[0].tencent.revision);
  raw.vl.vi[0].drm=1;site.__VINFO_DATA__.proxyhttp.vinfo=JSON.stringify(raw);publish([{id,flowid:second}]);
  assert(f.report().every(i=>!i.tencent_ready),'A protected current page result cannot fall back to the old clear HTTP record');
  site.__VINFO_DATA__.proxyhttp.vinfo='opaque';publish([{id,flowid:second}]);
  assert(f.report().every(i=>!i.tencent_ready),'An unsupported current page result also retires the old clear HTTP record');
});

test('Weibo selected late card is published before the 16-player limit and stays bound through pause and eviction',()=>{
  const page='https://weibo.com/newlogin',f=fixture(20,false,{page,weibo:true,fullscreen:false});
  f.videos.forEach((v,i)=>{v.currentSrc='https://cdn.test/'+i+'.mp4';v.publicPage='https://weibo.com/123456/POST'+i;});
  const target=f.videos[19];target.visible=true;
  f.selectWeibo(target,{page:target.publicPage},true);
  f.network.onMessage.fire({type:'network',page,candidates:[{url:target.currentSrc,kind:'file',at:f.clock.now,headers:{authorization:'chosen-only'}}]});f.flush();
  const chosen=f.report()[0];
  assert.equal(f.report().length,16);assert.equal(chosen.weibo_selected,true);assert.equal(chosen.weibo_request,1);
  assert.equal(chosen.weibo.page,target.publicPage);assert.equal(chosen.network[0].headers.authorization,'chosen-only');
  f.native.onMessage.fire({action:'pause_media',token:8});f.flush();
  assert.equal(f.report()[0].id,chosen.id);assert.equal(f.report()[0].weibo_selected,true);assert.equal(f.report()[0].playing,false);
  f.network.onMessage.fire({type:'network',page,candidates:[]});f.flush();
  assert.equal(f.report()[0].weibo_ready,true,'Bound exact request survives unrelated feed prefetch eviction');
  target.publicPage='https://weibo.com/123456/RECYCLED';target.emit('timeupdate');f.flush();
  assert.equal(f.report()[0].weibo_selected,false);assert.equal(f.report()[0].weibo_request,0,'A recycled card cannot repeat the old click');
  target.currentSrc='https://cdn.test/changed.mp4';target.emit('loadstart');f.flush();
  assert.equal(f.report()[0].weibo_ready,false,'A new source cannot borrow the previous request');
});

test('Weibo pending Beta click cannot move to a replacement file on the same card',()=>{
  const page='https://weibo.com/newlogin', post='https://weibo.com/123456/ABCDE';
  for (const event of ['timeupdate','loadstart']) {
    const f=fixture(1,false,{page,weibo:true});
    const video=f.videos[0];
    const originalSource=video.currentSrc;
    const replacement='https://cdn.test/replacement.mp4';
    f.selectWeibo(video,{page:post},true);
    f.flush();
    assert.equal(f.report()[0].weibo_request,0,'The original file request has not been observed');
    video.currentSrc=replacement;
    video.emit(event);
    f.network.onMessage.fire({type:'network',page,candidates:[{kind:'file',url:video.currentSrc,at:f.clock.now}]});
    f.flush();
    assert.equal(f.report()[0].weibo_ready,true);
    assert.equal(f.report()[0].weibo_request,0,event);
    video.currentSrc=originalSource;
    video.emit('timeupdate');
    f.network.onMessage.fire({type:'network',page,candidates:[{kind:'file',url:video.currentSrc,at:f.clock.now}]});
    f.flush();
    assert.equal(f.report()[0].weibo_request,0,'Returning to the original file cannot revive the superseded click');
    video.currentSrc=replacement;
    f.selectWeibo(video,{page:post},true);
    f.network.onMessage.fire({type:'network',page,candidates:[{kind:'file',url:video.currentSrc,at:f.clock.now}]});
    f.flush();
    assert.equal(f.report()[0].weibo_request,2,'A new trusted click can select the replacement');
  }
});

test('Weibo can load an empty player on the first Beta click without carrying it into another media epoch',()=>{
  const page='https://weibo.com/newlogin', post='https://weibo.com/123456/ABCDE';
  const f=fixture(1,false,{page,weibo:true});
  const video=f.addVideo({currentSrc:'',videoWidth:0,videoHeight:0,readyState:0,duration:0});
  f.selectWeibo(video,{page:post},true);
  video.currentSrc='https://cdn.test/first.mp4';
  Object.assign(video,{videoWidth:1280,videoHeight:720,readyState:4,duration:60});
  video.emit('loadstart');
  f.network.onMessage.fire({type:'network',page,candidates:[{kind:'file',url:video.currentSrc,at:f.clock.now}]});
  f.flush();
  const current=()=>f.report().find(item=>item.weibo?.source===video.currentSrc);
  assert.equal(current().weibo_request,1);
  const firstEpoch=current().network_epoch;
  video.emit('loadstart');
  f.flush();
  assert.ok(current().network_epoch>firstEpoch);
  assert.equal(current().weibo_request,0,'Even a same-URL reload needs a new Beta gesture');
});
test('Plex header-authenticated DASH binds the single Blob player and restores its timeline',()=>{
  const page='http://127.0.0.1:32400/web/index.html#!/server/local/details?key=%2Flibrary%2Fmetadata%2F4';
  const f=fixture(1,true,{page,fullscreen:false});const v=f.videos[0];
  f.emit('pointerdown',{isTrusted:true});v.emit('loadstart');v.emit('play');
  const source='http://127.0.0.1:32400/video/:/transcode/universal/start.mpd?path=%2Flibrary%2Fmetadata%2F4&mediaIndex=0&partIndex=0';
  const observed={url:source,at:f.clock.now,headers:{'x-plex-token':'synthetic','x-plex-client-identifier':'web','cookie':'never-forward'}};
  f.network.onMessage.fire({type:'network',page,candidates:[observed]});f.flush();
  assert.equal(f.report()[0].server_play,true);assert.equal(f.report()[0].fullscreen,false);
  assert.equal(f.report()[0].source,source);assert.deepEqual(f.report()[0].server_headers,{'X-Plex-Token':'synthetic','X-Plex-Client-Identifier':'web'});
  const first=f.report()[0].id;
  f.network.onMessage.fire({type:'network',page,candidates:[{...observed,url:source.replace('mediaIndex=0','mediaIndex=1')}]});f.flush();
  assert.notEqual(f.report()[0].id,first);
  v.emit('encrypted');f.flush();assert.equal(f.report()[0].server_play,false);assert.equal(f.report()[0].source,'');assert.equal(f.report()[0].server_headers,undefined);
});
test('Plex does not borrow header credentials across requests or ambiguous Blob players',()=>{
  const page='http://127.0.0.1:32400/web/';const f=fixture(2,true,{page,fullscreen:false});
  f.videos.forEach(v=>{v.emit('loadstart');v.emit('play');});
  const url='http://127.0.0.1:32400/video/:/transcode/universal/start.mpd?path=%2Flibrary%2Fmetadata%2F4&mediaIndex=0&partIndex=0';
  f.network.onMessage.fire({type:'network',page,candidates:[{url,at:f.clock.now,headers:{'x-plex-token':'synthetic'}}]});f.flush();
  assert.ok(f.report().every(v=>!v.server_play));
  const direct=fixture(1,false,{page,fullscreen:false});direct.videos[0].currentSrc='http://127.0.0.1:32400/library/parts/4/123/file.mp4';
  direct.videos[0].emit('loadstart');direct.videos[0].emit('play');
  direct.network.onMessage.fire({type:'network',page,candidates:[{url,at:direct.clock.now,headers:{'x-plex-token':'synthetic'}}]});direct.flush();
  assert.equal(direct.report()[0].server_play,false);
});
test('Plex offset HLS returns to the same Blob player on the original movie timeline',()=>{
  const page='http://127.0.0.1:32400/web/';const f=fixture(1,true,{page,fullscreen:false});const v=f.videos[0];
  v.currentTime=5;v.emit('loadstart');v.emit('play');
  const url='http://127.0.0.1:32400/video/:/transcode/universal/start.m3u8?path=%2Flibrary%2Fmetadata%2F4&mediaIndex=0&partIndex=0&copyts=0&offset=90';
  f.network.onMessage.fire({type:'network',page,candidates:[{url,at:f.clock.now,headers:{'x-plex-token':'synthetic'}}]});f.flush();
  assert.equal(f.report()[0].time,95);
  f.native.onMessage.fire({action:'capture_video',request:8,id:String(f.report()[0].id)});
  f.native.onMessage.fire({action:'restore_video',request:8,time:110,play:false});f.flush();
  assert.equal(v.currentTime,20);assert.equal(f.report()[0].time,110);assert.equal(f.report()[0].server_play,false);
});
test('Jellyfin web ApiKey originals trigger the existing server handoff without fullscreen',()=>{
  const page='http://127.0.0.1:8096/web/#/video';
  const f=fixture(1,false,{page,fullscreen:false});
  const v=f.videos[0];v.currentSrc='http://127.0.0.1:8096/Videos/a_123bc/stream.mp4?Static=true&mediaSourceId=v1&deviceId=d&ApiKey=synthetic&Tag=e#t=120';
  v.currentTime=120;v.videoWidth=8192;v.videoHeight=4096;
  v.emit('loadstart');v.emit('play');f.flush();
  const first=f.report()[0];assert.equal(first.server_play,true);assert.equal(first.fullscreen,false);
  assert.ok(first.source.includes('/Videos/a_123bc/'));
  assert.equal(first.time,120);assert.ok(!first.source.includes('#t='));assert.ok(first.source.includes('ApiKey=synthetic'));
  v.currentSrc=v.currentSrc.replace('v1','v2');v.emit('loadstart');v.emit('play');f.flush();
  assert.notEqual(f.report()[0].id,first.id,'a different server version receives a fresh handoff identity');
  v.seeking=true;v.emit('timeupdate');f.flush();assert.equal(f.report()[0].server_play,false);
  v.seeking=false;v.emit('encrypted');f.flush();assert.equal(f.report()[0].server_play,false);assert.equal(f.report()[0].source,'');
});
test('Jellyfin view events never close the document connection before its film plays',()=>{
  const page='http://127.0.0.1:8096/web/#/video';const f=fixture(0,false,{page,fullscreen:false});
  let closes=0;f.native.onDisconnect.addListener(()=>{closes++;});f.network.onDisconnect.addListener(()=>{closes++;});
  // The detail view bubbles custom page events to window as the film starts.
  for(const name of ['pageshow','pagehide','pageshow'])f.emit(name,{isTrusted:false});
  assert.equal(closes,0);
  const other=fixture(1,false,{page}).videos[0];
  Object.assign(other,{events:{},nodeType:1,matches:s=>s==='video',querySelectorAll:()=>[],
    currentSrc:'http://127.0.0.1:8096/Videos/a123bc/stream.mp4?Static=true&mediaSourceId=v1&ApiKey=synthetic'});
  const v=f.addVideo(other);v.emit('loadstart');v.emit('play');f.flush();
  assert.equal(f.report()[0].server_play,true);
  f.emit('pagehide',{isTrusted:true,persisted:false});assert.equal(closes,2,'a real unload still closes both ports');
});
test('Jellyfin HLS Blob players hand off the observed manifest on its original timeline',()=>{
  const page='http://127.0.0.1:8096/jellyfin/web/#/video';const f=fixture(1,true,{page,fullscreen:false});
  f.emit('pointerdown',{isTrusted:true});const v=f.videos[0];v.currentTime=95;v.emit('loadstart');v.emit('play');
  f.resources([{name:'http://127.0.0.1:8096/jellyfin/Videos/a123bc/master.m3u8?MediaSourceId=v1&ApiKey=synthetic&StartTimeTicks=900000000',startTime:101}]);f.flush();
  assert.equal(f.report()[0].server_play,true);assert.equal(f.report()[0].time,95);
  assert.ok(f.report()[0].source.includes('master.m3u8'));
});
test('server handoff rejects another origin, live streams and missing media version',()=>{
  const page='http://127.0.0.1:8096/web/#/video';const f=fixture(1,false,{page,fullscreen:false});const v=f.videos[0];
  for(const source of ['https://other.test/Videos/a/stream.mp4?ApiKey=s&MediaSourceId=v',
    'http://127.0.0.1:8096/Videos/a/stream.mp4?ApiKey=s&MediaSourceId=v&LiveStreamId=live',
    'http://127.0.0.1:8096/Videos/a/stream.mp4?ApiKey=s']){
    v.currentSrc=source;v.emit('loadstart');v.emit('play');f.flush();assert.equal(f.report()[0].server_play,false);
  }
});
test('native per-site policy gates requests and disable clears private media observations', () => {
  const f = fixture();
  assert.equal(f.network.messages.at(-1).enabled, false);
  f.capture(); f.flush(); assert.equal(f.report()[0].network.length, 0);
  f.native.onMessage.fire({ action: 'network_policy', enabled: true }); f.capture(); f.flush();
  assert.equal(f.report()[0].network[0].headers.authorization, 'Bearer synthetic');
  f.native.onMessage.fire({ action: 'network_policy', enabled: false }); f.flush(); assert.equal(f.report()[0].network.length, 0);
});
test('blob requests are not assigned arbitrarily when a frame contains several players', () => {
  const f = fixture(2); f.native.onMessage.fire({ action: 'network_policy', enabled: true }); f.capture(); f.flush();
  f.report().forEach(video => assert.equal(video.network.length, 0));
});
test('encrypted media is removed and a replacement source receives a new media epoch', () => {
  const f = fixture(); f.native.onMessage.fire({ action: 'network_policy', enabled: true }); f.capture(); f.flush();
  const epoch = f.report()[0].network_epoch;
  f.videos[0].emit('loadstart'); f.flush(); assert.notEqual(f.report()[0].network_epoch, epoch);
  f.videos[0].emit('encrypted'); f.capture(); f.flush();
  assert.equal(f.report()[0].protected, true); assert.equal(f.report()[0].network.length, 0); assert.equal(f.report()[0].source, '');
});
test('redirect aliases associate the DOM source with the final observed request', () => {
  const f = fixture(1, false); f.native.onMessage.fire({ action: 'network_policy', enabled: true });
  f.capture('https://second.test/movie.mp4', 'https://cdn.test/movie.mp4'); f.flush();
  assert.equal(f.report()[0].network[0].url, 'https://second.test/movie.mp4');
});

test('handoff holds only its document until matching release, then permits user playback', () => {
  const source = fixture(), peer = fixture();
  source.native.onMessage.fire({ action: 'pause_media', token: 1 });
  assert.equal(source.videos[0].paused, true);
  assert.equal(source.report()[0].playing, false);
  assert.equal(peer.videos[0].paused, false);
  source.videos[0].paused = false; source.videos[0].emit('play');
  assert.equal(source.videos[0].paused, true);
  source.native.onMessage.fire({action:'release_pause_media',token:1,play:false});
  source.videos[0].paused = false; source.videos[0].emit('play');
  assert.equal(source.videos[0].paused, false);
});

test('late cancelled resume cannot defeat the next pause; stale releases cannot unlock it', async () => {
  const f=fixture(1,true,{deferPlay:true}), v=f.videos[0];
  f.native.onMessage.fire({action:'pause_media',token:10});
  f.native.onMessage.fire({action:'release_pause_media',token:10,play:true});
  assert.equal(v.playCalls,1);
  f.native.onMessage.fire({action:'pause_media',token:11});
  v.paused=false;v.emit('play'); // completion of the first, asynchronous resume
  assert.equal(v.paused,true);
  f.native.onMessage.fire({action:'release_pause_media',token:10,play:true});
  v.paused=false;v.emit('play');assert.equal(v.paused,true);
  f.flush();const ack=f.native.messages.filter(m=>m.type==='media').at(-1);
  assert.equal(ack.pause_token,11);assert.equal(ack.pause_held,true);
  f.native.onMessage.fire({action:'release_pause_media',token:11,play:true});
  assert.equal(v.playCalls,2); // the interrupted resume intent was retained
  await Promise.resolve();v.paused=false;v.emit('play');assert.equal(v.paused,false);
  f.native.onMessage.fire({action:'pause_media',token:10});assert.equal(v.paused,false);
});

test('delayed MediaSession play after a second pause cannot restart the video', () => {
  const f=fixture(), v=f.videos[0];
  f.native.onMessage.fire({action:'pause_media',token:1});
  f.native.onMessage.fire({action:'pause_media',token:2});
  v.paused=false;v.emit('play'); // a queued native play from cancellation of attempt 1
  assert.equal(v.paused,true);
});

test('cancel remembers playback even when native MediaSession paused before script delivery', () => {
  const f=fixture(2), [a,b]=f.videos;
  a.paused=true;b.paused=true; // native pause completed; only the first video was playing
  f.native.onMessage.fire({action:'pause_media',token:1,playing_ids:['1']});
  f.native.onMessage.fire({action:'release_pause_media',token:1,play:true});
  assert.equal(a.paused,false);assert.equal(b.paused,true);
  f.native.onMessage.fire({action:'pause_media',token:2,playing_ids:['1']});
  a.currentSrc='blob:new';a.emit('loadstart');
  f.native.onMessage.fire({action:'release_pause_media',token:2,play:true});
  assert.equal(a.paused,true); // a saved ID grants no authority to restart a replacement
});

test('a pause addressed to the new SPA page survives its first network-context update', () => {
  const f=fixture();f.location.href+='?next=1';
  f.native.onMessage.fire({action:'pause_media',token:1});
  const ack=f.native.messages.filter(m=>m.type==='media').at(-1);
  assert.equal(ack.pause_token,1);assert.equal(ack.pause_held,true);
});

test('cancel restores only the original playing source; navigation and disconnect release holds', () => {
  const f=fixture(2), [a,b]=f.videos;b.paused=true;
  f.native.onMessage.fire({action:'pause_media',token:1});
  f.native.onMessage.fire({action:'release_pause_media',token:1,play:true});
  assert.equal(a.paused,false);assert.equal(b.paused,true);
  f.native.onMessage.fire({action:'pause_media',token:2});
  a.currentSrc='blob:replacement';a.emit('loadstart');
  f.native.onMessage.fire({action:'release_pause_media',token:2,play:true});assert.equal(a.paused,true);
  f.native.onMessage.fire({action:'pause_media',token:3});
  f.location.href+='?next=1';a.paused=false;a.emit('play');assert.equal(a.paused,false);
  f.native.onMessage.fire({action:'pause_media',token:4});
  f.native.onDisconnect.fire();a.paused=false;a.emit('play');assert.equal(a.paused,false);
});

test('Bilibili SPA responses bind to the current part map, full duration and a single unencrypted player', () => {
  const page = 'https://www.bilibili.com/video/BV1234567890/';
  const state = { cid: 123, videoData: { bvid: 'BV1234567890', pages: [
    { page: 1, cid: 123, duration: 100 }, { page: 2, cid: 456, duration: 200 }] } };
  const options = { page, scripts: [{ textContent: 'window.__INITIAL_STATE__=' + JSON.stringify(state) + ';' }] };
  const f = fixture(1, true, options);
  f.native.onMessage.fire({ action: 'network_policy', bilibili: true, enabled: false }); f.flush();
  const response = { id: 'BV1234567890', page, part: 1, cid: '123', duration: 100, video: [], audio: [] };
  function capture(data, target = f) {
    target.network.onMessage.fire({ type: 'network', page: target.location.href, bilibili_requested: [data.cid], bilibili: [data], candidates: [] }); target.flush();
  }
  capture(response); assert.equal(f.report()[0].bilibili.cid, '123');
  f.location.href = page + '?p=2'; f.videos[0].duration = 200; f.videos[0].emit('loadstart'); f.flush();
  const context = f.network.messages.filter(m => m.type === 'context').at(-1);
  assert.equal(context.page, page + '?p=2');
  assert.equal(context.reset, true);
  capture(response); assert.equal(f.report()[0].bilibili, null);
  // API request started before pushState; only the independently mapped current CID may rebind.
  capture({ ...response, cid: '456', duration: 200 });
  assert.equal(f.report()[0].bilibili.part, 2); assert.equal(f.report()[0].bilibili.page, page + '?p=2');
  f.videos[0].duration = 20; f.videos[0].emit('durationchange'); f.flush(); assert.equal(f.report()[0].bilibili, null);
  f.videos[0].duration = 200; f.videos[0].emit('encrypted'); f.flush(); assert.equal(f.report()[0].bilibili, null);
  const multiple = fixture(2, true, options); multiple.native.onMessage.fire({ action: 'network_policy', bilibili: true }); capture(response, multiple);
  assert.ok(multiple.report().every(v => v.bilibili === null));
});

test('paused video readiness updates on track arrival and resize without a playback timeupdate', () => {
  const page = 'https://www.bilibili.com/video/BV1234567890/';
  const state = {cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const f = fixture(1, true, {page,scripts:[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}]});
  const v = f.videos[0]; v.paused = true; v.videoWidth = 0; v.videoHeight = 0;
  f.native.onMessage.fire({action:'network_policy',bilibili:true}); f.flush();
  const video = 'https://cdn.test/video.m4s', audio = 'https://cdn.test/audio.m4s';
  const data = {id:'BV1234567890',page,part:1,cid:'123',duration:100,
    video:[{width:3840,height:2160,urls:[video]}],audio:[{urls:[audio]}]};
  const send = urls => {
    f.network.onMessage.fire({type:'network',page,bilibili_requested:['123'],bilibili:[data],
      candidates:urls.map(url=>({url,kind:'file'}))}); f.flush();
  };
  send([video]); assert.equal(f.report()[0].bilibili_ready, false);
  v.videoWidth = 3840; v.videoHeight = 2160; v.emit('resize'); f.flush();
  assert.equal(f.report()[0].bilibili_ready, false);
  send([video,audio]); assert.equal(f.report()[0].bilibili_ready, true);
  v.videoWidth = 1920; v.videoHeight = 1080; v.emit('resize'); f.flush();
  assert.equal(f.report()[0].bilibili_ready, false);
  v.videoWidth = 3840; v.videoHeight = 2160; v.emit('resize'); f.flush();
  assert.equal(f.report()[0].bilibili_ready, true);
  assert.equal(v.playCalls || 0, 0);
});

test('Bilibili 8K binds a redirected audio GET to this part and keeps only destination headers', () => {
  const page = 'https://www.bilibili.com/video/BV1234567890/';
  const state = {cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const f = fixture(1, true, {page,scripts:[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}]});
  const v = f.videos[0]; v.videoWidth = 8192; v.videoHeight = 4096; v.paused = true;
  f.native.onMessage.fire({action:'network_policy',bilibili:true}); f.flush();
  const video = 'https://cdn.test/123-127.m4s';
  const original = 'https://dispatch.bilivideo.com/upgcxcode/23/01/123/123-30280.m4s?q=1';
  const target = 'https://edge.test:9443/v1/resource/upgcxcode/23/01/123/123-30280.m4s?q=2';
  const data = {id:'BV1234567890',page,part:1,cid:'123',duration:100,
    video:[{id:127,width:8192,height:4096,urls:[video]}],audio:[{urls:[original]}]};
  const audio = {kind:'file',original_url:original,url:target,bilibili_http_status:206,at:f.clock.now,headers:{referer:page}};
  const send = candidates => {
    f.network.onMessage.fire({type:'network',page,bilibili:[data],candidates}); f.flush();
    return f.report()[0];
  };
  const picture = {kind:'file',url:video,at:f.clock.now};
  for (const invalid of [{original_url:original+'x'}, {url:target.replaceAll('123','456')},
    {url:target.replace('https:', 'http:')}, {bilibili_http_status:302}, {kind:'segment'}, {at:f.clock.now-1800001}]) {
    assert.equal(send([picture,{...audio,...invalid}]).bilibili_ready,false,JSON.stringify(invalid));
  }
  const bound = send([picture,audio]);
  assert.equal(bound.bilibili_ready,true);
  assert.ok(bound.bilibili.audio[0].urls.includes(target));
  assert.deepEqual(bound.network[1],audio);
  assert.deepEqual(data.audio[0].urls,[original]);
  assert.equal(send([]).bilibili_ready,true);
  v.currentSrc='blob:new'; v.emit('loadstart'); f.flush();
  assert.equal(f.report()[0].bilibili_ready,false);
});

test('Bilibili webpage button selects the verified owner and retires its click after source replacement',()=>{
  const page='https://www.bilibili.com/video/BV1234567890/';
  const state={cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const f=fixture(2,true,{page,playButtons:true,scripts:[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}]});
  f.videos[1].duration=10;
  f.native.onMessage.fire({action:'network_policy',bilibili:true});f.flush();
  const data={id:'BV1234567890',page,part:1,cid:'123',duration:100,
    video:[{width:3840,height:2160,urls:['https://cdn.test/video.m4s']}],audio:[{urls:['https://cdn.test/audio.m4s']}]};
  f.network.onMessage.fire({type:'network',page,bilibili:[data],candidates:['video','audio'].map(x=>({url:'https://cdn.test/'+x+'.m4s',kind:'file',at:Date.now()}))});f.flush();
  const control=f.playButtons.at(-1);assert.equal(control.site,'bilibili');assert.equal(control.ready,true);
  assert.equal(f.playButtons.length,1,'No action is attached to the preview player');
  control.click();f.flush();assert.equal(f.report()[0].bilibili_request,1);assert.equal(f.report()[1].bilibili_request,0);
  f.native.onMessage.fire({action:'pause_media',token:1});f.flush();assert.equal(f.report()[0].bilibili_request,1);
  f.videos[0].currentSrc='blob:replacement';f.videos[0].emit('loadstart');f.flush();
  assert.equal(f.report()[0].bilibili_request,0);
  f.native.onDisconnect.fire();assert.equal(f.playButtons.at(-1).disposed,true);
});

test('Bilibili verified tracks survive rolling capture eviction but not a new source or protection', () => {
  const page='https://www.bilibili.com/video/BV1234567890/';
  const state={cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const f=fixture(1,true,{page,scripts:[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}]});
  f.native.onMessage.fire({action:'network_policy',bilibili:true});f.flush();
  const data={id:'BV1234567890',page,part:1,cid:'123',duration:100,
    video:[{width:3840,height:2160,urls:['https://cdn.test/video.m4s']}],audio:[{urls:['https://cdn.test/audio.m4s']}]};
  const pair=[...data.video[0].urls,...data.audio[0].urls].map(url=>({url,kind:'file',at:Date.now()}));
  const send=candidates=>{f.network.onMessage.fire({type:'network',page,bilibili_requested:['123'],bilibili:[data],candidates});f.flush();};
  send(pair);assert.equal(f.report()[0].bilibili_ready,true);
  send([]);assert.equal(f.report()[0].bilibili_ready,true);
  assert.equal(f.report()[0].network.length,2);
  f.network.onMessage.fire({type:'network',page,bilibili_requested:['999'],bilibili:[],candidates:[]});f.flush();
  assert.equal(f.report()[0].bilibili_ready,true); // unrelated preview displaced the response too
  f.clock.now = Math.max(...pair.map(r=>r.at)) + 1800001;f.videos[0].emit('timeupdate');f.flush();assert.equal(f.report()[0].bilibili_ready,false);
  f.clock.now=Date.now();send(pair);
  const v=f.videos[0];v.videoWidth=0;v.emit('resize');f.flush();assert.equal(f.report()[0].bilibili_ready,false);
  v.videoWidth=3840;v.emit('resize');f.flush();assert.equal(f.report()[0].bilibili_ready,true);
  send([]);v.currentSrc='blob:replacement';v.emit('loadstart');f.flush();assert.equal(f.report()[0].bilibili_ready,false);
  send(pair);assert.equal(f.report()[0].bilibili_ready,true);
  v.emit('encrypted');f.flush();assert.equal(f.report()[0].bilibili_ready,false);assert.deepEqual(f.report()[0].network,[]);
});

test('late inline playinfo is rescanned and unrelated preview requests cannot suppress it', () => {
  const page='https://www.bilibili.com/video/BV1234567890/';
  const state={cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const scripts=[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}];
  const f=fixture(1,true,{page,scripts});f.native.onMessage.fire({action:'network_policy',bilibili:true});f.flush();
  const video='https://cdn.test/upgcxcode/123-120.m4s',audio='https://cdn.test/upgcxcode/123-30280.m4s';
  const raw={code:0,data:{quality:120,timelength:100000,dash:{
    video:[{id:120,baseUrl:video,codecs:'avc1.640033',width:3840,height:2160,frameRate:'30'}],
    audio:[{id:30280,baseUrl:audio,codecs:'mp4a.40.2'}]}}};
  scripts.push({textContent:'window.__playinfo__='+JSON.stringify(raw)+';'});
  f.network.onMessage.fire({type:'network',page,bilibili_requested:['999'],bilibili:[],
    candidates:[video,audio].map(url=>({url,kind:'file',at:f.clock.now}))});
  f.emit('DOMContentLoaded');f.flush();
  assert.equal(f.report()[0].bilibili_ready,true);
  f.location.href=page+'?p=2';f.videos[0].emit('loadstart');f.flush();
  assert.equal(f.report()[0].bilibili_ready,false);
});

test('Bilibili main video survives a retained scroll/hover preview and never lends it the captured pair', () => {
  const page = 'https://www.bilibili.com/video/BV1234567890/';
  const state = {cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const f = fixture(1,true,{page,scripts:[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}]});
  f.native.onMessage.fire({action:'network_policy',bilibili:true}); f.flush();
  const video = 'https://cdn.test/video.m4s', audio = 'https://cdn.test/audio.m4s';
  const data = {id:'BV1234567890',page,part:1,cid:'123',duration:100,
    video:[{width:3840,height:2160,urls:[video]}],audio:[{urls:[audio]}]};
  const send = () => {f.network.onMessage.fire({type:'network',page:f.location.href,bilibili_requested:['123'],bilibili:[data],
    candidates:[video,audio].map(url=>({url,kind:'file'}))});f.flush();};
  // Preview may already exist when the primary's first API response arrives.
  const preview = f.addVideo({currentSrc:'blob:preview',duration:8,videoWidth:852,videoHeight:480,paused:true});
  send(); assert.equal(f.report()[0].bilibili_ready,true); assert.equal(f.report()[1].bilibili_ready,false);
  assert.deepEqual(f.report()[1].network,[]);
  f.videos[0].paused=true; f.videos[0].emit('pause'); preview.paused=false; preview.emit('play'); f.flush();
  assert.equal(f.report()[0].bilibili_ready,true); assert.equal(f.report()[1].bilibili,null);
  // A second same-duration element cannot displace an already verified unchanged owner.
  preview.duration=100;preview.videoWidth=3840;preview.videoHeight=2160;preview.emit('durationchange');f.flush();
  assert.equal(f.report()[0].bilibili_ready,true);assert.equal(f.report()[1].bilibili_ready,false);
  // A replaced MSE source/epoch must not reuse that owner's privileged identity.
  f.videos[0].currentSrc='blob:new-source';f.videos[0].emit('loadstart');f.flush();
  assert.ok(f.report().every(v=>!v.bilibili_ready));
  assert.equal(f.report()[0].bilibili_binding,'multiple_players');
  preview.duration=8;preview.emit('durationchange');f.flush();assert.equal(f.report()[0].bilibili_ready,true);
  f.location.href='https://www.bilibili.com/video/BV0987654321/';f.videos[0].emit('timeupdate');send();
  assert.ok(f.report().every(v=>!v.bilibili_ready));
});

test('PGC season and SPA episode responses require current episode, whole status and player duration', () => {
  const page = 'https://www.bilibili.com/bangumi/play/ss456';
  const f = fixture(1, true, {page, canonical: 'https://www.bilibili.com/bangumi/play/ep123'});
  f.native.onMessage.fire({action: 'network_policy', bilibili: true}); f.flush();
  const response = {page: 'https://www.bilibili.com/bangumi/play/ep123', id: 'ep123', part: 1, pgc: true,
    whole: true, ep: '123', season: '456', cid: '1001', aid: '1', duration: 100, video: [], audio: []};
  function capture(data) {
    f.network.onMessage.fire({type: 'network', page: f.location.href, bilibili_requested: [data.ep], bilibili: [data], candidates: []}); f.flush();
  }
  capture(response); assert.equal(f.report()[0].bilibili.id, 'ss456');
  assert.equal(f.report()[0].bilibili.page, page);
  capture({...response, season: '999'}); assert.equal(f.report()[0].bilibili, null);
  capture({...response, whole: false}); assert.equal(f.report()[0].bilibili, null);
  capture({...response, ep: '124'}); assert.equal(f.report()[0].bilibili, null);
  f.location.href = 'https://www.bilibili.com/bangumi/play/ep124'; f.videos[0].emit('loadstart'); f.flush();
  capture(response); assert.equal(f.report()[0].bilibili, null);
  capture({...response, ep: '124', id: 'ep124', cid: '1002'}); assert.equal(f.report()[0].bilibili.ep, '124');
  f.videos[0].duration = 20; f.videos[0].emit('durationchange'); f.flush(); assert.equal(f.report()[0].bilibili, null);
});

test('sidebar replacement uses observed detail identity instead of stale inline initial state', () => {
  const page='https://www.bilibili.com/video/BV1234567890/';
  const state={cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const f=fixture(1,true,{page,scripts:[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}]});
  f.native.onMessage.fire({action:'network_policy',bilibili:true}); f.flush();
  f.location.href='https://www.bilibili.com/video/BV0987654321/'; f.videos[0].duration=200; f.videos[0].emit('loadstart'); f.flush();
  const response={id:'BV0987654321',page,part:1,cid:'456',avid:'2',duration:200,video:[],audio:[]};
  const view={bvid:'BV0987654321',aid:'2',pages:[{page:1,cid:'456',duration:200}]};
  const send=(r=response,v=view)=>{f.network.onMessage.fire({type:'network',page:f.location.href,bilibili_requested:['456'],bilibili:[r],bilibili_views:[v],candidates:[]});f.flush();};
  send(); assert.equal(f.report()[0].bilibili.cid,'456'); assert.equal(f.report()[0].bilibili.page,f.location.href);
  send({...response,id:'BV1234567890'}); assert.equal(f.report()[0].bilibili,null);
  send(response,{...view,bvid:'BV1234567890'}); assert.equal(f.report()[0].bilibili,null);
  send({...response,avid:'1'}); assert.equal(f.report()[0].bilibili,null);
  send({...response,id:'av2'}); assert.equal(f.report()[0].bilibili.cid,'456');
});
const pageBili = 'https://www.bilibili.com/video/BV1234567890/';
function returnBiliFixture(options = {}) {
  const state={cid:123,videoData:{bvid:'BV1234567890',aid:1,pages:[{page:1,cid:123,duration:100}]}};
  const f=fixture(1,true,{...options,page:pageBili,scripts:[{textContent:'window.__INITIAL_STATE__='+JSON.stringify(state)+';'}]});
  f.native.onMessage.fire({action:'network_policy',bilibili:true});f.flush();
  const data={id:'BV1234567890',page:pageBili,part:1,cid:'123',duration:100,
    video:[{width:3840,height:2160,urls:['https://cdn.test/video.m4s']}],audio:[{urls:['https://cdn.test/audio.m4s']}]};
  f.network.onMessage.fire({type:'network',page:pageBili,bilibili:[data],candidates:['video','audio'].map(x=>({url:'https://cdn.test/'+x+'.m4s',kind:'file',at:Date.now()}))});f.flush();
  const item=f.report()[0];assert(item.bilibili_ready);assert.equal(item.source,'');assert.equal(item.bilibili_source,f.videos[0].currentSrc);
  return {f,video:f.videos[0],command:{action:'restore_bilibili',id:String(item.id),epoch:item.network_epoch,
    source:item.bilibili_source,page:pageBili,content:data.id,cid:'123',part:1,ep:'',time:55,play:false}};
}
test('Bilibili return writes only the exact original media and keeps a delayed autoplay paused',()=>{
  const {f,video,command}=returnBiliFixture();
  f.native.onMessage.fire({action:'pause_media',token:7});
  f.native.onMessage.fire({action:'suspend',keep_pause:true,pause_token:7});
  f.native.onMessage.fire({action:'resume'});
  f.native.onMessage.fire({action:'release_pause_media',token:7,play:false});
  f.native.onMessage.fire(command);assert.equal(video.currentTime,55);assert(video.paused);
  video.play();assert(video.paused);
  f.emit('pointerdown',{isTrusted:true});video.play();assert(!video.paused);
});
test('Bilibili can append vd_source to a paused page between Beta handoff and return',()=>{
  const {f,video,command}=returnBiliFixture();
  video.pause();video.played={length:0};video.currentTime=0;
  f.native.onMessage.fire({action:'pause_media',token:7});
  f.location.href=pageBili+'?vd_source='+'a'.repeat(32);
  f.native.onMessage.fire({action:'suspend',keep_pause:true,pause_token:7});
  assert.equal(f.native.messages.at(-1).pause_token,7);
  f.native.onMessage.fire({action:'resume'});
  f.native.onMessage.fire({action:'release_pause_media',token:7,play:false});
  f.native.onMessage.fire(command);
  assert.equal(video.currentTime,55);assert(video.paused);assert(!video.playCalls);
  video.currentTime=59;video.emit('seeked');
  assert.equal(video.currentTime,55);
  f.emit('pointerdown',{isTrusted:true});video.play();assert(!video.paused);
});
test('Bilibili source tag cannot mask a new page, extra parameters or a user seek',()=>{
  for(const extra of ['&p=2','&t=4','&vd_source=again','#other']){
    const {f,video,command}=returnBiliFixture();
    f.location.href=pageBili+'?vd_source=abc'+extra;
    f.native.onMessage.fire(command);assert.equal(video.currentTime,3);
  }
  const {f,video,command}=returnBiliFixture();
  video.pause();video.played={length:0};
  f.native.onMessage.fire(command);
  f.emit('pointerdown',{isTrusted:true});video.currentTime=12;video.emit('seeked');
  assert.equal(video.currentTime,12);
});
test('Bilibili restores a never-played retained video while track evidence is unavailable',()=>{
  const {f,video,command}=returnBiliFixture();
  video.pause();video.currentTime=0;
  f.native.onMessage.fire({action:'pause_media',token:7});
  f.native.onMessage.fire({action:'suspend',keep_pause:true,pause_token:7});
  // Expire the request evidence while preserving the exact DOM video and size.
  f.clock.now+=1801000;
  f.native.onMessage.fire({action:'resume'});
  f.native.onMessage.fire({action:'release_pause_media',token:7,play:false});
  assert.equal(f.report()[0].bilibili_ready,false);
  f.native.onMessage.fire(command);
  assert.equal(video.currentTime,55);assert(video.paused);assert(!video.playCalls);
  assert.equal(f.report()[0].bilibili_ready,false);
  video.play();assert(video.paused);
  f.emit('pointerdown',{isTrusted:true});video.play();assert(!video.paused);
});
test('Bilibili cold return never follows a replaced source or a changed part',()=>{
  for(const change of [v=>v.currentSrc='blob:new',v=>v.emit('loadstart'),v=>v.emit('encrypted'),
      v=>v.mediaKeys={},v=>v.isConnected=false,(_,c)=>c.part=2,(_,c)=>c.cid='999']) {
    const {f,video,command}=returnBiliFixture();
    video.pause();video.currentTime=0;f.clock.now+=1801000;
    change(video,command);f.native.onMessage.fire(command);
    assert.equal(video.currentTime,0);assert(video.paused);
  }
});
test('Bilibili return rejects changed part, episode, document, source, element, epoch and protection',()=>{
  for(const [field,value] of [['id','99'],['epoch',99],['source','blob:other'],['page',pageBili+'?p=2'],['content','BV0987654321'],['cid','124'],['part',2],['ep','9'],['time',NaN]]) {
    const {f,video,command}=returnBiliFixture();f.native.onMessage.fire({...command,[field]:value});assert.equal(video.currentTime,3,field);
  }
  for(const change of [v=>v.currentSrc='blob:new',v=>v.emit('loadstart'),v=>v.emit('encrypted'),v=>v.mediaKeys={},v=>v.isConnected=false]){
    const {f,video,command}=returnBiliFixture();change(video);f.native.onMessage.fire(command);assert.equal(video.currentTime,3);
  }
});

test('Bilibili waits for the chosen quality and follows later adaptive dimensions',()=>{
  const {f,video}=returnBiliFixture({playButtons:true});
  let menuValue='120';
  const player={querySelectorAll:()=>[{getAttribute:()=>menuValue}]};
  const choose=value=>{
    const item={getAttribute:()=>value,closest:()=>player};
    f.emit('click',{isTrusted:true,target:{closest:()=>item}});
  };
  video.closest=selector=>selector==='.bpx-player-container'?player:null;
  const record={id:'BV1234567890',page:pageBili,part:1,cid:'123',duration:100,
    video:[{id:120,width:3840,height:2160,urls:['https://cdn.test/video.m4s']},
      {id:80,width:1920,height:1080,urls:['https://cdn.test/video1080.m4s']}],audio:[{urls:['https://cdn.test/audio.m4s']}]};
  f.network.onMessage.fire({type:'network',page:pageBili,bilibili:[record],
    candidates:['video','video1080','audio'].map(x=>({url:'https://cdn.test/'+x+'.m4s',kind:'file',at:Date.now()}))});
  f.flush();assert(f.report()[0].bilibili_ready);
  const button=f.playButtons.at(-1);
  // A menu item appears as soon as the pointer enters the player. A lazy
  // default selection does not retire the valid Beta action.
  menuValue='112';button.click();f.flush();assert.equal(f.report()[0].bilibili_request,1);
  choose('80');button.click();video.emit('timeupdate');f.flush();
  assert.equal(f.report()[0].bilibili_quality,80);assert.equal(f.report()[0].bilibili_ready,false);
  assert.equal(f.report()[0].bilibili_request,0);
  video.videoWidth=1920;video.videoHeight=1080;video.emit('resize');f.flush();
  assert(f.report()[0].bilibili_ready);
  video.videoWidth=3840;video.videoHeight=2160;video.emit('resize');f.flush();
  assert.equal(f.report()[0].bilibili_selected_quality,80);
  assert.equal(f.report()[0].bilibili_quality,0);assert(f.report()[0].bilibili_ready);
  choose('0');video.emit('timeupdate');f.flush();
  assert.equal(f.report()[0].bilibili_quality,0);assert(f.report()[0].bilibili_ready);
});

test('Bilibili accepts presented pixels for anamorphic video without reusing frames after a switch',()=>{
  const {f,video}=returnBiliFixture({playButtons:true});
  const pending=[];
  video.requestVideoFrameCallback=callback=>pending.push(callback);
  const player={};
  video.closest=selector=>selector==='.bpx-player-container'?player:null;
  const record={id:'BV1234567890',page:pageBili,part:1,cid:'123',duration:100,
    video:[{id:64,width:1280,height:720,urls:['https://cdn.test/video.m4s']},
      {id:80,width:1440,height:720,urls:['https://cdn.test/next.m4s']}],audio:[{urls:['https://cdn.test/audio.m4s']}]};
  const capture=()=>f.network.onMessage.fire({type:'network',page:pageBili,bilibili:[record],
    candidates:['video','next','audio'].map(name=>({url:`https://cdn.test/${name}.m4s`,kind:'file',at:Date.now()}))});
  const frame=(width,height)=>{pending.shift()(0,{width,height});f.flush();};
  video.videoWidth=960;video.videoHeight=720;video.emit('resize');capture();f.flush();
  assert.equal(f.report()[0].bilibili_ready,false);
  frame(1280,720);
  assert.equal(f.report()[0].width,960);assert.equal(f.report()[0].bilibili_frame_width,1280);
  assert.equal(f.report()[0].bilibili_ready,true);
  const item={getAttribute:()=> '80',closest:()=>player};
  f.emit('click',{isTrusted:true,target:{closest:()=>item}});f.flush();
  frame(1280,720);assert.equal(f.report()[0].bilibili_ready,false);
  frame(1440,720);assert.equal(f.report()[0].bilibili_frame_width,1440);
  assert.equal(f.report()[0].bilibili_ready,true);
  video.currentSrc='blob:replacement';video.emit('loadstart');f.flush();
  frame(1440,720);assert.equal(f.report()[0].bilibili_ready,false);
  assert.equal(f.report()[0].bilibili_frame_width,undefined);
});
