extends SceneTree
## The splat count kept from one model to the next (scripts/model_viewer/splat_points.gd): what is
## kept, what a model opens with on each class of headset, and going back to the start under ten
## frames a second. With a window and the native library (THRU_GAUSSIAN_EXTENSION) the viewer itself
## is run too: its slider's commands, the next model, really slow frames and what the menu says.
const Points := preload("res://scripts/model_viewer/splat_points.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const Viewer := preload("res://scripts/model_viewer/model_viewer.gd")
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
const Fixtures := preload("res://tests/test_gaussian_viewer.gd")
const I18n := preload("res://scripts/i18n.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/splat-points")
var checks := 0
var failures := 0

class Host extends Node:
	var settings := ConfigFile.new()
	var settings_path := ""
	var low_end_gpu := false
	var focused := true
	func _input_focused() -> bool: return focused

class Model extends RefCounted:
	var start := 100_000
	var limit := 0
	func default_point_limit() -> int: return start
	func set_viewer_limit(value: int) -> void: limit = value

func _initialize() -> void:
	if not Fixtures.load_test_renderer():
		quit(1)
		return
	_run.call_deferred()

func _check(ok: bool, what: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error(what)

## Frames of `ms` each for `seconds`; whether the model was put back.
func _frames(points: Points, ms: float, seconds: float, from := 1_000_000) -> bool:
	var now := from
	for i in ceili(seconds * 1000.0 / ms) + 1:
		if points.lowered(now): return true
		now += roundi(ms * 1000.0)
	return false

func _rules(host: Host) -> void:
	var points := Points.new()
	points.app = host
	var model := Model.new()
	_check(points.open(model, 1_000_000, Budget.HIGH) == 0 and model.limit == 0, "nothing kept: a model opens at the start")
	points.keep(model, 250_000, 1_000_000)
	_check(points.kept() == 250_000, "a count let go at is kept")
	var saved := ConfigFile.new()
	_check(saved.load(host.settings_path) == OK and int(saved.get_value(Points.SECTION, Points.KEY, 0)) == 250_000, "it is on disk at once")
	_check(points.open(model, 1_000_000, Budget.HIGH) == 250_000 and model.limit == 250_000, "the next model opens with it")
	_check(points.open(model, 1_000_000, Budget.LOW) == 150_000, "an older headset holds it to 150k")
	points.keep(model, 800_000, 1_000_000)
	_check(points.kept() == 800_000 and points.open(model, 1_000_000, Budget.HIGH) == 300_000, "800k is kept, and the next model opens at 300k")
	_check(points.open(model, 180_000, Budget.HIGH) == 180_000, "a smaller model opens in full")
	points.keep(model, 180_000, 180_000)
	_check(points.kept() == 800_000, "all of a small model does not lower the count kept")
	points.keep(model, 120_000, 180_000)
	_check(points.kept() == 120_000, "fewer than all of it does")
	points.keep(model, 180_000, 180_000)
	_check(points.kept() == 180_000, "all of a model above the count kept raises it")
	points.keep(model, 0, 1_000_000)
	_check(points.kept() == 0 and not host.settings.has_section_key(Points.SECTION, Points.KEY), "a reset forgets it")
	model.limit = 0
	_check(points.open(model, 1_000_000, Budget.HIGH) == 0 and model.limit == 0, "and the next model opens at the start again")
	# Windows opens everything: its slider changes the model in view and nothing after it.
	model.start = 1_000_000
	points.keep(model, 400_000, 1_000_000)
	_check(points.kept() == 0, "where models open in full nothing is kept")
	host.settings.set_value(Points.SECTION, Points.KEY, 250_000)
	_check(points.open(model, 1_000_000, Budget.HIGH) == 0, "nor used")
	model.start = 0
	_check(points.open(model, 90_000, Budget.HIGH) == 0, "a model without a slider is left alone")
	host.settings.set_value(Points.SECTION, Points.KEY, "many")
	_check(points.kept() == 0, "a damaged setting counts as none")
	host.settings.set_value(Points.SECTION, Points.KEY, 250_000)

func _slow_frames(host: Host) -> void:
	var points := Points.new()
	points.app = host
	var model := Model.new()
	_check(not _frames(points, 400, 6), "nothing open: nothing to lower")
	for ms in [13.9, 50, 66.7, 100]:
		points.open(model, 1_000_000, Budget.HIGH)
		_check(not _frames(points, ms, 10) and model.limit == 250_000, "%.1f ms a frame is left alone" % ms)
	for ms in [105, 200, 600]:
		points.open(model, 1_000_000, Budget.HIGH)
		_check(_frames(points, ms, 10) and model.limit == 0, "%d ms a frame goes back to the start" % ms)
		_check(not _frames(points, ms, 10, 90_000_000), "and only once")
	_check(points.kept() == 250_000, "the count kept is untouched")
	points.open(model, 1_000_000, Budget.HIGH)
	_check(not _frames(points, 200, 1.6), "less than two seconds is not enough")
	points.open(model, 1_000_000, Budget.HIGH)
	points.lowered(1_000_000)
	points.lowered(7_000_000)
	_check(not _frames(points, 13.9, 5, 7_013_900) and model.limit == 250_000, "one long hitch does not lower a smooth model")
	points.open(model, 1_000_000, Budget.HIGH)
	points.keep(model, 260_000, 1_000_000)
	model.limit = 260_000
	_check(not _frames(points, 300, 10) and model.limit == 260_000, "a count set by hand is never lowered")
	points.open(model, 1_000_000, Budget.HIGH)
	points.stop()
	_check(not _frames(points, 300, 10), "nor one being dragged")

func _splats(path: String, count: int) -> Dictionary:
	var bytes := PackedByteArray()
	bytes.resize(count * 32)
	var tail := PackedFloat32Array([.85, .0005, .0005, .0005]).to_byte_array()
	tail.append_array(PackedByteArray([210, 30, 20, 240, 255, 128, 128, 128]))
	for i in count:
		bytes.encode_float(32 * i, (i % 500 - 250) * .001)
		bytes.encode_float(32 * i + 4, (i / 500 - 200) * .001)
		for j in tail.size(): bytes[32 * i + 8 + j] = tail[j]
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	return {"title": path.get_file(), "uri": path, "bytes": bytes.size()}

func _open(viewer: Node3D, row: Dictionary, rows: Array) -> Raster:
	viewer.open(row, rows)
	var started := Time.get_ticks_msec()
	while viewer.item().is_empty() and Time.get_ticks_msec() - started < 20000: await process_frame
	_check(viewer.item().has("gaussian"), "opens " + str(row.title) + " " + viewer.status)
	for i in 4: await process_frame
	return viewer.item().get("gaussian")

func _drag(viewer: Node3D, to: int, preview := false) -> void:
	viewer.command("gaussian_preview" if preview else "gaussian_quality", {"source_uri": viewer.current, "value": to})

func _in_viewer(host: Host) -> void:
	host.settings.set_value(Points.SECTION, Points.KEY, null)
	var rows := [_splats(output.path_join("first.splat"), 200_000), _splats(output.path_join("second.splat"), 190_000)]
	var library := Library.new()
	library.directory = output.path_join("library-%d" % Time.get_ticks_usec())
	root.add_child(library)
	library.load_catalog()
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0.4, 0) # Level with a model standing on the floor.
	root.add_child(camera)
	camera.current = true
	var viewer := Viewer.new()
	root.add_child(viewer)
	viewer.setup(host, library, null)
	viewer.props.cache_dir = output.path_join("cache")
	viewer.head_provider = func() -> Variant: return camera.global_transform
	viewer.floor_provider = func() -> Variant: return 0.0
	viewer.bar.refresh()
	var shown := await _open(viewer, rows[0], rows)
	if shown == null: return
	_check(shown.point_limit() == 100_000, "the first model opens at 100k")
	_drag(viewer, 180_000, true)
	_check(shown.point_limit() == 180_000 and viewer.splat_points.kept() == 0, "a drag shows its count without keeping it")
	_drag(viewer, 170_000)
	_check(viewer.splat_points.kept() == 170_000, "letting go keeps it")
	shown = await _open(viewer, rows[1], rows)
	_check(shown.point_limit() == 170_000, "the second model opens with it")
	# The splats are picked on a worker thread.
	for i in 120:
		if shown.drawn_count() > 100_000: break
		await process_frame
	_check(shown.drawn_count() > 100_000 and shown.drawn_count() <= 170_000, "and draws with it, not %d" % shown.drawn_count())
	var slider: Dictionary = viewer.bar._choices.sliders[viewer.bar._limit_target]
	_check(viewer.bar._limit_label.text == viewer.bar._count_label(170_000) and slider.reset.enabled, "the slider stands there and can be reset")
	host.focused = false
	for i in 20:
		OS.delay_msec(130)
		await process_frame
	_check(shown.point_limit() == 170_000, "slow frames behind the system menu do not count")
	host.focused = true
	for i in 26:
		OS.delay_msec(130)
		await process_frame
	_check(shown.point_limit() == 100_000 and viewer.splat_points.kept() == 170_000, "under ten frames a second goes back to 100k and keeps the count")
	_check(viewer.bar._showing_warning and viewer.bar._detail_heading.text == I18n.t("Low FPS. Lowered to %s points") % viewer.bar._count_label(100_000), "the menu says so")
	host.low_end_gpu = true
	shown = await _open(viewer, rows[0], rows)
	_check(shown.point_limit() == 150_000 and not viewer.bar._showing_warning, "an older headset opens at 150k")
	_drag(viewer, 0)
	_check(shown.point_limit() == 100_000 and viewer.splat_points.kept() == 0, "reset goes to 100k and forgets")
	shown = await _open(viewer, rows[1], rows)
	_check(shown.point_limit() == 100_000, "the next model is back at 100k")
	viewer.close()
	await process_frame
	viewer.free()
	library.free()
	camera.free()

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var host := Host.new()
	host.settings_path = output.path_join("settings.cfg")
	root.add_child(host)
	_rules(host)
	_slow_frames(host)
	var native: bool = DisplayServer.get_name() != "headless" and Raster.Visibility != null and preload("res://scripts/model_viewer/gaussian_native.gd").available()
	if native: await _in_viewer(host)
	host.free()
	print("Splat points: %d checks, %d failures%s" % [checks, failures, "" if native else " (viewer not run)"])
	quit(1 if failures else 0)
