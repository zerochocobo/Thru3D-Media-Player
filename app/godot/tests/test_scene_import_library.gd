extends SceneTree
## The viewer's scene library and the controller that shows one scene over the dark background,
## against a stand-in for the player (no headset, no plugin).
const Library := preload("res://scripts/scene_import/scene_import_library.gd")
const XrFloor := preload("res://scripts/xr_floor.gd")
const Surface := preload("res://scripts/scene_import/scene_surface.gd")
const Controller := preload("res://scripts/scene_import/scene_import_controller.gd")
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/scene-import/library")

class Background extends Node:
	var choice := "cinema"

class Scenery extends Node:
	var host: Node
	func select(mode: String, id: String) -> void:
		host.background.choice = id
		if mode == "global" and host.scene_import: host.scene_import.background_selected()
		host._update_background()

class Flat extends Node3D:
	var size := Vector2(4.0, 2.25)

class Film extends "res://scripts/environments/cinema_film_light.gd":
	var tint := Color(0.8, 0.4, 0.2)
	var asynchronous := false
	var calls := 0
	func fast_eye_active(_video: Node) -> bool: return asynchronous
	func update(_delta: float, _video: Node, _active: bool, _fraction: float) -> bool:
		calls += 1
		colors.fill(tint)
		return true

class Video extends Node3D:
	var geometry := 0
	var flat_pose := Transform3D(Basis.IDENTITY, Vector3(0, 1.5, -3))
	var screen_rotation := 0.0
	var screen_distance := 3.0
	var local_uri := "film.mp4"
	var _flat := Flat.new()
	var _binding := {"layer": false}
	var playing := false
	var placed := 0
	func _init() -> void: add_child(_flat)
	func has_active_presentation() -> bool: return playing
	func set_flat_world_pose(pose: Transform3D) -> void:
		flat_pose = global_transform.affine_inverse() * pose
		placed += 1

class Display extends RefCounted:
	var environment := Environment.new()

class App extends Node3D:
	var video := Video.new()
	var screen_style := preload("res://scripts/screen_style.gd").new()
	var display := Display.new()
	var photo_active := false
	var settings := ConfigFile.new()
	var settings_path := ""
	var background := Background.new()
	var scenery := Scenery.new()
	var xr_origin := Node3D.new()
	var xr_camera := Node3D.new()
	var low_end_gpu := false
	var modern_gpu := true
	var scene_import: Node
	var portrait_screen := {"active": false}
	var updates := 0
	var shown := false
	var recentred := 0
	func _init() -> void:
		scenery.host = self
		for node in [background, scenery, xr_origin, video]: add_child(node)
		xr_origin.add_child(xr_camera)
	func _place_screen(recenter: bool = false) -> void:
		if recenter: recentred += 1
	func _update_background() -> void:
		updates += 1
		if scene_import: shown = scene_import.present(background.choice == "dark")

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _clear(directory: String) -> void:
	if not DirAccess.dir_exists_absolute(directory): return
	for sub in DirAccess.get_directories_at(directory): _clear(directory.path_join(sub))
	for file in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)

func _glb(path: String, size: float) -> void:
	var scene := Node3D.new()
	var floor := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(size, 1, size)
	floor.mesh = mesh
	floor.name = "Floor"
	floor.position = Vector3(0, -.5, 0)
	scene.add_child(floor)
	floor.owner = scene
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	document.append_from_scene(scene, state)
	document.write_to_filesystem(state, path)
	scene.free()

func _settle(library: Node) -> void:
	while library.busy: await process_frame

func _wait_for_light(controller: Node) -> void:
	var deadline := Time.get_ticks_msec() + 180000
	while controller._light_thread and Time.get_ticks_msec() < deadline:
		await create_timer(0.02).timeout

func _copies(book: Node) -> int:
	# The staged PC project stores owned source files flat beside the catalogue.
	return Array(DirAccess.get_files_at(ProjectSettings.globalize_path(book._sources()))).filter(func(file): return file.ends_with(".glb")).size()

