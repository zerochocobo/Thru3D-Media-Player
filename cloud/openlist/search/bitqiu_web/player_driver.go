// SPDX-License-Identifier: AGPL-3.0-only
// Adapted 2026-12-14 from AlistGo/alist v3.68.0 drivers/bitqiu by okatu-loli
// and contributors. Web-session-only, read-only OpenList adapter. See
// third_party/openlist/NOTICE.md and third_party/openlist/LICENSE.
package bitqiu

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/cookiejar"
	"net/url"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
)

const baseURL = "https://pan.bitqiu.com"

type Addition struct {
	driver.RootID
	Cookie       string `json:"cookie" secret:"true"`
	UserAgent    string `json:"user_agent"`
	UserPlatform string `json:"user_platform"`
}

type BitQiu struct {
	model.Storage
	Addition
	mu     sync.RWMutex
	client *http.Client
	userID string
}

func init()                                      { op.RegisterDriver(func() driver.Driver { return &BitQiu{} }) }
func (d *BitQiu) Config() driver.Config          { return driver.Config{Name: "BitQiuPlayer", DefaultRoot: "0"} }
func (d *BitQiu) GetAddition() driver.Additional { return &d.Addition }

var (
	errAuth       = errors.New("bitqiu sign in required")
	ErrReply      = errors.New("invalid bitqiu response")
	errConnection = errors.New("bitqiu API connection failed")
)

func invalidData(stage string, err error) error { return fmt.Errorf("bitqiu %s: %w", stage, err) }

func headerOK(value string, limit int) bool {
	return len(value) <= limit && strings.TrimSpace(value) != "" &&
		strings.IndexFunc(value, func(c rune) bool { return c < 32 || c > 126 }) < 0
}

// The WebView already completed the provider's verification. Only send its
// session to this fixed origin. Each account has a separate cookie jar.
func (d *BitQiu) Init(ctx context.Context) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.client, d.userID = nil, ""
	if !headerOK(d.Cookie, 16384) || !headerOK(d.UserAgent, 512) || !headerOK(d.UserPlatform, 128) {
		return errAuth
	}
	cookies, err := http.ParseCookie(d.Cookie)
	if err != nil || len(cookies) == 0 {
		return errAuth
	}
	origin, _ := url.Parse(baseURL + "/")
	jar, _ := cookiejar.New(nil)
	jar.SetCookies(origin, cookies)
	client := &http.Client{Jar: jar, Timeout: 15 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	var info struct {
		RootDirID string
		UserID    json.Number
	}
	if err := d.post(ctx, client, "/user/getInfo", url.Values{}, &info); err != nil {
		return invalidData("root", err)
	}
	if !validID(info.RootDirID) || info.RootDirID == "0" {
		return errAuth
	}
	if d.RootFolderID != "" && d.RootFolderID != "0" && d.RootFolderID != info.RootDirID {
		return errAuth
	}
	// Some web replies identify only the root. In that case the first list
	// must succeed using the session alone before Android commits the mount.
	if info.UserID != "" {
		if id, err := info.UserID.Int64(); err != nil || id <= 0 {
			return errAuth
		}
	}
	d.client, d.userID, d.RootFolderID = client, info.UserID.String(), info.RootDirID
	return nil
}

func (d *BitQiu) Drop(context.Context) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.client, d.userID, d.Addition = nil, "", Addition{}
	return nil
}

func (d *BitQiu) request(ctx context.Context, stage, endpoint string, form url.Values, data any) error {
	d.mu.RLock()
	defer d.mu.RUnlock()
	if d.client == nil {
		return errAuth
	}
	if endpoint == listURL && d.userID != "" {
		form.Set("userId", d.userID)
	}
	if err := d.post(ctx, d.client, endpoint, form, data); err != nil {
		return invalidData(stage, err)
	}
	return nil
}

