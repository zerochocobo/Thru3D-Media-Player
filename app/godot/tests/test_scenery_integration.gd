extends SceneTree
const Main := preload("res://scripts/main.gd")
var checks:=0
var failures: Array=[]
func check(value: bool,message: String) -> void:
	checks+=1
	if not value: failures.append(message); printerr(message)
func _initialize() -> void: _run.call_deferred()

func check_decor_poll(main: Node) -> void:
	var menu: Node = main.scenery_menu
	var provider: Callable = menu.state_provider
	var poll: Callable = menu.decor_poll
	var sample: Dictionary = main.scenery.snapshot("global")
	var live: Dictionary = poll.call()
	check(live.size() == 3 and live.scene_decor.rows.is_empty() and menu._decor_activity(live) == menu._decor_activity(sample),
		"Decoration polling omits the catalog and unrelated state while retaining the page key")
	var full: Dictionary = main._library_settings()
	var expected: Dictionary = main._scenery_settings()
	for key in expected:
		check(full.get(key) == expected[key] and sample.get(key) == expected[key], "Scene setting is shared: " + str(key))
	check(full.has("refresh_rates") and full.has("voice_manager") and not sample.has("refresh_rates")
		and not sample.has("alpha_cold"), "Scene polling does not enumerate unrelated display modes or models")
	var reads := [0]
	menu.state_provider = func(_mode: String) -> Dictionary:
		reads[0] += 1
		return sample.duplicate(true)
	var polls := [0]
	menu.decor_poll = func() -> Dictionary:
		polls[0] += 1
		var costs: Dictionary = sample.scene_decor.duplicate(true)
		costs.rows = []
		return {"scene_decor": costs, "scene_locked": sample.scene_locked, "photo_active": sample.photo_active}
	# Exercise the real layout, including the case with no visible splats.
	sample.scene_decor = {"available": true, "rows": [], "out": 2, "load": {"total": 0, "splats": 100000}}
	menu.open("global")
	menu.show_decor()
	var label: Label3D = menu._decor_load
	var first: Node3D = menu._buttons[0].node
	var old_text := label.text
	var changes := [0]
	var changed := func(nodes: Array) -> void:
		if nodes.has(label): changes[0] += 1
	menu.composition_nodes_changed.connect(changed)
	for count in [140000, 140001, 0]:
		sample.scene_decor.load.splats = count
		var before := int(reads[0])
		menu._process(.26)
		check(int(reads[0]) == before and menu._decor_load == label and menu._buttons[0].node == first,
			"Only the splat count changes on a head turn")
		check(int(menu._state.scene_decor.load.splats) == count, "Drawn count follows the view")
		if count == 140000: check(label.text != old_text, "The new count reaches the existing label")
	check(changes[0] == 2 and polls[0] == 3, "Only formatted count changes repaint a text node")
	menu.composition_nodes_changed.disconnect(changed)
	sample.scene_decor.out = 3
	var previous := int(reads[0])
	menu._process(.26)
	check(int(reads[0]) == previous + 1 and menu._state.scene_decor.out == 3 and menu._decor_load != label,
		"A changed placement still refreshes the page from a single snapshot")
	for update in [{"card_revision": 1}, {"shots": 1}, {"busy": true, "progress": .25},
			{"progress": .6}, {"busy": false, "progress": .0}]:
		sample.scene_decor.merge(update, true)
		previous = reads[0]
		menu._process(.26)
		check(reads[0] == previous + 1, "A change to cards, thumbnails or progress refreshes the list")
	sample.scene_locked = not sample.scene_locked
	menu._process(.26)
	check(menu._state.scene_locked == sample.scene_locked, "Changing the shared room lock updates the controls")
	sample.scene_decor.notice = {"text": "Too many models out at once"}
	menu._process(.26)
	check(menu.modal == "decor_notice", "A notice still opens on a steady decoration page")
	previous = polls[0]
	sample.scene_decor.notice.clear()
	menu._process(.26)
	check(menu.modal.is_empty() and previous == polls[0], "A modal refreshes the full state")
	menu.dismiss()
	menu.state_provider = provider
	menu.decor_poll = poll

