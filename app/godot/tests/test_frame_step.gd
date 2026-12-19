extends SceneTree
## Stepping one source frame: forward without a seek, back with a precise one.
const Video := preload("res://scripts/mpv_video_display.gd")
const FrameStep := preload("res://scripts/frame_step.gd")
const FILM_US := 1000000.0 / 24.0
var checks := 0
var failures: Array[String] = []

class BindingProbe extends "res://scripts/pair_texture_binding.gd":
	func bind(target: ShaderMaterial, pair: Dictionary) -> bool:
		material = target; ticket = pair.duplicate(true); return true

class OldHost extends RefCounted:
	var revisions: Array = []
	var playing: Array = []
	var pair: Dictionary = {}
	func mpv_supported() -> bool: return true
	func revise_mpv_video(id: int, _stereo: bool, _alpha: bool, _profile: String, target: int,
		_depth: bool, _tb: bool, exact: bool, _forward: bool = false) -> int:
		revisions.append([target, exact]); return id + 1
	func set_mpv_playing(_id: int, value: bool) -> void: playing.append(value)
	func close_mpv_video(_id: int) -> void: pass
	func claim_mpv_pair(_id: int, _token: int) -> String: return JSON.stringify(pair)
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return true
	func detach_mpv_pair(_id: int, _token: int) -> bool: return true

class Host extends OldHost:
	var steps := 0
	var accept := true
	func step_mpv_frame(_id: int) -> bool:
		if accept: steps += 1
		return accept

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("run")

func show(video: Node3D, us: int) -> void:
	video.platform.pair = {"session_id": video.media.session_id, "logical_session_id": 7, "generation": 2,
		"format_revision": 1, "effect_revision": 1, "model_generation": 1, "color_target": "layer",
		"frame_id": us, "pts_us": us, "source_epoch": 2, "slot_token": 10, "width": 1920, "height": 1080,
		"alpha_requested": false, "inference_ran": false, "source_pts_verified": true}
	video._pending_pair = video.platform.pair
	video._present_pending()

func reset(video: Node3D, host: RefCounted, us: int, fps := "24.000000") -> void:
	video.platform = host
	video.control.close(); video._pending_revision.clear(); video._waiting_first = false
	video.local_uri = "file:///film.mkv"; video.picker_error = ""
	video.media.begin(7); video.media.state = "playing"
	video.media.playback = {"details": {"seekable": "yes", "container_fps": fps}}
	video._layer_session = true; video.seek_mode = "speed"; video.requested_play = true
	video.control.observe(0, 600000)
	show(video, us)
	host.revisions.clear(); host.playing.clear()

