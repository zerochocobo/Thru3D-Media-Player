extends SceneTree
## Main's actual production routes with the bundled environment and synthetic
## tracked rays. This checks desktop logic, not OpenXR or decoder pixel fidelity.
const Bindings := preload("res://scripts/controller_bindings.gd")
const HostTest := preload("res://tests/test_player_menu.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Catalog := preload("res://scripts/recent_files.gd")
var checks: Array[Dictionary] = []
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/cinema-player-integration")
var main: Node3D
var viewport: SubViewport

class SupportedDisplay extends XrDisplay:
	func supports_passthrough() -> bool: return true

class InputMain extends "res://scripts/main.gd":
	var rays := {}
	var move_poses := {}
	var focused := true
	func _ray(hand: String) -> Variant: return rays.get(hand)
	func _move_pose(hand: String) -> Variant: return move_poses.get(hand, super._move_pose(hand))
	func _input_focused() -> bool: return focused
	func _head_tracked() -> bool: return true

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, label: String, detail: Variant = "") -> void:
	checks.append({"label": label, "passed": ok, "detail": str(detail)})
	if not ok:
		failures.append(label + (": " + str(detail) if not str(detail).is_empty() else ""))
		printerr("FAIL: " + failures.back())

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	config.set_value("appearance", "cinema_seat", "N11")
	config.set_value("ui", "language", "en")
	var modern := OS.get_cmdline_user_args().has("modern")
	config.set_value("ui", "layout", "modern" if modern else "classic")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280, 800)
	viewport.own_world_3d = true
	root.add_child(viewport)
	main = InputMain.new()
	main.settings_path = output.path_join("settings.cfg")
	main.display = SupportedDisplay.new()
	viewport.add_child(main)
	check(main.ui_prefs.modern() == modern, "Exercise requested layout")
	main.set_process(false)
	main.video.set_process(false); main.photo.set_process(false)
	main.report_timer.stop()
	main.video.history_enabled = false; main.photo.history_enabled = false
	main.video.mode_memory = Memory.new(output.path_join("modes.cfg"))
	main.video.recent_files = Catalog.new(output.path_join("recent.cfg"))
	main.video.platform = HostTest.Host.new()
	main.video.local_uri = "file:///cinema-integration.mp4"
	main.video.media.begin(7); main.video.media.state = "playing"
	main.video.media.format.width = 1920; main.video.media.format.height = 1080
	main.video._apply_geometry()
	main.video._waiting_first = false; main.video.requested_play = true
	main.video.control.duration_ms = 600000
	main.video.control.observed_position_ms = 120000
	main.video.audio_volume = 50
	main.video.panel.visible = true
	_close_menus()
	check(main.has_method("_cinema_scene_active") and main.get("cinema_environment") != null,
		"Production main exposes the cinema host and integration API")
	if not main.has_method("_cinema_scene_active") or main.get("cinema_environment") == null:
		await _finish(); return
	_playback_routes("dark", true)
	var original_rig: Transform3D = main.xr_origin.global_transform
	var original_camera_local: Transform3D = main.xr_camera.transform
	var original_size: Vector2 = main.video._flat.size
	var preferences := _screen_preferences()
	main.scenery._command("screen_style", {"scope":"video","key":"light_style","value":"glow"})
	main._update_passthrough_relight(.016)
	check(main.passthrough_relight.enabled, "Ordinary glow starts on a floating screen")
	check(main.background.select("cinema"), "Cinema is available through the production background selector")
	main._update_background()
	var deadline := Time.get_ticks_msec() + 20000
	while main.cinema_environment.loading and Time.get_ticks_msec() < deadline:
		await create_timer(0.01).timeout
	main._update_background(); main._sync_cinema_screen()
	check(main.cinema_environment.is_ready and main._cinema_scene_active(), "Bundled imported GLB and navigation activate in main", main.cinema_environment.snapshot())
	if not main._cinema_scene_active():
		await _finish(); return
	main._update_passthrough_relight(.016)
	check(not main.passthrough_relight.enabled and main.screen_style.lit("video"), "Cinema suspends glow without clearing its preference")
	main.scenery._command("screen_style", {"scope":"video","key":"light_style","value":"off"})
	_projector_routes()
	check(main.xr_camera.transform.is_equal_approx(original_camera_local), "Entering cinema changes rig without overwriting tracked camera local pose")
	check(main.cinema_environment.snapshot().seat == "N11", "Production main restores the globally saved seat on its first cinema load")
	var world_screen: Transform3D = main.video.global_transform * main.video.flat_pose
	check(is_equal_approx(main.video._flat.size.x, 32.0), "Cinema video uses the 32 metre physical screen envelope",
		{"mesh": main.video._flat.size, "scale": main.video.screen_scale, "base": main.video._screen_base, "saved": main._cinema_screen_saved})
	check(_screen_preferences() == preferences, "Entering cinema does not persist its 32 metre envelope as user preferences")
	main.xr_camera.position += Vector3(0.12, -0.06, 0.04)
	main._update_view_follow(); main._place_screen(); main._sync_cinema_screen()
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(world_screen), "Room-scale head movement and screen placement keep cinema screen fixed")
	main.xr_camera.transform = original_camera_local
	_picture_size_routes(world_screen, preferences)
	_picture_gesture_routes(world_screen, preferences)
	_playback_routes("cinema-watch", false)
	_panel_reopen_routes()
	_view_tilt_routes()
	_footer_shortcut_routes()
	await _seat_routes()
	_movement_routes()
	_menu_and_capture_routes()
	_panel_lock_routes()
	await _scenery_modal_routes()
	_context_routes()
	_immersive_completion_menu_routes()
	_return_routes()
	var expected: Dictionary = main._cinema_screen_saved.duplicate(true)
	main._reset_picture()
	main._apply_screen_preset("home150")
	main._on_playback_adjustment("screen_scale", 3000)
	main._set_screen_preference("scale", 999)
	main._save_playback_adjustments()
	check(_screen_preferences() == preferences, "All screen write paths reject cinema dimensions, even direct preference writes")
	for choice in ["morning", "dark", "belfast"]:
		main.background.select(choice); main._update_background()
		check(not main.recent_menu.scene_overlay and not main.photo_menu.scene_overlay and not main.music_menu.scene_overlay,
			"Leaving cinema restores ordinary menu depth: " + choice)
		check(main._cinema_screen_saved.is_empty() and is_equal_approx(main.video.screen_scale, float(expected.screen_scale)), "Background switch restores ordinary scale: " + choice)
		main._on_setting_changed("screen_scale", 999)
		main.background.select("cinema"); main._update_background()
	_curve_routes(world_screen, preferences)
	main._sync_cinema_lights()
	check(not main.cinema_environment.lights_on, "Playing defaults to dark auditorium")
	main._on_setting_changed("cinema_lights", "on")
	check(main.cinema_environment.lights_on, "Manual lighting action overrides playback")
	main._on_setting_changed("cinema_lights", "auto")
	_auto_light_routes()
	_viewing_brightness_routes()
	_screen_light_routes()
	await _recenter_and_saved_seat_routes(world_screen)
	check(_screen_preferences() == preferences, "Seat changes, walking and recenter never overwrite ordinary screen preferences")
	main.xr_camera.basis = Basis.from_euler(Vector3(0.2, 0.65, 0.1))
	main.background.select("dark"); main._update_background()
	check(not main._cinema_scene_active() and not main.cinema_environment.selected, "Leaving cinema deselects and hides bundled scenery")
	main._update_passthrough_relight(.016)
	check(main.passthrough_relight.enabled and main.passthrough_relight._radial, "Leaving cinema restores the saved radial effect")
	check(main.xr_origin.global_transform.is_equal_approx(original_rig), "Leaving cinema restores pre-cinema rig")
	var ordinary_pose: Transform3D = main._view_pose(main.video.screen_distance, 0)
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(ordinary_pose), "Leaving cinema automatically faces the current heading instead of restoring a stale world pose")
	main._place_screen(); main._update_view_follow()
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(ordinary_pose), "Normal placement stays stable after leaving cinema")
	main._turn_picture(0.12, 0.05)
	check(not (main.video.global_transform * main.video.flat_pose).is_equal_approx(ordinary_pose), "Ordinary dragging works immediately after leaving cinema")
	check(main.video._flat.size.is_equal_approx(original_size), "Leaving cinema restores pre-cinema video dimensions")
	check(_screen_preferences() == preferences, "Leaving cinema restores without saving scene dimensions")
	await _photo_close_routes()
	await _finish()

func _panel_reopen_routes() -> void:
	var rig: Transform3D = main.xr_origin.global_transform
	var menu: Node3D = main.video_menu
	var screen: Transform3D = main.video.global_transform * main.video.flat_pose
	var scope: String = main.controller_bindings.move_scope
	main.controller_bindings.move_scope = "panel"
	main._clear_controls_locks()
	for hand in ["left_hand", "right_hand"]:
		_close_menus(); main._show_player_menu()
		var head: Transform3D = main._head_pose()
		var before: Transform3D = menu.global_transform
		var play: Dictionary = menu._buttons.filter(func(item): return item.target == 102)[0]
		main.rays[hand] = [head.origin, (play.node.global_position - head.origin).normalized()]
		main.move_poses[hand] = head
		main._on_controller_button("grip_click", hand)
		check(not main.interface_move.capture.is_empty(), "Scene panel accepts physical grip: " + hand)
		main.move_poses[hand].origin.x += .2
		main._update_interface_move(); main._on_controller_release("grip_click", hand)
		check(not menu.global_transform.is_equal_approx(before), "Physical grip moves scene controls: " + hand)
		var offset: Transform3D = main.InterfaceMove.menu_head(head).affine_inverse() * menu.global_transform
		var held: Transform3D = menu.global_transform
		# Moving the observer never makes an already open panel chase their head.
		main.xr_origin.position += Vector3(7, .1, 3)
		main.xr_origin.rotate_y(PI)
		main._sync_cinema_transport(); menu.refresh()
		check(menu.global_transform.is_equal_approx(held), "Visible scene panel stays stable while observer moves: " + hand)
		menu.dismiss()
		head = main._head_pose()
		main.rays[hand] = [head.origin, -head.basis.z]
		main._on_controller_button("trigger_click", hand); main._on_controller_release("trigger_click", hand)
		check(menu.visible and menu.global_position.distance_to(head.origin) < 2.0,
			"Trigger retrieves controls after walking beyond the old ray range and turning: " + hand)
		check(menu.global_transform.is_equal_approx(main.InterfaceMove.menu_head(head) * offset),
			"Scene reopen preserves the grip offset relative to the current observer: " + hand)
		main._on_menu_action("space_lock")
		held = menu.global_transform
		menu.dismiss(); main.xr_origin.position += Vector3(.3, .1, .2); main._show_player_menu()
		check(menu.space_locked() and menu.global_transform.is_equal_approx(held),
			"Locked scene controls keep their world position on reopen: " + hand)
		main._on_menu_action("space_lock")
		check(not menu.space_locked() and menu.global_transform.is_equal_approx(held),
			"Unlock releases scene controls without jumping: " + hand)
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(screen), "Panel reopen and grip never move the cinema movie screen")
	main.xr_origin.global_transform = rig
	main.controller_bindings.move_scope = scope
	main.interface_move.placements.erase(main._menu_key(menu)); main.view_follow.forget(main._menu_key(menu))
	main.rays.clear(); main.move_poses.clear(); _close_menus()

func _panel_lock_routes() -> void:
	_close_menus(); main._show_player_menu()
	var menu: Node3D = main.video_menu
	main._on_menu_action("space_lock")
	var pose: Transform3D = menu.global_transform
	var camera: Transform3D = main.xr_camera.transform
	main.xr_camera.position += Vector3(.3, .1, .2)
	menu.dismiss(); main._show_player_menu()
	check(menu.space_locked() and menu.global_transform.is_equal_approx(pose), "Production cinema reopen preserves the locked panel")
	main._show_recent_menu()
	check(main._library_is_attached() and main.recent_menu.space_locked(), "Cinema playback library inherits the panel lock")
	main._on_menu_action("space_lock")
	check(not main.recent_menu.space_locked(), "Unlock also releases the attached cinema library")
	var library_local: Transform3D = main.recent_menu.transform
	var screen: Transform3D = main.video.global_transform * main.video.flat_pose
	var scope: String = main.controller_bindings.move_scope
	main.controller_bindings.move_scope = "all"
	main.move_poses.right_hand = main._head_pose()
	main.rays.right_hand = [main._head_pose().origin, menu.global_position - main._head_pose().origin]
	main._begin_interface_move("right_hand", "grip_click")
	check(not main.interface_move.capture.is_empty(), "Grip captures unlocked cinema playback/library controls")
	main.move_poses.right_hand.origin.x += .2
	main._update_interface_move(); main.interface_move.cancel()
	check(not menu.global_transform.is_equal_approx(pose), "Production cinema grip moves the panel")
	check(main.recent_menu.transform.is_equal_approx(library_local), "Attached cinema library follows the dragged panel")
	var library_world: Transform3D = main.recent_menu.global_transform
	menu.refresh()
	check(main.recent_menu.global_transform.is_equal_approx(library_world), "Attached cinema library retains its dragged pose after refresh")
	main._sync_cinema_screen()
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(screen), "Dragging all cinema controls keeps the actual movie screen fixed")
	main.controller_bindings.move_scope = scope
	main.move_poses.clear(); main.rays.clear()
	main.xr_camera.transform = camera
	_close_menus(); main._reposition_cinema_menus()