func wait_for(controller: Node) -> void:
	var deadline:=Time.get_ticks_msec()+20000
	while (controller.library.busy or not controller._pending.is_empty() or not controller._delete.is_empty()) and Time.get_ticks_msec()<deadline: await process_frame
	check(not controller.library.busy and controller._pending.is_empty(),"Scene jobs finish")

func drag_direction(app: Node, mode: String, degrees: int) -> void:
	var menu: Node3D = app.scenery_menu
	menu.open(mode)
	menu._activate(menu.ADJUST)
	var rail: Dictionary = menu.choices.sliders.values()[0]
	var node: Node3D = rail.node
	var ray := -node.global_basis.z
	var section: String = app.scenery.library.mode_definition(mode).section
	var saved := ConfigFile.new()
	saved.load(app.settings_path)
	var original: float = saved.get_value(section, "background_yaw")
	var start := node.to_global(Vector3(rail.left + rail.width * original / 359.0, 0, 1))
	var end := node.to_global(Vector3(rail.left + rail.width * degrees / 359.0, 0, 1))
	menu.press_pointer("left_hand", start, ray, true)
	menu.update_pointer("left_hand", end, ray, true)
	check(is_equal_approx(app.display.environment.sky_rotation.y, PI + deg_to_rad(degrees)), mode + " previews panorama rotation while dragging")
	saved.load(app.settings_path)
	check(saved.get_value(section, "background_yaw") == original and app.scenery.library.bindings[mode].yaw == original, mode + " keeps its saved angle during preview")
	menu.release_pointer("left_hand", end, ray, true)
	saved.load(app.settings_path)
	check(saved.get_value(section, "background_yaw") == degrees and app.scenery.library.bindings[mode].yaw == degrees, mode + " saves the released angle")
	menu.dismiss()

func has_notice(panel: Node3D, target: int) -> bool:
	return panel._buttons.any(func(button): return button.target == target and button.node.has_node("NewSceneDot"))

func _relative_photo(main: Node) -> Transform3D:
	return main.xr_camera.global_transform.affine_inverse() * main.photo.global_transform * main.photo.flat_pose

