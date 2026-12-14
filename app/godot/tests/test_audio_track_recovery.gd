extends SceneTree
## Known layout rejection must be resolved before a frozen clock can reopen the movie.
const Memory := preload("res://scripts/file_track_memory.gd")
const I18n := preload("res://scripts/i18n.gd")
const URI := "smb://server/library/test-audio.mkv"
const TRACKS := [
	{"id": 1, "language": "eng", "codec": "opus"},
	{"id": 2, "language": "en", "external": true, "title": "Clone voice"},
	{"id": 3, "language": "en", "commentary": true},
	{"id": 4, "language": "en", "visual_impaired": true},
	{"id": 5, "language": "en", "hearing_impaired": true},
	{"id": 6, "language": "en", "program_id": 2},
	{"id": 7, "language": "en", "layout_supported": false},
	{"id": 8, "language": "en", "title": "Director's Commentary"},
	{"id": 9, "language": "en", "title": "Audio Description"},
	{"id": 10, "language": "zh"},
	{"id": 11, "language": "ja"},
	{"id": 12, "language": "en-US"},
	{"id": 13, "language": "en"}
]
var checks := 0
var failures := 0

class Host extends RefCounted:
	var calls: Array = []
	var rejected: Array = []
	var closed: Array = []
	func set_mpv_audio(_session: int, track: int, volume: float, muted: bool) -> bool:
		calls.append([track, volume, muted])
		return track not in rejected
	func close_mpv_video(id: int) -> void:
		closed.append(id)

class Player extends "res://scripts/mpv_video_display.gd":
	var reopens := 0
	func _reopen_at(_ms: int, _layer: bool, _trigger: String = "", _preserve: bool = true) -> void:
		reopens += 1

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures += 1
		push_error(message)

func _player() -> Player:
	var video := Player.new()
	video.panel = MeshInstance3D.new()
	video.add_child(video.panel)
	video.platform = Host.new()
	video.media.begin(7)
	video.local_uri = URI
	video.media.frame_counter = 1
	video.requested_play = true
	video.audio_volume = 35.0
	video.audio_muted = true
	return video

func _report(video: Player, track: int, failure: Dictionary = {}, extra: Dictionary = {}, session := 7) -> void:
	var details := {"audio_track_id": str(track) if track else "", "audio_tracks": TRACKS,
		"position_seconds": "14.0", "paused": "no", "audio_failure": failure}
	details.merge(extra, true)
	video._on_state(session, JSON.stringify({"state": "playing", "details": details}))

