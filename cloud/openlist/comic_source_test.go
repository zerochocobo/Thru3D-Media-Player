package cloudcore

import (
	"bytes"
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/conf"
	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/gin-gonic/gin"
)

type comicProxyFixture struct {
	playbackProxyFixture
	selected model.Obj
}

type comicColdFixture struct {
	comicProxyFixture
	lookups int
}

func (d *comicColdFixture) PlayerArchiveTarget(_ context.Context, remote, id string) (model.Obj, *model.Link, error) {
	d.lookups++
	if remote != "/Comics/book.pdf" || id != "stable-id" {
		return nil, nil, errors.New("identity lost")
	}
	return &model.Object{ID: id, Name: "book.pdf", Path: remote, Size: 1024}, &model.Link{URL: "https://fixture.invalid/seed", Header: http.Header{"Cookie": []string{"fixture"}}}, nil
}

func TestPdfColdSourceReusesMetadataTicketAndRefreshesAfterDenial(t *testing.T) {
	d := &comicColdFixture{}
	d.MountPath = "/12345678-1234-1234-1234-123456789bbb"
	obj, err := comicSourceObject(context.Background(), d, cloudTarget{Mount: d.MountPath, Path: "/Comics/book.pdf", ID: "stable-id", Size: 1024})
	if err != nil || d.lookups != 1 {
		t.Fatal(err, d.lookups)
	}
	d.selected = obj
	d.origin = "https://fixture.invalid/refreshed"
	lease := &cloudPlaybackLease{storage: d, file: obj, cloudPlaybackLinks: &cloudPlaybackLinks{links: map[string]cloudPlaybackLink{}}}
	header := http.Header{"User-Agent": []string{"fixture"}, "X-Thru3d-Archive-Read": []string{"1"}}
	for i := 0; i < 5; i++ {
		link, e := lease.link(context.Background(), header)
		if e != nil || link.URL != "https://fixture.invalid/seed" || link.Header.Get("Cookie") != "fixture" {
			t.Fatal(e)
		}
	}
	if d.links.Load() != 0 || d.lookups != 1 {
		t.Fatal("duplicate metadata/download request")
	}
	lease.invalidate(header, "https://fixture.invalid/seed")
	link, e := lease.link(context.Background(), header)
	if e != nil || link.URL != d.origin || d.links.Load() != 1 || d.lookups != 1 {
		t.Fatal("ticket denial did not use ordinary refresh", e)
	}
}

func (d *comicProxyFixture) Link(_ context.Context, file model.Obj, args model.LinkArgs) (*model.Link, error) {
	if file != d.selected || args.Header.Get("X-Thru3D-Archive-Read") != "" {
		return nil, errors.New("archive object or provider header changed")
	}
	d.links.Add(1)
	return &model.Link{URL: d.origin}, nil // Mirrors OneDrive/Quark/WebDAV's absent cache duration.
}

func TestComicGenericCloudRangesUseOneVerifiedObjectAndDownloadAddress(t *testing.T) {
	for _, id := range []string{"item-guid", ""} {
		t.Run("object_id_"+id, func(t *testing.T) {
			previousConfig, previousBase := conf.Conf, streamBase
			conf.Conf = conf.DefaultConfig(t.TempDir())
			streamBase = "http://127.0.0.1:1/generic"
			defer func() { conf.Conf = previousConfig; streamBase = previousBase }()
			payload := bytes.Repeat([]byte{42}, 1024)
			var downloads atomic.Int32
			upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				downloads.Add(1)
				if r.Header.Get("X-Thru3D-Archive-Read") != "" {
					t.Error("internal header reached provider")
				}
				http.ServeContent(w, r, "book.zip", time.Unix(0, 0), bytes.NewReader(payload))
			}))
			defer upstream.Close()
			d := &comicProxyFixture{}
			d.origin = upstream.URL
			d.ProxyRange = true // Archive reads must preserve the provider's real 206 support.
			d.MountPath = "/12345678-1234-1234-1234-123456789abc"
			d.selected = &model.Object{ID: id, Name: "book.zip", Size: 1024, Path: "/Comics/book.zip"}
			gets := 0
			target := cloudTarget{Mount: d.MountPath, Path: "/Comics/book.zip", ID: id, Size: 1024}
			lookup := func(string) (driver.Driver, string, error) { return d, target.Path, nil }
			get := func(context.Context, driver.Driver, string) (model.Obj, error) { gets++; return d.selected, nil }
			location, e := comicCloudSource(context.Background(), target, lookup, get)
			if e != nil {
				t.Fatal(e)
			}
			u, _ := url.Parse(location)
			key := strings.Split(strings.TrimPrefix(u.Path, "/generic-archive/"), "/")[0]
			defer func() {
				cloudPlaybackLeases.Lock()
				delete(cloudPlaybackLeases.items, key)
				cloudPlaybackLeases.Unlock()
			}()
			engine := gin.New()
			engine.GET("/generic-archive/:lease/*name", func(c *gin.Context) { servePlayback115(c, lookup) })
			for i := 0; i < 32; i++ {
				r := httptest.NewRequest("GET", u.RequestURI(), nil)
				r.Header.Set("X-Thru3D-Archive-Read", "1")
				r.Header.Set("Range", "bytes=42-103")
				w := httptest.NewRecorder()
				engine.ServeHTTP(w, r)
				if w.Code != 206 || !bytes.Equal(w.Body.Bytes(), payload[42:104]) {
					t.Fatal("generic comic range failed", w.Code)
				}
			}
			if gets != 1 || d.links.Load() != 1 || downloads.Load() != 32 {
				t.Fatal("generic ranges re-entered metadata/link lookup", gets, d.links.Load(), downloads.Load())
			}
			t.Logf("ranges=%d object_lookups=%d download_address_requests=%d", downloads.Load(), gets, d.links.Load())
			d.Disabled = true
			w := httptest.NewRecorder()
			engine.ServeHTTP(w, httptest.NewRequest("GET", u.RequestURI(), nil))
			if w.Code != http.StatusGone || downloads.Load() != 32 {
				t.Fatal("disabled account still served archive", w.Code)
			}
		})
	}
}

