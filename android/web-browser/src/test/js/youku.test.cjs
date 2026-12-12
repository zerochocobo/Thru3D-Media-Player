const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const y=vm.runInNewContext(fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/youku.js'),'utf8')+'\nThru3DYouku',{URL,getComputedStyle:e=>e.style||{}});
const page='https://v.youku.com/v_show/id_XOTUxMzg4NDMy.html';
const manifest='https://new-related-cdn.example/hls/current.m3u8?signature=exact';
const raw=()=>({api:'mtop.youku.play.ups.appinfo.get',ret:['SUCCESS::调用成功'],data:{e:{code:0},enc:0,data:{
  preview:{thumb:['https://images.example/preview.jpg'],timespan:'1000'},
  video:{encodeid:'XOTUxMzg4NDMy',seconds:702.08,drm_type:'default'},stream:[{drm_type:'default',m3u8_url:manifest,width:960,height:540,milliseconds_video:702079}]}}});
test('official escaped programme IDs match UPS without decoding media URLs or signed selectors',()=>{
  const id='XNjUxMzU5NjI3Mg==',encoded='https://v.youku.com/v_show/id_XNjUxMzU5NjI3Mg%3D%3d.html';
  const r=raw();r.data.data.video.encodeid=id;
  assert.equal(y.page(encoded).id,id);assert.equal(y.normalize(r,encoded).id,id);
  assert.equal(y.normalize(r,encoded).streams[0].url,manifest);
  for(const path of ['id_Xbad%2Fpath.html','id_Xbad%253D.html','id_Xbad%zz.html'])
    assert.equal(y.page('https://v.youku.com/v_show/'+path),null);
});
function dom(){
  const box={},layer={},adLayer={style:{},getBoundingClientRect:()=>({width:100,height:60})};
  const main={isConnected:true,readyState:4,currentSrc:'blob:https://v.youku.com/current',duration:702.079,videoWidth:960,videoHeight:540,paused:false,
    closest:s=>s==='#ykPlayer'?box:s==='#ykPlayer .video-layer'?layer:null};
  const ad={isConnected:true,paused:false,ended:false,closest:s=>s==='#ykPlayer'?box:s==='.advertise-layer'?adLayer:null};
  return {main,ad,adLayer};
}
test('observed UPS wrapper binds the public programme ID and full declared duration',()=>{
  const r=y.normalize(y.json('mtopjsonp1('+JSON.stringify(raw())+');'),page);
  assert.equal(r.id,'XOTUxMzg4NDMy');assert.equal(r.duration,702.08);assert.equal(r.streams[0].url,manifest);
  assert.equal(r.streams[0].duration,702.079);
  assert.equal(y.page('https://v.youku.com.evil.example/v_show/id_XOTUxMzg4NDMy.html'),null);
  assert.equal(y.page(page.replace('https:','http:')),null);
});
test('wrong/current episode, encrypted/error metadata and undeclared partial previews are rejected',()=>{
  for(const mutate of [r=>r.data.data.video.encodeid='XOTHER',r=>r.data.enc=1,r=>r.data.e.code=1,
    r=>r.ret=['FAIL::error'],r=>r.data.data.video.drm_type='cbcs',r=>r.data.data.stream[0].drm_type='cbcs',
    r=>r.data.data.stream[0].milliseconds_video=60000,r=>r.data.data.stream[0].m3u8_url='https://user:secret@cdn.example/v.m3u8']){
    const r=raw();mutate(r);assert.equal(y.normalize(r,page),null);
  }
});
test('visible advertising blocks takeover even if its main programme is already loaded',()=>{
  const r=y.normalize(raw(),page),{main,ad,adLayer}=dom();
  assert.equal(y.owner([r],page,[main,ad]),null);
  ad.paused=true;assert.equal(y.owner([r],page,[main,ad]),null);
  adLayer.style.display='none';assert.equal(y.owner([r],page,[main,ad]),main);
  assert.equal(y.owner([r],page,[main,{...main}]),null);
  main.mediaKeys={};assert.equal(y.owner([r],page,[main]),null);
});
test('matches the decoded size and exact observed HLS; never borrows an ad, neighbouring or changed signed URL',()=>{
  const r=y.normalize(raw(),page),{main}=dom();
  const b=y.binding(main,[r],[{kind:'hls',url:manifest}],page,[main]);
  assert.equal(b.manifests[0],manifest);assert.equal(b.declared_drm,'default');
  for(const url of [manifest+'&other=1',manifest.replace('exact','different'),'https://ad.example/ad.m3u8'])
    assert.equal(y.binding(main,[r],[{kind:'hls',url}],page,[main]),null);
  main.videoWidth=640;assert.equal(y.binding(main,[r],[{kind:'hls',url:manifest}],page,[main]),null);
});
test('secure transport upgrade preserves every signed selector and uses only the actual request URL',()=>{
  const r=raw();r.data.data.stream[0].m3u8_url=manifest.replace('https:','http:');
  const {main}=dom(),record=y.normalize(r,page);
  const b=y.binding(main,[record],[{kind:'hls',url:manifest}],page,[main]);
  assert.equal(b.manifests[0],manifest);
  assert.equal(y.sameManifest(manifest,manifest.replace('https:','http:')),false);
  assert.equal(y.sameManifest(record.streams[0].url,manifest+'&new=selector'),false);
  assert.equal(y.sameManifest(record.streams[0].url,manifest.replace('new-related-cdn','other-cdn')),false);
});
test('Youku documents lose their touch markers; other sites and plain contexts are left alone',()=>{
  const source=fs.readFileSync(path.join(__dirname,'../../main/assets/web-browser/youku.js'),'utf8')+'\nThru3DYouku';
  const agent='Mozilla/5.0 (X11; Linux x86_64; rv:159.0) Gecko/20100101 Firefox/159.0';
  const scope=href=>{
    function Navigator(){}
    Object.defineProperty(Navigator.prototype,'userAgent',{configurable:true,get:()=>agent});
    Object.defineProperty(Navigator.prototype,'maxTouchPoints',{configurable:true,get:()=>5});
    const view={Navigator,navigator:new Navigator(),ontouchstart:null,ontouchend:null};
    return {location:{href},wrappedJSObject:view};
  };
  const exported=vm.runInNewContext(source,{URL,exportFunction:f=>f});
  const youku=scope(page);
  assert.equal(exported.hideTouch(youku),true);
  assert.equal('ontouchstart' in youku.wrappedJSObject,false);
  assert.equal('ontouchend' in youku.wrappedJSObject,false);
  assert.equal(youku.wrappedJSObject.navigator.maxTouchPoints,0);
  assert.equal(youku.wrappedJSObject.navigator.userAgent,agent);
  const other=scope('https://www.youtube.com/watch?v=x');
  assert.equal(exported.hideTouch(other),false);
  assert.equal('ontouchstart' in other.wrappedJSObject,true);
  assert.equal(other.wrappedJSObject.navigator.maxTouchPoints,5);
  for(const lookalike of ['https://youku.com.example/','http://v.youku.com/','https://notyouku.com/'])assert.equal(exported.site(lookalike),false);
  assert.equal(y.hideTouch(scope(page)),false);
});
