package pikpak_open

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

const testVerifier = "0123456789abcdef0123456789abcdef0123456789abcdef"

func serve(t *testing.T, handler http.HandlerFunc) {
	server := httptest.NewServer(handler)
	t.Cleanup(server.Close)
	oldUser, oldDrive := userBase, driveBase
	userBase, driveBase = server.URL, server.URL
	t.Cleanup(func() { userBase, driveBase = oldUser, oldDrive })
}

func TestPlayerPikPakCodeExchange(t *testing.T) {
	serve(t, func(w http.ResponseWriter, r *http.Request) {
		r.ParseForm()
		if r.URL.Path != "/v1/auth/token" || r.Header.Get("Content-Type") != "application/x-www-form-urlencoded" ||
			r.PostForm.Get("grant_type") != "authorization_code" || r.PostForm.Get("client_id") != ClientID ||
			r.PostForm.Get("code") != "c" || r.PostForm.Get("code_verifier") != testVerifier || r.PostForm.Get("redirect_uri") != RedirectURI {
			t.Errorf("exchange %s %v %v", r.URL.Path, r.PostForm, r.Header)
		}
		w.Write([]byte(`{"token_type":"Bearer","access_token":"a","refresh_token":"r","expires_in":7200,"sub":"u"}`))
	})
	done, err := PlayerAuth(context.Background(), PlayerAuthRequest{ClientID: ClientID, Code: "c", CodeVerifier: testVerifier})
	if err != nil || done.Credential.RefreshToken != "r" {
		t.Fatalf("exchange %+v %v", done, err)
	}
	for _, request := range []PlayerAuthRequest{{ClientID: "other", Code: "c", CodeVerifier: testVerifier},
		{ClientID: ClientID, Code: "c", CodeVerifier: "short"}, {ClientID: ClientID, CodeVerifier: testVerifier}} {
		if _, err := PlayerAuth(context.Background(), request); err == nil {
			t.Fatalf("invalid request accepted %+v", request)
		}
	}
}

func TestPlayerPikPakCodeRejected(t *testing.T) {
	serve(t, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(400)
		w.Write([]byte(`{"error":"invalid_grant","error_code":4126,"error_description":"free text 13100000000"}`))
	})
	_, err := PlayerAuth(context.Background(), PlayerAuthRequest{ClientID: ClientID, Code: "c", CodeVerifier: testVerifier})
	if err == nil || err.Error() != "pikpak sign-in declined (invalid_grant)" {
		t.Fatalf("rejection %v", err)
	}
}

