extends SceneTree
## End-to-end, without a camera. A scan exists only in the viewer until a
## destination is chosen. Files from the library use the same policy.
const SCENES := preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES
const COMMANDS := ["gaussian_place", "gaussian_enter"] if SCENES else ["gaussian_place"]
const DecorView := preload("res://scripts/scene_import/scene_decor_view.gd")
const Room := preload("res://scripts/co_watch/scene_room.gd")
const Splat := preload("res://scripts/photo_portrait_splat.gd")
var main: Node3D
var viewer: Node3D
var decor: Node
var scenes: Node
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	if not preload("res://tests/test_gaussian_viewer.gd").load_test_renderer():
		quit(1)
		return
	_run.call_deferred()

func check(ok: bool, label: String) -> bool:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAILED: ", label)
	return ok

func _until(test: Callable) -> bool:
	for frame in 600:
		if test.call(): return true
		await process_frame
	return test.call()

func _enabled(menu: Node, target: int) -> bool:
	return menu._buttons.any(func(button: Dictionary) -> bool: return button.target == target and button.enabled)

func _normal(label: String) -> void:
	check(not viewer.active and not viewer.bar.visible and main._active_background() == main.background,
		label + " restores the regular background and hides the viewer")
	check(viewer._photo_cpu_core == null and viewer.props.items.is_empty(), label + " releases the viewer's model")
	check(main.scene_props == decor.props and main.prop_hands.props == decor.props,
		label + " restores decoration controls")

func _placed(data: PackedByteArray, label: String) -> void:
	var ready := await _until(func() -> bool:
		return decor.props.items.size() == 1 and decor.library.placed("dark").size() == 1)
	if not check(ready, label + " puts one model on the dark background and saves the layout"): return
	_normal(label)
	var item: Dictionary = decor.props.items[0]
	check(decor.place == "dark" and decor.decorating and item.node.is_visible_in_tree(), label + " can be moved")
	check(item.kind == "gaussian" and item.get("drawn", 0) * 32 == data.size(), label + " draws all splats")
	check(decor.library.placed("dark")[0].item == item.id and decor.library.items[item.id].kind == "gaussian"
			and decor.library.items[item.id].kept,
		label + " stores a reference to the Gaussian model")
	var source: String = decor.library.source_path(item.id)
	check(FileAccess.get_file_as_bytes(source) == data, label + " keeps the source in My items")
	var shared := Room.gather(main)
	check(not shared.paths.has(source) and not shared.manifest.items.has(item.id)
			and shared.manifest.get("decor", {}).get("rows", []).is_empty(), label + " stays out of shared room files and layouts")

func _furnish(id: String) -> void:
	var place := "scene:" + id
	var previous: Array = decor.library.placed("dark").duplicate(true)
	if not check(previous.size() == 1, "The previous background has its own saved item"): return
	var asset: String = previous[0].item
	for count in [1, 2]:
		if not check(decor.put(asset), "Put a Gaussian decoration in a Gaussian room"): return
		var arrived := await _until(func() -> bool:
			return decor.props.items.size() == count and decor.library.placed(place).size() == count)
		if not check(arrived, "Room placement finishes and persists"): return
	var first: Node3D = decor.props.items[0].node
	var second: Node3D = decor.props.items[1].node
	# Give the two copies distinct local coordinates and persist the drag.
	second.position.x += .35
	decor.props.arranged.emit()
	decor.set_decorating(false)
	await process_frame
	var spot := second.transform
	var local := first.transform
	if preload("res://scripts/model_viewer/gaussian_native.gd").available():
		var model: Dictionary = decor.props.items[0].gaussian.shared_model()
		check(model.cloud == decor.props.items[1].gaussian.shared_model().cloud
			and model.cloud != scenes._gaussian.shared_model().cloud, "Share the two copies, keeping the room separate")
	check(scenes.set_size(1.6), "Resize the furnished scan")
	await process_frame
	await process_frame
	check(decor.props.global_transform.is_equal_approx(scenes.space())
		and first.transform.is_equal_approx(local) and second.transform.is_equal_approx(spot),
		"Room scaling preserves the two local transforms")
	check(decor.library.placed("dark") == previous, "Editing the room leaves the previous background alone")
	check(not Room.room_allowed(main) and not Room.gather(main).manifest.has("scene"),
		"Adding decorations does not expose a Gaussian room to sharing")
	if not check(scenes.exit_scene(), "Leave the furnished scan"): return
	if not check(await _until(func() -> bool: return decor.place == "dark" and decor.props.items.size() == 1),
			"Only the original item returns after leaving the room"): return
	scenes.activate(id)
	if not check(await _until(func() -> bool: return scenes.active_id == id and decor.place == place and decor.props.items.size() == 2),
			"Reopening the scan restores its own two copies"): return
	check(is_equal_approx(scenes.size(), 1.6) and decor.props.items[0].node.transform.is_equal_approx(local)
		and decor.props.items[1].node.transform.is_equal_approx(spot), "Reopen at the edited scale without moving the props")

