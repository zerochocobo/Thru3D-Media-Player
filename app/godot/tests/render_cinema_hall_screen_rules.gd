extends "res://tests/render_cinema_halls.gd"
## Real hall meshes, player, screen adjustments and browser window. Only the
## web platform and decoder are fixtures. Run with desktop GL Compatibility.
const Web := preload("res://tests/test_web_browser_windows.gd")
const HALLS := [Halls.GRAND, Halls.SCOPE, Halls.STUDIO, Halls.VHS]
const SIZE := [.70, .65, .60, .55]
const ARC := [12., 9., 5., 0.]

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/cinema-hall-screen-rules")
	if not await _start_player(): await _finish(); return
	await _prepare_cinema_capture()
	_close_menus()
	var platform := Web.Platform.new()
	main.recent_menu.attach_platform(platform)
	# The mock platform is an Object owned by this test, not a RefCounted.
	main.tree_exited.connect(func(): platform.free(), CONNECT_ONE_SHOT)
	_set_video_source(Vector2i(956, 400)) # Full width in every room.
	for i in HALLS.size():
		var id: String = HALLS[i]
		_movie(id, i)
		var window := _browser(id)
		if not window: break
		# Carry the same projected page to the next hall, including the return to Grand.
		var next: String = HALLS[(i + 1) % HALLS.size()]
		var ok: bool = main._switch_cinema_hall(next, Halls.manifest(next).default_seat)
		check(ok and window.on_screen(), id + " keeps the projected page during switch")
		if not ok: break
		main._update_background()
		var deadline := Time.get_ticks_msec() + 30000
		while main.cinema_environment.loading and Time.get_ticks_msec() < deadline: await process_frame
		main._update_background()
		while main.shader_warmup.busy() and Time.get_ticks_msec() < deadline: await process_frame
		check(main._cinema_scene_active() and main._current_hall() == next, next + " ready")
		_page(next, window)
		main.recent_menu.web_browser.close()
		_close_menus()
		main._sync_cinema_screen()
		check(not main.video.browser_screen_owned and main.video.panel.visible, next + " restores the movie")
		main.video.requested_play = true
	check(absf(main._cinema_picture_size() - SIZE[0]) < .0001 and is_equal_approx(main.video.screen_curve, ARC[0]),
		"Grand restores its size and arc after all three other rooms")
	var cfg := ConfigFile.new()
	check(cfg.load(main.settings_path) == OK, "Read back user preferences")
	for i in HALLS.size():
		var id: String = HALLS[i]
		check(absf(float(cfg.get_value("appearance", Halls.key(id,"cinema_picture_size"), 0)) - SIZE[i]) < .0001
			and is_equal_approx(float(cfg.get_value("appearance", Halls.key(id,"cinema_curve_degrees"), 0)), ARC[i]),
			id + " stores separate size and arc")
	await _finish()

func _movie(id: String, i: int) -> void:
	var tv := id == Halls.VHS
	var screen: Dictionary = Halls.manifest(id).screen
	var full := Vector2(screen.width, screen.width / 2.39)
	var video: Node3D = main.video
	check(main._cinema_picture_resizable() and video._flat.size.is_equal_approx(full)
		and is_zero_approx(video.screen_curve), id + " starts full and flat", video._flat.size)
	var max_arc := 0. if tv else rad_to_deg(full.x / 24.)
	var state: Dictionary = main._menu_state()
	check(state.screen_scene_curve == (not tv) and is_equal_approx(state.screen_curve_max, max_arc),
		id + " curvature control and full-width limit", state.screen_curve_max)
	main._on_playback_adjustment("screen_curve", 180.)
	check(is_equal_approx(video.screen_curve, max_arc) and main.cinema_screen_border.visible == (not tv)
		and (tv or is_equal_approx(video._curve_radius(), 24.)), id + " upper limit and black border")
	main._on_playback_adjustment("cinema_picture_size", 10.)
	check(video._flat.size.is_equal_approx(full * .4) and is_equal_approx(video.screen_curve, max_arc * .4),
		id + " clamps to 40% and updates the legal arc")
	main._on_playback_adjustment("screen_curve", -10.)
	main._on_playback_adjustment("cinema_picture_size", 130.)
	check(video._flat.size.is_equal_approx(full) and is_zero_approx(video.screen_curve)
		and not main.cinema_screen_border.visible, id + " clamps to 100% and flat")
	main._on_player_setting("screen_curve", ARC[i])
	main._on_playback_adjustment("cinema_picture_size", SIZE[i] * 100.)
	var target: Vector3 = video.panel.to_global(video.screen_corner(1))
	main._on_playback_adjustment("cinema_picture_size", 100.)
	var head: Transform3D = main._head_pose()
	main._show_player_menu()
	main.player_menu.global_position += head.basis.x * 3.0
	var point: Vector3 = video.panel.to_global(video.screen_corner(1))
	main.rays.right_hand = [head.origin, (point - head.origin).normalized()]
	main._update_corner_hover()
	main._on_controller_button("trigger_click", "right_hand")
	check(main._grab.get("resize", {}).has("scene_picture"), id + " grabs upper right corner")
	main.rays.right_hand = [head.origin, (target - head.origin).normalized()]
	main._update_grab()
	main._on_controller_release("trigger_click", "right_hand")
	main.rays.clear()
	_close_menus()
	# The drag solver bisects 16 times. Allow sub-millimetre rounding at the largest screen.
	check(video._flat.size.distance_to(full * SIZE[i]) < .001 and is_equal_approx(video.screen_curve, ARC[i]),
		id + " drag matches slider at saved arc", video._flat.size)
	var drawn: Vector2 = video._flat.size
	main._zoom_video(.2)
	check(video._flat.size.is_equal_approx(drawn), id + " ordinary stick zoom cannot resize a fixed movie")

