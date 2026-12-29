extends RefCounted
## Plays the film backwards (native/mpv/reverse). To the rest of the player it is a film paused on a picture that
## moves back: MPV stands still, with its sound and subtitles, and an ordinary precise seek to the picture on show
## brings it back. Nothing here runs while a film plays forward.
const I18n := preload("res://scripts/i18n.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const SeekPolicy := preload("res://scripts/seek_policy.gd")
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const Privacy := preload("res://scripts/file_mode_memory.gd").Privacy
const TITLE := "Reverse playback"
const FAILED_NOTICE := "This video cannot be played in reverse"
const ELSEWHERE := "For files on this headset or an SMB share only"
const EFFECTS := "Turn off 2D to 3D, AI portrait passthrough, live captions and narration first"
const OTHERWISE := "Unavailable for this video"
const OVERSIZED := "Unavailable for video larger than 8192×4320"
enum Phase { OFF, STARTING, SHOWING, BEGINNING, FAILED }
enum Command { START = 1, PLAY = 2, SEEK = 3 }
const STATE_FIELDS := 10
const READY_FIELD := 9
const FAULT_READ := 5
const POLL_MS := 50
## A seek is taken up on MPV's own thread: before that the state still tells of the picture before it.
const LANDING_MS := 60
const NOTICE_MS := 3500
## A slow share: this long without a new picture, the status line says why.
const WAIT_MS := 1500
## The headset shows nothing for a picture stamped 0, so a film left at its beginning stands on the second one.
const FIRST_MS := 10

var video: Node
var active := false
## Only while a key is held: letting go goes back to what the film was doing.
var held := false
var playing := false
var phase := Phase.OFF
var position_ms := 0
var notice_until := 0
var _notice := ""
## On the compositor's layer. In the eye buffers the pictures come one by one, each with its own time.
var _layer := false
var _uri := ""
var _session := 0
var _resume := false
var _next_poll := 0
var _landing_at := 0
var _from_ms := 0
var _began_ms := 0
var _failed_uri := ""
var _state := PackedInt32Array()
var _shown := 0
var _shown_at := 0

func _init(owner: Node) -> void:
	video = owner

## Why the film on show cannot be played backwards; empty when it can.
func reason() -> String:
	if not PlatformMethods.supports(video.platform, "mpv_reverse") or not video.media.accepts(video.media.session_id) \
		or video.media.frame_counter <= 0 or video.media.state in ["failed", "closed"]: return OTHERWISE
	if not _own_file(): return ELSEWHERE
	if video.oversized_source(): return OVERSIZED
	if _effects(): return EFFECTS
	if _failed_uri == video.local_uri or video.vr_passthrough.active() \
		or not video.frame_step.seekable(): return OTHERWISE
	if active: return ""
	var state: Variant = video.platform.mpv_reverse_state(video.media.session_id)
	return "" if state is PackedInt32Array and state.size() >= STATE_FIELDS and state[READY_FIELD] == 1 else OTHERWISE

func _own_file() -> bool:
	var uri: String = video.local_uri
	return (Privacy.is_local(uri) or uri.begins_with("smb://")) and video.cast_token == 0 and not video._web_handoff \
		and video.disc.playing < 0 and not video.disc.menu_session and not MediaUri.filename(uri).to_lower().ends_with(".iso")

func _effects() -> bool:
	return video.depth_requested or video.alpha_requested or video.narration.enabled or video.listening.enabled

## A film between two pictures (opening, a seek on its way) has no picture to go back from.
func available() -> bool:
	return reason().is_empty() and (active or not video._waiting_first and not video.frame_step.seeking() \
		and video._pending_revision.is_empty() and not video.mode_transition.active() and video.frame_step.shown_us() > 0)

func toggle() -> bool:
	if not active: return start()
	if held: return false
	stop(video.requested_play)
	return true

func start(while_held := false) -> bool:
	if active or not available(): return false
	video.captures.stop()
	var id: int = video.media.session_id
	if not video.platform.mpv_reverse(id, Command.START, -1, true): return false
	_resume = video.requested_play
	active = true; held = while_held; playing = true; phase = Phase.STARTING
	_uri = video.local_uri; _session = id; _layer = video._layer_session
	position_ms = int(video.frame_step.shown_us() / 1000); _from_ms = position_ms; _began_ms = Time.get_ticks_msec()
	_next_poll = 0; _landing_at = 0; notice_until = 0; _shown = 0; _shown_at = _began_ms
	video.frame_step.clear()
	video.requested_play = true
	video.media.state = "playing"
	video.changed.emit()
	return true

## A key was pressed for it and nothing will move: a button says why beside it, a key has only the status line.
func refuse() -> void:
	var why := reason()
	if active or why.is_empty(): return
	_notice = I18n.t(TITLE) + "\n" + I18n.t(why)
	notice_until = Time.get_ticks_msec() + NOTICE_MS

## Forward again from the picture on show.
func stop(resume: bool) -> void:
	if not active: return
	var at := leave()
	video.requested_play = resume
	video.seek_absolute(at, SeekPolicy.EXACT)
	video.changed.emit()

## The held key was let go.
func release() -> void:
	if active and held: stop(_resume)

## No longer plays backwards; the film stands still at the returned position until its next seek.
func leave() -> int:
	if not active: return position_ms
	_show()
	if is_instance_valid(video.platform): video.platform.mpv_reverse(_session, Command.PLAY, 0, false)
	_end()
	return maxi(position_ms, FIRST_MS)

## The session is gone.
func drop() -> void:
	if active: _end()

func _end() -> void:
	active = false; held = false; playing = false
	DiagnosticLog.record("reverse_playback", {"session_id": _session, "from_ms": _from_ms, "to_ms": position_ms,
		"lasted_ms": Time.get_ticks_msec() - _began_ms, "phase": phase, "state": Array(_state)})
	phase = Phase.OFF
	_state = PackedInt32Array()

func play(value: bool) -> void:
	if not active or playing == value: return
	playing = value
	_shown_at = Time.get_ticks_msec()
	video.media.state = "playing" if value else "paused"
	video.platform.mpv_reverse(_session, Command.PLAY, 0, value)

## Goes on backwards from another place.
func seek(target_ms: int) -> bool:
	if not active: return false
	var control: RefCounted = video.control
	control.seek_absolute(target_ms)
	if not video.platform.mpv_reverse(_session, Command.SEEK, control.target_ms, playing):
		control.reject()
		return false
	control.take_pending()
	video.server_playback.seek_serial += 1
	_shown_at = Time.get_ticks_msec()
	_landing_at = _shown_at + LANDING_MS
	_next_poll = _landing_at
	return true

## The native side reports the film as it stood when it was left.
func amend(report: Dictionary) -> void:
	report.state = "playing" if playing else "paused"
	var details: Variant = report.get("details")
	if details is Dictionary:
		details.paused_for_cache = "no"; details.eof_reached = "no"
		details.position_seconds = str(position_ms / 1000.0)

func tick() -> void:
	if not active: return
	if video.local_uri != _uri or video.media.session_id != _session:
		drop()
		return
	var now := Time.get_ticks_msec()
	if now >= _next_poll:
		_next_poll = now + POLL_MS
		_poll(now)
	if active: _show()

func _poll(now: int) -> void:
	if video.media.state == "failed":
		leave()
		return
	var state: Variant = video.platform.mpv_reverse_state(_session)
	if not state is PackedInt32Array or state.size() < STATE_FIELDS or state[0] == Phase.OFF:
		drop() # an ordinary play or seek reached the film another way
		return
	_state = state
	if state[2] != _shown:
		_shown = state[2]; _shown_at = now
	phase = state[0]
	if phase == Phase.FAILED:
		# A file that could not be read this time may be read the next.
		if state[7] != FAULT_READ: _failed_uri = _uri
		_notice = I18n.t(FAILED_NOTICE)
		notice_until = now + NOTICE_MS
		stop(_resume and video.requested_play)
		return
	if phase != Phase.STARTING:
		position_ms = state[1]
		if _landing_at > 0: _landed()
	if _effects() or video._layer_session != _layer: stop(video.requested_play)
	elif phase == Phase.BEGINNING and not held and video.control.in_flight == 0: stop(false)

func _landed() -> void:
	_landing_at = 0
	var request: int = video.control.in_flight
	if video.control.first_frame(position_ms): video.seek_presented.emit(request, position_ms)
	play(video.requested_play and not video._scrub_hold)

## Everything that asks which picture is on show reads it here: the timeline, a bookmark, the place to resume.
func _show() -> void:
	if video.control.in_flight == 0 and not video.control.pending: video.control.observed_position_ms = position_ms
	if not _layer: return
	for pair in [video.media.last_pair, video._binding.ticket]:
		if not pair.is_empty(): pair.pts_us = position_ms * 1000

func waiting() -> bool:
	return active and playing and phase in [Phase.STARTING, Phase.SHOWING] and Time.get_ticks_msec() - _shown_at > WAIT_MS

## The status line, all the while: a film standing still or a slow one does not show which way it goes.
func caption() -> String:
	if active: return "◀  " + I18n.t(TITLE) + ("  " + I18n.t("Buffering…") if waiting() else "")
	return _notice if Time.get_ticks_msec() < notice_until else ""
