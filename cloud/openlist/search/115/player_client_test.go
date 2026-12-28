package _115

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
	sdk "github.com/SheltonZhu/115driver/pkg/driver"
)

type round115 func(*http.Request) string

func (f round115) RoundTrip(r *http.Request) (*http.Response, error) {
	return &http.Response{StatusCode: 200, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(f(r)))}, nil
}
func mock115(t *testing.T, serve round115) *Player115 {
	d := new(Player115)
	d.RootFolderID = "0"
	d.Cookie = "UID=a; CID=b; SEID=c"
	if err := d.Init(context.Background()); err != nil {
		t.Fatal(err)
	}
	d.limiter = nil
	d.web.Transport = serve
	if d.Config().Name != "115 Client" {
		t.Fatal("unexpected driver")
	}
	return d
}

const row115 = `{"fid":"90071992547409931","cid":"9","n":"Demo.iso","s":"99999999999","te":1700000000,"pc":"test"}`
const page115 = `{"state":true,"cid":9,"offset":0,"count":1,"path":[{"cid":"0","name":"root"},{"cid":9,"pid":0,"name":"ISO"}],"data":[` + row115 + `]}`

func TestClient115SourceAndCreationOrder(t *testing.T) {
	for _, order := range []string{"source", "mixed_source", "created_desc", "mixed_created_asc", "modified_desc"} {
		d := mock115(t, func(r *http.Request) string {
			q := r.URL.Query()
			if strings.HasSuffix(order, "source") {
				if q.Has("o") || q.Has("asc") || q.Has("custom_order") || q.Has("fc_mix") {
					t.Fatal("source overrode 115 defaults", q)
				}
			} else {
				field, asc, mode := "user_ptime", "0", "1"
				if order == "modified_desc" {
					field = "user_utime"
				}
				if order == "mixed_created_asc" {
					asc, mode = "1", "2"
				}
				if q.Get("o") != field || q.Get("asc") != asc || q.Get("custom_order") != mode {
					t.Fatal(order, q)
				}
			}
			return strings.Replace(page115, `"te":`, `"tp":1600000000,"te":`, 1)
		})
		rows, _, err := d.PlayerListPage(context.Background(), &model.Object{ID: "9", IsFolder: true}, 0, order)
		if err != nil || len(rows) != 1 || rows[0].CreateTime().Unix() != 1600000000 || rows[0].ModTime().Unix() != 1700000000 {
			t.Fatal(order, err)
		}
	}
}

