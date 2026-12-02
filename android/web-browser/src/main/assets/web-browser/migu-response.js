/* Observe the two responses and completed media requests in the same Gecko document. */
const Thru3DMiguResponses = (context, publish) => {
  'use strict';
  const buffers = new WeakMap(), active = new Map();
  const filter = {urls:['https://*.miguvideo.com/*.m3u8*'],types:['xmlhttprequest','media','other']};

  function bag(state) {
    let data = buffers.get(state);
    if (data?.page === state.page) return data;
    data = {page:state.page,roots:new Map(),leaves:new Map(),received:new Map()};
    buffers.set(state,data);
    return data;
  }

  function remember(map, url, entry, capacity) {
    map.delete(url);
    map.set(url,entry);
    while (map.size > capacity) map.delete(map.keys().next().value);
  }

  function graphs(state) {
    if (!Thru3DMigu.page(state.page)) return [];
    const {roots,leaves} = bag(state), now = Date.now();
    return [...roots.values()].flatMap(root => {
      const leaf = leaves.get(root.child);
      if (!leaf || leaf.id !== root.id || leaf.started < root.started || now-root.started > Thru3DMigu.lifetime) return [];
      return leaf.observed ? [{id:root.id,root:root.url,url:leaf.url,duration:leaf.duration,digest:leaf.digest,started:root.started,observed:true}] : [];
    });
  }

  function release(entry, close) {
    clearTimeout(entry.timer);
    active.delete(entry.id);
    try { close ? entry.stream.close() : entry.stream.disconnect(); } catch (_) {}
  }

  async function complete(entry, request) {
    if (entry.status !== 200 || context(request) !== entry.state || buffers.get(entry.state) !== entry.bag) return;
    try {
      const bytes = new Uint8Array(entry.size);
      let offset = 0;
      for (const chunk of entry.chunks) { bytes.set(chunk, offset); offset += chunk.length; }
      const text = new TextDecoder('utf-8',{fatal:true}).decode(bytes);
      const child = Thru3DMigu.childAddress(text,entry.url);
      if (child) {
        remember(entry.bag.roots,entry.url,{child,url:entry.url,id:entry.programme,started:entry.started},8);
        publish(entry.state);
        return;
      }
      const leaf = Thru3DMigu.clearLeaf(text,entry.url);
      if (!leaf) return;
      const bytesDigest = await crypto.subtle.digest('SHA-256',bytes);
      if (context(request) !== entry.state || buffers.get(entry.state) !== entry.bag) return;
      const digest = Array.from(new Uint8Array(bytesDigest),n=>n.toString(16).padStart(2,'0')).join('');
      const observed = [...leaf.segments].some(uri => (entry.bag.received.get(uri) ?? 0) >= entry.started);
      remember(entry.bag.leaves,entry.url,{...leaf,url:entry.url,id:entry.programme,started:entry.started,digest,observed},4);
      publish(entry.state);
    } catch (_) {}
  }

  browser.webRequest.onBeforeRequest.addListener(request => {
    const state = context(request), parsed = Thru3DMigu.manifest(request.url);
    if (!state || !parsed || request.method!=='GET' || active.has(request.requestId) || active.size>=8) return;
    let stream;
    try { stream = browser.webRequest.filterResponseData(request.requestId); } catch (_) { return; }
    const entry = {id:request.requestId,state,bag:bag(state),url:parsed.url.href,programme:parsed.id,stream,
      status:0,started:Date.now(),size:0,chunks:[]};
    active.set(entry.id,entry);
    entry.timer = setTimeout(()=>release(entry,false),10000);
    stream.ondata = event => {
      try { stream.write(event.data); } catch (_) { release(entry,false); return; }
      entry.size += event.data.byteLength;
      if (entry.size > Thru3DMigu.maxPlaylistBytes) release(entry,false);
      else entry.chunks.push(new Uint8Array(event.data).slice());
    };
    stream.onerror = ()=>release(entry,false);
    stream.onstop = ()=>{
      if (active.get(entry.id) !== entry) return;
      release(entry,true);
      void complete(entry,request);
    };
  },filter,['blocking']);

  browser.webRequest.onHeadersReceived.addListener(request=>{
    const entry = active.get(request.requestId);
    if (entry && Thru3DMigu.manifest(request.url)?.url.href===entry.url) entry.status=request.statusCode;
  },filter);
  browser.webRequest.onBeforeRedirect.addListener(request=>{
    const entry=active.get(request.requestId);
    if(entry)release(entry,false);
  },filter);
  browser.webRequest.onCompleted.addListener(request=>{
    const state = context(request);
    if (!state || request.statusCode!==200 && request.statusCode!==206) return;
    const data = bag(state), now = Date.now();
    remember(data.received,request.url,now,512);
    let changed = false;
    for (const leaf of data.leaves.values()) {
      if (!leaf.observed && leaf.segments.has(request.url) && now >= leaf.started) {
        leaf.observed = true;
        changed = true;
      }
    }
    if (changed) publish(state);
  },{urls:['https://*/*'],types:filter.types});

  return {graphs,cancel(state){
    for(const entry of active.values()) if(entry.state===state)release(entry,false);
    buffers.delete(state);
  }};
};
