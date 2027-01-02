extends SceneTree
## On Space Pro, two small H.264 clips gave 4 frames and froze, at every hardware reopen.
## The second freeze at the same spot now opens the file once in software; only then is it an error.
const URI := "smb://server/share/clip.mp4"
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var software: Array[bool] = []
	var layers: Array[bool] = []
	var starts: Array[int] = []
	var closed: Array[int] = []
	var session := 0
	func set_mpv_rgba_frames(_enabled: bool) -> void: pass
	func close_mpv_video(id: int) -> void: closed.append(id)
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func mpv_supported() -> bool: return true
	func set_mpv_software_decode(enabled: bool) -> void: software.append(enabled)
	func set_mpv_video_layer(enabled: bool) -> void: layers.append(enabled)
	func open_mpv_video(_uri: String, at: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool, _tb: bool, _exact: bool) -> int:
		starts.append(at); session += 1
		return session
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func set_mpv_audio(_id: int, _track: int, _volume: float, _muted: bool) -> bool: return true

## A plugin that also knows what the decoder claims.
class ClaimHost extends Host:
	var asked: Array = []
	var over := true
	func stalled_decoder(stream: String, early: bool) -> String:
		asked.append([JSON.parse_string(stream).get("width", ""), early])
		return JSON.stringify({"video": {"codec": "h264", "width": 8192, "height": 4096, "fps": 59.94}, "over": over and early,
			"decoder": {"hardware": true, "decoder": "c2.test.avc", "size_supported": true, "rate_supported": false, "exceeded": true,
				"peak_width": 7680, "peak_height": 4320, "peak_fps": 30}})

## Without the switch: PC, or an older plugin.
class OldHost extends RefCounted:
	var session := 0
	var closed: Array[int] = []
	func close_mpv_video(id: int) -> void: closed.append(id)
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

func _player(host: RefCounted) -> Node3D:
	var video: Node3D = load("res://scripts/mpv_video_display.gd").new()
	root.add_child(video)
	video.platform = host
	video.open_local(URI, "clip", 0, false)
	return video

## The opened session shows a picture and its clock then stands still at 1433.106 s for four seconds.
func _freeze(video: Node3D, now: int, hwdec: String, width: int, height: int) -> void:
	video.media.state = "playing"; video.media.error = ""
	video.media.frame_counter = 4
	video.media.format = {"width": width, "height": height}
	video.media.playback = {"details": {"paused": "no", "paused_for_cache": "no", "eof_reached": "no", "position_seconds": "1433.106",
		"hwdec_current": hwdec, "cache_duration": "20.0", "video_pts_us": "1433106000", "audio_pts_us": "1436500000",
		"estimated_frame_number": "4", "video_stream": {"profile": "Constrained Baseline"}}}
	video._waiting_first = false; video.requested_play = true
	video.control.pending = false; video.control.in_flight = 0
	video._pending_revision = {}
	video._check_playback_stall(now)
	video._check_playback_stall(now + 4000)
	await process_frame
	await process_frame

func _playing(video: Node3D, hwdec: String, position: String) -> Dictionary:
	video.media.state = "playing"; video.media.error = ""
	video.media.frame_counter = 1
	video.media.format = {"width": 640, "height": 480}
	var details := {"paused": "no", "paused_for_cache": "no", "eof_reached": "no", "position_seconds": position, "hwdec_current": hwdec, "cache_duration": "37.0",
		"audio_pts_us": "1433200000"}
	video.media.playback = {"details": details}
	video._waiting_first = false; video.requested_play = true
	video.control.pending = false; video.control.in_flight = 0
	video._pending_revision = {}
	return details

## Three seconds with the hardware decoder and no picture, then software for one, all at one position.
func _hand_over(video: Node3D, now: int) -> void:
	var details := _playing(video, "mediacodec", "1433.106")
	video._check_playback_stall(now); video._check_playback_stall(now + 3000)
	details.hwdec_current = "no"
	video._check_playback_stall(now + 3100); video._check_playback_stall(now + 4100)
	await process_frame
	await process_frame

