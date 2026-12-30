// Compiled in the Windows build tree with the original OpenList comic reader.
// The selected handle, index and decompressed page never enter a web server.
package cloudcore

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"strings"
	"time"
)

const maxWindowsPage = 32 << 20

// The headset's SmallRarCache: an old RAR scatters its headers between the pictures, so a small one is
// cheaper to bring over once than to ask for piece by piece.
const maxWholeRar = 256 << 20

// An archive of a cloud drive or a server, read by ranges from the address the player was given.
type windowsWeb struct {
	address string
	headers http.Header
	client  *http.Client
	size    int64
	tag     string
}

// A connection can stay open with nothing coming through it.
const windowsStall = 20 * time.Second

type windowsBody struct {
	io.ReadCloser
	idle *time.Timer
	stop context.CancelFunc
}

func (b *windowsBody) Read(p []byte) (int, error) {
	n, e := b.ReadCloser.Read(p)
	if n > 0 {
		b.idle.Reset(windowsStall)
	}
	return n, e
}

func (b *windowsBody) Close() error {
	b.idle.Stop()
	defer b.stop()
	return b.ReadCloser.Close()
}

func (w *windowsWeb) get(span string) (*http.Response, error) {
	ctx, stop := context.WithCancel(context.Background())
	req, e := http.NewRequestWithContext(ctx, "GET", w.address, nil)
	if e != nil {
		stop()
		return nil, errComicRange
	}
	for k, v := range w.headers {
		req.Header[k] = v
	}
	req.Header.Set("Accept-Encoding", "identity")
	if span != "" {
		req.Header.Set("Range", span)
	}
	res, e := w.client.Do(req)
	if e != nil {
		stop()
		return nil, e
	}
	res.Body = &windowsBody{res.Body, time.AfterFunc(windowsStall, stop), stop}
	return res, nil
}

// A drive that counts connections refuses until it forgets the last ones. It is asked again, as a film is.
func windowsBusy(res *http.Response) bool {
	return res.StatusCode == 429 || res.StatusCode >= 500 ||
		(res.StatusCode == 403 && res.Header.Get("X-Thru3D-Upstream-Reason") == "cdn_connections_limited")
}

func (w *windowsWeb) ReadAt(p []byte, off int64) (int, error) {
	var last error
	tries := 3
	for attempt := 0; attempt < tries; attempt++ {
		if attempt > 0 {
			time.Sleep(time.Duration(attempt) * time.Second)
		}
		res, e := w.get(fmt.Sprintf("bytes=%d-%d", off, off+int64(len(p))-1))
		if e != nil {
			last = errComicBusy
			continue
		}
		n := 0
		switch {
		case res.StatusCode == 206 && w.same(res, off):
			n, e = io.ReadFull(res.Body, p)
		case windowsBusy(res):
			if e = errComicBusy; res.StatusCode == 403 {
				tries = 6
			}
		default:
			res.Body.Close()
			return 0, errComicRange
		}
		res.Body.Close()
		if e == nil {
			return n, nil
		}
		last = errComicBusy
	}
	return 0, last
}

// The answer is the part that was asked for, of the archive that was listed.
func (w *windowsWeb) same(res *http.Response, off int64) bool {
	var start, end, size int64
	if _, e := fmt.Sscanf(res.Header.Get("Content-Range"), "bytes %d-%d/%d", &start, &end, &size); e != nil || start != off {
		return false
	}
	tag := res.Header.Get("ETag")
	if w.size == 0 {
		w.size, w.tag = size, tag
	}
	return size == w.size && (tag == "" || w.tag == "" || tag == w.tag)
}

func (w *windowsWeb) whole() ([]byte, error) {
	res, e := w.get("")
	if e != nil || res.StatusCode != 200 {
		if e == nil {
			res.Body.Close()
		}
		return nil, errComicBusy
	}
	defer res.Body.Close()
	data := make([]byte, w.size)
	if _, e = io.ReadFull(res.Body, data); e != nil {
		return nil, errComicBusy
	}
	return data, nil
}

