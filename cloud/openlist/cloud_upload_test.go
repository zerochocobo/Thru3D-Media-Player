package cloudcore

import (
	"bytes"
	"context"
	"crypto/sha1"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils"
	"golang.org/x/net/webdav"
)

type testProgress struct{ percent int64 }

func (p *testProgress) Progress(n int64) { p.percent = n }

func assertUploadCore(t *testing.T, call func(string, string, any) map[string]any) {
	t.Run("CreateOnlyWebDAV", func(t *testing.T) {
		const mount = "/d3dd1111-4444-5555-6666-123456780000"
		dir := t.TempDir()
		dav := &webdav.Handler{FileSystem: webdav.Dir(dir), LockSystem: webdav.NewMemLS()}
		upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			u, p, ok := r.BasicAuth()
			if !ok || u != "user" || p != "secret" {
				w.Header().Set("WWW-Authenticate", "Basic realm=\"fixture\"")
				w.WriteHeader(401)
				return
			}
			if r.Method == "MOVE" && r.Header.Get("Overwrite") != "F" {
				t.Error("overwriting move")
			}
			if r.Method == "PUT" && r.Header.Get("If-None-Match") != "*" {
				t.Error("unconditional PUT")
			}
			dav.ServeHTTP(w, r)
		}))
		defer upstream.Close()
		add, _ := json.Marshal(map[string]any{"address": upstream.URL, "username": "user", "password": "secret", "root_folder_path": "/", "vendor": "other"})
		created := call("POST", "/create", map[string]any{"mount_path": mount, "driver": "WebDav", "addition": string(add), "web_proxy": true})
		defer Request("POST", "/delete?id="+fmtInt(int(created["data"].(map[string]any)["id"].(float64))), "")
		mkdir := func(path, id, name, want string) {
			t.Helper()
			key, _ := NewTrackedRequest("browse", 1)
			data, _ := json.Marshal(uploadTarget{Mount: mount, Driver: "WebDav", Path: path, FolderID: id, Name: name})
			reply, err := CreateUploadFolder(key, string(data))
			if err != nil || !strings.Contains(reply, want) {
				t.Fatalf("mkdir %s: %s %v", want, reply, err)
			}
		}
		mkdir("/", "", "视频", `"folder":"/视频"`)
		mkdir("/", "", "视频", "exists")
		mkdir("/视频", "/wrong", "子目录", `"result":"folder"`)
		file, body := uploadFixture(t)
		call("POST", "/directory", map[string]any{"mount": mount, "path": "/视频", "order": "source", "page_size": 48})
		target := uploadTarget{Mount: mount, Driver: "WebDav", Path: "/视频", FolderID: "/视频", Name: filepath.Base(file.Name()), Size: int64(len(body)), Modified: uploadTime(t, file)}
		progress := &testProgress{}
		copyOne := func(want string) {
			t.Helper()
			key, _ := NewTrackedRequest("upload", 1)
			data, _ := json.Marshal(target)
			reply, err := UploadLocal(key, string(data), file.Name(), progress)
			if err != nil || !strings.Contains(reply, want) {
				t.Fatalf("want %s, got %s %v", want, reply, err)
			}
		}
		target.FolderID = "/different"
		copyOne("folder")
		target.FolderID = "/视频"
		target.Modified--
		copyOne("changed")
		target.Modified++
		copyOne("copied")
		if progress.percent != 99 {
			t.Fatalf("no progress %d", progress.percent)
		}
		copyOne("exists")
		mkdir("/视频", "/视频", target.Name, "exists")
		entries, err := os.ReadDir(filepath.Join(dir, "视频"))
		got, readErr := os.ReadFile(filepath.Join(dir, "视频", target.Name))
		if err != nil || readErr != nil || len(entries) != 1 || !bytes.Equal(got, body) {
			t.Fatal("DAV bytes, name, or staging", err, readErr)
		}
		mkdir("/视频", "/视频", "子目录 #%", `"folder":"/视频/子目录 #%"`)
		data, _ := json.Marshal(target)
		if raw, _ := Request("POST", "/upload-local", string(data)); strings.Contains(raw, "result") {
			t.Fatal("unguarded upload")
		}
		key, _ := NewTrackedRequest("upload", 1)
		CancelRequest(key)
		if _, err := UploadLocal(key, string(data), file.Name(), nil); err == nil {
			t.Fatal("cancelled token accepted")
		}
	})
}

