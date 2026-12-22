/* Small, data-only adapter. Reference: yt-dlp bilibili.py extract_formats at
 * 34ea29166e37d6f16849217982d0429aafc463e8. No Python framework or signing code. */
const Thru3DBilibili = (() => {
  "use strict";
  const page = value => {
    try {
      const u = new URL(value), pgc = /^\/bangumi\/play\/((?:ep|ss)[1-9][0-9]{0,19})\/?$/.exec(u.pathname)?.[1];
      const playlist = /^\/(?:list\/(?:watchlater|ml[1-9][0-9]{0,19}|[1-9][0-9]{0,19})|medialist\/play\/[1-9][0-9]{0,19})\/?$/.test(u.pathname);
      if (['bvid', 'oid', 'p'].some(k => u.searchParams.getAll(k).length > 1)) return null;
      const bvid = u.searchParams.get('bvid'), oid = u.searchParams.get('oid');
      if (playlist && (bvid !== null && !/^BV[A-Za-z0-9]{10}$/.test(bvid) || oid !== null && !/^[1-9][0-9]{0,19}$/.test(oid))) return null;
      const id = pgc || /^\/video\/(BV[A-Za-z0-9]+|av[0-9]+)\/?$/.exec(u.pathname)?.[1] || (playlist ? bvid || (oid ? 'av' + oid : '') : null);
      const part = Number(u.searchParams.get('p') || 1);
      if (u.protocol !== 'https:' || u.hostname !== 'www.bilibili.com' || u.port || u.username || u.password ||
          id === null || id === undefined || !Number.isSafeInteger(part) || part < 1 || part > 10000) return null;
      return { id, part: pgc ? 1 : part, ...(pgc ? { pgc: true } : {}), ...(playlist ? {playlist:true} : {}) };
    } catch (_) { return null; }
  };
  // Same narrow rule as WebBrowserBilibiliPage.handoffPage. Do not rewrite
  // the actual page, media URLs or other query fields.
  const handoffPage = value => {
    if (!/^https:\/\/www\.bilibili\.com\/video\/(?:BV[A-Za-z0-9]{10}|av[0-9]+)\/?\?/.test(value) ||
        !value.includes('vd_source=') || !page(value)) return value;
    const base = value.split('#', 1)[0], at = base.indexOf('?');
    const fields = base.slice(at + 1).split('&');
    const source = fields.filter(f => f.split('=', 1)[0] === 'vd_source');
    if (source.length !== 1 || !/^vd_source=[A-Za-z0-9_-]{1,128}$/.test(source[0])) return value;
    const rest = fields.filter(f => f !== source[0]);
    return base.slice(0, at) + (rest.length ? '?' + rest.join('&') : '') + value.slice(base.length);
  };
  const sameDocumentPage = (a, b) => {
    const x = page(a), y = page(b);
    // SPA navigation keeps the document's original request documentUrl. The caller
    // separately enforces the tab/frame/document; each video still needs its own map.
    return !!x && !!y && !!x.pgc === !!y.pgc;
  };
  const view = (raw, requested) => {
    const v = raw?.code === 0 && raw.data?.View;
    const number = x => typeof x === 'number' ? Number.isSafeInteger(x) && x > 0 ? String(x) : '' : /^[1-9][0-9]{0,19}$/.test(x || '') ? x : '';
    if (!v || !/^BV[A-Za-z0-9]+$/.test(v.bvid || '') || !number(v.aid) ||
        requested.bvid && requested.bvid !== v.bvid || requested.aid && requested.aid !== number(v.aid) ||
        !(requested.bvid || requested.aid) || !Array.isArray(v.pages) || !v.pages.length || v.pages.length > 10000) return null;
    const pages = v.pages.map(p => ({page:p.page, cid:number(p.cid), duration:p.duration}));
    if (pages.some(p => !Number.isInteger(p.page) || p.page < 1 || p.page > 10000 || !p.cid ||
        !Number.isFinite(p.duration) || p.duration <= 0 || p.duration > 86400) || new Set(pages.map(p=>p.page)).size !== pages.length) return null;
    const result = {bvid:v.bvid, aid:number(v.aid), pages};
    return JSON.stringify(result).length <= 64 * 1024 ? result : null;
  };
  const viewIdentity = (views, value) => {
    const p = page(value); if (!p || p.pgc) return null;
    const v = views.find(v => v.bvid === p.id || 'av' + v.aid === p.id);
    const part = v?.pages?.find(part => part.page === p.part);
    return part ? {page:value, id:p.id, bvid:v.bvid, aid:v.aid, part:p.part, cid:part.cid, expected_duration:part.duration} : null;
  };
  // The initial public recommendation list can supply the first part before the
  // detail XHR arrives. It grants no stream/entitlement: playurl, exact observed
  // URLs and player duration must still agree before it can be handed off.
  const relatedIdentity = (related, value) => {
    const p = page(value); if (!p || p.pgc || p.part !== 1 || !Array.isArray(related)) return null;
    const v = related.slice(0, 64).find(v => v.bvid === p.id || 'av' + v.aid === p.id);
    if (!v || ![v.aid, v.cid].every(n => Number.isSafeInteger(n) && n > 0) ||
        !Number.isFinite(v.duration) || v.duration <= 0 || v.duration > 86400) return null;
    return {page:value,id:p.id,bvid:v.bvid,aid:String(v.aid),part:1,cid:String(v.cid),expected_duration:v.duration};
  };
  const sameIdentity = (data, identity) => !!data && !!identity &&
    (!data.avid || data.avid === identity.aid) &&
    (identity.pgc || data.id === identity.id || data.id === 'av' + identity.aid ||
      /^BV[A-Za-z0-9]{10}$/.test(identity.bvid || '') && data.id === identity.bvid);
  const mediaCid = value => {
    try {
      const u = new URL(value);
      // New representations use a decorated filename; the canonical directory still
      // identifies the full UGC part. Do not mistake those files for loose DASH segments.
      const directory = /^\/(?:v1\/resource\/)?upgcxcode\/\d{1,3}\/\d{1,3}\/([1-9][0-9]{0,19})\/[A-Za-z0-9_-]{1,160}\.m4s$/.exec(u.pathname)?.[1];
      const filename = /\/([1-9][0-9]{0,19})-[^/]+\.m4s$/.exec(u.pathname)?.[1];
      if (directory && filename && directory !== filename) return null;
      return directory || filename || null;
    } catch (_) { return null; }
  };
  // Called only for addresses declared by a bound Bilibili playurl response/SSR.
  // CDN domains and HTTPS ports are not a second trust registry. Native selection
  // requires this exact URL to have been requested by the same browser document.
  const address = (value, cid) => {
    try {
      const u = new URL(value);
      return typeof value === 'string' && value.length <= 8192 && u.protocol === 'https:' &&
        (!u.port || Number(u.port) >= 1) && !u.username && !u.password && !u.hash &&
        (!mediaCid(value) || mediaCid(value) === cid) ? value : null;
    } catch (_) { return null; }
  };
  const normalize = (raw, identity) => {
    try {
      if (!identity || !/^[1-9][0-9]{0,19}$/.test(String(identity.cid)) || !page(identity.page) || raw.code !== 0) return null;
      const d = raw.data;
      if (!d || d.is_preview || d.is_trial || d.has_drm || d.is_drm || d.drm_tech_type || !d.dash ||
          [125, 126].includes(d.quality) || !Number.isInteger(d.quality)) return null;
      const duration = Number(d.timelength) / 1000;
      if (!Number.isFinite(duration) || duration <= 0 || duration > 86400 || !Array.isArray(d.dash.video) ||
          !Array.isArray(d.dash.audio) || d.dash.video.length > 64 || d.dash.audio.length > 32) return null;
      const track = (t, video) => {
        // API quality is the requested/default tier; the web player's ABR can use another
        // offered SDR representation. Selection still requires an actually observed URL.
        if (!t || !Number.isInteger(t.id) || (video && [125, 126].includes(t.id))) return null;
        const urls = [t.baseUrl || t.base_url, ...(t.backupUrl || t.backup_url || []).slice(0, 8)]
          .map(u => address(u, identity.cid)).filter(Boolean);
        const codec = t.codecs;
        if (!urls.length || typeof codec !== 'string' || codec.length > 100 ||
            !(video ? /^(avc1|hev1|hvc1|av01)\./ : /^mp4a\./).test(codec)) return null;
        const rate = String(t.frameRate || t.frame_rate || '0').split('/').map(Number);
        const fps = rate.length === 2 ? rate[0] / rate[1] : rate[0];
        if (video && (!Number.isInteger(t.width) || !Number.isInteger(t.height) || t.width < 1 || t.height < 1 ||
            t.width > 8192 || t.height > 8192 || !Number.isFinite(fps) || fps <= 0 || fps > 240)) return null;
        return { id: t.id, urls, codec, width: video ? t.width : 0, height: video ? t.height : 0, fps: video ? fps : 0 };
      };
      const video = d.dash.video.map(t => track(t, true)).filter(Boolean);
      const audio = d.dash.audio.map(t => track(t, false)).filter(Boolean);
      if (!video.length || !audio.length) return null;
      const result = { ...identity, quality: d.quality, duration, video, audio };
      return JSON.stringify(result).length <= 96 * 1024 ? result : null;
    } catch (_) { return null; }
  };
  // PGC v2 uses a distinct envelope and explicit whole/preview status. Never infer
  // entitlement from a long duration: some previews report the full episode length.
  const normalizePgc = (raw, identity) => {
    try {
      const p = page(identity.page); if (!p?.pgc) return null;
      const envelope = raw?.data?.code !== undefined ? raw.data : raw;
      if (envelope?.code !== 0) return null;
      const d = envelope.result || envelope.data;
      // The observed /ogv/player/playview response declares whole/preview but omits
      // play_check. Only that exact endpoint may omit it; contradictory checks fail.
      if (!d || d.play_video_type !== 'whole' ||
          (d.play_check ? d.play_check.play_detail !== 'PLAY_WHOLE' : identity.api !== 'ogv_playview')) return null;
      const ep = String(d.supplement?.ogv_episode_info?.episode_id || '');
      const season = String(d.supplement?.ogv_season_info?.season_id || '');
      const cid = String(d.arc?.cid || ''), aid = String(d.arc?.aid || '');
      if (![ep, season, cid, aid].every(x => /^[1-9][0-9]{0,19}$/.test(x)) ||
          (p.id.startsWith('ep') ? p.id !== 'ep' + ep : p.id !== 'ss' + season) ||
          identity.ep && identity.ep !== ep || identity.cid && identity.cid !== cid) return null;
      const info = d.video_info;
      return normalize({code: 0, data: info}, {page: identity.page, id: p.id, part: 1,
        cid, aid, ep, season, pgc: true, whole: true, expected_duration: Number(info?.timelength) / 1000});
    } catch (_) { return null; }
  };
  const merge = (previous, current) => {
    if (!previous || !current || previous.id !== current.id || previous.cid !== current.cid ||
        previous.ep !== current.ep || previous.duration !== current.duration || previous.avid !== current.avid) return current;
    const result = {...current};
    for (const key of ['video','audio']) result[key] = current[key].map(track => {
      const old = previous[key].find(t => t.id === track.id && t.codec === track.codec && t.width === track.width && t.height === track.height && t.fps === track.fps);
      return old ? {...track,urls:[...new Set([...old.urls,...track.urls])].slice(-9)} : track;
    });
    return JSON.stringify(result).length <= 96 * 1024 ? result : current;
  };
  // A playurl entry can be a 302 dispatcher. Bind only the successful final GET
  // from that exact request chain, never a similar filename seen elsewhere.
  // The network record (including headers) stays keyed to the final URL.
  const bindRedirects = (data, requests) => {
    const redirects = requests.filter(r => r.kind === 'file' && r.original_url && r.original_url !== r.url &&
      [200, 206].includes(r.bilibili_http_status) && mediaCid(r.url) === data.cid && address(r.url, data.cid));
    if (!redirects.length) return data;
    const declared = new Set([...data.video, ...data.audio].flatMap(t => t.urls));
    const bind = track => {
      const targets = redirects.filter(r => track.urls.includes(r.original_url) && !declared.has(r.url))
        .map(r => r.url);
      if (!targets.length) return track;
      const urls = [...new Set([...targets, ...track.urls])].slice(0, 9);
      return {...track, urls};
    };
    const bound = {...data, video:data.video.map(bind), audio:data.audio.map(bind)};
    return JSON.stringify(bound).length <= 96 * 1024 ? bound : data;
  };
  // Scheduling hint only: wait for both observed tracks before pausing a loading
  // player. Native validation still checks the complete pair after the pause.
  const ready = (data, requests, width, height, quality = 0) => {
    if (!data || width <= 0 || height <= 0) return false;
    const urls = new Set(requests.filter(r => r.kind === 'file').map(r => r.url));
    return data.video.some(t => (!quality || t.id === quality) && t.width === width && t.height === height && t.urls.some(u => urls.has(u))) &&
      data.audio.some(t => t.urls.some(u => urls.has(u)));
  };
  const episode = (document, value) => {
    const p = page(value); if (!p?.pgc) return null;
    if (p.id.startsWith('ep')) return p.id.slice(2);
    const canonical = page(document.querySelector?.('link[rel="canonical"]')?.href || '');
    return canonical?.id.startsWith('ep') ? canonical.id.slice(2) : null;
  };
  // Parse an inline JSON assignment as data; never evaluate site script or getters.
  const assignment = (document, name) => {
    let count = 0, size = 0;
    // Large UGC collections embed every episode in videoData. Read their bounded
    // SSR envelope, then remember() retains only the current public part map.
    // Keep the smaller limit for playinfo and other assignments.
    const stateEnvelope = name === '__INITIAL_STATE__';
    const scriptLimit = (stateEnvelope ? 8 : 2) * 1024 * 1024;
    const scanLimit = (stateEnvelope ? 12 : 4) * 1024 * 1024;
    for (const script of document.querySelectorAll('script:not([src])')) {
      const text = script.textContent || '';
      if (++count > 128 || (size += text.length) > scanLimit) return null;
      if (text.length > scriptLimit) continue;
      const marker = new RegExp('(?:^|[;\\s])(?:window\\.|(?:const|let|var)\\s+)' + name + '\\s*=\\s*').exec(text);
      if (!marker) continue;
      const start = marker.index + marker[0].length;
      if (text[start] !== '{') continue;
      let depth = 0, quoted = false, escaped = false;
      for (let i = start; i < text.length; i++) {
        const c = text[i];
        if (quoted) { if (escaped) escaped = false; else if (c === '\\') escaped = true; else if (c === '"') quoted = false; }
        else if (c === '"') quoted = true;
        else if (c === '{') depth++;
        else if (c === '}' && --depth === 0) {
          try { return JSON.parse(text.slice(start, i + 1)); } catch (_) { return null; }
        }
      }
    }
    return null;
  };
  let savedState = null, savedPlayinfo = null, savedPgc = null;
  const remember = scripts => {
    const source = { querySelectorAll: () => scripts };
    const state = assignment(source, '__INITIAL_STATE__'), v = state?.videoData;
    if (v && Array.isArray(v.pages) && v.pages.length <= 10000) {
      // Retain only public part/recommendation identities and durations, not account,
      // creator, ranking or personalization fields accompanying them.
      const reduced = { cid: state.cid, related: Array.isArray(state.related) ? state.related.slice(0,64).map(v=>({bvid:v.bvid,aid:v.aid,cid:v.cid,duration:v.duration})) : [], videoData: { bvid: v.bvid, aid: v.aid, cid: v.cid,
        pages: v.pages.map(p => ({ page: p.page, cid: p.cid, duration: p.duration })) } };
      if (JSON.stringify(reduced).length <= 256 * 1024) savedState = reduced;
    }
    if (typeof location !== 'undefined' && page(location.href)?.pgc)
      savedPgc = normalizePgc(assignment(source, 'playurlSSRData'), {page: location.href}) || savedPgc;
    const play = assignment(source, '__playinfo__');
    if (play && JSON.stringify(play).length <= 1024 * 1024) savedPlayinfo = play;
  };
  // The site's SSR state script removes itself synchronously after execution. A mutation
  // record retains that detached SCRIPT node; reading its text needs no page-world bridge.
  if (typeof document !== 'undefined' && typeof location !== 'undefined' && page(location.href)) {
    const observer = new MutationObserver(records => {
      const scripts = [];
      for (const record of records) {
        if (record.target?.nodeName === 'SCRIPT' && !record.target.src) scripts.push(record.target);
        for (const node of [...record.addedNodes, ...record.removedNodes])
          if (node.nodeName === 'SCRIPT' && !node.src) scripts.push(node);
        if (scripts.length >= 128) break;
      }
      if (scripts.length) remember([...new Set(scripts)].slice(0, 128));
    });
    observer.observe(document, { childList: true, subtree: true });
    addEventListener('DOMContentLoaded', () => {
      remember(document.querySelectorAll('script:not([src])')); observer.disconnect();
    }, { once: true });
    addEventListener('pagehide', event => { if (!event.persisted) { observer.disconnect(); savedState = null; savedPlayinfo = null; savedPgc = null; } }, { once: true });
  }
  let initialStatus = 'not_read';
  const initial = (document, value) => {
    initialStatus = 'unsupported_page';
    const p = page(value); if (!p) return null;
    if (p.pgc) {
      const ep = episode(document, value);
      initialStatus = ep ? 'mapped' : 'episode_missing';
      if (!ep) return null;
      const data = normalizePgc(assignment(document, 'playurlSSRData'), {page: value, ep}) ||
        (savedPgc?.ep === ep && savedPgc.id === p.id ? savedPgc : null);
      return { identity: {page: value, id: p.id, part: 1, pgc: true, ep}, data };
    }
    const state = assignment(document, '__INITIAL_STATE__') || savedState, v = state?.videoData;
    initialStatus = !state ? 'initial_json_missing' : !v ? 'video_data_missing' : 'page_map_mismatch';
    if (!v || ![v.bvid, 'av' + v.aid].includes(p.id) || !Array.isArray(v.pages)) {
      const identity = relatedIdentity(state?.related, value);
      if (identity) { initialStatus = 'mapped'; return {identity, data:null}; }
      return null;
    }
    const part = v.pages.find(part => part.page === p.part);
    const cid = String(part?.cid || '');
    initialStatus = 'part_missing';
    if (!/^[1-9][0-9]{0,19}$/.test(cid)) return null;
    const identity = { page: value, id: p.id, bvid:v.bvid, aid: String(v.aid || ''), part: p.part, cid, expected_duration: Number(part.duration) };
    // Inline playinfo belongs only to the original part; keep its CID binding immutable.
    const loadedCid = String(state.cid || v.cid || '');
    const data = loadedCid === cid ? normalize(assignment(document, '__playinfo__') || savedPlayinfo || {}, identity) : null;
    initialStatus = 'mapped';
    return { identity, data };
  };
  const liveRoom = value => {
    try {
      const u = new URL(value);
      if (u.origin !== 'https://live.bilibili.com' || u.username || u.password) return null;
      return /^\/([1-9][0-9]{0,19})\/?$/.exec(u.pathname)?.[1] || null;
    } catch (_) { return null; }
  };
  const livePlaylist = (value, child = false) => {
    if (typeof value !== 'string' || !value || value.length > 16384) return false;
    try {
      const u = new URL(value);
      return u.protocol === 'https:' && !u.port && !u.username && !u.password && !u.hash &&
        (/(?:^|\.)bilivideo\.(?:com|cn)$/.test(u.hostname) ||
          child && /\.smtcdns\.net$/.test(u.hostname)) && /\.m3u8$/i.test(u.pathname);
    } catch (_) { return false; }
  };
  const liveRendition = (value, stream, quality) => {
    if (!livePlaylist(value) || typeof stream !== 'string' || !/^[A-Za-z0-9_-]{1,128}$/.test(stream)) return false;
    const address = new URL(value);
    const qualities = address.searchParams.getAll('qn');
    return address.pathname.split('/').includes(stream) && qualities.length === 1 && qualities[0] === String(quality);
  };
  const livePlaylistBody = (value, text) => {
    if (!livePlaylist(value, true) || typeof text !== 'string' || text.length > 65536) return null;
    const lines = text.replace(/^\uFEFF/, '').split(/\r?\n/).map(line => line.trim()).filter(Boolean);
    if (lines[0] !== '#EXTM3U' || lines.length > 256 ||
        lines.some(line => /^#EXT-X-(?:KEY|SESSION-KEY|ENDLIST|DISCONTINUITY|BYTERANGE)(?::|$)/.test(line))) return null;
    const variants = lines.filter(line => line.startsWith('#EXT-X-STREAM-INF:'));
    if (!variants.length) {
      return lines.some(line => /^#EXT-X-MEDIA-SEQUENCE:[0-9]+$/.test(line)) &&
        lines.some(line => line.startsWith('#EXT-X-MAP:')) &&
        lines.some(line => line.startsWith('#EXTINF:')) ? {leaf:true} : null;
    }
    const addresses = lines.filter(line => !line.startsWith('#'));
    if (variants.length !== 1 || addresses.length !== 1 ||
        lines.indexOf(addresses[0]) !== lines.indexOf(variants[0]) + 1 ||
        lines.some(line => /^#EXT-X-(?:MEDIA|I-FRAME-STREAM-INF|DEFINE)(?::|$)/.test(line))) return null;
    try {
      const base = new URL(value), child = new URL(addresses[0], base);
      return child.href !== base.href && livePlaylist(child.href, true) ? {child:child.href} : null;
    } catch (_) { return null; }
  };
  const liveDeclaration = (document, video, href) => {
    const room = liveRoom(href);
    if (!room || !video?.isConnected || video.ended || video.mediaKeys || video.duration !== Infinity ||
        !video.currentSrc?.startsWith('blob:https://live.bilibili.com/') || !video.videoWidth || !video.videoHeight ||
        document.querySelector('#live-player video') !== video) return null;
    try {
      if (!(video.getVideoPlaybackQuality().totalVideoFrames > 0)) return null;
      const view = document.defaultView?.wrappedJSObject;
      const response = view?.__NEPTUNE_IS_MY_WAIFU__?.roomInitRes;
      const data = response?.data, player = view?.livePlayer;
      if (response?.code !== 0 || data?.encrypted !== false || data.is_locked !== false ||
          data.is_hidden !== false || data.live_status !== 1 ||
          ![data.room_id, data.short_id].some(id => String(id) === room) ||
          player?.getVideoEl() !== (video.wrappedJSObject || video)) return null;
      const info = player.getPlayerInfo(), quality = Number(info?.quality);
      if (info?.liveStatus !== 1 || info.hdrType !== 0 || info.eotf !== 0 ||
          !Number.isSafeInteger(quality) || quality < 1 || quality > 100000 || !livePlaylist(info.playurl)) return null;
      const stream = typeof info.streamName === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(info.streamName) ?
        info.streamName : '';
      return {room, quality, url:info.playurl, page:href, stream};
    } catch (_) { return null; }
  };
  return { page, handoffPage, sameDocumentPage, view, viewIdentity, sameIdentity, mediaCid, address, normalize, normalizePgc, merge, bindRedirects, ready, episode, initial, initialStatus: () => initialStatus,
    liveRoom, livePlaylist, liveRendition, livePlaylistBody, liveDeclaration };
})();
