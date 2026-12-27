extends RefCounted
## What a network source delivered while a video played, next to how the headset is attached to the
## network (user request 2026-12-10: people call cloud drives, SMB and DLNA slow, and nobody can
## tell the drive's limit from the Wi-Fi). The info page shows it live; the diagnostic log gets one
## "playback_network" record every few minutes and at the end, so a sent log says which stretch was
## slow. Rates, counts and the Wi-Fi band only: no title, address or network name.
const I18n := preload("res://scripts/i18n.gd")
const Loading := preload("res://scripts/media_loading.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const Channel := preload("res://scripts/distribution_channel.gd")

const SAMPLE_MS := 1000
## The Wi-Fi reading is a system call; the link changes slowly.
const LINK_MS := 10000
const REPORT_MS := 300000
## A source that has delivered for less than this says nothing yet.
const REPORT_MIN_SAMPLES := 5
const PROXY_PEAK_SAMPLES := 10
## From the farthest from the source to the closest; a file only ever moves to a closer one.
const METERS := ["player", "proxy", "source"]

var kind := ""
var samples := 0
## Seconds the source was being asked for data. mpv stops reading once its buffer is full, and those
## seconds say nothing about how fast the source is; seconds it asked and got nothing do.
var reading := 0
var total := 0.0
var peak := 0.0
var last := -1.0
var buffered := -1.0
var starved := 0
var stalls := 0
var bitrate := 0.0
var link := {}
## Whether mpv itself has stopped reading (demuxer-cache-idle): 1 yes, 0 no, -1 not reported.
var idle := -1
## Where the rate comes from: "source" counts the drive's bytes where they arrive on the headset
## (cloud drives read through the cloud core); "proxy" is the player's own proxy counting what it
## hands on (data held in memory ahead of it arrives in bursts, so its fastest rate is taken over
## PROXY_PEAK_SAMPLES seconds); "player" is mpv's input rate. A file stays with the closest one it
## has had: a second without that reading is a gap, not another meter's number.
var meter := "player"
## Samples that came with a rate; without any, the record says how long, not how fast.
var rated := 0
## How mpv asked the proxy for this file (user report 2026-12-12: twice the bitrate delivered, buffer still
## empty): the proxy's latest request and jump counts, the container mpv found and the MP4 interleave check's
## conclusion. Counts and format names only.
var requests := {}
var file_format := ""
var interleave := ""
var _starving := false
var _origin_bytes := -1.0
var _counted_ms := 0
var _window: Array[float] = []
## The best rate kept up for SHORTFALL_SECONDS on end.
var steady := 0.0
var _steady: Array[float] = []
var _sample_ms := 0
var _link_ms := 0
var _report_ms := 0
var _reported := -1

## "smb", "dlna", "cloud", "server", "http", "web" (a stream taken over from a web page), "app" (a link another app sent) for a network source; "" for a file on the headset.
static func kind_of(uri: String, location: Dictionary) -> String:
	var placed := str(location.get("type", ""))
	if placed in ["smb", "dlna", "cloud", "server"]: return placed
	var scheme := uri.get_slice(":", 0).to_lower() if uri.contains("://") else ""
	match scheme:
		"smb": return "smb"
		"cloud": return "cloud"
		"medialib": return "server"
		"dlna": return "dlna"
		"http", "https", "ftp", "sftp", "webdav", "dav", "davs": return "http"
		"webvideo": return "web"
		"externalvideo": return "app" # XFSTEWBB: "about 3 MB/s", and the log had no rate to check it with
	return ""

func begin(uri: String, location: Dictionary) -> void:
	finish()
	kind = kind_of(uri, location)
	samples = 0; reading = 0; total = 0.0; peak = 0.0; last = -1.0; buffered = -1.0
	starved = 0; stalls = 0; bitrate = 0.0; _starving = false; idle = -1; meter = "player"
	rated = 0; _origin_bytes = -1.0; _counted_ms = 0; _window.clear()
	requests = {}; file_format = ""; interleave = ""
	_steady.clear(); steady = 0.0
	_sample_ms = 0; _report_ms = 0; _reported = -1
	# The link is kept across files; a new file asks again at its first sample.
	_link_ms = 0

func active() -> bool:
	return not kind.is_empty()

## Once a frame while a video is open. details: the playback snapshot's details; playing: the user
## wants it playing and it has not reached its end (a paused video's full buffer is not a slow
## source); origin: returns what the player's proxy knows ({"bytes", "rate", "waiting", "source_bytes"},
## any missing).
func step(now_ms: int, details: Dictionary, playing: bool, duration_ms: int, platform: Object, origin: Callable = Callable()) -> void:
	if kind.is_empty() or now_ms < _sample_ms: return
	_sample_ms = now_ms + SAMPLE_MS
	if now_ms >= _link_ms:
		_link_ms = now_ms + LINK_MS
		link = read_link(platform)
	var size := _number(details.get("file_size"))
	if size > 0 and duration_ms > 500: bitrate = size * 8000.0 / duration_ms
	var cached := str(details.get("cache_duration", ""))
	buffered = cached.to_float() if cached.is_valid_float() and is_finite(cached.to_float()) else -1.0
	var stopped := str(details.get("cache_idle", ""))
	idle = 1 if stopped in ["yes", "true"] else (0 if stopped in ["no", "false"] else -1)
	var proxy: Variant = origin.call() if origin.is_valid() else {}
	if not proxy is Dictionary: proxy = {}
	var format := str(details.get("file_format", ""))
	if not format.is_empty(): file_format = format.left(48)
	var asked: Variant = proxy.get("requests")
	if asked is Dictionary and not asked.is_empty(): requests = asked.duplicate()
	if proxy.has("interleave"): interleave = str(proxy.interleave).left(48)
	var counted := _number(proxy.get("bytes", -1.0)) if proxy.has("bytes") and proxy.has("rate") else -1.0
	var sent := _number(proxy.get("source_bytes", -1.0)) if proxy.has("source_bytes") else -1.0
	var best := "source" if sent >= 0 else ("proxy" if counted >= 0 else "player")
	if METERS.find(best) > METERS.find(meter):
		# A closer count arrived: what the other one said until now belongs to another measure.
		meter = best; reading = 0; total = 0.0; peak = 0.0; rated = 0; _window.clear(); _origin_bytes = -1.0
		_steady.clear(); steady = 0.0
	# Bytes per second over this sample, or -1 for no reading.
	var got := -1.0
	if meter == "source":
		var elapsed := (now_ms - _counted_ms) / 1000.0
		if sent >= 0 and _origin_bytes >= 0 and sent >= _origin_bytes and elapsed >= 0.5 and elapsed <= 3.0: got = (sent - _origin_bytes) / elapsed
		last = got
		_origin_bytes = sent; _counted_ms = now_ms
	elif meter == "proxy":
		last = maxf(0.0, _number(proxy.get("rate", -1.0))) if counted >= 0 else -1.0
		if counted >= 0 and _origin_bytes >= 0 and counted >= _origin_bytes: got = counted - _origin_bytes
		elif counted >= 0: got = last
		_origin_bytes = counted
	else:
		var rate := str(details.get("cache_speed", ""))
		last = maxf(0.0, rate.to_float()) if rate.is_valid_float() and is_finite(rate.to_float()) else -1.0
		got = last
	if not playing:
		_starving = false; _window.clear(); _steady.clear()
		return
	samples += 1
	# Waiting for data counts whether or not a rate came with it.
	var waiting := str(details.get("paused_for_cache", "no")) in ["yes", "true"]
	if waiting:
		starved += 1
		if not _starving: stalls += 1
	_starving = waiting
	if got >= 0: _count(got, waiting or bool(proxy.get("waiting", false)) or (meter == "player" and idle == 0))
	if _report_ms == 0: _report_ms = now_ms + REPORT_MS
	elif now_ms >= _report_ms:
		_report_ms = now_ms + REPORT_MS
		report(false)

func _count(got: float, asked: bool) -> void:
	rated += 1
	# A second with no data counts against the source when playback was waiting for it, when the
	# proxy had a request out with no answer yet, or when mpv says it was still reading. Seconds
	# nobody asked are left out, and so are zeros whose reason is unknown (a decoder library that
	# does not report the idle state; the proxy reading ahead of mpv on its own schedule).
	if got > 0 or asked:
		reading += 1; total += got
		_steady.append(got)
		if _steady.size() > SHORTFALL_SECONDS: _steady.pop_front()
		if _steady.size() == SHORTFALL_SECONDS:
			var kept := 0.0
			for value in _steady: kept += value
			steady = maxf(steady, kept / SHORTFALL_SECONDS)
		if meter == "proxy":
			_window.append(got)
			if _window.size() > PROXY_PEAK_SAMPLES: _window.pop_front()
			if _window.size() == PROXY_PEAK_SAMPLES:
				var sum := 0.0
				for value in _window: sum += value
				peak = maxf(peak, sum / PROXY_PEAK_SAMPLES)
		else: peak = maxf(peak, got)

func finish() -> void:
	if not kind.is_empty(): report(true)
	kind = ""

## Bytes per second over the seconds the source was asked; 0 before any.
func mean() -> float:
	return total / reading if reading > 0 else 0.0

## {"kind", "read", "need"} in bytes per second when this source never came near the speed the file plays
## at (60-140 KB/s for 1.4-2 MB/s), else {}. A file read in many jumps
## (an index spread along it) spends its time asking, which is not the source's rate.
## "Near" is held for SHORTFALL_SECONDS: a drive hands over its first second or two far faster (TAXAGXGP:
## 4.6 MB/s once, then 0.6 for a film that needs 2.5, and the panel said only that reading timed out).
const SHORTFALL_SECONDS := 5
const SHORTFALL_JUMPS := 6
func shortfall() -> Dictionary:
	if kind.is_empty() or bitrate <= 0 or reading < SHORTFALL_SECONDS or total <= 0: return {}
	if _number(requests.get("forward_jumps", 0)) + _number(requests.get("back_jumps", 0)) > SHORTFALL_JUMPS: return {}
	var need := bitrate / 8.0
	if mean() >= need * 0.5 or (steady if steady > 0 else peak) >= need: return {}
	return {"kind": kind, "read": roundi(mean()), "need": roundi(need)}

func summary(final: bool) -> Dictionary:
	var result := {"kind": kind, "final": final, "seconds": samples, "rated_seconds": rated, "reading_seconds": reading,
		"starved_seconds": starved, "stalls": stalls, "meter": meter, "link": link}
	# No reading at all is "not measured", which is not a speed of zero.
	if rated > 0: result["mean_bytes_per_second"] = roundi(mean())
	if peak > 0: result["peak_bytes_per_second"] = roundi(peak)
	if bitrate > 0: result["file_bits_per_second"] = roundi(bitrate)
	if not file_format.is_empty(): result["format"] = file_format
	if not interleave.is_empty(): result["interleave"] = interleave
	if not requests.is_empty():
		var counts := {}
		for key in requests: counts[str(key)] = roundi(_number(requests[key]))
		result["requests"] = counts
	return result

func report(final: bool) -> void:
	if samples < REPORT_MIN_SAMPLES or samples == _reported: return
	_reported = samples
	DiagnosticLog.record("playback_network", summary(final))

## What the info page reads: {} for a file on the headset.
func snapshot() -> Dictionary:
	if kind.is_empty(): return {}
	return {"kind": kind, "read": last, "peak": peak, "mean": mean(), "buffered": buffered, "idle": idle == 1, "link": link}

static func read_link(platform: Object) -> Dictionary:
	if platform == null or not PlatformMethods.supports(platform, "network_link"): return {}
	var json := JSON.new() # parse_string would log an error for a reply that is not JSON
	if json.parse(str(platform.network_link())) != OK: return {}
	return json.data if json.data is Dictionary else {}

static func _number(value: Variant) -> float:
	if value is int or value is float: return float(value)
	if value is String and value.is_valid_float(): return value.to_float()
	return 0.0

# ---- Text -------------------------------------------------------------------------------------

## "25.6 Mbps (3.2 MB/s)": megabits first, to read against the file's bitrate; "" for nothing known.
static func rate_text(bytes_per_second: float) -> String:
	if bytes_per_second < 0 or not is_finite(bytes_per_second): return ""
	var bits := bytes_per_second * 8.0
	var mega := "%.1f Mbps" % (bits / 1000000.0) if bits >= 1000000.0 else "%d kbps" % roundi(bits / 1000.0)
	var bytes := "%.1f MB/s" % (bytes_per_second / 1000000.0) if bytes_per_second >= 1000000.0 else "%d KB/s" % roundi(bytes_per_second / 1000.0)
	return I18n.t("%s (%s)") % [mega, bytes]

## The info page's live rows: "read", "peak", "buffered", "wifi".
static func text(network: Dictionary, key: String) -> String:
	match key:
		"read":
			var read := _number(network.get("read", -1.0))
			# Only when mpv says it stopped reading: a source that went silent also reads zero
			# while seconds of buffer remain.
			if read == 0.0 and network.get("idle") is bool and network.idle: return I18n.t("Paused, buffer full")
			return rate_text(read)
		"peak":
			var fastest := _number(network.get("peak", 0.0))
			return rate_text(fastest) if fastest > 0 else ""
		"buffered":
			var seconds := _number(network.get("buffered", -1.0))
			return "%d s" % roundi(seconds) if seconds >= 0 else ""
		"wifi": return link_text(network.get("link", {}) if network.get("link") is Dictionary else {})
	return ""

## "5 GHz · receive 866 Mbps · -52 dBm", "Wired", or "" when the system says nothing. The receive
## rate is the one playback uses; the transmit rate stands in, unlabelled, on systems without it.
static func link_text(link: Dictionary) -> String:
	match str(link.get("transport", "")):
		"ethernet": return I18n.t("Wired")
		"wifi":
			var parts := PackedStringArray()
			var band := str(link.get("band", ""))
			if band in ["2.4", "5", "6"]: parts.append(band + " GHz")
			var receive := int(_number(link.get("rx_mbps", 0)))
			var transmit := int(_number(link.get("tx_mbps", 0)))
			if receive > 0: parts.append(I18n.t("receive %d Mbps") % receive)
			elif transmit > 0: parts.append("%d Mbps" % transmit)
			if link.has("rssi_dbm"): parts.append("%d dBm" % int(_number(link.rssi_dbm)))
			return " · ".join(parts)
	return ""

## Where "Test internet speed" goes: speedtest.cn for Simplified Chinese and always in PICO's China
## store build (which shows Chinese sites only), speedtest.net for everyone else.
static func speed_test_url(language: String, channel: String = "") -> String:
	if channel.is_empty(): channel = Channel.current()
	return "https://www.speedtest.cn/" if language == "zh" or channel == "pico_cn_store" else "https://www.speedtest.net/"
