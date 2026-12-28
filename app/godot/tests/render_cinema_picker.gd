extends "res://tests/render_cinema_halls.gd"
## Capture a continuous session through the real footer and chart hit targets.
## Keep the eye and 75 degree desktop FOV fixed for every seated view.
const Covers := preload("res://tests/render_cinema_covers.gd")
const FilmLight := preload("res://scripts/environments/cinema_film_light.gd")
var light_sample: Image

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/cinema-picker")
	if not await _start_player(): await _finish(); return
	await _prepare_cinema_capture()
	_close_menus()
	main.scene_decor.library.directory = output.path_join("demo-decor")
	main.scene_decor.library.load_catalog()
	I18n.use("zh")
	viewport.size = Vector2i(1920, 1280)
	viewport.msaa_3d = Viewport.MSAA_4X
	main._on_setting_changed("cinema_lights", "on")
	var frame := Covers.film_frame(Halls.GRAND, 16.0 / 9.0)
	if frame != null:
		main.video.media.format.width = frame.get_width()
		main.video.media.format.height = frame.get_height()
		main.video._apply_geometry()
		main._sync_cinema_screen()
		var texture := ImageTexture.create_from_image(frame)
		main.video.material.set_shader_parameter("color_texture", texture)
		main.video.material.set_shader_parameter("source_size", Vector2(frame.get_size()))
		# Use the eye-buffer sampler directly. The still has no decoder slot to pin.
		light_sample = await FilmLight.Thumbnails.capture(main, texture.get_rid(), false, false,
			Vector4(0, 0, 1, 1), Vector2.ONE, false, FilmLight.SAMPLE_SIZE)
	check(light_sample != null and not light_sample.is_empty(), "Sample the film frame through the eye-buffer thumbnail shader")
	if failures.is_empty(): await _tour()
	# Dismiss the active scene panel and end playback before tree teardown.
	# Session controls may create a new passthrough target on stop.
	if main.scenery_menu.visible: main.scenery_menu.dismiss()
	_close_menus()
	main.video.close_video()
	await _finish()

func _capture(label: String) -> void:
	main.rays.clear()
	main._update_controller_feedback(.01)
	await _shot(label)

func _seated(label: String, level: bool = true) -> void:
	var room: Node3D = main.cinema_environment
	var camera: Camera3D = main.xr_camera
	var screen: Dictionary = room._manifest.screen
	var picture: Vector2 = main.video._flat.size
	var fraction := clampf(picture.x * picture.y / (screen.width * screen.height), 0., 1.)
	var colors := FilmLight.zone_colors(light_sample, fraction)
	check(colors.all(func(c: Color): return c.v > 0.), "Three screen light zones in " + label, colors)
	room.set_film_light(colors)
	room.set_lighting("on", true)
	room._process(1.)
	camera.global_basis = Basis.IDENTITY
	if level:
		var projected := camera.unproject_position(main.video.panel.global_position)
		# Looking straight ahead, the picture sits exactly as far above or below as this seat promises.
		var eye: Array = room._manifest.seats.filter(func(item): return item.id == room.snapshot().seat)[0].eye_position
		var rise: float = (float(screen.position[1]) - eye[1]) / (eye[2] - float(screen.position[2]))
		var expected := Vector2(viewport.size)*.5 - Vector2(0., rise / tan(deg_to_rad(camera.fov)*.5) * viewport.size.y*.5)
		check(projected.distance_to(expected) < 1., "Screen centre from " + label, [projected, expected])
	await _capture(label)
	var pose := camera.global_transform
	if room.hall_id == Halls.GRAND or room.hall_id == Halls.SCOPE:
		# Compare the same frame, seat, head pose and house lights. Changes
		# stay in this fixture's private config and never become app defaults.
		var angle := 26.0 if room.hall_id == Halls.GRAND else 20.0
		var original: float = main._cinema_curve()
		main._set_cinema_curve(angle,false)
		check(main.cinema_screen_border.visible and is_equal_approx(main._cinema_curve(),angle)
			and pose.is_equal_approx(camera.global_transform), "Identical eye for curved comparison " + label)
		await _capture(label+"-curve")
		main._set_cinema_curve(original,false)
	elif room.hall_id == Halls.VHS:
		# The viewer sits in this chair. Photograph it from the TV side.
		var fov := camera.fov
		camera.global_position = Vector3(1.05,1.33,.46)
		camera.look_at(Vector3(0,.58,1.99))
		camera.fov = 41.
		await _capture("10-vhs-chair")
		camera.fov = fov
		camera.global_transform = pose
	camera.rotate_y(deg_to_rad(65.))
	camera.rotate_object_local(Vector3.RIGHT, deg_to_rad(-10.))
	await _capture(label + "-side")
	camera.global_transform = pose
	room.set_lighting("auto", true)
	room._process(1.)
	await _capture(label + "-dark")
	room.set_lighting("on", true)
	room._process(1.)

