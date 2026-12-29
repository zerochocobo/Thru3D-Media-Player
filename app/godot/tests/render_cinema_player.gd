extends SceneTree
## Actual desktop OpenGL render of the production player and bundled cinema.
## Uses an original generated texture through video_rvm_pair, not a mock shader.
const Logic := preload("res://tests/test_cinema_player_integration.gd")
const HostTest := preload("res://tests/test_player_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/cinema-interaction-revision")
var main: Node3D
var viewport: SubViewport
var checks: Array[Dictionary] = []
var failures: Array[String] = []
var views: Array[Dictionary] = []

class RenderMain extends Logic.InputMain:
	func _move_pose(hand: String) -> Variant:
		var ray: Variant = rays.get(hand)
		if ray == null: return null
		var up := Vector3.FORWARD if absf(Vector3(ray[1]).dot(Vector3.UP)) > 0.95 else Vector3.UP
		return Transform3D(Basis.looking_at(ray[1], up), ray[0])

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, label: String, detail: Variant = "") -> void:
	checks.append({"label": label, "passed": ok, "detail": str(detail)})
	if not ok: failures.append(label + ": " + str(detail)); printerr("FAIL: " + failures.back())

func _start_player() -> bool:
	DirAccess.make_dir_recursive_absolute(output)
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() != "gl_compatibility":
		push_error("Real desktop GL Compatibility is required for cinema render verification")
		quit(2); return false
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark"); config.set_value("ui", "language", "en")
	config.set_value("ui", "layout", "modern" if OS.get_cmdline_user_args().has("modern") else "classic")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new(); viewport.size = Vector2i(1440, 960)
	viewport.own_world_3d = true; viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	main = RenderMain.new(); main.settings_path = output.path_join("settings.cfg")
	main.display = Logic.SupportedDisplay.new(); viewport.add_child(main)
	main.set_process(false); main.video.set_process(false); main.photo.set_process(false)
	main._head_placed = true
	main.report_timer.stop()
	main.video.history_enabled = false; main.photo.history_enabled = false
	main.video.mode_memory = Memory.new(output.path_join("modes.cfg"))
	main.video.recent_files = Catalog.new(output.path_join("recent.cfg"))
	main.video.platform = HostTest.Host.new()
	main.video.local_uri = "file:///original-cinema-test.mp4"
	main.video.media.begin(7); main.video.media.state = "playing"
	main.video.media.format.width = 640; main.video.media.format.height = 360
	main.video.requested_play = true; main.video._waiting_first = false
	main.video.control.duration_ms = 600000; main.video.control.observed_position_ms = 125000
	main.video._apply_geometry(); main.video.panel.visible = true
	main.video.material.set_shader_parameter("color_texture", _original_video_texture())
	main.video.material.set_shader_parameter("source_size", Vector2(640, 360))
	main.video.material.set_shader_parameter("alpha_enabled", false)
	# Background selection moved to the shared scenery picker; render tests use
	# the same model entry point as the player integration test, not retired UI.
	check(main.background.select("cinema"), "Production background selector enables cinema")
	main._update_background()
	var deadline := Time.get_ticks_msec() + 20000
	while main.cinema_environment.loading and Time.get_ticks_msec() < deadline: await create_timer(0.01).timeout
	main._update_background(); main._sync_cinema_screen()
	check(main._cinema_scene_active(), "Real bundled GLB and navigation become active", main.cinema_environment.snapshot())
	return main._cinema_scene_active()