func TestClient115FolderPlaybackAndWriteIdentity(t *testing.T) {
	ctx := context.Background()
	d := mock115(t, func(r *http.Request) string {
		if r.Header.Get("Cookie") == "" || r.URL.Scheme != "https" {
			t.Fatal("session missing")
		}
		q := r.URL.Query()
		switch r.URL.Path {
		case "/files/getid":
			if q.Get("path") != "/ISO" {
				t.Fatal(q)
			}
			return `{"state":true,"id":"9"}`
		case "/files":
			if q.Get("cid") != "9" {
				t.Fatal(q)
			}
			if q.Get("limit") == "200" && q.Get("offset") == "0" && (q.Get("o") != "file_size" || q.Get("asc") != "0" || q.Get("fc_mix") != "1" || q.Get("custom_order") != "2") {
				t.Fatal(q)
			}
			return page115
		case "/files/get_info":
			return `{"state":true,"data":[` + row115 + `]}`
		case "/files/search":
			return page115
		}
		t.Fatal("unexpected request")
		return ""
	})
	dir, e := d.PlayerFolder(ctx, "/ISO", "")
	if e != nil || dir.GetID() != "9" {
		t.Fatal(e)
	}
	files, count, e := d.PlayerListPageSized(ctx, dir, 0, "mixed_size_desc", 200)
	if e != nil || count != 1 || len(files) != 1 || files[0].GetID() != "90071992547409931" {
		t.Fatal(e)
	}
	obj, e := d.PlayerPlaybackTarget(ctx, "/ISO/Demo.iso", "")
	if e != nil || obj.GetSize() != 99999999999 || obj.GetID() != files[0].GetID() {
		t.Fatal(e)
	}
	if _, e = d.PlayerVerifyTarget(ctx, "/Other/Demo.iso", obj.GetID()); e == nil {
		t.Fatal("moved parent")
	}
	if _, e = d.PlayerVerifyTarget(ctx, "/ISO/Demo.iso", "7"); e == nil {
		t.Fatal("replaced file")
	}
	if _, _, e = d.PlayerListPageSized(ctx, dir, 10, "source", 200); e == nil {
		t.Fatal("offset ignored")
	}
}
func TestClient115HiddenSession(t *testing.T) {
	ctx := context.Background()
	owner := "12345678-1234-1234-1234-123456789abc"
	switches := 0
	d := mock115(t, func(r *http.Request) string {
		if r.URL.Path == "/files" {
			if r.URL.Query().Get("cid") == "0" {
				return `{"state":true,"count":1,"offset":0,"data":[{"cid":"9","pid":"0","n":"ISO","hdf":1}]}`
			}
			return page115
		}
		if r.URL.String() != switchURL || r.Method != "POST" || r.ParseForm() != nil {
			t.Fatal("invalid switch")
		}
		switches++
		if r.PostForm.Get("show") == "1" {
			if r.PostForm.Get("safe_pwd") != "016372" {
				return `{"state":false,"error":"private error"}`
			}
		} else if r.PostForm.Has("safe_pwd") {
			t.Fatal("key retained")
		}
		return `{"state":true,"token":"not returned"}`
	})
	call := func(op, key, id string) error {
		_, _, _, _, _, err := d.PlayerHidden(ctx, owner, op, key, id)
		return err
	}
	if call("unlock", "", "") == nil || switches != 0 {
		t.Fatal("empty key")
	}
	if call("pick", "", "9") == nil {
		t.Fatal("access without key")
	}
	if call("unlock", "999999", "") == nil || d.privateDirty {
		t.Fatal("wrong key")
	}
	rows, _, _, _, folder, err := d.PlayerHidden(ctx, owner, "unlock", "016372", "/")
	if err != nil || len(rows) != 1 || !rows[0].(*hiddenItem).PlayerHiddenFlag() || folder.GetID() != "0" {
		t.Fatal("hidden flag or root", err)
	}
	if _, _, e := d.PlayerListPage(ctx, &model.Object{ID: "0", IsFolder: true}, 0, "source"); !errors.Is(e, privateBusy) {
		t.Fatal("normal browse leaked hidden content")
	}
	if _, _, _, _, _, e := d.PlayerHidden(ctx, strings.Repeat("b", 36), "pick", "", "9"); e == nil {
		t.Fatal("wrong session")
	}
	if call("pick", "", "8") == nil || call("pick", "", "9") != nil {
		t.Fatal("row selection")
	}
	_, _, _, _, obj, e := d.PlayerHidden(ctx, owner, "pick", "", "90071992547409931")
	if e != nil || obj.GetName() != "Private.iso" || !d.privateDirty || d.privateView.owner != owner {
		t.Fatal("playback must not close the session", e)
	}
	before := switches
	if _, _, _, _, _, e = d.PlayerHidden(ctx, strings.Repeat("b", 36), "resume", "", ""); e == nil {
		t.Fatal("another app session resumed private browsing")
	}
	rows, _, _, parent, folder, e := d.PlayerHidden(ctx, owner, "resume", "", "0")
	if e != nil || !parent || folder.GetID() != "9" || rows[0].GetName() != "Demo.iso" || call("pick", "", rows[0].GetID()) != nil || switches != before {
		t.Fatal("return to the same folder and play again without sending the key", e)
	}
	if call("close", "", "") != nil || d.privateDirty || call("resume", "", "") == nil {
		t.Fatal("manual lock must invalidate the session")
	}
	if _, _, e = d.PlayerListPage(ctx, &model.Object{ID: "0", IsFolder: true}, 0, "source"); e == nil {
		t.Fatal("hidden row visible while locked")
	}
	if call("unlock", "016372", "") != nil || d.Drop(ctx) != nil || d.privateDirty || call("resume", "", "") == nil {
		t.Fatal("driver shutdown must invalidate the session")
	}
}
func TestClient115VisibleAndPrivatePlayback(t *testing.T) {
	ctx := context.Background()
	owner := strings.Repeat("a", 36)
	hidden := "0"
	d := mock115(t, func(r *http.Request) string {
		switch r.URL.Path {
		case "/files/getid":
			return `{"state":true,"id":3}`
		case "/files":
			switch r.URL.Query().Get("cid") {
			case "0":
				return `{"state":true,"offset":0,"count":4,"data":[{"cid":2,"pid":0,"n":"Movies","hdf":` + hidden + `},{"cid":4,"pid":0,"n":"Vault","hdf":1},{"fid":8,"cid":0,"n":"Private.mp4","s":88,"pc":"p"},{"fid":9,"cid":0,"n":"Secret.mp4","s":89,"pc":"q","hdf":"1"}]}`
			case "2":
				return `{"state":true,"offset":0,"count":2,"path":[{"cid":2,"pid":0,"name":"Movies"}],"data":[{"cid":3,"pid":2,"n":"A"},{"fid":21,"cid":2,"n":"Special.iso","s":98,"pc":"s","hdf":true}]}`
			case "3":
				return `{"state":true,"offset":0,"count":1,"path":[{"cid":2,"pid":0,"name":"Movies"},{"cid":3,"pid":2,"name":"A"}],"data":[{"fid":31,"cid":3,"n":"Demo.ISO","s":99,"pc":"t"}]}`
			case "4":
				return `{"state":true,"offset":0,"count":1,"path":[{"cid":4,"pid":0,"name":"Vault"}],"data":[{"cid":5,"pid":4,"n":"B"}]}`
			case "5":
				return `{"state":true,"offset":0,"count":1,"path":[{"cid":4,"pid":0,"name":"Vault"},{"cid":5,"pid":4,"name":"B"}],"data":[{"fid":51,"cid":5,"n":"Demo.ISO","s":100,"pc":"u"}]}`
			}
		}
		return `{"state":true}`
	})
	defer d.Drop(ctx)
	call := func(action, id string) model.Obj {
		t.Helper()
		_, _, _, _, item, err := d.PlayerHidden(ctx, owner, action, "016372", id)
		if err != nil {
			t.Fatalf("%s %s: %v", action, id, err)
		}
		return item
	}
	video := func(action, id, name, remote string) {
		t.Helper()
		file, actual := call(action, id).(*unlockedVideo).PlayerVideo()
		if _, ok := file.(*FileObj); !ok || file.GetName() != name || actual != remote {
			t.Fatalf("expected %q %q, got %q %q", name, remote, file.GetName(), actual)
		}
	}
	call("unlock", "/")
	video("pick", "8", "Private.mp4", "/Private.mp4")
	video("pick", "9", "Private.mp4", "")
	call("pick", "4")
	call("pick", "5")
	video("pick", "51", "Private.iso", "")
	call("resume", "")
	video("pick", "51", "Private.iso", "")
	video("replay", "/Movies/A/Demo.ISO", "Demo.ISO", "/Movies/A/Demo.ISO")
	for _, remote := range []string{"/Vault/B/Demo.ISO", "/Secret.mp4", "/Movies/Special.iso", "/../Private.mp4"} {
		if _, _, _, _, _, err := d.PlayerHidden(ctx, owner, "replay", "", remote); err == nil {
			t.Fatal("history bypassed privacy")
		}
	}
	if d.privateView.folder != "5" {
		t.Fatal("history moved the browser")
	}
	call("parent", "")
	call("parent", "")
	call("pick", "2")
	video("pick", "21", "Private.iso", "")
	call("pick", "3")
	video("pick", "31", "Demo.ISO", "/Movies/A/Demo.ISO")
	call("close", "")
	call("unlock", "/Movies/A")
	video("pick", "31", "Demo.ISO", "/Movies/A/Demo.ISO")
	hidden = "1"
	call("resume", "")
	video("pick", "31", "Private.iso", "")
	if _, _, _, _, _, err := d.PlayerHidden(ctx, owner, "replay", "", "/Movies/A/Demo.ISO"); err == nil {
		t.Fatal("newly hidden ancestor")
	}
	call("close", "")
	call("unlock", "/Movies/A")
	video("pick", "31", "Private.iso", "")
}

