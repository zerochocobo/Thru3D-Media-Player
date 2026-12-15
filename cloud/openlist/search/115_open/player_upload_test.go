package _115_open

import (
	"bytes"
	"context"
	"crypto/sha1"
	"fmt"
	"io"
	"net/http"
	"strings"
	"testing"

	sdk "github.com/OpenListTeam/115-sdk-go"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/stream"
)

func TestPlayerUpload115HashAndFolder(t *testing.T) {
	data := bytes.Repeat([]byte("film"), 50000)
	called := false
	transport := playerSearchTransport(func(r *http.Request) (*http.Response, error) {
		if r.URL.Path == "/open/folder/add" && r.FormValue("pid") == "42" && r.FormValue("file_name") == "新目录" {
			return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(`{"state":true,"data":{"file_name":"新目录","file_id":"72"}}`)), Request: r}, nil
		}
		if called || r.URL.Path != "/open/upload/init" || r.FormValue("target") != "U_1_42" ||
			r.FormValue("file_name") != "中文 #%.mp4" || r.FormValue("fileid") != fmt.Sprintf("%X", sha1.Sum(data)) ||
			r.FormValue("preid") != fmt.Sprintf("%X", sha1.Sum(data[:128*1024])) {
			t.Fatal("wrong upload target or hash")
		}
		called = true
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(`{"state":true,"data":{"status":2,"file_id":"13"}}`)), Request: r}, nil
	})
	d := &Open115{}
	d.client = sdk.New(sdk.WithAccessToken("fixture")).SetHttpClient(&http.Client{Transport: transport})
	ctx := context.Background()
	child, err := d.MakeDir(ctx, &model.Object{ID: "42", IsFolder: true}, "新目录")
	if err != nil || !child.IsDir() || child.GetName() != "新目录" || child.GetID() != "72" {
		t.Fatal("invalid new folder", err)
	}
	f := &stream.FileStream{Ctx: ctx, Obj: &model.Object{Name: "中文 #%.mp4", Size: int64(len(data))}, Reader: bytes.NewReader(data)}
	if err := d.Put(ctx, &model.Object{ID: "42", IsFolder: true}, f, func(float64) {}); err != nil || !called {
		t.Fatal(err)
	}
}
