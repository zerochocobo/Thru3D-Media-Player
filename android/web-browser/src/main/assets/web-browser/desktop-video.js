/* Tencent's initial list comes from an HTTP request before the player boots.
 * The player then uses navigator.userAgent for quality changes and fallback.
 * Keep both consistent, including when a video opens via in-page navigation.
 * Hongguo also uses the HTTP UA to select the 720p stream on supported episodes.
 * Codec probes, DRM, membership and Youku's certificate-gated touch policy stay native. */
(() => {
  'use strict';
  const desktop = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  const address = value => {
    try {
      const u = new URL(value);
      return u.protocol === 'https:' && !u.port && !u.username && !u.password ? u : null;
    } catch (_) { return null; }
  };
  const within = (host, domain) => host === domain || host.endsWith('.' + domain);
  const site = u => {
    if (!u || /^(?:login|passport|auth|sso|pay|cashier)\./i.test(u.hostname) ||
        /^\/(?:login|passport|auth|sso|pay|cashier)(?:[./_-]|$)/i.test(u.pathname)) return '';
    if (within(u.hostname, 'v.qq.com')) return 'tencent';
    if (within(u.hostname, 'youku.com')) return 'youku';
    if (within(u.hostname, 'hongguoduanju.com')) return 'hongguo';
    return '';
  };

  if (location.protocol !== 'moz-extension:') {
    if (location.protocol !== 'https:' || !site(address(location.href))) return;
    try {
      // Set a primitive on this document only. Never call a function supplied by the page.
      Object.defineProperty(window.wrappedJSObject.navigator, 'userAgent', {configurable:true, value:desktop});
    } catch (_) { /* A locked navigator keeps the browser default. */ }
    return;
  }

  const match = d => {
    const u = address(d.url);
    if (!u) return false;
    const target = site(u);
    if (d.type === 'main_frame' || d.type === 'sub_frame') return !!target;
    const source = site(address(d.documentUrl || d.originUrl));
    if (!source) return false;
    if (target) return source === target;
    // The sites also ask other hosts for metadata. Do not change unrelated QQ,
    // Taobao, login, payment or third-party traffic, even in the same tab.
    if (source === 'tencent') return within(u.hostname, 'qq.com') &&
      /^\/(?:vinfo_proxy|proxyhttp|getvinfo|getinfo)$/.test(u.pathname);
    return source === 'youku' && within(u.hostname, 'taobao.com') &&
      /^\/h5\/mtop\.youku\.play\.ups\.appinfo\.get\/[0-9.]+\/$/.test(u.pathname);
  };
  browser.webRequest.onBeforeSendHeaders.addListener(d => {
    if (!match(d)) return;
    const ua = d.requestHeaders?.find(h => h.name.toLowerCase() === 'user-agent');
    if (!ua || ua.value === desktop) return;
    ua.value = desktop;
    return {requestHeaders:d.requestHeaders};
  }, {urls:[
    'https://*.v.qq.com/*', 'https://*.youku.com/*', 'https://*.hongguoduanju.com/*',
    'https://*.qq.com/vinfo_proxy*', 'https://*.qq.com/proxyhttp*',
    'https://*.qq.com/getvinfo*', 'https://*.qq.com/getinfo*',
    'https://*.taobao.com/h5/mtop.youku.play.ups.appinfo.get/*'
  ]}, ['blocking', 'requestHeaders']);
})();
