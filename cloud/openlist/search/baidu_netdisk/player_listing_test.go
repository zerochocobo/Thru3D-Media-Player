package baidu_netdisk

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"slices"
	"sort"
	"strconv"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/OpenListTeam/OpenList/v4/drivers/playerorder"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/go-resty/resty/v2"
)

func TestPlayerBaiduDirectoryUsesOneNativeBatchAndServerSort(t *testing.T) {
	old := base.RestyClient
	base.RestyClient = resty.New()
	defer func() { base.RestyClient = old }()
	d := &BaiduNetdisk{}
	d.RootFolderPath = "/Library"
	d.OrderBy = "name"
	d.OrderDirection = "asc"
	orders := map[string]string{"source": "name", "size_asc": "size", "size_desc": "size", "modified_asc": "time", "modified_desc": "time"}
	for order, field := range orders {
		calls := 0
		base.RestyClient.SetTransport(playerSearchTransport(func(r *http.Request) (*http.Response, error) {
			calls++
			q := r.URL.Query()
			if q.Get("dir") != "/Library/Movies" || q.Get("limit") != "48" || q.Get("start") != "96" || q.Get("order") != field || q.Get("method") != "list" {
				t.Fatal(q)
			}
			if strings.HasSuffix(order, "desc") != (q.Get("desc") == "1") {
				t.Fatal(q)
			}
			return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": []string{"application/json"}}, Body: io.NopCloser(strings.NewReader(`{"errno":0,"list":[{"fs_id":9007199254740993,"path":"/Library/Movies/movie.mp4","server_filename":"movie.mp4","size":90000000000}]}`)), Request: r}, nil
		}))
		dir, err := d.PlayerFolder(context.Background(), "/Movies", "folder-id")
		if err != nil {
			t.Fatal(err)
		}
		items, next, total, err := d.PlayerPage(context.Background(), dir, "96", order)
		if err != nil || calls != 1 || len(items) != 1 || next != "" || total != 97 || items[0].GetID() != "9007199254740993" {
			t.Fatal(order, err, calls, next, total)
		}
		ctx, cancel := context.WithCancel(context.Background())
		cancel()
		if _, _, _, err = d.PlayerPage(ctx, dir, "96", order); err == nil || calls != 1 {
			t.Fatal("cancelled request succeeded")
		}
	}
}

// baiduFolder answers like Baidu: names compared as text, start and limit cut afterwards.
type baiduFolder struct {
	names    []string // a trailing slash marks a folder
	asked    []string // start+limit of each request
	failFrom int64    // requests from this start on fail; 0 for none
}

func (f *baiduFolder) use(t *testing.T) *BaiduNetdisk {
	t.Helper()
	old := base.RestyClient
	base.RestyClient = resty.New()
	d := &BaiduNetdisk{}
	d.RootFolderPath, d.OrderBy, d.OrderDirection = "/", "name", "asc"
	t.Cleanup(func() { base.RestyClient = old; playerorder.DropStorage(d.Storage.ID) })
	base.RestyClient.SetTransport(playerSearchTransport(func(r *http.Request) (*http.Response, error) {
		q := r.URL.Query()
		start, _ := strconv.ParseInt(q.Get("start"), 10, 64)
		limit, _ := strconv.ParseInt(q.Get("limit"), 10, 64)
		f.asked = append(f.asked, fmt.Sprintf("%d+%d", start, limit))
		if f.failFrom > 0 && start >= f.failFrom {
			return nil, errors.New("fixture failed")
		}
		names := slices.Clone(f.names)
		sort.Strings(names)
		if q.Get("desc") == "1" {
			slices.Reverse(names)
		}
		rows := []map[string]any{}
		for i := start; i < min(start+limit, int64(len(names))); i++ {
			name, folder := strings.CutSuffix(names[i], "/")
			row := map[string]any{"fs_id": 1 + slices.Index(f.names, names[i]), "path": "/Show/" + name, "server_filename": name, "isdir": 0}
			if folder {
				row["isdir"] = 1
			}
			rows = append(rows, row)
		}
		body, _ := json.Marshal(map[string]any{"errno": 0, "list": rows})
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": []string{"application/json"}}, Body: io.NopCloser(strings.NewReader(string(body))), Request: r}, nil
	}))
	return d
}

// readAll pages through the folder the way the list (1000) and the play queue (48) do.
func readAll(t *testing.T, d *BaiduNetdisk, order string, size int) ([]string, int64) {
	t.Helper()
	dir, err := d.PlayerFolder(context.Background(), "/Show", "folder-id")
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for cursor := ""; ; {
		var rows []model.Obj
		var total int64
		rows, cursor, total, err = d.PlayerPageSized(context.Background(), dir, cursor, order, size)
		if err != nil {
			t.Fatal(order, size, cursor, err)
		}
		for _, row := range rows {
			names = append(names, row.GetName())
		}
		if cursor == "" {
			return names, total
		}
	}
}

func numbered(count int) []string {
	names := make([]string, count)
	for i := range names {
		names[i] = strconv.Itoa(i+1) + ".mp4"
	}
	return names
}

