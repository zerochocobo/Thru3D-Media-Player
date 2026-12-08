package _115_open

import (
	"context"
	"errors"
	"html"
	"path"
	"strconv"
	"strings"

	sdk "github.com/OpenListTeam/115-sdk-go"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"golang.org/x/text/unicode/norm"
)

// Playback needs one file's identity, size and pick code. A missing timestamp is
// not a reason to enumerate a directory. Writes keep PlayerVerifyTarget instead.
func (d *Open115) PlayerPlaybackTarget(ctx context.Context, remote, id string) (model.Obj, error) {
	if remote == "/" || !strings.HasPrefix(remote, "/") || path.Clean(remote) != remote || strings.ContainsAny(remote, "\x00\\") {
		return nil, errors.New("invalid playback path")
	}
	if err := d.WaitLimit(ctx); err != nil {
		return nil, err
	}
	var info *sdk.GetFolderInfoResp
	var err error
	if id != "" {
		if len(id) > 128 || id[0] == '0' || strings.Trim(id, "0123456789") != "" {
			return nil, errors.New("invalid playback identity")
		}
		info, err = d.client.GetFolderInfo(ctx, id)
	} else {
		info, err = d.client.GetFolderInfoByPath(ctx, path.Join(d.parentPath, remote))
	}
	if err != nil {
		return nil, err // Never fall back to Get/List or filename search.
	}
	if reason := playbackRejection(info, remote, id); reason != "" {
		return nil, errors.New("invalid playback object: " + reason)
	}
	// The same file under the name it was opened by: the listing and this lookup
	// do not always spell a name alike, and callers compare it with their own.
	name := path.Base(remote)
	if last := len(info.Paths) - 1; last >= 0 && info.Paths[last].FileID == info.FileID {
		info.Paths[last].FileName = name
	}
	info.FileName = name
	// An ID can have moved since browsing. Verify its authoritative mount-relative
	// path. Path lookup itself is scoped by parentPath; verify returned paths too.
	if id != "" || len(info.Paths) > 0 {
		actual, e := d.playerInfoPath(info)
		if e != nil || !samePlaybackName(actual, remote) {
			return nil, errors.New("playback file moved; refresh the folder")
		}
	}
	obj, err := playerLookupObjects(info.FileID, info.FileName, strconv.FormatInt(info.SizeByte, 10), info.FileCategory, info.PickCode, info.UTime)
	if err != nil {
		return nil, err
	}
	parent := len(info.Paths) - 1
	if parent >= 0 && info.Paths[parent].FileID == info.FileID {
		parent--
	}
	if parent >= 0 {
		obj.(*Obj).Pid = info.Paths[parent].FileID
	}
	return obj, nil
}

// playbackRejection names what keeps this object from playing, as a fixed label for
// diagnostics, never the name or ID itself. An object opened by its ID is the file
// whatever 115 calls it now; one found by path must still answer to that name.
func playbackRejection(info *sdk.GetFolderInfoResp, remote, id string) string {
	switch {
	case info.FileID == "" && info.FileName == "" && info.PickCode == "":
		return "empty"
	case info.FileID == "":
		return "no_id"
	case id != "" && info.FileID != id:
		return "other_id"
	case info.FileCategory == "0":
		return "folder"
	case info.SizeByte <= 0:
		return "no_size"
	case info.PickCode == "":
		return "no_pick_code"
	case id == "" && !samePlaybackName(info.FileName, path.Base(remote)):
		return "other_name"
	}
	return ""
}

// HTML entities and Unicode composition are spelling, not a different file.
func samePlaybackName(a, b string) bool {
	return a == b || norm.NFC.String(html.UnescapeString(a)) == norm.NFC.String(html.UnescapeString(b))
}

func (o *Obj) PlayerParentID() string { return o.Pid }
