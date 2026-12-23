package _115

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

func TestClient115NamesWithSlashes(t *testing.T) {
	ctx := context.Background()
	const real, shown = `港/台\版 Demo.iso`, `港／台＼版 Demo.iso`
	film := map[string]any{"fid": "8", "cid": "7", "n": real, "s": "100", "te": 1700000000, "pc": "pick"}
	folder := map[string]any{"cid": "7", "pid": "5", "n": "合/集"}
	path := []any{map[string]any{"cid": 0, "name": "root"}, map[string]any{"cid": 5, "pid": 0, "name": "盘"}, map[string]any{"cid": 7, "pid": 5, "name": "合/集"}}
	var asked []string
	d := mock115(t, func(r *http.Request) string {
		q := r.URL.Query()
		reply := func(v map[string]any) string {
			v["state"] = true
			body, _ := json.Marshal(v)
			return string(body)
		}
		page := func(cid string, rows ...any) string {
			at := path[:2]
			if cid == "7" {
				at = path
			}
			return reply(map[string]any{"count": len(rows), "offset": 0, "data": rows, "path": at})
		}
		switch r.URL.Path {
		case "/files/getid":
			asked = append(asked, q.Get("path"))
			if q.Get("path") == "/盘" {
				return reply(map[string]any{"id": "5"})
			}
			return reply(map[string]any{"id": 0})
		case "/files/search":
			if strings.ContainsAny(q.Get("search_value"), "/\\／＼") {
				t.Error("searched for a stand-in", q)
			}
			if q.Get("cid") == "5" {
				return page("5", folder)
			}
			return page("7", film)
		case "/files":
			if q.Get("cid") == "5" {
				return page("5", folder)
			}
			return page("7", film)
		case "/files/get_info":
			return reply(map[string]any{"data": []any{film}})
		}
		t.Error("unexpected request", r.URL)
		return ""
	})
	dir, err := d.PlayerFolder(ctx, "/盘/合／集", "")
	if err != nil || dir.GetID() != "7" || strings.Join(asked, "|") != "/盘/合／集|/盘" {
		t.Fatal(dir, err, asked)
	}
	rows, total, err := d.PlayerListPage(ctx, dir, 0, "source")
	if err != nil || total != 1 || rows[0].GetName() != shown {
		t.Fatal(rows, err)
	}
	remote := "/盘/合／集/" + shown
	for _, id := range []string{"8", ""} {
		obj, err := d.PlayerPlaybackTarget(ctx, remote, id)
		if err != nil || obj.GetID() != "8" || obj.GetName() != shown {
			t.Fatal(id, obj, err)
		}
	}
	if obj, err := d.PlayerVerifyTarget(ctx, remote, "8"); err != nil || obj.GetName() != shown {
		t.Fatal(obj, err)
	}
	if found, _, err := d.PlayerSearchCurrent(ctx, dir, "港／台"); err != nil || len(found) != 1 {
		t.Fatal(found, err)
	}
	if _, err := d.PlayerFolder(ctx, "/盘/别／的", ""); err == nil {
		t.Fatal("found a folder that is not there")
	}
	if _, err := d.PlayerFolder(ctx, "/没有", ""); err == nil {
		t.Fatal("found a plain folder that is not there")
	}
	owner := strings.Repeat("a", 36)
	if _, _, _, _, _, err := d.PlayerHidden(ctx, owner, "resume", "", ""); err == nil {
		t.Fatal("opened a locked session")
	}
	_ = model.Obj(dir)
}
