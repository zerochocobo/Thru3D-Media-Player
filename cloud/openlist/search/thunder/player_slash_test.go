package thunder

import (
	"context"
	"net/http"
	"strings"
	"testing"
)

func TestPlayerThunderNamesWithSlashes(t *testing.T) {
	const film = `{"id":"v","parent_id":"f","name":"港/台\\版.mkv","kind":"drive#file","size":"100"}`
	const folder = `{"id":"f","parent_id":"","name":"合/集","kind":"drive#folder"}`
	playerFixture(t, func(r *http.Request) (string, error) {
		switch r.URL.Path {
		case "/v1/auth/token":
			return `{"access_token":"a","refresh_token":"r","token_type":"Bearer"}`, nil
		case "/drive/v1/files/v":
			return film, nil
		case "/drive/v1/files/f":
			return folder, nil
		case "/drive/v1/files":
			if r.URL.Query().Get("parent_id") == "f" {
				return `{"files":[` + film + `]}`, nil
			}
			return `{"files":[` + folder + `]}`, nil
		}
		t.Fatal("unexpected request", r.URL.Path)
		return "", nil
	})
	d := &PlayerThunder{PlayerCredential: PlayerCredential{RefreshToken: "r", DeviceID: strings.Repeat("a", 32)}}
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
	if _, _, err := d.PlayerArchiveTarget(ctx, "/别／处/港／台＼版.mkv", "v"); err == nil {
		t.Fatal("moved file accepted")
	}
}
