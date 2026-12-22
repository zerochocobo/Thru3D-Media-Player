package main

import (
	"context"
	"golang.org/x/sys/windows"
	"os"
	"path/filepath"
	"testing"
)

func TestSharePublication(t *testing.T) {
	src, dst := t.TempDir(), t.TempDir()
	local := filepath.Join(src, "test.mp4")
	if e := os.WriteFile(local, []byte("sample"), 0600); e != nil {
		t.Fatal(e)
	}
	f, e := os.Open(local)
	if e != nil {
		t.Fatal(e)
	}
	stamp := fileStamp(windows.Handle(f.Fd()))
	f.Close()
	stat, _ := os.Stat(local)
	entry := obj{"name": "test.mp4", "local": local, "size": 6, "modified": stat.ModTime().UnixMilli(), "stamp": stamp}
	q := obj{"action": "copy", "files": []any{entry}}
	if copyShare(t.Context(), obj{"address": dst}) != nil {
		t.Fatal("non-share root")
	}
	if r := shareOperation(t.Context(), dst, q); r["result"] != "copied" {
		t.Fatal(r)
	}
	if r := shareOperation(t.Context(), dst, q); r["result"] != "exists" {
		t.Fatal("duplicate overwrote")
	}
	if data, e := os.ReadFile(filepath.Join(dst, "test.mp4")); e != nil || string(data) != "sample" {
		t.Fatal("content")
	}
	if r := shareOperation(t.Context(), dst, obj{"action": "mkdir", "name": "new"}); r["result"] != "created" {
		t.Fatal("mkdir")
	}
	folder := filepath.Join(dst, "new")
	if r := shareOperation(t.Context(), dst, obj{"action": "mkdir", "name": ".."}); r != nil {
		t.Fatal("traversal")
	}
	entry["stamp"] = "different"
	if r := shareOperation(t.Context(), folder, q); r["result"] != "changed" {
		t.Fatal("stale")
	}
	entry["stamp"] = stamp
	race := filepath.Join(folder, "test.mp4")
	competing := context.WithValue(t.Context(), progressKey{}, notifier(func(ev obj) {
		if ev["progress"] == int64(99) {
			if e := os.WriteFile(race, []byte("other!"), 0600); e != nil {
				t.Fatal(e)
			}
		}
	}))
	if r := shareOperation(competing, folder, q); r["result"] != "exists" {
		t.Fatal("concurrent collision", r)
	}
	if rows, e := os.ReadDir(folder); e != nil || len(rows) != 1 {
		t.Fatal("partial left after collision", e)
	}
	if data, e := os.ReadFile(race); e != nil || string(data) != "other!" {
		t.Fatal("concurrent file replaced")
	}
	folder = t.TempDir()
	ctx, cancel := context.WithCancel(t.Context())
	ctx = context.WithValue(ctx, progressKey{}, notifier(func(obj) { cancel() }))
	if r := shareOperation(ctx, folder, q); r["result"] == "copied" {
		t.Fatal("cancel")
	}
	if rows, _ := os.ReadDir(folder); len(rows) != 0 {
		t.Fatal("abandoned partial")
	}
}
