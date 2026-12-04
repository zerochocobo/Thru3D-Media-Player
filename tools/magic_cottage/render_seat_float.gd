extends "res://tests/render_cinema_player.gd"
## The floating seat: the setting through the player, the same height kept across a change of
## style, and seat views of every room at rest and raised: sheet-<room>.png puts each view at 0 cm
## over the same view at 60 cm, to look over for anything the raised eye should not see. (Drawing the
## room from both sides and comparing does not find holes: it mostly shows surfaces that face away.)
## seat_headroom.gd checks the roof and walls about the raised head.
##   godot --xr-mode off --rendering-method gl_compatibility --path app/godot --script <this> -- <output dir> [language]
const Menu := preload("res://scripts/scenery_menu.gd")
const Library := preload("res://scripts/background_library.gd")
const Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
const VIEWS := [
	["front", Vector3(0,1.6,-4.)],
	["left", Vector3(-4.,.9,.6)],
	["right", Vector3(4.,.9,.6)],
	["down-left", Vector3(-2.2,0.,-.6)],
	["down-right", Vector3(2.2,0.,-.6)],
	["up", Vector3(0,4.5,-.5)],
	["back-up", Vector3(0,3.2,3.2)],
	["ball", Vector3(1.66,1.1,1.15)],
]
const TILE := Vector2i(320, 180)

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	output = args[0]
	I18n.use(args[1] if args.size() > 1 else "zh")
	DirAccess.make_dir_recursive_absolute(output)
	await _menu()
	if args.size() > 2 and args[2] == "menu": quit(0); return
	var config := ConfigFile.new()
	config.set_value("appearance","background","dark")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(960,540)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	main = RenderMain.new()
	main.settings_path = output.path_join("settings.cfg")
	main.display = Logic.SupportedDisplay.new()
	viewport.add_child(main)
	main.set_process(false)
	main.report_timer.stop()
	main.video.set_process(false)
	main.photo.set_process(false)
	main.video.history_enabled = false
	_close_menus()
	main.scenery.select("global","magic_cottage")
	for frame in 600:
		if main.cottage: break
		if not main._cottage_pending.is_empty(): main._sync_cottage(main._cottage_pending[0],main._cottage_pending[1])
		await process_frame
	for i in 4: await process_frame
	for node in main.xr_camera.get_children():
		if node.get_script() and str(node.get_script().resource_path).ends_with("startup_logo.gd"): node.free()
	var cottage: Node3D = main.cottage
	main._tick_cottage(.02)
	var floor_at: float = cottage.room.global_position.y
	var settle_at: Vector3 = cottage.models.get_node("Settle").global_position
	var ball_at: Vector3 = cottage.ball.global_position
	# Through the setting, as the scene settings slider sends it: it glides, then holds.
	main._on_setting_changed("attic_lift", 60)
	check(is_equal_approx(float(main.settings.get_value("magic_cottage","seat_lift",0.)), .6), "The height is saved", main.settings.get_value("magic_cottage","seat_lift"))
	main._tick_cottage(.05)
	check(cottage.seat_lift > 0. and cottage.seat_lift < .6, "The seat glides up rather than jumping", cottage.seat_lift)
	for i in 120: main._tick_cottage(1. / 60.)
	check(is_equal_approx(cottage.seat_lift, .6), "It arrives within two seconds", cottage.seat_lift)
	check(is_equal_approx(cottage.room.global_position.y, floor_at - .6), "The floor sinks 60 cm", cottage.room.global_position.y - floor_at)
	check(cottage.models.get_node("Settle").global_position.is_equal_approx(settle_at), "The settle stays under the sitter", cottage.models.get_node("Settle").global_position - settle_at)
	check(cottage.ball.global_position.is_equal_approx(ball_at), "The crystal ball stays by the hand", cottage.ball.global_position - ball_at)
	var ray := [ball_at + Vector3(0,.4,.6), (ball_at - (ball_at + Vector3(0,.4,.6))).normalized()]
	check(cottage.target(ray) == "Ball", "The ball still answers the wand", cottage.target(ray))
	main._on_setting_changed("attic_lift", 300)
	check(is_equal_approx(cottage.seat_lift_goal, .6), "Never above the highest", cottage.seat_lift_goal)
	# The attic's settings under the menus, beside Scene, as an imported scene has them.
	check(main._session_controls_state().get("attic_settings", false), "The attic offers its settings shortcut")
	main._show_full_library()
	var menu: Node3D = main.recent_menu
	menu.refresh_session_controls(true)
	var shortcut: Array = menu._buttons.filter(func(item): return item.target == menu.SCENE_SETTINGS)
	check(shortcut.size() == 1, "The settings button stands under the library")
	if shortcut.size() == 1:
		var panel: Transform3D = menu.global_transform
		main.xr_camera.global_position = panel * Vector3(.25, -.25, 1.3)
		main.xr_camera.look_at(panel * Vector3(.25, -.4, 0), Vector3.UP)
		await _shot("footer-attic")
		menu._activate_footer(menu.SCENE_SETTINGS)
		check(main.scenery_menu.visible and main.scenery_menu.view == "adjust" and main.scenery_menu.mode == "global", "It opens the attic's settings", [main.scenery_menu.visible, main.scenery_menu.view])
		check(str(main.scenery_menu._state.get("choice", "")) == "magic_cottage" and main.scenery_menu.choices.targets.values().any(func(item): return item.get("key", "") == "attic_lift"), "With the floating seat on it")
		main.xr_camera.global_position = main.scenery_menu.global_transform * Vector3(0, 0, 1.6)
		main.xr_camera.look_at(main.scenery_menu.global_position, Vector3.UP)
		await _shot("footer-attic-opened")
	_close_menus()
	main.scenery_menu.dismiss()
	# The weightless tide sinks the room further and carries the settle with the sitter, then hands
	# the room back to the floating seat.
	cottage.set_style("")
	cottage.display_spell(0)
	for i in 240: main._tick_cottage(1. / 60.)
	check(is_equal_approx(snappedf(cottage.room.position.y, .001), -1.4), "The tide sinks the room below the floating seat", cottage.room.position.y)
	check(cottage.models.get_node("Settle").position.is_equal_approx(Vector3(cottage.homes.Settle) + Vector3.UP * 1.4), "The settle rides the tide", cottage.models.get_node("Settle").position)
	for i in 300: main._tick_cottage(1. / 60.)
	check(cottage.spell == -2 and is_equal_approx(cottage.room.position.y, -.6), "After the tide the seat floats where it was", cottage.room.position.y)
	check(cottage.models.get_node("Settle").position.is_equal_approx(Vector3(cottage.homes.Settle) + Vector3.UP * .6), "The settle stays raised after the tide")
	var styles: Array = [""]
	styles.append_array(Skins.SKINS.keys())
	for id in styles:
		cottage.set_style(id)
		var name: String = "attic" if id == "" else str(id)
		check(is_equal_approx(cottage.seat_lift, .6) and is_equal_approx(cottage.room.position.y, -.6), "The height holds in " + name, cottage.room.position.y)
		check(cottage.models.get_node("Settle").position.is_equal_approx(Vector3(cottage.homes.Settle) + Vector3.UP * .6), "The settle floats in " + name)
		var sheet := Image.create(TILE.x * 4, TILE.y * 4, false, Image.FORMAT_RGB8)
		for row in 2:
			var lift := .6 * row
			cottage.set_seat_lift(lift, true)
			main._tick_cottage(.02)
			var room: Transform3D = cottage.room.global_transform
			for i in VIEWS.size():
				var view: Array = VIEWS[i]
				main.xr_camera.global_position = room * (Vector3(0,1.15+lift,1.82))
				main.xr_camera.look_at(room * Vector3(view[1]), Vector3.UP)
				var shot := await _shot("%s-%02d-%s" % [name, roundi(lift * 100), view[0]])
				shot.convert(Image.FORMAT_RGB8)
				shot.resize(TILE.x, TILE.y, Image.INTERPOLATE_BILINEAR)
				sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, TILE), Vector2i(i % 4 * TILE.x, (i / 4 * 2 + row) * TILE.y))
		sheet.save_png(output.path_join("sheet-%s.png" % name))
	cottage.set_seat_lift(.6, true)
	viewport.queue_free()
	await process_frame
	print("SEAT FLOAT checks ", checks.size(), " failures ", failures.size())
	for failure in failures: print("  ", failure)
	quit(1 if failures.size() else 0)

