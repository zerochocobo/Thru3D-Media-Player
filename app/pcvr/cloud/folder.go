package main

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"path"
	"strings"
	"sync"
	"time"
)

// A disc's folder on a drive, for the reader that lays its files out as one image. A disc has a hundred
// small files or more and is asked for them as it is read, so the reader asks here, not through the player.
type discFolder struct {
	provider, mount, root string
	list                  func(ctx context.Context, p, mount, remote string, q obj) obj
	stream                func(ctx context.Context, p, mount, remote string, q obj) obj
	mu                    sync.Mutex
	folders               map[string]string // the drive's own ID of each folder seen, by its path inside
	files                 map[string]obj
}

const discRows = 20000

func (f *discFolder) rows(ctx context.Context, inside string) ([]obj, int) {
	f.mu.Lock()
	id, known := f.folders[inside]
	f.mu.Unlock()
	if !known {
		return nil, http.StatusNotFound
	}
	rows := []obj{}
	for offset := int64(0); offset >= 0; {
		page := f.list(ctx, f.provider, f.mount, path.Join(f.root, inside), obj{"offset": offset, "page_size": 200, "folder_id": id, "refresh": offset == 0})
		if page == nil {
			return nil, http.StatusBadGateway
		}
		items, _ := page["items"].([]obj)
		f.mu.Lock()
		for _, item := range items {
			at := path.Join(inside, str(item, "name"))
			if item["folder"] == true {
				f.folders[at] = str(item, "id")
			} else {
				f.files[at] = item
			}
			rows = append(rows, obj{"name": item["name"], "folder": item["folder"], "size": item["size"]})
		}
		f.mu.Unlock()
		if len(rows) > discRows {
			return nil, http.StatusRequestEntityTooLarge
		}
		offset = number(page, "next_offset")
	}
	return rows, http.StatusOK
}

func (f *discFolder) open(ctx context.Context, inside string) (obj, int) {
	f.mu.Lock()
	item := f.files[inside]
	id := f.folders[strings.TrimPrefix(path.Dir("/"+inside), "/")]
	f.mu.Unlock()
	if item == nil {
		return nil, http.StatusNotFound
	}
	found := f.stream(ctx, f.provider, f.mount, path.Join(f.root, inside), obj{"folder_id": id, "object_id": item["id"], "size": item["size"], "modified": item["modified"]})
	if str(found, "url") == "" {
		return obj{"reason": str(found, "reason")}, http.StatusBadGateway
	}
	return obj{"url": found["url"]}, http.StatusOK
}

// Reachable from this PC only, and only by the address given to the player.
type discDoor struct {
	mu   sync.Mutex
	base string
	keys []string
	open map[string]*discFolder
}

var discs discDoor

func (d *discDoor) add(f *discFolder) string {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.base == "" {
		socket, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			return ""
		}
		d.base = "http://" + socket.Addr().String() + "/"
		d.open = map[string]*discFolder{}
		server := &http.Server{Handler: d, ReadHeaderTimeout: 5 * time.Second, MaxHeaderBytes: 1 << 16}
		go func() { _ = server.Serve(socket) }()
	}
	if len(d.keys) >= 8 {
		delete(d.open, d.keys[0])
		d.keys = d.keys[1:]
	}
	key := nonce()
	d.keys = append(d.keys, key)
	d.open[key] = f
	return d.base + key
}

func (d *discDoor) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/"), "/")
	inside := r.URL.Query().Get("path")
	d.mu.Lock()
	folder := d.open[parts[0]]
	here := d.base == "http://"+r.Host+"/"
	d.mu.Unlock()
	if folder == nil || !here || r.Method != http.MethodGet || r.Header.Get("Origin") != "" || len(parts) != 2 || inside != "" && !validPath("/"+inside) {
		http.NotFound(w, r)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 90*time.Second)
	defer cancel()
	var answer any
	status := http.StatusNotFound
	switch parts[1] {
	case "list":
		answer, status = folder.rows(ctx, inside)
	case "open":
		answer, status = folder.open(ctx, inside)
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(answer)
}

func openDisc(p, mount, remote string, q obj) obj {
	if !validPath(remote) || remote == "/" {
		return nil
	}
	at := discs.add(&discFolder{provider: p, mount: mount, root: remote, list: list, stream: stream,
		folders: map[string]string{"": str(q, "folder_id")}, files: map[string]obj{}})
	if at == "" {
		return nil
	}
	return obj{"url": at}
}