func _run() -> void:
	if not await _start_player(): await _finish(); return
	await _prepare_cinema_capture()
	check(is_equal_approx(main.xr_camera.fov, 75.0), "Production desktop camera retains its existing 75 degree vertical FOV")
	_close_menus()
	_look_at_screen()
	main.rays.clear(); main._update_controller_feedback(0.01)
	for format in [{"id": "1_43", "size": Vector2i(715, 500)}, {"id": "16x9", "size": Vector2i(640, 360)}, {"id": "2_39", "size": Vector2i(956, 400)}]:
		_set_video_source(format.size)
		_look_at_screen()
		var mesh_size: Vector2 = main.video.panel.mesh.size
		var expected := Vector2(32, 32.0 * format.size.y / format.size.x)
		check(mesh_size.is_equal_approx(expected), "Real production mesh fits GT envelope for " + format.id, mesh_size)
		_record_view("I12-" + format.id)
		var shot := await _shot("01-I12-" + format.id)
		if format.id != "1_43": _check_masking(shot, format.id)
	_set_video_source(Vector2i(640, 360))
	# A reduced picture must sit in a black screen wall, not a grey frame.
	main._on_playback_adjustment("cinema_picture_size", 60.0)
	_look_at_screen()
	var reduced := await _shot("01-I12-16x9-picture-60")
	_check_masking(reduced, "reduced", true)
	main._on_playback_adjustment("cinema_picture_size", 100.0)
	_look_at_screen()
	var frame := await _shot("01-cinema-video")
	check(is_equal_approx(main.video._flat.size.x, 32.0), "Rendered production screen has 32 metre width", main.video._flat.size)
	var colored := 0
	for y in range(80, 850, 4):
		for x in range(100, 1340, 4):
			var pixel := frame.get_pixel(x, y)
			if pixel.r > 0.4 and pixel.r - pixel.b > 0.15: colored += 1
	check(colored > 2000, "Actual rendered production video shader shows original saturated test image", colored)
	check(_teleport_row("N12"), "Production teleport reaches last-row aisle")
	# Clear the pitch used to frame I12. Sit down from the aisle and capture
	# the natural view without aiming the camera at the picture.
	main.xr_camera.rotation = Vector3.ZERO
	var marker: Vector3 = main.cinema_environment._movement.seat_targets.marker("N12")
	_teleport_down(marker + Vector3.UP)
	check(main.cinema_environment.snapshot().seat == "N12" and main.xr_camera.global_position.is_equal_approx(_seat_eye("N12")),
		"Rear view uses the actual N12 seat rather than the standing aisle", main.xr_camera.global_position)
	var centre: Vector2 = main.xr_camera.unproject_position(main.video.panel.global_position)
	# With the head level the picture centre lies 9.2 degrees down from the back row, never above.
	var picture: Vector3 = main.video.panel.global_position - main.xr_camera.global_position
	var drop: float = -picture.y / -picture.z / tan(deg_to_rad(main.xr_camera.fov) * .5) * viewport.size.y * .5
	check(main.xr_camera.global_basis.is_equal_approx(Basis.IDENTITY) and drop > 0 and rad_to_deg(atan2(-picture.y, -picture.z)) < 10.0
		and centre.distance_to(Vector2(viewport.size) * .5 + Vector2(0, drop)) < .5,
		"N12 looks slightly down at the picture with the head level", centre)
	_record_view("N12-16x9")
	var rear := await _shot("01-N12-16x9")
	_check_masking(rear, "N12-16x9")
	main.cinema_environment.home(); main._sync_cinema_screen(); _look_at_screen()
	var rig_before: Transform3D = main.xr_origin.global_transform
	var tracked_before: Transform3D = main.xr_camera.transform
	main.xr_camera.global_position = Vector3(13, 14.0, 25.5)
	main.xr_camera.look_at(Vector3(0, 8, 9), Vector3.UP)
	await _shot("01-GT-auditorium-overview")
	main.xr_camera.global_position = Vector3(0, 7.0, -2.5)
	main.xr_camera.look_at(Vector3(0, 12, 25), Vector3.UP)
	await _shot("01-GT-auditorium-reverse")
	for level in [main._cinema_curve_presets()[3], main._cinema_curve_presets()[1]]:
		main._on_player_setting("screen_curve", level)
		check(main.cinema_screen_border.visible, "Curved cinema picture shows its border", level)
		check(main.cinema_screen_border.material_override.albedo_color == Color.BLACK, "Curved border matches the opaque black screen", level)
		main.xr_camera.global_position = Vector3(13, 14.0, 25.5)
		main.xr_camera.look_at(Vector3(0, 8, 9), Vector3.UP)
		await _shot("01-GT-curve-%d-overview" % roundi(level * 100))
		main.xr_camera.global_position = _seat_eye("A01")
		main.xr_camera.look_at(Vector3(0, 9, -4), Vector3.UP)
		await _shot("01-GT-curve-%d-front-left" % roundi(level * 100))
	main._on_player_setting("screen_curve", 0.0)
	main.xr_origin.global_transform = rig_before; main.xr_camera.transform = tracked_before
	for language in I18n.ids():
		I18n.use(language)
		_close_menus(); main._show_player_menu()
		if language == "zh":
			main._place_menu(main.player_menu, true)
			main.rays.clear(); main._update_controller_feedback(0.01)
			await _shot("02-quick-controls-zh")
			check(_tap(main.player_menu, main.player_menu.CINEMA_SEATS) and main.scenery_menu.view == "seats",
				"Production footer opens the seating chart")
			if main.scenery_menu.view == "seats":
				main.rays.clear(); main._update_controller_feedback(.01)
				await _shot("02-seats-zh")
				check(_tap(main.scenery_menu, main.scenery_menu.SeatMap.AREA + 4) and main.scenery_menu.seat_map.zone == 4,
					"Production trigger opens the middle block")
				main.rays.clear(); main._update_controller_feedback(.01)
				await _shot("02-seats-detail-zh")
				main.scenery_menu.dismiss()
		main.player_menu._activate(main.player_menu.SCREEN_SETTINGS)
		main._place_menu(main.player_menu, true)
		check(main.player_menu._state.get("screen_scene_locked", false), "Scene-locked screen state reaches player menu " + language)
		var targets: Array = main.player_menu._buttons.map(func(button): return button.target)
		check(main.player_menu.CINEMA_PICTURE_SIZE in targets and main.player_menu.SCREEN_CURVE_SLIDER not in targets,
			"Scene screen page opens on picture size " + language)
		check(main.player_menu.FREE_MOVEMENT in targets and main.player_menu.CINEMA_LIGHTS in targets and targets.filter(func(target): return target >= 9102 and target <= 9107).is_empty(),
			"Movement and lights stay in the footer, not repeated on the screen page " + language)
		check(450 not in targets and 451 not in targets, "Scene screen page omits incompatible distance/size sliders " + language)
		_check_label_fit(main.player_menu, language)
		main.rays.clear(); main._update_controller_feedback(0.01)
		await _shot("02-screen-page-" + language)
		main.player_menu._activate(main.player_menu.SCREEN_SHAPE_GROUP)
		check(main.player_menu._adjust_rows.has(main.player_menu.SCREEN_CURVE_SLIDER) and not main.player_menu._adjust_rows.has(main.player_menu.CINEMA_PICTURE_SIZE),
			"Scene screen shape exposes the continuous curve slider " + language)
		_check_label_fit(main.player_menu, language)
		await _shot("02-screen-shape-" + language)
	for language in ["en", "zh"]:
		I18n.use(language); _background_page()
		main.rays.clear(); main._update_controller_feedback(0.01)
		await _shot("03-background-page-" + language)
	await _check_menu_occlusion(main.recent_menu, main.recent_menu.FOLLOW, "04-menu")
	I18n.use("en")
	_close_menus(); main._show_player_menu()
	main.player_menu._adjustment = "screen"; main.player_menu.refresh(); main._place_menu(main.player_menu, true)
	check(_tap(main.player_menu, main.player_menu.FREE_MOVEMENT) and main.cinema_environment.interaction == "move",
		"Playback scene action activates free movement through actual controller release")
	_look_at_screen()
	var head: Vector3 = main.xr_camera.global_position
	var floor_ray: Array = []
	var floor_hit: Dictionary = {}
	for offset in [Vector3(0.5, 0, 0), Vector3(-0.5, 0, 0), Vector3(0, 0, -0.1)]:
		var candidate_ray := [head + offset, Vector3.DOWN]
		var candidate: Dictionary = main.cinema_environment.ray_hit(candidate_ray[0], candidate_ray[1])
		if candidate.get("valid", false): floor_ray = candidate_ray; floor_hit = candidate; break
	if not floor_ray.is_empty():
		main.rays.right_hand = floor_ray
		main._process_sticks(Vector2.ZERO, Vector2.ZERO, .016)
		main._process_sticks(Vector2.ZERO, Vector2(0, 1), .016)
	check(floor_hit.get("kind", "") == "floor" and floor_hit.get("valid", false), "Rendered floor feedback uses a valid reachable target", floor_hit)
	main._update_controller_feedback(0.016)
	# Desktop-only viewing adjustment makes the real floor marker visible in the capture.
	if not floor_hit.is_empty(): main.xr_camera.look_at(floor_hit.position, Vector3.UP)
	var floor_frame := await _shot("05-floor-ray-feedback")
	var visual: Node3D = main.cinema_environment.get_node_or_null("CinemaPointer_right_hand")
	check(visual != null and visual.is_visible_in_tree() and visual.get_node("FloorRing").is_visible_in_tree(), "Production floor feedback ring is visible")
	check(_green_pixels(floor_frame) > 400, "Valid floor ring produces real visible pixels")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, .016)
	await _check_seat_feedback()
	_close_menus(); main._cinema_request_interaction("watch")
	main.xr_camera.look_at(Vector3(8, 7, 20), Vector3.UP)
	main._on_setting_changed("cinema_lights", "on")
	for i in 90: await process_frame
	await _shot("06-lights-on")
	main._on_setting_changed("cinema_lights", "off")
	for i in 90: await process_frame
	await _shot("07-lights-off")
	main._on_setting_changed("cinema_lights", "auto")
	await _finish()

