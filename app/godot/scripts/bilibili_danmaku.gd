extends Node3D

signal status_changed

const Methods := preload("res://scripts/platform_methods.gd")
const Space := preload("res://scripts/danmaku_space.gd")
const SEGMENT_MS := 360000
const PREFETCH_MS := 20000
const FEED_BUDGET := 40
# Sites stamp comments with whole seconds, so dozens fall due in one frame. They enter behind the viewer
# and can take a few frames; after a seek the view is empty and filling it comes first.
const FEED_US := 1500
const REFILL_US := 4000
const SETTINGS := "danmaku"
const SIDECAR_GRACE := 2.0 # seconds of playing a comment file beside the film gets to be found first
const RING_POSITIONS := ["around", "both", "above", "below"]

var cid := ""
var enabled := false
var mode := 0
var density := 1
var cover_screen := true
var outside_only := false
var ring_position := "around"
var transparency := 0.0
var menu: Node3D
var api := preload("res://scripts/danmaku_api.gd").new()
var eligible := false
var _sidecar := false
var _platform: Object
var _request := 0
var _requested_part := 0
var _segments: Dictionary = {}
var _failed: Dictionary = {}
var _poll_ms := 0
var _status := ""
var _clock := -1.0
var _observed := -1
var _since_observed := 0.0
var _was_running := false
var _hidden := false
var _feed_part := 0
var _feed_index := -1
var _feed_from := 0
var _space := Space.new()
var _report_visible := false
var _played := 0.0
var _parked := "" # the film another session is about to show again

func _init() -> void:
	add_child(api)
	api.loaded.connect(_use_api)
	api.updated.connect(status_changed.emit)
	add_child(_space)
	_space.top_level = true

func _exit_tree() -> void:
	_cancel()

func restore(config: ConfigFile) -> void:
	enabled = bool(config.get_value(SETTINGS, "enabled", false))
	mode = clampi(int(config.get_value(SETTINGS, "mode", 0)), 0, 1)
	density = clampi(int(config.get_value(SETTINGS, "density", 1)), 0, 2)
	cover_screen = bool(config.get_value(SETTINGS, "cover_screen", true))
	outside_only = bool(config.get_value(SETTINGS, "outside_only", false))
	# Older versions used the same switch for ring and rain.
	ring_position = str(config.get_value(SETTINGS, "ring_position", ""))
	if ring_position not in RING_POSITIONS: ring_position = "both" if outside_only else "around"
	transparency = clampf(float(config.get_value(SETTINGS, "transparency", 0.0)), 0.0, 90.0)
	_configure_space()
	_space.set_transparency(transparency)

func _configure_space() -> void:
	var rain_position := "both" if outside_only else "around"
	_space.configure(mode, density, ring_position if mode == Space.RING else rain_position)

func setting(key: String, value: Variant, config: ConfigFile) -> bool:
	if key in ["danmaku_api", "danmaku_api_auto"]:
		var was: bool = api.automatic
		if not (api.configure(value.url, value.on) if key == "danmaku_api" else api.configure(api.address, bool(value))): return false
		# Whoever turns loading on wants to see what it loads.
		if was or not api.automatic or enabled: return true
		key = "danmaku_enabled"
		value = true
	match key:
		"danmaku_enabled":
			enabled = bool(value)
			config.set_value(SETTINGS, "enabled", enabled)
			if not enabled:
				_cancel()
				if api.busy():
					api.cancel()
					api.status = ""
				if api.source.is_empty(): api.attempted = false
			_failed.clear()
			_space.recenter()
		"danmaku_mode":
			mode = clampi(int(value), 0, 1)
			config.set_value(SETTINGS, "mode", mode)
		"danmaku_density":
			density = clampi(int(value), 0, 2)
			config.set_value(SETTINGS, "density", density)
		"danmaku_cover_screen":
			cover_screen = bool(value)
			config.set_value(SETTINGS, "cover_screen", cover_screen)
		"danmaku_outside_only":
			outside_only = bool(value)
			config.set_value(SETTINGS, "outside_only", outside_only)
			# A first edit in rain mode must not change the legacy ring default on restart.
			config.set_value(SETTINGS, "ring_position", ring_position)
		"danmaku_ring_position":
			if str(value) not in RING_POSITIONS or value == ring_position: return false
			ring_position = str(value)
			config.set_value(SETTINGS, "ring_position", ring_position)
		"danmaku_transparency":
			if not is_finite(float(value)): return false
			transparency = clampf(float(value), 0.0, 90.0)
			config.set_value(SETTINGS, "transparency", transparency)
			_space.set_transparency(transparency)
			return true
		_: return false
	# Refill from cached comments at the current time, including on pause.
	_configure_space()
	_reset_timeline()
	return true

