extends "res://tests/test_cinema_player_integration.gd"
## Whatever scene movement does to the viewer, what they keep around them comes along: web pages,
## picture-in-picture and casting windows, the book, a person cut out of the film. The film on the hall's
## own screen and a pinned control bar stay. Main's real seating chart, walking, turning and footer.
const BrowserFixture := preload("res://tests/test_web_browser_windows.gd")
const FloatingWindow := preload("res://scripts/floating_window.gd")
var extra: Node3D
var browser: RefCounted
var pages := false

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/seat-carry").simplify_path()
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	config.set_value("appearance", "cinema_seat", "N11")
	config.set_value("ui", "language", "en")
	config.set_value("ui", "layout", "modern" if OS.get_cmdline_user_args().has("modern") else "classic")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280, 800)
	viewport.own_world_3d = true
	root.add_child(viewport)
	main = InputMain.new()
	main.settings_path = output.path_join("settings.cfg")
	main.display = SupportedDisplay.new()
	viewport.add_child(main)
	check(main.ui_prefs.modern() == OS.get_cmdline_user_args().has("modern"), "The layout asked for is the one tested")
	main.set_process(false)
	main.video.set_process(false); main.photo.set_process(false)
	main.report_timer.stop()
	main.video.history_enabled = false; main.photo.history_enabled = false
	main.video.mode_memory = Memory.new(output.path_join("modes.cfg"))
	main.video.recent_files = Catalog.new(output.path_join("recent.cfg"))
	main.video.platform = HostTest.Host.new()
	main.video.local_uri = "file:///seat-carry.mp4"
	main.video.media.begin(7); main.video.media.state = "playing"
	main.video.media.format.width = 1920; main.video.media.format.height = 1080
	main.video._apply_geometry()
	main.video._waiting_first = false; main.video.requested_play = true
	main.video.panel.visible = true
	_close_menus()
	main.background.select("cinema"); main._update_background()
	var deadline := Time.get_ticks_msec() + 20000
	while main.cinema_environment.loading and Time.get_ticks_msec() < deadline:
		await create_timer(.01).timeout
	main._update_background(); main._sync_cinema_screen()
	check(main._cinema_scene_active() and main.cinema_environment.snapshot().seat == "N11", "The hall opens at the saved seat")
	if main._cinema_scene_active():
		_surround()
		_chart()
		_same_place()
		_walking()
		_raised()
		_person()
		_pinned()
		_following()
		_leaving()
	await _finish()

func _surround() -> void:
	main.recent_menu.attach_platform(BrowserFixture.Platform.new())
	browser = main.recent_menu.web_browser
	var platform: Object = main.recent_menu.platform
	platform.browser.windows = [{"id":1,"tab_id":1,"url":"https://example.com/a"}, {"id":2,"tab_id":2,"url":"https://example.com/b"}]
	platform.browser.tab_list = [{"id":1,"window":1},{"id":2,"window":2}]
	var head: Transform3D = main._head_pose()
	main.video.pip.set_count(2, head)
	main.airplay_session.pip._open(1, head)
	extra = FloatingWindow.new()
	main.add_child(extra)
	extra.show()
	extra.global_transform = head * Transform3D(Basis.IDENTITY, Vector3(.6, -.2, -1.1))
	_open_pages()

## Two web pages and a book: while they are open the sticks are theirs, so nobody walks with them.
func _open_pages() -> void:
	pages = true
	var head: Transform3D = main._head_pose()
	var library: Node3D = main.recent_menu
	if not library.visible: library.toggle()
	library._activate(library.NAV_BASE + library.Section.WEB)
	browser.open("https://example.com/a"); browser.next_poll = 0; browser.tick()
	check(browser.active() and browser.windows.has(2), "Two web pages are open")
	for id in [1, 2]:
		browser.windows[id].set_mode("floating")
		browser.windows[id].global_transform = head * Transform3D(Basis(Vector3.UP, .1 * id), Vector3(-1.4 + id, .1, -1.6))
		browser.windows[id].refresh(); browser.windows[id]._process(0)
	main.book.active = true; main.book.visible = true
	main.book.recenter(); main.book._arrive = 1.0; main.book._pose()