func _check_seat_feedback() -> void:
	main.cinema_environment.home()
	main._cinema_request_interaction("move")
	var marker: Vector3 = main.cinema_environment._movement.seat_targets.marker("I13")
	var source: Vector3 = main.xr_camera.global_position + Vector3(.1, -.45, -.1)
	var delta := marker - source
	var horizontal := Vector3(delta.x, 0, delta.z)
	var r := horizontal.length()
	var pitch := atan((8.5 * 8.5 - sqrt(pow(8.5, 4) - 9.8 * (9.8 * r * r + 2 * delta.y * 8.5 * 8.5))) / (9.8 * r))
	main.rays.right_hand = [source, horizontal.normalized() * cos(pitch) + Vector3.UP * sin(pitch)]
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, .016)
	main._process_sticks(Vector2.ZERO, Vector2(0, 1), .016)
	main.xr_camera.look_at(marker + Vector3.UP * .3, Vector3.UP)
	var visual: Dictionary = main.cinema_environment._pointer_visuals.right_hand
	for light in ["off", "on"]:
		main._on_setting_changed("cinema_lights", light)
		for frame in 90: await process_frame
		visual.root.visible = false
		var before := await _shot("05-seat-" + light + "-reference")
		main._update_controller_feedback(.016)
		check(main.cinema_environment._capture.get("target_id", "") == "I13", "Real player previews intended neighbouring seat")
		var after := await _shot("05-seat-" + light + "-feedback")
		var colored := 0
		for y in range(0, after.get_height(), 2):
			for x in range(0, after.get_width(), 2):
				var a := after.get_pixel(x, y); var b := before.get_pixel(x, y)
				if a.r > .8 and a.g > .5 and a.b < .6 and a.r - b.r > .2: colored += 1
		check(colored > 150, "Seat feedback remains visible with lights " + light, colored)
		check(visual.seat.is_visible_in_tree(), "Rendered chair outline distinguishes the seat target")
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, .016)
	check(main.cinema_environment.saved_seat == "I13", "Rendered highlight and release use the same seat")

