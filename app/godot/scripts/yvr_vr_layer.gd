extends RefCounted
## YVR only: 180 and 360 video on the compositor's sphere layer, at the panel's own resolution.
##
## The YVR 1 runtime refused that layer for the decoder's surface ("Invalid swapchain array index for
## equirect layer (0)") and dropped every whole frame, menus included, so immersive video went to
## the eye buffers: 8K drawn at 1600 a side. The check compares the index with the
## swapchain's array size, which the Android-surface rules leave at 0; asked for as 1 the layer should pass.
## Nobody has seen it on a YVR headset, and 360 pictures on the same layer stood upside down there, so the
## viewer turns it on, with the picture turned over as a second choice. A refusal shows in the engine's own
## log line at once: the video goes back to the eye buffers, and stays there until the viewer asks again.
const PlatformMethods := preload("res://scripts/platform_methods.gd")

const KEY := "yvr_vr_layer"
const STATE_KEY := "yvr_vr_layer_state"
enum { OFF, ON, FLIPPED }
## Refused frames that end the trial, and frames without one that pass it.
const REFUSALS := 3
const ACCEPTED_FRAMES := 300

## Godot has no hook on xrEndFrame's result; it prints one line for each refused frame, which the user
## logs show. Called from whichever thread prints.
class FrameWatch extends Logger:
	const REFUSED := "OpenXR: failed to end frame"
	var _mutex := Mutex.new()
	var _count := 0
	func _log_message(message: String, _error: bool) -> void:
		if not message.begins_with(REFUSED): return
		_mutex.lock(); _count += 1; _mutex.unlock()
	func take() -> int:
		_mutex.lock()
		var count := _count
		_count = 0
		_mutex.unlock()
		return count

var mode := OFF
## "" not tried, "trying" while the first frames are out, then "accepted" or "refused".
var state := ""
var watch: FrameWatch
var _settings: ConfigFile
var _path := ""
var _platform: Object
var _frames := 0
var _refused := 0

static func supported(platform: Object) -> bool:
	return PlatformMethods.yvr_openxr() and PlatformMethods.supports(platform, "set_video_surface_layers")

func configure(settings: ConfigFile, path: String, platform: Object) -> void:
	_settings = settings; _path = path; _platform = platform
	if not supported(platform): return # never anywhere else, whatever a settings file holds
	state = str(settings.get_value("video", STATE_KEY, ""))
	var saved := clampi(int(settings.get_value("video", KEY, OFF)), OFF, FLIPPED)
	# Still "trying": the application ended during the first frames. Do not go there by itself again.
	if state == "trying":
		saved = OFF
		_store(saved, "refused")
		DiagnosticLog.record("yvr_vr_layer", {"result": "ended_while_trying"})
	_set_mode(saved)

## The viewer's choice. Choosing it again after a refusal tries again.
func choose(value: int) -> void:
	if not supported(_platform): return
	_set_mode(clampi(value, OFF, FLIPPED))
	_store(mode, "" if state == "refused" else state)

func on() -> bool: return mode != OFF

func _set_mode(value: int) -> void:
	mode = value
	_frames = 0; _refused = 0
	if on() and watch == null:
		watch = FrameWatch.new()
		OS.add_logger(watch)
	elif not on() and watch != null:
		OS.remove_logger(watch)
		watch = null
	# The surface made for the next video: one array layer, or none as the specification has it.
	_platform.set_video_surface_layers(1 if on() else 0)

func _store(value: int, result: String) -> void:
	state = result
	if _settings == null: return
	_settings.set_value("video", KEY, value)
	_settings.set_value("video", STATE_KEY, state)
	_settings.save(_path)

## Before a frame with the sphere layer is handed over: whether it may be.
func may_submit() -> bool:
	if not on(): return false
	var refused := watch.take()
	if _frames == 0: refused = 0 # lines from before this layer was shown
	_refused += refused
	if _refused >= REFUSALS:
		DiagnosticLog.record("yvr_vr_layer", {"result": "refused", "frames": _frames, "mode": mode})
		_set_mode(OFF)
		_store(OFF, "refused")
		return false
	if _frames == 0 and state != "accepted": _store(mode, "trying")
	_frames += 1
	if _frames % ACCEPTED_FRAMES == 0: _refused = 0 # a stray one is not a refusal
	if state == "trying" and _frames >= ACCEPTED_FRAMES:
		_store(mode, "accepted")
		DiagnosticLog.record("yvr_vr_layer", {"result": "accepted", "mode": mode})
	return true