func _scenery_modal_routes() -> void:
	_close_menus(); main._cinema_request_interaction("watch")
	main.background.select("belfast"); main._update_background()
	for choice in ["cinema","belfast","cinema"]:
		main._show_full_library()
		main.recent_menu.section=main.recent_menu.Section.SETTINGS
		main.recent_menu.tab=main.recent_menu.GENERAL_TAB
		main.recent_menu.scroll=.12; main.recent_menu.refresh()
		var scroll: float=main.recent_menu.scroll
		main.recent_menu._activate_footer(main.recent_menu.SCENERY)
		var menu: Node3D=main.scenery_menu
		check(menu.visible and not main.recent_menu.visible,"Scene modal hides its library without closing it: "+choice)
		await _select_scene_backdrop(choice)
		var head: Transform3D=main._head_pose()
		check(menu.visible and menu.global_position.distance_to(head.origin)<3.0,"Open scene modal stays near the relocated viewer: "+choice,menu.global_position.distance_to(head.origin))
		check(menu.scene_overlay==main._cinema_scene_active(),"Scene modal follows cinema chair-occlusion protection: "+choice)
		_click_scene_target(menu.CLOSE)
		var distance: float=main.recent_menu.to_global(main.recent_menu.panel_centre()).distance_to(head.origin)
		check(main.recent_menu.visible and distance<3.0,"Closing scene restores the original library near the viewer without toggling it: "+choice,distance)
		check(main.recent_menu.section==main.recent_menu.Section.SETTINGS and main.recent_menu.tab==main.recent_menu.GENERAL_TAB and is_equal_approx(main.recent_menu.scroll,scroll),"Relocation preserves the hidden library page and scroll: "+choice)
		var tab: Dictionary=main.recent_menu._buttons.filter(func(item): return item.target==main.recent_menu.TAB_BASE+main.recent_menu.GENERAL_TAB)[0]
		var ray: Vector3=(tab.node.global_position-head.origin).normalized()
		check(int(main.recent_menu.ray_hit(head.origin,ray).get("target",-999))==int(tab.target),"Restored library accepts rays immediately: "+choice)
		_close_menus()
	# A hidden panel lock belongs to the departing view frame, not the old seat.
	main.background.select("belfast"); main._update_background(); main._show_full_library()
	var library: Node3D=main.recent_menu
	var ordinary: Transform3D=library.global_transform
	library.set_meta("space_locked",true); library.set_meta("space_pose",ordinary); library.set_meta("space_head",main._head_pose())
	for choice in ["cinema","belfast"]:
		library._activate_footer(library.SCENERY); await _select_scene_backdrop(choice)
		main.scenery_menu.dismiss()
		check(library.visible and library.space_locked() and library.global_position.distance_to(main.xr_camera.global_position)<3.0,"Hidden library lock follows the changed rig frame: "+choice)
		var pose: Transform3D=library.global_transform
		main._place_menu(library,true)
		check(library.global_transform.is_equal_approx(pose) and library.get_meta("space_pose").is_equal_approx(pose),"Reopening keeps the relocated panel lock stable: "+choice)
	check(library.global_transform.is_equal_approx(ordinary),"Locked library returns to its original frame after the cinema round trip")
	for key in ["space_locked","space_pose","space_head"]: library.remove_meta(key)
	# Playback and attached-library menus already have cinema transport placement.
	for attached in [false,true]:
		_close_menus(); main.background.select("belfast"); main._update_background(); main._show_player_menu()
		if not main.video_menu.space_locked(): main._on_menu_action("space_lock")
		if attached: main._show_recent_menu()
		var source: Node3D=main.recent_menu if attached else main.video_menu
		source._activate_footer(source.SCENERY); await _select_scene_backdrop("cinema"); main.scenery_menu.dismiss()
		check(source.is_visible_in_tree() and source.to_global(source.panel_centre()).distance_to(main.xr_camera.global_position)<3.0,"Cinema transport returns near the viewer without a second rig transform: "+str(attached))
		check(main.video_menu.space_locked(),"Scenery switch preserves the playback panel lock: "+str(attached))
		if attached: check(main._library_is_attached(),"Scenery switch preserves the playback library attachment")
		main._on_menu_action("space_lock"); _close_menus()
	main.background.select("belfast"); main._update_background(); main._clear_controls_locks()
	main.background.select("cinema"); main._update_background()

func _select_scene_backdrop(choice: String) -> void:
	var menu: Node3D=main.scenery_menu
	var card: int=menu._cards.find_custom(func(item): return item.id==choice)
	var wanted := floori(float(card) / menu.SCENE_COLUMNS)
	for i in absi(wanted - menu.builtin_page):
		_click_scene_target(menu.BUILTIN_NEXT if wanted > menu.builtin_page else menu.BUILTIN_PREVIOUS)
	_click_scene_target(menu.CARD+card)
	var deadline:=Time.get_ticks_msec()+20000
	while not main.scenery._pending.is_empty() and Time.get_ticks_msec()<deadline: await process_frame
	check(main.background.choice==choice and main.scenery._pending.is_empty(),"Ray selection commits the requested backdrop: "+choice)

func _click_scene_target(target: int) -> void:
	var menu: Node3D=main.scenery_menu
	var buttons: Array=menu._buttons.filter(func(item): return item.target==target)
	check(not buttons.is_empty() and buttons[0].enabled,"Scene action is available: %d"%target)
	if buttons.is_empty(): return
	var point: Vector3=buttons[0].node.global_position+buttons[0].node.global_basis.z*.4
	menu.press_pointer("right_hand",point,-menu.global_basis.z,true)
	menu.release_pointer("right_hand",point,-menu.global_basis.z,true)

func _photo_close_routes() -> void:
	main.video.close_video()
	main._on_setting_changed("background", "cinema")
	var deadline := Time.get_ticks_msec() + 15000
	while main.cinema_environment.loading and Time.get_ticks_msec() < deadline:
		await create_timer(.01).timeout
	check(main._cinema_scene_active(), "Photo close fixture has a loaded cinema")
	for route in ["comic", "comic_no_browser", "photo", "delete", "forget", "eject", "photo_splat"]:
		_close_menus()
		var comic: bool = route.begins_with("comic")
		var uri := "comic://close-regression/0" if comic else "file:///storage/close-regression/page.png"
		main.photo_active = true; main.player_menu = main.photo_menu
		main.photo.local_uri = uri; main.photo.display_name = "page.png"
		main.photo.geometry = 0; main.photo.archive_mode = comic
		main.photo.queue.assign([{"uri": uri, "title": "page.png", "kind": "image"}])
		main.photo.changed.emit()
		check(main._cinema_scene_active() and main._active_background() == main.background, "Reading stays in the cinema: " + route)
		match route:
			"delete": main._prepare_file_delete(uri)
			"forget": main._forget_deleted_file(uri)
			"eject": main._release_storage_readers({"id": "/storage/close-regression", "removable": true})
			"photo_splat": await _photo_splat_from_seat()
			_: main._close_current_media(route != "comic_no_browser")
		# Do not repair state from the test: the production close route must restore
		# scenery immediately after close_image's synchronous changed callback.
		check(not main.photo_active and main.photo.local_uri.is_empty() and main.player_menu == main.video_menu,
			"Close exits the photo session: " + route)
		check(main._cinema_scene_active() and main.cinema_environment._model.visible,
			"Close immediately restores the actual cinema model: " + route)
		check(main.display.scenery == main.background.ready_sky(), "Close keeps the shared sky: " + route)
		check(main.background.choice == "cinema" and main.settings.get_value("appearance", "background") == "cinema", "Close preserves the shared choice: " + route)
		await process_frame
		check(main._cinema_scene_active(), "Cinema stays restored on the next frame: " + route)
	main.background.select("dark")

func _photo_splat_from_seat() -> void:
	# Both photo conversions hand the viewer an in-memory model on the same frame.
	var colour := Image.create(64, 96, false, Image.FORMAT_RGB8)
	colour.fill(Color.WHITE)
	var depth := Image.create(64, 96, false, Image.FORMAT_RF)
	depth.fill(Color(.5, 0, 0))
	var model := preload("res://scripts/photo_portrait_splat.gd").build(colour, depth,
		Vector4(0, 0, 1, 1), "", Vector3(0, 0, 3), Vector2(4.0 / 3.0, 2), 4096)
	var seated: Transform3D = main._head_pose()
	main.photo.splat_created.emit(model)
	var viewer: Node3D = main.model_viewer
	check(viewer.active and not main._cinema_scene_active(), "Photo conversion leaves the hall")
	var head: Transform3D = main._head_pose()
	check(seated.origin.y - head.origin.y > 1.0, "The selected seat is well above the tracking space", [seated.origin, head.origin])
	var ahead: Vector3 = viewer._level(-head.basis.z)
	var hand: Vector3 = head.origin + ahead * viewer.HAND_AHEAD + Vector3.DOWN * viewer.HAND_DROP
	var node: Node3D = viewer.item().node
	check(node.global_position.is_equal_approx(hand), "Photo model opens within reach after leaving the seat", [node.global_position, hand])
	var floor_y: float = head.origin.y - main.scene_import.eye_height("stand")
	await process_frame
	check(viewer.space.floor_grid.visible and is_equal_approx(viewer.space.floor_grid.global_position.y, floor_y),
		"The grid uses the restored eye height", [viewer.space.floor_grid.global_position.y, floor_y])
	check(viewer.space.plate.visible and viewer.space.plate.global_position.y < hand.y
		and viewer.space.plate.global_position.y > floor_y, "The hand-size base plate sits under the model")
	viewer.command("hand", false)
	await process_frame
	check(is_equal_approx(viewer.space.measured().base, floor_y) and not viewer.space.plate.visible,
		"1:1 stands on the restored floor", [viewer.space.measured().base, floor_y])
	viewer.close()
	check(main.xr_camera.global_transform.is_equal_approx(seated), "Closing the photo model restores the seat")

func _recenter_and_saved_seat_routes(world_screen: Transform3D) -> void:
	_close_menus(); main._cinema_request_interaction("move"); _neutral()
	var seat: Dictionary = main.cinema_environment._manifest.seats.filter(func(item): return item.id == "N10")[0]
	var seat_eye := Vector3(float(seat.eye_position[0]), float(seat.eye_position[1]), float(seat.eye_position[2]))
	main.rays.right_hand = [seat_eye + Vector3.UP, Vector3.DOWN]
	_press("right_hand"); _release("right_hand")
	check(main.cinema_environment.snapshot().seat == "N10", "Recenter fixture sits in a real non-default seat through the production stick route", main.cinema_environment.ray_hit(main.rays.right_hand[0], main.rays.right_hand[1]))
	main.xr_camera.position += Vector3(.1, -.07, .03)
	main.cinema_environment._rotate_around_head(.8)
	var tracked: Transform3D = main.xr_camera.transform
	main._show_player_menu()
	main._on_menu_action("recenter")
	var seat_sound: String = main.SceneSound.scene("cinema", "grand_cinema", seat_eye)
	check(seat_sound != "grand_cinema" and main.video.film_sound.scene == seat_sound, "The hall sounds as it does from the chosen seat", main.video.film_sound.scene)
	# Seated, recentring puts the eye back on the seat: headset off and on may have moved the head anywhere.
	check(main.xr_camera.global_position.is_equal_approx(seat_eye) and main.cinema_environment.snapshot().seat == "N10",
		"Player recenter returns to the chosen seat's eye position")
	check(main.xr_camera.transform.is_equal_approx(tracked), "Cinema recenter never overwrites the tracked camera local transform")
	var eye: Vector3 = main.xr_camera.global_position
	var centre: Array = main.cinema_environment.snapshot().screen.position
	var direction := Vector3(float(centre[0]), eye.y, float(centre[2])) - eye
	var forward: Vector3 = -main.xr_camera.global_basis.z
	forward.y = 0
	check(absf(wrapf(main.cinema_environment._head_yaw() - float(seat.get("yaw", 0.0)), -PI, PI)) < .001
		and forward.normalized().dot(direction.normalized()) > .95, "Recenter faces the screen from the chosen seat")
	# A system recenter (or headset off and on) shifts the tracking origin under the seated viewer.
	main.xr_camera.position += Vector3(.7, .2, -.9)
	main._on_system_recentered()
	check(main.xr_camera.global_position.is_equal_approx(seat_eye) and main.cinema_environment.snapshot().seat == "N10",
		"System recenter route puts the viewer back in the selected seat instead of returning home")
	main.xr_camera.transform = tracked; main.cinema_environment.recenter_view()
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(world_screen), "Recenter leaves the auditorium screen fixed")
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	check(saved.get_value("appearance", "cinema_seat", "") == "N10", "Last seated position is saved globally to disk")
	_close_menus(); main._cinema_request_interaction("move")
	check(main.settings.get_value("appearance", "cinema_seat", "") == "N10", "Roaming never erases the last seated location")
	check(main.video.film_sound.scene == seat_sound, "Walking about keeps the sound of the last seat", main.video.film_sound.scene)
	main.background.select("dark"); main._update_background()
	main.background.select("cinema"); main._update_background()
	check(main.cinema_environment.snapshot().seat == "N10", "Re-entering cinema keeps the saved seat")
	# A fresh environment exercises the same saved-setting input as a new app,
	# including asynchronous model/navigation loading and initial rig placement.
	var restored := preload("res://scripts/environments/cinema_environment.gd").new()
	var rig := Node3D.new(); viewport.add_child(rig)
	var camera := Camera3D.new(); camera.position.y = 1.6; rig.add_child(camera)
	viewport.add_child(restored)
	restored.saved_seat = str(saved.get_value("appearance", "cinema_seat", ""))
	restored.configure(rig, camera); restored.select(true)
	var deadline := Time.get_ticks_msec() + 20000
	while restored.loading and Time.get_ticks_msec() < deadline: await create_timer(.01).timeout
	check(restored.active and restored.snapshot().seat == "N10", "A fresh cinema load restores the global seat instead of the default")
	check(camera.global_position.is_equal_approx(seat_eye), "Fresh load places the real eye at the saved seat's authored position")
	restored.free(); rig.free()
	main._show_full_library(); main.recent_menu.section = main.recent_menu.Section.SETTINGS
	main.recent_menu.tab = main.recent_menu.BACKGROUND_TAB; main.recent_menu.refresh()
	var before_home: Vector3 = main.xr_camera.global_position
	main._on_setting_changed("cinema_home", true)
	check(main.cinema_environment.snapshot().seat == "I12" and main.xr_camera.global_position.distance_to(before_home) > 1,
		"Global Return to start actually moves from the selected seat to default I12")
	var default_seat: Dictionary = main.cinema_environment._manifest.seats.filter(func(item): return item.id == "I12")[0]
	var default_eye := Vector3(float(default_seat.eye_position[0]), float(default_seat.eye_position[1]), float(default_seat.eye_position[2]))
	check(main.xr_camera.global_position.is_equal_approx(default_eye), "Global Return to start restores the default seat's full position and height")
	check(main.settings.get_value("appearance", "cinema_seat", "") == "I12", "Explicit Return to start updates the remembered seat")
	check(main.video.film_sound.scene == "grand_cinema", "The default seat is the hall as it always sounded", main.video.film_sound.scene)
	_seat_map(default_eye, tracked, world_screen)
	_close_menus(); main._cinema_request_interaction("move"); _neutral()
	eye = main.xr_camera.global_position
	main.rays.right_hand = [eye, Vector3.DOWN]; _press("right_hand")
	main._recenter()
	check(main.xr_camera.global_position.is_equal_approx(eye) and main.cinema_environment.interaction == "move",
		"Standing recenter preserves floor position and free movement mode")
	check(main.cinema_environment.snapshot().capture_hand.is_empty(), "Recenter cancels held teleport aim")
	_release("right_hand")
	check(main.xr_camera.global_position.is_equal_approx(eye), "Releasing a canceled aim after recenter cannot teleport")
	main._on_setting_changed("cinema_home", true)
	main.rays.clear()