func TestComicGenericSourceRejectsChangedMetadataBeforeCreatingALease(t *testing.T) {
	d := &comicProxyFixture{}
	d.MountPath = "/12345678-1234-1234-1234-123456789abc"
	d.selected = &model.Object{ID: "item-guid", Name: "book.zip", Size: 1024}
	for _, target := range []cloudTarget{
		{Mount: d.MountPath, Path: "/book.zip", Size: 2048},
		{Mount: d.MountPath, Path: "/book.zip", Size: 1024, ID: "replacement"},
		{Mount: d.MountPath, Path: "/../book.zip", Size: 1024},
		{Mount: d.MountPath, Path: "/", Size: 1024},
	} {
		_, e := comicCloudSource(context.Background(), target,
			func(string) (driver.Driver, string, error) { return d, target.Path, nil },
			func(context.Context, driver.Driver, string) (model.Obj, error) { return d.selected, nil })
		if e == nil {
			t.Fatal("invalid or replaced source accepted", target)
		}
	}
	if d.links.Load() != 0 {
		t.Fatal("invalid metadata requested a download address")
	}
}

// Each refusal reports one fixed check name, so a failure report says which check failed.
func TestComicSourceRefusalsNameTheirCheck(t *testing.T) {
	d := &comicProxyFixture{}
	d.MountPath = "/12345678-1234-1234-1234-123456789abc"
	selected := &model.Object{ID: "item-guid", Name: "book.zip", Size: 1024, Modified: time.Unix(100, 0)}
	found := func(obj model.Obj, e error) func(context.Context, driver.Driver, string) (model.Obj, error) {
		return func(context.Context, driver.Driver, string) (model.Obj, error) { return obj, e }
	}
	at := func(actual string) func(string) (driver.Driver, string, error) {
		return func(string) (driver.Driver, string, error) { return d, actual, nil }
	}
	for _, c := range []struct {
		target  cloudTarget
		resolve func(string) (driver.Driver, string, error)
		get     func(context.Context, driver.Driver, string) (model.Obj, error)
		check   string
	}{
		{cloudTarget{Mount: d.MountPath, Path: "/../book.zip"}, at("/book.zip"), found(selected, nil), "path"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip"}, func(string) (driver.Driver, string, error) { return nil, "", errors.New("no storage") }, found(selected, nil), "mount"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip"}, at("/root/book.zip"), found(selected, nil), "mount_path"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip"}, at("/book.zip"), found(nil, errs.ObjectNotFound), "missing"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip"}, at("/book.zip"), found(nil, errors.New("archive location expired; refresh the folder")), "not_cached"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip"}, at("/book.zip"), found(nil, errors.New("dial tcp /secret/path")), "lookup"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip"}, at("/book.zip"), found(nil, context.Canceled), "cancelled"},
		{cloudTarget{Mount: d.MountPath, Path: "/other.zip"}, at("/other.zip"), found(selected, nil), "changed_name"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip", Size: 2048}, at("/book.zip"), found(selected, nil), "changed_size"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip", ID: "replacement"}, at("/book.zip"), found(selected, nil), "changed_id"},
		{cloudTarget{Mount: d.MountPath, Path: "/book.zip", Modified: 5}, at("/book.zip"), found(selected, nil), "changed_modified"},
	} {
		_, e := comicCloudSource(context.Background(), c.target, c.resolve, c.get)
		if e == nil || comicSourceCheck(e) != c.check {
			t.Fatal("refusal named the wrong check", c.check, comicSourceCheck(e), e)
		}
	}
	d.Disabled = true
	if _, e := comicCloudSource(context.Background(), cloudTarget{Mount: d.MountPath, Path: "/book.zip"}, at("/book.zip"), found(selected, nil)); comicSourceCheck(e) != "mount_disabled" {
		t.Fatal("disabled account not named", e)
	}
	if d.links.Load() != 0 {
		t.Fatal("a refused source requested a download address")
	}
}

