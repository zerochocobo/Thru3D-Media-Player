package main

import (
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"strings"

	core "github.com/OpenListTeam/OpenList/v4/cloudcore"
	"golang.org/x/sys/windows"
)

// Separate process for one selected book. No cloud accounts, HTTP server or
// filesystem extraction. Only page numbers for the current session are accepted.
func openVolume(name string) (*os.File, int64) {
	name = filepath.FromSlash(name)
	if len(name) < 6 || !filepath.IsAbs(name) || name[1] != ':' || strings.Contains(name[2:], ":") || filepath.Clean(name) != name {
		return nil, 0
	}
	root, err := windows.UTF16PtrFromString(name[:3])
	if err != nil || windows.GetDriveType(root) != windows.DRIVE_FIXED {
		return nil, 0
	}
	real, err := filepath.EvalSymlinks(name)
	if err != nil || !strings.EqualFold(name, real) {
		return nil, 0
	}
	switch strings.ToLower(filepath.Ext(name)) {
	case ".zip", ".cbz", ".cbr", ".rar", ".7z":
	default:
		return nil, 0
	}
	path, err := windows.UTF16PtrFromString(name)
	if err != nil {
		return nil, 0
	}
	h, err := windows.CreateFile(path, windows.GENERIC_READ, windows.FILE_SHARE_READ, nil, windows.OPEN_EXISTING, windows.FILE_FLAG_OPEN_REPARSE_POINT, 0)
	if err != nil {
		return nil, 0
	}
	f := os.NewFile(uintptr(h), name)
	info, err := f.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() < 8 {
		f.Close()
		return nil, 0
	}
	return f, info.Size()
}

func readVolume(in io.Reader, out io.Writer) {
	var book core.WindowsPages
	var id string
	for {
		var n uint32
		if binary.Read(in, binary.LittleEndian, &n) != nil || n < 2 || n > 32768 {
			return
		}
		raw := make([]byte, n)
		var msg struct {
			Op, File, Session, Password string
			Index                       *int
		}
		if _, err := io.ReadFull(in, raw); err != nil || json.Unmarshal(raw, &msg) != nil {
			return
		}
		clear(raw)
		var result obj
		switch msg.Op {
		case "open":
			if id != "" {
				return
			}
			buf := make([]byte, 16)
			if _, err := rand.Read(buf); err != nil {
				return
			}
			id = hex.EncodeToString(buf)
			f, size := openVolume(msg.File)
			if f == nil {
				return
			}
			defer f.Close()
			result = book.Open(f, size, filepath.Base(msg.File), msg.Password, id)
		case "page":
			if id == "" || msg.Session != id || msg.Index == nil {
				return
			}
			data, errorText := book.Read(*msg.Index)
			result = obj{"bytes": data, "error": errorText}
		default:
			return
		}
		result["success"] = true
		payload, err := json.Marshal(result)
		if err != nil || len(payload) > 48<<20 || binary.Write(out, binary.LittleEndian, uint32(len(payload))) != nil {
			return
		}
		if _, err = out.Write(payload); err != nil {
			return
		}
		clear(payload)
	}
}