func snapshot() -> Dictionary:
	# Outside the picture only means something while a flat picture leaves room around it.
	var video := get_parent()
	var flat: bool = video != null and video.get("geometry") == Space.Geometry.Geometry.FLAT
	return {"available": _platform != null or eligible, "api": eligible, "automatic": api.automatic,
		"revision": api.revision, "phase": api.phase(), "source": api.source, "suggestion": api.suggestion, "similar": api.shows.size(), "api_status": api.status,
		"local": _sidecar and api.source.is_empty(), "enabled": enabled, "mode": mode,
		"density": density, "cover_screen": cover_screen, "outside_only": outside_only,
		"ring_position": ring_position, "outside_available": flat, "status": _status}

## What Settings shows and changes, with or without a film open.
func preferences() -> Dictionary:
	return {"danmaku_enabled": enabled, "danmaku_mode": mode, "danmaku_density": density, "danmaku_cover_screen": cover_screen,
		"danmaku_outside_only": outside_only, "danmaku_ring_position": ring_position, "danmaku_transparency": transparency,
		"danmaku_api_auto": api.automatic, "danmaku_api_host": api.host_of(api.address)}

func open(platform: Object, media_cid: String) -> void:
	if not cid.is_empty() and cid == media_cid and not _parked.is_empty():
		_parked = ""
		return
	close()
	if media_cid.is_empty(): return
	if (Methods.supports(platform, "bilibili_danmaku_fetch")
			and Methods.supports(platform, "bilibili_danmaku_poll")
			and Methods.supports(platform, "bilibili_danmaku_cancel")):
		_platform = platform
		cid = media_cid

## The current MPV host has validated and indexed a sibling XML file.
func open_sidecar(platform: Object) -> void:
	if not _sidecar and cid.is_empty() and Methods.supports(platform, "mpv_danmaku_segment"):
		_sidecar = true
		api.prefer_local()
		if api.source.is_empty(): _reset_timeline()
		_platform = platform

func open_api(video: Node) -> void:
	if eligible and _parked == video.local_uri:
		_parked = ""
		return
	var scheme: String = video.local_uri.get_slice("://", 0)
	var page: bool = scheme in ["http", "https", "webvideo"]
	if not page and scheme not in ["file", "content", "usb", "smb", "cloud", "medialib", "dlna", "externalvideo"]: return
	eligible = true
	_played = 0.0
	var film: Dictionary = video.subtitle_search.describe()
	# What an app or a page calls a film is not its file's name.
	film.titled = page or scheme == "externalvideo"
	api.begin(film, video.local_uri, page, bool(video._bookmark_metadata.get("private_window", false)))

func _use_api(parts: Dictionary) -> void:
	_report_visible = OS.is_debug_build() and not parts.is_empty()
	_segments = parts
	_space.ink(parts.values())
	_failed.clear()
	_status = ""
	_reset_timeline()

## The same film is about to open again, for another picture mode or after a fault. Its comments, the choice made for it
## and a request on its way stay; only what belongs to the session goes.
func park(uri: String) -> void:
	_parked = uri
	_reset_timeline()
	_failed.clear()
	_played = 0.0
	if cid.is_empty():
		# The next session names the comment file beside the film again.
		_sidecar = false
		_platform = null

func close() -> void:
	_parked = ""
	api.reset()
	_report_visible = false
	eligible = false
	_sidecar = false
	_cancel()
	cid = ""
	_platform = null
	_space.drop_ink()
	_segments.clear()
	_failed.clear()
	_space.recenter()
	_reset_timeline()
	_status = ""

func recenter() -> void:
	_space.recenter()
	_reset_timeline()

func suspend() -> void:
	_space.hide_labels()

func _cancel() -> void:
	if _request > 0 and is_instance_valid(_platform): _platform.bilibili_danmaku_cancel(_request)
	_request = 0

func _reset_timeline() -> void:
	_space.clear()
	_clock = -1.0
	_observed = -1
	_feed_part = 0

func tick(video: Node3D, delta: float) -> void:
	if not enabled or (not _platform and not eligible): return
	if video.browser_screen_owned or video.media.state in ["failed", "ended", "closed"]:
		_space.hide_labels()
		return
	var seeking: bool = video.control.pending or video.control.in_flight != 0
	var playable: bool = video.media.frame_counter > 0 and not video._waiting_first and not seeking
	var observed: int = video.control.observed_position_ms
	var position: int = video.control.target_ms if seeking else observed
	if eligible:
		api.duration = video.control.duration_ms
		if not api.source.is_empty():
			observed -= api.offset * 1000
			position -= api.offset * 1000
		else:
			if playable and video.media.state == "playing" and not video.disc.menu_session:
				_played += delta
				if api.automatic and not api.attempted and not api.discreet and not api.excerpt and not api.vague:
					if _sidecar and not api.has_selection(): api.attempted = true
					elif _sidecar or _played >= SIDECAR_GRACE or not Methods.supports(video.platform, "mpv_danmaku_segment"): api.match_video()
			if not _sidecar: return
	if api.source.is_empty():
		_fetch(maxi(position, 0), video.control.duration_ms, video.media.session_id)
	if not playable:
		_reset_timeline()
		return
	var details: Dictionary = video.media.playback.get("details", {})
	var running: bool = video.requested_play and video.media.state == "playing" and details.get("paused_for_cache", "no") != "yes"
	# The confirmed position arrives in uneven steps (frame claims or state reports).
	# Extrapolate it between updates and let a free-running clock follow it gently.
	if observed != _observed or (running and not _was_running):
		_observed = observed
		_since_observed = 0.0
	elif running:
		_since_observed = minf(_since_observed + delta * 1000.0, 400.0)
	_was_running = running
	var predicted: float = float(observed) + (_since_observed * video.playback_speed if running else 0.0)
	if _clock < 0 or absf(predicted - _clock) > 1500.0:
		_space.clear()
		_clock = predicted
		_restart_feed()
	elif running:
		var step: float = delta * 1000.0 * video.playback_speed
		_clock += step + clampf((predicted - _clock) * 0.05, -step * 0.2, step * 0.2)
	if not _space.prepare(video, menu, cover_screen, delta):
		_space.hide_labels()
		_hidden = true
		return
	if _hidden:
		_hidden = false
		_space.clear()
		_restart_feed()
	_feed()
	_space.advance(_clock)
	if _report_visible and _space.has_visible_comment():
		_report_visible = false
		print("[DanmakuAPI] visible position_ms=", int(_clock), " active=", _space.active_count())

