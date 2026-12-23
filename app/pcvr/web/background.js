/* The site adapters are written against Gecko's extension API. This host gives the
 * same background scripts that API on WebView2, from DevTools protocol events.
 * It runs in a hidden view that never loads a web page. */
const Thru3DHost = send => {
  'use strict';
  const RUNTIME = 'thru3d-pcvr';
  const TYPES = {Media:'media', XHR:'xmlhttprequest', Fetch:'xmlhttprequest', Script:'script', Image:'image',
    Stylesheet:'stylesheet', Font:'font', Ping:'ping', WebSocket:'websocket', Manifest:'web_manifest'};
  const tabs = new Map(), requests = new Map(), ports = new Map(), waiting = new Map();
  let serial = 0;

  const event = () => {
    const rows = [];
    return {rows, addListener(run, filter, extra) { rows.push({run, extra:extra || [], accepts:accepts(filter)}); }};
  };
  const accepts = filter => {
    if (!filter) return () => true;
    const patterns = (filter.urls || []).map(p => {
      const m = /^(\*|https?):\/\/(\*|(?:\*\.)?[^/*]+)(\/.*)$/.exec(p);
      if (!m) return () => p === '<all_urls>';
      const path = new RegExp('^' + m[3].replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*') + '$');
      const host = m[2].replace(/^\*\./, '');
      return u => (m[1] === '*' ? /^https?:$/.test(u.protocol) : u.protocol === m[1] + ':') &&
        (m[2] === '*' || u.hostname === host || m[2].startsWith('*.') && u.hostname.endsWith('.' + host)) &&
        path.test(u.pathname + u.search);
    });
    return d => {
      if (filter.types && !filter.types.includes(d.type)) return false;
      try { const u = new URL(d.url); return patterns.some(p => p(u)); } catch (_) { return false; }
    };
  };
  const web = Object.fromEntries(['onBeforeRequest','onBeforeSendHeaders','onSendHeaders','onHeadersReceived',
    'onBeforeRedirect','onCompleted','onErrorOccurred'].map(n => [n, event()]));
  const fire = (name, d) => {
    for (const row of web[name].rows) if (row.accepts(d)) try { row.run(d); } catch (e) { send({log:name + ' ' + e}); }
  };
  const call = (tab, session, method, params) => new Promise((resolve, reject) => {
    const id = ++serial;
    waiting.set(id, {resolve, reject});
    send({call:id, tab, session:session || '', method, params});
  });
  const list = headers => Object.entries(headers || {}).flatMap(([name, value]) =>
    String(value).split('\n').map(v => ({name, value:v})));

  // The page keeps its response. This hands the adapter a copy once it is complete,
  // so writes, close and disconnect have nothing to forward.
  const filterResponseData = id => {
    const r = requests.get(id);
    if (!r) throw new Error('Unknown request');
    const stream = {ondata:null, onstop:null, onerror:null, onstart:null, status:'transferringdata', error:'',
      write() {}, close() { this.status = 'closed'; }, disconnect() { this.status = 'disconnected'; },
      suspend() {}, resume() {}};
    r.streams.push(stream);
    return stream;
  };
  const port = (id, name, post, gone) => {
    const message = event(), end = event();
    let open = true;
    return {name, onMessage:message, onDisconnect:end,
      postMessage(m) { if (!open) throw new Error('Port closed'); post(JSON.parse(JSON.stringify(m))); },
      disconnect() { if (open) { open = false; gone(); } },
      take(m) { if (open) for (const row of message.rows) try { row.run(m); } catch (e) { send({log:'port ' + e}); } },
      finish() { if (open) { open = false; for (const row of end.rows) try { row.run(this); } catch (_) {} } }};
  };
  const connect = event();
  const browser = {
    webRequest:{...web, filterResponseData},
    runtime:{id:RUNTIME, onConnect:connect,
      connectNative() { throw new Error('No native background port'); }},
    cookies:{getAll:({url, domain}) => new Promise((resolve, reject) => {
      const id = ++serial;
      waiting.set(id, {resolve, reject});
      send({cookies:id, url:url || 'https://' + domain + '/'});
    })}
  };

  const frame = (tab, name, create = true) => {
    let f = tab.frames.get(name);
    if (!f && create) {
      f = {id:tab.frames.size ? ++tab.next : 0, name, parent:-1, url:'', loader:''};
      tab.frames.set(name, f);
    }
    return f;
  };
  const drop = (tab, name, session, keep) => {
    for (const [id, p] of [...ports]) if (p.tab === tab.id && (name === undefined || p.frame === name) &&
      (session === undefined || p.session === session) && !keep?.has(`${p.session}/${p.context}`)) {
      tab.past.add(`${p.session}/${p.context}`);
      close(id);
    }
  };
  const close = id => {
    const p = ports.get(id);
    if (!p) return;
    ports.delete(id);
    if (p.queue) return; // never announced, so it may still be asked for again
    ended.add(id + ' ' + p.document);
    while (ended.size > 2048) ended.delete(ended.keys().next().value);
    if (p.native) send({native:'close', port:id, tab:p.tab});
    else p.port.finish();
  };
  const evaluate = (p, message) => {
    const json = JSON.stringify(message).replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
    call(p.tab, p.session, 'Runtime.evaluate', {contextId:p.context, silent:true,
      expression:`globalThis[${JSON.stringify((tabs.get(p.tab)?.token || '') + 'r')}]?.(${json})`}).catch(() => { if (ports.get(p.id) === p) close(p.id); });
  };
  const details = (r, hop) => {
    const tab = tabs.get(r.tab), f = frame(tab, r.frame);
    const document = r.type === 'Document';
    return {requestId:r.id, tabId:r.tab, frameId:f.id, parentFrameId:f.parent, url:hop.url, method:hop.method,
      type:document ? (f.id === 0 ? 'main_frame' : 'sub_frame') : TYPES[r.type] || 'other',
      documentUrl:document ? undefined : r.document, originUrl:document ? undefined : r.document,
      documentId:document ? undefined : r.loader, incognito:tab.incognito, cookieStoreId:'', timeStamp:Date.now()};
  };
  const body = params => {
    const entries = params.request.postDataEntries;
    if (!entries) return undefined;
    try {
      return {raw:entries.filter(e => e.bytes).map(e => ({bytes:Uint8Array.from(atob(e.bytes), c => c.charCodeAt(0)).buffer}))};
    } catch (_) { return undefined; }
  };
  // Request headers, response and its raw headers arrive in any order. Adapters
  // rely on Gecko's order, so each step waits for the one before it.
  const advance = r => {
    const sent = tabs.get(r.tab)?.sent;
    for (const hop of r.hops) {
      if (!hop.sent && hop.headers) {
        hop.sent = true;
        sent?.delete(hop.url); sent?.set(hop.url, Object.fromEntries(Object.entries(hop.headers).filter(([n]) => !/^(if-)?range$/i.test(n))));
        while (sent?.size > 256) sent.delete(sent.keys().next().value);
        fire('onSendHeaders', {...details(r, hop), requestHeaders:list(hop.headers)});
      }
      if (hop.answered) continue;
      const answer = hop.answer;
      // The browser's own cache answered: nothing was sent, but the page did ask for it. What this page
      // sent for the same address before is still what the server wants, the cookies among it.
      if (answer && !answer.extra && !hop.sent) {
        hop.sent = true;
        fire('onSendHeaders', {...details(r, hop), requestHeaders:list({...hop.asked, ...sent?.get(hop.url)})});
      }
      if (!answer || answer.extra && (!hop.raw || !hop.sent)) return;
      hop.answered = true;
      // A revalidated copy is reported with the 304 on the wire and the stored answer beside it.
      const raw = hop.raw && hop.raw.statusCode !== 304 ? hop.raw : {statusCode:answer.status, headers:answer.headers};
      const d = {...details(r, hop), statusCode:raw.statusCode, fromCache:!answer.extra, responseHeaders:list(raw.headers)};
      hop.status = d.statusCode;
      fire('onHeadersReceived', d);
      if (hop.redirect) fire('onBeforeRedirect', {...d, redirectUrl:hop.redirect});
    }
    if (r.end && !r.ending) { r.ending = true; finish(r); }
  };
  // Gecko shows a reply to the adapter before the page gets it, so what the page asks for next is already
  // expected. Here the page has it first: everything that follows waits until the adapter has read the reply.
  const hold = tab => {
    tab.held++;
    const free = () => {
      clearTimeout(timer);
      if (free.done) return;
      free.done = true;
      tab.held--;
      while (!tab.held && tab.later.length) deliver(tab, tab.later.shift());
    };
    const timer = setTimeout(free, 1500);
    return free;
  };
  const deliver = (tab, m) => {
    try { on[m.event]?.(tab, m.params, m.session || ''); } catch (e) { send({log:m.event + ' ' + e}); }
  };
  const finish = async r => {
    const hop = r.hops[r.hops.length - 1], streams = r.streams.filter(s => s.status === 'transferringdata');
    const free = r.end !== 'failed' && streams.length && tabs.has(r.tab) ? hold(tabs.get(r.tab)) : () => {};
    try { await conclude(r, hop, streams); } finally { free(); }
  };
  const conclude = async (r, hop, streams) => {
    if (r.end === 'failed') {
      for (const s of streams) { s.status = 'failed'; s.onerror?.({}); }
      fire('onErrorOccurred', {...details(r, hop), error:'NS_ERROR'});
    } else {
      if (streams.length) try {
        const reply = await call(r.tab, r.session, 'Network.getResponseBody', {requestId:r.cdp});
        const bytes = reply.base64Encoded ? Uint8Array.from(atob(reply.body), c => c.charCodeAt(0)) : new TextEncoder().encode(reply.body);
        for (const s of streams) if (s.status === 'transferringdata') {
          s.onstart?.({});
          if (bytes.length) s.ondata?.({data:bytes.slice().buffer});
          if (s.status === 'transferringdata') { s.status = 'finishedtransferringdata'; s.onstop?.({}); }
        }
      } catch (e) {
        for (const s of streams) if (s.status === 'transferringdata') { s.status = 'failed'; s.error = String(e); s.onerror?.({}); }
      }
      if (requests.get(r.id) !== r) return;
      fire('onCompleted', {...details(r, hop), statusCode:hop.status, fromCache:!hop.answer?.extra});
    }
    requests.delete(r.id);
  };
  const early = new Map(), heard = new Map(), ended = new Set();
  const extra = (tab, id, field, value) => {
    const r = requests.get(id);
    const hop = r?.hops.find(h => !h[field]);
    if (hop) { hop[field] = value; advance(r); return; }
    // The raw headers may precede the event that names the request.
    if (!early.has(id)) early.set(id, []);
    early.get(id).push([field, value]);
    while (early.size > 256) early.delete(early.keys().next().value);
  };
  const on = {
    'Page.frameAttached'(tab, p) { const f = frame(tab, p.frameId); f.parent = frame(tab, p.parentFrameId).id; },
    'Page.frameNavigated'(tab, p) {
      const f = frame(tab, p.frame.id);
      // The old document's scripts are gone, and with the page all of its frames.
      // A document kept for going back is still running and may have reported again already.
      if (f.loader !== p.frame.loaderId) drop(tab, p.frame.parentId ? p.frame.id : undefined, undefined,
        p.type === 'BackForwardCacheRestore' ? new Set(tab.past) : null);
      if (!p.frame.parentId) {
        // An advert frame of the page being left can be seen before the page itself.
        const first = [...tab.frames.values()].find(o => o.id === 0);
        if (first && first !== f) first.id = f.id || ++tab.next;
        f.id = 0;
        if (f.loader !== p.frame.loaderId) tab.sent.clear();
        tab.url = p.frame.url;
      }
      else if (p.frame.parentId) f.parent = frame(tab, p.frame.parentId).id;
      f.url = p.frame.url; f.loader = p.frame.loaderId;
    },
    'Page.navigatedWithinDocument'(tab, p) {
      const f = frame(tab, p.frameId);
      f.url = p.url;
      if (f.id === 0) tab.url = p.url;
    },
    'Page.frameDetached'(tab, p, session) {
      // Moving to another process only ends the scripts this one ran.
      if (p.reason === 'swap') { drop(tab, p.frameId, session); Object.assign(frame(tab, p.frameId), {url:'', loader:''}); return; }
      drop(tab, p.frameId);
      if (frame(tab, p.frameId).id) tab.frames.delete(p.frameId);
    },
    'Target.detachedFromTarget'(tab, p) { drop(tab, undefined, p.sessionId); },
    'Runtime.bindingCalled'(tab, p, session) {
      if (p.name !== tab.token || p.payload.length > 4 * 1024 * 1024) return;
      let m;
      try { m = JSON.parse(p.payload); } catch (_) { return; }
      const id = `${tab.id}/${session}/${p.executionContextId}/${m.port}`;
      // After a renewed binding the open ports and the last few reports are said again.
      if (m.open) {
        // Another process counts its documents from the start again, so the number alone names nothing.
        if (ended.has(id + ' ' + m.document)) return;
        if (ports.has(id)) { if (ports.get(id).document === m.document) return; close(id); }
        opened(tab, session, p.executionContextId, id, m);
        return;
      }
      const target = ports.get(id);
      if (!target) return;
      if (m.n) {
        const done = heard.get(m.document) || new Set();
        if (done.has(m.n)) return;
        done.add(m.n);
        while (done.size > 64) done.delete(done.keys().next().value);
        heard.delete(m.document); heard.set(m.document, done);
        while (heard.size > 512) heard.delete(heard.keys().next().value);
      }
      if (target.queue) target.queue.push(m);
      else passed(target, m);
    },
    'Network.requestWillBeSent'(tab, p, session) {
      if (!/^https?:/.test(p.request.url) || !p.frameId) return;
      const id = `${tab.id}:${p.requestId}`; // only characters that WebBrowserNetworkMedia.kt lets through
      let r = requests.get(id);
      const hop = {url:p.request.url, method:p.request.method, asked:p.request.headers};
      if (r && p.redirectResponse) {
        const last = r.hops[r.hops.length - 1];
        last.redirect = hop.url;
        last.answer = {status:p.redirectResponse.status, headers:p.redirectResponse.headers, extra:p.redirectHasExtraInfo === true};
        r.hops.push(hop);
        advance(r);
      } else {
        r = {id, cdp:p.requestId, tab:tab.id, session, frame:p.frameId, loader:p.loaderId, document:p.documentURL,
          type:p.type || 'Other', hops:[hop], streams:[], end:''};
        requests.set(id, r);
        while (requests.size > 2048) requests.delete(requests.keys().next().value);
      }
      fire('onBeforeRequest', {...details(r, hop), requestBody:body(p)});
      const rows = early.get(id) || [];
      early.delete(id);
      for (const [field, value] of rows) extra(tab, id, field, value); // one for a later hop waits again
    },
    'Network.requestWillBeSentExtraInfo'(tab, p) { extra(tab, `${tab.id}:${p.requestId}`, 'headers', p.headers); },
    'Network.responseReceivedExtraInfo'(tab, p) { extra(tab, `${tab.id}:${p.requestId}`, 'raw', {headers:p.headers, statusCode:p.statusCode}); },
    'Network.responseReceived'(tab, p) {
      const r = requests.get(`${tab.id}:${p.requestId}`);
      if (!r) return;
      r.type = p.type || r.type;
      r.hops[r.hops.length - 1].answer = {status:p.response.status, headers:p.response.headers, extra:p.hasExtraInfo === true};
      advance(r);
    },
    'Network.loadingFinished'(tab, p) { const r = requests.get(`${tab.id}:${p.requestId}`); if (r) { r.end = 'done'; advance(r); } },
    'Network.loadingFailed'(tab, p) {
      const r = requests.get(`${tab.id}:${p.requestId}`);
      if (r) { r.end = 'failed'; r.ending = true; finish(r); }
    }
  };
  // The player's side of the reports started over. Pages let go of anything it had paused.
  const restart = () => {
    for (const [id, p] of [...ports]) if (p.native && !p.queue) {
      ports.delete(id);
      ended.add(id + ' ' + p.document);
      evaluate(p, {port:Number(id.slice(id.lastIndexOf('/') + 1)), close:true});
    }
  };
  const passed = (p, m) => {
    if (m.close) close(p.id);
    else if (p.native) send({native:'message', port:p.id, tab:p.tab, kind:m.data?.type, data:JSON.stringify(m.data)});
    else p.port.take(m.data);
  };
  // Which frame runs this script. Turning the Runtime domain on would name every context, but
  // pages can notice that, and some then replace themselves with a blank page.
  const locate = async (p, tries = 20) => {
    const root = await call(p.tab, p.session, 'Runtime.evaluate', {contextId:p.context, silent:true, expression:'document.documentElement'});
    const objectId = root.result?.objectId;
    if (!objectId) {
      if (!tries) throw new Error('No document');
      await new Promise(done => setTimeout(done, 50));
      return locate(p, tries - 1);
    }
    const reply = await call(p.tab, p.session, 'DOM.describeNode', {objectId});
    call(p.tab, p.session, 'Runtime.releaseObject', {objectId}).catch(() => {});
    if (!reply.node?.frameId) throw new Error('No frame');
    return reply.node.frameId;
  };
  const opened = (tab, session, context, id, m) => {
    const p = {id, tab:tab.id, session, context, frame:'', native:m.native === true, document:m.document, queue:[]};
    ports.set(id, p);
    const mine = () => ports.get(id) === p;
    locate(p).then(name => { if (mine()) announce(tab, p, m, name); }, () => { if (mine()) ports.delete(id); });
  };
  const announce = (tab, p, m, name) => {
    const f = frame(tab, name), id = p.id, queue = p.queue;
    if (/^https?:/.test(f.url) && new URL(f.url).origin !== new URL(m.url).origin) { ports.delete(id); return; }
    p.frame = name;
    p.queue = null;
    if (p.native) send({native:'open', port:id, tab:tab.id, name:m.open, top:f.id === 0, url:m.url});
    else {
      p.port = port(id, m.open, data => evaluate(p, {port:m.port, data}), () => {
        if (ports.get(id) === p) ports.delete(id);
        evaluate(p, {port:m.port, close:true});
      });
      p.port.sender = {id:RUNTIME, tab:{id:tab.id, url:f.id === 0 ? m.url : tab.url, incognito:tab.incognito, cookieStoreId:''},
        frameId:f.id, url:m.url, documentId:f.loader};
      for (const row of connect.rows) row.run(p.port);
    }
    for (const row of queue) if (ports.get(id) === p) passed(p, row);
  };
  const receive = m => {
    if (m.result !== undefined || m.failed) {
      const w = waiting.get(m.id);
      waiting.delete(m.id);
      if (w) m.failed ? w.reject(new Error(m.failed)) : w.resolve(m.result);
    } else if (m.tab_open) tabs.set(m.tab_open, {id:m.tab_open, token:m.token, incognito:m.incognito === true, url:'', next:0, frames:new Map(), past:new Set(), sent:new Map(), held:0, later:[]});
    else if (m.tab_close) {
      const tab = tabs.get(m.tab_close);
      if (!tab) return;
      tab.later = [];
      drop(tab);
      for (const [id, r] of requests) if (r.tab === tab.id) requests.delete(id);
      tabs.delete(tab.id);
    } else if (m.event) {
      const tab = tabs.get(m.tab);
      if (tab?.held) tab.later.push(m);
      else if (tab) deliver(tab, m);
    } else if (m.restart) restart();
    else if (m.post) {
      const p = ports.get(m.post);
      if (p?.native) evaluate(p, {port:Number(m.post.slice(m.post.lastIndexOf('/') + 1)), data:JSON.parse(m.data)});
    }
  };
  return {browser, receive};
};
if (typeof module !== 'undefined') module.exports = Thru3DHost;
