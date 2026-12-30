package cloudcore

import (
	"bytes"
	"context"
	"fmt"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

type partOrigin struct {
	payload        []byte
	active, peak   atomic.Int32
	requests       atomic.Int32
	bytesPerSecond int                                                                     // Per connection; 0 is unlimited.
	before         func(w http.ResponseWriter, r *http.Request, active, number int32) bool // true: answered.
}

func (o *partOrigin) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	active, number := o.active.Add(1), o.requests.Add(1)
	defer o.active.Add(-1)
	for {
		seen := o.peak.Load()
		if active <= seen || o.peak.CompareAndSwap(seen, active) {
			break
		}
	}
	if r.Header.Get("User-Agent") != "provider-agent" {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	if o.before != nil && o.before(w, r, active, number) {
		return
	}
	http.ServeContent(&throttledWriter{w, o.bytesPerSecond, r}, r, "film.mp4", time.Unix(0, 0), bytes.NewReader(o.payload))
}

type throttledWriter struct {
	http.ResponseWriter
	rate int
	r    *http.Request
}

func (w *throttledWriter) Write(p []byte) (int, error) {
	if w.rate == 0 {
		return w.ResponseWriter.Write(p)
	}
	sent := 0
	for sent < len(p) {
		n, err := w.ResponseWriter.Write(p[sent:min(sent+8<<10, len(p))])
		sent += n
		if err != nil {
			return sent, err
		}
		w.ResponseWriter.(http.Flusher).Flush()
		select {
		case <-time.After(time.Duration(n) * time.Second / time.Duration(w.rate)):
		case <-w.r.Context().Done():
			return sent, w.r.Context().Err()
		}
	}
	return sent, nil
}

func partFixture(t *testing.T, origin *partOrigin, driverName string) (http.Handler, string, *cloudPlaybackLease) {
	t.Helper()
	oldMin, oldMax, oldWarmup := playbackPartMin, playbackPartMax, playbackPartWarmup
	playbackPartMin, playbackPartMax, playbackPartWarmup = 64<<10, 256<<10, 16<<10
	t.Cleanup(func() { playbackPartMin, playbackPartMax, playbackPartWarmup = oldMin, oldMax, oldWarmup })
	if origin.payload == nil {
		origin.payload = make([]byte, 1<<20+12345)
		for i := range origin.payload {
			origin.payload[i] = byte(rand.Uint32())
		}
	}
	upstream := httptest.NewServer(origin)
	t.Cleanup(upstream.Close)
	d := &playbackProxyFixture{origin: upstream.URL, driverName: driverName}
	file := &model.Object{ID: "9", Name: "film.mp4", Size: int64(len(origin.payload)), Modified: time.Unix(0, 0)}
	return playbackRecoveryHandler(t, d, file)
}

func readParts(handler http.Handler, uri, span string, extra ...string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(http.MethodGet, uri, nil)
	r.Header.Set("User-Agent", "fixture-player")
	r.Header.Set("Range", span)
	for i := 0; i+1 < len(extra); i += 2 {
		r.Header.Set(extra[i], extra[i+1])
	}
	w := httptest.NewRecorder()
	handler.ServeHTTP(w, r)
	return w
}

func wantPlayed(t *testing.T, w *httptest.ResponseRecorder, payload []byte, start int) {
	t.Helper()
	if w.Code != http.StatusPartialContent || !bytes.Equal(w.Body.Bytes(), payload[start:]) ||
		w.Header().Get("Content-Range") != fmt.Sprintf("bytes %d-%d/%d", start, len(payload)-1, len(payload)) ||
		w.Header().Get("Content-Length") != fmt.Sprint(len(payload)-start) {
		t.Fatal("response differs from one plain range", w.Code, w.Body.Len(), w.Header())
	}
}

func TestBaiduPlaybackUsesThreeConnectionsAndKeepsEveryByte(t *testing.T) {
	origin := &partOrigin{bytesPerSecond: 512 << 10}
	handler, uri, lease := partFixture(t, origin, "BaiduNetdisk")
	ConfigureRequestDiagnostics(true)
	t.Cleanup(func() { ConfigureRequestDiagnostics(false) })
	began := time.Now()
	wantPlayed(t, readParts(handler, uri, "bytes=777-", baiduReadHeader, "7.1"), origin.payload, 777)
	parted := time.Since(began)
	if origin.peak.Load() != 3 || lease.ahead.Load() != 0 || lease.single.Load() {
		t.Fatal("expected three connections and no leaked slot", origin.peak.Load(), lease.ahead.Load())
	}
	if trace := RequestDiagnostics(); !strings.Contains(trace, " peak=3 fallback=none") {
		t.Fatal("parts missing from the read diagnostics", trace)
	}
	single := &partOrigin{bytesPerSecond: 512 << 10, payload: origin.payload}
	handler, uri, _ = partFixture(t, single, "")
	began = time.Now()
	wantPlayed(t, readParts(handler, uri, "bytes=777-"), origin.payload, 777)
	if plain := time.Since(began); single.requests.Load() != 1 || plain < parted*3/2 {
		t.Fatal("parts did not outrun one throttled connection", plain, parted, single.requests.Load())
	}
}

func TestBaiduShortAndArchiveReadsStayOnOneConnection(t *testing.T) {
	for _, tc := range []struct{ name, span string }{{"short", "bytes=10-100000"}, {"archive", "bytes=10-"}} {
		t.Run(tc.name, func(t *testing.T) {
			origin := &partOrigin{}
			handler, uri, _ := partFixture(t, origin, "BaiduNetdisk")
			var header []string
			if tc.name == "archive" {
				header = []string{"X-Thru3D-Archive-Read", "1"}
			}
			if w := readParts(handler, uri, tc.span, header...); w.Code != 206 || origin.requests.Load() != 1 {
				t.Fatal("read was split", w.Code, origin.requests.Load())
			}
		})
	}
}

func TestBaiduRefusedSecondConnectionFinishesOnOne(t *testing.T) {
	for name, refuse := range map[string]func(http.ResponseWriter){
		"status": func(w http.ResponseWriter) { w.WriteHeader(http.StatusForbidden) },
		"200 error body": func(w http.ResponseWriter) {
			w.Header().Set("Content-Type", "application/json")
			_, _ = w.Write([]byte(`{"error_code":31326}`))
		},
	} {
		t.Run(name, func(t *testing.T) {
			origin := &partOrigin{bytesPerSecond: 4 << 20}
			origin.before = func(w http.ResponseWriter, _ *http.Request, active, _ int32) bool {
				if active > 1 {
					refuse(w)
					return true
				}
				return false
			}
			handler, uri, lease := partFixture(t, origin, "BaiduNetdisk")
			wantPlayed(t, readParts(handler, uri, "bytes=5-"), origin.payload, 5)
			if !lease.single.Load() || lease.ahead.Load() != 0 {
				t.Fatal("refusal not remembered", lease.single.Load(), lease.ahead.Load())
			}
			before := origin.requests.Load()
			wantPlayed(t, readParts(handler, uri, "bytes=9-"), origin.payload, 9)
			if origin.requests.Load()-before != 1 {
				t.Fatal("a refused file was split again", origin.requests.Load()-before)
			}
		})
	}
}

func TestBaiduBrokenPartIsFetchedAgainWithoutGivingUpTheOthers(t *testing.T) {
	origin := &partOrigin{bytesPerSecond: 4 << 20}
	origin.before = func(w http.ResponseWriter, r *http.Request, _, number int32) bool {
		if number != 2 && number != 5 {
			return false
		}
		var start, end int
		_, _ = fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-%d", &start, &end)
		w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, end, len(origin.payload)))
		w.Header().Set("Content-Length", fmt.Sprint(end-start+1))
		w.WriteHeader(http.StatusPartialContent)
		_, _ = w.Write(origin.payload[start : start+1000])
		panic(http.ErrAbortHandler) // Cut mid-body.
	}
	handler, uri, lease := partFixture(t, origin, "BaiduNetdisk")
	wantPlayed(t, readParts(handler, uri, "bytes=0-"), origin.payload, 0)
	if lease.single.Load() || lease.ahead.Load() != 0 || origin.peak.Load() < 2 {
		t.Fatal("a broken connection was treated as a refusal", lease.single.Load(), origin.peak.Load())
	}
}