func _viewing_brightness_routes() -> void:
	check(main._library_settings().cinema_viewing_brightness == "low", "Viewing brightness defaults to the original darkest lighting")
	_close_menus(); main._show_full_library()
	main.recent_menu.section = main.recent_menu.Section.SETTINGS
	main.recent_menu.tab = main.recent_menu.BACKGROUND_TAB; main.recent_menu.refresh()
	main.scenery.open(main.recent_menu); main.scenery_menu.view="adjust"; main.scenery_menu.refresh()
	main._on_setting_changed("cinema_lights", "on")
	for level in ["soft", "dim", "low"]:
		main._on_setting_changed("cinema_viewing_brightness", level)
		var expected: float = main.cinema_environment.VIEWING_LIGHT_LEVELS[level]
		check(main.cinema_environment._light_mix == expected, "Viewing click immediately changes the real room without closing the menu: " + level)
		main._sync_cinema_lights()
		check(main.cinema_environment._light_mix == expected and main._cinema_viewing_preview,
			"Frame sync preserves live viewing preview: " + level)
	main._on_setting_changed("cinema_viewing_brightness", "soft")
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	check(saved.get_value("appearance", "cinema_viewing_brightness") == "soft", "Selected viewing brightness persists to disk")
	main.scenery_menu.view="scene"; main.scenery_menu.refresh()
	main._sync_cinema_lights(); main.cinema_environment._process(2.0)
	check(not main._cinema_viewing_preview and main.cinema_environment._light_mix == 1,
		"Leaving background settings ends preview and restores manual on")
	main._on_setting_changed("cinema_lights", "auto"); main.cinema_environment._process(2.0)
	check(main.cinema_environment._light_mix == .2, "Normal automatic playback retains the saved soft viewing level")
	main.scenery_menu.view="adjust"; main.scenery_menu.refresh()
	main.video.media.state = "paused"
	main._cinema_lights_idle_since = Time.get_ticks_msec() - main.CINEMA_LIGHTS_UP_DELAY_MS - 1
	main._on_setting_changed("cinema_viewing_brightness", "dim")
	check(main.cinema_environment._light_mix == .08, "Paused playback also previews the chosen brightness immediately")
	var uri: String = main.video.local_uri
	main.video.local_uri = ""; main.video.media.state = "idle"
	main._on_setting_changed("cinema_viewing_brightness", "soft")
	check(main.cinema_environment._light_mix == .2, "An empty cinema previews brightness immediately without starting playback")
	main.video.local_uri = uri
	main._on_setting_changed("cinema_viewing_brightness", "low")
	main._on_setting_changed("cinema_viewing_brightness", "invalid")
	check(main.settings.get_value("appearance", "cinema_viewing_brightness") == "low", "Unknown brightness cannot overwrite the saved level")
	main.video.media.state = "playing"
	_close_menus(); main._sync_cinema_lights(); main.cinema_environment._process(2.0)
	check(main.cinema_environment._light_mix == 0 and not main._cinema_viewing_preview,
		"Closing settings returns to the exact original darkest playback state")

func _screen_light_routes() -> void:
	check(main._library_settings().cinema_screen_light == 1.0, "The cinema gain defaults to Medium")
	for legacy in [false, true]:
		main.settings.set_value("appearance", "cinema_screen_light", legacy)
		check(main._library_settings().cinema_screen_light == (1.0 if legacy else 0.0), "Old screen light switch loads as Off or Medium")
	main._update_cinema_film_light(.016)
	check(main.cinema_film_light.enabled and not main.screen_style.lit("video"), "Cinema reflections work with video glow off")
	check(main.cinema_film_light.fast_layer == main.modern_gpu, "Screen light follows the GPU tier")
	var colors: Array[Color] = [Color.RED, Color.GREEN, Color.BLUE]
	main.cinema_film_light.colors = colors
	main.cinema_environment.set_film_light(main.cinema_film_light.colors)
	var saved := ConfigFile.new()
	var receiver: ShaderMaterial
	for entry in main.cinema_environment._light_materials:
		if entry.material.shader != main.cinema_environment.Description.FIXTURE_SHADER:
			receiver = entry.material
			break
	check(receiver != null, "Hall contains a surface receiving screen light")
	for strength: float in [0.5, 1.6, 1.0]:
		main._on_setting_changed("cinema_screen_light", strength)
		saved.load(main.settings_path)
		check(saved.get_value("appearance", "cinema_screen_light") == strength and main._library_settings().cinema_screen_light == strength,
			"Screen light strength persists " + str(strength))
		check(main.cinema_film_light.enabled and main.cinema_environment.film_light == [Color.RED, Color.GREEN, Color.BLUE],
			"Changing intensity preserves the sampled colours " + str(strength))
		if receiver:
			for index in 3:
				var light: Vector3 = receiver.get_shader_parameter(main.cinema_environment.FILM_UNIFORMS[index])
				var expected := Vector3.ZERO
				# The hall's own light map keeps screen light on a finer scale than room light.
				var scale: float = main.cinema_environment.FILM_SHARE.get(main.cinema_environment.hall_id, 1.0)
				if receiver.shader == main.cinema_environment.Description.SURFACE_SHADER:
					scale *= float(main.cinema_environment._manifest.get("screen_light_scale", 8.0)) / main.cinema_environment.LIGHT_SCALE
				expected[index] = strength * scale
				check(light.is_equal_approx(expected),
					"Each zone immediately uses the original sample times the new gain " + str(strength))
	main._on_setting_changed("cinema_screen_light", 0.0)
	check(main.cinema_environment.film_light.all(func(color): return color == Color.BLACK), "Turning screen light off clears all film lighting immediately")
	check(not main.cinema_film_light.enabled and main._library_settings().cinema_screen_light == 0.0,
		"Disabled screen light stops sampling and updates the production menu state")
	saved.load(main.settings_path)
	check(saved.get_value("appearance", "cinema_screen_light") == 0.0, "Screen light preference is saved to disk")
	main._on_setting_changed("cinema_lights", "on")
	check(main.cinema_environment.lights_on and main.cinema_environment.film_light[0] == Color.BLACK,
		"House lights remain independent from disabled film lighting")
	main._on_setting_changed("cinema_screen_light", true)
	main._update_cinema_film_light(.1)
	# With no film the blank screen throws no light, so re-enabling only resumes sampling.
	check(main.cinema_film_light.enabled and main.cinema_environment.film_light[0].r < .01,
		"Re-enabling screen light resumes sampling without lighting a blank screen")
	main.cinema_film_light.colors = colors.duplicate()
	main.cinema_environment.set_film_light(colors)
	for style in ["glow", "extend", "off", "radial"]:
		main.scenery._command("screen_style", {"scope":"video","key":"light_style","value":style})
		main._update_cinema_film_light(0.)
		main._update_passthrough_relight(.016)
		check(main.cinema_film_light.enabled and main.cinema_environment.film_light == colors,
			"Video style leaves the cinema sampler and its colours intact: " + style)
		check(not main.passthrough_relight.enabled and not main.mood_light_state().on,
			"No ordinary light over cinema: " + style)
	main._on_setting_changed("cinema_lights", "auto")

func _projector_routes() -> void:
	var room: Node3D = main.cinema_environment
	room._process(1.0)
	check(room._projector != null and room._projector.get_shader_parameter("projection") == 1.0,
		"A playing film lights the imported booth")
	main.video._waiting_first = true
	check(not main._cinema_projecting(null), "No projector light before the first picture")
	main.video._waiting_first = false
	main.photo_active = true
	check(not main._cinema_projecting(null), "A photo does not light the projector")
	main.photo_active = false
	main.video.media.state = "buffering"
	check(not main._cinema_projecting(null), "Initial buffering keeps the projector dark")
	main.video.media.last_pair = {"frame_id": 1}
	check(main._cinema_projecting(null), "A rebuffer keeps the projected frame lit")
	main.video.media.last_pair = {}
	main.video.media.state = "paused"; main.seek_feedback.phase = "preview"
	check(main._cinema_projecting(null), "A stick seek keeps the projector lit")
	main.seek_feedback.phase = ""
	for state in ["paused", "ended", "closed", "error"]:
		main.video.media.state = state
		check(not main._cinema_projecting(null), "Projector extinguishes on " + state)
	main.video.media.state = "playing"

func _auto_light_routes() -> void:
	var requested: bool = main.video.requested_play
	var state: String = main.video.media.state
	var uri: String = main.video.local_uri
	# A stale play request with nothing open must not keep the house dark.
	main.video.local_uri = ""; main.video.requested_play = true; main.video.media.state = "idle"
	main._cinema_lights_idle_since = 0
	main._sync_cinema_lights()
	check(main.cinema_environment.lights_on, "Auto keeps the lights up when no film is open")
	main.video.local_uri = uri if not uri.is_empty() else "file:///film.mp4"
	main.video.requested_play = true
	main.video.media.state = "idle"
	main._sync_cinema_lights()
	check(not main.cinema_environment.lights_on, "Auto keeps the house dark while a requested film is still opening")
	main.video.media.state = "buffering"; main._cinema_lights_idle_since = Time.get_ticks_msec() - main.CINEMA_LIGHTS_UP_DELAY_MS - 1
	main._sync_cinema_lights()
	check(not main.cinema_environment.lights_on and main._film_dark() and not main._film_playing(),
		"A seek's buffering keeps the house dark although the film is not reported as playing")
	main.video.media.state = "paused"
	main._sync_cinema_lights()
	check(not main.cinema_environment.lights_on, "A brief stop does not flash the house lights")
	main._cinema_lights_idle_since = Time.get_ticks_msec() - main.CINEMA_LIGHTS_UP_DELAY_MS - 1
	main._sync_cinema_lights()
	check(main.cinema_environment.lights_on, "Auto raises the house lights once playback has really stopped")
	# A held seek stick keeps the decoder paused between its preview frames.
	for phase in ["preview", "waiting", "done"]:
		main.seek_feedback.phase = phase
		main._sync_cinema_lights()
		main._cinema_lights_idle_since = Time.get_ticks_msec() - main.CINEMA_LIGHTS_UP_DELAY_MS - 1 if main._cinema_lights_idle_since >= 0 else -1
		main._sync_cinema_lights()
		check(not main.cinema_environment.lights_on, "A stick seek in its %s phase keeps the house dark" % phase)
	main.seek_feedback.phase = ""
	main._cinema_lights_idle_since = Time.get_ticks_msec() - main.CINEMA_LIGHTS_UP_DELAY_MS - 1
	main._sync_cinema_lights()
	check(main.cinema_environment.lights_on, "The house lights follow a real pause again after the seek")
	# Closing a film keeps its uri and play request, but the closed session is not loading.
	main.video.media.state = "playing"; main._sync_cinema_lights()
	check(not main.cinema_environment.lights_on, "Auto darkens the house again for the next film")
	main.video.media.state = "closed"; main._sync_cinema_lights()
	main._cinema_lights_idle_since = Time.get_ticks_msec() - main.CINEMA_LIGHTS_UP_DELAY_MS - 1
	main._sync_cinema_lights()
	check(main.cinema_environment.lights_on, "Auto raises the house lights after the film is closed")
	main._on_setting_changed("cinema_lights", "off")
	check(not main.cinema_environment.lights_on, "Manual off keeps the house dark while stopped")
	main._on_setting_changed("cinema_lights", "auto")
	main.video.requested_play = requested
	main.video.media.state = state
	main.video.local_uri = uri
	main._cinema_lights_idle_since = 0
	main._sync_cinema_lights()