func TestClient115CopyWhileUnlocked(t *testing.T) {
	ctx := context.Background()
	owner, other := strings.Repeat("a", 36), strings.Repeat("b", 36)
	var switches int
	d := mock115(t, func(r *http.Request) string {
		if r.URL.String() == switchURL {
			switches++
			return `{"state":true}`
		}
		if r.URL.Path != "/files" {
			t.Fatal("unexpected index lookup")
		}
		switch r.URL.Query().Get("cid") {
		case "0":
			return `{"state":true,"count":2,"offset":0,"data":[{"cid":"8","pid":"0","n":"public"},{"cid":"9","pid":"0","n":"ISO","hdf":1}]}`
		case "8":
			return `{"state":true,"count":0,"offset":0,"path":[{"cid":8,"pid":0,"name":"public"}],"data":[]}`
		default:
			return page115
		}
	})
	if _, _, _, _, _, e := d.PlayerHidden(ctx, owner, "unlock", "123456", "/"); e != nil {
		t.Fatal(e)
	}
	if _, _, e := d.PlayerCopyContext(ctx, other); e == nil {
		t.Fatal("foreign owner")
	}
	work, cancel, err := d.PlayerCopyContext(ctx, owner)
	if err != nil {
		t.Fatal(err)
	}
	defer cancel()
	for _, attempt := range [][3]string{{owner, "/moved", "9"}, {owner, "/ISO", "8"}, {other, "/ISO", "9"}, {owner, "/", "9"}, {owner, "/ISO", ""}} {
		if _, _, e := d.PlayerCopyPage(work, attempt[0], attempt[1], attempt[2], 0); e == nil {
			t.Fatal("unverified location")
		}
	}
	rows, _, err := d.PlayerCopyPage(work, owner, "/", "", 0)
	if err != nil || len(rows) != 2 || rows[0].(*hiddenItem).marked || !rows[1].(*hiddenItem).marked {
		t.Fatal("root flags", err)
	}
	if _, _, err = d.PlayerCopyPage(work, owner, "/public", "8", 0); err != nil {
		t.Fatal(err)
	}
	if _, _, err = d.PlayerCopyPage(work, owner, "/ISO", "9", 0); err != nil {
		t.Fatal(err)
	}
	if switches != 1 || d.privateView.folder != "0" || len(d.privateView.rows) != 2 {
		t.Fatal("picker disturbed browser")
	}
	if _, _, e := d.PlayerListPage(ctx, &model.Object{ID: "0", IsFolder: true}, 0, "source"); !errors.Is(e, privateBusy) {
		t.Fatal("ordinary list escaped guard")
	}
	if _, _, _, _, _, e := d.PlayerHidden(ctx, owner, "close", "", ""); e != nil {
		t.Fatal(e)
	}
	select {
	case <-work.Done():
	case <-time.After(time.Second):
		t.Fatal("lock did not cancel the copy")
	}
	if _, _, err = d.PlayerCopyPage(ctx, owner, "/", "", 0); err == nil {
		t.Fatal("stale picker")
	}
	if _, _, _, _, _, e := d.PlayerHidden(ctx, other, "unlock", "123456", "/"); e != nil {
		t.Fatal(e)
	}
	if _, _, err = d.PlayerCopyContext(ctx, owner); err == nil {
		t.Fatal("old session reused after re-unlock")
	}
	d.Drop(ctx)
}