func TestBaiduUpstreamWithoutRangesFallsBackToTheOrdinaryProxy(t *testing.T) {
	origin := &partOrigin{}
	origin.before = func(w http.ResponseWriter, r *http.Request, _, _ int32) bool {
		_, _ = w.Write(origin.payload)
		return true
	}
	handler, uri, _ := partFixture(t, origin, "BaiduNetdisk")
	if w := readParts(handler, uri, "bytes=0-"); w.Code != 200 || !bytes.Equal(w.Body.Bytes(), origin.payload) {
		t.Fatal("ordinary proxy did not take over", w.Code, w.Body.Len())
	}
}

func TestBaiduExpiredTicketKeepsItsStatus(t *testing.T) {
	origin := &partOrigin{}
	origin.before = func(w http.ResponseWriter, _ *http.Request, _, _ int32) bool {
		w.WriteHeader(http.StatusForbidden)
		return true
	}
	handler, uri, lease := partFixture(t, origin, "BaiduNetdisk")
	if w := readParts(handler, uri, "bytes=0-"); w.Code != 403 || w.Body.Len() != 0 || len(lease.links) != 0 || lease.single.Load() || origin.requests.Load() != 1 {
		t.Fatal("expired ticket handled differently from a plain read", w.Code, len(lease.links), lease.single.Load(), origin.requests.Load())
	}
}

