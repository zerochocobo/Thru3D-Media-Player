extends RefCounted
## Playback windows for exported diagnostics. A window closes every WINDOW_MS, or when the menu, display
## path or display policy changes, or on a seek, so undisturbed playback can be told from the rest:
## clean windows have menu "", seeks 0 and mixed false. Drop counts are increments within the window.

# Isolate the JSON encoder from live media, XR and user settings. The task
# only sees data copied from one frame. Every started task is joined, also
# when a new report, a privacy change or teardown overtakes it.
class RefreshEncoder:
	var task := -1
	var text := ""
	var capture_us := 0
	var encode_us := 0

	func start(report: Dictionary) -> bool:
		task = WorkerThreadPool.add_task(_encode.bind(report.duplicate(true)), false, "Playback report JSON")
		return task >= 0

	func _encode(copy: Dictionary) -> void:
		var start_us := Time.get_ticks_usec() if OS.is_debug_build() else 0
		text = JSON.stringify(copy, "\t")
		if OS.is_debug_build(): encode_us = Time.get_ticks_usec() - start_us

	func ready() -> bool:
		return WorkerThreadPool.is_task_completed(task)

	func finish() -> void:
		WorkerThreadPool.wait_for_task_completion(task)
		task = -1

# The large snapshot reads the live scene on the main thread. Keep ordinary
# playback progress in these ten-second windows. Only refresh the full
# snapshot on a transition or after thirty seconds of unchanged playback.
const STEADY_REPORT_MS := 30000

static func playing_state(video: Variant, background: String) -> Array:
	if not video or video.media.state != "playing": return []
	# Keep only scalar fields. A new session or a seek deserves a report,
	# a new frame number or playback timestamp does not.
	return [video.media.session_id, video.control.sequence, video.server_playback.seek_serial,
		video.requested_play, video.playback_speed, video.video_layer_shown, video.alpha_requested,
		video.depth_requested, video.geometry, video.stereo_sbs, video.stereo_half, video.viewing_eye, background]

static func report_due(previous: Array, current: Array, age_ms: int) -> bool:
	return current.is_empty() or current != previous or age_ms >= STEADY_REPORT_MS

const WINDOW_MS := 10000
## Changes inside a shorter window join it and mark it mixed: held seeks must not flood the log.
const MIN_WINDOW_MS := 2000
const STATE_KEYS := ["path", "view", "menu", "menu_layers", "refresh", "cap", "performance", "foveation", "relief", "render_scale", "render_fraction", "inference", "picture"]
const COUNTERS := ["decoder_drops", "vo_drops", "vo_late", "menu_layer_repaints", "menu_redraws", "menu_redraw_us", "menu_values_us", "copy_failed"]
## The layer copy's last size and cost (picture quality mode): what each video frame cost on the GPU.
const LATEST_KEYS := ["copy_out", "copy_gpu_ms", "copy_draw_ms", "copy_window", "copy_deep"]
## Counts already collected by libmpv, the bridge and its post-draw callback in Release.
const EYE_COUNTERS := ["rendered", "published", "acquired", "captured_frames", "unique_post_draw_frames",
	"skipped", "producer_copy_deferred", "superseded_decoder_images", "decoder_recycle_waits", "copy_fence_waits",
	"producer_render_us", "producer_slow_renders"]

static func eye_sample(status: Dictionary, pair: Dictionary) -> Dictionary:
	var session := int(pair.get("session_id", 0))
	if session <= 0 or int(status.get("session_id", 0)) != session or status.get("layer", true): return {}
	var epoch := int(pair.get("source_epoch", 0))
	if epoch <= 0 or int(status.get("last_source_epoch", 0)) != epoch or not status.has("published"): return {}
	for key in ["source_width", "source_height", "width", "height"]:
		if int(pair.get(key, 0)) <= 0: return {}
	var sample := {"session": session, "epoch": epoch,
		"external": pair.get("color_target", "") == "external",
		"source": "%dx%d" % [int(pair.source_width), int(pair.source_height)],
		"output": "%dx%d" % [int(pair.width), int(pair.height)],
		"levels": (pair.get("color_level_ids", []) as Array).size()}
	for key in EYE_COUNTERS:
		if status.has(key): sample[key] = int(status[key])
	return sample