## The attic's scene settings with the new row.
func _menu() -> void:
	var view := SubViewport.new(); view.size = Vector2i(1400, 1200); view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(view)
	var camera := Camera3D.new(); camera.current = true; view.add_child(camera)
	var library := Library.new(); library.directory = output.path_join("library"); view.add_child(library)
	var menu := Menu.new(); menu.library = library
	menu.state_provider = func(_mode): return {"selected": "magic_cottage", "choice": "magic_cottage", "status": "", "busy": false,
		"brightness": 1.0, "attic_wand": "ebony", "attic_style": "crystal_cave", "attic_lift": 35, "attic_lift_max": 60,
		"cottage_screen": {"near": 1.2, "far": 6.6, "minimum": 35., "maximum": 135., "play_dim": .25}}
	view.add_child(menu); menu.open("global")
	menu.view = "adjust"; menu.refresh()
	var row := menu.choices.targets.values().filter(func(item): return item.get("key","") == "attic_lift")
	check(not row.is_empty(), "The attic's settings have the floating seat row")
	camera.global_position = menu.global_position + Vector3(0, -.05, 1.6)
	await create_timer(.2).timeout
	await RenderingServer.frame_post_draw
	view.get_texture().get_image().save_png(output.path_join("menu-%s.png" % I18n.language))
	view.queue_free()
	await process_frame
