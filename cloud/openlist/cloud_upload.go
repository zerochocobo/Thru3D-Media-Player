package cloudcore

import (
	"context"
	"errors"
	"io"
	"mime"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/OpenListTeam/OpenList/v4/drivers/webdav"
	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
	"github.com/OpenListTeam/OpenList/v4/internal/stream"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils"
	"github.com/gin-gonic/gin"
)

type UploadProgress interface{ Progress(percent int64) }
type uploadKey struct{}
type uploadSource struct {
	local string
	sink  UploadProgress
	mkdir bool
}

// Use the normal per-account gate. Only Android can supply the local file,
// never a JSON request or the streaming server.
func UploadLocal(key, body, local string, sink UploadProgress) (string, error) {
	return uploadRequest(key, body, uploadSource{local: local, sink: sink})
}

// CreateUploadFolder can only create one child under an already selected destination.
func CreateUploadFolder(key, body string) (string, error) {
	return uploadRequest(key, body, uploadSource{mkdir: true})
}

func uploadRequest(key, body string, src uploadSource) (string, error) {
	cloudRequestContexts.Lock()
	item, ok := cloudRequestContexts.items[key]
	cloudRequestContexts.Unlock()
	if !ok || item.context.Err() != nil {
		return "", errors.New("copy cancelled")
	}
	defer CancelRequest(key)
	ctx := context.WithValue(item.context, uploadKey{}, src)
	return requestContext(ctx, "POST", "/upload-local", body)
}

type uploadTarget struct {
	Mount, Driver, Path, FolderID, Name, Owner string
	Size, Modified                             int64
}

func uploadLocal(c *gin.Context) {
	ctx := c.Request.Context()
	src, ok := ctx.Value(uploadKey{}).(uploadSource)
	var t uploadTarget
	if !ok || c.ShouldBindJSON(&t) != nil || !safeSearchName(t.Name) || strings.IndexFunc(t.Name, unicode.IsControl) != -1 ||
		(t.Path == "/") != (t.FolderID == "") {
		cloudError(c)
		return
	}
	s, err := searchStorage(t.Mount, t.Path)
	if err != nil || s.Config().Name != t.Driver {
		cloudError(c)
		return
	}
	switch t.Driver {
	case "115 Open", "115 Client", "BaiduNetdisk", "123 Open", "AliyundriveOpen", "Onedrive", "WebDav":
	default:
		cloudError(c)
		return
	}
	if t.Owner != "" {
		private, ok := s.(hiddenCopy115)
		if !ok || t.Driver != "115 Client" {
			cloudError(c)
			return
		}
		linked, cancel, err := private.PlayerCopyContext(ctx, t.Owner)
		if err != nil {
			cloudError(c)
			return
		}
		defer cancel()
		ctx = linked
	}
	defer invalidateCloudPages(t.Mount, "/")
	defer dropCursorStorage(int(s.GetStorage().ID))
	defer op.Cache.DeleteDirectoryTree(s, "/")
	if src.mkdir {
		if strings.TrimSpace(t.Name) != t.Name || strings.HasPrefix(t.Name, ".") || len(t.Name) > 255 {
			cloudError(c)
			return
		}
		c.JSON(200, createUploadChild(ctx, s, t))
		return
	}
	if filepath.Base(src.local) != t.Name || !filepath.IsAbs(src.local) || t.Size < 1 {
		cloudError(c)
		return
	}
	local, err := filepath.EvalSymlinks(src.local)
	if err != nil || local != src.local {
		cloudError(c)
		return
	}
	f, err := os.Open(local)
	if err != nil {
		cloudError(c)
		return
	}
	defer f.Close()
	c.JSON(200, gin.H{"result": copyToCloud(ctx, s, t, f, src.sink)})
}

func createUploadChild(ctx context.Context, s driver.Driver, t uploadTarget) gin.H {
	dir, err := uploadFolder(ctx, s, t)
	if err != nil || dir == nil || !dir.IsDir() || model.ObjHasMask(dir, model.NoWrite) {
		return gin.H{"result": "folder"}
	}
	existing, err := uploadChild(ctx, s, dir, t.Name)
	if err != nil || ctx.Err() != nil {
		return gin.H{"result": "failed"}
	}
	if existing != nil {
		return gin.H{"result": "exists"}
	}
	var created model.Obj
	switch d := s.(type) {
	case *webdav.WebDav:
		err = makeDAVFolder(ctx, d, dir, t.Name)
	case driver.MkdirResult:
		created, err = d.MakeDir(ctx, dir, t.Name)
	case driver.Mkdir:
		err = d.MakeDir(ctx, dir, t.Name)
	default:
		return gin.H{"result": "failed"}
	}
	if err != nil || ctx.Err() != nil {
		return gin.H{"result": "check"}
	}
	item, err := publishedChild(ctx, s, dir, t)
	if err != nil || item == nil || !item.IsDir() || item.GetName() != t.Name || item.GetID() == "" ||
		(created != nil && created.GetID() != item.GetID()) {
		return gin.H{"result": "check"}
	}
	return gin.H{"result": "created", "folder": item.GetID()}
}

