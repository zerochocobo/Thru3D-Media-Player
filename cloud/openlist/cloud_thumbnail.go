package cloudcore

// The small picture a drive already has of a film or photo. A listed row only says that there is one.
// Where it lies stays in this file: whoever has such an address can open the picture without signing in.
import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	_ "image/jpeg"
	_ "image/png"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"os"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/conf"
	"github.com/OpenListTeam/OpenList/v4/internal/driver"
	"github.com/OpenListTeam/OpenList/v4/internal/model"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
	_ "golang.org/x/image/webp"
)

const (
	thumbnailMost    = 2048
	thumbnailAddress = 4096
	thumbnailBytes   = 512 << 10
	thumbnailSide    = 4096
	thumbnailHops    = 3
	// Quark's addresses change with every listing, and both drives still answered to one of ten minutes ago.
	thumbnailKeep = time.Hour
	// A first connection to PikPak took up to 2.5 s.
	thumbnailPatience = 6 * time.Second
	thumbnailRest     = 10 * time.Minute
)

// Tried with a real account on 2027-01-02: every film had a picture, and none asked for a sign-in.
// A drive is added here only after the same trial.
var thumbnailDrives = map[string]bool{"QuarkOpen": true, "PikPakPlayer": true}

type thumbnailPlace struct {
	storage uint
	id      string
}
type thumbnailPicture struct {
	address        string
	size, modified int64
	used           time.Time
}

var thumbnails = struct {
	sync.Mutex
	items map[thumbnailPlace]thumbnailPicture
	rests map[uint]time.Time
	last  string
	same  int
}{items: map[thumbnailPlace]thumbnailPicture{}, rests: map[uint]time.Time{}}

// rememberThumbnails keeps the addresses of one listed page and tells which of its rows have a picture.
func rememberThumbnails(storage driver.Driver, objects []model.Obj) map[string]bool {
	if !thumbnailDrives[storage.Config().Name] {
		return nil
	}
	owner, now, found := storage.GetStorage().ID, time.Now(), map[string]bool{}
	thumbnails.Lock()
	defer thumbnails.Unlock()
	for _, obj := range objects {
		if obj.IsDir() || obj.GetID() == "" {
			continue
		}
		place := thumbnailPlace{owner, obj.GetID()}
		address, _ := model.GetThumb(obj)
		if !thumbnailAddressAllowed(address) {
			delete(thumbnails.items, place)
			continue
		}
		thumbnails.items[place] = thumbnailPicture{address, obj.GetSize(), cloudModified(obj), now}
		found[place.id] = true
	}
	trimThumbnailsLocked(now)
	return found
}

func trimThumbnailsLocked(now time.Time) {
	for place, picture := range thumbnails.items {
		if now.Sub(picture.used) > thumbnailKeep {
			delete(thumbnails.items, place)
		}
	}
	excess := len(thumbnails.items) - thumbnailMost
	if excess <= 0 {
		return
	}
	places := make([]thumbnailPlace, 0, len(thumbnails.items))
	for place := range thumbnails.items {
		places = append(places, place)
	}
	sort.Slice(places, func(i, j int) bool {
		return thumbnails.items[places[i]].used.Before(thumbnails.items[places[j]].used)
	})
	for _, place := range places[:excess] {
		delete(thumbnails.items, place)
	}
}

func dropThumbnails(storage uint) {
	thumbnails.Lock()
	defer thumbnails.Unlock()
	delete(thumbnails.rests, storage)
	for place := range thumbnails.items {
		if place.storage == storage {
			delete(thumbnails.items, place)
		}
	}
}

func thumbnailAddressAllowed(address string) bool {
	if address == "" || len(address) > thumbnailAddress {
		return false
	}
	target, err := url.Parse(address)
	return err == nil && thumbnailTargetAllowed(target)
}

func thumbnailTargetAllowed(target *url.URL) bool {
	if target.Scheme != "https" || target.Hostname() == "" || target.User != nil {
		return false
	}
	// A name is checked where it is dialled, by the address it stands for.
	ip, err := netip.ParseAddr(target.Hostname())
	return err != nil || thumbnailHostAllowed(ip)
}

// 198.18.0.0/15 stays allowed: proxies in a router answer every name with an address from there.
func publicHost(ip netip.Addr) bool {
	ip = ip.Unmap()
	return ip.IsGlobalUnicast() && !ip.IsPrivate()
}

var thumbnailHostAllowed = publicHost

