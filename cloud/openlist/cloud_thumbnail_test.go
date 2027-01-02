package cloudcore

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"image"
	"image/color"
	"image/png"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/conf"
	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/gin-gonic/gin"
)

// A plain grey WebP, as Quark keeps for some films, and one that shows something.
const thumbnailGrey = "UklGRk4AAABXRUJQVlA4IEIAAABQBgCdASqgAFoAPpFIpE0lpCOiIIgAsBIJaW7hdJAAYZQVHPbEXiCo57Yi8QVHPbEXiCo57Yi8QVGUAAD8rAAAAAA="
const thumbnailScene = "UklGRsoAAABXRUJQVlA4IL4AAADwBQCdASooABgAP5m+0GA5MKklqqwDIDMJbGd7S13GHHPinWQsOAk2SBQ/oz0IQgbBc3/f6yF6rgD+ubtIhY25HcwxzKd8M+Ee5xJ/KOlGmDAeuMBoGsCAWgrHTNoX5H8oRv3C7vtvAfKEfYqkAMv7ubz00utlkX1nThCQMtDLS7kpYxbszTlHLwFsV++o39B9u9M1JFhb06ouhOsQJY9zB1zhrHAu9bPoYEYWips+R3z4cRIoivKVG1IWAAAA"

type pictureFixture struct {
	deletionFixture
	name string
}

func (d *pictureFixture) Config() driver.Config { return driver.Config{Name: d.name} }

func pictureDrive(id uint, name string) *pictureFixture {
	d := &pictureFixture{name: name}
	d.ID = id
	return d
}

func pictured(id, address string) model.Obj {
	return &model.ObjThumb{Object: model.Object{ID: id, Name: id + ".mp4", Size: 7, Modified: time.UnixMilli(5000)}, Thumbnail: model.Thumbnail{Thumbnail: address}}
}