// Retain random access for native chunking without spooling another copy.
// The context check also stops cancellation during hashing.
type uploadReader struct {
	*io.SectionReader
	ctx context.Context
}

func (r uploadReader) Read(p []byte) (int, error) {
	if err := r.ctx.Err(); err != nil {
		return 0, err
	}
	return r.SectionReader.Read(p)
}
func (r uploadReader) ReadAt(p []byte, off int64) (int, error) {
	if err := r.ctx.Err(); err != nil {
		return 0, err
	}
	return r.SectionReader.ReadAt(p, off)
}

func copyToCloud(ctx context.Context, s driver.Driver, t uploadTarget, f *os.File, sink UploadProgress) string {
	unchanged := func() bool {
		info, err := f.Stat()
		return err == nil && info.Mode().IsRegular() && info.Size() == t.Size && info.ModTime().UnixMilli() == t.Modified
	}
	if !unchanged() {
		return "changed"
	}
	dir, err := uploadFolder(ctx, s, t)
	if err != nil || dir == nil || !dir.IsDir() || model.ObjHasMask(dir, model.NoWrite) {
		return "folder"
	}
	tr, _ := ctx.Value(traceKey{}).(*cloudOperation)
	existing, err := siblingBeforeUpload(ctx, s, dir, t)
	if err != nil || ctx.Err() != nil {
		tr.record("upload_precheck_failed")
		return "failed"
	}
	if existing != nil {
		return "exists"
	}
	if !unchanged() {
		return "changed"
	}
	info, err := f.Stat()
	if err != nil {
		return "changed"
	}
	mt := mime.TypeByExtension(path.Ext(t.Name))
	if mt == "" {
		mt = "application/octet-stream"
	}
	source := &model.Object{Name: t.Name, Size: t.Size, Modified: info.ModTime(), Ctime: info.ModTime()}
	file := &stream.FileStream{Ctx: ctx, Obj: source,
		Reader: uploadReader{io.NewSectionReader(f, 0, t.Size), ctx}, Mimetype: mt}
	defer file.Close()
	var mu sync.Mutex
	var last int64
	var update model.UpdateProgress = func(value float64) {
		mu.Lock()
		defer mu.Unlock()
		n := min(int64(value), 99)
		if n > last && sink != nil {
			last = n
			sink.Progress(n)
		}
	}
	if player115Driver(t.Driver) {
		// Supply the digest the 115 driver would otherwise compute itself. This
		// keeps its progress mapping and lets us verify fresh directory metadata.
		_, digest, err := stream.CacheFullAndHash(file, &update, utils.SHA1)
		if err != nil || ctx.Err() != nil || !unchanged() {
			tr.record("upload_hash_failed")
			return "failed"
		}
		source.HashInfo = utils.NewHashInfo(utils.SHA1, digest)
	}
	// Never use op.Put: its overwrite path may remove a pre-existing object.
	var created model.Obj
	switch d := s.(type) {
	case *webdav.WebDav:
		err = putDAV(ctx, d, dir, file, update)
	case driver.PutResult:
		created, err = d.Put(ctx, dir, file, update)
	case driver.Put:
		err = d.Put(ctx, dir, file, update)
	default:
		return "failed"
	}
	if err != nil || ctx.Err() != nil || !unchanged() {
		tr.record("upload_write_unconfirmed" + uploadRefusal(ctx, err))
		return "check"
	}
	// Even a successful response may refer to an automatically renamed copy.
	item, err := publishedChild(ctx, s, dir, t)
	if err != nil || item == nil || ctx.Err() != nil {
		tr.record("upload_lookup_unconfirmed")
		return "check"
	}
	if item.GetName() != t.Name || item.IsDir() || item.GetSize() != t.Size || !unchanged() ||
		(created != nil && created.GetID() != "" && created.GetID() != item.GetID()) {
		tr.record("upload_metadata_mismatch")
		return "check"
	}
	if player115Driver(t.Driver) {
		if digest := item.GetHash().GetHash(utils.SHA1); digest != "" && !strings.EqualFold(digest, source.GetHash().GetHash(utils.SHA1)) {
			tr.record("upload_hash_mismatch")
			return "check"
		}
	}
	tr.record("upload_verified")
	return "copied"
}