func _photo_rooms(main: Node, directory: String) -> void:
	main.set_process(false)
	main.view_follow.set_enabled(false)
	for menu in [main.recent_menu, main.video_menu, main.photo_menu, main.music_menu, main.scenery_menu]:
		menu.visible = false
	var p: Node3D = main.photo
	p.history_enabled = false
	main.photo_active = true
	main.player_menu = main.photo_menu
	var path := directory.path_join("flat.png")
	Image.create(320, 240, false, Image.FORMAT_RGB8).save_png(path)
	check(p.open_image("file://" + path, "flat.png"), "Open a flat photo")
	var deadline := Time.get_ticks_msec() + 10000
	while p.loading and Time.get_ticks_msec() < deadline: await process_frame
	p.finish_transition()
	p._reveal_seconds = 0.
	main._update_background()
	main._place_screen(true)
	p.gallery.recenter()
	var initial := _relative_photo(main)
	check(initial.origin.z < -0.5 and p._texture != null, "Flat photo is in front of the viewer")
	for id in ["cinema", "private_beach", "dark", "magic_cottage", "christmas_cabin", "cinema"]:
		main.scenery.select("global", id)
		await wait_for(main.scenery)
		check(main.background.choice == id, "Photo scene selection: " + id)
		check(main.photo_menu.scene_overlay == (id != "dark") and main.recent_menu.scene_overlay == (id != "dark"),
			"Photo controls and library follow the visible room: " + id)
		if id in ["cinema", "private_beach"]: check(main._cinema_scene_active(), "Visible in photo mode: " + id)
		if id == "magic_cottage": check(main._cottage_presented, "Attic stays present")
		if id == "christmas_cabin": check(main._cabin_presented, "Cabin stays present")
		check(_relative_photo(main).is_equal_approx(initial), "Preserve the picture across entry/exit: " + id + str(_relative_photo(main).origin))
	var offset := initial
	offset.origin.x += .3
	p.set_flat_world_pose(main.xr_camera.global_transform * offset)
	main._recenter()
	check(_relative_photo(main).is_equal_approx(initial), "Recenter moves the picture in a cinema")
	check(main.scenery.snapshot("global").cinema_seats, "Halls and seats are available while looking at photos")
	p.toggle_inspect()
	var detail: Transform3D = main.xr_camera.global_transform.affine_inverse() * p._detail.global_transform
	main.view_follow.set_enabled(true)
	main._capture_follow_screen(p, main.xr_camera.global_transform)
	check(main.cinema_environment.take_seat("N12"), "Move to another seat")
	main.cinema_environment.set_view_tilt(30)
	main._update_view_follow()
	check(_relative_photo(main).is_equal_approx(initial), "Following preserves the photo through seat and tilt changes")
	check(p.inspect and detail.is_equal_approx(main.xr_camera.global_transform.affine_inverse() * p._detail.global_transform), "Magnifier moves with the picture")
	p.close_inspect()
	main.view_follow.set_enabled(false)
	main.cinema_environment.set_view_tilt(0)
	main.photo_active = false
	check(main._cinema_request_interaction("move") and main._cinema_interaction_owns(), "Walk before opening the album")
	main.photo_active = true
	check(not main._cinema_interaction_owns() and main._shortcut_allowed("photo_next"), "Walking cannot steal photo controls")
	main._cinema_request_interaction("watch")
	p.geometry = 3
	p._apply_geometry()
	main._update_background()
	check(not main._cinema_scene_active(), "A panorama hides room geometry")
	p.portrait_requested = true
	main.settings.set_value("alpha", "keep_background", true)
	main._update_background()
	await process_frame
	check(main._cinema_scene_active() and p.scene_overlay and p.material.shader.code.contains("depth_test_disabled")
		and p.material.render_priority > 0 and p.material.get_shader_parameter("photo_texture") == p._texture,
		"An immersive cutout stays in front of the retained room without losing its photo")
	p.portrait_requested = false
	main._update_background()
	check(not p.scene_overlay and p.material.shader == p.SHADER and not main._cinema_scene_active(), "Restore normal depth after cutout")
	p.gallery.set_process(false)
	p.gallery.mode = p.Gallery.Layout.WALL
	p.queue.assign([{"uri":"file:///panorama.jpg", "title":"panorama.jpg",
		"photo_info":{"panorama":true, "width":4096, "height":2048}}])
	p._select_gallery_item(0)
	p.gallery.focus = 0
	p.gallery.progress = 1.
	p.gallery.return_focus()
	check(main._cinema_scene_active(), "Returning from a panorama brings the room back")
	p.gallery.clear_focus()
	main._update_background()
	check(p.geometry == 3 and p.gallery.overview() and main._cinema_scene_active(), "Remembered panorama geometry cannot hide the album wall's room")
	var scenes: Node = main.scene_import
	scenes.library.directory = directory.path_join("scenes")
	var model := directory.path_join("Home.glb")
	var fixture := preload("res://tests/test_scene_import_library.gd").new()
	fixture._glb(model, 2.)
	fixture.free()
	main.scenery._command("model_as_scene", {"uri":model, "title":"Home.glb"})
	deadline = Time.get_ticks_msec() + 15000
	await process_frame
	while (scenes.library.busy or not scenes.pending_id.is_empty() or main.scenery.global_background_pending()) and Time.get_ticks_msec() < deadline:
		await process_frame
	check(scenes.movable() and not scenes.active_id.is_empty(), "An imported room can show the wall")
	check(main.photo_menu.scene_overlay and main.recent_menu.scene_overlay, "Direct hall to import keeps the menus protected")
	var room: String = scenes.active_id
	p.gallery.focus = 0
	main._update_background()
	check(not scenes.movable() and scenes.active_id == room, "A panorama suspends the imported room")
	check(not main.photo_menu.scene_overlay and not main.recent_menu.scene_overlay, "No stale hall protection under the panorama")
	p.gallery.clear_focus()
	main._update_background()
	check(scenes.movable() and scenes.active_id == room, "Return to the same imported room")
	check(main.photo_menu.scene_overlay and main.recent_menu.scene_overlay, "The imported room protects menus again")
	# The renderer needs three frames plus its post-draw callback for the new card.
	if DisplayServer.get_name() != "headless":
		for frame in 5: await process_frame
		check(FileAccess.file_exists(scenes.library.thumbnail_path(room)), "Finish capturing the imported scene before closing")

