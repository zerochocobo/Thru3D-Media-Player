package _115

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	sdk "github.com/SheltonZhu/115driver/pkg/driver"
	"golang.org/x/text/unicode/norm"
)

// IDs frequently exceed the precision of JSON float64 and may be quoted.
type id115 string

func (i *id115) UnmarshalJSON(raw []byte) error {
	if string(raw) == "null" || string(raw) == `""` {
		*i = ""
		return nil
	}
	var num json.Number
	if json.Unmarshal(raw, &num) != nil {
		return badRow("number")
	}
	*i = id115(num)
	return nil
}

type raw115 struct {
	FID, CID, PID, AID id115
	S, TE, TP          json.Number
	N, PC, Sha         string
	HDF                any
}

var invalidRow = errors.New("invalid 115 directory entry")

// badRow is invalidRow with the check that refused 115's answer. 2FUXQT54 and 9NDR2QD3 failed four times
// with one text that some forty checks share. A fixed word, never anything out of the answer.
type badRow string

func (e badRow) Error() string        { return invalidRow.Error() + ", check " + string(e) }
func (e badRow) Is(target error) bool { return target == invalidRow }

var privateBusy = errors.New("115 hidden mode active")
var unexpectedHidden = errors.New("115 hidden item locked")

func (item raw115) marked() bool {
	return fmt.Sprint(item.HDF) == "1" || item.HDF == true
}

