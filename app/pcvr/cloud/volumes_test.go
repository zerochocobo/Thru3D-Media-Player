package main

import (
	"archive/zip"
	"bytes"
	"encoding/binary"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	core "github.com/OpenListTeam/OpenList/v4/cloudcore"
)

func TestVolumeRejectsOversizeBeforePublishing(t *testing.T) {
	name := filepath.Join(t.TempDir(), "limit.cbz")
	f, err := os.Create(name)
	if err != nil {
		t.Fatal(err)
	}
	book := zip.NewWriter(f)
	page, err := book.Create("too-large.png")
	if err != nil {
		t.Fatal(err)
	}
	block := make([]byte, 65536)
	for i := 0; i <= 512; i++ {
		if _, err := page.Write(block); err != nil {
			t.Fatal(err)
		}
	}
	if book.Close() != nil || f.Close() != nil {
		t.Fatal("Write fixture")
	}
	f, size := openVolume(name)
	if f == nil {
		t.Fatal("Open fixture")
	}
	defer f.Close()
	var pages core.WindowsPages
	result := pages.Open(f, size, filepath.Base(name), "", "session")
	if result["error"] != "Archive exceeds reading limits" || result["entries"] != nil {
		t.Fatal("Oversized page offered", result)
	}
}

func TestVolume(t *testing.T) {
	dir := t.TempDir()
	for _, name := range []string{"../x.cbz", "https://invalid/x.cbz", "C:/bad.cbz:stream", "//server/share/file.cbz"} {
		if f, _ := openVolume(name); f != nil {
			f.Close()
			t.Fatal("Non-local or invalid name accepted")
		}
	}
	var payload bytes.Buffer
	book := zip.NewWriter(&payload)
	entry, err := book.Create("Chapter 1/page 1.png")
	if err != nil {
		t.Fatal(err)
	}
	data := []byte("synthetic image bytes")
	if _, err = entry.Write(data); err != nil {
		t.Fatal(err)
	}
	if err = book.Close(); err != nil {
		t.Fatal(err)
	}
	name := filepath.Join(dir, "漫画 + 10.cbz")
	if err = os.WriteFile(name, payload.Bytes(), 0600); err != nil {
		t.Fatal(err)
	}
	f, size := openVolume(name)
	if f == nil {
		t.Fatal("Local fixture did not open")
	}
	var pages core.WindowsPages
	index := pages.Open(f, size, filepath.Base(name), "", "session")
	if index["state"] != "ready" {
		t.Fatal(index)
	}
	for _, id := range []int{-1, 1, 0, 0} {
		got, msg := pages.Read(id)
		if id == 0 && (msg != "" || !bytes.Equal(got, data)) || id != 0 && (msg == "" || len(got) != 0) {
			t.Fatal("Indexed page mismatch", id, msg)
		}
	}
	f.Close()
	// A second process may only read pages after opening its own session.
	var req, resp bytes.Buffer
	for _, q := range []obj{{"op": "open", "file": name}, {"op": "page", "index": 0, "session": "session"}} {
		wire, _ := json.Marshal(q)
		binary.Write(&req, binary.LittleEndian, uint32(len(wire)))
		req.Write(wire)
	}
	readVolume(&req, &resp)
	var n uint32
	if binary.Read(&resp, binary.LittleEndian, &n) != nil || resp.Len() != int(n) || decode(resp.String())["state"] != "ready" {
		t.Fatal("Stale session did not fail closed")
	}
	if files, err := os.ReadDir(dir); err != nil || len(files) != 1 {
		t.Fatal("Unexpected extracted files")
	}
}
