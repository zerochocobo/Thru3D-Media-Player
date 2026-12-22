extends SceneTree
## On Quest 3, the system stopped taking the app's sound, mpv's clock follows it, and
## every film with sound froze where it opened, at the reopen too. The second freeze now opens the file with a
## silent output. Also here: hours asleep are not a stall, and a source that keeps refusing says so at once.
const URI := "smb://server/share/film.mkv"
const Errors := preload("res://scripts/playback_errors.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var silent: Array[bool] = []
	var software: Array[bool] = []
	var starts: Array[int] = []
	var closed: Array[int] = []
	var probes := 0
	var session := 0
	var status := {}
	func set_mpv_rgba_frames(_enabled: bool) -> void: pass
	func close_mpv_video(id: int) -> void: closed.append(id)
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func mpv_supported() -> bool: return true
	func set_mpv_software_decode(enabled: bool) -> void: software.append(enabled)
	func set_mpv_silent_output(enabled: bool) -> void: silent.append(enabled)
	func probe_sound_output(_id: int) -> void: probes += 1
	func get_mpv_loading_status(_id: int) -> String: return JSON.stringify(status)
	func open_mpv_video(_uri: String, at: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool, _tb: bool, _exact: bool) -> int:
		starts.append(at); session += 1
		return session
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func set_mpv_audio(_id: int, _track: int, _volume: float, _muted: bool) -> bool: return true

## Without the switch: PC, or an older plugin.
class OldHost extends RefCounted:
	var session := 0
	func close_mpv_video(_id: int) -> void: pass
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func mpv_supported() -> bool: return true
	func open_mpv_video(_uri: String, _at: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool, _tb: bool, _exact: bool) -> int:
		session += 1
		return session
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func set_mpv_audio(_id: int, _track: int, _volume: float, _muted: bool) -> bool: return true

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok: failures.append(text); push_error(text)

func _initialize() -> void: _run.call_deferred()

func _player(host: RefCounted, uri: String = URI) -> Node3D:
	var video: Node3D = load("res://scripts/mpv_video_display.gd").new()
	root.add_child(video)
	video.platform = host
	video.open_local(uri, "film", 0, false)
	return video

func _playing(video: Node3D, position: String, sound: String, output: String, size := Vector2i(3840, 1608)) -> void:
	video.media.state = "playing"; video.media.error = ""
	video.media.frame_counter = 4
	video.media.format = {"width": size.x, "height": size.y}
	video.media.playback = {"details": {"paused": "no", "paused_for_cache": "no", "eof_reached": "no", "position_seconds": position,
		"hwdec_current": "mediacodec", "cache_duration": "20.0", "audio_pts_us": sound, "audio_output": output}}
	video._waiting_first = false; video.requested_play = true
	video.control.pending = false; video.control.in_flight = 0
	video._pending_revision = {}

## The clock stands still at 0.209 s for four seconds; sound_end: where the sound clock got to meanwhile.
func _freeze(video: Node3D, now: int, sound_end := "134701", output := "aaudio", size := Vector2i(3840, 1608)) -> void:
	_playing(video, "0.209", "134701", output, size)
	video._check_playback_stall(now)
	video.media.playback.details.audio_pts_us = sound_end
	video._check_playback_stall(now + 4000)
	await process_frame
	await process_frame

func _run() -> void:
	await process_frame
	var host := Host.new()
	var video := _player(host)
	check(host.silent == [false], "An ordinary open plays its sound: %s" % [host.silent])
	await _freeze(video, 1000)
	check(host.silent == [false, false] and host.probes == 0, "The first freeze reopens the same way: %s" % [host.silent])
	await _freeze(video, 20000)
	check(host.silent == [false, false, true] and host.starts.back() == 209 and host.probes == 1,
		"The second, with the sound clock still too, reopens without sound there: %s %s" % [host.silent, host.starts])
	check(video.media.state != "failed" and video.media.error.is_empty(), "and is not an error: %s" % video.media.error)
	_playing(video, "0.300", "300000", "null")
	video.media.playback["details"]["position_seconds"] = "0.300"
	check(video.hud_caption().is_empty() or not video.hud_caption().contains("sound"), "Nothing is claimed before the picture runs")
	video._on_state(video.media.session_id, JSON.stringify({"state": "playing", "details": video.media.playback.details.merged({"position_seconds": "2.500"}, true)}))
	check(video._sound_stopped and video._silent_from_ms == -1, "The picture running on proves it")
	check(video.hud_caption() == video.I18n.t(video.SILENT_NOTICE), "and the user is told: %s" % video.hud_caption())
	video._reopen_at(5000, false, "test")
	check(host.silent.back() == true, "A later reopen of the film stays silent")
	video.open_local("smb://server/share/other.mkv", "other", 0, true)
	check(host.silent.back() == false, "Another film tries its sound first")
	await _freeze(video, 40000)
	check(host.silent.back() == true, "but its first freeze is enough now")
	video.open_local("smb://server/share/other.mkv", "other", 0, true)
	check(host.silent.back() == false, "Opened again by the user, it tries its sound again")
	video.free()

	# only the picture froze, the sound went on. That is the decoder's.
	host = Host.new(); video = _player(host)
	await _freeze(video, 1000, "3900000", "aaudio", Vector2i(1280, 720))
	await _freeze(video, 20000, "3900000", "aaudio", Vector2i(1280, 720))
	check(not host.silent.has(true) and host.software.back() == true, "With the sound running it goes to the software decoder: %s" % [host.silent])
	video.free()

	# Frozen without sound as well: the sound was not the cause, and it is not tried twice.
	host = Host.new(); video = _player(host)
	await _freeze(video, 1000); await _freeze(video, 20000)
	var opened := host.session
	await _freeze(video, 40000, "134701", "null")
	check(host.session == opened and video.media.state == "failed", "Silent and still frozen is reported: %d %s" % [host.session - opened, video.media.state])
	check(video._silent_uri.is_empty() and not video._sound_stopped, "and proves nothing about the sound")
	video.free()

	host = Host.new(); video = _player(host)
	await _freeze(video, 1000, "134701", ""); await _freeze(video, 20000, "134701", "")
	check(not host.silent.has(true) and video.media.state == "failed", "A film without a sound output is not reopened silently")
	video.free()

	var old := OldHost.new(); video = _player(old)
	await _freeze(video, 1000); await _freeze(video, 20000)
	check(old.session == 2 and video.media.state == "failed", "Without the switch the behaviour is unchanged: %d" % old.session)
	video.free()

	# Asleep for an hour between two frames.
	host = Host.new(); video = _player(host)
	_playing(video, "600.0", "600000000", "aaudio")
	video._skip_suspension(1000); video._check_playback_stall(1000)
	video._skip_suspension(3601000); video._check_playback_stall(3601000)
	video._skip_suspension(3601014); video._check_playback_stall(3601014)
	await process_frame
	check(host.session == 1, "Putting the headset back on does not reopen the film")
	for now in range(3601100, 3605400, 100): video._skip_suspension(now); video._check_playback_stall(now)
	await process_frame
	await process_frame
	check(host.session == 2, "A clock that stays still after waking is still found: %d" % host.session)
	video.free()

	# A drive that refuses every read after a jump.
	host = Host.new(); video = _player(host, "cloud://webdav/film.mkv")
	_playing(video, "600.0", "600000000", "aaudio")
	video._waiting_first = true; video._output_deadline_ms = 31000
	video._loading_status = {"remote": true, "phase": "reading", "read": {"proxy_failed_in_row": 3, "proxy_failed_status": 403}}
	video._check_playback_timeout(5000)
	check(video.media.state != "failed", "While the drive is still being asked, the wait goes on")
	video._loading_status["refused"] = {"reason": "access_denied", "stage": "reading", "http_status": 403, "detail": "Upstream HTTP 403"}
	video._waiting_first = false; video._output_deadline_ms = 0
	video._check_playback_timeout(5500)
	check(video.media.state != "failed", "A picture that still plays from its buffer is left alone")
	video._waiting_first = true; video._output_deadline_ms = 31000
	video._check_playback_timeout(6000)
	check(video.media.state == "failed" and video.media.error == Errors.REASONS.access_denied and int(video.media.error_report.http_status) == 403,
		"Refused throughout: named without waiting 30 s: %s %s" % [video.media.error, video.media.error_report])
	check(host.closed.back() == host.session and host.session == 1, "and not reopened by itself")
	video.free()
	check(Errors.report_category({"code": "MPV_READ_REFUSED"}) == "files_network", "The report goes under files and network")

	print("Stall silent retry: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)