func uploadFixture(t *testing.T) (*os.File, []byte) {
	t.Helper()
	body := bytes.Repeat([]byte("sample"), 100000)
	name := filepath.Join(t.TempDir(), "中文 #%.mp4")
	if err := os.WriteFile(name, body, 0600); err != nil {
		t.Fatal(err)
	}
	f, err := os.Open(name)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { f.Close() })
	return f, body
}
func uploadTime(t *testing.T, f *os.File) int64 {
	info, e := f.Stat()
	if e != nil {
		t.Fatal(e)
	}
	return info.ModTime().UnixMilli()
}

type uploadDriver struct {
	deletionFixture
	content []byte
	collide bool
	badSize bool
}

func (d *uploadDriver) PlayerFolder(context.Context, string, string) (model.Obj, error) {
	return &model.Object{ID: "7", Name: "dst", Path: "/dst", IsFolder: true}, nil
}
func (d *uploadDriver) PlayerPage(context.Context, model.Obj, string, string) ([]model.Obj, string, int64, error) {
	panic("unexpected default paging")
}
func (d *uploadDriver) PlayerPageSized(_ context.Context, _ model.Obj, cursor, order string, size int) ([]model.Obj, string, int64, error) {
	if cursor == "" {
		return nil, "second", -1, nil
	}
	if d.content == nil && !d.collide {
		return nil, "", 0, nil
	}
	n := int64(len(d.content))
	if d.badSize {
		n++
	}
	return []model.Obj{&model.Object{ID: "12", Name: "中文 #%.mp4", Size: n}}, "", 1, nil
}
func (d *uploadDriver) Put(_ context.Context, dir model.Obj, f model.FileStreamer, up driver.UpdateProgress) (model.Obj, error) {
	if dir.GetID() != "7" || f.GetFile() == nil || d.content != nil {
		panic("bad write")
	}
	var err error
	d.content, err = io.ReadAll(f)
	up(100)
	return &model.Object{ID: "12"}, err
}

type privateUpload115 struct {
	uploadDriver
	folder model.Obj
}

type privateDestination struct {
	model.Object
}

func (d *privateDestination) PlayerHiddenFlag() bool { return true }

func (d *privateUpload115) PlayerCopyContext(ctx context.Context, owner string) (context.Context, context.CancelFunc, error) {
	if owner != "verified" {
		return nil, nil, errUploadFolder
	}
	child, cancel := context.WithCancel(ctx)
	return child, cancel, nil
}
func (d *privateUpload115) PlayerCopyPage(ctx context.Context, owner, remote, id string, offset int64) ([]model.Obj, int64, error) {
	if owner != "verified" || remote != "/dst" || id != "7" || ctx.Err() != nil {
		return nil, 0, errUploadFolder
	}
	if offset == 0 {
		row := &privateDestination{model.Object{ID: "3", Name: "hidden", IsFolder: true}}
		return []model.Obj{row}, 2, nil
	}
	if offset != 1 {
		return nil, 0, errUploadFolder
	}
	if d.folder != nil {
		return []model.Obj{d.folder}, 2, nil
	}
	name := "other"
	if d.content != nil || d.collide {
		name = "中文 #%.mp4"
	}
	size := int64(len(d.content))
	if d.badSize {
		size++
	}
	return []model.Obj{&model.Object{ID: "12", Name: name, Size: size}}, 2, nil
}
func (d *privateUpload115) MakeDir(_ context.Context, dir model.Obj, name string) (model.Obj, error) {
	if dir.GetID() != "7" || d.folder != nil {
		panic("wrong or duplicate folder")
	}
	d.folder = &privateDestination{model.Object{ID: "8", Name: name, IsFolder: true}}
	return d.folder, nil
}

func TestPrivate115CopyPickerAndUpload(t *testing.T) {
	ctx := context.Background()
	f, body := uploadFixture(t)
	target := uploadTarget{Mount: "mount", Driver: "115 Client", Owner: "verified", FolderID: "7", Path: "/dst", Name: filepath.Base(f.Name()), Size: int64(len(body)), Modified: uploadTime(t, f)}
	d := &privateUpload115{}
	list, err := copyFolders115(ctx, d, target.Owner, target.Path, target.FolderID, 0)
	encoded, _ := json.Marshal(list)
	if err != nil || !strings.Contains(string(encoded), `"hidden":true`) || list["next"] != int64(1) || strings.Contains(string(encoded), "verified") {
		t.Fatal("picker page", err)
	}
	list, err = copyFolders115(ctx, d, target.Owner, target.Path, target.FolderID, 1)
	encoded, _ = json.Marshal(list)
	if err != nil || strings.Contains(string(encoded), "other") || list["next"] != int64(-1) {
		t.Fatal("files leaked to picker")
	}
	for _, want := range []string{"stale", "moved", "exists", "copied", "check"} {
		req := target
		d = &privateUpload115{}
		expected := want
		switch want {
		case "stale":
			req.Owner = "old"
			expected = "failed"
		case "moved":
			req.Path = "/changed"
			expected = "failed"
		case "exists":
			d.collide = true
		case "check":
			d.badSize = true
		}
		if got := copyToCloud(ctx, d, req, f, nil); got != expected {
			t.Fatalf("%s: %s", want, got)
		}
		if want == "copied" || want == "check" {
			if !bytes.Equal(d.content, body) {
				t.Fatal("wrong bytes")
			}
		} else if d.content != nil {
			t.Fatal("unexpected write")
		}
	}
	d = &privateUpload115{}
	target.Name = "new"
	if r := createUploadChild(ctx, d, target); r["result"] != "created" || r["folder"] != "8" {
		t.Fatal("create private destination", r)
	}
	if r := createUploadChild(ctx, d, target); r["result"] != "exists" {
		t.Fatal("duplicate folder")
	}
}

