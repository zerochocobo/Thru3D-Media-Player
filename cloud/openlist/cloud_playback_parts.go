package cloudcore

import (
	"context"
	"errors"
	"fmt"
	"io"
	"maps"
	"net/http"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
	"github.com/OpenListTeam/OpenList/v4/pkg/http_range"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils"
)

// Baidu gave one listener about 1 MB/s on a single connection, less than a 4K film needs
// in a reported case. A long read is therefore fetched as consecutive ranges, one for the bytes the
// player wants now and up to playbackPartsAhead for those that follow.
//
// OpenList's own downloader (Quark, PikPak) is not used: it accepts any 2xx body for a later
// part, so a refusal answered with 200 would reach the decoder as media, and it repeats a
// refused part without end. Here every part must be the exact range asked for, and a refusal
// finishes the same response on one connection without the player noticing.
var (
	playbackPartMin    int64 = 2 << 20
	playbackPartMax    int64 = 8 << 20
	playbackPartWarmup int64 = 512 << 10 // Probes and abandoned seeks stay on one connection.
)

const (
	playbackPartsAhead   = 2 // Across all readers of one file (playback, listening, subtitles).
	playbackPartSpan     = 2 * time.Second
	playbackPartFailures = 2
)

var playbackRestPauses = []time.Duration{0, 200 * time.Millisecond, time.Second, 2 * time.Second}

// partedPlayback decides which storages are read this way; tests replace it.
var partedPlayback = func(storage driver.Driver) bool { return storage.Config().Name == "BaiduNetdisk" }

var errPlaybackPart = errors.New("upstream did not return the requested part")

type playbackPart struct {
	received *atomic.Int64 // The file's count of body bytes from the provider.
	start   int64
	buf     []byte
	ahead   bool
	release func() // Gives back the look-ahead slot; safe to repeat.
	changed chan struct{}

	mu     sync.Mutex
	header http.Header
	n      int
	done   bool
	err    error
	took   time.Duration
}

func (p *playbackPart) update(change func()) {
	p.mu.Lock()
	change()
	p.mu.Unlock()
	select {
	case p.changed <- struct{}{}:
	default:
	}
}

func (p *playbackPart) fetch(open func(context.Context, int64, int64) (*http.Response, error), ctx context.Context) {
	defer p.release()
	began := time.Now()
	res, err := open(ctx, p.start, p.start+int64(len(p.buf))-1)
	if err == nil {
		defer res.Body.Close()
		p.update(func() { p.header = res.Header })
		at := 0
		for at < len(p.buf) && err == nil {
			var n int
			n, err = res.Body.Read(p.buf[at:])
			at += n
			if n > 0 {
				p.received.Add(int64(n))
				p.update(func() { p.n = at })
			}
		}
		if at == len(p.buf) {
			err = nil
		} else if err == io.EOF {
			err = io.ErrUnexpectedEOF
		}
	}
	p.update(func() { p.done, p.err, p.took = true, err, time.Since(began) })
}

type partedRead struct {
	w          http.ResponseWriter
	links      *cloudPlaybackLinks
	file       model.Obj
	open       func(context.Context, int64, int64) (*http.Response, error)
	ctx        context.Context
	start, end int64

	window   []*playbackPart // In file order; the first is being sent.
	next     int64           // First byte no part covers yet.
	pos      int64           // First byte not sent yet.
	partSize int64
	failures int
	parts    int
	peak     int
	fallback string
}

// playbackPartRange reports the single long range worth splitting.
func playbackPartRange(r *http.Request, size int64) (start, end int64, ok bool) {
	if r.Method != http.MethodGet {
		return 0, 0, false
	}
	ranges, err := http_range.ParseRange(r.Header.Get("Range"), size)
	if err != nil || len(ranges) != 1 || ranges[0].Length <= 2*playbackPartMin {
		return 0, 0, false
	}
	return ranges[0].Start, ranges[0].Start + ranges[0].Length - 1, true
}

// proxyPlaybackParts answers false when nothing was sent and the ordinary proxy should serve
// the request instead.
func proxyPlaybackParts(w http.ResponseWriter, r *http.Request, link *model.Link, file model.Obj, links *cloudPlaybackLinks, trace *baiduProxyRange) (bool, error) {
	size := file.GetSize()
	start, end, ok := playbackPartRange(r, size)
	if !ok || links.single.Load() {
		return false, nil
	}
	ctx, cancel := context.WithCancel(r.Context())
	defer cancel()
	header := cloudnet.ProcessHeader(r.Header, link.Header)
	location := link.URL
	open := func(ctx context.Context, start, end int64) (*http.Response, error) {
		request := header.Clone()
		request.Set("Range", fmt.Sprintf("bytes=%d-%d", start, end))
		res, err := cloudnet.RequestHttp(ctx, http.MethodGet, request, location)
		if err != nil {
			return nil, err
		}
		if res.StatusCode != http.StatusPartialContent || res.Header.Get("Content-Range") != fmt.Sprintf("bytes %d-%d/%d", start, end, size) {
			_ = res.Body.Close()
			return nil, errPlaybackPart
		}
		return res, nil
	}
	read := &partedRead{w: w, links: links, file: file, open: open, ctx: ctx,
		start: start, end: end, pos: start, next: start, partSize: playbackPartMin}
	err := read.run()
	if trace != nil {
		trace.parts, trace.partsPeak, trace.partsFallback = read.parts, read.peak, read.fallback
	}
	if read.pos == start && errors.Is(err, errPlaybackPart) {
		links.single.Store(true)
		return false, nil
	}
	return true, err
}