func TestComicSourceUsesListedObjectWithoutGenericGetOrFolderScan(t *testing.T) {
	d := &deletionFixture{}
	d.MountPath = "/12345678-1234-1234-1234-123456789abc"
	file := &model.Object{ID: "object-guid", Name: "book.zip", Size: 1024, Path: "/Comics/book.zip"}
	key := d.MountPath + "/Comics\x00source"
	old := cursorCloudSessions[key]
	cursorCloudSessions[key] = &cursorCloudSession{storage: d, pages: map[int]cursorCloudPage{4800: {objects: []model.Obj{file}}}}
	defer func() {
		if old == nil {
			delete(cursorCloudSessions, key)
		} else {
			cursorCloudSessions[key] = old
		}
	}()
	selected, e := comicSourceObject(context.Background(), d, cloudTarget{Mount: d.MountPath, Path: "/Comics/book.zip", ID: file.ID, Size: 1024})
	if e != nil || selected != file {
		t.Fatal("visible archive lost its object binding", selected, e)
	}
	_, e = comicSourceObject(context.Background(), d, cloudTarget{Mount: d.MountPath, Path: "/Comics/missing.zip", Size: 1024})
	if e == nil {
		t.Fatal("cache miss should request a folder refresh rather than scanning it")
	}
	if len(d.reads) != 0 {
		t.Fatal("archive cache miss scanned the parent folder", d.reads)
	}
}

// browse a WebDAV folder, search inside it, open a result. The folder page and the
// search hold the same file, one named by path and one without an ID.
func TestComicSourceAcceptsAListedFileAlsoFoundBySearchWithoutAnID(t *testing.T) {
	d := &deletionFixture{}
	d.MountPath = "/12345678-1234-1234-1234-123456789abc"
	when := time.Unix(1797000000, 0)
	listed := &model.Object{ID: "/dav/Films/film.mkv", Path: "/dav/Films/film.mkv", Name: "film.mkv", Size: 4096, Modified: when}
	found := &model.Object{Name: "film.mkv", Size: 4096, Modified: when}
	key := d.MountPath + "/Films\x00source"
	cursorCloudSessions[key] = &cursorCloudSession{storage: d, pages: map[int]cursorCloudPage{0: {objects: []model.Obj{listed}}}}
	defer delete(cursorCloudSessions, key)
	search := func(obj model.Obj) {
		cloudSearchSessions["webdav-search"] = &searchSession{Storage: d, Request: cloudSearchRequest{Mount: d.MountPath},
			Objects: map[string]model.Obj{"token": obj}, Paths: map[string]string{"token": "/Films/film.mkv"}}
	}
	defer delete(cloudSearchSessions, "webdav-search")
	search(found)
	for i := 0; i < 8; i++ { // map order decides which of the two is met first
		selected, e := comicSourceObject(context.Background(), d, cloudTarget{Mount: d.MountPath, Path: "/Films/film.mkv", Size: 4096})
		if e != nil || selected != listed {
			t.Fatal("the same file told twice was refused or lost its identity", selected, e)
		}
	}
	search(&model.Object{Name: "film.mkv", Size: 4096, Modified: when.Add(time.Hour)})
	if _, e := comicSourceObject(context.Background(), d, cloudTarget{Mount: d.MountPath, Path: "/Films/film.mkv", Size: 4096}); e == nil || comicSourceCheck(e) != "ambiguous" {
		t.Fatal("a different time is another file", e)
	}
	search(&model.Object{ID: "/dav/Other/film.mkv", Name: "film.mkv", Size: 4096, Modified: when})
	if _, e := comicSourceObject(context.Background(), d, cloudTarget{Mount: d.MountPath, Path: "/Films/film.mkv", Size: 4096}); e == nil || comicSourceCheck(e) != "ambiguous" {
		t.Fatal("two different identities stay ambiguous", e)
	}
}

type comicRootFixture struct{ deletionFixture }