## YVR software MV-HEVC delivers a stereo pair through the texture producer even on path L.
## These are wall times: publication includes decoding and rendering, mpv can wait for the
## playback clock in render, and the layer measurement includes acquiring/releasing its image.
static func spatial_sample(status: Dictionary, pair: Dictionary, copies: int, copy_us: int) -> Dictionary:
	var sample := eye_sample(status, pair)
	if sample.is_empty(): return {}
	sample["copies"] = copies
	sample["copy_us"] = copy_us
	var startup: Dictionary = status.get("startup_native", {})
	var loaded := int(startup.get("file_loaded_us", -1))
	var first := int(startup.get("first_published_us", -1))
	if loaded >= 0 and first >= loaded: sample["first_pair_ms"] = roundi((first - loaded) / 1000.0)
	return sample

static func _spatial_window(first: Dictionary, last: Dictionary, seconds: float) -> Dictionary:
	if first.is_empty() or last.is_empty(): return {}
	for key in ["session", "epoch", "source", "output"]:
		if first[key] != last[key]: return {}
	var delta := {}
	for key in ["published", "rendered", "producer_render_us", "producer_slow_renders", "copies", "copy_us"]:
		if not first.has(key) or not last.has(key) or last[key] < first[key]: return {}
		delta[key] = last[key] - first[key]
	var result := {"output": last.output, "pairs": delta.published, "slow_renders": delta.producer_slow_renders,
		"layer_copies": delta.copies}
	if last.has("first_pair_ms"): result["first_pair_ms"] = last.first_pair_ms
	if delta.published > 0: result["pair_interval_ms"] = snappedf(1000.0 * seconds / delta.published, 0.1)
	if delta.rendered > 0: result["render_ms"] = snappedf(delta.producer_render_us / (1000.0 * delta.rendered), 0.1)
	if delta.copies > 0: result["layer_copy_ms"] = snappedf(delta.copy_us / (1000.0 * delta.copies), 0.1)
	return result

## AI cut-out (RVM): masks the model finished, newer frames that replaced a waiting one, the smoothed
## frame -> mask delay (the layer's own capture -> shown delay when the video is on the layer) and
## inference time. Absent while no cut-out runs.
static func mask_sample(status: Dictionary) -> Dictionary:
	if not status.has("rvm_masks"): return {}
	var lag := float(status.get("rvm_lag_ms_avg", 0.0))
	for key in ["layer_copy", "layer_fanout"]:
		var layer: Variant = status.get(key)
		if layer is Dictionary and float(layer.get("mask_latency_ms", 0.0)) > 0.0: lag = float(layer.mask_latency_ms)
	return {"rvm_masks": int(status.rvm_masks), "rvm_replaced": int(status.get("rvm_pending_replaced", 0)),
		"mask_lag_ms": lag, "rvm_ms": float(status.get("rvm_process_ms_avg", 0.0))}

var _start_ms := -1
var _latest_ms := -1
var _start := {}
var _latest := {}
var _state := {}
var _seeks := 0
var _mixed := false
var _cache_ticks := 0
var _since_seek_ms := -1
var _seek_serial := -1
var _last_seek_ms := -1

## One call per sample, with an empty sample while not playing. Returns the event details of a closed window, or {}.
func tick(now_ms: int, sample: Dictionary) -> Dictionary:
	if sample.is_empty():
		# Counts end at the last playing sample, so the window does too: ending it at the stop
		# divided one second of frames by two (Space Pro 30 fps "under the menu" was a pause).
		var closed := _finish(_latest_ms) if _start_ms >= 0 and now_ms - _start_ms >= MIN_WINDOW_MS and _latest_ms > _start_ms else {}
		_start_ms = -1
		return closed
	var serial := int(sample.get("seek_serial", 0))
	var seek := _seek_serial >= 0 and serial != _seek_serial
	_seek_serial = serial
	if seek: _last_seek_ms = now_ms
	if _start_ms < 0:
		_begin(now_ms, sample, seek)
		return {}
	_latest = sample
	_latest_ms = now_ms
	if sample.get("cache", false): _cache_ticks += 1
	var state := _state_of(sample)
	var changed := seek or state != _state
	var elapsed := now_ms - _start_ms
	if changed and elapsed < MIN_WINDOW_MS:
		_mixed = true
		_state = state
		if seek: _seeks += 1
		return {}
	if not changed and elapsed < WINDOW_MS: return {}
	var event := _finish(now_ms)
	_begin(now_ms, sample, seek)
	return event