// 115's search can refuse or garble an answer while the folder itself reads normally. Nothing is
// written on a guess: the whole folder is read, up to 1,000 rows, before its name counts as free.
func siblingBeforeUpload(ctx context.Context, s driver.Driver, dir model.Obj, t uploadTarget) (model.Obj, error) {
	item, err := uploadChild(ctx, s, dir, t.Name)
	_, private := dir.(*privateCopyFolder)
	list, ok := s.(sizedCloudDriver)
	if err == nil || !ok || private || !player115Driver(t.Driver) || errors.Is(err, errUploadFolder) || ctx.Err() != nil {
		return item, err
	}
	tr, _ := ctx.Value(traceKey{}).(*cloudOperation)
	tr.record("upload_precheck_directory")
	seen := map[string]bool{}
	for count := int64(-1); ; {
		offset := int64(len(seen))
		rows, total, e := list.PlayerListPageSized(ctx, dir, offset, "name_asc", 200)
		if e != nil {
			return nil, e
		}
		if total < 0 || total > 1000 || count >= 0 && total != count {
			return nil, err
		}
		count = total
		for _, row := range rows {
			if row.GetID() == "" || seen[row.GetID()] {
				return nil, err
			}
			seen[row.GetID()] = true
			if strings.EqualFold(row.GetName(), t.Name) {
				return row, ctx.Err()
			}
		}
		if int64(len(seen)) == count {
			return nil, ctx.Err()
		}
		if len(rows) == 0 || int64(len(seen)) > count {
			return nil, err
		}
	}
}

// 115 search can lag behind a successful write. Read the selected directory
// directly, bypassing cached pages. Never repeat Put/MakeDir or resolve a
// duplicate by picking one of the candidates.
func publishedChild(ctx context.Context, s driver.Driver, dir model.Obj, t uploadTarget) (model.Obj, error) {
	item, err := uploadChild(ctx, s, dir, t.Name)
	if !player115Driver(t.Driver) || item != nil || errors.Is(err, errUploadFolder) || ctx.Err() != nil {
		return item, err
	}
	if _, private := dir.(*privateCopyFolder); private {
		// Never retry through a public listing or repeat the write.
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-time.After(time.Second):
		}
		return uploadChild(ctx, s, dir, t.Name)
	}
	list, ok := s.(sizedCloudDriver)
	if !ok {
		return nil, err
	}
	tr, _ := ctx.Value(traceKey{}).(*cloudOperation)
	for attempt := 0; attempt < 2; attempt++ {
		if attempt > 0 {
			select {
			case <-ctx.Done():
				return nil, ctx.Err()
			case <-time.After(time.Second):
			}
		}
		tr.record("upload_verify_directory")
		rows, _, e := list.PlayerListPageSized(ctx, dir, 0, "mixed_modified_desc", 200)
		if e != nil {
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			continue
		}
		item, err = uploadMatch(rows, t.Name)
		if err != nil {
			return nil, err
		}
		if item == nil {
			continue
		}
		if item.GetID() == "" {
			return nil, errUploadFolder
		}
		if child, ok := item.(interface{ PlayerParentID() string }); ok && child.PlayerParentID() != "" && child.PlayerParentID() != dir.GetID() {
			return nil, errUploadFolder
		}
		return item, ctx.Err()
	}
	return nil, errUploadFolder
}

var errUploadFolder = errors.New("destination changed")

// The private picker bypasses shared directory caches and the search index,
// which can omit hidden siblings. Validate both ID and path before a write
// and again on readback, including when creating a new destination.
type privateCopyFolder struct {
	model.Object
	source hiddenCopy115
	target uploadTarget
}

func (dir *privateCopyFolder) child(ctx context.Context, name string) (model.Obj, error) {
	t := dir.target
	var found model.Obj
	var count int64 = -1
	for offset := int64(0); ; {
		rows, total, err := dir.source.PlayerCopyPage(ctx, t.Owner, t.Path, t.FolderID, offset)
		if err != nil {
			return nil, err
		}
		if count >= 0 && count != total {
			return nil, errUploadFolder
		}
		count = total
		item, err := uploadMatch(rows, name)
		if err != nil || (item != nil && found != nil) {
			return nil, errUploadFolder
		}
		if item != nil {
			found = item
		}
		offset += int64(len(rows))
		if offset == total {
			return found, ctx.Err()
		}
		if len(rows) == 0 || offset > total {
			return nil, errUploadFolder
		}
	}
}

