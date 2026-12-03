package pikpak_open

// PikPak official OAuth (authorization code + PKCE) for the player's registered
// public client. The player's own Gecko login page intercepts the loopback
// redirect before it loads; no server holds a secret for this flow.
import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

	"github.com/go-resty/resty/v2"
)

// Registered 2026-12-03 as "Thru3D Media Player" (files:read). Public, not a secret.
const ClientID = "4a0e710d-14b5-43af-b35a-7baba6b271af"
const RedirectURI = "http://127.0.0.1:53682/callback"

// Variables only so tests can point them at a local server.
var (
	userBase  = "https://user.mypikpak.com"
	driveBase = "https://api-drive.mypikpak.com"
)

var verifierPattern = regexp.MustCompile(`^[A-Za-z0-9._~-]{43,128}$`)
var errorPattern = regexp.MustCompile(`^[a-z_]{1,64}$`)
var playerClientFactory = func() *resty.Client { return resty.New().SetTimeout(20 * time.Second) }

type PlayerAuthRequest struct {
	ClientID     string `json:"client_id"`
	Code         string `json:"code"`
	CodeVerifier string `json:"code_verifier"`
}
type PlayerAuthResult struct {
	Credential *PlayerCredential `json:"credential"`
}
type tokenResponse struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	ExpiresIn    int    `json:"expires_in"`
	Error        string `json:"error"`
	ErrorCode    int64  `json:"error_code"`
}

func PlayerAuth(ctx context.Context, request PlayerAuthRequest) (*PlayerAuthResult, error) {
	if request.ClientID != ClientID || request.Code == "" || len(request.Code) > 2048 || !verifierPattern.MatchString(request.CodeVerifier) {
		return nil, errors.New("invalid pikpak sign-in fields")
	}
	response, err := playerClientFactory().R().SetContext(ctx).
		SetFormData(map[string]string{"client_id": ClientID, "grant_type": "authorization_code", "code": request.Code,
			"code_verifier": request.CodeVerifier, "redirect_uri": RedirectURI}).
		Post(userBase + "/v1/auth/token")
	if err != nil {
		return nil, safeNetworkError(err)
	}
	token, err := parseToken(response)
	if err != nil {
		return nil, err
	}
	return &PlayerAuthResult{Credential: &PlayerCredential{RefreshToken: token.RefreshToken}}, nil
}

func parseToken(response *resty.Response) (*tokenResponse, error) {
	var token tokenResponse
	if json.Unmarshal(response.Body(), &token) != nil {
		if text := strings.TrimSpace(string(response.Body())); errorPattern.MatchString(text) {
			return nil, fmt.Errorf("pikpak sign-in declined (%s)", text)
		}
		return nil, fmt.Errorf("pikpak sign-in unavailable (HTTP %d)", response.StatusCode())
	}
	if token.AccessToken == "" || token.RefreshToken == "" || len(token.AccessToken) > 16384 || len(token.RefreshToken) > 16384 {
		// Only the code and OAuth error name are kept; descriptions are free text.
		switch {
		case response.StatusCode() >= 500:
			return nil, fmt.Errorf("pikpak sign-in unavailable (HTTP %d)", response.StatusCode())
		case errorPattern.MatchString(token.Error):
			return nil, fmt.Errorf("pikpak sign-in declined (%s)", token.Error)
		case token.ErrorCode != 0:
			return nil, fmt.Errorf("pikpak sign-in declined (%d)", token.ErrorCode)
		}
		return nil, fmt.Errorf("pikpak sign-in declined (HTTP %d)", response.StatusCode())
	}
	return &token, nil
}

func safeNetworkError(err error) error {
	if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
		return err
	}
	return errors.New("pikpak request failed; check the network")
}
