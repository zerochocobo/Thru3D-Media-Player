const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const root=path.join(__dirname,'../../main/assets/web-browser'),id='6961737553342991651',other='6961737553342991652';
const first='https://associated.test/first.mp4?signature=synthetic',second='https://associated.test/second.mp4?signature=synthetic';
function fixture(page='https://www.douyin.com/',progress=[]){
 const signal=()=>({listeners:[],addListener(fn){this.listeners.push(fn)},emit(m){this.listeners.forEach(fn=>fn(m))}});
 const timers=[],ports=[],events={},buttons=[];let ownerId=id;
 const raw=(id,url)=>({awemeId:id,video:{duration:25000,width:1280,height:720,playAddr:[{src:url}]}});
 const props={awemeInfo:raw(id,first)},owner={parentElement:null,getAttribute:k=>k==='data-e2e-vid'?ownerId:k==='data-e2e'?'feed-active-video':null,'__reactProps$fixture':props};
 const listeners={},video={parentElement:owner,getAttribute:()=>null,closest:()=>null,currentSrc:'blob:https://www.douyin.com/same',isConnected:true,
   videoWidth:1280,videoHeight:720,duration:25,currentTime:3,readyState:4,paused:false,ended:false,seeking:false,
   addEventListener(n,f){(listeners[n]??=[]).push(f)},pause(){this.paused=true},play(){this.paused=false;for(const f of listeners.play||[])f();return Promise.resolve()},
   top:0,getBoundingClientRect(){return {left:0,top:this.top,right:1280,bottom:this.top+720,width:1280,height:720}}};
 let mutation;
 const body={append(o){o.parentElement=this}},document={nodeType:9,body,querySelectorAll:s=>s==='video'?[video]:s==='xg-progress'?progress:[],createElement:()=>({dataset:{},style:{},remove(){this.removed=true}})};
 const context={URL,document,innerWidth:1600,innerHeight:1000,location:{href:page},navigator:{userAgent:'fixture'},setTimeout(fn){timers.push(fn)},
   addEventListener(n,f){(events[n]??=[]).push(f)},performance:{now:()=>0,getEntriesByType:()=>[]},MutationObserver:class{constructor(fn){mutation=fn}observe(){}disconnect(){}},
   Thru3DPlayButton:{visible:()=>true,create(doc,overlay,site,clicked){const host={dataset:{},isConnected:true,hidden:false};buttons.push({host,clicked});return {host,interactive:()=>host.isConnected&&!host.hidden,enabled(){},dispose(){host.isConnected=false}}}},
   browser:{runtime:{connect(){const p={onMessage:signal(),onDisconnect:signal(),postMessage(){}};ports.push(p);return p},
     connectNative(){const p={onMessage:signal(),onDisconnect:signal(),messages:[],postMessage(m){this.messages.push(m)}};ports.push(p);return p}}}};
 vm.createContext(context);for(const name of ['douyin.js','douyin-current.js','direct-return.js','media.js'])vm.runInContext(fs.readFileSync(path.join(root,name),'utf8'),context);
 const flush=()=>{let n=0;while(timers.length){assert.ok(++n<100);timers.shift()()}};flush();
 const native=ports.find(p=>p.messages),network=ports.find(p=>!p.messages);
 native.onMessage.emit({action:'network_policy',douyin:true});flush();
 network.onMessage.emit({type:'network',page:context.location.href,candidates:[{kind:'file',url:first},{kind:'file',url:second}],douyin:[]});flush();
 const latest=()=>native.messages.at(-1).videos[0],snapshot=()=>{native.onMessage.emit({action:'snapshot'});return latest()};
 const click=(host=buttons.at(-1).host,trusted=true)=>{for(const fn of events.click||[])fn({isTrusted:trusted,composedPath:()=>[host],preventDefault(){},stopImmediatePropagation(){}});flush();return latest()};
 return {video,document,native,latest,snapshot,click,buttons,flush,insert(...addedNodes){mutation([{addedNodes}])},
   emit(type,event){for(const fn of events[type]||[])fn(event)},
   switchOwner(update=true){ownerId=other;if(update)props.awemeInfo=raw(other,second)}};
}
test('Douyin marks initial and replacement progress tracks as touch targets without handling the seek',()=>{
 const track=()=>({
   nodeType:1,localName:'xg-progress',querySelectorAll:()=>[],listeners:new Set(),
   addEventListener(type,fn,opts){assert.equal(type,'click');assert.equal(opts.passive,true);this.listeners.add(fn)}
 });
 const initial=track(),added=track(),nested=track();
 const f=fixture('https://www.douyin.com/',[initial]);
 f.native.onMessage.emit({action:'network_policy',douyin:false});
 f.insert(added,{nodeType:1,localName:'div',querySelectorAll:s=>s==='xg-progress'?[nested]:[]});
 f.insert(added);
 for(const bar of [initial,added,nested]){
   assert.equal(bar.listeners.size,1);
   for(const fn of bar.listeners)fn({isTrusted:true});
 }
 assert.equal(f.video.currentTime,3);
 assert.equal(f.latest().douyin_request,0);
 const unrelated=track();
 fixture('https://www.douyin.com.example/',[unrelated]).insert(unrelated);
 assert.equal(unrelated.listeners.size,0);
});
function feedProgress(){
 const f=fixture(), player={querySelectorAll:s=>s==='video'?[f.video]:[]};
 f.video.seekable={length:1,start:()=>0,end:()=>25};
 const bar={isConnected:true,closest:s=>s==='.xgplayer'?player:null,getBoundingClientRect:()=>({left:100,width:400,height:12})};
 const hit={closest:s=>s==='xg-progress.xgplayer-progress'?bar:null};
 const pointer=(type,x,extra={})=>f.emit(type,{isTrusted:true,isPrimary:true,pointerType:'touch',button:0,pointerId:4,
   target:hit,clientX:x,clientY:200,...extra});
 return {...f,bar,player,down:extra=>pointer('pointerdown',200,extra),up:(x=200,extra)=>pointer('pointerup',x,extra)};
}
test('unhandled taps and horizontal drags seek the active feed video only on release',()=>{
 const f=feedProgress();
 f.down();f.flush();assert.equal(f.video.currentTime,3);
 f.up();f.flush();assert.equal(f.video.currentTime,6.25);
 f.video.paused=true;f.video.seeking=true;f.down();f.up(400);f.flush();
 assert.equal(f.video.currentTime,18.75);assert.equal(f.video.paused,true);
 f.video.seeking=false;f.down();f.up(300);f.down();f.up(260);f.flush();assert.equal(f.video.currentTime,10);
});
test('a page seek wins, and an old gesture cannot seek another feed card or hidden video',()=>{
 for(const interrupt of [
   f=>f.emit('seeking',{target:f.video}),f=>f.switchOwner(false),f=>{f.video.currentSrc=second},
   f=>{f.document.hidden=true},f=>{f.bar.isConnected=false},f=>{f.video.mediaKeys={}},
   f=>{f.video.seekable.end=()=>2},f=>{f.player.querySelectorAll=()=>[f.video,{}]},
   f=>f.native.onMessage.emit({action:'pick_mode',on:true}),f=>f.emit('pagehide',{isTrusted:false}),
   f=>{f.video.parentElement.getAttribute=k=>k==='data-e2e-vid'?id:null}
 ]){
   const f=feedProgress();f.down();f.up();interrupt(f);f.flush();
   assert.equal(f.video.currentTime,3,String(interrupt));
 }
});
test('vertical swipes, cancelled, unrelated or synthetic input never trigger feed seeking',()=>{
 for(const input of [
   f=>f.down({isTrusted:false}),f=>f.down({pointerType:'mouse'}),f=>f.down({isPrimary:false}),
   f=>f.down({target:{}}),f=>{f.down();f.emit('pointercancel',{})}
 ]){
   const f=feedProgress();input(f);f.up();f.flush();assert.equal(f.video.currentTime,3,String(input));
 }
 const f=feedProgress();f.down();f.up(201,{clientY:255});f.flush();assert.equal(f.video.currentTime,3);
});
test('trusted current-card click works, preloaded files and same-Blob owner switches cannot reuse an old action',()=>{
 const f=fixture(),before=f.latest();assert.equal(before.douyin_ready,true);assert.equal(before.douyin_request,0);
 assert.equal(f.click(undefined,false).douyin_request,0);assert.equal(f.click().douyin_request,1);
 const old=f.buttons.at(-1).host;f.switchOwner(false);assert.equal(f.click(old).douyin_request,1);
 // The click above cannot nominate another owner; a fresh snapshot invalidates it.
 assert.equal(f.snapshot().douyin_ready,false);f.switchOwner();const after=f.snapshot();
 assert.equal(after.douyin.id,other);assert.notEqual(after.network_epoch,before.network_epoch);assert.equal(after.douyin_request,0);
 assert.equal(f.click(old).douyin_request,0);assert.equal(f.click().douyin_request,2);
 assert.equal(f.latest().douyin.observed_file,second);
});