func _close_menus() -> void:
	for menu in [main.recent_menu, main.video_menu, main.photo_menu, main.music_menu]:
		if menu: menu.dismiss()
	main.player_menu = main.video_menu

func _check_menu_occlusion(menu: Node3D, target: int, label: String) -> void:
	var controls: Array = menu._buttons.filter(func(button): return button.target == target)
	check(menu.visible and menu.scene_overlay and not controls.is_empty(), label + " has a protected control")
	if controls.is_empty(): return
	var point: Vector3 = controls[0].node.global_position
	var pixel := Vector2i(main.xr_camera.unproject_position(point).round())
	check(Rect2i(Vector2i.ZERO, viewport.size).has_point(pixel), label + " button in view", pixel)
	if not Rect2i(Vector2i.ZERO, viewport.size).has_point(pixel): return
	var reference := await _shot(label + "-unobstructed")
	var blocker := MeshInstance3D.new()
	blocker.mesh = QuadMesh.new(); blocker.mesh.size = Vector2(.3, .3)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = Color.MAGENTA
	blocker.material_override = material
	viewport.add_child(blocker)
	blocker.global_transform = Transform3D(main.xr_camera.global_basis, main.xr_camera.global_position.lerp(point, .6))
	# Capture the automatic policy before touching it, then disable it for the control.
	var protected := await _shot(label + "-occlusion-fixed")
	var eye: Vector3 = main.xr_camera.global_position
	if target != menu.FOLLOW: # Follow can be disabled for fixed screens.
		check(menu.ray_hit(eye, eye.direction_to(point)).get("target") == target, label + " ray reaches button through mesh")
	var enabled: bool = menu.scene_overlay
	menu.set_scene_overlay(false)
	var obstructed := await _shot(label + "-occlusion-control")
	check(not menu.scene_overlay, label + " control frame has depth testing enabled")
	menu.set_scene_overlay(enabled)
	var before := reference.get_pixelv(pixel)
	check(Vector3(before.r, before.g, before.b).distance_to(Vector3(obstructed.get_pixelv(pixel).r, obstructed.get_pixelv(pixel).g, obstructed.get_pixelv(pixel).b)) > .2,
		label + " opaque foreground blocks this button with protection disabled")
	check(Vector3(before.r, before.g, before.b).distance_to(Vector3(protected.get_pixelv(pixel).r, protected.get_pixelv(pixel).g, protected.get_pixelv(pixel).b)) < .03,
		label + " button pixels survive foreground geometry")
	blocker.free()

