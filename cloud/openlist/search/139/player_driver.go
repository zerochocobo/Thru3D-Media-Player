// SPDX-License-Identifier: AGPL-3.0-only
// Adapted 2026-12-14 from OpenList v4.2.6 drivers/139 (OpenList contributors).
// Personal cloud only. No mail cookies, password, sharing or write interfaces.
package _139

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"encoding/xml"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/internal/op"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils/random"
)

const (
	playerPolicyURL = "https://user-njs.yun.139.com/user/route/qryRoutePolicy"
	playerRenewURL  = "https://aas.caiyun.feixin.10086.cn:443/tellin/authTokenRefresh.do"
	playerDevice    = "||9|7.14.0|chrome|120.0.0.0|||windows 10||zh-CN|||"
)

var (
	errPlayerLogin   = errors.New("mobile139 sign in required")
	errPlayerReply   = errors.New("invalid mobile139 response")
	errPlayerNetwork = errors.New("mobile139 request failed; check the network")
	personalHost     = regexp.MustCompile(`^personal(-[a-z0-9]+)*\.yun\.139\.com$`)
)

type PlayerCredential struct {
	driver.RootID
	Authorization string `json:"authorization" secret:"true" required:"true"`
}

type PlayerMobile139 struct {
	model.Storage
	PlayerCredential
	mu          sync.Mutex
	transport   http.RoundTripper
	personal    string
	nextRefresh time.Time
}

func init() {
	op.RegisterDriver(func() driver.Driver { return &PlayerMobile139{} })
}
func (d *PlayerMobile139) Config() driver.Config {
	return driver.Config{Name: "Mobile139Player", LocalSort: true}
}
func (d *PlayerMobile139) GetAddition() driver.Additional { return &d.PlayerCredential }

func (d *PlayerMobile139) Init(ctx context.Context) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.personal = ""
	d.nextRefresh = time.Time{}
	if d.RootFolderID != "" && d.RootFolderID != "/" {
		return errors.New("invalid mobile139 root")
	}
	d.RootFolderID = "/"
	if len(d.Authorization) >= 6 && strings.EqualFold(d.Authorization[:6], "Basic ") {
		d.Authorization = d.Authorization[6:]
	}
	auth, err := parsePlayerSession(d.Authorization)
	if err != nil {
		return err
	}
	var reply QueryRoutePolicyResp
	err = d.request(ctx, playerPolicyURL, map[string]any{
		"userInfo": map[string]any{"userType": 1, "accountType": 1, "accountName": auth.account}, "modAddrType": 1,
	}, &reply.Data)
	if err != nil {
		return err
	}
	for _, item := range reply.Data.RoutePolicyList {
		if item.ModName != MetaPersonal {
			continue
		}
		u, err := url.Parse(item.HttpsUrl)
		if err != nil || u.Scheme != "https" || u.User != nil || !personalHost.MatchString(u.Hostname()) ||
			u.Port() != "" && u.Port() != "443" || u.RawQuery != "" || u.ForceQuery || u.Fragment != "" ||
			strings.TrimSuffix(u.EscapedPath(), "/") != "/hcy" {
			return errors.New("invalid mobile139 personal route")
		}
		// Only the validated regional host can vary. Ignore all other routing data.
		d.personal = "https://" + u.Hostname() + "/hcy"
		return nil
	}
	return errors.New("missing mobile139 personal route")
}

func (d *PlayerMobile139) Drop(context.Context) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	d.personal = ""
	return nil
}

type playerSession struct {
	kind, account, token string
	expiry               time.Time
}

// Basic carries the cloud session, with a millisecond expiry embedded in the token.
func parsePlayerSession(value string) (playerSession, error) {
	if len(value) > 16384 || strings.ContainsAny(value, "\r\n") {
		return playerSession{}, errPlayerLogin
	}
	raw, err := base64.StdEncoding.DecodeString(value)
	parts := strings.SplitN(string(raw), ":", 3)
	if err != nil || len(parts) != 3 || parts[0] == "" || parts[1] == "" || bytes.ContainsAny(raw, "\r\n\x00") {
		return playerSession{}, errPlayerLogin
	}
	fields := strings.SplitN(parts[2], "|", 5)
	if len(fields) < 4 || fields[0] == "" {
		return playerSession{}, errPlayerLogin
	}
	ms, err := strconv.ParseInt(fields[3], 10, 64)
	if err != nil || ms <= time.Now().UnixMilli() {
		return playerSession{}, errPlayerLogin
	}
	return playerSession{parts[0], parts[1], parts[2], time.UnixMilli(ms)}, nil
}

func (d *PlayerMobile139) renew(ctx context.Context, s playerSession) error {
	body, err := xml.Marshal(struct {
		XMLName xml.Name `xml:"root"`
		Token   string   `xml:"token"`
		Account string   `xml:"account"`
		Client  string   `xml:"clienttype"`
	}{Token: s.token, Account: s.account, Client: "656"})
	if err != nil {
		return errPlayerLogin
	}
	raw, err := d.post(ctx, playerRenewURL, body)
	if err != nil {
		return err
	}
	var reply RefreshTokenResp
	if xml.Unmarshal(raw, &reply) != nil {
		return errPlayerReply
	}
	if reply.Return != "0" || reply.Token == "" {
		return errPlayerLogin
	}
	next := base64.StdEncoding.EncodeToString([]byte(s.kind + ":" + s.account + ":" + reply.Token))
	if _, err := parsePlayerSession(next); err != nil {
		return err
	}
	d.nextRefresh = time.Now().Add(12 * time.Hour)
	if next != d.Authorization {
		d.Authorization = next
		if d.Storage.ID > 0 {
			op.MustSaveDriverStorage(d)
		}
	}
	return nil
}