func TestBaiduAbandonedReadStopsEveryPart(t *testing.T) {
	origin := &partOrigin{bytesPerSecond: 64 << 10}
	handler, uri, lease := partFixture(t, origin, "BaiduNetdisk")
	player := httptest.NewServer(handler)
	defer player.Close()
	r, _ := http.NewRequest(http.MethodGet, player.URL+uri, nil)
	r.Header.Set("User-Agent", "fixture-player")
	r.Header.Set("Range", "bytes=0-")
	res, err := http.DefaultClient.Do(r)
	if err != nil {
		t.Fatal(err)
	}
	wait := func(what string, met func() bool) {
		t.Helper()
		for deadline := time.Now().Add(5 * time.Second); !met(); time.Sleep(5 * time.Millisecond) {
			if time.Now().After(deadline) {
				t.Fatal(what, origin.active.Load(), lease.ahead.Load())
			}
		}
	}
	wait("three connections", func() bool { return origin.active.Load() == 3 })
	// A second reader of the same file shares the two look-ahead connections.
	other, _ := http.NewRequest(http.MethodGet, player.URL+uri, nil)
	other.Header = r.Header.Clone()
	second, err := http.DefaultClient.Do(other)
	if err != nil {
		t.Fatal(err)
	}
	wait("four connections", func() bool { return origin.active.Load() == 4 })
	time.Sleep(400 * time.Millisecond)
	if origin.peak.Load() != 4 {
		t.Fatal("look-ahead is not shared between readers", origin.peak.Load())
	}
	res.Body.Close()
	second.Body.Close()
	wait("no connections left", func() bool { return origin.active.Load() == 0 && lease.ahead.Load() == 0 })
}

func TestBaiduTicketExpiringDuringPartsIsNotAConnectionLimit(t *testing.T) {
	old := playbackRestPauses
	playbackRestPauses = []time.Duration{0, time.Millisecond}
	t.Cleanup(func() { playbackRestPauses = old })
	origin := &partOrigin{bytesPerSecond: 4 << 20}
	origin.before = func(w http.ResponseWriter, _ *http.Request, _, number int32) bool {
		if number > 1 {
			w.WriteHeader(http.StatusForbidden)
		}
		return number > 1
	}
	handler, uri, lease := partFixture(t, origin, "BaiduNetdisk")
	w := readParts(handler, uri, "bytes=0-")
	if w.Body.Len() == 0 || !bytes.Equal(w.Body.Bytes(), origin.payload[:w.Body.Len()]) || w.Body.Len() == len(origin.payload) {
		t.Fatal("wrong bytes before the ticket expired", w.Body.Len())
	}
	if lease.single.Load() || lease.ahead.Load() != 0 || len(lease.links) != 0 {
		t.Fatal("expired ticket remembered as a connection limit", lease.single.Load(), lease.ahead.Load(), len(lease.links))
	}
}