func TestCopyGuardsAndReadback(t *testing.T) {
	f, body := uploadFixture(t)
	target := uploadTarget{Driver: "123 Open", Name: filepath.Base(f.Name()), Path: "/dst", FolderID: "7", Size: int64(len(body)), Modified: uploadTime(t, f)}
	for _, want := range []string{"folder", "exists", "failed", "check", "copied"} {
		d := &uploadDriver{collide: want == "exists", badSize: want == "check"}
		item := target
		if want == "folder" {
			item.FolderID = "8"
		}
		ctx, cancel := context.WithCancel(context.Background())
		if want == "failed" {
			cancel()
		}
		got := copyToCloud(ctx, d, item, f, nil)
		cancel()
		if got != want {
			t.Fatal(want, got)
		}
		if want == "copied" || want == "check" {
			if !bytes.Equal(body, d.content) {
				t.Fatal("payload changed")
			}
		} else if d.content != nil {
			t.Fatal("unexpected write", want)
		}
		f.Seek(0, 0)
	}
}

// Simulate 115 accepting the file while search has not indexed it yet.
type delayedUpload115 struct {
	managementFixture
	rows        []model.Obj
	stale       bool
	cancel      context.CancelFunc
	puts, lists int
	body        []byte
}

func (d *delayedUpload115) Put(_ context.Context, dir model.Obj, f model.FileStreamer, up driver.UpdateProgress) error {
	d.puts++
	if dir.GetID() != "7" || d.puts != 1 || f.GetHash().GetHash(utils.SHA1) != fmt.Sprintf("%x", sha1.Sum(d.body)) {
		panic("wrong target, digest or duplicate upload")
	}
	got, err := io.ReadAll(f)
	if err != nil || !bytes.Equal(got, d.body) {
		panic("hashing did not rewind the upload")
	}
	up(100)
	return nil
}

func (d *delayedUpload115) PlayerListPageSized(_ context.Context, dir model.Obj, offset int64, order string, size int) ([]model.Obj, int64, error) {
	d.lists++
	if dir.GetID() != "7" || offset != 0 || order != "mixed_modified_desc" || size != 200 {
		panic("unexpected verification request")
	}
	if d.cancel != nil {
		d.cancel()
		return nil, 0, nil
	}
	if d.stale && d.lists == 1 {
		return nil, 0, nil
	}
	return d.rows, int64(len(d.rows)), nil
}

func TestUpload115DirectoryVerification(t *testing.T) {
	f, body := uploadFixture(t)
	target := uploadTarget{Driver: "115 Open", Name: filepath.Base(f.Name()), Path: "/sub", FolderID: "7", Size: int64(len(body)), Modified: uploadTime(t, f)}
	for _, scenario := range []string{"visible", "delayed", "wrong_parent", "duplicate", "wrong_size", "wrong_hash", "cancel"} {
		t.Run(scenario, func(t *testing.T) {
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			item := &companionObject{Object: model.Object{ID: "42", Name: target.Name, Size: target.Size, HashInfo: utils.NewHashInfo(utils.SHA1, fmt.Sprintf("%X", sha1.Sum(body)))}, parent: "7"}
			d := &delayedUpload115{managementFixture: managementFixture{actual: target.Path}, rows: []model.Obj{item}, body: body}
			want := "check"
			calls := 1
			switch scenario {
			case "visible":
				want = "copied"
			case "delayed":
				d.stale = true
				calls = 2
				want = "copied"
			case "wrong_parent":
				item.parent = "8"
			case "duplicate":
				other := *item
				other.ID = "43"
				d.rows = append(d.rows, &other)
			case "wrong_size":
				item.Size++
			case "wrong_hash":
				item.HashInfo = utils.NewHashInfo(utils.SHA1, strings.Repeat("a", 40))
			case "cancel":
				d.cancel = cancel
			}
			progress := &testProgress{}
			got := copyToCloud(ctx, d, target, f, progress)
			if got != want || d.puts != 1 || d.lists != calls || progress.percent != 99 {
				t.Fatalf("got %s want %s, puts=%d lists=%d progress=%d", got, want, d.puts, d.lists, progress.percent)
			}
		})
	}
}