func run() -> void:
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video._binding = BindingProbe.new(); video._remember_file = false; video.history_enabled = false
	var host := Host.new()
	check(absf(FrameStep.frame_us({"container_fps": "23.976024"}) - 41708.3) < 1.0 and absf(FrameStep.frame_us({}) - 33333.3) < 1.0
		and absf(FrameStep.frame_us({"container_fps": "nan"}) - 33333.3) < 1.0 and absf(FrameStep.frame_us({"container_fps": "0"}) - 33333.3) < 1.0,
		"The frame length follows the film's rate; an unknown one has a fallback")
	# Forward: no seek, and a playing video pauses first.
	reset(video, host, 10000000)
	check(video.step_frame(1) and host.steps == 1 and host.revisions.is_empty(), "A step forward decodes on without a seek")
	check(not video.requested_play and host.playing == [false], "Stepping pauses the video")
	show(video, int(10000000 + FILM_US))
	check(video.control.observed_position_ms == 10041 and host.revisions.is_empty() and not video._waiting_first, "The new frame moves the clock without a loading state")
	check(video.step_frame(1) and host.steps == 2 and host.playing == [false], "Further steps keep the pause")
	# Back: precise whatever the positioning setting.
	reset(video, host, 10000000)
	check(video.step_frame(-1) and host.revisions == [[9958, true]] and host.steps == 2, "A step back is a precise seek to the frame before")
	check(not video.requested_play, "Stepping back pauses too")
	show(video, int(10000000 - FILM_US))
	await process_frame
	check(host.revisions.size() == 1 and video.control.observed_position_ms == 9958, "Landing on the frame before ends the step")
	check(host.playing.all(func(value): return not value), "The video stays paused on the frame")
	check(video.step_frame(-1) and host.revisions.back() == [9916, true], "The next step starts from the frame shown")
	check(video.media.playback.get("details", {}).is_empty(), "The new session has not reported yet, so the film's own report was kept")
	# Presses while the frame is on its way add up, in both directions.
	check(video.step_frame(-1) and host.revisions.back() == [9874, true] and video.step_frame(-1) and host.revisions.back() == [9833, true], "Quick presses add up without drifting")
	check(video.step_frame(1) and host.revisions.back() == [9874, true] and host.steps == 2, "A step forward while one back is pending takes one off")
	show(video, 9875000)
	# A source with uneven frames: the same frame came back, so look further.
	reset(video, host, 10000000)
	video.step_frame(-1); show(video, 10000000); await process_frame
	check(host.revisions.size() == 2 and host.revisions[1] == [9916, true], "Landing on the same frame looks twice as far back")
	show(video, 10000000); await process_frame
	check(host.revisions.size() == 3 and host.revisions[2] == [9833, true], "And further again")
	show(video, 9850000); await process_frame
	check(host.revisions.size() == 3, "The first earlier frame ends the search")
	show(video, 9850000); await process_frame
	check(host.revisions.size() == 3, "A redraw of it changes nothing")
	reset(video, host, 10000000)
	video.step_frame(-1)
	for repeat in 12: show(video, 10000000); await process_frame
	check(host.revisions.size() == 6, "The search is bounded")
	reset(video, host, 10000000)
	video.step_frame(-1); video.seek_absolute(20000); show(video, 20000000); await process_frame
	check(host.revisions.size() == 2, "Another seek ends the step")
	reset(video, host, 10000000)
	video.step_frame(-1); show(video, 10000000); video.toggle_play(); await process_frame
	check(host.revisions.size() == 1 and video.requested_play, "Playing on ends the search")
	# Ends of the film.
	reset(video, host, 0)
	check(not video.step_frame(-1) and host.revisions.is_empty(), "There is nothing before the first frame")
	reset(video, host, 30000)
	check(video.step_frame(-1) and host.revisions == [[0, true]], "The start is the limit")
	show(video, 30000); await process_frame
	check(host.revisions.size() == 1, "A film whose first frame is late does not search forever")
	reset(video, host, 599958000); video.media.state = "ended"; host.steps = 0
	check(not video.step_frame(1) and host.steps == 0 and video.requested_play, "Nothing follows the last frame, and the press changes nothing")
	check(video.step_frame(-1) and host.revisions == [[599916, true]], "The last frame can still step back")
	# The source refused, or an older plugin: a precise seek forward.
	reset(video, host, 10000000); host.accept = false
	check(video.step_frame(1) and host.revisions == [[10041, true]], "A refused step seeks to the next frame")
	var old := OldHost.new(); reset(video, old, 10000000)
	check(video.step_frame(1) and old.revisions == [[10041, true]], "Without the native step the next frame is a precise seek")
	# Where it is not offered.
	host.accept = true; host.steps = 0
	reset(video, host, 10000000); video.media.playback.details.seekable = "no"
	check(not video.frame_step.available() and not video.step_frame(1) and not video.step_frame(-1) and video.requested_play, "A live source is left alone")
	reset(video, host, 10000000); video.local_uri = "airplayvideo://1"; video.cast_token = 5
	check(not video.frame_step.available() and not video.step_frame(1) and video.requested_play, "A mirrored phone is left alone")
	video.cast_token = 0
	reset(video, host, 10000000); video.frame_step.details()
	video.local_uri = "file:///next.mkv"; video.media.playback = {}
	check(not video.frame_step.available(), "One film's report is not used for another")
	reset(video, host, 10000000); video._waiting_first = true
	check(not video.step_frame(1) and not video.step_frame(-1) and host.revisions.is_empty() and host.steps == 0, "An opening video waits for its first frame")
	video.close_video()
	check(not video.frame_step.available(), "A closed video has no frame to step")
	video.free()
	for failure in failures: push_error(failure)
	print("FRAME_STEP checks=%d failures=%d" % [checks, failures.size()])
	quit(1 if failures else 0)