func _entered(data: PackedByteArray, label: String, walkable: bool = false) -> void:
	var ready := await _until(func() -> bool: return not scenes.active_id.is_empty() and scenes.movable())
	if not check(ready, label + " opens a scene"): return
	_normal(label)
	var id: String = scenes.active_id
	var menu: Node = main.scenery_menu
	menu._scene_stances_open = true
	menu.refresh()
	check(_enabled(menu, menu.SCENE_STANCE - 5) and _enabled(menu, menu.SCENE_STANCE - 6),
		label + " offers flight and a saved entry")
	check(_enabled(menu, menu.SCENE_STANCE - 4) == walkable and scenes.stance() == ("walk" if walkable else "fly"),
		label + " offers and defaults to teleport only when there is a floor")
	menu._scene_stances_open = false
	menu.refresh()
	check(scenes._gaussian != null and scenes._gaussian.is_visible_in_tree() and decor.place == "scene:" + id,
		label + " shows the Gaussian scene")
	check(not Room.room_allowed(main), label + " cannot be shared as a room")
	var source: String = scenes.library.source_path(id)
	check(scenes.library.entries.has(id) and FileAccess.get_file_as_bytes(source) == data,
		label + " keeps the source in My scenes")
	var shared := Room.gather(main)
	check(not shared.paths.has(source) and not shared.manifest.has("scene"), label + " stays out of shared room files")
	check(decor.props.items.is_empty(), label + " excludes decorations from the dark background")
	if walkable:
		await _furnish(id)
		menu.refresh()
	if not check(_enabled(menu, menu.EXIT_SCENE), label + " offers a direct way out"): return
	menu._activate(menu.EXIT_SCENE)
	check(scenes.active_id.is_empty() and scenes.library.entries.has(id) and FileAccess.file_exists(source),
		label + " exits without removing the file")
	check(await _until(func() -> bool: return decor.place == "dark" and decor.props.count("gaussian") == 1),
		label + " restores the previous decoration on leaving")

func _cancel(model: Dictionary) -> void:
	for command in COMMANDS:
		main._toolbox_completed({"generated": model, "title": "Cancelled.splat"})
		await process_frame
		viewer.command(command, null)
		# No frame in between, so even a fast worker cannot have been polled.
		var path: String = viewer._save_path
		check(viewer._photo_save != null and not path.is_empty(), command + " starts writing a private copy")
		viewer.close()
		check(await _until(func() -> bool: return viewer._photo_save == null), command + " finishes cleanup after closing")
		check(not FileAccess.file_exists(path) and decor.library.items.is_empty() and scenes.library.entries.is_empty()
				and scenes.pending_id.is_empty() and scenes.active_id.is_empty(), command + " leaves no file or entry when cancelled")

func _blocked(label: String) -> void:
	check(not viewer.bar._buttons.any(func(b: Dictionary) -> bool: return b.target == viewer.bar.GAUSSIAN_ENTER),
		label + " does not offer a scene action")
	viewer.bar._activate(viewer.bar.GAUSSIAN_ENTER)
	viewer.command("gaussian_enter", null)
	check(viewer.active and viewer._photo_save == null and not decor._entering and scenes.pending_id.is_empty()
		and scenes.active_id.is_empty() and scenes.library.entries.is_empty(), label + " rejects stale scene commands without saving")

