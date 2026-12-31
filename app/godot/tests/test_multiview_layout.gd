extends SceneTree
## Two-view HEVC (spatial video): the first open shows one view and the file is opened again for both. Whether the
## picture carries two views is known only once the copy has drawn one, which can be after the first frame report.
## The film must end side by side whichever comes first (Quest 3, 2026-12-31: 2 of 6 recordings stayed flat).
const Video := preload("res://scripts/mpv_video_display.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const G := preload("res://scripts/video_geometry.gd")
var checks := 0
var failures: Array[String] = []
var frame := 0

class Host extends RefCounted:
	var serial := 100
	var opens: Array = [] # [uri, start, stereo]
	var revisions: Array = [] # [stereo, depth]
	var pair: Dictionary = {}
	func mpv_supported() -> bool: return true
	func set_mpv_multiview(_uri: String) -> void: pass
	func open_mpv_video(uri: String, start: int, stereo: bool, _profile: String, _alpha: bool, _vulkan: bool,
			_depth: bool = false, _tb: bool = false, _exact: bool = false) -> int:
		serial += 1; opens.append([uri, start, stereo]); return serial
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

## [views]: 0 an ordinary film, 1 two views in the file but one on show, 2 both side by side.
func present(video: Node, host: Host, views: int, reopen: bool = false) -> void:
	var session: int = video.media.session_id
	frame += 1
	host.pair = {"session_id": session, "logical_session_id": session, "generation": 1, "frame_id": frame,
		"slot_token": frame, "pts_us": 1000000 + frame * 33333, "width": 3840 if views == 2 else 1920, "height": 1080, "color_target": "layer",
		"source_pts_verified": true, "format_revision": 1, "effect_revision": 1, "stereo_mode": "",
		"alpha_requested": false, "inference_ran": false, "stereo_sbs": video.stereo_sbs, "multiview": views > 0, "spatial_video": views == 2}
	if reopen: host.pair.multiview_reopen = true
	video._on_pair(session, JSON.stringify(host.pair)); video._present_pending()

func report(video: Node, mode: Dictionary = {}) -> void:
	var details := {"position_seconds": "1", "duration_seconds": "4", "container_fps": "29.97"}
	if not mode.is_empty(): details.capture_mode = JSON.stringify(mode)
	video._on_state(video.media.session_id, JSON.stringify({"state": "ready", "layer_active": true, "details": details}))

func player(directory: String) -> Array:
	var video := Video.new()
	for memory in [video.mode_memory, video.track_memory, video.subtitle_timing, video.audio_timing,
			video.whisper_memory, video.narration.memory, video.recent_files, video.bookmark_store]:
		memory.directory = directory.path_join(str(memory.get_instance_id()))
	root.add_child(video); video.set_process(false)
	var host := Host.new(); video.platform = host; video.video_layer = Layers.new(null)
	video.requested_play = true
	return [video, host]

func side_by_side(video: Node) -> bool:
	return video.is_spatial_video() and video.stereo_sbs and not video.top_bottom and not video.stereo_half \
		and video.geometry == G.Geometry.FLAT and not video.depth_requested

func run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/multiview-layout/cases-" + str(Time.get_ticks_usec()))
	Privacy.configure(Privacy.ALL); Privacy.configure_file_settings(Privacy.ALL); Privacy.vault = null
	var made := player(directory)
	var video: Node = made[0]; var host: Host = made[1]
	var recorded := {"version": 1, "geometry": 0, "stereo_sbs": true, "top_bottom": false, "stereo_half": false, "swap_eyes": false, "fisheye_fov": 180}
	# Which open hears of the recording's own mode, and how many one-view reports come before the two-view one.
	for conversion in [false, true]:
		video.default_auto_depth = conversion
		for mode_at in ["never", "before the first frame", "after the second open"]:
			for late in [0, 1, 3]:
				var label := "Conversion %s, recorded mode %s, %d one-view reports" % [conversion, mode_at, late]
				var uri := "file:///sdcard/Movies/Thru3D/recording_%d.mkv" % checks
				var opened: int = host.opens.size()
				check(video.open_local(uri, uri.get_file()), label + ": opens")
				if mode_at == "before the first frame": report(video, recorded)
				present(video, host, 1, true)
				await process_frame
				await process_frame
				# Conversion by default asks for the eye buffer in between, as for any flat film.
				check(host.opens.size() == opened + (3 if conversion and mode_at != "before the first frame" else 2)
					and host.opens.back()[0] == uri, label + ": opened again for both views")
				opened = host.opens.size()
				for index in late: present(video, host, 1)
				if mode_at == "after the second open": report(video, recorded)
				present(video, host, 2)
				check(side_by_side(video), label + ": both views are side by side")
				present(video, host, 2)
				var revisions: int = host.revisions.size()
				for index in 3: present(video, host, 2)
				report(video, recorded if mode_at != "never" else {})
				check(side_by_side(video) and host.revisions.size() == revisions, label + ": it stays, without revising again")
				check(host.revisions.is_empty() or host.revisions.back() == [true, false], label + ": the backend was asked for the pair last")
				check(host.opens.size() == opened, label + ": no further reopen")
				var kept: Dictionary = video.mode_memory.lookup(uri)
				check(kept.get("stereo_sbs") == true and kept.get("multiview") == true, label + ": remembered as the pair it is")
				# Opened later: the record already knows, whatever arrives first.
				check(video.open_local(uri, uri.get_file()), label + ": opens later")
				for index in late: present(video, host, 1)
				present(video, host, 2)
				check(side_by_side(video), label + ": and is side by side again")
	video.default_auto_depth = false
	# A record an earlier version left flat heals.
	var stuck := "file:///sdcard/Movies/Thru3D/recording_stuck.mkv"
	video.mode_memory.remember(stuck, {"geometry": 0, "stereo_sbs": false, "swap_eyes": false, "alpha_requested": false, "profile": "320x320", "multiview": true})
	check(video.open_local(stuck, "recording_stuck.mkv") and not video.stereo_sbs, "The old flat record is read")
	present(video, host, 1); present(video, host, 2)
	check(side_by_side(video) and video.mode_memory.lookup(stuck).get("stereo_sbs") == true, "The old flat record is put right")
	# Ordinary films are never touched by the later reports.
	video.match_frames = false
	var plain := "file:///sdcard/Movies/plain.mkv"
	check(video.open_local(plain, "plain.mkv"), "An ordinary film opens")
	var asked: int = host.revisions.size()
	for index in 4: present(video, host, 0)
	check(not video.is_spatial_video() and not video.stereo_sbs and host.revisions.size() == asked, "An ordinary film stays 2D and is not revised")
	video.set_stereo_layout(1)
	for index in 3: present(video, host, 0)
	check(video.stereo_sbs and not video.is_spatial_video(), "The viewer's own layout stays")
	video.free()
	for failure in failures: push_error(failure)
	print("Two-view layout: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
