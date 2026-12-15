package cloudcore

import (
	"context"
	"errors"
	"path"
	"strings"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
	"github.com/gin-gonic/gin"
)

// Exact metadata APIs only; implementations must never enumerate a directory.
// Some providers return a download address with metadata; reuse it for first IO.
type comicSourceReader interface {
	PlayerArchiveTarget(context.Context, string, string) (model.Obj, *model.Link, error)
}
type comicRecoveredSource struct {
	model.Obj
	link    *model.Link
	created time.Time
}

// A generic OpenList Link without Expiration is tied to one HTTP request's
// SyncClosers. Pin the verified object and snapshot its URL/header in our own
// lease so comic ranges never re-enter generic path/link resolution per page.
func comicSourceRoutes(router *gin.Engine) {
	router.POST("/archive-stream", func(g *gin.Context) {
		var q cloudTarget
		if g.ShouldBindJSON(&q) != nil {
			g.JSON(200, gin.H{"code": 400, "message": "Archive source is not supported", "error_detail": "archive-stream check=request"})
			return
		}
		var selected model.Obj
		get := func(ctx context.Context, storage driver.Driver, remote string) (model.Obj, error) {
			var e error
			selected, e = comicSourceObject(ctx, storage, q)
			return selected, e
		}
		location, e := comicCloudSource(g.Request.Context(), q, op.GetStorageAndActualPath, get)
		if e != nil {
			if strings.Contains(e.Error(), "sign in required") {
				g.JSON(200, gin.H{"code": 400, "message": "Sign in again.", "error_reason": "cloud_login_required"})
				return
			}
			// One fixed check name per refusal, never the driver's text (it may carry paths).
			g.JSON(200, gin.H{"code": 400, "message": "Archive source is not supported", "error_reason": "cloud_location_expired",
				"error_detail": "archive-stream check=" + comicSourceCheck(e)})
			return
		}
		g.JSON(200, gin.H{"code": 200, "data": gin.H{"stream": location, "name": selected.GetName(), "id": selected.GetID(), "size": selected.GetSize(), "modified": cloudModified(selected)}})
	})
}

func comicCloudSource(ctx context.Context, q cloudTarget,
	resolve func(string) (driver.Driver, string, error),
	get func(context.Context, driver.Driver, string) (model.Obj, error)) (string, error) {
	if !cloudMount.MatchString(q.Mount) || q.Path == "/" || !strings.HasPrefix(q.Path, "/") || path.Clean(q.Path) != q.Path || strings.ContainsAny(q.Path, "\x00\\") || q.Size < 0 {
		return "", comicSourceRefusal("path", "invalid archive source")
	}
	storage, actual, e := resolve(q.Mount + q.Path)
	if e != nil || storage == nil {
		return "", comicSourceRefusal("mount", "archive source unavailable")
	}
	if actual != q.Path || storage.GetStorage().MountPath != q.Mount {
		return "", comicSourceRefusal("mount_path", "archive source unavailable")
	}
	if storage.GetStorage().Disabled {
		return "", comicSourceRefusal("mount_disabled", "archive source unavailable")
	}
	file, e := get(ctx, storage, actual)
	if e != nil {
		return "", e
	}
	if check := comicSourceMismatch(q, file); check != "" {
		return "", comicSourceRefusal(check, "archive source changed")
	}
	location, e := boundPlaybackLeaseURL(storage, q.Mount, actual, file, true)
	if e != nil {
		return "", comicSourceRefusal("lease", e.Error())
	}
	return location, nil
}

// comicSourceCheckError names which check refused a source, for diagnostics only.
type comicSourceCheckError struct{ check, message string }

func (e *comicSourceCheckError) Error() string { return e.message }

func comicSourceRefusal(check, message string) error {
	return &comicSourceCheckError{check: check, message: message}
}

// comicSourceMismatch names the first property of the found object that does not match the request.
func comicSourceMismatch(q cloudTarget, file model.Obj) string {
	switch {
	case file == nil:
		return "missing"
	case file.IsDir():
		return "changed_folder"
	case file.GetName() != path.Base(q.Path):
		return "changed_name"
	case file.GetSize() <= 0 || (q.Size > 0 && file.GetSize() != q.Size):
		return "changed_size"
	case q.ID != "" && q.ID != q.Path && file.GetID() != "" && file.GetID() != q.ID:
		return "changed_id"
	case q.Modified > 0 && cloudModified(file) > 0 && q.Modified != cloudModified(file):
		return "changed_modified"
	}
	return ""
}

