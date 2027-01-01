package cloudcore

import (
	"context"
	"errors"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
	"github.com/OpenListTeam/OpenList/v4/server/common"
	"github.com/gin-gonic/gin"
)

// A driver that keeps the provider's refusal code when asked for a download URL.
type cloudPlaybackLinker interface {
	PlayerLink(context.Context, model.Obj, model.LinkArgs) (*model.Link, error)
}

var errNoPlaybackURL = errors.New("invalid native playback link")

type cloudPlaybackReader interface {
	PlayerPlaybackTarget(context.Context, string, string) (model.Obj, error)
}

// A process-local capability binds the verified object, not a reusable path.
// Neither proxy requests nor Range seeks call op.Get or enumerate directories.
type cloudPlaybackLease struct {
	storage       driver.Driver
	mount, remote string
	file          model.Obj
	created       time.Time
	*cloudPlaybackLinks
}

// Separate byte readers for one verified file must share its UA-bound download
// ticket. Reissuing tickets per reader can invalidate an active reader's URL.
type cloudPlaybackLinks struct {
	mu     sync.Mutex
	links  map[string]cloudPlaybackLink
	ahead  atomic.Int32 // Parts being fetched ahead of what any reader of this file wants now.
	single atomic.Bool  // The provider refused a second connection for this file.
	// Body bytes the provider has sent for this file, counted where they arrive: parts are
	// held in memory before the player sees them, so what the player reads is not this.
	received atomic.Int64
	reads    atomic.Int64 // Timed reads since the last pause, and when the latest one ended (Unix ns).
	ended    atomic.Int64
	// Whether received says what the provider sent: 0 not read yet, 1 yes, 2 no (a reader of the
	// driver's own holds data this proxy never sees arrive).
	measured atomic.Int32
	// The latest refusal of a drive that gives an address once (Quark), under mu.
	refused   error
	refusedAt time.Time
	kept      atomic.Int64 // Times a new address was not to be had and the old one stayed in use.
}

const (
	cloudLinkPeriod       = 2 * time.Minute
	cloudLinkRefusalPause = 5 * time.Second
)

// Quark names the address of a file once and then refuses for some minutes (errno 22001). Asking
// again after the usual two minutes was refused every time (HYK8MYWY, 995388EH, 7VBENBJ4), while
// a read on the old address went on. Its address serves until the download server refuses it.
func addressGivenOnce(storage driver.Driver) bool {
	return storage != nil && storage.Config().Name == "QuarkOpen"
}

type cloudPlaybackLink struct {
	url            string
	header         http.Header
	expires        time.Time
	archiveExpires time.Time
	// Quark serves one connection at ~0.1 MiB/s; its driver's ranged parts reach
	// ~10 MiB/s on Quest. Dropping them made every leased read single-stream.
	concurrency, partSize int
}

func (cached cloudPlaybackLink) link() *model.Link {
	return &model.Link{URL: cached.url, Header: cached.header.Clone(), Concurrency: cached.concurrency, PartSize: cached.partSize}
}

var cloudPlaybackLeases = struct {
	sync.Mutex
	items map[string]*cloudPlaybackLease
}{items: map[string]*cloudPlaybackLease{}}

func playbackLeaseURL(storage driver.Driver, mount, remote string, file model.Obj) (string, error) {
	return boundPlaybackLeaseURL(storage, mount, remote, file, false)
}