func (item raw115) object(private bool) (*FileObj, error) {
	id, parent := string(item.FID), string(item.CID)
	folder := id == "" || id == "0"
	if folder {
		id, parent = string(item.CID), string(item.PID)
	}
	name := playername.Safe(item.N)
	switch {
	case !validID(id):
		return nil, badRow("id")
	case parent != "0" && !validID(parent):
		return nil, badRow("parent")
	case !validName(name):
		return nil, badRow("name")
	case item.AID != "" && item.AID != "1":
		return nil, badRow("area")
	}
	if !private && item.marked() {
		return nil, unexpectedHidden
	}
	size, err := item.S.Int64()
	if size < 0 || (!folder && err != nil) {
		return nil, badRow("size")
	}
	f := &FileObj{sdk.File{FileID: id, ParentID: parent, IsDirectory: folder, Name: name, Size: size, PickCode: item.PC, Sha1: item.Sha}}
	if sec, _ := item.TE.Int64(); sec > 0 {
		f.UpdateTime = time.Unix(sec, 0)
	}
	if sec, _ := item.TP.Int64(); sec > 0 {
		f.File.CreateTime = time.Unix(sec, 0)
	}
	return f, nil
}
func (d *Player115) page(ctx context.Context, id string, offset int64, size int, order, query, kind string, private bool) ([]model.Obj, int64, result115, error) {
	rows, total, out, err := d.readPage(ctx, id, offset, size, order, query, kind, private)
	if !private && errors.Is(err, unexpectedHidden) {
		// A killed process cannot run Drop. With normal readers holding
		// privateMu.RLock, no live unlock can race this recovery. Discard
		// the whole response and retry once, only after a confirmed reset.
		if _, _, e := d.request(ctx, switchURL, nil, url.Values{"show": {"0"}}); e != nil {
			return nil, 0, result115{}, e
		}
		return d.readPage(ctx, id, offset, size, order, query, kind, false)
	}
	return rows, total, out, err
}
func (d *Player115) readPage(ctx context.Context, id string, offset int64, size int, order, query, kind string, private bool) ([]model.Obj, int64, result115, error) {
	var out result115
	invalid := errors.New("invalid directory page response; refresh the folder")
	if id != "0" && !validID(id) || offset < 0 || offset > 2147483647 || size < 1 || size > 200 {
		return nil, 0, out, invalid
	}
	q := url.Values{"cid": {id}, "offset": {strconv.FormatInt(offset, 10)}, "limit": {strconv.Itoa(size)}, "format": {"json"}, "show_dir": {"1"}, "count_folders": {"1"}}
	endpoint := sdk.ApiFileList
	if query != "" {
		endpoint = sdk.ApiFileSearch
		q.Set("search_value", query)
		q.Set("aid", "1")
		switch kind {
		case "video":
			q.Set("type", "4")
		case "image":
			q.Set("type", "2")
		case "folder":
			q.Set("fc", "1")
		}
	} else {
		q.Set("cur", "1")
		// Leave every ordering parameter absent for the provider's own order.
		base := strings.TrimPrefix(order, "mixed_")
		switch base {
		case "", "source":
		case "name_asc", "name_desc":
			q.Set("o", "file_name")
		case "size_asc", "size_desc":
			q.Set("o", "file_size")
		case "modified_asc", "modified_desc":
			q.Set("o", "user_utime")
		case "created_asc", "created_desc":
			q.Set("o", "user_ptime")
		default:
			return nil, 0, out, invalid
		}
		if q.Has("o") {
			q.Set("fc_mix", "0")
			q.Set("custom_order", "1")
			if strings.HasPrefix(order, "mixed_") {
				q.Set("fc_mix", "1")
				q.Set("custom_order", "2")
			}
			q.Set("asc", "1")
			if strings.HasSuffix(base, "_desc") {
				q.Set("asc", "0")
			}
		}
	}
	out, _, err := d.request(ctx, endpoint, q, nil)
	if err != nil {
		return nil, 0, out, err
	}
	for i := range out.Path {
		out.Path[i].Name = playername.Safe(out.Path[i].Name)
	}
	total, e1 := out.Count.Int64()
	at, e2 := out.Offset.Int64()
	if query != "" && offset == 0 && out.Offset == "" {
		at, e2 = 0, nil // Only the first search page may omit its offset.
	}
	var raw []raw115
	if e1 != nil || e2 != nil || at != offset || query == "" && out.CID != "" && string(out.CID) != id ||
		json.Unmarshal(out.Data, &raw) != nil || raw == nil || len(raw) > size || offset+int64(len(raw)) > total || len(raw) == 0 && offset < total {
		return nil, 0, out, invalid
	}
	seen := map[string]bool{}
	rows := make([]model.Obj, 0, len(raw))
	for _, item := range raw {
		f, e := item.object(private)
		if e != nil {
			return nil, 0, out, e
		}
		if seen[f.FileID] || query == "" && f.ParentID != id {
			return nil, 0, out, invalid
		}
		seen[f.FileID] = true
		if private {
			rows = append(rows, &hiddenItem{f, item.marked()})
		} else {
			rows = append(rows, f)
		}
	}
	return rows, total, out, nil
}
func (d *Player115) PlayerListPageSized(ctx context.Context, dir model.Obj, offset int64, order string, size int) ([]model.Obj, int64, error) {
	if dir == nil || !dir.IsDir() {
		return nil, 0, invalidRow
	}
	d.privateMu.RLock()
	defer d.privateMu.RUnlock()
	if d.privateDirty {
		return nil, 0, privateBusy
	}
	rows, total, _, err := d.page(ctx, dir.GetID(), offset, size, order, "", "", false)
	return rows, total, err
}
func (d *Player115) PlayerListPage(ctx context.Context, dir model.Obj, offset int64, order string) ([]model.Obj, int64, error) {
	return d.PlayerListPageSized(ctx, dir, offset, order, 48)
}
func (d *Player115) List(ctx context.Context, dir model.Obj, args model.ListArgs) ([]model.Obj, error) {
	var all []model.Obj
	for len(all) < 20000 {
		rows, total, err := d.PlayerListPageSized(ctx, dir, int64(len(all)), "source", 200)
		if err != nil {
			return nil, err
		}
		all = append(all, rows...)
		if int64(len(all)) == total {
			return all, nil
		}
	}
	return nil, errors.New("directory metadata limit")
}

func (d *Player115) PlayerSearchParent(ctx context.Context, id string) (string, error) {
	if id == "0" {
		return "/", ctx.Err()
	}
	d.privateMu.RLock()
	defer d.privateMu.RUnlock()
	if d.privateDirty {
		return "", privateBusy
	}
	_, _, out, err := d.page(ctx, id, 0, 1, "source", "", "", false)
	if err != nil {
		return "", err
	}
	return checked115Path(out, id)
}

func checked115Path(out result115, id string) (string, error) {
	parent, remote := "0", "/"
	for i, entry := range out.Path {
		if i == 0 && entry.CID == "0" {
			continue
		}
		if !validName(entry.Name) || !validID(string(entry.CID)) || string(entry.PID) != parent {
			return "", badRow("path_entry")
		}
		remote = path.Join(remote, entry.Name)
		parent = string(entry.CID)
	}
	if parent != id {
		return "", badRow("path_end")
	}
	return remote, nil
}