func TestClient115ColdStartAfterInterruptedUnlock(t *testing.T) {
	resets := 0
	d := mock115(t, func(r *http.Request) string {
		if r.URL.String() == switchURL {
			if r.ParseForm() != nil || r.PostForm.Get("show") != "0" || r.PostForm.Has("safe_pwd") {
				t.Fatal("unexpected reset")
			}
			resets++
			return `{"state":true}`
		}
		if resets == 0 {
			return `{"state":true,"count":1,"offset":0,"data":[{"cid":9,"pid":0,"n":"Private","hdf":1}]}`
		}
		return `{"state":true,"count":0,"offset":0,"data":[]}`
	})
	rows, total, err := d.PlayerListPage(context.Background(), &model.Object{ID: "0", IsFolder: true}, 0, "source")
	if err != nil || resets != 1 || total != 0 || len(rows) != 0 || d.privateView.owner != "" {
		t.Fatal("cold start must only return a new, locked page", err)
	}
}

func TestClient115AmbiguityAndScope(t *testing.T) {
	ctx := context.Background()
	root := &model.Object{ID: "9", IsFolder: true}
	d := mock115(t, func(*http.Request) string {
		return `{"state":true,"count":3,"offset":0,"data":[` + row115 + `,{"fid":2,"cid":9,"n":"Demo.iso","s":9},{"fid":3,"cid":10,"n":"Demo.iso","s":9}]}`
	})
	direct, cap, e := d.PlayerSearchCurrent(ctx, root, "Demo")
	if e != nil || cap || len(direct) != 2 {
		t.Fatal("descendant leaked", e)
	}
	if _, e = d.PlayerLookupChild(ctx, root, "Demo.iso"); e == nil {
		t.Fatal("duplicate")
	}
	all, _, _, _, e := d.PlayerSearch(ctx, root, "Demo", "video", "")
	if e != nil || len(all) != 3 {
		t.Fatal("search all", e)
	}
	d.web.Transport = round115(func(r *http.Request) string { return `{"state":false,"errno":99,"message":"not returned"}` })
	if _, _, e = d.PlayerListPage(ctx, root, 0, "source"); e == nil || e.Error() != "115 sign in required" {
		t.Fatal("sign in", e)
	}
	for _, host := range []string{"https://115.com.example.org/", "https://example.org@115cdn.com/", "https://115cdn.com:8080/"} {
		u, _ := url.Parse(host)
		if mediaHost(u) {
			t.Fatal("unsafe host")
		}
	}
}

