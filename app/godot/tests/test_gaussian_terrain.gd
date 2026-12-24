extends SceneTree
## Real SPLAT decoding, scene loading and movement in an analytic room.
## Camera coordinates in the file are right/down/forward. All checks below
## use the imported scene's right/up/back axes, under a rotated tracking rig.
const Fixture := preload("res://tests/test_scene_import_library.gd")
const Controller := preload("res://scripts/scene_import/scene_import_controller.gd")
const I18n := preload("res://scripts/i18n.gd")
const PITCH := 0.04
const ROOM := Vector3(8, 0, 0)
const RAMP := 15.0
const STEEP := 37.0
const HAND := "right_hand"
var checks := 0
var failures := 0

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

func _height(x: float, z: float) -> float:
	# A gentle ramp ahead, and a steeper bank to the left. Both join the
	# level floor without a step. 37° is below a mesh's 45° limit.
	return -1.6 + maxf(0.0, -z - 1.2) * tan(deg_to_rad(RAMP)) + maxf(0.0, -x - 1.6) * tan(deg_to_rad(STEEP))

func _point(file: FileAccess, x: float, y: float, z: float) -> void:
	for v: float in [x, -y, -z, .030, .030, .030]: file.store_float(v)
	file.store_buffer(PackedByteArray([102, 180, 208, 255, 255, 128, 128, 128]))

func _write(path: String, floor_present: bool) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if floor_present:
		# The recording began on a smaller, disconnected but walkable island.
		# A floor below the camera must not win over the main room.
		for row in range(-67, 30):
			for col in range(-32, 33):
				_point(file, col * PITCH, -1.6, row * PITCH)
		for row in range(-135, 61):
			for col in range(-90, 91):
				var x := col * PITCH
				var z := row * PITCH
				_point(file, ROOM.x + x, _height(x, z), z)
		# Most detail is on the rear wall, opposite the capture heading.
		for row in range(-80, 75):
			for col in range(-68, 167):
				_point(file, ROOM.x + col * .02, row * .02, 2.32)
	# A vertical partition to the right. The floor continues behind it.
	for row in range(-40, 16):
		for col in range(35, 86):
			_point(file, col * PITCH + (ROOM.x if floor_present else -2.4), row * PITCH, -.64 if floor_present else -2.0)
	file.close()

func _player(store: String) -> Fixture.App:
	var app := Fixture.App.new()
	app.settings_path = store.path_join("settings.cfg")
	if app.settings.load(app.settings_path) != OK:
		app.settings.set_value(Controller.SECTION, Controller.BODY_HEIGHT_KEY, 180.0)
	app.background.choice = "dark"
	root.add_child(app)
	app.xr_origin.position = Vector3(4, .2, -1)
	# A physically seated viewer should still have the chosen virtual eye height.
	app.xr_camera.transform = Transform3D(Basis(Vector3.UP, .83), Vector3(.2, 1.33, -.7))
	var controller := Controller.new()
	controller.library.directory = store
	app.scene_import = controller
	app.add_child(controller)
	controller.setup(app)
	return app

func _loaded(c: Controller) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	await process_frame
	while c.library.busy or not c.pending_id.is_empty():
		if Time.get_ticks_msec() > deadline: return false
		await process_frame
	return c.is_gaussian() and c.movable()

func _room_eye(c: Controller) -> Vector3:
	return c._root.to_local(c.app.xr_camera.global_position) - ROOM

func _check_height(c: Controller, metres: float, label: String) -> void:
	var eye := _room_eye(c)
	var floor_y := -1.6 if absf(eye.x + ROOM.x) <= 1.28 else _height(eye.x, eye.z)
	var measured := (eye.y - floor_y) * c.size()
	_check(absf(measured - metres) < .055, "%s: %.3f m above the floor" % [label, measured])

func _auto_entry(c: Controller) -> void:
	var eye := _room_eye(c)
	var centre := Vector2(1, -1.5) # Walkable bounds, excluding the steep bank.
	var location := Vector2(eye.x, eye.z)
	_check(location.distance_to(centre) < 2.8 and eye.x > -.8 and eye.x < 2.8 and eye.z > -4.6 and eye.z < 1.5,
		"Automatic entry is inside the main room away from its edges, not on the camera island: %s" % eye)
	_check(location.distance_to(Vector2(clampf(eye.x, 1.4, 3.4), -.64)) > .55, "Entry clears the partition")
	var forward := c._root.global_basis.inverse() * -(c.app.xr_camera as Node3D).global_basis.z
	var detail := Vector3(1.0, eye.y, 2.32) - eye
	_check(forward.normalized().dot(detail.normalized()) > .45, "Entry faces the detailed wall: %s" % forward)
	_check_height(c, 1.7, "Automatic entry uses the configured body height")
	var screen: Vector3 = (c.app.video.global_transform * c.app.video.flat_pose).origin
	_check(absf(screen.y - c.app.xr_camera.global_position.y) < .01, "The unpinned screen follows the entry eyes above the floor")
	c.set_body_height(170.0)
	c.set_stance("sit")
	_check_height(c, 1.1, "Sitting before the first landing")
	c.set_stance("stand")
	_check_height(c, 1.6, "Standing before the first landing")
	c.set_stance("walk")

