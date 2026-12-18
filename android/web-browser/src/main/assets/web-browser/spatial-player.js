/* Match the decoded picture to the VR player's own source declarations. */
const Thru3DSpatialPlayer = (() => {
  'use strict';
  const layouts = new Set(['STEREO_180_LR', 'STEREO_180_TB', 'STEREO_360_LR', 'STEREO_360_TB', 'MONO_360']);
  const fileTypes = new Set(['video/mp4', 'video/webm']);
  const manifestTypes = new Set(['application/x-mpegurl', 'application/vnd.apple.mpegurl']);
  const mime = source => (source.getAttribute('type') || '').split(';')[0].trim().toLowerCase();
  const sources = player => [...player.querySelectorAll(':scope > source[src]')].filter(source =>
    source.getAttribute('src').trim() && /^https?:\/\//i.test(source.src));
  const layout = (source, player) => source.getAttribute('format') || player.getAttribute('format') || '';

  // Reuse the component on any site. An autoplaying thumbnail alone should
  // never take over a feed, even if it is the only playing video.
  function autoPlay(player, gesture) {
    if (gesture?.player === player && gesture.page === location.href && performance.now() - gesture.at < 30000) return true;
    return /^video(?:\.|$)/i.test(document.querySelector('meta[property="og:type"]')?.content?.trim() || '');
  }

  // Delight moves its source nodes onto an off-document video when playback starts.
  // Read the component's reference, then use Gecko's native DOM view for all media operations.
  function contentVideo(players) {
    if (players.length !== 1 || typeof XPCNativeWrapper !== 'function') return null;
    try {
      const element = players[0].wrappedJSObject?.contentElement;
      if (!element) return null;
      const video = XPCNativeWrapper(element);
      return video instanceof HTMLVideoElement && video.ownerDocument === document ? video : null;
    } catch (_) { return null; }
  }

  function current(video, players, requests, content) {
    if (players.length !== 1 || !video.currentSrc) return null;
    const player = players[0];
    const moved = video === content ? sources(video) : [];
    const matches = (moved.length ? moved : sources(player)).filter(source => source.src === video.currentSrc || requests.some(r =>
      r.url === video.currentSrc && r.original_url === source.src));
    if (matches.length !== 1) return null;
    const source = matches[0], format = layout(source, player);
    if (source.getAttribute('compatibility') === '2d') return null;
    return {layout: format, immersiveFile: fileTypes.has(mime(source)) && layouts.has(format)};
  }

  // A MediaSource URL names no file. Only use a manifest fetched for the video
  // inside this component, and only when its declaration is unambiguous.
  function manifestLayout(video, players, requests) {
    if (players.length !== 1 || !video.currentSrc?.startsWith('blob:')) return '';
    const player = players[0];
    let element = video;
    while (element && !element.closest?.('dl8-video')) element = element.getRootNode?.().host;
    if (element?.closest?.('dl8-video') !== player) return '';
    const matches = sources(player).filter(s => manifestTypes.has(mime(s)) && requests.some(r =>
      r.kind === 'hls' && (s.src === r.url || s.src === r.original_url)));
    return matches.length === 1 ? layout(matches[0], player) : '';
  }

  // Use the component's source order for a manual handoff before its video is accessible.
  function declared(player, requests) {
    const candidates = sources(player).filter(s => layouts.has(layout(s, player)) && s.getAttribute('compatibility') !== '2d' &&
      (fileTypes.has(mime(s)) || manifestTypes.has(mime(s))));
    const observed = source => requests.filter(r => r.kind === (fileTypes.has(mime(source)) ? 'file' : 'hls') &&
      (source.src === r.url || source.src === r.original_url));
    const loaded = candidates.filter(source => observed(source).length);
    if (loaded.length > 1) return null;
    const source = loaded[0] || candidates[0];
    if (!source) return null;
    const network = observed(source);
    if (new Set(network.map(r => r.url)).size > 1) return null;
    return {source: source.src, layout: layout(source, player), network};
  }
  // Let the site initialize its selected quality and its own media request on a toolbar press.
  // Target the visible play control itself. Do not click through a dialog or another overlay.
  function startCover(player, doc) {
    const buttons = player.querySelectorAll('button.dl8-play-button');
    if (buttons.length !== 1 || buttons[0].disabled) return false;
    const button = buttons[0], rect = button.getBoundingClientRect();
    if (rect.width <= 0 || rect.height <= 0 ||
        !button.contains(doc.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2))) return false;
    button.click();
    return true;
  }
  return {autoPlay, contentVideo, current, declared, manifestLayout, startCover};
})();
