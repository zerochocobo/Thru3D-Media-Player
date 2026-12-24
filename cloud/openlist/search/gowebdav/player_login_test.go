package gowebdav

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

const loginAnswer = `<?xml version="1.0"?><D:multistatus xmlns:D="DAV:"><D:response><D:href>/film.mkv</D:href><D:propstat><D:prop><D:getcontentlength>9</D:getcontentlength></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>`

// loginServer answers only an account that signs in the way [scheme] asks for.
func loginServer(t *testing.T, scheme string, asked *atomic.Int32) *httptest.Server {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked.Add(1)
		signed := scheme == ""
		if name, pass, ok := r.BasicAuth(); scheme == "Basic" {
			signed = ok && name == "me" && pass == "secret"
		} else if scheme == "Digest" {
			signed = strings.HasPrefix(r.Header.Get("Authorization"), "Digest ") && strings.Contains(r.Header.Get("Authorization"), `username="me"`)
		}
		if !signed {
			w.Header().Set("WWW-Authenticate", scheme+` realm="fixture", nonce="abc", qop="auth"`)
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if r.Method == "PROPFIND" {
			w.WriteHeader(http.StatusMultiStatus)
			_, _ = w.Write([]byte(loginAnswer))
		}
	}))
	t.Cleanup(server.Close)
	return server
}

// opens reads the link the way the player's proxy does: with its headers and no second try.
func opens(t *testing.T, link string, header http.Header, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
	r, err := http.NewRequest(http.MethodGet, link, nil)
	if err != nil {
		t.Fatal(err)
	}
	r.Header = header
	resp, err := http.DefaultClient.Do(r)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatal("link without the account", resp.StatusCode)
	}
}

func TestPlayerLinkCarriesTheAccountBeforeAnyFolderWasListed(t *testing.T) {
	for _, scheme := range []string{"Basic", "Digest"} {
		t.Run(scheme, func(t *testing.T) {
			var asked atomic.Int32
			c := NewClient(loginServer(t, scheme, &asked).URL, "me", "secret")
			link, header, err := c.PlayerLink(context.Background(), "/film.mkv")
			opens(t, link, header, err)
			if scheme == "Basic" { // Once signed in, a link costs no request.
				before := asked.Load()
				if _, header, err = c.PlayerLink(context.Background(), "/film.mkv"); err != nil || header.Get("Authorization") == "" || asked.Load() != before {
					t.Fatal("signed in twice", err, asked.Load()-before)
				}
			}
		})
	}
}

func TestPlayerStatKeepsTheLoginForTheLink(t *testing.T) {
	var asked atomic.Int32
	c := NewClient(loginServer(t, "Basic", &asked).URL, "me", "secret")
	if _, err := c.PlayerStat(context.Background(), "/film.mkv"); err != nil {
		t.Fatal(err)
	}
	link, header, err := c.Link("/film.mkv")
	opens(t, link, header, err)
}

func TestPlayerLinkAddsNothingForAnOpenServerOrAWrongPassword(t *testing.T) {
	var asked atomic.Int32
	open := loginServer(t, "", &asked)
	if _, header, err := NewClient(open.URL, "", "").PlayerLink(context.Background(), "/film.mkv"); err != nil || header.Get("Authorization") != "" || asked.Load() != 0 {
		t.Fatal("an account nobody entered", err, asked.Load())
	}
	c := NewClient(loginServer(t, "Basic", &asked).URL, "me", "wrong")
	if _, _, err := c.PlayerLink(context.Background(), "/film.mkv"); err != nil || c.auth.Type() != "NoAuth" {
		t.Fatal("a refused password was kept", err)
	}
}