func _browser(id: String) -> Node3D:
	var menu: Node3D = main.recent_menu
	var browser: RefCounted = menu.web_browser
	main._on_setting_changed("web_cinema_screen", false)
	menu.visible = true
	menu.section = menu.Section.WEB
	browser.open("https://example.invalid/video")
	browser.tick()
	var window: Node3D = browser.windows.get(1)
	check(browser.active() and window != null, id + " opens the simulated page")
	if not window: return null
	main._sync_cinema_screen()
	check(not window.on_screen() and main.video.requested_play, id + " floating page leaves movie playing")
	window.set_size_percent(125., false)
	check(is_equal_approx(window.global_basis.get_scale().x, 1.25), id + " floating window can resize")
	browser.action(browser.BASE + 8)
	main._sync_cinema_screen()
	check(not main.video.requested_play and main.video.browser_screen_owned and not main.video.panel.visible,
		id + " manual projection pauses and hides the movie")
	_page(id, window)
	browser.action(browser.BASE + 8)
	main._sync_cinema_screen()
	check(not window.on_screen() and not main.video.browser_screen_owned
		and is_equal_approx(window.global_basis.get_scale().x, 1.25), id + " detach restores the floating scale")
	browser.playback_return = {"native_uri":"webvideo://1", "cinema_window":1}
	browser.restore_playback(false)
	browser.tick()
	check(window.on_screen(), id + " returns from native player to the screen")
	window.set_mode("floating")
	main._on_setting_changed("web_cinema_screen", true)
	browser.open()
	browser.tick()
	main._sync_cinema_screen()
	check(window.on_screen() and main.video.browser_screen_owned, id + " opens directly on screen when preferred")
	return window

func _page(id: String, window: Node3D) -> void:
	if id == Halls.VHS:
		main._sync_cinema_screen()
		check(main.cinema_environment._counter_seconds == 42, "Deck reads the projected tab's 42.5s video after switching")
	var screen: Dictionary = Halls.manifest(id).screen
	var centre := Vector3(screen.position[0], screen.position[1], screen.position[2] + .06)
	var page: Dictionary = window.page_layout()
	var size: Vector2 = window.render_size()
	var fit := size * minf(screen.width / size.x, screen.height / size.y)
	check(window.on_screen() and page.size.is_equal_approx(fit) and page.pose.origin.is_equal_approx(centre),
		id + " page fits and is centred on this screen", page)
	window.browser.curve = 25.
	window.adjust_size(-.3)
	window.set_size_percent(60., false)
	check(window.page_layout().size.is_equal_approx(fit) and window.page_shape(fit).is_empty()
		and not main._cinema_picture_resizable(), id + " projected page ignores floating zoom and bend")
	var eye: Vector3 = main.xr_camera.global_position
	var uv: Variant = window.page_point(eye, (centre - eye).normalized())
	check(uv is Vector2 and uv.distance_to(Vector2(.5,.5)) < .001, id + " central ray maps to the centre of the page", uv)