func TestPlayerBaiduNamesComeInNumberOrderOnEveryPageSize(t *testing.T) {
	want := numbered(201)
	for _, size := range []int{48, 1000} {
		f := &baiduFolder{names: numbered(201)}
		d := f.use(t)
		got, total := readAll(t, d, "name_asc", size)
		if !slices.Equal(got, want) || total != 201 {
			t.Fatal(size, total, got[:min(len(got), 12)])
		}
		back, _ := readAll(t, d, "name_desc", size)
		slices.Reverse(back)
		if !slices.Equal(back, want) {
			t.Fatal("descending", size, back[:12])
		}
		// Both orders and every page out of the one request.
		if !slices.Equal(f.asked, []string{"0+1000"}) {
			t.Fatal("requests", size, f.asked)
		}
	}
}

func TestPlayerBaiduNameOrderKeepsFoldersInFrontAndSettlesEqualNumbers(t *testing.T) {
	f := &baiduFolder{names: []string{"10b.mp4", "第10集.mp4", "2a.mp4", "S10/", "01.mp4", "第2集.mp4", "S2/", "1.mp4", "20b.mp4", "b.mp4", "A.mp4", "1a.mp4"}}
	d := f.use(t)
	got, _ := readAll(t, d, "name_asc", 5)
	want := []string{"S2", "S10", "01.mp4", "1.mp4", "1a.mp4", "2a.mp4", "10b.mp4", "20b.mp4", "A.mp4", "b.mp4", "第2集.mp4", "第10集.mp4"}
	if !slices.Equal(got, want) {
		t.Fatal(got)
	}
	got, _ = readAll(t, d, "name_desc", 5)
	want = []string{"S10", "S2", "第10集.mp4", "第2集.mp4", "b.mp4", "A.mp4", "20b.mp4", "10b.mp4", "2a.mp4", "1a.mp4", "1.mp4", "01.mp4"}
	if !slices.Equal(got, want) {
		t.Fatal(got)
	}
}

func TestPlayerBaiduNumberOrderStopsAtFiveThousand(t *testing.T) {
	f := &baiduFolder{names: numbered(playerNamedRows)}
	got, total := readAll(t, f.use(t), "name_asc", 1000)
	if !slices.Equal(got, numbered(playerNamedRows)) || total != playerNamedRows {
		t.Fatal("full limit", total, len(got), len(f.asked))
	}
	server := numbered(playerNamedRows + 1)
	sort.Strings(server)
	f = &baiduFolder{names: numbered(playerNamedRows + 1)}
	d := f.use(t)
	dir, _ := d.PlayerFolder(context.Background(), "/Show", "folder-id")
	rows, next, total, err := d.PlayerPageSized(context.Background(), dir, "", "name_asc", 48)
	if err != nil || next != "48" || total != -1 || len(rows) != 48 || rows[1].GetName() != server[1] || playerorder.Kept(d, dir) {
		t.Fatal("larger folder", err, next, total, len(rows))
	}
	if !slices.Equal(f.asked, []string{"0+1000", "5000+1", "0+48"}) {
		t.Fatal("larger folder was read whole", f.asked)
	}
	if got, _ = readAll(t, d, "name_asc", 1000); !slices.Equal(got, server) || len(f.asked) != 3+6 {
		t.Fatal("larger folder is measured again on every page", len(f.asked))
	}
	// Without an answer to that question the count itself decides.
	f = &baiduFolder{names: numbered(1500), failFrom: playerNamedRows}
	if got, _ = readAll(t, f.use(t), "name_asc", 1000); !slices.Equal(got, numbered(1500)) {
		t.Fatal("one refused question lost the order", got[:12])
	}
}

func TestPlayerBaiduNamesAreReadAgainWhenAskedOrIncomplete(t *testing.T) {
	f := &baiduFolder{names: numbered(12)}
	d := f.use(t)
	dir, _ := d.PlayerFolder(context.Background(), "/Show", "folder-id")
	if playerorder.Kept(d, dir) {
		t.Fatal("nothing read yet")
	}
	readAll(t, d, "name_asc", 48)
	if !playerorder.Kept(d, dir) {
		t.Fatal("a kept folder must not pass for a fresh one")
	}
	f.names = numbered(13)
	if got, _ := readAll(t, d, "name_asc", 48); len(got) != 12 || len(f.asked) != 1 {
		t.Fatal("not kept", len(got), f.asked)
	}
	playerorder.Forget(d, dir)
	if got, _ := readAll(t, d, "name_asc", 48); !slices.Equal(got, numbered(13)) {
		t.Fatal("refresh kept the old folder", got)
	}
	d.Storage.ID = 7
	playerorder.DropStorage(8)
	if !playerorder.Kept(d, dir) {
		t.Fatal("another account was dropped")
	}
	playerorder.DropStorage(7)
	if playerorder.Kept(d, dir) {
		t.Fatal("a removed account kept its folder")
	}
	f.names, f.failFrom = numbered(1500), 1000
	if _, _, _, err := d.PlayerPageSized(context.Background(), dir, "", "name_asc", 48); err == nil || playerorder.Kept(d, dir) {
		t.Fatal("half a folder passed for the whole", err)
	}
	f.failFrom = 0
	if got, _ := readAll(t, d, "name_asc", 48); !slices.Equal(got, numbered(1500)) {
		t.Fatal("no recovery after a failure")
	}
	if _, _, _, err := d.PlayerPageSized(context.Background(), dir, "1501", "name_asc", 48); err == nil {
		t.Fatal("a page behind the end")
	}
}