func (d *Player115) PlayerFolder(ctx context.Context, remote, id string) (model.Obj, error) {
	if !validRemote(remote) {
		return nil, invalidRow
	}
	if remote == "/" {
		return &model.Object{ID: "0", IsFolder: true}, ctx.Err()
	}
	if id == "" {
		// Search indexing can lag behind folder creation. Use the authoritative
		// path endpoint and verify the resulting hierarchy instead of guessing.
		var err error
		if id, err = d.folderID(ctx, remote); err != nil {
			return nil, err
		}
		actual, err := d.PlayerSearchParent(ctx, id)
		if err != nil {
			return nil, err
		}
		if remote != actual {
			return nil, errors.New("cloud parent changed")
		}
	}
	if !validID(id) {
		return nil, invalidRow
	}
	return &model.Object{ID: id, Name: path.Base(remote), IsFolder: true}, ctx.Err()
}

// folderID asks 115 for a folder by its path. 115 knows a folder with a slash in its name only by
// that name, so such a folder is looked up in its parent, by the name the player shows.
func (d *Player115) folderID(ctx context.Context, remote string) (string, error) {
	if remote == "/" {
		return "0", ctx.Err()
	}
	d.privateMu.RLock()
	if d.privateDirty {
		d.privateMu.RUnlock()
		return "", privateBusy
	}
	out, _, err := d.request(ctx, sdk.ApiDirName2CID, url.Values{"path": {remote}}, nil)
	d.privateMu.RUnlock()
	if err != nil {
		return "", err
	}
	if id := string(out.ID); validID(id) {
		return id, nil
	}
	if !playername.Replaced(remote) {
		return "", errs.ObjectNotFound
	}
	parent, err := d.folderID(ctx, path.Dir(remote))
	if err != nil {
		return "", err
	}
	folder, err := d.PlayerLookupChild(ctx, &model.Object{ID: parent, IsFolder: true}, path.Base(remote))
	if err != nil {
		return "", err
	}
	if !folder.IsDir() {
		return "", errs.ObjectNotFound
	}
	return folder.GetID(), nil
}
func (d *Player115) PlayerLookup(ctx context.Context, remote string) (model.Obj, error) {
	if !validRemote(remote) {
		return nil, badRow("request")
	}
	if remote == "/" {
		return d.PlayerFolder(ctx, "/", "")
	}
	return d.lookup(ctx, remote, false)
}
func (d *Player115) lookup(ctx context.Context, remote string, film bool) (model.Obj, error) {
	parent, err := d.folderID(ctx, path.Dir(remote))
	if err != nil {
		return nil, err
	}
	return d.lookupChild(ctx, &model.Object{ID: parent, IsFolder: true}, path.Base(remote), film)
}
func (d *Player115) PlayerLookupChild(ctx context.Context, dir model.Obj, name string) (model.Obj, error) {
	return d.lookupChild(ctx, dir, name, false)
}

// lookupChild finds the one entry of this name in a folder. For a film, folders of that name do not count:
// 115 keeps a download in a folder called like the file.
func (d *Player115) lookupChild(ctx context.Context, dir model.Obj, name string, film bool) (model.Obj, error) {
	rows, err := d.PlayerMatches(ctx, dir, name)
	if errors.Is(err, invalidRow) {
		rows = nil // A search also answers with entries of other folders; the folder's own listing decides.
	} else if err != nil {
		return nil, err
	}
	var match model.Obj
	for _, f := range rows {
		if f.GetName() == name && !(film && f.IsDir()) {
			if match != nil {
				return nil, errors.New("ambiguous cloud file")
			}
			match = f
		}
	}
	if match != nil {
		return match, nil
	}
	// Recently added files can appear in their folder before the search index.
	// Bound the fallback and refuse partial or shifting results. A miss must
	// never resolve to a same-named descendant or the first of two siblings.
	seen := make(map[string]bool)
	var count int64 = -1
	for offset := int64(0); ; {
		rows, total, e := d.PlayerListPageSized(ctx, dir, offset, "name_asc", 200)
		if e != nil {
			return nil, e
		}
		if total > 1000 || count >= 0 && count != total {
			return nil, errors.New("cloud path lookup incomplete")
		}
		count = total
		for _, f := range rows {
			if seen[f.GetID()] {
				return nil, badRow("list_repeat")
			}
			seen[f.GetID()] = true
			if f.GetName() == name && !(film && f.IsDir()) {
				if match != nil {
					return nil, errors.New("ambiguous cloud file")
				}
				match = f
			}
		}
		offset += int64(len(rows))
		if offset == total {
			if match == nil {
				return nil, errs.ObjectNotFound
			}
			return match, ctx.Err()
		}
	}
}

