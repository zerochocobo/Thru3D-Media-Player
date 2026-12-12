extends "res://tests/test_cinema_player_integration.gd"
## The actual stocking, shelf and room, operated through the same inputs as an XR session.

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/christmas-cabin/gift-input")
	DirAccess.make_dir_recursive_absolute(output)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	config.save(output.path_join("settings.cfg"))
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280, 800)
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
	main.shader_warmup.probe = true
	await select_cabin()
	var play: RefCounted = main._cabin_gifts
	check(play != null and play.stockings.size() == 2 and play.shelves.size() == 1, "Real rack and two stockings are available")
	if not play or play.stockings.size() != 2 or play.shelves.size() != 1:
		await _finish()
		return
	await check_cold_entry(play)
	var target: Node3D = play.stockings[0]
	var other: Node3D = play.stockings[1]
	var shelf: Node3D = play.shelves[0]
	var eye: Vector3 = main.xr_camera.global_position
	var left := "left_hand"
	var right := "right_hand"
	main.rays[right] = [eye, eye.direction_to(target.global_position)]
	var sample: MeshInstance3D = play._first_model
	main._on_controller_button("trigger_click", right)
	check(play.held == sample and play._first_model == null, "The first pickup reuses the prepared toy instance")
	check(play.carrying_hand == right and play.held.visible, "Controller trigger draws a gift")
	check(play.held.global_position.distance_to(target.global_position) < .32, "New toy emerges at its stocking")
	main._on_controller_release("trigger_click", right)
	check(play.carrying_hand == right and main._active_menu() == null, "Release keeps the present without opening playback controls")
	var low_eye := shelf.to_global(Vector3(0, -.35, .80))
	var lip := shelf.to_global(Vector3(0, -.08, .19))
	main.rays[right] = [low_eye, low_eye.direction_to(lip)]
	await create_timer(.52).timeout
	main._tick_cabin_gifts()
	check(play.held.global_position.distance_to(shelf.global_position) < .03, "Low tracked controller previews a tabletop position")
	main._on_controller_button("trigger_click", right)
	main._on_controller_release("trigger_click", right)
	check(play.items.size() == 1 and play.carrying_hand.is_empty(), "Second controller trigger places the gift")
	if play.items.size() != 1:
		await _finish()
		return
	main.rays[left] = main.rays[right]
	main._on_pointer_button("trigger_click", left)
	main._on_pointer_release("trigger_click", left)
	check(play.carrying_hand == left, "Pinch on the front lip picks up the gift")
	main._on_pointer_button("by_button", left)
	check(play.carrying_hand.is_empty() and play.items[0].node.global_position.distance_to(shelf.global_position) < .03, "Back restores the original location")
	main.rays[right] = [eye, eye.direction_to(other.global_position)]
	main._on_controller_button("trigger_click", right)
	main._on_controller_release("trigger_click", right)
	check(play.carrying_hand == right, "Second stocking also works")
	main._show_full_library()
	main._tick_cabin_gifts()
	check(play.carrying_hand.is_empty() and play.items.size() == 1, "Opening the library cancels a pending draw")
	_close_menus()
	main._on_controller_button("trigger_click", right)
	main._on_controller_release("trigger_click", right)
	main._recenter(false)
	check(play.carrying_hand.is_empty() and play.items.size() == 1, "Recentering cancels without changing the collection")
	await leave_cabin()
	check(main._cabin_gifts == null, "Leaving releases the toy collection")
	await select_cabin()
	check(not main.ShaderWarmup.covering(main.christmas_cabin) and main._cabin_gifts.hints.is_empty(),
		"Re-entry skips the veil and cold-only objects")
	check(main._cabin_gifts.items.size() == 1, "Re-entry reloads the displayed gift")
	check(main._cabin_winter_picture.visible, "Idle picture is shown in the cabin")
	main.video.media.begin(7)
	main.video.local_uri = "file:///cabin-gift-test.mp4"
	main.video.geometry = 0
	main._sync_cinema_screen()
	check(not main._cabin_winter_picture.visible, "Film covers the idle picture")
	main.video.media.close()
	main._sync_cinema_screen()
	check(main._cabin_winter_picture.visible, "Idle picture returns after playback")
	await check_interrupted_entry()
	await _finish()

