extends "res://tests/test_cinema_player_integration.gd"
## Exercise the real scene menu, focus, background audio and lighting without user data.

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/christmas-cabin/settings")
	DirAccess.make_dir_recursive_absolute(output)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1600, 1200)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	main = InputMain.new()
	main.settings_path = output.path_join("profile-%d/settings.cfg" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(main.settings_path.get_base_dir())
	main.display = SupportedDisplay.new()
	viewport.add_child(main)
	main.report_timer.stop()
	main.video.history_enabled = false
	var deadline := Time.get_ticks_msec() + 25000
	while (not main.christmas_cabin or main.ShaderWarmup.covering(main.christmas_cabin) or main.shader_warmup.busy()) and Time.get_ticks_msec() < deadline:
		await process_frame
	check(main.shader_warmup.warmed(main.ChristmasCabin.WARM_KEY), "A new profile warms the default cabin before interaction")
	var room: Node3D = main.christmas_cabin
	check(room != null and room.visible, "Fresh profile actually assembles the cabin")
	if not room:
		await _finish()
		return
	var i18n = load("res://scripts/i18n.gd")
	i18n.use("zh")
	main._sync_background_audio()
	var song := room.get_node_or_null("Carol") as AudioStreamPlayer
	check(song != null and song.stream.loop and song.stream.get_length() > 70., "The carol is an imported loop")
	check(main._session_controls_state().attic_settings, "The scene settings shortcut is available")
	main._show_full_library()
	main.recent_menu._activate_footer(main.recent_menu.SCENE_SETTINGS)
	var ui: Node3D = main.scenery_menu
	check(ui.visible and ui.view == "adjust" and ui.mode == "global", "Library footer opens the room adjustments")
	check(not ui._state.has("attic_wand") and not ui._state.has("attic_style"), "No wand or cross-room skin changes")
	for key in ["background_brightness", "cabin_lift", "cabin_style", "cabin_volume", "cabin_play_dim"]:
		check(ui.choices.targets.values().any(func(row): return row.get("key", "") == key), key + " is drawn")
	await _shot(ui, "room")
	ui._choice_changed("cabin_volume", 0.)
	await create_timer(.3).timeout
	check(song != null and song.stream_paused, "Zero volume suspends the loop")
	ui._choice_changed("cabin_volume", 45.)
	await create_timer(1.).timeout
	check(song != null and not song.stream_paused and is_equal_approx(song.volume_linear, .45), "Quiet playback resumes")
	ui._choice_changed("cabin_style", "warm")
	ui._choice_changed("background_brightness", .75)
	ui._choice_changed("cabin_lift", 60.)
	ui._choice_changed("cabin_play_dim", .5)
	for i in 120:
		room.tick(1./60., main.background.brightness, true)
	check(is_equal_approx(room.lift, .6) and is_equal_approx(room.to_local(main.xr_camera.global_position).y, 1.75), "The entire room follows the raised seat")
	check(room.style == "warm" and is_equal_approx(room._level, .375), "Film dimming combines with room brightness")
	var interior: MeshInstance3D = room.get_node("CabinInterior")
	check(is_equal_approx(interior.get_active_material(4).albedo_color.r, .375 * 1.12), "Baked fabric is dimmed")
	check(is_equal_approx(interior.get_active_material(0).get_shader_parameter("room_tint").x, .375 * 1.12), "Shader lighting follows fabric")
	main._recenter(false)
	check(is_equal_approx(room.to_local(main.xr_camera.global_position).y, 1.75), "Recentering preserves seat height")
	ui._activate(ui.COTTAGE_SCREEN)
	check(ui.view == "cottage_screen", "Screen placement opens")
	await _shot(ui, "screen")
	ui._choice_changed("cabin_screen_distance", 4.1)
	ui._choice_changed("cinema_picture_size", 60.)
	check(is_equal_approx(main._cabin_screen_distance(), 4.1) and is_equal_approx(main._cinema_picture_size(), .6), "Both sliders work before opening a video")
	ui._activate(ui.COTTAGE_RESET)
	check(is_equal_approx(main._cabin_screen_distance(), 6.545) and is_equal_approx(main._cinema_picture_size(), .85), "Placement restores the wall defaults")
	_close_menus()
	main.focused = false
	main._sync_background_audio()
	check(song != null and song.stream_paused, "No audio after focus loss")
	main.focused = true
	main.background_audio.paused = false
	main._sync_background_audio()
	check(song != null and song.stream_paused, "User audio takes priority")
	main.background_audio.paused = true
	main._sync_background_audio()
	check(song != null and not song.stream_paused, "Idle music resumes")
	var web: RefCounted = main.recent_menu.web_browser
	web.opened = true
	web.set_scene_suspended(true)
	await create_timer(.35).timeout
	check(song != null and song.stream_paused, "The scene picker over the browser keeps the carol paused")
	web.close(true)
	main.video.local_uri = "file:///test.mp4"
	main.video.media.state = "paused"
	main._sync_background_audio()
	await create_timer(.35).timeout
	check(song != null and song.stream_paused, "Pausing the movie does not restart the carol")
	main.video.local_uri = ""
	var saved := ConfigFile.new()
	check(saved.load(main.settings_path) == OK and saved.get_value("christmas_cabin","style","") == "warm" and not saved.has_section_key("magic_cottage", "seat_lift"), "Room settings are persistent and separate")
	await _finish()

func _shot(ui: Node3D, filename: String) -> void:
	if DisplayServer.get_name() == "headless": return
	var camera: Camera3D = main.xr_camera
	var pose := camera.global_transform
	camera.global_transform = ui.global_transform * Transform3D(Basis.IDENTITY, Vector3(0, -.05, 1.03))
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join(filename+".png"))
	camera.global_transform = pose