func _picture_size_routes(full_screen: Transform3D, preferences: Dictionary) -> void:
	var full_scale: float = main.video.screen_scale
	var full_height: float = main.video._flat.size.y
	main._on_playback_adjustment("cinema_picture_size", 60.0)
	var smaller: Transform3D = main.video.global_transform * main.video.flat_pose
	check(is_equal_approx(main.video.screen_scale, full_scale * 0.6) and is_equal_approx(main.video._flat.size.y, full_height * 0.6),
		"Picture size scales only the picture inside the fixed cinema screen")
	check(is_equal_approx(smaller.origin.x, full_screen.origin.x) and is_equal_approx(smaller.origin.z, full_screen.origin.z)
		and is_equal_approx(full_screen.origin.y - smaller.origin.y, full_height * 0.4 * main.CINEMA_PICTURE_DROP),
		"A smaller picture stays centred across and settles slightly below the screen centre")
	check(is_equal_approx(float(main.settings.get_value("appearance", "cinema_picture_size")), 0.6) and _screen_preferences() == preferences,
		"Picture size is its own cinema preference and never writes ordinary screen settings")
	check(is_equal_approx(float(main._menu_state().get("cinema_picture_size", 0)), 60.0),
		"Menu state reports the cinema picture size")
	main._on_playback_adjustment("cinema_picture_size", 10.0)
	check(is_equal_approx(main._cinema_picture_size(), main.CINEMA_PICTURE_MIN), "Picture size never shrinks below its minimum")
	main._on_playback_adjustment("cinema_picture_size", 100.0)
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(full_screen) and is_equal_approx(main.video.screen_scale, full_scale),
		"Full size restores the original fixed cinema picture")

func _picture_gesture_routes(full_screen: Transform3D, preferences: Dictionary) -> void:
	var head: Transform3D = main._head_pose()
	for level in main._cinema_curve_presets():
		main._set_cinema_curve(level)
		for corner in [1, 2, 3]:
			_close_menus()
			main.rays.clear()
			var hand := "left_hand" if corner % 2 == 1 else "right_hand"
			main._on_playback_adjustment("cinema_picture_size", 60.0)
			var smaller_corner: Vector3 = main.video.panel.to_global(main.video.screen_corner(corner))
			main._on_playback_adjustment("cinema_picture_size", 100.0)
			main._show_player_menu()
			# Keep these geometry rays clear of real UI targets, which must retain priority.
			main.player_menu.global_position += head.basis.x * 3.0
			var point: Vector3 = main.video.panel.to_global(main.video.screen_corner(corner))
			var full_corner := point
			main.rays[hand] = [head.origin, (point - head.origin).normalized()]
			main._update_corner_hover()
			check(main.video.hovered_corner == corner, "Cinema corner bracket follows the ray: %s/%s" % [level, corner])
			check(is_equal_approx(absf(main.video._handles[corner].global_basis.get_scale().x) * main.video.SCREEN_DISTANCE, point.distance_to(head.origin)),
				"Cinema bracket stays readable from the actual seat distance")
			main._on_controller_button("trigger_click", hand)
			check(main._grab.get("resize", {}).has("scene_picture") and main._grab.get("resize_only", false),
				"Controller trigger captures cinema picture resize: %s/%s" % [level, corner])
			if not main._grab.get("resize", {}).has("scene_picture"):
				main._on_controller_release("trigger_click", hand); continue
			# Aim at the actual 60% corner produced by the existing slider, including
			# the curved mesh's depth and centre bias; do not derive rays from drag internals.
			main.rays[hand] = [head.origin, (smaller_corner - head.origin).normalized()]
			main._update_grab(); main._sync_cinema_screen()
			check(is_equal_approx(main._cinema_picture_size(), 0.6), "Corner drag changes the cinema size preference: %s/%s" % [level, corner])
			var pose: Transform3D = main.video.global_transform * main.video.flat_pose
			check(is_equal_approx(pose.origin.x, full_screen.origin.x) and is_equal_approx(pose.origin.z, full_screen.origin.z),
				"Corner drag keeps the picture on the cinema wall")
			main._on_controller_release("trigger_click", hand)
			var saved := ConfigFile.new()
			check(main._grab.is_empty() and main.player_menu.visible and saved.load(main.settings_path) == OK
				and is_equal_approx(float(saved.get_value("appearance", "cinema_picture_size", 0)), 0.6),
				"Resize release saves the cinema preference and leaves the controls open")
			check(_screen_preferences() == preferences, "Corner resize never overwrites ordinary screen defaults")
			# Begin from a smaller picture and drag beyond each endpoint.
			point = main.video.panel.to_global(main.video.screen_corner(corner))
			main.rays[hand] = [head.origin, (point - head.origin).normalized()]
			main._on_controller_button("trigger_click", hand)
			var resize: Dictionary = main._grab.get("resize", {}).get("scene_picture", {})
			check(not resize.is_empty(), "A resized cinema picture remains draggable: %s/%s" % [level, corner])
			if not resize.is_empty():
				var pivot: Vector3 = full_screen.origin - full_screen.basis.y * main.video._flat.size.y / main._cinema_picture_size() * main.CINEMA_PICTURE_DROP
				for factor in [3.0, 0.1]:
					point = pivot + (full_corner - pivot) * factor
					main.rays[hand] = [head.origin, (point - head.origin).normalized()]
					main._update_grab()
					check(is_equal_approx(main._cinema_picture_size(), 1.0 if factor > 1 else main.CINEMA_PICTURE_MIN),
						"Corner resize clamps to the settings limits")
				main._cancel_pointer(hand)
				check(main._grab.is_empty() and main.video.hovered_corner == -1, "Tracking cancellation releases the resize bracket")
			main._on_controller_release("trigger_click", hand)
	main._set_cinema_curve(0.0)
	main._on_playback_adjustment("cinema_picture_size", 100.0)
	_close_menus()
	main.rays.right_hand = [head.origin, (full_screen.origin - head.origin).normalized()]
	main.move_poses.right_hand = head
	main._on_controller_button("grip_click", "right_hand")
	check(main.interface_move.capture.is_empty() and main._playback_status_sample().get("caption", "") == "Screen fixed · switch background to move",
		"Blocked controller movement explains the fixed screen in the upper-left HUD")
	main._on_controller_release("grip_click", "right_hand")
	main._show_player_menu()
	main._zoom_video(0.1)
	main.playback_status_overlay.refresh()
	check(main.playback_status_overlay.visible and main.playback_status_overlay.text == "Drag screen corners to resize",
		"Blocked stick zoom points to corner resizing even with the transport open")
	main._cinema_gesture_hint_until = Time.get_ticks_msec() - 1
	check(main._playback_status_sample().get("caption", "") != "Drag screen corners to resize", "Cinema gesture hints expire")
	main.rays.clear(); main.move_poses.clear(); _close_menus()

func _curve_routes(full_screen: Transform3D, preferences: Dictionary) -> void:
	var ordinary_curve: float = main._cinema_screen_saved.screen_curve
	var manifest: Dictionary = main.cinema_environment._manifest
	var wall_z := float(manifest.screen.position[2])
	var presets: Array = main._cinema_curve_presets()
	for index in range(1, presets.size()):
		var level: float = presets[index]
		main._on_player_setting("screen_curve", level)
		var edge: Vector3 = main.video.panel.global_transform * main.video.screen_corner(2)
		check(is_equal_approx(main.video.screen_curve, level) and is_equal_approx(main.video._curve_radius(), [0.0, 50.0, 35.0, 24.0][index]),
			"Cinema shortcuts preserve the old radii", level)
		check((main.video.global_transform * main.video.flat_pose).is_equal_approx(full_screen) and edge.z > wall_z + 0.5 and edge.z < wall_z + 5.3
			and edge.z < float(manifest.design.stair_start_z) - 1.0, "Curved cinema edges come forward clear of the stairs", edge)
		check(is_equal_approx(float(main._menu_state().get("screen_curve", -1)), level), "Menu state reports the cinema curve", level)
		var border: MeshInstance3D = main.cinema_screen_border
		var bounds: AABB = border.mesh.get_aabb() if border and border.mesh else AABB()
		var width: float = border.WIDTH if border else 0.0
		var outer_edge: Vector3 = border.at(main.video._curve_radius(), (main.video._flat.size.x * 0.5 + width) / main.video._curve_radius(), 0) if border else Vector3.ZERO
		check(border and border.visible and border.get_parent() == main.video.panel and is_equal_approx(bounds.size.y, main.video._flat.size.y + width * 2.0)
			and is_equal_approx(bounds.end.z, outer_edge.z) and bounds.position.z >= -0.0001, "Curved picture gets a border bent to the same arc", bounds)
	check(is_equal_approx(float(main.settings.get_value("appearance", "cinema_curve_degrees")), presets.back()) and _screen_preferences() == preferences
		and is_equal_approx(main._cinema_screen_saved.screen_curve, ordinary_curve), "Cinema curve is stored apart from the ordinary screen curve")
	main._on_menu_action("screen_curve")
	check(main.video.screen_curve == 0.0 and main.video.curve_radius == 0.0, "Curve shortcut cycles cinema levels back to flat")
	check(not main.cinema_screen_border.visible, "A flat cinema picture keeps the baked wall frame only")
	main._on_player_setting("screen_curve", presets[2])
	main.background.select("dark"); main._update_background()
	check(is_equal_approx(main.video.screen_curve, ordinary_curve) and main.video.curve_radius == 0.0 and not main.cinema_screen_border.visible,
		"Leaving cinema restores the ordinary curve and drops the border")
	main.background.select("cinema"); main._update_background()
	check(is_equal_approx(main.video.screen_curve, presets[2]) and is_equal_approx(main.video._curve_radius(), 35.0) and main.cinema_screen_border.visible,
		"Returning to cinema restores its own curve and border")
	main._on_playback_adjustment("screen_curve", 180)
	check(is_equal_approx(main.video._curve_radius(), 24.0) and main.video.screen_curve <= rad_to_deg(32.0 / 24.0), "Continuous cinema preview cannot exceed the old Full curve")
	main.player_menu.visible = true; main.player_menu._adjustment = "screen"; main.player_menu.refresh()
	main.player_menu._activate(main.player_menu.SCREEN_SHAPE_GROUP)
	var curve_row: Dictionary = main.player_menu._adjust_rows[main.player_menu.SCREEN_CURVE_SLIDER]
	var curve_knob: Object = curve_row.knob
	main._set_cinema_picture_size(0.4)
	main.player_menu.refresh_values()
	check(main.video._curve_radius() >= 24.0 and main.video.screen_curve <= rad_to_deg(main.video._flat.size.x / 24.0) + 0.0001,
		"Shrinking cinema picture keeps the old minimum radius")
	check(main.player_menu._adjust_rows[main.player_menu.SCREEN_CURVE_SLIDER].knob == curve_knob
		and is_equal_approx(curve_row.span.y, main._cinema_curve_max())
		and is_equal_approx(curve_row.ticks.back().marker.position.x, curve_row.left + curve_row.width),
		"Cinema slider limit and reference ticks update without replacing the slider")
	main._on_player_setting("screen_curve", 20)
	main._set_cinema_picture_size(0.8)
	check(is_equal_approx(main.video.screen_curve, 20), "Cinema resizing preserves custom arc when within the radius limit")
	main._set_cinema_picture_size(1)
	main._on_player_setting("screen_curve", 0.0)
	main.player_menu.dismiss()

