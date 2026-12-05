extends SceneTree
## The model viewer inside the app (main.gd), without a headset: the third choice for a model file
## opens it; its background is the line-drawn space and the 3D scenes are put away; the scene menu
## offers it panoramas and its own space but no 3D scenes, no weather and no decorating; a tap in
## empty space shows and hides its menu; the menu key does too; B steps out to the file browser.
## Opening from My items comes back to the decorating page.
const Main := preload("res://scripts/main.gd")
const DecorView := preload("res://scripts/scene_import/scene_decor_view.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAILED: ", label)

func _model(path: String) -> int:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.6, 1.0, 0.4)
	var box := MeshInstance3D.new()
	box.mesh = mesh
	var scene := Node3D.new()
	scene.add_child(box)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	document.append_from_scene(scene, state)
	document.write_to_filesystem(state, path)
	scene.free()
	return FileAccess.open(path, FileAccess.READ).get_length()

func _until(test: Callable, frames: int = 900) -> bool:
	for frame in frames:
		if test.call(): return true
		await process_frame
	return test.call()

func _run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/output/model-viewer-app-") + str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "belfast")
	config.set_value("ui", "language", "zh")
	var settings_path := directory.path_join("settings.cfg")
	config.save(settings_path)
	var main: Node = Main.new()
	main.settings_path = settings_path
	root.add_child(main)
	await process_frame
	check(main.model_viewer != null and main.model_background != null, "The app has a model viewer and a background for it")
	if main.model_viewer == null:
		_finish()
		return
	main.scene_decor.library.directory = directory.path_join("props")
	main.scene_decor.library.load_catalog()
	var path := directory.path_join("statue.glb")
	var bytes := _model(path)

	# The file browser hands a model file to the scene menu, which offers three choices.
	main._show_full_library()
	main.scenery.offer_model(path, path.get_file(), bytes)
	var menu: Node3D = main.scenery_menu
	check(menu.visible and menu.modal == "model_file", "A model file asks what to do with it")
	check(menu._buttons.any(func(item: Dictionary) -> bool: return item.target == DecorView.AS_VIEW and item.enabled), "View it is one of the choices")
	menu._activate(DecorView.AS_VIEW)
	var viewer: Node3D = main.model_viewer
	check(viewer.active and not menu.visible and not main.recent_menu.visible, "View it opens the viewer in place of the menus")
	check(main._active_background() == main.model_background and main.model_background.choice == "wireframe", "The viewer shows its line-drawn space")
	check(main.model_viewer_floor_shown(), "The line-drawn floor is drawn")
	check(main.scene_props == viewer.props and main.prop_hands.props == viewer.props, "Grips and bare hands take the viewer's model")
	check(main._active_menu() == main.model_viewer_bar, "Its menu takes the rays")
	check(await _until(func() -> bool: return not viewer.item().is_empty()), "The model is copied in and shown")
	check(not main.scene_decor.library.items[viewer.current].kept, "It is not added to My items")

	# Its menu opens beside the model, not over it.
	var head: Variant = main._head_pose()
	if head is Transform3D:
		var aside: Vector3 = (head as Transform3D).affine_inverse() * main.model_viewer_bar.global_position
		check(aside.x > 0.3 and aside.y < -0.1, "The menu opens to the right and below the eyes")

	# Its floor is where someone of the height set for scenes would stand, below the eyes as they are
	# now; over the room it is the real floor.
	var eyes: Variant = main._head_pose()
	if eyes is Transform3D:
		var floor_now: float = float(main._model_viewer_floor())
		check(absf((eyes as Transform3D).origin.y - floor_now - 1.6) < 0.001, "At 170 cm the floor is 1.60 m below the eyes")
		main.scene_import.set_body_height(180.0)
		check(absf((eyes as Transform3D).origin.y - float(main._model_viewer_floor()) - 1.7) < 0.001, "Set to 180 cm, it is 1.70 m below at once")
		await process_frame
		await process_frame
		check(absf(float(viewer.space.measured().base) - float(main._model_viewer_floor())) < 0.005, "And the model stands on it")
		main.scene_import.set_body_height(170.0)
		main._recenter()
		check(absf((eyes as Transform3D).origin.y - float(main._model_viewer_floor()) - 1.6) < 0.001, "A recenter measures the eyes again")
		main.model_background.choice = "passthrough"
		check(main._model_viewer_floor() == main._book_floor(), "Over the room it is the real floor")
		main.model_background.choice = "wireframe"
		# With its menu open the sticks are the menu's, and its rays are drawn every frame; closed, they turn the model.
	var model_node: Node3D = viewer.item().node
	var facing_before: Basis = model_node.global_basis
	check(main._process_stick_input(Vector2.ZERO, Vector2(1, 0), 0.1) != "routed.model_viewer", "With the menu open the sticks go to the menu")
	check(model_node.global_basis.is_equal_approx(facing_before), "And leave the model alone")
	main.model_viewer_bar.head_pointers.clear()
	main._process_stick_input(Vector2.ZERO, Vector2.ZERO, 0.016)
	check(main.model_viewer_bar.head_pointers.has("right_hand") and main.model_viewer_bar.head_pointers.has("left_hand"), "The menu's rays are updated every frame")
	main._toggle_player_menu()
	check(main._process_stick_input(Vector2.ZERO, Vector2(1, 0), 0.1) == "routed.model_viewer" and not model_node.global_basis.is_equal_approx(facing_before), "With it closed they turn the model")
	main._toggle_player_menu()
	check(main.model_viewer_bar.visible, "The menu key brings it back")

	# The scene button in its footer opens the scene menu on the viewer's own choices.
	main.model_viewer_bar.scenery_requested.emit()
	check(menu.visible and menu.mode == "model" and not main.model_viewer_bar.visible, "The scene menu opens for the viewer, over its menu")
	var cards: Array = menu._cards.map(func(card: Dictionary) -> String: return str(card.id))
	check(cards.has("wireframe") and cards.has("belfast") and cards.has("passthrough"), "It offers the line-drawn space, panoramas and passthrough")
	check(not cards.has("cinema") and not cards.has("magic_cottage") and not cards.has("private_beach"), "It offers no 3D scenes")
	check(not menu._buttons.any(func(item: Dictionary) -> bool: return item.target == menu.DECOR), "No decorating from the viewer")
	check(not menu._buttons.any(func(item: Dictionary) -> bool: return item.target == menu.MODE), "No mode tabs in the viewer's scene menu")
	main.scenery.select("model", "dark")
	check(await _until(func() -> bool: return main.model_background.choice == "dark"), "A plain background can be chosen")
	check(not main.model_viewer_floor_shown(), "Away from its space the floor is not drawn")
	check(main.background.choice == "belfast", "The viewer's choice leaves the global background alone")
	main._navigate_back()
	check(not menu.visible and main.model_viewer_bar.visible, "Closing the scene menu brings the viewer's menu back")
	menu.open("global")
	check(not menu._cards.any(func(card: Dictionary) -> bool: return str(card.id) == "wireframe"), "The line-drawn space is not offered outside the viewer")
	check(not menu._buttons.any(func(item: Dictionary) -> bool: return item.target == menu.MODE + 2), "No tab for the viewer's mode elsewhere")
	menu.dismiss()

	# A tap in empty space hides and shows the menu; the menu key does the same.
	main._toggle_player_menu()
	check(not main.model_viewer_bar.visible and main._active_menu() == null, "The menu key hides the viewer's menu")
	check(viewer.press_space("right_hand") or viewer.ray_provider.call("right_hand") == null, "A press in empty space belongs to the viewer")
	main._model_viewer_release("right_hand")
	if viewer.ray_provider.call("right_hand") != null: check(main.model_viewer_bar.visible, "A tap shows the menu again")
	else: main._toggle_player_menu()

	# B: the menu, then the viewer, back to the file browser.
	main._navigate_back()
	check(viewer.active and not main.model_viewer_bar.visible, "B hides the menu first")
	main._navigate_back()
	check(not viewer.active and main.recent_menu.visible, "Then closes the viewer, back to the file browser")
	check(main._active_background() == main.background, "The global background is back")
	check(main.scene_props == main.scene_decor.props, "Grips take decorating's props again")

	# From My items: kept models, and closing comes back to the decorating page.
	var id: String = main.scene_decor.library.find(path.get_file(), bytes)
	main.scene_decor.library.keep(id)
	main.scenery._command("decor_view", id)
	check(viewer.active and viewer.origin == "decor", "A card on the decorating page opens the viewer")
	viewer.close()
	check(menu.visible and menu.view == "decor", "Closing returns to the decorating page")
	menu.dismiss()
	main.recent_menu.model_file_chosen.emit(path.get_base_dir().path_join("missing.sog"), "missing.sog", 128)
	check(viewer.active and viewer.origin == "library" and not menu.visible, "Gaussian file opens the viewer directly")
	check(viewer.status == "Could not copy file", "Missing Gaussian file reports an error in the viewer")
	viewer.close()
	_finish()

func _finish() -> void:
	print("Model viewer in the app: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)
