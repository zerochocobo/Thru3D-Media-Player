extends SceneTree
## The same command from the scene overview and its adjustment page.
## Real scene and background controllers, no XR or platform singleton.
const Scenery := preload("res://scripts/scenery_controller.gd")
const Scenes := preload("res://scripts/scene_import/scene_import_controller.gd")
const Background := preload("res://scripts/app_background.gd")
const Fixture := preload("res://tests/test_scene_import_library.gd")
var checks := 0
var failures := 0
var output := ProjectSettings.globalize_path("res://../../build/toolbox/scene-exit").path_join(str(OS.get_process_id()))

class Page extends Node3D:
	var pages := 0
	var view := "scene"
	func refresh() -> void: pass
	func show_added_scene(reveal: bool = true) -> void:
		view = "scene"
		if not reveal: pages += 1

class Locks extends RefCounted:
	func beach_locked() -> bool: return false

class App extends Node3D:
	var settings := ConfigFile.new()
	var settings_path := ""
	var xr_origin := Node3D.new()
	var xr_camera := Node3D.new()
	var video := Fixture.Video.new()
	var display := Fixture.Display.new()
	var screen_edit_lock := Locks.new()
	var photo_active := false
	var temporary_passthrough := false
	var low_end_gpu := false
	var room_scene_changing := false
	var room_scene_locked := false
	var background := Background.new()
	var scenery := Scenery.new()
	var scene_import := Scenes.new()
	var page := Page.new()
	var photo_menu := Node3D.new()
	func setup(path: String) -> void:
		settings_path = path.path_join("settings.cfg")
		if FileAccess.file_exists(settings_path): settings.load(settings_path)
		background.choice = str(settings.get_value("appearance", "background", "passthrough"))
		xr_origin.add_child(xr_camera)
		xr_camera.position.y = 1.47
		photo_menu.visible = false
		for node in [xr_origin, video, photo_menu, page, background, scenery, scene_import]: add_child(node)
		scenery.app = self
		scenery.menu = page
		scenery._targets = {"global": background}
		scenery.library.directory = path.path_join("panoramas")
		scenery.add_child(scenery.library)
		scenery.library.load_catalog()
		scene_import.library.directory = path.path_join("scenes")
		scene_import.setup(self)
	func _update_background() -> void: scene_import.present(background.choice == "dark")
	func _library_settings() -> Dictionary: return {}
	func room_scene_allows() -> bool: return not room_scene_locked or room_scene_changing

var app: App
var scenes: Scenes
var scenery: Scenery

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(description)

func _wait() -> void:
	var deadline := Time.get_ticks_msec() + 6000
	await process_frame
	while scenes.library.busy or not scenes.pending_id.is_empty() or scenery.global_background_pending():
		if Time.get_ticks_msec() > deadline:
			_check(false, "Timed out waiting for the active scene or background")
			return
		await process_frame

func _new_session() -> void:
	if is_instance_valid(app): app.free()
	app = App.new()
	root.add_child(app)
	app.setup(output)
	scenes = app.scene_import
	scenery = app.scenery
	await _wait()

func _model(name: String, size: float) -> String:
	var path := output.path_join(name)
	var fixture := preload("res://tests/test_scene_import_library.gd").new()
	fixture._glb(path, size)
	fixture.free()
	scenery._command("model_as_scene", {"uri": path, "title": name})
	await _wait()
	return scenes.active_id

func _exit_scene() -> void:
	scenery._command("scene_exit", null)
	await _wait()