// comicSourceCheck turns a refusal into a fixed check name; other driver errors stay "lookup".
func comicSourceCheck(e error) string {
	var refused *comicSourceCheckError
	switch {
	case errors.As(e, &refused):
		return refused.check
	case errors.Is(e, context.Canceled) || errors.Is(e, context.DeadlineExceeded):
		return "cancelled"
	case errors.Is(e, errs.ObjectNotFound):
		return "missing"
	}
	// Drivers' own archive lookups report these as plain text.
	switch message := e.Error(); {
	case strings.Contains(message, "ambiguous archive source"):
		return "ambiguous"
	case strings.Contains(message, "archive location expired"):
		return "not_cached"
	case strings.Contains(message, "archive file missing"):
		return "missing"
	}
	return "lookup"
}

func comicSourceObject(ctx context.Context, storage driver.Driver, q cloudTarget) (model.Obj, error) {
	if e := ctx.Err(); e != nil {
		return nil, e
	}
	selected, err := cachedSourceObject(storage, q)
	if err != nil {
		return nil, err
	}
	if selected != nil {
		return selected, nil
	}
	if reader, ok := storage.(comicSourceReader); ok {
		if len(q.ID) > 2048 || strings.ContainsAny(q.ID, "\x00\r\n") {
			return nil, comicSourceRefusal("identity", "invalid archive identity")
		}
		id := q.ID
		if id == q.Path {
			id = ""
		}
		obj, link, err := reader.PlayerArchiveTarget(ctx, q.Path, id)
		if err != nil && id == "" && q.ResolvePath {
			// A cold video/photo open (history, nothing browsed) has only the path, and
			// ID-addressed drivers such as Quark cannot use it. Walk it from the root
			// once, as the generic proxy did. Archive pages never ask for this scan.
			if found, e := op.GetUnwrap(ctx, storage, q.Path); e == nil && !found.IsDir() && found.GetID() != "" {
				obj, link, err = reader.PlayerArchiveTarget(ctx, q.Path, found.GetID())
			}
		}
		if err != nil {
			return nil, err
		}
		if obj == nil {
			return nil, comicSourceRefusal("missing", "archive file missing")
		}
		return &comicRecoveredSource{Obj: obj, link: link, created: time.Now()}, nil
	}
	if _, ok := storage.(driver.Getter); ok {
		return op.GetUnwrap(ctx, storage, q.Path)
	}
	return nil, comicSourceRefusal("not_cached", "archive location expired; refresh the folder")
}

func cachedSourceObject(storage driver.Driver, q cloudTarget) (model.Obj, error) {
	cursorMu.Lock()
	defer cursorMu.Unlock()
	searchMu.Lock()
	defer searchMu.Unlock()
	var selected model.Obj
	accept := func(obj model.Obj) error {
		if obj.IsDir() || obj.GetName() != path.Base(q.Path) {
			return nil
		}
		if q.ID != "" && q.ID != q.Path && obj.GetID() != q.ID {
			return nil
		}
		if q.Size > 0 && obj.GetSize() != q.Size {
			return nil
		}
		if q.Modified > 0 && cloudModified(obj) > 0 && cloudModified(obj) != q.Modified {
			return nil
		}
		if selected != nil {
			// a WebDAV folder page names its objects by path while a search of that
			// folder lists them through the stock driver, without an ID. One side lacking an
			// ID is the same file told twice, as long as size and time agree.
			sameID := selected.GetID() == obj.GetID() || selected.GetID() == "" || obj.GetID() == ""
			if !sameID || selected.GetSize() != obj.GetSize() || !selected.ModTime().Equal(obj.ModTime()) {
				return comicSourceRefusal("ambiguous", "ambiguous archive source")
			}
			if selected.GetID() != "" {
				return nil // keep the object that carries the identity
			}
		}
		selected = obj
		return nil
	}
	// Retain the exact server-provided object of the visible page. Do not turn a
	// cold open into the generic Get -> full parent List fallback on big folders.
	for key, session := range cursorCloudSessions {
		base, _, _ := strings.Cut(key, "\x00")
		if base != q.Mount+path.Dir(q.Path) || session.storage != storage {
			continue
		}
		for _, page := range session.pages {
			for _, obj := range page.objects {
				if e := accept(obj); e != nil {
					return nil, e
				}
			}
		}
	}
	for _, session := range cloudSearchSessions {
		if session.Storage != storage || session.Request.Mount != q.Mount {
			continue
		}
		for token, obj := range session.Objects {
			if session.Paths[token] == q.Path {
				// Search results use mount-relative paths; path-based Link drivers
				// need their configured source root, as normal listing objects do.
				if root, ok := storage.(driver.IRootPath); ok {
					obj = comicSourcePath{Obj: obj, sourcePath: path.Join("/", root.GetRootPath(), q.Path)}
				}
				if e := accept(obj); e != nil {
					return nil, e
				}
			}
		}
	}
	return selected, nil
}

type comicSourcePath struct {
	model.Obj
	sourcePath string
}

func (f comicSourcePath) GetPath() string { return f.sourcePath }