func _state_of(sample: Dictionary) -> Dictionary:
	var state := {}
	for key in STATE_KEYS: state[key] = sample.get(key)
	return state

func _begin(now_ms: int, sample: Dictionary, seek: bool) -> void:
	_start_ms = now_ms
	_latest_ms = now_ms
	_start = sample
	_latest = sample
	_state = _state_of(sample)
	_seeks = 1 if seek else 0
	_mixed = false
	_cache_ticks = 0
	_since_seek_ms = now_ms - _last_seek_ms if _last_seek_ms >= 0 else -1

func _finish(now_ms: int) -> Dictionary:
	var seconds := maxf(0.001, (now_ms - _start_ms) / 1000.0)
	var event := _state.duplicate()
	event["window_ms"] = now_ms - _start_ms
	# Counters restart with a new file: a negative step counts as none.
	for key in COUNTERS: event[key] = maxi(0, int(_latest.get(key, 0)) - int(_start.get(key, 0)))
	# A seek jumps the estimated frame number, so the rate is only known without one.
	var frames := int(_latest.get("frames", 0)) - int(_start.get("frames", 0))
	event["video_fps"] = snappedf(frames / seconds, 0.1) if _seeks == 0 and frames >= 0 else -1.0
	event["xr_fps"] = snappedf((int(_latest.get("xr_frames", 0)) - int(_start.get("xr_frames", 0))) / seconds, 0.1)
	if _latest.has("copy_drawn"):
		event["copy_fps"] = snappedf(maxi(0, int(_latest.copy_drawn) - int(_start.get("copy_drawn", 0))) / seconds, 0.1)
		for key in LATEST_KEYS: event[key] = _latest.get(key)
	if _latest.has("rvm_masks"):
		# A new model (another file, a reopen) restarts the counts: a negative step counts as none.
		if _start.has("rvm_masks"):
			event["mask_fps"] = snappedf(maxi(0, int(_latest.rvm_masks) - int(_start.rvm_masks)) / seconds, 0.1)
			event["mask_replaced"] = maxi(0, int(_latest.get("rvm_replaced", 0)) - int(_start.get("rvm_replaced", 0)))
		event["mask_lag_ms"] = roundi(float(_latest.get("mask_lag_ms", 0.0)))
		event["rvm_ms"] = snappedf(float(_latest.get("rvm_ms", 0.0)), 0.1)
	event["container_fps"] = _latest.get("container_fps", "")
	event["avsync"] = _latest.get("avsync", "")
	# "codec / mediacodec" or "codec / no" (software), and whether late pictures were skipped or shown
	# (AXN2FPZT fell behind its sound, and nothing told which decoder was too slow).
	event["decoder"] = _latest.get("decoder", "")
	event["framedrop"] = _latest.get("framedrop", "")
	event["cache_ticks"] = _cache_ticks
	event["seeks"] = _seeks
	event["since_seek_ms"] = _since_seek_ms
	event["mixed"] = _mixed
	if _start.has("yvr_spatial") and _latest.has("yvr_spatial") and not _mixed and _seeks == 0 \
			and _start.path == _latest.path and _start.seek_serial == _latest.seek_serial:
		var spatial := _spatial_window(_start.yvr_spatial, _latest.yvr_spatial, seconds)
		if not spatial.is_empty(): event["yvr_spatial"] = spatial
	var first: Dictionary = _start.get("eye", {})
	var last: Dictionary = _latest.get("eye", {})
	if not first.is_empty() and not last.is_empty() and _seeks == 0 and not _mixed and _state.path != "L":
		var eye := {}
		for key in ["session", "epoch", "external", "source", "output"]:
			if first[key] != last[key]: return event
		for key in EYE_COUNTERS:
			if first.has(key) and last.has(key) and last[key] >= first[key]:
				eye[key] = int(last[key]) - int(first[key])
		for key in ["external", "source", "output"]: eye[key] = last[key]
		eye["levels"] = last.get("levels", 0)
		event["eye_output"] = eye
	return event
