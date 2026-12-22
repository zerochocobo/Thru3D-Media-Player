package cloudcore

import (
	"bytes"
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"regexp"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/OpenListTeam/OpenList/v4/internal/model"
)

func readTimingLinesLogged() []string {
	var lines []string
	for _, line := range strings.Split(RequestDiagnostics(), "\n") {
		if strings.Contains(line, " cloud_read ") {
			lines = append(lines, line)
		}
	}
	return lines
}

func readTimingField(t *testing.T, line, name string) string {
	t.Helper()
	match := regexp.MustCompile(` ` + name + `=(\S+)`).FindStringSubmatch(line)
	if match == nil {
		t.Fatalf("no %s in %s", name, line)
	}
	return match[1]
}

func TestReadTimingSeparatesTheWaitTheBodyAndARefusal(t *testing.T) {
	payload := bytes.Repeat([]byte("0123456789abcdef"), 1<<16)
	var asked atomic.Int32
	jumped := make(chan struct{})
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch asked.Add(1) {
		case 1: // Slow to answer, then a body in two pieces.
			time.Sleep(150 * time.Millisecond)
			w.Header().Set("Content-Range", fmt.Sprintf("bytes 100-1099/%d", len(payload)))
			w.Header().Set("Content-Length", "1000")
			w.WriteHeader(http.StatusPartialContent)
			_, _ = w.Write(payload[100:600])
			w.(http.Flusher).Flush()
			time.Sleep(120 * time.Millisecond)
			_, _ = w.Write(payload[600:1100])
		case 2:
			w.WriteHeader(http.StatusForbidden)
			_, _ = w.Write([]byte("<Error><Code>AccessDenied</Code><Message>https://secret.example/film</Message></Error>"))
		default: // The player jumps away in the middle of this one.
			w.WriteHeader(http.StatusPartialContent)
			_, _ = w.Write(payload[:4096])
			w.(http.Flusher).Flush()
			close(jumped)
			<-r.Context().Done()
		}
	}))
	defer upstream.Close()
	fixture := &playbackProxyFixture{origin: upstream.URL, driverName: "AliyundriveOpen"}
	file := &model.Object{ID: "9", Name: "film.avi", Size: int64(len(payload)), Modified: time.Unix(0, 0)}
	handler, uri, _ := playbackRecoveryHandler(t, fixture, file)
	ConfigureRequestDiagnostics(true)
	t.Cleanup(func() { ConfigureRequestDiagnostics(false) })
	request := func(ctx context.Context, start int) *httptest.ResponseRecorder {
		r := httptest.NewRequest(http.MethodGet, uri, nil).WithContext(ctx)
		r.Header.Set("User-Agent", "fixture-player")
		r.Header.Set("Range", "bytes="+strconv.Itoa(start)+"-")
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		return w
	}
	if w := request(context.Background(), 100); w.Code != http.StatusPartialContent || !bytes.Equal(w.Body.Bytes(), payload[100:1100]) {
		t.Fatal("timing changed the response", w.Code, w.Body.Len())
	}
	if w := request(context.Background(), 200); w.Code != http.StatusForbidden {
		t.Fatal(w.Code)
	}
	ctx, jump := context.WithCancel(context.Background())
	go func() { <-jumped; jump() }()
	request(ctx, 300)

	lines := readTimingLinesLogged()
	if len(lines) != 3 {
		t.Fatal(RequestDiagnostics())
	}
	number := func(line, name string) int {
		value, err := strconv.Atoi(readTimingField(t, line, name))
		if err != nil {
			t.Fatal(err)
		}
		return value
	}
	first, refused, left := lines[0], lines[1], lines[2]
	if wait := number(first, "wait_ms"); wait < 145 || wait > 1000 {
		t.Error("the server's wait", wait, first)
	}
	if body := number(first, "body_ms"); body < 100 || body > 1000 {
		t.Error("the body", body, first)
	}
	for _, want := range []string{"driver=AliyundriveOpen read=1 start=100 since_last_ms=-1 others=0", "dials=1", "reused=false", "bytes=1000", "status=206 reason=none", "result=complete"} {
		if !strings.Contains(first, want) {
			t.Errorf("missing %q in %s", want, first)
		}
	}
	if !strings.Contains(refused, "status=403 reason=http refusal=AccessDenied result=error") || number(refused, "since_last_ms") < 0 {
		t.Error(refused)
	}
	// The read before was refused with its body read to the end, so its connection was kept.
	if !strings.Contains(left, "reused=true") || !strings.Contains(left, "reason=none refusal=none result=cancelled") {
		t.Error(left)
	}
	if strings.Contains(RequestDiagnostics(), "secret") || strings.Contains(RequestDiagnostics(), "127.0.0.1") {
		t.Error("an address reached the log")
	}

	ConfigureRequestDiagnostics(false)
	jumped = make(chan struct{})
	asked.Store(1)
	if w := request(context.Background(), 200); w.Code != http.StatusForbidden || RequestDiagnostics() != "" {
		t.Error("logged with diagnostics off", w.Code)
	}
}

func TestReadTimingStopsAfterTheOpeningButKeepsRefusals(t *testing.T) {
	payload := bytes.Repeat([]byte("0123456789abcdef"), 16)
	var refuse atomic.Bool
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if refuse.Load() {
			w.WriteHeader(http.StatusForbidden)
			return
		}
		http.ServeContent(w, r, "film.avi", time.Unix(0, 0), bytes.NewReader(payload))
	}))
	defer upstream.Close()
	fixture := &playbackProxyFixture{origin: upstream.URL}
	file := &model.Object{ID: "9", Name: "film.avi", Size: int64(len(payload)), Modified: time.Unix(0, 0)}
	handler, uri, _ := playbackRecoveryHandler(t, fixture, file)
	ConfigureRequestDiagnostics(true)
	t.Cleanup(func() { ConfigureRequestDiagnostics(false) })
	for range readTimingLines + 5 {
		playbackRecoveryRequest(handler, uri)
	}
	if lines := readTimingLinesLogged(); len(lines) != readTimingLines {
		t.Fatal(len(lines))
	}
	refuse.Store(true)
	playbackRecoveryRequest(handler, uri)
	if lines := readTimingLinesLogged(); len(lines) != readTimingLines+1 || !strings.Contains(lines[len(lines)-1], "status=403") {
		t.Fatal(len(lines))
	}
}
