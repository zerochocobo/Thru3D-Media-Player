extends SceneTree
## A VR film's cut-out person lies on the 50 m sphere: every room kept behind it has to be drawn first.
const HostTest := preload("res://tests/test_player_menu.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")

class SupportedDisplay extends XrDisplay:
	func supports_passthrough() -> bool: return true

class Harness extends "res://scripts/main.gd":
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true

var checks := 0
var failures: Array[String] = []

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failures.append(label)
	printerr("FAIL: " + label)

func _run() -> void:
	var folder := ProjectSettings.globalize_path("res://../../build/output/person-rooms")
	DirAccess.make_dir_recursive_absolute(folder)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	config.save(folder.path_join("settings.cfg"))
	var viewport := SubViewport.new()
	viewport.size = Vector2i(640, 400)
	viewport.own_world_3d = true
	root.add_child(viewport)
	var main: Node3D = Harness.new()
	main.settings_path = folder.path_join("settings.cfg")
	main.display = SupportedDisplay.new()
	viewport.add_child(main)
	main.set_process(false)
	main.video.set_process(false)
	main.photo.set_process(false)
	main.report_timer.stop()
	var video: Node3D = main.video
	video.history_enabled = false
	main.photo.history_enabled = false
	video.mode_memory = Memory.new(folder.path_join("modes.cfg"))
	video.recent_files = Catalog.new(folder.path_join("recent.cfg"))
	video.platform = HostTest.Host.new()
	video.local_uri = "file:///person.mp4"
	video.media.begin(7)
	video.media.state = "playing"
	video.media.format.width = 3840
	video.media.format.height = 1920
	video._waiting_first = false
	video.requested_play = true
	video.panel.visible = true
	for id in ["cinema", "magic_cottage", "christmas_cabin", "dark"]:
		main.scenery.select("global", id)
		var end := Time.get_ticks_msec() + 20000
		while (main.scenery.library.busy or not main.scenery._pending.is_empty()) and Time.get_ticks_msec() < end: await process_frame
		check(main.background.choice == id, "Selected: " + id)
		for geometry in [1, 2, 3]:
			var label := "%s, geometry %d: " % [id, geometry]
			video.geometry = geometry
			video.alpha_requested = true
			video._apply_geometry()
			main._on_setting_changed("alpha_keep_background", true)
			main._update_background()
			check(main._room_visible() == (id != "dark") and not main.display.applied_passthrough, label + "the scene is kept")
			check(video._cinema_alpha_overlay == (id != "dark"), label + "the person is drawn before the room's walls")
			main._on_setting_changed("alpha_keep_background", false)
			main._update_background()
			check(not main._room_visible() and not video._cinema_alpha_overlay, label + "nothing to draw before once the room is let go")
			main._on_setting_changed("alpha_keep_background", true)
			video.alpha_requested = false
			main._update_background()
			check(not video._cinema_alpha_overlay and not main._room_visible(), label + "an uncut film hides the room as ever")
		video.geometry = 0
		video.alpha_requested = true
		video._apply_geometry()
		main._update_background()
		# A flat person has a real place among the attic's furniture; only the cinema puts it over everything.
		check(video._cinema_alpha_overlay == (id == "cinema"), id + ": a flat person keeps its place in the room")
		video.alpha_requested = false
		main._update_background()
	print("PERSON_ROOMS checks=", checks, " failures=", failures.size())
	main.queue_free()
	for i in 4: await process_frame
	quit(1 if failures else 0)
