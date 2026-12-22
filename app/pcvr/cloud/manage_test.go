package main

import (
	"context"
	"strings"
	"testing"
	"time"
)

const fixtureMount = "/d1c1fd75-9fb2-4d5c-8eb7-5f62da3d6b89"

func TestPrivateCancellationAndLease(t *testing.T) {
	previous := home
	home = t.TempDir()
	defer func() { home = previous }()
	old := hiddenCall
	defer func() { hiddenCall = old; vaults.Delete(fixtureMount) }()
	unlock := func() obj { return obj{"action": "unlock", "id": "/", "key": "012345"} }
	failClose := false
	cancelNext := false
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	calls := 0
	hiddenCall = func(q obj) obj {
		if len(str(q, "owner")) != 36 {
			t.Fatal("owner")
		}
		switch str(q, "action") {
		case "unlock":
			if cancelNext {
				cancel()
			}
			return obj{"items": []any{}}
		case "close":
			calls++
			if failClose {
				return nil
			}
			return obj{}
		case "pick":
			return obj{"stream": "http://127.0.0.1:1234/local", "name": "Private.mkv", "size": 80}
		}
		return nil
	}
	if hidden(ctx, fixtureMount, obj{"action": "unlock", "key": "abcdef", "id": "/"}) != nil {
		t.Fatal("invalid key")
	}
	if hidden(ctx, fixtureMount, unlock())["page"] == nil {
		t.Fatal("unlock")
	}
	pick := hidden(ctx, fixtureMount, obj{"action": "pick", "id": "321"})
	if strings.Contains(marshal(pick), "127.0.0.1") {
		t.Fatal("leaked")
	}
	consume := obj{"action": "consume", "ticket": pick["ticket"]}
	if hidden(ctx, fixtureMount, consume)["url"] == nil || hidden(ctx, fixtureMount, consume) != nil {
		t.Fatal("ticket reuse")
	}
	pick = hidden(ctx, fixtureMount, obj{"action": "pick", "id": "321"})
	consume["ticket"] = pick["ticket"]
	session(fixtureMount).deadline = time.Now().Add(-time.Minute)
	if hidden(ctx, fixtureMount, consume) != nil {
		t.Fatal("expired ticket")
	}
	failClose = true
	if relock(fixtureMount) || hidden(ctx, fixtureMount, unlock())["locking"] != true {
		t.Fatal("failed close must block")
	}
	failClose = false
	if !relock(fixtureMount) {
		t.Fatal("retry")
	}
	if !arm(fixtureMount) {
		t.Fatal("restart marker")
	}
	vaults.Delete(fixtureMount)
	if hidden(ctx, fixtureMount, obj{"action": "close"})["closed"] != true || calls != 3 {
		t.Fatal("lost owner must request real close")
	}
	cancelNext = true
	if hidden(ctx, fixtureMount, unlock()) != nil || calls != 4 || session(fixtureMount).owner != "" {
		t.Fatal("cancelled late unlock")
	}
}

func TestDeleteIdentityNoReplay(t *testing.T) {
	old := manageCall
	defer func() { manageCall = old }()
	writes := 0
	exists := true
	manageCall = func(ctx context.Context, route string, q obj) obj {
		if q["id"] != "111" || q["folder_id"] != "42" || q["path"] != "/old/movie" {
			t.Fatal("identity")
		}
		switch route {
		case "/remove115":
			writes++
			return obj{"code": 500, "delete_started": true}
		case "/exists115":
			return obj{"data": obj{"exists": exists}}
		}
		t.Fatal(route)
		return nil
	}
	q := obj{"action": "delete_prepare", "remote": "/old/movie", "folder": true, "object_id": "111", "folder_id": "42"}
	plan := manage(t.Context(), fixtureMount, q)
	q["action"] = "delete"
	q["plan"] = plan["plan"]
	q["object_id"] = "112"
	if manage(t.Context(), fixtureMount, q)["state"] != "error" || writes != 0 {
		t.Fatal("stale preview")
	}
	q["object_id"] = "111"
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if manage(ctx, fixtureMount, q) != nil || writes != 0 {
		t.Fatal("cancelled")
	}
	if manage(t.Context(), fixtureMount, q)["state"] != "uncertain" || writes != 1 {
		t.Fatal("unknown result")
	}
	q["action"] = "delete_status"
	exists = false
	if manage(t.Context(), fixtureMount, q)["deleted"] != true || writes != 1 {
		t.Fatal("replay")
	}
	q["remote"] = "/"
	if manage(t.Context(), fixtureMount, q) != nil {
		t.Fatal("root")
	}
}

func TestCompanionPlanAndRollback(t *testing.T) {
	old := manageCall
	defer func() { manageCall = old }()
	a := obj{"name": "Movie.mp4", "id": "11", "is_dir": false, "size": 90, "modified_ms": 40, "can_rename": true}
	b := obj{"name": "Movie.srt", "id": "12", "is_dir": false, "size": 23, "modified_ms": 30, "can_rename": true}
	writes := 0
	manageCall = func(ctx context.Context, route string, q obj) obj {
		switch route {
		case "/matches115":
			return decode(marshal(obj{"data": obj{"content": []obj{a, b}}}))
		case "/rename115":
			writes++
			if q["id"] == "11" {
				a["name"] = q["new_name"]
			}
			return nil
		}
		t.Fatal(route)
		return nil
	}
	q := obj{"action": "rename_prepare", "remote": "/Movie.mp4", "object_id": "11", "size": 90, "modified": 40, "new_name": "Updated", "include_same_name": true}
	preview := manage(t.Context(), fixtureMount, q)
	if len(preview["moves"].([]obj)) != 2 {
		t.Fatal("companions")
	}
	q["action"] = "rename"
	q["plan"] = preview["plan"]
	b["id"] = "13"
	if manage(t.Context(), fixtureMount, q)["state"] != "error" || writes != 0 {
		t.Fatal("replacement")
	}
	b["id"] = "12"
	if manage(t.Context(), fixtureMount, q)["state"] != "error" || writes != 3 || a["name"] != "Movie.mp4" {
		t.Fatal("rollback")
	}
}
