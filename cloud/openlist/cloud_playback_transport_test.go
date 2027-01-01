package cloudcore

import (
	"bufio"
	"bytes"
	"context"
	"fmt"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
)

// rangeOrigin answers byte ranges over raw keep-alive connections. policy decides, for
// the n-th connection (from 1) and its m-th request (from 0), a delay before answering
// (negative: never answer, like a connection dropped without a FIN) and a status.
type rangeOrigin struct {
	payload  []byte
	policy   func(conn int32, request int) (time.Duration, int)
	refusal  string // The body of a status other than 206.
	listener net.Listener
	conns    atomic.Int32
	answered atomic.Int32
	mu       sync.Mutex
	open     []net.Conn
}

func newRangeOrigin(t *testing.T, payload []byte, policy func(int32, int) (time.Duration, int)) *rangeOrigin {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	origin := &rangeOrigin{payload: payload, policy: policy, listener: listener}
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			origin.mu.Lock()
			origin.open = append(origin.open, conn)
			origin.mu.Unlock()
			go origin.serve(conn, origin.conns.Add(1))
		}
	}()
	t.Cleanup(func() {
		_ = listener.Close()
		origin.mu.Lock()
		for _, conn := range origin.open {
			_ = conn.Close()
		}
		origin.mu.Unlock()
	})
	return origin
}

func (o *rangeOrigin) url() string { return "http://" + o.listener.Addr().String() + "/film.mp4" }

func (o *rangeOrigin) serve(conn net.Conn, id int32) {
	reader := bufio.NewReader(conn)
	for served := 0; ; served++ {
		req, err := http.ReadRequest(reader)
		if err != nil {
			return
		}
		delay, status := o.policy(id, served)
		if delay < 0 {
			_, _ = reader.ReadByte() // Blocks until the client gives up and closes.
			return
		}
		time.Sleep(delay)
		if status != 206 {
			fmt.Fprintf(conn, "HTTP/1.1 %d %s\r\nContent-Length: %d\r\n\r\n%s", status, http.StatusText(status), len(o.refusal), o.refusal)
			continue
		}
		var start, end int
		if _, err := fmt.Sscanf(req.Header.Get("Range"), "bytes=%d-%d", &start, &end); err != nil {
			start, end = 0, len(o.payload)-1
		}
		body := o.payload[start : end+1]
		fmt.Fprintf(conn, "HTTP/1.1 206 Partial Content\r\nContent-Type: video/mp4\r\nContent-Length: %d\r\nContent-Range: bytes %d-%d/%d\r\n\r\n",
			len(body), start, end, len(o.payload))
		_, _ = conn.Write(body)
		o.answered.Add(1)
	}
}

func hedgedPlaybackFixture(t *testing.T, wait time.Duration, policy func(int32, int) (time.Duration, int)) (*rangeOrigin, *playbackProxyFixture, http.Handler, string, []byte) {
	t.Helper()
	payload := bytes.Repeat([]byte("0123456789abcdef"), 32)
	origin := newRangeOrigin(t, payload, policy)
	d := &playbackProxyFixture{origin: origin.url()}
	file := &model.Object{ID: "9", Name: "film.mp4", Size: int64(len(payload)), Modified: time.Unix(0, 0)}
	handler, uri, _ := playbackRecoveryHandler(t, d, file) // Loads the configuration first.
	previousWait, previousHedged := playbackReusedHeaderWait, hedgedPlayback
	playbackReusedHeaderWait = wait
	hedgedPlayback = func(driver.Driver) bool { return true }
	_, transport := playbackClient()
	transport.CloseIdleConnections()
	t.Cleanup(func() {
		playbackReusedHeaderWait, hedgedPlayback = previousWait, previousHedged
		transport.CloseIdleConnections()
	})
	return origin, d, handler, uri, payload
}

func timedPlaybackRequest(t *testing.T, handler http.Handler, uri string, limit time.Duration) (int, []byte, time.Duration) {
	t.Helper()
	started := time.Now()
	done := make(chan struct{})
	var code int
	var body []byte
	go func() {
		w := playbackRecoveryRequest(handler, uri)
		code, body = w.Code, w.Body.Bytes()
		close(done)
	}()
	select {
	case <-done:
		return code, body, time.Since(started)
	case <-time.After(limit):
		t.Fatal("playback request still waiting after", limit)
		return 0, nil, 0
	}
}

