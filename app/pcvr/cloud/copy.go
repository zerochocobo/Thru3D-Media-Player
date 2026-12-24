package main

import (
	"context"
	"encoding/base64"
	"fmt"
	"golang.org/x/sys/windows"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strings"
	"sync"

	core "github.com/OpenListTeam/OpenList/v4/cloudcore"
)

type progressKey struct{}
type notifier func(obj)
type meter struct {
	mu   sync.Mutex
	send notifier
	done int
	last int64
}

func (m *meter) Progress(p int64) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.send != nil && p >= 0 && p <= 100 && p > m.last {
		m.last = p
		m.send(obj{"progress": p, "done": m.done})
	}
}

// Only disposable WebDAV writers have this marker. Recover an interrupted
// cleanup on the next start. Never remove an ordinary account.
const transientDAV = "Thru3D-PCVR:temporary-dav-writer-v1"

func recoverDAV() {
	rows, _ := child(call(context.Background(), "/accounts?page=1&per_page=10000", nil), "data")["content"].([]any)
	for _, item := range rows {
		r, _ := item.(obj)
		if str(r, "driver") == "WebDav" && str(r, "remark") == transientDAV && number(r, "id") > 0 {
			forget(str(r, "mount_path"), "WebDav", number(r, "id"))
		}
	}
}
func copyDAV(ctx context.Context, q obj) obj {
	u, e := url.Parse(str(q, "address"))
	if e != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" || u.User != nil || u.RawQuery != "" || u.Fragment != "" {
		return nil
	}
	a := create(ctx, "webdav", "WebDav", obj{"address": u.String(), "username": str(q, "username"), "password": str(q, "password"), "root_folder_path": "/", "vendor": "other"})
	if a == nil {
		return nil
	}
	mount := str(a, "mount")
	defer forget(mount, "WebDav", number(a, "core_id"))
	return transfer(ctx, "webdav", "WebDav", mount, q)
}

func transfer(ctx context.Context, p, driver, mount string, q obj) obj {
	switch p {
	case "115_open", "115_client", "baidu", "aliyun_open", "123_open", "onedrive", "webdav":
	default:
		return nil
	}
	remote, folder := str(q, "remote"), str(q, "folder")
	if str(q, "action") == "beside" {
		folder = "beside" // looked up below
	}
	if !validPath(remote) || (remote == "/") != (folder == "") || ctx.Err() != nil {
		return nil
	}
	owner := ""
	if p == "115_client" {
		s := session(mount)
		s.Lock()
		owner = s.owner
		blocked := s.closing || (owner != "") != (q["unlocked"] == true)
		s.Unlock()
		if blocked {
			return nil
		}
	}
	action := str(q, "action")
	if action == "beside" {
		if owner != "" {
			return nil
		}
		return beside(ctx, p, driver, mount, remote, q)
	}
	if action == "folders" {
		offset := number(q, "offset")
		if offset < 0 || offset > 2147483000 {
			return nil
		}
		if owner != "" {
			return child(call(ctx, "/hidden115", obj{"mount": mount, "owner": owner, "action": "copy_folders", "path": remote, "id": folder, "offset": offset}), "data")
		}
		page := list(ctx, p, mount, remote, obj{"folder_id": folder, "offset": offset, "page_size": 100, "refresh": offset == 0})
		if page == nil {
			return nil
		}
		dirs := []obj{}
		for _, r := range page["items"].([]obj) {
			if r["folder"] == true && str(r, "id") != "" {
				dirs = append(dirs, r)
			}
		}
		return obj{"items": dirs, "next": page["next_offset"]}
	}
	body := obj{"mount": mount, "driver": driver, "path": remote, "folderID": folder, "owner": owner}
	if action == "mkdir" {
		body["name"] = str(q, "name")
		return upload(ctx, body, "", nil)
	}
	files, ok := q["files"].([]any)
	if action != "copy" || !ok || len(files) == 0 || len(files) > 1000 {
		return nil
	}
	send, _ := ctx.Value(progressKey{}).(notifier)
	for i, f := range files {
		file, _ := f.(obj)
		local := filepath.FromSlash(str(file, "local"))
		if ctx.Err() != nil {
			return obj{"done": i, "result": "check"}
		}
		pin, info, ok := verifiedSource(local, file)
		if !ok {
			return obj{"done": i, "result": "changed"}
		}
		body["name"], body["size"], body["modified"] = info.Name(), info.Size(), info.ModTime().UnixMilli()
		result := upload(ctx, body, local, &meter{send: send, done: i, last: -1})
		windows.CloseHandle(pin)
		if str(result, "result") != "copied" {
			return obj{"done": i, "result": str(result, "result")}
		}
	}
	return obj{"done": len(files), "result": "copied"}
}

