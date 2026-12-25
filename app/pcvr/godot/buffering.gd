extends RefCounted
## What the decoder has read ahead, in the words the shared network card and error texts use.
## The decoder holds its clock while it has nothing to show; after GIVE_UP_MS of that the
## playback pauses with the cause, and the next press of play asks the source again.
const GIVE_UP_MS := 30000
# Nothing ran for this long: the headset was off or the PC slept.
const AWAY_MS := 1000
const RETURN_MS := 120000
const PlaybackErrors := preload("res://scripts/playback_errors.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const OpenFailure := preload("res://pcvr/open_failure.gd")
var lost := false
var _toned := false
var holding := false
var distant := false
var _held_since := 0
var _seen := 0
var _returned := 0 # when it went on after being away, until the source was asked again
var _bytes := -1.0
var _sampled := 0
var _speed := -1.0

func reset() -> void:
	lost = false
	_toned = false
	holding = false
	distant = false
	_held_since = 0
	_seen = 0
	_returned = 0
	_bytes = -1.0
	_sampled = 0
	_speed = -1.0

func details(texture: Texture2D, now: int, size: int) -> Dictionary:
	if not texture or not texture.has_meta("pcvr_ahead_ms"): return {}
	distant = bool(texture.get_meta("pcvr_distant", false))
	holding = bool(texture.get_meta("pcvr_holding", false))
	var received := float(texture.get_meta("pcvr_received", 0))
	if _bytes < 0 or received < _bytes:
		_bytes = received
		_sampled = now
	elif now - _sampled >= 1000:
		_speed = (received - _bytes) * 1000.0 / (now - _sampled)
		_bytes = received
		_sampled = now
	var result := {"cache_duration": str(float(texture.get_meta("pcvr_ahead_ms")) / 1000.0),
		"cache_idle": "yes" if texture.get_meta("pcvr_read_idle", false) else "no", "paused_for_cache": "yes" if holding else "no"}
	if _speed >= 0: result.cache_speed = str(_speed)
	if size > 0: result.file_size = size
	return result

## A share is opened as a file. It still is a network source.
func begin(video: Node, texture: Texture2D) -> void:
	reset()
	var uri: String = video.local_uri
	if uri.begins_with("pcvr-cast://"): uri = "dlna://cast"
	elif uri.begins_with("pcvr-room://"): uri = "http://room"
	video.network.begin(uri, video.source_location)
	if not video.network.active() and texture and texture.get_meta("pcvr_distant", false): video.network.begin("smb://share", {})

## Time nobody was watching is no wait for the source.
func _rest(video: Node, now: int) -> void:
	var away := now - _seen if _seen > 0 else 0
	_seen = now
	if away < AWAY_MS: return
	_returned = now
	if _held_since > 0: _held_since += away
	if video._buffering_started_ms > 0: video._buffering_started_ms += away

func tick(video: Node, now: int) -> void:
	_rest(video, now)
	if not lost and bool(video._desktop_texture.get_meta("pcvr_undecodable",false)): fail(video,"MPV_DECODER_FAILED",0,"media_damaged")
	if not _toned and bool(video._desktop_texture.get_meta("pcvr_plain_dolby",false)):
		_toned = true
		video.pc_notice("Dolby Vision colors need hardware decoding on this film",6000)
	if video.network.active():
		var finished: bool = video.media.state == "ended"
		if finished: video.network.report(false)
		video.network.step(now, video.media.playback.get("details", {}), video.requested_play and not finished, video.control.duration_ms, video.sources)
	video._loading_status = {"remote": distant}
	# A menu may stand still for as long as it is looked at. Its own reader says when the disc is gone.
	var held: bool = holding and not (video._dvd and video._dvd.feed)
	if not held: video._buffering_started_ms = 0
	elif video._buffering_started_ms == 0: video._buffering_started_ms = now
	if not held or not video.requested_play or video.control.in_flight:
		_held_since = 0
		return
	if _held_since == 0: _held_since = now
	var error := int(video._desktop_texture.get_meta("pcvr_read_error", 0))
	if error == 0 and now - _held_since < GIVE_UP_MS: return
	# The connection may have ended while the headset lay there. Ask once more, unless the source refused.
	var status := int(video._desktop_texture.get_meta("pcvr_read_status", 0))
	if error != 0 and _returned > 0 and now - _returned < RETURN_MS and (status < 400 or status >= 500):
		_returned = 0
		_held_since = 0
		video.seek_absolute(video.control.display_position_ms(),video.SeekPolicy.EXACT)
		return
	fail(video, "MPV_BUFFER_TIMEOUT", now - _held_since)

func fail(video: Node, code: String, waited: int, reason := "") -> void:
	if lost: return
	lost = true
	_held_since = 0
	var report := {"code": code, "stage": "reading" if reason.is_empty() else "decoding"}
	if not reason.is_empty(): report.reason = reason
	elif video.local_uri.begins_with("file://") and not FileAccess.file_exists(video._local_path(video.local_uri)): report.reason = "not_found"
	var status := int(video._desktop_texture.get_meta("pcvr_read_status", 0))
	if status >= 400:
		report.http_status = status
		var refusal := str(video._desktop_texture.get_meta("pcvr_read_refusal", ""))
		report.reason = OpenFailure.report({"status": status, "refusal": refusal}, OpenFailure.source_of(video.local_uri)).reason
	var slow: Dictionary = video.network.shortfall()
	if not slow.is_empty(): report.speed = slow
	Log.record("mpv_wait_timeout", {"code": code, "waited_ms": waited, "http_status": status, "session_id": video.media.session_id,
		"read_error": int(video._desktop_texture.get_meta("pcvr_read_error", 0)), "position_ms": video.control.observed_position_ms})
	video.pause_playback()
	video.media.error = PlaybackErrors.message(report)
	video.media.error_report = report
	video.changed.emit()
	video.playback_failed.emit()

## True when play has to ask the source again from the shown position.
func retry(video: Node) -> bool:
	if not lost: return false
	lost = false
	video.media.error = ""
	video.media.error_report = {}
	return true
