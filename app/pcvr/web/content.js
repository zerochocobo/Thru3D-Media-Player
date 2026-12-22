/* Joins the shared content scripts to the background host. The host hands its binding to a
 * setter that keeps it in this closure, so the page can reach neither. It comes a moment
 * after the document starts; reports wait for it. */
const Thru3DLink = (() => {
  let call = null, first = null, last = null; // linked by hand: a page can replace Array's methods
  // Every document takes the binding out of the page's sight, even one that has no use for it.
  let count = 0;
  const document = Math.random();
  const recent = [0, 0, 0, 0, 0, 0, 0, 0];
  Object.defineProperty(globalThis, THRU3D_TOKEN, {get() {}, set(f) {
    if (typeof f !== 'function') return;
    if (call) { // renewed for another document; anything said in between was lost
      for (let n = count > 8 ? count - 8 : 0; n < count; n++) call(recent[n % 8]);
      return;
    }
    call = f;
    for (; first; first = first.next) call(first.text);
    last = null;
  }});
  if (!/^https?:$/.test(location.protocol)) return null;
  const above = location.ancestorOrigins, top = new URL(above.length ? above[above.length - 1] : location.origin).hostname;
  if (!THRU3D_SITES.some(site => top === site || top.endsWith('.' + site))) return null;
  const ports = new Map(), stringify = JSON.stringify, parse = JSON.parse;
  let serial = 0;
  const say = message => {
    message.document = document;
    message.n = count + 1;
    const text = stringify(message);
    recent[count++ % 8] = text;
    if (call) { call(text); return; }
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
      if (m.close) { live = false; ports.delete(id); for (const f of end) f(port); }
      else for (const f of message) f(m.data);
    });
    say({port:id, open:name, native, url:location.href});
    return port;
  };
  Object.defineProperty(globalThis, THRU3D_TOKEN + 'r', {value:m => { ports.get(m?.port)?.(m); }});
  return {runtime:{id:'thru3d-pcvr', connect:({name}) => open(name, false), connectNative:name => open(name, true)}};
})();
