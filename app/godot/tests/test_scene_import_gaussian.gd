extends SceneTree
## Synthetic, metric camera-space scene through the real picker, scene library
## and loader. Re-use the player stand-in used for GLB scene regression tests.
const Fixture := preload("res://tests/test_scene_import_library.gd")
const Controller := preload("res://scripts/scene_import/scene_import_controller.gd")
const Library := preload("res://scripts/scene_import/scene_import_library.gd")
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
var output := ProjectSettings.globalize_path("res://../../build/toolbox/scene-import")
var failures := 0
var checks := 0

class Picker extends RefCounted:
	signal scene_file_imported(id: int, payload: String)
	var path := ""
	func import_scene_file(_uri: String, _title: String) -> int:
		scene_file_imported.emit.call_deferred(23, JSON.stringify({"state": "ready", "path": path, "bytes": FileAccess.get_size(path)}))
		return 23

func _initialize() -> void:
	if not preload("res://tests/test_gaussian_viewer.gd").load_test_renderer():
		quit(1)
		return
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _wall(path: String, x_offset := 0.0) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	# 3 x 2 m panel. Red at the top, blue below, +Z forward in a SPLAT.
	for row in range(-10, 11):
		for col in range(-15, 16):
			for v: float in [col * .10 + x_offset, row * .10, 2.0, .08, .08, .08]:
				file.store_float(v)
			file.store_buffer(PackedByteArray([230 if row < 0 else 20, 15, 20 if row < 0 else 230, 255, 255, 128, 128, 128]))

func _wait(controller: Controller) -> void:
	var deadline := Time.get_ticks_msec() + 8000
	while controller.library.busy or not controller.pending_id.is_empty():
		if Time.get_ticks_msec() > deadline:
			_check(false, "Scene import timed out")
			return
		await process_frame

func _player(store: String) -> Fixture.App:
	var app := Fixture.App.new()
	app.settings_path = store.path_join("settings.cfg")
	app.settings.load(app.settings_path)
	root.add_child(app)
	app.xr_origin.position = Vector3(4, .2, -1)
	app.xr_camera.transform = Transform3D(Basis(Vector3.UP, .83), Vector3(.2, 1.33, -.7))
	var controller := Controller.new()
	controller.library.directory = store
	app.scene_import = controller
	app.add_child(controller)
	if app.settings.has_section_key("scene_import", "active"): app.background.choice = "dark"
	controller.setup(app)
	return app

func _card(c: Controller) -> void:
	if DisplayServer.get_name() == "headless": return
	var deadline := Time.get_ticks_msec() + 5000
	while c._shots == 0 and Time.get_ticks_msec() < deadline: await process_frame
	var card := c.thumbnail(c.active_id)
	_check(card != null, "A Gaussian scene has a thumbnail after the initial depth sort")
	if card:
		var image := card.get_image()
		var above := image.get_pixel(192, 75)
		var below := image.get_pixel(192, 145)
		_check(above.r > .60 and above.b < .35 and below.b > .60 and below.r < .35, "Card sees the actual scene, upright at eye height")