func _prepare_cinema_capture() -> void:
	check(main.cinema_environment._manifest.seats.size() == 322 and main.cinema_environment.snapshot().seat == "I12", "GT fixture has 322 seats and default I12")
	# Row A sits 3.61 m up, every row climbs 0.76 m and a seated eye is 1.12 m above its floor.
	var expected := Vector3(0, 3.61 + 8 * 0.76 + 1.12, 19.8)
	check(main.xr_camera.global_position.is_equal_approx(expected), "Default I12 camera is on the screen axis at seated height", main.xr_camera.global_position)
	# These shots move the camera between rows. Don't let headset tracking
	# recovery move it straight back to the default seat.
	main.cinema_environment.tracking_paused = true
	var deadline := Time.get_ticks_msec() + 20000
	while (main.ShaderWarmup.covering(main.cinema_environment._model) or main.shader_warmup.busy()) and Time.get_ticks_msec() < deadline:
		await process_frame
	check(not main.shader_warmup.busy() and not main.ShaderWarmup.covering(main.cinema_environment._model),
		"Frame captures start after the shader warm-up veil disappears")

func _look_at_screen() -> void:
	main.xr_camera.look_at((main.video.global_transform * main.video.flat_pose).origin, Vector3.UP)

## Project points inside the exposed backing. A fixed pixel near the top of
## the viewport can miss the entire screen, even from the default seat.
func _check_masking(frame: Image, label: String, sides := false) -> void:
	var screen: Dictionary = main.cinema_environment._manifest.screen
	var centre := Vector3(screen.position[0], screen.position[1], screen.position[2])
	var picture: Vector3 = main.video.panel.global_position
	var half: Vector2 = main.video._flat.size * .5
	var points := [picture.lerp(centre, .5) + Vector3.UP * (half.y + screen.height * .5) * .5,
		picture.lerp(centre, .5) + Vector3.DOWN * (half.y + screen.height * .5) * .5]
	if sides:
		for side in [-1, 1]: points.append(picture + Vector3.RIGHT * side * (half.x + screen.width * .5) * .5)
	var camera: Camera3D = main.xr_camera
	check(frame.get_pixelv(Vector2i(camera.unproject_position(picture))).get_luminance() > .1,
		"Test picture is visible inside the masking: " + label)
	for point in points:
		var pixel := Vector2i(camera.unproject_position(point))
		var color := frame.get_pixelv(pixel)
		# The cloth stays in place during a film, lit by a trace of it: near black, never a hole.
		check(maxf(color.r, maxf(color.g, color.b)) < .035, "Exposed cloth stays near black during a film: " + label, [pixel, color])

