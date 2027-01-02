extends SceneTree

const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
var checks := 0
var failures: Array[String] = []

class InputMain extends "res://scripts/main.gd":
	var test_ray: Variant
	func _ray(_hand: String) -> Variant: return test_ray

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	var main := InputMain.new()
	# Direct pointer gestures below represent a hand pinch; physical video triggers are UI-only.
	main.hand_pointers["right_hand"] = preload("res://scripts/hand_pointer.gd").new()
	main.hand_pointers["right_hand"].source = "hand"
	main.settings_path = "user://flat-screen-test.cfg"
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	main.video = video
	video.local_uri = "file:///flat-test.mp4"
	video.media.begin(1)
	video.media.format = {"width": 1920, "height": 1080}
	var menu := Menu.new()
	menu.state_provider = main._menu_state
	menu.adjustment_requested.connect(main._on_playback_adjustment)
	menu.adjustment_committed.connect(main._save_playback_adjustments)
	root.add_child(menu)
	menu.set_process(false)
	main.player_menu = menu
	main.recent_menu = preload("res://scripts/library_menu.gd").new()
	main.recent_menu.visible = false
	# Verify the visible per-eye aspect, including anamorphic PAR without double correction.
	for case in [[1920, 1080, 1.0, 1, 8.0/9.0], [1920, 1080, 1.0, 2, 32.0/9.0],
		[1920, 1080, 1.0, 3, 16.0/9.0], [1920, 1080, 1.0, 4, 16.0/9.0],
		[1920, 1080, 2.0, 1, 16.0/9.0], [1920, 1080, 2.0, 3, 16.0/9.0],
		[1920, 1080, 0.5, 2, 16.0/9.0], [1920, 1080, 0.5, 4, 16.0/9.0],
		[3840, 1080, 1.0, 1, 16.0/9.0], [1920, 2160, 1.0, 2, 16.0/9.0]]:
		video.media.format = {"width": case[0], "height": case[1], "pixel_aspect": case[2]}
		video.set_stereo_layout(case[3])
		video._apply_geometry()
		check(is_equal_approx(video._flat.size.x / video._flat.size.y, case[4]), "Flat visible aspect " + str(case))
	video.stereo_half = false
	video.media.format = {"width": 1920, "height": 1080}
	var eye := Vector3(0, 1.6, 0)
	for mode in ["2d", "sbs", "tb", "depth", "warped_depth"]:
		video.stereo_sbs = mode in ["sbs", "tb"]
		video.top_bottom = mode == "tb"
		video.depth_requested = mode in ["depth", "warped_depth"]
		video.depth_enabled = video.depth_requested
		video._binding.warped = mode == "warped_depth"
		# A warped picture always comes with the bridge pair that sized it.
		video._binding.ticket = {"width": 1920, "height": 1080} if video._binding.warped else {}
		for curve in [0.0, 60.0]:
			video.screen_curve = curve
			video.screen_distance = 2.0
			video.screen_scale = 1.0
			video.flat_pose = Transform3D(Basis(), eye + Vector3(0, 0, -2))
			video._apply_geometry()
			video.panel.visible = true
			var size: Vector2 = video._flat.size
			var bend: Vector3 = video.screen_corner(1)
			menu.toggle() if not menu.visible else menu.refresh()
			main.test_ray = [eye, Vector3.FORWARD]
			main._on_pointer_button("trigger_click", "right_hand")
			check(not menu.visible and main._grab.get("hid_menu", false), "%s screen press closes controls" % mode)
			main._update_flat_grab_stick(Vector2(0, 1), Vector2.ZERO, 0.4)
			check(video.screen_scale == 1.0 and video.screen_distance == 2.0, "Other hand cannot push the held screen")
			main._update_flat_grab_stick(Vector2.ZERO, Vector2(0, 1), 0.4)
			check(video.screen_scale == 1.0 and is_equal_approx(video.screen_distance, main.InterfaceMove.pushed(2.0, 0.6)), "%s shared held-pointer distance helper pushes away without scaling" % mode)
			video._apply_geometry() # Next native frame must retain the new mesh and pose.
			check(video._flat.size.is_equal_approx(size) and is_equal_approx(video.panel.global_position.distance_to(eye), main.InterfaceMove.pushed(2.0, 0.6)), "%s presented frame preserves size and changed distance" % mode)
			check(video.screen_corner(1).is_equal_approx(bend), "Held-pointer movement preserves the curved screen shape")
			main._update_flat_grab_stick(Vector2.ZERO, Vector2(0, -1), 0.4)
			check(is_equal_approx(video.screen_scale, 1) and is_equal_approx(video.screen_distance, 2), "%s down pulls closer symmetrically" % mode)
			main._on_pointer_release("trigger_click", "right_hand")
			check(main._grab.is_empty() and not menu.visible, "Release finishes without reopening controls")
			for corner in [1, 3]:
				menu.visible = true; menu.refresh()
				video.set_screen_scale(1)
				var hit: Vector3 = video.panel.to_global(video.screen_corner(corner))
				main.test_ray = [eye, (hit - eye).normalized()]
				main._begin_grab("right_hand", true)
				check(main._grab.has("resize"), "%s curve %s corner %s begins resize" % [mode, curve, corner])
				main._update_corner_hover()
				check(video._handles[corner].visible, "Active corner bracket is visible")
				main.test_ray = [eye, (video.panel.to_global(Vector3(video.screen_corner(corner).x * 1.5, video.screen_corner(corner).y * 1.5, 0)) - eye).normalized()]
				main._update_grab()
				check(video.screen_scale > 1 and is_equal_approx(video.screen_distance, 2), "%s corner grows without moving distance" % mode)
				main._on_pointer_release("trigger_click", "right_hand")
			menu.dismiss()
			video.set_screen_scale(1)
			main._grab = {"hand": "right_hand", "moved": false}
			menu.toggle()
			main._update_flat_grab_stick(Vector2.ZERO, Vector2(0, 1), 1)
			check(video.screen_scale == 1, "Open menu blocks held stick playback action")
			main._grab = {}
			menu.section = 1
			menu.refresh()
			menu._activate(Menu.SCREEN_SETTINGS)
			check(menu._adjustment == "screen", "%s opens distance editor" % mode)
			# The − and + buttons occupy the ends of the old full-width track.
			var distance_row: Dictionary = menu._adjust_rows[450]
			var distance_y: float = distance_row.button.node.position.y
			menu.press_pointer("right_hand", menu.to_global(Vector3(distance_row.left + distance_row.width, distance_y, 1)), -menu.global_basis.z, true)
			check(video.screen_distance == 50 and is_equal_approx(video.panel.global_position.distance_to(eye), 50) and video.screen_scale == 1, "Distance slider moves screen without scaling")
			menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
			var saved := ConfigFile.new()
			check(saved.load(main.settings_path) == OK and saved.get_value("screen", "distance") == 50, "Distance saves on release")
			menu.press_pointer("right_hand", menu.to_global(Vector3(distance_row.left, distance_y, 1)), -menu.global_basis.z, true)
			menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
			check(is_equal_approx(video.screen_distance, 0.1) and is_equal_approx(video.panel.global_position.distance_to(eye), 0.1) and video.screen_scale == 1, "%s distance slider reaches 0.1m without resizing" % mode)
			check(saved.load(main.settings_path) == OK and is_equal_approx(saved.get_value("screen", "distance"), 0.1), "0.1m distance saves on release")
			var size_row: Dictionary = menu._adjust_rows[451]
			var aspect: float = video._flat.size.x / video._flat.size.y
			menu.press_pointer("right_hand", menu.to_global(Vector3(size_row.left, size_row.button.node.position.y, 1)), -menu.global_basis.z, true)
			menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
			check(is_equal_approx(video.screen_scale, 0.05) and menu._adjust_rows[451].label.text == "5%" and is_equal_approx(video.screen_distance, 0.1), "%s size slider reaches 5%% without moving distance" % mode)
			check(is_equal_approx(video._flat.size.x / video._flat.size.y, aspect), "5% size preserves per-eye aspect")
			check(saved.load(main.settings_path) == OK and is_equal_approx(saved.get_value("screen", "scale"), 0.05), "5% size saves on release")
			video.set_screen_scale(1)
			var default_x: float = distance_row.left + distance_row.width * Menu.ScreenPresets.slider_fraction(2.0, distance_row.span)
			menu.press_pointer("right_hand", menu.to_global(Vector3(default_x, distance_y, 1)), -menu.global_basis.z, true)
			menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
			check(is_equal_approx(video.screen_distance, 2), "2m slider restores default distance")
			menu._activate(Menu.SCREEN_SHAPE_GROUP)
			var curve_row: Dictionary = menu._adjust_rows[Menu.SCREEN_CURVE_SLIDER]
			var curve_y: float = curve_row.knob.position.y
			var curve_knob: Object = curve_row.knob
			menu.press_pointer("right_hand", menu.to_global(Vector3(curve_row.left + curve_row.width * 0.5, curve_y, 1)), -menu.global_basis.z, true)
			menu.refresh_values()
			check(menu.has_pointer_capture() and menu._adjust_rows[Menu.SCREEN_CURVE_SLIDER].knob == curve_knob and is_equal_approx(video.screen_curve, 90), "Curve previews without rebuilding the active slider: capture=%s same=%s angle=%s" % [menu.has_pointer_capture(), menu._adjust_rows[Menu.SCREEN_CURVE_SLIDER].knob == curve_knob, video.screen_curve])
			menu.update_pointer("right_hand", menu.to_global(Vector3(curve_row.left + curve_row.width, curve_y, 1)), -menu.global_basis.z, true)
			check(video.screen_curve == 180 and not menu.allows_playback_sticks(), "Curve slider reaches 180 degrees and captures playback sticks")
			menu.release_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, true)
			check(saved.load(main.settings_path) == OK and saved.get_value("screen", "curve_degrees") == 180, "Arc degrees save on slider release")
			menu.dismiss()
	main._grab = {"hand": "right_hand", "moved": false}
	main._update_flat_grab_stick(Vector2.ZERO, Vector2(0, 1), 100)
	check(video.screen_distance == video.DISTANCE_LIMITS.y and video.screen_scale == 1, "Upper distance limit without scaling")
	main._update_flat_grab_stick(Vector2.ZERO, Vector2(0, -1), 100)
	check(video.screen_distance == video.DISTANCE_LIMITS.x and video.screen_scale == 1, "Lower distance limit without scaling")
	# A rotated 0.1m placement can land just below the limit due to float precision.
	video.set_flat_world_pose(Transform3D(Basis.IDENTITY, eye + Vector3(0.06, 0, -0.08) * 0.999999))
	var close_position := video.panel.global_position
	main._turn_picture(0.05, 0)
	check(not video.panel.global_position.is_equal_approx(close_position) and is_equal_approx(video.panel.global_position.distance_to(eye), 0.1), "Screen can turn at the rounded 0.1m limit")
	main._push_screen(0.1)
	check(is_equal_approx(video.screen_distance, 0.2) and is_equal_approx(video.panel.global_position.distance_to(eye), 0.2), "Screen can move away again at the rounded 0.1m limit")
	video.set_flat_world_pose(Transform3D(Basis.IDENTITY, eye + Vector3(0.06, 0, -0.08) * 0.999999))
	video.set_screen_scale(0.05)
	main._reset_picture()
	check(is_equal_approx(video.panel.global_position.distance_to(eye), 2) and video.screen_distance == 2 and video.screen_scale == 1, "Reset at 0.1m and 5% restores both physical distance and size")
	var distance_before: float = video.screen_distance
	main._grab = {}
	video.geometry = 1
	menu.toggle()
	menu.section = 1
	menu.refresh()
	menu._activate(Menu.SCREEN_SETTINGS)
	check(menu._adjustment == "screen" and not menu._adjust_rows.values().any(func(row): return row.key == "screen_distance"), "Immersive projection disables flat distance")
	main._on_playback_adjustment("screen_distance", 5)
	check(is_equal_approx(video.screen_distance, distance_before), "Immersive adjustment cannot change flat screen")
	menu.free()
	main.recent_menu.free()
	main.free()
	video.free()
	for failure in failures: push_error(failure)
	print("Flat screen controls: %s (%d)" % ["passed" if failures.is_empty() else "failed", checks])
	quit(0 if failures.is_empty() else 1)
