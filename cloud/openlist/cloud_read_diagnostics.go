package cloudcore

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/url"
	"path"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"time"
	"unicode"
	"unicode/utf8"

	sdk "github.com/OpenListTeam/115-sdk-go"
	"github.com/OpenListTeam/OpenList/v4/internal/errs"
	cloudnet "github.com/OpenListTeam/OpenList/v4/internal/net"
	"github.com/gin-gonic/gin"
)

type cloudReadDiagnostic struct {
	Status           int    `json:"status"`
	Reason           string `json:"reason"`
	Message          string `json:"message,omitempty"`
	UserAgentMatches bool   `json:"user_agent_matches"`
}

var cloudReads = struct {
	sync.Mutex
	enabled bool
	items   []cloudReadDiagnostic
}{}

// ConfigureReadDiagnostics is called only with the Android build/privacy gate.
// The bounded in-memory messages are readable through JNI management only.
func ConfigureReadDiagnostics(enabled bool) {
	cloudReads.Lock()
	defer cloudReads.Unlock()
	cloudReads.enabled = enabled
	if !enabled {
		cloudReads.items = nil
	}
}

var cloudReadMessage = regexp.MustCompile(`^[A-Za-z][A-Za-z _-]{0,95}$`)
var cloudReadPmt = regexp.MustCompile(`^115 pmt ([0-9]{1,3})-([0-9]{1,3})$`)

func readDenial(err error) (string, string) {
	_, body, ok := strings.Cut(err.Error(), " response:")
	if !ok {
		return "upstream_error", ""
	}
	var reply struct {
		Message string `json:"message"`
	}
	if json.Unmarshal([]byte(body), &reply) != nil {
		return "upstream_error", ""
	}
	message := strings.TrimSpace(reply.Message)
	if cloudReadPmt.MatchString(message) {
		return "cdn_connections_limited", message
	}
	if !cloudReadMessage.MatchString(message) {
		return "upstream_error", ""
	}
	reason := map[string]string{
		"no cookie value":      "cdn_cookie_missing",
		"invalid cookie value": "cdn_cookie_invalid",
		"no user-agent":        "cdn_ua_missing",
		"no user agent":        "cdn_ua_missing",
		"expired url":          "cdn_expired",
		"invalid expired":      "cdn_expired",
		"invalid verify":       "cdn_signature_invalid",
		"no verify":            "cdn_signature_missing",
		"ip not match":         "cdn_ip_mismatch",
		"too many requests":    "cdn_rate_limited",
	}[strings.ToLower(message)]
	if reason == "" {
		reason = "upstream_error"
	}
	return reason, message
}

var refusalCodes = []*regexp.Regexp{
	regexp.MustCompile(`<Code>\s*([A-Za-z]{2,48})\s*</Code>`),
	regexp.MustCompile(`"(?:code|Code)"\s*:\s*"([A-Za-z]{2,48})"`),
}
var refusalDetail = regexp.MustCompile(`<EC>\s*([0-9]{4}-[0-9]{8})\s*</EC>`)

// refusalCode is the code word a download server put in the body it refused with. Aliyun's storage
// answers XML ("AccessDenied", with the exact cause as "0003-00000903"), which readDenial does not
// read (403 with nothing recorded). Without a code it names the kind of body. Letters and
// digits only: the text beside it can carry an address or a path.
func refusalCode(err error) string {
	_, body, ok := strings.Cut(err.Error(), " response:")
	if !ok {
		return ""
	}
	for _, pattern := range refusalCodes {
		if match := pattern.FindStringSubmatch(body); match != nil {
			if detail := refusalDetail.FindStringSubmatch(body); detail != nil {
				return match[1] + "/" + detail[1]
			}
			return match[1]
		}
	}
	body = strings.ToLower(strings.TrimSpace(body))
	switch {
	case body == "":
		return "empty"
	case strings.HasPrefix(body, "{") || strings.HasPrefix(body, "["):
		return "json"
	case strings.Contains(body, "<html"):
		return "html"
	case strings.HasPrefix(body, "<"):
		return "xml"
	}
	return "text"
}

func recordReadDiagnostic(status int, reason, message string, matches bool) {
	cloudReads.Lock()
	defer cloudReads.Unlock()
	if !cloudReads.enabled {
		return
	}
	cloudReads.items = append(cloudReads.items, cloudReadDiagnostic{status, reason, message, matches})
	if len(cloudReads.items) > 8 {
		cloudReads.items = append([]cloudReadDiagnostic(nil), cloudReads.items[len(cloudReads.items)-8:]...)
	}
}

