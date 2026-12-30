package cloudcore

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptrace"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
	"github.com/OpenListTeam/OpenList/v4/internal/stream"
	"github.com/OpenListTeam/OpenList/v4/pkg/http_range"
)

// partCause keeps why a part failed. OpenList's multi-part downloader (PikPak, Quark) gives a failed
// read up by cancelling every part, and its reader then answers only "context canceled" (for example,
// two PikPak films refused, with no status to tell a used-up allowance from a broken file).
type partCause struct {
	mu  sync.Mutex
	err error
}

func (p *partCause) note(ctx context.Context, err error) {
	if err == nil || err == io.EOF || errors.Is(err, context.Canceled) || ctx.Err() != nil {
		return // The cancellation that follows the cause, or a player that left.
	}
	p.mu.Lock()
	p.err = err // The last one: earlier refusals of a later part are retried.
	p.mu.Unlock()
}

func (p *partCause) last() error {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.err
}

type partBody struct {
	io.ReadCloser
	ctx      context.Context
	cause    *partCause
	received *atomic.Int64
	timing   *partTiming
}

func (b *partBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.received.Add(int64(n))
	b.timing.add(n)
	b.cause.note(b.ctx, err)
	return n, err
}

func (b *partBody) Close() error {
	b.timing.end(nil)
	return b.ReadCloser.Close()
}

// partTrace says how the connections of one split read did, which the read's own line cannot: it
// showed no connection, no wait and only what reached the player in order. Nil does nothing.
type partTrace struct {
	mu                            sync.Mutex
	parts, failed, dialed, opened int
	bytes                         int64
	waits, rates                  []int64 // Of the first partTraceKept parts that brought anything: ms, KB/s.
}

const partTraceKept = 48 // The opening is what matters; a film goes on for thousands.

type partTiming struct {
	trace                 *partTrace
	mu                    sync.Mutex
	asked, answered, last time.Time
	bytes                 int64
	ended                 bool
}

func (t *partTrace) begin(ctx context.Context) (context.Context, *partTiming) {
	if t == nil {
		return ctx, nil
	}
	t.mu.Lock()
	t.parts++
	t.mu.Unlock()
	timing := &partTiming{trace: t, asked: time.Now()}
	return httptrace.WithClientTrace(ctx, &httptrace.ClientTrace{
		GotConn: func(info httptrace.GotConnInfo) {
			t.mu.Lock()
			if !info.Reused {
				t.opened++
			}
			t.mu.Unlock()
		},
		ConnectStart: func(string, string) { t.mu.Lock(); t.dialed++; t.mu.Unlock() },
		GotFirstResponseByte: func() {
			timing.mu.Lock()
			timing.answered = time.Now()
			timing.mu.Unlock()
		},
	}), timing
}

func (p *partTiming) add(n int) {
	if p == nil || n <= 0 {
		return
	}
	p.mu.Lock()
	p.bytes += int64(n)
	p.last = time.Now()
	p.mu.Unlock()
}

func (p *partTiming) end(err error) {
	if p == nil {
		return
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.ended {
		return
	}
	p.ended = true
	t := p.trace
	t.mu.Lock()
	defer t.mu.Unlock()
	if err != nil {
		t.failed++
	}
	t.bytes += p.bytes
	if p.bytes > 0 && !p.answered.IsZero() && len(t.waits) < partTraceKept {
		t.waits = append(t.waits, p.answered.Sub(p.asked).Milliseconds()) // Connection and handshake included.
		t.rates = append(t.rates, p.bytes*1000/1024/max(p.last.Sub(p.answered).Milliseconds(), 1))
	}
}

// String is the tail of the read's line: least/median/most over the kept parts.
func (t *partTrace) String() string {
	if t == nil {
		return ""
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	spread := func(values []int64) string {
		if len(values) == 0 {
			return "none"
		}
		sorted := slices.Sorted(slices.Values(values))
		return fmt.Sprintf("%d/%d/%d", sorted[0], sorted[len(sorted)/2], sorted[len(sorted)-1])
	}
	return fmt.Sprintf(" parts=%d parts_failed=%d parts_dialed=%d parts_opened=%d parts_bytes=%d part_wait_ms=%s part_kb_s=%s",
		t.parts, t.failed, t.dialed, t.opened, t.bytes, spread(t.waits), spread(t.rates))
}

// firstPartSize is where a drive's parts begin before they grow to the link's own size (see
// openlist-first-parts.patch). PikPak limits each connection to some 60 to 800 KB/s, so with parts
// of 2 MB the player had one connection's worth of the opening after 15 s although six were busy.
// Shorter parts add overhead. Each part is a request of its own that takes PikPak up to 1.5 s
// to answer, and six parts of 256 KB held a healthy line to half its speed for the first 16 MB.
// Other drives keep the sizes they were measured with.
func firstPartSize(storage driver.Driver) int {
	if storage.Config().Name == "PikPakPlayer" {
		return 512 << 10
	}
	return 0
}

// observedParts is the same link, still split and reassembled by OpenList, with each part requested
// here: the same address, headers and range as its default request, and the failure kept in cause.
func observedParts(link *model.Link, first int, request http.Header, size int64, cause *partCause, received *atomic.Int64, trace *partTrace) *model.Link {
	read := func(ctx context.Context, part http_range.Range) (io.ReadCloser, error) {
		header := http_range.ApplyRangeToHttpHeader(part, cloudnet.ProcessHeader(request, link.Header))
		ctx, timing := trace.begin(ctx)
		res, err := cloudnet.RequestHttp(ctx, http.MethodGet, header, link.URL)
		if err == nil && !partAnswer(res, part, size) {
			_ = res.Body.Close()
			err = errPlaybackPart
		}
		if err != nil {
			cause.note(ctx, err)
			timing.end(err)
			return nil, err
		}
		return &partBody{res.Body, ctx, cause, received, timing}, nil
	}
	// What stream.GetRangeReaderFromLink builds from a link with parts, plus the shorter first ones.
	down := cloudnet.NewDownloader(func(d *cloudnet.Downloader) {
		d.Concurrency, d.PartSize, d.FirstPartSize = link.Concurrency, link.PartSize, first
		d.HttpClient = cloudnet.GetRangeReaderHttpRequestFunc(stream.RangeReaderFunc(read))
	})
	return &model.Link{URL: link.URL, Header: link.Header, ContentLength: link.ContentLength,
		RangeReader: stream.RangeReaderFunc(func(ctx context.Context, part http_range.Range) (io.ReadCloser, error) {
			return down.Download(ctx, &cloudnet.HttpRequestParams{Range: part, Size: size})
		})}
}

// partAnswer: the exact range of a file of this size, or the whole file when that is what was asked.
func partAnswer(res *http.Response, part http_range.Range, size int64) bool {
	if res.StatusCode == http.StatusPartialContent {
		return res.Header.Get("Content-Range") == fmt.Sprintf("bytes %d-%d/%d", part.Start, part.Start+part.Length-1, size)
	}
	return res.StatusCode == http.StatusOK && part.Start == 0 && part.Length == size && res.ContentLength == size
}
