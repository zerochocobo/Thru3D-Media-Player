extends "res://tests/test_cinema_free_screen.gd"
## The terrace in the real player: its page of settings, the hour in the bar, and the picture carried about.
##   godot --xr-mode off --path app/godot -s tests/render_terrace_player.gd -- --capture <classic|modern> [language]
const TERRACE := "aegean_terrace"

func _press(target: int) -> void:
	tap(target)
	app.scenery_menu.refresh()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var layout := args[1] if args.size() > 1 else "modern"
	var language := args[2] if args.size() > 2 else "zh"
	capture = true
	output = ProjectSettings.globalize_path("res://../../build/aegean/ui/" + layout + "-" + language)
	DirAccess.make_dir_recursive_absolute(output)
	var cfg := ConfigFile.new()
	cfg.set_value("appearance", "background", TERRACE)
	cfg.set_value("ui", "language", language)
	cfg.set_value("ui", "layout", layout)
	cfg.save(output.path_join("settings.cfg"))
	await _start()
	check(app._terrace_active(), "on the terrace")
	app.xr_camera.position.y = 1.2
	app._sync_cinema_screen(); app._sync_scene_film()
	var host: Node3D = app.terrace_environment
	var menu: Node3D = app.scenery_menu
	app.scenery.open()
	await shot("scenes")
	menu.show_adjust()
	menu.refresh()
	await shot("settings")
	for key in ["terrace_time", "terrace_pool", "terrace_volume"]:
		var found: Array = menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].get("key") == key)
		check(not found.is_empty(), key + " is on the page")
	var night: Array = menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].get("key") == "terrace_time" and menu.choices.targets[id].get("value") == "night")
	if not night.is_empty(): _press(night[0])
	check(host.time_mode == "night", "the page sets the hour " + host.time_mode)
	var pool: Array = menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].get("key") == "terrace_pool")
	if not pool.is_empty(): _press(pool[0])
	check(not host.pool_reflection, "and stills the pool")
	await shot("settings-night")
	check(menu._buttons.any(func(b): return b.target == menu.CINEMA_LIGHTS), "the hour in the bar")
	_press(menu.CINEMA_LIGHTS)
	check(host.time_mode == "auto", "the bar goes on to auto")
	_press(pool[0])
	menu.dismiss()
	# Taken by the picture itself, with a hand's ray.
	var before := _pose()
	var head: Transform3D = app._head_pose()
	var ray := (before.origin - head.origin).normalized()
	app.rays.right_hand = [head.origin, ray]
	app._begin_grab("right_hand", true)
	for i in 12:
		app.rays.right_hand = [head.origin, ray.rotated(Vector3.UP, deg_to_rad(2.5 * (i + 1))).rotated(Vector3.RIGHT, deg_to_rad(.5 * (i + 1)))]
		app._update_grab()
	app._on_controller_release("trigger_click", "right_hand")
	var after := _pose()
	check(after.origin.distance_to(before.origin) > 2. and after.basis.y.is_equal_approx(Vector3.UP), "the ray carries it upright " + str(after.origin))
	# And with the grip, reaching out.
	ray = (after.origin - head.origin).normalized()
	app.rays.right_hand = [head.origin, ray]
	app.move_poses.right_hand = Transform3D(Basis.looking_at(ray, Vector3.UP), head.origin)
	app._on_controller_button("grip_click", "right_hand")
	check(not app.interface_move.capture.is_empty(), "the grip takes it")
	app.move_poses.right_hand.origin += Vector3(.12, .03, 0)
	app._update_interface_move()
	app._on_controller_release("grip_click", "right_hand")
	check(_pose().origin.distance_to(after.origin) > .02 and _pose().basis.y.is_equal_approx(Vector3.UP), "the grip carries it upright " + str(_pose().origin))
	app.move_poses.clear()
	# By a corner.
	app._sync_cinema_screen()
	var placed := _pose()
	var width: float = app.video._flat.size.x
	var corner: Vector3 = app.video.panel.to_global(app.video.screen_corner(1))
	app.rays.right_hand = [head.origin, (corner - head.origin).normalized()]
	app._begin_grab("right_hand", true)
	check(not app._grab.get("resize", {}).is_empty(), "a corner is taken")
	app.rays.right_hand = [head.origin, ((placed.origin + (corner - placed.origin) * 1.3) - head.origin).normalized()]
	app._update_grab()
	app._on_controller_release("trigger_click", "right_hand")
	var foot := placed.origin.y - width * 9. / 32.
	check(app.video._flat.size.x > width * 1.1 and absf(_pose().origin.y - app.video._flat.size.x * 9. / 32. - foot) < .02, "it grows on its foot %f %f" % [width, app.video._flat.size.x])
	app.rays.clear()
	# Turned about: the lower left corner's arrow does a quarter at a time.
	app._sync_scene_film()
	for i in 40: host._model.advance(1.)
	app._show_player_menu()
	var bar: Node3D = app.player_menu
	bar._activate(bar.SCREEN_SETTINGS)
	await shot("player-screen")
	check(bar._adjust_rows.has(450) and bar._adjust_rows.has(451), "distance and size together")
	bar._activate(bar.SCREEN_SHAPE_GROUP)
	await shot("player-shape")
	bar.dismiss()
	app.player_menu.visible = false
	app.xr_camera.look_at_from_position(app.xr_camera.global_position, _pose().origin * Vector3(1, .7, 1))
	await shot("carried")
	print("Terrace player %s %s: %d checks, %d failures" % [layout, language, checks.size(), failures.size()])
	viewport.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)
