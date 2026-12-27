extends SceneTree
## What a network source delivered while a video played (network_stats.gd): which sources count,
## the sampling, the log record, the info page's rows and where "Test internet speed" goes.
const Stats := preload("res://scripts/network_stats.gd")
const Page := preload("res://scripts/media_info_page.gd")
const I18n := preload("res://scripts/i18n.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
var checks := 0
var failures: Array[String] = []

class Link extends RefCounted:
	var calls := 0
	var reply := "{\"transport\":\"wifi\",\"band\":\"5\",\"frequency_mhz\":5180,\"tx_mbps\":866,\"rssi_dbm\":-52}"
	func has_java_method(name: String) -> bool: return name == "network_link"
	func network_link() -> String:
		calls += 1
		return reply

## The least of a platform the player's own open and close need.
class Host extends RefCounted:
	var next_id := 10
	var origin := -1.0
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri: String, _start: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool, _depth: bool = false, _top_bottom: bool = false, _exact: bool = false) -> int:
		next_id += 1
		return next_id
	func close_mpv_video(_id: int) -> void: pass
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func get_mpv_loading_status(_id: int) -> String:
		return JSON.stringify({"remote": true, "phase": "reading", "read": {"origin_waiting": 1}} if origin < 0 else {"remote": true, "phase": "reading", "bytes": 4096, "bytes_per_second": origin, "read": {"origin_waiting": 0, "origin_reading": 1 if body_stalled else 0, "origin_received_bytes": 123456}})
	var body_stalled := false
	var holds: Array = []
	func set_mpv_read_hold(id: int, hold: bool) -> bool:
		holds.append([id, hold])
		return true

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: call_deferred("run")

func events() -> Array:
	var found: Array = []
	if not FileAccess.file_exists(DiagnosticLog.path): return found
	for line in FileAccess.get_file_as_string(DiagnosticLog.path).split("\n", false):
		var entry: Variant = JSON.parse_string(line)
		if entry is Dictionary and entry.get("event") == "playback_network": found.append(entry.details)
	return found