func _import_view_tilt(main: Node) -> void:
	var scenes: Node = main.scene_import
	check(main._session_controls_state().cinema_tilt == null, "The photo footer keeps its own controls")
	main.photo_active = false
	main.player_menu = main.video_menu
	main._update_background()
	var rig: Node3D = main.xr_origin
	var camera: Node3D = main.xr_camera
	var level := rig.global_transform
	var eye := camera.global_position
	var screen: Transform3D = main.video.global_transform * main.video.flat_pose
	var room: Transform3D = scenes.space()
	var front := camera.global_basis
	camera.basis *= Basis(Vector3.RIGHT, PI / 2)
	var tracked := camera.transform
	main.scenery.open()
	var menu: Node3D = main.scenery_menu
	check((menu.global_position - eye).normalized().dot(Vector3.UP) > .85, "A reclining viewer can reach the imported scene menu")
	menu._activate_footer(menu.FREE_MOVEMENT)
	var slider: Dictionary = menu._tilt_fields.sliders.get(menu.VIEW_TILT, {})
	check(not slider.is_empty() and menu._footer_state.cinema_tilt == 0, "Ordinary scene postures include a level tilt slider")
	if slider.is_empty(): return
	var panel := level.affine_inverse() * menu.global_transform
	var direction: Vector3 = (slider.node.to_global(Vector3(slider.left + slider.width, 0, 0)) - eye).normalized()
	menu.press_pointer("right_hand", eye, (slider.node.global_position - eye).normalized(), true)
	menu.update_pointer("right_hand", eye, direction, true)
	check(slider.label.text == "90°" and rig.global_transform == level, "A drag previews degrees without moving the room")
	menu.release_pointer("right_hand", eye, direction, true)
	check(scenes.view_tilt_degrees == 90 and camera.global_basis.is_equal_approx(front)
		and main.grand_cinema_environment.view_tilt_degrees == 0, "Only the imported scene compensates for lying flat")
	check(camera.transform == tracked and camera.global_position.is_equal_approx(eye)
		and room.is_equal_approx(scenes.space()) and screen.is_equal_approx(main.video.global_transform * main.video.flat_pose),
		"Tilt preserves physical tracking, the eye pivot, scene and film")
	check(panel.is_equal_approx(rig.global_transform.affine_inverse() * menu.global_transform), "The open panel remains under the ray")
	var tilted := rig.global_transform
	main._update_background()
	check(rig.global_transform.is_equal_approx(tilted), "A background refresh never adds another tilt")
	menu._activate_footer(menu.SCENE_STANCE - 1)
	check(scenes.stance() == "sit" and rig.global_transform.is_equal_approx(tilted)
		and is_equal_approx(scenes.space().origin.y - room.origin.y, .5), "Sitting uses the original floor even at 90 degrees")
	menu._activate_footer(menu.FREE_MOVEMENT)
	var reset: Vector3 = menu._tilt_fields.sliders[menu.VIEW_TILT].reset.node.global_position
	menu.press_pointer("left_hand", eye, (reset - eye).normalized(), true)
	menu.release_pointer("left_hand", eye, (reset - eye).normalized(), true)
	check(scenes.view_tilt_degrees == 0 and rig.global_transform == level and scenes.stance() == "sit", "Reset levels the view and keeps the chosen posture")
	main._set_cinema_view_tilt(90)
	menu.dismiss()
	for mode in ["walk", "fly"]:
		main._on_session_control("scene_" + mode)
		check(scenes.stance() == mode and rig.global_transform == level and main._session_controls_state().cinema_tilt == null,
			"Free movement is level and hides the slider: " + mode)
		main._set_cinema_view_tilt(10)
		if mode == "walk": main._on_session_control("scene_recline")
		else: main._cinema_request_interaction("watch")
		check(scenes.stance() == "recline" and rig.global_transform.is_equal_approx(tilted) and main._session_controls_state().cinema_tilt == 90,
			"Returning to watch restores the angle exactly once: " + mode)
	main.temporary_passthrough = true
	main._update_background()
	check(not scenes.movable() and rig.global_transform == level, "Temporary passthrough uses level tracking")
	main.temporary_passthrough = false
	main._update_background()
	check(scenes.movable() and rig.global_transform.is_equal_approx(tilted), "Returning from passthrough restores the room tilt")
	scenes.deactivate()
	check(rig.global_transform == level and main._session_controls_state().cinema_tilt == null, "Leaving an imported room returns the original tracking frame")