func _zoom() -> void:
	var bar: Node3D = viewer.bar
	var model: Node3D = viewer.item().node
	var original := model.global_transform
	var preset: String = viewer.scale_mode
	var previous: int = viewer._shown_count
	model.global_basis = original.basis.scaled(Vector3.ONE * 1.2)
	viewer._process(.014)
	check(viewer.scale_mode.is_empty() and not bar._state.has("shelf"), "Free zoom clears the preset without loading shelf cards")
	var plate: Label3D = bar._splat_readout
	var button := (bar._buttons[0].node as Node).get_instance_id()
	var before := plate.text
	model.global_basis = original.basis.scaled(Vector3.ONE * 1.6)
	viewer._process(.014)
	check(is_instance_valid(plate) and plate == bar._splat_readout and plate.text != before
		and bar._buttons[0].node.get_instance_id() == button, "Continuous zoom updates the measurement in place")
	viewer._shown_count = 321
	viewer._count_at = Time.get_ticks_msec() + 750
	viewer._process(.014)
	check(is_instance_valid(plate) and plate.text.contains("321") and not plate.text.contains("0K /")
		and bar._buttons[0].node.get_instance_id() == button, "A change in the visible count preserves the buttons and small counts")
	var caption: String = bar._splat_line([2.013, 2.619, 2.181], 1.6, 120000, 1179648)
	check(not caption.contains("…") and caption.contains("120K") and caption.contains("1180K")
		and bar.text_width(caption, bar.TEXT_AUX) <= 0.5, "Zoomed SHARP measurements and counts fit before the star")
	var mixed: String = bar._splat_line([.075, .35, 2.181], 1.0, 0, 1179648)
	check(mixed.contains("75 mm") and mixed.contains("35 cm") and mixed.contains("2.18 m"), "Mixed units are explicit")
	model.global_transform = original
	viewer.scale_mode = preset
	viewer._shown_count = previous
	viewer._process(.014)
	bar._activate(bar.SHELF)
	check(bar.view == "shelf" and bar._state.has("shelf") and bar._splat_readout == null, "Shelf requests the cards on demand")
	bar._activate(bar.SHELF_BACK)
	check(bar.view == "bar" and bar._splat_readout != null and _enabled(bar, bar.GAUSSIAN_PLACE)
		and _enabled(bar, bar.GAUSSIAN_ENTER) == SCENES, "Return from the shelf to both available destinations")

func _generated(model: Dictionary, data: PackedByteArray) -> void:
	for command in COMMANDS:
		main._toolbox_completed({"generated": model, "title": "Scan.splat"})
		await process_frame
		if not check(viewer.active and viewer.origin == "toolbox" and viewer.current == "photo_splat"
				and viewer._photo_cpu_core != null, "Toolbox opens its in-memory scan"): return
		check(_enabled(viewer.bar, viewer.bar.GAUSSIAN_PLACE) and _enabled(viewer.bar, viewer.bar.GAUSSIAN_ENTER) == SCENES,
			"Only supported destinations are available before exporting a file")
		if command == "gaussian_place": _zoom()
		if not SCENES: _blocked("Generated scan")
		viewer.command(command, null)
		if command == "gaussian_place": await _placed(data, "Generated decoration")
		else: await _entered(data, "Generated scene")
	check(decor.library.items.size() == 1 and scenes.library.entries.size() == int(SCENES),
		"Only the chosen destinations have a copy")

