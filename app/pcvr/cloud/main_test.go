package main

import (
	"context"
	"encoding/base64"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/internal/db"
	"golang.org/x/net/webdav"
)

// Linked only by go test -c. Exercise the Windows transport and player with
// a local, real WebDAV mount instead of an interactive authorization.
func TestMain(m *testing.M) {
	if os.Getenv("PCVR_LOOPBACK_FIXTURE") != "1" {
		os.Exit(m.Run())
	}
	exe, _ := os.Executable()
	programs = filepath.Dir(exe)
	home = programs
	root := filepath.Join(home, "media")
	if start(home) != nil {
		os.Exit(2)
	}
	defer db.Close()
	dav := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(root), LockSystem: webdav.NewMemLS()})
	defer dav.Close()
	drivers["baidu"] = "WebDav"
	hiddenCall = func(body obj) obj {
		switch str(body, "action") {
		case "unlock":
			if body["key"] != "123456" {
				return nil
			}
		case "close":
			return obj{}
		case "pick":
			return obj{"name": "Private.mp4", "stream": "http://127.0.0.1:1/ticket", "size": 120}
		}
		return obj{"items": []any{}, "folder_name": "private directory", "parent": false, "offset": 0, "total": 0}
	}
	serve(os.Stdin, os.Stdout, func(ctx context.Context, q obj) obj {
		if str(q, "op") == "login" && str(q, "provider") == "baidu" {
			address, user := dav.URL, ""
			if outside := os.Getenv("PCVR_FIXTURE_DAV"); outside != "" { // tools/pcvr/disc_server.py
				address, user = outside, "viewer"
			}
			return create(ctx, "baidu", "WebDav", obj{"address": address, "root_folder_path": "/", "vendor": "other", "username": user, "password": "fixture-token"})
		}
		return handle(ctx, q)
	})
	os.Exit(0)
}