// markRefusal adds the provider's own words to a refused download address; see providerWords.
func markRefusal(c *gin.Context, err error, film string) {
	if words := providerWords(err, film); words != "" {
		c.Header("X-Thru3D-Provider-Message", url.QueryEscape(words))
	}
}

// markReadFailure names where a loopback read failed and the kind of error, for the
// client's failure report in every build. Only fixed labels: never the error text,
// which can carry provider URLs or paths.
func markReadFailure(c *gin.Context, step string, err error) {
	c.Header("X-Thru3D-Read-Step", step)
	if class := readErrorClass(err); class != "" {
		c.Header("X-Thru3D-Read-Error", class)
	}
	if code, ok := providerCode(err); ok {
		c.Header("X-Thru3D-Provider-Code", strconv.FormatInt(code, 10))
	}
	var shaped linkShaped
	if errors.As(err, &shaped) {
		c.Header("X-Thru3D-Link-Shape", shaped.LinkShape())
	}
}

// playbackReads counts the reads in flight on each mount and when one that delivered media last ended.
// When 115 refuses for its connection count (the next film opened seconds after the
// last one closed), whether this process still held other reads is the first thing to know.
var playbackReads = struct {
	sync.Mutex
	active map[string]int
	ended  map[string]time.Time
	covers map[string]*playbackRead
}{active: map[string]int{}, ended: map[string]time.Time{}, covers: map[string]*playbackRead{}}

type playbackRead struct {
	mount     string
	delivered bool // set by the handler: only a read that sent media counts as the last one to end
	once      sync.Once
	cancel    context.CancelFunc
	done      chan struct{}
}

func beginPlaybackRead(mount string) *playbackRead {
	_, read := beginMediaRead(context.Background(), mount, false)
	return read
}

// Cover work never queues. A foreground request cancels the cover and waits for
// its response body to close, including after the Android loopback client left.
func beginMediaRead(ctx context.Context, mount string, cover bool) (context.Context, *playbackRead) {
	playbackReads.Lock()
	defer playbackReads.Unlock()
	if cover && playbackReads.active[mount] != 0 {
		return ctx, nil
	}
	read := &playbackRead{mount: mount}
	playbackReads.active[mount]++
	if cover {
		ctx, read.cancel = context.WithCancel(ctx)
		read.done = make(chan struct{})
		playbackReads.covers[mount] = read
	} else if previous := playbackReads.covers[mount]; previous != nil {
		playbackReads.Unlock()
		previous.cancel()
		select {
		case <-previous.done:
		case <-ctx.Done():
		}
		playbackReads.Lock()
	}
	return ctx, read
}

func (r *playbackRead) end() {
	r.once.Do(func() {
		playbackReads.Lock()
		defer playbackReads.Unlock()
		if r.cancel != nil {
			r.cancel()
			delete(playbackReads.covers, r.mount)
			close(r.done)
		}
		if playbackReads.active[r.mount]--; playbackReads.active[r.mount] <= 0 {
			delete(playbackReads.active, r.mount)
		}
		if r.delivered {
			playbackReads.ended[r.mount] = time.Now()
		}
	})
}

// others: the reads on the same mount besides this one, and milliseconds since one that delivered
// media ended (-1 when none has yet in this process).
func (r *playbackRead) others() (int, int64) {
	playbackReads.Lock()
	defer playbackReads.Unlock()
	idle := int64(-1)
	if at, ok := playbackReads.ended[r.mount]; ok {
		idle = time.Since(at).Milliseconds()
	}
	return max(playbackReads.active[r.mount]-1, 0), idle
}

// connectionsDetail is numbers only: 115's own count and limit ("115 pmt 2-2"), when it gave them,
// then this process's other reads on the mount and how long ago the last one ended.
func connectionsDetail(message string, read *playbackRead) string {
	active, idle := read.others()
	detail := "active=" + strconv.Itoa(active) + " idle_ms=" + strconv.FormatInt(idle, 10)
	if m := cloudReadPmt.FindStringSubmatch(message); m != nil {
		detail = "pmt=" + m[1] + "-" + m[2] + " " + detail
	}
	return detail
}

// linkShaped: a provider's answer held no download address, and this is what it looked like: a count and
// yes or no, never a value from it.
type linkShaped interface {
	error
	LinkShape() string
}

// providerCode is the number the provider's API refused with: enough to look the refusal up,
// and unlike its message never a name or an address.
func providerCode(err error) (int64, bool) {
	var open115 *sdk.Error
	var coded interface{ ProviderCode() int }
	switch {
	case err == nil:
	case errors.As(err, &open115):
		return open115.Code, true
	case errors.As(err, &coded):
		return int64(coded.ProviderCode()), true
	}
	return 0, false
}

