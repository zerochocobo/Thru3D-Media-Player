package aliyundrive_open

import (
	"context"
	"errors"
	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/go-resty/resty/v2"
	"net/http"
	"strings"
)

func (d *AliyundriveOpen) PlayerArchiveTarget(ctx context.Context, remote, id string) (model.Obj, *model.Link, error) {
	if err := ctx.Err(); err != nil {
		return nil, nil, err
	}
	if id == "" {
		if d.RootFolderID != "root" {
			return nil, nil, errors.New("archive location expired; refresh the folder")
		}
		obj, err := d.playerByPath(ctx, remote, false)
		return obj, nil, err
	}
	if strings.ContainsAny(id, "/\\\x00") {
		return nil, nil, errors.New("invalid archive identity")
	}
	var file File
	_, err := d.request(ctx, limiterOther, "/adrive/v1.0/openFile/get", http.MethodPost, func(r *resty.Request) {
		r.SetContext(ctx).SetBody(base.Json{"drive_id": d.DriveId, "file_id": id}).SetResult(&file)
	})
	if err != nil {
		return nil, nil, err
	}
	if file.FileId == "" || file.Type != "file" || file.FileId != id {
		return nil, nil, errors.New("archive file missing")
	}
	obj := fileToObj(file)
	obj.Name = playername.Safe(obj.Name)
	obj.Path = remote
	return obj, nil, nil
}