func (d *PlayerMobile139) fileRequest(ctx context.Context, endpoint string, args any, result any) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.personal == "" {
		return errPlayerLogin
	}
	return d.request(ctx, d.personal+endpoint, args, result)
}

// Follow the upstream refresh window on demand under mu. At most one renewal
// per operation, even when the service rejects a recently refreshed session.
func (d *PlayerMobile139) request(ctx context.Context, endpoint string, args, result any) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	auth, err := parsePlayerSession(d.Authorization)
	if err != nil {
		return err
	}
	body, err := json.Marshal(args)
	if err != nil {
		return errors.New("invalid mobile139 request")
	}
	renewed := false
	if time.Until(auth.expiry) <= 15*24*time.Hour && time.Now().After(d.nextRefresh) {
		if err = d.renew(ctx, auth); err != nil {
			return err
		}
		renewed = true
	}
	for {
		raw, err := d.post(ctx, endpoint, body)
		if err == nil {
			var reply struct {
				Success bool            `json:"success"`
				Code    json.RawMessage `json:"code"`
				Message string          `json:"message"`
				Data    json.RawMessage `json:"data"`
			}
			if json.Unmarshal(raw, &reply) != nil {
				return errPlayerReply
			}
			if reply.Success {
				if len(reply.Data) == 0 || reply.Data[0] != '{' || json.Unmarshal(reply.Data, result) != nil {
					return errPlayerReply
				}
				return nil
			}
			code := strings.Trim(string(reply.Code), `"`)
			msg := strings.ToLower(reply.Message)
			if code != "401" && code != "403" && !strings.Contains(msg, "登录") && !strings.Contains(msg, "鉴权") &&
				!strings.Contains(msg, "token") && !strings.Contains(msg, "unauthorized") {
				return errors.New("mobile139 API declined")
			}
			err = errPlayerLogin
		}
		if !errors.Is(err, errPlayerLogin) || renewed {
			return err
		}
		if err = d.renew(ctx, auth); err != nil {
			return err
		}
		renewed = true
	}
}

// Retain the upstream wire format. Don't log request or response bodies,
// expose provider messages or redirect requests containing the session.
func (d *PlayerMobile139) post(ctx context.Context, endpoint string, body []byte) ([]byte, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return nil, errors.New("invalid mobile139 request")
	}
	h := req.Header
	if endpoint == playerRenewURL {
		h.Set("Content-Type", "application/xml")
	} else {
		ts, nonce := time.Now().In(utils.CNLoc).Format(time.DateTime), random.String(16)
		h.Set("Content-Type", "application/json")
		h.Set("Accept", "application/json, text/plain, */*")
		h.Set("Authorization", "Basic "+d.Authorization)
		h.Set("Cms-Device", "default")
		h.Set("Mcloud-Channel", "1000101")
		h.Set("Mcloud-Client", "10701")
		h.Set("Mcloud-Sign", ts+","+nonce+","+calSign(string(body), ts, nonce))
		h.Set("Mcloud-Version", "7.14.0")
		h.Set("x-DeviceInfo", playerDevice)
		h.Set("x-huawei-channelSrc", "10000034")
		h.Set("x-inner-ntwk", "2")
		h.Set("x-m4c-caller", "PC")
		h.Set("x-m4c-src", "10002")
		h.Set("x-SvcType", "1")
		if endpoint == playerPolicyURL {
			h.Set("Origin", "https://yun.139.com")
			h.Set("Referer", "https://yun.139.com/w/")
			h.Set("Inner-Hcy-Router-Https", "1")
		} else {
			h.Set("Caller", "web")
			h.Set("Mcloud-Route", "001")
			h.Set("X-Yun-Api-Version", "v1")
			h.Set("X-Yun-App-Channel", "10000034")
			h.Set("X-Yun-Channel-Source", "10000034")
			h.Set("X-Yun-Client-Info", playerDevice+"dW5kZWZpbmVk||")
			h.Set("X-Yun-Module-Type", "100")
			h.Set("X-Yun-Svc-Type", "1")
		}
	}
	client := http.Client{Transport: d.transport, Timeout: 15 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	response, err := client.Do(req)
	if err != nil {
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errPlayerNetwork
	}
	defer response.Body.Close()
	switch response.StatusCode {
	case http.StatusOK:
	case http.StatusUnauthorized, http.StatusForbidden:
		return nil, errPlayerLogin
	case http.StatusNotFound:
		return nil, errs.ObjectNotFound
	default:
		return nil, fmt.Errorf("mobile139 API unavailable (HTTP %d)", response.StatusCode)
	}
	const limit = 4 << 20
	raw, err := io.ReadAll(io.LimitReader(response.Body, limit+1))
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	if err != nil {
		return nil, errPlayerNetwork
	}
	if len(raw) > limit {
		return nil, errPlayerReply
	}
	return raw, nil
}
