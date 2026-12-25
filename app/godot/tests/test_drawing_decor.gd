extends "res://tests/test_scene_decor.gd"
## Exercise generated GLBs, the asynchronous first placement and the per-copy actions.
const Menu := preload("res://scripts/scenery_menu.gd")
const View := preload("res://scripts/scene_import/scene_decor_view.gd")
const Scenery := preload("res://scripts/scenery_controller.gd")

class DrawingApp extends FakeApp:
	var scene_decor: Node
	var room_scene_locked := false
	var photo_active := false
	var opened := ""
	func room_scene_allows() -> bool: return not room_scene_locked
	func _open_toolbox(kind: String) -> void: opened = kind

class Shelf extends Library:
	var fail_write := false
	func save_catalog() -> bool: return false if fail_write else super.save_catalog()

var results := []
var imported := []

func _light(path: String, name: String) -> void:
	var scene := Node3D.new()
	var box := MeshInstance3D.new()
	box.name = name
	var light := StandardMaterial3D.new()
	light.emission_enabled = true
	light.emission = Color.CYAN
	var mesh := BoxMesh.new()
	mesh.material = light
	mesh.size = Vector3(.2, .1, .05)
	box.mesh = mesh
	scene.add_child(box)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	_check(doc.append_from_scene(scene, state) == OK and doc.write_to_filesystem(state, path) == OK, "Export a drawing")
	scene.free()
	# Signed as the toolbox signs its own: only drawings keep plain materials (scene_import_loader.gd).
	var bytes := FileAccess.get_file_as_bytes(path)
	var stated := bytes.slice(20, 20 + bytes.decode_u32(12)).get_string_from_utf8()
	var engine := str(JSON.parse_string(stated).asset.generator)
	var signed := stated.replace(engine, "Thru3D Drawing 2".rpad(engine.length())).to_utf8_buffer()
	_check(signed.size() == bytes.decode_u32(12), "The signature keeps the file's layout")
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes.slice(0, 20) + signed + bytes.slice(20 + signed.size()))
	file.close()

func _button(menu: Menu, target: int) -> Dictionary:
	for button in menu._buttons:
		if button.target == target: return button
	return {}

func _tap(menu: Menu, target: int) -> void:
	var node: Variant = _button(menu, target).get("node")
	_check(is_instance_valid(node), "Visible button %d" % target)
	if node == null: return
	var ray: Vector3 = node.global_position.normalized()
	_check(menu.ray_hit(Vector3.ZERO, ray).get("target") == target, "A ray can reach %d" % target)
	menu.press_pointer("right_hand", Vector3.ZERO, ray, true)
	menu.release_pointer("right_hand", Vector3.ZERO, ray, true)
	menu.update_pointer("right_hand", Vector3.ZERO, ray, false)

func _menu_actions(app: DrawingApp, decor: Decor, id: String) -> void:
	var menu := Menu.new()
	var controller := Scenery.new()
	controller.app = app
	controller.menu = menu
	controller.add_child(controller.library)
	controller.library.directory = output.path_join("backdrops")
	menu.library = controller.library
	menu.scene_decor = decor
	menu.command.connect(controller._command)
	menu.state_provider = func(_mode): return {"scene_decor": decor.snapshot(), "choice": app.background.choice,
		"scene_locked": app.room_scene_locked, "scene_import": {"rows": [], "active": "", "pending": ""}}
	app.add_child(controller)
	app.add_child(menu)
	menu.position = Vector3(0, 0, -2.2)
	menu.open("global")
	_tap(menu, Menu.DRAWING)
	_check(app.opened == "doodle", "Scene page calls the same toolbox entry")
	_tap(menu, Menu.DECOR)
	var index := menu._cards.find_custom(func(row): return row.id == id)
	_tap(menu, View.LOCATES + index)
	_check(menu.modal == "drawing" and menu.drawing_compass.has("distance"), "Open locator without placing another copy")
	var first: Node3D = decor.props.items[0].node
	var second: Node3D = decor.props.items[1].node
	var before := first.transform
	var other := second.transform
	menu.choices.changed.emit("drawing_instance", second.get_instance_id())
	_tap(menu, View.DRAWING_MOVE)
	_check(menu.modal == "drawing_move" and second.transform == other, "Moving needs confirmation")
	_tap(menu, Menu.CONFIRM)
	_check(first.transform == before and second.transform != other and second.basis == other.basis, "Bring just one copy forward without resizing it")
	menu.open("global")
	_tap(menu, Menu.DECOR)
	_tap(menu, View.LOCATES + index)
	menu.choices.changed.emit("drawing_instance", second.get_instance_id())
	_tap(menu, View.DRAWING_TAKE)
	_check(decor.props.items.size() == 1 and first.transform == before and decor.library.placed(decor.place).size() == 1, "Put away just that copy")
	app.background.choice = "private_beach"
	decor.present(false, false)
	menu.open("global")
	app.opened = ""
	_tap(menu, Menu.DRAWING)
	_check(not decor.available() and app.opened == "doodle", "Drawing remains available where decoration is restricted")
	app.room_scene_locked = true
	menu.refresh()
	_check(not _button(menu, Menu.DRAWING).enabled, "Room locks take precedence")
	app.room_scene_locked = false
	menu.free()
	controller.free()

