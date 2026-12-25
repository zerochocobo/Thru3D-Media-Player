/* Privileged extension background only; no page/content-script message listener. */
"use strict";
/* Website data list: how many cookies each site keeps, plus the bytes the native side found stored.
 * Names and counts only. A third party's data counts for the site it was visited under, which is
 * also how clearing that site finds it. */
const siteList = async (stored) => {
  const names = new Map(), sites = new Map();
  const siteOf = (host) => {
    host = host.replace(/^\./, "");
    if (!names.has(host)) {
      let site = null;
      try { site = browser.publicSuffix.getDomain(host, { allowIPAddress: true, allowPlainSuffix: true, allowUnknownSuffix: true }); }
      catch (_) { /* Not a host name: listed as it is. */ }
      names.set(host, site || host);
    }
    return names.get(host);
  };
  const entry = (host) => {
    const site = siteOf(host);
    if (!sites.has(site)) sites.set(site, { site, cookies: 0, bytes: 0 });
    return sites.get(site);
  };
  for (const cookie of await browser.cookies.getAll({ partitionKey: {}, firstPartyDomain: null })) {
    let host = cookie.domain;
    try { if (cookie.partitionKey?.topLevelSite) host = new URL(cookie.partitionKey.topLevelSite).hostname; }
    catch (_) { /* Counts for its own site. */ }
    if (host) entry(host).cookies++;
  }
  for (const item of stored) if (typeof item?.host === "string" && item.host) entry(item.host).bytes += Number(item.bytes) || 0;
  return [...sites.values()];
};
const connect = () => {
  const port = browser.runtime.connectNative("thru3d_cookies");
  port.onMessage.addListener(async (message) => {
    const groups = [["youtube.com"], ["bilibili.com"], ["douyin.com", "iesdouyin.com"],
      ["weibo.com", "weibo.cn"], ["iqiyi.com"], ["mgtv.com"], ["qq.com"], ["youku.com"],
      ["vimeo.com"], ["dailymotion.com", "dai.ly"], ["twitch.tv"], ["tubitv.com"],
      ["redbull.com", "redbull.tv"], ["astalavr.com"],
      ["tiktok.com"], ["instagram.com"], ["facebook.com", "fb.watch"],
      ["twitter.com", "x.com"], ["reddit.com", "redd.it"], ["streamable.com"],
      ["ted.com"], ["archive.org"], ["rumble.com"], ["odysee.com"],
      ["nicovideo.jp", "nico.ms"], ["naver.com"], ["kakao.com"]];
    if (/^[a-f0-9-]{36}$/.test(message?.request || "") && Array.isArray(message.stored)) {
      const reply = { request: message.request, ok: false, sites: [] };
      try { reply.sites = (await siteList(message.stored)).slice(0, 5000); reply.ok = true; } catch (_) { /* Reported as failed. */ }
      try { port.postMessage(reply); } catch (_) { /* Native window closed. */ }
      return;
    }
    const domains = message?.domains;
    if (!/^[a-f0-9-]{36}$/.test(message?.request || "") || !Array.isArray(domains) ||
        !groups.some(group => JSON.stringify(group) === JSON.stringify(domains))) return;
    const reply = { request: message.request, ok: false, cookies: [] };
    try {
      // A private window's page is read from the private store only, never from the ordinary sign-ins.
      const store = message.private === true ? { storeId: "firefox-private" } : {};
      const cookies = (await Promise.all(domains.map(domain => browser.cookies.getAll({ domain, ...store })))).flat();
      if (cookies.length > 256) throw new Error("limit");
      reply.cookies = cookies.filter(c => !c.partitionKey && !c.firstPartyDomain).map(({ name, value, domain, path, secure, httpOnly, hostOnly, expirationDate }) =>
        ({ name, value, domain, path, secure, httpOnly, hostOnly, expirationDate }));
      reply.ok = JSON.stringify(reply).length <= 256 * 1024;
      if (!reply.ok) reply.cookies = [];
    } catch (_) { reply.cookies = []; }
    try { port.postMessage(reply); } catch (_) { /* Native window closed. */ }
  });
  port.onDisconnect.addListener(() => setTimeout(connect, 1000));
};
connect();