func _close_pages() -> void:
	pages = false
	_close_menus(); browser.close()
	main.book.active = false; main.book.visible = false

func _around() -> Dictionary:
	var found := {"picture-in-picture": main.video.pip.windows[1], "second picture-in-picture": main.video.pip.windows[2],
		"casting window": main.airplay_session.pip.windows[1], "any floating window": extra}
	if pages: found.merge({"web page": browser.windows[1], "second web page": browser.windows[2], "book": main.book})
	return found

func _film() -> Transform3D:
	return main.video.global_transform * main.video.flat_pose

## Runs [param act] and tells where everything went: with the viewer, or staying in the scene.
func _move(label: String, act: Callable, with_viewer := true, stays: Array = [], in_hall := true) -> void:
	var film := _film()
	var rig: Transform3D = main.xr_origin.global_transform
	var before := {}
	for name in _around(): before[name] = _around()[name].global_transform
	act.call()
	var moved: bool = not main.xr_origin.global_transform.is_equal_approx(rig)
	check(moved, label + ": the viewer was really moved")
	var motion: Transform3D = main.xr_origin.global_transform * rig.affine_inverse()
	for name in _around():
		var carried: bool = with_viewer and name not in stays
		var wanted: Transform3D = motion * before[name] if carried else before[name]
		var now: Transform3D = _around()[name].global_transform
		check(now.origin.distance_to(wanted.origin) < .002 and now.basis.is_equal_approx(wanted.basis),
			label + ": the " + name + (" comes along" if carried else " stays"), now.origin.distance_to(wanted.origin))
	if in_hall: check(_film().is_equal_approx(film), label + ": the film stays on the hall's screen")

func _take(id: String) -> void:
	main._on_session_control("cinema_seats")
	var menu: Node3D = main.scenery_menu
	check(menu.visible and menu.view == "seats", "The seating chart opens")
	menu.seat_map.selected = id
	menu.refresh()
	_click_scene_target(menu.SeatMap.CONFIRM)
	check(main.cinema_environment.snapshot().seat == id, "The chart seats the viewer in " + id, main.cinema_environment.snapshot().seat)

func _chart() -> void:
	_move("Choosing a seat far in front", _take.bind("C12"))
	# The head is turned towards the chart when the choice is confirmed.
	main.xr_camera.rotate_y(.4)
	_move("Choosing a seat with the head turned", _take.bind("H05"))
	main.xr_camera.rotate_y(-.4)
	check(browser.active() and browser.windows[1].visible and browser.windows[2].visible, "The pages are open again after the chart")

func _same_place() -> void:
	# The viewer rolled back in their chair: going back to the seat also brings the page back in front.
	main.xr_camera.position += Vector3(.3, 0, .4)
	_move("The same seat again", func(): main.cinema_environment.take_seat("H05"); main._after_cinema_seating(), false)
	main.xr_camera.position += Vector3(-.2, 0, .3)
	_move("Recentring", func(): main.cinema_environment.recenter_view(), false)
	main.xr_camera.position += Vector3(0, .1, 1.2)
	_move("A tracking jump", func(): main.cinema_environment._watch_tracking(), false)

func _walking() -> void:
	_close_pages()
	var hall: Node = main.cinema_environment
	_move("Standing up", func(): main._on_session_control("cinema_move_toggle"))
	check(hall.interaction == "move", "Free movement has begun")
	_neutral()
	_move("Turning with the stick", func(): main._process_sticks(Vector2.ZERO, Vector2(0, -.99), 1.0 / 72))
	_neutral()
	var eye: Vector3 = main.xr_camera.global_position
	for offset in [Vector3(.5, 0, 0), Vector3(-.5, 0, 0), Vector3(0, 0, .2)]:
		if hall.ray_hit(eye + offset, Vector3.DOWN).get("valid", false):
			main.rays.right_hand = [eye + offset, Vector3.DOWN]; break
	_move("Walking on", func(): _press("right_hand"); _release("right_hand"))
	_move("Returning to the seat", func(): main._on_session_control("cinema_move_toggle"))
	check(hall.snapshot().seat == "H05" and hall.interaction == "watch", "The viewer sits in their seat again")
	main._cinema_request_interaction("move"); _neutral()
	main.rays.right_hand = [hall._movement.seat_targets.marker("K09") + Vector3.UP * 2.0, Vector3.DOWN]
	_move("Sitting down in the chair pointed at", func(): _press("right_hand"); _release("right_hand"))
	check(hall.snapshot().seat == "K09", "The pointed chair was taken", hall.snapshot().seat)
	main.rays.clear()

