extends SceneTree
## GX9T2AZP (PICO 4 Ultra): a 720x480 H.264 AVI has no display times, the hardware decoder gave no picture for 15 s with
## the whole film in the buffer, and the open failed. Such a film now gets one try in software; others keep their error.
const URI := "cloud://drive/old.avi"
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

func _opening(video: Node3D, format := "avi", size := Vector2i(720, 480), cached := "1644.1", hwdec := "mediacodec") -> void:
	video.media.state = "opening"; video.media.error = ""
	video.media.frame_counter = 0
	video.media.format = {}
	video.media.playback = {"details": {"file_format": format, "hwdec_current": hwdec, "cache_duration": cached, "paused_for_cache": "no",
		"video_stream": {"codec": "h264", "width": str(size.x), "height": str(size.y)}}}
	video._waiting_first = true

func _fail(video: Node3D, cached := 1644.1, reason := "output_timeout") -> void:
	var id: int = video.media.session_id
	video._on_error(id, JSON.stringify({"code": "MPV_FRAME_PIPELINE_FAILED", "stage": "output", "reason": reason,
		"output_wait": {"cache_seconds": cached, "paused_for_cache": false}, "video": {"codec": "h264", "width": 720, "height": 480}}))
	video._on_released(id, "")
	await process_frame
	await process_frame

func _run() -> void:
	await process_frame
	var host := Host.new()
	var video := _player(host)
	check(host.software.is_empty() or not host.software.back(), "The first open uses the hardware decoder")
	_opening(video)
	await _fail(video)
	check(host.starts.size() == 2 and not host.software.is_empty() and host.software.back() and video.media.state != "failed", "No first picture: reopened in software %s" % [host.software])
	check(not video.layer_active() if video.has_method("layer_active") else video._layer_blocked_uri == URI, "Software frames stay off the layer")
	_opening(video, "avi", Vector2i(720, 480), "1644.1", "no")
	await _fail(video)
	check(host.starts.size() == 2 and video.media.state == "failed", "Software gave none either: the error stands")
	video.free()

	for other in [["4K", "mov,mp4", Vector2i(3840, 2160), 60.0, "output_timeout"], ["no data", "avi", Vector2i(720, 480), 0.0, "output_timeout"],
			["another failure", "avi", Vector2i(720, 480), 60.0, "open_failed"]]:
		host = Host.new(); video = _player(host)
		_opening(video, other[1], other[2])
		await _fail(video, other[3], other[4])
		check(host.starts.size() == 1 and video.media.state == "failed", "%s keeps its error" % other[0])
		video.free()

	# An AVI does not wait out the 15 seconds; every other film does.
	host = Host.new(); video = _player(host)
	_opening(video)
	video._check_playback_timeout(100000); video._check_playback_timeout(104900)
	check(host.closed.is_empty(), "Five seconds are given")
	video._check_playback_timeout(105100)
	check(host.closed.size() == 1, "then the session is given up")
	video._on_released(host.closed[0], "")
	await process_frame
	await process_frame
	check(host.starts.size() == 2 and host.software.back(), "and the AVI opens in software")
	_opening(video, "avi", Vector2i(720, 480), "60", "no")
	video._output_deadline_ms = 0; video._opening_deadline_ms = 0 # the ordinary waits are not what this is about
	var closed := host.closed.size()
	video._check_playback_timeout(200000); video._check_playback_timeout(230000)
	check(host.closed.size() == closed and video._waiting_first, "Software decoding is not given up early")
	video.free()
	for other in [["mov,mp4,m4a", "60", 0], ["avi", "0.2", 0], ["avi", "60", 9]]:
		host = Host.new(); video = _player(host)
		_opening(video, other[0], Vector2i(720, 480), other[1])
		video.media.frame_counter = other[2]
		if other[2]: video._waiting_first = false
		video._check_playback_timeout(100000); video._check_playback_timeout(112000)
		check(host.closed.is_empty(), "Left alone: %s" % [other])
		video.free()

	var old := OldHost.new(); video = _player(old)
	_opening(video)
	await _fail(video)
	check(old.session == 1 and video.media.state == "failed", "Without the switch (PC, an older plugin) the error stands")
	video.free()
	print("First picture in software: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
