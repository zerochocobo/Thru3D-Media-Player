package cloudcore

import (
	"compress/gzip"
	"context"
	"errors"
	"fmt"
	"io"
	"maps"
	"net"
	"net/http"
	"net/http/httptrace"
	"sync"
	"time"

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
// range then waited until the player gave up.
//
// This path only adds a hedge. The client is configured exactly like OpenList's. The
// original request is never cancelled: when a reused connection has sent no response
// byte after playbackReusedHeaderWait, the same request is also sent on a new connection,
// and the first successful response is used. A hedge that fails or answers with an error
// status is dropped and the original keeps waiting, so the result is never worse than
// before. 115 has a hedge of its own (playbackSilentAnswerWait); other providers keep common.Proxy.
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
		transport := playbackTransport()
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

// 115 takes the connection and the request and then, now and then, says nothing. Of 830 reads in
// the logs it answered half within 0.22 s, ninety-nine in a hundred within 2.0 s and none after
// 8.0 s; 17 had no answer in 7 s or more, and the player gave up after 20 s and another 8
// on the original connection. Its connections are all new, so there is
// nothing to reuse: the same range is asked for on another one, and whichever answers first is read.
var playbackSilentAnswerWait = 4 * time.Second

// racedAnswers decides which storages are asked again that way; tests replace it.
var racedAnswers = func(storage driver.Driver) bool { return player115Driver(storage.Config().Name) }

// answerPatience is how long a request may go without a response byte before it is sent once more.
type answerPatience struct {
	wait  time.Duration
	fresh bool // Also on a new connection, not only on one that was used before.
	spare int  // How many more connections may be tried, one after another.
}

// patienceFor answers false for a storage that keeps OpenList's own client.
func patienceFor(storage driver.Driver) (answerPatience, bool) {
	switch {
	case hedgedPlayback(storage):
		return answerPatience{wait: playbackReusedHeaderWait, spare: 1}, true
	case racedAnswers(storage):
		return answerPatience{wait: playbackSilentAnswerWait, fresh: true, spare: 2}, true
	}
	return answerPatience{}, false
}

type playbackAttempt struct {
	res    *http.Response
	err    error
	number int
	cancel context.CancelFunc
}

// silenceWatch calls silent when a connection has sent no response byte in time.
func silenceWatch(patience answerPatience, silent func()) (*httptrace.ClientTrace, func()) {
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
			if info.Reused || patience.fresh {
				mu.Lock()
				timer = time.AfterFunc(patience.wait, silent)
				mu.Unlock()
			}
		},
		GotFirstResponseByte: stop,
	}, stop
}

// playbackRequest is OpenList's RequestHttp plus the hedge described above. Errors keep
// RequestHttp's form, which readDenial and the status mapping depend on.
func playbackRequest(ctx context.Context, method string, header http.Header, URL string, patience answerPatience, timing *readTiming) (*http.Response, error) {
	client, transport := playbackClient()
	results := make(chan playbackAttempt, patience.spare+2)
	silent := make(chan int, patience.spare+2)
	var cancels []context.CancelFunc
	pending := 0
	start := func() {
		number := len(cancels)
		attemptCtx, cancel := context.WithCancel(ctx)
		cancels = append(cancels, cancel)
		pending++
		if number > 0 {
			timing.askedAgain()
		}
		trace, stopWatch := silenceWatch(patience, func() {
			select {
			case silent <- number:
			default:
			}
		})
		req, err := http.NewRequestWithContext(httptrace.WithClientTrace(attemptCtx, trace), method, URL, nil)
		if err != nil {
			results <- playbackAttempt{err: err, number: number, cancel: cancel}
			return
		}
		req.Header = header.Clone()
		go func() {
			res, err := client.Do(req)
			stopWatch()
			results <- playbackAttempt{res: res, err: err, number: number, cancel: cancel}
		}()
	}
	start()
	// The failure of the lead is the request's own; a spare that fails is dropped while another one waits.
	lead, replaced := 0, -1
	var failure error
	for {
		select {
		case number := <-silent:
			if number == len(cancels)-1 && number < patience.spare && pending > 0 {
				// The silent connection is busy; drop idle ones that may be just as dead
				// so the hedge dials. Active transfers are not touched.
				transport.CloseIdleConnections()
				start()
			}
		case attempt := <-results:
			pending--
			refused := attempt.err == nil && attempt.res.StatusCode >= 400
			if attempt.number != replaced && attempt.err == nil &&
				(!refused || attempt.number == lead && (pending == 0 || !patience.fresh)) {
				// Stop the other attempts; the winner's context lives until its body closes.
				for i, cancel := range cancels {
					if i != attempt.number {
						cancel()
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
				timing.answeredBy(attempt.number)
				return finishPlaybackResponse(attempt, URL)
			}
			err := attempt.err
			if attempt.number == replaced && attempt.res != nil {
				_ = attempt.res.Body.Close()
			} else if refused {
				_, err = finishPlaybackResponse(attempt, URL)
			}
			attempt.cancel()
			if attempt.number == lead || failure == nil && attempt.number != replaced {
				failure = err
			}
			if patience.fresh && refused && attempt.number != lead && replaced < 0 && pending > 0 {
				if reason, _ := readDenial(err); reason == "cdn_connections_limited" {
					// The silent connection, or the film's other one, takes up the last place:
					// this one goes on in place of the silent one, not beside it.
					replaced = lead
					cancels[lead]()
					lead = len(cancels)
					transport.CloseIdleConnections() // Not on the connection that was just refused.
					start()
				}
			}
			if pending == 0 {
				return nil, failure
			}
		}
	}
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
func proxyPlaybackBody(w http.ResponseWriter, r *http.Request, link *model.Link, file model.Obj, patience answerPatience, timing *readTiming) error {
	header := cloudnet.ProcessHeader(r.Header, link.Header)
	res, err := playbackRequest(r.Context(), r.Method, header, link.URL, patience, timing)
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