func _seat_map(default_eye: Vector3, tracked: Transform3D, screen: Transform3D) -> void:
	var menu: Node3D = main.scenery_menu
	var source: Node3D = main.recent_menu
	source.subtitle_picker_mode = true
	source.refresh_session_controls(true)
	check(not source._buttons.any(func(b): return b.target == source.CINEMA_SEATS), "File pickers cannot open the chart behind the scene menu")
	source.subtitle_picker_mode = false
	source.refresh_session_controls(true)
	check(source._buttons.any(func(b): return b.target == source.CINEMA_SEATS), "Seat map is in the live cinema footer")
	source._activate_footer(source.CINEMA_SEATS)
	check(menu.visible and menu.view == "seats", "Cinema shortcut opens the live seating chart")
	if menu.view != "seats": return
	_click_scene_target(menu.SeatMap.AREA + 4)
	_click_scene_target(menu.SeatMap.SEAT + 2*8 + 4)
	check(menu.seat_map.selected == "H13" and main.xr_camera.global_position.is_equal_approx(default_eye), "Previewing H13 leaves the viewer in I12")
	_click_scene_target(menu.SeatMap.SEAT + 2*8 + 3)
	check(menu.seat_map.selected == "H12", "A second preview replaces the first without committing")
	_click_scene_target(menu.BACK)
	check(menu.seat_map.zone == -1 and menu.seat_map.selected == "H12", "Back from a block keeps the preview")
	_click_scene_target(menu.BACK)
	check(not menu.visible and menu.seat_map == null, "Back from the footer chart bypasses unrelated scene settings")
	check(main.settings.get_value("appearance","cinema_seat","") == "I12" and source.visible, "Cancelling returns to the library without saving a seat")
	main.scenery.open(source)
	menu.show_adjust()
	_click_scene_target(menu.CHOOSE_SEAT)
	_click_scene_target(menu.SeatMap.AREA + 7)
	_click_scene_target(menu.SeatMap.SEAT + 3*8 + 3)
	_click_scene_target(menu.SeatMap.CONFIRM)
	check(not menu.visible and source.visible and main.cinema_environment.snapshot().seat == "N12", "Scene settings let the viewer take N12 from the chart")
	var chosen: Dictionary = main.cinema_environment._manifest.seats.filter(func(item): return item.id == "N12")[0]
	check(is_zero_approx(main.xr_camera.global_position.x) and is_equal_approx(main.xr_camera.global_position.y, float(chosen.eye_position[1])),
		"The viewer sits in N12 itself, centred on the picture")
	check(main.xr_camera.transform.is_equal_approx(tracked) and (main.video.global_transform * main.video.flat_pose).is_equal_approx(screen), "Seating preserves head tracking and the world screen")
	check(main.settings.get_value("appearance","cinema_seat","") == "N12", "Confirm saves N12")
	main._cinema_request_interaction("move")
	main._on_session_control("cinema_seats")
	_click_scene_target(menu.FREE_MOVEMENT)
	check(not menu.visible and menu.seat_map == null and main.cinema_environment.snapshot().seat == "N12", "Returning to the last seat also closes a walking preview")
	main._cinema_request_interaction("move")
	main._on_session_control("cinema_seats")
	_click_scene_target(menu.SeatMap.AREA + 4)
	_click_scene_target(menu.SeatMap.SEAT + 3*8 + 3)
	_click_scene_target(menu.SeatMap.CONFIRM)
	check(main.cinema_environment.interaction == "watch" and main.cinema_environment.snapshot().seat == "I12" and main.xr_camera.global_position.is_equal_approx(default_eye), "Taking I12 ends walking and restores the centred position")

func _close_menus() -> void:
	if main.scenery_menu and main.scenery_menu.visible: main.scenery_menu.dismiss()
	for menu in [main.recent_menu, main.video_menu, main.photo_menu, main.music_menu]:
		if menu: menu.dismiss()
	main.player_menu = main.video_menu

## Used by the cabin and attic runners with the real player menu and a synthetic film.
func _check_room_curve(section: String, degrees: float) -> void:
	check(is_zero_approx(main.video.screen_curve), "New room starts flat")
	main._on_menu_action("screen_curve")
	check(is_equal_approx(main.video.screen_curve, 30.), "Curve shortcut advances by the ordinary first step")
	main._show_player_menu()
	var menu: Node3D = main.player_menu
	menu._activate(menu.SCREEN_SETTINGS)
	menu._activate(menu.SCREEN_SHAPE_GROUP)
	var row: Dictionary = menu._adjust_rows.get(menu.SCREEN_CURVE_SLIDER, {})
	check(not row.is_empty() and row.span == Vector3(0., 180., .1), "Room offers the horizontal curve slider")
	if not row.is_empty():
		var surface: Node3D = menu._input_surface(menu.SCREEN_CURVE_SLIDER)
		var point := surface.to_global(Vector3(row.left + row.width * degrees / 180., row.button.rect.get_center().y, 1.))
		menu.press_pointer("right_hand", point, -surface.global_basis.z, true)
		menu.release_pointer("right_hand", point, -surface.global_basis.z, true)
		main._sync_cinema_screen()
		var cfg := ConfigFile.new()
		check(cfg.load(main.settings_path) == OK and is_equal_approx(cfg.get_value(section, "curve_degrees", -1.), degrees)
			and is_equal_approx(cfg.get_value("screen", "curve_degrees", -1.), 27.), "Slider release saves only the room arc")
		check(main.video.effective_curve_mode() == "horizontal" and main.video.panel.mesh != main.video._flat
			and is_equal_approx(main.video._curve_radius(), main.video._flat.size.x / deg_to_rad(degrees)), "Mesh uses the requested arc")
		var layer := preload("res://scripts/video_layer.gd").new(null)
		var packed := layer.layer_values(main.video, main.xr_origin)
		check(packed.size() >= layer.STRIDE and is_equal_approx(packed[13], main.video._curve_radius())
			and is_equal_approx(packed[14], deg_to_rad(degrees)), "Native cylinder matches the mesh")
	_close_menus()
	main.screen_edit_lock.set_locked(true)
	main._on_playback_adjustment("screen_curve", 12.)
	main._on_menu_action("screen_curve")
	check(is_equal_approx(main.video.screen_curve, degrees), "Edit lock blocks both curve controls")
	main.screen_edit_lock.set_locked(false)
	main._on_player_setting("screen_curve", 0.)
	check(main.video.panel.mesh == main.video._flat, "Zero restores the flat mesh")
	main._on_player_setting("screen_curve", degrees)

func _screen_preferences() -> Dictionary:
	var result := {}
	for key in ["distance", "scale", "curve", "curve_degrees", "cinema", "default_view", "default_cinema"]:
		result[key] = main.settings.get_value("screen", key) if main.settings.has_section_key("screen", key) else null
	return result

func _return_routes() -> void:
	_close_menus(); main._cinema_request_interaction("move")
	main.rays.clear() # Right controller only: no left pose/ray participates.
	var eye: Vector3 = main.xr_camera.global_position
	main.rays.right_hand = [eye, Vector3.DOWN]
	_neutral(); _press("right_hand")
	check(main.cinema_environment.snapshot().capture_hand == "right_hand", "Right stick forward owns movement aim")
	main.cinema_environment.update_pointer("right_hand", eye, Vector3.DOWN, true)
	main._on_controller_button("trigger_click", "right_hand")
	main._on_controller_release("trigger_click", "right_hand")
	check(main.cinema_environment.interaction == "move" and main.player_menu.visible, "Right trigger opens menu without changing the movement toggle")
	check(main.cinema_environment.snapshot().capture_hand.is_empty(), "Opening menu cancels held movement aim")
	_release("right_hand")
	check(main.xr_camera.global_position.is_equal_approx(eye), "Releasing stick over menu cannot teleport")
	var button: Dictionary = main.player_menu._buttons.filter(func(item): return item.target == main.player_menu.SCENERY)[0]
	var follow: Dictionary = main.player_menu._buttons.filter(func(item): return item.target == main.player_menu.FOLLOW)[0]
	check(button.node.position.x > follow.node.position.x, "Scene entry appears to the right of Follow")
	main.rays.right_hand = [eye, (button.node.global_position - eye).normalized()]
	main._update_menu_pointer("right_hand")
	check(main.player_menu._pointers.right_hand.line.visible, "Menu restores the normal straight right-hand ray")
	check(not main.cinema_environment._pointer_visuals.right_hand.root.visible, "Menu hides the movement arc")
	main._on_controller_button("ax_button", "right_hand")
	main._on_controller_release("ax_button", "right_hand")
	check(main.cinema_environment.snapshot().capture_hand.is_empty(), "A is inert for movement while menus are visible")
	main._on_controller_button("trigger_click", "right_hand")
	main._on_controller_release("trigger_click", "right_hand")
	check(main.scenery_menu.visible,"Right trigger opens the shared scene panel")
	main.scenery_menu._activate(main.scenery_menu.ADJUST)
	var watch_target: int=-1
	for target in main.scenery_menu.choices.targets:
		var item: Dictionary=main.scenery_menu.choices.targets[target]
		if item.get("key","")=="cinema_interaction" and item.get("value","")=="watch": watch_target=target
	var watch: Dictionary=main.scenery_menu._buttons.filter(func(item): return item.target==watch_target)[0]
	main.rays.right_hand=[eye,(watch.node.global_position-eye).normalized()]
	main._on_controller_button("trigger_click","right_hand"); main._on_controller_release("trigger_click","right_hand")
	main.scenery_menu.dismiss()
	check(main.cinema_environment.interaction=="watch" and main.player_menu.visible,"Scene adjustment returns to watch mode with the original controls")
	check(main.xr_camera.global_position.is_equal_approx(eye), "Switching to playback preserves the viewpoint")
	check(not main._session_controls_state().cinema_moving, "Footer toggle state updates immediately")
	_close_menus(); main._cinema_request_interaction("move")
	main._on_controller_button("by_button", "right_hand")
	main._on_controller_release("by_button", "right_hand")
	check(main.cinema_environment.interaction == "watch" and main.player_menu.visible, "Right B remains a direct playback exit")
	_close_menus(); main.rays.clear()

func _neutral() -> void:
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 1.0 / 72)

func _playback_routes(label: String, zoom_expected: bool) -> void:
	_close_menus()
	if main._cinema_scene_active(): main._cinema_request_interaction("watch")
	_neutral()
	var before: float = main.video.audio_volume
	main._process_sticks(Vector2(0, 0.99), Vector2.ZERO, 0.05)
	check(main.video.audio_volume > before, label + " left stick controls actual playback volume")
	_neutral()
	main._process_sticks(Vector2.ZERO, Vector2(0.99, 0), 0.05)
	check(main.seek_feedback.phase == "preview" and main.seek_feedback.owner == "right_hand", label + " right stick enters real seek preview")
	main.stick_controls.suspend(); _neutral()
	# The push already asked for its frame, which nothing decodes here.
	main.video.control.reject(); main.video._pending_revision.clear(); main.video._waiting_first = false
	if zoom_expected:
		var scale: float = main.video.screen_scale
		main._process_sticks(Vector2.ZERO, Vector2(0, 0.99), 0.05)
		check(main.video.screen_scale > scale, label + " right vertical stick retains flat video scaling")
		main._finish_flat_zoom(); _neutral()
	elif main._cinema_scene_active():
		var size: Vector2 = main.video._flat.size
		var pose: Transform3D = main.video.global_transform * main.video.flat_pose
		var preferences := _screen_preferences()
		main._process_sticks(Vector2.ZERO, Vector2(0, 0.99), 0.1)
		main._finish_flat_zoom(); _neutral()
		check(main.video._flat.size.is_equal_approx(size) and (main.video.global_transform * main.video.flat_pose).is_equal_approx(pose),
			"Fixed cinema ignores physical screen scaling instead of distorting auditorium")
		check(_screen_preferences() == preferences, "Ignored cinema scaling does not overwrite ordinary screen defaults")
	main._show_player_menu()
	check(main.player_menu._buttons.any(func(item): return item.target==main.player_menu.FREE_MOVEMENT)==main._cinema_scene_active() and main.player_menu._buttons.any(func(item): return item.target==main.player_menu.CINEMA_LIGHTS)==main._cinema_scene_active() and main.player_menu._buttons.any(func(item): return item.target==main.player_menu.SCENERY), "Cinema shortcuts and scene entry coexist in the footer: " + label)
	check(main.player_menu.allows_playback_sticks(), label + " ordinary control bar allows playback sticks")
	before = main.video.audio_volume
	main._process_sticks(Vector2(0, -0.99), Vector2.ZERO, 0.05)
	check(main.video.audio_volume < before, label + " visible ordinary control bar still controls playback")
	main.player_menu.dismiss(); main.stick_controls.suspend(); _neutral()

func _seat_ray(id: String) -> Array:
	for seat in main.cinema_environment._manifest.seats:
		if str(seat.id) == id:
			var position := Vector3(seat.eye_position[0], seat.eye_position[1], seat.eye_position[2])
			# Behind the target backrest, still in front of the next row's chair volume.
			return [position + Vector3(0, -0.1, 0.6), Vector3.FORWARD]
	return []

func _press(hand: String, optical: bool = false) -> void:
	if optical: main._on_pointer_button("trigger_click", hand)
	elif hand == "right_hand": main._process_sticks(Vector2.ZERO, Vector2(0, .99), 1.0 / 72)

func _release(hand: String, optical: bool = false) -> void:
	if optical: main._on_pointer_release("trigger_click", hand)
	elif hand == "right_hand": _neutral()
	else: main._on_controller_release("ax_button", hand)

