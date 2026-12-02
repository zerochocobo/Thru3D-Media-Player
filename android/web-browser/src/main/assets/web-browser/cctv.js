/* CCTV's actual Video.js rendition, linked to the responses in the same document. */
const Thru3DCctv = (() => {
  'use strict';
  const guid = /^[a-f0-9]{32}$/;
  const matchPath = /^\/20\d{2}\/(?:0[1-9]|1[0-2])\/(?:0[1-9]|[12]\d|3[01])\/VIDE[A-Za-z0-9]{16,30}\.shtml$/;
  const externalCdn = 'dh5wx.cntv.kfcbest.com';
  const requestPatterns = extension => ['*.v.cntv.cn', externalCdn].map(host=>`https://${host}/*${extension}*`);
  const lifetime = 2 * 60 * 60 * 1000;
  const ownerSelector = '#_video_player.video-js';
  const size = n => Number.isInteger(n) && n >= 1 && n <= 16384;

  function address(value, base) {
    if (typeof value !== 'string' || !value || value.length > 4096) return null;
    try {
      const url = new URL(value,base);
      return url.protocol==='https:' && !url.username && !url.password && !url.port && !url.hash ? url : null;
    } catch (_) { return null; }
  }

  function page(value) {
    const url = address(value);
    return url?.origin==='https://tv.cctv.com' && matchPath.test(url.pathname) ? url.href : null;
  }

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
    return root?.id===id && duration>0 && duration<=172800 ? {id,root:root.url,duration} : null;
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

  const playerBox = video => video.closest?.(ownerSelector);

  function binding(doc, video, graph, excluded) {
    const document = page(doc.location.href), box = playerBox(video);
    if (!document || !box || doc.getElementById('_video_player')!==box || !video.isConnected || excluded(video) ||
        video.readyState<2 || video.currentTime<=0 || video.ended || !video.currentSrc?.startsWith('blob:https://tv.cctv.com/') ||
        !size(video.videoWidth) || !size(video.videoHeight) || !Number.isFinite(video.duration) ||
        !Thru3DPlayButton.visible(video) || Array.from(box.querySelectorAll('video')).filter(v=>Thru3DPlayButton.visible(v)).length!==1) return null;
    try {
      const view = doc.defaultView.wrappedJSObject;
      const id = view?.guid;
      if (!guid.test(id)) return null;
      const player = view.videojs?.getPlayer('_video_player');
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
      const {revision,digest} = matches[0];
      return {id,page:document,source:video.currentSrc,root:root.url,manifest:leaf.url,revision,digest,
        width:video.videoWidth,height:video.videoHeight,duration:video.duration};
    } catch (_) { return null; }
  }

  return {page,apiId,resource,requestPatterns,declaration,master,playerBox,binding,lifetime};
})();
