package _115

import (
	"context"
	"errors"
	"net/url"
	"path"
	"strings"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

// The 115 hidden-mode switch affects a session, not a folder. Only this
// dedicated browser sees its pages. Nothing goes through ordinary list/search
// caches. The app owns this view until explicit relock or teardown.
type hiddenItem struct {
	*FileObj
	marked bool
}

func (f *hiddenItem) PlayerHiddenFlag() bool { return f.marked }

type hiddenView struct {
	lifetime  context.Context
	end       context.CancelFunc
	owner     string
	folder    string
	offset    int64
	rows      []model.Obj
	parents   []hiddenParent
	publicDir string // empty under a hidden folder, including all descendants
}
type hiddenParent struct {
	folder    string
	offset    int64
	publicDir string
}

const switchURL = "https://115.com/?ct=hiddenfiles&ac=switching"
const hiddenPageSize = 48

func (d *Player115) lockHidden(ctx context.Context) error {
	if d.privateView.end != nil {
		d.privateView.end()
	}
	d.privateView = hiddenView{}
	if !d.privateDirty {
		return nil
	}
	_, _, err := d.request(ctx, switchURL, nil, url.Values{"show": {"0"}})
	d.privateDirty = err != nil
	return err
}
func (d *Player115) Drop(ctx context.Context) error {
	d.privateMu.Lock()
	defer d.privateMu.Unlock()
	return d.lockHidden(ctx)
}

// The copy picker is independent of the playback browser. Link its work to
// this unlock without holding privateMu for the duration of a large upload.
func (d *Player115) PlayerCopyContext(ctx context.Context, owner string) (context.Context, context.CancelFunc, error) {
	d.privateMu.RLock()
	defer d.privateMu.RUnlock()
	view := d.privateView
	if len(owner) != 36 || view.owner != owner || !d.privateDirty || view.lifetime == nil {
		return nil, nil, privateBusy
	}
	linked, cancel := context.WithCancel(ctx)
	stop := context.AfterFunc(view.lifetime, cancel)
	return linked, func() { stop(); cancel() }, nil
}

// Never use a cached folder, change privateView, or publish these rows to
// ordinary browsing/search. Recheck the actual folder chain on every page.
func (d *Player115) PlayerCopyPage(ctx context.Context, owner, remote, id string, offset int64) ([]model.Obj, int64, error) {
	if !validRemote(remote) || (remote == "/") != (id == "") || (id != "" && !validID(id)) {
		return nil, 0, invalidRow
	}
	if id == "" {
		id = "0"
	}
	d.privateMu.RLock()
	defer d.privateMu.RUnlock()
	if len(owner) != 36 || d.privateView.owner != owner || !d.privateDirty {
		return nil, 0, privateBusy
	}
	rows, total, page, err := d.page(ctx, id, offset, 200, "name_asc", "", "", true)
	if err != nil {
		return nil, 0, err
	}
	actual, err := checked115Path(page, id)
	if err != nil || actual != remote {
		return nil, 0, invalidRow
	}
	return rows, total, ctx.Err()
}

// Only public files carry a reusable path. The underlying object must remain
// a FileObj for Link, including when its name has been anonymized.
type unlockedVideo struct {
	*FileObj
	remote string
}

func (v *unlockedVideo) PlayerVideo() (model.Obj, string) { return v.FileObj, v.remote }

func selectedVideo(row *hiddenItem, publicDir string) (*unlockedVideo, error) {
	f := *row.FileObj
	ext := strings.ToLower(path.Ext(f.Name))
	switch ext {
	case ".iso", ".mkv", ".mp4", ".m4v", ".m2ts", ".mov", ".ts", ".avi", ".webm", ".wmv", ".mpg", ".mpeg", ".flv", ".vob", ".mk3d", ".insv", ".lrv", ".osv":
	default:
		return nil, invalidRow
	}
	if f.IsDir() || f.Size <= 0 || f.PickCode == "" {
		return nil, invalidRow
	}
	video := &unlockedVideo{FileObj: &f}
	if publicDir == "" || row.marked {
		f.Name = "Private" + ext
	} else {
		video.remote = path.Join(publicDir, f.Name)
	}
	return video, nil
}

// Breadcrumbs identify folders but do not reliably carry hdf. Check the
// actual parent listing when entering from a subfolder or reopening history.
// The caller holds privateMu. Never change the open page or populate caches.
func (d *Player115) unlockedChild(ctx context.Context, parent, name, expectedID string, folder bool) (*hiddenItem, error) {
	var found *hiddenItem
	var count int64 = -1
	for offset := int64(0); ; {
		rows, total, _, err := d.page(ctx, parent, offset, 200, "name_asc", "", "", true)
		if err != nil {
			return nil, err
		}
		if count >= 0 && total != count {
			return nil, invalidRow
		}
		count = total
		for _, obj := range rows {
			if folder && !obj.IsDir() { // fc_mix=0 lists folders first.
				if found == nil {
					return nil, invalidRow
				}
				return found, nil
			}
			if obj.IsDir() != folder || obj.GetName() != name {
				continue
			}
			if expectedID != "" {
				if obj.GetID() == expectedID {
					return obj.(*hiddenItem), nil
				}
				continue
			}
			if found != nil {
				return nil, invalidRow
			}
			found = obj.(*hiddenItem)
		}
		offset += int64(len(rows))
		if offset == total {
			break
		}
	}
	if found == nil {
		return nil, invalidRow
	}
	return found, nil
}

func (d *Player115) replayVisible(ctx context.Context, remote string) (*unlockedVideo, error) {
	if !validRemote(remote) || remote == "/" {
		return nil, invalidRow
	}
	parts := strings.Split(remote[1:], "/")
	if len(parts) > 65 {
		return nil, invalidRow
	}
	parent := "0"
	for i, name := range parts {
		folder := i < len(parts)-1
		row, err := d.unlockedChild(ctx, parent, name, "", folder)
		if err != nil {
			return nil, err
		}
		if row.marked {
			return nil, invalidRow
		}
		if !folder {
			return selectedVideo(row, path.Dir(remote))
		}
		parent = row.GetID()
	}
	return nil, invalidRow
}

// When the user unlocks inside a folder, or returns after leaving the
// browser, rebuild the visibility chain even if the leaf itself is unmarked.
func (d *Player115) refreshParents(ctx context.Context, view *hiddenView, page result115) error {
	old := view.parents
	view.parents = nil
	view.publicDir = "/"
	parent := "0"
	for i, item := range page.Path {
		if i == 0 && item.CID == "0" {
			continue
		}
		if len(view.parents) >= 64 {
			return invalidRow
		}
		up := hiddenParent{folder: parent, publicDir: view.publicDir}
		if n := len(view.parents); n < len(old) && old[n].folder == parent {
			up.offset = old[n].offset
		}
		view.parents = append(view.parents, up)
		if view.publicDir != "" {
			child, err := d.unlockedChild(ctx, parent, item.Name, string(item.CID), true)
			if err != nil {
				return err
			}
			if child.marked {
				view.publicDir = ""
			} else {
				view.publicDir = path.Join(view.publicDir, item.Name)
			}
		}
		parent = string(item.CID)
	}
	return nil
}

// Only IDs from the current page are selectable. The session identifier
// belongs to the native app for this mount and never reaches the renderer.
func (d *Player115) PlayerHidden(ctx context.Context, owner, action, key, id string) ([]model.Obj, int64, int64, bool, model.Obj, error) {
	fail := func(err error) ([]model.Obj, int64, int64, bool, model.Obj, error) { return nil, 0, 0, false, nil, err }
	if len(owner) != 36 {
		return fail(invalidRow)
	}
	// The toolbar may start in an ordinary subfolder. Resolve the visible
	// path before changing modes. A folder ID from the renderer is never trusted.
	initial := "0"
	if action == "unlock" && id != "" && id != "/" {
		dir, err := d.PlayerFolder(ctx, id, "")
		if err != nil {
			return fail(err)
		}
		initial = dir.GetID()
	}
	d.privateMu.Lock()
	defer d.privateMu.Unlock()
	view := d.privateView
	if action == "close" {
		if view.owner != "" && view.owner != owner {
			return fail(privateBusy)
		}
		return fail(d.lockHidden(ctx))
	}
	if action == "unlock" {
		if len(key) != 6 || strings.Trim(key, "0123456789") != "" {
			return fail(errors.New("invalid security key"))
		}
		if d.privateDirty {
			if view.owner != "" && view.owner != owner {
				return fail(privateBusy)
			}
			if e := d.lockHidden(ctx); e != nil {
				return fail(e)
			}
		}
		d.privateDirty = true
		if _, _, e := d.request(ctx, switchURL, nil, url.Values{"show": {"1"}, "safe_pwd": {key}}); e != nil {
			_ = d.lockHidden(context.Background())
			return fail(errors.New("verification failed"))
		}
		view = hiddenView{owner: owner, folder: initial, publicDir: "/"}
	} else {
		if view.owner != owner || !d.privateDirty {
			return fail(privateBusy)
		}
		switch action {
		case "resume":
			// Only the native owner can reopen the last page. Never use a path
			// or item supplied by a new panel to select that page.
		case "replay":
			video, err := d.replayVisible(ctx, id)
			if err != nil {
				return fail(err)
			}
			return nil, 0, 0, false, video, nil
		case "pick":
			var selected *hiddenItem
			for _, f := range view.rows {
				if f.GetID() == id {
					selected = f.(*hiddenItem)
					break
				}
			}
			if selected == nil {
				return fail(invalidRow)
			}
			if !selected.IsDir() {
				video, err := selectedVideo(selected, view.publicDir)
				if err != nil {
					return fail(err)
				}
				return nil, 0, 0, false, video, nil
			}
			if len(view.parents) >= 64 {
				return fail(invalidRow)
			}
			view.parents = append(view.parents, hiddenParent{view.folder, view.offset, view.publicDir})
			if selected.marked {
				view.publicDir = ""
			} else if view.publicDir != "" {
				view.publicDir = path.Join(view.publicDir, selected.Name)
			}
			view.folder = id
			view.offset = 0
		case "parent":
			n := len(view.parents) - 1
			if n < 0 {
				return fail(invalidRow)
			}
			view.folder, view.offset, view.publicDir = view.parents[n].folder, view.parents[n].offset, view.parents[n].publicDir
			view.parents = view.parents[:n]
		case "next":
			view.offset += int64(len(view.rows))
		case "prev":
			view.offset = max(0, view.offset-hiddenPageSize)
		default:
			return fail(invalidRow)
		}
	}
	rows, total, page, err := d.page(ctx, view.folder, view.offset, hiddenPageSize, "name_asc", "", "", true)
	if err == nil {
		remote, checkErr := checked115Path(page, view.folder)
		switch {
		case checkErr != nil:
			err = checkErr
		case action == "unlock" && id != "" && remote != id:
			err = invalidRow
		case action == "unlock" || action == "resume":
			err = d.refreshParents(ctx, &view, page)
		case view.publicDir != "" && remote != view.publicDir:
			err = invalidRow
		}
	}
	if err != nil {
		if action == "unlock" {
			_ = d.lockHidden(context.Background())
		}
		return fail(err)
	}
	current := &model.Object{ID: view.folder, IsFolder: true}
	if view.folder != "0" {
		if n := len(page.Path); n > 0 && string(page.Path[n-1].CID) == view.folder && validName(page.Path[n-1].Name) {
			current.Name = page.Path[n-1].Name
		}
	}

	if action == "unlock" {
		view.lifetime, view.end = context.WithCancel(context.Background())
	}
	view.rows = rows
	d.privateView = view
	return rows, total, view.offset, len(view.parents) > 0, current, nil
}