func _view_tilt_routes() -> void:
	var menu: Node3D = main.video_menu
	var hall: Node3D = main.cinema_environment
	var tracked: Transform3D = main.xr_camera.transform
	var screen: Transform3D = main.video.global_transform * main.video.flat_pose
	# Already lying down before opening the menu, rotated away from tracking north.
	main.xr_camera.basis = Basis(Vector3.UP, .65) * Basis(Vector3.RIGHT, PI / 2)
	hall.recenter_view()
	main._show_player_menu()
	var eye: Vector3 = main.xr_camera.global_position
	check((menu.global_position - eye).normalized().dot(Vector3.UP) > .85, "A flat viewer can retrieve the tilt control")
	var facing := Basis(Vector3.UP, hall._movement.yaw)
	_tap_footer(menu.SEAT_POSTURE)
	check(menu._tilt_fields.sliders.has(menu.VIEW_TILT), "Tilt slider shares the posture panel")
	if menu._tilt_fields.sliders.has(menu.VIEW_TILT):
		var original_view: Transform3D = main.xr_camera.global_transform
		var requests := []
		var record := func(degrees: int): requests.append(degrees)
		menu.cinema_tilt_requested.connect(record)
		var local_panel: Transform3D = main.xr_origin.global_transform.affine_inverse() * menu.global_transform
		var rail: Dictionary = menu._tilt_fields.sliders[menu.VIEW_TILT]
		check(is_equal_approx(rail.knob.position.x, rail.left) and rail.width < .25, "Short tilt rail opens at its left end")
		for degrees in [45, 1, 0, 67, 90]:
			var slider: Dictionary = menu._tilt_fields.sliders[menu.VIEW_TILT]
			var point: Vector3 = slider.node.to_global(Vector3(slider.left + slider.width * degrees / 90., 0, 0))
			main.rays.right_hand = [eye, (point - eye).normalized()]
			if degrees == 45: main._on_controller_button("trigger_click", "right_hand")
			else: main._update_menu_pointer("right_hand")
			check(slider.label.text == "%d°" % degrees and is_equal_approx(slider.knob.position.x, slider.left + slider.width * degrees / 90.),
				"Knob and unsigned tilt readout preview %d degrees" % degrees)
			check(main.xr_camera.global_transform.is_equal_approx(original_view) and hall.view_tilt_degrees == 0 and requests.is_empty(),
				"Pressing and dragging leave the view still at preview %d" % degrees, requests)
			check(menu.footer_captured("right_hand") and menu.has_pointer_capture(), "The dragging hand keeps the slider")
			check((main.xr_origin.global_transform.affine_inverse() * menu.global_transform).is_equal_approx(local_panel),
				"Dragging does not move the panel out from under the ray")
			check(main.xr_camera.global_position.is_equal_approx(eye) and (main.video.global_transform * main.video.flat_pose).is_equal_approx(screen),
				"Tilting never displaces the eye or film relative to the seat")
			if degrees == 1:
				menu.refresh()
				check(menu._tilt_fields.sliders[menu.VIEW_TILT].label.text == "1°", "A redraw keeps the pending tilt")
		main._on_controller_release("trigger_click", "right_hand")
		check(not menu.has_pointer_capture() and requests == [90] and hall.view_tilt_degrees == 90 and main.xr_camera.global_basis.is_equal_approx(facing),
			"Release applies only the final angle and faces the screen", requests)
		check((main.xr_origin.global_transform.affine_inverse() * menu.global_transform).is_equal_approx(local_panel)
			and main.xr_camera.global_position.is_equal_approx(eye) and (main.video.global_transform * main.video.flat_pose).is_equal_approx(screen),
			"Applying the angle keeps the panel under the ray and preserves the eye and screen positions")
		rail = menu._tilt_fields.sliders[menu.VIEW_TILT]
		var right_end: Vector3 = rail.node.to_global(Vector3(rail.left + rail.width, 0, 0))
		menu.press_pointer("right_hand", eye, (rail.node.global_position - eye).normalized(), true)
		menu.release_pointer("left_hand", eye, (right_end - eye).normalized(), true)
		check(menu.footer_captured("right_hand") and rail.label.text != "90°" and requests == [90],
			"The other hand cannot commit a pending angle")
		menu.update_pointer("right_hand", eye, (right_end - eye).normalized(), true)
		menu.release_pointer("right_hand", eye, (right_end - eye).normalized(), true)
		check(not menu.has_pointer_capture() and rail.label.text == "90°" and requests == [90],
			"Returning to the applied angle sends no new request")
		_tap_footer(menu.SCENE_STANCE - 7)
		check(hall.view_tilt_degrees == 90 and main.xr_camera.global_basis.is_equal_approx(facing), "Re-seat preserves recline compensation")
		_tap_footer(menu.SEAT_POSTURE)
		_tap_footer(menu.VIEW_TILT + 1)
		check(hall.view_tilt_degrees == 0 and main.xr_origin.global_basis.y.is_equal_approx(Vector3.UP), "Reset only levels the view")
		if menu._tilt_fields.sliders.has(menu.VIEW_TILT):
			var start: Vector3 = menu._tilt_fields.sliders[menu.VIEW_TILT].node.global_position
			menu.press_pointer("left_hand", eye, (start - eye).normalized(), true)
			menu.update_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
			var restored: Dictionary = menu._tilt_fields.sliders[menu.VIEW_TILT]
			check(hall.view_tilt_degrees == 0 and not menu.has_pointer_capture() and requests == [90, 0],
				"Tracking loss cancels a left-hand drag without tilting the view", requests)
			check(restored.label.text == "0°" and is_equal_approx(restored.knob.position.x, restored.left) and not restored.reset.enabled,
				"Tracking loss restores the tilt controls")
		menu.cinema_tilt_requested.disconnect(record)
	main._set_cinema_view_tilt(0)
	main.xr_camera.transform = tracked
	hall.recenter_view()
	for panel in [main.recent_menu, main.music_menu, main.scenery_menu]:
		_close_menus()
		if panel == main.music_menu: main._show_music_menu()
		elif panel == main.scenery_menu: main.scenery.open()
		else:
			panel.set_compact(false)
			panel.toggle()
			main._place_menu(panel)
		_tap_footer(panel.SEAT_POSTURE, panel)
		_tap_footer(panel.VIEW_TILT, panel)
		check(hall.view_tilt_degrees > 0 and not panel.has_pointer_capture(), "Tilt from " + panel.name)
		_tap_footer(panel.VIEW_TILT + 1, panel)
		check(hall.view_tilt_degrees == 0, "Level the view from " + panel.name)
	_close_menus(); main.rays.clear()

func _footer_shortcut_routes() -> void:
	_close_menus(); main._cinema_request_interaction("watch"); main._on_setting_changed("cinema_lights","auto"); main._show_player_menu()
	for expected in ["on","off","auto"]:
		_tap_footer(main.player_menu.CINEMA_LIGHTS)
		check(str(main.settings.get_value("appearance","cinema_lights",""))==expected,"Bottom light shortcut cycles the actual cinema lighting: "+expected)
		check(main.player_menu.visible and not main.scenery_menu.visible,"Light shortcut acts directly without opening scene settings: "+expected)
	var local_head: Transform3D = main.xr_camera.transform
	var seated_eye: Vector3 = main.xr_camera.global_position
	var facing := Basis(Vector3.UP, main.cinema_environment._movement.yaw)
	for posture in ["recline", "lie", "sit"]:
		_tap_footer(main.player_menu.SEAT_POSTURE)
		var index: int = main.player_menu.SCENE_STANCES.map(func(item): return item[0]).find(posture)
		_tap_footer(main.player_menu.SCENE_STANCE - index)
		var expected: Vector3 = seated_eye + facing * main.SeatPlacement.offset(posture)
		check(main.xr_camera.global_position.is_equal_approx(expected) and main.xr_camera.transform.is_equal_approx(local_head), "Footer seats the eye without changing tracking: " + posture)
	_tap_footer(main.player_menu.FREE_MOVEMENT)
	check(main.cinema_environment.interaction=="move" and main._active_menu()==null,"Bottom movement shortcut enters free movement and closes the menu")
	check(main._session_controls_state().seat_posture.is_empty(), "No seat posture on foot")
	var seat_before:=str(main.cinema_environment.saved_seat)
	main._show_player_menu()
	var movement: Array=main.player_menu._buttons.filter(func(item): return item.target==main.player_menu.FREE_MOVEMENT)
	check(not movement.is_empty() and str(main.player_menu._tips.get(main.player_menu.FREE_MOVEMENT,""))==main.player_menu.I18n.t("Return to seat"),
		"While walking the movement shortcut becomes Return to seat")
	_tap_footer(main.player_menu.FREE_MOVEMENT)
	check(main.cinema_environment.interaction=="watch" and main.player_menu.visible,"Bottom movement shortcut returns directly to watching")
	check(not seat_before.is_empty() and main.cinema_environment.snapshot().seat==seat_before,"Return to seat sits the viewer back in the seat they left")
	_close_menus(); main.rays.clear()

func _tap_footer(target: int, menu: Node3D = null) -> void:
	if menu == null: menu = main.player_menu
	var buttons: Array=menu._buttons.filter(func(item): return item.target==target)
	check(not buttons.is_empty() and buttons[0].enabled,"Cinema footer action is visible and enabled: %d"%target)
	if buttons.is_empty(): return
	var head: Transform3D=main._head_pose()
	main.rays.right_hand=[head.origin,(buttons[0].node.global_position-head.origin).normalized()]
	main._on_controller_button("trigger_click","right_hand")
	main._on_controller_release("trigger_click","right_hand")

func _seat_routes() -> void:
	check(not main._cinema_request_interaction("seat"), "Stale seat mode is rejected")
	for optical in [false]:
		_close_menus()
		check(main._cinema_request_interaction("move"), "Explicit teleport mode accepted")
		_neutral()
		var before: Vector3 = main.xr_camera.global_position
		main.rays.right_hand = [before + Vector3(.5, 0, 0), Vector3.DOWN]
		main.rays.left_hand = main.rays.right_hand
		_press("right_hand", optical)
		check(main.cinema_environment.snapshot().capture_hand == "right_hand", "Right stick forward owns teleport aim")
		_release("left_hand", optical)
		check(main.cinema_environment.snapshot().capture_hand == "right_hand", "Wrong hand release cannot commit teleport")
		_release("right_hand", optical)
		check(main.xr_camera.global_position.distance_to(before) > .3, "Owning controller/optical release teleports")
		check(main._active_menu() == null, "Teleport does not reveal playback controls")
	# A bare hand has an aim ray but no controller grip pose.
	var pointer: RefCounted = main.hand_pointers.right_hand
	var old_source: String = pointer.source
	pointer.source = "hand"
	var cushion: Vector3 = main.cinema_environment._movement.seat_targets.marker("N11")
	main.rays.right_hand = [cushion + Vector3.UP * 2.0, Vector3.DOWN]
	var pinch := {"source":"hand", "down":true, "sample_valid":true, "tracked":true}
	main._dispatch_hand_input({"right_hand":pinch.merged({"pressed":true})})
	main._dispatch_hand_input({"right_hand":pinch}, .32)
	main._update_controller_feedback(.016)
	check(main.cinema_environment.snapshot().capture_hand == "right_hand", "Hand holds a seat preview through the feedback pass")
	check(main.cinema_environment._capture.get("target_id") == "N11", "The preview marks the selected cushion")
	main._dispatch_hand_input({"right_hand":pinch.merged({"down":false,"released":true},true)})
	check(main.cinema_environment.interaction == "watch" and main.cinema_environment.snapshot().seat == "N11" and not main._active_menu(),
		"Releasing the pinch sits in the targeted seat without opening controls", main.cinema_environment.snapshot().seat)
	pointer.source = old_source