func boundPlaybackLeaseURL(storage driver.Driver, mount, remote string, file model.Obj, archive bool) (string, error) {
	if streamBase == "" || file == nil || file.IsDir() || (!archive && !cloudID.MatchString(file.GetID())) || file.GetSize() <= 0 {
		return "", errors.New("playback stream unavailable")
	}
	key := searchKey()
	if key == "" {
		return "", errors.New("playback stream unavailable")
	}
	now := time.Now()
	cloudPlaybackLeases.Lock()
	defer cloudPlaybackLeases.Unlock()
	var shared *cloudPlaybackLinks
	for id, lease := range cloudPlaybackLeases.items {
		if now.Sub(lease.created) >= 24*time.Hour {
			delete(cloudPlaybackLeases.items, id)
		} else if lease.storage == storage && lease.mount == mount && lease.remote == remote &&
			lease.file.GetID() == file.GetID() && lease.file.GetSize() == file.GetSize() && lease.file.GetName() == file.GetName() && lease.file.ModTime().Equal(file.ModTime()) {
			shared = lease.cloudPlaybackLinks
		}
	}
	if len(cloudPlaybackLeases.items) >= 256 {
		var oldest string
		for id, lease := range cloudPlaybackLeases.items {
			if oldest == "" || lease.created.Before(cloudPlaybackLeases.items[oldest].created) {
				oldest = id
			}
		}
		delete(cloudPlaybackLeases.items, oldest)
	}
	if shared == nil {
		shared = &cloudPlaybackLinks{links: map[string]cloudPlaybackLink{}}
	}
	cloudPlaybackLeases.items[key] = &cloudPlaybackLease{storage: storage, mount: mount, remote: remote, file: file, created: now, cloudPlaybackLinks: shared}
	u := url.URL{Path: "/" + file.GetName()}
	prefix := "-115/"
	if archive {
		prefix = "-archive/"
	}
	return streamBase + prefix + key + u.EscapedPath(), nil
}

func (lease *cloudPlaybackLease) link(ctx context.Context, header http.Header) (*model.Link, error) {
	lease.mu.Lock()
	defer lease.mu.Unlock()
	once := addressGivenOnce(lease.storage)
	key := lease.linkKey(header)
	held, holding := lease.links[key]
	if holding {
		expires := held.expires
		if once || header.Get("X-Thru3D-Archive-Read") == "1" {
			expires = held.archiveExpires
		}
		if time.Now().Before(expires) {
			return held.link(), nil
		}
	}
	if lease.refused != nil && time.Since(lease.refusedAt) < cloudLinkRefusalPause {
		// 7VBENBJ4: 101 asks in 37 s, one per attempt of the player, all refused.
		if holding {
			return held.link(), nil
		}
		return nil, lease.refused
	}
	link, err := lease.ask(ctx, header)
	if err != nil {
		if _, coded := providerCode(err); once && coded {
			lease.refused, lease.refusedAt = err, time.Now()
		}
		if !holding || errors.Is(ctx.Err(), context.Canceled) {
			return nil, err
		}
		// Not refused by the download server so far: if it has run out, the read says so and drops it.
		until := time.Now().Add(cloudLinkPeriod)
		held.expires = until
		if held.archiveExpires.Before(until) {
			held.archiveExpires = until
		}
		lease.links[key] = held
		lease.kept.Add(1)
		return held.link(), nil
	}
	lease.refused = nil
	if len(lease.links) >= 4 {
		clear(lease.links)
	}
	lease.links[key] = link
	return link.link(), nil
}

// Quark is asked without the player's user agent, so one address serves every reader of the file.
func (lease *cloudPlaybackLease) linkKey(header http.Header) string {
	if addressGivenOnce(lease.storage) {
		return ""
	}
	return header.Get("User-Agent")
}

// ask gets a new address from the provider. Called under mu.
func (lease *cloudPlaybackLease) ask(ctx context.Context, header http.Header) (cached cloudPlaybackLink, err error) {
	providerHeader := header.Clone()
	providerHeader.Del("X-Thru3D-Archive-Read")
	var link *model.Link
	if recovered, ok := lease.file.(*comicRecoveredSource); ok && recovered.link != nil {
		if time.Since(recovered.created) < time.Minute {
			link = recovered.link
		} else {
			recovered.link.Close()
		}
		recovered.link = nil // Only the first ticket; normal expiry/denial refresh stays intact.
	}
	if linker, ok := lease.storage.(cloudPlaybackLinker); ok && link == nil {
		link, err = linker.PlayerLink(ctx, lease.file, model.LinkArgs{Header: providerHeader})
	} else if link == nil {
		link, err = lease.storage.Link(ctx, lease.file, model.LinkArgs{Header: providerHeader})
	}
	if err != nil {
		return cached, err
	}
	defer link.Close()
	if link.URL == "" || link.RangeReader != nil {
		return cached, errNoPlaybackURL
	}
	upstream, err := url.Parse(link.URL)
	if err != nil || upstream.Scheme != "http" && upstream.Scheme != "https" || upstream.Host == "" {
		return cached, errors.New("invalid native playback origin")
	}
	expires := time.Now().Add(cloudLinkPeriod)
	// Archive ranges reuse the ticket for the driver's declared cache lifetime. When
	// none is supplied, an explicit auth denial invalidates it; the capability
	// itself remains bounded to 24 hours and its account/object identity.
	archiveExpires := time.Now().Add(24 * time.Hour)
	if link.Expiration != nil && *link.Expiration < 24*time.Hour {
		archiveExpires = time.Now().Add(*link.Expiration)
	}
	if link.Expiration != nil && *link.Expiration < cloudLinkPeriod {
		expires = time.Now().Add(*link.Expiration)
	}
	return cloudPlaybackLink{url: link.URL, header: link.Header.Clone(), expires: expires, archiveExpires: archiveExpires,
		concurrency: link.Concurrency, partSize: link.PartSize}, nil
}