func (d *comicRootFixture) GetRootPath() string { return "/Library" }
func TestComicSearchObjectRestoresTheConfiguredSourceRoot(t *testing.T) {
	d := &comicRootFixture{}
	d.MountPath = "/12345678-1234-1234-1234-123456789abc"
	file := &model.Object{ID: "object-guid", Name: "book.zip", Size: 1024, Path: "/Comics/book.zip"}
	key := "comic-path-check"
	cloudSearchSessions[key] = &searchSession{Storage: d, Request: cloudSearchRequest{Mount: d.MountPath},
		Objects: map[string]model.Obj{"token": file}, Paths: map[string]string{"token": "/Comics/book.zip"}}
	defer delete(cloudSearchSessions, key)
	selected, e := comicSourceObject(context.Background(), d, cloudTarget{Mount: d.MountPath, Path: "/Comics/book.zip", Size: 1024, ID: file.ID})
	if e != nil || selected.GetPath() != "/Library/Comics/book.zip" || selected.GetID() != file.ID {
		t.Fatal("search result lost source root or identity", selected, e)
	}
}

func TestComicProxyDoesNotEmulateRangesByDownloadingTheWholeArchive(t *testing.T) {
	oldConfig, oldBase := conf.Conf, streamBase
	conf.Conf = conf.DefaultConfig(t.TempDir())
	streamBase = "http://127.0.0.1:1/no-range"
	defer func() { conf.Conf = oldConfig; streamBase = oldBase }()
	var requests atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		requests.Add(1)
		w.Header().Set("Content-Length", "1024")
		w.Write(bytes.Repeat([]byte{42}, 1024))
	}))
	defer upstream.Close()
	d := &comicProxyFixture{}
	d.origin = upstream.URL
	d.MountPath = "/12345678-1234-1234-1234-123456789abc"
	d.ProxyRange = true
	d.selected = &model.Object{ID: "object-guid", Name: "book.zip", Size: 1024}
	location, e := boundPlaybackLeaseURL(d, d.MountPath, "/book.zip", d.selected, true)
	if e != nil {
		t.Fatal(e)
	}
	u, _ := url.Parse(location)
	key := strings.Split(strings.TrimPrefix(u.Path, "/no-range-archive/"), "/")[0]
	defer func() {
		cloudPlaybackLeases.Lock()
		delete(cloudPlaybackLeases.items, key)
		cloudPlaybackLeases.Unlock()
	}()
	engine := gin.New()
	engine.GET("/no-range-archive/:lease/*name", func(c *gin.Context) {
		servePlayback115(c, func(string) (driver.Driver, string, error) { return d, "/book.zip", nil })
	})
	r := httptest.NewRequest("GET", u.RequestURI(), nil)
	r.Header.Set("X-Thru3D-Archive-Read", "1")
	r.Header.Set("Range", "bytes=0-0")
	w := httptest.NewRecorder()
	engine.ServeHTTP(w, r)
	if w.Code == 206 || requests.Load() != 1 {
		t.Fatal("archive proxy synthesized Range support or retried whole response", w.Code, requests.Load())
	}
}

type comicIDOnlyFixture struct {
	deletionFixture
	targets []string
}

func (d *comicIDOnlyFixture) PlayerArchiveTarget(_ context.Context, remote, id string) (model.Obj, *model.Link, error) {
	d.targets = append(d.targets, id)
	if id != "9" {
		return nil, nil, errors.New("archive location expired; refresh the folder")
	}
	return &model.Object{ID: id, Name: "ep.mp4", Path: remote, Size: 12}, &model.Link{URL: "https://fixture.invalid/ep"}, nil
}

// Quark addresses files only by ID: a history open must find it by walking the path,
// while archive pages (no resolve_path) still refuse to scan.
func TestColdPathOpenWalksToTheFileIDOnlyWhenAsked(t *testing.T) {
	d := &comicIDOnlyFixture{}
	d.MountPath = "/12345678-1234-1234-1234-123456789ccc"
	d.files = map[string][]model.Obj{"0": {testObj("5", "Shows", true)}, "5": {testObj("9", "ep.mp4", false)}}
	target := cloudTarget{Mount: d.MountPath, Path: "/Shows/ep.mp4"}
	if _, e := comicSourceObject(context.Background(), d, target); e == nil || len(d.reads) != 0 {
		t.Fatal("archive lookup scanned folders", d.reads, e)
	}
	target.ResolvePath = true
	obj, e := comicSourceObject(context.Background(), d, target)
	if e != nil || obj.GetID() != "9" || strings.Join(d.targets, ",") != ",,9" {
		t.Fatal("path walk did not reach the file ID", e, d.targets)
	}
}