func _run() -> void:
	_clear(output)
	DirAccess.make_dir_recursive_absolute(output)
	var first := output.path_join("Plaza.glb")
	var second := output.path_join("Hall.glb")
	_glb(first, 20.0)
	_glb(second, 30.0)
	var home := output.path_join("store")

	var library := Library.new()
	library.directory = home
	root.add_child(library)
	library.load_catalog()
	_check(library.entries.is_empty(), "A new library starts empty")
	_check(not library.add(output.path_join("notes.txt"), "notes.txt") and library.error == "Unsupported scene format", "Other file types are refused")
	_check(library.add(first, "Plaza.glb") and library.busy, "A scene file starts copying")
	await _settle(library)
	_check(library.entries.size() == 1 and library.rows()[0].title == "Plaza" and FileAccess.file_exists(library.source_path(str(library.rows()[0].id))), "The copy is kept and listed under its name")
	library.add(first, "Plaza again.glb")
	await _settle(library)
	_check(library.entries.size() == 1 and _copies(library) == 1, "The same file again adds nothing")
	library.add(second, "Hall.glb")
	await _settle(library)
	_check(library.entries.size() == 2, "A second scene is added")
	var reopened := Library.new()
	reopened.directory = home
	root.add_child(reopened)
	reopened.load_catalog()
	_check(reopened.entries.size() == 2, "The catalog survives a restart")
	reopened.queue_free()
	var plaza := ""
	var hall := ""
	for row in library.rows():
		if row.title == "Plaza": plaza = str(row.id)
		else: hall = str(row.id)
	library.queue_free()
	await process_frame

	var app := App.new()
	app.settings_path = output.path_join("settings.cfg")
	root.add_child(app)
	var controller := Controller.new()
	controller.library.directory = home
	app.scene_import = controller
	app.add_child(controller)
	controller.setup(app)
	_check(controller._film.fast_layer and controller._film.eye_buffer_interval_ms == 1000,
		"Modern GPU sampling is enabled but a viewport copy still costs at most one update per second")
	_check(controller.library.entries.size() == 2 and controller.active_id.is_empty(), "The controller opens the same library with nothing active")
	controller.activate(plaza)
	_check(controller.pending_id == plaza and app.background.choice == "dark", "Using a scene switches to the dark background and starts loading")
	while not controller.pending_id.is_empty(): await process_frame
	var shown := app.find_child("Floor", true, false) as MeshInstance3D
	_check(controller.active_id == plaza and app.shown and shown != null and shown.is_visible_in_tree(), "The loaded scene is shown")
	_check(app.settings.get_value("scene_import", "active", "") == plaza, "The choice is remembered")
	var report: Dictionary = controller.diagnostic()
	_check(report.get("id") == plaza.left(8) and report.get("origin") == "own" and report.get("format") == "glb" and report.get("shown") == true
		and report.get("visible") == true and int(report.get("drawable", 0)) > 0 and report.get("bounds_m") is Array and report.has("head_inside")
		and not JSON.stringify(report).contains("Plaza"), "The diagnostic report says how the scene shows, without its title (%s)" % report)
	_check(controller._view_due_ms > 0, "A look at how the scene shows is logged a few seconds after entering it")
	# First time in, the screen comes up ahead of the entry point at the usual distance, still following.
	while controller._screen_task >= 0: await process_frame
	var ahead: Vector3 = controller._root.global_transform.affine_inverse() * (app.video.global_transform * app.video.flat_pose).origin - controller._spawn.origin
	_check(not controller.screen_pinned() and not controller.snapshot().screen_pinned and controller.library.screen_pin(plaza) == null
		and not controller.library.entries[plaza].has("screen") and is_equal_approx(Vector2(ahead.x, ahead.z).length(), 3.0)
		and ahead.dot(-controller._spawn.basis.z) > 2.9, "A scene entered the first time puts the screen ahead of the entry point without pinning it (%s)" % ahead)
	# The head is never tracked here; on a headset the entry place is let go of once it is.
	controller._follow_place = null
	app.video.set_flat_world_pose(Transform3D(Basis.IDENTITY, Vector3(0, 1.5, -3)))
	app.video.placed = 0
	_check(int(controller.library.entries[plaza].summary.get("high", {}).get("triangles", 0)) == 12, "The scene's cost is recorded for its card")
	_check(controller.library.rename(plaza, "  Town square ") and controller.snapshot().rows.any(func(row): return row.id == plaza and row.title == "Town square") and not controller.library.rename(plaza, " "),
		"A scene takes a new name, and never an empty one")
	if DisplayServer.get_name() != "headless":
		for frame in 8: await process_frame
		_check(FileAccess.file_exists(controller.library.thumbnail_path(plaza)) and controller.thumbnail(plaza) != null and controller.snapshot().rows.any(func(row): return row.id == plaza and row.thumb),
			"The first showing leaves a picture for the scene's card")
	var state: Dictionary = controller.snapshot()
	_check(state.active == plaza and state.rows.size() == 2 and not state.busy, "The menu state reports the scene in use")
	_check(app.display.environment.ambient_light_source == Environment.AMBIENT_SOURCE_COLOR and is_equal_approx(app.display.environment.ambient_light_energy, Controller.AMBIENT),
		"A glTF scene on show is given ambient light")
	var surface: ShaderMaterial = controller._surfaces[0] if not controller._surfaces.is_empty() else null
	_check(surface != null and controller._studio == (Surface.OBJECT if controller._layout.source == "outside" else Surface.ROOM)
		and is_equal_approx((surface.get_shader_parameter("level") as Vector4).z, 1.0), "Its surfaces stand in the studio light, a room's or an object's as it is looked at")
	await process_frame
	_check(is_equal_approx(Surface._scene_turn, controller._root.global_basis.get_euler().y), "The studio is turned with the scene")
	controller._film.queue_free()
	var film := Film.new()
	controller._film = film
	controller.add_child(controller._film)
	await process_frame
	_check(not controller._lamp.visible, "No screen light while nothing plays")
	app.video.playing = true
	controller._process(1. / 72.)
	_check(film.enabled and controller._thrown.r > 0.0 and controller._thrown.r < 0.1,
		"The sparse viewport fallback smooths the reflected light")
	film.asynchronous = true
	controller._process(1. / 72.)
	_check(controller._thrown.is_equal_approx(film.tint), "An asynchronous eye-buffer cut needs no second fade")
	film.asynchronous = false
	app.video._binding.layer = true
	film.tint = Color(0.6, 0.4, 0.1)
	controller._process(1. / 72.)
	_check(controller._thrown.is_equal_approx(film.tint), "The layer and the imported scene change colour together")
	for frame in 40: await process_frame
	_check(not app.screen_style.lit("video"), "The imported room reflects the film with ordinary glow off")
	_check(controller._lamp.visible and controller._lamp.light_color.r > controller._lamp.light_color.b
		and controller._lamp.global_position.distance_to(Vector3(0, 1.5, -3)) < 0.3 and (-controller._lamp.global_transform.basis.z).dot(Vector3(0, 0, 1)) > 0.9,
		"A playing picture lights the scene from the screen, in the picture's colour")
	var level: float = controller.screen_light
	for step in 4: controller.cycle_screen_light()
	_check(is_equal_approx(controller.screen_light, level) and controller.snapshot().has("screen_light"), "The screen light level cycles through its four settings")
	while controller.screen_light > 0.0: controller.cycle_screen_light()
	var stopped := film.calls
	controller._process(1. / 72.)
	await process_frame
	_check(not film.enabled and film.calls == stopped and controller._thrown == Color.BLACK,
		"Disabling the reflection stops sampling and clears the previous film")
	_check(not controller._lamp.visible and app.settings.get_value("scene_import", "screen_light", 1.0) == 0.0, "Turned off, the screen throws no light, and the choice is kept")
	while not is_equal_approx(controller.screen_light, 0.7): controller.cycle_screen_light()
	controller._process(1. / 72.)
	_check(film.enabled and controller._lamp.visible, "Re-enabling the light samples the current picture immediately")
	controller.present(false)
	_check(not shown.is_visible_in_tree() and not controller._lamp.visible and not film.enabled and app.display.environment.ambient_light_source != Environment.AMBIENT_SOURCE_COLOR,
		"Hidden, the scene takes its light and ambient with it")
	controller.present(true)
	_check(app.video.placed == 0, "Not pinned, the ordinary screen is left where it is")
	app.video.playing = false

	# Moving through the scene uses the built-in scenes' gestures; the scene slides around the viewer.
	var home_at := shown.global_position
	var floor_top := home_at.y + 0.5
	_check(controller.movable() and controller.interaction == "watch" and not controller.poll_sticks(Vector2(0, 1), Vector2.ZERO, 0.2)
		and shown.global_position.is_equal_approx(home_at), "A scene starts with the viewer in place")
	controller.set_stance("walk")
	_check(controller.interaction == "move" and controller.motion.mode == "walk" and not controller.snapshot().floor_ready, "Choosing to walk starts movement, and the floor is looked for")
	while not controller.motion.prepared: await process_frame
	var hand_at := Vector3(0.2, 1.2, 0)
	var aim := Vector3(0, -0.2, -1).normalized()
	var landing: Dictionary = controller.motion.ray_hit(hand_at, aim)
	_check(landing.get("kind") == "floor" and landing.valid and landing.position.z < -2.0 and absf(landing.position.y - floor_top) < 0.01, "An arc from the hand finds the floor ahead")
	_check(not controller.motion.ray_hit(Vector3(30, 1.2, 0), aim).get("valid", true), "Where there is no floor there is nowhere to land")
	_check(controller.pointer_press("right_hand", hand_at, aim) and not controller.pointer_press("left_hand", hand_at, aim), "One hand aims at a time")
	controller.update_pointer("right_hand", hand_at, aim)
	_check(controller.motion._visuals.right_hand.root.visible and controller.motion._visuals.right_hand.ring.visible, "The arc and its landing ring show while aiming")
	controller.pointer_release("right_hand", hand_at, aim, true)
	_check(shown.global_position.is_equal_approx(home_at - landing.position)
		and not controller.motion._visuals.right_hand.root.visible, "Letting go lands there: the chosen spot comes under the viewer's feet")
	var landed_at := shown.global_position
	controller.pointer_press("right_hand", Vector3(30, 1.2, 0), aim)
	controller.pointer_release("right_hand", Vector3(30, 1.2, 0), aim, true)
	_check(shown.global_position.is_equal_approx(landed_at), "A landing that is not valid goes nowhere")
	controller.poll_sticks(Vector2(0, 1), Vector2(1, 0), 0.1)
	_check(absf(absf(shown.global_rotation.y) - PI / 6.0) < 0.01 and absf(shown.global_position.y - landed_at.y) < 0.001, "A flick turns the viewer one step, and walking never drifts on the stick")
	controller.poll_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	controller.poll_sticks(Vector2.ZERO, Vector2(0, -1), 0.1)
	_check(absf(absf(wrapf(shown.global_rotation.y, -PI, PI)) - 5.0 * PI / 6.0) < 0.01, "Pulling back turns the viewer round")
	controller.home()
	_check(shown.global_position.is_equal_approx(home_at) and is_zero_approx(shown.global_rotation.y), "Return to start puts the viewer back where the scene placed them")
	controller.set_stance("fly")
	controller.poll_sticks(Vector2(0, 1), Vector2.ZERO, 0.25)
	_check(controller.motion.mode == "fly" and shown.global_position.z > home_at.z + 0.4 and is_equal_approx(shown.global_position.y, home_at.y), "Flying, a stick carries the viewer along the line of sight")
	var flown_to := shown.global_position
	controller.poll_sticks(Vector2(1, 0.9), Vector2.ZERO, 0.25)
	_check(shown.global_position.z > flown_to.z + 0.3 and is_zero_approx(shown.global_rotation.y), "A thumb rolling sideways mid-flight does not turn")
	controller.poll_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	flown_to = shown.global_position
	controller.poll_sticks(Vector2(1, 0), Vector2.ZERO, 0.1)
	flown_to = shown.global_position
	controller.poll_sticks(Vector2(1, 0.9), Vector2.ZERO, 0.25)
	_check(absf(absf(shown.global_rotation.y) - PI / 6.0) < 0.01 and shown.global_position.is_equal_approx(flown_to), "Flying, a sideways flick turns one step and goes nowhere")
	controller.poll_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	controller.poll_sticks(Vector2(0, -1), Vector2.ZERO, 0.25)
	_check(shown.global_position.distance_to(flown_to) > 0.3 and absf(absf(shown.global_rotation.y) - PI / 6.0) < 0.01, "Pulling back flies backwards rather than turning round")
	_check(not controller.pointer_press("right_hand", hand_at, aim), "Flying has no landing arc")
	controller.set_stance("stand")
	_check(controller.interaction == "watch" and controller.motion.mode == "fixed" and controller.stance() == "stand", "Choosing a posture stays in place again")
	_check(controller.set_interaction("move") and controller.motion.mode == "fly" and controller.set_interaction("watch") and controller.interaction == "watch", "Free movement resumes the way of moving last used")
	controller.home()

	# Standing, sitting and lying are eye heights: the scene is raised by what the real head is above them.
	var stood: float = shown.global_position.y
	controller.set_stance("sit")
	_check(controller.stance() == "sit" and absf(shown.global_position.y - stood - 0.5) < 0.001, "Sitting brings the eyes down to sitting height (%s)" % (shown.global_position.y - stood))
	app.xr_camera.position.y = 1.2
	controller.set_stance("stand")
	_check(absf(shown.global_position.y - stood + 0.4) < 0.001, "A viewer who is really seated stands at standing height in the scene")
	controller.set_body_height(180.0)
	_check(absf(shown.global_position.y - stood + 0.5) < 0.001 and app.settings.get_value("scene_import", "body_height", 0.0) == 180.0, "A taller body height stands taller, and is kept")
	controller.set_body_height(170.0)
	var standing_at: Vector3 = shown.global_position
	controller.set_stance("recline")
	_check(controller.stance() == "recline" and shown.global_position.is_equal_approx(standing_at + Vector3.UP * .8), "Reclining changes only eye height at the chosen landing")
	_check(controller.set_entry() and controller.library.entry_pose(plaza) == 3, "Recline has a new entry index")
	controller.set_stance("sit")
	controller.home()
	_check(controller.stance() == "recline" and is_equal_approx(controller.eye_height(), .8), "Reclined entries restore their eye height")
	controller.set_stance("lie")
	_check(absf(shown.global_position.y - stood - 0.8) < 0.001, "Lying down brings the eyes near the floor")
	_check(controller.set_entry() and controller.library.entry_pose(plaza) == 2, "The entry point keeps the posture it was set with")
	controller.set_stance("walk")
	controller.set_stance("stand")
	controller.home()
	_check(controller.stance() == "lie" and absf(shown.global_position.y - stood - 0.8) < 0.001, "Return to start comes back to the entry point as it was set (%s)" % (shown.global_position.y - stood))
	controller.library.entries[plaza].erase("entry")
	controller.library.save_catalog()
	app.xr_camera.position.y = 0.0
	controller.home()
	_check(controller.stance() == "stand" and absf(shown.global_position.y - stood) < 0.001, "Without a saved entry point a scene is entered standing")
	# A runtime without a floor keeps the head near its origin; the eyes still go to standing height.
	XrFloor.floorless = true
	app.xr_camera.position.y = 0.15
	controller.home()
	_check(absf(shown.global_position.y - stood + 1.45) < 0.001, "Without a tracking floor the eyes stand at standing height above the scene (%s)" % (shown.global_position.y - stood))
	XrFloor.floorless = false
	app.xr_camera.position.y = 0.0
	controller.home()
	# The scene dims while a film plays and comes back when it stops.
	controller.set_play_dim(0.25)
	app.video.playing = true
	for frame in 2000:
		if is_equal_approx(controller._dimmed, 0.25): break
		await process_frame
	_check(is_equal_approx(app.display.environment.ambient_light_energy, Controller.AMBIENT * 0.25) and controller.snapshot().play_dim == 0.25
		and app.settings.get_value("scene_import", "play_dim", 1.0) == 0.25, "A playing film brings the scene down to the brightness chosen for it")
	_check(is_equal_approx((controller._surfaces[0].get_shader_parameter("level") as Vector4).z, 0.25), "Its surfaces dim with it")
	app.video.playing = false
	for frame in 2000:
		if is_equal_approx(controller._dimmed, 1.0): break
		await process_frame
	_check(is_equal_approx(app.display.environment.ambient_light_energy, Controller.AMBIENT), "With the film stopped the scene is back at its own brightness")
	controller.set_play_dim(1.0)
	# A scene that came without a sky can have a panorama put behind it.
	_check(controller.panorama() == null and not controller.snapshot().own_sky and controller.snapshot().backdrop == "", "A scene without a sky starts on the plain dark background")
	controller.set_backdrop("morning")
	for frame in 600:
		if not controller._panorama.loading: break
		await process_frame
	_check(controller.panorama() != null and controller.library.backdrop(plaza) == "morning" and controller.snapshot().backdrop == "morning", "A built-in panorama goes behind the scene and is kept with it")
	controller.present(false)
	_check(controller.panorama() == null, "Hidden, the scene's panorama is not offered")
	controller.present(true)
	controller.set_backdrop("0123456789abcdef")
	_check(controller.panorama() == null, "A panorama that is no longer there leaves the dark background")
	controller.set_backdrop("")
	_check(controller.panorama() == null and not controller.library.entries[plaza].has("backdrop"), "Choosing none takes the panorama away again")
	_check(controller.snapshot().daylight and controller.backdrop() != null and controller.sky() != null, "A scene whose light was worked out stands in daylight")
	_check(controller.snapshot().lighting == "day" and controller.snapshot().light_percent == 100, "Existing scenes keep daylight at full brightness")
	_check(controller.library.direction(plaza) == "auto" and not controller.library.set_direction(plaza, "unknown"), "Direction defaults to automatic and only accepts the five bearings")
	controller.set_lighting("moon", 75)
	var tint: Vector3 = controller.backdrop().get_shader_parameter("tint")
	_check(tint.z > tint.x and tint.z < 1.0 and tint == controller.sky().sky_material.get_shader_parameter("tint"), "Moonlight tints both skies")
	controller.set_lighting("off", 75)
	_check(controller.sky() == null and controller.backdrop() == null and controller.snapshot().light_percent == 75, "Off keeps the level for later")
	controller.set_lighting("warm", 150)
	_check(controller.backdrop().get_shader_parameter("tint").x > 1.0, "Warm light can go above daylight's red")
	controller.set_lighting("wrong", 800)
	_check(controller.snapshot().lighting == "warm" and controller.snapshot().light_percent == 150, "Invalid lighting cannot replace a choice")
	controller.set_backdrop("dark")
	_check(controller.backdrop() == null and controller.sky() == null and controller.library.backdrop(plaza) == "dark", "Unless the viewer wants it dark outside")
	controller.set_backdrop("")
	_check(controller.backdrop() != null, "Choosing none brings the day back")
	_check(Controller.Unity.sky_backdrop(null) == null, "A scene without its own sky needs no backdrop for it")
	var sky := Sky.new()
	sky.sky_material = ShaderMaterial.new()
	(sky.sky_material as ShaderMaterial).set_shader_parameter("rotation", 0.5)
	var twin: ShaderMaterial = Controller.Unity.sky_backdrop(sky)
	_check(twin != null and twin.shader.get_mode() == Shader.MODE_SPATIAL and is_equal_approx(twin.get_shader_parameter("rotation"), 0.5), "A scene's own sky has a twin for when menus sit on layers")

	# The viewer can fix the screen in the scene: it stays there while they move, and stands on its bottom edge.
	var video: Video = app.video
	var room: Node3D = controller._root
	_check(not controller.screen_pinned() and not controller.snapshot().screen_pinned, "The screen follows the viewer until it is pinned")
	video.set_flat_world_pose(Transform3D(Basis(Vector3.UP, 0.4), Vector3(1.0, 1.6, -2.5)))
	var bottom := Vector3(1.0, 1.6 - video._flat.size.y * 0.5, -2.5)
	_check(controller.set_screen_pinned(true) and controller.screen_pinned() and controller.snapshot().screen_pinned
		and controller.library.entries[plaza].screen_pinned == true and controller.library.entries[plaza].screen.size() == 7, "Pinning keeps the switch and the place with the scene")
	room.global_position += Vector3(2.0, 0.0, -1.0)
	await process_frame
	var screen: Transform3D = video.global_transform * video.flat_pose
	_check(screen.origin.is_equal_approx(Vector3(3.0, 1.6, -3.5)) and is_equal_approx(screen.basis.get_euler().y, 0.4), "Moving through the scene leaves the screen in its place there (%s)" % screen.origin)
	video._flat.size *= 2.0
	await process_frame
	screen = video.global_transform * video.flat_pose
	_check((screen.origin - screen.basis.y * video._flat.size.y * 0.5).is_equal_approx(bottom + Vector3(2.0, 0.0, -1.0)), "A bigger screen grows up from where its bottom edge stood")
	video.set_flat_world_pose(Transform3D.IDENTITY)
	await process_frame
	_check((video.global_transform * video.flat_pose).origin.is_equal_approx(screen.origin), "Something else moving the screen is undone")
	# A cut-out person (Alpha) is not the movie screen: the viewer moves it freely, and the screen
	# goes back to its pin when the person ends.
	app.portrait_screen.active = true
	var person := Transform3D(Basis.IDENTITY, Vector3(0.0, 1.5, -1.2))
	video.set_flat_world_pose(person)
	await process_frame
	_check(not controller.screen_pinned() and (video.global_transform * video.flat_pose).is_equal_approx(person), "A cut-out person stays where the viewer put it in a pinned scene")
	app.portrait_screen.active = false
	await process_frame
	_check(controller.screen_pinned() and (video.global_transform * video.flat_pose).origin.is_equal_approx(screen.origin), "The screen returns to its pin after the person")
	controller.set_direction("front")
	controller.set_direction("left")
	await _wait_for_light(controller)
	_check(controller._bearing == "left" and controller.library.direction(plaza) == "left" and not controller.snapshot().turning, "Only the last of two quick changes is applied and kept")
	controller.set_direction("auto")
	_check(controller._bearing == "auto" and controller._light_thread == null, "The original automatic answer is always ready")
	controller.set_direction("left")
	await _wait_for_light(controller)
	_check(controller._bearing == "left" and controller.library.direction(plaza) == "left", "Keep a direction for this scene")

	var kept := Library.new()
	kept.directory = home
	kept.load_catalog()
	_check(kept.lighting(plaza) == "warm" and kept.light_percent(plaza) == 150, "A scene keeps its own lighting across a restart")
	_check(kept.direction(plaza) == "left" and kept.direction(hall) == "auto", "The bearing survives reopening and does not affect another scene")
	var pin: Variant = kept.screen_pin(plaza)
	_check(pin is Transform3D and (pin as Transform3D).is_equal_approx(controller._pin), "The pinned place is read back after a restart")
	kept.free()
	_check(controller.set_screen_pinned(false) and not controller.screen_pinned() and controller.library.entries[plaza].screen_pinned == false
		and controller.library.entries[plaza].has("screen") and controller.library.screen_pin(plaza) == null, "Unpinning turns the switch off and keeps the last place")
	video._flat.size /= 2.0
	room.global_position -= Vector3(2.0, 0.0, -1.0)

	# Picking a file that is already here goes to that scene instead of copying it again.
	controller.add(second, "Hall.glb", FileAccess.get_size(second))
	_check(not controller.library.busy and controller.pending_id == hall and controller.error == "Already in My scenes" and _copies(controller.library) == 2,
		"A file already in the library is recognised before anything is copied")
	while not controller.pending_id.is_empty(): await process_frame
	await process_frame
	# A new file shows as a card at once, and is used as soon as it is in.
	var third := output.path_join("Yard.glb")
	_glb(third, 12.0)
	controller.add(third, "Yard.glb", FileAccess.get_size(third))
	var arriving: Dictionary = controller.snapshot()
	_check(arriving.busy and arriving.pending == Controller.ADDING and arriving.stage == "Copying file" and arriving.rows.any(func(row): return row.id == Controller.ADDING and row.title == "Yard"),
		"A picked file has a card while it is still being copied")
	await _settle(controller.library)
	var yard := ""
	for row in controller.library.rows():
		if row.title == "Yard": yard = str(row.id)
	_check(not yard.is_empty() and ((controller.pending_id == yard and not controller.snapshot().stage.is_empty()) or controller.active_id == yard), "A copied file reports its loading stage or is already on show")
	while not controller.pending_id.is_empty(): await process_frame
	_check(controller.active_id == yard, "and is on show when that finishes")
	controller.remove([yard])
	await process_frame
	# The last scene left the screen far off; a scene whose screen follows the viewer brings it in front again.
	video.set_flat_world_pose(Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 40)))
	controller.activate(plaza)
	while not controller.pending_id.is_empty(): await process_frame
	while controller._screen_task >= 0: await process_frame
	shown = app.find_child("Floor", true, false) as MeshInstance3D
	var in_scene: Vector3 = controller._root.global_transform.affine_inverse() * (video.global_transform * video.flat_pose).origin - controller._spawn.origin
	_check(not controller.screen_pinned() and controller.library.screen_pin(plaza) == null and is_equal_approx(Vector2(in_scene.x, in_scene.z).length(), 3.0)
		and in_scene.dot(-controller._spawn.basis.z) > 2.9, "Back in a scene whose screen follows the viewer, it comes up ahead of the entry point, still following (%s)" % in_scene)
	# The head is tracked only now: the scene rises to the posture's height, and that screen with it.
	var rise_from: Vector3 = (video.global_transform * video.flat_pose).origin - controller._root.global_position
	app.xr_camera.position.y = 1.7
	controller._settle()
	_check(controller._calibrated and controller._follow_place == null
		and ((video.global_transform * video.flat_pose).origin - controller._root.global_position).is_equal_approx(rise_from), "When the head is found, the screen rises with the scene, once")
	app.xr_camera.position.y = 0.0
	controller.posture = "lie"
	controller._probe_screen(plaza)
	_check(controller._screen_task < 0, "Lying down, no screen is put ahead at floor level")
	controller.posture = "stand"

	controller.activate(hall)
	while not controller.pending_id.is_empty(): await process_frame
	await process_frame
	_check(controller.active_id == hall and app.find_children("Floor", "MeshInstance3D", true, false).size() == 1, "Choosing another scene replaces the first")
	_check(not controller.screen_pinned() and not controller.snapshot().screen_pinned, "The second scene's screen follows the viewer until they pin it")
	_check(controller.set_screen_pinned(true), "The viewer pins it")
	var recentred: int = app.recentred
	app.scenery.select("global", "cinema")
	await process_frame
	_check(controller.active_id.is_empty() and app.find_child("Floor", true, false) == null and app.settings.get_value("scene_import", "active", "x") == "", "Choosing a built-in background turns the imported scene off")
	_check(app.recentred == recentred + 1, "Leaving a scene with its screen fixed brings the screen back in front of the viewer")

	app.scenery.select("global", "dark")
	controller.activate(plaza)
	while not controller.pending_id.is_empty(): await process_frame
	var cached := Cache.has(Cache.key(controller.library.source_path(plaza), "high"), home)
	controller.remove([plaza])
	await process_frame
	_check(cached and controller.active_id.is_empty() and not controller.library.entries.has(plaza) and app.find_child("Floor", true, false) == null, "Removing the scene in use turns it off first")
	_check(_copies(controller.library) == 1 and Cache.entries(home).size() == 1, "Removal deletes the copy and its cache, and leaves the other scene")
	_check(not FileAccess.file_exists(controller.library.thumbnail_path(plaza)), "Removal deletes the scene's picture")

	# A restart on the dark background returns to the scene that was in use.
	controller.activate(hall)
	while not controller.pending_id.is_empty(): await process_frame
	controller.queue_free()
	await process_frame
	await process_frame
	var again := Controller.new()
	again.library.directory = home
	app.scene_import = again
	app.add_child(again)
	again.setup(app)
	await process_frame
	while not again.pending_id.is_empty(): await process_frame
	_check(again.active_id == hall, "The scene in use comes back after a restart")
	app.background.choice = "cinema"
	again.queue_free()
	await process_frame
	var other := Controller.new()
	other.library.directory = home
	app.scene_import = other
	app.add_child(other)
	other.setup(app)
	await process_frame
	_check(other.pending_id.is_empty() and other.active_id.is_empty(), "It stays off when another background was chosen meanwhile")

	var catalogue := home.path_join("library.json")
	for name in DirAccess.get_files_at(home):
		if name.ends_with("library.json"): catalogue = home.path_join(name)
	var broken := FileAccess.open(catalogue, FileAccess.WRITE)
	broken.store_string('{"entries": {"../../evil": {"file": "../../evil.glb"}, "zz": 5, "%s": {"file": "missing.glb"}}}' % hall)
	broken.close()
	other.library.load_catalog()
	_check(other.library.entries.is_empty(), "A damaged catalog cannot point outside the library")
	for failure in failures: push_error(failure)
	print("Scene import library: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
