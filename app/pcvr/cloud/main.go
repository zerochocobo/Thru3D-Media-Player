// Windows-only adapter for the same in-process Cloudcore used by Android.
// The sole control channel is the two inherited pipe handles. No admin listener.
package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unsafe"

	core "github.com/OpenListTeam/OpenList/v4/cloudcore"
	"github.com/google/uuid"
	"golang.org/x/sys/windows"
)

type obj = map[string]any

var failed = errors.New("cloud operation failed")
var home, programs string
var drivers = map[string]string{"115_open": "115 Open", "115_client": "115 Client", "baidu": "BaiduNetdisk", "aliyun_open": "AliyundriveOpen", "quark_open": "QuarkOpen", "123_open": "123 Open", "onedrive": "Onedrive", "thunder": "ThunderPlayer", "guangya": "GuangyaPlayer", "pikpak": "PikPakPlayer"}
var mountPattern = regexp.MustCompile(`^/[a-f0-9-]{36}$`)

func str(m obj, k string) string   { v, _ := m[k].(string); return v }
func number(m obj, k string) int64 { n, _ := strconv.ParseInt(fmt.Sprint(m[k]), 10, 64); return n }
func child(m obj, k string) obj    { v, _ := m[k].(obj); return v }
func marshal(v any) string         { b, _ := json.Marshal(v); return string(b) }
func decode(data string) obj {
	var m obj
	d := json.NewDecoder(strings.NewReader(data))
	d.UseNumber()
	if d.Decode(&m) != nil {
		return nil
	}
	return m
}
func protect(data []byte, seal bool) ([]byte, error) {
	if len(data) == 0 || len(data) > 4096 {
		return nil, failed
	}
	in := windows.DataBlob{Size: uint32(len(data)), Data: &data[0]}
	var out windows.DataBlob
	var e error
	if seal {
		e = windows.CryptProtectData(&in, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	} else {
		e = windows.CryptUnprotectData(&in, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	}
	if e != nil {
		return nil, failed
	}
	defer windows.LocalFree(windows.Handle(unsafe.Pointer(out.Data)))
	mem := unsafe.Slice(out.Data, out.Size)
	defer clear(mem)
	return bytes.Clone(mem), nil
}
func key(dir string) ([]byte, error) {
	file := filepath.Join(dir, "pcvr-cloud.key")
	raw, e := os.ReadFile(file)
	if e == nil {
		return protect(raw, false)
	}
	if !os.IsNotExist(e) {
		return nil, failed
	}
	if _, e = os.Stat(filepath.Join(dir, "pcvr-cloud.db")); !os.IsNotExist(e) {
		return nil, failed
	}
	secret := make([]byte, 32)
	rand.Read(secret)
	raw, e = protect(secret, true)
	if e != nil {
		return nil, e
	}
	f, e := os.OpenFile(file, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	if e != nil {
		return nil, e
	}
	_, e = f.Write(raw)
	closeErr := f.Close()
	if e != nil || closeErr != nil {
		return nil, failed
	}
	return secret, nil
}

// DPAPI belongs to a user and machine. Never initialize over a foreign
// database or replace a key that did not decrypt. Keep the installation mutex
// and the relock markers global. Only Cloudcore's encrypted state is separate.
func cloudProfile(root string) (string, error) {
	if _, e := os.Stat(filepath.Join(root, "pcvr-cloud.key")); os.IsNotExist(e) {
		if _, e = os.Stat(filepath.Join(root, "pcvr-cloud.db")); os.IsNotExist(e) {
			return root, nil
		}
	}
	free := ""
	for i := 0; i < 64; i++ {
		dir := root
		if i > 0 {
			dir = filepath.Join(root, fmt.Sprintf("pcvr-cloud-profile-%d", i))
			st, e := os.Lstat(dir)
			if os.IsNotExist(e) {
				if free == "" {
					free = dir
				}
				continue
			}
			if e != nil || !st.IsDir() || st.Mode()&os.ModeSymlink != 0 {
				continue
			}
			resolved, e := filepath.EvalSymlinks(dir)
			if e != nil || !strings.EqualFold(resolved, dir) {
				continue
			}
		}
		k := filepath.Join(dir, "pcvr-cloud.key")
		st, e := os.Lstat(k)
		if e != nil || !st.Mode().IsRegular() || st.Size() > 4096 {
			continue
		}
		data, e := os.ReadFile(k)
		if e != nil {
			continue
		}
		plain, e := protect(data, false)
		valid := e == nil && len(plain) == 32
		clear(plain)
		if valid {
			return dir, nil
		}
	}
	if free == "" || os.Mkdir(free, 0700) != nil {
		return "", failed
	}
	return free, nil
}

func start(dir string) error {
	secret, e := key(dir)
	if e != nil || len(secret) != 32 {
		return failed
	}
	defer clear(secret)
	core.ConfigureThunder(true)
	return core.Start(dir, hex.EncodeToString(secret))
}
func call(ctx context.Context, route string, body obj) obj {
	m, _ := ask(ctx, route, body)
	return m
}

// Why a drive did not hand out a film, in the words of the headset's error texts.
var refusals = map[string]string{"cloud_login_required": "login_required", "cloud_file_missing": "source_missing",
	"cloud_file_changed": "file_changed", "cloud_location_expired": "location_expired", "cloud_page_expired": "location_expired",
	"cloud_answer_unusable": "cloud_answer_unusable"}

func ask(ctx context.Context, route string, body obj) (obj, string) {
	if ctx.Err() != nil {
		return nil, "cloud_timeout"
	}
	var value string
	var err error
	method := "POST"
	if strings.HasPrefix(route, "/accounts?") {
		method = "GET"
	}
	switch route {
	case "/thumbnail", "/directory", "/list115", "/stat115", "/archive-stream", "/matches115", "/exists115", "/remove115", "/rename115", "/search", "/searchresolve":
		kind := "browse"
		if route == "/stat115" || route == "/archive-stream" {
			kind = "playback"
		}
		k, e := core.NewTrackedRequest(kind, 0)
		if e != nil {
			return nil, ""
		}
		defer core.CancelRequest(k)
		stop := context.AfterFunc(ctx, func() { core.CancelRequest(k) })
		defer stop()
		value, err = core.RequestCancelable(method, route, marshal(body), k)
	default:
		value, err = core.Request(method, route, marshal(body))
	}
	if err != nil {
		if ctx.Err() != nil || errors.Is(err, context.DeadlineExceeded) || strings.Contains(strings.ToLower(err.Error()), "timeout") {
			return nil, "cloud_timeout"
		}
		return nil, ""
	}
	m := decode(value)
	if route == "/remove115" {
		return m, ""
	}
	if number(m, "code") != 200 {
		if route == "/archive-stream" && str(m, "error_reason") == "cloud_location_expired" {
			return obj{"expired": true}, "location_expired"
		}
		return nil, refusals[str(m, "error_reason")]
	}
	return m, ""
}
func forget(mount, driver string, id int64) bool {
	if !mountPattern.MatchString(mount) || driver == "" {
		return false
	}
	ctx := context.Background()
	rows, _ := child(call(ctx, "/accounts?page=1&per_page=10000", nil), "data")["content"].([]any)
	for _, item := range rows {
		row, _ := item.(obj)
		n := number(row, "id")
		if str(row, "mount_path") == mount && str(row, "driver") == driver && n > 0 && (id == 0 || id == n) {
			return call(ctx, "/delete?id="+strconv.FormatInt(n, 10), nil) != nil
		}
	}
	return false
}
func create(ctx context.Context, p, driver string, addition obj) obj {
	if ctx.Err() != nil || driver == "" || len(addition) == 0 {
		return nil
	}
	mount := "/" + uuid.NewString()
	remark := ""
	if p == "webdav" {
		remark = transientDAV
	}
	m := call(ctx, "/create", obj{"mount_path": mount, "remark": remark, "driver": driver, "addition": marshal(addition), "cache_expiration": 5, "web_proxy": true, "webdav_policy": "native_proxy", "down_proxy_url": "", "disabled": false})
	id := number(child(m, "data"), "id")
	if id <= 0 || list(ctx, p, mount, "/", obj{"page_size": 48}) == nil || ctx.Err() != nil {
		forget(mount, driver, id)
		return nil
	}
	return obj{"mount": mount, "core_id": id}
}
func direct(p string) bool { return p == "115_client" || p == "115_open" }
func validPath(s string) bool {
	return strings.HasPrefix(s, "/") && path.Clean(s) == s && !strings.ContainsAny(s, "\x00\\")
}
func list(ctx context.Context, p, mount, remote string, q obj) obj {
	size := number(q, "page_size")
	off := number(q, "offset")
	order := str(q, "order")
	if size < 1 || size > 1000 || off < 0 || off > 2147483647-size || !validPath(remote) {
		return nil
	}
	if order == "" {
		order = "source"
	}
	route := "/directory"
	if direct(p) {
		route = "/list115"
	}
	m := child(call(ctx, route, obj{"mount": mount, "path": remote, "page_size": size, "offset": off, "folder_id": str(q, "folder_id"), "refresh": q["refresh"] == true, "order": order}), "data")
	if m == nil || m["total"] == nil {
		return nil
	}
	entries, _ := m["content"].([]any)
	total := number(m, "total")
	next := number(m, "next_offset")
	if direct(p) {
		next = off + int64(len(entries))
		if next >= total {
			next = -1
		}
	} else if m["next_offset"] == nil {
		return nil
	}
	if next != -1 && next <= off {
		return nil
	}
	return obj{"items": listed(p, entries), "total": total, "next_offset": next, "page_size": size, "offset": off}
}

func listed(p string, entries []any) []obj {
	clean := []obj{}
	for _, raw := range entries {
		item, _ := raw.(obj)
		name := str(item, "name")
		if name == "" || strings.ContainsAny(name, "/\\\x00") || name == "." || name == ".." {
			continue
		}
		modified := int64(-1)
		if item["modified_ms"] != nil {
			modified = number(item, "modified_ms")
		} else if t, e := time.Parse(time.RFC3339Nano, str(item, "modified")); e == nil {
			modified = t.UnixMilli()
		}
		row := obj{"name": name, "id": str(item, "id"), "folder": item["is_dir"] == true, "size": number(item, "size"), "modified": modified, "created": number(item, "created_ms"), "can_delete": direct(p) && item["can_delete"] == true, "can_rename": direct(p) && item["can_rename"] == true}
		if item["thumb"] == true {
			row["thumb"] = true
		}
		clean = append(clean, row)
	}
	return clean
}

// CloudLibrary.locate: a cold path (notably 123 Open) may need its parent
// loaded. Never substitute a different object for a stale selected file.
func recoverTarget(ctx context.Context, body obj, read func(int64) obj) bool {
	var found obj
	var located int64
	for off := int64(0); off < 12000 && ctx.Err() == nil; {
		page := read(off)
		rows, ok := page["items"].([]obj)
		if !ok {
			return false
		}
		for _, row := range rows {
			if row["folder"] == true || str(row, "name") != path.Base(str(body, "path")) {
				continue
			}
			id := str(body, "id")
			if id != "" && id != body["path"] && id != row["id"] {
				continue
			}
			if number(body, "size") > 0 && number(body, "size") != number(row, "size") {
				continue
			}
			if number(body, "modified") > 0 && number(row, "modified") > 0 && number(body, "modified") != number(row, "modified") {
				continue
			}
			if found != nil {
				return false
			}
			found = row
			located = off
		}
		next := number(page, "next_offset")
		if next == -1 {
			if found == nil {
				return false
			}
			if located != off {
				// The shared cursor cache only retains recent pages. A provider
				// without absolute offsets (123) must replay evicted cursors.
				target := read(located)
				if target == nil && located > 0 {
					for pos := int64(0); pos <= located && ctx.Err() == nil; {
						page := read(pos)
						if pos == located {
							target = page
							break
						}
						next := number(page, "next_offset")
						if next <= pos || next > located {
							return false
						}
						pos = next
					}
				}
				again, _ := target["items"].([]obj)
				matches := 0
				for _, row := range again {
					if row["folder"] != true && row["name"] == found["name"] && row["id"] == found["id"] &&
						number(row, "size") == number(found, "size") && number(row, "modified") == number(found, "modified") {
						matches++
					}
				}
				if matches != 1 || ctx.Err() != nil {
					return false
				}
			}
			body["id"] = found["id"]
			body["size"] = found["size"]
			body["modified"] = found["modified"]
			body["resolve_path"] = false
			return true
		}
		if next <= off {
			return false
		}
		off = next
	}
	return false
}

// What lies beside a film whose folder nobody has looked at, such as one opened from the history:
// the drive's own search on 115, which allows one request a second, and the folder elsewhere.
func companions(ctx context.Context, p, mount, remote string, q obj) obj {
	if !validPath(remote) || remote == "/" {
		return nil
	}
	rows := []obj{}
	keep := func(name, id string, folder bool, size, modified int64) {
		if !folder && size > 0 && name != "" && !strings.ContainsAny(name, "/\\\x00") {
			rows = append(rows, obj{"name": name, "id": id, "size": size, "modified": modified})
		}
	}
	if direct(p) {
		m := child(call(ctx, "/companions115", obj{"mount": mount, "path": remote, "folder_id": str(q, "folder_id")}), "data")
		if m == nil {
			return nil
		}
		entries, _ := m["content"].([]any)
		for _, raw := range entries {
			item, _ := raw.(obj)
			modified := int64(-1)
			if item["modified_ms"] != nil {
				modified = number(item, "modified_ms")
			}
			keep(str(item, "name"), str(item, "id"), item["is_dir"] == true, number(item, "size"), modified)
		}
		return obj{"items": rows}
	}
	for offset, pages := int64(0), 0; offset >= 0 && pages < 10; pages++ {
		page := list(ctx, p, mount, path.Dir(remote), obj{"offset": offset, "page_size": 200, "folder_id": str(q, "folder_id")})
		if page == nil {
			return nil
		}
		for _, item := range page["items"].([]obj) {
			keep(str(item, "name"), str(item, "id"), item["folder"] == true, number(item, "size"), number(item, "modified"))
		}
		offset = number(page, "next_offset")
	}
	return obj{"items": rows}
}

func stream(ctx context.Context, p, mount, remote string, q obj) obj {
	if !validPath(remote) || remote == "/" {
		return nil
	}
	body := obj{"mount": mount, "path": remote, "folder_id": str(q, "folder_id"), "id": str(q, "object_id")}
	var location string
	switch {
	case direct(p):
		r, why := ask(ctx, "/stat115", body)
		if r == nil {
			return obj{"reason": why}
		}
		item := child(r, "data")
		if str(item, "name") != path.Base(remote) || item["is_dir"] == true || body["id"] != "" && body["id"] != item["id"] {
			return nil
		}
		location = str(r, "stream")
	default:
		body["size"] = number(q, "size")
		body["modified"] = number(q, "modified")
		body["resolve_path"] = body["id"] == ""
		r, why := ask(ctx, "/archive-stream", body)
		if r == nil {
			return obj{"reason": why}
		}
		if r["expired"] == true {
			retry, cancel := context.WithTimeout(ctx, 18*time.Second)
			defer cancel()
			if !recoverTarget(retry, body, func(off int64) obj {
				return list(retry, p, mount, path.Dir(remote), obj{"offset": off, "folder_id": body["folder_id"], "page_size": 48, "order": "source", "refresh": off == 0})
			}) {
				return obj{"reason": "location_expired"}
			}
			r = call(retry, "/archive-stream", body)
		}
		item := child(r, "data")
		if str(item, "name") != path.Base(remote) || number(item, "size") <= 0 {
			return nil
		}
		location = str(item, "stream")
	}
	u, e := url.Parse(location)
	if e != nil || u.Scheme != "http" || u.Hostname() != "127.0.0.1" || u.Port() == "" || u.User != nil {
		return nil
	}
	return obj{"url": location}
}
func handle(ctx context.Context, q obj) obj {
	if str(q, "op") == "dlna" {
		return dlna(ctx, q)
	}
	p, mount, remote := str(q, "provider"), str(q, "mount"), str(q, "remote")
	if p == "smb" && str(q, "op") == "copy" {
		return copyShare(ctx, q)
	}
	if p == "webdav" && str(q, "op") == "copy" {
		return copyDAV(ctx, q)
	}
	driver := drivers[p]
	if driver == "" {
		return nil
	}
	if str(q, "op") == "login" {
		addition, err := authorize(ctx, p, q)
		if err != nil {
			return obj{"error": err.Error()}
		}
		return create(ctx, p, driver, addition)
	}
	if !mountPattern.MatchString(mount) {
		return nil
	}
	switch str(q, "op") {
	case "copy":
		return transfer(ctx, p, driver, mount, q)
	case "manage":
		if direct(p) {
			return manage(ctx, mount, q)
		}
	case "hidden":
		if p == "115_client" {
			return hidden(ctx, mount, q)
		}
	case "search", "searchresolve":
		if !validPath(remote) {
			return nil
		}
		body := obj{"mount": mount, "path": remote}
		for _, key := range []string{"query", "scope", "kind", "cursor", "refresh", "token"} {
			body[key] = q[key]
		}
		return child(call(ctx, "/"+str(q, "op"), body), "data")
	case "list":
		return list(ctx, p, mount, remote, q)
	case "thumbnail":
		// The small picture the drive already has of a listed file. Where it lies never leaves the core.
		return child(call(ctx, "/thumbnail", obj{"mount": mount, "id": str(q, "object_id"), "size": number(q, "size"), "modified_ms": number(q, "modified")}), "data")
	case "stream":
		return stream(ctx, p, mount, remote, q)
	case "beside":
		return companions(ctx, p, mount, remote, q)
	case "folder":
		return openDisc(p, mount, remote, q)
	case "remove":
		if id := number(q, "core_id"); id > 0 && (p != "115_client" || relock(mount)) && forget(mount, driver, id) {
			return obj{"ok": true}
		}
	}
	return nil
}

const limit = 8 << 20

func serve(input io.Reader, output io.Writer, dispatch func(context.Context, obj) obj) {
	var mu sync.Mutex
	var finishing sync.WaitGroup
	defer shutdown()
	defer func() {
		done := make(chan struct{})
		go func() { finishing.Wait(); close(done) }()
		select {
		case <-done:
		case <-time.After(36 * time.Second):
		}
	}()
	jobs := map[int64]context.CancelFunc{}
	controls := map[int64]chan obj{}
	defer func() {
		mu.Lock()
		defer mu.Unlock()
		for _, cancel := range jobs {
			cancel()
		}
	}()
	for {
		var n uint32
		if binary.Read(input, binary.LittleEndian, &n) != nil || n == 0 || n > limit {
			return
		}
		data := make([]byte, n)
		if _, e := io.ReadFull(input, data); e != nil {
			return
		}
		q := decode(string(data))
		clear(data)
		id := number(q, "job")
		if id < 1 || str(q, "op") == "shutdown" {
			return
		}
		mu.Lock()
		if str(q, "op") == "web_input" {
			if in := controls[id]; in != nil {
				select {
				case in <- q:
				default:
				}
			}
			mu.Unlock()
			continue
		}
		if str(q, "op") == "cancel" {
			if cancel := jobs[id]; cancel != nil {
				cancel()
			}
			mu.Unlock()
			continue
		}
		if jobs[id] != nil {
			mu.Unlock()
			continue // The original job still owns this reply ID.
		}
		if len(jobs) >= 32 {
			data, _ := json.Marshal(obj{"job": id, "error": "Too many active transfers"})
			err := binary.Write(output, binary.LittleEndian, uint32(len(data)))
			if err == nil {
				_, err = output.Write(data)
			}
			mu.Unlock()
			if err != nil {
				return
			}
			continue
		}
		duration := 20 * time.Minute
		if str(q, "op") == "copy" {
			duration = 24 * time.Hour
		}
		drain := str(q, "op") == "hidden" || str(q, "op") == "copy" || str(q, "op") == "manage"
		if drain {
			finishing.Add(1)
		}
		ctx, cancel := context.WithTimeout(context.Background(), duration)
		if str(q, "op") == "login" && q["vr"] == true {
			controls[id] = make(chan obj, 48)
			ctx = context.WithValue(ctx, controlKey{}, (<-chan obj)(controls[id]))
		}
		if str(q, "op") == "copy" || controls[id] != nil {
			ctx = context.WithValue(ctx, progressKey{}, notifier(func(msg obj) {
				msg["job"] = id
				b, _ := json.Marshal(msg)
				mu.Lock()
				defer mu.Unlock()
				if jobs[id] != nil && ctx.Err() == nil && binary.Write(output, binary.LittleEndian, uint32(len(b))) == nil {
					output.Write(b)
				}
			}))
		}
		jobs[id] = cancel
		mu.Unlock()
		go func() {
			defer cancel()
			if drain {
				defer finishing.Done()
			}
			var result obj
			func() { defer func() { _ = recover() }(); result = dispatch(ctx, q) }()
			if result == nil {
				result = obj{"error": "Connection failed"}
			}
			result["job"] = id
			data, _ := json.Marshal(result)
			if len(data) > limit {
				data, _ = json.Marshal(obj{"job": id, "error": "Folder too large"})
			}
			mu.Lock()
			defer mu.Unlock()
			delete(controls, id)
			delete(jobs, id)
			if binary.Write(output, binary.LittleEndian, uint32(len(data))) != nil {
				return
			}
			output.Write(data)
		}()
	}
}
func main() {
	if len(os.Args) == 2 && os.Args[1] == "--volume" {
		output := os.Stdout
		sink, err := os.OpenFile(os.DevNull, os.O_WRONLY, 0)
		if err != nil {
			return
		}
		os.Stdout, os.Stderr = sink, sink
		readVolume(os.Stdin, output)
		return
	}
	exe, e := os.Executable()
	if e != nil {
		return
	}
	programs = filepath.Dir(exe)
	home = programs
	if strings.EqualFold(filepath.Base(programs), "runtime") {
		home = filepath.Dir(programs)
		if launcher, err := os.Stat(filepath.Join(home, "Thru3D-PCVR.exe")); err != nil || !launcher.Mode().IsRegular() {
			return
		}
		home = filepath.Join(home, "user_data")
	}
	// Keep an old helper's cleanup from racing a new launcher or a direct
	// engine launch, even if the previous launcher has already exited.
	actual, e := filepath.EvalSymlinks(home)
	if e != nil {
		return
	}
	name, e := windows.UTF16PtrFromString("Local\\Thru3D-Cloud-" + fingerprint(strings.ToLower(actual)))
	if e != nil {
		return
	}
	lease, e := windows.CreateMutex(nil, false, name)
	if e != nil {
		return
	}
	defer windows.CloseHandle(lease)
	output := os.Stdout
	sink, e := os.OpenFile(os.DevNull, os.O_WRONLY, 0)
	if e != nil {
		return
	}
	os.Stdout = sink
	os.Stderr = sink
	dir, e := cloudProfile(actual)
	if e != nil || start(dir) != nil {
		return
	}
	recoverDAV()
	serve(os.Stdin, output, handle)
}