// What the player has read is not what the drive has sent: parts wait in memory. The count the
// network speed readout uses is taken where the drive's bytes arrive.
func TestPlaybackReceivedCountsWhatTheProviderSent(t *testing.T) {
	asked := func(uri string) string {
		t.Helper()
		answer, err := Request("POST", "/playback-received", `{"stream":"http://127.0.0.1:1`+uri+`"}`)
		if err != nil {
			t.Fatal(err)
		}
		return answer
	}
	origin := &partOrigin{bytesPerSecond: 512 << 10}
	handler, uri, lease := partFixture(t, origin, "BaiduNetdisk")
	if asked(uri) != `{"code":404}` {
		t.Fatal("a lease nobody has read was measured", asked(uri))
	}
	wantPlayed(t, readParts(handler, uri, "bytes=777-"), origin.payload, 777)
	if want := fmt.Sprintf(`{"code":200,"bytes":%d}`, len(origin.payload)-777); origin.peak.Load() < 2 || asked(uri) != want {
		t.Fatal("parted read miscounted", asked(uri), want, origin.peak.Load())
	}
	readParts(handler, uri, "bytes=10-100000") // Too short to split: one connection, passed through.
	if got := lease.received.Load(); got != int64(len(origin.payload)-777+99991) {
		t.Fatal("plain read miscounted", got)
	}
	// A reader that leaves early: the parts fetched ahead still came over the network.
	slow := &partOrigin{bytesPerSecond: 256 << 10}
	handler, uri, lease = partFixture(t, slow, "BaiduNetdisk")
	r := httptest.NewRequest(http.MethodGet, uri, nil)
	ctx, cancel := context.WithCancel(r.Context())
	r = r.WithContext(ctx)
	r.Header.Set("User-Agent", "fixture-player")
	r.Header.Set("Range", "bytes=0-")
	w := &countingRecorder{ResponseRecorder: httptest.NewRecorder()}
	done := make(chan struct{})
	go func() { handler.ServeHTTP(w, r); close(done) }()
	for w.sent.Load() < 96<<10 {
		time.Sleep(5 * time.Millisecond)
	}
	cancel()
	<-done
	if got, sent := lease.received.Load(), w.sent.Load(); got <= sent {
		t.Fatal("bytes held ahead of the reader were not counted", got, sent)
	}
	// The drive refuses a second connection: the rest comes over one, and is counted as it comes.
	refused := &partOrigin{bytesPerSecond: 1 << 20}
	refused.before = func(w http.ResponseWriter, _ *http.Request, active, _ int32) bool {
		if active > 1 {
			w.WriteHeader(http.StatusForbidden)
		}
		return active > 1
	}
	handler, uri, lease = partFixture(t, refused, "BaiduNetdisk")
	midway := make(chan int64, 1)
	go func() {
		time.Sleep(500 * time.Millisecond)
		midway <- lease.received.Load()
	}()
	wantPlayed(t, readParts(handler, uri, "bytes=5-"), refused.payload, 5)
	if got, during := lease.received.Load(), <-midway; !lease.single.Load() || got != int64(len(refused.payload)-5) || during <= 64<<10 || during >= got {
		t.Fatal("the single-connection rest was not counted as it arrived", got, during, len(refused.payload)-5)
	}
	// A drive read over several connections of OpenList's (PikPak, Quark): each part is requested here
	// and counted. What it held back made its speed look like that of the one part being read.
	own := &partOrigin{bytesPerSecond: 1 << 20}
	own.payload = make([]byte, 300<<10)
	upstream := httptest.NewServer(own)
	t.Cleanup(upstream.Close)
	d := &playbackProxyFixture{origin: upstream.URL, partSize: 64 << 10}
	handler, uri, lease = playbackRecoveryHandler(t, d, &model.Object{ID: "9", Name: "film.mp4", Size: int64(len(own.payload)), Modified: time.Unix(0, 0)})
	if w := readParts(handler, uri, "bytes=0-"); w.Code != http.StatusPartialContent && w.Code != http.StatusOK || asked(uri) != fmt.Sprintf(`{"code":200,"bytes":%d}`, len(own.payload)) || own.peak.Load() < 2 {
		t.Fatal("a split download was miscounted", w.Code, asked(uri), lease.received.Load(), own.peak.Load())
	}
	if asked("/recovery-115/none/film.mp4") != `{"code":404}` || asked("/elsewhere/x/film.mp4") != `{"code":404}` {
		t.Fatal("an unknown stream was answered")
	}
}

type countingRecorder struct {
	*httptest.ResponseRecorder
	sent atomic.Int64
}

func (w *countingRecorder) Write(p []byte) (int, error) {
	w.sent.Add(int64(len(p)))
	return len(p), nil
}