func (d *Player115) info(ctx context.Context, id string) (*FileObj, error) {
	if !validID(id) {
		return nil, invalidRow
	}
	d.privateMu.RLock()
	defer d.privateMu.RUnlock()
	if d.privateDirty {
		return nil, privateBusy
	}
	out, _, err := d.request(ctx, sdk.ApiFileInfo, url.Values{"file_id": {id}}, nil)
	if err != nil {
		return nil, err
	}
	var raw []raw115
	if json.Unmarshal(out.Data, &raw) != nil {
		return nil, badRow("info_data")
	}
	if len(raw) == 0 {
		return nil, errs.ObjectNotFound
	}
	f, err := raw[0].object(false)
	var check badRow
	switch {
	case errors.As(err, &check):
		return nil, "info_" + check
	case err != nil:
		return nil, badRow("info_hidden")
	case len(raw) != 1:
		return nil, badRow("info_rows")
	case f.GetID() != id:
		return nil, badRow("info_other")
	}
	return f, nil
}

// unplayable names what keeps an entry from playing; empty when nothing does.
func (o *FileObj) unplayable() badRow {
	switch {
	case o.IsDir():
		return "folder"
	case o.GetSize() <= 0:
		return "empty"
	case o.PickCode == "":
		return "pick"
	}
	return ""
}
func (d *Player115) PlayerObjectExists(ctx context.Context, id string) (bool, error) {
	_, err := d.info(ctx, id)
	if errors.Is(err, errs.ObjectNotFound) {
		return false, nil
	}
	return err == nil, err
}
func (d *Player115) PlayerVerifyTarget(ctx context.Context, p, id string) (model.Obj, error) {
	if !validRemote(p) || p == "/" {
		return nil, invalidRow
	}
	f, err := d.info(ctx, id)
	if err != nil {
		return nil, err
	}
	actual, err := d.PlayerSearchParent(ctx, f.ParentID)
	if err != nil {
		return nil, err
	}
	if path.Join(actual, f.Name) != p {
		return nil, errors.New("cloud file changed")
	}
	return f, nil
}
func (d *Player115) PlayerPlaybackTarget(ctx context.Context, p, id string) (model.Obj, error) {
	if !validRemote(p) || p == "/" {
		return nil, badRow("request")
	}
	var listed *FileObj // The film's row in its own folder.
	find := func() error {
		obj, err := d.lookup(ctx, p, true)
		if err != nil {
			return err
		}
		row, ok := obj.(*FileObj)
		if !ok {
			return badRow("row")
		}
		listed = row
		return nil
	}
	if id == "" {
		if err := find(); err != nil {
			return nil, err
		}
		id = listed.FileID
	}
	f, err := d.info(ctx, id)
	if err == nil {
		if why := f.unplayable(); why != "" {
			err = "info_" + why
		}
	}
	if errors.Is(err, invalidRow) && err != badRow("info_hidden") {
		// 2FUXQT54, 9NDR2QD3: the folder listed the film and 115's answer about it alone was refused. The
		// row has all that playing takes, and was found under this very path.
		if listed == nil && find() != nil || listed.FileID != id || listed.unplayable() != "" {
			return nil, err
		}
		listed.Name = path.Base(p)
		return listed, ctx.Err()
	}
	if err != nil {
		return nil, err
	}
	parent, err := d.PlayerSearchParent(ctx, f.ParentID)
	if errors.Is(err, invalidRow) {
		// Only says where the film lies. The film itself answered to its ID, and its name is checked below.
		parent, err = path.Dir(p), nil
	}
	if err != nil {
		return nil, err
	}
	// Preserve the spelling from the listing when the metadata endpoint
	// escapes HTML entities or composes Unicode differently. Writes stay strict.
	equal := func(a, b string) bool {
		return a == b || norm.NFC.String(html.UnescapeString(a)) == norm.NFC.String(html.UnescapeString(b))
	}
	if !equal(parent, path.Dir(p)) || !equal(f.Name, path.Base(p)) {
		return nil, fmt.Errorf("cloud file changed: %w", errs.ObjectNotFound)
	}
	f.Name = path.Base(p)
	return f, ctx.Err()
}
