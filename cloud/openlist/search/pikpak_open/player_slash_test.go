package pikpak_open

import (
	"context"
	"net/http"
	"testing"
)

func TestPlayerPikPakNamesWithSlashes(t *testing.T) {
	const film = `{"id":"v","parent_id":"f","name":"港/台\\版.mkv","kind":"drive#file","size":"100"}`
	const folder = `{"id":"f","parent_id":"","name":"合/集","kind":"drive#folder"}`
	serve(t, func(w http.ResponseWriter, r *http.Request) {
		reply := ""
		switch r.URL.Path {
		case "/v1/auth/token":
			reply = `{"access_token":"a","refresh_token":"r2","expires_in":7200}`
		case "/drive/v1/files/v":
			reply = film
		case "/drive/v1/files/f":
			reply = folder
		case "/drive/v1/files":
			reply = `{"files":[` + folder + `]}`
			if r.URL.Query().Get("parent_id") == "f" {
				reply = `{"files":[` + film + `]}`
			}
		default:
			t.Error("unexpected request", r.URL.Path)
		}
		w.Write([]byte(reply))
	})
	d := &PlayerPikPak{PlayerCredential: PlayerCredential{RefreshToken: "r1"}}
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