func _disabled(store: String, path: String) -> void:
	# Simulate an upgrade with a saved entry, private source and scene active on exit.
	var hash := FileAccess.get_sha256(path)
	var id := hash.left(32)
	var file := id + ".splat"
	var entry := {"file": file, "name": "Wall.splat", "title": "Wall", "entry_grounded": true,
		"bytes": FileAccess.get_size(path), "entry": [1,0,0,0,1,0,0,0,1,4,1.6,-3], "summary": {"high": {"splats": 651}}}
	var sources := store.path_join("sources")
	DirAccess.make_dir_recursive_absolute(sources)
	var original := sources.path_join(file)
	DirAccess.copy_absolute(path, original)
	var settings := ConfigFile.new()
	settings.set_value("scene_import", "active", id)
	settings.save(store.path_join("settings.cfg"))
	var catalog := store.path_join("library.json")
	var index := FileAccess.open(catalog, FileAccess.WRITE)
	index.store_string(JSON.stringify({"version": 1, "entries": {id: entry}}))
	index.close()
	var app := _player(store)
	var c := app.scene_import as Controller
	await process_frame
	await _wait(c)
	_check(c.active_id.is_empty() and not c.is_gaussian() and c.library.rows().is_empty(), "No automatic restoration or visible card")
	_check(c.library.catalog_entries().has(id) and not c.library.entries.has(id), "A hidden scene is retained for collection references")
	var collection := preload("res://scripts/scene_collection.gd").new()
	collection.restore({"favorites": ["scene:" + id], "tags": {"tag": {"name": "Indoor", "members": ["scene:" + id]}}})
	collection.persist = func(): return true
	collection.sync_scenes(c.library.catalog_entries())
	_check(collection.favorites == ["scene:" + id] and collection.tags.tag.members == ["scene:" + id], "Keep favorites and tags for hidden scenes")
	_check(not c.library.add(path, "Wall.splat") and c.library.error == "Unsupported scene format", "Refuse a picked scan")
	c.library._finish({"state": "ready", "path": path, "bytes": FileAccess.get_size(path)})
	_check(c.library.entries.is_empty() and c.library.error == "Unsupported scene format" and FileAccess.file_exists(path),
		"Refuse a stale completed import without deleting the old file")
	_check(not c.library.adopt(path, "Wall.splat", "generated") and FileAccess.get_sha256(path) == hash, "Refuse adoption without moving the source")
	c.library.visit(id, entry, original)
	c.library.visit("bad", entry, original)
	c.activate(id)
	c.remove([id])
	_check(c.library.visiting.is_empty() and c.active_id.is_empty() and c.pending_id.is_empty(), "Stale commands cannot visit or start a hidden scene")
	_check(Loader.new().load_scene(original, "high").get("error") == "Unsupported scene format", "Direct scene loading is blocked")
	var mesh := store.path_join("Box.glb")
	var fixture := Fixture.new()
	fixture._glb(mesh, 2.0)
	fixture.free()
	c.add(mesh, "Box.glb")
	await _wait(c)
	_check(not c.active_id.is_empty() and c.library.rows().size() == 1 and not c.is_gaussian(), "A regular scene can still be added and opened")
	var saved: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(catalog))
	var old: Dictionary = saved.entries.get(id, {})
	_check(saved.entries.size() == 2 and old.get("entry_grounded", false) and old.entry[9] == 4 and old.summary.high.splats == 651
		and FileAccess.get_sha256(original) == hash, "Saving an ordinary model preserves the previous scan, entry and summary")
	app.free()

func _small_scan(store: String) -> void:
	# A centred object seen from the inside still has points directly ahead.
	# Reopen an existing card that was hidden while scene entry was disabled.
	var sources := store.path_join("sources")
	DirAccess.make_dir_recursive_absolute(sources)
	var temp := sources.path_join("object.splat")
	var data := FileAccess.open(temp, FileAccess.WRITE)
	for x in [-.09, .09]:
		for y in [-.12, .12]:
			for z in [-.14, .14]:
				for value: float in [x, y, z, .06, .06, .06]:
					data.store_float(value)
				data.store_buffer(PackedByteArray([20, 190, 40, 255, 255, 128, 128, 128]))
	data.close()
	var id := FileAccess.get_sha256(temp).left(32)
	var file := id + ".splat"
	var source := sources.path_join(file)
	_check(DirAccess.rename_absolute(temp, source) == OK, "Fixture has a private scene source")
	var lib := Library.new()
	lib.directory = store
	lib.entries[id] = {"name": "Small.splat", "title": "Small", "file": file, "added": 3,
		"bytes": FileAccess.get_size(source), "summary": {"high": {"splats": 8, "floor_spawn": false}}}
	_check(lib.save_catalog(), "Write the original object catalog")
	var thumb := lib.thumbnail_path(id)
	DirAccess.make_dir_recursive_absolute(thumb.get_base_dir())
	var placeholder := Image.create(12, 12, false, Image.FORMAT_RGB8)
	_check(placeholder.save_jpg(thumb) == OK, "Start with an old thumbnail")
	lib.free()
	var config := ConfigFile.new()
	config.set_value("scene_import", "active", id)
	config.save(store.path_join("settings.cfg"))
	var app := _player(store)
	var c := app.scene_import as Controller
	await process_frame
	await _wait(c)
	_check(c.is_gaussian() and c.active_id == id and c.library.entries.size() == 1, "Reopen the previously hidden card")
	if not c.is_gaussian():
		app.free()
		return
	var rows: Array = c.library.rows()
	_check(rows[0].summary.high.get("outside_spawn", false) and c._spawn.origin.is_equal_approx(Vector3(0, 0, .49))
		and not c.can_walk(), "Small centred scans start in front of the object")
	var collection := preload("res://scripts/scene_collection.gd").new()
	collection.restore({"favorites": ["scene:" + id], "tags": {"tag": {"name": "Home", "members": ["scene:" + id]}}})
	collection.persist = func(): return true
	collection.sync_scenes(c.library.catalog_entries())
	_check(collection.favorites == ["scene:" + id] and collection.tags.tag.members == ["scene:" + id],
		"Reactivated scene keeps its existing favorite and tag")
	if DisplayServer.get_name() != "headless":
		var deadline := Time.get_ticks_msec() + 8000
		while c._shots == 0 and Time.get_ticks_msec() < deadline: await process_frame
		_check(c._shots == 1 and c.thumbnail(id).get_width() > 12, "Replace the old interior view once")
	var chosen := Transform3D(Basis(Vector3.UP, -.2), Vector3(.08, .04, .62))
	_check(c.library.set_entry(id, chosen), "Save a personal entry")
	app.free()
	await process_frame
	app = _player(store)
	c = app.scene_import as Controller
	await process_frame
	await _wait(c)
	_check(c.is_gaussian() and c._spawn.is_equal_approx(chosen) and c._shots == 0,
		"Saved entries override framing and do not replace the card")
	app.free()
	await process_frame

