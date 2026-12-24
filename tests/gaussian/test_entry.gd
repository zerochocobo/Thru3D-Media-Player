extends "res://tests/test_scene_import_gaussian.gd"
## Open a camera-facing two-layer PLY through the actual scene library. Pass
## an optional absolute PLY path after --. Only the new test library is edited.
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const DRAW_LIMIT := 120_000
const WORK := "res://../../build/gaussian"

func _open(store: String, path := "") -> Fixture.App:
	var app := _player(store)
	var camera := Camera3D.new()
	app.xr_camera.add_child(camera)
	camera.current = true
	camera.fov = 80
	var controller := app.scene_import as Controller
	if not path.is_empty():
		controller.add("file://" + path.replace("%", "%25"), path.get_file(), FileAccess.get_size(path))
	var deadline := Time.get_ticks_msec() + 90_000
	await process_frame
	while controller.library.busy or not controller.pending_id.is_empty():
		if Time.get_ticks_msec() >= deadline: break
		await process_frame
	if controller.is_gaussian() and controller.movable() and not controller._grounded:
		return app
	push_error("Expected an active flying scene. " + controller.error + " " + controller.library.error)
	app.free()
	return null

func _visible(c: Controller, label: String, limit := 0) -> bool:
	var deadline := Time.get_ticks_msec() + 30_000
	var stable := 0
	while stable < 4:
		await RenderingServer.frame_post_draw
		if Time.get_ticks_msec() >= deadline or not c.is_gaussian(): return false
		var visual := c._gaussian
		stable = 0 if visual._job.is_running() or visual.drawn_count() == 0 else stable + 1
	var metrics := c._gaussian.render_metrics()
	print(label, " drawn ", metrics.drawn, " resident ", metrics.resident, " kernel ", metrics.kernel)
	return metrics.native and metrics.drawn <= metrics.resident and c._gaussian.is_visible_in_tree() \
		and (limit == 0 or (metrics.drawn <= limit and metrics.budget == limit))

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var path := ProjectSettings.globalize_path(WORK + "/fixtures/double.ply") if args.is_empty() else args[0].replace("\\", "/")
	if not Library.GAUSSIAN_SCENES or not Library.supported("scan.ply") or DisplayServer.get_name() == "headless" \
			or OS.get_environment("THRU_GAUSSIAN_EXTENSION").is_empty():
		push_error("Enable Gaussian scenes and run in graphics mode with THRU_GAUSSIAN_EXTENSION")
		quit(2)
		return
	if args.size() > 1 or not path.is_absolute_path() or path.get_extension().to_lower() != "ply" or not FileAccess.file_exists(path):
		push_error("Generate fixtures with tools/gaussian/fixtures.py or supply one camera-facing PLY path")
		quit(2)
		return
	var fingerprint := FileAccess.get_sha256(path)
	var store := ProjectSettings.globalize_path(WORK + "/entry-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()]).simplify_path()
	if fingerprint.is_empty() or DirAccess.dir_exists_absolute(store) or DirAccess.make_dir_recursive_absolute(store) != OK:
		quit(2)
		return
	var app := await _open(store, path)
	if not app:
		quit(1)
		return
	var c := app.scene_import as Controller
	var id := c.active_id
	var copy := c.library.source_path(id)
	var private_copy := copy.simplify_path().begins_with(store + "/") and copy.simplify_path() != path.simplify_path()
	_check(private_copy and FileAccess.get_sha256(copy) == fingerprint, "Private copy matches source")
	_check(await _visible(c, "entry"), "Visible at the automatic entry point")
	var eye := c._root.to_local(app.xr_camera.global_position)
	var model := c._gaussian.shared_model()
	if not model.has("cloud") or float(model.get("sharp_area", 0.0)) <= 0.0:
		push_error("The input must be a camera grid with a native cloud")
		app.free()
		quit(1)
		return
	var kernel := Raster.mobile_kernel(model)
	if args.is_empty():
		_check(int(model.resident) == 2 * 768 * 768, "Keep both layers of the regular camera grid")
	var limit := mini(DRAW_LIMIT, int(model.drawn))
	c._gaussian._budget.limit = limit
	c._gaussian.configure_kernel(kernel, 1.62 if kernel == Raster.Kernel.COMPACT else 1.85)
	_check(c.set_size(1.6), "Enlarge to 1.6")
	_check(await _visible(c, "zoom", limit), "Visible under the mobile draw budget")
	if args.is_empty():
		_check(c._gaussian.drawn_count() == DRAW_LIMIT, "Fill the 120K budget in the regular front view")
	_check(c._root.to_local(app.xr_camera.global_position).is_equal_approx(eye), "Keep eye position in the file")
	var home := app.xr_camera.transform
	app.xr_camera.translate_object_local(Vector3(0, 0, -.55))
	_check(await _visible(c, "near", limit), "Visible 55 cm closer")
	app.xr_camera.transform = home
	_check(await _visible(c, "back", limit), "Visible on return")
	_check(c.set_entry(), "Save entry")
	var pose := c._root.global_transform
	await _wait_card(c)
	_check(c.library.rows().size() == 1 and c.library.rows()[0].thumb, "Capture an entry thumbnail")
	app.free()
	await process_frame
	app = await _open(store)
	if not app:
		quit(1)
		return
	c = app.scene_import as Controller
	_check(c.active_id == id and is_equal_approx(c.size(), 1.6), "Restore identity and size")
	_check(c._root.to_local(app.xr_camera.global_position).is_equal_approx(eye), "Restore eye position")
	_check(c._root.global_transform.is_equal_approx(pose), "Restore pose")
	_check(await _visible(c, "restore"), "Visible on reopening")
	c.deactivate()
	await process_frame
	_check(not c.is_gaussian() and not c.movable(), "Release the scene on exit")
	if c.active_id.is_empty() and private_copy and c.library.entries.size() == 1 and c.library.entries.has(id) and c.library.source_path(id) == copy:
		c.remove([id])
	_check(c.library.entries.is_empty() and not FileAccess.file_exists(copy), "Remove only the test copy")
	_check(FileAccess.get_sha256(path) == fingerprint, "Original file unchanged")
	app.free()
	await process_frame
	print("Gaussian entry: ", checks, " checks, ", failures, " failures")
	quit(1 if failures else 0)

func _wait_card(c: Controller) -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while not c._shots and Time.get_ticks_msec() < deadline:
		await process_frame
