// In every page and background of an extension the player added, before its own code.
// WebView2 has no toolbar and no tab strip: each page here is a window of its own, and a background asking for the
// current tab always gets the first one. The page the viewer last saw stands in for it. Settings and permission
// requests would open windows on the desk, where nobody in a headset sees them; they go to the player by address.
(()=>{
  const c=globalThis.chrome;
  if(!c||!c.runtime||!c.runtime.id||!c.tabs||globalThis.__thru3d)return;
  Object.defineProperty(globalThis,'__thru3d',{value:1});
  const own='chrome-extension://'+c.runtime.id+'/',query=c.tabs.query.bind(c.tabs);
  const ask=q=>new Promise(done=>query(q,rows=>{void c.runtime.lastError;done(rows||[]);}));
  const answer=(work,then)=>{if(typeof then!=='function')return work;work.then(v=>then(v),()=>then());};
  const say=text=>{
    if(globalThis.window&&window===window.top)window.open(own+text);
    else c.tabs.create({url:own+text},()=>void c.runtime.lastError);
  };
  c.tabs.query=(q,then)=>answer((async()=>{
    const {active,highlighted,currentWindow,lastFocusedWindow,...rest}=q||{};
    if(active!==true&&highlighted!==true)return ask(currentWindow===undefined&&lastFocusedWindow===undefined?q||{}:{...rest,...active===undefined?{}:{active}});
    const seen=(await ask({})).filter(t=>!(t.url||'').startsWith(own)).sort((a,b)=>(b.lastAccessed||0)-(a.lastAccessed||0))[0];
    return seen?(await ask(rest)).filter(t=>t.id===seen.id):[];
  })(),then);
  c.runtime.openOptionsPage=then=>answer(Promise.resolve(say('thru3d-options')),then);
  if(c.permissions)c.permissions.request=(want,then)=>answer((async()=>{
    if(await new Promise(done=>c.permissions.contains(want,yes=>{void c.runtime.lastError;done(yes);})))return true;
    say('thru3d-grant?'+encodeURIComponent(JSON.stringify(want)));
    return false;
  })(),then);
})();
