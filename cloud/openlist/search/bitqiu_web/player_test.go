// SPDX-License-Identifier: AGPL-3.0-only
package bitqiu

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

type fixtureTransport func(*http.Request) (*http.Response, error)

func (f fixtureTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func fixtureDriver(t *testing.T, reply func(*http.Request) (int, string)) *BitQiu {
	t.Helper()
	old := http.DefaultTransport
	t.Cleanup(func() { http.DefaultTransport = old })
	http.DefaultTransport = fixtureTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.Scheme != "https" || r.URL.Host != "pan.bitqiu.com" || r.Method != "POST" || r.ParseForm() != nil ||
			r.Form.Get("org_channel") != "default|default|default" || !strings.Contains(r.Header.Get("Cookie"), "sid=private") ||
			r.Header.Get("User-Platform") != "device" || r.UserAgent() != "fixture" {
			t.Fatal("unexpected API request")
		}
		status, body := reply(r)
		return &http.Response{StatusCode: status, Header: http.Header{"Location": {"https://elsewhere.invalid/"}}, Body: io.NopCloser(strings.NewReader(body))}, nil
	})
	return &BitQiu{Addition: Addition{Cookie: "sid=private; a.b=abc==", UserAgent: "fixture", UserPlatform: "device"}}
}

const rootResponse = `{"code":"10200","data":{"rootDirId":"root","userId":"99"}}`

func TestPlayerBitQiuAuth(t *testing.T) {
	ctx := context.Background()
	for _, tc := range []struct {
		name   string
		status int
		body   string
		want   error
	}{
		{"redirect", 302, "", errAuth},
		{"http", 403, "", errAuth},
		{"verify", 200, `{"code":10807,"message":"private"}`, errAuth},
		{"expired", 200, `{"code":"10404","message":"private"}`, errAuth},
		{"unbound", 200, `{"code":10200,"data":{}}`, errAuth},
		{"html", 200, "<html>private</html>", ErrReply},
		{"refused", 200, `{"code":10200,"data":{"rootDirId":"../wrong"}}`, errAuth},
	} {
		t.Run(tc.name, func(t *testing.T) {
			calls := 0
			d := fixtureDriver(t, func(r *http.Request) (int, string) {
				calls++
				if r.URL.Path != "/user/getInfo" {
					t.Fatal("unexpected login attempt")
				}
				return tc.status, tc.body
			})
			if err := d.Init(ctx); !errors.Is(err, tc.want) || strings.Contains(err.Error(), "private") {
				t.Fatal("unexpected error", err)
			}
			if calls != 1 || d.client != nil {
				t.Fatal("retried or retained rejected session")
			}
		})
	}
}

func TestPlayerBitQiuRejectLocalInput(t *testing.T) {
	d := fixtureDriver(t, func(*http.Request) (int, string) { t.Fatal("unexpected request"); return 500, "" })
	d.Cookie = "a=b\r\nprivate"
	if !errors.Is(d.Init(context.Background()), errAuth) {
		t.Fatal("header injection")
	}
	if _, err := d.PlayerFolder(context.Background(), "/a/../b", "id"); err == nil {
		t.Fatal("unclean path")
	}
	if _, err := d.PlayerFolder(context.Background(), "/b", "bad/id"); err == nil {
		t.Fatal("malformed file id")
	}
	if _, _, _, err := d.PlayerPageSized(context.Background(), &model.Object{ID: "root", IsFolder: true}, "", "source", 101); err == nil {
		t.Fatal("page too large")
	}
}