// playbackReceived answers how many body bytes the provider has sent so far for the file behind
// a playback stream URL, or false when the URL names no live lease.
func playbackReceived(stream string) (int64, bool) {
	u, err := url.Parse(stream)
	if err != nil {
		return 0, false
	}
	parts := strings.Split(u.Path, "/") // "", capability-115 or -archive, lease, name...
	if len(parts) < 4 || !strings.HasSuffix(parts[1], "-115") && !strings.HasSuffix(parts[1], "-archive") {
		return 0, false
	}
	cloudPlaybackLeases.Lock()
	lease := cloudPlaybackLeases.items[parts[2]]
	cloudPlaybackLeases.Unlock()
	if lease == nil || lease.measured.Load() != 1 {
		return 0, false
	}
	return lease.received.Load(), true
}

func playback115Proxy(c *gin.Context) {
	servePlayback115(c, op.GetStorageAndActualPath)
}

// invalidate drops an address the download server refused.
func (lease *cloudPlaybackLease) invalidate(header http.Header, failedURL string) {
	lease.mu.Lock()
	defer lease.mu.Unlock()
	key := lease.linkKey(header)
	if current, ok := lease.links[key]; ok && current.url == failedURL {
		delete(lease.links, key)
	}
}

// renew has the next read ask for another address after one that failed without being refused.
// The old one stays for when the provider gives none.
func (lease *cloudPlaybackLease) renew(header http.Header, failedURL string) {
	lease.mu.Lock()
	defer lease.mu.Unlock()
	key := lease.linkKey(header)
	if current, ok := lease.links[key]; ok && current.url == failedURL {
		current.expires, current.archiveExpires = time.Time{}, time.Time{}
		lease.links[key] = current
	}
}

