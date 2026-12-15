package cloudcore

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
)

// Use the pinned drivers with synthetic accounts. Intercept every API call.
// Aliyun and OneDrive send the actual bytes to a loopback part endpoint.
func assertUploadDrivers(t *testing.T, call func(string, string, any) map[string]any) {
	for i, driver := range []string{"123 Open", "BaiduNetdisk", "AliyundriveOpen", "Onedrive"} {
		t.Run("NativeUpload"+driver, func(t *testing.T) {
			f, body := uploadFixture(t)
			name := filepath.Base(f.Name())
			var committed, received atomic.Bool
			part := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				data, err := io.ReadAll(r.Body)
				if err != nil || !bytes.Equal(data, body) || r.Method != "PUT" || r.Header.Get("Authorization") != "" {
					t.Error("wrong part payload or headers", err)
				}
				received.Store(true)
				if driver == "Onedrive" {
					committed.Store(true)
					w.WriteHeader(201)
				}
			}))
			defer part.Close()
			mount := fmt.Sprintf("/af00000%d-4444-5555-6666-aaaaaaaaaaaa", i)
			original := base.RestyClient.GetClient().Transport
			defer base.RestyClient.SetTransport(original)
			var made atomic.Bool
			folder := map[string]string{
				"123 Open":        `{"fileId":72,"filename":"新目录","type":1}`,
				"BaiduNetdisk":    `{"fs_id":72,"server_filename":"新目录","path":"/新目录","isdir":1}`,
				"AliyundriveOpen": `{"file_id":"72","name":"新目录","type":"folder","updated_at":"2026-10-09T00:00:00Z"}`,
				"Onedrive":        `{"id":"72","name":"新目录","folder":{}}`,
			}[driver]
			entry := func(s string) string {
				if made.Load() {
					return s + "," + folder
				}
				if !committed.Load() {
					return ""
				}
				return s
			}
			aliFile := fmt.Sprintf(`{"file_id":"42","name":%q,"type":"file","size":%d,"updated_at":"2026-10-09T00:00:00Z"}`, name, len(body))
			baiduFile := fmt.Sprintf(`{"fs_id":42,"server_filename":%q,"path":%q,"size":%d,"isdir":0}`, name, "/"+name, len(body))
			base.RestyClient.SetTransport(baiduTransport(func(r *http.Request) (*http.Response, error) {
				var raw string
				q := r.URL.Query()
				switch {
				case r.URL.Host == "api.oplist.org":
					raw = `{"access_token":"fixture","refresh_token":"refreshed","expires_in":7200}`
				case r.URL.Path == "/api/v2/file/list":
					raw = `{"code":0,"data":{"lastFileId":-1,"fileList":[` + entry(fmt.Sprintf(`{"fileId":42,"filename":%q,"size":%d,"type":0}`, name, len(body))) + `]}}`
				case r.URL.Path == "/upload/v1/file/mkdir":
					var params map[string]any
					if json.NewDecoder(r.Body).Decode(&params) != nil || params["parentID"] != "0" || params["name"] != "新目录" {
						t.Error("bad 123 folder", params)
					}
					made.Store(true)
					raw = `{"code":0,"data":{"dirID":72}}`
				case r.URL.Path == "/upload/v2/file/create":
					var params map[string]any
					if json.NewDecoder(r.Body).Decode(&params) != nil || params["duplicate"] != float64(1) || params["filename"] != name || params["parentFileId"] != float64(0) {
						t.Error("bad 123 creation", params)
					}
					committed.Store(true)
					raw = `{"code":0,"data":{"fileID":42,"reuse":true}}`
				case r.URL.Path == "/rest/2.0/xpan/nas":
					raw = `{"errno":0,"vip_type":0}`
				case q.Get("method") == "list":
					raw = `{"errno":0,"list":[` + entry(baiduFile) + `]}`
				case q.Get("method") == "create":
					if r.FormValue("rtype") != "0" || r.FormValue("isdir") != "1" || r.FormValue("path") != "/新目录" {
						t.Error("bad Baidu folder")
					}
					made.Store(true)
					raw = folder
				case q.Get("method") == "precreate":
					if r.FormValue("rtype") != "0" || r.FormValue("path") != "/"+name {
						t.Error("bad Baidu precreate")
					}
					committed.Store(true)
					raw = `{"errno":0,"return_type":2,"info":` + baiduFile + `}`
				case strings.HasSuffix(r.URL.Path, "/user/getDriveInfo"):
					raw = `{"user_id":"fixture","default_drive_id":"drive"}`
				case strings.HasSuffix(r.URL.Path, "/openFile/list"):
					raw = `{"items":[` + entry(aliFile) + `]}`
				case strings.HasSuffix(r.URL.Path, "/openFile/create"):
					var params map[string]any
					if json.NewDecoder(r.Body).Decode(&params) != nil || params["check_name_mode"] != "refuse" || params["parent_file_id"] != "root" {
						t.Error("bad Aliyun creation")
					}
					if params["type"] == "folder" && params["name"] == "新目录" {
						made.Store(true)
						raw = folder
						break
					}
					raw = fmt.Sprintf(`{"file_id":"42","upload_id":"part","part_info_list":[{"part_number":1,"upload_url":%q}]}`, part.URL)
				case strings.HasSuffix(r.URL.Path, "/openFile/complete"):
					if !received.Load() {
						t.Error("missing upload")
					}
					committed.Store(true)
					raw = aliFile
				case strings.HasSuffix(r.URL.Path, "/drive/root"):
					raw = `{"id":"root","folder":{}}`
				case strings.HasSuffix(r.URL.Path, "/root/children") && r.Method == "POST":
					var params map[string]any
					if json.NewDecoder(r.Body).Decode(&params) != nil || params["@microsoft.graph.conflictBehavior"] != "fail" || params["name"] != "新目录" || params["folder"] == nil {
						t.Error("bad OneDrive folder")
					}
					made.Store(true)
					raw = folder
				case strings.HasSuffix(r.URL.Path, "/root/children"):
					raw = `{"value":[` + entry(fmt.Sprintf(`{"id":"42","name":%q,"size":%d}`, name, len(body))) + `]}`
				case strings.HasSuffix(r.URL.Path, "/createUploadSession"):
					data, _ := io.ReadAll(r.Body)
					if !strings.Contains(string(data), `"@microsoft.graph.conflictBehavior":"fail"`) || !strings.Contains(r.URL.Path, name) {
						t.Error("bad OneDrive create session", string(data), r.URL.Path)
					}
					raw = fmt.Sprintf(`{"uploadUrl":%q}`, part.URL)
				default:
					t.Error("unexpected request", r.Method, r.URL.Path)
					return nil, fmt.Errorf("unexpected API")
				}
				return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(raw)), Request: r}, nil
			}))
			add := map[string]any{"root_folder_path": "/", "root_folder_id": "0", "region": "global", "use_online_api": true, "api_url_address": "https://api.oplist.org/fixture", "refresh_token": "fixture", "AccessToken": "fixture"}
			if driver == "123 Open" {
				add["RefreshToken"] = "fixture"
				add["api_url_address"] = "https://api.oplist.org/123cloud/renewapi"
			}
			if driver == "AliyundriveOpen" {
				add["root_folder_id"] = "root"
				add["drive_type"] = "default"
				add["alipan_type"] = "default"
			}
			data, _ := json.Marshal(add)
			created := call("POST", "/create", map[string]any{"mount_path": mount, "driver": driver, "addition": string(data), "web_proxy": true})
			defer Request("POST", "/delete?id="+fmtInt(int(created["data"].(map[string]any)["id"].(float64))), "")
			target, _ := json.Marshal(uploadTarget{Mount: mount, Driver: driver, Name: name, Path: "/", Size: int64(len(body)), Modified: uploadTime(t, f)})
			for _, want := range []string{"copied", "exists"} {
				key, _ := NewTrackedRequest("upload", 1)
				reply, err := UploadLocal(key, string(target), f.Name(), nil)
				if err != nil || !strings.Contains(reply, want) {
					t.Fatalf("want %s, got %s %v", want, reply, err)
				}
			}
			payload, _ := json.Marshal(uploadTarget{Mount: mount, Driver: driver, Name: "新目录", Path: "/"})
			for _, want := range []string{`"folder":"72"`, "exists"} {
				key, _ := NewTrackedRequest("browse", 1)
				reply, err := CreateUploadFolder(key, string(payload))
				if err != nil || !strings.Contains(reply, want) {
					t.Fatalf("mkdir want %s, got %s %v", want, reply, err)
				}
			}
		})
	}
}