func TestPlayerBitQiuColdAndStale(t *testing.T) {
	ctx := context.Background()
	response := `{"code":10200,"data":{"totalCount":1,"data":[{"resourceId":"A","resourceType":1,"name":"电影"}]}}`
	calls := 0
	d := fixtureDriver(t, func(r *http.Request) (int, string) {
		if r.URL.Path == "/user/getInfo" {
			return 200, rootResponse
		}
		if r.URL.Path != listURL || r.PostForm.Get("userId") != "99" {
			t.Fatal("unexpected listing request")
		}
		calls++
		return 200, response
	})
	if err := d.Init(ctx); err != nil {
		t.Fatal(err)
	}
	folder, err := d.PlayerFolder(ctx, "/电影", "")
	if err != nil || folder.GetID() != "A" || !folder.IsDir() {
		t.Fatal("cold folder", err)
	}
	response = `{"code":10200,"data":{"data":[{"resourceId":"C","name":"港/台\\版.mkv"},{"resourceId":"D","name":"plain.mkv"}]}}`
	if film, err := d.Get(ctx, "/港／台＼版.mkv"); err != nil || film.GetID() != "C" || film.GetPath() != "/港／台＼版.mkv" {
		t.Fatal("name with slashes", film, err)
	}
	response = `{"code":10200,"data":{"data":[{"resourceId":"A","name":"movie"},{"resourceId":"B","name":"movie"}]}}`
	if _, err := d.Get(ctx, "/movie"); err == nil {
		t.Fatal("ambiguous lookup")
	}
	response = `{"code":10200,"data":{"data":[{"resourceId":"A","name":"movie","parentId":"other"}]}}`
	if _, err := d.Get(ctx, "/movie"); !errors.Is(err, ErrReply) {
		t.Fatal("wrong parent")
	}
	response = `{"code":10401,"message":"private"}`
	if _, err := d.Get(ctx, "/movie"); !errors.Is(err, errAuth) || calls != 5 {
		t.Fatal("unexpected retry")
	}
	if err := d.Drop(ctx); err != nil || d.Cookie != "" || d.client != nil {
		t.Fatal("session retained")
	}
}

func TestPlayerBitQiuDownloadBoundary(t *testing.T) {
	ctx := context.Background()
	response := ""
	d := fixtureDriver(t, func(r *http.Request) (int, string) {
		if r.URL.Path == "/user/getInfo" {
			return 200, rootResponse
		}
		if r.URL.Path != "/download/getUrl" || r.Form.Get("fileIds") != "id" {
			t.Fatal("wrong file")
		}
		return 200, response
	})
	if err := d.Init(ctx); err != nil {
		t.Fatal(err)
	}
	obj := &model.Object{ID: "id", Size: 123}
	for _, bad := range []string{
		`{"url":"http://cdn.invalid/private"}`,
		`{"url":"https://user:private@cdn.invalid/"}`,
		`{"url":"https://cdn.invalid/private","size":321}`,
	} {
		response = `{"code":"10200","data":` + bad + "}"
		if _, err := d.Link(ctx, obj, model.LinkArgs{}); err == nil || strings.Contains(err.Error(), "private") {
			t.Fatal("bad address or metadata")
		}
	}
	response = `{"code":"10200","data":{"url":"https://cdn.invalid/video","size":"123"}}`
	link, err := d.Link(ctx, obj, model.LinkArgs{})
	if err != nil || len(link.Header) != 1 || link.Header.Get("User-Agent") != "fixture" {
		t.Fatal("unexpected CDN credentials", err)
	}
}

// The list comes in order of change: here 201 down to 1.
func TestPlayerBitQiuNamesComeInNumberOrder(t *testing.T) {
	asked := 0
	d := fixtureDriver(t, func(r *http.Request) (int, string) {
		if r.URL.Path == "/user/getInfo" {
			return 200, rootResponse
		}
		asked++
		page, _ := strconv.Atoi(r.Form.Get("currentPage"))
		limit, _ := strconv.Atoi(r.Form.Get("limit"))
		rows := []map[string]any{}
		for i := (page - 1) * limit; i < min(page*limit, 201); i++ {
			rows = append(rows, map[string]any{"resourceId": fmt.Sprintf("f%d", i), "name": fmt.Sprintf("%d.mp4", 201-i), "size": 1, "resourceType": 2})
		}
		reply, _ := json.Marshal(map[string]any{"code": 10200, "data": map[string]any{"currentPage": page, "totalCount": 201, "hasNext": page*limit < 201, "data": rows}})
		return 200, string(reply)
	})
	if err := d.Init(context.Background()); err != nil {
		t.Fatal(err)
	}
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