func (s *partedRead) run() error {
	ctx, cancel := context.WithCancel(s.ctx)
	defer cancel()
	for s.pos <= s.end {
		if len(s.window) == 0 {
			s.next = s.pos
			s.launch(ctx, func() {}, false)
		}
		part := s.window[0]
		part.release() // It is the wanted part now, no longer one ahead.
		err := s.send(ctx, part)
		if err == nil {
			s.failures = 0
			s.partSize = min(max(int64(float64(len(part.buf))/max(part.took, time.Millisecond).Seconds()*playbackPartSpan.Seconds()), playbackPartMin), playbackPartMax)
			s.window = s.window[1:]
			continue
		}
		if s.ctx.Err() != nil || !part.failed() || s.pos == s.start {
			return err // The player left, or the first bytes failed as a plain read would.
		}
		s.failures++
		if part.ahead && refusedPlaybackPart(err) {
			s.links.single.Store(true)
			s.fallback = "refused"
		} else if s.failures > playbackPartFailures {
			s.fallback = "failed"
		}
		if s.fallback != "" {
			cancel() // Free the other connections before asking for the last one.
			return s.sendRest()
		}
		// Only the missing bytes of this part; those already fetched after it stay.
		again := s.newPart(s.pos, part.start+int64(len(part.buf))-s.pos)
		s.window[0] = again
		go again.fetch(s.open, ctx)
	}
	return nil
}

func (s *partedRead) newPart(start, length int64) *playbackPart {
	return &playbackPart{received: &s.links.received, start: start, buf: make([]byte, length), release: func() {}, changed: make(chan struct{}, 1)}
}

func (s *partedRead) launch(ctx context.Context, release func(), ahead bool) {
	part := s.newPart(s.next, min(s.partSize, s.end-s.next+1))
	part.ahead, part.release = ahead, release
	s.next += int64(len(part.buf))
	s.window = append(s.window, part)
	s.parts++
	s.peak = max(s.peak, len(s.window))
	go part.fetch(s.open, ctx)
}

// lookAhead runs only between writes: a player that stops reading starts no new part.
func (s *partedRead) lookAhead(ctx context.Context) {
	if s.pos-s.start < playbackPartWarmup {
		return
	}
	for len(s.window) <= playbackPartsAhead && s.next <= s.end && !s.links.single.Load() {
		if s.links.ahead.Add(1) > playbackPartsAhead {
			s.links.ahead.Add(-1)
			return
		}
		s.launch(ctx, sync.OnceFunc(func() { s.links.ahead.Add(-1) }), true)
	}
}

func (p *playbackPart) failed() bool {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.done && p.err != nil
}

// send delivers the part while it is still arriving.
func (s *partedRead) send(ctx context.Context, part *playbackPart) error {
	for {
		part.mu.Lock()
		header, have, done, err := part.header, part.n, part.done, part.err
		part.mu.Unlock()
		if at := int(s.pos - part.start); at < have {
			if s.pos == s.start {
				s.sendHeader(header)
			}
			n, err := s.w.Write(part.buf[at:have])
			s.pos += int64(n)
			if err != nil {
				return err
			}
			s.lookAhead(ctx)
			continue
		}
		if done {
			return err
		}
		select {
		case <-part.changed:
		case <-ctx.Done():
			return ctx.Err()
		}
	}
}

func (s *partedRead) sendHeader(upstream http.Header) {
	header := s.w.Header()
	maps.Copy(header, upstream)
	header.Set("Content-Disposition", utils.GenerateContentDisposition(s.file.GetName()))
	header.Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", s.start, s.end, s.file.GetSize()))
	header.Set("Content-Length", strconv.FormatInt(s.end-s.start+1, 10))
	s.w.WriteHeader(http.StatusPartialContent)
}

// sendRest asks again for a while: the server may not have noticed yet that the cancelled
// connections are gone, and would count them against this one.
func (s *partedRead) sendRest() error {
	var res *http.Response
	var err error
	for _, pause := range playbackRestPauses {
		select {
		case <-time.After(pause):
		case <-s.ctx.Done():
			return s.ctx.Err()
		}
		if res, err = s.open(s.ctx, s.pos, s.end); err == nil {
			break
		}
	}
	if err != nil {
		// One connection is refused as well (an expired ticket): not a limit on their number.
		s.links.single.Store(false)
		return err
	}
	defer res.Body.Close()
	n, err := utils.CopyWithBuffer(s.w, &receivedBody{res.Body, &s.links.received})
	s.pos += n
	return err
}

// receivedBody adds what arrives to the file's count of body bytes from the provider.
type receivedBody struct {
	io.Reader
	received *atomic.Int64
}

func (b *receivedBody) Read(p []byte) (int, error) {
	n, err := b.Reader.Read(p)
	b.received.Add(int64(n))
	return n, err
}

// A refusal, unlike a broken connection or a busy gateway, will not pass on a second try.
func refusedPlaybackPart(err error) bool {
	var status cloudnet.HttpStatusCodeError
	return errors.Is(err, errPlaybackPart) || errors.As(err, &status) && status < 500
}
