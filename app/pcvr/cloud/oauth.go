package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"regexp"
	"strings"
	"time"

	"golang.org/x/net/http/httpproxy"
	"golang.org/x/net/publicsuffix"
)

// Mirrors OpenListAuth, OpenListOAuthSession, PkceWebLogin and ThunderAuth.
// Callbacks are intercepted before navigation. Only this session owns its jar.
const origin = "https://api.oplist.org"
const broker = "https://oauth.fnnas.com/api/v1/redirect/fromQuark"
const reviewPage = "https://i.xunlei.com/xlcaptcha/android.html"

var variants = map[string]string{"115_open": "115cloud_go", "baidu": "baiduyun_go", "aliyun_open": "alicloud_go", "quark_open": "quarkyun_fn", "123_open": "123cloud_oa", "onedrive": "onedrive_pr"}
var domains = map[string]string{
	"115_open": "115.com", "115_client": "115.com", "baidu": "baidu.com", "aliyun_open": "aliyundrive.com alipan.com aliyun.com taobao.com",
	"quark_open": "quark.cn uc.cn", "123_open": "123pan.com 123pan.cn", "onedrive": "microsoftonline.com live.com microsoft.com msauth.net msftauth.net",
	"guangya": "guangyapan.com", "pikpak": "mypikpak.com mypikpak.net", "thunder": "xunlei.com xl.com",
}
var nonceRE = regexp.MustCompile(`^[A-Za-z0-9_-]{16,256}$`)
var appRE = regexp.MustCompile(`^[A-Za-z0-9_-]{8,128}$`)
var denied = errors.New("Authorization failed")
var closed = errors.New("Sign-in canceled")
var unavailable = errors.New("WebView2 unavailable")
var runtimeMissing = errors.New("WebView2 Runtime unavailable")

type grant struct {
	p, state, callback, client, verifier, code, challenge string
	brokerCode                                            string
	brokerAt                                              time.Time
	http                                                  *http.Client
	result                                                obj
}

func nonce() string {
	b := make([]byte, 32)
	rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}
func good(v string) bool { return len(v) > 0 && len(v) <= 16384 && !strings.ContainsAny(v, "\r\n\x00") }
func secure(u *url.URL) bool {
	return u != nil && u.Scheme == "https" && u.User == nil && (u.Port() == "" || u.Port() == "443") && u.Hostname() != ""
}
func allowed(p string, u *url.URL) bool {
	if !secure(u) {
		return false
	}
	h := strings.ToLower(u.Hostname())
	for _, d := range strings.Fields(domains[p]) {
		if h == d || strings.HasSuffix(h, "."+d) {
			return true
		}
	}
	return false
}
func exact(u *url.URL, target string) bool {
	if u == nil || target == "" || u.User != nil || u.Fragment != "" || u.Opaque != "" {
		return false
	}
	host := u.Host
	if u.Scheme == "https" {
		host = strings.TrimSuffix(host, ":443")
	}
	return u.Scheme+"://"+host+u.EscapedPath() == target
}
func unique(u *url.URL) url.Values {
	q, e := url.ParseQuery(u.RawQuery)
	if e != nil {
		return nil
	}
	for _, v := range q {
		if len(v) != 1 {
			return nil
		}
	}
	return q
}
func (g *grant) prepare(raw string, depth int) string {
	u, e := url.Parse(raw)
	if e != nil || !allowed(g.p, u) || depth > 4 {
		return ""
	}
	q := unique(u)
	if q == nil {
		return ""
	}
	if q.Get("redirect_uri") == g.callback {
		if g.state == "" {
			g.state = q.Get("state")
			if g.p == "123_open" || g.state == "" {
				g.state = nonce()
			}
		}
		if q.Get("state") != g.state {
			q.Set("state", g.state)
			u.RawQuery = q.Encode()
			return u.String()
		}
	} else if g.p == "baidu" {
		for _, k := range []string{"u", "url", "redirect", "redirect_url"} {
			if inner := q.Get(k); inner != "" {
				next := g.prepare(inner, depth+1)
				if next != "" && next != inner {
					q.Set(k, next)
					u.RawQuery = q.Encode()
					return u.String()
				}
			}
		}
	}
	return raw
}

// OpenList returns either of these exact 123 Cloud authorization pages.
// Keep the same callback, client and duplicate-parameter checks for both.
func valid123Grant(u *url.URL, callback string) bool {
	if !exact(u, "https://yun.123pan.com/auth") && !exact(u, "https://yun.123pan.cn/auth") {
		return false
	}
	q := unique(u)
	return q.Get("redirect_uri") == callback && strings.TrimSpace(q.Get("client_id")) != ""
}