func _press(c: Controller, origin: Vector3, direction: Vector3, expected: String) -> void:
	_check(c.pointer_press(HAND, origin, direction), "Walk captures the pointer")
	var visual: Dictionary = c.motion._visuals[HAND]
	var grade := visual.get("grade") as Label3D
	_check(grade != null and grade.is_visible_in_tree() and grade.text == expected, "Aiming shows " + expected)
	var normal: Vector3 = c.motion.ray_hit(origin, direction).normal
	if normal != Vector3.ZERO: _check(visual.ring.global_basis.y.dot(normal) > .999, "Ring matches slope")
	_check(c.pointer_release(HAND, origin, direction, true), "Walk consumes its release")
	_check(not visual.root.is_visible_in_tree(), "Release hides the readout and ring")

func _terrain(c: Controller) -> void:
	var scene := c._root
	var entry := scene.global_transform
	var level := scene.to_global(ROOM + Vector3(0, -.35, 0))
	var flat := c.motion.ray_hit(level, Vector3.DOWN)
	_check(flat.get("valid", false) and absf(float(flat.get("slope_degrees", 90.0))) < 2
		and (flat.get("normal", Vector3.ZERO) as Vector3).dot(Vector3.UP) > .99, "The flat part of the room is walkable")
	_press(c, level, Vector3.DOWN, I18n.t("Level ground"))
	var start := scene.global_transform
	var bank := scene.to_global(ROOM + Vector3(-2.8, .1, 0))
	var steep := c.motion.ray_hit(bank, Vector3.DOWN)
	_check(not steep.get("valid", false), "The 37 degree bank exceeds the Gaussian limit")
	_press(c, bank, Vector3.DOWN, I18n.t("Too steep ≈%d°") % 37)
	var wall := scene.to_global(ROOM + Vector3(2.4, -.35, 0))
	var forward := -scene.global_basis.z.normalized()
	var clear := scene.to_global(ROOM + Vector3(.4, -.35, 0))
	_check(c.motion.ray_hit(clear, forward).get("valid", false), "The same arc beside the partition reaches the ramp")
	var blocked := c.motion.ray_hit(wall, forward)
	_check(not blocked.get("valid", false), "An arc cannot pass through the partition onto the ramp behind it")
	_press(c, wall, forward, I18n.t("No landing"))
	var near_wall := scene.to_global(ROOM + Vector3(2.4, -.35, -.58))
	_check(not c.motion.ray_hit(near_wall, Vector3.DOWN).get("valid", false), "Standing room is needed beside the partition")
	_check(start.is_equal_approx(scene.global_transform), "Rejected landings leave the scene in place")

	c.set_stance("fly")
	_check(c.motion.mode == "fly" and not c.pointer_press(HAND, wall, forward), "Flight disables teleport aiming")
	c.poll_sticks(Vector2(0, 1), Vector2.ZERO, .2)
	c.poll_sticks(Vector2.ZERO, Vector2.ZERO, .1)
	_check(scene.global_position.distance_to(start.origin) > .20, "Flight still moves through a walkable scan")
	c.home()
	_check(scene.global_transform.is_equal_approx(entry), "Home restores the automatic landing and heading")
	_check_height(c, 1.6, "Home uses the new standing height")
	c.set_stance("sit")
	_check_height(c, 1.1, "Home restores posture adjustment on the floor")
	c.set_stance("stand")
	c.set_stance("walk")
	_check(c.motion.mode == "walk", "The floor is available again after flight")

	var target := ROOM + Vector3(0, _height(0, -2.8), -2.8)
	var hand := scene.to_global(target) + Vector3.UP * 1.15
	var hit := c.motion.ray_hit(hand, Vector3.DOWN)
	var normal := (scene.global_basis * Vector3(0, 1, tan(deg_to_rad(RAMP)))).normalized()
	_check(hit.get("valid", false) and (hit.get("position", Vector3.ZERO) as Vector3).distance_to(scene.to_global(target)) < .055,
		"The ramp can be reached at its measured height")
	_check(absf(float(hit.get("slope_degrees", -90.0)) - RAMP) < 3.0
		and (hit.get("normal", Vector3.ZERO) as Vector3).dot(normal) > .998, "15 degree ramp normal is reported in world space")
	_press(c, hand, Vector3.DOWN, I18n.t("Slope ≈%d°") % 15)
	var local := scene.to_local(c.app.xr_camera.global_position)
	_check(absf(local.z - target.z) < .04 and absf(local.x - target.x) < .04, "Landing moves the chosen spot under the viewer")
	_check_height(c, 1.6, "Standing after teleport")
	c.set_stance("sit")
	_check_height(c, 1.1, "Sitting")
	_check(c.set_size(2.0), "Enlarge the scan")
	_check_height(c, 1.1, "Resizing keeps seated eyes above the same floor")
	c.set_stance("stand")
	_check_height(c, 1.6, "Standing in an enlarged scan")
	c.set_body_height(180)
	_check_height(c, 1.7, "Custom body height")
	c.set_body_height(170)
	c.set_stance("walk")
	c.poll_sticks(Vector2.ZERO, Vector2.RIGHT, .1)
	c.poll_sticks(Vector2.ZERO, Vector2.ZERO, .1)
	var scaled := c.motion.ray_hit(scene.to_global(target) + Vector3.UP * 1.15, Vector3.DOWN)
	var turned := (scene.global_basis * Vector3(0, 1, tan(deg_to_rad(RAMP)))).normalized()
	_check(scaled.get("valid", false) and absf(float(scaled.get("slope_degrees", -90.0)) - RAMP) < 3
		and (scaled.get("normal", Vector3.ZERO) as Vector3).distance_to(turned) < .055,
		"Turning and resizing preserve slope and rotate the world normal")