func _attic_reflection(main: Node) -> void:
	# Drive a real room with the same synthetic film colours as the import tests.
	main.settings.set_value("magic_cottage", "style", "starship")
	main.scenery.select("global", "magic_cottage")
	await wait_for(main.scenery)
	var deadline := Time.get_ticks_msec() + 15000
	while not main.cottage and Time.get_ticks_msec() < deadline:
		main._sync_cottage(true, true)
		await process_frame
	check(main.cottage != null and main.cottage.vista != null, "The starship has a working vista")
	if not main.cottage or not main.cottage.vista: return
	var vista: Node = main.cottage.vista
	var film := preload("res://tests/test_scene_import_library.gd").Film.new()
	vista.sampler = film
	vista.add_child(film)
	main.video.set_process(false)
	main.video.local_uri = "file:///attic-light.mp4"
	main.video.media.begin(23)
	main.video.media.state = "playing"
	main.video.media.last_pair = {"session_id":23}
	main.video.requested_play = true
	main.video._binding.layer = true
	main._tick_cottage(.1)
	check(not main.screen_style.lit("video") and film.calls > 0 and vista._spill.x.x > 0.0,
		"Attic surfaces receive movie light with ordinary glow off")
	for enabled in [false,true]:
		main.scenery._command("adjust", {"mode":"global","key":"attic_screen_light","value":enabled})
		main._tick_cottage(.1)
		var disk := ConfigFile.new()
		check(disk.load(main.settings_path) == OK and disk.get_value("magic_cottage","screen_light") == enabled,
			"Attic reflection switch persists " + str(enabled))
		check(vista.screen_enabled == enabled and film.enabled == enabled and (vista._spill.x.x > 0.0) == enabled,
			"Attic switch controls sampling and surface light " + str(enabled))
	main.video._binding.layer = false

