package cloudcore

import (
	"compress/gzip"
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"maps"
	"net"
	"net/http"
	"net/http/httptrace"
	"sync"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/conf"
	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
	"github.com/OpenListTeam/OpenList/v4/internal/stream"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils"
)

// WebDAV playback reads can stall on a reused keep-alive connection: OpenList's shared
// client keeps idle connections forever and never limits the wait for response headers,
// so a seek or reopen minutes after a finished range (the MP4 index at the file's end)
// could reuse a connection the server or the network had silently dropped, and the new
// range then waited until the player gave up (DFD8UMWN, PYW3WQA3, 5BTCCMEE).
//
// This path only adds a hedge. The client is configured exactly like OpenList's. The
// original request is never cancelled: when a reused connection has sent no response
// byte after playbackReusedHeaderWait, the same request is also sent on a new connection,
// and the first successful response is used. A hedge that fails or answers with an error
// status is dropped and the original keeps waiting, so the result is never worse than
// before. Other providers keep common.Proxy unchanged (115 limits connections per file).
var playbackReusedHeaderWait = 6 * time.Second

// hedgedPlayback decides which storages use this path; tests replace it.
var hedgedPlayback = func(storage driver.Driver) bool { return storage.Config().Name == "WebDav" }

var playbackHTTP struct {
	once      sync.Once
	transport *http.Transport
	client    *http.Client
}

// playbackClient mirrors OpenList's net.NewHttpClient and net.HttpClient settings.
func playbackClient() (*http.Client, *http.Transport) {
	playbackHTTP.once.Do(func() {
		transport := &http.Transport{
			Proxy:           http.ProxyFromEnvironment,
			TLSClientConfig: &tls.Config{InsecureSkipVerify: conf.Conf != nil && conf.Conf.TlsInsecureSkipVerify},
		}
		if conf.Conf != nil {
			cloudnet.SetProxyIfConfigured(transport)
		}
		playbackHTTP.transport = transport
		playbackHTTP.client = &http.Client{
			Timeout:   time.Hour * 48,
			Transport: playbackGuard{transport},
			CheckRedirect: func(req *http.Request, via []*http.Request) error {
				if len(via) >= 10 {
					return errors.New("stopped after 10 redirects")
				}
				req.Header.Del("Referer")
				return nil
			},
		}
	})
	return playbackHTTP.client, playbackHTTP.transport
}

// playbackGuard keeps OpenList's refusal of the cloud metadata address.
type playbackGuard struct{ base http.RoundTripper }

func (g playbackGuard) RoundTrip(req *http.Request) (*http.Response, error) {
	host := req.URL.Hostname()
	addrs, err := net.DefaultResolver.LookupIPAddr(req.Context(), host)
	if err != nil || len(addrs) == 0 {
		return nil, fmt.Errorf("failed to resolve host: %s: %w", host, err)
	}
	for _, addr := range addrs {
		if ip := addr.IP.To4(); ip != nil && ip[0] == 169 && ip[1] == 254 && ip[2] == 169 && ip[3] == 254 {
			return nil, cloudnet.ErrCloudMetadataEndpoint
		}
	}
	return g.base.RoundTrip(req)
}

type playbackAttempt struct {
	res    *http.Response
	err    error
	hedge  bool
	cancel context.CancelFunc
}

// silentReuseWatch signals once when a reused connection has sent no response byte in time.
func silentReuseWatch(silent chan<- struct{}) (*httptrace.ClientTrace, func()) {
	var mu sync.Mutex
	var timer *time.Timer
	stop := func() {
		mu.Lock()
		defer mu.Unlock()
		if timer != nil {
			timer.Stop()
			timer = nil
		}
	}
	return &httptrace.ClientTrace{
		GotConn: func(info httptrace.GotConnInfo) {
			stop() // A redirect starts a new request on its own connection.
			if info.Reused {
				mu.Lock()
				timer = time.AfterFunc(playbackReusedHeaderWait, func() {
					select {
					case silent <- struct{}{}:
					default:
					}
				})
				mu.Unlock()
			}
		},
		GotFirstResponseByte: stop,
	}, stop
}

