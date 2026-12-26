package thunder

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

const rootLink = `{"kind":"drive#folder","folder_type":"DEFAULT_ROOT","id":"","space":"","name":"迅雷云盘"}`

func TestPlayerThunderNestedFolders(t *testing.T) {
	const outer = `{"kind":"drive#folder","id":"a","parent_id":"","name":"剧集"}`
	const inner = `{"kind":"drive#folder","id":"b","parent_id":"a","name":"第一季"}`
	const video = `{"kind":"drive#file","id":"v","parent_id":"b","name":"01.mp4","size":"1234"}`
	const trailer = `{"kind":"drive#file","id":"t","parent_id":"a","name":"预告.mp4","size":"567"}`
	playerFixture(t, func(r *http.Request) (string, error) {
		switch r.URL.Path {
		case "/v1/auth/token":
			return `{"access_token":"a","refresh_token":"r","token_type":"Bearer"}`, nil
		case "/drive/v1/files":
			switch r.URL.Query().Get("parent_id") {
			case "":
				return `{"files":[` + outer + `]}`, nil
			case "a":
				return `{"files":[` + trailer + "," + rootLink + "," + inner + `]}`, nil
			case "b":
				return `{"files":[` + rootLink + "," + video + `]}`, nil
			}
		case "/drive/v1/files/v":
			return video, nil
		case "/drive/v1/files/b":
			return inner, nil
		case "/drive/v1/files/a":
			return outer, nil
		}
		return "", fmt.Errorf("unexpected request %s", r.URL)
	})
	ctx := context.Background()
	d := &PlayerThunder{PlayerCredential: PlayerCredential{RefreshToken: "r", DeviceID: strings.Repeat("a", 32)}}
	if err := d.Init(ctx); err != nil {
		t.Fatal(err)
	}
	first, err := d.PlayerFolder(ctx, "/剧集", "a")
	if err != nil {
		t.Fatal(err)
	}
	rows, next, _, err := d.PlayerPageSized(ctx, first, "", "source", 1)
	if err != nil || len(rows) != 1 || rows[0].GetID() != "t" || next == "" {
		t.Fatal("missing trailer or continuation", err)
	}
	rows, next, _, err = d.PlayerPageSized(ctx, first, next, "source", 1)
	if err != nil || len(rows) != 1 || !rows[0].IsDir() || rows[0].GetID() != "b" || next != "" {
		t.Fatal("missing second-level folder", err)
	}
	for _, hint := range []string{rows[0].GetID(), ""} {
		second, err := d.PlayerFolder(ctx, "/剧集/第一季", hint)
		if err != nil || second.GetID() != "b" {
			t.Fatal("open or restore nested directory", err)
		}
		files, err := d.List(ctx, second, model.ListArgs{})
		if err != nil || len(files) != 1 || files[0].IsDir() || files[0].GetID() != "v" {
			t.Fatal("missing episode", err)
		}
	}
	if file, _, err := d.PlayerArchiveTarget(ctx, "/剧集/第一季/01.mp4", "v"); err != nil || file.GetSize() != 1234 {
		t.Fatal("nested playback lookup", err)
	}
}

func TestPlayerThunderRootLinkDoesNotRelaxIdentityOrPageLimits(t *testing.T) {
	var batch string
	playerFixture(t, func(r *http.Request) (string, error) {
		if r.URL.Path == "/v1/auth/token" {
			return `{"access_token":"a","refresh_token":"r","token_type":"Bearer"}`, nil
		}
		if r.URL.Query().Get("page_token") == "next" {
			return `{"files":[{"kind":"drive#folder","id":"last","name":"Last"}]}`, nil
		}
		return `{"files":[` + batch + `],"next_page_token":"next"}`, nil
	})
	ctx := context.Background()
	d := &PlayerThunder{PlayerCredential: PlayerCredential{RefreshToken: "r", DeviceID: strings.Repeat("a", 32)}}
	if err := d.Init(ctx); err != nil {
		t.Fatal(err)
	}
	dir := &model.Object{ID: "outer", IsFolder: true}
	objects := make([]string, 101)
	for i := range objects {
		objects[i] = fmt.Sprintf(`{"kind":"drive#folder","id":"id%d","name":"Folder%d"}`, i, i)
	}
	batch = rootLink + "," + strings.Join(objects[:100], ",")
	rows, next, _, err := d.PlayerPageSized(ctx, dir, "", "source", 100)
	if err != nil || len(rows) != 100 || rows[99].GetID() != "id99" || next == "" {
		t.Fatal("lost a real child or server cursor on a full page", err)
	}
	rows, next, _, err = d.PlayerPageSized(ctx, dir, next, "source", 100)
	if err != nil || len(rows) != 1 || rows[0].GetID() != "last" || next != "" {
		t.Fatal("next provider page", err)
	}
	for _, invalid := range []string{
		`{"kind":"drive#folder","name":"迅雷云盘","id":""}`,
		`{"kind":"drive#folder","folder_type":"DEFAULT_ROOT","space":"SPACE_BROWSER","id":""}`,
		`{"kind":"drive#file","folder_type":"DEFAULT_ROOT","id":""}`,
		objects[0] + "," + objects[0],
		strings.Join(objects, ","),
	} {
		batch = invalid
		if _, _, _, err := d.PlayerPageSized(ctx, dir, "", "source", 100); err == nil {
			t.Fatal("invalid directory page accepted")
		}
	}
}