func sample(t *testing.T, text string) []byte {
	t.Helper()
	data, err := base64.StdEncoding.DecodeString(text)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

// resetThumbnails lets the test's own server on this computer pass for one on the internet.
func resetThumbnails(t *testing.T) {
	t.Helper()
	settings, allowed := conf.Conf, thumbnailHostAllowed
	clear := func() {
		thumbnails.items, thumbnails.rests, thumbnails.last, thumbnails.same = map[thumbnailPlace]thumbnailPicture{}, map[uint]time.Time{}, "", 0
		thumbnailHTTP.client = nil
	}
	clear()
	conf.Conf = &conf.Config{TlsInsecureSkipVerify: true}
	thumbnailHostAllowed = func(netip.Addr) bool { return true }
	thumbnailHTTP.Do(func() {})
	thumbnailHTTP.client = newThumbnailClient()
	t.Cleanup(func() { clear(); thumbnailHTTP.client = nil; conf.Conf, thumbnailHostAllowed = settings, allowed })
}

func TestThumbnailRowsNameNoAddress(t *testing.T) {
	resetThumbnails(t)
	objects := []model.Obj{pictured("a", "https://pictures.example/a?sign=secret"), pictured("b", ""), pictured("c", "http://pictures.example/c"),
		pictured("d", "https://192.168.1.4/"), pictured("e", "https://pictures.example/"+strings.Repeat("x", thumbnailAddress)),
		&model.ObjThumb{Object: model.Object{ID: "f", Name: "f", IsFolder: true}, Thumbnail: model.Thumbnail{Thumbnail: "https://pictures.example/f"}}, testObj("g", "g.mp4", false)}
	thumbnailHostAllowed = publicHost
	for _, name := range []string{"QuarkOpen", "PikPakPlayer"} {
		raw, _ := json.Marshal(directoryRows(pictureDrive(3, name), objects))
		if strings.Contains(string(raw), "example") || strings.Contains(string(raw), "secret") || strings.Count(string(raw), `"thumb":true`) != 1 {
			t.Fatal(name, string(raw))
		}
	}
	for i, row := range directoryRows(pictureDrive(3, "QuarkOpen"), objects) {
		if row["thumb"] != nil != (i == 0) {
			t.Fatal(row)
		}
	}
	// Untried drives keep their icons even though their rows bring an address.
	raw, _ := json.Marshal(directoryRows(pictureDrive(4, "AliyundriveOpen"), objects))
	if strings.Contains(string(raw), "thumb") || len(thumbnails.items) != 1 {
		t.Fatal(string(raw), thumbnails.items)
	}
}

func TestThumbnailMemoryIsBoundedAndDropped(t *testing.T) {
	resetThumbnails(t)
	first, second := pictureDrive(1, "QuarkOpen"), pictureDrive(2, "QuarkOpen")
	rememberThumbnails(second, []model.Obj{pictured("kept", "https://pictures.example/kept")})
	for page := range 60 {
		objects := []model.Obj{}
		for row := range 48 {
			objects = append(objects, pictured(fmt.Sprint(page, "-", row), "https://pictures.example/p"))
		}
		rememberThumbnails(first, objects)
		time.Sleep(time.Millisecond)
	}
	if len(thumbnails.items) != thumbnailMost || thumbnails.items[thumbnailPlace{1, "59-47"}].address == "" || thumbnails.items[thumbnailPlace{2, "kept"}].address != "" {
		t.Fatal("the oldest leave first", len(thumbnails.items))
	}
	rememberThumbnails(second, []model.Obj{pictured("kept", "https://pictures.example/kept")})
	dropThumbnails(1)
	if len(thumbnails.items) != 1 {
		t.Fatal("a removed account leaves nothing behind", len(thumbnails.items))
	}
	// A film whose picture is gone from the listing is no longer asked for.
	if found := rememberThumbnails(second, []model.Obj{pictured("kept", "")}); len(found) != 0 || len(thumbnails.items) != 0 {
		t.Fatal(found)
	}
	thumbnails.items[thumbnailPlace{2, "old"}] = thumbnailPicture{address: "https://pictures.example/old", used: time.Now().Add(-2 * thumbnailKeep)}
	rememberThumbnails(second, nil)
	if len(thumbnails.items) != 0 {
		t.Fatal("unused addresses expire")
	}
}

func TestThumbnailAnswers(t *testing.T) {
	resetThumbnails(t)
	scene, grey := sample(t, thumbnailScene), sample(t, thumbnailGrey)
	var asked atomic.Int32
	var leaked atomic.Value
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked.Add(1)
		if r.Header.Get("Authorization")+r.Header.Get("Cookie")+r.Header.Get("Referer") != "" {
			leaked.Store(fmt.Sprint(r.Header))
		}
		switch r.URL.Path {
		case "/scene":
			w.Write(scene)
		case "/grey":
			w.Write(grey)
		case "/hop":
			http.Redirect(w, r, "/scene", http.StatusFound)
		case "/hops":
			http.Redirect(w, r, "/hops", http.StatusFound)
		case "/plain":
			http.Redirect(w, r, "http://"+r.Host+"/scene", http.StatusFound)
		case "/page":
			w.Write([]byte("<html><body>please sign in</body></html>"))
		case "/large":
			w.Write(append(append([]byte{}, scene...), make([]byte, thumbnailBytes)...))
		case "/endless":
			w.Write(scene)
			w.(http.Flusher).Flush()
			w.Write(make([]byte, thumbnailBytes))
		case "/403", "/404", "/410", "/401", "/429", "/500":
			var status int
			fmt.Sscan(r.URL.Path[1:], &status)
			w.WriteHeader(status)
		}
	}))
	defer server.Close()
	drive := pictureDrive(1, "QuarkOpen")
	ctx := context.Background()
	ask := func(path string) (string, []byte) {
		rememberThumbnails(drive, []model.Obj{pictured(path, server.URL+path+"?sign=secret")})
		return readThumbnail(ctx, drive, thumbnailPlace{1, path}, 7, 5000)
	}
	for path, want := range map[string]string{"/scene": thumbnailReady, "/hop": thumbnailReady, "/grey": thumbnailNone, "/page": thumbnailNone, "/large": thumbnailNone,
		"/endless": thumbnailNone, "/hops": thumbnailFailed, "/plain": thumbnailFailed, "/401": thumbnailExpired, "/403": thumbnailExpired, "/404": thumbnailExpired, "/410": thumbnailExpired, "/500": thumbnailFailed} {
		got, picture := ask(path)
		if got != want || (got == thumbnailReady) != bytes.Equal(picture, scene) {
			t.Fatal(path, got, len(picture))
		}
	}
	if value := leaked.Load(); value != nil {
		t.Fatal("a picture server was told more than the address", value)
	}
	before := asked.Load()
	// Refused once, an address is not tried again; a changed file is another film.
	if got, _ := readThumbnail(ctx, drive, thumbnailPlace{1, "/403"}, 7, 5000); got != thumbnailExpired {
		t.Fatal(got)
	}
	for _, other := range [][2]int64{{8, 5000}, {7, 5001}} {
		if got, _ := readThumbnail(ctx, drive, thumbnailPlace{1, "/scene"}, other[0], other[1]); got != thumbnailExpired {
			t.Fatal(got)
		}
	}
	if got, _ := readThumbnail(ctx, drive, thumbnailPlace{2, "/scene"}, 7, 5000); got != thumbnailExpired {
		t.Fatal("another account has its own films", got)
	}
	if asked.Load() != before {
		t.Fatal("the drive was asked for what is known to be gone")
	}
	// Told to wait, the account waits; another one does not.
	if got, _ := ask("/429"); got != thumbnailLimited {
		t.Fatal(got)
	}
	before = asked.Load()
	if got, _ := ask("/scene"); got != thumbnailLimited || asked.Load() != before {
		t.Fatal(got)
	}
	other := pictureDrive(2, "PikPakPlayer")
	rememberThumbnails(other, []model.Obj{pictured("x", server.URL+"/scene")})
	if got, _ := readThumbnail(ctx, other, thumbnailPlace{2, "x"}, 7, 5000); got != thumbnailReady {
		t.Fatal(got)
	}
}

