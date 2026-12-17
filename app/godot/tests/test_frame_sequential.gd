extends SceneTree
## Frame-sequential 3D: what asks the backend to pair frames (name, the file's own tag, the viewer),
## what it does when pairing is refused, and what is remembered for the file.
const Video := preload("res://scripts/mpv_video_display.gd")
const Naming := preload("res://scripts/media_naming.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const G := preload("res://scripts/video_geometry.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var serial := 100
	var paired_next := false
	var opens: Array = [] # [uri, start, stereo, frame-sequential]
	var revisions: Array = []
	var pair: Dictionary = {}
	func mpv_supported() -> bool: return true
	func set_mpv_frame_sequential(enabled: bool) -> void: paired_next = enabled
	func open_mpv_video(uri: String, start: int, stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool = false, _tb: bool = false, _exact: bool = false) -> int:
		serial += 1; opens.append([uri, start, stereo, paired_next]); paired_next = false; return serial
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass
	func close_mpv_video(_id: int) -> void: pass
	func claim_mpv_pair(_id: int, _token: int) -> String: return JSON.stringify(pair)
	func acknowledge_mpv_pair(_id: int, _token: int) -> bool: return true
	func detach_mpv_pair(_id: int, _token: int) -> void: pass
	func revise_mpv_video(_id: int, stereo: bool, _alpha: bool, _profile: String, _position: int,
			depth: bool = false, _tb: bool = false, _exact: bool = false, _forward_keyframe: bool = false) -> int:
		serial += 1; revisions.append([stereo, depth]); return serial
	func set_mpv_audio(_id: int, _track: int, _volume: float, _muted: bool) -> bool: return true

class Layers extends "res://scripts/video_layer.gd":
	func update_session() -> void: pass
	func available() -> bool: return true
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func _apply(_count: int, _values: PackedFloat32Array, _orders := PackedInt32Array()) -> bool: return true

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: call_deferred("run")

var frame := 0
func present(video: Node, host: Host, width: int, height: int, stereo_mode: String, fps: String = "47.952") -> void:
	var session: int = video.media.session_id
	frame += 1
	host.pair = {"session_id": session, "logical_session_id": session, "generation": 1, "frame_id": frame,
		"slot_token": frame, "pts_us": 12000000 + frame * 41708, "width": width, "height": height, "color_target": "layer",
		"source_pts_verified": true, "format_revision": 1, "effect_revision": 1, "stereo_mode": stereo_mode,
		"alpha_requested": false, "inference_ran": false, "stereo_sbs": video.stereo_sbs}
	video._on_pair(session, JSON.stringify(host.pair)); video._present_pending()
	video._on_state(session, JSON.stringify({"state": "ready", "layer_active": true,
		"details": {"position_seconds": "12", "duration_seconds": "600", "container_fps": fps}}))

func player(directory: String) -> Array:
	var video := Video.new()
	for memory in [video.mode_memory, video.track_memory, video.subtitle_timing, video.audio_timing,
			video.whisper_memory, video.narration.memory, video.recent_files, video.bookmark_store]:
		memory.directory = directory.path_join(str(memory.get_instance_id()))
	root.add_child(video); video.set_process(false)
	var host := Host.new(); video.platform = host; video.video_layer = Layers.new(null)
	return [video, host]

func names() -> void:
	var flat := G.Geometry.FLAT
	check(Naming.from_name("Film_FS3D.mp4") == {"frame_sequential": true, "stereo": true, "top_bottom": false, "stereo_half": false, "geometry": flat},
		"FS3D in the name asks for frame pairing on a flat screen")
	check(Naming.from_name("Film frame-sequential 3D RL.mkv").get("swap", false) and Naming.from_name("Film.Frame_Seq.mkv").get("frame_sequential", false),
		"The long spellings work, and RL puts the right eye first")
	for ordinary in ["Film_48fps.mp4", "Film_3D_SBS.mp4", "Film_HFR_LR.mkv", "Film.FS.3D.mp4", "fs3dtest.mp4"]:
		check(not Naming.from_name(ordinary).has("frame_sequential"), ordinary + " is not taken for frame-sequential")
	check(not Naming.from_metadata("Review: FS3D glasses", {"web_handoff": true}).has("frame_sequential"),
		"A web page title never asks for frame pairing")
	check(Memory.valid_mode({"profile": "320x320", "geometry": 0, "stereo_sbs": true, "swap_eyes": false, "alpha_requested": false, "frame_sequential": true}),
		"The per-file record carries the choice")
	check(not Memory.valid_mode({"profile": "320x320", "geometry": 0, "stereo_sbs": true, "swap_eyes": false, "alpha_requested": false, "frame_sequential": 1}),
		"A malformed choice is refused")

func run() -> void:
	names()
	var directory := ProjectSettings.globalize_path("res://../../build/output/frame-sequential/cases-" + str(Time.get_ticks_usec()))
	Privacy.configure(Privacy.ALL); Privacy.configure_file_settings(Privacy.ALL); Privacy.vault = null
	var made := player(directory)
	var video: Node = made[0]; var host: Host = made[1]
	video.requested_play = true

	# 1. The name says so: paired from the first open, remembered with the file.
	var named := "file:///sdcard/Movies/Concert_FS3D.mp4"
	check(video.open_local(named, "Concert_FS3D.mp4"), "A named file opens")
	check(host.opens.back() == [named, 0, true, true] and video.frame_sequential and video.stereo_layout() == 1,
		"The name asks the backend to pair frames; the rest of the player sees full side by side")
	present(video, host, 3840, 1080, "sbsl")
	check(video.frame_sequential and video.stereo_sbs and video.frame_sequential_offered() and not video.frame_sequential_refused(),
		"Paired pictures keep the mode on")
	check(video.mode_memory.lookup(named).get("frame_sequential") == true, "The file's record keeps frame pairing")
	video.toggle_mode_lock()
	check(video.mode_lock.is_empty(), "Frame pairing is never locked for the files after it")
	check(video.toggle_eye_order() and video.swap_eyes and video.frame_sequential, "Swap eyes works on the paired picture")

	# 2. An ordinary 48 fps file stays 2D; the choice is offered only where it can apply.
	var plain := "file:///sdcard/Movies/Hobbit_48fps.mp4"
	check(video.open_local(plain, "Hobbit_48fps.mp4"), "An ordinary file opens")
	check(host.opens.back() == [plain, 0, false, false] and not video.frame_sequential and not video.swap_eyes, "No request without a signal")
	var count := host.opens.size()
	present(video, host, 1920, 1080, "")
	present(video, host, 1920, 1080, "")
	await process_frame
	check(host.opens.size() == count and not video.frame_sequential and not video.stereo_sbs, "An untagged 48 fps film keeps playing as 2D")
	check(video.frame_sequential_offered(), "A 1080p 48 fps file can be switched by hand")
	present(video, host, 1920, 1080, "", "23.976")
	check(not video.frame_sequential_offered(), "A 24 fps file is not offered frame pairing")
	present(video, host, 3840, 2160, "", "59.94")
	check(not video.frame_sequential_offered(), "Nor is a picture larger than one eye of the paired route")

	# 3. The viewer's own switch, then back to 2D.
	present(video, host, 1920, 1080, "", "47.952")
	video.set_frame_sequential(true)
	check(host.opens.size() == count + 1 and host.opens.back()[0] == plain and host.opens.back()[2] and host.opens.back()[3] and video.frame_sequential,
		"Choosing FS3D reopens the same file with frame pairing")
	check(host.opens.back()[1] >= 12000, "The reopen keeps the position")
	present(video, host, 3840, 1080, "sbsl")
	check(video.mode_memory.lookup(plain).get("frame_sequential") == true, "The viewer's choice is remembered")
	video.set_depth(false) # a revision waiting on the paired session must not outlive it
	video.set_frame_sequential(false)
	check(video._pending_revision.is_empty(), "Leaving frame pairing drops a revision meant for the paired session")
	check(host.opens.size() == count + 2 and not host.opens.back()[2] and not host.opens.back()[3] and not video.frame_sequential,
		"Choosing 2D reopens the file as the ordinary track it is")
	present(video, host, 1920, 1080, "")
	check(video.mode_memory.lookup(plain).get("frame_sequential") == false, "Turning it off is remembered too")

	# 4. The file tags itself: found after the 2D open, switched once, never against the viewer.
	var tagged := "file:///sdcard/Movies/Camcorder_0042.mp4"
	check(video.open_local(tagged, "Camcorder_0042.mp4"), "A tagged file opens")
	check(not host.opens.back()[3], "A tag is not known before the file plays")
	count = host.opens.size()
	present(video, host, 1920, 1080, "")
	present(video, host, 1920, 1080, "ar")
	present(video, host, 1920, 1080, "ar")
	await process_frame
	check(host.opens.size() == count + 1 and host.opens.back()[3] and video.frame_sequential and not video.swap_eyes,
		"The file's own signal switches to frame pairing once (the backend orders the eyes)")
	present(video, host, 3840, 1080, "sbsl")
	video.set_stereo_layout(0)
	count = host.opens.size()
	present(video, host, 1920, 1080, "ar")
	await process_frame
	check(host.opens.size() == count and not video.frame_sequential, "After the viewer chose 2D the tag no longer decides")
	check(video.open_local(tagged, "Camcorder_0042.mp4") and not host.opens.back()[3], "Nor on the next open")
	count = host.opens.size()
	present(video, host, 1920, 1080, "ar")
	await process_frame
	check(host.opens.size() == count and not video.frame_sequential, "The remembered 2D choice outlives the tag")

	# 5. Pairing refused by the backend: plain 2D, the choice shown unavailable, no loop.
	var large := "file:///sdcard/Movies/Trailer_4K_FS3D.mp4"
	check(video.open_local(large, "Trailer_4K_FS3D.mp4") and host.opens.back()[3], "The name asks")
	count = host.opens.size(); var revised := host.revisions.size()
	present(video, host, 3840, 2160, "", "59.94")
	check(not video.frame_sequential and not video.stereo_sbs and video.frame_sequential_refused(), "A file that cannot be paired plays as 2D")
	check(host.revisions.size() == revised + 1 and host.revisions.back()[0] == false, "The session is revised to 2D")
	check(video.frame_sequential_offered(), "The choice stays visible, unavailable")
	video.set_frame_sequential(true)
	present(video, host, 3840, 2160, "al", "59.94")
	await process_frame
	check(host.opens.size() == count and not video.frame_sequential, "Neither the viewer nor a tag retries a refused file")

	# 6. A 2D record from before the player could pair frames does not hide the name.
	var older := "file:///sdcard/Movies/Old_FS3D.mp4"
	video.mode_memory.remember(older, {"profile": video.profile, "geometry": 0, "stereo_sbs": false, "swap_eyes": false, "alpha_requested": false})
	check(video.open_local(older, "Old_FS3D.mp4") and host.opens.back()[3] and video.frame_sequential, "An earlier 2D record yields to the name")

	video.close_video(); video.free()
	print("Frame-sequential checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
