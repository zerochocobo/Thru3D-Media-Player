// Package playerorder puts a cloud folder in number order: 1, 2, 10.
//
// Several services compare names as plain text, so 10 comes before 2, and others cannot sort by name
// at all. For the two name orders such a drive reads the folder whole, up to a limit, and cuts its
// pages here: the list and the play queue read pages of different sizes and have to agree. A drive
// whose rows carry the time they were changed can have the two time orders from the same reading.
package playerorder

import (
	"context"
	"errors"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/maruel/natural"
)

// Names is one folder, folders first, names ascending. It is never changed once made.
type Names struct {
	objects []model.Obj
	folders int
	large   bool // more entries than the drive's limit: nothing is kept but this
	expires time.Time
}

type key struct {
	drive  driver.Driver
	folder string
}

var mu sync.Mutex // the kept folders only; requests run outside it
var kept = map[key]*Names{}

const most = 4

// ByName reports whether this order is one of the two this package answers.
func ByName(order string) bool { return order == "name_asc" || order == "name_desc" }

// ByTime is the same for the two time orders, which only a drive that asks for them gets.
func ByTime(order string) bool { return order == "modified_desc" || order == "modified_asc" }

// Folder returns a folder in number order, or nil when it is too large for that and the drive's own
// order has to do. folder is its ID or its path, whichever the drive lists by. read returns every entry, or false once there are more than the drive allows.
func Folder(ctx context.Context, drive driver.Driver, folder string, read func(context.Context) ([]model.Obj, bool, error)) (*Names, error) {
	at := key{drive, folder}
	if names := remembered(at); names != nil {
		return names.usable(), nil
	}
	rows, all, err := read(ctx)
	if err != nil {
		return nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	names := &Names{large: true, expires: time.Now().Add(10 * time.Minute)}
	if all {
		names = sorted(rows)
		names.expires = time.Now().Add(2 * time.Minute)
	}
	remember(at, names)
	return names.usable(), nil
}

func (names *Names) usable() *Names {
	if names.large {
		return nil
	}
	return names
}

// Kept reports whether the next page of this folder comes from memory.
func Kept(drive driver.Driver, dir model.Obj) bool {
	for _, folder := range []string{dir.GetID(), dir.GetPath()} {
		if names := remembered(key{drive, folder}); names != nil && !names.large {
			return true
		}
	}
	return false
}

func remembered(at key) *Names {
	mu.Lock()
	defer mu.Unlock()
	if names := kept[at]; names != nil && time.Now().Before(names.expires) {
		return names
	}
	return nil
}

func remember(at key, names *Names) {
	mu.Lock()
	defer mu.Unlock()
	delete(kept, at)
	for len(kept) >= most {
		var oldest key
		var expires time.Time
		for k, other := range kept {
			if oldest.drive == nil || other.expires.Before(expires) {
				oldest, expires = k, other.expires
			}
		}
		delete(kept, oldest)
	}
	kept[at] = names
}

func forget(match func(key) bool) {
	mu.Lock()
	defer mu.Unlock()
	for k := range kept {
		if match(k) {
			delete(kept, k)
		}
	}
}

// Forget drops one folder, and DropStorage all of a removed account's, also those no open session holds.
func Forget(drive driver.Driver, dir model.Obj) {
	forget(func(k key) bool { return k.drive == drive && (k.folder == dir.GetID() || k.folder == dir.GetPath()) })
}
func DropStorage(id uint) { forget(func(k key) bool { return k.drive.GetStorage().ID == id }) }

func sorted(objects []model.Obj) *Names {
	type row struct {
		obj  model.Obj
		name string
	}
	rows := make([]row, 0, len(objects))
	seen := make(map[string]bool, len(objects))
	names := &Names{}
	for _, obj := range objects {
		// A file added while the folder is read moves the later ones on, and one comes twice.
		if seen[obj.GetID()] {
			continue
		}
		seen[obj.GetID()] = true
		// Upper case as in library_order.gd, which puts "_" behind the letters.
		rows = append(rows, row{obj, strings.ToUpper(obj.GetName())})
		if obj.IsDir() {
			names.folders++
		}
	}
	sort.SliceStable(rows, func(i, j int) bool {
		a, b := rows[i], rows[j]
		if a.obj.IsDir() != b.obj.IsDir() {
			return a.obj.IsDir()
		}
		if natural.Less(a.name, b.name) {
			return true
		}
		if natural.Less(b.name, a.name) {
			return false
		}
		// 01 and 1, a and A: by the name itself, not by whatever the service sent first.
		if a.obj.GetName() != b.obj.GetName() {
			return a.obj.GetName() < b.obj.GetName()
		}
		return a.obj.GetID() < b.obj.GetID()
	})
	names.objects = make([]model.Obj, len(rows))
	for i := range rows {
		names.objects[i] = rows[i].obj
	}
	return names
}

// timed is the folder by time, as library_order.gd has it: folders first, equal times by name, and no time last both ways.
func (names *Names) timed(newest bool) *Names {
	objects := slices.Clone(names.objects)
	sort.SliceStable(objects, func(i, j int) bool {
		a, b := objects[i], objects[j]
		if a.IsDir() != b.IsDir() {
			return a.IsDir()
		}
		if a.ModTime().IsZero() || b.ModTime().IsZero() {
			return !a.ModTime().IsZero() && b.ModTime().IsZero()
		}
		if newest {
			return a.ModTime().After(b.ModTime())
		}
		return a.ModTime().Before(b.ModTime())
	})
	return &Names{objects: objects, folders: names.folders}
}

var errExpired = errors.New("directory page expired; refresh the folder")

// Page cuts one page. Its next cursor is the plain offset, or empty at the end.
func (names *Names) Page(start int64, size int, desc bool) ([]model.Obj, string, int64, error) {
	total := len(names.objects)
	if start < 0 || start > int64(total) {
		return nil, "", 0, errExpired
	}
	first, end := int(start), min(int(start)+size, total)
	objects := make([]model.Obj, 0, end-first)
	for i := first; i < end; i++ {
		at := i
		if desc && i < names.folders {
			at = names.folders - 1 - i // folders stay in front, as in the other lists
		} else if desc {
			at = total - 1 - (i - names.folders)
		}
		objects = append(objects, names.objects[at])
	}
	next := ""
	if end < total {
		next = strconv.Itoa(end)
	}
	return objects, next, int64(total), nil
}

// Request is one page of a drive's own list: rows, the cursor of the next page, and the total or -1.
type Request func(ctx context.Context, cursor string, size int) ([]model.Obj, string, int64, error)

// Whole reads a drive that pages by cursor, batch entries at a time, and stops past limit.
func Whole(request Request, batch, limit int) func(context.Context) ([]model.Obj, bool, error) {
	return func(ctx context.Context) ([]model.Obj, bool, error) {
		var objects []model.Obj
		// A page may hold fewer rows than asked for, even none, so the requests are bounded too.
		for cursor, asked := "", 0; ; asked++ {
			if err := ctx.Err(); err != nil {
				return nil, false, err
			}
			rows, next, total, err := request(ctx, cursor, batch)
			if err != nil {
				return nil, false, err
			}
			objects = append(objects, rows...)
			if len(objects) > limit || total > int64(limit) || next != "" && asked > 2*limit/batch {
				return nil, false, nil
			}
			if next == "" {
				return objects, true, nil
			}
			if next == cursor {
				return nil, false, errors.New("repeated directory cursor")
			}
			cursor = next
		}
	}
}

// mark tells a cursor of ours from the drive's own, which is opaque.
const mark = "#"

// Cursor answers a name or time order for a drive that pages by opaque cursor. A folder over the limit keeps
// what request returns, the closest order the service has.
func Cursor(ctx context.Context, drive driver.Driver, folder, cursor, order string, size, batch, limit int, request Request) ([]model.Obj, string, int64, error) {
	offset, ours := strings.CutPrefix(cursor, mark)
	if cursor != "" && !ours {
		return request(ctx, cursor, size)
	}
	start := int64(0)
	if ours {
		var err error
		if start, err = strconv.ParseInt(offset, 10, 32); err != nil || start < 1 {
			return nil, "", 0, errors.New("invalid directory cursor")
		}
	}
	names, err := Folder(ctx, drive, folder, Whole(request, batch, limit))
	if err != nil {
		return nil, "", 0, err
	}
	if names == nil {
		if ours {
			return nil, "", 0, errExpired // it has grown past the limit since the first page
		}
		return request(ctx, "", size)
	}
	if ByTime(order) {
		names = names.timed(order == "modified_desc")
	}
	rows, next, total, err := names.Page(start, size, order == "name_desc")
	if next != "" {
		next = mark + next
	}
	return rows, next, total, err
}
