package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"strings"
	"testing"
)

func TestDiscFolder(t *testing.T) {
	asked := []string{}
	f := &discFolder{provider: "115_open", mount: "/m", root: "/Film/BDMV", folders: map[string]string{"": "10"}, files: map[string]obj{},
		list: func(_ context.Context, p, mount, remote string, q obj) obj {
			asked = append(asked, remote+"#"+str(q, "folder_id"))
			if remote == "/Film/BDMV" {
				if number(q, "offset") == 0 {
					return obj{"items": []obj{{"name": "index.bdmv", "id": "1", "size": int64(5), "folder": false}}, "next_offset": int64(1)}
				}
				return obj{"items": []obj{{"name": "PLAYLIST", "id": "20", "folder": true}}, "next_offset": int64(-1)}
			}
			return obj{"items": []obj{{"name": "00001.mpls", "id": "21", "size": int64(7), "modified": int64(9)}}, "next_offset": int64(-1)}
		},
		stream: func(_ context.Context, p, mount, remote string, q obj) obj {
			if str(q, "object_id") == "1" {
				return obj{"reason": "login_required"}
			}
			return obj{"url": "http://127.0.0.1:1" + remote + "#" + str(q, "folder_id") + "/" + str(q, "object_id")}
		}}
	door := &discDoor{}
	base := door.add(f)
	get := func(address string) (int, string) {
		answer, err := http.Get(address)
		if err != nil {
			t.Fatal(err)
		}
		defer answer.Body.Close()
		var value any
		_ = json.NewDecoder(answer.Body).Decode(&value)
		return answer.StatusCode, marshal(value)
	}
	at := func(what, inside string) (int, string) { return get(base + "/" + what + "?path=" + url.QueryEscape(inside)) }
	if status, _ := at("list", "PLAYLIST"); status != 404 {
		t.Fatal("A folder no listing named", status)
	}
	if status, rows := at("list", ""); status != 200 || !strings.Contains(rows, "index.bdmv") || !strings.Contains(rows, "PLAYLIST") || strings.Contains(rows, "\"id\"") {
		t.Fatal("Both pages", status, rows)
	}
	if status, _ := at("open", "PLAYLIST/00001.mpls"); status != 404 {
		t.Fatal("A file no listing named", status)
	}
	if status, _ := at("list", "PLAYLIST"); status != 200 || asked[len(asked)-1] != "/Film/BDMV/PLAYLIST#20" {
		t.Fatal("The folder's own ID", status, asked)
	}
	if status, found := at("open", "PLAYLIST/00001.mpls"); status != 200 || !strings.Contains(found, "/Film/BDMV/PLAYLIST/00001.mpls#20/21") {
		t.Fatal("A file inside", status, found)
	}
	if status, why := at("open", "index.bdmv"); status != 502 || !strings.Contains(why, "login_required") {
		t.Fatal("Why a file was refused", status, why)
	}
	for _, bad := range []string{"../x", "/index.bdmv", "PLAYLIST/../../x", "a\\b"} {
		if status, _ := at("open", bad); status != 404 {
			t.Fatal("Outside the folder", bad, status)
		}
	}
	if status, _ := get(strings.Replace(base, "127.0.0.1", "localhost", 1) + "/list"); status != 404 {
		t.Fatal("Another name for this PC", status)
	}
	if status, _ := get(base[:len(base)-1] + "/list"); status != 404 {
		t.Fatal("Another key", status)
	}
	for i := 0; i < 8; i++ {
		door.add(&discFolder{})
	}
	if status, _ := at("list", ""); status != 404 {
		t.Fatal("Only the last few stay open", status)
	}
}
