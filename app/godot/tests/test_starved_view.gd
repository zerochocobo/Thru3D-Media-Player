extends SceneTree
## US8Z8X66: a film whose sound lies apart from its picture ran out of data 17 times in 92 s on a fast network. The plugin
## then offers a view in playing order; the player reopens once with it, and goes back to the old way if anything fails.
const LayerTest := preload("res://tests/test_frame_picture_layer.gd")
const URI := "smb://server/share/apart.mp4"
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
	var ordered: Array[bool] = []
	func set_mpv_interleave_compat(enabled: bool) -> void: ordered.append(enabled)
	func probe_sound_output(_id: int) -> void: probes += 1
	func get_mpv_loading_status(_id: int) -> String: return JSON.stringify(status)
	func open_mpv_video(_uri: String, at: int, _stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool, _tb: bool, _exact: bool) -> int:
		starts.append(at); session += 1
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
	video.video_layer = LayerTest.Layers.new(null)
	video.open_local(uri, "film", 0, false)
	return video

func _offer(video: Node3D, diagnostic: String) -> void:
	video.media.state = "playing"; video.media.frame_counter = 900
	video.media.format = {"width": 3840, "height": 2160}
	video._waiting_first = false; video.requested_play = true
	video._on_state(video.media.session_id, JSON.stringify({"state": "playing", "network_interleave_retry": true,
		"network_interleave_restart_ms": 63000, "network_interleave_diagnostic": diagnostic}))
	video._update_layer()

func _fail(video: Node3D, code := "MPV_FRAME_PIPELINE_FAILED") -> void:
	var id: int = video.media.session_id
	video._on_error(id, JSON.stringify({"code": code, "reason": "unknown_format", "stage": "opening"}))
	video._on_released(id, "")
	await process_frame
	await process_frame

func _run() -> void:
	await process_frame
	var host := Host.new()
	var video := _player(host)
	check(host.starts.size() == 1 and not host.ordered.has(true), "An ordinary open reads the file as it is %s" % [host.ordered])
	_offer(video, "reinterleave_starved")
	check(host.starts == [0, 63000] and host.ordered.has(true) and video._starved_view_session == video.media.session_id, "One reopen, where the film was: %s" % [host.starts])
	var asked := host.ordered.size()
	await _fail(video)
	check(host.starts.size() == 3 and video.media.state != "failed" and video.media.error.is_empty(), "A view that fails is not the user's error")
	check(host.starts.back() == 63000 and not host.ordered.slice(asked).has(true), "The film goes on there, read the old way: %s %s" % [host.starts, host.ordered])
	await _fail(video)
	check(host.starts.size() == 3 and video.media.state == "failed", "What the old way cannot open keeps its error")
	video.free()

	# The established reopen for films with a large sound track is not touched.
	host = Host.new(); video = _player(host)
	_offer(video, "reinterleave_ready")
	check(host.starts.size() == 2 and video._starved_view_session == 0, "The known reopen works as before")
	await _fail(video)
	check(host.starts.size() == 2 and video.media.state == "failed", "and fails as before")
	video.free()

	# Another film opened meanwhile has nothing to do with it.
	host = Host.new(); video = _player(host)
	_offer(video, "reinterleave_starved")
	video.open_local("smb://server/share/other.mp4", "other", 0, true)
	check(not host.ordered.back(), "The next film is read as it is")
	await _fail(video)
	check(host.starts.size() == 3 and video.media.state == "failed", "and keeps its own errors")
	video.free()
	print("Starved view: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
