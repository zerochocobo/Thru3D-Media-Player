package cloudcore

import (
	"context"
	"crypto/tls"
	"net"
	"net/http"
	"net/http/httptrace"
	"sync"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/conf"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
)

// A download server can take a connection and then never answer the TLS handshake. OpenList sets no
// limit there, so the read waited until the player gave up: nine reads of 115 in one log hung for
// 8 to 24 s, while the ones beside them were through in under half a second.
//
// A plain limit would be wrong: the same drive has finished handshakes after 5 and 6 s, and drives
// abroad are slow for many users. The waiting connection is therefore left alone, another one is
// tried beside it, and the first to complete is used. Nothing is asked of the server before that,
// so it never sees one read twice (115 counts the connections that read a file).
var playbackHandshakeWait = 5 * time.Second

const playbackHandshakeTries = 3

type playbackHandshake struct {
	conn *tls.Conn
	err  error
}

func racedHandshake(ctx context.Context, network, addr string, config *tls.Config) (net.Conn, error) {
	host, _, err := net.SplitHostPort(addr)
	if err != nil {
		return nil, err
	}
	config = config.Clone()
	if config.ServerName == "" {
		config.ServerName = host
	}
	trace := httptrace.ContextClientTrace(ctx)
	var began sync.Once
	ctx, cancel := context.WithCancel(ctx) // Ends the losers; a finished connection is not affected.
	results := make(chan playbackHandshake)
	pending := 0
	start := func() {
		pending++
		go func() {
			raw, err := (&net.Dialer{}).DialContext(ctx, network, addr)
			if err != nil {
				results <- playbackHandshake{err: err}
				return
			}
			began.Do(func() {
				if trace != nil && trace.TLSHandshakeStart != nil {
					trace.TLSHandshakeStart()
				}
			})
			conn := tls.Client(raw, config)
			if err = conn.HandshakeContext(ctx); err != nil {
				_ = raw.Close()
				results <- playbackHandshake{err: err}
				return
			}
			results <- playbackHandshake{conn: conn}
		}()
	}
	defer func() {
		cancel()
		go func(left int) {
			for range left {
				if late := <-results; late.conn != nil {
					_ = late.conn.Close()
				}
			}
		}(pending)
	}()
	again := time.NewTicker(playbackHandshakeWait)
	defer again.Stop()
	start()
	var failure error
	for tries := 1; ; {
		select {
		case <-again.C:
			if tries < playbackHandshakeTries {
				tries++
				start()
			}
		case result := <-results:
			pending--
			if result.err == nil {
				if trace != nil && trace.TLSHandshakeDone != nil {
					trace.TLSHandshakeDone(result.conn.ConnectionState(), nil)
				}
				return result.conn, nil
			}
			if failure == nil {
				failure = result.err
			}
			if pending == 0 { // As before: a refusal is not repeated here, its reader decides.
				return nil, failure
			}
		}
	}
}

// playbackTransport mirrors the transport of OpenList's net.NewHttpClient, plus the race above.
// Behind a proxy net/http does the handshake itself and nothing changes.
func playbackTransport() *http.Transport {
	config := &tls.Config{InsecureSkipVerify: conf.Conf != nil && conf.Conf.TlsInsecureSkipVerify}
	transport := &http.Transport{
		Proxy:           http.ProxyFromEnvironment,
		TLSClientConfig: config,
		DialTLSContext: func(ctx context.Context, network, addr string) (net.Conn, error) {
			return racedHandshake(ctx, network, addr, config)
		},
	}
	if conf.Conf != nil {
		cloudnet.SetProxyIfConfigured(transport)
	}
	return transport
}

// raceDownloadHandshakes gives OpenList's shared download client the same transport. Once, at start.
func raceDownloadHandshakes() { cloudnet.HttpClient().Transport = playbackGuard{playbackTransport()} }
