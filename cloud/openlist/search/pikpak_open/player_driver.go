package pikpak_open

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/OpenListTeam/OpenList/v4/drivers/playername"
	"github.com/OpenListTeam/OpenList/v4/drivers/playerorder"
	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils"
	"github.com/go-resty/resty/v2"
)

// Read-only, token-only PikPak mount through the official OAuth client. Only
// files:read is granted, so no write API exists here.
type PlayerCredential struct {
	driver.RootID
	RefreshToken string `json:"refresh_token"`
}
type PlayerPikPak struct {
	model.Storage
	PlayerCredential
	mu          sync.Mutex
	client      *resty.Client
	accessToken string
	expires     time.Time
	lastCall    time.Time
}

// One PikPak connection is throttled to about 0.4 MiB/s; ranged parts on
// parallel connections add up (8 measured at 3.2 MiB/s). The player reads two
// ranges at once, so 6 per read stays inside the process-wide limit.
const (
	linkConcurrency = 6
	linkPartSize    = 2 * utils.MB
	nativeBatch     = 100
	maxNativeBatch  = 1000
	callGap         = 250 * time.Millisecond
)

func init() { op.RegisterDriver(func() driver.Driver { return &PlayerPikPak{} }) }
func (d *PlayerPikPak) Config() driver.Config {
	return driver.Config{Name: "PikPakPlayer", LocalSort: true}
}
func (d *PlayerPikPak) GetAddition() driver.Additional { return &d.PlayerCredential }
func (d *PlayerPikPak) Init(ctx context.Context) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.RefreshToken == "" || len(d.RefreshToken) > 16384 || !playerObjectID(d.RootFolderID, true) {
		return errors.New("pikpak sign in required")
	}
	d.client = playerClientFactory()
	return d.renew(ctx)
}
func (d *PlayerPikPak) Drop(context.Context) error { return nil }

func (d *PlayerPikPak) renew(ctx context.Context) error {
	response, err := d.client.R().SetContext(ctx).
		SetFormData(map[string]string{"client_id": ClientID, "grant_type": "refresh_token", "refresh_token": d.RefreshToken}).
		Post(userBase + "/v1/auth/token")
	if err != nil {
		return safeNetworkError(err)
	}
	token, err := parseToken(response)
	if err != nil {
		// A declined refresh needs a new sign-in; an unreadable reply may be a passing outage.
		if reason, declined := strings.CutPrefix(err.Error(), "pikpak sign-in declined "); declined {
			return fmt.Errorf("pikpak sign in required; refresh declined %s", reason)
		}
		return err
	}
	d.accessToken = token.AccessToken
	lifetime := time.Duration(min(max(token.ExpiresIn, 120), 86400)) * time.Second
	d.expires = time.Now().Add(lifetime - time.Minute)
	// Every refresh rotates the refresh token; the old one stops working.
	if token.RefreshToken != d.RefreshToken {
		d.RefreshToken = token.RefreshToken
		if d.Storage.ID > 0 {
			op.MustSaveDriverStorage(d)
		}
	}
	return nil
}

func (d *PlayerPikPak) pace(ctx context.Context) error {
	if wait := time.Until(d.lastCall.Add(callGap)); wait > 0 {
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-time.After(wait):
		}
	}
	d.lastCall = time.Now()
	return nil
}

type apiError struct {
	Error     string `json:"error"`
	ErrorCode int64  `json:"error_code"`
}

