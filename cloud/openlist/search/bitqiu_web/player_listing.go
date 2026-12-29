// SPDX-License-Identifier: AGPL-3.0-only
// Adapted 2026-12-14 from AlistGo/alist v3.68.0 drivers/bitqiu
// (okatu-loli and contributors). Add player paging and identity checks.
package bitqiu

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"
	"unicode"

	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/drivers/playerorder"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

const listURL = "/apiToken/cfi/fs/resources/pages"

type resource struct {
	ResourceID, ResourceUID, ParentID, Name string
	ResourceType                            int
	Size                                    json.Number
	CreateTime, UpdateTime                  string
}

func validID(s string) bool {
	return s != "" && len(s) <= 256 && !strings.ContainsAny(s, "/\\,") && strings.IndexFunc(s, unicode.IsControl) < 0
}

func (r resource) object(dir model.Obj) (*model.Object, error) {
	id := r.ResourceID
	if id == "" {
		id = r.ResourceUID
	}
	r.Name = playername.Safe(r.Name)
	if !validID(id) || id == dir.GetID() || (r.ParentID != "" && r.ParentID != dir.GetID()) ||
		r.Name == "" || r.Name == "." || r.Name == ".." || len(r.Name) > 1024 ||
		strings.IndexFunc(r.Name, unicode.IsControl) >= 0 {
		return nil, ErrReply
	}
	obj := &model.Object{ID: id, Name: r.Name, Path: path.Join(dir.GetPath(), r.Name), IsFolder: r.ResourceType == 1}
	if !obj.IsFolder && r.Size != "" {
		size, err := r.Size.Int64()
		if err != nil || size < 0 {
			return nil, ErrReply
		}
		obj.Size = size
	}
	obj.Modified, _ = time.ParseInLocation(time.DateTime, r.UpdateTime, time.Local)
	obj.Ctime, _ = time.ParseInLocation(time.DateTime, r.CreateTime, time.Local)
	return obj, nil
}

func (d *BitQiu) PlayerPage(ctx context.Context, dir model.Obj, cursor, order string) ([]model.Obj, string, int64, error) {
	return d.PlayerPageSized(ctx, dir, cursor, order, 48)
}

// The list comes in order of change. Up to this many entries are read whole, a hundred to
// a request, to list a folder by name.
const playerNamedRows = 1000

func (d *BitQiu) PlayerPageSized(ctx context.Context, dir model.Obj, cursor, order string, limit int) ([]model.Obj, string, int64, error) {
	if playerorder.ByName(order) && dir != nil && limit >= 1 && limit <= 100 {
		return playerorder.Cursor(ctx, d, dir.GetID(), cursor, order, limit, 100, playerNamedRows, func(ctx context.Context, cursor string, limit int) ([]model.Obj, string, int64, error) {
			return d.PlayerPageSized(ctx, dir, cursor, "source", limit)
		})
	}
	page := 1
	if cursor != "" {
		var err error
		page, err = strconv.Atoi(cursor)
		if err != nil || page < 2 || page > 1000000 {
			return nil, "", 0, errors.New("invalid bitqiu cursor")
		}
	}
	if dir == nil || !dir.IsDir() || !validID(dir.GetID()) || order != "source" || limit < 1 || limit > 100 {
		return nil, "", 0, errors.New("invalid bitqiu page")
	}
	form := url.Values{
		"parentId": {dir.GetID()}, "limit": {strconv.Itoa(limit)}, "orderType": {"updateTime"},
		"desc": {"0"}, "model": {"1"}, "currentPage": {strconv.Itoa(page)}, "page": {strconv.Itoa(page)},
	}
	var result struct {
		CurrentPage int
		TotalCount  *int64
		Data        []resource
		HasNext     bool
	}
	if err := d.request(ctx, "list", listURL, form, &result); err != nil {
		return nil, "", 0, err
	}
	if result.CurrentPage != 0 && result.CurrentPage != page || len(result.Data) > limit ||
		(result.HasNext && len(result.Data) == 0) || (result.Data == nil && (result.TotalCount == nil || *result.TotalCount != 0)) {
		return nil, "", 0, invalidData("list", ErrReply)
	}
	total := int64(-1)
	if result.TotalCount != nil {
		total = *result.TotalCount
		if total < int64(len(result.Data)) || (page == 1 && !result.HasNext && total != int64(len(result.Data))) {
			return nil, "", 0, invalidData("list", ErrReply)
		}
	}
	rows := make([]model.Obj, 0, len(result.Data))
	seen := make(map[string]bool, len(result.Data))
	for _, r := range result.Data {
		obj, err := r.object(dir)
		if err != nil || seen[obj.ID] {
			return nil, "", 0, invalidData("list", ErrReply)
		}
		seen[obj.ID] = true
		rows = append(rows, obj)
	}
	next := ""
	if result.HasNext {
		next = strconv.Itoa(page + 1)
	}
	return rows, next, total, nil
}

func (d *BitQiu) List(ctx context.Context, dir model.Obj, _ model.ListArgs) ([]model.Obj, error) {
	var rows []model.Obj
	cursor := ""
	seen := map[string]bool{}
	for i := 0; i < 200; i++ {
		page, next, _, err := d.PlayerPage(ctx, dir, cursor, "source")
		if err != nil {
			return nil, err
		}
		for _, obj := range page {
			if seen[obj.GetID()] {
				return nil, invalidData("list", ErrReply)
			}
			seen[obj.GetID()] = true
		}
		rows = append(rows, page...)
		if next == "" {
			return rows, nil
		}
		cursor = next
	}
	return nil, errors.New("bitqiu directory scan limit exceeded")
}