// Keep error text free of provider messages, URLs and request contents.
func (d *BitQiu) post(ctx context.Context, client *http.Client, endpoint string, form url.Values, data any) error {
	form.Set("org_channel", "default|default|default")
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, baseURL+endpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return ErrReply
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json, text/plain, */*")
	req.Header.Set("User-Platform", d.UserPlatform)
	req.Header.Set("X-KL-Saas-Ajax-Request", "Ajax_Request")
	req.Header.Set("X-Requested-With", "XMLHttpRequest")
	req.Header.Set("Referer", baseURL+"/")
	req.Header.Set("Origin", baseURL)
	req.Header.Set("User-Agent", d.UserAgent)
	res, err := client.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return errConnection
	}
	defer res.Body.Close()
	status := res.StatusCode
	if status == 401 || status == 403 || status >= 300 && status < 400 {
		return errAuth
	}
	if status != http.StatusOK {
		return fmt.Errorf("bitqiu HTTP %d", status)
	}
	const maxBody = 4 << 20
	body, err := io.ReadAll(io.LimitReader(res.Body, maxBody+1))
	if err != nil {
		return errConnection
	}
	var reply struct {
		Code json.Number
		Data json.RawMessage
	}
	if len(body) > maxBody || json.Unmarshal(body, &reply) != nil {
		return ErrReply
	}
	code, err := strconv.ParseUint(reply.Code.String(), 10, 32)
	if err != nil || code > 99999 {
		return ErrReply
	}
	switch code {
	case 10401, 10404, 10807:
		return fmt.Errorf("%w (%d)", errAuth, code)
	case 10200:
		if json.Unmarshal(reply.Data, data) != nil {
			return ErrReply
		}
		return nil
	default:
		return fmt.Errorf("bitqiu API %d", code)
	}
}

func validPath(remote string) bool {
	return strings.HasPrefix(remote, "/") && path.Clean(remote) == remote && !strings.Contains(remote, "\\") &&
		strings.IndexFunc(remote, unicode.IsControl) < 0
}

func (d *BitQiu) PlayerFolder(ctx context.Context, remote, id string) (model.Obj, error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if !validPath(remote) {
		return nil, errors.New("invalid bitqiu path")
	}
	if remote == "/" {
		d.mu.RLock()
		id = d.RootFolderID
		d.mu.RUnlock()
	} else if id == "" {
		obj, err := d.Get(ctx, remote)
		if err != nil {
			return nil, err
		}
		if !obj.IsDir() {
			return nil, errs.ObjectNotFound
		}
		return obj, nil
	}
	if !validID(id) {
		return nil, errors.New("directory location expired")
	}
	return &model.Object{ID: id, Name: path.Base(remote), Path: remote, IsFolder: true}, nil
}

// History can outlive the cursor cache. BitQiu has no exact file metadata
// method here, so require one unambiguous match at every level. Bound the
// entire walk, including pagination, and retain at most one matching row.
func (d *BitQiu) Get(ctx context.Context, remote string) (model.Obj, error) {
	if !validPath(remote) {
		return nil, errs.ObjectNotFound
	}
	obj, err := d.PlayerFolder(ctx, "/", "")
	if err != nil || remote == "/" {
		return obj, err
	}
	budget := 200
	for _, name := range strings.Split(remote[1:], "/") {
		if !obj.IsDir() {
			return nil, errs.ObjectNotFound
		}
		var found model.Obj
		cursor := ""
		for {
			if budget == 0 {
				return nil, errors.New("directory location expired")
			}
			budget--
			page, next, _, err := d.PlayerPageSized(ctx, obj, cursor, "source", 100)
			if err != nil {
				return nil, err
			}
			for _, item := range page {
				if item.GetName() == name {
					if found != nil {
						return nil, errors.New("ambiguous bitqiu file")
					}
					found = item
				}
			}
			if next == "" {
				break
			}
			cursor = next
		}
		if found == nil {
			return nil, errs.ObjectNotFound
		}
		obj = found
	}
	return obj, nil
}

func (d *BitQiu) Link(ctx context.Context, file model.Obj, _ model.LinkArgs) (*model.Link, error) {
	if file == nil || file.IsDir() || !validID(file.GetID()) {
		return nil, errors.New("invalid bitqiu file")
	}
	var data struct {
		URL  string
		Size json.Number
	}
	if err := d.request(ctx, "link", "/download/getUrl", url.Values{"fileIds": {file.GetID()}}, &data); err != nil {
		return nil, err
	}
	target, err := url.Parse(data.URL)
	if err != nil || target.Hostname() == "" || target.User != nil || target.Fragment != "" || target.Scheme != "https" {
		return nil, errors.New("invalid bitqiu download address")
	}
	if data.Size != "" && file.GetSize() > 0 {
		size, err := data.Size.Int64()
		if err != nil || size != file.GetSize() {
			return nil, errors.New("bitqiu file size changed")
		}
	}
	d.mu.RLock()
	defer d.mu.RUnlock()
	return &model.Link{URL: data.URL, Header: http.Header{"User-Agent": {d.UserAgent}}}, nil
}
