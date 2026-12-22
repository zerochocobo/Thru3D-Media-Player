package main

import (
	"context"
	"crypto/sha256"
	"fmt"
	"path"
	"regexp"
	"sort"
	"strings"
	"unicode"
	"unicode/utf8"
)

var objectID = regexp.MustCompile("^[1-9][0-9]*$")
var deviceName = regexp.MustCompile("(?i)^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])([.]|$)")
var manageCall = call

func fingerprint(v any) string { return fmt.Sprintf("%x", sha256.Sum256([]byte(marshal(v)))) }
func changed() obj             { return obj{"state": "error", "error": "Cloud file changed. Refresh the folder"} }
func manage(ctx context.Context, mount string, q obj) obj {
	remote, id, folder := str(q, "remote"), str(q, "object_id"), q["folder"] == true
	if !validPath(remote) || remote == "/" || !objectID.MatchString(id) || ctx.Err() != nil {
		return nil
	}
	t := obj{"mount": mount, "path": remote, "folder_id": str(q, "folder_id"), "id": id, "folder": folder, "size": number(q, "size"), "modified": number(q, "modified")}
	action := str(q, "action")
	if action == "rename_prepare" || action == "rename" {
		return rename(ctx, t, q, action == "rename_prepare")
	}
	if folder {
		plan := fingerprint(t)
		if action == "delete_prepare" {
			return obj{"state": "ready", "preview": true, "counts_known": false, "plan": plan}
		}
		if action == "delete" && str(q, "plan") != plan {
			return changed()
		}
	}
	if action == "delete" {
		result := manageCall(ctx, "/remove115", t)
		if number(result, "code") == 200 {
			return obj{"state": "ready", "deleted": true}
		}
		if result["delete_started"] == false {
			if result["delete_reason"] == "changed" {
				return changed()
			}
			return obj{"state": "error", "error": "File deletion failed"}
		}
	} else if action != "delete_status" {
		return nil
	}
	// Only a read by immutable ID may resolve an ambiguous write.
	data := child(manageCall(ctx, "/exists115", t), "data")
	if data["exists"] == false {
		return obj{"state": "ready", "deleted": true, "exists": false}
	}
	if data["exists"] == true && action == "delete_status" {
		return obj{"state": "ready", "exists": true}
	}
	return obj{"state": "uncertain", "error": "Delete result needs checking"}
}

func validStem(s string) bool {
	return s != "" && len(s) <= 200 && utf8.RuneCountInString(s) <= 160 && strings.TrimSpace(s) == s &&
		!strings.HasPrefix(s, ".") && !strings.HasSuffix(s, ".") && !strings.ContainsAny(s, "/\\:*?\"<>|#%") &&
		strings.IndexFunc(s, unicode.IsControl) < 0 && !deviceName.MatchString(s)
}

func candidates(ctx context.Context, t obj, queries []string) ([]obj, bool) {
	parent := path.Dir(str(t, "path"))
	m := child(manageCall(ctx, "/matches115", obj{"mount": t["mount"], "path": parent, "folder_id": t["folder_id"], "queries": queries}), "data")
	rows, ok := m["content"].([]any)
	result := []obj{}
	for _, r := range rows {
		a, _ := r.(obj)
		if !objectID.MatchString(str(a, "id")) || !validPath("/"+str(a, "name")) || strings.Contains(str(a, "name"), "/") {
			return nil, false
		}
		result = append(result, a)
	}
	return result, ok
}