func TestPlayerPikPakListingAndPlayback(t *testing.T) {
	refreshes := 0
	serve(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/auth/token" {
			r.ParseForm()
			if r.PostForm.Get("grant_type") != "refresh_token" || r.PostForm.Get("client_id") != ClientID {
				t.Errorf("refresh %v", r.PostForm)
			}
			refreshes++
			w.Write([]byte(`{"access_token":"token` + string(rune('0'+refreshes)) + `","refresh_token":"r` + string(rune('1'+refreshes)) + `","expires_in":7200}`))
			return
		}
		// The first token is reported invalid once; the driver refreshes and retries.
		if r.Header.Get("Authorization") == "Bearer token1" {
			w.WriteHeader(401)
			w.Write([]byte(`{"error":"unauthenticated","error_code":16,"error_description":"free text"}`))
			return
		}
		query := r.URL.Query()
		switch r.URL.Path {
		case "/drive/v1/files":
			if query.Get("limit") != "100" || !strings.Contains(query.Get("filters"), "PHASE_TYPE_COMPLETE") {
				t.Errorf("list query %v", query)
			}
			switch {
			case query.Get("parent_id") == "" && query.Get("page_token") == "":
				// Three rows in one native batch, then a further native page.
				w.Write([]byte(`{"files":[{"id":"d1","kind":"drive#folder","name":"Movies"},` +
					`{"id":"x1","kind":"drive#file","name":"..","size":"5"},` +
					`{"id":"f0","kind":"drive#file","name":"top.mkv","size":"7","thumbnail_link":"https://pictures.example/f0","modified_time":"2026-12-01T10:00:00Z"}],"next_page_token":"p2"}`))
			case query.Get("parent_id") == "" && query.Get("page_token") == "p2":
				w.Write([]byte(`{"files":[{"id":"f9","kind":"drive#file","name":"last.mp4","size":"3"}],"next_page_token":""}`))
			case query.Get("parent_id") == "d1":
				w.Write([]byte(`{"files":[{"id":"f2","kind":"drive#file","name":"c.mp4","size":"9","parent_id":"d1"}]}`))
			default:
				t.Errorf("unexpected list %v", query)
			}
		case "/drive/v1/files/f2":
			if query.Get("usage") == "FETCH" {
				w.Write([]byte(`{"id":"f2","kind":"drive#file","name":"c.mp4","size":"9","parent_id":"d1",` +
					`"web_content_link":"https://dl.example/c.mp4?sig=1","medias":[{"is_origin":false,"link":{"url":"https://dl.example/720.mp4"}}]}`))
				return
			}
			w.Write([]byte(`{"id":"f2","kind":"drive#file","name":"c.mp4","size":"9","parent_id":"d1"}`))
		case "/drive/v1/files/d1":
			w.Write([]byte(`{"id":"d1","kind":"drive#folder","name":"Movies","parent_id":""}`))
		case "/drive/v1/files/gone":
			w.WriteHeader(404)
			w.Write([]byte(`{"error":"file_not_found","error_code":3}`))
		default:
			t.Errorf("unexpected path %s", r.URL.Path)
		}
	})
	d := &PlayerPikPak{PlayerCredential: PlayerCredential{RefreshToken: "r1"}}
	if err := d.Init(context.Background()); err != nil || d.RefreshToken != "r2" {
		t.Fatalf("init %v %q", err, d.RefreshToken)
	}
	root := &model.Object{IsFolder: true}
	rows, next, _, err := d.PlayerPageSized(context.Background(), root, "", "source", 1)
	if err != nil || next == "" || len(rows) != 1 || rows[0].GetName() != "Movies" || !rows[0].IsDir() {
		t.Fatalf("first page %v %q %v", rows, next, err)
	}
	if refreshes != 2 || d.RefreshToken != "r3" {
		t.Fatalf("expected one retry refresh with rotation, got %d refreshes, %q", refreshes, d.RefreshToken)
	}
	// The unaddressable name is skipped; the batch tail and the next native page follow.
	rows, next, _, err = d.PlayerPageSized(context.Background(), root, next, "source", 1)
	if err != nil || len(rows) != 1 || rows[0].GetID() != "f0" || rows[0].GetSize() != 7 || rows[0].ModTime().IsZero() {
		t.Fatalf("second page %v %q %v", rows, next, err)
	}
	if picture, _ := model.GetThumb(rows[0]); picture != "https://pictures.example/f0" {
		t.Fatalf("listed picture %q", picture)
	}
	rows, next, _, err = d.PlayerPageSized(context.Background(), root, next, "source", 1)
	if err != nil || next != "" || len(rows) != 1 || rows[0].GetID() != "f9" {
		t.Fatalf("third page %v %q %v", rows, next, err)
	}
	if picture, _ := model.GetThumb(rows[0]); picture != "" {
		t.Fatalf("no picture was listed, got %q", picture)
	}
	if _, _, _, err := d.PlayerPageSized(context.Background(), root, "not base64!", "source", 1); err == nil {
		t.Fatal("bad cursor accepted")
	}
	folder, err := d.PlayerFolder(context.Background(), "/Movies", "")
	if err != nil || folder.GetID() != "d1" {
		t.Fatalf("folder %v %v", folder, err)
	}
	all, err := d.List(context.Background(), folder, model.ListArgs{})
	if err != nil || len(all) != 1 || all[0].GetID() != "f2" {
		t.Fatalf("list %v %v", all, err)
	}
	file, _, err := d.PlayerArchiveTarget(context.Background(), "/Movies/c.mp4", "f2")
	if err != nil || file.GetSize() != 9 {
		t.Fatalf("target %v %v", file, err)
	}
	if _, _, err := d.PlayerArchiveTarget(context.Background(), "/c.mp4", "f2"); err == nil {
		t.Fatal("moved file accepted")
	}
	if _, _, err := d.PlayerArchiveTarget(context.Background(), "/Movies/gone.mp4", "gone"); err == nil || err.Error() != "cloud file not found" {
		t.Fatalf("missing file %v", err)
	}
	link, err := d.Link(context.Background(), file, model.LinkArgs{})
	if err != nil || link.URL != "https://dl.example/c.mp4?sig=1" || link.Concurrency != linkConcurrency || link.PartSize != linkPartSize {
		t.Fatalf("link %+v %v", link, err)
	}
}