func servePlayback115(c *gin.Context, resolve func(string) (driver.Driver, string, error)) {
	traceID := c.GetHeader(baiduReadHeader)
	c.Request.Header.Del(baiduReadHeader)
	cloudPlaybackLeases.Lock()
	lease := cloudPlaybackLeases.items[c.Param("lease")]
	cloudPlaybackLeases.Unlock()
	if lease == nil || time.Since(lease.created) >= 24*time.Hour || c.Param("name") != "/"+lease.file.GetName() {
		markReadFailure(c, "lease", nil)
		c.Status(http.StatusNotFound)
		return
	}
	storage, actual, err := resolve(lease.mount + lease.remote)
	if err != nil || storage != lease.storage || actual != lease.remote || storage.GetStorage().Disabled {
		markReadFailure(c, "storage", err)
		c.Status(http.StatusGone)
		return
	}
	coverRead := c.GetHeader("X-Thru3D-Cover-Read") == "1"
	c.Request.Header.Del("X-Thru3D-Cover-Read")
	readCtx, read := beginMediaRead(c.Request.Context(), lease.mount, coverRead)
	if read == nil {
		c.Status(http.StatusTooManyRequests)
		return
	}
	defer read.end()
	c.Request = c.Request.WithContext(readCtx)
	ctx, cancel := context.WithTimeout(c.Request.Context(), 15*time.Second)
	archiveRead := coverRead || c.Request.Header.Get("X-Thru3D-Archive-Read") == "1"
	var trace *baiduProxyRange
	if traceID != "" && !archiveRead {
		trace = beginBaiduProxyRange(c.Request, storage.Config().Name, traceID)
	}
	if trace != nil {
		defer func() {
			result := "complete"
			if c.Request.Context().Err() != nil {
				result = "cancelled"
			} else if err != nil {
				result = "error"
			}
			trace.finish(c.Writer.Status(), c.Writer.Header(), result)
		}()
	}
	var timing *readTiming
	if !archiveRead {
		timing = beginReadTiming(c.Request, lease, read)
	}
	if timing != nil {
		defer func() {
			result := "complete"
			if readCtx.Err() != nil {
				result = "cancelled"
			} else if err != nil {
				result = "error"
			}
			if timing.status == 0 && c.Writer.Written() {
				timing.status = c.Writer.Status()
			}
			timing.finish(result)
		}()
	}
	link, err := lease.link(ctx, c.Request.Header)
	if trace != nil {
		trace.linkMs = time.Since(trace.started).Milliseconds()
	}
	if timing != nil {
		timing.link = time.Since(timing.started)
	}
	c.Request.Header.Del("X-Thru3D-Archive-Read") // Internal policy never goes to the provider.
	cancel()                                      // Only link lookup is bounded here; media may stream for hours.
	if err != nil {
		if timing != nil {
			timing.status, timing.reason = http.StatusBadGateway, "link_"+readErrorClass(err)
		}
		markReadFailure(c, "link", err)
		markRefusal(c, err, lease.file.GetName())
		c.Status(http.StatusBadGateway)
		return
	}
	defer link.Close()
	if coverRead {
		// A preview must not fan out into provider chunks or a second WebDAV request.
		if link.RangeReader != nil || lease.file.GetSize() > 4<<20 {
			c.Status(http.StatusForbidden)
			return
		}
		link.Concurrency, link.PartSize = 0, 0
	}
	selectedURL := link.URL
	parted := link.Concurrency > 0 || link.PartSize > 0
	if storage.GetStorage().ProxyRange && !archiveRead {
		link = common.ProxyRange(c, link, lease.file.GetSize())
	}
	writer := &playbackStatusWriter{ResponseWriter: c.Writer, baiduTrace: trace, timing: timing}
	plain := link.Concurrency == 0 && link.PartSize == 0 && link.RangeReader == nil
	served := false
	split := !plain && parted && link.RangeReader == nil // Every part is requested here and counted.
	if plain || split {
		lease.measured.CompareAndSwap(0, 1) // Before the body: a long read is asked about while it runs.
	} else {
		lease.measured.Store(2)
	}
	if plain && !archiveRead && partedPlayback(storage) {
		served, err = proxyPlaybackParts(writer, c.Request, link, lease.file, lease.cloudPlaybackLinks, trace)
	}
	if !served && plain {
		// One connection passes the body straight through: what is written is what arrived.
		writer.received = &lease.received
		if timing != nil {
			c.Request = c.Request.WithContext(timing.observe(readCtx))
		}
	}
	var patience answerPatience
	raced := false
	if !served && plain && !coverRead {
		patience, raced = patienceFor(storage)
	}
	if raced {
		err = proxyPlaybackBody(writer, c.Request, link, lease.file, patience, timing)
	} else if !served {
		proxied, cause := link, &partCause{}
		if split {
			size := link.ContentLength
			if size <= 0 {
				size = lease.file.GetSize()
			}
			var parts *partTrace
			if timing != nil {
				parts = &partTrace{}
				timing.parts = parts
			}
			proxied = observedParts(link, firstPartSize(storage), c.Request.Header, size, cause, &lease.received, parts)
		}
		err = common.Proxy(writer, c.Request, proxied, lease.file)
		if last := cause.last(); last != nil && (err != nil || writer.failed != 0) && c.Request.Context().Err() == nil {
			err = last // Why, instead of the cancellation or the error page it ended as.
		}
	}
	if err == nil && writer.failed != 0 {
		err = cloudnet.HttpStatusCodeError(writer.failed)
	}
	read.delivered = writer.written
	if served && err != nil && writer.written && c.Request.Context().Err() == nil && refusedPlaybackPart(err) {
		// Unlike one long response, parts meet an expired ticket halfway: the player's
		// single reconnect must not spend itself on the same ticket.
		lease.invalidate(c.Request.Header, selectedURL)
	}
	if err != nil && !writer.written {
		// RequestHttp wraps every upstream HTTP error. Preserve its status so
		// the existing client can distinguish an expired link from a temporary
		// gateway failure; never expose the wrapped URL or response body.
		status := http.StatusBadGateway
		var upstream cloudnet.HttpStatusCodeError
		if errors.As(err, &upstream) && int(upstream) >= 400 && int(upstream) <= 599 {
			status = int(upstream)
		}
		reason, message := readDenial(err)
		// Whatever failed a part, let the client's retry fetch a fresh ticket.
		// A seek that abandons the read is not a ticket failure.
		// A connection the download node reset or never accepted fails the same way
		// on the same ticket: the client's one retry asks the provider again, which may name another node.
		if (status == http.StatusUnauthorized || status == http.StatusForbidden || status == http.StatusGone) && reason != "cdn_connections_limited" && reason != "cdn_rate_limited" {
			lease.invalidate(c.Request.Header, selectedURL)
		} else if (parted || unreachedOrigin(err)) && c.Request.Context().Err() == nil {
			lease.renew(c.Request.Header, selectedURL)
		}
		c.Writer.Header().Del("Content-Length") // Set for the parted body that never came.
		c.Writer.Header().Del("Content-Range")
		if timing != nil && readCtx.Err() == nil { // A jump elsewhere is no refusal.
			timing.status, timing.reason, timing.refusal = status, reason, refusalCode(err)
			if reason == "upstream_error" {
				timing.reason = readErrorClass(err)
			}
		}
		recordReadDiagnostic(status, reason, message, link.Header.Get("User-Agent") == c.Request.Header.Get("User-Agent"))
		step := "proxy"
		if parted {
			step = "first_part"
		}
		markReadFailure(c, step, err)
		if reason == "cdn_connections_limited" {
			c.Header("X-Thru3D-Upstream-Detail", connectionsDetail(message, read))
		}
		if refusal := refusalCode(err); refusal != "" && reason == "upstream_error" {
			c.Header("X-Thru3D-Refusal", refusal)
		}
		c.Header("X-Thru3D-Upstream-Reason", reason)
		c.Status(status)
	}
}

