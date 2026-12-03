/* CCTV's actual Video.js rendition, linked to the responses in the same document. */
const Thru3DCctv = (() => {
  'use strict';
  const guid = /^[a-f0-9]{32}$/;
  const matchPath = /^\/20\d{2}\/(?:0[1-9]|1[0-2])\/(?:0[1-9]|[12]\d|3[01])\/(VIDE|ARTI)[A-Za-z0-9]{16,30}\.shtml$/;
  const externalCdn = 'dh5wx.cntv.kfcbest.com';
  const requestPatterns = extension => ['*.v.cntv.cn', externalCdn].map(host=>`https://${host}/*${extension}*`);
  const lifetime = 2 * 60 * 60 * 1000;
  const size = n => Number.isInteger(n) && n >= 1 && n <= 16384;

  function address(value, base) {
    if (typeof value !== 'string' || !value || value.length > 4096) return null;
    try {
      const url = new URL(value,base);
      return url.protocol==='https:' && !url.username && !url.password && !url.port && !url.hash ? url : null;
    } catch (_) { return null; }
  }

  function documentRoute(value) {
    const url = address(value);
    const route = url && matchPath.exec(url.pathname)?.[1];
    if (route==='VIDE' && url.hostname==='tv.cctv.com') return {url,playerId:'_video_player'};
    if (route==='ARTI' && url.hostname==='news.cctv.com') return {url,playerId:'myFlash_player',mountId:'myFlash'};
    return null;
  }

  const page = value => documentRoute(value)?.url.href || null;

  function apiId(value) {
    const url = address(value);
    if (url?.origin!=='https://vdn.apps.cntv.cn' || url.pathname!=='/api/getHttpVideoInfo.do') return null;
    const ids = url.searchParams.getAll('pid');
    return ids.length===1 && guid.test(ids[0]) ? ids[0] : null;
  }

  function resource(value, extension, base) {
    const url = address(value,base);
    if (!url || !(/^[a-z0-9-]+\.v\.cntv\.cn$/.test(url.hostname) || url.hostname===externalCdn) ||
        !url.pathname.endsWith(extension)) return null;
    const ids = url.pathname.split('/').filter(part=>guid.test(part));
    return ids.length===1 ? {url:url.href,id:ids[0]} : null;
  }

  function clearSource(value, id, extension) {
    const url = address(value);
    if (!url || !url.pathname.endsWith(extension)) return null;
    if (extension === '.m3u8') {
      return ['newcntv.qcloudcdn.com','hls.cntv.lxdns.com'].includes(url.hostname) &&
        url.pathname.startsWith('/asp/hls/') && url.pathname.split('/').includes(id) ? url.href : null;
    }
    return url.hostname==='vod.cntv.lxdns.com' &&
      new RegExp(`(?:^|[^a-f0-9])${id}(?:[^a-f0-9]|$)`).test(url.pathname) ? url.href : null;
  }

  function declaration(text, id) {
    if (!guid.test(id) || typeof text!=='string' || text.length>128*1024) return null;
    let data;
    try {
      const jsonp = /^[A-Za-z_$][\w$]*\s*\(([\s\S]+)\)\s*;?$/.exec(text.trim());
      data = JSON.parse(jsonp ? jsonp[1] : text);
    } catch (_) { return null; }
    if (data?.status!=='001' || data.public!=='1' || data.is_preview!=='0' ||
        data.is_protected!=='0' || data.is_invalid_copyright!=='0') return null;
    const root = resource(data.manifest?.hls_h5e_url,'.m3u8');
    const total = data.video?.totalLength;
    const duration = typeof total==='string' && /^\d+(?:\.\d+)?$/.test(total) ? Number(total) : 0;
    if (root?.id!==id || !(duration>0 && duration<=172800)) return null;
    // The webpage owns H5E playback. The same public response can explicitly
    // publish ordinary MP4 files and a separate ordinary HLS rendition.
    const clearHls = clearSource(data.hls_url,id,'.m3u8');
    const clearFiles = [...new Set(['chapters4','chapters3','chapters2','chapters'].map(key=>{
      const parts = data.video?.[key];
      return Array.isArray(parts) && parts.length===1 ? clearSource(parts[0]?.url,id,'.mp4') : null;
    }).filter(Boolean))];
    return clearHls || clearFiles.length ? {id,root:root.url,duration,clearHls,clearFiles} : null;
  }

  function master(text, root) {
    if (typeof text!=='string' || text.length>32*1024) return null;
    const lines = text.trim().split(/\r?\n/).map(line=>line.trim()).filter(Boolean);
    if (lines[0]!=='#EXTM3U' || lines.some(line=>/^#EXT(?:INF|\-X\-(?:KEY|SESSION-KEY|MEDIA:|DEFINE))/.test(line))) return null;
    const tracks = new Map();
    for (let i=1; i<lines.length; i++) {
      if (!lines[i].startsWith('#EXT-X-STREAM-INF:')) {
        if (!lines[i].startsWith('#')) return null;
        continue;
      }
      const attrs = lines[i].slice('#EXT-X-STREAM-INF:'.length);
      const resolution = /(?:^|,)\s*RESOLUTION\s*=\s*(\d{1,5})x(\d{1,5})\s*(?=,|$)/.exec(attrs);
      const width = Number(resolution?.[1]), height = Number(resolution?.[2]);
      const target = resource(lines[++i],'.m3u8',root.url);
      if (!size(width) || !size(height) || target?.id!==root.id || target.url===root.url ||
          tracks.has(target.url) || tracks.size>=16) return null;
      tracks.set(target.url,{width,height});
    }
    return tracks.size ? tracks : null;
  }

  function binding(doc, video, graph, excluded, includeSeeking = false) {
    const route = documentRoute(doc.location.href);
    if (!route) return null;
    const {url,playerId,mountId} = route;
    const box = video.closest?.(`#${playerId}.video-js`);
    const seeking = video.seeking;
    if (!box || doc.getElementById(playerId)!==box || !video.isConnected || excluded(video) ||
        (seeking && !includeSeeking) || video.readyState<(seeking ? 1 : 2) || video.currentTime<=0 || video.ended || !video.currentSrc?.startsWith(`blob:${url.origin}/`) ||
        !size(video.videoWidth) || !size(video.videoHeight) || !Number.isFinite(video.duration) ||
        !Thru3DPlayButton.visible(video) || Array.from(box.querySelectorAll('video')).filter(v=>Thru3DPlayButton.visible(v)).length!==1) return null;
    try {
      const view = doc.defaultView.wrappedJSObject;
      const config = mountId ? view?.playerParas : null;
      if (mountId && (config?.divId!==mountId || config.t!=='news' || !doc.getElementById(mountId)?.contains(box))) return null;
      const id = mountId ? config.videoCenterId : view?.guid;
      if (!guid.test(id)) return null;
      const player = view.videojs?.getPlayer(playerId);
      const tech = player?.tech_;
      const engine = tech?.vhs || tech?.hls || tech?.hls_;
      if (!engine || tech.el_!==(video.wrappedJSObject || video) || engine.mediaSourceUrl_!==video.currentSrc) return null;
      const track = engine.playlists?.media?.();
      if (track?.endList!==true || !Array.isArray(track.segments)) return null;
      const root = resource(player.currentSrc(),'.m3u8');
      const leaf = resource(track.resolvedUri,'.m3u8');
      if (root?.id!==id || leaf?.id!==id || root.url===leaf.url) return null;
      const matches = graph.filter(item=>item.id===id && item.root===root.url && item.manifest===leaf.url &&
        item.width===video.videoWidth && item.height===video.videoHeight && item.count===track.segments.length &&
        Math.abs(item.duration-video.duration)<=.25 && Date.now()-item.observedAt<=lifetime);
      if (matches.length!==1) return null;
      const {revision,digest,clearHls,clearFiles} = matches[0];
      return {id,page:url.href,source:video.currentSrc,root:root.url,manifest:leaf.url,revision,digest,
        clear_hls:clearHls || '',clear_files:clearFiles,
        width:video.videoWidth,height:video.videoHeight,duration:video.duration};
    } catch (_) { return null; }
  }

  return {page,apiId,resource,requestPatterns,declaration,master,binding,lifetime};
})();