func TestPlaybackHedgeRecoversARangeOnASilentReusedConnection(t *testing.T) {
	origin, d, handler, uri, payload := hedgedPlaybackFixture(t, 300*time.Millisecond, func(conn int32, request int) (time.Duration, int) {
		if conn == 1 && request > 0 {
			return -1, 0
		}
		return 0, 206
	})
	if code, body, _ := timedPlaybackRequest(t, handler, uri, 5*time.Second); code != 206 || !bytes.Equal(body, payload[42:104]) {
		t.Fatal("first range failed", code)
	}
	code, body, elapsed := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != 206 || !bytes.Equal(body, payload[42:104]) {
		t.Fatal("range after a silent reused connection failed", code)
	}
	if elapsed < 300*time.Millisecond {
		t.Fatal("hedged before the reused connection's deadline", elapsed)
	}
	if origin.conns.Load() != 2 || origin.answered.Load() != 2 || d.links.Load() != 1 {
		t.Fatal("expected one hedge connection and no new provider link", origin.conns.Load(), origin.answered.Load(), d.links.Load())
	}
}

func TestPlaybackSlowReusedConnectionIsNotAbandoned(t *testing.T) {
	// The reused connection answers late, and every new connection is refused with a
	// connection limit: the original answer must still be delivered.
	origin, _, handler, uri, payload := hedgedPlaybackFixture(t, 100*time.Millisecond, func(conn int32, request int) (time.Duration, int) {
		switch {
		case conn == 1 && request == 0:
			return 0, 206
		case conn == 1:
			return 600 * time.Millisecond, 206
		default:
			return 0, http.StatusForbidden
		}
	})
	if code, _, _ := timedPlaybackRequest(t, handler, uri, 5*time.Second); code != 206 {
		t.Fatal("first range failed", code)
	}
	code, body, elapsed := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != 206 || !bytes.Equal(body, payload[42:104]) {
		t.Fatal("an error from the hedge replaced the original answer", code)
	}
	if elapsed < 600*time.Millisecond || origin.conns.Load() != 2 {
		t.Fatal("expected the original answer after one refused hedge", elapsed, origin.conns.Load())
	}
}

func TestPlaybackSlowFirstResponseOnANewConnectionIsNotHedged(t *testing.T) {
	origin, _, handler, uri, payload := hedgedPlaybackFixture(t, 100*time.Millisecond, func(conn int32, request int) (time.Duration, int) {
		if request == 0 {
			return 500 * time.Millisecond, 206 // A server waking its disk.
		}
		return 0, 206
	})
	code, body, _ := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != 206 || !bytes.Equal(body, payload[42:104]) || origin.conns.Load() != 1 {
		t.Fatal("slow first response on a new connection was hedged or cut off", code, origin.conns.Load())
	}
	if again, _, _ := timedPlaybackRequest(t, handler, uri, 5*time.Second); again != 206 || origin.conns.Load() != 1 || origin.answered.Load() != 2 {
		t.Fatal("healthy keep-alive connection was not reused", again, origin.conns.Load())
	}
}

func TestPlaybackUpstreamErrorStatusIsReportedAsBefore(t *testing.T) {
	_, _, handler, uri, _ := hedgedPlaybackFixture(t, time.Second, func(int32, int) (time.Duration, int) { return 0, http.StatusBadGateway })
	if code, body, _ := timedPlaybackRequest(t, handler, uri, 5*time.Second); code != http.StatusBadGateway || len(body) != 0 {
		t.Fatal("upstream status changed on the hedged path", code, len(body))
	}
}

func TestOnlyWebDavPlaybackUsesTheHedgedClient(t *testing.T) {
	if hedgedPlayback(&playbackProxyFixture{}) {
		t.Fatal("a non-WebDAV storage left OpenList's proxy")
	}
	webdav, err := op.GetDriver("WebDav")
	if err != nil {
		t.Fatal(err)
	}
	if !hedgedPlayback(webdav()) {
		t.Fatal("WebDAV playback does not use the hedged client")
	}
}

func racedPlaybackFixture(t *testing.T, policy func(int32, int) (time.Duration, int)) (*rangeOrigin, *playbackProxyFixture, http.Handler, string, []byte) {
	t.Helper()
	origin, d, handler, uri, payload := hedgedPlaybackFixture(t, time.Hour, policy)
	hedgedPlayback = func(driver.Driver) bool { return false } // Put back by the fixture.
	previous := playbackSilentAnswerWait
	playbackSilentAnswerWait = 200 * time.Millisecond
	t.Cleanup(func() { playbackSilentAnswerWait = previous })
	return origin, d, handler, uri, payload
}

func TestA115ReadWithoutAnAnswerIsAskedForOnAnotherConnection(t *testing.T) {
	origin, d, handler, uri, payload := racedPlaybackFixture(t, func(conn int32, _ int) (time.Duration, int) {
		if conn == 1 {
			return -1, 0
		}
		return 0, 206
	})
	ConfigureRequestDiagnostics(true)
	t.Cleanup(func() { ConfigureRequestDiagnostics(false) })
	code, body, elapsed := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != 206 || !bytes.Equal(body, payload[42:104]) {
		t.Fatal("the silent connection decided the read", code)
	}
	if elapsed < 200*time.Millisecond || elapsed > 2*time.Second || origin.conns.Load() != 2 || d.links.Load() != 1 {
		t.Fatal("expected one more connection and the same address", elapsed, origin.conns.Load(), d.links.Load())
	}
	if got := readTimingLinesLogged(); len(got) != 1 || !strings.Contains(got[0], " again=1 by=1") || strings.Contains(got[0], "wait_ms=-1") || !strings.Contains(got[0], "result=complete") {
		t.Fatal("the log does not say which connection answered", got)
	}
}

