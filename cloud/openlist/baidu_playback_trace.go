package cloudcore

import (
	"cmp"
	"fmt"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const baiduReadHeader = "X-Thru3D-Baidu-Read"

// Only the numeric ranges and anonymous playback and request IDs may enter the log.
type baiduProxyRange struct {
	fields                       string
	started, first, last, sample time.Time
	bytes, sampleBytes, linkMs   int64
	writeTime                    time.Duration
	parts, partsPeak             int
	partsFallback                string
}

func beginBaiduProxyRange(r *http.Request, driverName, traceID string) *baiduProxyRange {
	if driverName != "BaiduNetdisk" || r.Method != http.MethodGet || traceID == "" {
		return nil
	}
	cloudTrace.Lock()
	enabled := cloudTrace.enabled
	cloudTrace.Unlock()
	if !enabled {
		return nil
	}
	playbackID, requestID, ok := strings.Cut(traceID, ".")
	playback, e1 := strconv.ParseUint(playbackID, 10, 64)
	request, e2 := strconv.ParseUint(requestID, 10, 64)
	if !ok || e1 != nil || e2 != nil || playback == 0 || request == 0 {
		return nil
	}
	start, end := baiduByteRange(strings.TrimPrefix(r.Header.Get("Range"), "bytes="))
	now := time.Now()
	trace := &baiduProxyRange{
		fields:  fmt.Sprintf("baidu_read layer=origin playback=%d range=%d start=%d end=%d", playback, request, start, end),
		started: now,
		last:    now,
		sample:  now,
		linkMs:  -1,
	}
	trace.record(fmt.Sprintf("stage=open reopen=%t", request > 1))
	return trace
}

func baiduByteRange(value string) (int64, int64) {
	start, end, ok := strings.Cut(value, "-")
	first, err := strconv.ParseInt(start, 10, 64)
	if !ok || err != nil || first < 0 {
		return -1, -1
	}
	last, err := strconv.ParseInt(end, 10, 64)
	if err != nil || last < first {
		return first, -1
	}
	return first, last
}

func (trace *baiduProxyRange) firstBody(at time.Time) {
	if trace.first.IsZero() {
		trace.first = at
		trace.record(fmt.Sprintf("stage=first_byte first_byte_ms=%d", at.Sub(trace.started).Milliseconds()))
	}
}

func (trace *baiduProxyRange) bodyWrite(start time.Time, n int) {
	now := time.Now()
	trace.writeTime += now.Sub(start)
	if n <= 0 {
		return
	}
	trace.bytes += int64(n)
	trace.last = now
	if elapsed := now.Sub(trace.sample); elapsed >= 5*time.Second {
		trace.record(fmt.Sprintf("stage=progress bytes=%d interval_ms=%d interval_bytes_per_sec=%d", trace.bytes,
			elapsed.Milliseconds(), baiduBytesPerSecond(trace.bytes-trace.sampleBytes, elapsed)))
		trace.sample, trace.sampleBytes = now, trace.bytes
	}
}

func (trace *baiduProxyRange) finish(status int, headers http.Header, result string) {
	responseStart, responseEnd := int64(-1), int64(-1)
	if span, ok := strings.CutPrefix(headers.Get("Content-Range"), "bytes "); ok {
		span, _, _ = strings.Cut(span, "/")
		responseStart, responseEnd = baiduByteRange(span)
	} else if length, err := strconv.ParseInt(headers.Get("Content-Length"), 10, 64); status == http.StatusOK && err == nil && length > 0 {
		responseStart, responseEnd = 0, length-1
	}
	firstMs := int64(-1)
	if !trace.first.IsZero() {
		firstMs = trace.first.Sub(trace.started).Milliseconds()
	}
	detail := fmt.Sprintf("stage=end result=%s status=%d response_start=%d response_end=%d bytes=%d link_ms=%d first_byte_ms=%d elapsed_ms=%d bytes_per_sec=%d write_ms=%d",
		result, status, responseStart, responseEnd, trace.bytes, trace.linkMs, firstMs, time.Since(trace.started).Milliseconds(),
		baiduBytesPerSecond(trace.bytes, trace.last.Sub(trace.started)), trace.writeTime.Milliseconds())
	if trace.parts > 0 {
		detail += fmt.Sprintf(" parts=%d peak=%d fallback=%s", trace.parts, trace.partsPeak, cmp.Or(trace.partsFallback, "none"))
	}
	trace.record(detail)
}

func baiduBytesPerSecond(bytes int64, elapsed time.Duration) int64 {
	if elapsed <= 0 {
		return 0
	}
	return int64(float64(bytes) / elapsed.Seconds())
}

func (trace *baiduProxyRange) record(detail string) {
	cloudTrace.Lock()
	if !cloudTrace.enabled {
		cloudTrace.Unlock()
		return
	}
	line := time.Now().UTC().Format(time.RFC3339Nano) + " " + trace.fields + " " + detail
	sink := appendCloudTraceLocked(line)
	cloudTrace.Unlock()
	if sink != nil {
		sink.Record(line)
	}
}
