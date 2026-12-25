package _115_open

import (
	"context"
	"errors"
	"fmt"
	"net/http"
	"path"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/internal/errs"
)

func TestPlaybackIdentityAndExactPathNeverSearchOrEnumerateMissingTimes(t *testing.T) {
	for _, id := range []string{"9", ""} {
		for _, timestamp := range []string{"", "0", "1700000000"} {
			calls := 0
			d := listingDriver(func(r *http.Request) (*http.Response, error) {
				calls++
				if r.URL.Path != "/open/folder/get_info" {
					t.Fatal("playback enumerated/searched", r.URL.Path)
				}
				if id == "9" && r.URL.Query().Get("file_id") != "9" {
					t.Fatal(r.URL)
				}
				if id == "" {
					r.ParseForm()
					if r.Form.Get("path") != "/V/film.mp4" {
						t.Fatal(r.Form)
					}
				}
				return listingResponse(r, fmt.Sprintf(`{"state":true,"data":{"file_id":"9","file_name":"film.mp4","file_category":"1","size_byte":100,"pick_code":"pick","utime":"%s","paths":[{"file_id":"0","file_name":""},{"file_id":"42","file_name":"V"}]}}`, timestamp)), nil
			})
			obj, err := d.PlayerPlaybackTarget(context.Background(), "/V/film.mp4", id)
			if err != nil || obj.GetID() != "9" || obj.(*Obj).Pc != "pick" || calls != 1 {
				t.Fatal(obj, err, calls)
			}
		}
	}
}

func TestPlaybackDoesNotFallBackWhenIdentityMovedMissingOrMetadataFails(t *testing.T) {
	for _, kind := range []string{"moved", "changed id", "folder", "empty pick", "transport", "outside mount"} {
		t.Run(kind, func(t *testing.T) {
			calls := 0
			d := listingDriver(func(r *http.Request) (*http.Response, error) {
				calls++
				if calls > 1 || r.URL.Path != "/open/folder/get_info" {
					t.Fatal("unexpected fallback", r.URL)
				}
				if kind == "transport" {
					return nil, errors.New("fixture timeout")
				}
				id, parent, category, pick := "9", "V", "1", "pick"
				if kind == "moved" {
					parent = "other"
				}
				if kind == "changed id" {
					id = "99"
				}
				if kind == "folder" {
					category = "0"
				}
				if kind == "empty pick" {
					pick = ""
				}
				return listingResponse(r, fmt.Sprintf(`{"state":true,"data":{"file_id":"%s","file_name":"film.mp4","file_category":"%s","size_byte":100,"pick_code":"%s","paths":[{"file_id":"0","file_name":""},{"file_id":"42","file_name":"%s"}]}}`, id, category, pick, parent)), nil
			})
			if kind == "outside mount" {
				d.RootFolderID = "777"
			}
			if _, err := d.PlayerPlaybackTarget(context.Background(), "/V/film.mp4", "9"); err == nil || calls != 1 {
				t.Fatal(err, calls)
			}
		})
	}
}

func TestPlaybackAcceptsTheSameFileUnderAnotherSpellingAndNamesWhatIsWrong(t *testing.T) {
	const good = `"file_category":"1","size_byte":100,"pick_code":"pick"`
	const parents = `"paths":[{"file_id":"0","file_name":""},{"file_id":"42","file_name":"A &amp; B"}]`
	for _, c := range []struct{ name, remote, id, data, reason string }{
		{"entities by ID", "/A & B/It's & on.mp4", "9", `{"file_id":"9","file_name":"It&#39;s &amp; on.mp4",` + good + `,` + parents + `}`, ""},
		{"entities by path", "/A & B/It's & on.mp4", "", `{"file_id":"9","file_name":"It&#39;s &amp; on.mp4",` + good + `,` + parents + `}`, ""},
		{"listed with entities", "/A &amp; B/x &amp; y.mp4", "9", `{"file_id":"9","file_name":"x & y.mp4",` + good + `,` + parents + `}`, ""},
		{"decomposed by path", "/A & B/が.mp4", "", `{"file_id":"9","file_name":"が.mp4",` + good + `,` + parents + `}`, ""},
		{"renamed since listing", "/A & B/old.mp4", "9", `{"file_id":"9","file_name":"new.mp4",` + good + `,` + parents + `}`, ""},
		{"path includes the file", "/A & B/old.mp4", "9", `{"file_id":"9","file_name":"new.mp4",` + good + `,"paths":[{"file_id":"0","file_name":""},{"file_id":"42","file_name":"A & B"},{"file_id":"9","file_name":"new.mp4"}]}`, ""},
		{"another file at the path", "/A & B/old.mp4", "", `{"file_id":"9","file_name":"new.mp4",` + good + `,` + parents + `}`, "other_name"},
		{"nothing", "/A & B/x.mp4", "9", `{}`, "empty"},
		{"null", "/A & B/x.mp4", "9", `null`, "empty"},
		{"no ID", "/A & B/x.mp4", "9", `{"file_name":"x.mp4",` + good + `}`, "no_id"},
		{"another ID", "/A & B/x.mp4", "9", `{"file_id":"99","file_name":"x.mp4",` + good + `}`, "other_id"},
		{"folder", "/A & B/x.mp4", "9", `{"file_id":"9","file_name":"x.mp4","file_category":"0"}`, "folder"},
		{"no size", "/A & B/x.mp4", "9", `{"file_id":"9","file_name":"x.mp4","file_category":"1","pick_code":"pick"}`, "no_size"},
		{"no pick code", "/A & B/x.mp4", "9", `{"file_id":"9","file_name":"x.mp4","file_category":"1","size_byte":100}`, "no_pick_code"},
	} {
		t.Run(c.name, func(t *testing.T) {
			calls := 0
			d := listingDriver(func(r *http.Request) (*http.Response, error) {
				calls++
				return listingResponse(r, `{"state":true,"data":`+c.data+`}`), nil
			})
			obj, err := d.PlayerPlaybackTarget(context.Background(), c.remote, c.id)
			if calls != 1 {
				t.Fatal("unexpected lookups", calls)
			}
			if c.reason != "" {
				if err == nil || err.Error() != "invalid playback object: "+c.reason {
					t.Fatal(obj, err)
				}
				return
			}
			if err != nil || obj.GetID() != "9" || obj.GetName() != path.Base(c.remote) || obj.(*Obj).Pc != "pick" || obj.(*Obj).Pid != "42" {
				t.Fatal(obj, err)
			}
		})
	}
	// A rename never excuses a file that left the folder.
	d := listingDriver(func(r *http.Request) (*http.Response, error) {
		return listingResponse(r, `{"state":true,"data":{"file_id":"9","file_name":"x.mp4",`+good+`,`+parents+`}}`), nil
	})
	if _, err := d.PlayerPlaybackTarget(context.Background(), "/other/x.mp4", "9"); !errors.Is(err, errs.ObjectNotFound) || !strings.Contains(err.Error(), "moved") {
		t.Fatal(err)
	}
}