// 2FUXQT54, 9NDR2QD3: a film found by its path was refused by what 115 said about the file, four times.
func TestClient115PlaysWithTheFoldersOwnRow(t *testing.T) {
	ctx := context.Background()
	const where = `"path":[{"cid":"0","name":"root"},{"cid":9,"pid":0,"name":"ISO"}]`
	const nested = `{"cid":"44","pid":"9","n":"Demo.iso"}` // A folder called like the film beside it.
	good := `{"state":true,"data":[` + row115 + `]}`
	info, search, parent := good, `{"state":true,"count":2,"offset":0,`+where+`,"data":[`+nested+`,`+row115+`]}`, page115
	list := search
	var asked []string
	d := mock115(t, func(r *http.Request) string {
		asked = append(asked, r.URL.Path)
		switch r.URL.Path {
		case "/files/getid":
			return `{"state":true,"id":"9"}`
		case "/files/search":
			return search
		case "/files/get_info":
			return info
		}
		if r.URL.Query().Get("limit") == "1" {
			return parent
		}
		return list
	})
	play := func(id string) (string, error) {
		asked = nil
		obj, err := d.PlayerPlaybackTarget(ctx, "/ISO/Demo.iso", id)
		if err != nil {
			return "", err
		}
		return obj.GetID() + obj.(*FileObj).PickCode, nil
	}
	const id, film = "90071992547409931", "90071992547409931test"
	for _, given := range []string{id, ""} {
		if got, err := play(given); got != film || err != nil || given != "" && len(asked) != 2 {
			t.Fatal("beside a folder of its name", given, got, err, asked)
		}
	}
	for name, answer := range map[string]string{
		"info_pick": `{"state":true,"data":[{"fid":"90071992547409931","cid":"9","n":"Demo.iso","s":"99999999999"}]}`,
		"info_area": `{"state":true,"data":[{"fid":"90071992547409931","cid":"9","aid":"7","n":"Demo.iso","s":"9","pc":"test"}]}`,
		"info_rows": `{"state":true,"data":[` + row115 + `,` + row115 + `]}`,
		"info_data": `{"state":true,"data":{"n":"Demo.iso"}}`,
	} {
		info = answer
		for _, given := range []string{id, ""} {
			if got, err := play(given); got != film || err != nil {
				t.Fatal(name, given, got, err, asked)
			}
		}
		if _, err := d.PlayerVerifyTarget(ctx, "/ISO/Demo.iso", id); err == nil && name != "info_pick" { // Only playing takes a pick code.
			t.Fatal("relaxed write identity", name)
		}
		// Without the film in its folder the check that failed is what the log needs.
		row, page := search, list
		search = `{"state":true,"count":0,"offset":0,"data":[]}`
		list = `{"state":true,"count":1,"offset":0,"data":[` + nested + `]}`
		if _, err := play(id); err == nil || !errors.Is(err, invalidRow) || !strings.HasSuffix(err.Error(), "check "+name) {
			t.Fatal("unnamed check", name, err)
		}
		search, list = row, page
	}
	info = strings.Replace(good, `"pc"`, `"hdf":1,"pc"`, 1)
	if _, err := play(id); err == nil || !strings.HasSuffix(err.Error(), "check info_hidden") {
		t.Fatal("a hidden file was played", err)
	}
	info = good
	parent = strings.Replace(page115, `"pid":0`, `"pid":6`, 1) // Where the film lies, spelled in a way not known here.
	if got, err := play(id); got != film || err != nil {
		t.Fatal("folder path", got, err)
	}
	parent = strings.Replace(page115, `"name":"ISO"`, `"name":"Other"`, 1)
	if _, err := play(id); err == nil || !strings.Contains(err.Error(), "cloud file changed") {
		t.Fatal("a moved film was played", err)
	}
	parent = page115
	search = strings.Replace(search, `"pid":"9"`, `"pid":""`, 1) // One entry no use to anyone among the matches.
	if got, err := play(""); got != film || err != nil {
		t.Fatal("search with an unusable entry", got, err, asked)
	}
}

