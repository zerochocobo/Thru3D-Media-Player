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
	var modern := OS.get_cmdline_user_args().has("modern")
	config.set_value("ui", "layout", "modern" if modern else "classic")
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
	check(main.ui_prefs.modern() == modern, "Exercise requested layout")
	main.report_timer.stop()
	main.video.history_enabled = false
	main.video.set_process(false)
	main.video.platform = HostTest.Host.new()
	_close_menus()
	_entry()
	check(main._session_controls_state().seat_posture.is_empty(), "No chair in the dark background")
	for id in ["christmas_cabin", "magic_cottage"]:
		await _room(id)
	_close_menus()
	main.scenery.select("global", "dark")
	for frame in 180:
		await process_frame
		if main.background.choice == "dark": break
	check(main._session_controls_state().cinema_tilt == null and main.xr_origin.global_transform == Transform3D.IDENTITY,
		"Leaving a tilted room gives the next scene the original tracking frame")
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
	main.xr_camera.transform = START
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
	if not cabin:
		check(main._session_controls_state().cinema_tilt == 37 and main.xr_camera.global_basis.is_equal_approx(
			START.basis * Basis(Vector3.RIGHT, -deg_to_rad(37.))), "Cabin to attic restores the shared angle exactly once")
		main._set_cinema_view_tilt(0)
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
	check(ui._tilt_fields.sliders.has(ui.VIEW_TILT), id+" has a tilt slider next to the seat choices")
	if DisplayServer.get_name() != "headless":
		main.xr_camera.global_transform = ui.global_transform * Transform3D(Basis.IDENTITY, Vector3(0,-.13,1.18))
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join(id+".png"))
	main.xr_camera.global_transform = START
	await _tilt(ui, room, id)
	_film_tilt(id)
	main._set_cinema_view_tilt(37)
	if not cabin:
		main._on_session_control("seat_recline")
		var tilted: Transform3D = main.xr_origin.global_transform
		for style in [""] + main.cottage.Skins.SKINS.keys():
			main.cottage.choose_style(style)
			for frame in 1500:
				await process_frame
				if main.cottage.style == style and not main.shader_warmup.busy(): break
			check(main.cottage.style == style and room.to_local(START.origin).is_equal_approx(EYE+Vector3(0,.46,-.18)), "Posture and lift survive live change to "+style)
			check(main._session_controls_state().cinema_tilt == 37 and main.xr_origin.global_transform.is_equal_approx(tilted),
				"Tilt survives live change to "+style)
			check(main.recent_menu.scene_overlay and main.video_menu.scene_overlay, "Menu protection survives style change to "+style)
			main._set_cinema_view_tilt(60)
			check(main.xr_camera.global_basis.is_equal_approx(START.basis * Basis(Vector3.RIGHT, -PI/3.)),
				"Absolute angle in "+style)
			main._set_cinema_view_tilt(37)

func _tilt(ui: Node3D, room: Node3D, id: String) -> void:
	var slider: Dictionary = ui._tilt_fields.sliders.get(ui.VIEW_TILT, {})
	if slider.is_empty(): return
	var rig: Node3D = main.xr_origin
	var camera: Node3D = main.xr_camera
	var level := rig.global_transform
	var placement := room.global_transform
	var panel := level.affine_inverse() * ui.global_transform
	camera.basis *= Basis(Vector3.RIGHT, PI/2.)
	var tracked := camera.transform
	var eye := camera.global_position
	var end: Vector3 = slider.node.to_global(Vector3(slider.left + slider.width, 0, 0))
	ui.press_pointer("right_hand", eye, (slider.node.global_position - eye).normalized(), true)
	ui.update_pointer("right_hand", eye, (end - eye).normalized(), true)
	check(slider.label.text == "90°" and rig.global_transform == level, id+" only previews the angle during drag")
	ui.release_pointer("right_hand", eye, (end - eye).normalized(), true)
	check(main._session_controls_state().cinema_tilt == 90 and camera.global_basis.is_equal_approx(START.basis),
		id+" compensates for a fully reclined head on release")
	check(camera.transform == tracked and camera.global_position.is_equal_approx(eye) and room.global_transform == placement,
		id+" keeps tracking, eye pivot, lift and room fixed")
	check(panel.is_equal_approx(rig.global_transform.affine_inverse() * ui.global_transform), id+" keeps the menu under the ray")
	var tilted := rig.global_transform
	main._update_background()
	check(rig.global_transform == tilted, id+" refresh does not double the angle")
	main.temporary_passthrough = true
	main._update_background()
	check(not ui.scene_overlay and not main.video_menu.scene_overlay, id+" restores ordinary depth in passthrough")
	check(rig.global_transform == level and main._session_controls_state().cinema_tilt == null, id+" levels in passthrough")
	main.focused = false
	main.temporary_passthrough = false
	main._update_background()
	check(rig.global_transform == level, id+" waits for tracking before restoring")
	main.focused = true
	# process_frame fires before Main's _process, including after a draw callback.
	for frame in 2: await process_frame
	check(ui.scene_overlay and main.video_menu.scene_overlay, id+" protects the open panel again when the room returns")
	check(rig.global_transform.is_equal_approx(tilted) and main._session_controls_state().cinema_tilt == 90, id+" restores on return")
	main._on_session_control("seat_recenter")
	check(rig.global_transform.is_equal_approx(tilted) and room.global_basis.is_equal_approx(START.basis), id+" re-seating keeps the angle")
	var turned := Basis(Vector3.UP, -.48)
	camera.basis = turned * Basis(Vector3.RIGHT, PI/2.)
	main._recenter()
	check(room.global_basis.is_equal_approx(turned) and camera.global_basis.is_equal_approx(turned),
		id+" full recenter takes the heading from level tracking and pitches around the new seat axis")
	if not ui._scene_stances_open: ui._activate_footer(ui.SEAT_POSTURE)
	_tap_footer(ui.VIEW_TILT + 1, ui)
	check(rig.global_transform == level and main._session_controls_state().cinema_tilt == 0, id+" slider reset restores tracking")
	camera.global_transform = START
	main._recenter()

func _film_tilt(id: String) -> void:
	_close_menus()
	var video: Node3D = main.video
	video.local_uri = "file:///room-tilt.mp4"
	video.media.begin(7)
	video.media.state = "playing"
	video.media.format.width = 1920
	video.media.format.height = 1080
	video.requested_play = true
	video._waiting_first = false
	video._apply_geometry()
	video.panel.visible = true
	main._sync_cinema_screen()
	check(main._cabin_picture_active() or main._cottage_picture_active(), id+" has a mounted film")
	var screen: Transform3D = video.panel.global_transform
	main._show_player_menu()
	_tap_footer(main.video_menu.SEAT_POSTURE)
	_tap_footer(main.video_menu.VIEW_TILT)
	main._sync_cinema_screen()
	check(main._session_controls_state().cinema_tilt > 0 and video.panel.global_transform.is_equal_approx(screen),
		id+" playback footer tilts the view and leaves the film mounted")
	_tap_footer(main.video_menu.VIEW_TILT + 1)
	_close_menus()
	video.close_video()
	main._sync_cinema_screen()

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
