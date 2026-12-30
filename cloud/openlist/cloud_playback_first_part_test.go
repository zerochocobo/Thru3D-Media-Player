package cloudcore

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"slices"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

type partSizes struct {
	mu   sync.Mutex
	from []int64
	size map[int64]int64
}

func splitFixture(t *testing.T, name string, size, rate int) (*partOrigin, *partSizes, http.Handler, string, *cloudPlaybackLease) {
	t.Helper()
	sizes := &partSizes{size: map[int64]int64{}}
	origin := &partOrigin{payload: make([]byte, size), bytesPerSecond: rate}
	for i := range origin.payload {
		origin.payload[i] = byte(i*31 ^ i>>11)
	}
	origin.before = func(_ http.ResponseWriter, r *http.Request, _, _ int32) bool {
		var start, end int64
		if _, err := fmt.Sscanf(r.Header.Get("Range"), "bytes=%d-%d", &start, &end); err != nil {
			t.Error("a part without a range", r.Header.Get("Range"))
		}
		sizes.mu.Lock()
		sizes.from, sizes.size[start] = append(sizes.from, start), end-start+1
		sizes.mu.Unlock()
		return false
	}
	upstream := httptest.NewServer(origin)
	t.Cleanup(upstream.Close)
	d := &playbackProxyFixture{origin: upstream.URL, driverName: name, partSize: 2 << 20, parts: 6}
	file := &model.Object{ID: "9", Name: "film.mp4", Size: int64(size), Modified: time.Unix(0, 0)}
	handler, uri, lease := playbackRecoveryHandler(t, d, file)
	return origin, sizes, handler, uri, lease
}

func (s *partSizes) inOrder() (sizes []int64) {
	s.mu.Lock()
	defer s.mu.Unlock()
	slices.Sort(s.from)
	for _, from := range s.from {
		sizes = append(sizes, s.size[from])
	}
	return sizes
}

// Every length a ramp can end on: no byte lost, doubled or out of place, and never a longer part
// than the link allows.
func TestPikPakReadsGrowFromShortPartsAndKeepEveryByte(t *testing.T) {
	const kb, mb = 1 << 10, 1 << 20
	for _, c := range []struct{ size, start int }{
		{2*mb + 1, 0}, {2*mb + 256*kb, 0}, {3*mb - 1, 0}, {3 * mb, 777}, {4*mb + 512*kb, 0},
		{4*mb + 512*kb + 1, 0}, {10*mb + 512*kb, 0}, {17*mb + 12345, 0}, {17*mb + 12345, 5*mb + 3},
	} {
		origin, sizes, handler, uri, lease := splitFixture(t, "PikPakPlayer", c.size, 0)
		wantPlayed(t, readParts(handler, uri, "bytes="+strconv.Itoa(c.start)+"-"), origin.payload, c.start)
		got := sizes.inOrder()
		total := int64(0)
		for i, size := range got {
			total += size
			if want := min(int64(512*kb)*int64(i+1), 2*mb); size != want && i != len(got)-1 || size > want {
				t.Fatal("part", i, "is", size, "of", want, c, got)
			}
		}
		if total != int64(c.size-c.start) || origin.peak.Load() > 6 || lease.received.Load() != total {
			t.Fatal("asked for", total, "of", c.size-c.start, "connections", origin.peak.Load(), "received", lease.received.Load())
		}
	}
	// The tail with the index, and any read no longer than one part, stays one request.
	origin, sizes, handler, uri, _ := splitFixture(t, "PikPakPlayer", 9*mb, 0)
	wantPlayed(t, readParts(handler, uri, "bytes="+strconv.Itoa(8*mb)+"-"), origin.payload, 8*mb)
	if got := sizes.inOrder(); len(got) != 1 {
		t.Fatal("a short read was split", got)
	}
}

func TestOtherDrivesKeepTheirPartSizes(t *testing.T) {
	const mb = 1 << 20
	origin, sizes, handler, uri, _ := splitFixture(t, "QuarkOpen", 13*mb+5000, 0)
	wantPlayed(t, readParts(handler, uri, "bytes=0-"), origin.payload, 0)
	// OpenList's own arithmetic: the odd rest comes first.
	if got := sizes.inOrder(); len(got) != 7 || got[0] != mb+5000 || slices.Max(got[1:]) != 2*mb || slices.Min(got[1:]) != 2*mb {
		t.Fatal("parts changed", got)
	}
}

// Six connections at 256 KB/s: the reader used to wait on the first 2 MB alone.
func TestPikPakOpeningGetsMoreThanOneConnectionsSpeed(t *testing.T) {
	ConfigureRequestDiagnostics(true)
	defer ConfigureRequestDiagnostics(false)
	const mb = 1 << 20
	_, _, handler, uri, lease := splitFixture(t, "PikPakPlayer", 40*mb, 256<<10)
	r := httptest.NewRequest(http.MethodGet, uri, nil)
	ctx, cancel := context.WithTimeout(r.Context(), 3*time.Second)
	defer cancel()
	r = r.WithContext(ctx)
	r.Header.Set("User-Agent", "fixture-player")
	r.Header.Set("Range", "bytes=0-")
	w := &countingRecorder{ResponseRecorder: httptest.NewRecorder()}
	handler.ServeHTTP(w, r)
	if sent := w.sent.Load(); sent < 9*mb/10 { // One connection's worth is 750 KB; the first two parts make 1.25 MB.
		t.Fatal("the reader waited for one connection", sent)
	}
	if got := lease.received.Load(); got < w.sent.Load() {
		t.Fatal("parts were not counted as they came", got, w.sent.Load())
	}
	lines := readTimingLinesLogged()
	line := lines[len(lines)-1]
	if n, _ := strconv.Atoi(readTimingField(t, line, "parts")); n < 7 {
		t.Fatal("parts missing", line)
	}
	if readTimingField(t, line, "parts_failed") != "0" && !strings.Contains(line, "result=cancelled") {
		t.Fatal("failures invented", line)
	}
	for _, field := range []string{"part_wait_ms", "part_kb_s"} {
		if values := strings.Split(readTimingField(t, line, field), "/"); len(values) != 3 {
			t.Fatal(field, line)
		}
	}
	if median, _ := strconv.Atoi(strings.Split(readTimingField(t, line, "part_kb_s"), "/")[1]); median < 120 || median > 320 {
		t.Fatal("a connection's speed is misread", line)
	}
	if strings.Contains(line, "127.0.0.1") {
		t.Fatal("an address in the log", line)
	}
}
