/* Bind the site's current public player declaration to the VOD graph Gecko received. */
const Thru3DMigu = (() => {
  'use strict';
  const maxPlaylistBytes = 768 * 1024;
  const lifetime = 30 * 60 * 1000;
  const programmeId = value => /^(?:[1-9][0-9]{5,14})$/.test(String(value)) ? String(value) : null;
  const duration = n => Number.isFinite(n) && n > 0 && n <= 172800;
  const playable = new Set(['video_can_play', 'start_playing', 'playing', 'paused', 'waiting']);
  const terminal = new Set(['ended', 'video_ended', 'error', 'video_error']);
  const ownerSelectors = {
    vertical: '#www-player-wrap1, #www-player-wrap2, #www-player-wrap3',
    detail: '#wPlayer',
    live: '#sport-live'
  };

  function address(value, base) {
    if (typeof value !== 'string' || !value || value.length > 16384) return null;
    try {
      const url = new URL(value, base);
      return /^https?:$/.test(url.protocol) && !url.username && !url.password && !url.port && !url.hash ? url : null;
    } catch (_) { return null; }
  }

  function page(value) {
    const url = address(value);
    if (url?.origin !== 'https://www.miguvideo.com') return null;
    const match = /^\/p\/(vertical|detail|live)\/([1-9][0-9]{5,14})$/.exec(url.pathname);
    return match ? {kind:match[1], id:match[2]} : null;
  }

  const playerBox = (video, route) => route ? video.closest?.(ownerSelectors[route.kind]) : null;

  function manifest(value) {
    const url = address(value);
    if (!url || !/(?:^|\.)miguvideo\.com$/.test(url.hostname) || !/\.m3u8$/i.test(url.pathname)) return null;
    const ids = url.searchParams.getAll('ProgramID');
    const id = ids.length === 1 ? programmeId(ids[0]) : null;
    return id ? {url,id} : null;
  }

  function matchesRoot(declared, observed) {
    const a = manifest(declared), b = manifest(observed);
    if (!a || !b || a.id !== b.id || b.url.protocol !== 'https:' || a.url.host !== b.url.host ||
        a.url.pathname !== b.url.pathname) return false;
    // The secure page adds a single cross-domain selector. Compare raw bytes
    // of the remaining query in order; the caller only uses observed URLs.
    const query = u => u.search.slice(1).split('&').filter(part => !part.startsWith('crossdomain='));
    return a.url.searchParams.getAll('crossdomain').length <= 1 && b.url.searchParams.getAll('crossdomain').length <= 1 &&
      query(a.url).join('&') === query(b.url).join('&');
  }

  function childAddress(text, root) {
    const base = manifest(root);
    if (!base || typeof text !== 'string' || text.length > 16384) return null;
    const child = manifest(text.trim());
    return child?.id === base.id && child.url.protocol === 'https:' && child.url.href !== base.url.href ? child.url.href : null;
  }

  function clearLeaf(text, base) {
    return manifest(base) ? Thru3DClearHls.leaf(text,line=>{
      const segment = address(line,base);
      return segment?.protocol==='https:' ? segment.href : null;
    }) : null;
  }

  function activeH264Leaf(view, video, id) {
    try {
      const page = view.wrappedJSObject;
      const player = page?.miguPlayer?.mPlayer;
      const engine = player?.app?.viewMap?.pc_video_view?.video?.hls;
      if (String(player?.playerInfo?.cid) !== id || player?.playerInfo?.codingType !== 'H264' ||
          engine?.media !== (video.wrappedJSObject || video)) return null;
      const leaf = manifest(engine.url);
      const playing = engine.streamController?.fragPlaying;
      return leaf?.id===id && leaf.url.protocol==='https:' && leaf.url.searchParams.getAll('videocodec').join(',')==='h264' &&
        matchesRoot(leaf.url.href, playing?.baseurl) ? leaf.url.href : null;
    } catch (_) { return null; }
  }

  function tracker(doc, changed) {
    const view = doc.defaultView;
    if (view !== view?.top || !page(view.location.href)) return null;
    const states = new Map();
    let document = view.location.href, revision = 0;

    function currentPage() {
      if (document !== view.location.href) {
        document = view.location.href;
        states.clear();
      }
      return page(document);
    }

    function reset(owner, previous = null) {
      const box = doc.getElementById(owner);
      const retired = previous ? Array.from(box?.querySelectorAll('video') || []).slice(0,8)
        .filter(video => video.currentSrc?.startsWith('blob:')).map(video => video.currentSrc) : [];
      const state = {revision:++revision,since:Date.now(),id:null,previous,retired,track:null,status:'',playedSource:'',whole:null,playType:''};
      states.set(owner,state);
      return state;
    }

    function observe(event) {
      const route = currentPage();
      if (!route || event.source !== view || event.origin !== view.location.origin || typeof event.data !== 'string' ||
          event.data.length > 262144 || !/^\{"type":"video_(?:request_playurl|status|type|playurl_code|watch_whole)","data":/.test(event.data)) return;
      let message;
      try { message = JSON.parse(event.data); } catch (_) { return; }
      const owner = /^#(wPlayer|www-player-wrap[123]|sport-live)$/.exec(message?.contonairId)?.[1];
      if (!owner || route.kind !== (owner==='sport-live' ? 'live' : owner==='wPlayer' ? 'detail' : 'vertical')) return;
      let state = states.get(owner);
      switch (message.type) {
        case 'video_request_playurl': {
          const whole = route.kind==='live' && state && !state.id ? state.whole : null;
          state = reset(owner,state?.id || state?.previous);
          state.whole = whole;
          break;
        }
        case 'video_watch_whole':
          if (route.kind!=='live' || typeof message.data?.watchWhole!=='boolean') return;
          // The same DOM player is reused for the paid live event and each highlight.
          state = reset(owner,state?.id || state?.previous);
          state.whole = message.data.watchWhole;
          break;
        case 'video_type': {
          const id = programmeId(message.data?.contId);
          if (!state) state = reset(owner);
          if (state.id && state.id !== id) state = reset(owner,state.id);
          if (state.track && state.track.id !== id) state.track = null;
          state.id = id;
          if (route.kind==='live') state.playType = message.data?.playType==='vod' ? 'vod' : '';
          break;
        }
        case 'video_playurl_code': {
          if (!state) state = reset(owner);
          const selected = message.data?.body?.urlInfo;
          const source = manifest(selected?.url);
          if (state.id && source && state.id !== source.id) return;
          const zeroOrAbsent = n => n == null || n === 0 || n === '0';
          const uncut = n => zeroOrAbsent(n) || n === -1 || n === '-1';
          const good = n => n === 200 || n === '200';
          const width = Number(selected?.mediaWidth), height = Number(selected?.mediaHeight);
          const unspecifiedSize = width === 20 && height === 0;
          if (!source || !good(message.data?.code) || !good(message.data?.playurlCode) ||
              !unspecifiedSize && ![width,height].every(n => Number.isInteger(n) && n>=1 && n<=16384) ||
              !zeroOrAbsent(selected.trySeeDuration) || !uncut(selected.truncationTime)) state.track = null;
          else state.track = {id:source.id,url:source.url.href,width,height,unspecifiedSize};
          break;
        }
        case 'video_status':
          if (!state) return;
          if (!playable.has(message.data) && !terminal.has(message.data)) return;
          state.status = message.data;
          break;
      }
      changed();
    }

    view.addEventListener('message',observe);
    function binding(video, live, graph, excluded) {
      const route = currentPage();
      const box = playerBox(video,route);
      if (!route || !box || doc.getElementById(box.id) !== box) return null;
      const state = states.get(box.id), track = state?.track;
      const source = video.currentSrc;
      const visible = v => {
        const rect = v.getBoundingClientRect();
        const style = view.getComputedStyle(v);
        return rect.width>0 && rect.height>0 && rect.right>0 && rect.bottom>0 &&
          rect.left<view.innerWidth && rect.top<view.innerHeight && style.visibility!=='hidden' && style.display!=='none' && style.opacity!=='0';
      };
      if (!track || !playable.has(state.status) || !state.id || state.id !== track.id || route.kind==='vertical' && route.id!==state.id ||
          route.kind==='live' && (state.whole!==true || state.playType!=='vod' || state.id===route.id) ||
          !video.isConnected || excluded(video) || !source?.startsWith('blob:') || video.readyState<2 || video.currentTime<=0 ||
          !duration(video.duration) || video.ended || !visible(video) ||
          ![video.videoWidth,video.videoHeight].every(n=>Number.isInteger(n)&&n>=1&&n<=16384) ||
          state.previous!==state.id && state.retired.includes(source) ||
          live.some(other=>other!==video && box.contains(other) && other.isConnected && !other.paused && !other.ended && visible(other))) return null;
      const now = Date.now();
      const eligible = graph.filter(row => row.id===state.id && row.started>=state.since-1500 && now-row.started>=0 && now-row.started<=lifetime &&
        Math.abs(video.duration-row.duration)<=.5 && row.observed===true);
      const declared = manifest(track.url).url;
      const exactSize = track.unspecifiedSize || video.videoWidth===track.width && video.videoHeight===track.height;
      const h264Leaf = !exactSize && route.kind==='live' && declared.searchParams.getAll('videocodec').join(',')==='h265'
        ? activeH264Leaf(view,video,state.id) : null;
      let matches = [];
      if (exactSize) matches = eligible.filter(row => matchesRoot(track.url,row.root));
      else if (h264Leaf) matches = eligible.filter(row => {
        const root = manifest(row.root)?.url;
        return root?.protocol==='https:' && root.host===declared.host && root.searchParams.getAll('videocodec').join(',')==='h264' &&
          matchesRoot(h264Leaf,row.url);
      });
      const selected = matches.length===1 ? matches[0] : null;
      if (!selected || video.paused && state.playedSource!==source) return null;
      if (!video.paused) state.playedSource=source;
      return {id:state.id,page:document,owner:box.id,revision:`${state.revision}:${selected.digest}`,
        source,width:video.videoWidth,height:video.videoHeight,duration:video.duration,root:selected.root,
        declared:track.url,manifest:selected.url,digest:selected.digest,
        ...(h264Leaf ? {h264_leaf:h264Leaf} : {}),
        ...(route.kind==='live'?{play_type:state.playType,whole:state.whole}:{})};
    }
    return {binding, close:()=>view.removeEventListener('message',observe)};
  }

  return {page,manifest,matchesRoot,childAddress,clearLeaf,tracker,playerBox,maxPlaylistBytes,lifetime};
})();