func _movement_routes() -> void:
	check(main._cinema_request_interaction("move"), "Move mode leaves seat at authored safe aisle exit")
	_neutral()
	var before: Vector3 = main.xr_camera.global_position
	var volume: float = main.video.audio_volume
	var sequence: int = main.video.control.sequence
	for frame in 20: main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 1.0 / 60)
	check(main.xr_camera.global_position.is_equal_approx(before), "Teleport mode disables continuous stick translation")
	check(main.video.audio_volume == volume and main.video.control.sequence == sequence and main.seek_feedback.phase.is_empty(), "Move input cannot seek or change playback volume")
	var camera_local: Transform3D = main.xr_camera.transform
	main._process_sticks(Vector2.ZERO, Vector2(0.99, 0), 1.0 / 60)
	check(main.xr_camera.transform.is_equal_approx(camera_local), "Snap turning preserves tracked local camera transform")
	_neutral()
	var yaw: float = main.cinema_environment._head_yaw()
	main._process_sticks(Vector2.ZERO, Vector2(0, -.99), 1.0 / 60)
	check(absf(absf(wrapf(main.cinema_environment._head_yaw() - yaw, -PI, PI)) - PI) < .001,
		"Right stick back turns exactly 180 degrees")
	yaw = main.cinema_environment._head_yaw()
	for frame in 20: main._process_sticks(Vector2.ZERO, Vector2(0, -.99), 1.0 / 60)
	main._process_sticks(Vector2.ZERO, Vector2(.99, 0), .016)
	check(is_equal_approx(yaw, main.cinema_environment._head_yaw()), "Holding or rolling back gesture cannot repeat a turn before neutral")
	_neutral()
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 1.0 / 60)
	check(not is_equal_approx(yaw, main.cinema_environment._head_yaw()), "Left stick turns the same as the right")
	_neutral()
	var left_ray: Variant = main.rays.get("left_hand")
	main.rays.left_hand = [main.xr_camera.global_position, Vector3.DOWN]
	main._process_sticks(Vector2(0, .99), Vector2.ZERO, .016)
	check(main.cinema_environment.snapshot().capture_hand == "left_hand", "Left stick forward aims a landing with the left hand")
	main._suspend_cinema_move_stick(); main.cinema_environment.suspend(); _neutral()
	if left_ray == null: main.rays.erase("left_hand")
	else: main.rays.left_hand = left_ray
	check(main.xr_camera.global_position.is_equal_approx(before), "180 degree turn pivots around the tracked eye")
	_neutral()
	main._on_controller_button("ax_button", "right_hand"); main._on_controller_release("ax_button", "right_hand")
	check(main.cinema_environment.snapshot().capture_hand.is_empty() and main.video.control.sequence == sequence,
		"A no longer aims or changes playback in free movement")
	# Actual ray target/trigger path, independent of the locomotion pure-unit tests.
	var position: Vector3 = main.xr_camera.global_position
	var floor_hit: Dictionary = {}
	for offset in [Vector3(0.5, 0, 0), Vector3(-0.5, 0, 0), Vector3(0, 0, 0.2)]:
		var candidate: Dictionary = main.cinema_environment.ray_hit(position + offset, Vector3.DOWN)
		if candidate.get("valid", false):
			floor_hit = candidate; main.rays.right_hand = [position + offset, Vector3.DOWN]; break
	check(floor_hit.get("kind", "") == "floor" and floor_hit.get("valid", false), "Move ray resolves connected collision-safe floor", floor_hit)
	if not floor_hit.is_empty():
		_neutral()
		_press("right_hand")
		check(main.cinema_environment.snapshot().capture_hand == "right_hand", "Main stick gesture captures actual floor teleport target")
		_release("right_hand")
		var target: Vector3 = floor_hit.position + Vector3.UP * 1.65
		check(main.xr_camera.global_position.is_equal_approx(target), "Main stick release commits actual floor teleport", main.xr_camera.global_position)
	check(main._active_menu() == null and main._video_control_tap.is_empty(), "Floor teleport never toggles playback controls")
	_neutral()
	var held_eye: Vector3 = main.xr_camera.global_position
	_press("right_hand")
	main.focused = false
	main._process_sticks(Vector2.ZERO, Vector2(0, .99), .016)
	main.focused = true
	main._process_sticks(Vector2.ZERO, Vector2(0, .99), .016)
	check(main.cinema_environment.snapshot().capture_hand.is_empty(), "Focus loss cancels the arc; a held forward stick cannot rearm it")
	_neutral()
	check(main.xr_camera.global_position.is_equal_approx(held_eye), "Releasing the canceled aim cannot teleport after focus resumes")
	_press("right_hand")
	main._process_sticks(Vector2.ZERO, Vector2(NAN, 0), .016)
	_neutral()
	check(main.cinema_environment.snapshot().capture_hand.is_empty() and main.xr_camera.global_position.is_equal_approx(held_eye),
		"Invalid tracking axes cancel held aim without committing a landing")
	var screen: Transform3D = main.video.global_transform * main.video.flat_pose
	main._sync_cinema_screen()
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(screen), "Walking and teleporting preserve fixed world screen")

func _menu_and_capture_routes() -> void:
	main._show_player_menu()
	_neutral()
	check(main._cinema_interaction_owns() and main._cinema_input_blocked(), "Menu preserves the movement toggle while suspending locomotion")
	var position: Vector3 = main.xr_camera.global_position
	var before: float = main.video.audio_volume
	main._process_sticks(Vector2(0, -0.99), Vector2.ZERO, 0.05)
	check(main.video.audio_volume == before and main.xr_camera.global_position.is_equal_approx(position), "Move mode blocks playback sticks even with transport visible")
	var sequence: int = main.video.control.sequence
	for right in [Vector2(1, 0), Vector2(0, 1), Vector2(0, -1)]:
		_neutral(); main._process_sticks(Vector2.ZERO, right, .05)
	check(main.video.control.sequence == sequence and main.seek_feedback.phase.is_empty() and main.cinema_environment.snapshot().capture_hand.is_empty(),
		"Transport cannot seek, turn or aim in movement mode")
	main.player_menu.dismiss()
	main._show_full_library()
	check(main.recent_menu.scene_overlay and main.photo_menu.scene_overlay and main.music_menu.scene_overlay,
		"All cinema menus opt into chair occlusion protection")
	main.recent_menu.section = main.recent_menu.Section.SETTINGS
	main.recent_menu.tab = main.recent_menu.CONTROLS_TAB
	main.recent_menu.controls_page.mode = main.recent_menu.ControlsPage.MAPPING; main.recent_menu.scroll = 0; main.recent_menu.refresh()
	var scroll: float = main.recent_menu.scroll
	before = main.video.audio_volume
	main._process_sticks(Vector2(0, -0.99), Vector2.ZERO, 0.3)
	check(main.recent_menu.scroll > scroll, "Settings list scrolls through main production stick route")
	check(main.video.audio_volume == before and main.xr_camera.global_position.is_equal_approx(position), "Settings list input cannot move rig or alter playback")
	check(main._cinema_request_interaction("move"), "Move request can be activated from background/settings UI")
	check(main._active_menu() == null, "Move request closes settings before enabling scene input")
	position = main.xr_camera.global_position
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	check(main.xr_camera.global_position.is_equal_approx(position), "Mode switch with held stick waits for neutral")
	_close_menus()
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	var held: Vector3 = main.xr_camera.global_position
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	check(main.xr_camera.global_position.is_equal_approx(held), "Held input after closing settings waits for neutral")
	_neutral()
	# Main has real pointer-capture gates even without a visible timeline.
	main._grab = {"resize": true, "hand": "right_hand"}
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	check(main.xr_camera.global_position.is_equal_approx(held), "Resize capture blocks scene locomotion")
	main._grab = {}
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	check(main.xr_camera.global_position.is_equal_approx(held), "Release from resize capture still requires neutral")
	_neutral()
	main.focused = false; main._on_input_session_changed()
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	check(main.xr_camera.global_position.is_equal_approx(held), "Focus loss blocks scene movement")
	main.focused = true
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	check(main.xr_camera.global_position.is_equal_approx(held), "Focus resume with held stick waits for neutral")
	_neutral()
	main._cinema_request_interaction("watch")
	main._process_sticks(Vector2(0.99, 0), Vector2.ZERO, 0.1)
	check(main.seek_feedback.phase.is_empty(), "Leaving MOVE with held stick cannot create deferred seek")
	main.stick_controls.suspend(); _neutral()

func _cutout_grip(label: String) -> void:
	_close_menus()
	var head: Transform3D = main._head_pose()
	var flat: bool = main.video.geometry == 0
	var before: Transform3D = main.video.flat_pose
	var yaw: float = main.video.view_yaw
	main.move_poses.right_hand = head
	main.rays.right_hand = [head.origin, (main.video.panel.global_position - head.origin).normalized() if flat else -main.video.panel.global_basis.z.normalized()]
	main.controller_bindings.reset_inputs()
	main._on_controller_button("grip_click", "right_hand")
	check(not main.interface_move.capture.is_empty() and main.interface_move.capture.targets.any(func(target): return target.node == main.video), label + " grip captures the actual cutout")
	if main.interface_move.capture.is_empty(): return
	main.move_poses.right_hand = Transform3D(Basis(Vector3.UP, .12) * head.basis, head.origin + Vector3(.12, .05, 0))
	main._update_interface_move(); main._on_controller_release("grip_click", "right_hand")
	check(not main.video.flat_pose.is_equal_approx(before) if flat else not is_equal_approx(main.video.view_yaw, yaw), label + " controller motion moves the cutout")
	var moved: Transform3D = main.video.flat_pose
	var moved_yaw: float = main.video.view_yaw
	main._sync_cinema_screen(); main._update_background()
	check(main.video.flat_pose.is_equal_approx(moved) and is_equal_approx(main.video.view_yaw, moved_yaw), label + " background refresh preserves the dragged placement")
	if flat:
		main._show_player_menu()
		var corner: Vector3 = main.video.panel.to_global(main.video.screen_corner(1))
		main.rays.right_hand = [head.origin, (corner - head.origin).normalized()]
		main._update_corner_hover()
		# Portrait cutouts show no corners since 2026-11-13; grip and stick resize them instead.
		check(main.video.hovered_corner == -1, "Retained cinema portrait keeps its resize corners hidden")
		check(not main._try_corner_resize("right_hand") and not main._grab.has("resize"), "Retained cinema portrait is not resized from a corner")
		main._grab.clear(); main.video.set_corner_hover(-1); _close_menus()
	main.rays.clear(); main.move_poses.clear()

