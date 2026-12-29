package cloudcore

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/drivers/baidu_netdisk"
	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/go-resty/resty/v2"
)

type cursorFixture struct {
	deletionFixture
	calls, folders int
	fail           bool
	seen           []string
	dropped        bool
	innerCacheHit  bool
}

func (d *cursorFixture) PlayerDropPages()                  { d.dropped = true }
func (d *cursorFixture) PlayerPageCacheHit(model.Obj) bool { return d.innerCacheHit }
func (d *cursorFixture) PlayerForget(string)               { d.innerCacheHit = false }

func (d *cursorFixture) PlayerFolder(_ context.Context, remote, id string) (model.Obj, error) {
	d.folders++
	if id == "" {
		id = "folder-id"
	}
	return &model.Object{ID: id, Name: remote, IsFolder: true}, nil
}
func (d *cursorFixture) PlayerPage(_ context.Context, _ model.Obj, cursor, order string) ([]model.Obj, string, int64, error) {
	d.calls++
	d.seen = append(d.seen, cursor)
	if d.fail {
		return nil, "", 0, errors.New("fixture failed")
	}
	n := 0
	if cursor != "" {
		n, _ = strconv.Atoi(cursor)
	}
	// Short and even empty provider batches are valid when their cursor advances.
	if n == 1 {
		return nil, "2", -1, nil
	}
	return []model.Obj{testObj(fmt.Sprint(n+1), order+".mp4", false)}, strconv.Itoa(n + 1), -1, nil
}
func resetCursorFixtures(t *testing.T) {
	t.Helper()
	cursorCloudSessions = map[string]*cursorCloudSession{}
	t.Cleanup(func() { cursorCloudSessions = map[string]*cursorCloudSession{} })
}

func TestCursorDirectoryOnlyFetchesRequestedBatchAndRetainsFailedPageForRetry(t *testing.T) {
	resetCursorFixtures(t)
	d := &cursorFixture{}
	ctx := context.Background()
	read := func(offset int, order string, refresh bool) (cursorCloudPage, error) {
		return readCursorDirectory(ctx, d, d, "/mount", "/Movies", "folder-id", offset, order, refresh)
	}
	first, err := read(0, "name_asc", false)
	if err != nil || first.cacheHit || len(first.objects) != 1 || first.next != 48 || first.total != -1 || d.calls != 1 {
		t.Fatal(first, err, d.calls)
	}
	second, err := read(48, "name_asc", false)
	if err != nil || len(second.objects) != 0 || second.next != 96 || d.calls != 2 || d.seen[1] != "1" {
		t.Fatal(second, err, d.seen)
	}
	d.fail = true
	if _, err = read(96, "name_asc", false); err == nil {
		t.Fatal("failure ignored")
	}
	cached, err := read(0, "name_asc", false)
	if err != nil || !cached.cacheHit || d.calls != 3 {
		t.Fatal("failure discarded successful pages")
	}
	d.fail = false
	read(96, "name_asc", false)
	if d.calls != 4 || d.seen[3] != "2" {
		t.Fatal("retry changed cursor", d.seen)
	}
	d.innerCacheHit = true
	reordered, err := read(0, "modified_desc", false)
	if err != nil || !reordered.cacheHit || d.calls != 5 || d.seen[4] != "" {
		t.Fatal("sort reused prior cursor")
	}
	refreshed, err := read(48, "name_asc", true)
	if err != nil || refreshed.cacheHit || d.calls != 6 || d.seen[5] != "1" {
		t.Fatal("refresh replayed earlier pages", d.seen)
	}
}

func TestExpiredDirectoryCursorDoesNotReplayEveryEarlierNetworkPage(t *testing.T) {
	resetCursorFixtures(t)
	d := &cursorFixture{}
	ctx := context.Background()
	readCursorDirectory(ctx, d, d, "/mount", "/Movies", "folder-id", 0, "name_asc", false)
	cursorCloudSessions["/mount/Movies\x00name_asc"].expires = time.Now().Add(-time.Second)
	_, err := readCursorDirectory(ctx, d, d, "/mount", "/Movies", "folder-id", 48, "name_asc", false)
	if !errors.Is(err, errDirectoryPageExpired) || d.calls != 1 {
		t.Fatal("expired cursor caused replay", err, d.calls)
	}
	_, err = readCursorDirectory(ctx, d, d, "/mount", "/Movies", "folder-id", 0, "name_asc", true)
	if err != nil || d.calls != 2 {
		t.Fatal(err, d.calls)
	}
}

