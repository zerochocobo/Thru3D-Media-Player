package guangya_open

import (
	"context"
	"net/http"
	"testing"
)

func TestPlayerGuangyaNamesWithSlashes(t *testing.T) {
	serve(t, func(w http.ResponseWriter, r *http.Request) {
		reply := ""
		switch r.URL.Path {
		case "/v1/auth/token":
			reply = `{"access_token":"a","refresh_token":"r2","expires_in":7200}`
		case "/openapi/v1/file/get_file_detail":
			reply = `{"code":0,"data":{"fileInfo":{"fileId":"v","fileName":"港/台\\版.mkv","fileSize":100,"resType":1,"depth":2}}}`
		case "/openapi/v1/file/get_file_list":
			reply = `{"code":0,"data":{"total":1,"list":[{"fileId":"f","fileName":"合/集","resType":2}]}}`
			if r.URL.Query().Get("parentId") == "f" {
				reply = `{"code":0,"data":{"total":1,"list":[{"fileId":"v","fileName":"港/台\\版.mkv","fileSize":100,"resType":1}]}}`
			}
		default:
			t.Error("unexpected request", r.URL.Path)
		}
		w.Write([]byte(reply))
	})
	d := &PlayerGuangya{PlayerCredential: PlayerCredential{ClientID: testClient, RefreshToken: "r"}}
	ctx := context.Background()
	if err := d.Init(ctx); err != nil {
		t.Fatal(err)
	}
	dir, err := d.PlayerFolder(ctx, "/合／集", "")
	if err != nil || dir.GetID() != "f" {
		t.Fatal(dir, err)
	}
	rows, _, _, err := d.PlayerPage(ctx, dir, "", "source")
	if err != nil || len(rows) != 1 || rows[0].GetName() != "港／台＼版.mkv" {
		t.Fatal(rows, err)
	}
	if obj, _, err := d.PlayerArchiveTarget(ctx, "/合／集/港／台＼版.mkv", "v"); err != nil || obj.GetName() != "港／台＼版.mkv" {
		t.Fatal(obj, err)
	}
	if _, _, err := d.PlayerArchiveTarget(ctx, "/合／集/港／台.mkv", "v"); err == nil {
		t.Fatal("renamed file accepted")
	}
}