func (g *grant) begin(ctx context.Context) (string, error) {
	if g.p == "pikpak" || g.p == "guangya" {
		base, scope := "https://mypikpak.com/drive/auth-center", "files:read"
		g.client, g.callback = "4a0e710d-14b5-43af-b35a-7baba6b271af", "http://127.0.0.1:53682/callback"
		if g.p == "guangya" {
			base, scope = "https://www.guangyapan.com/oauth/", "user offline"
			// The existing non-Meta public client, as selected by GuangyaWebLogin.clientId.
			g.client, g.callback = "av7rsoJS2g0dIaXH", "thru3d://oauth/guangyapan"
		}
		g.verifier = nonce()
		g.state = nonce()
		h := sha256.Sum256([]byte(g.verifier))
		values := url.Values{"client_id": {g.client}, "redirect_uri": {g.callback}, "response_type": {"code"}, "scope": {scope}, "state": {g.state}, "code_challenge": {base64.RawURLEncoding.EncodeToString(h[:])}, "code_challenge_method": {"S256"}}
		return base + "?" + strings.ReplaceAll(values.Encode(), "+", "%20"), nil
	}
	variant := variants[g.p]
	if variant == "" {
		return "", denied
	}
	prefix := origin + "/" + strings.Split(variant, "_")[0]
	g.callback = prefix + "/callback"
	endpoint := prefix + "/requests?client_uid=&client_key=&driver_txt=" + variant + "&server_use=true"
	data := g.fetch(ctx, endpoint, nil, false)
	raw := str(data, "text")
	u, e := url.Parse(raw)
	if e != nil || !allowed(g.p, u) || len(raw) > 16384 {
		return "", denied
	}
	q := unique(u)
	switch g.p {
	case "115_open":
		root, _ := url.Parse(origin + "/")
		for _, c := range g.http.Jar.Cookies(root) {
			if c.Name == "random_key" {
				g.state = c.Value
			}
		}
	case "123_open":
		if !valid123Grant(u, g.callback) {
			return "", denied
		}
	case "quark_open":
		const pre = "com.trim.cloudstorage--trimNonce__"
		g.state, g.client = q.Get("state"), q.Get("client_id")
		if !exact(u, "https://pan.quark.cn/open/v1/oauth/authorize") || q.Get("redirect_uri") != broker || !strings.HasPrefix(g.state, pre) || !nonceRE.MatchString(strings.TrimPrefix(g.state, pre)) || !appRE.MatchString(g.client) {
			return "", denied
		}
		return raw, nil
	}
	raw = g.prepare(raw, 0)
	if raw == "" {
		return "", denied
	}
	return raw, nil
}
func (g *grant) fetch(ctx context.Context, endpoint string, post obj, redirect bool) obj {
	method := "GET"
	var body io.Reader
	if post != nil {
		method = "POST"
		body = strings.NewReader(marshal(post))
	}
	req, e := http.NewRequestWithContext(ctx, method, endpoint, body)
	if e != nil {
		return nil
	}
	if post != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	req.Header.Set("Accept", "application/json")
	resp, e := g.http.Do(req)
	if e != nil {
		return nil
	}
	defer resp.Body.Close()
	if redirect {
		switch resp.StatusCode {
		case 301, 302, 303, 307, 308:
		default:
			return nil
		}
		u, e := resp.Location()
		if e != nil || !secure(u) || u.Hostname() != "api.oplist.org" || (u.Path != "" && u.Path != "/") || u.RawQuery != "" || len(u.Fragment) > 88000 {
			return nil
		}
		b, e := base64.StdEncoding.DecodeString(u.Fragment)
		if e != nil || len(b) > 65536 {
			return nil
		}
		return decode(string(b))
	}
	if resp.StatusCode != 200 {
		return nil
	}
	b, e := io.ReadAll(io.LimitReader(resp.Body, 131073))
	if e != nil || len(b) > 131072 {
		return nil
	}
	return decode(string(b))
}
func (g *grant) navigate(raw string, main bool) string {
	if len(raw) > 65536 || g.result != nil || g.code != "" {
		return "block"
	}
	if !main && raw == "about:blank" {
		return "allow"
	}
	u, e := url.Parse(raw)
	if e != nil {
		return "block"
	}
	q := unique(u)
	if exact(u, g.callback) {
		if !main || q == nil || q.Has("error") {
			return "block"
		}
		switch g.p {
		case "quark_open":
			if g.brokerCode == "" || time.Since(g.brokerAt) > time.Minute || !nonceRE.MatchString(q.Get("nonce")) {
				return "block"
			}
			g.code = q.Get("nonce")
		case "thunder":
			if g.challenge != "captcha" || q.Get("state") != "harbor" || !good(q.Get("captcha_token")) || len(q.Get("captcha_token")) > 8192 {
				return "block"
			}
			g.result = obj{"captcha_token": q.Get("captcha_token")}
		default:
			if g.state == "" || q.Get("state") != g.state || !good(q.Get("code")) {
				return "block"
			}
			g.code = raw
		}
		return "done"
	}
	if g.p == "quark_open" && exact(u, broker) {
		code := q.Get("code")
		if !main || g.state == "" || q.Get("state") != g.state || !good(code) || len(code) > 4096 || (g.brokerCode != "" && g.brokerCode != code) {
			return "block"
		}
		if g.brokerCode == "" {
			g.brokerAt = time.Now()
			g.brokerCode = code
		}
		return "allow"
	}
	if !main && (g.p == "pikpak" || g.p == "guangya") && secure(u) {
		return "allow"
	}
	if !allowed(g.p, u) {
		return "block"
	}
	if main && variants[g.p] != "" && g.p != "quark_open" {
		if next := g.prepare(raw, 0); next != "" && next != raw {
			return next
		}
	}
	return "allow"
}
func credential(provider, identity string, response obj) obj {
	data := child(response, "credential")
	if !good(str(data, "refresh_token")) {
		return nil
	}
	row := obj{"root_folder_id": "", "refresh_token": data["refresh_token"]}
	switch provider {
	case "guangya":
		if identity == "" || str(data, "client_id") != identity {
			return nil
		}
		row["client_id"] = identity
	case "thunder":
		if identity == "" || str(data, "device_id") != identity {
			return nil
		}
		row["device_id"] = identity
		row["captcha_token"] = str(data, "captcha_token")
	case "pikpak":
	default:
		return nil
	}
	return row
}
func (g *grant) exchange(ctx context.Context) obj {
	if g.result != nil {
		return g.result
	}
	if g.code == "" {
		return nil
	}
	if g.verifier != "" {
		callback, _ := url.Parse(g.code)
		data := child(call(ctx, "/"+g.p+"-auth", obj{"client_id": g.client, "code": callback.Query().Get("code"), "code_verifier": g.verifier}), "data")
		return credential(g.p, g.client, data)
	}
	if g.p == "quark_open" {
		m := g.fetch(ctx, "https://oauth.fnnas.com/api/v1/oauth/exchangeToken", obj{"authType": 4, "nonce": g.code, "trimAppId": "com.trim.cloudstorage"}, false)
		data := child(m, "data")
		if m["code"] == nil || number(m, "code") != 0 || str(data, "appId") != g.client || !good(g.client) || !good(str(data, "signKey")) || !good(str(data, "refreshToken")) || !good(str(data, "accessToken")) {
			return nil
		}
		return obj{"root_folder_id": "0", "refresh_token": data["refreshToken"], "access_token": data["accessToken"], "use_online_api": true, "api_url_address": origin + "/quarkyun/renewapi", "app_id": g.client, "sign_key": data["signKey"], "order_by": "file_name", "order_direction": "asc"}
	}
	return addition(g.p, g.fetch(ctx, g.code, nil, true))
}
func addition(p string, d obj) obj {
	v, a, r := str(d, "driver_txt"), str(d, "access_token"), str(d, "refresh_token")
	if v == "" || v != variants[p] && !(p == "onedrive" && v == "onedrive_go") || str(d, "message_err") != "" || !good(r) || p != "onedrive" && !good(a) {
		return nil
	}
	online := d["server_use"] == true || d["server_use"] == "true"
	id, key := str(d, "client_uid"), str(d, "client_key")
	if p == "baidu" || p == "aliyun_open" || p == "123_open" {
		if id != "" || key != "" || str(d, "secret_key") != "" || d["server_use"] != nil && !online {
			return nil
		}
	}
	renew := origin + "/" + strings.Split(v, "_")[0] + "/renewapi"
	switch p {
	case "115_open":
		return obj{"root_folder_id": "0", "access_token": a, "refresh_token": r, "order_by": "file_name", "order_direction": "asc", "limit_rate": 1, "page_size": 200}
	case "baidu":
		return obj{"root_folder_path": "/", "refresh_token": r, "AccessToken": a, "use_online_api": true, "api_url_address": renew, "download_api": "official", "order_by": "name", "order_direction": "asc", "only_list_video_file": false, "client_id": "", "client_secret": ""}
	case "aliyun_open":
		return obj{"root_folder_id": "root", "refresh_token": r, "AccessToken": a, "use_online_api": true, "api_url_address": renew, "client_id": "", "client_secret": "", "alipan_type": "default", "drive_type": "default", "order_by": "name", "order_direction": "ASC", "remove_way": "trash", "rapid_upload": false, "internal_upload": false, "livp_download_format": "jpeg"}
	case "123_open":
		return obj{"root_folder_id": "0", "AccessToken": a, "RefreshToken": r, "ClientID": "", "ClientSecret": "", "use_online_api": true, "api_url_address": renew, "DirectLink": false, "UploadThread": 3}
	case "onedrive":
		if online {
			id, key = "", ""
		} else if !good(id) || !good(key) {
			return nil
		}
		return obj{"root_folder_path": "/", "region": "global", "refresh_token": r, "use_online_api": online, "client_id": id, "client_secret": key, "redirect_uri": origin + "/onedrive/callback", "api_url_address": renew, "disable_disk_usage": true}
	}
	return nil
}