func _failure(id: int, serial: int) -> Dictionary:
	return {"track_id": id, "serial": serial, "reason": "ambisonic"}

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var video := _player()
	var host: Host = video.platform
	_report(video, 1, {}, {"audio_clock_available": false, "decode_errors": {"audio": 1}})
	_report(video, 1, {"serial": 2, "track_id": 1, "reason": "other"})
	_report(video, 1, _failure(1, 1), {}, 6)
	check(host.calls.is_empty(), "No selected-track failure from silence, one bad packet or an old session")
	video._track_order.audio = ["en", "zh"]
	video._check_playback_stall(1000)
	video._check_playback_stall(5000)
	_report(video, 0, _failure(1, 1))
	check(host.calls == [[12, 35.0, true]], "Choose the same programme and language even if mpv already dropped aid")
	check(video.audio_track_id == 12 and video._track_choices.is_empty(), "Switch without remembering the fallback")
	check(video.audio_recovery_caption() == I18n.t("Audio track unavailable. Switched tracks."), "Short switch notice")
	await process_frame
	await process_frame
	check(video.reopens == 0 and video._stall_watch.retry_after_ms == 0, "A same-frame audio recovery cancels a deferred stall reopen")
	_report(video, 1, _failure(1, 1))
	_report(video, 1, _failure(1, 2))
	check(host.calls.size() == 1, "Repeated refusal and stale status for a retired selection do nothing")
	_report(video, 12, _failure(12, 3))
	check(video.audio_track_id == 13, "No retry of an already failed track when a replacement fails")
	_report(video, 13, _failure(13, 4))
	check(video.audio_track_id == 10, "Use the preferred second language only after the first is exhausted")
	_report(video, 10, _failure(10, 5))
	check(video.audio_track_id == 0 and host.calls.size() == 4 and host.closed.is_empty(), "No arbitrary language or silent reopen loop")
	check(video.media.state == "playing" and video.requested_play, "Ordinary video continues on the video clock")
	_report(video, 10, _failure(10, 6))
	check(host.calls.size() == 4 and video.audio_recovery_caption() == I18n.t("This audio track can't be played."), "Disabled audio remains off")
	check(video._audio_recovery.caption(Time.get_ticks_msec() + 4100).is_empty(), "No lingering warning")
	video._check_playback_stall(6200)
	video._check_playback_stall(10200)
	await process_frame
	await process_frame
	check(video.reopens == 1, "A real four-second video stall can still recover")
	video.free()

	video = _player()
	host = video.platform
	var path := ProjectSettings.globalize_path("res://../../build/multichannel-20261214/godot-recovery/memory-" + str(Time.get_ticks_usec()))
	video.track_memory = Memory.new(path)
	video._remember_file = true
	_report(video, 10, {}, {"audio_clock_available": true})
	check(video.select_audio_track(1), "Manual request accepted")
	_report(video, 1, _failure(1, 1))
	check(video.audio_track_id == 10 and host.calls.size() == 2, "Failed manual choice returns to the previously audible track")
	check(video.track_memory.lookup(URI).audio.id == 1, "Recovery leaves the user's explicit choice on disk")
	check(video.select_audio_track(0), "Disable audio explicitly")
	_report(video, 10, _failure(10, 2))
	check(host.calls.size() == 3 and video.audio_track_id == 0 and video.audio_recovery_caption().is_empty(), "A late failure cannot unmute disabled audio")
	check(video.select_audio_track(12), "Explicit selection after audio-off works")
	_report(video, 1, _failure(1, 3))
	check(video.audio_track_id == 12 and host.calls.size() == 4, "An old pending report cannot replace a newer manual selection")
	video.free()

	video = _player()
	host = video.platform
	host.rejected = [12]
	video._waiting_first = true
	_report(video, 1, _failure(1, 1))
	check(host.calls == [[12, 35.0, true], [13, 35.0, true]], "A disappearing candidate cannot strand recovery")
	check(video.audio_recovery_caption().is_empty(), "No notice under the first-frame loader")
	video._waiting_first = false
	check(not video.audio_recovery_caption().is_empty(), "Show the notice after the loader leaves")
	_report(video, 13, _failure(13, 2))
	check(host.calls.size() == 3 and host.calls.back()[0] == 0, "A refused native candidate is tried only once")
	video.free()

	video = _player()
	var originals := TRACKS.duplicate(true)
	originals[0].original = true
	originals.back().original = true
	_report(video, 1, _failure(1, 1), {"audio_tracks": originals})
	check(video.audio_track_id == 13, "An alternate original takes precedence over a same-language dub")
	video.free()

	video = _player()
	host = video.platform
	video._remember_file = true
	video._track_order.audio = ["en", "zh"]
	var startup := TRACKS.duplicate(true)
	startup[0].layout_supported = false
	_report(video, 10, _failure(10, 1), {"audio_tracks": startup})
	check(host.calls == [[12, 35.0, true]], "A first report with an error respects language without picking a failed track or external dub")
	video.free()

	video = _player()
	host = video.platform
	_report(video, 1, _failure(1, 1), {"required_primary_audio": true})
	check(video.media.state == "failed" and video.media.error_report.code == "MPV_AUDIO_UNAVAILABLE" and video.media.error_report.stage == "audio",
		"A required split primary cannot silently disappear")
	_report(video, 1, _failure(1, 2))
	check(host.calls.is_empty() and host.closed == [7], "Required primary reports a single terminal failure")
	video.free()

	video = _player()
	host = video.platform
	_report(video, 0, {}, {"audio_tracks": []})
	check(host.calls.is_empty() and video.audio_recovery_caption().is_empty(), "A silent movie needs no action")
	video.free()
	print("Audio recovery: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