// 115 whose search fails while its folder still reads. Rows are served 200 at a time.
type listedUpload115 struct {
	delayedUpload115
	before  []model.Obj
	total   int64
	listErr error
	reads   int
}

func (d *listedUpload115) PlayerListPageSized(ctx context.Context, dir model.Obj, offset int64, order string, size int) ([]model.Obj, int64, error) {
	if d.puts > 0 {
		return d.delayedUpload115.PlayerListPageSized(ctx, dir, offset, order, size)
	}
	d.reads++
	if dir.GetID() != "7" || order != "name_asc" || size != 200 {
		panic("unexpected folder read")
	}
	if d.listErr != nil {
		return nil, 0, d.listErr
	}
	total := d.total
	if total == 0 {
		total = int64(len(d.before))
	}
	return d.before[min(offset, int64(len(d.before))):min(offset+200, int64(len(d.before)))], total, nil
}

func TestUpload115ReadsTheFolderWhenSearchFails(t *testing.T) {
	f, body := uploadFixture(t)
	target := uploadTarget{Driver: "115 Open", Name: filepath.Base(f.Name()), Path: "/sub", FolderID: "7", Size: int64(len(body)), Modified: uploadTime(t, f)}
	rows := func(n int) (out []model.Obj) {
		for i := 0; i < n; i++ {
			out = append(out, testObj(fmt.Sprint(100+i), fmt.Sprintf("other%d.srt", i), false))
		}
		return
	}
	for name, c := range map[string]struct {
		before  []model.Obj
		total   int64
		listErr error
		want    string
		reads   int
	}{
		"free name":     {rows(250), 0, nil, "copied", 2},
		"empty folder":  {nil, 0, nil, "copied", 1},
		"taken name":    {append(rows(210), testObj("99", strings.ToUpper(target.Name), false)), 0, nil, "exists", 2},
		"too large":     {rows(200), 1001, nil, "failed", 1},
		"short listing": {rows(200), 300, nil, "failed", 2},
		"unreadable":    {nil, 0, fmt.Errorf("fixture timeout"), "failed", 1},
	} {
		t.Run(name, func(t *testing.T) {
			item := &companionObject{Object: model.Object{ID: "42", Name: target.Name, Size: target.Size}, parent: "7"}
			d := &listedUpload115{delayedUpload115: delayedUpload115{managementFixture: managementFixture{actual: target.Path, queryErr: fmt.Errorf("invalid cloud path lookup response")}, rows: []model.Obj{item}, body: body}, before: c.before, total: c.total, listErr: c.listErr}
			puts := 0
			if c.want == "copied" {
				puts = 1
			}
			if got := copyToCloud(context.Background(), d, target, f, nil); got != c.want || d.puts != puts || d.reads != c.reads {
				t.Fatalf("got %s want %s, puts=%d reads=%d", got, c.want, d.puts, d.reads)
			}
		})
	}
}

func TestMovedCloudFolderIsMissingNotAFailure(t *testing.T) {
	d := &managementFixture{actual: "/elsewhere/sub"}
	if _, err := freshMatchParent(context.Background(), d, "/m", "/sub", "7"); !errors.Is(err, errs.ObjectNotFound) || !strings.Contains(err.Error(), "changed") {
		t.Fatal(err)
	}
}

func TestUploadRefusalNamesTheCauseWithoutPrivateText(t *testing.T) {
	gone, cancel := context.WithCancel(context.Background())
	cancel()
	for _, c := range []struct {
		ctx  context.Context
		err  error
		want string
	}{
		{gone, errors.New("write"), " error=canceled"},
		{context.Background(), nil, " error=source_changed"},
		{context.Background(), errors.New(`{"state":false,"errno":990043,"error":"Private film.srt"}: unexpected error`), " error=other kind=unexpected code=990043"},
		{context.Background(), errors.New("sig invalid"), " error=other kind=sig_invalid"},
		{context.Background(), errors.New(`oss: service returned error: StatusCode=403, ErrorCode=AccessDenied, ErrorMessage="Private", RequestId=1`), " error=other storage=403/AccessDenied"},
		{context.Background(), errors.New("no room for /Private/film.srt"), " error=other"},
	} {
		if got := uploadRefusal(c.ctx, c.err); got != c.want || strings.Contains(got, "rivate") {
			t.Errorf("%v: got %q, want %q", c.err, got, c.want)
		}
	}
}