func TestColdParentLookup(t *testing.T) {
	movie := obj{"name": "movie.mp4", "id": "correct", "size": 123, "modified": 456}
	q := obj{"path": "/folder/movie.mp4"}
	read := func(off int64) obj {
		if off == 0 {
			return obj{"items": []obj{{"name": "a.mp4"}}, "next_offset": 48}
		}
		return obj{"items": []obj{movie}, "next_offset": -1}
	}
	if !recoverTarget(t.Context(), q, read) || q["id"] != "correct" || q["size"] != 123 {
		t.Fatal("cold lookup")
	}
	q["id"] = "other"
	if recoverTarget(t.Context(), q, read) {
		t.Fatal("replaced identity")
	}
	delete(q, "id")
	if recoverTarget(t.Context(), q, func(int64) obj { return obj{"items": []obj{movie, movie}, "next_offset": -1} }) {
		t.Fatal("ambiguous path")
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if recoverTarget(ctx, q, read) {
		t.Fatal("canceled lookup")
	}
}

func TestEvictedCursor(t *testing.T) {
	for _, changed := range []bool{false, true} {
		last := int64(0)
		replay := false
		read := func(off int64) obj {
			if off != 0 && off != last+48 {
				return nil
			}
			if off == 0 && last > 0 {
				replay = true
			}
			last = off
			next := off + 48
			if off == 48*70 {
				next = -1
			}
			entries := []obj{}
			if off == 48 {
				id := "original"
				if changed && replay {
					id = "replacement"
				}
				entries = append(entries, obj{"name": "test.mp4", "size": 43, "id": id})
			}
			return obj{"items": entries, "next_offset": next}
		}
		q := obj{"path": "/test.mp4"}
		ok := recoverTarget(t.Context(), q, read)
		if !replay || ok == changed || (ok && q["id"] != "original") {
			t.Fatal("cursor replay", changed)
		}
	}
}

func TestCredentials(t *testing.T) {
	for _, p := range []string{"thunder", "guangya", "pikpak"} {
		d := obj{"refresh_token": "fixture", "device_id": "account", "client_id": "account", "captcha_token": "verified"}
		if credential(p, "account", d) != nil {
			t.Fatal("flat response accepted", p)
		}
		r := obj{"credential": d}
		if v := credential(p, "account", r); str(v, "refresh_token") != "fixture" {
			t.Fatal("nested credential", p)
		}
		if p != "pikpak" && credential(p, "other", r) != nil {
			t.Fatal("wrong identity", p)
		}
	}
}

func Test123Grant(t *testing.T) {
	callback := origin + "/123cloud/callback"
	query := "?client_id=fixture&redirect_uri=" + url.QueryEscape(callback)
	for _, host := range []string{"https://yun.123pan.com", "https://yun.123pan.cn"} {
		start := host + "/auth" + query
		u, _ := url.Parse(start)
		if !valid123Grant(u, callback) {
			t.Fatal("expected 123 Cloud authorization page")
		}
		for _, bad := range []string{host + "/other" + query, start + "#extra", start + "&client_id=duplicate",
			host + ".invalid/auth" + query, start + "x", strings.Replace(start, "https:", "http:", 1)} {
			u, _ = url.Parse(bad)
			if valid123Grant(u, callback) {
				t.Fatal("invalid 123 Cloud grant")
			}
		}
	}
}

func TestBindings(t *testing.T) {
	if len(drivers) != 10 || len(variants) != 6 {
		t.Fatal("account coverage")
	}
	for p := range drivers {
		u, _ := url.Parse("https://" + strings.Fields(domains[p])[0] + ".invalid/")
		if allowed(p, u) {
			t.Fatal("host confusion", p)
		}
		if p == "pikpak" || p == "guangya" {
			g := grant{p: p}
			start, e := g.begin(t.Context())
			if e != nil || !strings.Contains(start, "code_challenge_method=S256") || g.verifier == "" || strings.Contains(start, g.verifier) {
				t.Fatal("PKCE", p)
			}
			if g.navigate(g.callback+"?code=a&state=wrong", true) != "block" {
				t.Fatal("unbound")
			}
			raw := g.callback + "?code=a&state=" + g.state
			if g.navigate(raw, false) != "block" || g.navigate(raw, true) != "done" || g.navigate(raw, true) != "block" {
				t.Fatal("one-shot", p)
			}
		}
	}
	for p, v := range variants {
		d := obj{"driver_txt": v, "refresh_token": "fixture", "access_token": "fixture", "server_use": true}
		if (addition(p, d) == nil) != (p == "quark_open") {
			t.Fatal("driver", p)
		}
		d["driver_txt"] = "foreign"
		if addition(p, d) != nil {
			t.Fatal("wrong driver")
		}
	}
	g := grant{p: "123_open", callback: origin + "/123cloud/callback"}
	raw := g.prepare("https://yun.123pan.com/auth?state=OpenList&redirect_uri="+url.QueryEscape(g.callback), 0)
	if g.state == "" || strings.Contains(raw, "OpenList") {
		t.Fatal("fixed state")
	}
	if g.navigate(g.callback+"?state="+g.state+"&code=1&code=2", true) != "block" {
		t.Fatal("duplicate")
	}
	q := grant{p: "quark_open", state: "abc", callback: origin + "/quarkyun/callback"}
	end := q.callback + "?nonce=abcdefghijklmnopqrstuvwxyz"
	if q.navigate(end, true) != "block" || q.navigate(broker+"?state=abc&code=ok", true) != "allow" || q.navigate(end, true) != "done" {
		t.Fatal("quark chain")
	}
	x := grant{p: "thunder", challenge: "captcha", callback: "xlaccsdk01://xunlei.com/callback"}
	if x.navigate(x.callback+"?state=harbor&captcha_token=fixture", true) != "done" {
		t.Fatal("challenge")
	}
	for _, bad := range []string{"../x", "/../x", "/a//b", "/a/./b", "/a\\b"} {
		if validPath(bad) {
			t.Fatal("path")
		}
	}
}

// Exercise the actual shared DB, secret serializer, paged listing and HTTP
// capability proxy without live grant data, an Android runtime or public network.
func TestCloudcore(t *testing.T) {
	dir := t.TempDir()
	media := t.TempDir()
	for _, f := range []string{"config.json", "data.db", "unrelated.jpg"} {
		os.WriteFile(filepath.Join(dir, f), []byte("keep"), 0600)
	}
	const name = "片段 + 1.mp4"
	if e := os.WriteFile(filepath.Join(media, name), []byte("0123456789"), 0600); e != nil {
		t.Fatal(e)
	}
	dav := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(media), LockSystem: webdav.NewMemLS()})
	defer dav.Close()
	if e := start(dir); e != nil {
		t.Fatal("start")
	}
	defer db.Close()
	secret, e := key(dir)
	if e != nil || len(secret) != 32 {
		t.Fatal("key")
	}
	ctx := context.Background()
	account := create(ctx, "webdav", "WebDav", obj{"address": dav.URL, "root_folder_path": "/", "vendor": "other", "password": "fixture-no-plaintext"})
	mount := str(account, "mount")
	id := number(account, "core_id")
	if !mountPattern.MatchString(mount) || id < 1 {
		t.Fatal("mount")
	}
	q := obj{"page_size": 48, "refresh": true}
	files := list(ctx, "webdav", mount, "/", q)
	if number(files, "total") != 1 || number(files, "next_offset") != -1 || !strings.Contains(marshal(files), name) {
		t.Fatal("listing", files)
	}
	link := str(stream(ctx, "webdav", mount, "/"+name, nil), "url")
	if !strings.HasPrefix(link, "http://127.0.0.1:") {
		t.Fatal("stream")
	}
	req, _ := http.NewRequest("GET", link, nil)
	req.Header.Set("Range", "bytes=4-7")
	resp, e := http.DefaultClient.Do(req)
	if e != nil {
		t.Fatal("stream request")
	}
	data, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != 206 || string(data) != "4567" {
		t.Fatal("range", resp.StatusCode, len(data))
	}
	// Only the drives that have small pictures say so in a row, and one that is not known has to be listed again.
	rows := listed("quark_open", []any{obj{"name": "a.mp4", "id": "7", "size": 9.0, "modified_ms": 5.0, "thumb": true}, obj{"name": "b.mp4", "id": "8"}})
	if len(rows) != 2 || rows[0]["thumb"] != true || rows[1]["thumb"] != nil {
		t.Error("small pictures in a listing", rows)
	}
	small := handle(ctx, obj{"op": "thumbnail", "provider": "quark_open", "mount": mount, "object_id": "7", "size": 9, "modified": 5})
	if str(small, "result") != "expired" || small["picture"] != nil {
		t.Error("small picture", small)
	}
	// A subtitle beside a film: in its folder, never over another file.
	text := base64.StdEncoding.EncodeToString([]byte("1\n"))
	os.Mkdir(filepath.Join(media, "电影"), 0700)
	os.WriteFile(filepath.Join(media, "电影", "A film.mp4"), []byte("0123"), 0600)
	save := func(film, name string, size int64) string {
		return str(transfer(ctx, "webdav", "WebDav", mount, obj{"action": "beside", "remote": film, "name": name, "size": size, "text": text}), "result")
	}
	for _, c := range []struct {
		film, name string
		size       int64
		want       string
	}{{"/电影/A film.mp4", "A film.en.srt", 4, "copied"}, {"/电影/A film.mp4", "A film.en.srt", 4, "exists"}, {"/电影/A film.mp4", "A film.ja.srt", 5, "moved"},
		{"/电影/gone.mp4", "gone.en.srt", 0, "moved"}, {"/none/A film.mp4", "A film.en.srt", 0, "moved"}, {"/" + name, "片段 + 1.zh.srt", 0, "copied"}, {"/", "x.srt", 0, ""}} {
		if got := save(c.film, c.name, c.size); got != c.want {
			t.Error("beside", c.film, c.name, got)
		}
	}
	for _, f := range []string{"电影/A film.en.srt", "片段 + 1.zh.srt"} {
		if b, _ := os.ReadFile(filepath.Join(media, filepath.FromSlash(f))); string(b) != "1\n" {
			t.Error("beside contents", f)
		}
	}
	found, _ := companions(ctx, "webdav", mount, "/电影/A film.mp4", nil)["items"].([]obj)
	names := []string{}
	for _, row := range found {
		names = append(names, str(row, "name"))
	}
	sort.Strings(names)
	if strings.Join(names, "|") != "A film.en.srt|A film.mp4" || number(found[0], "size") < 1 {
		t.Error("the folder of a film", names)
	}
	if companions(ctx, "webdav", mount, "/none/A film.mp4", nil) != nil || companions(ctx, "webdav", mount, "/", nil) != nil {
		t.Error("no such folder")
	}
	if left, _ := filepath.Glob(filepath.Join(os.TempDir(), "thru3d-sub-*")); len(left) != 0 {
		t.Error("left behind", left)
	}
	if forget(mount, "WebDav", id+1) {
		t.Fatal("wrong id reported successful")
	}
	if list(ctx, "webdav", mount, "/", q) == nil {
		t.Fatal("wrong id removed")
	}
	if !forget(mount, "WebDav", id) {
		t.Fatal("delete rejected")
	}
	if list(ctx, "webdav", mount, "/", q) != nil {
		t.Fatal("remove")
	}
	entries, _ := os.ReadDir(dir)
	for _, f := range entries {
		if f.IsDir() {
			t.Errorf("unexpected subdirectory %s", f.Name())
			continue
		}
		b, _ := os.ReadFile(filepath.Join(dir, f.Name()))
		if (!strings.HasPrefix(f.Name(), "pcvr-cloud.") && string(b) != "keep") || strings.Contains(string(b), "fixture-no-plaintext") {
			t.Errorf("unexpected data in %s", f.Name())
		}
	}
}

