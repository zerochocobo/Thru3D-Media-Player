package _115

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
	cipher "github.com/SheltonZhu/115driver/pkg/crypto/m115"
	sdk "github.com/SheltonZhu/115driver/pkg/driver"
	"golang.org/x/time/rate"
)

// A separate encrypted mount. Existing Open and legacy Android accounts are unchanged.
type Player115 struct {
	Pan115
	web          *http.Client
	privateMu    sync.RWMutex
	privateDirty bool
	privateView  hiddenView
}

func init() { op.RegisterDriver(func() driver.Driver { return &Player115{} }) }
func (d *Player115) Config() driver.Config {
	c := config
	c.Name = "115 Client"
	return c
}

const clientUA = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0.0.0 Safari/537.36"

func (d *Player115) Init(ctx context.Context) error {
	var auth sdk.Credential
	if d.GetRootId() != "0" || d.QRCodeToken != "" || strings.ContainsAny(d.Cookie, "\r\n") || auth.FromCookie(d.Cookie) != nil {
		return errors.New("115 sign in required")
	}
	d.Cookie = auth.Cookie()
	d.web = &http.Client{Timeout: 15 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	// LoginCheck changes other sessions. The Android mount validates by fetching the first page.
	d.client = sdk.New(sdk.UA(clientUA)).ImportCredential(&auth)
	d.client.Client.SetTimeout(30 * time.Second)
	d.client.Client.GetClient().CheckRedirect = d.web.CheckRedirect
	d.limiter = rate.NewLimiter(2, 1)
	return ctx.Err()
}

type result115 struct {
	State                                        any
	Errno, Errcode, Code, Offset, Count, CID, ID json.Number
	Data                                         json.RawMessage
	Path                                         []struct {
		CID, PID json.Number
		Name     string
	}
}

func (d *Player115) request(ctx context.Context, endpoint string, q, form url.Values) (result115, []*http.Cookie, error) {
	var out result115
	if err := d.WaitLimit(ctx); err != nil {
		return out, nil, err
	}
	if len(q) > 0 {
		endpoint += "?" + q.Encode()
	}
	var body io.Reader
	method := "GET"
	if form != nil {
		method = "POST"
		body = strings.NewReader(form.Encode())
	}
	req, err := http.NewRequestWithContext(ctx, method, endpoint, body)
	if err != nil {
		return out, nil, err
	}
	req.Header.Set("User-Agent", clientUA)
	req.Header.Set("Referer", "https://115.com/")
	req.Header.Set("Cookie", d.Cookie)
	if form != nil {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	}
	res, err := d.web.Do(req)
	if err != nil {
		return out, nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return out, nil, fmt.Errorf("115 HTTP %d", res.StatusCode)
	}
	dec := json.NewDecoder(io.LimitReader(res.Body, 8<<20))
	dec.UseNumber()
	if dec.Decode(&out) != nil {
		return out, nil, errors.New("invalid 115 response")
	}
	if state := fmt.Sprint(out.State); state != "true" && state != "1" {
		code := out.Errno
		if code == "" || code == "0" {
			code = out.Errcode
		}
		if code == "" || code == "0" {
			code = out.Code
		}
		if code == "99" {
			return out, nil, errors.New("115 sign in required")
		}
		return out, nil, fmt.Errorf("115 code: %s", code)
	}
	return out, res.Cookies(), nil
}

func validID(id string) bool {
	return len(id) > 0 && len(id) <= 128 && id[0] != '0' && strings.Trim(id, "0123456789") == ""
}
func validName(n string) bool {
	return n != "" && n != "." && n != ".." && !strings.ContainsAny(n, "\x00/\\")
}
func validRemote(p string) bool {
	return strings.HasPrefix(p, "/") && path.Clean(p) == p && !strings.ContainsAny(p, "\x00\\")
}
func (o *FileObj) PlayerParentID() string { return o.ParentID }

func (d *Player115) Link(ctx context.Context, file model.Obj, args model.LinkArgs) (*model.Link, error) {
	f, ok := file.(*FileObj)
	if !ok || f.IsDir() || f.PickCode == "" || f.Size <= 0 {
		return nil, invalidRow
	}
	key := cipher.GenerateKey()
	params, _ := json.Marshal(map[string]string{"pickcode": f.PickCode})
	res, cookies, err := d.request(ctx, sdk.ApiDownloadGetUrl, url.Values{"t": {strconv.FormatInt(time.Now().Unix(), 10)}}, url.Values{"data": {cipher.Encode(params, key)}})
	if err != nil {
		return nil, err
	}
	var encrypted string
	if json.Unmarshal(res.Data, &encrypted) != nil || encrypted == "" {
		return nil, invalidRow
	}
	decoded, err := cipher.Decode(encrypted, key)
	if err != nil {
		return nil, errors.New("invalid 115 download response")
	}
	var data sdk.DownloadData
	if json.Unmarshal(decoded, &data) != nil {
		return nil, invalidRow
	}
	info := data[f.FileID]
	if info == nil || int64(info.FileSize) != f.Size || !info.Url.Valid {
		return nil, errs.ObjectNotFound
	}
	target, err := url.Parse(info.Url.Url)
	if err != nil || !mediaHost(target) {
		return nil, errors.New("invalid 115 media host")
	}
	target.Scheme = "https"
	h := http.Header{"User-Agent": {clientUA}, "Referer": {"https://115.com/"}}
	req := &http.Request{Header: h}
	for _, cookie := range cookies {
		switch strings.ToUpper(cookie.Name) {
		case "UID", "CID", "SEID", "KID":
			continue
		}
		if cookie.MaxAge >= 0 && (cookie.Expires.IsZero() || cookie.Expires.After(time.Now())) {
			req.AddCookie(cookie)
		}
	}
	return &model.Link{URL: target.String(), Header: h}, nil
}
func mediaHost(u *url.URL) bool {
	if u.User != nil || u.Scheme != "https" && u.Scheme != "http" || u.Port() != "" && u.Port() != "443" {
		return false
	}
	name := strings.ToLower(u.Hostname())
	for _, domain := range []string{"115.com", "115cdn.com", "115cdn.net"} {
		if name == domain || strings.HasSuffix(name, "."+domain) {
			return true
		}
	}
	return false
}
