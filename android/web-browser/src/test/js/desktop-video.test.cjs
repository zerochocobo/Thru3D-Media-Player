const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const root = path.resolve(__dirname, '../../main/assets/web-browser');
const source = fs.readFileSync(path.join(root, 'desktop-video.js'), 'utf8');
const firefox = 'Mozilla/5.0 Firefox/159.0';
const qq = 'https://v.qq.com/x/cover/mzc00200803dr6b/c4102g9a01t.html';
const youku = 'https://v.youku.com/v_show/id_XOTUxMzg4NDMy.html';
function page(href, locked = false) {
  const navigator = {userAgent: firefox, maxTouchPoints: 5};
  if (locked) Object.freeze(navigator);
  const view = {navigator, ontouchstart: null};
  vm.runInNewContext(source, {URL, location:new URL(href), window:{wrappedJSObject:view}});
  assert.ok('ontouchstart' in view);
  assert.equal(navigator.maxTouchPoints, 5);
  return navigator.userAgent;
}
function background() {
  let listener;
  const event = { addListener(fn, filter, opts) {
    assert.ok(filter.urls.includes('https://*.qq.com/vinfo_proxy*'));
    assert.ok(filter.urls.includes('https://*.hongguoduanju.com/*'));
    assert.ok(opts.includes('blocking') && opts.includes('requestHeaders'));
    listener = fn;
  }};
  vm.runInNewContext(source, {URL, location:new URL('moz-extension://thru3d/background.html'),
    browser:{webRequest:{onBeforeSendHeaders:event}}});
  return listener;
}
const send = background();
function header(url, documentUrl, type = 'xmlhttprequest') {
  const headers = [{name:'X-Test',value:'unchanged'},{name:'USER-Agent',value:firefox}];
  const result = send({url,documentUrl,type,requestHeaders:headers});
  assert.deepEqual(headers[0], {name:'X-Test',value:'unchanged'});
  if (result) assert.equal(result.requestHeaders, headers);
  return headers[1].value;
}
test('desktop identity is installed before page scripts and network capture', () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(root,'manifest.json')));
  const content = manifest.content_scripts.find(c => c.js.includes('media.js'));
  assert.equal(content.run_at, 'document_start');
  assert.equal(content.js[0], 'desktop-video.js');
  assert.equal(manifest.background.scripts[0], 'desktop-video.js');
});
test('homepage, episode, and direct navigation have the same UA before any policy arrives', () => {
  for (const url of [qq,'https://v.qq.com/',youku,'https://www.youku.com/','https://youku.com/']) {
    const ua = page(url);
    assert.match(ua,/Chrome\/\d+/);
    assert.equal(header(url, undefined, 'main_frame'), ua);
    assert.equal(header(url, undefined, 'sub_frame'), ua);
    assert.equal(header(url, url, 'script'), ua);
  }
});
test('Tencent first list, fallback, switch and Youku UPS use the originating video site', () => {
  for (const endpoint of ['vd6.l.qq.com/vinfo_proxy?x=1','vd.l.qq.com/proxyhttp','h5vv.video.qq.com/getvinfo','vv.video.qq.com/getinfo']) {
    const url = 'https://' + endpoint;
    assert.equal(header(url, qq), page(qq));
    for (const other of [youku,undefined,'https://sports.qq.com/','https://v.qq.com.invalid/'])
      assert.equal(header(url, other), firefox);
  }
  for (const host of ['acs.youku.com','h5api.m.taobao.com']) {
    const url = 'https://' + host + '/h5/mtop.youku.play.ups.appinfo.get/1.1/';
    assert.equal(header(url, youku, 'script'), page(youku));
    assert.equal(header(url, qq), firefox);
  }
});
test('Hongguo uses desktop Chrome for the homepage, episodes and same-site requests', () => {
  const home = 'https://hongguoduanju.com/';
  const episode = home + 'player/7716027118269778969';
  const ua = page(episode);
  assert.match(ua, /Chrome\/131\./);
  for (const url of [home, home + 'detail?series_id=7716027118269778969', episode, 'https://www.hongguoduanju.com/']) {
    assert.equal(page(url), ua);
    assert.equal(header(url, undefined, 'main_frame'), ua);
    assert.equal(header(url, home), ua);
    assert.equal(header(url, qq), firefox);
  }
  assert.equal(header('https://vd6.l.qq.com/vinfo_proxy', episode), firefox);
  assert.equal(header('https://h5api.m.taobao.com/h5/mtop.youku.play.ups.appinfo.get/1.1/', episode), firefox);
});
test('Hongguo does not install its direct-file Beta overlay', () => {
  const manifest = JSON.parse(fs.readFileSync(path.join(root,'manifest.json')));
  assert.ok(!manifest.content_scripts.some(c => c.js.includes('hongguo.js')));
});
test('other sites, authentication, payment, lookalikes and invalid origins are unchanged', () => {
  for (const url of ['https://sports.qq.com/','https://www.qq.com/','https://v.qq.com.bad.test/',
      'https://notyouku.com/','https://v.youku.com.invalid/','http://v.qq.com/',
      'https://hongguoduanju.com.invalid/','https://login.hongguoduanju.com/','https://hongguoduanju.com/pay/',
      'https://v.qq.com:9443/','https://a@v.qq.com/', 'https://passport.youku.com/',
      'https://pay.youku.com/', 'https://v.qq.com/login/', 'https://www.youtube.com/']) {
    assert.equal(page(url), firefox);
    assert.equal(header(url, undefined, 'main_frame'), firefox);
  }
  assert.equal(header('https://example.org/getvinfo',qq),firefox);
  assert.equal(header('https://vd.l.qq.com/proxyhttp-other',qq),firefox);
  assert.equal(header('https://h5api.m.taobao.com/h5/other/',youku),firefox);
  assert.equal(page(youku,true), firefox);
  assert.equal(send({url:qq,type:'main_frame'}),undefined);
});
