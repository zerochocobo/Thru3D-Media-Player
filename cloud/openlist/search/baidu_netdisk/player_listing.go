package baidu_netdisk

import (
	"context"
	"errors"
	"net/http"
	"path"
	"strconv"
	"strings"

	"github.com/OpenListTeam/OpenList/v4/drivers/playerorder"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/go-resty/resty/v2"
)

// Baidu compares names as plain text, so 10 comes before 2, and its documentation leaves episode order to
// the app. The two name orders therefore read a folder of up to playerNamedRows entries whole and sort it
// here. A larger folder keeps Baidu's own order, one page to a request.
const (
	playerBatchRows = 1000
	playerNamedRows = 5000
)

// playerRows is one request of Baidu's own list.
func (d *BaiduNetdisk) playerRows(ctx context.Context, folder string, start int64, limit int, field string, desc bool) ([]File, error) {
	params := map[string]string{"method": "list", "dir": folder, "start": strconv.FormatInt(start, 10), "limit": strconv.Itoa(limit), "order": field, "desc": "0", "web": "web"}
	if desc {
		params["desc"] = "1"
	}
	var resp ListResp
	_, err := d.request("https://pan.baidu.com/rest/2.0/xpan/file", http.MethodGet, func(r *resty.Request) { r.SetContext(ctx).SetQueryParams(params) }, &resp)
	if err != nil {
		return nil, err
	}
	if resp.Errno != 0 || len(resp.List) > limit {
		return nil, errors.New("invalid Baidu directory response")
	}
	return resp.List, nil
}

// playerFolderRows reads the folder whole, or finds that it is too large for that.
func (d *BaiduNetdisk) playerFolderRows(ctx context.Context, folder string) ([]model.Obj, bool, error) {
	var objects []model.Obj
	for start := int64(0); ; start += playerBatchRows {
		if err := ctx.Err(); err != nil {
			return nil, false, err
		}
		if start == playerBatchRows {
			// Ask once whether the limit is passed, rather than read up to it for nothing. An answer
			// that fails settles nothing: the count below still does.
			if rest, err := d.playerRows(ctx, folder, playerNamedRows, 1, "name", false); err == nil && len(rest) > 0 {
				return nil, false, nil
			}
		}
		rows, err := d.playerRows(ctx, folder, start, playerBatchRows, "name", false)
		if err != nil {
			return nil, false, err
		}
		if start+int64(len(rows)) > playerNamedRows {
			return nil, false, nil
		}
		for _, file := range rows {
			objects = append(objects, fileToObj(file))
		}
		if len(rows) < playerBatchRows {
			return objects, true, nil
		}
	}
}

func (d *BaiduNetdisk) PlayerFolder(_ context.Context, remote, id string) (model.Obj, error) {
	if !strings.HasPrefix(remote, "/") || path.Clean(remote) != remote || strings.ContainsAny(remote, "\x00\\") {
		return nil, errors.New("invalid directory path")
	}
	full := path.Join("/", d.RootFolderPath, remote)
	if id == "" {
		id = full
	}
	return &model.Object{ID: id, Path: full, Name: path.Base(full), IsFolder: true}, nil
}

func (d *BaiduNetdisk) PlayerPage(ctx context.Context, dir model.Obj, cursor, order string) ([]model.Obj, string, int64, error) {
	return d.PlayerPageSized(ctx, dir, cursor, order, 48)
}

func (d *BaiduNetdisk) PlayerPageSized(ctx context.Context, dir model.Obj, cursor, order string, pageSize int) ([]model.Obj, string, int64, error) {
	if pageSize < 1 || pageSize > 1000 {
		return nil, "", 0, errors.New("invalid directory page size")
	}
	if err := ctx.Err(); err != nil {
		return nil, "", 0, err
	}
	start := int64(0)
	if cursor != "" {
		n, err := strconv.ParseInt(cursor, 10, 64)
		if err != nil || n < 0 || n > 2147483647-int64(pageSize) {
			return nil, "", 0, errors.New("invalid directory cursor")
		}
		start = n
	}
	field, desc := d.OrderBy, d.OrderDirection == "desc"
	switch order {
	case "source":
	case "name_asc", "name_desc":
		field, desc = "name", order == "name_desc"
	case "size_asc", "size_desc":
		field, desc = "size", order == "size_desc"
	case "modified_asc", "modified_desc":
		field, desc = "time", order == "modified_desc"
	default:
		return nil, "", 0, errors.New("invalid directory sort order")
	}
	if playerorder.ByName(order) {
		names, err := playerorder.Folder(ctx, d, dir.GetPath(), func(ctx context.Context) ([]model.Obj, bool, error) {
			return d.playerFolderRows(ctx, dir.GetPath())
		})
		if err != nil {
			return nil, "", 0, err
		}
		if names != nil {
			return names.Page(start, pageSize, desc)
		}
	}
	rows, err := d.playerRows(ctx, dir.GetPath(), start, pageSize, field, desc)
	if err != nil {
		return nil, "", 0, err
	}
	objects := make([]model.Obj, 0, len(rows))
	for _, file := range rows {
		objects = append(objects, fileToObj(file))
	}
	next := start + int64(len(rows))
	if len(rows) == pageSize {
		return objects, strconv.FormatInt(next, 10), -1, nil
	}
	if len(objects) == 0 && start > 0 {
		return objects, "", -1, nil
	}
	return objects, "", next, nil
}

// Numeric offsets are issued by this provider; no opaque cursor replay is needed.
func (d *BaiduNetdisk) PlayerOffsetCursor(offset int) string { return strconv.Itoa(offset) }
