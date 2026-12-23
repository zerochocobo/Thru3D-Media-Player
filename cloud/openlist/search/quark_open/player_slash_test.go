package quark_open

import (
	"context"
	"io"
	"net/http"
	"strings"
	"testing"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/go-resty/resty/v2"
)

func TestNamesWithSlashesAreListedAndOpenedUnderTheirStandIn(t *testing.T) {
	old := base.RestyClient
	base.RestyClient = resty.New()
	defer func() { base.RestyClient = old }()
	d := &QuarkOpen{conf: Conf{api: "https://open-api-drive.quark.cn", ua: "fixture"}}
	d.RootFolderID, d.AccessToken, d.AppID, d.SignKey = "0", "fixture", "fixture", "fixture"
	base.RestyClient.SetTransport(playerListingTransport(func(r *http.Request) (*http.Response, error) {
		body := `{"status":200,"data":{"file_list":[{"fid":"v","filename":"港/台\\版.mkv","size":100,"file_type":"1"},{"fid":"f","filename":"合/集","file_type":"0"}],"last_page":true}}`
		if r.URL.Path == "/open/v1/file/get_download_url" {
			body = `{"status":200,"data":{"fid":"v","file_name":"港/台\\版.mkv","size":100,"download_url":"https://fixture.invalid/v"}}`
		}
		return &http.Response{StatusCode: 200, Header: http.Header{"Content-Type": {"application/json"}}, Body: io.NopCloser(strings.NewReader(body)), Request: r}, nil
	}))
	ctx := context.Background()
	dir, err := d.PlayerFolder(ctx, "/合／集", "f")
	if err != nil {
		t.Fatal(err)
	}
	rows, _, _, err := d.PlayerPage(ctx, dir, "", "source")
	if err != nil || len(rows) != 2 || rows[0].GetName() != "港／台＼版.mkv" || rows[0].GetPath() != "/合／集/港／台＼版.mkv" || rows[1].GetName() != "合／集" {
		t.Fatal(rows, err)
	}
	if obj, _, err := d.PlayerArchiveTarget(ctx, rows[0].GetPath(), "v"); err != nil || obj.GetName() != "港／台＼版.mkv" {
		t.Fatal(obj, err)
	}
}
