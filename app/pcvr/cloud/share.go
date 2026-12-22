package main

import (
	"context"
	"io"
	"os"
	"path/filepath"
	"strings"
	"unicode"
	"unsafe"

	"github.com/google/uuid"
	"golang.org/x/sys/windows"
)

// Authentication is established by PcvrStorage for the user's selected
// share. No user names or passwords are sent to the copy worker.
func copyShare(ctx context.Context, q obj) obj {
	root := filepath.FromSlash(str(q, "address"))
	if !strings.HasPrefix(root, "\\\\") || strings.HasPrefix(root, "\\\\?") || strings.HasPrefix(root, "\\\\.") || filepath.Clean(root) != root {
		return nil
	}
	parts := strings.Split(strings.TrimPrefix(root, "\\\\"), "\\")
	if len(parts) < 2 {
		return nil
	}
	for _, p := range parts {
		if !sharePart(p) {
			return nil
		}
	}
	return shareOperation(ctx, root, q)
}
func sharePart(s string) bool {
	return s != "" && len(s) <= 255 && strings.TrimSpace(s) == s && !strings.HasSuffix(s, ".") && !deviceName.MatchString(s) &&
		!strings.ContainsAny(s, "/\\:*?\"<>|") && strings.IndexFunc(s, unicode.IsControl) < 0
}
func shareOperation(ctx context.Context, root string, q obj) obj {
	info, e := os.Lstat(root)
	if e != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 || ctx.Err() != nil {
		return nil
	}
	switch str(q, "action") {
	case "folders":
		dirs, e := os.ReadDir(root)
		if e != nil {
			return nil
		}
		items := []obj{}
		for _, d := range dirs {
			if d.IsDir() && sharePart(d.Name()) && d.Type()&os.ModeSymlink == 0 {
				items = append(items, obj{"name": d.Name(), "id": d.Name()})
				if len(items) > 10000 {
					return nil
				}
			}
		}
		return obj{"items": items, "next": -1}
	case "mkdir":
		name := str(q, "name")
		if !sharePart(name) || strings.HasPrefix(name, ".") || ctx.Err() != nil {
			return nil
		}
		e := os.Mkdir(filepath.Join(root, name), 0700)
		if os.IsExist(e) {
			return obj{"result": "exists"}
		}
		if e != nil {
			return obj{"result": "check"}
		}
		return obj{"result": "created", "folder": name}
	case "copy":
		files, _ := q["files"].([]any)
		if len(files) == 0 || len(files) > 1000 {
			return nil
		}
		send, _ := ctx.Value(progressKey{}).(notifier)
		for i, raw := range files {
			f, _ := raw.(obj)
			result := publishShare(ctx, root, f, &meter{send: send, done: i, last: -1})
			if result != "copied" {
				return obj{"result": result, "done": i}
			}
		}
		return obj{"result": "copied", "done": len(files)}
	}
	return nil
}

// FILE_RENAME_INFORMATION with a relative file name keeps both the source
// object and the parent directory bound to the exclusive create-new handle.
// Leave ReplaceIfExists and RootDirectory zero. Never retry by path.
func renameShareFile(h windows.Handle, name string) error {
	if !sharePart(name) {
		return windows.ERROR_INVALID_NAME
	}
	type renameInfo struct {
		replace uint32
		root    windows.Handle
		length  uint32
		name    [1]uint16
	}
	u, err := windows.UTF16FromString(name)
	if err != nil {
		return err
	}
	n := len(u) - 1
	buf := make([]byte, int(unsafe.Sizeof(renameInfo{}))+n*2)
	info := (*renameInfo)(unsafe.Pointer(&buf[0]))
	info.length = uint32(n * 2)
	copy(unsafe.Slice(&info.name[0], n), u[:n])
	var status windows.IO_STATUS_BLOCK
	return windows.NtSetInformationFile(h, &status, &buf[0], uint32(len(buf)), windows.FileRenameInformation)
}

func removePartial(h windows.Handle) {
	var discard byte = 1
	_ = windows.SetFileInformationByHandle(h, windows.FileDispositionInfo, &discard, 1)
}
func publishShare(ctx context.Context, root string, item obj, m *meter) string {
	name := str(item, "name")
	if !sharePart(name) || ctx.Err() != nil {
		return "failed"
	}
	target := filepath.Join(root, name)
	if _, e := os.Lstat(target); e == nil {
		return "exists"
	} else if !os.IsNotExist(e) {
		return "failed"
	}
	h, info, ok := verifiedSource(filepath.FromSlash(str(item, "local")), item)
	if !ok {
		return "changed"
	}
	in := os.NewFile(uintptr(h), name)
	if in == nil {
		windows.CloseHandle(h)
		return "failed"
	}
	defer in.Close()
	// Keep the create-new handle until the atomic, non-replacing publication.
	// Cleanup by handle so an ambiguous network result cannot delete a neighbor.
	tmp := filepath.Join(root, ".thru3d-"+uuid.NewString()+".part")
	p, e := windows.UTF16PtrFromString(tmp)
	if e != nil {
		return "failed"
	}
	outH, e := windows.CreateFile(p, windows.GENERIC_WRITE|windows.FILE_READ_ATTRIBUTES|windows.DELETE, 0, nil, windows.CREATE_NEW, windows.FILE_ATTRIBUTE_NORMAL, 0)
	if e != nil {
		return "failed"
	}
	out := os.NewFile(uintptr(outH), tmp)
	if out == nil {
		windows.CloseHandle(outH)
		return "failed"
	}
	defer out.Close()
	committed := false
	defer func() {
		if !committed {
			removePartial(outH)
		}
	}()
	buf := make([]byte, 1<<20)
	var total int64
	for total < info.Size() {
		if ctx.Err() != nil {
			return "failed"
		}
		n, err := in.Read(buf)
		if err != nil && err != io.EOF || n == 0 {
			return "failed"
		}
		if _, err = out.Write(buf[:n]); err != nil {
			return "failed"
		}
		total += int64(n)
		m.Progress(total * 99 / info.Size())
	}
	if total != info.Size() || out.Sync() != nil || ctx.Err() != nil {
		return "failed"
	}
	original, e := out.Stat()
	if e != nil || original.Size() != total || ctx.Err() != nil {
		return "failed"
	}
	err := renameShareFile(outH, name)
	if err == windows.STATUS_OBJECT_NAME_COLLISION {
		return "exists"
	}
	committed = true // Never remove a file if the server may have committed it.
	if err != nil || out.Close() != nil {
		return "check"
	}
	final, e := os.Stat(target)
	if e != nil || !final.Mode().IsRegular() || final.Size() != total || !os.SameFile(original, final) {
		return "check"
	}
	m.Progress(100)
	return "copied"
}