func uploadFolder(ctx context.Context, s driver.Driver, t uploadTarget) (model.Obj, error) {
	if t.Owner != "" {
		source, ok := s.(hiddenCopy115)
		if !ok || t.Driver != "115 Client" {
			return nil, errUploadFolder
		}
		id := t.FolderID
		if t.Path == "/" {
			id = "0"
		}
		return &privateCopyFolder{Object: model.Object{ID: id, Name: path.Base(t.Path), IsFolder: true}, source: source, target: t}, ctx.Err()
	}
	if native, ok := s.(cloudNativeMatches); ok {
		return freshMatchParent(ctx, native, t.Mount, t.Path, t.FolderID)
	}
	native, ok := s.(cursorCloudDriver)
	if !ok {
		return nil, errUploadFolder
	}
	var dir model.Obj
	var err error
	// Baidu's PlayerFolder uses a synthetic path. Check the actual fs_id.
	if t.Driver == "BaiduNetdisk" && t.Path != "/" {
		parent, e := native.PlayerFolder(ctx, path.Dir(t.Path), "")
		if e != nil {
			return nil, e
		}
		dir, err = uploadChild(ctx, s, parent, path.Base(t.Path))
	} else {
		dir, err = native.PlayerFolder(ctx, t.Path, "")
	}
	if err != nil || dir == nil || !dir.IsDir() || (t.Path != "/" && (t.FolderID == "" || dir.GetID() != t.FolderID || dir.GetName() != path.Base(t.Path))) {
		return nil, errUploadFolder
	}
	return dir, nil
}

func uploadChild(ctx context.Context, s driver.Driver, dir model.Obj, name string) (model.Obj, error) {
	if private, ok := dir.(*privateCopyFolder); ok {
		return private.child(ctx, name)
	}
	if native, ok := s.(cloudNativeMatches); ok {
		items, err := native.PlayerMatches(ctx, dir, name)
		if err != nil {
			return nil, err
		}
		return uploadMatch(items, name)
	}
	if reset, ok := s.(interface{ PlayerForget(string) }); ok {
		reset.PlayerForget(dir.GetPath())
	}
	native, ok := s.(sizedCursorCloudDriver)
	if !ok {
		return nil, errUploadFolder
	}
	cursor := ""
	seen := map[string]bool{}
	for len(seen) < 200 && !seen[cursor] {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		seen[cursor] = true
		items, next, _, err := native.PlayerPageSized(ctx, dir, cursor, "source", 100)
		if err != nil {
			return nil, err
		}
		found, err := uploadMatch(items, name)
		if found != nil || err != nil || next == "" {
			return found, err
		}
		cursor = next
	}
	return nil, errUploadFolder
}

func uploadMatch(items []model.Obj, name string) (model.Obj, error) {
	var found model.Obj
	for _, item := range items {
		if strings.EqualFold(item.GetName(), name) {
			if found != nil {
				return nil, errUploadFolder
			}
			found = item
		}
	}
	return found, nil
}

var uploadCode = regexp.MustCompile(`"(?:errno|errNo|code|statuscode)"\s*:\s*"?(-?[0-9]{1,12})\b`)
var uploadStorage = regexp.MustCompile(`StatusCode=([0-9]{3}), ErrorCode=([A-Za-z]{2,48})\b`)

// uploadRefusal says why a write failed (CNPJTCDG: a subtitle 115 did not take, twice, with no cause on
// record): the kind of error, the provider's own number and its storage's code word. Never the text, which
// can hold names and addresses.
func uploadRefusal(ctx context.Context, err error) string {
	if ctx.Err() != nil {
		return " error=canceled"
	}
	if err == nil {
		return " error=source_changed"
	}
	label := " error=" + readErrorClass(err)
	text := err.Error()
	for _, known := range [][2]string{{"sig invalid", "sig_invalid"}, {"upload reach the limit", "too_large"},
		{"user not login", "not_login"}, {"bad cookie", "bad_cookie"}, {"wrong parameters", "wrong_params"},
		{"upload failed", "upload_failed"}, {"unexpected error", "unexpected"}} {
		if strings.Contains(text, known[0]) {
			label += " kind=" + known[1]
			break
		}
	}
	if code, ok := providerCode(err); ok {
		label += " code=" + strconv.FormatInt(code, 10)
	} else if m := uploadCode.FindStringSubmatch(text); m != nil {
		label += " code=" + m[1]
	}
	if m := uploadStorage.FindStringSubmatch(text); m != nil {
		label += " storage=" + m[1] + "/" + m[2]
	}
	return label
}
