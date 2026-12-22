package main

import (
	"bufio"
	"context"
	"encoding/json"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

type controlKey struct{}

// Start a fresh InPrivate host. Never pass grant URLs or results on the command line.
func (g *grant) open(ctx context.Context, raw string, review obj) error {
	if g.navigate(raw, true) != "allow" {
		return denied
	}
	cmd := exec.CommandContext(ctx, filepath.Join(programs, "Thru3D-Login.exe"))
	cmd.SysProcAttr = &syscall.SysProcAttr{CreationFlags: 0x08000000}
	input, e := cmd.StdinPipe()
	if e != nil {
		return unavailable
	}
	output, e := cmd.StdoutPipe()
	if e != nil {
		return unavailable
	}
	// EOF lets the login host dispose WebView2 and its single-use profile.
	cmd.Cancel = input.Close
	cmd.WaitDelay = 12 * time.Second
	if cmd.Start() != nil {
		return unavailable
	}
	defer func() {
		input.Close()
		timer := time.AfterFunc(10*time.Second, func() { cmd.Process.Kill() })
		cmd.Wait()
		timer.Stop()
	}()
	enc := json.NewEncoder(input)
	in, vr := ctx.Value(controlKey{}).(<-chan obj)
	notify, _ := ctx.Value(progressKey{}).(notifier)
	route, _ := ctx.Value(grantRouteKey{}).(obj)
	if enc.Encode(obj{"url": raw, "provider": g.p, "review": review, "vr": vr, "server": str(route, "server"), "bypass": str(route, "bypass")}) != nil {
		return unavailable
	}
	scanner := bufio.NewScanner(output)
	scanner.Buffer(make([]byte, 4096), 3<<20)
	for scanner.Scan() {
		m := decode(scanner.Text())
		action := "block"
		switch str(m, "event") {
		case "preview":
			if !vr || notify == nil || ctx.Err() != nil {
				return closed
			}
			// Never pass URLs, form values or a browser profile to the player.
			notify(obj{"progress": 0, "web": true, "frame": str(m, "frame"), "editing": m["editing"] == true,
				"height": number(m, "height"), "scroll_range": number(m, "range"), "scroll_y": number(m, "top")})
			batch := []obj{}
		drain:
			for len(batch) < 48 {
				select {
				case c := <-in:
					batch = append(batch, c)
				default:
					break drain
				}
			}
			if enc.Encode(batch) != nil {
				return closed
			}
			continue
		case "failed":
			return unavailable
		case "runtime_missing":
			return runtimeMissing
		case "navigation":
			action = g.navigate(str(m, "url"), m["main"] == true)
		case "review":
			k := str(m, "credit_key")
			if g.p == "thunder" && g.challenge == "review" && good(k) && len(k) <= 8192 {
				g.result = obj{"credit_key": k}
				action = "done"
			}
		case "session":
			// Only the session just created in this dedicated 115 sign-in window.
			if g.p == "115_client" {
				var fields []string
				for _, key := range []string{"UID", "CID", "SEID", "KID"} {
					val := str(m, key)
					if key == "KID" && val == "" {
						continue
					}
					if !good(val) || strings.ContainsAny(val, "; ") {
						return denied
					}
					fields = append(fields, key+"="+val)
				}
				g.result = obj{"cookie": strings.Join(fields, "; "), "root_folder_id": "0"}
				action = "done"
			}
		default:
			return closed
		}
		if enc.Encode(action) != nil {
			return closed
		}
		if action == "done" {
			return nil
		}
	}
	return closed
}
