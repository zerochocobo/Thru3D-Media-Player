package _139

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
)

const playerTestRoute = "https://personal-kd-njs.yun.139.com/hcy"

type playerTransport func(*http.Request) (*http.Response, error)

func (f playerTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }
func playerResponse(r *http.Request, status int, body string) (*http.Response, error) {
	return &http.Response{StatusCode: status, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(body)), Request: r}, nil
}
func playerTestAuth(lifetime time.Duration) string {
	return base64.StdEncoding.EncodeToString([]byte(fmt.Sprintf("kind:account:test|a|b|%d", time.Now().Add(lifetime).UnixMilli())))
}
func playerTestDrive(rt playerTransport) *PlayerMobile139 {
	return &PlayerMobile139{PlayerCredential: PlayerCredential{Authorization: playerTestAuth(30 * 24 * time.Hour)}, transport: rt, personal: playerTestRoute}
}
func playerTestPolicy(url string) string {
	return fmt.Sprintf(`{"success":true,"data":{"routePolicyList":[{"modName":"family","httpsUrl":"https://invalid.example/"},{"modName":"personal","httpsUrl":%q}]}}`, url)
}

func TestPlayerMobile139ReadOnly(t *testing.T) {
	makeDriver, err := op.GetDriver("Mobile139Player")
	if err != nil {
		t.Fatal(err)
	}
	d, ok := makeDriver().(*PlayerMobile139)
	if !ok {
		t.Fatal("wrong registered driver")
	}
	switch any(d).(type) {
	case driver.Mkdir, driver.Copy, driver.Move, driver.Rename, driver.Remove, driver.Put, driver.Other:
		t.Fatal("read-only mount exposes a write or management API")
	}
	d.transport = playerTransport(func(r *http.Request) (*http.Response, error) {
		t.Fatal("invalid credential reached the network")
		return nil, errPlayerNetwork
	})
	for _, credential := range []string{"", "bad", playerTestAuth(-time.Minute), playerTestAuth(time.Hour) + "\r\n", strings.Repeat("x", 18000), base64.StdEncoding.EncodeToString([]byte("account:password"))} {
		d.Authorization = credential
		if err := d.Init(t.Context()); !errors.Is(err, errPlayerLogin) {
			t.Error("invalid login accepted")
		}
	}
}

func TestPlayerMobile139RouteAndSignature(t *testing.T) {
	auth := playerTestAuth(30 * 24 * time.Hour)
	for _, route := range []string{playerTestRoute + "/", "http://personal-kd-njs.yun.139.com/hcy", "https://user@personal-kd-njs.yun.139.com/hcy", "https://personal.yun.139.com:444/hcy", "https://personal.yun.139.com.example.org/hcy", "https://example.yun.139.com/hcy", playerTestRoute + "/../login", playerTestRoute + "?echo=1"} {
		d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
			data, _ := io.ReadAll(r.Body)
			sig := strings.Split(r.Header.Get("Mcloud-Sign"), ",")
			if r.Method != "POST" || r.URL.String() != playerPolicyURL || r.Header.Get("Authorization") != "Basic "+auth || r.Header.Get("Cookie") != "" ||
				!strings.Contains(string(data), `"accountName":"account"`) || len(sig) != 3 || sig[2] != calSign(string(data), sig[0], sig[1]) {
				t.Fatal("invalid request or signature")
			}
			return playerResponse(r, 200, playerTestPolicy(route))
		})
		d.Authorization = "Basic " + auth
		err := d.Init(t.Context())
		if route == playerTestRoute+"/" {
			if err != nil || d.personal != playerTestRoute || d.RootFolderID != "/" {
				t.Fatal("valid regional route declined", err)
			}
			if err := d.Drop(t.Context()); err != nil {
				t.Fatal(err)
			}
		} else if err == nil {
			t.Error("unsafe route accepted")
		}
		if d.personal != "" {
			t.Fatal("stale route retained")
		}
	}
}

func TestPlayerMobile139RenewalBounded(t *testing.T) {
	for _, cause := range []string{"http", "json", "near-expiry", "bad-refresh"} {
		t.Run(cause, func(t *testing.T) {
			var calls, refresh int
			d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
				if r.URL.String() == playerRenewURL {
					refresh++
					if refresh > 1 || r.Header.Get("Authorization") != "" {
						t.Fatal("unexpected renewal or credential forwarding")
					}
					if cause == "bad-refresh" {
						return playerResponse(r, 200, `<root><return>0</return><token>malformed</token><desc>private</desc></root>`)
					}
					return playerResponse(r, 200, fmt.Sprintf("<root><return>0</return><token>new|a|b|%d</token></root>", time.Now().Add(2*time.Hour).UnixMilli()))
				}
				calls++
				if cause == "json" {
					return playerResponse(r, 200, `{"success":false,"code":401,"message":"private"}`)
				}
				return playerResponse(r, 401, "private")
			})
			if cause == "near-expiry" {
				d.Authorization = playerTestAuth(time.Hour)
			}
			previous := d.Authorization
			err := d.Init(t.Context())
			if !errors.Is(err, errPlayerLogin) || refresh != 1 {
				t.Fatal("wrong authentication outcome")
			}
			if cause == "bad-refresh" && d.Authorization != previous {
				t.Fatal("invalid refresh clobbered credentials")
			}
			if (cause == "http" || cause == "json") && calls != 2 || (cause == "near-expiry" || cause == "bad-refresh") && calls != 1 {
				t.Fatal("wrong number of attempts", calls)
			}
		})
	}
}

