package _115_open

import (
	"context"
	"errors"
	"fmt"
	"html"
	"net/http"
	"path"
	"strconv"
	"strings"

	sdk "github.com/OpenListTeam/115-sdk-go"
	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"golang.org/x/text/unicode/norm"
)

// Its folder still lists a moved file by ID, so the user can pick it from a place remembered
// before the move: say it is no longer there, not that the drive failed.
var errPlaybackMoved = fmt.Errorf("playback file moved; refresh the folder: %w", errs.ObjectNotFound)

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
	if err == nil {
		playerInfoNames(info)
		if reason := playbackRejection(info, remote, id); reason != "" {
			err = errors.New("invalid playback object: " + reason)
		}
	}
	if err != nil {
		// Never fall back to Get/List or filename search, except for a name 115 cannot find
		// by path because the player spells its slash differently.
		if id == "" && playername.Replaced(remote) && (info != nil || errors.Is(err, sdk.ErrObjectNotFound)) {
			if found, e := d.playerReplacedFile(ctx, remote); e == nil {
				return d.PlayerPlaybackTarget(ctx, remote, found)
			}
		}
		return nil, err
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
			return nil, errPlaybackMoved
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

// playerReplacedFile finds the ID behind a path with a stand-in slash: 115 resolves the part before
// the first such name, and the rest is looked up folder by folder.
func (d *Open115) playerReplacedFile(ctx context.Context, remote string) (string, error) {
	names := strings.Split(strings.TrimPrefix(remote, "/"), "/")
	plain := 0
	for !playername.Replaced(names[plain]) {
		plain++
	}
	current := model.Obj(&Obj{Fid: d.GetRootId(), Fc: "0"})
	if plain > 0 {
		if err := d.WaitLimit(ctx); err != nil {
			return "", err
		}
		info, err := d.client.GetFolderInfoByPath(ctx, path.Join(d.parentPath, "/"+strings.Join(names[:plain], "/")))
		if err != nil {
			return "", err
		}
		if info.FileID == "" || info.FileCategory != "0" {
			return "", errNoCloudChild
		}
		current = &Obj{Fid: info.FileID, Fc: "0"}
	}
	for _, name := range names[plain:] {
		var err error
		if current, err = d.PlayerLookupChild(ctx, current, name); err != nil {
			return "", err
		}
	}
	if current.IsDir() || current.GetID() == "" {
		return "", errNoCloudChild
	}
	return current.GetID(), nil
}

// playerInfoNames spells an object's own name and its folders' the way the player lists them.
func playerInfoNames(info *sdk.GetFolderInfoResp) {
	info.FileName = playername.Safe(info.FileName)
	for i := range info.Paths {
		info.Paths[i].FileName = playername.Safe(info.Paths[i].FileName)
	}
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

// playerNoLink: 115 answered the request for a download address without a refusal and without an address
// (FZK358S4, KHZDVR26). The shape is a count and yes or no, so a log can say more than "no address".
type playerNoLink struct{ shape string }

func (e *playerNoLink) Error() string     { return "115 gave no download address" }
func (e *playerNoLink) LinkShape() string { return e.shape }

func playerLinkShape(resp sdk.DownURLResp, id string, size int64) string {
	yes := func(ok bool, a, b string) string {
		if ok {
			return a
		}
		return b
	}
	own, ok := resp[id]
	shape := "entries=" + strconv.Itoa(min(len(resp), 9999)) + " own=" + yes(ok, "yes", "no")
	if ok {
		shape += " url=empty size=" + yes(own.FileSize == size, "same", yes(own.FileSize == 0, "zero", "other")) +
			" name=" + yes(own.FileName != "", "yes", "no") + " code=" + yes(own.PickCode != "", "yes", "no")
	}
	return shape
}

// PlayerLink is Link, except that an answer without an address says what it looked like.
func (d *Open115) PlayerLink(ctx context.Context, file model.Obj, args model.LinkArgs) (*model.Link, error) {
	obj, ok := file.(*Obj)
	if !ok {
		return d.Link(ctx, file, args)
	}
	if err := d.WaitLimit(ctx); err != nil {
		return nil, err
	}
	ua := args.Header.Get("User-Agent")
	if ua == "" {
		ua = base.UserAgent
	}
	resp, err := d.client.DownURL(ctx, obj.Pc, ua)
	if err != nil {
		return nil, err
	}
	address := resp[obj.GetID()].URL.URL
	if address == "" {
		return nil, &playerNoLink{playerLinkShape(resp, obj.GetID(), obj.GetSize())}
	}
	return &model.Link{URL: address, Header: http.Header{"User-Agent": []string{ua}}}, nil
}
