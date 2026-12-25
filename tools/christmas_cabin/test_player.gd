extends "res://tests/test_cinema_player_integration.gd"
## Run through the normal scene selector and playback controls. With a movie path after
## --, also open it using the repository's desktop FFmpeg adapter and save a GPU frame.

const DesktopVideo := preload("res://scripts/environments/cinema_desktop_video.gd")
const DesktopFiles := preload("res://scripts/environments/cinema_desktop_files.gd")

class MovieMain extends InputMain:
	func _create_video_display() -> Node3D:
		return DesktopVideo.new()

func _select_scene(id: String) -> void:
	main.scenery.select("global", id)
	var deadline := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < deadline:
		await process_frame
		if main.background.choice != id: continue
		if id == "christmas_cabin" and (not main.christmas_cabin or main.ShaderWarmup.covering(main.christmas_cabin)): continue
		if not main.shader_warmup.busy(): break
	main._update_background()
	main._sync_cinema_screen()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var modern := args.has("modern")
	if modern: args.remove_at(args.find("modern"))
	var movie := not args.is_empty()
	output = ProjectSettings.globalize_path("res://../../build/output/christmas-cabin/" + ("decoder" if movie else "player"))
	if modern: output = output.path_join("modern")
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("ui", "layout", "modern" if modern else "classic")
	config.set_value("appearance", "background", "dark")
	config.set_value("appearance", "cinema_picture_size", 0.65)
	config.set_value("screen", "curve_degrees", 27.)
	config.set_value("magic_cottage", "curve_degrees", 75.)
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1536, 864)
	viewport.own_world_3d = true
	if DisplayServer.get_name() != "headless":
		viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	main = MovieMain.new() if movie else InputMain.new()
	main.settings_path = output.path_join("settings.cfg")
	main.display = SupportedDisplay.new()
	viewport.add_child(main)
	check(main.ui_prefs.modern() == modern, "Exercise requested layout")
	main.report_timer.stop()
	main.video.history_enabled = false
	_close_menus()
	await _select_scene("christmas_cabin")
	check(main.christmas_cabin != null and main.christmas_cabin.visible, "Picker opens the independent room")
	if main.christmas_cabin == null:
		await _finish_cabin()
		return
	check(main.christmas_cabin.get_node("WinterPicture").visible, "Idle wall shows the snowy village")
	if movie:
		check(main.video.open_local(DesktopFiles.video_uri(args[0]), "Cabin test"), "Desktop decoder accepts the movie")
		var deadline := Time.get_ticks_msec() + 12000
		while Time.get_ticks_msec() < deadline and main.video.media.state != "playing":
			await process_frame
		check(main.video.media.state == "playing" and main.video.material.get_shader_parameter("color_texture") is Texture2D,
			"Decoded video texture reaches the production screen")
		var start_ms: int = main.video.control.display_position_ms()
		var progress_deadline := Time.get_ticks_msec() + 3500
		while Time.get_ticks_msec() < progress_deadline and main.video.control.display_position_ms() < start_ms + 250:
			await process_frame
		check(main.video.control.display_position_ms() >= start_ms + 250, "Movie advances on the wall")
		main.video.toggle_play()
	else:
		main.video.platform = HostTest.Host.new()
		main.video.set_process(false)
		main.video.local_uri = "file:///cabin-test.mp4"
		main.video.media.begin(7)
		main.video.media.state = "playing"
		main.video.requested_play = true
		main.video._waiting_first = false
		main.video.media.format.width = 1920
		main.video.media.format.height = 1080
		main.video._apply_geometry()
		main.video.panel.visible = true
	main._sync_cinema_screen()
	check(main._cabin_picture_active(), "The flat movie owns the fixed cabin screen")
	check(not main.christmas_cabin.get_node("WinterPicture").visible, "No village or snowfall leaks into the movie margins")
	var anchor: Transform3D = main.video.panel.global_transform
	check(main.christmas_cabin.to_local(anchor.origin).is_equal_approx(Vector3(0, 1.75, -4.725)), "Video is centred on the modelled wall")
	check(main.christmas_cabin.to_local(main.xr_camera.global_position).is_equal_approx(Vector3(0, 1.15, 1.82)), "Eye starts at the fixed seat")
	check(is_equal_approx(main._cinema_picture_size(), 0.85), "First visit has space to enlarge")
	main._show_player_menu()
	var menu = main.player_menu
	menu._activate(menu.SCREEN_SETTINGS)
	var row: Dictionary = menu._adjust_rows.get(450, {})
	check(row.get("key") == "cabin_screen_distance" and row.span.is_equal_approx(Vector3(3., 6.545, .1)),
		"The playback screen panel offers the cabin distance range")
	check(menu._adjust_rows.has(menu.CINEMA_PICTURE_SIZE) and is_equal_approx(menu._adjustment_default("cinema_picture_size"), 85.)
		and is_equal_approx(menu._adjustment_default("cabin_screen_distance"), 6.545),
		"Playback size and distance reset to the same values as the room panel")
	_close_menus()
	if not movie:
		_check_corner_drag(anchor)
		_check_distance_controls()
		_check_room_curve("christmas_cabin", 120.)
		_check_corner_drag(anchor)
		_check_arc_clearance()
		main._on_player_setting("screen_curve", 0.)
		_check_rotation_controls(anchor)
		if DisplayServer.get_name() != "headless": await _check_rotated_visibility()
	_close_menus()
	if movie and DisplayServer.get_name() != "headless":
		main.xr_camera.fov = 65
		main.xr_camera.look_at(anchor.origin, Vector3.UP)
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var frame := viewport.get_texture().get_image()
		frame.save_jpg(output.path_join("movie.jpg"), 0.94)
		var centre := Vector2i(main.xr_camera.unproject_position(anchor.origin))
		var lit_samples := 0
		for y in [-45, 0, 45]:
			for x in [-80, 0, 80]:
				if frame.get_pixelv(centre + Vector2i(x, y)).get_luminance() > 0.025:
					lit_samples += 1
		check(lit_samples >= 3, "Rendered movie pixels are visible on the screen", lit_samples)
		main._on_playback_adjustment("screen_rotation", 90.)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_jpg(output.path_join("movie-rotated.jpg"), .94)
		check(main.video.screen_rotation == 90. and _mesh_clear(), "Decoded film turns on the wall")
		main._on_playback_adjustment("screen_rotation", 0.)
	var original_pose: Transform3D = main.xr_camera.transform
	main.xr_camera.position += Vector3(0.14, 0.03, 0.05)
	main._update_view_follow()
	main._sync_cinema_screen()
	check(main.video.panel.global_transform.is_equal_approx(anchor), "Head movement leaves the video attached to the wall")
	main.xr_camera.transform = original_pose
	for pct in [100.0, 40.0, 70.0]:
		main._on_player_setting("cinema_picture_size", pct)
		main._sync_cinema_screen()
		check(is_equal_approx(main._cinema_picture_size(), pct / 100.0), "Player control resizes to %s percent" % pct)
		check(main.video.panel.global_transform.is_equal_approx(anchor), "Resizing preserves the wall anchor")
		check(main.video._flat.size.x <= 5.181 and main.video._flat.size.y <= 3.001, "Picture stays within the reserved area")
	if not movie:
		main._on_player_setting("cinema_picture_size", 100.0)
		for format_size in [Vector2i(1920, 1080), Vector2i(2390, 1000), Vector2i(1080, 1920), Vector2i(1440, 1080)]:
			main.video.media.format.width = format_size.x
			main.video.media.format.height = format_size.y
			main.video._apply_geometry()
			main._sync_cinema_screen()
			var expected := Vector2(format_size) * minf(5.18 / format_size.x, 3.0 / format_size.y)
			check(main.video._flat.size.is_equal_approx(expected), "Full picture fits %s" % format_size, main.video._flat.size)
			main._on_playback_adjustment("screen_rotation", -90.)
			expected = Vector2(format_size) * minf(5.18 / format_size.y, 3.0 / format_size.x)
			check(main.video._flat.size.is_equal_approx(expected), "Quarter turn fits %s" % format_size, main.video._flat.size)
			main._on_playback_adjustment("screen_rotation", 0.)
		main._on_player_setting("cinema_picture_size", 70.0)
		main._on_player_setting("screen_curve", 120.)
	main._show_player_menu()
	main._sync_cinema_screen()
	check(main.video.panel.global_transform.is_equal_approx(anchor), "Opening controls preserves the screen pose")
	_close_menus()
	main._on_setting_changed("cabin_screen_distance", 4.3)
	if not movie: main._on_playback_adjustment("screen_rotation", -37.)
	await _select_scene("dark")
	check(main.christmas_cabin == null and main._cinema_screen_saved.is_empty(), "Leaving releases the room and returns ordinary placement")
	check(main._menu_state().cabin_distance_range == Vector3.ZERO, "Ordinary playback has no cabin distance controls")
	if not movie: check(is_equal_approx(main.video.screen_curve, 27.), "Leaving the cabin restores the ordinary arc")
	if not movie: check(is_zero_approx(main.video.screen_rotation), "Cabin angle stays out of the free screen")
	main._on_player_setting("cabin_screen_reset", true)
	check(is_equal_approx(main.settings.get_value("appearance", "cinema_picture_size"), 0.65), "Cinema retains its own picture size")
	await _select_scene("christmas_cabin")
	check(is_equal_approx(main._cinema_picture_size(), 0.70), "Returning restores cabin zoom")
	check(is_equal_approx(main.video.screen_distance, 4.3), "Returning restores cabin distance independently")
	if not movie:
		check(main.video.screen_rotation == -37. and _mesh_clear(), "Returning restores the cabin angle and fits the curved mesh")
		check(is_equal_approx(main.video.screen_curve, 120.) and main.settings.get_value("magic_cottage", "curve_degrees") == 75.,
			"Cabin arc survives re-entry independently of the attic")
	main._save_background_preferences()
	var reloaded := ConfigFile.new()
	reloaded.load(main.settings_path)
	check(is_equal_approx(reloaded.get_value("appearance", "cabin_screen_distance"), 4.3)
		and is_equal_approx(reloaded.get_value("appearance", "cabin_picture_size"), 0.70), "Both cabin settings survive reloading from disk")
	# Android keeps local_uri for history. The desktop FFmpeg adapter clears it,
	# so exercise the regular player's stop action with the test platform as well.
	var uri: String = main.video.local_uri
	var village: MeshInstance3D = main.christmas_cabin.get_node("WinterPicture")
	main._on_menu_action("stop")
	await process_frame
	main._sync_cinema_screen()
	if not movie:
		check(not uri.is_empty() and main.video.local_uri == uri, "The closed video retains its history URI")
	check(not main.video.panel.visible and not main._cabin_picture_active(), "Stop releases the cabin screen")
	check(village.is_visible_in_tree() and main._cinema_screen_saved.is_empty(), "Stop restores the village without re-entering the room")
	_close_menus()
	if DisplayServer.get_name() != "headless":
		main.xr_camera.fov = 65
		main.xr_camera.look_at(village.global_position, Vector3.UP)
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var restored := viewport.get_texture().get_image()
		restored.save_jpg(output.path_join("after-stop.jpg"), .94)
		var centre := Vector2i(main.xr_camera.unproject_position(village.global_position))
		var lit := 0
		for y in range(-60, 61, 15):
			for x in range(-120, 121, 15):
				if restored.get_pixelv(centre + Vector2i(x, y)).get_luminance() > .08:
					lit += 1
		check(lit > 30, "The wall renders the winter village instead of a black rectangle", lit)
	if not movie:
		# Reopen the same source without changing scenes. A held final frame is still a movie.
		main.video.media.begin(8)
		main.video.panel.visible = true
		for state in ["playing", "paused", "ended"]:
			main.video.media.state = state
			main._sync_cinema_screen()
			check(main._cabin_picture_active() and not village.visible, "The movie owns the wall while " + state)
		main._on_menu_action("stop")
		main._sync_cinema_screen()
		check(village.is_visible_in_tree(), "Stopping at the final frame restores the village again")
		main.video.media.begin(9)
		main.video.media.state = "failed"
		main._sync_cinema_screen()
		check(not main._cabin_picture_active() and village.is_visible_in_tree(), "A failed replay leaves the village visible")
		main.video.close_video()
	await _select_scene("dark")
	await _finish_cabin()