// OpenList's multi-part path answers some failures with its own error page instead
// of returning them. Hold that page back (its text can carry the CDN URL) so the
// lease reports the status like a direct proxy error.
type playbackStatusWriter struct {
	http.ResponseWriter
	failed     int
	written    bool
	baiduTrace *baiduProxyRange
	timing     *readTiming
	received   *atomic.Int64
}

func (w *playbackStatusWriter) WriteHeader(code int) {
	if code >= 400 && !w.written {
		w.failed = code
		return
	}
	w.ResponseWriter.WriteHeader(code)
}

func (w *playbackStatusWriter) Write(p []byte) (int, error) {
	if w.failed != 0 {
		return len(p), nil
	}
	var started time.Time
	if w.timing != nil {
		started = time.Now()
	}
	if w.baiduTrace != nil {
		started = time.Now()
		if len(p) > 0 {
			w.baiduTrace.firstBody(started)
		}
	}
	n, err := w.ResponseWriter.Write(p)
	if w.baiduTrace != nil {
		w.baiduTrace.bodyWrite(started, n)
	}
	if w.timing != nil {
		w.timing.wrote(started, n)
	}
	w.written = w.written || n > 0
	if w.received != nil {
		w.received.Add(int64(n))
	}
	return n, err
}

func playback115Routes(streams *gin.Engine, capability string) {
	// A separate prefix avoids Gin wildcard conflicts with legacy /cap/*path.
	base := "/" + strings.TrimPrefix(capability, "/") + "-115/:lease/*name"
	streams.GET(base, playback115Proxy)
	streams.HEAD(base, playback115Proxy)
	archive := "/" + strings.TrimPrefix(capability, "/") + "-archive/:lease/*name"
	streams.GET(archive, playback115Proxy)
	streams.HEAD(archive, playback115Proxy)
}