## Start from comments that are already part way through their path.
func _restart_feed() -> void:
	_feed_from = maxi(0, int(_clock - _space.lead_ms()))
	_feed_part = floori(float(_feed_from) / SEGMENT_MS) + 1
	_feed_index = -1

## Hand comments to the layout ahead of their timestamp, in time order and with a
## bounded amount of text layout per frame.
func _feed() -> void:
	if _space.inking(): return
	var started := Time.get_ticks_usec()
	var horizon := int(_clock + _space.lead_ms())
	var budget := FEED_BUDGET
	while budget > 0 and _feed_part > 0:
		if _failed.has(_feed_part):
			if _feed_part * SEGMENT_MS > horizon: return
			_feed_part += 1
			_feed_index = 0
			continue
		var items: Array = _segments.get(_feed_part, [])
		if not _segments.has(_feed_part): return
		if _feed_index < 0: _feed_index = _lower_bound(items, _feed_from)
		if _feed_index >= items.size():
			if _feed_part * SEGMENT_MS > horizon: return
			_feed_part += 1
			_feed_index = 0
			continue
		var item: Array = items[_feed_index]
		if int(item[0]) > horizon: return
		_feed_index += 1
		budget -= 1
		_space.feed(item, _clock)
		if Time.get_ticks_usec() - started >= (REFILL_US if int(item[0]) < _clock else FEED_US): return

func _store_segment(segment: int, reply: String) -> void:
	var packet: Variant = JSON.parse_string(reply)
	if packet is Dictionary and packet.get("items") is Array:
		_segments[segment] = packet.items
		_space.ink([packet.items])
	else: _failed[segment] = true

func _fetch(position: int, duration: int, session: int) -> void:
	var part := floori(float(position) / SEGMENT_MS) + 1
	var following := part + 1 if position % SEGMENT_MS >= SEGMENT_MS - PREFETCH_MS and duration > part * SEGMENT_MS else part
	for segment: int in _segments.keys():
		if segment < part - 1 or segment > following: _segments.erase(segment)
	for segment: int in _failed.keys():
		if segment < part - 1 or segment > following: _failed.erase(segment)
	if cid.is_empty():
		# After seeking just over a boundary, the layout starts with comments still in flight.
		var first := part - 1 if part > 1 and position % SEGMENT_MS < _space.lead_ms() else part
		for segment in range(first, following + 1):
			if _segments.has(segment) or _failed.has(segment): continue
			_store_segment(segment, _platform.mpv_danmaku_segment(session, segment))
	else:
		_fetch_online(part, following)
	var status := ""
	if _failed.has(part): status = "Danmaku unavailable"
	elif not _segments.has(part): status = "Loading danmaku…"
	elif _segments[part].is_empty(): status = "No danmaku in this segment"
	if status != _status:
		_status = status
		status_changed.emit()

func _fetch_online(part: int, following: int) -> void:
	if _request > 0 and (_requested_part < part or _requested_part > following
			or (_requested_part != part and not _segments.has(part) and not _failed.has(part))):
		_cancel()
	var now := Time.get_ticks_msec()
	if _request > 0 and now >= _poll_ms:
		_poll_ms = now + 80
		var reply := str(_platform.bilibili_danmaku_poll(_request))
		if not reply.is_empty():
			_request = 0
			_store_segment(_requested_part, reply)
	if _request == 0:
		for segment in range(part, following + 1):
			if _segments.has(segment) or _failed.has(segment): continue
			_requested_part = segment
			_request = _platform.bilibili_danmaku_fetch(cid, segment)
			if _request == 0: _failed[segment] = true
			break

static func _lower_bound(items: Array, time: int) -> int:
	var left := 0
	var right := items.size()
	while left < right:
		var middle := (left + right) >> 1
		if int(items[middle][0]) < time: left = middle + 1
		else: right = middle
	return left
