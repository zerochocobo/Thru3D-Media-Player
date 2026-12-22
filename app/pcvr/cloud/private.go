package main

import (
	"context"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"sync"
	"time"

	"github.com/google/uuid"
)

// The account's mount, not a particular UI panel, owns the provider switch.
// Never disclose owner or pass a stream lease to an account snapshot.
type vault struct {
	sync.Mutex
	owner         string
	closing       bool
	ticket, lease string
	deadline      time.Time
}

var vaults sync.Map
var securityKey = regexp.MustCompile("^[0-9]{6}$")
var privateName = regexp.MustCompile("^Private[.][a-z0-9]{2,5}$")
var hiddenCall = func(body obj) obj {
	return child(call(context.Background(), "/hidden115", body), "data")
}

func session(mount string) *vault {
	v, _ := vaults.LoadOrStore(mount, &vault{})
	return v.(*vault)
}

// One fixed marker per opaque mount, no media, account name or secret.
// A helper restart loses the in-memory driver flag, never the obligation to close.
func marker(mount string) string { return filepath.Join(home, "pcvr-relock-"+mount[1:]+".pending") }
func arm(mount string) bool {
	if !mountPattern.MatchString(mount) {
		return false
	}
	f, e := os.OpenFile(marker(mount), os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if e != nil {
		return false
	}
	_, e = f.WriteString("pcvr-relock-v1")
	syncErr := f.Sync()
	return f.Close() == nil && e == nil && syncErr == nil
}
func (s *vault) lockDrive(mount string) bool {
	s.ticket, s.lease = "", ""
	if s.owner == "" {
		if _, e := os.Stat(marker(mount)); os.IsNotExist(e) && !s.closing {
			return true
		}
		s.owner = uuid.NewString()
	}
	s.closing = true
	if hiddenCall(obj{"action": "close", "mount": mount, "owner": s.owner, "id": "pcvr-relock"}) == nil {
		return false
	}
	file := marker(mount)
	if info, e := os.Lstat(file); e == nil {
		if !info.Mode().IsRegular() {
			return false
		}
		if info.Size() == int64(len("pcvr-relock-v1")) {
			if b, e := os.ReadFile(file); e == nil && string(b) == "pcvr-relock-v1" {
				if os.Remove(file) != nil {
					return false
				}
			} else if os.Rename(file, file+"."+uuid.NewString()+".recovered") != nil {
				return false
			}
		} else if os.Rename(file, file+"."+uuid.NewString()+".recovered") != nil {
			return false
		}
	} else if !os.IsNotExist(e) {
		return false
	}
	s.owner = ""
	s.closing = false
	return true
}
func relock(mount string) bool {
	s := session(mount)
	s.Lock()
	defer s.Unlock()
	return s.lockDrive(mount)
}
func shutdown() {
	var wg sync.WaitGroup
	vaults.Range(func(key, _ any) bool {
		wg.Add(1)
		go func() { defer wg.Done(); relock(key.(string)) }()
		return true
	})
	done := make(chan struct{})
	go func() { wg.Wait(); close(done) }()
	select {
	case <-done:
	case <-time.After(38 * time.Second):
	}
}
func hidden(ctx context.Context, mount string, q obj) obj {
	s := session(mount)
	s.Lock()
	defer s.Unlock()
	action := str(q, "action")
	if action == "close" {
		if s.owner == "" {
			s.closing = true
		}
		if !s.lockDrive(mount) {
			return obj{"locking": true}
		}
		return obj{"closed": true}
	}
	if ctx.Err() != nil || s.closing {
		return obj{"locking": s.closing}
	}
	body := obj{"mount": mount, "action": action, "id": str(q, "id")}
	switch action {
	case "unlock":
		if s.owner != "" || !securityKey.MatchString(str(q, "key")) || !validPath(str(q, "id")) {
			return nil
		}
		if !arm(mount) {
			s.closing = true
			return obj{"locking": true}
		}
		s.owner = uuid.NewString()
		body["key"] = q["key"]
		delete(q, "key")
	case "resume", "parent", "prev", "next", "pick":
		if s.owner == "" {
			return obj{"closed": true}
		}
	case "consume":
		if s.owner == "" || s.ticket == "" || str(q, "ticket") != s.ticket || !time.Now().Before(s.deadline) {
			return nil
		}
		stream := s.lease
		s.ticket, s.lease = "", ""
		return obj{"url": stream}
	default:
		return nil
	}
	body["owner"] = s.owner
	data := hiddenCall(body)
	delete(body, "key")
	if data == nil || ctx.Err() != nil {
		if action == "unlock" && !s.lockDrive(mount) {
			return obj{"locking": true}
		}
		return nil
	}
	s.ticket, s.lease = "", ""
	link := str(data, "stream")
	if link == "" {
		if _, ok := data["items"].([]any); !ok {
			return nil
		}
		return obj{"page": data}
	}
	u, e := url.Parse(link)
	name, public := str(data, "name"), str(data, "public_path")
	if e != nil || u.Scheme != "http" || u.Hostname() != "127.0.0.1" || u.Port() == "" || u.User != nil || number(data, "size") <= 0 {
		return nil
	}
	if public == "" {
		if !privateName.MatchString(name) {
			return nil
		}
	} else if !validPath(public) || public == "/" || path.Base(public) != name {
		return nil
	}
	s.ticket, s.lease, s.deadline = uuid.NewString(), link, time.Now().Add(30*time.Second)
	return obj{"ticket": s.ticket, "name": name, "public_path": public}
}
