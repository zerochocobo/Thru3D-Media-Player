/* Observe public VOD metadata, the exact master and received media in Gecko. */
const Thru3DCctvResponses = (context, publish) => {
  const states = new WeakMap(), active = new Map();
  const filter = {urls:['https://vdn.apps.cntv.cn/api/getHttpVideoInfo.do*',...Thru3DCctv.requestPatterns('.m3u8')]};
  let revision = 0;
  function bag(state) {
    let data = states.get(state);
    if (data?.page===state.page) return data;
    data = {page:state.page,api:new Map(),masters:new Map(),leaves:new Map(),received:new Map()};
    states.set(state,data);
    return data;
  }

  function remember(map, key, item, limit) {
    map.delete(key);
    map.set(key,item);
    while (map.size>limit) map.delete(map.keys().next().value);
  }

  function graphs(state) {
    const {api,masters,leaves} = bag(state), now = Date.now(), results = [];
    for (const leaf of leaves.values()) {
      const declaration = api.get(leaf.id)?.value;
      const master = declaration && masters.get(declaration.root);
      const size = master?.tracks.get(leaf.url);
      if (!size || !leaf.observedAt || now-leaf.observedAt>Thru3DCctv.lifetime) continue;
      const difference = Math.abs(leaf.duration-declaration.duration);
      // CCTV sometimes reports whole seconds for a programme whose HLS timeline has fractional segments.
      const roundedSeconds = Number.isInteger(declaration.duration) && difference<1;
      if (!roundedSeconds && difference>Math.max(.25,leaf.duration*.0002)) continue;
      results.push({id:leaf.id,root:declaration.root,manifest:leaf.url,...size,duration:leaf.duration,count:leaf.segments.size,
        clearHls:declaration.clearHls,clearFiles:declaration.clearFiles,observedAt:leaf.observedAt,digest:leaf.digest,revision:leaf.revision});
    }
    return results;
  }

  function release(entry, close) {
    clearTimeout(entry.timer);
    active.delete(entry.request.requestId);
    try { close ? entry.stream.close() : entry.stream.disconnect(); } catch (_) {}
  }

  async function complete(entry) {
    const {request,state,data} = entry;
    if (entry.status!==200 || context(request)!==state || states.get(state)!==data) return;
    try {
      const bytes = new Uint8Array(entry.size);
      let offset = 0;
      for (const chunk of entry.chunks) { bytes.set(chunk,offset); offset+=chunk.length; }
      const body = new TextDecoder('utf-8',{fatal:true}).decode(bytes);
      if (entry.apiId) {
        if (data.api.get(entry.apiId)?.pending!==entry) return;
        remember(data.api,entry.apiId,{value:Thru3DCctv.declaration(body,entry.apiId)},4);
      } else {
        const resource = entry.resource;
        const previousMaster = data.masters.get(resource.url), previousLeaf = data.leaves.get(resource.url);
        if (Math.max(previousMaster?.started || 0,previousLeaf?.started || 0)>entry.started) return;
        const tracks = Thru3DCctv.master(body,resource);
        if (tracks) {
          data.leaves.delete(resource.url);
          remember(data.masters,resource.url,{tracks,started:entry.started},6);
        }
        else {
          data.masters.delete(resource.url);
          const leaf = Thru3DClearHls.leaf(body,line=>{
            const segment = Thru3DCctv.resource(line,'.ts',resource.url);
            return segment?.id===resource.id ? segment.url : null;
          });
          if (!leaf) {
            data.leaves.delete(resource.url);
            publish(state);
            return;
          }
          const hash = new Uint8Array(await crypto.subtle.digest('SHA-256',bytes));
          const digest = Array.from(hash,n=>n.toString(16).padStart(2,'0')).join('');
          if (context(request)!==state || states.get(state)!==data) return;
          const previous = data.leaves.get(resource.url);
          if (Math.max(data.masters.get(resource.url)?.started || 0,previous?.started || 0)>entry.started) return;
          const sameBytes = previous?.digest===digest;
          let observedAt = sameBytes ? previous.observedAt : 0;
          for (const uri of leaf.segments) {
            const received = data.received.get(uri) || 0;
            if (received>=entry.started) observedAt = Math.max(observedAt,received);
          }
          remember(data.leaves,resource.url,{...leaf,...resource,digest,started:entry.started,observedAt,
            revision:sameBytes ? previous.revision : `${++revision}:${digest}`},8);
        }
      }
      publish(state);
    } catch (_) {}
  }

  browser.webRequest.onBeforeRequest.addListener(request=>{
    const state = context(request);
    if (!state || request.method!=='GET') return;
    const apiId = Thru3DCctv.apiId(request.url), resource = Thru3DCctv.resource(request.url,'.m3u8');
    if (!apiId && !resource) return;
    const data = bag(state);
    if (apiId) {
      remember(data.api,apiId,{},4);
      publish(state);
    }
    if (active.size>=12 || active.has(request.requestId)) return;
    let stream;
    try { stream=browser.webRequest.filterResponseData(request.requestId); } catch (_) { return; }
    const entry = {request,state,data,apiId,resource,stream,status:0,size:0,chunks:[],started:Date.now()};
    if (apiId) remember(data.api,apiId,{pending:entry},4);
    active.set(request.requestId,entry);
    entry.timer = setTimeout(()=>release(entry,false),10000);
    stream.ondata = event=>{
      try { stream.write(event.data); } catch (_) { release(entry,false); return; }
      entry.size += event.data.byteLength;
      if (entry.size>(apiId ? 128*1024 : Thru3DClearHls.maxBytes)) release(entry,false);
      else entry.chunks.push(new Uint8Array(event.data).slice());
    };
    stream.onerror = ()=>release(entry,false);
    stream.onstop = ()=>{
      if (active.get(request.requestId)!==entry) return;
      release(entry,true);
      void complete(entry);
    };
  },filter,['blocking']);
  browser.webRequest.onHeadersReceived.addListener(request=>{
    const entry = active.get(request.requestId);
    if (entry?.request.url===request.url) entry.status=request.statusCode;
  },filter);
  browser.webRequest.onBeforeRedirect.addListener(request=>{
    const entry = active.get(request.requestId);
    if (entry) release(entry,false);
  },filter);
  browser.webRequest.onCompleted.addListener(request=>{
    const state = context(request), segment = Thru3DCctv.resource(request.url,'.ts');
    if (!state || !segment || request.method!=='GET' || ![200,206].includes(request.statusCode)) return;
    const data = bag(state), now = Date.now();
    remember(data.received,segment.url,now,512);
    let changed = false;
    for (const leaf of data.leaves.values()) {
      if (!leaf.segments.has(segment.url)) continue;
      changed ||= !leaf.observedAt;
      leaf.observedAt = now;
    }
    if (changed) publish(state);
  },{urls:Thru3DCctv.requestPatterns('.ts')});

  return {graphs,cancel(state){
    for (const entry of active.values()) if (entry.state===state) release(entry,false);
    states.delete(state);
  }};
};