func (d *PlayerPikPak) request(ctx context.Context, endpoint string, query map[string]string, result any) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.client == nil {
		return errors.New("pikpak sign in required")
	}
	// A rejected refreshed token must terminate rather than refreshing again.
	for attempt := 0; attempt < 2; attempt++ {
		if time.Now().After(d.expires) {
			if err := d.renew(ctx); err != nil {
				return err
			}
		}
		if err := d.pace(ctx); err != nil {
			return err
		}
		response, err := d.client.R().SetContext(ctx).SetQueryParams(query).
			SetHeader("Authorization", "Bearer "+d.accessToken).Get(driveBase + endpoint)
		if err != nil {
			return safeNetworkError(err)
		}
		var failure apiError
		_ = json.Unmarshal(response.Body(), &failure)
		if response.StatusCode() == http.StatusOK && failure.ErrorCode == 0 && failure.Error == "" {
			if json.Unmarshal(response.Body(), result) != nil {
				return errors.New("invalid pikpak response")
			}
			return nil
		}
		switch {
		case failure.ErrorCode == 16 || failure.ErrorCode == 4121 || failure.ErrorCode == 4122 ||
			failure.Error == "unauthenticated" || response.StatusCode() == http.StatusUnauthorized:
			d.expires = time.Time{}
			continue
		case failure.Error == "file_not_found" || response.StatusCode() == http.StatusNotFound:
			return errors.New("cloud file not found")
		case failure.Error == "permission_denied" || response.StatusCode() == http.StatusForbidden:
			return errors.New("pikpak sign in required; access was withdrawn")
		case response.StatusCode() >= 500:
			return fmt.Errorf("pikpak API unavailable (HTTP %d)", response.StatusCode())
		case failure.ErrorCode != 0:
			return fmt.Errorf("pikpak API declined (%d)", failure.ErrorCode)
		}
		return fmt.Errorf("pikpak API declined (HTTP %d)", response.StatusCode())
	}
	return errors.New("pikpak sign in required; refreshed token rejected")
}

type playerFile struct {
	ID             string    `json:"id"`
	Kind           string    `json:"kind"`
	Name           string    `json:"name"`
	Size           string    `json:"size"`
	ParentID       string    `json:"parent_id"`
	Trashed        bool      `json:"trashed"`
	Phase          string    `json:"phase"`
	CreatedTime    time.Time `json:"created_time"`
	ModifiedTime   time.Time `json:"modified_time"`
	WebContentLink string    `json:"web_content_link"`
	ThumbnailLink  string    `json:"thumbnail_link"`
	Medias         []struct {
		IsOrigin bool `json:"is_origin"`
		Link     struct {
			URL string `json:"url"`
		} `json:"link"`
	} `json:"medias"`
}

func (f playerFile) folder() bool { return f.Kind == "drive#folder" }
func (f playerFile) size() int64 {
	size, err := strconv.ParseInt(f.Size, 10, 64)
	if err != nil || size < 0 {
		return 0
	}
	return size
}
func (f playerFile) object() *model.Object {
	return &model.Object{ID: f.ID, Name: f.Name, Size: f.size(), IsFolder: f.folder(), Modified: f.ModifiedTime, Ctime: f.CreatedTime}
}

// listed is the row with the address of its small picture, which only a listing brings.
func (f playerFile) listed() model.Obj {
	if f.folder() || f.ThumbnailLink == "" {
		return f.object()
	}
	return &model.ObjThumb{Object: *f.object(), Thumbnail: model.Thumbnail{Thumbnail: f.ThumbnailLink}}
}
func playerObjectID(id string, root bool) bool {
	return (root || id != "") && len(id) <= 256 && !strings.ContainsAny(id, "/\\\x00\r\n")
}
func playerName(name string) bool {
	return name != "" && name != "." && name != ".." && len(name) <= 1024 && !strings.ContainsAny(name, "/\\\x00\r\n")
}

func (d *PlayerPikPak) PlayerPage(ctx context.Context, dir model.Obj, cursor, order string) ([]model.Obj, string, int64, error) {
	return d.PlayerPageSized(ctx, dir, cursor, order, 48)
}

// PikPak pages by opaque page_token and may return more rows than a small
// limit asks for, so a native batch is read and split. The cursor keeps the
// batch's token, the offset inside it and a fingerprint of its rows.
type playerCursor struct {
	Token  string `json:"t"`
	Offset int    `json:"o"`
	Hash   string `json:"h,omitempty"`
}

func playerCursorText(value playerCursor) string {
	raw, _ := json.Marshal(value)
	return base64.RawURLEncoding.EncodeToString(raw)
}

// PikPak lists in an order of its own that follows no name. Up to this many entries are read
// whole, a batch to a request, to list a folder by name or by time.
const playerNamedRows = 1000

