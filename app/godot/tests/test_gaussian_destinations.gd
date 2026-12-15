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

func _initialize() -> void: _run.call_deferred()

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

func _generated(model: Dictionary, data: PackedByteArray) -> void:
	for command in COMMANDS:
		main._toolbox_completed({"generated": model, "title": "Scan.splat"})
		await process_frame
		if not check(viewer.active and viewer.origin == "toolbox" and viewer.current == "photo_splat"
				and viewer._photo_cpu_core != null, "Toolbox opens its in-memory scan"): return
		check(_enabled(viewer.bar, viewer.bar.GAUSSIAN_PLACE) and _enabled(viewer.bar, viewer.bar.GAUSSIAN_ENTER) == SCENES,
			"Only supported destinations are available before exporting a file")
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
	main.queue_free()
	await process_frame
	print("Gaussian destinations: ", checks, " checks, ", failures.size(), " failures")
	quit(0 if failures.is_empty() else 1)