func _background_page() -> void:
	_close_menus(); main._show_full_library()
	main.recent_menu.section = main.recent_menu.Section.SETTINGS
	main.recent_menu.tab = main.recent_menu.BACKGROUND_TAB
	main.recent_menu.scroll = 0; main.recent_menu.refresh(); main._place_menu(main.recent_menu, true)

func _tap(menu: Node3D, target: int) -> bool:
	for button in menu._buttons:
		if button.target != target: continue
		var centre: Vector2 = button.rect.get_center()
		main.rays.right_hand = [menu.to_global(Vector3(centre.x, centre.y, 1)), -menu.global_basis.z]
		# This fixture starts with an already aiming hand. Cold hidden pointers
		# intentionally need a wake click before a real UI press in production.
		main.controller_feedback.wake("right_hand")
		main._on_controller_button("trigger_click", "right_hand")
		main._on_controller_release("trigger_click", "right_hand")
		return true
	return false

func _choice(key: String, value: Variant) -> bool:
	var menu: Node3D = main.recent_menu
	# Inline choice rows already expose their buttons without a popup.
	for target in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[target]
		if item.get("kind", "") == "choose" and item.get("key", "") == key and item.get("value") == value:
			return _tap(menu, target)
	var open_target := -1
	for target in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[target]
		if item.get("kind", "") == "open" and item.get("key", "") == key: open_target = target; break
	if open_target < 0 or not _tap(menu, open_target): return false
	for target in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[target]
		if item.get("kind", "") == "choose" and item.get("key", "") == key and item.get("value") == value:
			return _tap(menu, target)
	return false

func _seat_eye(id: String) -> Vector3:
	var eye: Array = main.cinema_environment._movement._seats[id].eye_position
	return Vector3(eye[0], eye[1], eye[2])

func _teleport_down(origin: Vector3) -> void:
	main.rays.right_hand = [origin, Vector3.DOWN]
	main.controller_feedback.wake("right_hand")
	# Hold the right stick forward to aim, release to move; trigger owns menus.
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, .016)
	main._process_sticks(Vector2.ZERO, Vector2(0, 1), .016)
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, .016)
	main.rays.clear(); main._update_controller_feedback(.016)

func _teleport_row(id: String) -> bool:
	if not main._cinema_request_interaction("move"): return false
	for seat in main.cinema_environment._manifest.seats:
		if seat.id != id: continue
		var point := Vector3(seat.exit_position[0], seat.exit_position[1], seat.exit_position[2])
		_teleport_down(point + Vector3.UP * 1.65)
		return main.xr_camera.global_position.is_equal_approx(point + Vector3.UP * 1.65)
	return false

func _set_video_source(size: Vector2i) -> void:
	main.video.media.format.width = size.x; main.video.media.format.height = size.y
	main.video._apply_geometry(); main._sync_cinema_screen()
	main.video.material.set_shader_parameter("color_texture", _original_video_texture(size))
	main.video.material.set_shader_parameter("source_size", Vector2(size))
	main.video.material.set_shader_parameter("alpha_enabled", false)

