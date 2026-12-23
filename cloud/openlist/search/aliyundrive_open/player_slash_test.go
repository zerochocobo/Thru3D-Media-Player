package aliyundrive_open

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"reflect"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/go-resty/resty/v2"
)

// /电影/合/集 (folder f) holds "港/台\版.mkv"; get_by_path knows only the plain folder above it.
func TestNamesWithSlashesAreListedAndOpenedUnderTheirStandIn(t *testing.T) {
	old := base.RestyClient
	base.RestyClient = resty.New()
	defer func() { base.RestyClient = old }()
	d := &AliyundriveOpen{}
	d.RootFolderID, d.DriveId, d.AccessToken, d.OrderBy, d.OrderDirection = "root", "drive", "fixture", "name", "ASC"
	d.limiter = getLimiterForUser("slash-names")
	defer d.limiter.free()
	film := map[string]any{"file_id": "v", "name": "港/台\\版.mkv", "type": "file", "size": 100}
	var log []string
	base.RestyClient.SetTransport(playerListingTransport(func(r *http.Request) (*http.Response, error) {
		var body map[string]any
		json.NewDecoder(r.Body).Decode(&body)
		status, reply := 200, any(nil)
		switch strings.TrimPrefix(r.URL.Path, "/adrive/v1.0/openFile/") {
		case "get_by_path":
			log = append(log, "path "+body["file_path"].(string))
			if body["file_path"] == "/电影" {
				reply = map[string]any{"file_id": "p", "name": "电影", "type": "folder"}
			} else {
				status, reply = 404, map[string]any{"code": "NotFound.File", "message": "missing"}
			}
		case "get":
			log = append(log, "id "+body["file_id"].(string))
			reply = film
		case "list":
			marker, _ := body["marker"].(string)
			log = append(log, "list "+body["parent_file_id"].(string)+marker)
			switch body["parent_file_id"].(string) + marker {
			case "p":
				reply = map[string]any{"items": []any{map[string]any{"file_id": "x", "name": "合/集", "type": "file"}}, "next_marker": "2"}
			case "p2":
				reply = map[string]any{"items": []any{map[string]any{"file_id": "f", "name": "合/集", "type": "folder"}}}
			case "f":
				reply = map[string]any{"items": []any{film}}
			}
		}
		if reply == nil {
			t.Fatal("unexpected request", r.URL.Path, body)
		}
		text, _ := json.Marshal(reply)
		return &http.Response{StatusCode: status, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(string(text))), Request: r}, nil
	}))
	const folderPath, filmPath = "/电影/合／集", "/电影/合／集/港／台＼版.mkv"
	ctx := context.Background()
	folder, err := d.PlayerFolder(ctx, folderPath, "")
	if err != nil || folder.GetID() != "f" || folder.GetPath() != folderPath {
		t.Fatal(folder, err)
	}
	if want := []string{"path " + folderPath, "path /电影", "list p", "list p2"}; !reflect.DeepEqual(log, want) {
		t.Fatal(log)
	}
	rows, _, _, err := d.PlayerPage(ctx, folder, "", "source")
	if err != nil || len(rows) != 1 || rows[0].GetName() != "港／台＼版.mkv" || rows[0].GetPath() != filmPath {
		t.Fatal(rows, err)
	}
	log = nil
	if obj, _, err := d.PlayerArchiveTarget(ctx, filmPath, "v"); err != nil || obj.GetName() != "港／台＼版.mkv" || !reflect.DeepEqual(log, []string{"id v"}) {
		t.Fatal(obj, err, log)
	}
	if obj, _, err := d.PlayerArchiveTarget(ctx, filmPath, ""); err != nil || obj.GetID() != "v" || obj.GetName() != "港／台＼版.mkv" {
		t.Fatal(obj, err)
	}
	if _, _, err := d.PlayerArchiveTarget(ctx, "/电影/合／集/别的／片.mkv", ""); err == nil || err.Error() != "archive file missing" {
		t.Fatal(err)
	}
	// An ordinary missing path is still answered by the one direct request.
	log = nil
	if _, _, err := d.PlayerArchiveTarget(ctx, "/电影/没有.mkv", ""); err == nil || len(log) != 1 {
		t.Fatal(err, log)
	}
}