func _context_routes() -> void:
	_close_menus()
	for geometry in [1, 2, 3]:
		main.video.geometry = geometry; main._update_background()
		check(not main._cinema_scene_active() and not main.cinema_environment.active, "Immersive geometry hides cinema: " + str(geometry))
		var yaw: float = main.video.view_yaw
		var zoom: float = main.video.view_zoom
		main._turn_picture(.1, 0); main._zoom_video(.1)
		check(not is_equal_approx(yaw, main.video.view_yaw) and not is_equal_approx(zoom, main.video.view_zoom), "Hidden cinema does not block immersive view controls: " + str(geometry))
		main._reset_picture()
	main._on_setting_changed("alpha_keep_background", true)
	for geometry in [1, 2]:
		main.video.geometry = geometry; main.video.alpha_requested = true; main.video._apply_geometry(); main._update_background()
		check(main._cinema_scene_active() and not main.display.applied_passthrough, "Cinema VR cutout keeps scenery: " + str(geometry))
		_cutout_grip("Cinema VR " + str(geometry))
		var zoom: float = main.video.view_zoom
		main._zoom_video(.1)
		check(not is_equal_approx(main.video.view_zoom, zoom), "Cinema VR cutout retains zoom: " + str(geometry))
	main.video.alpha_requested = false
	main._on_setting_changed("alpha_keep_background", false)
	main.video.geometry = 0; main._update_background()
	check(main._cinema_scene_active(), "Returning to flat video restores cinema")
	main.video.stereo_sbs = false
	var screen_before: Transform3D = main.video.global_transform * main.video.flat_pose
	var distance_before: float = (main._eye() - screen_before.origin).dot(screen_before.basis.z.normalized())
	var scale_before: float = main.video.screen_scale
	var preferences_before := _screen_preferences()
	main.video.alpha_requested = true; main._update_background()
	check(not main._cinema_scene_active() and main.display.applied_passthrough, "Alpha hides cinema and applies passthrough")
	check(main.portrait_screen.active and not main._cinema_video_locked(), "Portrait gets an independently adjustable context despite the saved cinema background")
	check(is_equal_approx(main._surface_distance(main.video), distance_before) and is_equal_approx(main.video.screen_scale, scale_before),
		"First portrait entry preserves auditorium depth and size", {"before":distance_before,"after":main._surface_distance(main.video)})
	main.video.portrait.calibrate(main.video.panel.to_local(main._eye()))
	check(not main.video.portrait.automatic and is_equal_approx(main.video.portrait.distance, distance_before), "Distant portrait is not clamped to automatic 1.2-6m range")
	main._save_playback_adjustments()
	check(not main.settings.has_section_key("portrait_screen", "cinema_distance"), "Unrelated settings save does not turn inherited distance into a manual override")
	check(not main.settings.has_section_key("portrait_screen", "cinema_scale"), "Unrelated settings save does not pin inherited portrait size")
	main._on_playback_adjustment("portrait_scale", 600.0); main._save_playback_adjustments()
	check(is_equal_approx(main.video.screen_scale,6.0) and is_equal_approx(main.settings.get_value("portrait_screen", "cinema_scale", 0.0),6.0), "Portrait size slider saves its own size")
	check(is_equal_approx(main._surface_distance(main.video),distance_before) and not main.settings.has_section_key("portrait_screen", "cinema_distance"), "Resizing does not move or pin portrait distance")
	main._on_playback_adjustment("portrait_distance", 9.0); main._save_playback_adjustments()
	check(is_equal_approx(main.video.screen_scale,6.0), "Distance adjustment retains portrait size")
	check(is_equal_approx(main._surface_distance(main.video), 9.0) and is_equal_approx(main.settings.get_value("portrait_screen", "cinema_distance", 0.0),9.0), "Portrait distance slider moves and independently saves the plane")
	main._on_player_setting("alpha_keep_background", true)
	check(main._cinema_scene_active() and not main.display.applied_passthrough, "Keep background presents the hall behind the portrait")
	var retained_pose: Transform3D = main.video.flat_pose
	main._sync_cinema_screen(); main._update_background()
	check(main.video.flat_pose.is_equal_approx(retained_pose) and is_equal_approx(main.video.screen_scale, 6.0)
		and is_equal_approx(main._surface_distance(main.video), 9.0), "Cinema updates do not pin portrait distance or size back onto its screen")
	check(main.portrait_screen.active and not main._cinema_video_locked(), "Portrait remains adjustable with the hall visible")
	_cutout_grip("Cinema 2D portrait")
	main._on_player_setting("alpha_keep_background", false)
	check(not main._cinema_scene_active() and main.display.applied_passthrough
		and is_equal_approx(main._surface_distance(main.video), 9.0) and is_equal_approx(main.video.screen_scale, 6.0), "Background toggle preserves portrait placement")
	var dragged: Transform3D = main.video.global_transform * main.video.flat_pose
	dragged.origin += dragged.basis.z.normalized() * 2.0
	main.video.set_flat_world_pose(dragged)
	main.video.set_screen_distance(main._surface_distance(main.video)); main._save_screen()
	check(is_equal_approx(main.settings.get_value("portrait_screen", "cinema_distance", 0.0),7.0), "Grip movement commits portrait distance to the same independent preference")
	main.video.set_screen_scale(7.5); main._save_screen()
	check(is_equal_approx(main.settings.get_value("portrait_screen", "cinema_scale", 0.0),7.5), "Manual resize saves the same independent size preference")
	check(_screen_preferences() == preferences_before, "Portrait slider and drag do not write ordinary/cinema screen preferences")
	main.video.alpha_requested = false; main._update_background()
	check(main._cinema_scene_active(), "Leaving Alpha restores cinema")
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(screen_before), "Leaving portrait restores the fixed auditorium plane")
	check(is_equal_approx(main.video.screen_scale,scale_before), "Leaving portrait restores auditorium size")
	main._on_player_setting("alpha_keep_background", true)
	main.video.alpha_requested = true; main._update_background()
	check(main._cinema_scene_active() and main.portrait_screen.active and not main.display.applied_passthrough
		and is_equal_approx(main._surface_distance(main.video), 7.0) and is_equal_approx(main.video.screen_scale, 7.5),
		"Entering Alpha with retention already on preserves hall and saved portrait dimensions")
	main.video.alpha_requested = false; main._update_background()
	check((main.video.global_transform * main.video.flat_pose).is_equal_approx(screen_before)
		and is_equal_approx(main.video.screen_scale, scale_before), "Leaving retained portrait restores auditorium screen")
	main._on_player_setting("alpha_keep_background", false)
	main.video.alpha_requested = true; main._update_background()
	check(is_equal_approx(main._surface_distance(main.video), 7.0), "Next portrait entry restores its own last distance")
	check(is_equal_approx(main.video.screen_scale,7.5), "Next portrait entry restores its own last size")
	main._recenter()
	check(is_equal_approx(main._surface_distance(main.video), 7.0), "Portrait recenter retains portrait distance")
	check(is_equal_approx(main.video.screen_scale,7.5), "Portrait recenter retains portrait size")
	var loaded := ConfigFile.new(); loaded.load(main.settings_path)
	check(is_equal_approx(loaded.get_value("portrait_screen", "cinema_distance", 0.0),7.0), "Portrait distance survives settings reload")
	check(is_equal_approx(loaded.get_value("portrait_screen", "cinema_scale", 0.0),7.5), "Portrait size survives settings reload")
	check(not main.settings.has_section_key("portrait_screen", "distance") and not main.settings.has_section_key("portrait_screen", "scale"),
		"The auditorium's portrait placement does not become the ordinary one")
	# Leaving the auditorium with the person shown: its metres would put the person outside a room.
	main._on_player_setting("alpha_keep_background", true)
	main.background.select("night"); main._update_background()
	check(main.portrait_screen.active and not main._cinema_scene_active(), "The person stays shown on an ordinary background")
	var ordinary_distance: float = main.portrait_screen.saved.screen_distance
	check(is_equal_approx(main._surface_distance(main.video), ordinary_distance) and is_equal_approx(main.video.screen_scale, main.portrait_screen.saved.screen_scale),
		"Leaving the auditorium brings the person in front at the ordinary screen's distance and size", {"distance": main._surface_distance(main.video), "ordinary": ordinary_distance})
	main._on_playback_adjustment("portrait_distance", 2.5); main._save_playback_adjustments()
	check(is_equal_approx(main.settings.get_value("portrait_screen", "distance", 0.0), 2.5) and is_equal_approx(main.settings.get_value("portrait_screen", "cinema_distance", 0.0), 7.0),
		"Ordinary and auditorium portrait distances are remembered apart")
	main._recenter()
	check(is_equal_approx(main._surface_distance(main.video), 2.5), "Recentring the person uses the ordinary distance")
	# Exercise a live cutout across place changes without starting the other venue workers.
	for venue in ["galaxy_concert", "private_beach"]:
		main.background.select(venue)
		main.portrait_screen.finish(main)
		check(main.portrait_screen.place_context == venue, "Separate portrait context for " + venue)
		main.video.set_screen_distance(21.0)
		main.video.set_screen_scale(8.0)
		main.portrait_screen.remember(main)
		check(is_equal_approx(main.settings.get_value("portrait_screen", venue + "_distance", 0.0), 21.0)
			and is_equal_approx(main.settings.get_value("portrait_screen", venue + "_scale", 0.0), 8.0), "Save manual placement for " + venue)
		main.background.select("dark")
		main.portrait_screen.finish(main)
		check(main.portrait_screen.place_context.is_empty() and is_equal_approx(main._surface_distance(main.video), 2.5)
			and is_equal_approx(main.video.screen_scale, main.portrait_screen.saved.screen_scale)
			and is_equal_approx(main.settings.get_value("portrait_screen", "cinema_distance", 0.0), 7.0),
			"Leaving " + venue + " restores ordinary placement and preserves the cinema")
	main.video.alpha_requested = false; main._update_background()
	main.settings.erase_section_key("portrait_screen", "distance")
	main.background.select("cinema"); main._update_background()
	main._on_player_setting("alpha_keep_background", false)
	var legacy := ConfigFile.new()
	legacy.set_value("portrait_screen", "distance", 28.3); legacy.set_value("portrait_screen", "scale", 19.6)
	check(main.portrait_screen.migrate(legacy) and not legacy.has_section_key("portrait_screen", "distance") and not legacy.has_section_key("portrait_screen", "scale"),
		"A shared distance from before the split is dropped once")
	legacy.set_value("portrait_screen", "distance", 2.0)
	check(not main.portrait_screen.migrate(legacy) and is_equal_approx(legacy.get_value("portrait_screen", "distance", 0.0), 2.0), "Values saved after the split are kept")
	# A remembered mono auto-anchor must neither synthesize depth nor block stereo placement saves.
	var pending_revision: Dictionary = main.video._pending_revision.duplicate(true)
	var waiting_first: bool = main.video._waiting_first
	main.video.portrait.automatic = true
	for layout in [1, 2, 3, 4]:
		main.video.set_stereo_layout(layout)
		var stereo_screen: Transform3D = main.video.global_transform * main.video.flat_pose
		var stereo_scale: float = main.video.screen_scale
		main.video.set_alpha(true); main._update_background()
		check(main.portrait_screen.active and main.display.applied_passthrough and not main._cinema_video_locked(),
			"Native stereo enters adjustable passthrough: " + str(layout))
		check(main._menu_state().flat_passthrough_requested and not main._menu_state().portrait_requested \
			and not main.video.depth_requested, "Stereo cutout does not enter mono relief")
		main._on_playback_adjustment("portrait_distance", 3.0 + layout)
		main._on_playback_adjustment("portrait_scale", 200.0 + layout * 50.0)
		main._save_playback_adjustments()
		check(is_equal_approx(main.settings.get_value("portrait_screen", "cinema_distance", 0.0),3.0 + layout) \
			and is_equal_approx(main.settings.get_value("portrait_screen", "cinema_scale", 0.0),2.0 + layout * .5),
			"Stereo controls save independently despite remembered mono automatic distance")
		check(_screen_preferences() == preferences_before, "Stereo passthrough leaves cinema preferences intact")
		var cutout_pose: Transform3D = main.video.global_transform * main.video.flat_pose
		main.video.set_stereo_layout(0); main._update_background()
		main.video.set_stereo_layout(layout); main._update_background()
		check((main.video.global_transform * main.video.flat_pose).is_equal_approx(cutout_pose),
			"Switching 2D and 3D inside passthrough keeps its placement")
		main.video.set_alpha(false); main._update_background()
		check(not main.portrait_screen.active and main._cinema_scene_active() \
			and (main.video.global_transform * main.video.flat_pose).is_equal_approx(stereo_screen) \
			and is_equal_approx(main.video.screen_scale,stereo_scale) and main.video.stereo_layout() == layout,
			"Closing stereo cutout restores cinema pose and size while retaining packing")
	main.video.portrait.automatic = false
	main.video.set_stereo_layout(0)
	# The host double queues revisions but supplies no decoded frames; isolate later EOF cases.
	main.video._pending_revision = pending_revision
	main.video._waiting_first = waiting_first
	main.temporary_passthrough = true; main._update_background()
	check(not main._cinema_scene_active(), "Temporary passthrough hides cinema")
	main.temporary_passthrough = false; main._update_background()
	main.photo_active = true; main.player_menu = main.photo_menu; main._update_background()
	check(main._cinema_scene_active(), "Flat photo mode retains cinema")
	main.photo_active = false; main.player_menu = main.video_menu; main._update_background()
	check(main._cinema_scene_active(), "Returning from photo restores cinema")
	main.puzzle_game.active = true; main._update_background()
	check(not main._cinema_scene_active(), "Puzzle context temporarily hides cinema")
	main.puzzle_game.active = false; main._update_background()
	check(main._cinema_scene_active(), "Returning from puzzle restores cinema")
	check(main.background.choice == "cinema", "Temporary contexts preserve saved cinema background choice")

func _immersive_completion_menu_routes() -> void:
	# Attached library panels inherit the player scale in both layouts.
	var expected_scale: Vector3 = Vector3.ONE * main.ui_prefs.size_factor(false)
	for geometry in [1, 2, 3]:
		_close_menus()
		main.video.media.begin(70 + geometry)
		main.video.media.state = "playing"
		main.video.media.format.width = 1920; main.video.media.format.height = 1080
		main.video.geometry = geometry; main.video._apply_geometry()
		main.video.loop_enabled = false; main.video._waiting_first = false
		main.video.requested_play = true; main.video.panel.visible = true
		main.video.changed.emit()
		check(not main._cinema_scene_active(), "Playing immersive video hides cinema before EOF: " + str(geometry))
		main._show_recent_menu()
		check(main._library_is_attached() and main.recent_menu.visible, "Playback library is attached before immersive EOF: " + str(geometry))
		# EOF retains the source geometry; it restores the hall through changed.
		main.video.media.state = "ended"; main.video.changed.emit()
		var head: Transform3D = main._head_pose()
		var pose: Transform3D = main.video_menu.global_transform
		check(main._cinema_scene_active() and main.video.geometry == geometry, "EOF restores cinema without changing VR geometry: " + str(geometry))
		check(main.video_menu.cinema_world_anchor and main.video_menu.scene_overlay
			and pose.basis.get_scale().is_equal_approx(expected_scale) and pose.origin.distance_to(head.origin) < 2.0,
			"EOF automatically restores normal-size near-viewer controls: " + str(geometry), pose)
		var library_centre: Vector3 = main.recent_menu.to_global(main.recent_menu.panel_centre())
		check(main.recent_menu.visible and library_centre.distance_to(head.origin) < 3.0
			and main.recent_menu.global_basis.get_scale().is_equal_approx(expected_scale),
			"Attached library returns near viewer at normal scale without A/B: " + str(geometry), library_centre)
		main._sync_cinema_screen(); main._update_background()
		check(main.video_menu.global_transform.is_equal_approx(pose), "Frame sync preserves EOF menu placement: " + str(geometry))
		main.video.media.state = "playing"; main.video.changed.emit()
		check(not main._cinema_scene_active() and not main.video_menu.cinema_world_anchor,
			"Replaying immersive video restores ordinary controls: " + str(geometry))
		main._close_current_media()
		head = main._head_pose()
		check(main._cinema_scene_active() and main.video_menu.cinema_world_anchor,
			"Closing immersive video restores cinema controls despite retained geometry: " + str(geometry))
		check(main.recent_menu.visible and not main._library_is_attached()
			and main.recent_menu.to_global(main.recent_menu.panel_centre()).distance_to(head.origin) < 3.0,
			"Closing immersive video opens full library near viewer: " + str(geometry))
	# Restore the active flat film expected by the remaining integration routes.
	_close_menus()
	main.video.media.begin(80); main.video.media.state = "playing"
	main.video.media.format.width = 1920; main.video.media.format.height = 1080
	main.video.geometry = 0; main.video._apply_geometry()
	main.video.panel.visible = true; main.video.requested_play = true
	main.video.changed.emit()

func _finish() -> void:
	var file := FileAccess.open(output.path_join("summary.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify({"checks": checks, "failures": failures, "passed": failures.is_empty(),
		"scope": "Desktop production Main routes and bundled GLB environment with synthetic tracked rays. Not OpenXR or decoder pixel fidelity."}, "\t")); file.close()
	if is_instance_valid(viewport): viewport.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Cinema player integration: %d checks, %d failures" % [checks.size(), failures.size()])
	quit(0 if failures.is_empty() else 1)