func _run() -> void:
	var directory:=ProjectSettings.globalize_path("res://../../build/output/scenery-integration-")+str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var config:=ConfigFile.new(); config.set_value("appearance","background","dark"); config.set_value("ui","language","zh")
	var modern := OS.get_cmdline_user_args().has("modern")
	# Upgrade from the cabin release, before the concert and terrace arrived.
	config.set_value("ui", "seen_builtin_scenes", preload("res://scripts/scenery_controller.gd").PRE_NOTICE_BUILTINS + ["christmas_cabin"])
	config.set_value("ui", "layout", "modern" if modern else "classic")
	var settings_path:=directory.path_join("settings.cfg"); config.save(settings_path)
	var main:=Main.new(); main.settings_path=settings_path; root.add_child(main)
	await process_frame
	check(main.ui_prefs.modern() == modern, "Exercise requested scenery layout")
	var scenery: Node=main.scenery
	main._show_full_library()
	main.recent_menu.section=main.LibraryMenu.Section.SETTINGS; main.recent_menu.tab=main.recent_menu.GENERAL_TAB; main.recent_menu.refresh()
	check(not main.recent_menu._buttons.any(func(item): return item.target==main.recent_menu.TAB_BASE+main.recent_menu.BACKGROUND_TAB),"Global settings no longer expose a Background tab")
	check(has_notice(main.recent_menu, main.recent_menu.SCENERY), "A saved dark background gets a scene footer marker")
	check(scenery.show_builtin_notice(main.video_menu) and scenery.show_builtin_notice(main.photo_menu),
		"Only buttons opening the global picker offer new rooms")
	scenery.open()
	main.scenery_menu.show_adjust()
	await process_frame
	await process_frame
	main.scenery_menu.dismiss()
	check(scenery.show_builtin_notice(main.recent_menu), "A direct settings shortcut does not count as seeing a card")
	var before: Array=main.recent_menu.rows.duplicate(true)
	main.recent_menu._activate_footer(main.recent_menu.SCENERY)
	check(main._active_menu()==main.scenery_menu,"Global footer owns modal input")
	check(not main.recent_menu.visible,"Parent footer is hidden")
	check(main.scenery_menu.mode=="global","Video/library defaults to global scope")
	check(main.scenery_menu.builtin_page == 0 and has_notice(main.scenery_menu, main.scenery_menu.CARD)
		and has_notice(main.scenery_menu, main.scenery_menu.CARD + 1), "Opening from the dark background reveals both new rooms")
	check(not has_notice(main.scenery_menu, main.scenery_menu.SCENERY), "The picker itself does not repeat the footer dot")
	await process_frame
	await process_frame
	check(has_notice(main.scenery_menu, main.scenery_menu.CARD), "The card remains marked for this visit")
	var menu_state: Dictionary=scenery.snapshot("global")
	check(not menu_state.has("voice_manager") and not menu_state.has("subtitle_defaults") and menu_state.has("background"),"The scene menu state leaves out what moves with playback")
	main._navigate_back()
	check(main.recent_menu.visible and main.recent_menu.rows==before,"Close restores exact parent content")
	check(not has_notice(main.recent_menu, main.recent_menu.SCENERY) and main.background.choice == "dark",
		"Viewing a page clears the footer without changing scenes")
	var disk := ConfigFile.new()
	check(disk.load(settings_path) == OK and "aegean_terrace" in disk.get_value("ui", "seen_builtin_scenes", [])
		and "galaxy_concert" in disk.get_value("ui", "seen_builtin_scenes", [])
		and disk.get_value("appearance", "background") == "dark", "Save acknowledgement independently of scene selection")
	scenery._load_builtin_notices(false)
	main.recent_menu._activate_footer(main.recent_menu.SCENERY)
	check(main.scenery_menu.builtin_page == 2 and not scenery.show_builtin_notice(main.video_menu),
		"After acknowledgement the current scene opens on its own page again")
	main.scenery_menu.dismiss()
	check_decor_poll(main)
	var source:=directory.path_join("pano.png")
	var image:=Image.create(128,64,false,Image.FORMAT_RGB8); image.fill(Color(.2,.3,.5)); image.save_png(source)
	scenery.library.import_source({"path":source,"geometry":3},"Test panorama")
	await wait_for(scenery)
	var id:=str(scenery.library.assets.keys()[0])
	main.photo_active=true; main.player_menu=main.photo_menu
	main.photo_menu.section=0; main.photo_menu.refresh()
	scenery.open(main.recent_menu)
	check(main.scenery_menu.mode=="global","The photo library opens shared scenes")
	main.scenery_menu.dismiss(); scenery.open(main.photo_menu)
	check(main.scenery_menu.mode=="global" and main.scenery_menu._cards.any(func(c): return c.id=="cinema"),"Photo controls offer 3D rooms")
	check(not main.scenery_menu._buttons.any(func(b): return b.target==main.scenery_menu.DECOR),"Photo interaction has priority over decorating")
	scenery.select("global",id); await wait_for(scenery)
	check(main.background.choice=="custom" and main._active_background()==main.background,"Images use the shared background")
	check(main.background.ready_sky()!=null,"Selected custom image renders")
	check(scenery.library.bindings.global.id==id,"Shared binding commits after load")
	scenery.use_native_dialogs=false; scenery._begin_import()
	check(main.recent_menu.background_picker_mode and not main.scenery_menu.visible,"Shared picker temporarily owns input")
	check(not main.recent_menu._buttons.filter(func(item): return item.target==main.recent_menu.SCENERY)[0].enabled,"Background import cannot recursively open another scene modal")
	main.recent_menu.audio_selection={source:{"uri":source,"title":"pano.png"}}
	main.recent_menu._activate(main.recent_menu.BACKGROUND_PICKER_DONE)
	await wait_for(scenery)
	check(main.scenery_menu.visible and not main.recent_menu.visible,"Completing import restores scene manager")
	check(scenery.library.assets.size()==1,"Picker imports deduplicate by content")
	scenery._begin_import(); main.recent_menu.dismiss()
	check(main.scenery_menu.visible and not main.recent_menu.background_picker_mode,"Picker cancel restores manager")
	scenery.select("global","belfast")
	check(scenery._pending.global.candidate.sky==null,"Preload candidate prepares data without allocating an unused sky")
	scenery.select("global","dark"); await wait_for(scenery)
	check(main.background.choice=="dark","Rapid requests commit only latest choice")
	check(main.model_background.choice=="wireframe","Model viewer remains independent")
	var previous: String=main.background.choice
	scenery.library.assets["a".repeat(64)]={"title":"Missing","orientation":1}
	scenery.select("global","a".repeat(64)); await wait_for(scenery)
	check(main.background.choice==previous,"Failed load keeps previous presented scene")
	check(scenery.library.bindings.global.id=="dark","Failed load keeps previous saved binding")
	scenery.library.assets.erase("a".repeat(64))
	scenery.import_current({"path":source,"geometry":3},"Late import")
	scenery.select("global","dark"); await wait_for(scenery)
	check(main.background.choice=="dark","Late import cannot override a newer selection")
	main.scenery_menu.view="manage"; main.scenery_menu.refresh()
	var index: int=main.scenery_menu._cards.find_custom(func(item): return item.id==id)
	var more_target: int=main.scenery_menu.collection_view.MORE+index
	var rename_button: Dictionary=main.scenery_menu._buttons.filter(func(item): return item.target==more_target)[0]
	var ray_origin: Vector3=rename_button.node.global_position+rename_button.node.global_basis.z*.4
	var ray_direction: Vector3=-rename_button.node.global_basis.z
	var hit: Dictionary=main.scenery_menu.ray_hit(ray_origin,ray_direction)
	check(int(hit.get("target",-1))==more_target,"More actions ray target sits in front of its card")
	main.scenery_menu.press_pointer("left_hand",ray_origin,ray_direction,true)
	main.scenery_menu.release_pointer("left_hand",ray_origin,ray_direction,true)
	check(main.scenery_menu.modal=="collection_more","Ray click opens actions without switching scene")
	main.scenery_menu._activate(main.scenery_menu.RENAME)
	check(main.scenery_menu.modal=="rename","Rename opens the scene name editor")
	main.scenery_menu.editor.cancel(); main.scenery_menu._activate(main.scenery_menu.BACK)
	var panorama_key := "image:"+id
	scenery.library.collection.toggle_favorite(panorama_key)
	scenery.library.collection.name_tag("","睡前",[panorama_key])
	main.scenery_menu._activate(more_target)
	main.scenery_menu._activate(main.scenery_menu.REMOVE)
	check(scenery.library.assets.has(id),"Remove opens confirmation without deleting")
	main.scenery_menu._activate(main.scenery_menu.BACK)
	check(scenery.library.assets.has(id),"Cancel preserves selected asset")
	main.scenery_menu._activate(more_target)
	main.scenery_menu._activate(main.scenery_menu.REMOVE)
	main.scenery_menu._activate(main.scenery_menu.CONFIRM); await wait_for(scenery)
	check(not scenery.library.assets.has(id) and main.background.choice=="dark","Removing an unused panorama keeps the current background")
	var sleep_tag: String=scenery.library.collection.tag_named("睡前")
	check(not scenery.library.collection.favorites.has(panorama_key) and scenery.library.collection.tags[sleep_tag].members.is_empty(),"Removing a panorama clears its favorite and tag membership")
	check(FileAccess.file_exists(source),"Manager never deletes original image")
	main.scenery_menu.dismiss()
	main._show_full_library()
	main.recent_menu.begin_background_picker()
	check(main.recent_menu.background_picker_mode and main.recent_menu.image_picker_mode,"Batch picker reuses existing image browser")
	main.recent_menu.dismiss()
	check(not main.recent_menu.background_picker_mode,"Cancel clears picker state")
	await _photo_rooms(main, directory)
	_import_view_tilt(main)
	await _attic_reflection(main)
	main.free(); await process_frame
	# Both legacy owned copies migrate to one content identity without removing either source.
	var legacy_config:=ConfigFile.new(); var legacy_paths: Array=[]
	for descriptor in [["appearance","user://backgrounds"],["photo_background","user://photo_backgrounds"]]:
		DirAccess.make_dir_recursive_absolute(descriptor[1])
		var path: String=str(descriptor[1]).path_join("custom_scenery_test_%d.image"%Time.get_ticks_usec())
		DirAccess.copy_absolute(source,path); legacy_paths.append(path)
		legacy_config.set_value(descriptor[0],"background","custom")
		legacy_config.set_value(descriptor[0],"background_yaw",45 if descriptor[0]=="appearance" else 315)
		legacy_config.set_value(descriptor[0],"custom_path",path)
		legacy_config.set_value(descriptor[0],"custom_title","Legacy")
	var legacy_settings:=directory.path_join("legacy.cfg"); legacy_config.save(legacy_settings)
	var migrated:=Main.new(); migrated.settings_path=legacy_settings; root.add_child(migrated)
	await wait_for(migrated.scenery)
	check(migrated.background.choice=="custom" and not migrated.scenery.library.bindings.has("image"),"Only the global selection remains active")
	var presented_sky: Sky=migrated.background.ready_sky()
	check(presented_sky!=null and migrated.background.ready_sky()==presented_sky,"Displayed panorama creates one reusable sky")
	check(migrated.scenery.library.assets.size()==1,"Identical legacy copies deduplicate across modes")
	check(migrated.background.custom_path==migrated.scenery.library.image_path(migrated.scenery.global_background_id()),"Migration uses the shared immutable asset")
	check(legacy_paths.all(func(path): return FileAccess.file_exists(path)),"Migration keeps original portable copies")
	legacy_config.load(legacy_settings)
	check(legacy_config.get_value("appearance","background_asset_id")==legacy_config.get_value("photo_background","background_asset_id"),"Stable asset references persist per mode")
	check(migrated.background.yaw == 45, "Global angle wins over the photo angle")
	drag_direction(migrated, "global", 73)
	migrated.photo_active = true
	migrated._update_background()
	drag_direction(migrated, "global", 214)
	migrated.free(); await process_frame
	var restored:=Main.new(); restored.settings_path=legacy_settings; root.add_child(restored)
	await wait_for(restored.scenery)
	check(restored.background.choice=="custom" and restored.scenery.library.assets.size()==1,"Catalog and shared choice restore across restart")
	check(restored.background.yaw == 214, "Photo adjustment persists for video after restart")
	restored.free(); await process_frame
	for path in legacy_paths: DirAccess.remove_absolute(path)
	print("Scenery integration: %d checks, %d failures"%[checks,failures.size()]); quit(0 if failures.is_empty() else 1)