func TestPlayerMobile139Redaction(t *testing.T) {
	for _, cause := range []string{"redirect", "network", "message", "malformed", "oversize", "cancelled"} {
		t.Run(cause, func(t *testing.T) {
			calls := 0
			d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
				calls++
				if calls > 1 {
					t.Fatal("request followed redirect or retried")
				}
				switch cause {
				case "redirect":
					res, _ := playerResponse(r, 307, "private")
					res.Header.Set("Location", "https://example.invalid/private")
					return res, nil
				case "network":
					return nil, errors.New("private")
				case "message":
					return playerResponse(r, 200, `{"success":false,"message":"private"}`)
				case "oversize":
					return playerResponse(r, 200, strings.Repeat("private", 1<<20))
				}
				return playerResponse(r, 200, "private")
			})
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			if cause == "cancelled" {
				cancel()
			}
			err := d.Init(ctx)
			if err == nil || strings.Contains(err.Error(), "private") || strings.Contains(err.Error(), d.Authorization) {
				t.Fatal("untrusted error was not sanitized")
			}
			if cause == "cancelled" && (!errors.Is(err, context.Canceled) || calls > 0) {
				t.Fatal("cancellation ignored")
			}
		})
	}
}

func TestPlayerMobile139EmptyDirectory(t *testing.T) {
	for _, tc := range []struct {
		body  string
		valid bool
	}{
		{`{"success":true,"data":{"items":[]}}`, true},
		{`{"success":true,"data":{}}`, false},
		{`{"success":true,"data":{"items":null}}`, false},
	} {
		d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
			return playerResponse(r, 200, tc.body)
		})
		root, err := d.PlayerFolder(t.Context(), "/", "")
		if err != nil {
			t.Fatal(err)
		}
		rows, next, _, err := d.PlayerPage(t.Context(), root, "", "source")
		if (err == nil) != tc.valid || len(rows) != 0 || next != "" {
			t.Fatal("invalid empty directory handling")
		}
	}
}

func TestPlayerMobile139ColdPath(t *testing.T) {
	calls := 0
	d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
		calls++
		data, _ := io.ReadAll(r.Body)
		if r.URL.String() != playerTestRoute+"/file/list" || !strings.Contains(string(data), `"orderDirection":"DESC"`) || r.Header.Get("X-Yun-Svc-Type") != "1" {
			t.Fatal("wrong personal API")
		}
		if strings.Contains(string(data), `"parentFileId":"folder1"`) {
			return playerResponse(r, 200, `{"success":true,"data":{"items":[{"name":"电影.mkv","type":"file","fileId":"file1","size":5368709120,"updatedAt":"2026-12-10T00:00:00.000+08:00"},{"name":"..","fileId":"invalid"}]}}`)
		}
		if strings.Contains(string(data), `"pageCursor":"next+"`) {
			return playerResponse(r, 200, `{"success":true,"data":{"items":[{"type":"folder","name":"Movies","fileId":"folder1"}]}}`)
		}
		return playerResponse(r, 200, `{"success":true,"data":{"items":[],"nextPageCursor":"next+"}}`)
	})
	obj, err := d.Get(t.Context(), "/Movies/电影.mkv")
	if err != nil || obj.GetID() != "file1" || obj.GetSize() != 5<<30 || obj.ModTime().IsZero() || calls != 3 {
		t.Fatal("cold path lookup failed", err)
	}
	dir, err := d.PlayerFolder(t.Context(), "/Movies", "folder1")
	if err != nil || calls != 3 {
		t.Fatal("valid folder ID was not reused")
	}
	files, err := d.List(t.Context(), dir, model.ListArgs{})
	if err != nil || len(files) != 1 {
		t.Fatal("unsafe name was not filtered")
	}
	if _, err := d.Get(t.Context(), "/missing"); !errors.Is(err, errs.ObjectNotFound) {
		t.Error("missing file accepted")
	}
	before := calls
	if _, err := d.Get(t.Context(), "/Movies/../file"); err == nil {
		t.Error("traversal accepted")
	}
	if _, _, _, err := d.PlayerPageSized(t.Context(), dir, "", "source", 101); err == nil {
		t.Error("oversized page accepted")
	}
	if _, _, _, err := d.PlayerPage(t.Context(), dir, "", "modified_asc"); err == nil {
		t.Error("unsupported sort accepted")
	}
	if calls != before {
		t.Fatal("invalid input reached the server")
	}
}