func run() -> void:
	I18n.use("en")
	DiagnosticLog.path = "user://test_network_stats/events.jsonl"; DiagnosticLog.rotated_path = "user://test_network_stats/events.1.jsonl"
	if FileAccess.file_exists(DiagnosticLog.path): DirAccess.remove_absolute(ProjectSettings.globalize_path(DiagnosticLog.path))

	check(Stats.kind_of("smb://nas/share/a.mkv", {}) == "smb" and Stats.kind_of("cloud://1/a.mkv", {}) == "cloud"
		and Stats.kind_of("medialib://1/2", {}) == "server" and Stats.kind_of("https://host/a.mp4", {}) == "http", "Network sources by address")
	check(Stats.kind_of("http://192.168.1.2:8200/a.mp4", {"type": "dlna", "server_id": "x"}) == "dlna", "A DLNA file is known by where it was browsed")
	check(Stats.kind_of("file:///sdcard/a.mp4", {"type": "local", "path": "/sdcard"}) == "" and Stats.kind_of("/sdcard/a.mp4", {}) == ""
		and Stats.kind_of("content://x", {}) == "" and Stats.kind_of("usb://1/a", {}) == "", "Files on the headset are not network sources")

	var link := Link.new()
	var local := Stats.new()
	local.begin("file:///sdcard/a.mp4", {})
	local.step(1000, {"cache_speed": "5000000"}, true, 60000, link)
	check(not local.active() and local.snapshot().is_empty() and link.calls == 0, "A local file measures nothing and asks nothing")

	var stats := Stats.new()
	stats.begin("smb://nas/share/a.mkv", {})
	var now := 1000
	# 1 GB over 1000 s: 8 Mbps. Six seconds reading at 2 MB/s, then the buffer is full.
	for second in 6:
		stats.step(now, {"cache_speed": "2000000", "cache_duration": "3.5", "file_size": "1000000000", "paused_for_cache": "no"}, true, 1000000, link); now += 1000
	stats.step(now - 500, {"cache_speed": "4000000"}, true, 1000000, link)
	check(stats.samples == 6, "At most one sample a second")
	stats.step(now, {"cache_speed": "4000000", "cache_duration": "12"}, true, 1000000, link); now += 1000
	for second in 3:
		stats.step(now, {"cache_speed": "0", "cache_duration": "20", "paused_for_cache": "no", "cache_idle": "yes"}, true, 1000000, link); now += 1000
	check(stats.samples == 10 and stats.reading == 7 and is_equal_approx(stats.mean(), 16000000.0 / 7) and stats.peak == 4000000.0, "A full buffer's idle seconds do not lower the source's speed")
	check(link.calls == 1 and stats.link.get("band") == "5", "The Wi-Fi link is not read at every sample")
	var shown := stats.snapshot()
	check(Stats.text(shown, "read") == "Paused, buffer full" and Stats.text(shown, "peak") == "32.0 Mbps (4.0 MB/s)" and Stats.text(shown, "buffered") == "20 s"
		and Stats.text(shown, "wifi") == "5 GHz · 866 Mbps · -52 dBm", "Info rows")
	# Starved twice, three seconds in all.
	for waiting in ["yes", "yes", "no", "yes"]:
		stats.step(now, {"cache_speed": "300000", "cache_duration": "0", "paused_for_cache": waiting}, true, 1000000, link); now += 1000
	check(stats.starved == 3 and stats.stalls == 2, "Seconds spent waiting for data, and how many times")
	check(link.calls == 2, "The Wi-Fi link is read again after ten seconds")
	check(Stats.text(stats.snapshot(), "read") == "2.4 Mbps (300 KB/s)", "A slow source in both units")
	var paused := stats.samples
	stats.step(now, {"cache_speed": "0", "cache_duration": "20"}, false, 1000000, link); now += 1000
	check(stats.samples == paused, "A paused video is not sampled")
	stats.step(now, {"cache_speed": "nan"}, true, 1000000, link); now += 1000
	stats.step(now, {}, true, 1000000, link); now += 1000
	check(stats.samples == paused + 2 and stats.reading == 11 and Stats.text(stats.snapshot(), "read") == "", "A missing or odd reading counts as time, not as speed")
	check(events().is_empty(), "Nothing is logged before the first interval")
	stats.step(now + Stats.REPORT_MS, {"cache_speed": "1000000"}, true, 1000000, link)
	var logged := events()
	check(logged.size() == 1 and logged[0].kind == "smb" and logged[0].final == false and int(logged[0].seconds) == stats.samples
		and int(logged[0].peak_bytes_per_second) == 4000000 and int(logged[0].file_bits_per_second) == 8000000
		and int(logged[0].starved_seconds) == 3 and int(logged[0].stalls) == 2 and logged[0].link.get("transport") == "wifi", "The interval record")
	check(not JSON.stringify(logged[0]).contains("nas") and not JSON.stringify(logged[0]).contains("a.mkv"), "The record names no host or file")
	stats.finish(); stats.finish()
	logged = events()
	check(logged.size() == 1 and not stats.active(), "Nothing new since the last record: the end adds none")
	stats.begin("cloud://1/b.mp4", {})
	for second in 3: stats.step(second * 1000 + 1, {"cache_speed": "1000000"}, true, 0, link)
	stats.finish()
	check(events().size() == 1, "A few seconds of playback say nothing and are not logged")
	stats.begin("cloud://1/b.mp4", {})
	for second in 8: stats.step(second * 1000 + 1, {"cache_speed": "1000000"}, true, 0, link)
	stats.begin("cloud://1/c.mp4", {})
	logged = events()
	check(logged.size() == 2 and logged[1].kind == "cloud" and logged[1].final == true and not logged[1].has("file_bits_per_second"), "Opening the next file closes the last one's record")

	# A source that goes silent while the player still asks: the zeros count, and it is not "buffer full".
	var silent := Stats.new()
	silent.begin("smb://nas/share/a.mkv", {})
	for second in 10:
		silent.step(second * 1000 + 1, {"cache_speed": "2000000" if second == 0 else "0", "cache_duration": "7", "cache_idle": "no"}, true, 0, link)
	check(silent.reading == 10 and is_equal_approx(silent.mean(), 200000.0), "Seconds the player asked and got nothing lower the average")
	check(Stats.text(silent.snapshot(), "read") == "0 kbps (0 KB/s)" and Stats.text({"read": 0.0, "buffered": 7.0}, "read") == "0 kbps (0 KB/s)", "A silent source with buffer left is not called a full buffer")
	silent.step(20001, {"paused_for_cache": "yes"}, true, 0, link)
	silent.step(21001, {"paused_for_cache": "yes", "cache_speed": "0"}, true, 0, link)
	check(silent.starved == 2 and silent.stalls == 1 and silent.reading == 11, "Waiting for data counts without a rate, and a zero while waiting counts against the source")
	check(events().size() == 2, "Nothing is written until asked")
	silent.report(false); silent.report(false)
	logged = events()
	check(logged.size() == 3 and logged[2].final == false and int(logged[2].starved_seconds) == 2 and logged[2].meter == "player" and int(logged[2].rated_seconds) == 11, "Sending a log writes what was measured so far, once")
	silent.finish()
	check(events().size() == 3, "The end adds nothing after that")

	# A cloud drive behind the player's proxy: what the proxy handed on, not mpv's input rate.
	var drive := Stats.new()
	drive.begin("cloud://1/a.mkv", {})
	drive.step(1, {"cache_speed": "9000000", "cache_idle": "no"}, true, 0, link, func(): return {})
	check(drive.meter == "player" and drive.peak == 9000000.0, "Before the proxy's count arrives the player's rate stands in")
	var sent := 0.0
	for second in 12:
		# One second holds an 8 MB burst the drive's reader had in memory; the rest come at 0.5 MB/s.
		sent += 8000000.0 if second == 5 else 500000.0
		var total_sent := sent
		drive.step(second * 1000 + 1001, {"cache_speed": "9000000", "cache_idle": "no"}, true, 0, link, func(): return {"bytes": total_sent, "rate": 500000.0})
	check(drive.meter == "proxy" and drive.reading == 12 and is_equal_approx(drive.total, 13500000.0), "The proxy's byte count replaces the cached input rate, starting over")
	check(is_equal_approx(drive.peak, 1250000.0) and Stats.text(drive.snapshot(), "read") == "4.0 Mbps (500 KB/s)", "A burst out of memory is spread over ten seconds, not taken as the drive's speed")
	drive.step(14001, {"cache_speed": "9000000"}, true, 0, link, func(): return {})
	drive.step(15001, {"cache_speed": "9000000"}, true, 0, link, func(): return {"bytes": sent + 500000.0, "rate": 500000.0})
	check(drive.meter == "proxy" and is_equal_approx(drive.peak, 1250000.0) and drive.rated == 13 and drive.summary(false).meter == "proxy", "A second without the proxy's reading is a gap; mpv's rate does not become the proxy's peak")
	# How mpv asks the proxy, the container and the MP4 interleave check go into the record.
	var asked := Stats.new()
	asked.begin("medialib://1/a", {"type": "server"})
	for second in 6:
		asked.step(second * 1000 + 1, {"cache_speed": "1000000", "file_format": "mov,mp4,m4a,3gp,3g2,mj2"}, true, 0, link,
			func(): return {"bytes": 1000000.0 * (second + 1), "rate": 1000000.0, "interleave": "noninterleaved_tracks",
				"requests": {"requests": 40.0 + second, "back_jumps": 12.0, "back_bytes": 30000000.0}})
	var asked_record := asked.summary(false)
	check(asked_record.format == "mov,mp4,m4a,3gp,3g2,mj2" and asked_record.interleave == "noninterleaved_tracks"
		and int(asked_record.requests.requests) == 45 and int(asked_record.requests.back_jumps) == 12 and int(asked_record.requests.back_bytes) == 30000000,
		"The record says how mpv asked the proxy for the file, its container and the interleave check")
	asked.samples = 0 # Keeps this file out of the record counts checked below.
	asked.begin("medialib://1/b", {"type": "server"})
	check(not asked.summary(false).has("requests") and not asked.summary(false).has("format"), "The next file starts without them")
	# The proxy asked the drive and waits for an answer while buffered video keeps playing.
	var slow := Stats.new()
	slow.begin("cloud://1/a.mkv", {})
	for second in 10:
		slow.step(second * 1000 + 1, {"cache_idle": "yes", "paused_for_cache": "no"}, true, 0, link, func(): return {"bytes": 2000000.0, "rate": 2000000.0 if second == 0 else 0.0, "waiting": second > 0})
	check(slow.reading == 10 and is_equal_approx(slow.mean(), 200000.0) and slow.starved == 0, "Seconds the proxy waited on the drive count in the average")
	for second in 3:
		slow.step(second * 1000 + 10001, {"cache_idle": "yes"}, true, 0, link, func(): return {"bytes": 2000000.0, "rate": 0.0, "waiting": false})
	check(slow.reading == 10 and slow.rated == 13, "Seconds nobody asked the drive do not")
	# The cloud core counts the drive's bytes where they arrive: parts held in memory do not hide them.
	var core := Stats.new()
	core.begin("cloud://1/a.mkv", {})
	core.step(1, {"cache_speed": "9000000"}, true, 0, link, func(): return {"bytes": 100.0, "rate": 8000000.0})
	check(core.meter == "proxy", "Until the drive's own count arrives the proxy's stands in")
	for second in 6:
		# The proxy hands over 8 MB at once in one second; the drive keeps sending 0.5 MB/s.
		var from_drive := 1000000.0 + second * 500000.0
		core.step(second * 1000 + 1001, {}, true, 0, link, func(): return {"bytes": 8000000.0 if second > 2 else 0.0, "rate": 8000000.0 if second == 3 else 0.0, "source_bytes": from_drive})
	check(core.meter == "source" and core.reading == 5 and is_equal_approx(core.peak, 500000.0) and is_equal_approx(core.mean(), 500000.0)
		and Stats.text(core.snapshot(), "read") == "4.0 Mbps (500 KB/s)", "The drive's own count gives its speed second by second")
	core.step(7001, {}, true, 0, link, func(): return {"bytes": 8000000.0, "rate": 0.0, "source_bytes": 3500000.0, "waiting": true})
	check(core.reading == 6 and is_equal_approx(core.mean(), 5.0 / 6.0 * 500000.0), "A second the drive sent nothing while asked counts")
	core.step(8001, {"cache_speed": "9000000"}, true, 0, link, func(): return {"bytes": 9000000.0, "rate": 9000000.0})
	core.step(9001, {}, true, 0, link, func(): return {"source_bytes": 100.0})
	core.step(10001, {}, true, 0, link, func(): return {"source_bytes": 400100.0})
	check(core.meter == "source" and core.rated == 7 and is_equal_approx(core.peak, 500000.0) and is_equal_approx(core.last, 400000.0), "A missing or restarted count is a gap, never the proxy's number")
	core.step(20001, {}, true, 0, link, func(): return {"source_bytes": 90000000.0})
	check(core.rated == 7 and core.last < 0, "Bytes over an unknown stretch of time give no rate")
	slow.kind = ""; drive.kind = ""; core.kind = ""

	# Never a reading: how long, not "zero".
	var blind := Stats.new()
	blind.begin("smb://nas/share/a.mkv", {})
	for second in 6: blind.step(second * 1000 + 1, {"paused_for_cache": "yes"}, true, 0, link)
	var unmeasured := blind.summary(false)
	check(int(unmeasured.seconds) == 6 and int(unmeasured.starved_seconds) == 6 and int(unmeasured.rated_seconds) == 0
		and not unmeasured.has("mean_bytes_per_second") and not unmeasured.has("peak_bytes_per_second"), "No reading is not a speed of zero")
	blind.step(6001 + Stats.REPORT_MS, {"paused_for_cache": "yes"}, true, 0, link)
	check(events().size() == 4, "The interval record is still written without a rate")
	blind.kind = ""
	check(Stats.kind_of("webvideo://capture/12", {}) == "web", "A stream taken over from a web page is a network source")
	check(Stats.kind_of("externalvideo://1b2c/video", {}) == "app", "So is a link another app sent (XFSTEWBB)")
	check(Stats.link_text({"transport": "wifi", "band": "5", "tx_mbps": 866, "rx_mbps": 72, "rssi_dbm": -60}) == "5 GHz · receive 72 Mbps · -60 dBm", "The receive rate is the one shown, and it is named")

	# Through the player's own open and close: the measurement belongs to the new file.
	var video := Video.new(); root.add_child(video); video.set_process(false)
	var host := Host.new(); video.platform = host
	video.open_local("smb://nas/share/a.mkv", "a.mkv", 0, false)
	check(video.network.active() and video.network.kind == "smb", "Opening a network video starts its measurement")
	video.open_local("cloud://1/b.mkv", "b.mkv", 0, false)
	check(video.network.active() and video.network.kind == "cloud", "Opening the next one moves it to that file")
	host.origin = 750000.0
	check(video._network_origin() == {"rate": 750000.0, "bytes": 4096.0, "waiting": false, "source_bytes": 123456.0}, "The proxy's count and wait state are read from the loading status")
	host.body_stalled = true
	check(video._network_origin().get("waiting") == true, "A reader waiting on a stopped body counts as waiting on the drive")
	host.body_stalled = false
	host.origin = -1.0
	check(video._network_origin() == {"waiting": true}, "No counter: only whether a request is waiting")
	# The film reached its end and stays on its last frame.
	video.media.begin(host.next_id); video.media.state = "playing"; video.requested_play = true
	video.network._sample_ms = 0
	video._poll_network(Time.get_ticks_msec())
	var counted: int = video.network.samples
	video.media.state = "ended"; video.network._sample_ms = 0
	video._poll_network(Time.get_ticks_msec())
	check(counted == 1 and video.network.samples == 1, "A film that has ended is no longer timed")
	video.media.state = "playing"; video.network._sample_ms = 0
	video._poll_network(Time.get_ticks_msec())
	check(video.network.samples == 2, "Playing it again resumes")
	# The speed test: pause and stop reading ahead until playback resumes.
	video.pause_for_speed_test()
	check(not video.requested_play and host.holds == [[video.media.session_id, true]], "The speed test pauses the video and holds its reading")
	video._poll_network(Time.get_ticks_msec())
	check(host.holds.size() == 1, "The hold stays while paused")
	video.requested_play = true
	video._poll_network(Time.get_ticks_msec())
	check(host.holds == [[video.media.session_id, true], [video.media.session_id, false]], "Resuming playback releases it")
	video.set_process(false)
	video.open_local("file:///sdcard/Movies/c.mp4", "c.mp4", 0, false)
	check(not video.network.active(), "A file on the headset measures nothing")
	video.open_local("smb://nas/share/a.mkv", "a.mkv", 0, false)
	video.close_video()
	check(not video.network.active(), "Closing the video ends the measurement")
	video.queue_free()

	check(Stats.rate_text(-1) == "" and Stats.rate_text(NAN) == "" and Stats.rate_text(0) == "0 kbps (0 KB/s)", "Rates: unknown is empty, zero is zero")
	check(Stats.link_text({"transport": "ethernet"}) == "Wired" and Stats.link_text({"transport": "none"}) == "" and Stats.link_text({}) == ""
		and Stats.link_text({"transport": "wifi", "band": "2.4"}) == "2.4 GHz" and Stats.link_text({"transport": "wifi", "band": "9", "tx_mbps": "x"}) == "", "Link text keeps only what is known")
	check(Stats.read_link(null).is_empty() and Stats.read_link(RefCounted.new()).is_empty(), "No platform, no link")
	link.reply = "not json"
	check(Stats.read_link(link).is_empty(), "An unreadable link reply is empty")

	check(Stats.speed_test_url("zh", "standard") == "https://www.speedtest.cn/" and Stats.speed_test_url("zh_Hant", "standard") == "https://www.speedtest.net/"
		and Stats.speed_test_url("en", "standard") == "https://www.speedtest.net/" and Stats.speed_test_url("ja", "quest_store") == "https://www.speedtest.net/", "Simplified Chinese tests on speedtest.cn, everyone else on speedtest.net")
	check(Stats.speed_test_url("en", "pico_cn_store") == "https://www.speedtest.cn/", "PICO's China store build only opens the Chinese site")

	# The info page: a Network card for network sources only, with live rows.
	var state := {"title": "a.mkv", "source_uri": "smb://nas/share/a.mkv", "duration_ms": 1000000, "position_ms": 1000,
		"media_details": {"file_size": "1000000000", "video_stream": {"codec": "hevc", "width": 3840, "height": 2160}},
		"network": {"kind": "smb", "read": 2000000.0, "peak": 4000000.0, "mean": 3000000.0, "buffered": 3.4, "link": {"transport": "wifi", "band": "2.4", "tx_mbps": 72, "rssi_dbm": -71}}}
	var page := Page.video_page(state)
	var card := {}
	for side in ["left", "right"]:
		for item in page[side]:
			if item.title == "Network": card = item
	var found := {}
	for row in card.get("rows", []): found[row[0]] = [row[1], row[2]]
	check(found.get("Read speed") == ["16.0 Mbps (2.0 MB/s)", "read"] and found.get("Fastest so far") == ["32.0 Mbps (4.0 MB/s)", "peak"]
		and found.get("Buffered") == ["3 s", "buffered"] and found.get("Wi-Fi") == ["2.4 GHz · 72 Mbps · -71 dBm", "wifi"], "The Network card")
	check(Page.live_text(state, "read") == "16.0 Mbps (2.0 MB/s)" and Page.live_text(state, "position") == "0:01 / 16:40", "Live rows by key")
	var faster := state.duplicate(true); faster.network.read = 9000000.0
	check(Page.page_key(page) == Page.page_key(Page.video_page(faster)), "A changing speed does not draw the page again")
	var wired := state.duplicate(true); wired.network.link = {}
	check(Page.page_key(page) != Page.page_key(Page.video_page(wired)), "A row that appears or goes does")
	var offline := state.duplicate(true); offline.erase("network")
	check(not Page.page_key(Page.video_page(offline)).contains("Network"), "A file on the headset has no Network card")
	var odd := state.duplicate(true); odd.network = {"kind": "smb", "read": "x", "peak": null, "buffered": [], "link": "wifi"}
	check(Page.video_page(odd).size() == 4, "Odd values only leave rows out")
	I18n.use("zh")
	check(Stats.text({"read": 0.0, "buffered": 20.0, "idle": true}, "read") == "缓冲已满，暂停读取" and Stats.link_text({"transport": "ethernet"}) == "有线网络", "Simplified Chinese")
	for language in I18n.translated_ids():
		I18n.use(language)
		for key in ["Network", "Read speed", "Fastest so far", "Buffered", "Paused, buffer full", "Wired", "receive %d Mbps", "Test internet speed", preload("res://scripts/library_menu.gd").SPEED_TEST_TIP]:
			check(I18n.t(key) != key, "%s: %s" % [language, key.left(24)])
	I18n.use("en")

	# A source far below the film's own rate is measured, not guessed.
	var crawl := Stats.new()
	crawl.begin("cloud://1/film.ts", {})
	check(crawl.shortfall().is_empty(), "Nothing is said before any reading")
	now = 1000
	for second in 4:
		crawl.step(now, {"cache_speed": "100000", "cache_idle": "no", "file_size": "1352530000"}, true, 1000000, link); now += 1000
	check(crawl.shortfall().is_empty(), "Four seconds are too few")
	crawl.step(now, {"cache_speed": "100000", "cache_idle": "no"}, true, 1000000, link); now += 1000
	check(crawl.shortfall() == {"kind": "cloud", "read": 100000, "need": 1352530}, "Both speeds, %s" % crawl.shortfall())
	crawl.requests = {"forward_jumps": 9.0, "back_jumps": 9.0}
	check(crawl.shortfall().is_empty(), "A file read in jumps (an AVI index) says nothing about the drive's rate")
	crawl.requests = {"forward_jumps": 1, "back_jumps": 1}
	crawl.step(now, {"cache_speed": "4600000"}, true, 1000000, link); now += 1000
	for second in 14:
		crawl.step(now, {"cache_speed": "100000", "cache_idle": "no"}, true, 1000000, link); now += 1000
	check(crawl.peak == 4600000.0 and crawl.shortfall() == {"kind": "cloud", "read": 325000, "need": 1352530}, "TAXAGXGP: one fast second does not make the drive fast enough, %s" % crawl.shortfall())
	for second in 5:
		crawl.step(now, {"cache_speed": "1500000"}, true, 1000000, link); now += 1000
	check(crawl.mean() < 676265.0 and crawl.shortfall().is_empty(), "Five seconds on end at the film's rate show the drive can do it")
	crawl.begin("cloud://1/film.ts", {})
	check(crawl.steady == 0.0, "The next film starts over")
	stats = Stats.new()
	stats.begin("file:///sdcard/a.mp4", {})
	check(stats.shortfall().is_empty(), "A file on the headset has no source to blame")
	for language in I18n.translated_ids():
		I18n.use(language)
		for key in ["The cloud drive is sending only about %s; this video needs about %s.", "Data is arriving at only about %s; this video needs about %s."]:
			check(I18n.t(key) != key and I18n.t(key).count("%s") == 2, "%s: %s" % [language, key.left(24)])
	I18n.use("en")

	print("Network stats: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("  FAIL ", failure)
	quit(1 if not failures.is_empty() else 0)
