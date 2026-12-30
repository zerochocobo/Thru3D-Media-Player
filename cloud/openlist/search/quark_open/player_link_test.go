package quark_open

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/go-resty/resty/v2"
)

func TestPlayerLinkKeepsTheRefusalNumbersAndNotItsText(t *testing.T) {
	old := base.RestyClient
	base.RestyClient = resty.New()
	defer func() { base.RestyClient = old }()
	d := &QuarkOpen{conf: Conf{api: "https://open-api-drive.quark.cn", ua: "fixture"}}
	d.AccessToken, d.AppID, d.SignKey = "fixture", "fixture", "fixture"
	status, body := 400, `{"status":400,"errno":43010,"error_info":"private /Movies/film.mkv"}`
	calls := 0
	base.RestyClient.SetTransport(playerListingTransport(func(r *http.Request) (*http.Response, error) {
		calls++
		if r.URL.Path != "/open/v1/file/get_download_url" {
			t.Fatal("unexpected request", r.URL.Path)
		}
		return &http.Response{StatusCode: status, Header: http.Header{"Content-Type": []string{"application/json"}}, Body: io.NopCloser(strings.NewReader(body)), Request: r}, nil
	}))
	file := &model.Object{ID: "fid"}
	_, err := d.PlayerLink(context.Background(), file, model.LinkArgs{})
	var refused *PlayerLinkError
	if !errors.As(err, &refused) || refused.ProviderCode() != 43010 || strings.Contains(err.Error(), "film") || calls != 1 {
		t.Fatal("refusal lost its errno or kept its text", err, calls)
	}
	if refused.ProviderMessage() != "private /Movies/film.mkv" {
		t.Fatal("the core has nothing to judge", refused.ProviderMessage())
	}
	status, body = 503, "busy"
	if _, err = d.PlayerLink(context.Background(), file, model.LinkArgs{}); !errors.As(err, &refused) || refused.ProviderCode() != 503 {
		t.Fatal("a bare HTTP failure passed as a link", err)
	}
	status, body = 200, `{"status":200,"data":{"fid":"fid","size":9,"file_name":"film.mkv","download_url":"https://fixture.invalid/film"}}`
	link, err := d.PlayerLink(context.Background(), file, model.LinkArgs{})
	if err != nil || link.URL != "https://fixture.invalid/film" || link.Concurrency != 3 || link.Header.Get("Cookie") == "" {
		t.Fatal("accepted link differs from Link", err)
	}
}
