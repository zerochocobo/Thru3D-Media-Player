extends RefCounted
## One source frame forward or back on a paused video. Forward, the decoder just goes on to the
## next frame. Back, it has to start from the keyframe before: a precise seek to the shown frame's
## time less one frame, so a film with few keyframes takes longer.
const SeekPolicy := preload("res://scripts/seek_policy.gd")
const FALLBACK_FPS := 30.0
const MAX_SCALE := 32
var video: Node
var from_us := 0
var steps := 0
## A source with uneven frames may have nothing one average frame back: look further.
var scale := 1
var sequence := -1
## The film's last report. A landed seek starts a new processing session whose own first report is
## a quarter second away; the next press must not wait for it.
var _report_uri := ""
var _report := {}

func _init(owner: Node) -> void:
	video = owner

static func frame_us(report: Dictionary) -> float:
	var text := str(report.get("container_fps", ""))
	var fps := text.to_float() if text.is_valid_float() else 0.0
	return 1000000.0 / (fps if is_finite(fps) and fps >= 1.0 and fps <= 240.0 else FALLBACK_FPS)

func seeking() -> bool:
	return video.control.pending or video.control.in_flight > 0

func details() -> Dictionary:
	var now: Dictionary = video.media.playback.get("details", {})
	if now.has("seekable"): _report_uri = video.local_uri; _report = now
	return _report if _report_uri == video.local_uri else {}

func seekable() -> bool:
	var report := details()
	return video.media.accepts(video.media.session_id) and video.media.state not in ["failed", "closed"] and video.control.duration_ms > 0 \
		and report.get("seekable", "") == "yes" and report.get("partially_seekable", "no") != "yes"

func available() -> bool:
	if video.vr_passthrough.active() or not video.cast_allows("seek") or not seekable() or video.mode_transition.active() \
		or video.disc.menu_session or bool(video.narration.clone_state.get("opened", false)): return false
	return seeking() or (not video._waiting_first and shown_us() >= 0)

## The frame on show, by its own timestamp.
func shown_us() -> int:
	var pair: Dictionary = video.media.last_pair
	if int(pair.get("session_id", -1)) != video.media.session_id or not pair.get("source_pts_verified", false): return -1
	return int(pair.get("pts_us", -1))

func step(direction: int) -> bool:
	if direction == 0 or not available(): return false
	direction = signi(direction)
	if video.reverse.active: video.reverse.stop(false) # the step then counts from the picture on show
	var shown := shown_us()
	if not seeking():
		if direction < 0 and shown <= 0 or direction > 0 and video.media.state == "ended": return false
	if video.requested_play: video.pause_playback()
	if not seeking():
		if direction > 0 and video.next_source_frame():
			clear()
			return true
		from_us = shown; steps = direction; scale = 1
	elif sequence == video.control.sequence: steps += direction # presses while the frame is still on its way add up
	else: from_us = video.control.target_ms * 1000; steps = direction; scale = 1
	return _seek()

func _target_us() -> float:
	return maxf(0.0, from_us + steps * scale * frame_us(details()))

func _seek() -> bool:
	sequence = video.control.sequence + 1 # seek_absolute emits before it returns
	if video.seek_absolute(int(_target_us() / 1000.0), SeekPolicy.EXACT): return true
	clear()
	return false

## A frame came on show. A step back that found the same frame again looks further back.
func presented(pts_us: int) -> void:
	if steps >= 0 or sequence != video.control.sequence or seeking() or video.requested_play: return
	if pts_us < from_us - frame_us(details()) * 0.25 or _target_us() <= 0.0 or scale >= MAX_SCALE: return
	scale *= 2
	_retry.call_deferred(sequence)

func _retry(request: int) -> void:
	if request == sequence and request == video.control.sequence and steps < 0 and not seeking() and not video.requested_play and available(): _seek()

func clear() -> void:
	steps = 0; scale = 1; sequence = -1
