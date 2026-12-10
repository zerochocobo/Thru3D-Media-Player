/* Hongguo preloads adjacent episodes and initially serves a ten-second preview. */
const Thru3DHongguo = (() => {
  const origin = 'https://hongguoduanju.com';
  const current = (videos, requests) => {
    const matches = videos.filter(video => {
      if (!video.isConnected || video.ended || video.seeking || video.mediaKeys ||
          video.readyState < 2 || !video.videoWidth || !video.videoHeight || !video.played.length ||
          video.closest('[aria-hidden="true"]') || !Thru3DPlayButton.visible(video)) return false;
      const source = video.currentSrc;
      if (!source.startsWith('https://') || source.startsWith(origin + '/video/public/')) return false;
      return requests.some(r => r.kind === 'file' && (r.url === source || r.original_url === source));
    });
    return matches.length === 1 ? matches[0] : null;
  };

  const create = (read, changed) => {
    let control, overlay, target, source, epoch, page, request = 0, clickedAt = 0;
    const clear = () => {
      control?.dispose();
      overlay?.remove();
      overlay = control = target = null;
      clickedAt = 0;
    };
    const activate = () => {
      const active = read();
      if (!target || active?.video !== target || active.generation !== epoch || target.currentSrc !== source || location.href !== page) return;
      clickedAt = Date.now(); request++; changed();
    };
    // The site's gesture layer covers the video and consumes taps to pause it.
    const hitsButton = event => event.isTrusted && control?.interactive() && event.composedPath().includes(control.host);
    for (const type of ['pointerdown','mousedown','touchstart','pointerup','mouseup','touchend']) {
      addEventListener(type, event => { if (hitsButton(event)) event.stopImmediatePropagation(); }, true);
    }
    addEventListener('click', event => {
      if (!hitsButton(event)) return;
      event.preventDefault(); event.stopImmediatePropagation(); activate();
    }, true);
    const sync = () => {
      const next = read();
      if (!next || !document.body) { clear(); return null; }
      const {video, generation} = next;
      if (video !== target || video.currentSrc !== source || generation !== epoch ||
          location.href !== page || !control?.host.isConnected || overlay?.parentElement !== document.body) {
        clear();
        target = video; source = video.currentSrc; epoch = generation; page = location.href;
        overlay = document.createElement('span');
        overlay.dataset.thru3dPlayOverlay = 'hongguo';
        overlay.style.cssText = 'position:fixed;pointer-events:none;z-index:2147482990;';
        document.body.append(overlay);
        control = Thru3DPlayButton.create(document, overlay, 'hongguo', activate);
      }
      const rect = video.getBoundingClientRect();
      Object.assign(overlay.style, {left:rect.left+'px', top:rect.top+'px', width:rect.width+'px', height:rect.height+'px'});
      return {video, request: clickedAt && Date.now() - clickedAt < 15000 ? request : 0};
    };
    return {sync, clear};
  };
  return {origin, current, create};
})();
