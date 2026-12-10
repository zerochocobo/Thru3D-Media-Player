const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const script = fs.readFileSync(path.join(__dirname, '../../main/assets/web-browser/hongguo.js'), 'utf8');
const current = vm.runInNewContext(script + ';Thru3DHongguo.current', {
  Thru3DPlayButton: {visible: video => video.visible}
});

test('Hongguo only offers the visible played episode and requires its own file request', () => {
  const episode = {isConnected:true, currentSrc:'https://cdn.test/current', readyState:3,
    videoWidth:360, videoHeight:640, played:{length:1}, closest:() => null, visible:true};
  const preload = {...episode, currentSrc:'https://cdn.test/next', played:{length:0}};
  const preview = {...episode, currentSrc:'https://hongguoduanju.com/video/public/title/360p.mp4'};
  const requests = [episode, preload, preview].map(v => ({kind:'file', url:v.currentSrc}));
  assert.equal(current([preview, preload, episode], requests), episode);
  assert.equal(current([episode], requests.slice(1)), null);
  assert.equal(current([episode, {...preload, played:{length:1}}], requests), null);
  for (const change of [{seeking:true}, {mediaKeys:{}}, {visible:false}, {closest:() => ({})}]) {
    assert.equal(current([{...episode, ...change}], requests), null);
  }
});

test('Hongguo reserves only taps on its document overlay and rechecks the current episode on click', () => {
  const events = new Map();
  const body = {append(node) { node.parentElement = this; }};
  const video = {currentSrc:'https://cdn.test/one', getBoundingClientRect:() => ({left:10, top:20, width:640, height:360})};
  let owner, host, changed = 0;
  const create = vm.runInNewContext(script + ';Thru3DHongguo.create', {
    document:{body, createElement:() => ({dataset:{}, style:{}, remove() { this.parentElement = null; }})},
    location:{href:'https://hongguoduanju.com/'},
    addEventListener:(name, handler, capture) => { assert.equal(capture, true); events.set(name, handler); },
    Thru3DPlayButton:{create(doc, overlay) {
      owner = overlay;
      host = {isConnected:true};
      return {host, interactive:() => true, dispose() { this.host.isConnected = false; }};
    }}
  });
  let active = {video, generation:1};
  const adapter = create(() => active, () => changed++);
  assert.equal(adapter.sync().request, 0);
  assert.equal(owner.parentElement, body);
  assert.equal(owner.style.width, '640px');
  const tap = (type, trusted, path) => {
    const event = {isTrusted:trusted, composedPath:() => path, stopImmediatePropagation() { this.stopped = true; }, preventDefault() {}};
    events.get(type)(event);
    return !!event.stopped;
  };
  assert.equal(tap('touchend', true, [video]), false);
  assert.equal(tap('touchend', true, [host]), true);
  assert.equal(tap('click', false, [host]), false);
  assert.equal(tap('click', true, [host]), true);
  assert.equal(adapter.sync().request, 1);
  active = {video, generation:2};
  tap('click', true, [host]);
  assert.equal(changed, 1);
  assert.equal(adapter.sync().request, 0);
  adapter.clear();
  assert.equal(owner.parentElement, null);
  assert.equal(tap('touchend', true, [host]), false);
});