func _run() -> void:
	await process_frame
	var host := Host.new()
	var video := _player(host)
	check(host.software == [false], "An ordinary open keeps the hardware decoder: %s" % [host.software])
	await _freeze(video, 1000, "mediacodec", 1280, 720)
	check(host.software == [false, false] and host.starts.back() == 1433106, "The first freeze reopens the same way, there: %s %s" % [host.software, host.starts])
	await _freeze(video, 20000, "mediacodec", 1280, 720)
	check(host.software == [false, false, true] and host.starts.back() == 1433106 and host.layers.back() == false,
		"The second decodes in software, off the layer: %s %s" % [host.software, host.layers])
	check(video.media.state != "failed" and video.media.error.is_empty(), "and is not an error yet: %s %s" % [video.media.state, video.media.error])
	check(video._layer_return_uri.is_empty(), "nor does the file go back to the layer when a setting changes")
	video._reopen_at(1433106, true, "test")
	check(host.software.back() == true and host.layers.back() == false, "A later reopen of the file stays in software")
	var opened := host.session
	await _freeze(video, 40000, "no", 1280, 720)
	check(host.session == opened and video.media.state == "failed", "A freeze in software too is reported, not reopened: %d %s" % [host.session - opened, video.media.state])
	video.open_local("smb://server/share/other.mp4", "other", 0, false)
	check(host.software.back() == false, "Another file is untouched")
	video.free()

	host = Host.new(); video = _player(host)
	await _freeze(video, 1000, "mediacodec", 3840, 2160)
	await _freeze(video, 20000, "mediacodec", 3840, 2160)
	check(not host.software.has(true) and video.media.state == "failed", "4K is beyond a software decoder and is reported as before")
	video.free()

	# Q4ZSKWGC: 8192x4096 at 60 a second, three pictures at every opening.
	for playing_for_minutes in [false, true]:
		var claim := ClaimHost.new(); video = _player(claim)
		for turn in 2:
			var details := _playing(video, "mediacodec", "0.083")
			details.video_stream = {"codec": "h264", "width": "8192", "height": "4096", "fps": "59.94", "profile": "High"}
			video.media.format = {"width": 8192, "height": 4096}
			video.media.frame_counter = 9000 if playing_for_minutes and turn == 0 else 3
			video._check_playback_stall(1000 + turn * 20000); video._check_playback_stall(5000 + turn * 20000)
			await process_frame
			await process_frame
		check(claim.asked == [["8192", not playing_for_minutes], ["8192", not playing_for_minutes]], "The decoder is asked for its claim: %s" % [claim.asked])
		var report: Dictionary = video.media.error_report
		var text: String = video.media.error
		check(video.media.state == "failed" and report.get("decoder", {}).get("peak_fps", 0) == 30, "The report carries it: %s" % [report])
		if playing_for_minutes: check("stuck" in text, "A film that had played for minutes is only stuck: " + text)
		else: check("8192×4096 59.94fps" in text and "7680×4320 30fps" in text, "One that never got going names both: " + text)
		video.free()

	# S24JQ2WR: MPV itself gave the hardware decoder up after three seconds without a picture. Software had a
	# tenth of a second before the film was reopened, and after the reopen before it was called stuck.
	host = Host.new(); video = _player(host)
	await _hand_over(video, 1000)
	check(host.session == 1 and video.media.state != "failed", "Software gets its own wait: %d %s" % [host.session, video.media.state])
	var software := _playing(video, "no", "1433.606")
	video._check_playback_stall(6000); video._check_playback_stall(9900)
	check(host.session == 1 and software.position_seconds == "1433.606", "and a clock that moves again is no stall")
	video._check_playback_stall(10000)
	await process_frame
	await process_frame
	check(host.session == 2, "One that stands still for the whole wait still is")
	await _hand_over(video, 20000)
	check(host.session == 2 and video.media.state != "failed", "After a reopen too: %d %s" % [host.session, video.media.state])
	video.free()

	# H33VXU98: the file itself holds one picture for five seconds while its sound goes on.
	host = Host.new(); video = _player(host)
	var held := _playing(video, "no", "30.830")
	for now in range(1000, 13000, 250):
		held.audio_pts_us = str(30830000 + (now - 1000) * 1000)
		video._check_playback_stall(now)
	check(video._stall_watch.recovered_at < 0.0 and video.media.state != "failed", "A picture that stands while the sound goes on is left alone: %s" % video.media.state)
	# The sound stops as well: two seconds until that is believed, then the usual four.
	for now in range(13000, 18750, 250): video._check_playback_stall(now)
	check(video._stall_watch.recovered_at < 0.0, "The sound has only just stopped")
	video._check_playback_stall(18750)
	await process_frame
	await process_frame
	check(host.session == 2, "A film whose sound stops too is reopened: %d" % host.session)
	video.free()
	# The hardware decoder may have died: nothing tells that from a held picture, so it is reopened as before.
	host = Host.new(); video = _player(host)
	held = _playing(video, "mediacodec", "30.830")
	for now in range(1000, 5250, 250):
		held.audio_pts_us = str(30830000 + (now - 1000) * 1000)
		video._check_playback_stall(now)
	await process_frame
	await process_frame
	check(host.session == 2, "With the hardware decoder moving sound proves nothing: %d" % host.session)
	video.free()
	# No sound in the film at all: a longer wait, then as before. A pause there is not part of it.
	host = Host.new(); video = _player(host)
	held = _playing(video, "no", "30.830")
	held.audio_pts_us = null
	for now in range(1000, 8000, 250): video._check_playback_stall(now)
	video.requested_play = false
	for now in range(8000, 20000, 250): video._check_playback_stall(now)
	video.requested_play = true
	for now in range(20000, 31750, 250): video._check_playback_stall(now)
	check(video._stall_watch.recovered_at < 0.0, "Without sound a picture may stand for under twelve seconds")
	for now in range(31750, 32250, 250): video._check_playback_stall(now)
	await process_frame
	await process_frame
	check(host.session == 2, "and no longer: %d" % host.session)
	video.free()

	var old := OldHost.new(); video = _player(old)
	await _freeze(video, 1000, "mediacodec", 1280, 720)
	await _freeze(video, 20000, "mediacodec", 1280, 720)
	check(old.session == 2 and video.media.state == "failed", "Without the switch the behaviour is unchanged: %d" % old.session)
	video.free()
	print("Stall software retry: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)