var errThumbnailTarget = errors.New("picture address refused")

type thumbnailTransport struct {
	direct, proxied http.RoundTripper
	proxy           func(*http.Request) (*url.URL, error)
}

// RoundTrip sees every hop of a redirect. Behind a proxy the connection goes to the proxy, often one in the home network.
func (t thumbnailTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	if !thumbnailTargetAllowed(req.URL) {
		return nil, errThumbnailTarget
	}
	if proxy, err := t.proxy(req); err == nil && proxy != nil {
		return t.proxied.RoundTrip(req)
	}
	return t.direct.RoundTrip(req)
}

var thumbnailHTTP struct {
	sync.Once
	client *http.Client
}

// One client for all pictures: with a new connection for each, PikPak took 2 s instead of half a second.
func thumbnailClient() *http.Client {
	thumbnailHTTP.Do(func() { thumbnailHTTP.client = newThumbnailClient() })
	return thumbnailHTTP.client
}

func newThumbnailClient() *http.Client {
	direct := &http.Transport{
		Proxy:             http.ProxyFromEnvironment,
		TLSClientConfig:   &tls.Config{InsecureSkipVerify: conf.Conf != nil && conf.Conf.TlsInsecureSkipVerify},
		ForceAttemptHTTP2: true, MaxIdleConns: 4, MaxIdleConnsPerHost: 2, IdleConnTimeout: 90 * time.Second,
	}
	if conf.Conf != nil {
		cloudnet.SetProxyIfConfigured(direct)
	}
	proxied, proxy := direct.Clone(), direct.Proxy
	direct.Proxy = nil
	direct.DialContext = (&net.Dialer{Control: func(_, address string, _ syscall.RawConn) error {
		if host, err := netip.ParseAddrPort(address); err != nil || !thumbnailHostAllowed(host.Addr()) {
			return errThumbnailTarget
		}
		return nil
	}}).DialContext
	return &http.Client{
		Transport: thumbnailTransport{direct, proxied, proxy},
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) > thumbnailHops {
				return errors.New("too many redirects")
			}
			req.Header.Del("Referer") // It would carry the first address, signature and all.
			return nil
		},
	}
}

// What came of one picture. Only "none" says something about the file itself.
const (
	thumbnailReady   = "ready"
	thumbnailNone    = "none"    // the drive has nothing to show for it
	thumbnailExpired = "expired" // a new listing brings a new address
	thumbnailLimited = "limited" // the drive asked for a pause
	thumbnailFailed  = "failed"
)

// thumbnailRequest answers beside the account's other requests, not in their queue: a slow picture
// never holds up a folder or a film. Errors name no address.
func thumbnailRequest(ctx context.Context, body string) (string, error) {
	var q struct {
		Mount    string `json:"mount"`
		ID       string `json:"id"`
		Size     int64  `json:"size"`
		Modified int64  `json:"modified_ms"`
	}
	if json.Unmarshal([]byte(body), &q) != nil || q.ID == "" {
		return "", errors.New("invalid picture request")
	}
	if api == nil || startErr != nil {
		return "", errors.New("cloud unavailable")
	}
	storage, err := searchStorage(q.Mount, "/")
	if err != nil {
		return thumbnailAnswer(thumbnailExpired, nil), nil
	}
	ctx, cancel := context.WithTimeout(ctx, thumbnailPatience)
	defer cancel()
	result, picture := readThumbnail(ctx, storage, thumbnailPlace{storage.GetStorage().ID, q.ID}, q.Size, q.Modified)
	return thumbnailAnswer(result, picture), nil
}

func thumbnailAnswer(result string, picture []byte) string {
	data := map[string]string{"result": result}
	if result == thumbnailReady {
		data["picture"] = base64.StdEncoding.EncodeToString(picture)
	}
	answer, _ := json.Marshal(map[string]any{"code": 200, "data": data})
	return string(answer)
}