func TestForeignProfile(t *testing.T) {
	root := t.TempDir()
	if dir, err := cloudProfile(root); err != nil || dir != root {
		t.Fatal("empty profile")
	}
	foreign := filepath.Join(root, "pcvr-cloud.key")
	if err := os.WriteFile(foreign, []byte("foreign"), 0600); err != nil {
		t.Fatal(err)
	}
	dir, e := cloudProfile(root)
	if e != nil || filepath.Dir(dir) != root {
		t.Fatal("foreign profile")
	}
	if _, e = key(dir); e != nil {
		t.Fatal("create key")
	}
	if again, err := cloudProfile(root); err != nil || again != dir {
		t.Fatal("profile not retained")
	}
	if b, e := os.ReadFile(foreign); e != nil || string(b) != "foreign" {
		t.Fatal("original key changed")
	}
}

func TestGrantProxy(t *testing.T) {
	const proxy = "http://127.0.0.1:9244"
	transport, e := grantTransport(obj{"server": proxy, "bypass": "localhost,example.invalid,192.168.0.0/16,[fc00::]/7"})
	if e != nil {
		t.Fatal(e)
	}
	for _, test := range []struct {
		url    string
		routed bool
	}{
		{origin + "/requests", true}, {"https://example.invalid", false}, {"https://a.example.invalid", false}, {"http://192.168.1.15/", false}, {"http://[fc01::1]/", false},
	} {
		r, _ := http.NewRequest("GET", test.url, nil)
		addr, err := transport.Proxy(r)
		if err != nil || test.routed != (addr != nil) || (addr != nil && addr.String() != proxy) {
			t.Fatal("authorization route", test.url)
		}
	}
	if _, err := grantTransport(obj{"server": "http://user@invalid"}); err == nil {
		t.Fatal("bad proxy")
	}
}
