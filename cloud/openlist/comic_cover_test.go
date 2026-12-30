package cloudcore

import (
	"archive/zip"
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/gin-gonic/gin"
)

func comicCoverBook(t *testing.T, names ...string) []byte {
	t.Helper()
	var out bytes.Buffer
	book := zip.NewWriter(&out)
	for _, name := range names {
		w, e := book.Create(name)
		if e == nil {
			_, e = w.Write([]byte("picture " + name))
		}
		if e != nil {
			t.Fatal(e)
		}
	}
	if e := book.Close(); e != nil {
		t.Fatal(e)
	}
	return out.Bytes()
}

func TestComicCoverIsTheFirstPageAReaderSees(t *testing.T) {
	for _, book := range []struct {
		want  string
		names []string
	}{
		{"2.jpg", []string{"10.jpg", "2.jpg", "ComicInfo.xml"}},
		{"Vol 1/001.png", []string{"__MACOSX/Vol 1/._001.png", "Vol 1/002.png", "Vol 1/001.png"}},
		{"Vol 1/001.jpg", []string{"Vol 1/._001.jpg", "Vol 1/001.jpg"}},
		{"Cover.JPG", []string{"001.jpg", "Cover.JPG"}},
		{"cover.webp", []string{"ch 1/01.webp", "cover.webp"}},
		{"ch 1/cover.png", []string{"ch 1/01.png", "ch 1/cover.png"}},
		{"ch 1/01.png", []string{"ch 1/01.png", "ch 2/cover.png"}}, // The front of a later chapter.
	} {
		data := comicCoverBook(t, book.names...)
		page, e := comicCover(context.Background(), bytes.NewReader(data), int64(len(data)), "book.CBZ")
		if e != nil || string(page) != "picture "+book.want {
			t.Fatal("cover", book.names, string(page), e)
		}
	}
	data := comicCoverBook(t, "readme.txt")
	if _, e := comicCover(context.Background(), bytes.NewReader(data), int64(len(data)), "book.cbz"); !errors.Is(e, errComicNoPictures) {
		t.Fatal("a comic without pictures", e)
	}
}

func TestComicCoverReadsLittleOfALargeRAR(t *testing.T) {
	f, payload := comicRAR4TestBook(300)
	s := &comicSource{ctx: context.Background(), file: f, size: f.size}
	c, e := comicIndex(s, "book.cbr", "")
	if e != nil {
		t.Fatal(e)
	}
	page, e := c.read(comicFront(c.pages))
	if e != nil || !bytes.Equal(page, payload) {
		t.Fatal("RAR cover", len(page), e)
	}
	if s.bytes > 4<<20 {
		t.Fatal("the pages behind the cover were read too", s.bytes, f.size)
	}
	if page, e = comicCover(context.Background(), f, f.size, "book.cbr"); e != nil || !bytes.Equal(page, payload) {
		t.Fatal("RAR cover", len(page), e)
	}
}

func TestComicCoverRequestTellsNoCoverFromNoAnswer(t *testing.T) {
	folder := t.TempDir()
	book := filepath.Join(folder, "Vol 1.cbz")
	if e := os.WriteFile(book, comicCoverBook(t, "1.jpg"), 0600); e != nil {
		t.Fatal(e)
	}
	broken := filepath.Join(folder, "broken.cbr")
	if e := os.WriteFile(broken, bytes.Repeat([]byte("no comic "), 100), 0600); e != nil {
		t.Fatal(e)
	}
	api := gin.New()
	comicRoutes(api)
	ask := func(ctx context.Context, file, cache string) map[string]string {
		body, _ := json.Marshal(map[string]string{"file": file, "cache": cache})
		w := httptest.NewRecorder()
		api.ServeHTTP(w, httptest.NewRequest(http.MethodPost, "/comic-cover", bytes.NewReader(body)).WithContext(ctx))
		var reply struct{ Data map[string]string }
		if e := json.Unmarshal(w.Body.Bytes(), &reply); e != nil {
			t.Fatal(e)
		}
		return reply.Data
	}
	cache := t.TempDir()
	reply := ask(context.Background(), book, cache)
	page, e := os.ReadFile(reply["path"])
	if e != nil || string(page) != "picture 1.jpg" || filepath.Dir(reply["path"]) != cache {
		t.Fatal("cover file", reply, e)
	}
	if reply = ask(context.Background(), broken, cache); reply["none"] == "" {
		t.Fatal("a damaged comic has no cover", reply)
	}
	stopped, stop := context.WithCancel(context.Background())
	stop()
	for name, reply := range map[string]map[string]string{
		"missing file":  ask(context.Background(), filepath.Join(folder, "gone.cbz"), cache),
		"folder":        ask(context.Background(), folder, cache),
		"relative path": ask(context.Background(), "Vol 1.cbz", cache),
		"stopped":       ask(stopped, book, cache),
		"no room":       ask(context.Background(), book, filepath.Join(cache, "missing")),
	} {
		if reply["error"] == "" || reply["none"] != "" || reply["path"] != "" {
			t.Fatal(name, "was taken for a comic without a cover", reply)
		}
	}
	if len(comicSessions) != 0 {
		t.Fatal("a cover opened a reading session")
	}
	if _, q := requestMount("/comic-cover", `{}`); q != nil || operationLabel("/comic-cover") != "comic-cover" {
		t.Fatal("a cover waits for a cloud account")
	}
}

func TestComicCoverFixtures(t *testing.T) {
	for name, none := range map[string]error{"store.cbz": nil, "plain.rar": nil, "quickopen.rar": nil, "tree.rar": nil, "aes.zip": errComicPassword,
		"quickopen-encrypted-data.rar": errComicPassword, "encrypted.rar": errComicPassword, "solid.rar": errComicSolid} {
		t.Run(name, func(t *testing.T) {
			root := os.Getenv("COMIC_FIXTURES")
			if root == "" {
				t.Skip("Set COMIC_FIXTURES to a local comic test fixture directory")
			}
			data, e := os.ReadFile(filepath.Join(root, name))
			if e != nil {
				t.Fatal(e)
			}
			page, e := comicCover(context.Background(), bytes.NewReader(data), int64(len(data)), name)
			if none != nil {
				if comicError(e, "") != none.Error() {
					t.Fatal("expected no cover", e)
				}
			} else if e != nil || !bytes.HasPrefix(page, []byte("\x89PNG")) {
				t.Fatal("cover", len(page), e)
			}
		})
	}
}
