package aliyundrive_open

import (
	"context"
	"errors"
	"net/http"
	"path"
	"strings"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/go-resty/resty/v2"
)

func (d *AliyundriveOpen) PlayerFolder(ctx context.Context, remote, id string) (model.Obj, error) {
	if !strings.HasPrefix(remote, "/") || path.Clean(remote) != remote || strings.ContainsAny(remote, "\x00\\") {
		return nil, errors.New("invalid directory path")
	}
	if remote == "/" {
		return &model.Object{ID: d.RootFolderID, Path: "/", IsFolder: true}, nil
	}
	if id != "" && !strings.ContainsAny(id, "/\\\x00") {
		return &model.Object{ID: id, Path: remote, Name: path.Base(remote), IsFolder: true}, nil
	}
	if d.RootFolderID != "root" {
		return nil, errors.New("directory location expired; open the cloud account again")
	}
	return d.playerByPath(ctx, remote, true)
}

// playerByPath asks for a path directly. A name listed with a stand-in for its slash is unknown
// to get_by_path, so that name and those below it are then looked up in their folder's pages.
func (d *AliyundriveOpen) playerByPath(ctx context.Context, remote string, folder bool) (model.Obj, error) {
	kind, missing := "file", errors.New("archive file missing")
	if folder {
		kind, missing = "folder", errors.New("cloud folder not found")
	}
	var file File
	_, err := d.request(ctx, limiterOther, "/adrive/v1.0/openFile/get_by_path", http.MethodPost, func(r *resty.Request) {
		r.SetContext(ctx).SetBody(base.Json{"drive_id": d.DriveId, "file_path": remote}).SetResult(&file)
	})
	if err == nil && (file.FileId == "" || file.Type != kind) {
		err = missing
	}
	if err == nil {
		obj := fileToObj(file)
		obj.Name = playername.Safe(obj.Name)
		obj.Path = remote
		return obj, nil
	}
	if ctx.Err() != nil || !playername.Replaced(remote) {
		return nil, err
	}
	names := strings.Split(strings.TrimPrefix(remote, "/"), "/")
	plain := 0
	for !playername.Replaced(names[plain]) {
		plain++
	}
	current, err := d.PlayerFolder(ctx, "/"+strings.Join(names[:plain], "/"), "")
	if err != nil {
		return nil, err
	}
	budget := 100
	for i := plain; i < len(names); i++ {
		var found model.Obj
		for cursor := ""; ; {
			if budget == 0 {
				return nil, errors.New("directory location expired; open the cloud account again")
			}
			budget--
			rows, next, _, err := d.PlayerPageSized(ctx, current, cursor, "source", 200)
			if err != nil {
				return nil, err
			}
			for _, row := range rows {
				if row.GetName() == names[i] && row.IsDir() == (folder || i < len(names)-1) {
					if found != nil {
						return nil, errors.New("ambiguous archive source")
					}
					found = row
				}
			}
			if next == "" {
				break
			}
			cursor = next
		}
		if found == nil {
			return nil, missing
		}
		current = found
	}
	return current, nil
}

func (d *AliyundriveOpen) PlayerPage(ctx context.Context, dir model.Obj, cursor, order string) ([]model.Obj, string, int64, error) {
	return d.PlayerPageSized(ctx, dir, cursor, order, 48)
}

func (d *AliyundriveOpen) PlayerPageSized(ctx context.Context, dir model.Obj, cursor, order string, pageSize int) ([]model.Obj, string, int64, error) {
	if pageSize < 1 || pageSize > 200 {
		return nil, "", 0, errors.New("invalid directory page size")
	}
	field, direction := d.OrderBy, d.OrderDirection
	switch order {
	case "source":
	case "name_asc", "name_desc":
		// "name" compares text, 1 10 11 2; this is the documented value for numbered files, 1 2 3 10.
		field = "name_enhanced"
	case "size_asc", "size_desc":
		field = "size"
	case "modified_asc", "modified_desc":
		field = "updated_at"
	default:
		return nil, "", 0, errors.New("invalid directory sort order")
	}
	if order != "source" {
		direction = "ASC"
		if strings.HasSuffix(order, "desc") {
			direction = "DESC"
		}
	}
	var resp Files
	_, err := d.request(ctx, limiterList, "/adrive/v1.0/openFile/list", http.MethodPost, func(r *resty.Request) {
		r.SetContext(ctx).SetBody(base.Json{"drive_id": d.DriveId, "parent_file_id": dir.GetID(), "limit": pageSize, "marker": cursor, "order_by": field, "order_direction": direction}).SetResult(&resp)
	})
	if err != nil {
		return nil, "", 0, err
	}
	if len(resp.Items) > pageSize || resp.NextMarker != "" && resp.NextMarker == cursor {
		return nil, "", 0, errors.New("invalid directory page")
	}
	objects := make([]model.Obj, 0, len(resp.Items))
	for _, file := range resp.Items {
		obj := fileToObj(file)
		obj.Name = playername.Safe(obj.Name)
		obj.Path = path.Join(dir.GetPath(), obj.GetName())
		objects = append(objects, obj)
	}
	return objects, resp.NextMarker, -1, nil
}