func _check_rotation_controls(anchor: Transform3D) -> void:
	var menu: Node3D = main.player_menu
	main._show_player_menu()
	menu._activate(menu.SCREEN_SETTINGS)
	menu._activate(menu.SCREEN_ROTATION_GROUP)
	var row: Dictionary = menu._adjust_rows.get(452, {})
	check(row.get("key") == "screen_rotation", "Cabin offers the shared rotation slider")
	if not row.is_empty():
		var surface: Node3D = menu._input_surface(452)
		var point := surface.to_global(Vector3(row.left + row.width * .625, row.button.rect.get_center().y, 1.))
		menu.press_pointer("right_hand", point, -surface.global_basis.z, true)
		menu.release_pointer("right_hand", point, -surface.global_basis.z, true)
		var disk := ConfigFile.new()
		check(main.video.screen_rotation == 45. and _mesh_clear() and disk.load(main.settings_path) == OK
			and disk.get_value("christmas_cabin", "rotation", 0.) == 45., "Slider fits and saves the room angle")
		menu._activate(menu.ROTATION_PRESET + 2)
		check(main.video.screen_rotation == 90. and _mesh_clear(), "Quarter turn fits immediately")
		menu._activate(menu.ROTATION_RESET)
		check(main.video.panel.global_transform.is_equal_approx(anchor), "Straighten restores the wall pose")
	menu.global_position += Vector3.RIGHT * 3.
	var head: Vector3 = main._head_pose().origin
	for hold in [false, true]:
		main._on_player_setting("screen_curve", 120. if hold else 0.)
		main._on_playback_adjustment("cinema_picture_size", 100.)
		var corner: int = main.ScreenRotationControl.lower_left_corner(main.video)
		var target: Vector3 = main.video.panel.to_global(main.video.screen_corner(corner))
		main.rays.left_hand = [head, (target - head).normalized()]
		main._update_screen_rotation_control()
		main._on_controller_button("trigger_click", "left_hand")
		check(main.screen_rotation_control.visible and main._grab.has("rotate"), "Lower left captures rotation before resize")
		if main._grab.has("rotate"):
			if hold:
				main._grab.rotate.next_hold = 0
			else:
				var angle := float(main._grab.rotate.last) - deg_to_rad(62.)
				target = anchor * Vector3(cos(angle), sin(angle), 0.)
				main.rays.left_hand = [head, (target - head).normalized()]
			main._update_grab()
			check(is_equal_approx(absf(main.video.screen_rotation), 90. if hold else 62.) and _mesh_clear(),
				"Turn fits before the next frame, hold=%s" % hold)
		main._on_controller_release("trigger_click", "left_hand")
		main._sync_cinema_screen()
		check(absf(main.video.screen_rotation) == 90. and main.video.file_rotation == 0. and _mesh_clear(),
			"Snap keeps the turn only in the cabin")
		main.rays.clear()
		main._reset_picture()
		check(main.video.screen_rotation == 0. and main.video.panel.global_transform.is_equal_approx(anchor), "Reset straightens the cabin screen")
	_close_menus()
	main.screen_edit_lock.set_locked(true)
	main._on_playback_adjustment("screen_rotation", 45.)
	check(main.video.screen_rotation == 0., "Edit lock blocks cabin rotation")
	main.screen_edit_lock.set_locked(false)
	main._on_playback_adjustment("screen_rotation", 90.)
	_check_corner_drag(main.video.panel.global_transform, 0)
	main._reset_picture()
	main._on_player_setting("screen_curve", 0.)

