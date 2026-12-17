extends "res://tests/test_cinema_player_integration.gd"
## No media open. Exercise the bundled cinema, the drawing panel, Main's
## stick router and the ordinary footer, using the cinema suite's tracked rays.
const FRAME := 1.0 / 72

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/doodle-cinema").simplify_path()
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	config.set_value("appearance", "cinema_seat", "N11")
	config.set_value("ui", "language", "en")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280, 800)
	viewport.own_world_3d = true
	root.add_child(viewport)
	main = InputMain.new()
	main.settings_path = output.path_join("settings.cfg")
	viewport.add_child(main)
	main.set_process(false)
	main.report_timer.stop()
	main.doodle.store.directory = output.path_join("draw-%d" % Time.get_ticks_usec())
	_close_menus()
	check(main.background.select("cinema"), "Cinema can be selected")
	main._update_background()
	var deadline := Time.get_ticks_msec() + 20000
	while main.cinema_environment.loading and Time.get_ticks_msec() < deadline:
		await create_timer(.01).timeout
	main._update_background()
	main._sync_cinema_screen()
	check(main._cinema_scene_active() and main.cinema_environment.snapshot().seat == "N11",
		"Bundled cinema opens at the saved non-default seat", main.cinema_environment.snapshot())
	if main._cinema_scene_active():
		main._open_toolbox("doodle")
		var panel: Node = main.doodle.panel
		for i in 300:
			if panel.visible: break
			await process_frame
			main.doodle.tick(FRAME)
		check(panel.visible, "Brush preparation finished in the cinema")
		panel._activate(panel.MUSIC)
		var music: Node = main.music_menu
		check(music.visible and main.doodle.music_open, "Drawing opens the music page in the cinema")
		for menu in [music, main.recent_menu]:
			var state: Dictionary = menu.session_controls_provider.call()
			check(not state.scenery_enabled and not state.cinema_visible and not state.cinema_seats
				and state.scene_move.is_empty() and state.seat_posture.is_empty(), "Music and import cannot bypass drawing to change the scene")
		check(not music._buttons.any(func(item): return item.target == music.FREE_MOVEMENT),
			"No movement shortcut on the drawing playlist")
		main._close_music_menu()
		check(not main.doodle.music_open and panel.visible, "Music returns to the seated drawing")
		panel._activate(panel.CLOSE)
		check(not main.doodle.active and main.recent_menu.visible and main.cinema_environment.snapshot().seat == "N11",
			"Closing a seated drawing session still returns to the library and keeps the seat")
		_walk_and_close(false)
		_walk_and_close(true)
	await _finish()

func _walk_and_close(back_to_pen: bool) -> void:
	var label := "Return to pen first" if back_to_pen else "Close while walking"
	_close_menus()
	main.rays.clear()
	var hall: Node = main.cinema_environment
	check(hall.take_seat("N11"), label + " starts seated")
	var seat: Vector3 = main.xr_camera.global_position
	if back_to_pen: main.scenery.open()
	main._open_toolbox("doodle")
	var drawing: Node = main.doodle
	var panel: Node = drawing.panel
	panel._activate(panel.MOVE)
	drawing.tick(FRAME)
	check(drawing.active and drawing.space.moving and hall.interaction == "move" and not hall.has_seat(),
		label + " leaves the seat through the drawing movement control")
	var aisle: Vector3 = main.xr_camera.global_position
	if back_to_pen:
		panel._activate(panel.RETURN)
		check(drawing.active and not drawing.space.moving and main._cinema_input_blocked(),
			label + " blocks scene input while painting")
	panel._activate(panel.CLOSE)
	check(not drawing.active and main._active_menu() == null and not main._cinema_input_blocked(),
		label + " hands control to the scene without a modal menu")
	check(main._cinema_seat_return() and hall.interaction == "move" and main.xr_camera.global_position.is_equal_approx(aisle),
		label + " preserves the standing location and offers Return to seat", hall.snapshot())
	main.rays.right_hand = [aisle + Vector3(.5, 0, 0), Vector3.DOWN]
	_press("right_hand")
	check(hall.snapshot().capture_hand.is_empty(), label + " ignores a stick held through exit")
	_neutral()
	_press("right_hand")
	check(hall.snapshot().capture_hand == "right_hand", label + " right stick aims after centering")
	_release("right_hand")
	check(main.xr_camera.global_position.distance_to(aisle) > .3, label + " stick release teleports")
	main._on_controller_button("trigger_click", "right_hand")
	main._on_controller_release("trigger_click", "right_hand")
	var menu: Node = main._active_menu()
	check(menu != null and main._session_controls_state().cinema_seat_return, label + " trigger reveals Return to seat")
	if menu: _tap_footer(menu.FREE_MOVEMENT, menu)
	check(hall.has_seat() and hall.snapshot().seat == "N11" and main.xr_camera.global_position.is_equal_approx(seat),
		label + " a single footer click restores N11", hall.snapshot())
