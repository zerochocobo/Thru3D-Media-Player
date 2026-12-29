// SPDX-License-Identifier: AGPL-3.0-only
// Adapted 2026-12-14 from OpenList v4.2.6 drivers/139 and the player's PikPak adapter.
package _139

import (
	"context"
	"errors"
	"net/url"
	"path"
	"strings"
	"time"

	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/drivers/playerorder"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

const playerPageSize = 100

func playerSegment(s string) bool {
	return s != "" && s != "." && s != ".." && len(s) <= 1024 && !strings.ContainsAny(s, "/\\\x00\r\n")
}
func playerPath(s string) bool {
	return strings.HasPrefix(s, "/") && path.Clean(s) == s && !strings.ContainsAny(s, "\\\x00\r\n")
}
func playerCursor(s string) bool { return len(s) <= 16384 && !strings.ContainsAny(s, "\x00\r\n") }

func (d *PlayerMobile139) PlayerPage(ctx context.Context, dir model.Obj, cursor, order string) ([]model.Obj, string, int64, error) {
	return d.PlayerPageSized(ctx, dir, cursor, order, playerPageSize)
}

// The list comes newest change first. Up to this many entries are read whole, a hundred to
// a request, to list a folder by name.
const playerNamedRows = 1000

func (d *PlayerMobile139) PlayerPageSized(ctx context.Context, dir model.Obj, cursor, order string, size int) ([]model.Obj, string, int64, error) {
	if size < 1 || size > playerPageSize || order != "source" && !playerorder.ByName(order) || !playerCursor(cursor) || dir == nil || !dir.IsDir() ||
		dir.GetID() != "/" && !playerSegment(dir.GetID()) {
		return nil, "", 0, errors.New("unsupported mobile139 page")
	}
	if playerorder.ByName(order) {
		return playerorder.Cursor(ctx, d, dir.GetID(), cursor, order, size, playerPageSize, playerNamedRows, func(ctx context.Context, cursor string, size int) ([]model.Obj, string, int64, error) {
			return d.PlayerPageSized(ctx, dir, cursor, "source", size)
		})
	}
	var reply PersonalListResp
	err := d.fileRequest(ctx, "/file/list", map[string]any{
		"imageThumbnailStyleList": []string{"Small", "Large"},
		"orderBy":                 "updated_at", "orderDirection": "DESC",
		"pageInfo":     map[string]any{"pageCursor": cursor, "pageSize": size},
		"parentFileId": dir.GetID(),
	}, &reply.Data)
	if err != nil {
		return nil, "", 0, err
	}
	next := reply.Data.NextPageCursor
	// Only an actual items array proves we read a directory. A successful
	// envelope with unrelated data must not commit an empty account.
	if reply.Data.Items == nil || len(reply.Data.Items) > size || !playerCursor(next) || next != "" && next == cursor {
		return nil, "", 0, errors.New("invalid mobile139 page")
	}
	seen := make(map[string]bool)
	rows := make([]model.Obj, 0, len(reply.Data.Items))
	for _, item := range reply.Data.Items {
		if !playerSegment(item.FileId) || seen[item.FileId] || item.FileId == dir.GetID() {
			return nil, "", 0, errors.New("invalid mobile139 file identity")
		}
		seen[item.FileId] = true
		item.Name = playername.Safe(item.Name)
		if !playerSegment(item.Name) {
			continue
		}
		folder := item.Type == "folder"
		if folder {
			item.Size = 0
		}
		if item.Size < 0 {
			return nil, "", 0, errPlayerReply
		}
		modified, _ := time.Parse(time.RFC3339Nano, item.UpdatedAt)
		created, _ := time.Parse(time.RFC3339Nano, item.CreatedAt)
		rows = append(rows, &model.Object{ID: item.FileId, Name: item.Name, Size: item.Size, IsFolder: folder, Modified: modified, Ctime: created})
	}
	return rows, next, -1, nil
}

func (d *PlayerMobile139) PlayerFolder(ctx context.Context, remote, id string) (model.Obj, error) {
	if !playerPath(remote) {
		return nil, errors.New("invalid directory path")
	}
	if remote == "/" {
		return &model.Object{ID: "/", Name: "/", IsFolder: true}, nil
	}
	if id != "" {
		if !playerSegment(id) {
			return nil, errors.New("invalid mobile139 folder")
		}
		return &model.Object{ID: id, Name: path.Base(remote), Path: remote, IsFolder: true}, nil
	}
	obj, err := d.Get(ctx, remote)
	if err != nil {
		return nil, err
	}
	if !obj.IsDir() {
		return nil, errs.ObjectNotFound
	}
	return obj, nil
}

// Walk only on a cache miss. A cold path must have one unambiguous match at
// each level. The page budget covers the entire lookup, including ancestors.
func (d *PlayerMobile139) Get(ctx context.Context, remote string) (model.Obj, error) {
	if !playerPath(remote) {
		return nil, errors.New("invalid mobile139 path")
	}
	var obj model.Obj = &model.Object{ID: "/", Name: "/", IsFolder: true}
	if remote == "/" {
		return obj, nil
	}
	budget := 200
	for _, name := range strings.Split(remote[1:], "/") {
		if !obj.IsDir() || !playerSegment(name) {
			return nil, errs.ObjectNotFound
		}
		var found model.Obj
		err := d.scan(ctx, obj, &budget, func(row model.Obj) error {
			if row.GetName() == name {
				if found != nil {
					return errors.New("ambiguous archive source")
				}
				found = row
			}
			return nil
		})
		if err != nil {
			return nil, err
		}
		if found == nil {
			return nil, errs.ObjectNotFound
		}
		obj = found
	}
	return obj, nil
}

func (d *PlayerMobile139) List(ctx context.Context, dir model.Obj, _ model.ListArgs) ([]model.Obj, error) {
	budget := 200
	var rows []model.Obj
	err := d.scan(ctx, dir, &budget, func(row model.Obj) error { rows = append(rows, row); return nil })
	if err != nil {
		return nil, err
	}
	return rows, nil
}

func (d *PlayerMobile139) scan(ctx context.Context, dir model.Obj, budget *int, visit func(model.Obj) error) error {
	cursor := ""
	seen := map[string]bool{}
	for *budget > 0 {
		*budget--
		rows, next, _, err := d.PlayerPage(ctx, dir, cursor, "source")
		if err != nil {
			return err
		}
		for _, row := range rows {
			if err := visit(row); err != nil {
				return err
			}
		}
		if next == "" {
			return nil
		}
		if seen[next] {
			return errors.New("directory cursor cycle")
		}
		seen[next] = true
		cursor = next
	}
	return errors.New("directory location expired; reopen the cloud account")
}

func playerMediaURL(raw string) bool {
	u, err := url.Parse(raw)
	if err != nil || u.Scheme != "https" || u.User != nil || u.Port() != "" && u.Port() != "443" || u.Fragment != "" {
		return false
	}
	host := strings.ToLower(u.Hostname())
	return strings.HasSuffix(host, ".139.com") || strings.HasSuffix(host, ".10086.cn") || strings.HasSuffix(host, ".chinamobile.com")
}

func (d *PlayerMobile139) Link(ctx context.Context, file model.Obj, _ model.LinkArgs) (*model.Link, error) {
	if file == nil || file.IsDir() || !playerSegment(file.GetID()) {
		return nil, errors.New("invalid mobile139 playback file")
	}
	var reply struct {
		URL    string `json:"url"`
		CDN    string `json:"cdnUrl"`
		UseCDN bool   `json:"cdnSwitch"`
	}
	err := d.fileRequest(ctx, "/file/getDownloadUrl", map[string]string{"fileId": file.GetID()}, &reply)
	if err != nil {
		return nil, err
	}
	link := reply.URL
	if reply.UseCDN && playerMediaURL(reply.CDN) {
		link = reply.CDN
	}
	if !playerMediaURL(link) {
		return nil, errors.New("mobile139 original file unavailable")
	}
	// The signed original needs no account header. Keep the URL inside the player's proxy.
	expiry := 2 * time.Minute
	return &model.Link{URL: link, Expiration: &expiry}, nil
}