test('off-screen VOD readiness and its old click retire when the feed presents an unsupported live card',()=>{
 const f=fixture('https://www.douyin.com/jingxuan?modal_id='+id);
 assert.equal(f.click().douyin_request,1);
 const old=f.buttons.at(-1).host;
 // Quest 2: the old card remains decoded and retains its valid owner/metadata
 // above the new live card, which has no supported VOD declaration.
 f.video.top=-901;
 assert.equal(f.snapshot().douyin_ready,false);
 assert.equal(f.latest().douyin_request,0);
 assert.equal(old.isConnected,false);
 f.video.top=0;
 assert.equal(f.snapshot().douyin_ready,true);
 assert.equal(f.latest().douyin_request,0,'Scrolling back cannot revive the earlier trusted click');
 assert.equal(f.click().douyin_request,2);
 f.document.hidden=true;
 f.native.onMessage.emit({action:'pause_media',token:5});f.flush();
 f.native.onMessage.emit({action:'suspend',keep_pause:true,pause_token:5});
 assert.equal(f.snapshot().douyin_ready,true,'Retained background visibility alone must not revoke the original bound video');
});
test('personal history and favorites require the same rendered owner and fresh click as the home feed',()=>{
 for(const page of ['https://www.douyin.com/user/self?showTab=record',
   'https://www.douyin.com/user/self?showTab=favorite&modal_id='+id,
   'https://www.douyin.com/jingxuan?modal_id='+id]){
   const f=fixture(page);assert.equal(f.latest().douyin_ready,true);
   assert.equal(f.latest().douyin.page,page);assert.equal(f.click().douyin_request,1);
   f.switchOwner(false);assert.equal(f.snapshot().douyin_ready,false);
 }
 for(const suffix of ['?modal_id='+other,'?modal_id='+id+'&modal_id='+id]){
   const f=fixture('https://www.douyin.com/user/self'+suffix);
   assert.equal(f.latest().douyin_ready,false);
 }
});
test('retained pause lease and return keep the bound page paused, reject stale revisions and never seek a replacement owner',()=>{
 const f=fixture(),initial=f.latest(),message={action:'restore_douyin',id:String(initial.id),epoch:initial.network_epoch,page:initial.frame,revision:initial.douyin.revision,time:20,play:false};
 f.native.onMessage.emit({action:'pause_media',token:5,playing_ids:[String(initial.id)]});f.flush();assert.equal(f.video.paused,true);
 f.native.onMessage.emit({action:'suspend',keep_pause:true,pause_token:5});f.native.onMessage.emit({action:'resume'});
 f.native.onMessage.emit({action:'release_pause_media',token:5,play:false});f.native.onMessage.emit({...message,revision:'bad'});assert.equal(f.video.currentTime,3);
 f.native.onMessage.emit(message);f.flush();assert.equal(f.video.currentTime,20);f.video.play();f.flush();assert.equal(f.video.paused,true);
 f.switchOwner();f.snapshot();f.video.currentTime=1;f.native.onMessage.emit(message);assert.equal(f.video.currentTime,1);
 f.video.play();f.flush();assert.equal(f.video.paused,false,'the return hold must not pause another programme');
});
