package cloudcore

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"sync"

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
	ctx   context.Context
	cause *partCause
}

func (b *partBody) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.cause.note(b.ctx, err)
	return n, err
}

// observedParts is the same link, still split and reassembled by OpenList, with each part requested
// here: the same address, headers and range as its default request, and the failure kept in cause.
func observedParts(link *model.Link, request http.Header, size int64, cause *partCause) *model.Link {
	read := func(ctx context.Context, part http_range.Range) (io.ReadCloser, error) {
		header := http_range.ApplyRangeToHttpHeader(part, cloudnet.ProcessHeader(request, link.Header))
		res, err := cloudnet.RequestHttp(ctx, http.MethodGet, header, link.URL)
		if err == nil && !partAnswer(res, part, size) {
			_ = res.Body.Close()
			err = errPlaybackPart
		}
		if err != nil {
			cause.note(ctx, err)
			return nil, err
		}
		return &partBody{res.Body, ctx, cause}, nil
	}
	return &model.Link{URL: link.URL, Header: link.Header, RangeReader: stream.RangeReaderFunc(read),
		Concurrency: link.Concurrency, PartSize: link.PartSize, ContentLength: link.ContentLength}
}

// partAnswer: the exact range of a file of this size, or the whole file when that is what was asked.
func partAnswer(res *http.Response, part http_range.Range, size int64) bool {
	if res.StatusCode == http.StatusPartialContent {
		return res.Header.Get("Content-Range") == fmt.Sprintf("bytes %d-%d/%d", part.Start, part.Start+part.Length-1, size)
	}
	return res.StatusCode == http.StatusOK && part.Start == 0 && part.Length == size && res.ContentLength == size
}