// providerWords is what the provider itself says about a refusal, for the player's message: 115's 990043
// reached four headsets and no public list explains the number.
// Only a short plain sentence passes. An address, a path, a file name, an account or object number, or the
// name of the film being opened drops the whole message.
func providerWords(err error, film string) string {
	var open115 *sdk.Error
	var worded interface{ ProviderMessage() string }
	text := ""
	switch {
	case err == nil:
	case errors.As(err, &open115):
		text = open115.Message
	case errors.As(err, &worded):
		text = worded.ProviderMessage()
	}
	if !utf8.ValidString(text) {
		return ""
	}
	text = strings.Join(strings.Fields(text), " ")
	if text == "" || utf8.RuneCountInString(text) > 80 || providerPrivate.MatchString(text) ||
		strings.ContainsFunc(text, func(r rune) bool { return !unicode.IsPrint(r) }) {
		return ""
	}
	lower := strings.ToLower(text)
	for _, name := range []string{film, strings.TrimSuffix(film, path.Ext(film))} {
		if name = strings.ToLower(strings.TrimSpace(name)); name != "" && strings.Contains(lower, name) {
			return ""
		}
	}
	return text
}

// Slashes and markup, mail addresses, host and file names, and numbers long enough to identify something.
var providerPrivate = regexp.MustCompile(`[/\\<>{}@]|[\pL\pN]\.[A-Za-z]|[0-9]{5,}|[0-9A-Fa-f]{12,}`)

// unreachedOrigin: the provider's download server could not be reached or dropped the
// connection, as opposed to answering with a status or the request being given up.
func unreachedOrigin(err error) bool {
	switch readErrorClass(err) {
	case "dns", "connect", "refused", "unreachable", "reset", "pipe", "eof", "network", "tls":
		return true
	}
	return false
}

// A recovered panic still answers 500, now labelled for the client's report.
func recoverStream(c *gin.Context, _ any) {
	markReadFailure(c, "panic", nil)
	c.AbortWithStatus(500)
}

// OpenList's own proxy writes its errors without our labels; this marks which path served the read.
func markLegacyStream(c *gin.Context) {
	c.Header("X-Thru3D-Read-Step", "legacy")
	c.Next()
}

func readErrorClass(err error) string {
	var dns *net.DNSError
	var status cloudnet.HttpStatusCodeError
	var timeout net.Error
	var op *net.OpError
	var record tls.RecordHeaderError
	var verify *tls.CertificateVerificationError
	var authority x509.UnknownAuthorityError
	var hostname x509.HostnameError
	var invalid x509.CertificateInvalidError
	switch {
	case err == nil:
		return ""
	case errors.As(err, &dns):
		return "dns"
	case errors.Is(err, context.DeadlineExceeded) || errors.As(err, &timeout) && timeout.Timeout():
		return "timeout"
	case errors.Is(err, context.Canceled):
		return "canceled"
	case errors.As(err, &status):
		return "http"
	case errors.As(err, &record) || errors.As(err, &verify) || errors.As(err, &authority) ||
		errors.As(err, &hostname) || errors.As(err, &invalid) || strings.Contains(err.Error(), "tls: "):
		return "tls"
	case errors.Is(err, syscall.ECONNREFUSED):
		return "refused"
	case errors.Is(err, syscall.ENETUNREACH) || errors.Is(err, syscall.EHOSTUNREACH):
		return "unreachable"
	case errors.As(err, &op) && op.Op == "dial":
		return "connect"
	case errors.Is(err, syscall.ECONNRESET) || errors.Is(err, syscall.ECONNABORTED):
		return "reset"
	case errors.Is(err, syscall.EPIPE):
		return "pipe"
	case errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF):
		return "eof"
	case errors.As(err, &op):
		return "network"
	case errors.Is(err, errs.ObjectNotFound):
		return "not_found"
	case errors.Is(err, errs.StorageNotFound):
		return "storage"
	case errors.Is(err, errNoPlaybackURL) || errors.As(err, new(linkShaped)):
		return "no_url"
	case errors.Is(err, errPlaybackPart):
		return "range"
	}
	if _, ok := providerCode(err); ok {
		return "provider"
	}
	return "other"
}

func readDiagnosticSnapshot() []cloudReadDiagnostic {
	cloudReads.Lock()
	defer cloudReads.Unlock()
	if !cloudReads.enabled {
		return []cloudReadDiagnostic{}
	}
	return append([]cloudReadDiagnostic(nil), cloudReads.items...)
}

func readDiagnosticRoutes(api *gin.Engine) {
	api.GET("/read_diagnostics", func(c *gin.Context) { c.JSON(200, gin.H{"code": 200, "data": readDiagnosticSnapshot()}) })
}