func _record_view(label: String) -> void:
	var camera: Camera3D = main.xr_camera
	var panel: MeshInstance3D = main.video.panel
	var pose := panel.global_transform
	var size: Vector2 = panel.mesh.size
	var eye := camera.global_position
	var left := pose * Vector3(-size.x / 2, 0, 0) - eye
	var right := pose * Vector3(size.x / 2, 0, 0) - eye
	var top := pose * Vector3(0, size.y / 2, 0) - eye
	var bottom := pose * Vector3(0, -size.y / 2, 0) - eye
	views.append({"id": label, "seat": main.cinema_environment.snapshot().seat,
		"eye_world_metres": [eye.x, eye.y, eye.z], "image_world_metres": [size.x, size.y],
		"screen_envelope_metres": [32.0, 32.0 / 1.43],
		"plane_distance_metres": (eye - pose.origin).dot(pose.basis.z.normalized()),
		"horizontal_ray_angle_degrees": rad_to_deg(left.angle_to(right)),
		"vertical_ray_angle_degrees": rad_to_deg(top.angle_to(bottom)),
		"horizontal_azimuth_span_degrees": absf(rad_to_deg(wrapf(atan2(right.x, -right.z) - atan2(left.x, -left.z), -PI, PI))),
		"camera_vertical_fov_degrees": camera.fov,
		"camera_horizontal_fov_degrees": rad_to_deg(2 * atan(tan(deg_to_rad(camera.fov) / 2) * float(viewport.size.x) / viewport.size.y)),
		"viewport_pixels": [viewport.size.x, viewport.size.y]})

func _green_pixels(image: Image) -> int:
	var count := 0
	for y in range(0, image.get_height(), 2):
		for x in range(0, image.get_width(), 2):
			var pixel := image.get_pixel(x, y)
			if pixel.g > 0.75 and pixel.g - pixel.r > 0.15 and pixel.g - pixel.b > 0.12: count += 1
	return count

func _shot(label: String) -> Image:
	await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	check(image.save_png(output.path_join(label + ".png")) == OK, "Save actual OpenGL frame " + label)
	return image

func _check_label_fit(menu: Node3D, language: String) -> void:
	for button in menu._buttons:
		if button.target < menu.SCREEN_CURVE or button.target >= menu.SCREEN_CURVE + main.video.CURVES.size(): continue
		for label in button.node.find_children("*", "Label3D", true, false):
			var width: float = menu.ui_font().get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size
			check(width < button.rect.size.x - 0.02, "Translated scene action fits " + language + ": " + label.text, width)

func _original_video_texture(size: Vector2i = Vector2i(640, 360)) -> ImageTexture:
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	for y in size.y:
		for x in size.x:
			var u := float(x) / (size.x - 1); var v := float(y) / (size.y - 1)
			var color := Color(0.08 + u * 0.1, 0.22 + (1 - v) * 0.25, 0.38 + (1 - v) * 0.25)
			if v > 230.0 / 360 - 0.125 * sin(u * TAU): color = Color(0.12, 0.28, 0.26)
			if Vector2(x - size.x * 450.0 / 640, y - size.y * 130.0 / 360).length() < minf(size.x, size.y) * 62.0 / 360: color = Color(1.0, 0.48 + v * 0.3, 0.15)
			if x % maxi(1, size.x / 8) < 2 or y % maxi(1, size.y / 6) < 2: color = color.lightened(0.14)
			if v > 290.0 / 360 and u > 50.0 / 640 and u < 590.0 / 640: color = Color(0.92, 0.38 + u * 0.4, 0.12)
			image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)

func _finish() -> void:
	var file := FileAccess.open(output.path_join("summary.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"checks": checks, "failures": failures, "passed": failures.is_empty(),
		"views": views, "angle_definition": "Ray angle is the 3D angle between rays from the actual eye to opposite edge midpoints; azimuth span is reported separately. All comparisons preserve the production desktop vertical FOV of 75 degrees.",
		"before_image": "../before-16x9.png", "before_envelope_metres": [26.0, 26.0 / 1.43],
		"engine": Engine.get_version_info().string, "renderer": RenderingServer.get_current_rendering_method(),
		"scope": "Actual desktop GL Compatibility render of production Main, imported GLB and video_rvm_pair using an original ImageTexture. Synthetic tracked rays; no OpenXR or Android installation."}, "\t")); file.close()
	if is_instance_valid(viewport): viewport.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Cinema player render: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)
