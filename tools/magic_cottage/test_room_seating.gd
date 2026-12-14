extends "res://tests/test_cinema_player_integration.gd"
## Run with --script <this path> -- <fresh output directory>. The XR entry
## sampler is exercised with a synthetic clock, and the controls with real rooms.
const Placement := preload("res://scripts/seat_placement.gd")
const EYE := Vector3(0,1.15,1.82)
const START := Transform3D(Basis(Vector3.UP,.62),Vector3(.43,1.12,-.84))

func _run() -> void:
	output = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("appearance","background","dark")
	config.set_value("ui","language","zh")
	config.set_value("magic_cottage","style","scholar_studio")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1600,1440)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	main = InputMain.new()
	main.settings_path = output.path_join("settings.cfg")
	main.display = SupportedDisplay.new()
	viewport.add_child(main)
	main.report_timer.stop()
	main.video.history_enabled = false
	_close_menus()
	_entry()
	check(main._session_controls_state().seat_posture.is_empty(), "No chair in the dark background")
	for id in ["christmas_cabin", "magic_cottage"]:
		await _room(id)
	_close_menus()
	await _finish()

func _entry() -> void:
	var gate := Placement.new()
	var shifted := START.translated_local(Vector3.BACK * .35)
	check(not gate.ready(START, 0) and not gate.ready(shifted, 140), "Early tracking jump restarts the stable interval")
	check(not gate.ready(shifted, 300) and gate.ready(shifted, 330), "Wait for a stable eye")
	check(not gate.ready(null, 780) and not gate.ready(shifted, 1200), "Lost tracking restarts the whole wait")
	check(not gate.ready(START, 1300) and gate.ready(shifted, 2100), "Motion cannot block the entrance indefinitely")
	var up := START.basis * Basis(Vector3.RIGHT, PI/2. + .02)
	check(Placement.upright(up).is_equal_approx(START.basis), "Looking past vertical preserves heading")
	main.display.preview = false
	main.focused = false
	check(not main._seat_entry_ready(START), "No placement until session focus")
	main.focused = true
	check(not main._seat_entry_ready(START), "First tracked frame waits")
	main.display.preview = true

func _room(id: String) -> void:
	_close_menus()
	main.xr_camera.global_transform = START
	main.scenery.select("global", id)
	var cabin := id == "christmas_cabin"
	var room: Node3D
	for frame in 1800:
		await process_frame
		if main.background.choice != id: continue
		if cabin and main._cabin_aligned: room = main.christmas_cabin
		if not cabin and main.cottage and main.cottage.aligned: room = main.cottage.room
		if room and not main.shader_warmup.busy(): break
	check(room != null, id+" placed")
	if not room: return
	check(room.to_local(START.origin).is_equal_approx(EYE), id+" seated at the current head")
	main._show_full_library()
	main.recent_menu._activate_footer(main.recent_menu.SCENE_SETTINGS)
	var ui: Node3D = main.scenery_menu
	check(ui.visible and ui.view == "adjust" and ui.choices.targets.values().any(func(row): return row.key == "seat_forward"), id+" forward slider")
	var leaned := START.translated_local(Vector3(0,-.19,.35))
	leaned.basis *= Basis.from_euler(Vector3(-.4,-.5,0))
	main.xr_camera.global_transform = leaned
	for frame in 4: await process_frame
	check(is_equal_approx(room.to_local(leaned.origin).z, EYE.z+.35), id+" no continuous head following")
	_choose(ui, "recline")
	check(room.to_local(leaned.origin).is_equal_approx(EYE+Vector3(0,-.14,-.18)), id+" correct reclined eye after leaning back")
	check(room.global_basis.is_equal_approx(START.basis), id+" no turn towards the footer")
	check(main.xr_camera.global_transform.is_equal_approx(leaned), id+" camera tracking unchanged")
	_choose(ui, "lie")
	check(room.to_local(leaned.origin).is_equal_approx(EYE+Vector3(0,-.29,-.31)), id+" lying eye")
	_choose(ui, "lie")
	check(room.to_local(leaned.origin).is_equal_approx(EYE+Vector3(0,-.29,-.31)), id+" offsets never accumulate")
	ui._choice_changed("seat_forward", -50)
	check(room.to_local(leaned.origin).z <= EYE.z+.101, id+" rear trim stays in front of backrest")
	ui._choice_changed("seat_forward", 80)
	check(is_equal_approx(room.to_local(leaned.origin).z, EYE.z-.81), id+" trim limited to 50 cm")
	ui._choice_changed("cabin_lift" if cabin else "attic_lift", 60.)
	if cabin: main.christmas_cabin.tick(2.,1.,false)
	else: main.cottage.tick(2.,0,null)
	_choose(ui, "recenter")
	check(room.to_local(leaned.origin).is_equal_approx(EYE+Vector3(0,.31,-.31)), id+" recenter without a movie retains posture and lift")
	check(main._seat_forward_cm == 0 and main.settings.get_value("appearance","seat_posture") == "lie", id+" trim cleared, posture remembered")
	var up := Transform3D(START.basis * Basis(Vector3.RIGHT, PI/2.), START.origin)
	main.xr_camera.global_transform = up
	main._recenter()
	check(room.global_basis.is_equal_approx(START.basis) and room.to_local(up.origin).is_equal_approx(EYE+Vector3(0,.31,-.31)), id+" full recenter looking up")
	main.xr_camera.global_transform = START
	_choose(ui, "sit")
	ui._choice_changed("seat_forward", 20)
	check(room.to_local(START.origin).is_equal_approx(EYE+Vector3(0,.6,-.2)), id+" room-axis forward trim")
	ui._activate_footer(ui.SEAT_POSTURE)
	if DisplayServer.get_name() != "headless":
		main.xr_camera.global_transform = ui.global_transform * Transform3D(Basis.IDENTITY, Vector3(0,-.13,1.18))
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join(id+".png"))
	if not cabin:
		_close_menus()
		main.xr_camera.global_transform = START
		main._on_session_control("seat_recline")
		for style in ["", "scholar_studio"]:
			main.cottage.choose_style(style)
			for frame in 1500:
				await process_frame
				if main.cottage.style == style and not main.shader_warmup.busy(): break
			check(main.cottage.style == style and room.to_local(START.origin).is_equal_approx(EYE+Vector3(0,.46,-.18)), "Posture and lift survive live change to "+style)

func _choose(ui: Node3D, action: String) -> void:
	_press_target(ui, ui.SEAT_POSTURE)
	var found := 0
	for item in ui._buttons:
		if ui._scene_stance_target(item.target): found += 1
	check(found == 4, "Only three postures and seat recenter")
	var index: int = ui.SCENE_STANCES.map(func(item): return item[0]).find(action)
	_press_target(ui, ui.SCENE_STANCE-index)
	check(not ui._scene_stances_open, "Posture row closes after choosing "+action)

func _press_target(ui: Node3D, target: int) -> void:
	var rows: Array = ui._buttons.filter(func(item): return item.target == target)
	check(rows.size() == 1, "Single footer target "+str(target))
	if rows.size() != 1: return
	var point: Vector3 = rows[0].node.global_position
	var hit: Dictionary = ui.ray_hit(point+ui.global_basis.z, -ui.global_basis.z)
	check(hit.get("target") == target, "Ray hits footer "+str(target))
	if hit.get("target") == target: ui._activate_hit(hit)