func TestClient115LookupIndexLag(t *testing.T) {
	ctx := context.Background()
	folder := &model.Object{ID: "9", IsFolder: true}
	d := mock115(t, func(r *http.Request) string {
		switch r.URL.Path {
		case "/files/search":
			return `{"state":true,"count":1,"data":[{"fid":3,"cid":10,"n":"Demo.iso","s":9}]}`
		case "/files/get_info":
			return `{"state":true,"data":[` + strings.Replace(row115, "Demo", "A &amp; B", 1) + `]}`
		}
		return page115
	})
	obj, err := d.PlayerLookupChild(ctx, folder, "Demo.iso")
	if err != nil || obj.GetID() != "90071992547409931" {
		t.Fatal("missed direct child", err)
	}
	p := "/ISO/A & B.iso"
	f, err := d.PlayerPlaybackTarget(ctx, p, obj.GetID())
	if err != nil || f.GetName() != "A & B.iso" {
		t.Fatal("playback spelling", err)
	}
	if _, err := d.PlayerVerifyTarget(ctx, p, obj.GetID()); err == nil {
		t.Fatal("relaxed write identity")
	}
	d.web.Transport = round115(func(r *http.Request) string {
		if r.URL.Path == "/files/search" {
			return `{"state":true,"count":0,"data":[]}`
		}
		return `{"state":true,"count":2,"offset":0,"data":[` + row115 + `,{"fid":2,"cid":9,"n":"Demo.iso","s":9}]}`
	})
	if _, err := d.PlayerLookupChild(ctx, folder, "Demo.iso"); err == nil || err.Error() != "ambiguous cloud file" {
		t.Fatal("duplicate sibling after index miss")
	}
}

