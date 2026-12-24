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

class InputHost extends Main:
	var rays := {}
	func _device_ray(hand: String) -> Variant:
		if rays.has(hand): return rays[hand]
		return super(hand)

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
	var main := InputHost.new()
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
	check(menu.text_snapshot().contains(menu.I18n.t("Model viewer")) and not menu.text_snapshot().contains(menu.I18n.t("Global")), "No mode tabs in the viewer's scene menu")
	main.scenery.select("model", "dark")
	check(await _until(func() -> bool: return main.model_background.choice == "dark"), "A plain background can be chosen")
	check(not main.model_viewer_floor_shown(), "Away from its space the floor is not drawn")
	check(main.background.choice == "belfast", "The viewer's choice leaves the global background alone")
	main._navigate_back()
	check(not menu.visible and main.model_viewer_bar.visible, "Closing the scene menu brings the viewer's menu back")
	menu.open("global")
	check(not menu._cards.any(func(card: Dictionary) -> bool: return str(card.id) == "wireframe"), "The line-drawn space is not offered outside the viewer")
	check(not menu.text_snapshot().contains(menu.I18n.t("Model viewer")), "No tab for the viewer's mode elsewhere")
	menu.dismiss()

	# A tap in empty space hides and shows the menu; the menu key does the same.
	main._toggle_player_menu()
	check(not main.model_viewer_bar.visible and main._active_menu() == null, "The menu key hides the viewer's menu")
	check(viewer.press_space("right_hand") or viewer.ray_provider.call("right_hand") == null, "A press in empty space belongs to the viewer")
	main._model_viewer_release("right_hand")
	if viewer.ray_provider.call("right_hand") != null: check(main.model_viewer_bar.visible, "A tap shows the menu again")
	else: main._toggle_player_menu()

	# Bare hands, through the app's own dispatch: the hand set for menus taps for it, either turns the model.
	if main.model_viewer_bar.visible: main._toggle_player_menu()
	var eye: Vector3 = viewer._head().origin
	for hand in ["left_hand", "right_hand"]:
		if not main.hand_pointers.has(hand): main.hand_pointers[hand] = main.HandPointer.new()
		main.hand_pointers[hand].source = "hand"
		main.rays[hand] = [eye, (model_node.global_position - eye).normalized()]
	for hand in ["left_hand", "right_hand"]:
		main._on_pointer_button("trigger_click", hand)
		main._on_pointer_release("trigger_click", hand)
		check(main.model_viewer_bar.visible, "Either hand can tap the model for the menu by default: " + hand)
		main._toggle_player_menu()
	main.controller_bindings.pinch_hand = "right_hand"
	main._on_pointer_button("trigger_click", "left_hand")
	check(viewer.spinning("left_hand"), "The other hand's pinch reaches the viewer too")
	main._on_pointer_release("trigger_click", "left_hand")
	check(not main.model_viewer_bar.visible, "But does not call the menu")
	facing_before = model_node.global_basis
	main._on_pointer_button("trigger_click", "left_hand")
	main.rays.left_hand[1] = (main.rays.left_hand[1] as Vector3).rotated(Vector3.UP, 0.4)
	viewer._spin()
	main._on_pointer_release("trigger_click", "left_hand")
	check(not model_node.global_basis.is_equal_approx(facing_before), "Dragged, it turns the model")
	for hand in ["left_hand", "right_hand"]: main.hand_pointers[hand].source = ""
	main.rays.clear()
	main._toggle_player_menu()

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
	check(menu.visible and not viewer.active, "Gaussian file offers a destination")
	for target in [DecorView.AS_VIEW, DecorView.AS_PROP]:
		check(menu._buttons.any(func(item: Dictionary) -> bool: return item.target == target), "Gaussian destination %d" % target)
	if not preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES:
		check(menu._buttons.any(func(item: Dictionary) -> bool: return item.target == DecorView.AS_SCENE and not item.enabled), "Gaussian scene action is disabled")
		menu._activate(DecorView.AS_SCENE)
		check(menu.visible and menu.modal == "model_file" and not viewer.active, "Stale scene action ignored")
	menu._activate(DecorView.AS_VIEW)
	check(viewer.active and viewer.origin == "library" and not menu.visible, "View opens a Gaussian file")
	check(viewer.status == "Could not copy file", "Missing Gaussian file reports an error in the viewer")
	viewer.close()
	var args := OS.get_cmdline_user_args()
	if not args.is_empty(): await _rig_inputs(main, args[0])
	_finish()

