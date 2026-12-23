package _123_open

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/go-resty/resty/v2"
)

func TestPlayer123NamesWithSlashes(t *testing.T) {
	originalClient, old := base.RestyClient, FileList
	base.RestyClient = resty.New()
	defer func() { base.RestyClient, FileList = originalClient, old }()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		if r.URL.Query().Get("parentFileId") == "0" {
			fmt.Fprint(w, `{"code":0,"data":{"lastFileId":-1,"fileList":[{"fileId":7,"filename":"合/集","type":1}]}}`)
		} else {
			fmt.Fprint(w, `{"code":0,"data":{"lastFileId":-1,"fileList":[{"fileId":9,"filename":"港/台\\版.mkv","size":100,"type":0}]}}`)
		}
	}))
	defer server.Close()
	FileList = InitApiInfo(server.URL, 0)
	d := &Open123{Addition: Addition{AccessToken: "fixture"}, tm: &tokenManager{expiredAt: time.Now().Add(time.Hour)}}
	d.RootFolderID = "0"
	folder, err := d.PlayerFolder(context.Background(), "/合／集", "")
	if err != nil || folder.GetID() != "7" || folder.GetName() != "合／集" {
		t.Fatal(folder, err)
	}
	rows, _, _, err := d.PlayerPage(context.Background(), folder, "", "source")
	if err != nil || len(rows) != 1 || rows[0].GetName() != "港／台＼版.mkv" || rows[0].GetID() != "9" {
		t.Fatal(rows, err)
	}
}