func TestPlayerPikPakRefreshFailureKeepsItsReason(t *testing.T) {
	for _, c := range []struct {
		status     int
		body, want string
	}{
		{400, `{"error":"invalid_grant","error_code":4126,"error_description":"free text"}`, "pikpak sign in required; refresh declined (invalid_grant)"},
		{401, `{}`, "pikpak sign in required; refresh declined (HTTP 401)"},
		{502, `<html>bad gateway</html>`, "pikpak sign-in unavailable (HTTP 502)"},
		{503, `{}`, "pikpak sign-in unavailable (HTTP 503)"},
	} {
		serve(t, func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(c.status); w.Write([]byte(c.body)) })
		d := &PlayerPikPak{PlayerCredential: PlayerCredential{RefreshToken: "r"}}
		if err := d.Init(context.Background()); err == nil || err.Error() != c.want {
			t.Fatalf("%d %s: %v", c.status, c.body, err)
		}
	}
}

func TestPlayerPikPakWithdrawnAccess(t *testing.T) {
	serve(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/auth/token" {
			w.Write([]byte(`{"access_token":"a","refresh_token":"r","expires_in":7200}`))
			return
		}
		w.WriteHeader(403)
		w.Write([]byte(`{"error":"permission_denied","error_code":7}`))
	})
	d := &PlayerPikPak{PlayerCredential: PlayerCredential{RefreshToken: "r"}}
	if err := d.Init(context.Background()); err != nil {
		t.Fatal(err)
	}
	if _, _, _, err := d.PlayerPageSized(context.Background(), &model.Object{IsFolder: true}, "", "source", 10); err == nil ||
		!strings.Contains(err.Error(), "sign in required") {
		t.Fatalf("withdrawn %v", err)
	}
}

// Seen with a real account: the files of one numbered series come as 671, 580, 747, 426.
func TestPlayerPikPakNamesComeInNumberOrder(t *testing.T) {
	asked := 0
	serve(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/v1/auth/token" {
			w.Write([]byte(`{"access_token":"token","refresh_token":"r2","expires_in":7200}`))
			return
		}
		asked++
		start, _ := strconv.Atoi(r.URL.Query().Get("page_token"))
		var files []map[string]any
		for i := start; i < min(start+100, 201); i++ {
			files = append(files, map[string]any{"id": fmt.Sprintf("f%d", i), "kind": "drive#file", "name": fmt.Sprintf("%d.mp4", i*80%201+1), "size": "1",
				"modified_time": time.Date(2026, 1, 1, 0, i*80%201, 0, 0, time.UTC).Format(time.RFC3339)})
		}
		next := ""
		if start+100 < 201 {
			next = strconv.Itoa(start + 100)
		}
		json.NewEncoder(w).Encode(map[string]any{"files": files, "next_page_token": next})
	})
	d := &PlayerPikPak{PlayerCredential: PlayerCredential{RefreshToken: "r1"}}
	if err := d.Init(context.Background()); err != nil {
		t.Fatal(err)
	}
	dir := &model.Object{ID: "numbered", IsFolder: true}
	for _, size := range []int{48, 100} {
		for _, order := range []string{"name_asc", "name_desc", "modified_asc", "modified_desc"} {
			var names []string
			for cursor := ""; ; {
				rows, next, _, err := d.PlayerPageSized(context.Background(), dir, cursor, order, size)
				if err != nil {
					t.Fatal(size, order, cursor, err)
				}
				for _, row := range rows {
					names = append(names, row.GetName())
				}
				if cursor = next; cursor == "" {
					break
				}
			}
			if len(names) != 201 {
				t.Fatal(size, order, len(names))
			}
			for i, name := range names {
				number := i + 1
				if strings.HasSuffix(order, "_desc") {
					number = 201 - i
				}
				if name != fmt.Sprintf("%d.mp4", number) {
					t.Fatal(size, order, i, name)
				}
			}
		}
	}
	if asked != 3 {
		t.Fatal("the list and the play queue should share one reading", asked)
	}
	if _, _, _, err := d.PlayerPageSized(context.Background(), dir, "", "size_desc", 48); err == nil {
		t.Fatal("an order PikPak cannot give was accepted")
	}
}