func TestThumbnailStaysOutOfTheHomeNetwork(t *testing.T) {
	resetThumbnails(t)
	thumbnailHostAllowed = publicHost
	asked := false
	server := httptest.NewTLSServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { asked = true }))
	defer server.Close()
	for address, allowed := range map[string]bool{"https://pictures.example/1": true, "https://8.8.8.8/1": true, "https://198.18.0.9/1": true, "http://pictures.example/1": false,
		"https://127.0.0.1/1": false, "https://10.0.0.2/1": false, "https://192.168.0.2/1": false, "https://169.254.169.254/": false, "https://[::1]/1": false,
		"https://[fe80::1]/1": false, "https://[::ffff:10.0.0.2]/1": false, "https://0.0.0.0/": false, "https://user:word@pictures.example/1": false, "file:///etc/hosts": false, "": false} {
		if thumbnailAddressAllowed(address) != allowed {
			t.Fatal(address)
		}
	}
	// A name that stands for such an address is caught where it is dialled.
	target, _ := url.Parse(server.URL)
	if got, _, _ := fetchThumbnail(context.Background(), newThumbnailClient(), "https://localhost:"+target.Port()+"/1"); got != thumbnailFailed || asked {
		t.Fatal(got, asked)
	}
}

func TestThumbnailConnectionIsKept(t *testing.T) {
	resetThumbnails(t)
	scene := sample(t, thumbnailScene)
	connections := map[string]bool{}
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { connections[r.RemoteAddr] = true; w.Write(scene) }))
	defer server.Close()
	for range 5 {
		if got, _, _ := fetchThumbnail(context.Background(), thumbnailClient(), server.URL); got != thumbnailReady {
			t.Fatal(got)
		}
	}
	if len(connections) != 1 {
		t.Fatal("every picture dialled anew", len(connections))
	}
}

