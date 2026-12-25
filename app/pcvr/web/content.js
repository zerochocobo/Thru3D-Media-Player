/* Joins the shared content scripts to the background host. The host hands its binding to a
 * setter that keeps it in this closure, so the page can reach neither. It comes a moment
 * after the document starts; reports wait for it. */
const Thru3DLink = (() => {
  let call = null, first = null, last = null; // linked by hand: a page can replace Array's methods
  // Every document takes the binding out of the page's sight, even one that has no use for it.
  let count = 0, opens = null, newest = null; // the ports still open, in order
  const document = Math.random();
  const KEEP = 24, recent = {__proto__:null};
  // Whatever is said while the binding is being handed over is lost, so speak right after it.
  const later = queueMicrotask;
  let handed = false;
  const speak = fresh => {
    handed = true;
    for (let o = opens; o; o = o.next) call(o.text); // without its opening, a port's later reports are ignored
    if (fresh) for (let row = first; row; row = row.next) call(row.text);
    else for (let n = count > KEEP ? count - KEEP : 0; n < count; n++) call(recent[n % KEEP]);
    first = last = null;
  };
  Object.defineProperty(globalThis, THRU3D_TOKEN, {get() {}, set(f) {
    if (typeof f !== 'function') return;
    const fresh = !call; // or renewed for another document; anything said in between was lost
    if (fresh) call = f;
    handed = false;
    later(() => speak(fresh));
  }});
  if (!/^https?:$/.test(location.protocol)) return null;
  const above = location.ancestorOrigins, top = new URL(above.length ? above[above.length - 1] : location.origin).hostname;
  if (!THRU3D_SITES.some(site => top === site || top.endsWith('.' + site))) return null;
  // iQIYI at random gives a browser with AV1 its films as DASH, which its adapter does not read. Without
  // AV1 it gives the same films in the form that it always gives the headset.
  if (top === 'iqiyi.com' || top.endsWith('.iqiyi.com')) {
    const av1 = type => /av01/i.test(String(type));
    const hide = (owner, name, answer) => {
      const real = owner?.[name];
      if (typeof real === 'function') owner[name] = {[name](type) { return av1(type) ? answer : Reflect.apply(real, this, arguments); }}[name];
    };
    hide(globalThis.MediaSource, 'isTypeSupported', false);
    hide(globalThis.ManagedMediaSource, 'isTypeSupported', false);
    hide(HTMLMediaElement.prototype, 'canPlayType', '');
    const real = globalThis.MediaCapabilities?.prototype.decodingInfo;
    if (real) MediaCapabilities.prototype.decodingInfo = function decodingInfo(wanted) {
      return av1(wanted?.video?.contentType) ? Promise.resolve({supported:false, smooth:false, powerEfficient:false}) : Reflect.apply(real, this, arguments);
    };
  }
  const ports = new Map(), stringify = JSON.stringify, parse = JSON.parse;
  let serial = 0;
  const shut = port => {
    for (let before = null, o = opens; o; before = o, o = o.next) if (o.port === port) {
      if (before) before.next = o.next; else opens = o.next;
      if (newest === o) newest = before;
      return;
    }
  };
  const say = message => {
    message.document = document;
    message.n = count + 1;
    const text = stringify(message);
    recent[count++ % KEEP] = text;
    if (message.open) {
      const row = {port:message.port, text, next:null};
      if (newest) newest.next = row; else opens = row;
      newest = row;
    } else if (message.close) shut(message.port);
    if (handed) { call(text); return; }
    const row = {text, next:null};
    if (last) last.next = row; else first = row;
    last = row;
  };
  const open = (name, native) => {
    const id = ++serial, message = [], end = [];
    let live = true;
    const port = {name, onMessage:{addListener:f => message.push(f)}, onDisconnect:{addListener:f => end.push(f)},
      postMessage(data) { if (!live) throw new Error('Port closed'); say({port:id, data}); },
      disconnect() { if (live) { live = false; ports.delete(id); say({port:id, close:true}); } }};
    ports.set(id, m => {
      if (m.close) { live = false; ports.delete(id); shut(id); for (const f of end) f(port); }
      else for (const f of message) f(m.data);
    });
    say({port:id, open:name, native, url:location.href});
    return port;
  };
  Object.defineProperty(globalThis, THRU3D_TOKEN + 'r', {value:m => { ports.get(m?.port)?.(m); }});
  return {runtime:{id:'thru3d-pcvr', connect:({name}) => open(name, false), connectNative:name => open(name, true)}};
})();
