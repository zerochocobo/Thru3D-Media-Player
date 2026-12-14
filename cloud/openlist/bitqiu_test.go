package cloudcore

import (
	"bytes"
	"encoding/json"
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

// Use the real driver, database, cursor router and loopback playback server.
// Both the BitQiu API and the separate media host are offline fixtures.
func assertBitQiuCore(t *testing.T, call func(string, string, any) map[string]any) {
	t.Helper()
	const mount = "/bf3d0010-abcd-4321-9abc-000000000001"
	const name = "中文 #%.mp4"
	const mediaURL = "https://media.example.invalid/fixture"
	const agent = "BitQiu-fixture/1"
	payload := bytes.Repeat([]byte("0123456789abcdef"), 128)
	var pages, tickets, reads atomic.Int32
	original := http.DefaultTransport
	media := cloudnet.HttpClient()
	mediaTransport := media.Transport
	defer func() {
		http.DefaultTransport = original
		media.Transport = mediaTransport
	}()
	http.DefaultTransport = baiduTransport(func(r *http.Request) (*http.Response, error) {
		if r.Method != "POST" || r.URL.Scheme != "https" || r.URL.Host != "pan.bitqiu.com" ||
			r.Header.Get("Cookie") != "sid=bitqiu-private-fixture" || r.Header.Get("User-Platform") != "fixture-device" ||
			r.UserAgent() != agent || r.ParseForm() != nil {
			return nil, fmt.Errorf("unexpected BitQiu API request or session")
		}
		var data any
		switch r.URL.Path {
		case "/user/getInfo":
			data = map[string]any{"rootDirId": "root", "userId": 42}
		case "/apiToken/cfi/fs/resources/pages":
			pages.Add(1)
			form := r.PostForm
			if form.Get("userId") != "42" || form.Get("page") != form.Get("currentPage") {
				return nil, fmt.Errorf("wrong BitQiu account or cursor")
			}
			folder := map[string]any{"resourceId": "folder", "resourceType": 1, "parentId": "root", "name": "电影"}
			other := map[string]any{"resourceId": "other", "parentId": "root", "name": "other.txt", "size": 32}
			film := map[string]any{"resourceId": "film", "parentId": "folder", "name": name, "size": len(payload)}
			switch form.Get("parentId") + "/" + form.Get("limit") + "/" + form.Get("page") {
			case "root/100/1": // Cold history lookup walks the path before any browsing.
				data = map[string]any{"currentPage": 1, "totalCount": 2, "data": []any{folder, other}}
			case "root/1/1":
				data = map[string]any{"currentPage": 1, "totalCount": 2, "hasNext": true, "data": []any{folder}}
			case "root/1/2":
				data = map[string]any{"currentPage": 2, "totalCount": 2, "data": []any{other}}
			case "folder/100/1", "folder/48/1":
				data = map[string]any{"currentPage": 1, "totalCount": 1, "data": []any{film}}
			default:
				return nil, fmt.Errorf("unexpected BitQiu listing request")
			}
		case "/download/getUrl":
			if r.PostForm.Get("fileIds") != "film" {
				return nil, fmt.Errorf("wrong BitQiu playback identity")
			}
			tickets.Add(1)
			data = map[string]any{"url": mediaURL, "size": len(payload)}
		default:
			return nil, fmt.Errorf("unexpected BitQiu API method")
		}
		w := httptest.NewRecorder()
		w.Header().Set("Content-Type", "application/json")
		if err := json.NewEncoder(w).Encode(map[string]any{"code": 10200, "data": data}); err != nil {
			return nil, err
		}
		return w.Result(), nil
	})
	media.Transport = baiduTransport(func(r *http.Request) (*http.Response, error) {
		if r.Method != "GET" || r.URL.String() != mediaURL || r.UserAgent() != agent ||
			r.Header.Get("Cookie") != "" || r.Header.Get("Authorization") != "" || r.Header.Get("User-Platform") != "" {
			return nil, fmt.Errorf("unexpected media request or leaked BitQiu session")
		}
		reads.Add(1)
		w := httptest.NewRecorder()
		http.ServeContent(w, r, name, time.Time{}, bytes.NewReader(payload))
		return w.Result(), nil
	})

	addition, _ := json.Marshal(map[string]string{"cookie": "sid=bitqiu-private-fixture", "user_agent": agent, "user_platform": "fixture-device"})
	created := call("POST", "/create", map[string]any{"mount_path": mount, "driver": "BitQiuPlayer", "addition": string(addition), "web_proxy": true})
	id := int(created["data"].(map[string]any)["id"].(float64))
	defer call("POST", "/delete?id="+fmtInt(id), nil)
	var sealed string
	if err := db.GetDb().Raw("SELECT addition FROM x_storages WHERE id = ?", id).Scan(&sealed).Error; err != nil {
		t.Fatal(err)
	}
	loaded, err := db.GetStorageById(uint(id))
	if err != nil || !strings.HasPrefix(sealed, "vrpp1:") || strings.Contains(sealed, "bitqiu-private-fixture") ||
		!strings.Contains(loaded.Addition, "sid=bitqiu-private-fixture") {
		t.Fatal("BitQiu session encryption or recovery failed")
	}
	open := func(fileID string) string {
		target := map[string]any{"mount": mount, "path": "/电影/" + name, "id": fileID, "resolve_path": fileID == ""}
		if fileID != "" {
			target["size"] = len(payload)
		}
		data := call("POST", "/archive-stream", target)["data"].(map[string]any)
		link := data["stream"].(string)
		if data["name"] != name || data["id"] != "film" || data["size"] != float64(len(payload)) || !strings.HasPrefix(link, streamBase+"-archive/") {
			t.Fatal("BitQiu archive stream changed the file identity")
		}
		return link
	}
	cold := open("")
	if pages.Load() != 2 {
		t.Fatal("history did not resolve the two path components")
	}
	list := func(path, folderID string, size, offset int) map[string]any {
		q := map[string]any{"mount": mount, "path": path, "folder_id": folderID, "offset": offset, "page_size": size, "order": "source"}
		return call("POST", "/directory", q)["data"].(map[string]any)
	}
	first, second := list("/", "", 1, 0), list("/", "", 1, 1)
	if first["next_offset"] != float64(1) || second["next_offset"] != float64(-1) ||
		first["content"].([]any)[0].(map[string]any)["id"] != "folder" || second["content"].([]any)[0].(map[string]any)["id"] != "other" {
		t.Fatal("BitQiu cursor paging failed")
	}
	row := list("/电影", "folder", 48, 0)["content"].([]any)[0].(map[string]any)
	warm := open(row["id"].(string))
	if pages.Load() != 5 || tickets.Load() != 0 || reads.Load() != 0 {
		t.Fatal("opening the listed object rescanned or fetched the body before reading")
	}
	// Only the loopback lease uses a real socket.
	player := &http.Client{Transport: original, Timeout: 5 * time.Second}
	for _, link := range []string{cold, warm} {
		req, err := http.NewRequest("GET", link, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Range", "bytes=11-37")
		res, err := player.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		body, err := io.ReadAll(res.Body)
		res.Body.Close()
		if err != nil || res.StatusCode != http.StatusPartialContent || !bytes.Equal(body, payload[11:38]) {
			t.Fatal("BitQiu original-file range failed", res.StatusCode)
		}
	}
	if pages.Load() != 5 || tickets.Load() != 1 || reads.Load() != 2 {
		t.Fatal("BitQiu leases should reuse one ticket for the same object")
	}
}