func TestClient115HiddenSubfolder(t *testing.T) {
	ctx := context.Background()
	owner := strings.Repeat("a", 36)
	d := mock115(t, func(r *http.Request) string {
		switch r.URL.Path {
		case "/files/getid":
			return `{"state":true,"id":"9"}`
		case "/files":
			if r.URL.Query().Get("cid") == "0" {
				return `{"state":true,"offset":0,"count":2,"data":[{"cid":2,"pid":0,"n":"ordinary","hdf":"0"},{"cid":9,"pid":0,"n":"ISO","hdf":"1"}]}`
			}
			return page115
		}
		return `{"state":true}`
	})
	defer d.Drop(ctx)
	if _, _, _, _, _, e := d.PlayerHidden(ctx, owner, "unlock", "016372", "9"); e == nil || d.privateDirty {
		t.Fatal("raw id accepted")
	}
	rows, _, _, parent, folder, e := d.PlayerHidden(ctx, owner, "unlock", "016372", "/ISO")
	if e != nil || !parent || folder.GetName() != "ISO" || rows[0].(*hiddenItem).PlayerHiddenFlag() {
		t.Fatal("subfolder", e)
	}
	rows, _, _, parent, folder, e = d.PlayerHidden(ctx, owner, "parent", "", "")
	if e != nil || parent || folder.GetID() != "0" || rows[0].(*hiddenItem).PlayerHiddenFlag() || !rows[1].(*hiddenItem).PlayerHiddenFlag() {
		t.Fatal("parent flags", e)
	}
}

func TestClient115FailedRelock(t *testing.T) {
	ctx := context.Background()
	owner := strings.Repeat("a", 36)
	refuse := true
	d := mock115(t, func(r *http.Request) string {
		if r.URL.Path == "/files" {
			return `{"state":true,"count":0,"offset":0,"data":[]}`
		}
		if refuse && r.FormValue("show") == "0" {
			return `{"state":false}`
		}
		return `{"state":true}`
	})
	call := func(op string) error {
		_, _, _, _, _, err := d.PlayerHidden(ctx, owner, op, "123456", "")
		return err
	}
	if call("unlock") != nil || call("close") == nil || d.privateView.owner != "" || !d.privateDirty {
		t.Fatal("failed close did not discard session")
	}
	root := &model.Object{ID: "0", IsFolder: true}
	if _, _, e := d.PlayerListPage(ctx, root, 0, "source"); !errors.Is(e, privateBusy) {
		t.Fatal("normal listing after failed lock")
	}
	if _, _, _, _, e := d.PlayerSearch(ctx, root, "movie", "all", ""); !errors.Is(e, privateBusy) {
		t.Fatal("search after failed lock")
	}
	refuse = false
	if call("close") != nil || d.privateDirty {
		t.Fatal("retry")
	}
	if _, _, e := d.PlayerListPage(ctx, root, 0, "source"); e != nil {
		t.Fatal("normal listing after confirmed lock", e)
	}
}

func TestClient115MutationDispatch(t *testing.T) {
	d := mock115(t, func(*http.Request) string { t.Fatal("unexpected read"); return "" })
	var calls int
	d.client.Client.SetTransport(round115(func(r *http.Request) string {
		if r.Method != "POST" {
			t.Fatal("unexpected request")
		}
		r.ParseForm()
		switch r.URL.String() {
		case sdk.ApiFileDelete:
			if r.PostForm.Get("fid[0]") != "8" {
				t.Fatal("wrong delete")
			}
		case sdk.ApiFileRename:
			if r.PostForm.Get("files_new_name[8]") != "new.iso" {
				t.Fatal("wrong rename")
			}
		default:
			t.Fatal("unexpected mutation")
		}
		calls++
		return `{"state":true}`
	}))
	obj := &model.Object{ID: "8"}
	if err := d.Remove(context.Background(), obj); err != nil {
		t.Fatal(err)
	}
	if err := d.client.Rename("8", "new.iso"); err != nil || calls != 2 {
		t.Fatal("rename", err)
	}
}
