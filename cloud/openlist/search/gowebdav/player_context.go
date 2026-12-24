package gowebdav

import (
	"context"
	"net/http"
	"os"
)

// A request-local client keeps cancellation isolated from playback and other
// accounts while reusing the configured transport, cookies and DAV auth policy.
func (c *Client) playerContext(ctx context.Context) *Client {
	c.authMutex.Lock()
	auth := c.auth
	view := NewClient(c.root, auth.User(), auth.Pass())
	if auth.Type() == "BasicAuth" {
		view.auth = &BasicAuth{auth.User(), auth.Pass()}
	}
	c.authMutex.Unlock()
	view.headers = c.headers.Clone()
	client := *c.c
	client.Transport = playerBoundedTransport{c.c.Transport}
	view.c = &client
	interceptor := c.interceptor
	view.interceptor = func(method string, r *http.Request) {
		*r = *r.WithContext(ctx)
		if interceptor != nil {
			interceptor(method, r)
		}
	}
	return view
}

// keepAuth remembers how the server wants this account to sign in, learnt by a request-local client.
// Basic auth is immutable. Reuse its negotiated policy without sharing
// request contexts or mutable digest nonce state between clients.
func (c *Client) keepAuth(view *Client) {
	view.authMutex.Lock()
	accepted := view.auth
	view.authMutex.Unlock()
	if accepted.Type() != "BasicAuth" {
		return
	}
	c.authMutex.Lock()
	if c.auth.Type() == "NoAuth" {
		c.auth = &BasicAuth{accepted.User(), accepted.Pass()}
	}
	c.authMutex.Unlock()
}

func (c *Client) PlayerStat(ctx context.Context, path string) (os.FileInfo, error) {
	view := c.playerContext(ctx)
	info, err := view.Stat(path)
	if err == nil {
		c.keepAuth(view)
	}
	return info, err
}

// PlayerLink is Link for an account that may not have signed in yet. The headers of a link are fixed when it is
// made, and nobody answers a 401 for them later: a film opened from the history, before any folder was listed,
// would be read without its account.
func (c *Client) PlayerLink(ctx context.Context, path string) (string, http.Header, error) {
	c.authMutex.Lock()
	unasked := c.auth.Type() == "NoAuth" && c.auth.User() != ""
	c.authMutex.Unlock()
	if unasked {
		view := c.playerContext(ctx)
		if _, err := view.Stat(path); err == nil {
			c.keepAuth(view)
			return view.Link(path)
		}
	}
	return c.Link(path)
}

func (c *Client) PlayerReadDir(ctx context.Context, path string) ([]os.FileInfo, error) {
	view := c.playerContext(ctx)
	files, err := view.playerBoundedReadDir(path)
	if err == nil {
		c.keepAuth(view)
	}
	return files, err
}
