package main

import (
	"archive/zip"
	"bytes"
	"encoding/binary"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"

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
	for _, name := range []string{"../x.cbz", "https://invalid/x.cbz", "C:/bad.cbz:stream", "//./pipe/file.cbz", "//?/C:/file.cbz"} {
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

// The library's covers: any number of comics, one at a time, without a session. A comic without one ends nothing.
func TestVolumeCover(t *testing.T) {
	var payload bytes.Buffer
	book := zip.NewWriter(&payload)
	for _, name := range []string{"2.png", "1.png"} {
		entry, err := book.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		if _, err = entry.Write([]byte("page " + name)); err != nil {
			t.Fatal(err)
		}
	}
	if book.Close() != nil {
		t.Fatal("Write fixture")
	}
	dir := t.TempDir()
	good, bad := filepath.Join(dir, "Vol 1.cbz"), filepath.Join(dir, "bad.cbr")
	if os.WriteFile(good, payload.Bytes(), 0600) != nil || os.WriteFile(bad, bytes.Repeat([]byte("no comic "), 100), 0600) != nil {
		t.Fatal("Write fixture")
	}
	var in, out bytes.Buffer
	for _, name := range []string{good, bad, filepath.Join(dir, "gone.cbz"), good} {
		packet, _ := json.Marshal(map[string]string{"op": "cover", "file": filepath.ToSlash(name)})
		binary.Write(&in, binary.LittleEndian, uint32(len(packet)))
		in.Write(packet)
	}
	readVolume(&in, &out)
	for i, want := range []string{"page 1.png", "", "", "page 1.png"} {
		var n uint32
		if binary.Read(&out, binary.LittleEndian, &n) != nil {
			t.Fatal("No answer", i)
		}
		var reply struct {
			Success bool
			Bytes   []byte
			Error   string
		}
		if json.Unmarshal(out.Next(int(n)), &reply) != nil || !reply.Success || string(reply.Bytes) != want || (want == "") != (reply.Error != "") {
			t.Fatal("Cover", i, reply)
		}
	}
	if os.Remove(good) != nil {
		t.Fatal("The comic is still held")
	}
}

// A comic of a drive: ranges with the account's header, which another host never sees.
func TestVolumeAddress(t *testing.T) {
	var payload bytes.Buffer
	book := zip.NewWriter(&payload)
	pages := [][]byte{bytes.Repeat([]byte("one"), 70000), bytes.Repeat([]byte("two"), 90000)}
	for i, page := range pages {
		entry, err := book.CreateHeader(&zip.FileHeader{Name: fmt.Sprintf("%d.png", i+1), Method: zip.Store})
		if err != nil {
			t.Fatal(err)
		}
		if _, err = entry.Write(page); err != nil {
			t.Fatal(err)
		}
	}
	if book.Close() != nil {
		t.Fatal("Write fixture")
	}
	var whole, busy, hang atomic.Int32
	busy.Store(2)
	files := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-Account") != "" || r.Header.Get("Authorization") != "" {
			t.Error("Account sent to another host")
		}
		if r.Header.Get("User-Agent") != "Reader/1" {
			t.Error("Another program than the link was made for")
		}
		if r.Header.Get("Range") == "" {
			whole.Add(1)
		}
		switch busy.Add(-1) {
		case 1:
			w.WriteHeader(503)
			return
		case 0: // The drive still counts the last film.
			w.Header().Set("X-Thru3D-Upstream-Reason", "cdn_connections_limited")
			w.WriteHeader(403)
			return
		}
		if hang.Add(-1) == 0 {
			var from, to int
			fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-%d", &from, &to)
			w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", from, to, payload.Len()))
			w.Header().Set("Content-Length", fmt.Sprint(to-from+1))
			w.WriteHeader(206)
			w.Write(payload.Bytes()[from : from+1])
			w.(http.Flusher).Flush()
			<-r.Context().Done()
			return
		}
		http.ServeContent(w, r, "", time.Unix(1700000000, 0), bytes.NewReader(payload.Bytes()))
	}))
	defer files.Close()
	asked := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Header.Get("X-Account") != "me":
			w.WriteHeader(403)
		case r.URL.Path == "/plain":
			w.Write(payload.Bytes()) // It does not know ranges.
		default:
			http.Redirect(w, r, files.URL, 302)
		}
	}))
	defer asked.Close()
	var comic core.WindowsPages
	index := comic.OpenAddress(asked.URL+"/a", "X-Account: me\r\nAuthorization: Basic eA==\r\nUser-Agent: Reader/1", "", false, "漫画.cbz", "", "session")
	if index["state"] != "ready" {
		t.Fatal(index)
	}
	hang.Store(1) // One answer stops half way. It is given up and asked for again.
	for i, page := range pages {
		if got, msg := comic.Read(i); msg != "" || !bytes.Equal(got, page) {
			t.Fatal("Page mismatch", i, msg)
		}
	}
	if whole.Load() != 0 {
		t.Fatal("Read without a range")
	}
	for address, want := range map[string]string{asked.URL + "/plain": "Source does not support archive range reading", "file:///C:/a.cbz": "Source does not support archive range reading"} {
		var other core.WindowsPages
		if got := other.OpenAddress(address, "X-Account: me", "", false, "a.cbz", "", "session"); got["error"] != want {
			t.Fatal(address, got)
		}
	}
	var refused core.WindowsPages
	if got := refused.OpenAddress(asked.URL+"/a", "", "", false, "a.cbz", "", "session"); got["state"] != "error" {
		t.Fatal(got)
	}
}
