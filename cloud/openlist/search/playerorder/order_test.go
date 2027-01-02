package playerorder

import (
	"context"
	"errors"
	"slices"
	"strconv"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

var folder = &model.Object{ID: "folder", IsFolder: true}

type drive struct {
	driver.Driver
	storage model.Storage
}

func (d *drive) GetStorage() *model.Storage { return &d.storage }

// service pages newest first by a cursor that means nothing to anybody else.
type service struct {
	count, asked int
	hollow       bool // every other page is empty
	fail         bool
}

func (s *service) request(_ context.Context, cursor string, size int) ([]model.Obj, string, int64, error) {
	s.asked++
	if s.fail {
		return nil, "", 0, errors.New("fixture failed")
	}
	start := 0
	if cursor != "" {
		start, _ = strconv.Atoi(cursor[1:])
	}
	if s.hollow && cursor != "" && cursor[0] == 'a' {
		return nil, "b" + cursor[1:], -1, nil
	}
	var rows []model.Obj
	for i := start; i < min(start+size, s.count); i++ {
		n := strconv.Itoa(s.count - i)
		rows = append(rows, &model.Object{ID: "id" + n, Name: n + ".mp4"})
	}
	next := ""
	if start+size < s.count {
		next = "a" + strconv.Itoa(start+size)
	}
	return rows, next, -1, nil
}

func read(t *testing.T, d *drive, s *service, order string, size int) []string {
	t.Helper()
	var names []string
	for cursor := ""; ; {
		rows, next, _, err := Cursor(context.Background(), d, "folder", cursor, order, size, 100, 1000, s.request)
		if err != nil {
			t.Fatal(order, cursor, err)
		}
		for _, row := range rows {
			names = append(names, row.GetName())
		}
		if cursor = next; cursor == "" {
			return names
		}
	}
}

func numbers(count int) []string {
	names := make([]string, count)
	for i := range names {
		names[i] = strconv.Itoa(i+1) + ".mp4"
	}
	return names
}

func TestCursorDriveListsNumbersInOrderFromOneReading(t *testing.T) {
	for _, hollow := range []bool{false, true} {
		d, s := &drive{}, &service{count: 201, hollow: hollow}
		for _, size := range []int{48, 100} {
			if got := read(t, d, s, "name_asc", size); !slices.Equal(got, numbers(201)) {
				t.Fatal(size, got[:12])
			}
			got := read(t, d, s, "name_desc", size)
			slices.Reverse(got)
			if !slices.Equal(got, numbers(201)) {
				t.Fatal("descending", size)
			}
		}
		if want := map[bool]int{false: 3, true: 5}[hollow]; s.asked != want {
			t.Fatal("requests", s.asked)
		}
	}
}

func TestTimesComeFromTheSameReadingWithFoldersFirstAndUnknownLast(t *testing.T) {
	at := func(day int) time.Time { return time.Date(2026, 12, day, 8, 0, 0, 0, time.UTC) }
	rows := []model.Obj{
		&model.Object{ID: "1", Name: "b10.mp4", Modified: at(3)}, &model.Object{ID: "2", Name: "none.mp4"},
		&model.Object{ID: "3", Name: "old folder", Modified: at(1), IsFolder: true}, &model.Object{ID: "4", Name: "b2.mp4", Modified: at(3)},
		&model.Object{ID: "5", Name: "a.mp4", Modified: at(9)}, &model.Object{ID: "6", Name: "new folder", Modified: at(8), IsFolder: true},
	}
	d, asked := &drive{}, 0
	for order, want := range map[string][]string{
		"modified_desc": {"new folder", "old folder", "a.mp4", "b2.mp4", "b10.mp4", "none.mp4"},
		"modified_asc":  {"old folder", "new folder", "b2.mp4", "b10.mp4", "a.mp4", "none.mp4"},
		"name_asc":      {"new folder", "old folder", "a.mp4", "b2.mp4", "b10.mp4", "none.mp4"},
	} {
		for _, size := range []int{1, 4, 100} {
			var got []string
			for cursor := ""; ; {
				page, next, total, err := Cursor(context.Background(), d, "times", cursor, order, size, 100, 1000, func(context.Context, string, int) ([]model.Obj, string, int64, error) {
					asked++
					return rows, "", -1, nil
				})
				if err != nil || total != 6 {
					t.Fatal(order, size, total, err)
				}
				for _, row := range page {
					got = append(got, row.GetName())
				}
				if cursor = next; cursor == "" {
					break
				}
			}
			if !slices.Equal(got, want) {
				t.Fatal(order, size, got)
			}
		}
	}
	if asked != 1 {
		t.Fatal("every order should share one reading", asked)
	}
}

func TestCursorDriveKeepsItsOwnOrderPastTheLimit(t *testing.T) {
	if got := read(t, &drive{}, &service{count: 1000}, "name_asc", 100); !slices.Equal(got, numbers(1000)) {
		t.Fatal("full limit", len(got))
	}
	d, s := &drive{}, &service{count: 1001}
	got := read(t, d, s, "name_asc", 100)
	slices.Reverse(got)
	if !slices.Equal(got, numbers(1001)) || s.asked != 11+11 || Kept(d, folder) {
		t.Fatal("past the limit", len(got), s.asked)
	}
	// It is measured once, not on every visit.
	if read(t, d, s, "name_asc", 100); s.asked != 11+11+11 {
		t.Fatal("measured again", s.asked)
	}
	// The folder grew between two pages: neither order can go on from here.
	if _, _, _, err := Cursor(context.Background(), d, "folder", "#48", "name_asc", 48, 100, 1000, s.request); !errors.Is(err, errExpired) {
		t.Fatal(err)
	}
}

func TestFoldersAreForgottenBoundedAndNeverHalfRead(t *testing.T) {
	d, s := &drive{}, &service{count: 150, fail: true}
	d.storage.ID = 7
	if _, _, _, err := Cursor(context.Background(), d, "folder", "", "name_asc", 48, 100, 1000, s.request); err == nil || Kept(d, folder) {
		t.Fatal("a failure passed for a folder", err)
	}
	s.fail = false
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, _, _, err := Cursor(ctx, d, "folder", "", "name_asc", 48, 100, 1000, s.request); !errors.Is(err, context.Canceled) || Kept(d, folder) {
		t.Fatal("a cancelled reading was kept", err)
	}
	for _, drop := range []func(){func() { Forget(d, folder) }, func() { Forget(d, &model.Object{ID: "9", Path: "folder"}) }, func() { DropStorage(7) }} {
		read(t, d, s, "name_asc", 48)
		Forget(&drive{}, folder)
		Forget(d, &model.Object{ID: "other"})
		DropStorage(8)
		if !Kept(d, folder) {
			t.Fatal("dropped with another's")
		}
		if drop(); Kept(d, folder) {
			t.Fatal("still kept")
		}
	}
	for i := range 6 {
		if _, _, _, err := Cursor(context.Background(), d, strconv.Itoa(i), "", "name_asc", 48, 100, 1000, s.request); err != nil {
			t.Fatal(err)
		}
	}
	if len(kept) != most || !Kept(d, &model.Object{ID: "5"}) || Kept(d, &model.Object{ID: "0"}) {
		t.Fatal("kept folders", len(kept))
	}
	for _, cursor := range []string{"#", "#0", "#-1", "#x"} {
		if _, _, _, err := Cursor(context.Background(), d, "5", cursor, "name_asc", 48, 100, 1000, s.request); err == nil {
			t.Fatal("accepted", cursor)
		}
	}
}