// playbackRequest is OpenList's RequestHttp plus the hedge described above. Errors keep
// RequestHttp's form, which readDenial and the status mapping depend on.
func playbackRequest(ctx context.Context, method string, header http.Header, URL string) (*http.Response, error) {
	client, transport := playbackClient()
	results := make(chan playbackAttempt, 2)
	silent := make(chan struct{}, 1)
	var cancels []context.CancelFunc
	start := func(hedge bool) {
		attemptCtx, cancel := context.WithCancel(ctx)
		cancels = append(cancels, cancel)
		stopWatch := func() {}
		if !hedge {
			var trace *httptrace.ClientTrace
			trace, stopWatch = silentReuseWatch(silent)
			attemptCtx = httptrace.WithClientTrace(attemptCtx, trace)
		}
		req, err := http.NewRequestWithContext(attemptCtx, method, URL, nil)
		if err != nil {
			results <- playbackAttempt{err: err, hedge: hedge, cancel: cancel}
			return
		}
		req.Header = header.Clone()
		go func() {
			res, err := client.Do(req)
			stopWatch()
			results <- playbackAttempt{res: res, err: err, hedge: hedge, cancel: cancel}
		}()
	}
	start(false)
	pending, hedged := 1, false
	var original playbackAttempt
	for {
		select {
		case <-silent:
			if !hedged && pending == 1 {
				hedged = true
				// The silent connection is busy; drop idle ones that may be just as dead
				// so the hedge dials. Active transfers are not touched.
				transport.CloseIdleConnections()
				start(true)
				pending++
			}
		case attempt := <-results:
			pending--
			usable := attempt.err == nil && (!attempt.hedge || attempt.res.StatusCode < 400)
			if !usable {
				if attempt.res != nil {
					_ = attempt.res.Body.Close()
				}
				if attempt.hedge {
					attempt.cancel()
				} else {
					original = attempt
				}
				if pending > 0 {
					continue
				}
				if original.cancel != nil {
					original.cancel()
				}
				if original.err != nil {
					return nil, original.err
				}
				return nil, errors.New("playback request failed")
			}
			// Stop the other attempt; the winner's context lives until its body closes.
			for i := range cancels {
				if i != attemptIndex(attempt.hedge) {
					cancels[i]()
				}
			}
			if pending > 0 {
				go func(left int) {
					for ; left > 0; left-- {
						if late := <-results; late.res != nil {
							_ = late.res.Body.Close()
						}
					}
				}(pending)
			}
			return finishPlaybackResponse(attempt, URL)
		}
	}
}

// attemptIndex is the position of an attempt in the start order (original first).
func attemptIndex(hedge bool) int {
	if hedge {
		return 1
	}
	return 0
}

func finishPlaybackResponse(attempt playbackAttempt, URL string) (*http.Response, error) {
	res := attempt.res
	res.Body = &cancelOnClose{ReadCloser: res.Body, cancel: attempt.cancel}
	// As RequestHttp from here on.
	res.Header.Del("set-cookie")
	if res.StatusCode >= 400 {
		var reader io.Reader = res.Body
		if res.Header.Get("Content-Encoding") == "gzip" {
			if unzipped, err := gzip.NewReader(res.Body); err == nil {
				defer unzipped.Close()
				reader = unzipped
			}
		}
		all, _ := io.ReadAll(reader)
		_ = res.Body.Close()
		return nil, fmt.Errorf("http request [%s] failure,status: %w response:%s", URL, cloudnet.HttpStatusCodeError(res.StatusCode), string(all))
	}
	return res, nil
}

type cancelOnClose struct {
	io.ReadCloser
	cancel context.CancelFunc
}

func (b *cancelOnClose) Close() error {
	err := b.ReadCloser.Close()
	b.cancel()
	return err
}

// proxyPlaybackBody is common.Proxy's transparent branch on playbackRequest.
func proxyPlaybackBody(w http.ResponseWriter, r *http.Request, link *model.Link, file model.Obj) error {
	header := cloudnet.ProcessHeader(r.Header, link.Header)
	res, err := playbackRequest(r.Context(), r.Method, header, link.URL)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	maps.Copy(w.Header(), res.Header)
	w.Header().Set("Content-Disposition", utils.GenerateContentDisposition(file.GetName()))
	w.WriteHeader(res.StatusCode)
	if r.Method == http.MethodHead {
		return nil
	}
	_, err = utils.CopyWithBuffer(w, &stream.RateLimitReader{
		Reader:  res.Body,
		Limiter: stream.ServerDownloadLimit,
		Ctx:     r.Context(),
	})
	return err
}
