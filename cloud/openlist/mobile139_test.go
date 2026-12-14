package cloudcore

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/db"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
)

// Exercise the real mount, encrypted addition, cursor cache and Range proxy.
// Both 139 and its download node are intercepted. All secrets are synthetic.
func assertMobile139Core(t *testing.T, call func(string, string, any) map[string]any) {
	t.Run("Mobile139RenewBrowseAndRange", func(t *testing.T) {
		const mount = "/12345678-1234-1234-1234-123456789139"
		const name = "移动 #%.mp4"
		payload := bytes.Repeat([]byte("139-original-fixture"), 4096)
		session := func(token string) string { return base64.StdEncoding.EncodeToString([]byte("kind:account:" + token)) }
		old := session(fmt.Sprintf("old|a|b|%d", time.Now().Add(time.Hour).UnixMilli()))
		fresh := fmt.Sprintf("rotated|a|b|%d", time.Now().Add(30*24*time.Hour).UnixMilli())
		var renewals, pages, tickets, reads atomic.Int32
		original := http.DefaultTransport
		media := cloudnet.HttpClient()
		originalMedia := media.Transport
		defer func() { http.DefaultTransport, media.Transport = original, originalMedia }()
		http.DefaultTransport = baiduTransport(func(r *http.Request) (*http.Response, error) {
			if r.Method != http.MethodPost || r.URL.Scheme != "https" {
				return nil, errors.New("unexpected 139 request")
			}
			if r.URL.Path != "/tellin/authTokenRefresh.do" && r.Header.Get("Authorization") != "Basic "+session(fresh) {
				t.Error("renewed authorization missing")
			}
			data, _ := io.ReadAll(r.Body)
			var body string
			switch r.URL.Hostname() + r.URL.Path {
			case "aas.caiyun.feixin.10086.cn/tellin/authTokenRefresh.do":
				if r.Header.Get("Authorization") != "" || !bytes.Contains(data, []byte("<token>old|")) {
					t.Error("invalid refresh")
				}
				renewals.Add(1)
				body = "<root><return>0</return><token>" + fresh + "</token></root>"
			case "user-njs.yun.139.com/user/route/qryRoutePolicy":
				body = `{"success":true,"data":{"routePolicyList":[{"modName":"personal","httpsUrl":"https://personal-kd-njs.yun.139.com/hcy"}]}}`
			case "personal-kd-njs.yun.139.com/hcy/file/list":
				pages.Add(1)
				var req struct {
					Parent string `json:"parentFileId"`
					Page   struct {
						Cursor string `json:"pageCursor"`
						Size   int    `json:"pageSize"`
					} `json:"pageInfo"`
				}
				if json.Unmarshal(data, &req) != nil || req.Parent != "/" || req.Page.Size != 100 {
					t.Error("incorrect folder or size")
				}
				switch req.Page.Cursor {
				case "":
					body = `{"success":true,"data":{"nextPageCursor":"next+opaque=","items":[{"type":"folder","fileId":"dir","name":"目录"}]}}`
				case "next+opaque=":
					body = fmt.Sprintf(`{"success":true,"data":{"items":[{"type":"file","fileId":"f-original","name":%q,"size":%d}]}}`, name, len(payload))
				default:
					t.Error("incorrect continuation")
				}
			case "personal-kd-njs.yun.139.com/hcy/file/getDownloadUrl":
				if string(data) != `{"fileId":"f-original"}` {
					t.Error("wrong file identity")
				}
				tickets.Add(1)
				body = `{"success":true,"data":{"cdnSwitch":true,"cdnUrl":"https://media.yun.139.com/original?ticket=signed-fixture"}}`
			default:
				return nil, errors.New("unexpected 139 host")
			}
			return &http.Response{StatusCode: 200, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(body)), Request: r}, nil
		})
		media.Transport = baiduTransport(func(r *http.Request) (*http.Response, error) {
			if r.URL.Host != "media.yun.139.com" || r.URL.Query().Get("ticket") != "signed-fixture" || r.Header.Get("Authorization") != "" || r.Header.Get("Cookie") != "" {
				return nil, errors.New("unexpected media request or credential forwarding")
			}
			reads.Add(1)
			w := httptest.NewRecorder()
			http.ServeContent(w, r, name, time.Time{}, bytes.NewReader(payload))
			return w.Result(), nil
		})
		addition, _ := json.Marshal(map[string]string{"authorization": "Basic " + old})
		created := call("POST", "/create", map[string]any{"mount_path": mount, "driver": "Mobile139Player", "addition": string(addition), "web_proxy": true})
		id := int(created["data"].(map[string]any)["id"].(float64))
		defer call("POST", "/delete?id="+fmtInt(id), nil)
		var stored string
		if err := db.GetDb().Raw("SELECT addition FROM x_storages WHERE id = ?", id).Scan(&stored).Error; err != nil {
			t.Fatal(err)
		}
		row, err := db.GetStorageById(uint(id))
		if err != nil || !strings.HasPrefix(stored, "vrpp1:") || strings.Contains(stored, session(fresh)) || !strings.Contains(row.Addition, session(fresh)) {
			t.Fatal("139 rotated credential was not stored securely")
		}
		page := func(offset int) map[string]any {
			return call("POST", "/directory", map[string]any{"mount": mount, "path": "/", "order": "source", "offset": offset, "page_size": 100})["data"].(map[string]any)
		}
		first, second := page(0), page(100)
		item := second["content"].([]any)[0].(map[string]any)
		if first["next_offset"] != float64(100) || second["next_offset"] != float64(-1) || item["id"] != "f-original" || item["name"] != name || tickets.Load() != 0 || reads.Load() != 0 {
			t.Fatal("139 pagination or deferred playback failed")
		}
		data := call("POST", "/archive-stream", map[string]any{"mount": mount, "path": "/" + name, "id": item["id"], "size": len(payload)})["data"].(map[string]any)
		link := data["stream"].(string)
		if !strings.HasPrefix(link, "http://127.0.0.1:") || strings.Contains(link, "signed-fixture") {
			t.Fatal("expected a local playback lease")
		}
		client := http.Client{Transport: original}
		for _, start := range []int{11, len(payload) - 37} {
			req, _ := http.NewRequest(http.MethodGet, link, nil)
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", start, start+36))
			resp, err := client.Do(req)
			if err != nil {
				t.Fatal(err)
			}
			part, err := io.ReadAll(resp.Body)
			resp.Body.Close()
			if err != nil || resp.StatusCode != http.StatusPartialContent || !bytes.Equal(part, payload[start:start+37]) {
				t.Fatal("139 original range read failed")
			}
		}
		if renewals.Load() != 1 || pages.Load() != 2 || tickets.Load() != 1 || reads.Load() != 2 {
			t.Fatal("unexpected refresh, page, ticket or range counts", renewals.Load(), pages.Load(), tickets.Load(), reads.Load())
		}
	})
}
