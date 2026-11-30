package _115_open

import (
	"context"
	"io"
	"net/http"
	"time"

	sdk "github.com/OpenListTeam/115-sdk-go"
	"resty.dev/v3"
)

// The SDK's own client has no response or total timeout; a detached refresh
// keeps the account's gate, so it needs its own limit (OpenList clients use 30 s).
var refreshTimeout = 30 * time.Second

// A cancelled browse or playback must not abandon a refresh the server may
// already have accepted: 115 rotates the refresh token, so losing the answer
// signs the account out. Only the token exchange outlives its caller.
type detachedRefresh struct{ base http.RoundTripper }

func (t detachedRefresh) RoundTrip(r *http.Request) (*http.Response, error) {
	if r.URL == nil || r.URL.Scheme+"://"+r.URL.Host+r.URL.Path != sdk.ApiRefreshToken {
		return t.base.RoundTrip(r)
	}
	ctx, cancel := context.WithTimeout(context.WithoutCancel(r.Context()), refreshTimeout)
	resp, err := t.base.RoundTrip(r.WithContext(ctx))
	if err != nil {
		cancel()
		return nil, err
	}
	resp.Body = cancelOnClose{resp.Body, cancel} // the limit also covers reading the answer
	return resp, nil
}

type cancelOnClose struct {
	io.ReadCloser
	cancel context.CancelFunc
}

func (b cancelOnClose) Close() error {
	defer b.cancel()
	return b.ReadCloser.Close()
}

// Keep Resty's default transport and cookie jar; nil selects that transport.
func playerClientOption(base http.RoundTripper) sdk.Option {
	client := resty.New()
	if base == nil {
		base = client.Transport()
	}
	return sdk.WithRestyClient(client.SetTransport(detachedRefresh{base}))
}