func _check_corner_drag(anchor: Transform3D, index := 1) -> void:
	var head: Vector3 = main._head_pose().origin
	main._on_playback_adjustment("cinema_picture_size", 60.0)
	var smaller: Vector3 = main.video.panel.to_global(main.video.screen_corner(index))
	main._on_playback_adjustment("cinema_picture_size", 100.0)
	main._show_player_menu()
	main.player_menu.global_position += Vector3.RIGHT * 3.0
	var corner: Vector3 = main.video.panel.to_global(main.video.screen_corner(index))
	main.rays.left_hand = [head, (corner - head).normalized()]
	main._update_corner_hover()
	main._on_controller_button("trigger_click", "left_hand")
	check(main._grab.get("resize", {}).has("scene_picture"), "Controller trigger captures the corner of the cabin screen")
	main.rays.left_hand = [head, (smaller - head).normalized()]
	main._update_grab()
	main._sync_cinema_screen()
	main._on_controller_release("trigger_click", "left_hand")
	check(is_equal_approx(main._cinema_picture_size(), 0.6) and main.video.panel.global_transform.is_equal_approx(anchor),
		"Pulling the corner inward scales the picture around the fixed wall centre")
	main.rays.clear()
	_close_menus()

## Measure the actual mesh in the room, independently of the player's fitting math.
func _mesh_clear() -> bool:
	var pose: Transform3D = main.christmas_cabin.global_transform.affine_inverse() * main.video.panel.global_transform
	var vertices: PackedVector3Array = main.video.panel.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for vertex in vertices:
		var point: Vector3 = pose * vertex
		var available: Vector2 = main._cabin_screen_clearance(point.z)
		if point.z < -4.726 or 2. * absf(point.x) > available.x + .001 or 2. * absf(point.y - 1.75) > available.y + .001:
			return false
	return not vertices.is_empty()