func _raised() -> void:
	# Raised for lying down: windows stay under the hands, what is being read rises with the hall.
	_open_pages()
	_move("Raising the view", func(): main._set_cinema_view_tilt(40), true, ["book"])
	_move("Another seat with the view raised", _take.bind("F08"))
	_move("Lowering the view", func(): main._set_cinema_view_tilt(0), true, ["book"])

func _person() -> void:
	_close_pages()
	main._on_player_setting("alpha_keep_background", true)
	main.video.alpha_requested = true; main._update_background()
	check(main.portrait_screen.active and main._cinema_scene_active(), "A person is cut out in front of the hall")
	if not main.portrait_screen.active: return
	var rig: Transform3D = main.xr_origin.global_transform
	var person := _film()
	main.cinema_environment.take_seat("N12"); main._after_cinema_seating(); main._update_background()
	check(_film().is_equal_approx(main.xr_origin.global_transform * rig.affine_inverse() * person), "The person stays in front of the viewer in another seat")
	person = _film()
	main._set_cinema_view_tilt(30); main._update_background()
	check(_film().is_equal_approx(person), "Raising the view brings the person up with the hall")
	rig = main.xr_origin.global_transform
	main.cinema_environment.take_seat("C12"); main._after_cinema_seating(); main._update_background()
	check(_film().is_equal_approx(main.xr_origin.global_transform * rig.affine_inverse() * person), "And the person still follows to the next seat")
	main._set_cinema_view_tilt(0)
	main.video.alpha_requested = false; main._on_player_setting("alpha_keep_background", false)
	main._update_background(); main._sync_cinema_screen()
	check(main._cinema_scene_active() and not main.portrait_screen.active, "The film is back on the hall's screen")

func _pinned() -> void:
	_close_menus(); main._show_player_menu()
	var bar: Node3D = main.video_menu
	main._on_menu_action("space_lock")
	var held := bar.global_transform
	main.cinema_environment.take_seat("H12"); main._after_cinema_seating()
	check(bar.space_locked() and bar.global_transform.is_equal_approx(held), "A control bar pinned in place stays there")
	main._on_menu_action("space_lock")
	main.cinema_environment.take_seat("N12"); main._after_cinema_seating()
	check(bar.global_position.distance_to(main._head_pose().origin) < 2.0, "An ordinary one comes along")
	# A co-watch guest is seated without the chart; the page they have open is not left at the first seat.
	_close_menus(); main._show_full_library()
	var library: Node3D = main.recent_menu
	var rig: Transform3D = main.xr_origin.global_transform
	held = library.global_transform
	main.cinema_environment.take_seat("C12")
	check(library.global_transform.is_equal_approx(main.xr_origin.global_transform * rig.affine_inverse() * held), "An open menu comes along when someone else seats the viewer")
	_close_menus()

## With windows following the head, the move is not counted twice.
func _following() -> void:
	main.view_follow.set_enabled(true)
	for turn in 2: main.view_follow.sync_windows(main._head_pose(), true)
	var local: Transform3D = main._head_pose().affine_inverse() * extra.global_transform
	main.cinema_environment.take_seat("F08"); main._after_cinema_seating()
	for turn in 2: main.view_follow.sync_windows(main._head_pose(), true)
	check((main._head_pose().affine_inverse() * extra.global_transform).is_equal_approx(local), "A window following the head is moved once, not twice")
	main.view_follow.set_enabled(false)

func _leaving() -> void:
	_open_pages()
	_move("Leaving the hall", func(): main.background.select("dark"); main._update_background(), true, [], false)
	_close_pages()