func TestA115ReadTriesAThirdConnectionButNoFourth(t *testing.T) {
	origin, _, handler, uri, payload := racedPlaybackFixture(t, func(conn int32, _ int) (time.Duration, int) {
		if conn < 3 {
			return -1, 0
		}
		return 500 * time.Millisecond, 206 // Later than the wait: whoever is asked last is waited for.
	})
	code, body, _ := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != 206 || !bytes.Equal(body, payload[42:104]) || origin.conns.Load() != 3 {
		t.Fatal("expected the third connection's answer", code, origin.conns.Load())
	}
}

func TestA115AnswerThatIsOnlyLateIsStillTheFirst(t *testing.T) {
	origin, _, handler, uri, payload := racedPlaybackFixture(t, func(conn int32, _ int) (time.Duration, int) {
		if conn == 1 {
			return 350 * time.Millisecond, 206
		}
		return -1, 0
	})
	code, body, elapsed := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != 206 || !bytes.Equal(body, payload[42:104]) || elapsed > time.Second || origin.conns.Load() != 2 {
		t.Fatal("a late answer was thrown away", code, elapsed, origin.conns.Load())
	}
}

// Two connections of the film are all 115 grants: the next one goes on in place of the silent one.
func TestA115ReadThatMayNotHaveAThirdConnectionReplacesTheSilentOne(t *testing.T) {
	origin, _, handler, uri, payload := racedPlaybackFixture(t, func(conn int32, _ int) (time.Duration, int) {
		switch conn {
		case 1:
			return -1, 0
		case 2:
			return 0, http.StatusForbidden
		}
		return 0, 206
	})
	origin.refusal = `{"message":"115 pmt 3-2"}`
	code, body, _ := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != 206 || !bytes.Equal(body, payload[42:104]) || origin.conns.Load() != 3 {
		t.Fatal("the silent connection was not given up for another", code, origin.conns.Load())
	}
}

func TestA115ReadRefusedEverywhereKeepsTheRefusal(t *testing.T) {
	origin, _, handler, uri, _ := racedPlaybackFixture(t, func(conn int32, _ int) (time.Duration, int) {
		if conn == 1 {
			return -1, 0
		}
		return 0, http.StatusForbidden
	})
	origin.refusal = `{"message":"115 pmt 3-2"}`
	w := playbackRecoveryRequest(handler, uri)
	if w.Code != http.StatusForbidden || w.Header().Get("X-Thru3D-Upstream-Reason") != "cdn_connections_limited" || origin.conns.Load() != 3 {
		t.Fatal("the client cannot tell why", w.Code, w.Header().Get("X-Thru3D-Upstream-Reason"), origin.conns.Load())
	}
}

func TestA115RefusalIsReportedAtOnce(t *testing.T) {
	origin, _, handler, uri, _ := racedPlaybackFixture(t, func(int32, int) (time.Duration, int) { return 0, http.StatusForbidden })
	origin.refusal = `{"message":"115 pmt 3-2"}`
	code, body, elapsed := timedPlaybackRequest(t, handler, uri, 5*time.Second)
	if code != http.StatusForbidden || len(body) != 0 || elapsed > 150*time.Millisecond || origin.conns.Load() != 1 {
		t.Fatal("a refusal was asked again", code, elapsed, origin.conns.Load())
	}
}

func TestA115ReadThePlayerDropsEndsEveryConnection(t *testing.T) {
	origin, _, handler, uri, _ := racedPlaybackFixture(t, func(int32, int) (time.Duration, int) { return -1, 0 })
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		defer close(done)
		r := httptest.NewRequest("GET", uri, nil).WithContext(ctx)
		r.Header.Set("User-Agent", "fixture-player")
		r.Header.Set("Range", "bytes=42-103")
		handler.ServeHTTP(httptest.NewRecorder(), r)
	}()
	time.Sleep(300 * time.Millisecond)
	cancel()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("a jump elsewhere still waits for the silent connections")
	}
	if origin.conns.Load() != 2 {
		t.Fatal("unexpected connections", origin.conns.Load())
	}
}

func TestOnly115IsAskedAgainOnANewConnection(t *testing.T) {
	for name, want := range map[string]int{"115 Open": 2, "115 Client": 2, "WebDav": 1, "QuarkOpen": 0, "AliyundriveOpen": 0, "PikPakPlayer": 0} {
		patience, raced := patienceFor(&playbackProxyFixture{driverName: name})
		if raced != (want > 0) || patience.spare != want || patience.fresh != (want == 2) {
			t.Fatal(name, patience, raced)
		}
	}
}