func readThumbnail(ctx context.Context, storage driver.Driver, place thumbnailPlace, size, modified int64) (string, []byte) {
	thumbnails.Lock()
	rests := time.Now().Before(thumbnails.rests[place.storage])
	known, ok := thumbnails.items[place]
	ok = ok && known.size == size && known.modified == modified
	if ok && !rests {
		known.used = time.Now()
		thumbnails.items[place] = known
	}
	thumbnails.Unlock()
	if rests {
		return thumbnailLimited, nil
	}
	if !ok {
		return thumbnailExpired, nil
	}
	began := time.Now()
	result, status, picture := fetchThumbnail(ctx, thumbnailClient(), known.address)
	thumbnails.Lock()
	switch result {
	case thumbnailExpired:
		// A listing may have brought a new one meanwhile.
		if thumbnails.items[place].address == known.address {
			delete(thumbnails.items, place)
		}
	case thumbnailLimited:
		thumbnails.rests[place.storage] = time.Now().Add(thumbnailRest)
	}
	thumbnails.Unlock()
	if ctx.Err() != context.Canceled {
		recordThumbnail(storage.Config().Name, result, status, len(picture), time.Since(began))
	}
	return result, picture
}

func fetchThumbnail(ctx context.Context, client *http.Client, address string) (string, int, []byte) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return thumbnailFailed, 0, nil
	}
	req.Header.Set("User-Agent", "Thru3D")
	resp, err := client.Do(req)
	if err != nil {
		return thumbnailFailed, 0, nil
	}
	defer resp.Body.Close()
	switch resp.StatusCode {
	case http.StatusOK:
	case http.StatusUnauthorized, http.StatusForbidden, http.StatusNotFound, http.StatusGone:
		_, _ = io.CopyN(io.Discard, resp.Body, 64<<10) // A read answer leaves the connection usable.
		return thumbnailExpired, resp.StatusCode, nil
	case http.StatusTooManyRequests:
		return thumbnailLimited, resp.StatusCode, nil
	default:
		return thumbnailFailed, resp.StatusCode, nil
	}
	if resp.ContentLength > thumbnailBytes {
		return thumbnailNone, resp.StatusCode, nil
	}
	picture, err := io.ReadAll(io.LimitReader(resp.Body, thumbnailBytes+1))
	if err != nil {
		return thumbnailFailed, resp.StatusCode, nil
	}
	if len(picture) > thumbnailBytes || !thumbnailShows(picture) {
		return thumbnailNone, resp.StatusCode, nil
	}
	return thumbnailReady, resp.StatusCode, picture
}

// thumbnailShows turns away what would be a plain tile in the list: Quark has a grey picture of 116
// bytes for some films. What this cannot read but is a picture is left to the headset's own decoder.
func thumbnailShows(picture []byte) bool {
	if !strings.HasPrefix(http.DetectContentType(picture), "image/") {
		return false
	}
	config, _, err := image.DecodeConfig(bytes.NewReader(picture))
	if err != nil {
		return true
	}
	if config.Width < 1 || config.Height < 1 || config.Width > thumbnailSide || config.Height > thumbnailSide {
		return false
	}
	decoded, _, err := image.Decode(bytes.NewReader(picture))
	return err != nil || !plainPicture(decoded)
}

// plainPicture: one tone all over, with no more than the unevenness compression leaves.
func plainPicture(picture image.Image) bool {
	const across = 48
	bounds := picture.Bounds()
	var count, sum, squares float64
	for row := range across {
		for column := range across {
			r, g, b, _ := picture.At(bounds.Min.X+column*bounds.Dx()/across, bounds.Min.Y+row*bounds.Dy()/across).RGBA()
			tone := (0.299*float64(r) + 0.587*float64(g) + 0.114*float64(b)) / 257
			count, sum, squares = count+1, sum+tone, squares+tone*tone
		}
	}
	mean := sum / count
	return squares/count-mean*mean < 16
}

// A page is dozens of pictures. Only a change of outcome and every fiftieth are worth a line.
func recordThumbnail(provider, result string, status, size int, elapsed time.Duration) {
	thumbnails.Lock()
	outcome := fmt.Sprintf("driver=%s op=thumbnail stage=%s http=%d", driverLabel(provider), result, status)
	if outcome == thumbnails.last {
		thumbnails.same++
	} else {
		thumbnails.last, thumbnails.same = outcome, 1
	}
	same := thumbnails.same
	thumbnails.Unlock()
	if same != 1 && same%50 != 0 {
		return
	}
	cloudTrace.Lock()
	if !cloudTrace.enabled {
		cloudTrace.Unlock()
		return
	}
	line := fmt.Sprintf("%s pid=%d %s bytes=%d same=%d elapsed_ms=%d", time.Now().UTC().Format(time.RFC3339Nano), os.Getpid(), outcome, size, same, elapsed.Milliseconds())
	sink := appendCloudTraceLocked(line)
	cloudTrace.Unlock()
	if sink != nil {
		sink.Record(line)
	}
}
