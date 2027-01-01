package cloudcore

import (
	"cmp"
	"context"
	"crypto/tls"
	"fmt"
	"net/http"
	"net/http/httptrace"
	"strings"
	"sync"
	"time"
)

// Where one playback read of a drive spends its time, one line per read in the request log.
//
// A film whose index is scattered opens with dozens of short reads (34 in 16 s,
// 20 in 43 s), and the logs only showed how long each took in all. This separates the
// address lookup, name resolution, connection, handshake, the server's own wait and the body.
// Refused reads get a line too: the client asks again without telling anyone, and a refusal per
// jump looks exactly like a slow server from outside. Numbers and fixed labels only.
type readTiming struct {
	mu      sync.Mutex
	links   *cloudPlaybackLinks
	fields  string
	quiet   bool // Past the opening: only a refusal is worth a line.
	started time.Time
	link    time.Duration

	dnsFrom, dialFrom, tlsFrom, asked, answered time.Time
	dns, dial, tls                              time.Duration
	lookups, dials                              int
	reused                                      bool
	protocol                                    string
	again, by                                   int // Connections asked beside a silent one, and which one answered.

	first, last time.Time
	writing     time.Duration
	bytes       int64

	status          int
	reason, refusal string
	parts           *partTrace // Of a read split over several connections.
}

// The first reads after a pause cover any opening seen so far; a film that keeps jumping must
// not push everything else out of the bounded log.
const (
	readTimingLines = 64
	readTimingPause = 10 * time.Second
)

func beginReadTiming(r *http.Request, lease *cloudPlaybackLease, read *playbackRead) *readTiming {
	name := lease.storage.Config().Name
	if r.Method != http.MethodGet || name == "BaiduNetdisk" { // Baidu has its own trace.
		return nil
	}
	cloudTrace.Lock()
	enabled := cloudTrace.enabled
	cloudTrace.Unlock()
	if !enabled {
		return nil
	}
	start, _ := baiduByteRange(strings.TrimPrefix(r.Header.Get("Range"), "bytes="))
	others, _ := read.others()
	idle := int64(-1)
	if ended := lease.ended.Load(); ended != 0 {
		idle = time.Since(time.Unix(0, ended)).Milliseconds()
	}
	if idle >= readTimingPause.Milliseconds() {
		lease.reads.Store(0) // Counted on the file, not the lease: a refused read gets a new lease.
	}
	number := lease.reads.Add(1)
	return &readTiming{links: lease.cloudPlaybackLinks, started: time.Now(), quiet: number > readTimingLines,
		fields: fmt.Sprintf("cloud_read driver=%s read=%d start=%d since_last_ms=%d others=%d", driverLabel(name), number, start, idle, others)}
}

// observe adds the network steps of the request made with the returned context.
func (t *readTiming) observe(ctx context.Context) context.Context {
	since := func(from *time.Time, total *time.Duration) {
		if !from.IsZero() {
			*total += time.Since(*from)
			*from = time.Time{}
		}
	}
	locked := func(work func()) { t.mu.Lock(); defer t.mu.Unlock(); work() }
	return httptrace.WithClientTrace(ctx, &httptrace.ClientTrace{
		DNSStart: func(httptrace.DNSStartInfo) { locked(func() { t.lookups++; t.dnsFrom = time.Now() }) },
		DNSDone:  func(httptrace.DNSDoneInfo) { locked(func() { since(&t.dnsFrom, &t.dns) }) },
		ConnectStart: func(string, string) {
			locked(func() {
				t.dials++
				if t.dialFrom.IsZero() { // Two address families may be tried side by side.
					t.dialFrom = time.Now()
				}
			})
		},
		ConnectDone: func(_, _ string, err error) {
			if err == nil {
				locked(func() { since(&t.dialFrom, &t.dial) })
			}
		},
		TLSHandshakeStart: func() { locked(func() { t.tlsFrom = time.Now() }) },
		TLSHandshakeDone: func(state tls.ConnectionState, _ error) {
			locked(func() { since(&t.tlsFrom, &t.tls); t.protocol = state.NegotiatedProtocol })
		},
		GotConn: func(info httptrace.GotConnInfo) { locked(func() { t.reused = info.Reused }) },
		WroteRequest: func(httptrace.WroteRequestInfo) {
			locked(func() {
				if t.again == 0 { // Else the wait goes on from the first question.
					t.asked, t.answered = time.Now(), time.Time{}
				}
			})
		},
		GotFirstResponseByte: func() {
			locked(func() {
				if t.again == 0 {
					t.answered = time.Now()
				}
			})
		},
	})
}

func (t *readTiming) askedAgain() {
	if t == nil {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	t.again++
}

func (t *readTiming) answeredBy(number int) {
	if t == nil {
		return
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	if t.again > 0 {
		t.answered, t.by = time.Now(), number
	}
}

// wrote counts body bytes handed to the player and the time it took to accept them.
func (t *readTiming) wrote(from time.Time, n int) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.last = time.Now()
	t.writing += t.last.Sub(from)
	if t.first.IsZero() {
		t.first = from
	}
	t.bytes += int64(n)
}

func (t *readTiming) finish(result string) {
	now := time.Now()
	t.links.ended.Store(now.UnixNano())
	if t.quiet && t.reason == "" {
		return
	}
	t.mu.Lock()
	wait, body := int64(-1), int64(0)
	if !t.asked.IsZero() && !t.answered.IsZero() {
		wait = t.answered.Sub(t.asked).Milliseconds()
	}
	if !t.first.IsZero() {
		body = t.last.Sub(t.first).Milliseconds()
	}
	line := fmt.Sprintf("%s %s link_ms=%d dns=%d dns_ms=%d dials=%d connect_ms=%d tls_ms=%d reused=%t proto=%s wait_ms=%d bytes=%d body_ms=%d player_ms=%d status=%d reason=%s refusal=%s result=%s elapsed_ms=%d kept=%d%s",
		now.UTC().Format(time.RFC3339Nano), t.fields, t.link.Milliseconds(), t.lookups, t.dns.Milliseconds(), t.dials, t.dial.Milliseconds(), t.tls.Milliseconds(),
		t.reused, cmp.Or(t.protocol, "none"), wait, t.bytes, body, t.writing.Milliseconds(), t.status, cmp.Or(t.reason, "none"), cmp.Or(t.refusal, "none"),
		result, now.Sub(t.started).Milliseconds(), t.links.kept.Load(), t.parts)
	if t.again > 0 {
		line += fmt.Sprintf(" again=%d by=%d", t.again, t.by)
	}
	t.mu.Unlock()
	cloudTrace.Lock()
	if !cloudTrace.enabled {
		cloudTrace.Unlock()
		return
	}
	sink := appendCloudTraceLocked(line)
	cloudTrace.Unlock()
	if sink != nil {
		sink.Record(line)
	}
}