type grantRouteKey struct{}

// The player sends the shared browser policy. Keep this route private to
// the current authorization flow; leave the Cloudcore transfer client alone.
func grantTransport(q obj) (*http.Transport, error) {
	t := http.DefaultTransport.(*http.Transport).Clone()
	server := str(q, "server")
	if server == "" {
		return t, nil
	}
	u, e := url.Parse(server)
	if e != nil || u.Scheme != "http" || u.Hostname() == "" || u.User != nil || u.Port() == "" || u.Path != "" || u.RawQuery != "" || u.Fragment != "" {
		return nil, denied
	}
	excluded := strings.NewReplacer("[", "", "]", "").Replace(str(q, "bypass"))
	policy := httpproxy.Config{HTTPProxy: server, HTTPSProxy: server, NoProxy: excluded}
	route := policy.ProxyFunc()
	t.Proxy = func(r *http.Request) (*url.URL, error) {
		if strings.Contains(excluded, "<local>") && !strings.ContainsAny(r.URL.Hostname(), ".:") {
			return nil, nil
		}
		return route(r.URL)
	}
	return t, nil
}

func authorize(ctx context.Context, p string, q obj) (obj, error) {
	transport, e := grantTransport(q)
	if e != nil {
		return nil, e
	}
	defer transport.CloseIdleConnections()
	ctx = context.WithValue(ctx, grantRouteKey{}, obj{"server": str(q, "server"), "bypass": str(q, "bypass")})
	if p == "thunder" {
		device := make([]byte, 16)
		rand.Read(device)
		id := hex.EncodeToString(device)
		request := obj{"device_id": id, "username": strings.TrimSpace(str(q, "username")), "password": str(q, "password")}
		for i := 0; i < 4; i++ {
			response := child(call(ctx, "/thunder-auth", request), "data")
			if str(response, "device_id") != id {
				return nil, denied
			}
			ch := child(response, "challenge")
			if ch == nil {
				value := credential(p, id, response)
				if value == nil {
					return nil, denied
				}
				return value, nil
			}
			g := grant{p: p, callback: "xlaccsdk01://xunlei.com/callback", challenge: str(ch, "kind")}
			review := child(ch, "review")
			if g.challenge == "review" {
				r, _ := url.Parse(str(review, "reviewurl"))
				if !allowed(p, r) || str(ch, "url") != reviewPage {
					return nil, denied
				}
			} else if g.challenge != "captcha" {
				return nil, denied
			}
			if e := g.open(ctx, str(ch, "url"), review); e != nil {
				return nil, e
			}
			request["credit_key"] = str(g.result, "credit_key")
			request["captcha_token"] = str(g.result, "captcha_token")
		}
		return nil, denied
	}
	jar, _ := cookiejar.New(&cookiejar.Options{PublicSuffixList: publicsuffix.List})
	g := grant{p: p, http: &http.Client{Transport: transport, Jar: jar, Timeout: 30 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}}
	var raw string
	var err error
	if p == "115_client" {
		raw = "https://115.com/"
		if q["sms"] == true {
			raw = "https://aq.115.com/index/login"
		}
	} else {
		raw, err = g.begin(ctx)
		if err != nil {
			return nil, denied
		}
	}
	if e := g.open(ctx, raw, nil); e != nil {
		return nil, e
	}
	data := g.exchange(ctx)
	if data == nil {
		return nil, denied
	}
	return data, nil
}