func _failed_imports(path: String) -> void:
	var shelf := Shelf.new()
	shelf.directory = output.path_join("isolated")
	DirAccess.make_dir_recursive_absolute(shelf._sources())
	var staged := shelf._sources().path_join("drawing-temp.glb")
	var broken := FileAccess.open(staged, FileAccess.WRITE)
	broken.store_buffer(PackedByteArray([1, 2, 3]))
	broken.close()
	_check(shelf.adopt_generated_glb(staged, "bad") == "" and shelf.items.is_empty() and not FileAccess.file_exists(staged), "A damaged file stays out of the library")
	shelf.fail_write = true
	DirAccess.copy_absolute(path, staged)
	_check(shelf.adopt_generated_glb(staged, "failed") == "" and shelf.items.is_empty() and DirAccess.get_files_at(shelf._sources()).is_empty(), "Failed catalog write rolls back the staged source")
	shelf.fail_write = false
	for index in Library.MAX_ITEMS: shelf.items[str(index)] = {"file": str(index) + ".glb"}
	DirAccess.copy_absolute(path, staged)
	_check(shelf.adopt_generated_glb(staged, "full") == "" and shelf.error == "My items is full" and shelf.items.size() == Library.MAX_ITEMS
		and not FileAccess.file_exists(staged) and FileAccess.file_exists(path), "A full library preserves the public file")
	shelf.free()

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/doodle-decor/case-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var app := DrawingApp.new()
	app.add_child(app.xr_origin)
	app.add_child(app.xr_camera)
	root.add_child(app)
	app.xr_camera.global_position = Vector3(0, 1.5, 0)
	app.scene_import = FakeScenes.new()
	var decor := Decor.new()
	var shelf := Shelf.new()
	decor.library.free()
	decor.library = shelf
	shelf.directory = output.path_join("library")
	decor.props.cache_dir = output.path_join("cache")
	app.scene_decor = decor
	app.add_child(decor)
	decor.setup(app)
	decor.placement_finished.connect(func(id, ok, message): results.append([id, ok, message]))
	shelf.added.connect(func(id, _new): imported.append(id))
	decor.present(false, false)
	DirAccess.make_dir_recursive_absolute(shelf._sources())
	var copy := shelf._sources().path_join("drawing-new.glb")
	var public := output.path_join("public.glb")
	_light(public, "LightA")
	_failed_imports(public)
	_check(shelf.adopt_generated_glb(public, "test") == "" and FileAccess.file_exists(public), "Never consume a public copy")
	DirAccess.copy_absolute(public, copy)
	var id := shelf.adopt_generated_glb(copy, "test")
	_check(not id.is_empty() and imported.is_empty() and decor._queue.is_empty() and shelf.rows()[0].drawing, "A kept drawing never auto-places")
	if id.is_empty(): return _finish()
	_check(shelf.adopt_generated_glb(shelf.source_path(id), "again") == id and FileAccess.file_exists(shelf.source_path(id)), "An already registered file is never consumed")
	DirAccess.copy_absolute(public, copy)
	_check(shelf.adopt_generated_glb(copy, "test") == id and not FileAccess.file_exists(copy), "Identical drawing reuses source")
	_light(copy, "LightB")
	_check(FileAccess.get_size(copy) == FileAccess.get_size(public), "Same size fixture")
	var other := shelf.adopt_generated_glb(copy, "test")
	_check(not other.is_empty() and other != id and shelf.find("test.glb", FileAccess.get_size(public)).is_empty(), "Same name and size can contain different art")
	var local := Transform3D(Basis(Vector3.UP, .8).scaled(Vector3.ONE * .4), Vector3(1, 2, -3))
	_check(not decor.put_at("dark", id, local.scaled(Vector3(1, 2, 1))) and not decor.put_at("dark", id, Transform3D(Basis.IDENTITY, Vector3.INF)),
		"Reject skewed and nonfinite poses before queueing")
	_check(not decor.put_at("passthrough", id, local) and results.is_empty(), "Wrong place is rejected before queueing")
	_check(decor.put_at("dark", id, local) and not decor.put_at("dark", id, local), "Only one completion request at a time")
	await _settle(decor)
	_check(results == [[id, true, ""]] and decor.error.is_empty() and not decor.decorating and not decor.props.selected.is_empty(), "Created and selected, without starting interaction")
	if decor.props.items.is_empty(): return _finish()
	var item: Dictionary = decor.props.items[0]
	_check(item.node.transform.is_equal_approx(local) and shelf.placed("dark").size() == 1, "Exact pose saved")
	_check(decor.put_at("dark", id, local), "Resubmit identical saved drawing")
	await _settle(decor)
	_check(results.size() == 2 and results.pop_back()[1] and decor.props.items.size() == 1 and shelf.placed("dark").size() == 1, "Identical placement selects the saved instance")
	var light: Dictionary = item.get("drawing_lights", {})
	_check(not light.is_empty(), "The glowing surface is local to this copy")
	if not light.is_empty():
		var source: BaseMaterial3D = light.keys()[0]
		var strength := source.emission_energy_multiplier
		decor.props.set_dim(.25)
		_check(is_equal_approx(light[source].emission_energy_multiplier, strength * .25) and source.emission_energy_multiplier == strength, "Dimming leaves cached emission intact")
		decor.props.set_dim(1.0)
		_check(light[source].emission_energy_multiplier == strength, "Restoring light uses the original factor")
	var instance: int = item.node.get_instance_id()
	var at := decor.locate_drawing(instance)
	_check(at.yaw > 0 and at.pitch > 0 and is_equal_approx(at.distance, Vector3(1,.5,-3).length()) and item.node.transform == local, "Locate reports a direction without moving anything")
	shelf.fail_write = true
	_check(not decor.change_drawing(instance, false) and not decor.change_drawing(instance, true) and item.node.transform == local and shelf.placed("dark").size() == 1, "Failed writes roll back move and put away")
	_check(decor.put_at("dark", id, local.translated(Vector3.UP)), "Try placing while the disk is full")
	await _settle(decor)
	_check(results.size() == 2 and not results.back()[1] and decor.props.items.size() == 1 and shelf.placed("dark").size() == 1 and decor.props.selected == item, "No ghost on a failed save")
	shelf.fail_write = false
	decor.props.limit_override = decor.props.limits(decor.tier()).duplicate()
	decor.props.limit_override.count = 1
	_check(decor.put_at("dark", other, local), "A full room still answers")
	await _settle(decor)
	_check(results.size() == 3 and not results.back()[1] and shelf.items.has(other) and decor.notice.is_empty(), "Budget rejection keeps the model and uses toolbox feedback")
	decor.props.limit_override = {}
	_check(decor.put_at("dark", other, local), "Begin a load")
	decor._read_next()
	app.room_scene_locked = true
	await _settle(decor)
	_check(results.size() == 4 and not results.back()[1] and decor.props.items.size() == 1, "Lock during load rejects once")
	app.room_scene_locked = false
	_check(decor.put_at("dark", other, local), "Queue before switching scene")
	decor.present(false, true)
	_check(results.size() == 5 and not results.back()[1] and shelf.placed("passthrough").is_empty(), "Changing places cancels a pending placement")
	_check(decor.put_at("passthrough", other, local), "Begin before hiding the scene")
	decor._read_next()
	decor.present(true, false)
	decor.present(false, true)
	await _settle(decor)
	_check(results.size() == 6 and not results.back()[1] and decor.props.items.is_empty(), "Hiding during load cancels once, with no later resurrection")
	shelf.load_catalog()
	decor.present(false, false)
	await _settle(decor)
	_check(shelf.items[id].drawing and decor.props.items.size() == 1 and decor.props.items[0].node.transform.is_equal_approx(local) and results.size() == 6, "Restoring a drawing is silent and preserves its pose")
	_check(decor.put_at("dark", id, local.translated(Vector3.LEFT)), "Another copy can stand elsewhere")
	await _settle(decor)
	if decor.props.items.size() == 2: _menu_actions(app, decor, id)
	else: _check(false, "Second copy placed")
	app.free()
	await process_frame
	_finish()