func _kept(data: PackedByteArray) -> void:
	# This source was never exported. Use the private copy.
	if decor.props.items.size() != 1: return
	var id: String = decor.props.items[0].id
	decor.take_back("all")
	decor.set_decorating(false)
	var actions := [viewer.bar.GAUSSIAN_PLACE]
	if SCENES: actions.append(viewer.bar.GAUSSIAN_ENTER)
	else: check(not decor.enter(id), "A kept scan cannot open as a scene")
	for action in actions:
		main.scenery._command("decor_view", id)
		var ready := await _until(func() -> bool: return viewer.active and _enabled(viewer.bar, action))
		if not check(ready and viewer.current == id, "My items opens the kept scan with destination controls"): return
		if not SCENES: _blocked("Kept scan")
		viewer.bar._activate(action)
		if action == viewer.bar.GAUSSIAN_PLACE: await _placed(data, "Kept decoration")
		else: await _entered(data, "Kept scene")
	check(decor.library.items.size() == 1 and scenes.library.entries.size() == int(SCENES), "Reusing the same scan avoids duplicate entries")

func _file(path: String, data: PackedByteArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(data)
	file.close()
	var menu: Node3D = main.scenery_menu
	var targets := [DecorView.AS_VIEW, DecorView.AS_PROP]
	if SCENES: targets.append(DecorView.AS_SCENE)
	for target in targets:
		if menu.visible: menu.dismiss()
		main._show_full_library()
		main.recent_menu.model_file_chosen.emit(path, path.get_file(), data.size())
		if not check(menu.visible and menu.modal == "model_file" and not viewer.active,
				"A Gaussian file prompts for a destination"): return
		check(_enabled(menu, DecorView.AS_VIEW) and _enabled(menu, DecorView.AS_PROP) and _enabled(menu, DecorView.AS_SCENE) == SCENES,
			"File choices follow scene policy")
		if not SCENES:
			menu._activate(DecorView.AS_SCENE)
			main.scenery._command("model_as_scene", {"uri": path, "title": path.get_file()})
			check(menu.modal == "model_file" and scenes.pending_id.is_empty() and not scenes.library.busy, "Stale scene action ignored")
		menu._activate(target)
		match target:
			DecorView.AS_VIEW:
				var ready := await _until(func() -> bool: return viewer.active and not viewer.item().is_empty())
				if not check(ready, "View opens the file"): return
				check(viewer.item().kind == "gaussian" and viewer.item().splats * 32 == data.size(), "Viewer has the file's splats")
				if not SCENES: _blocked("Gaussian file")
				viewer.close()
				_normal("Closing the file")
				check(main.recent_menu.visible and decor.props.items.is_empty(), "Viewing alone returns to the library without placing")
			DecorView.AS_PROP: await _placed(data, "File decoration")
			DecorView.AS_SCENE: await _entered(data, "File scene")

func _camera_view(path: String) -> void:
	var fixture := preload("res://tests/test_gaussian_viewer.gd").new()
	fixture._camera_fixture(path, "sharp")
	fixture.free()
	var menu: Node3D = main.scenery_menu
	if menu.visible: menu.dismiss()
	main.recent_menu.model_file_chosen.emit(path, path.get_file(), FileAccess.get_size(path))
	menu._activate(DecorView.AS_VIEW)
	var ready := await _until(func() -> bool: return viewer.active and not viewer.item().is_empty())
	if not check(ready, "Open a two-layer camera grid through View model"): return
	var entry: Dictionary = viewer.item()
	var node: Node3D = entry.node
	var eye: Vector3 = viewer._head().origin
	if not check(entry.has("zoom_anchor") and entry.gaussian.global_position.is_equal_approx(eye), "The original camera coincides with the viewer at 1:1"):
		viewer.close()
		return
	var pivot := node.to_global(entry.zoom_anchor)
	var wrists := {"right_hand": pivot + Vector3.RIGHT * .2, "left_hand": pivot - Vector3.RIGHT * .2}
	viewer.props.pose_source = func(hand: String) -> Variant: return Transform3D(Basis.IDENTITY, wrists[hand])
	check(viewer.props.press("left_hand") and viewer.props.press("right_hand"), "Both grips take the camera grid")
	wrists.right_hand += Vector3.RIGHT * .12
	wrists.left_hand -= Vector3.RIGHT * .12
	viewer.props.follow()
	check(is_equal_approx(node.global_basis.get_scale().x, 1.6) and node.to_global(entry.zoom_anchor).is_equal_approx(pivot),
		"1.6x magnifies around the near surface, not the bounding-box centre")
	viewer.props.release("left_hand")
	var mode: String = viewer.props.stick_mode
	viewer.props.stick_mode = "shape"
	viewer.props.sticks(Vector2.ZERO, Vector2.RIGHT, .1)
	viewer.props.follow()
	check(node.global_basis.get_scale().x > 1.6 and node.to_global(entry.zoom_anchor).is_equal_approx(pivot),
		"One-handed enlargement keeps the same foreground pivot")
	viewer.props.stick_mode = mode
	viewer.props.release("right_hand")
	viewer.props.pose_source = Callable()
	var pulled: Transform3D = node.global_transform
	viewer.command("hand", true)
	check(not entry.has("zoom_anchor"), "Hand-size pose does not override physical manipulation")
	viewer.command("hand", false)
	check(node.global_transform.is_equal_approx(pulled) and entry.has("zoom_anchor"), "Put back, it is as it was pulled and keeps its near pivot")
	var whole := {"source_uri": viewer.current, "value": 0.0}
	pivot = node.to_global(entry.zoom_anchor)
	viewer.command("scale_preview", {"source_uri": viewer.current, "value": viewer.Bar.scale_value(1.3)})
	check(is_equal_approx(node.global_basis.get_scale().x, 1.3) and node.to_global(entry.zoom_anchor).is_equal_approx(pivot), "The slider magnifies around the near surface too")
	viewer.command("scale", whole)
	viewer.command("hand", true)
	viewer.command("scale", whole)
	check(is_equal_approx(node.global_basis.get_scale().x, 1.0) and entry.gaussian.global_position.is_equal_approx(eye), "The slider's reset returns from the hand to the source camera")
	viewer.close()
	_normal("Closing the camera grid")

func _run() -> void:
	var directory := ProjectSettings.globalize_path("res://../../build/gaussian-destinations/run-") + str(Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(directory)
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	main = preload("res://scripts/main.gd").new()
	main.settings_path = directory.path_join("settings.cfg")
	config.save(main.settings_path)
	root.add_child(main)
	await process_frame
	viewer = main.model_viewer
	decor = main.scene_decor
	scenes = main.scene_import
	decor.library.directory = directory.path_join("props")
	decor.library.load_catalog()
	scenes.library.directory = directory.path_join("scenes")
	scenes.library.load_catalog()
	var fixture := preload("res://tests/test_tool_scan.gd").new()
	var scanner := preload("res://scripts/toolbox/tool_scan.gd").new()
	scanner.add(fixture._pair(0, false))
	fixture.free()
	var model := scanner.finish(12000)
	if check(not model.is_empty(), "Synthetic stereo pair produces a scan"):
		var data := Splat.encode(model.image, model.points.size(), 1.0)
		await _cancel(model)
		await _generated(model, data)
		await _kept(data)
		decor.take_back("all")
		decor.set_decorating(false)
		# Different bytes so an old copy or scene cannot pass the file checks.
		await _file(directory.path_join("Library.splat"), data.slice(32))
		# A reconstructed floor obeys the same policy as an object scan.
		var floor_fixture := preload("res://tests/test_tool_scan_floor.gd").new()
		var ramp := floor_fixture.scan_model(.12)
		floor_fixture.free()
		if check(not ramp.is_empty(), "Synthetic floor scan completed"):
			main._toolbox_completed({"generated": ramp, "title": "Ramp.splat"})
			await process_frame
			if SCENES:
				viewer.command("gaussian_enter", null)
				await _entered(Splat.encode(ramp.image, ramp.points.size(), 1.0), "Scanned ramp", true)
			else:
				_blocked("Scanned ramp")
				viewer.close()
	await _camera_view(directory.path_join("Portrait.ply"))
	main.queue_free()
	await process_frame
	print("Gaussian destinations: ", checks, " checks, ", failures.size(), " failures")
	quit(0 if failures.is_empty() else 1)
