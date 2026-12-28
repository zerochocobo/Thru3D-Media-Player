package _115

import (
	"context"
	"errors"
	"strconv"
	"strings"

	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

func (d *Player115) PlayerSearch(ctx context.Context, dir model.Obj, query, kind, cursor string) ([]model.Obj, string, int64, bool, error) {
	d.privateMu.RLock()
	defer d.privateMu.RUnlock()
	if d.privateDirty {
		return nil, "", 0, false, privateBusy
	}
	if cursor == "" {
		cursor = "0"
	}
	offset, err := strconv.ParseInt(cursor, 10, 64)
	if err != nil || offset < 0 || offset >= 200 || dir == nil || !dir.IsDir() || strings.TrimSpace(query) == "" {
		return nil, "", 0, false, invalidRow
	}
	rows, total, _, err := d.page(ctx, dir.GetID(), offset, int(min(48, 200-offset)), "", playername.SearchText(query), kind, false)
	if err != nil {
		return nil, "", 0, false, err
	}
	next := offset + int64(len(rows))
	if next < total && next < 200 {
		return rows, strconv.FormatInt(next, 10), total, false, nil
	}
	return rows, "", total, next < total, nil
}
func (d *Player115) PlayerSearchCurrent(ctx context.Context, dir model.Obj, query string) ([]model.Obj, bool, error) {
	return d.matches(ctx, dir, query, 200)
}
func (d *Player115) PlayerMatches(ctx context.Context, dir model.Obj, query string) ([]model.Obj, error) {
	rows, capped, err := d.matches(ctx, dir, query, 10000)
	if err == nil && capped {
		return nil, errors.New("cloud path lookup exceeds search limit")
	}
	return rows, err
}

// Web search can include descendants. Never use a descendant as a direct
// sibling for rename, removal, upload verification or accompanying tracks.
func (d *Player115) matches(ctx context.Context, dir model.Obj, query string, limit int64) ([]model.Obj, bool, error) {
	if dir == nil || !dir.IsDir() || !validName(query) {
		return nil, false, invalidRow
	}
	d.privateMu.RLock()
	defer d.privateMu.RUnlock()
	if d.privateDirty {
		return nil, false, privateBusy
	}
	key := []rune(playername.SearchText(query))
	if len(key) > 128 {
		key = key[:128]
	}
	var result []model.Obj
	seen := map[string]bool{}
	for offset := int64(0); offset < limit; {
		rows, total, _, err := d.page(ctx, dir.GetID(), offset, int(min(48, limit-offset)), "", string(key), "all", false)
		if err != nil {
			return nil, false, err
		}
		for _, row := range rows {
			if seen[row.GetID()] {
				return nil, false, badRow("search_repeat")
			}
			seen[row.GetID()] = true
			if row.(*FileObj).ParentID == dir.GetID() && strings.Contains(strings.ToLower(row.GetName()), strings.ToLower(query)) {
				result = append(result, row)
			}
		}
		offset += int64(len(rows))
		if offset >= total {
			return result, false, nil
		}
	}
	return result, true, nil
}