func rename(ctx context.Context, t, q obj, preview bool) obj {
	from := path.Base(str(t, "path"))
	folder := t["folder"] == true
	stem := from
	if !folder {
		stem = strings.TrimSuffix(from, path.Ext(from))
	}
	name := str(q, "new_name")
	if !validStem(name) || stem == "" || strings.EqualFold(stem, name) {
		return obj{"state": "error", "error": "Invalid file name"}
	}
	queries := []string{stem, name}
	rows, ok := candidates(ctx, t, queries)
	if !ok {
		return changed()
	}
	var selected obj
	extras := []obj{}
	names := map[string]bool{}
	for _, r := range rows {
		n := str(r, "name")
		lower := strings.ToLower(n)
		if names[lower] {
			return changed()
		}
		names[lower] = true
		if n == from && r["id"] == t["id"] && r["is_dir"] == folder {
			if !folder && (number(r, "size") != number(t, "size") || number(r, "modified_ms") != number(t, "modified")) {
				return changed()
			}
			selected = r
		} else if !folder && q["include_same_name"] == true && !strings.EqualFold(n, "VIDEO_TS.IFO") && r["is_dir"] == false && path.Ext(n) != "" && strings.EqualFold(strings.TrimSuffix(n, path.Ext(n)), stem) {
			extras = append(extras, r)
		}
	}
	if selected == nil || len(extras) > 64 {
		return changed()
	}
	sort.Slice(extras, func(i, j int) bool { return str(extras[i], "name") < str(extras[j], "name") })
	originals := append([]obj{selected}, extras...)
	moves := []obj{}
	for _, r := range originals {
		n := str(r, "name")
		dst := name
		if !folder {
			dst += path.Ext(n)
		}
		if r["can_rename"] != true {
			return changed()
		}
		if names[strings.ToLower(dst)] {
			return obj{"state": "error", "error": "A file with that name already exists"}
		}
		names[strings.ToLower(dst)] = true
		moves = append(moves, obj{"from": n, "to": dst, "size": r["size"]})
	}
	plan := fingerprint([]any{t, originals, moves})
	if preview {
		return obj{"state": "ready", "preview": true, "plan": plan, "moves": moves}
	}
	if str(q, "plan") != plan {
		return changed()
	}
	inspect := func(i int) int {
		rows, ok := candidates(ctx, t, queries)
		if !ok {
			return -1
		}
		orig, m := originals[i], moves[i]
		seen := -1
		for _, r := range rows {
			if r["id"] == orig["id"] {
				if r["is_dir"] != orig["is_dir"] || r["can_rename"] != true || (!folder && (number(r, "size") != number(orig, "size") || number(r, "modified_ms") != number(orig, "modified_ms"))) {
					return -1
				}
				if r["name"] == m["from"] {
					seen = 0
				} else if r["name"] == m["to"] {
					seen = 1
				}
			} else if strings.EqualFold(str(r, "name"), str(m, "from")) || strings.EqualFold(str(r, "name"), str(m, "to")) {
				return -1
			}
		}
		return seen
	}
	apply := func(i int, rollback bool) bool {
		r, m := originals[i], moves[i]
		src, dst, before := str(m, "from"), str(m, "to"), 0
		if rollback {
			src, dst, before = dst, src, 1
		}
		if inspect(i) != before || ctx.Err() != nil {
			return false
		}
		manageCall(ctx, "/rename115", obj{"mount": t["mount"], "path": path.Join(path.Dir(str(t, "path")), src), "folder_id": t["folder_id"], "id": r["id"], "folder": folder, "size": r["size"], "modified": r["modified_ms"], "new_name": dst})
		return inspect(i) == 1-before
	}
	for i := range moves {
		if !apply(i, false) {
			for j := i; j >= 0; j-- {
				if inspect(j) == 1 {
					apply(j, true)
				}
			}
			remaining, unknown := []obj{}, []obj{}
			for j := range moves[:i+1] {
				switch inspect(j) {
				case 1:
					remaining = append(remaining, moves[j])
				case -1:
					unknown = append(unknown, moves[j])
				}
			}
			return obj{"state": "error", "error": "Rename result needs checking", "partial": len(remaining) > 0, "remaining": remaining, "unknown_moves": unknown}
		}
	}
	return obj{"state": "ready", "renamed": true, "new_title": moves[0]["to"], "moves": moves}
}