func TestPlayerMobile139NamesWithSlashes(t *testing.T) {
	d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
		data, _ := io.ReadAll(r.Body)
		if strings.Contains(string(data), `"parentFileId":"folder1"`) {
			return playerResponse(r, 200, `{"success":true,"data":{"items":[{"name":"港/台\\版.mkv","type":"file","fileId":"file1","size":100}]}}`)
		}
		return playerResponse(r, 200, `{"success":true,"data":{"items":[{"type":"folder","name":"合/集","fileId":"folder1"}]}}`)
	})
	obj, err := d.Get(t.Context(), "/合／集/港／台＼版.mkv")
	if err != nil || obj.GetID() != "file1" || obj.GetName() != "港／台＼版.mkv" {
		t.Fatal(obj, err)
	}
}

func TestPlayerMobile139AmbiguousOrCyclic(t *testing.T) {
	for _, data := range []string{
		`{"items":[{"name":"A","fileId":"x"},{"name":"A","fileId":"y"}]}`,
		`{"items":[{"name":"A","fileId":"x"},{"name":"B","fileId":"x"}]}`,
		`{"items":[],"nextPageCursor":"again"}`,
	} {
		d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
			return playerResponse(r, 200, `{"success":true,"data":`+data+`}`)
		})
		if _, err := d.Get(t.Context(), "/A"); err == nil || errors.Is(err, errs.ObjectNotFound) {
			t.Error("invalid result accepted")
		}
	}
}

func TestPlayerMobile139Download(t *testing.T) {
	for _, tc := range []struct{ reply, want string }{
		{`{"url":"https://download.yun.139.com/original","cdnUrl":"https://cdn.10086.cn/copy","cdnSwitch":true}`, "https://cdn.10086.cn/copy"},
		{`{"url":"https://download.yun.139.com/original","cdnUrl":"https://invalid.example","cdnSwitch":true}`, "https://download.yun.139.com/original"},
		{`{"url":"https://download.yun.139.com/original","cdnUrl":"https://cdn.10086.cn/copy","cdnSwitch":false}`, "https://download.yun.139.com/original"},
		{`{"url":"http://download.yun.139.com/original"}`, ""},
		{`{"url":"https://127.0.0.1/private"}`, ""},
		{`{"url":"https://download.yun.139.com.example.org/private"}`, ""},
		{`{"url":"https://user@download.yun.139.com/original"}`, ""},
	} {
		d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
			if r.URL.String() != playerTestRoute+"/file/getDownloadUrl" {
				t.Error("wrong link request")
			}
			return playerResponse(r, 200, `{"success":true,"data":`+tc.reply+`}`)
		})
		link, err := d.Link(t.Context(), &model.Object{ID: "file"}, model.LinkArgs{})
		if tc.want == "" {
			if err == nil || link != nil {
				t.Error("unsafe media URL accepted")
			}
		} else if err != nil || link.URL != tc.want || len(link.Header) > 0 || link.Expiration == nil {
			t.Error("wrong original URL or headers")
		}
	}
}

// The list comes newest change first: here 201 down to 1.
func TestPlayerMobile139NamesComeInNumberOrder(t *testing.T) {
	asked := 0
	d := playerTestDrive(func(r *http.Request) (*http.Response, error) {
		asked++
		var request struct {
			PageInfo struct {
				PageCursor string
				PageSize   int
			}
		}
		if err := json.NewDecoder(r.Body).Decode(&request); err != nil {
			return nil, err
		}
		start, _ := strconv.Atoi(strings.TrimPrefix(request.PageInfo.PageCursor, "after "))
		rows, next := []map[string]any{}, ""
		for i := start; i < min(start+request.PageInfo.PageSize, 201); i++ {
			rows = append(rows, map[string]any{"type": "file", "fileId": fmt.Sprintf("f%d", i), "name": fmt.Sprintf("%d.mp4", 201-i), "size": 1})
		}
		if end := start + request.PageInfo.PageSize; end < 201 {
			next = fmt.Sprintf("after %d", end)
		}
		reply, _ := json.Marshal(map[string]any{"success": true, "data": map[string]any{"items": rows, "nextPageCursor": next}})
		return playerResponse(r, 200, string(reply))
	})
	dir := &model.Object{ID: "folder1", IsFolder: true}
	for _, size := range []int{48, 100} {
		var names []string
		for cursor := ""; ; {
			rows, next, _, err := d.PlayerPageSized(context.Background(), dir, cursor, "name_asc", size)
			if err != nil {
				t.Fatal(size, cursor, err)
			}
			for _, row := range rows {
				names = append(names, row.GetName())
			}
			if cursor = next; cursor == "" {
				break
			}
		}
		if len(names) != 201 || names[0] != "1.mp4" || names[1] != "2.mp4" || names[9] != "10.mp4" || names[200] != "201.mp4" {
			t.Fatal(size, len(names), names[:min(len(names), 12)])
		}
	}
	if asked != 3 {
		t.Fatal("the list and the play queue should share one reading", asked)
	}
}