func _other_formats(c: Controller, dir: String) -> void:
	var writer := preload("res://tests/test_gaussian_viewer.gd").new()
	for ext in ["ply", "sog", "spz"]:
		var file: String = dir.path_join("fixture." + ext)
		match ext:
			"ply": writer._camera_fixture(file, "sharp")
			"sog": _check(writer._sog_fixture(file), "Create SOG scene")
			"spz": writer._spz_fixture(file, 4)
		c.add(file, file.get_file(), FileAccess.get_size(file))
		await _wait(c)
		var expected := FileAccess.get_sha256(file).left(32)
		_check(c.is_gaussian() and c.active_id == expected and c.movable(), "Enter " + ext + " through My scenes")
		if c.is_gaussian():
			_check(c.diagnostic().splats == (512 if ext == "ply" else 2), "Report source point count for " + ext)
			if ext == "ply": _check(c._spawn.origin.is_zero_approx(), "Keep the camera origin in a two-layer PLY")
			c.deactivate()
			c.remove([expected])
			await process_frame
		_check(FileAccess.file_exists(file) and not c.is_gaussian(), "Exit without editing the " + ext + " source")
	writer.free()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var store := output.path_join("library-%d" % OS.get_process_id())
	var path := output.path_join("scan-%d.splat" % OS.get_process_id())
	for extension in ["splat", "SPZ", "ply", "sog"]:
		var uri: String = "file:///x." + extension + "?download"
		_check(Library.is_gaussian("room", uri) and Library.supported("room." + extension) == Library.GAUSSIAN_SCENES
			and Library.supported("room", uri) == Library.GAUSSIAN_SCENES, "Recognise " + extension + " independently of scene support")
		if not Library.GAUSSIAN_SCENES:
			_check(not Library.supported("alternate.glb", uri), "A different display name cannot enable " + extension)
	_check(not Library.is_gaussian("room.glb") and not Library.supported("room.bin"), "Mesh and unsupported types stay distinct")
	_wall(path)
	if not Library.GAUSSIAN_SCENES:
		await _disabled(store, path)
		print("Gaussian scene disabled: ", checks, " checks, ", failures, " failures")
		quit(0 if failures == 0 else 1)
		return
	var bytes := FileAccess.get_size(path)
	var app := _player(store)
	var c := app.scene_import as Controller
	_check(not c.library.add(path, "Scan.splat", 129 * 1024 * 1024) and c.library.error == "Model file too large", "Refuse oversized Gaussian files before copying")
	c.add("file:///" + path.trim_prefix("/"), "Scan.splat", bytes)
	await _wait(c)
	_check(c.is_gaussian() and app.shown and c.movable(), "The copied scan is active (%s, %s)" % [c.error, c.library.error])
	if not c.is_gaussian():
		app.free()
		quit(1)
		return
	var id := c.active_id
	var report := c.diagnostic()
	var state := c.snapshot()
	_check(report.source == "gaussian" and report.drawn == 651 and state.rows[0].summary.high.splats == 651, "Persist Gaussian count and diagnostics")
	_check(state.gaussian and state.movement == "fly" and state.floor_ready and c.motion._task < 0 and not c.motion.prepared, "Start flying without looking for a mesh floor")
	_check(c._root.global_transform.is_equal_approx(app.xr_camera.global_transform), "Align the capture origin with the eyes and face the original direction")
	var test_point: Vector3 = c._gaussian.global_transform * Vector3(0, -1, 2)
	_check(test_point.is_equal_approx(app.xr_camera.global_transform * Vector3(0, 1, -2)), "Preserve camera axes and metric positions")
	_check(c._gaussian._pending.is_empty() and c._screen_task < 0 and not c.screen_pinned(), "Release decoded buffers and skip the wall probe")
	await _card(c)
	if not OS.get_environment("THRU_GAUSSIAN_EXTENSION").is_empty():
		_check(c._gaussian.shared_model().get("resident") == 651, "The real scene retains the native cloud")
		if DisplayServer.get_name() != "headless":
			_check(c._gaussian.drawn_count() > 0, "Current eyes receive a visible native order")
	c.set_stance("walk")
	_check(c.motion.mode == "fly" and not c.pointer_press("left", Vector3.ZERO, Vector3.DOWN) and c.motion.ray_hit(Vector3.ZERO, Vector3.DOWN).is_empty(), "Never teleport to splats")
	var start := c._root.global_transform
	c.poll_sticks(Vector2(0, 1), Vector2.ZERO, .2)
	c.poll_sticks(Vector2.ZERO, Vector2.ZERO, .1)
	c.poll_sticks(Vector2.RIGHT, Vector2.ZERO, .1)
	var eye := app.xr_camera.global_position
	var local_eye := c._root.to_local(eye)
	_check(local_eye.z < -.3 and absf(local_eye.y) < .0001 and not start.basis.is_equal_approx(c._root.global_basis), "Fly and turn around the eye without falling")
	_check(c.set_size(2) and c._root.to_local(eye).is_equal_approx(local_eye), "Resizing keeps this eye position")
	_check(c.set_interaction("watch") and c.motion.mode == "fixed" and c.set_interaction("move") and c.motion.mode == "fly", "Resume flight after watching")
	c.home()
	_check(c._root.to_local(eye).is_zero_approx() and is_equal_approx(c.size(), 2), "Home returns to the original eye at the new scale")
	c.poll_sticks(Vector2(0, 1), Vector2.ZERO, .2)
	c.poll_sticks(Vector2.ZERO, Vector2.ZERO, .1)
	c.poll_sticks(Vector2.LEFT, Vector2.ZERO, .1)
	var moved := c._root.global_transform
	_check(c.set_entry(), "Keep the current eye as the new entry point")
	c.set_play_dim(.35)
	app.video.playing = true
	for step in 12: c._process(.11)
	_check(is_equal_approx(c._gaussian._brightness, .35) and not c._lamp.visible, "Dim the raster without sampling the film for lights")
	app.video.playing = false
	c.present(false)
	_check(not c.movable() and not c._root.visible and not c.poll_sticks(Vector2.UP, Vector2.ZERO, .2), "Suspend while hidden")
	c.present(true)
	app.free()
	await process_frame
	app = _player(store)
	c = app.scene_import as Controller
	await process_frame
	await _wait(c)
	_check(c.active_id == id and c.is_gaussian() and c._root.global_transform.is_equal_approx(moved), "Restoring the library keeps entry eye, heading and scale")
	c.add(path, "Scan.splat", bytes)
	await _wait(c)
	_check(c.library.entries.size() == 1 and c.error == "Already in My scenes", "Same content is not duplicated")
	_wall(path, 80.0)
	var picker := Picker.new()
	picker.path = store.path_join("sources/android.splat")
	DirAccess.copy_absolute(path, picker.path)
	c.library.platform = picker
	c.add("content://fixture/file/5", "Scan.splat", bytes)
	await _wait(c)
	c.library.platform = null
	_check(c.active_id == FileAccess.get_sha256(path).left(32), "Use the Android private copy's full content hash")
	_check(c.library.entries.size() == 2 and c.active_id != id, "Scans with the same name and length can contain different data")
	_check(c._spawn.origin.x > 79 and c._spawn.origin.z > -2, "An off-axis cloud opens in view")
	var duplicate := output.path_join("enter-%d.splat" % OS.get_process_id())
	_wall(duplicate)
	_check(c.library.adopt(duplicate, "Copy.splat", "", FileAccess.get_sha256(duplicate)), "Adopt an existing private copy")
	await _wait(c)
	_check(c.active_id == id and c.library.entries.size() == 2, "Adoption deduplicates against normal file imports")
	c.deactivate()
	await process_frame
	_check(not c.movable() and not c.is_gaussian() and c.motion.mode == "fixed" and c._root == null, "Exit releases motion and visual")
	c.remove(c.library.entries.keys())
	_check(c.library.entries.is_empty(), "Remove imported scans without touching the original")
	await _other_formats(c, store)
	app.free()
	await _small_scan(store.path_join("reopen"))
	var broken := FileAccess.open(path, FileAccess.WRITE)
	broken.store_8(42)
	broken.close()
	_check(Loader.new().load_scene(path, "high").has("error"), "A malformed file cannot create a scene")
	print("Gaussian scenes: ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
