package cloudcore

import (
	"context"
	"crypto/tls"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/http/httptrace"
	"sync/atomic"
	"testing"
	"time"
)

// silentTLS passes connections on to a TLS server; stall decides how long one is held first (<0: forever).
func silentTLS(t *testing.T, target string, stall func(number int32) time.Duration) (string, *atomic.Int32) {
	t.Helper()
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = listener.Close() })
	taken := &atomic.Int32{}
	go func() {
		for {
			client, err := listener.Accept()
			if err != nil {
				return
			}
			wait := stall(taken.Add(1))
			go func() {
				defer client.Close()
				if wait < 0 {
					_, _ = io.Copy(io.Discard, client)
					return
				}
				time.Sleep(wait)
				server, err := net.Dial("tcp", target)
				if err != nil {
					return
				}
				defer server.Close()
				go func() { _, _ = io.Copy(server, client); _ = server.Close() }()
				_, _ = io.Copy(client, server)
			}()
		}
	}()
	return listener.Addr().String(), taken
}

func TestStalledHandshakeIsRacedByAnotherConnection(t *testing.T) {
	previous := playbackHandshakeWait
	playbackHandshakeWait = 150 * time.Millisecond
	defer func() { playbackHandshakeWait = previous }()
	var asked atomic.Int32
	origin := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked.Add(1)
		if r.ProtoMajor != 1 {
			t.Error("the drives' own client speaks HTTP/1.1", r.Proto)
		}
		_, _ = io.WriteString(w, "film")
	}))
	defer origin.Close()
	for _, c := range []struct {
		name        string
		stall       func(int32) time.Duration
		connections int32
		least, most time.Duration
	}{
		{"prompt", func(int32) time.Duration { return 0 }, 1, 0, 140 * time.Millisecond},
		{"first silent", func(n int32) time.Duration {
			if n == 1 {
				return -1
			}
			return 0
		}, 2, 150 * time.Millisecond, time.Second},
		// The first one is slow but does answer: it is not given up, whatever the others do.
		{"first slow, others silent", func(n int32) time.Duration {
			if n == 1 {
				return 600 * time.Millisecond
			}
			return -1
		}, 3, 600 * time.Millisecond, 2 * time.Second},
	} {
		asked.Store(0)
		address, taken := silentTLS(t, origin.Listener.Addr().String(), c.stall)
		transport := playbackTransport()
		transport.DialTLSContext = func(ctx context.Context, network, addr string) (net.Conn, error) {
			return racedHandshake(ctx, network, addr, &tls.Config{InsecureSkipVerify: true})
		}
		var dials, started, finished atomic.Int32
		ctx := httptrace.WithClientTrace(context.Background(), &httptrace.ClientTrace{
			ConnectStart:      func(string, string) { dials.Add(1) },
			TLSHandshakeStart: func() { started.Add(1) },
			TLSHandshakeDone:  func(tls.ConnectionState, error) { finished.Add(1) },
		})
		req, _ := http.NewRequestWithContext(ctx, http.MethodGet, "https://"+address+"/film", nil)
		began := time.Now()
		res, err := transport.RoundTrip(req)
		if err != nil {
			t.Fatal(c.name, err)
		}
		body, _ := io.ReadAll(res.Body)
		_ = res.Body.Close()
		took := time.Since(began)
		if string(body) != "film" || asked.Load() != 1 || taken.Load() != c.connections || dials.Load() != c.connections ||
			took < c.least || took > c.most || started.Load() == 0 || started.Load() != finished.Load() {
			t.Fatal(c.name, string(body), "requests", asked.Load(), "connections", taken.Load(), dials.Load(), took, started.Load(), finished.Load())
		}
		// The connection is kept and used again like any other.
		again, err := transport.RoundTrip(req.Clone(context.Background()))
		if err != nil || taken.Load() != c.connections {
			t.Fatal(c.name, "not reused", err, taken.Load())
		}
		_ = again.Body.Close()
		transport.CloseIdleConnections()
	}
}

func TestRacedHandshakeStillFailsAndStops(t *testing.T) {
	previous := playbackHandshakeWait
	playbackHandshakeWait = 50 * time.Millisecond
	defer func() { playbackHandshakeWait = previous }()
	config := &tls.Config{}
	// Nobody listens: answered at once, without further tries.
	closed, _ := net.Listen("tcp", "127.0.0.1:0")
	refused := closed.Addr().String()
	_ = closed.Close()
	if conn, err := racedHandshake(context.Background(), "tcp", refused, config); err == nil || conn != nil {
		t.Fatal("a refused connection was accepted", err)
	}
	// A certificate nobody vouches for stays refused.
	origin := httptest.NewTLSServer(http.NotFoundHandler())
	defer origin.Close()
	if _, err := racedHandshake(context.Background(), "tcp", origin.Listener.Addr().String(), config); err == nil {
		t.Fatal("an unknown certificate was accepted")
	}
	// The player leaves while every connection is silent.
	address, taken := silentTLS(t, "", func(int32) time.Duration { return -1 })
	ctx, cancel := context.WithTimeout(context.Background(), 400*time.Millisecond)
	defer cancel()
	began := time.Now()
	if _, err := racedHandshake(ctx, "tcp", address, config); err == nil || time.Since(began) > 2*time.Second {
		t.Fatal("not ended by its reader", err, time.Since(began))
	}
	if taken.Load() != playbackHandshakeTries {
		t.Fatal("tries are not bounded", taken.Load())
	}
}