## As in inspect_room.gd, use a solid colour to detect scenery in front of the picture.
## Keep the actual video mesh and sample just inside its edges from each eye.
func _check_rotated_visibility() -> void:
	var camera: Camera3D = main.xr_camera
	var original := camera.global_transform
	var fov := camera.fov
	var panel: MeshInstance3D = main.video.panel
	var material := panel.material_override
	var marker := StandardMaterial3D.new()
	marker.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	marker.albedo_color = Color.GREEN
	panel.material_override = marker
	camera.fov = 85.
	main._on_playback_adjustment("cinema_picture_size", 100.)
	for setup: Vector3 in [Vector3(90, 0, 6.545), Vector3(-7, 60, 6.42), Vector3(45, 120, 5.8),
			Vector3(180, 180, 5.1), Vector3(-90, 120, 3.), Vector3(15, 0, 3.)]:
		main._on_playback_adjustment("screen_rotation", setup.x)
		main._on_playback_adjustment("screen_curve", setup.y)
		main._on_playback_adjustment("cabin_screen_distance", setup.z)
		for eye in [-.034, .034]:
			camera.global_position = main.christmas_cabin.to_global(main.MagicCottage.SEAT + Vector3(eye, 0, 0))
			camera.look_at(panel.global_position, Vector3.UP)
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			var image := viewport.get_texture().get_image()
			var blocked := 0
			for row in 25:
				for col in 41:
					var at: Vector2 = Vector2(col / 40. - .5, row / 24. - .5) * (main.video._flat.size - Vector2(.04, .04))
					var point := panel.to_global(main.video.surface_point(Vector3(at.x, at.y, 0)))
					var pixel := Vector2i(camera.unproject_position(point))
					var color := image.get_pixelv(pixel)
					if color.g < .8 or color.r > .1 or color.b > .1: blocked += 1
			if blocked: image.save_png(output.path_join("blocked-%s-%s.png" % [setup.x, eye]))
			check(blocked == 0, "No obstruction at roll/arc/distance %s, eye %s" % [setup, eye], blocked)
	panel.material_override = material
	camera.global_transform = original
	camera.fov = fov
	main._reset_picture()
	main._on_player_setting("screen_curve", 0.)