func _run() -> void:
	var base := ProjectSettings.globalize_path("res://../../build/toolbox/scene-import")
	var directory := base.path_join("terrain-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(directory)
	var store := directory.path_join("library")
	var path := directory.path_join("Room.splat")
	_write(path, true)
	var app := _player(store)
	var c := app.scene_import as Controller
	c.add(path, path.get_file(), FileAccess.get_size(path))
	var opened := await _loaded(c)
	if not preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES:
		_check(not opened and c.library.error == "Unsupported scene format" and c.pending_id.is_empty(),
			"A scan with a walkable floor cannot start a scene while Gaussian scenes are disabled")
		_check(c.library.entries.is_empty() and FileAccess.file_exists(path), "The original scan remains outside My scenes")
		app.free()
		print("Gaussian terrain: ", checks, " checks, ", failures, " failures")
		quit(0 if failures == 0 else 1)
		return
	_check(opened and c.can_walk() and c.snapshot().get("can_walk", false) and c.motion.mode == "walk",
		"A continuous floor starts in walking mode")
	if opened and c.can_walk():
		_auto_entry(c)
		_terrain(c)
		c.set_stance("sit")
		var saved := c._root.global_transform
		var id := c.active_id
		_check(c.set_entry(), "Save a seated, rotated entry on the ramp")
		c.set_stance("fly")
		c.poll_sticks(Vector2(0, 1), Vector2.ZERO, .2)
		c.home()
		_check(c._root.global_transform.is_equal_approx(saved), "Home restores the saved seated landing and heading")
		app.free()
		app = _player(store)
		c = app.scene_import as Controller
		var restored := await _loaded(c)
		_check(restored and c.active_id == id and c.can_walk() and c.posture == "sit" and c._root.global_transform.is_equal_approx(saved),
			"Reloading restores the same terrain, seated entry and scale")
		if restored:
			_check_height(c, 1.1, "Saved seated entry")
			c.set_stance("stand")
			_check_height(c, 1.6, "Standing after reopening the seated entry")
			c.set_body_height(180)
			_check_height(c, 1.7, "Reopened entry respects changes to body height")
			# The same scan can also have a custom entry away from the floor.
			c.set_stance("fly")
			# Returning to a seated landing while flying must not make the
			# next flight save a fictitious floor in midair.
			c.home()
			if c.motion.mode != "fly": c.set_stance("fly")
			var at_home := c._root.global_position
			c.poll_sticks(Vector2(0, 1), Vector2.ZERO, .2)
			c.poll_sticks(Vector2.ZERO, Vector2.ZERO, .1)
			var flying := c._root.global_transform
			_check(flying.origin.distance_to(at_home) > .2, "Fly away from the seated entry before saving")
			_check(c.set_entry(), "Save a flight position in a walkable scan")
			c.poll_sticks(Vector2(0, 1), Vector2.ZERO, .2)
			c.home()
			c.set_stance("stand" if c.posture == "sit" else "sit")
			_check(c._root.global_transform.is_equal_approx(flying), "A flight entry still anchors the eye, not the feet")
			app.free()
			app = _player(store)
			c = app.scene_import as Controller
			var resumed := await _loaded(c)
			_check(resumed and c.can_walk() and c._root.global_transform.is_equal_approx(flying),
				"An unmarked eye entry still overrides the automatic floor after reloading")
	c.deactivate()
	path = directory.path_join("Wall.splat")
	_write(path, false)
	c.add(path, path.get_file(), FileAccess.get_size(path))
	var fallback := await _loaded(c)
	_check(fallback and not c.can_walk() and c.motion.mode == "fly", "A wall alone falls back to flying")
	c.set_stance("walk")
	_check(c.motion.mode == "fly" and not c.pointer_press(HAND, Vector3.ZERO, Vector3.DOWN), "No stale floor from the previous scan")
	app.free()
	await process_frame
	print("Gaussian terrain: ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)