func _panorama() -> String:
	var id := "7".repeat(64)
	var image := Image.create(512, 256, false, Image.FORMAT_RGB8)
	image.fill(Color.CORNFLOWER_BLUE)
	var path := scenery.library.image_path(id)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(image.save_png_to_buffer())
	file.close()
	scenery.library.assets[id] = {"title": "Sea", "orientation": 1, "created": 0,
		"sha256": FileAccess.get_sha256(path), "bytes": FileAccess.get_size(path)}
	scenery.select("global", id)
	await _wait()
	return id

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	await _new_session()
	var a := await _model("First.glb", 2)
	_check(not a.is_empty() and scenes.movable() and app.background.choice == "dark", "A local model opens over dark")
	scenes.set_interaction("watch")
	scenes.home()
	_check(scenes.active_id == a and app.background.choice == "dark", "Stopping flight and going home keep the scene")
	app.photo_active = true
	var missing := "a".repeat(64)
	scenery.library.assets[missing] = {"title":"Missing", "orientation":1}
	scenery.select("global", missing)
	await _wait()
	_check(scenes.active_id == a and scenes.movable(), "Failed photo background selection keeps the imported room")
	scenery.library.assets.erase(missing)
	app.photo_active = false
	app.page.view = "adjust"
	app.room_scene_locked = true
	await _exit_scene()
	_check(scenes.active_id == a and app.page.pages == 0 and scenery.snapshot("global").scene_locked, "A locked room refuses exit")
	app.room_scene_changing = true
	await _exit_scene()
	_check(scenes.active_id == a, "Room transitions cannot use the local exit shortcut")
	app.room_scene_locked = false
	app.room_scene_changing = false
	await _exit_scene()
	_check(scenes.active_id.is_empty() and app.background.choice == "passthrough" and app.page.view == "scene" and app.page.pages == 1, "Exit once to the previous environment and update the page")
	_check(scenes.library.entries.has(a) and FileAccess.file_exists(scenes.library.source_path(a)), "Keep the file and its card")
	await _exit_scene()
	_check(app.background.choice == "passthrough" and app.page.pages == 1, "Duplicate exit is harmless")
	scenes.activate(a)
	await _wait()
	var b := await _model("Second.glb", 3)
	_check(b != a and not b.is_empty(), "Another scene replaces the first")
	await _exit_scene()
	_check(scenes.active_id == a and scenes.movable() and scenes.library.entries.size() == 2, "Restore just the previous imported scene")
	await _exit_scene()
	_check(scenes.active_id.is_empty() and app.background.choice == "dark", "No bouncing between the two scenes")
	var sea := await _panorama()
	_check(app.background.choice == "custom" and scenery.global_background_id() == sea, "Fixture panorama selected by library ID")
	scenes.activate(b)
	await _wait()
	await _exit_scene()
	_check(app.background.choice == "custom" and scenery.global_background_id() == sea, "Return to the specific panorama")
	# A pending scene must not replace the last successful return address.
	scenes.activate(a)
	await _wait()
	var broken := output.path_join("broken.glb")
	var partial := FileAccess.open(broken, FileAccess.WRITE)
	partial.store_8(7)
	partial.close()
	scenes.add(broken, "broken.glb")
	await _wait()
	_check(scenes.active_id == a and not scenes.error.is_empty(), "A failed import leaves the current scene intact")
	await _exit_scene()
	_check(scenery.global_background_id() == sea, "A failed replacement preserves the original return destination")
	scenes.activate(a)
	await _wait()
	DirAccess.remove_absolute(scenery.library.image_path(sea))
	await _exit_scene()
	_check(scenes.active_id.is_empty() and app.background.choice == "dark", "Missing panorama falls back to dark")
	scenery.select("global", "passthrough")
	scenes.activate(a)
	await _wait()
	_check(scenes.active_id == a and app.background.choice == "dark", "A queued background cannot replace a newer scene selection")
	scenes.deactivate()
	scenes.activate(a)
	await _wait()
	scenes.activate(b)
	await _wait()
	scenes.remove([a])
	await _exit_scene()
	_check(scenes.active_id.is_empty() and app.background.choice == "dark" and scenes.library.entries.has(b), "A deleted return scene cannot be reopened")
	scenes.activate(b)
	await _wait()
	scenery.select("global", "passthrough")
	await _wait()
	_check(scenes.active_id.is_empty() and app.background.choice == "passthrough", "An explicit background change still wins")
	scenes.activate(b)
	await _wait()
	await _new_session()
	_check(scenes.active_id == b, "Restore the active scene on restart")
	await _exit_scene()
	_check(scenes.active_id.is_empty() and app.background.choice == "dark", "The return location does not survive restart")
	app.free()
	print("Scene exit: ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