func _show_hover(label: String) -> void:
	var menu: Node3D = main.player_menu
	for button in menu._buttons:
		if button.target != menu.CINEMA_SEATS: continue
		var origin: Vector3 = main.xr_camera.global_position + Vector3(.25, -.35, -.25)
		var direction := origin.direction_to(button.node.global_position)
		menu.update_pointer("right_hand", origin, direction, true)
		check(menu._hover.get("right_hand") == menu.CINEMA_SEATS and button.node.get_child(0).text == I18n.t("Halls & seats"),
			"The labelled hall entry is reachable by the hand ray")
		await _shot(label + "-hover")
		menu.update_pointer("right_hand", origin, direction, false)
		return

func _footer(label: String = "") -> bool:
	_close_menus()
	main._show_player_menu()
	main._place_menu(main.player_menu, true)
	if not label.is_empty():
		await _capture(label)
		await _show_hover(label)
	var opened: bool = _tap(main.player_menu, main.player_menu.CINEMA_SEATS) \
			and main.scenery_menu.visible and main.scenery_menu.view == "seats" and main.scenery_menu.seat_map != null
	check(opened, "Trigger on playback footer opens the seat chart", main.cinema_environment.hall_id)
	return opened

func _take(target: int, hall: String, seat: String) -> bool:
	var menu: Node3D = main.scenery_menu
	var started: bool = _tap(menu, target) and not menu.visible and main._switching_hall
	check(started, "Trigger starts the switch to " + hall)
	if not started: return false
	return await _wait_for_hall(hall, seat)

func _tour() -> void:
	var menu: Node3D = main.scenery_menu
	await _seated("00-grand-I12", false)
	# The fixture enters through background.select() directly. Mirror the
	# library binding that the production scene card normally writes first.
	check(main.scenery.library.bind("global", "cinema"), "Bind the test library to the visible scene")
	main.scenery.open()
	check(menu.visible and menu._chosen() == "cinema" and menu._selected_title() == "影院"
		and menu._cards.any(func(row): return row.id == "cinema" and row.title == "影院"), "Public scene card is Cinema")
	await _capture("00-scene")
	menu.dismiss()
	if not await _footer("01-footer"): return
	check(menu.seat_map.hall == Halls.GRAND and menu.seat_map.selected == "I12", "Current I12 on chart")
	await _capture("02-grand")
	check(_tap(menu, Map.AREA+4) and menu.seat_map.zone == 4, "Grand centre block")
	check(_tap(menu, Map.SEAT+2*8+3) and menu.seat_map.selected == "H12" and menu.seat_map.current == "I12",
		"Preview H12 next to current I12")
	await _capture("03-grand-H12")
	check(_tap(menu, Map.ALL) and _tap(menu, Map.AREA+7) and _tap(menu, Map.SEAT+3*8+3)
		and menu.seat_map.selected == "N12", "Select N12 in the rear centre block")
	check(_tap(menu, Map.CONFIRM) and not menu.visible and main.cinema_environment.snapshot().seat == "N12",
		"Change seat inside the current hall")
	_close_menus()
	await _seated("03-grand-N12")
	if not await _footer(): return
	check(_tap(menu, Map.AREA+4) and _tap(menu, Map.SEAT+3*8+3) and _tap(menu, Map.CONFIRM)
		and main.cinema_environment.snapshot().seat == "I12", "Select and return to I12")
	if not await _footer(): return
	check(_tap(menu, Map.HALL+1) and menu.seat_map.hall == Halls.SCOPE and menu.seat_map.selected == "E08",
		"Scope preview begins at E08")
	await _capture("04-scope")
	check(_tap(menu, Map.AREA+4) and menu.seat_map.zone == 4, "Scope rear centre block")
	check(_tap(menu, Map.SEAT+8+3) and menu.seat_map.selected == "F08", "Select F08 in the scope chart")
	check(main.cinema_environment.hall_id == Halls.GRAND and main.cinema_environment.snapshot().seat == "I12",
		"Previews preserve the original hall and seat")
	await _capture("05-scope-F08")
	if not await _take(Map.CONFIRM, Halls.SCOPE, "F08"): return
	await _seated("06-scope-F08")
	if not await _footer(): return
	check(_tap(menu, Map.HALL+2) and menu.seat_map.selected == "C04" and not menu.seat_map.halls.has(Halls.VHS),
		"Studio chart shows C04, preview cannot unlock the secret")
	await _capture("07-studio-C04")
	if not await _take(Map.CONFIRM, Halls.STUDIO, "C04"): return
	await _seated("08-studio-C04")
	if not await _footer(): return
	check(menu.seat_map.halls.has(Halls.VHS) and not menu.seat_map.revealed, "Only a question mark after three visits")
	await _capture("09-secret")
	if not await _take(Map.HALL+3, Halls.VHS, "A01"): return
	await _seated("10-vhs-A01", false)
	if not await _footer("11-vhs-footer"): return
	check(menu.seat_map.revealed and menu.seat_map.hall == Halls.VHS, "Reveal name and wall art choices")
	await _capture("12-vhs-decor")
