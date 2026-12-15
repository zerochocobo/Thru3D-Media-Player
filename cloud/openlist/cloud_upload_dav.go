package cloudcore

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/url"
	"path"
	"time"

	"github.com/OpenListTeam/OpenList/v4/drivers/webdav"
	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

func davCopyEndpoint(d *webdav.WebDav, dir model.Obj, name string) (string, error) {
	base, err := url.Parse(d.Address)
	if err != nil || base.Host == "" || base.User != nil || (base.Scheme != "https" && base.Scheme != "http") {
		return "", errUploadFolder
	}
	base.Path = path.Join(base.Path, dir.GetPath(), name)
	base.RawPath = ""
	return base.String(), nil
}

func davCopyRequest(ctx context.Context, d *webdav.WebDav, method, endpoint string, body io.Reader, headers func(*http.Request)) (int, error) {
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	req, err := http.NewRequestWithContext(ctx, method, endpoint, body)
	if err != nil {
		return 0, err
	}
	if d.Username != "" || d.Password != "" {
		req.SetBasicAuth(d.Username, d.Password)
	}
	headers(req)
	resp, err := client.Do(req)
	if err != nil {
		return 0, err
	}
	resp.Body.Close()
	return resp.StatusCode, nil
}

// MKCOL creates just this child. Never use the driver's recursive MkdirAll.
func makeDAVFolder(ctx context.Context, d *webdav.WebDav, dir model.Obj, name string) error {
	endpoint, err := davCopyEndpoint(d, dir, name)
	if err != nil {
		return err
	}
	status, err := davCopyRequest(ctx, d, "MKCOL", endpoint, nil, func(req *http.Request) {
		req.Header.Set("If-None-Match", "*")
	})
	if err != nil || status != http.StatusCreated {
		return errUploadFolder
	}
	return nil
}

// Stage beside the destination. A cancelled PUT must not leave a truncated
// movie under the requested name. Never follow redirects with the upload.
func putDAV(ctx context.Context, d *webdav.WebDav, dir model.Obj, file model.FileStreamer, update driver.UpdateProgress) error {
	key := searchKey()
	if key == "" {
		return errUploadFolder
	}
	tmp, err := davCopyEndpoint(d, dir, "thru3d-"+key+".part")
	if err != nil {
		return err
	}
	target, err := davCopyEndpoint(d, dir, file.GetName())
	if err != nil {
		return err
	}
	send := func(ctx context.Context, method string, body io.Reader) (int, error) {
		return davCopyRequest(ctx, d, method, tmp, body, func(req *http.Request) {
			switch method {
			case "PUT":
				req.ContentLength = file.GetSize()
				req.Header.Set("Content-Type", file.GetMimetype())
				req.Header.Set("If-None-Match", "*")
			case "MOVE":
				req.Header.Set("Destination", target)
				req.Header.Set("Overwrite", "F")
			}
		})
	}
	status, err := send(ctx, "PUT", &driver.ReaderUpdatingProgress{Reader: file, UpdateProgress: update})
	if err != nil || status != http.StatusCreated {
		return errors.New("WebDAV upload failed")
	}
	status, err = send(ctx, "MOVE", nil)
	if err == nil && status == http.StatusCreated {
		return nil
	}
	// Only clean the freshly created temporary object, never the destination.
	cleanup, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, _ = send(cleanup, "DELETE", nil)
	return errors.New("WebDAV move failed")
}
