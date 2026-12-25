const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
let listener;
let queries = [];
let source = [
  { name: 'session', value: 'synthetic', domain: '.youtube.com', path: '/', secure: true, hostOnly: false },
  { name: 'partitioned', value: 'synthetic', domain: '.youtube.com', partitionKey: { topLevelSite: 'https://other.test' } }
];
const replies = [];
const context = {
  setTimeout() {},
  URL,
  browser: {
    publicSuffix: { getDomain(host, options) {
      assert.ok(options.allowIPAddress && options.allowPlainSuffix && options.allowUnknownSuffix);
      if (host.includes('_bad')) throw new Error('Invalid hostname');
      return /^[\d.]+$/.test(host) ? host : host.split('.').slice(-2).join('.');
    } },
    cookies: { async getAll(query) { queries.push(query); return source; } },
    runtime: { connectNative(name) {
      assert.equal(name, 'thru3d_cookies');
      return { onMessage: { addListener(fn) { listener = fn; } },
        onDisconnect: { addListener() {} }, postMessage(reply) { replies.push(reply); } };
    } }
  }
};
vm.runInNewContext(fs.readFileSync(path.join(__dirname, '../android/web-browser/src/main/assets/web-browser/background.js'), 'utf8'), context);
(async () => {
  const request = '12345678-1234-1234-1234-123456789abc';
  await listener({ request, domains: ['youtube.com.evil.test'] });
  assert.equal(queries.length, 0);
  await listener({ request, domains: ['youtube.com'] });
  assert.equal(replies[0].cookies.length, 1);
  assert.equal(replies[0].cookies[0].name, 'session');
  source = Array(257).fill(source[0]);
  await listener({ request, domains: ['youtube.com'] });
  assert.equal(replies[1].ok, false);
  assert.equal(replies[1].cookies.length, 0);
  source = [];
  await listener({ request, domains: ['weibo.com', 'weibo.cn'] });
  assert.deepEqual(queries.slice(-2).map(q => q.domain), ['weibo.com', 'weibo.cn']);
  assert.ok(queries.every(q => !('storeId' in q)), 'Ordinary pages read the ordinary store');
  await listener({ request, domains: ['weibo.com', 'weibo.cn'], private: true });
  assert.deepEqual(queries.slice(-2).map(q => q.storeId), ['firefox-private', 'firefox-private'], 'A private page reads the private store alone');
  await listener({ request, domains: ['youtube.com'], private: 'yes' });
  assert.ok(!('storeId' in queries.at(-1)));
  const count = queries.length;
  await listener({ request, domains: ['youtube.com', 'weibo.cn'] });
  assert.equal(queries.length, count, 'An unrelated account cannot be mixed into a session');
  // The website data list: sites and counts, never a cookie's name or value.
  source = [
    { name: 'a', value: 'secret', domain: '.youtube.com' }, { name: 'b', value: 'secret', domain: 'accounts.youtube.com' },
    { name: 'c', value: 'secret', domain: '.tracker.test', partitionKey: { topLevelSite: 'https://bilibili.com' } },
    { name: 'd', value: 'secret', domain: '192.168.1.5' }, { name: 'e', value: 'secret', domain: 'x_bad.test' }
  ];
  await listener({ request, stored: [{ host: 'www.bilibili.com', bytes: 100 }, { host: 'live.bilibili.com', bytes: 20 }, { host: 7, bytes: 1 }, null] });
  const list = replies.at(-1);
  assert.equal(list.ok, true);
  assert.equal(JSON.stringify(queries.at(-1)), JSON.stringify({ partitionKey: {}, firstPartyDomain: null }));
  assert.equal(JSON.stringify(list.sites), JSON.stringify([
    { site: 'youtube.com', cookies: 2, bytes: 0 }, { site: 'bilibili.com', cookies: 1, bytes: 120 },
    { site: '192.168.1.5', cookies: 1, bytes: 0 }, { site: 'x_bad.test', cookies: 1, bytes: 0 }]));
  assert.ok(!JSON.stringify(list).includes('secret'));
  await listener({ request: 'nope', stored: [] });
  assert.equal(replies.at(-1), list, 'Only a well-formed request is answered');
  console.log('Browser cookie background scope and limits: passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