func _check_arc_clearance() -> void:
	main._on_player_setting("cinema_picture_size", 100.)
	for arc in [0., 0.1, 30., 60., 90., 120., 180.]:
		main._on_playback_adjustment("screen_curve", arc)
		for depth in [6.545, 6.4, 5.8, 5.1, 4.7, 3.]:
			main._on_playback_adjustment("cabin_screen_distance", depth)
			for angle in [0., 7., 45., 61., 90., -90., -138., 180.]:
				main._on_playback_adjustment("screen_rotation", angle)
				check(main.video.screen_rotation == angle and _mesh_clear() and main._cinema_picture_size() == 1.,
					"Cabin clears props at %s° roll, %s° arc, %s m" % [angle, arc, depth])
	main._on_player_setting("screen_curve", 120.)
	main._reset_picture()
	check(main.video.screen_curve == 120., "Repositioning retains the cabin arc")

func _check_distance_controls() -> void:
	var state: Dictionary = main._menu_state()
	var limits := Vector3(3.0, 6.545, 0.1)
	check(limits.is_equal_approx(state.cabin_distance_range) and is_equal_approx(state.cabin_screen_distance, limits.y),
		"Player reports the native cabin depth limits and wall distance")
	main._on_setting_changed("cabin_screen_distance", 5.75)
	main._on_playback_adjustment("cinema_picture_size", 100.0)
	check(main.video._flat.size.x <= 4.701 and is_equal_approx(main._cinema_picture_size(), 1.0),
		"The tree limits the visible width without changing the chosen zoom")
	main._on_player_setting("cabin_screen_distance", 80.0)
	check(is_equal_approx(main.video.screen_distance, limits.y) and is_equal_approx(main.video._flat.size.x, 5.18),
		"Moving away from the tree restores full width and stops at the wall")
	main._on_playback_adjustment("cabin_screen_distance", 0.0)
	var room_pose: Transform3D = main.christmas_cabin.global_transform.affine_inverse() * main.video.panel.global_transform
	check(is_equal_approx(main.video.screen_distance, 3.0) and room_pose.is_equal_approx(Transform3D(Basis.IDENTITY, Vector3(0, 1.75, -1.18))),
		"The nearest limit stays in front of the stocking rack, upright and centred")
	check(room_pose.origin.y - main.video._flat.size.y / 2 >= .349,
		"At full zoom the picture clears every gift on the carpet")
	main._on_playback_adjustment("cabin_screen_distance", NAN)
	check(is_equal_approx(main.video.screen_distance, 3.0), "Invalid input leaves the previous distance intact")
	main._on_player_setting("cinema_picture_size", 70.0)
	main._on_playback_adjustment("cabin_screen_distance", 4.8)
	var hands := ["left_hand", "right_hand"]
	for hand: String in hands:
		var head: Transform3D = main._head_pose()
		var point: Vector3 = main.video.panel.global_position
		main.rays[hand] = [head.origin, (point - head.origin).normalized()]
		main.move_poses[hand] = head
		main._on_controller_button("grip_click", hand)
		check(main.interface_move.capture.has("cabin_distance"), "%s grip captures the screen" % hand)
		main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
		var push := Vector2(0, -1)
		var before: float = main._cabin_screen_distance()
		var size_before: float = main._cinema_picture_size()
		main._process_sticks(push if hand == "left_hand" else Vector2.ZERO, push if hand == "right_hand" else Vector2.ZERO, 0.1)
		var depth: float = main._cabin_screen_distance()
		check(depth < before and is_equal_approx(main._cinema_picture_size(), size_before), "%s stick pulls closer without changing size" % hand)
		main._process_sticks(Vector2.RIGHT if hand == "left_hand" else Vector2.ZERO, Vector2.RIGHT if hand == "right_hand" else Vector2.ZERO, 0.1)
		check(is_equal_approx(main._cabin_screen_distance(), depth) and main._cinema_picture_size() > size_before, "%s horizontal stick changes size without changing distance" % hand)
		var screen: Transform3D = main.video.panel.global_transform
		main.move_poses[hand] = head.rotated(Vector3.UP, .6).translated(Vector3(.3, .2, -.1))
		main._update_interface_move()
		main._on_controller_release("grip_click", hand)
		check(screen.is_equal_approx(main.video.panel.global_transform) and main.interface_move.capture.is_empty(),
			"The screen remains upright and centred through %s grip release" % hand)
	main.rays.clear()
	main.move_poses.clear()
	main.screen_edit_lock.set_locked(true)
	var locked: float = main._cabin_screen_distance()
	main._on_player_setting("cabin_screen_distance", 3.1)
	main._on_playback_adjustment("cabin_screen_reset", true)
	check(is_equal_approx(main.video.screen_distance, locked), "The screen edit lock protects distance and reset")
	main.screen_edit_lock.set_locked(false)
	main._on_controller_button("primary_click", "right_hand")
	main._on_controller_release("primary_click", "right_hand")
	check(is_equal_approx(main.video.screen_distance, limits.y) and is_equal_approx(main._cinema_picture_size(), .85),
		"The standard right-stick picture reset restores both cabin preferences")

func _finish_cabin() -> void:
	var report := FileAccess.open(output.path_join("summary.json"), FileAccess.WRITE)
	report.store_string(JSON.stringify({"checks": checks, "failures": failures}, "\t"))
	report.close()
	viewport.queue_free()
	await process_frame
	print("Christmas cabin player: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)