func (d *PlayerPikPak) PlayerPageSized(ctx context.Context, dir model.Obj, cursor, order string, size int) ([]model.Obj, string, int64, error) {
	if (playerorder.ByName(order) || playerorder.ByTime(order)) && size >= 1 && size <= 100 && playerObjectID(dir.GetID(), true) {
		return playerorder.Cursor(ctx, d, dir.GetID(), cursor, order, size, nativeBatch, playerNamedRows, func(ctx context.Context, cursor string, size int) ([]model.Obj, string, int64, error) {
			return d.PlayerPageSized(ctx, dir, cursor, "source", size)
		})
	}
	if size < 1 || size > 100 || order != "source" || len(cursor) > 16384 || !playerObjectID(dir.GetID(), true) {
		return nil, "", 0, errors.New("unsupported pikpak page")
	}
	var position playerCursor
	if cursor != "" {
		raw, err := base64.RawURLEncoding.DecodeString(cursor)
		if err != nil || json.Unmarshal(raw, &position) != nil || len(position.Token) > 8192 || position.Offset < 0 ||
			position.Offset >= maxNativeBatch || (position.Offset > 0 && len(position.Hash) != 64) {
			return nil, "", 0, errors.New("invalid pikpak cursor")
		}
	}
	var result struct {
		Files         []playerFile `json:"files"`
		NextPageToken string       `json:"next_page_token"`
	}
	err := d.request(ctx, "/drive/v1/files", map[string]string{
		"parent_id": dir.GetID(), "page_token": position.Token, "limit": strconv.Itoa(nativeBatch), "thumbnail_size": "SIZE_SMALL",
		"filters": `{"phase":{"eq":"PHASE_TYPE_COMPLETE"},"trashed":{"eq":false}}`,
	}, &result)
	if err != nil {
		return nil, "", 0, err
	}
	if len(result.Files) > maxNativeBatch || len(result.NextPageToken) > 8192 || result.NextPageToken != "" && result.NextPageToken == position.Token {
		return nil, "", 0, errors.New("invalid pikpak page")
	}
	rows := make([]model.Obj, 0, len(result.Files))
	seen := map[string]bool{}
	fingerprint := sha256.New()
	for _, file := range result.Files {
		if !playerObjectID(file.ID, false) || seen[file.ID] {
			return nil, "", 0, errors.New("invalid pikpak file identity")
		}
		seen[file.ID] = true
		file.Name = playername.Safe(file.Name)
		// Names the player cannot address as a path segment are left out.
		if !file.Trashed && playerName(file.Name) && (file.folder() || file.Kind == "drive#file") {
			rows = append(rows, file.listed())
			json.NewEncoder(fingerprint).Encode([]string{file.ID, file.Name, file.Kind})
		}
	}
	hash := hex.EncodeToString(fingerprint.Sum(nil))
	if position.Offset > 0 && (position.Hash != hash || position.Offset >= len(rows)) {
		return nil, "", 0, errors.New("directory page expired; refresh the folder")
	}
	end := min(position.Offset+size, len(rows))
	next := ""
	if end < len(rows) {
		next = playerCursorText(playerCursor{Token: position.Token, Offset: end, Hash: hash})
	} else if result.NextPageToken != "" {
		next = playerCursorText(playerCursor{Token: result.NextPageToken})
	}
	return rows[position.Offset:end], next, -1, ctx.Err()
}
func (d *PlayerPikPak) PlayerFolder(ctx context.Context, remote, id string) (model.Obj, error) {
	if !strings.HasPrefix(remote, "/") || path.Clean(remote) != remote || strings.ContainsAny(remote, "\x00\\") {
		return nil, errors.New("invalid directory path")
	}
	if remote == "/" {
		return &model.Object{ID: d.RootFolderID, Name: "/", IsFolder: true}, nil
	}
	if id != "" {
		if !playerObjectID(id, false) {
			return nil, errors.New("invalid pikpak folder")
		}
		return &model.Object{ID: id, Name: path.Base(remote), Path: remote, IsFolder: true}, nil
	}
	var folder model.Obj = &model.Object{ID: d.RootFolderID, IsFolder: true}
	budget := 200
	for _, name := range strings.Split(strings.TrimPrefix(remote, "/"), "/") {
		cursor := ""
		seen := map[string]bool{}
		var found model.Obj
		for {
			if budget == 0 {
				return nil, errors.New("directory location expired; reopen the cloud account")
			}
			budget--
			rows, next, _, err := d.PlayerPageSized(ctx, folder, cursor, "source", 100)
			if err != nil {
				return nil, err
			}
			for _, row := range rows {
				if row.IsDir() && row.GetName() == name {
					if found != nil {
						return nil, errors.New("ambiguous pikpak folder")
					}
					found = row
				}
			}
			if next == "" {
				break
			}
			if seen[next] {
				return nil, errors.New("directory cursor cycle")
			}
			seen[next] = true
			cursor = next
		}
		if found == nil {
			return nil, errors.New("cloud folder not found")
		}
		folder = found
	}
	return folder, nil
}
func (d *PlayerPikPak) List(ctx context.Context, dir model.Obj, _ model.ListArgs) ([]model.Obj, error) {
	var all []model.Obj
	cursor := ""
	seen := map[string]bool{}
	for budget := 0; budget < 200; budget++ {
		rows, next, _, err := d.PlayerPageSized(ctx, dir, cursor, "source", 100)
		if err != nil {
			return nil, err
		}
		all = append(all, rows...)
		if next == "" {
			return all, nil
		}
		if seen[next] {
			return nil, errors.New("directory cursor cycle")
		}
		seen[next] = true
		cursor = next
	}
	return nil, errors.New("pikpak directory scan limit exceeded")
}
func (d *PlayerPikPak) Link(ctx context.Context, file model.Obj, _ model.LinkArgs) (*model.Link, error) {
	if file.IsDir() || !playerObjectID(file.GetID(), false) {
		return nil, errors.New("invalid pikpak playback file")
	}
	// usage=FETCH returns the original bytes; medias may be transcodes and must
	// not replace them under an existing file-bound Range lease.
	var result playerFile
	if err := d.request(ctx, "/drive/v1/files/"+url.PathEscape(file.GetID()), map[string]string{"usage": "FETCH"}, &result); err != nil {
		return nil, err
	}
	if result.ID != file.GetID() || result.Trashed || result.folder() {
		return nil, errors.New("pikpak original file unavailable")
	}
	link := result.WebContentLink
	if link == "" {
		for _, media := range result.Medias {
			if media.IsOrigin && media.Link.URL != "" {
				link = media.Link.URL
				break
			}
		}
	}
	target, err := url.Parse(link)
	if link == "" || err != nil || target.User != nil || target.Host == "" || target.Scheme != "https" {
		return nil, errors.New("pikpak original file unavailable")
	}
	expiry := 10 * time.Minute
	return &model.Link{URL: link, Expiration: &expiry, Concurrency: linkConcurrency, PartSize: linkPartSize}, nil
}