## Exercise the actual trigger, grip and pinch dispatch with a real skinned file.
func _rig_inputs(main: InputHost, path: String) -> void:
	main._open_model_viewer({"uri": path, "title": path.get_file(), "bytes": FileAccess.get_size(path)}, [], "library")
	var viewer = main.model_viewer
	if not await _until(func(): return viewer.joints.available()):
		check(false, "The external rig opens in the app")
		return
	viewer.command("joint_edit", null)
	var model: Node3D = viewer.item().node
	var eye: Vector3 = viewer._head().origin
	var right := "right_hand"
	var left := "left_hand"
	var panel: Node3D = main.model_viewer_bar
	panel.global_position = eye + Vector3(1.2, 0, -1.2)
	var rig: Skeleton3D = model.find_children("*", "Skeleton3D", true, false)[0]
	var joint := -1
	for bone in rig.get_bone_count():
		if rig.get_bone_children(bone).is_empty(): continue
		var direction: Vector3 = (viewer.joints.point_at(bone) - eye).normalized()
		if viewer.joints.hit(eye, direction) == bone:
			joint = bone
			main.rays[right] = [eye, direction]
			if "leg" in str(rig.get_bone_name(bone)).to_lower(): break
	if joint < 0:
		check(false, "The sample has a selectable parent joint")
		return
	var before := rig.get_bone_pose_rotation(joint)
	var child := rig.get_bone_children(joint)[0]
	var child_before := rig.get_bone_global_pose(child).origin
	main._on_controller_button("trigger_click", right)
	check(viewer.editing_drag(right) and viewer.joints.selected == joint, "Controller trigger captures the pointed joint")
	main.rays[right][1] = (main.rays[right][1] as Vector3).rotated(Vector3.UP, 0.24)
	viewer._process(0.016)
	var bent := rig.get_bone_pose_rotation(joint)
	check(bent.angle_to(before) > 0.2 and not rig.get_bone_global_pose(child).origin.is_equal_approx(child_before),
		"Dragging the real sample rotates the selected limb and moves its child")
	var reset: Dictionary = panel._buttons.filter(func(button): return button.target == panel.JOINT_RESET)[0]
	var menu_ray := [eye, (reset.node.global_position - eye).normalized()]
	main.rays[right] = menu_ray
	main._update_menu_pointer(right)
	main._on_controller_release("trigger_click", right)
	check(not viewer.editing_drag() and rig.get_bone_pose_rotation(joint).is_equal_approx(bent), "Releasing a joint over Reset keeps the edit")
	main._on_controller_button("trigger_click", right)
	main._on_controller_release("trigger_click", right)
	check(rig.get_bone_pose_rotation(joint).is_equal_approx(before), "A fresh trigger click on Reset operates the menu")

	var initial := model.global_transform
	var poses := {right: Transform3D(Basis.IDENTITY, initial.origin + Vector3.RIGHT * 0.08),
		left: Transform3D(Basis.IDENTITY, initial.origin + Vector3.LEFT * 0.08)}
	viewer.props.pose_source = func(hand): return poses.get(hand)
	main.rays[right] = [eye, (initial.origin - eye).normalized()]
	main._on_controller_button("grip_click", right)
	poses[right].basis = Basis(Vector3.UP, 0.3)
	viewer.props.follow()
	check(viewer.props.held_by(right) and not model.global_basis.is_equal_approx(initial.basis), "A grip and wrist turn rotate the entire model in edit mode")
	var held_at := model.global_position
	main._process_stick_input(Vector2.ZERO, Vector2(0, 1), 0.1)
	viewer.props.follow()
	check(not model.global_position.is_equal_approx(held_at), "The gripping hand's stick still adjusts the whole model")
	main.rays[left] = menu_ray
	main._on_controller_button("grip_click", left)
	poses[left].origin += Vector3.LEFT * 0.08
	viewer.props.follow()
	check(model.global_basis.get_scale().x > initial.basis.get_scale().x * 1.3, "The second grip can join and resize even over the panel")
	main._on_controller_release("grip_click", left)
	main._on_controller_release("grip_click", right)
	check(not viewer.props.holding() and rig.get_bone_pose_rotation(joint).is_equal_approx(before), "Releasing both grips preserves the joint pose")

	model.global_transform = initial
	viewer._process(0.016)
	main.hand_pointers[right].source = "hand"
	main.rays[right] = [eye, (viewer.joints.point_at(joint) - eye).normalized()]
	var pinch := {"source": "hand", "pressed": true, "tracked": true, "down": true}
	main._dispatch_hand_input({right: pinch})
	main.rays[right][0] += Vector3.UP * 0.12
	viewer._process(0.016)
	check(viewer.editing_drag(right) and main.prop_hands.owned.is_empty() and rig.get_bone_pose_rotation(joint).angle_to(before) > 0.03,
		"A pinch on a marker reaches the editor before whole-prop grabbing")
	main._dispatch_hand_input({right: {"source": "hand", "released": true, "tracked": true}})
	main.rays[right] = [eye, Vector3.FORWARD.rotated(Vector3.UP, 0.9)]
	main._dispatch_hand_input({right: pinch})
	main.rays[right][1] = (main.rays[right][1] as Vector3).rotated(Vector3.RIGHT, 0.25)
	viewer._process(0.016)
	check(viewer.editing_drag(right) and not model.global_basis.y.is_equal_approx(initial.basis.y), "A pinch in empty space tilts the entire model")
	main._cancel_pointer(right)
	check(not viewer.editing_drag(), "Tracking cancellation releases the captured hand")
	viewer.close()

func _finish() -> void:
	print("Model viewer in the app: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)