func leave_cabin() -> void:
	main.scenery.select("global", "dark")
	var deadline := Time.get_ticks_msec() + 10000
	while main.christmas_cabin and Time.get_ticks_msec() < deadline:
		await process_frame

func check_interrupted_entry() -> void:
	var warm: Node = main.shader_warmup
	await leave_cabin()
	warm.forget_all()
	await select_cabin()
	var deadline := Time.get_ticks_msec() + 15000
	while warm._step.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame
	check(not warm._step.is_empty() and main.ShaderWarmup.covering(main.christmas_cabin), "Begin drawing before switching away")
	await leave_cabin()
	await process_frame
	check(not warm.warmed(main.ChristmasCabin.WARM_KEY), "Interrupted preparation is not cached")
	main.video.media.begin(8)
	main.video.local_uri = "file:///cabin-gift-test.mp4"
	main.video.geometry = 0
	await select_cabin()
	main._sync_cinema_screen()
	var play: RefCounted = main._cabin_gifts
	check(main.ShaderWarmup.covering(main.christmas_cabin) and play.items.size() == 1 and play._first_model == null,
		"Retry uses the saved gift for warm-up")
	var drew_picture := false
	deadline = Time.get_ticks_msec() + 30000
	while (main.ShaderWarmup.covering(main.christmas_cabin) or warm.busy()) and Time.get_ticks_msec() < deadline:
		await process_frame
		if not warm._step.is_empty() and warm._step.items.has(main._cabin_winter_picture):
			drew_picture = main._cabin_winter_picture.is_visible_in_tree() and main._cabin_winter_picture.layers != 0
	check(drew_picture and warm.warmed(main.ChristmasCabin.WARM_KEY), "A film at entry does not prevent warming the hidden village")
	check(not main._cabin_winter_picture.visible and play.shadows.multimesh.visible_instance_count == 1,
		"Film and single gift shadow are restored after preparation")
	main.video.media.close()
	main._sync_cinema_screen()
	check(main._cabin_winter_picture.visible, "The prepared village appears after closing the film")

func check_cold_entry(play: RefCounted) -> void:
	var warm: Node = main.shader_warmup
	var room: Node3D = main.christmas_cabin
	check(main.ShaderWarmup.covering(room) and room.get_node("CabinInterior").layers == 0,
		"The new cabin is covered before its first frame")
	var eye: Vector3 = main.xr_camera.global_position
	var ray := [eye, eye.direction_to(play.stockings[0].global_position)]
	check(not main._cabin_press_gift("right_hand", ray) and play.items.is_empty() and play.deck.is_empty(),
		"A trigger during preparation neither draws nor saves a gift")
	var drawn := {}
	var unseen: Array = []
	var deadline := Time.get_ticks_msec() + 30000
	while (main.ShaderWarmup.covering(room) or warm.busy()) and Time.get_ticks_msec() < deadline:
		await process_frame
		if warm._step.is_empty(): continue
		unseen = warm._step.session.unseen
		for node in warm._step.items:
			if node.is_visible_in_tree() and node.layers != 0: drawn[node] = true
	for part in ["CabinInterior", "ChristmasTree", "Garlands", "WinterPicture", "StockingRack", "StockingRack/SantaStockings", "Wreath"]:
		check(drawn.has(room.get_node(part)), "Drawn behind the veil: " + part)
	check(drawn.has(play._first_model) and drawn.has(play.shadows) and drawn.has(play.hints.get("right_hand")),
		"Empty room draws the gift, contact shadow and ring before any interaction")
	check(unseen.is_empty() and warm.warmed(main.ChristmasCabin.WARM_KEY) and not warm.busy(), "Every group finished")
	var stored := ConfigFile.new()
	check(stored.load(main.settings_path) == OK and stored.get_value("shader_warm", main.ChristmasCabin.WARM_KEY, "") == warm.signature()
		and not stored.has_section_key("christmas_cabin", "gifts"), "Only the completed shader signature is saved")
	check(not play._first_model.visible and not play.shadows.visible and play.shadows.multimesh.visible_instance_count == 0
		and not play.hints.right_hand.visible and play.held == null, "No warm-up objects leak into the empty cabin")

func select_cabin() -> void:
	main.scenery.select("global", "christmas_cabin")
	var deadline := Time.get_ticks_msec() + 15000
	while not main.christmas_cabin and Time.get_ticks_msec() < deadline:
		await process_frame