// The shared bound-stream endpoint also serves ordinary video. Cold playback
// verifies one ID and its parent chain; it never enumerates whole directories.
func (d *PlayerPikPak) PlayerArchiveTarget(ctx context.Context, remote, id string) (model.Obj, *model.Link, error) {
	if remote == "/" || !strings.HasPrefix(remote, "/") || path.Clean(remote) != remote || strings.ContainsAny(remote, "\x00\\") || !playerObjectID(id, false) {
		return nil, nil, errors.New("invalid pikpak playback identity")
	}
	names := strings.Split(strings.TrimPrefix(remote, "/"), "/")
	if len(names) > 64 {
		return nil, nil, errors.New("pikpak path is too deep")
	}
	current := id
	var selected *playerFile
	for i := len(names) - 1; i >= 0; i-- {
		if !playerObjectID(current, false) || current == d.RootFolderID {
			return nil, nil, errors.New("pikpak playback file moved")
		}
		var object playerFile
		if err := d.request(ctx, "/drive/v1/files/"+url.PathEscape(current), nil, &object); err != nil {
			return nil, nil, err
		}
		object.Name = playername.Safe(object.Name)
		if object.ID != current || object.Name != names[i] || object.Trashed || object.folder() != (i < len(names)-1) {
			return nil, nil, errors.New("pikpak playback file moved")
		}
		if selected == nil {
			selected = &object
		}
		current = object.ParentID
	}
	if current != d.RootFolderID || selected.size() <= 0 {
		return nil, nil, errors.New("pikpak playback file changed")
	}
	return selected.object(), nil, nil
}