// OpenAddress lists an archive that has no path. A drive's own server is asked no faster than on the headset.
func (b *WindowsPages) OpenAddress(address, headers, proxy string, drive bool, title, password, key string) map[string]any {
	refused := map[string]any{"state": "error", "error": errComicRange.Error()}
	u, e := url.Parse(address)
	if e != nil || (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return refused
	}
	transport := &http.Transport{ResponseHeaderTimeout: 40 * time.Second, IdleConnTimeout: time.Minute}
	if proxy != "" {
		via, e := url.Parse(proxy)
		if e != nil {
			return refused
		}
		transport.Proxy = http.ProxyURL(via)
	}
	w := &windowsWeb{address: address, headers: http.Header{}}
	for _, line := range strings.Split(headers, "\r\n") {
		if k, v, ok := strings.Cut(line, ":"); ok {
			w.headers.Set(strings.TrimSpace(k), strings.TrimSpace(v))
		}
	}
	w.client = &http.Client{Transport: transport, Timeout: 10 * time.Minute, CheckRedirect: func(req *http.Request, via []*http.Request) error {
		if len(via) > 5 {
			return http.ErrUseLastResponse
		}
		// An account's headers stay with the host they were made for.
		if req.URL.Host != via[0].URL.Host {
			// Some stores answer only the program that the link was made for.
			req.Header = http.Header{"Accept-Encoding": {"identity"}}
			for _, k := range []string{"Range", "User-Agent"} {
				if v := via[0].Header.Get(k); v != "" {
					req.Header.Set(k, v)
				}
			}
		}
		return nil
	}}
	head := make([]byte, 8)
	if _, e = w.ReadAt(head, 0); e != nil {
		return map[string]any{"state": "error", "error": comicError(e, password)}
	}
	ext := strings.ToLower(path.Ext(title))
	if (ext == ".rar" || ext == ".cbr") && w.size <= maxWholeRar && bytes.HasPrefix(head, []byte("Rar!\x1a\x07\x00")) {
		data, e := w.whole()
		if e != nil {
			return map[string]any{"state": "error", "error": comicError(e, password)}
		}
		return b.open(bytes.NewReader(data), w.size, false, title, password, key)
	}
	return b.open(w, w.size, drive, title, password, key)
}

// WindowsCover is the headset's cover of a comic (comic_cover.go).
func WindowsCover(f io.ReaderAt, size int64, title string) ([]byte, string) {
	ctx, stop := context.WithTimeout(context.Background(), windowsStall)
	defer stop()
	page, e := comicCover(ctx, f, size, title)
	return page, comicError(e, "")
}

type WindowsPages struct{ session *comicSession }

func (b *WindowsPages) Open(f io.ReaderAt, size int64, title, password, key string) map[string]any {
	return b.open(f, size, false, title, password, key)
}

func (b *WindowsPages) open(f io.ReaderAt, size int64, remote bool, title, password, key string) map[string]any {
	s := &comicSource{ctx: context.Background(), size: size, remote: remote, windowsFile: f}
	c, e := comicIndex(s, title, password)
	if e == nil {
		// Enforce the pipe budget before password verification can decompress a page.
		for _, p := range c.pages {
			if p.Size > maxWindowsPage {
				return map[string]any{"state": "error", "error": errComicLimit.Error()}
			}
		}
		for i, p := range c.pages {
			if p.encrypted {
				_, e = c.page(i)
				break
			}
		}
		if e == nil && c.verifyFirst && len(c.pages) > 0 {
			_, e = c.page(0)
		}
		c.windowsPage = nil
	}
	if e != nil {
		return map[string]any{"state": "error", "error": comicError(e, password)}
	}
	b.session = c
	return map[string]any{"state": "ready", "entries": c.listing(key), "session": key}
}

func (b *WindowsPages) Read(index int) ([]byte, string) {
	c := b.session
	if c == nil || index < 0 || index >= len(c.pages) || c.pages[index].Size > maxWindowsPage {
		return nil, errComicLimit.Error()
	}
	c.source.reads, c.source.bytes = 0, 0
	_, e := c.page(index)
	p := c.windowsPage
	c.windowsPage = nil
	return p, comicError(e, "")
}
