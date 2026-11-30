/* Official review page bridge. The native delegate is bound to one login
 * session; ordinary browser tabs never receive credentials or a bridge. */
(() => {
  'use strict';
  if (location.href !== 'https://i.xunlei.com/xlcaptcha/android.html' || window.top !== window) return;
  const port = browser.runtime.connectNative('thunder_login');
  let finished = false;
  let timer;
  // Step labels only (message names, result codes); never review data or keys.
  const label = value => String(value).replace(/[^A-Za-z0-9_.-]/g, '').slice(0, 48);
  const trace = event => { try { port.postMessage({type: 'trace', event}); } catch (_) { /* Port already closed. */ } };
  port.onDisconnect.addListener(() => { finished = true; clearInterval(timer); });
  port.onMessage.addListener(message => {
    if (finished || message.type !== 'review' || !message.review || timer) return;
    const page = window.wrappedJSObject;
    trace('review_received bridge_before=' + label(typeof page.XLJSWebViewBridge) + ' cb=' + label(typeof page.reviewCb));
    const sendMessage = (name, raw, callback) => {
      trace('send name=' + label(name) + ' raw=' + label(typeof raw) + ' cb=' + label(callback) + (finished ? ' after_finish' : ''));
      if (finished) return;
      if (name === 'nativeGetUserDeviceInfo' && callback === 'reviewCb' && typeof page.reviewCb === 'function') {
        page.reviewCb(cloneInto(message.review, window));
      } else if (name === 'nativeRecvOperationResult' && typeof raw === 'string' && raw.length < 16384) {
        try {
          const value = JSON.parse(raw);
          trace('result cmd=' + label(value.roCommand) + ' err=' + label(value.roErrorCode) +
            ' key=' + label(typeof value.roData?.creditkey) + ' len=' + (typeof value.roData?.creditkey === 'string' ? value.roData.creditkey.length : 0));
          if (value.roCommand === 'android_review' && String(value.roErrorCode) === '0' &&
              typeof value.roData?.creditkey === 'string' && value.roData.creditkey.length > 0 && value.roData.creditkey.length <= 8192) {
            port.postMessage({type: 'verified', credit_key: value.roData.creditkey});
            finished = true;
          }
        } catch (_) { trace('result_unparsable'); /* Invalid page results cannot complete a login. */ }
      }
    };
    page.XLJSWebViewBridge = cloneInto({sendMessage}, window, {cloneFunctions: true});
    trace('bridge_installed');
    let ticks = 0;
    timer = setInterval(() => {
      if (finished || ++ticks > 100) { clearInterval(timer); if (!finished) trace('review_cb_timeout'); return; }
      if (typeof page.reviewCb === 'function') {
        clearInterval(timer); trace('review_cb tick=' + ticks);
        page.reviewCb(cloneInto(message.review, window));
      }
    }, 50);
  });
  window.addEventListener?.('pagehide', () => trace('pagehide'));
  port.postMessage({type: 'ready'});
})();
