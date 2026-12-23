package cloudcore

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
)

// The pinned Aliyun driver with "/合/集/港/台\版.mkv": what the player lists, searches, streams by
// path and reopens from history must all be the same spelling. Every request is intercepted.
func assertSlashNamesCore(t *testing.T, call func(string, string, any) map[string]any) {
	t.Helper()
	const mount, folder, film = "/00000000-0000-4000-8000-00000000005c", "/合／集", "港／台＼版.mkv"
	payload := bytes.Repeat([]byte("slash-name-fixture"), 2048)
	media := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.ServeContent(w, r, "v.mkv", time.Unix(0, 0), bytes.NewReader(payload))
	}))
	defer media.Close()
	original := base.RestyClient.GetClient().Transport
	defer base.RestyClient.SetTransport(original)
	base.RestyClient.SetTransport(baiduTransport(func(r *http.Request) (*http.Response, error) {
		var body map[string]any
		if r.Body != nil {
			json.NewDecoder(r.Body).Decode(&body)
		}
		file := map[string]any{"file_id": "v", "name": `港/台\版.mkv`, "type": "file", "size": len(payload), "updated_at": "2026-12-01T00:00:00Z"}
		status, reply := 200, map[string]any{}
		switch r.URL.Path {
		case "/alicloud/renewapi":
			reply = map[string]any{"access_token": "access", "refresh_token": "refresh"}
		case "/adrive/v1.0/user/getDriveInfo":
			reply = map[string]any{"user_id": "slash-user", "default_drive_id": "drive"}
		case "/adrive/v1.0/openFile/get":
			reply = file
		case "/adrive/v1.0/openFile/list":
			row := file
			if body["parent_file_id"] == "root" {
				row = map[string]any{"file_id": "f", "name": "合/集", "type": "folder", "updated_at": "2026-12-01T00:00:00Z"}
			}
			reply = map[string]any{"items": []any{row}}
		case "/adrive/v1.0/openFile/getDownloadUrl":
			reply = map[string]any{"url": media.URL + "/v.mkv"}
		case "/adrive/v1.0/openFile/get_by_path":
			status, reply = 404, map[string]any{"code": "NotFound.File", "message": "missing"}
		default:
			return nil, fmt.Errorf("unexpected request %s", r.URL.Path)
		}
		text, _ := json.Marshal(reply)
		return &http.Response{StatusCode: status, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(bytes.NewReader(text)), Request: r}, nil
	}))
	addition, _ := json.Marshal(map[string]any{"root_folder_id": "root", "drive_type": "default", "AccessToken": "access", "refresh_token": "refresh", "use_online_api": true,
		"alipan_type": "default", "api_url_address": "https://api.oplist.org/alicloud/renewapi", "order_by": "name", "order_direction": "ASC"})
	created := call("POST", "/create", map[string]any{"mount_path": mount, "driver": "AliyundriveOpen", "addition": string(addition), "web_proxy": true, "cache_expiration": 5})
	defer Request("POST", "/delete?id="+fmtInt(int(created["data"].(map[string]any)["id"].(float64))), "")
	first := func(answer map[string]any) map[string]any {
		t.Helper()
		rows := answer["data"].(map[string]any)["content"].([]any)
		if len(rows) != 1 {
			t.Fatal(rows)
		}
		return rows[0].(map[string]any)
	}
	if row := first(call("POST", "/directory", map[string]any{"mount": mount, "path": "/", "order": "source"})); "/"+row["name"].(string) != folder {
		t.Fatal(row)
	}
	if row := first(call("POST", "/directory", map[string]any{"mount": mount, "path": folder, "order": "source"})); row["name"] != film {
		t.Fatal(row)
	}
	for _, query := range []string{"港/台", "港／台", `台\版`} {
		if row := first(call("POST", "/search", map[string]any{"mount": mount, "path": folder, "query": query, "scope": "current", "kind": "video"})); row["path"] != folder+"/"+film {
			t.Fatal(query, row)
		}
	}
	// A cold open knows only the path; an open from the list also has the ID.
	for _, id := range []string{"", "v"} {
		dropCursorStorage(int(created["data"].(map[string]any)["id"].(float64)))
		data := call("POST", "/archive-stream", map[string]any{"mount": mount, "path": folder + "/" + film, "id": id, "modified": -1, "resolve_path": id == ""})["data"].(map[string]any)
		if data["name"] != film || data["id"] != "v" {
			t.Fatal(data)
		}
	}
	stream, err := Stream(mount + folder + "/" + film)
	if err != nil {
		t.Fatal(err)
	}
	request, _ := http.NewRequest("GET", stream, nil)
	request.Header.Set("Range", "bytes=18-53")
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if got, _ := io.ReadAll(response.Body); response.StatusCode != 206 || string(got) != strings.Repeat("slash-name-fixture", 2) {
		t.Fatal(response.StatusCode, len(got))
	}
}