// Exactly one entry of this name in a folder, by a fresh listing.
func only(ctx context.Context, p, mount, dir, folder, name string, isFolder bool) (obj, string) {
	var found obj
	size := int64(200)
	if direct(p) {
		size = 1000
	}
	for off, pages := int64(0), 0; off >= 0; pages++ {
		if pages == 200 {
			return nil, "large"
		}
		page := list(ctx, p, mount, dir, obj{"folder_id": folder, "offset": off, "page_size": size, "refresh": off == 0})
		if page == nil {
			return nil, "failed"
		}
		for _, item := range page["items"].([]obj) {
			if str(item, "name") != name || (item["folder"] == true) != isFolder {
				continue
			}
			if found != nil {
				return nil, "moved"
			}
			found = item
		}
		off = number(page, "next_offset")
	}
	if found == nil {
		return nil, "moved"
	}
	return found, ""
}

// Subtitles go into the folder of their film. Where that is comes from the drive now, not from a page listed
// earlier, and the film has to be the one that was played. A name that is taken is never written over.
func beside(ctx context.Context, p, driver, mount, film string, q obj) obj {
	if film == "/" {
		return nil
	}
	dir, folder := path.Dir(film), ""
	if dir != "/" {
		item, why := only(ctx, p, mount, path.Dir(dir), "", path.Base(dir), true)
		if item == nil {
			return obj{"result": why}
		}
		if folder = str(item, "id"); folder == "" {
			return obj{"result": "folder"}
		}
	}
	item, why := only(ctx, p, mount, dir, folder, path.Base(film), false)
	if item == nil {
		return obj{"result": why}
	}
	if n := number(q, "size"); n > 0 && n != number(item, "size") {
		return obj{"result": "moved"}
	}
	text, e := base64.StdEncoding.DecodeString(str(q, "text"))
	if e != nil || len(text) == 0 {
		return nil
	}
	temp, e := os.MkdirTemp("", "thru3d-sub-")
	if e != nil {
		return nil
	}
	defer os.RemoveAll(temp)
	if temp, e = filepath.EvalSymlinks(temp); e != nil {
		return nil
	}
	local := filepath.Join(temp, "subtitle") // a drive takes names that Windows does not
	if os.WriteFile(local, text, 0600) != nil {
		return nil
	}
	info, e := os.Stat(local)
	if e != nil {
		return nil
	}
	return upload(ctx, obj{"mount": mount, "driver": driver, "path": dir, "folderID": folder, "owner": "", "name": str(q, "name"),
		"size": info.Size(), "modified": info.ModTime().UnixMilli()}, local, nil)
}

func fileStamp(h windows.Handle) string {
	var i windows.ByHandleFileInformation
	if windows.GetFileInformationByHandle(h, &i) != nil || i.NumberOfLinks != 1 || i.FileAttributes&(windows.FILE_ATTRIBUTE_REPARSE_POINT|windows.FILE_ATTRIBUTE_DIRECTORY|windows.FILE_ATTRIBUTE_SYSTEM|windows.FILE_ATTRIBUTE_OFFLINE) != 0 {
		return ""
	}
	return fmt.Sprintf("%08x%08x%08x%08x%08x%08x%08x", i.VolumeSerialNumber, i.FileIndexHigh, i.FileIndexLow, i.LastWriteTime.HighDateTime, i.LastWriteTime.LowDateTime, i.FileSizeHigh, i.FileSizeLow)
}
func verifiedSource(local string, file obj) (windows.Handle, os.FileInfo, bool) {
	if !filepath.IsAbs(local) || strings.HasPrefix(local, "\\\\") || filepath.Clean(local) != local || strings.Contains(local[2:], ":") || filepath.Base(local) != str(file, "name") {
		return 0, nil, false
	}
	real, e := filepath.EvalSymlinks(local)
	if e != nil || real != local {
		return 0, nil, false
	}
	ptr, e := windows.UTF16PtrFromString(real)
	if e != nil || str(file, "stamp") == "" {
		return 0, nil, false
	}
	h, e := windows.CreateFile(ptr, windows.GENERIC_READ, windows.FILE_SHARE_READ, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if e != nil {
		return 0, nil, false
	}
	info, e := os.Stat(real)
	if e != nil || fileStamp(h) != str(file, "stamp") || !info.Mode().IsRegular() || info.Size() <= 0 || info.Size() != number(file, "size") || info.ModTime().Unix() != number(file, "modified")/1000 {
		windows.CloseHandle(h)
		return 0, nil, false
	}
	return h, info, true
}

func upload(ctx context.Context, body obj, local string, sink core.UploadProgress) obj {
	if ctx.Err() != nil {
		return nil
	}
	k, e := core.NewTrackedRequest("upload", 0)
	if e != nil {
		return nil
	}
	defer core.CancelRequest(k)
	stop := context.AfterFunc(ctx, func() { core.CancelRequest(k) })
	defer stop()
	var result string
	if local == "" {
		result, e = core.CreateUploadFolder(k, marshal(body))
	} else {
		result, e = core.UploadLocal(k, marshal(body), local, sink)
	}
	if e != nil {
		return obj{"result": "check"}
	}
	return decode(result)
}
