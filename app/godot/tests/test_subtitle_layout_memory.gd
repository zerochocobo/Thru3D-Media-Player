extends SceneTree

const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Existing := preload("res://tests/test_subtitle_effect_recovery.gd")
const LOCAL := "file:///subtitle-layout/A.mp4"
const NETWORK := "smb://server/films/B.mp4"

class Host extends Existing.Host:
	func revise_mpv_video(_id: int, _stereo: bool, _alpha: bool, _profile: String, _position: int,
		_depth: bool = false, _tb: bool = false, _exact: bool = false, _forward_keyframe: bool = false) -> int: return 1

var failures: Array[String] = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()

func start_player(directory: String) -> Node:
	var main := Main.new()
	main.settings_path = directory.path_join("settings.cfg")
	if FileAccess.file_exists(main.settings_path):
		check(main.settings.load(main.settings_path) == OK, "Read saved settings on startup")
	var video := Video.new()
	main.video = video
	for memory in [video.mode_memory, video.picture_memory, video.track_memory, video.subtitle_layout_memory,
		video.subtitle_timing, video.subtitle_encoding, video.audio_timing, video.whisper_memory,
		video.narration.memory, video.listening.memory, video.recent_files, video.bookmark_store]:
		memory.directory = directory
	video.history_enabled = false
	video.layer_enabled = false
	main._restore_subtitle_settings()
	root.add_child(video)
	video.set_process(false)
	video.platform = Host.new()
	return main

func stop_player(main: Node) -> void:
	main.video.close_video()
	main.video.free()
	main.free()

func run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/depth-subtitles/global-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	Privacy.configure("none")
	Privacy.configure_file_settings("all")
	var main := start_player(directory)
	var video: Node = main.video
	var stable_usb := "usb://stable/" + "a".repeat(64) + "/Movie.mp4"
	var legacy: RefCounted = video.subtitle_layout_memory
	check(legacy.remember(LOCAL, {"below_screen": true}) and legacy.remember(stable_usb, {"below_screen": false}) and legacy.save(), "Seed conflicting choices from the per-file version")

	check(video.open_local(LOCAL, "A.mp4") and not video.depth_subtitles_below(), "Without a global choice even an old file starts with the default")
	main.settings.set_value("subtitles", "flat_position", 0.67)
	main._restore_subtitle_settings()
	main._on_player_setting("subtitle_below_screen", true)
	check(video.depth_subtitles_below(), "Enabling from the player menu takes effect immediately")
	check(video.open_local(NETWORK, "B.mp4") and video.depth_subtitles_below(), "A different video inherits the global choice")
	check(legacy.lookup(NETWORK).is_empty(), "Opening a new video creates no subtitle layout record")
	video._reopen_at(1000, false)
	check(video.depth_subtitles_below(), "Reopening the video output keeps the preference")
	stop_player(main)

	main = start_player(directory)
	video = main.video
	check(video.open_local("usb://mount/Movie.mp4", "Movie.mp4") and video.depth_subtitles_below(), "A fresh player restores enabled from disk")
	video._on_state(video.media.session_id, JSON.stringify({"state": "ready", "subtitle_memory_id": stable_usb}))
	check(video.depth_subtitles_below(), "A late USB identity with an old off record cannot override enabled")
	video.discard_file_settings()
	check(video.depth_subtitles_below(), "Clearing file preferences preserves the global layout")
	video.geometry = video.Geometry.Geometry.EQUIRECT_360
	main._on_player_setting("subtitle_below_screen", false)
	check(not video.depth_subtitles_below() and video.subtitle_below_screen, "An unavailable mode hides the layout and preserves the preference")
	video.geometry = video.Geometry.Geometry.FLAT
	check(video.depth_subtitles_below(), "Returning to flat playback reapplies the preference")

	var cast_view: Dictionary = video.capture_cast_view()
	Privacy.configure_file_settings("none")
	check(video.open_local(NETWORK, "Temporary playback", 0, false) and video.depth_subtitles_below(), "Temporary playback inherits the choice with per-file memory disabled")
	main._on_player_setting("subtitle_below_screen", false)
	check(not video.depth_subtitles_below(), "Disabling from the player menu takes effect immediately")
	video.open_local(LOCAL, "A.mp4")
	video.restore_cast_view(cast_view)
	check(not video.depth_subtitles_below(), "Returning from casting keeps the latest global choice")
	stop_player(main)

	Privacy.configure_file_settings("all")
	main = start_player(directory)
	video = main.video
	check(main.settings.get_value("subtitles", "below_screen", true) == false and video.open_local(LOCAL, "A.mp4") and not video.depth_subtitles_below(), "Explicit off survives restart and overrides an old on record")
	check(is_equal_approx(video.subtitle_flat_position, 0.67), "The original in-screen vertical position survives both toggles")
	stop_player(main)
	Privacy.configure("all")
	for failure in failures: print("FAIL: " + failure)
	print("Subtitle layout memory: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
