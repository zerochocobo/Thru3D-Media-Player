package _115_open

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

const slashReal = "001.契约/圣约(港/台) [DIY] Alien Covenant 2017.iso"
const slashShown = "001.契约／圣约(港／台) [DIY] Alien Covenant 2017.iso"

// A folder /盘/合/集 (ID 7, shown as 合／集) holding one film with slashes in its name.
func slashDrive(t *testing.T, indexed bool, log *[]string) *Open115 {
	folders := []map[string]any{{"file_id": "0", "file_name": ""}, {"file_id": "5", "file_name": "盘"}, {"file_id": "7", "file_name": "合/集"}}
	film := map[string]any{"file_id": "9", "file_name": slashReal, "file_category": "1", "size_byte": 100, "pick_code": "pick", "utime": "42", "paths": folders}
	reply := func(r *http.Request, v map[string]any) (*http.Response, error) {
		v["state"] = true
		body, _ := json.Marshal(v)
		return listingResponse(r, string(body)), nil
	}
	return listingDriver(func(r *http.Request) (*http.Response, error) {
		q := r.URL.Query()
		switch r.URL.Path {
		case "/open/folder/get_info":
			if r.Method == http.MethodPost {
				r.ParseForm()
				*log = append(*log, "path "+r.Form.Get("path"))
				if r.Form.Get("path") == "/盘" {
					return reply(r, map[string]any{"data": map[string]any{"file_id": "5", "file_name": "盘", "file_category": "0", "paths": folders[:1]}})
				}
				return listingResponse(r, `{"state":false,"code":430004,"message":"missing"}`), nil
			}
			*log = append(*log, "id "+q.Get("file_id"))
			if q.Get("file_id") == "7" {
				return reply(r, map[string]any{"data": map[string]any{"file_id": "7", "file_name": "合/集", "file_category": "0", "paths": folders[:2]}})
			}
			return reply(r, map[string]any{"data": film})
		case "/open/ufile/search":
			*log = append(*log, "search "+q.Get("search_value"))
			if strings.ContainsAny(q.Get("search_value"), "/／") {
				t.Error("searched for a stand-in", q)
			}
			rows := []map[string]any{}
			if indexed && q.Get("cid") == "5" {
				rows = append(rows, map[string]any{"file_id": "7", "file_name": "合/集", "file_size": "0", "file_category": "0", "parent_id": "5"})
			} else if indexed {
				rows = append(rows, map[string]any{"file_id": "9", "file_name": slashReal, "file_size": "100", "file_category": "1", "parent_id": "7", "pick_code": "pick"})
			}
			return reply(r, map[string]any{"count": len(rows), "offset": 0, "data": rows})
		case "/open/ufile/files":
			*log = append(*log, "list "+q.Get("cid"))
			row := map[string]any{"fid": "9", "fn": slashReal, "fc": "1", "fs": 100, "pc": "pick"}
			if q.Get("cid") == "5" {
				row = map[string]any{"fid": "7", "fn": "合/集", "fc": "0"}
			}
			return reply(r, map[string]any{"count": 1, "offset": 0, "data": []any{row}})
		}
		t.Error("unexpected request", r.URL)
		return listingResponse(r, `{}`), nil
	})
}

func TestNamesWithSlashesAreListedAndOpenedUnderTheirStandIn(t *testing.T) {
	ctx := context.Background()
	remote := "/盘/合／集/" + slashShown
	for _, indexed := range []bool{true, false} {
		var log []string
		d := slashDrive(t, indexed, &log)
		rows, total, err := d.PlayerListPage(ctx, &Obj{Fid: "7", Fc: "0"}, 0, "source")
		if err != nil || total != 1 || rows[0].GetName() != slashShown || rows[0].GetID() != "9" {
			t.Fatal(rows, err)
		}
		// From the page: by ID, one request.
		log = nil
		obj, err := d.PlayerPlaybackTarget(ctx, remote, "9")
		if err != nil || obj.GetName() != slashShown || obj.(*Obj).Pc != "pick" || len(log) != 1 {
			t.Fatal(obj, err, log)
		}
		// From history: no ID, and 115 does not know the path as the player spells it.
		log = nil
		obj, err = d.PlayerPlaybackTarget(ctx, remote, "")
		want := "path " + remote + "|path /盘|search 合|search " + strings.TrimSpace(strings.SplitN(slashReal, "/", 3)[2]) + "|id 9"
		if !indexed {
			want = "path " + remote + "|path /盘|search 合|list 5|search " + strings.TrimSpace(strings.SplitN(slashReal, "/", 3)[2]) + "|list 7|id 9"
		}
		if err != nil || obj.GetID() != "9" || strings.Join(log, "|") != want {
			t.Fatal(obj, err, strings.Join(log, "|"))
		}
		// Deleting and renaming check the same name against the authoritative path.
		obj, err = d.PlayerVerifyTarget(ctx, remote, "9")
		if err != nil || obj.GetName() != slashShown || obj.(*Obj).Pid != "7" {
			t.Fatal(obj, err)
		}
		if parent, e := d.PlayerSearchParent(ctx, "7"); e != nil || parent != "/盘/合／集" {
			t.Fatal(parent, e)
		}
		if folder, e := d.PlayerLookup(ctx, "/合／集"); indexed && (e == nil) {
			t.Fatal("found a folder outside its parent", folder)
		}
	}
}

func TestSearchShowsNamesWithSlashes(t *testing.T) {
	var log []string
	d := slashDrive(t, true, &log)
	dir := model.Obj(&Obj{Fid: "7", Fc: "0"})
	rows, _, _, _, err := d.PlayerSearch(context.Background(), dir, "契约／圣约", "video", "")
	if err != nil || len(rows) != 1 || rows[0].GetName() != slashShown {
		t.Fatal(rows, err)
	}
	found, _, err := d.PlayerSearchCurrent(context.Background(), dir, "契约／圣约")
	if err != nil || len(found) != 1 || found[0].GetName() != slashShown {
		t.Fatal(found, err)
	}
	if found, _, err = d.PlayerSearchCurrent(context.Background(), dir, "契约／别的"); err != nil || len(found) != 0 {
		t.Fatal("matched part of the query", found, err)
	}
}

func TestPathLookupFailuresOtherThanMissingAreNotSearchedAgain(t *testing.T) {
	calls := 0
	d := listingDriver(func(r *http.Request) (*http.Response, error) {
		calls++
		return listingResponse(r, `{"state":false,"code":406,"message":"limited"}`), nil
	})
	if _, err := d.PlayerPlaybackTarget(context.Background(), "/a／b.iso", ""); err == nil || calls != 1 {
		t.Fatal(err, calls)
	}
}
