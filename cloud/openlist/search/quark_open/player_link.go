package quark_open

import (
	"context"
	"fmt"
	"net/http"
	"strings"

	"github.com/OpenListTeam/OpenList/v4/drivers/base"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	"github.com/OpenListTeam/OpenList/v4/pkg/utils"
)

// PlayerLinkError is Quark's refusal of a download URL, kept as numbers: request() reduces it
// to the message text, which the player's failure report never carries.
type PlayerLinkError struct{ Errno, Status int }

func (e *PlayerLinkError) Error() string {
	return fmt.Sprintf("quark download url refused: errno %d, status %d", e.Errno, e.Status)
}

func (e *PlayerLinkError) ProviderCode() int {
	if e.Errno != 0 {
		return e.Errno
	}
	return e.Status
}

// PlayerLink is Link with the refusal's errno preserved. An expired access token goes
// through Link, whose request() refreshes it and asks again.
func (d *QuarkOpen) PlayerLink(ctx context.Context, file model.Obj, args model.LinkArgs) (*model.Link, error) {
	const pathname = "/open/v1/file/get_download_url"
	tm, token, reqID := d.generateReqSign(http.MethodPost, pathname, d.Addition.SignKey)
	var resp FileLikeResp
	var refused Resp
	res, err := base.RestyClient.R().SetContext(ctx).
		SetHeaders(map[string]string{
			"Accept":          "application/json, text/plain, */*",
			"User-Agent":      d.conf.ua,
			"x-pan-tm":        tm,
			"x-pan-token":     token,
			"x-pan-client-id": d.Addition.AppID,
		}).
		SetQueryParams(map[string]string{"req_id": reqID, "access_token": d.Addition.AccessToken}).
		SetBody(base.Json{"fid": file.GetID()}).SetResult(&resp).SetError(&refused).
		Execute(http.MethodPost, d.conf.api+pathname)
	if err != nil {
		return nil, err
	}
	if refused.Status == -1 && (refused.Errno == 11001 || refused.Errno == 14001 && strings.Contains(refused.ErrorInfo, "access_token")) {
		return d.Link(ctx, file, args)
	}
	if refused.Status >= 400 || refused.Errno != 0 || res.IsError() {
		status := refused.Status
		if status == 0 {
			status = res.StatusCode()
		}
		return nil, &PlayerLinkError{Errno: refused.Errno, Status: status}
	}
	return &model.Link{URL: resp.Data.DownloadURL, Header: http.Header{"Cookie": []string{d.generateAuthCookie()}},
		Concurrency: 3, PartSize: 10 * utils.MB}, nil
}