func TestExpiredCachedPageRefetchesItsCursorAndInvalidatesLaterPages(t *testing.T) {
	resetCursorFixtures(t)
	d := &cursorFixture{}
	read := func(offset int) (cursorCloudPage, error) {
		return readCursorDirectory(context.Background(), d, d, "/mount", "/Movies", "folder-id", offset, "name_asc", false)
	}
	for _, offset := range []int{0, 48, 96} {
		if _, err := read(offset); err != nil {
			t.Fatal(err)
		}
	}
	s := cursorCloudSessions["/mount/Movies\x00name_asc"]
	page := s.pages[48]
	page.expires = time.Now().Add(-time.Second)
	s.pages[48] = page
	d.fail = true
	if _, err := read(48); err == nil || len(s.pages) != 3 {
		t.Fatal("failed refetch destroyed visited pages", err)
	}
	d.fail = false
	if _, err := read(48); err != nil || d.calls != 5 || d.seen[4] != "1" {
		t.Fatal("expired page replayed earlier network pages", err, d.seen)
	}
	if _, ok := s.pages[96]; ok {
		t.Fatal("refreshed batch retained a stale following page")
	}
	if _, err := read(96); err != nil || d.calls != 6 || d.seen[5] != "2" {
		t.Fatal("refreshed continuation unavailable", err, d.seen)
	}
	delete(s.pages, 48)
	if _, err := read(48); err != nil || d.calls != 7 {
		t.Fatal("evicted page failed to reload", err)
	}
	if _, ok := s.pages[96]; ok {
		t.Fatal("reloaded evicted page retained an older continuation chain")
	}
}

func TestCursorCacheRemainsBoundedWhilePagingPastFiftyThousandEntries(t *testing.T) {
	resetCursorFixtures(t)
	d := &cursorFixture{}
	for i := 0; i < 1100; i++ {
		p, err := readCursorDirectory(context.Background(), d, d, "/mount", "/Movies", "folder-id", i*48, "name_asc", false)
		if err != nil || p.next != (i+1)*48 {
			t.Fatal(i, p, err)
		}
	}
	s := cursorCloudSessions["/mount/Movies\x00name_asc"]
	if d.calls != 1100 || len(s.pages) > 16 || len(s.cursors) > 65 {
		t.Fatal(d.calls, len(s.pages), len(s.cursors))
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	_, err := readCursorDirectory(ctx, d, d, "/mount", "/Movies", "folder-id", 1100*48, "name_asc", false)
	if err == nil {
		t.Fatal("cancelled response committed")
	}
	if _, ok := s.cursors[1101*48]; ok {
		t.Fatal("cancelled page published a continuation")
	}
}

func TestDisconnectDropsDirectorySessionsAndProviderSnapshots(t *testing.T) {
	resetCursorFixtures(t)
	d := &cursorFixture{}
	d.Storage.ID = 7
	readCursorDirectory(context.Background(), d, d, "/mount", "/Movies", "folder-id", 0, "name_asc", false)
	dropCursorStorage(7)
	if len(cursorCloudSessions) != 0 || !d.dropped {
		t.Fatal("disconnected account retained directory sessions")
	}
}

// A listener's folder of films named 1 to 200: Baidu sends 1, 10, 100, 101, and "next" after 1 went to 10.
// The list asks for 1000 rows and the play queue for 48; both have to say 2.
func TestBaiduListAndPlayQueueAgreeOnNumberOrder(t *testing.T) {
	resetCursorFixtures(t)
	names := []string{}
	for i := 1; i <= 200; i++ {
		names = append(names, fmt.Sprintf("%d.mp4", i))
	}
	sort.Strings(names)
	requests := 0
	original := base.RestyClient
	base.RestyClient = resty.New()
	defer func() { base.RestyClient = original }()
	base.RestyClient.SetTransport(baiduTransport(func(r *http.Request) (*http.Response, error) {
		requests++
		start, _ := strconv.Atoi(r.URL.Query().Get("start"))
		limit, _ := strconv.Atoi(r.URL.Query().Get("limit"))
		rows := []map[string]any{}
		for i := start; i < min(start+limit, len(names)); i++ {
			rows = append(rows, map[string]any{"fs_id": i + 1, "path": "/Show/" + names[i], "server_filename": names[i]})
		}
		body, _ := json.Marshal(map[string]any{"errno": 0, "list": rows})
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": []string{"application/json"}}, Body: io.NopCloser(strings.NewReader(string(body))), Request: r}, nil
	}))
	d := &baidu_netdisk.BaiduNetdisk{}
	d.Storage.ID, d.RootFolderPath = 7, "/"
	defer dropCursorStorage(7)
	for _, size := range []int{1000, 48} {
		seen := 0
		for offset := 0; offset >= 0; {
			page, err := readCursorDirectory(context.Background(), d, d, "/mount", "/Show", "", offset, "name_asc", false, size)
			if err != nil || page.total != 200 || page.cacheHit != (size == 48 || offset > 0) {
				t.Fatal(size, offset, err, page.total, page.cacheHit)
			}
			for _, row := range page.objects {
				seen++
				if row.GetName() != fmt.Sprintf("%d.mp4", seen) {
					t.Fatal(size, "place", seen, "holds", row.GetName())
				}
			}
			offset = page.next
		}
		if seen != 200 {
			t.Fatal(size, seen)
		}
	}
	if requests != 1 {
		t.Fatal("requests", requests)
	}
	dropCursorStorage(7)
	if page, err := readCursorDirectory(context.Background(), d, d, "/mount", "/Show", "", 0, "name_asc", false, 48); err != nil || page.cacheHit || requests != 2 {
		t.Fatal("a removed account kept its folder", err, requests)
	}
}