func TestThumbnailWaitsForNoOtherRequest(t *testing.T) {
	resetThumbnails(t)
	mount := "/11111111-2222-3333-4444-555555555555"
	old, failure := api, startErr
	api, startErr = gin.New(), nil
	q := mountQueue(mount, "QuarkOpen")
	q.gate <- struct{}{} // A folder is being listed.
	defer func() { <-q.gate; q.forget(mount); api, startErr = old, failure }()
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	answer, err := requestContext(ctx, "POST", "/thumbnail", `{"mount":"`+mount+`","id":"a","size":7,"modified_ms":5000}`)
	if err != nil || !strings.Contains(answer, `"result":"expired"`) || ctx.Err() != nil {
		t.Fatal(answer, err)
	}
	if _, err = requestContext(ctx, "POST", "/thumbnail", `{}`); err == nil {
		t.Fatal("a request without a film was accepted")
	}
}

func TestThumbnailStopsAtOnce(t *testing.T) {
	resetThumbnails(t)
	arrived := make(chan struct{})
	server := httptest.NewTLSServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) { close(arrived); <-r.Context().Done() }))
	defer server.Close()
	drive := pictureDrive(1, "QuarkOpen")
	rememberThumbnails(drive, []model.Obj{pictured("slow", server.URL+"/slow?sign=secret")})
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan string)
	go func() { got, _ := readThumbnail(ctx, drive, thumbnailPlace{1, "slow"}, 7, 5000); done <- got }()
	<-arrived
	cancel()
	select {
	case got := <-done:
		if got != thumbnailFailed || thumbnails.last != "" {
			t.Fatal(got, thumbnails.last)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("the reader held on")
	}
}

func TestThumbnailTrailNamesNothing(t *testing.T) {
	resetThumbnails(t)
	ConfigureRequestDiagnostics(false)
	ConfigureRequestDiagnostics(true)
	defer ConfigureRequestDiagnostics(false)
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/gone" {
			w.WriteHeader(403)
			return
		}
		w.Write(sample(t, thumbnailScene))
	}))
	defer server.Close()
	drive := pictureDrive(1, "QuarkOpen")
	for i := range 101 {
		id := fmt.Sprint("film", i)
		rememberThumbnails(drive, []model.Obj{pictured(id, server.URL+"/film?sign=secret")})
		readThumbnail(context.Background(), drive, thumbnailPlace{1, id}, 7, 5000)
	}
	rememberThumbnails(drive, []model.Obj{pictured("gone", server.URL+"/gone?sign=secret")})
	readThumbnail(context.Background(), drive, thumbnailPlace{1, "gone"}, 7, 5000)
	trail := RequestDiagnostics()
	if strings.Count(trail, "\n") != 3 || !strings.Contains(trail, "driver=QuarkOpen op=thumbnail stage=ready http=200") || !strings.Contains(trail, "stage=expired http=403") {
		t.Fatal(trail)
	}
	for _, secret := range []string{"127.0.0.1", "secret", "film", "https"} {
		if strings.Contains(trail, secret) {
			t.Fatal("the trail gives away", secret, trail)
		}
	}
}

func TestPlainPictures(t *testing.T) {
	draw := func(tone func(x, y int) uint8) []byte {
		picture := image.NewGray(image.Rect(0, 0, 178, 100))
		for y := range 100 {
			for x := range 178 {
				picture.SetGray(x, y, color.Gray{Y: tone(x, y)})
			}
		}
		var out bytes.Buffer
		if err := png.Encode(&out, picture); err != nil {
			t.Fatal(err)
		}
		return out.Bytes()
	}
	for name, c := range map[string]struct {
		picture []byte
		shows   bool
	}{
		"grey":      {sample(t, thumbnailGrey), false},
		"scene":     {sample(t, thumbnailScene), true},
		"black":     {draw(func(int, int) uint8 { return 2 }), false},
		"grain":     {draw(func(x, y int) uint8 { return uint8(100 + (x*7+y*13)%6) }), false},
		"dim scene": {draw(func(x, _ int) uint8 { return uint8(10 + x/8) }), true},
		"small title": {draw(func(x, y int) uint8 {
			if x > 70 && x < 110 && y > 45 && y < 55 {
				return 230
			}
			return 0
		}), true},
		"unknown picture": {append([]byte("BM"), make([]byte, 64)...), true},
		"text":            {[]byte("not a picture"), false},
		"nothing":         {nil, false},
	} {
		if thumbnailShows(c.picture) != c.shows {
			t.Error(name)
		}
	}
}
