extends "res://tests/test_gaussian_viewer.gd"
## Uses the same fixtures as the public reader tests. A missing extension is
## an explicit failure for this suite, even if the legacy renderer works.
const SceneProps := preload("res://scripts/scene_import/scene_props.gd")
const FrameBudget := preload("res://scripts/model_viewer/gaussian_frame_budget.gd")
const NativeRaster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const Probe := preload("res://scripts/scene_import/gaussian_probe.gd")
const BenchScene := preload("res://scripts/scene_import/scene_import_gaussian.gd")
const Tier := preload("res://scripts/scene_import/scene_import_budget.gd")
var checks := 0

func _check(ok: bool, what: String) -> void:
	checks += 1
	super._check(ok, what)

func _compare(path: String, label: String) -> void:
	var expected := Loader.new().read(path, 1000)
	var actual := Loader.new().read_for_display(path, false, 0, true)
	_check(expected.has("image") and actual.has("cloud"), label + " native import")
	if not actual.has("cloud") or not expected.has("image"): return
	_check(actual.count == expected.count and actual.resident == expected.points.size(), label + " count")
	_check(actual.get("camera_frame", true) == expected.get("camera_frame", true), label + " orientation")
	var points: PackedVector3Array = actual.points
	var shape: Image = actual.shape_image
	var rgba: Image = actual.color_image
	var legacy: Image = expected.image
	_check(shape.get_format() == Image.FORMAT_RGBAH and rgba.get_format() == Image.FORMAT_RGBA8, label + " atlas format")
	var good := true
	for i in points.size():
		var j: int = expected.points.find(points[i])
		if j < 0:
			for k in expected.points.size():
				if points[i].is_equal_approx(expected.points[k]):
					j = k
					break
		if j < 0:
			good = false
			continue
		var a := shape.get_pixel((i % 512) * 3, i / 512)
		var b := shape.get_pixel((i % 512) * 3 + 1, i / 512)
		var c := shape.get_pixel((i % 512) * 3 + 2, i / 512)
		var p := Vector3(a.r, a.g, a.b) * 16.0 + Vector3(b.r, b.g, b.b)
		if p.distance_to(points[i]) > 2e-6: good = false
		var l := Basis(Vector3(a.a, b.a, c.g), Vector3(0, c.r, c.b), Vector3(0, 0, c.a))
		var cov := l * l.transposed()
		var u := legacy.get_pixel((j % 512) * 4 + 1, j / 512)
		var v := legacy.get_pixel((j % 512) * 4 + 2, j / 512)
		var peak := maxf(u.r, maxf(u.a, v.g))
		if (cov.x - Vector3(u.r,u.g,u.b)).length() > .003 * peak + 1e-7: good = false
		if (cov.y - Vector3(u.g,u.a,v.r)).length() > .003 * peak + 1e-7: good = false
		if (cov.z - Vector3(u.b,v.r,v.g)).length() > .003 * peak + 1e-7: good = false
		var color := rgba.get_pixel(i % 512, i / 512)
		var ref := legacy.get_pixel((j % 512) * 4 + 3, j / 512)
		var alpha := color.a * color.a * 1.5625 if actual.get("sog3", false) else color.a
		if Vector3(color.r-ref.r,color.g-ref.g,color.b-ref.b).length() > .0035 or absf(alpha-v.b) > .0021:
			good = false
	_check(good, label + " position, covariance, opacity and DC parity")

class StereoLens:
	extends RefCounted
	var reads := 0
	var width := 1800

	func get_render_target_size() -> Vector2i:
		reads += 1
		return Vector2i(width, 1500)

	func get_transform_for_view(side: int, _origin: Transform3D) -> Transform3D:
		return Transform3D(Basis.IDENTITY, Vector3(-.033 if side == 0 else .033, 0, 0))

	func get_projection_for_view(side: int, _aspect: float, _near: float, _far: float) -> Projection:
		var p := Projection.IDENTITY
		p.z.x = -.15 if side == 0 else .28
		return p

func _lens_tests() -> void:
	var xr := StereoLens.new()
	var room := NativeRaster.Visibility.new()
	var prop := NativeRaster.Visibility.new()
	room._stereo(xr, 1000)
	xr.width = 2400
	prop._stereo(xr, 1249)
	_check(xr.reads == 1 and prop.focal == 900.0 and prop.eye == room.eye and prop.tangents == room.tangents and prop.tangents.x > 1.28, "room and decoration share both eyes including the wider right edge")
	prop._stereo(xr, 1250)
	room._stereo(xr, 1251)
	_check(xr.reads == 2 and room.focal == 1200.0 and room.focal == prop.focal, "a render size change propagates across models")
	room._project(Vector2(720, 600), null, null)
	_check(room.eye == 0 and room.focal == 720, "a desktop view ignores the stereo cache")
	room._stereo(xr, 1252)
	_check(xr.reads == 2 and room.focal == prop.focal and room.eye > 0, "returning to XR restores its lens")
	var next := StereoLens.new()
	room._stereo(next, 1253)
	_check(next.reads == 1 and room.focal == 900, "switching XR interfaces invalidates the lens immediately")

func _budget_tests() -> void:
	_lens_tests()
	var regular := {"sharp_area": .0001, "grid_overlap": 2.0}
	var broad := regular.merged({"grid_overlap": 12.0}, true)
	_check(NativeRaster.mobile_kernel({"sharp_area": 0.0}) == NativeRaster.Kernel.COMPACT, "quad on ordinary data")
	_check(NativeRaster.mobile_kernel(regular) == NativeRaster.Kernel.POINTS, "small samples use a single vertex")
	_check(NativeRaster.mobile_kernel(broad) == NativeRaster.Kernel.COMPACT, "old native build without ranks")
	broad.ranked_grid = true
	_check(NativeRaster.mobile_kernel(broad) == NativeRaster.Kernel.GRID, "dense viewer grid uses local density")
	var tight := NativeRaster.grid_kernel(NativeRaster.Kernel.GRID, 120_000)
	_check(tight == NativeRaster.Kernel.GRID_QUAD and NativeRaster.grid_kernel(tight, 158_000) == tight,
		"avoid giant point sprites under pressure and resist oscillation")
	_check(NativeRaster.grid_kernel(tight, 180_000) == NativeRaster.Kernel.GRID and
		NativeRaster.grid_kernel(NativeRaster.Kernel.POINTS, 60_000) == NativeRaster.Kernel.POINTS, "resume only on dense grids")
	_check(NativeRaster.grid_kernel(NativeRaster.Kernel.GRID, 240_000, 24) == tight and
		NativeRaster.grid_kernel(tight, 240_000, 14) == tight, "close views avoid large point sprites before a missed frame")
	_check(NativeRaster.mobile_kernel(broad.merged({"placement": true})) == NativeRaster.Kernel.POINTS, "small decorations retain the low vertex cost")
	for low in [true, false]:
		for hz in [72, 90, 120]:
			var grid := FrameBudget.new()
			grid.setup(120_000, 480_000 if low else 1_200_000)
			grid.start_grid(low)
			var start := grid.limit
			_check(start == (180_000 if low else 240_000) and grid.radius == grid.detail_radius, "viewer grid start")
			grid.target_ms = 1000.0 / hz
			for i in 5: grid.observe(grid.target_ms * 2, grid.target_ms * 1.1, grid.limit, 900_000)
			_check(grid.limit < start, "grid retreats under sustained pressure")
			for i in 480: grid.observe(grid.target_ms, grid.target_ms * .5, grid.limit, 900_000)
			_check(grid.limit > start and grid.limit <= grid.maximum, "grid restores detail when steady")
	var small := FrameBudget.new()
	small.setup(512, 512)
	small.start_grid(false)
	_check(small.limit == 512, "grid cannot exceed available data")
	var b := FrameBudget.new()
	b.setup(120000, 480000)
	b.target_ms = 14.0
	for i in 40: b.observe(14, 6, 120000, 500000)
	_check(b.limit > 120000, "grow with reliable spare time")
	var initial := b.limit
	for i in 40: b.observe(28 if i == 17 else 14, 11, b.limit, 500000)
	_check(b.limit == initial, "one stall cannot change the budget")
	for i in 36: b.observe(26, 23, b.limit, 500000)
	_check(b.limit < initial and b.limit >= b.MIN_POINTS, "rapid retreat on sustained overload")
	for i in 240: b.observe(14, NAN, b.limit, 500000)
	_check(b.limit > b.MIN_POINTS and b.limit <= b.maximum, "recover by delivered frames without a GPU timer")
	initial = b.limit
	for i in 80: b.observe(14, 4, 200, 200)
	_check(b.limit == initial, "no budget churn for sparse views")
	for i in 100: b.observe(2500, 1000, b.limit, 500000)
	_check(b.limit == initial, "ignore a paused headset")
	var near := FrameBudget.new()
	near.setup(10_000, 10_000)
	near.target_ms = 14.0
	for i in 64: near.observe(27, 26, 9000, 9000)
	_check(near.limit == 10_000 and is_equal_approx(near.radius, near.CLOSE_RADIUS), "close wall reduces fill while preserving centres")
	for i in 24: near.observe(14, 0.002, 9000, 9000)
	_check(near.gpu_ms == 0.0 and is_equal_approx(near.radius, near.CLOSE_RADIUS), "empty timer is not evidence of spare GPU time")
	var tiny := FrameBudget.new()
	tiny.setup(512, 512)
	for i in 120: tiny.observe(26, 24, 512, 512)
	_check(tiny.limit == 512 and tiny.radius == tiny.MIN_RADIUS, "do not squeeze a small drawing for an unrelated stall")
	for i in 520: near.observe(14, 7, 9000, 9000)
	_check(near.limit == 10_000 and is_equal_approx(near.radius, near.FULL_RADIUS), "restore the kernel after leaving the wall")
	var motion := FrameBudget.new()
	motion.setup(300_000, 1_200_000)
	motion.target_ms = 14.0
	for i in 120: motion.observe(24, 23, motion.limit, 1_100_000)
	_check(motion.limit == motion.MIN_POINTS and motion.radius >= motion.CLOSE_RADIUS, "bound both dimensions under sustained pressure")
	initial = motion.changes
	for i in 130: motion.observe(14, 12, motion.limit, 1_100_000)
	_check(motion.changes == initial, "no oscillation close to the target")
	var moving := FrameBudget.new()
	moving.setup(120000, 480000)
	moving.target_ms = 14.0
	moving.radius = moving.detail_radius
	for i in 10: moving.observe(14, 12, moving.limit, 400000, 1000.0 + 60 * i)
	_check(moving.limit < 120000, "projected growth anticipates late GPU readings")
	initial = moving.limit
	for i in 34: moving.observe(14, 10.9, moving.limit, 400000, 900.0)
	_check(moving.limit > initial, "recover detail promptly on a retreat with spare GPU time")
	var neutral := FrameBudget.new()
	neutral.setup(120000, 480000)
	neutral.target_ms = 14.0
	neutral.radius = neutral.detail_radius
	for i in 90: neutral.observe(14, 12, neutral.limit, 400000, 1000.0 + 3 * (i % 2))
	_check(neutral.changes == 0, "minor projection noise leaves the controller stable")
	for i in 10: neutral.observe(14, 7, neutral.limit, 400000, 1000.0 + 100 * i)
	_check(neutral.changes == 0, "motion alone cannot lower the point limit")
	for i in 5: neutral.observe(14, 15, neutral.limit, 400000, 1900.0)
	initial = neutral.limit
	for i in 45: neutral.observe(14, 12, neutral.limit, 400000, 1000.0)
	_check(neutral.limit == initial, "backing away alone cannot raise a busy GPU budget")

	for hz in [60.0, 72.0, 90.0, 120.0]:
		_revisit(float(hz))

func _revisit(hz: float) -> void:
	# A dense room that rendered 164k at entry. Walking up to a wall
	# previously left it stuck at 60k on the way back at 81% GPU load.
	const ENTRY := 164651
	const NEAR := 60545
	const AREA := 139500000.0
	var b := FrameBudget.new()
	b.setup(ENTRY, 1200000)
	var dt := 1000.0 / hz
	b.target_ms = dt
	b.radius = b.detail_radius
	for i in ceili(hz * 2):
		b.observe(dt, dt * .855, b.limit, 1179648, AREA)
	b.limit = NEAR
	b.radius = 1.72
	for i in ceili(hz * 2):
		b.observe(dt, dt * .815, b.limit, 1179648, AREA * 5)
	_check(b.limit == NEAR and b.radius == 1.72, "a larger footprint cannot reuse headroom")
	for i in ceili(hz * .65):
		b.observe(dt, dt * .815, b.limit, 1179648, AREA)
	_check(b.limit == NEAR, "settle before testing previous detail")
	for i in ceili(hz * 2):
		b.observe(dt, dt * .865, b.limit, 1179648, AREA)
	_check(b.limit == NEAR, "a busy GPU vetoes a return to the previous budget")
	var peak := 0
	for i in ceili(hz * 13):
		b.observe(dt, dt * .815, b.limit, 1179648, AREA)
		peak = maxi(peak, b.limit)
	_check(b.limit == ENTRY and peak == ENTRY and b.radius >= b.detail_radius,
		"recover observed detail without overshoot at %d Hz" % int(hz))
	# On Quest, returning with a lower GPU clock can look almost as busy
	# with only 70k visible points as the original view at 167k.
	b.limit = NEAR
	for i in ceili(hz * 2):
		b.observe(dt, dt * .855, b.limit, 1179648, AREA * 4)
	for i in ceili(hz * 1.4):
		b.observe(dt, dt * .855, b.limit, 1179648, AREA)
	_check(b.limit == NEAR, "a small recovery probe waits for a steady view")
	for i in ceili(hz * 2):
		b.observe(dt, dt * .89, b.limit, 1179648, AREA)
	_check(b.limit == NEAR, "little measured headroom still vetoes a probe")
	for i in ceili(hz * 2):
		b.observe(dt, NAN if i % 3 == 0 else dt * .855, b.limit, 1179648, AREA)
	_check(b.limit == NEAR, "partial timings cannot force a high-load probe")
	var safe := true
	for i in ceili(hz * 26):
		var before := b.limit
		b.observe(dt, dt * .855, b.limit, 1179648, AREA)
		if b.limit < before or b.limit > minf(ENTRY, before * .89 / .855 + 1): safe = false
	_check(safe and b.limit == ENTRY, "recover on a lower clock in measured increments at %d Hz" % int(hz))
	b.limit = NEAR
	for i in ceili(hz * 2):
		b.observe(dt, dt * (.95 if i % 16 == 0 else .85), b.limit, 1179648, AREA)
	_check(b.limit == NEAR, "periodic slow samples prevent the extra probe")
	b.forget_view()
	b.limit = NEAR
	for i in ceili(hz * 3):
		b.observe(dt, dt * .815, b.limit, 1179648, AREA)
	_check(b.limit == NEAR, "do not resurrect a different set of decorations")

func _run() -> void:
	if not Loader.Native.available():
		push_error("Set THRU_GAUSSIAN_EXTENSION to a native test build")
		quit(1)
		return
	output = ProjectSettings.globalize_path("res://../../build/gaussian/fixtures")
	DirAccess.make_dir_recursive_absolute(output)
	_budget_tests()
	var path := output.path_join("grid.ply")
	_camera_fixture(path, "sharp")
	_compare(path, "SHARP")
	var grid := Loader.new().read_for_display(path, false, 0, true)
	_check(grid.get("sharp_area", 0) > 0 and grid.get("resident", 0) == 512, "preserve two grids")
	var refused := Loader.new().read_for_display(path, true, 64, false, 255)
	_check(refused.get("error") == SceneProps.GAUSSIAN_FULL and not refused.has("cloud"), "reject a new file before reserving its atlases")
	var reduced := Loader.new().read_for_display(path, true, 64, false, 256)
	_check(reduced.resident == 256 and reduced.drawn == 64, "retain close-up detail within the remaining capacity")
	_check(grid.grid_overlap > 0 and reduced.placement and not grid.placement
		and reduced.bounds == grid.bounds, "retaining fewer grid samples preserves the source pivot")
	var full := Loader.new().read(path, 512)
	var saved: PackedByteArray = full.image.get_data()
	var converted := Loader.Native.generated(full)
	_check(converted.has("display") and converted.display.resident == 512 and converted.image.get_data() == saved, "generated CPU source survives compression")
	var scene := BenchScene.build(grid, path, Tier.HIGH, 1.0)
	_check(scene.info.stats.resident == 512 and scene.info.stats.textures == 3, "scene stats use resident data")
	scene.root.free()
	var malformed := output.path_join("bad.spz")
	_spz_fixture(malformed, 4, true)
	_check(Loader.new().read_for_display(malformed, false).has("error"), "bad SPZ directory rejected")
	for v in range(1, 5):
		path = output.path_join("data.spz")
		_spz_fixture(path, v)
		_compare(path, "SPZ v%d" % v)
	for colors in [false, true]:
		path = output.path_join("packed.ply")
		_compressed_fixture(path, colors)
		_compare(path, "Packed PLY " + str(colors))
	path = output.path_join("test.splat")
	_splat_fixture(path)
	_compare(path, "SPLAT")
	path = output.path_join("test.sog")
	_check(_sog_fixture(path), "create SOG")
	_compare(path, "SOG")
	if DisplayServer.get_name() != "headless":
		grid.drawn = 64
		grid.start_budget = 64
		await _inspection(grid)
		for mode in NativeRaster.Kernel.values():
			await _check_grid_coverage(grid, mode)
			if mode != NativeRaster.Kernel.EXACT:
				await _check_grid_coverage(grid, mode, FrameBudget.MIN_RADIUS)
				await _check_grid_coverage(grid, mode, FrameBudget.CLOSE_RADIUS)
		await _motion(grid)
		await _placements(output.path_join("grid.ply"))
	print("Native Gaussians: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)

func _settle(raster: NativeRaster) -> void:
	for i in 3: await process_frame
	for i in 300:
		if not raster._job.is_running(): break
		await process_frame

func _card(raster: NativeRaster, cancel: bool) -> void:
	var shot := preload("res://scripts/scene_import/scene_thumbnail.gd").new()
	shot.size = Vector2i(384, 216)
	shot.own_world_3d = true
	shot.transparent_bg = true
	var lens := Camera3D.new()
	lens.fov = 24.0
	shot.add_child(lens)
	root.add_child(shot)
	lens.current = true
	var frames: Array[Image] = []
	shot.capture(func(img: Image) -> void: frames.append(img), raster)
	if cancel: shot.free()
	for i in 200:
		await process_frame
		if not frames.is_empty() or cancel and i > 6: break
	if cancel:
		_check(frames.is_empty(), "closing a pending card cancels its callback")
		return
	_check(frames.size() == 1 and frames[0] and frames[0].get_pixel(192,108).a > .65,
		"a card behind the viewer is visible in the independent camera")
	await process_frame
	_check(not is_instance_valid(shot) and raster.drawn_count() == 0, "release the card without disturbing the live view")

func _exercise_viewer_budget() -> void:
	var budget := FrameBudget.new()
	budget.setup(400000, 1200000)
	budget.viewer_minimum = 300000
	budget.start_viewer(400000, true)
	budget.adaptive = true # Exercise the mobile timing windows on desktop.
	for i in 90: budget.observe_viewer(14, 12, budget.limit, budget.maximum)
	_check(budget.limit > 400000, "automatic increases available points on a fast chip")
	for i in 150: budget.observe_viewer(52, 45, budget.limit, budget.maximum)
	_check(budget.limit == budget.viewer_minimum, "a slow GPU stops at this device's starting budget")
	budget.start_viewer(870000, false)
	for i in 120: budget.observe_viewer(55, 52, budget.limit, budget.maximum)
	_check(budget.limit == 870000 and budget.radius == FrameBudget.FULL_RADIUS, "manual override is independent of frame rate")

func _viewer_boundaries(camera: Camera3D) -> void:
	var path := output.path_join("viewer-limits.splat")
	var bytes := PackedByteArray()
	bytes.resize(300_000 * 32)
	var tail := PackedFloat32Array([.85, .0005, .0005, .0005]).to_byte_array()
	tail.append_array(PackedByteArray([210, 30, 20, 240, 255, 128, 128, 128]))
	for i in 300_000:
		bytes.encode_float(32 * i, (i % 600 - 300) * .001)
		bytes.encode_float(32 * i + 4, (i / 600 - 250) * .001)
		for j in tail.size(): bytes[32 * i + 8 + j] = tail[j]
	for count in [99_999, 100_000, 100_001, 300_000]:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_buffer(bytes.slice(0, count * 32))
		file.close()
		var model := Loader.new().read_for_viewer(path, count == 100_001)
		_check(model.get("resident") == count, "native fixture " + str(count))
		if model.get("resident") != count: continue
		var view := NativeRaster.new()
		view.basis = Basis(Vector3.RIGHT, PI)
		view.prepare_viewer(model, func() -> Transform3D: return camera.global_transform)
		root.add_child(view)
		await _settle(view)
		var initial := mini(count, 100_000)
		_check((view.viewer_limit >= 0) == (count >= 100_000) and view.drawn_count() == initial and
			not view._budget.adaptive, "opening cap and slider boundary " + str(count))
		if count >= 100_000:
			view.set_viewer_limit(99_999)
			_check(view.point_limit() == 100_000 and view.default_point_limit() == 100_000, "reject below minimum")
			view.set_viewer_limit(count)
			await _settle(view)
			_check(view.drawn_count() == count and view.default_point_limit() == 100_000, "full endpoint " + str(count))
			view.set_viewer_limit(0)
			for i in 240: view._budget.observe_viewer(14, 8, 100_000, count)
			await _settle(view)
			_check(view.drawn_count() == 100_000 and not view._budget.adaptive, "reset stays at 100k with headroom")
		view.free()

func _inspection(grid: Dictionary) -> void:
	_exercise_viewer_budget()
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	var raster := NativeRaster.new()
	raster.basis = Basis(Vector3.RIGHT, PI)
	var display := grid.duplicate()
	var small := NativeRaster.new()
	var tiny := display.duplicate()
	small.prepare_viewer(tiny, func() -> Transform3D: return camera.global_transform)
	small.set_viewer_limit(1)
	_check(small.viewer_limit < 0 and small._budget.limit == tiny.resident and not small._budget.adaptive, "small model stays full")
	small.free()
	await _viewer_boundaries(camera)
	# Scale the threshold down only for the original small order/coverage fixture.
	raster.viewer_minimum = grid.start_budget
	raster.prepare_viewer(display, func() -> Transform3D: return camera.global_transform)
	_check(raster.viewer_limit == 0 and raster.point_limit() == grid.start_budget, "eligible viewer starts at its minimum")
	var other := NativeRaster.new()
	other.viewer_minimum = grid.start_budget
	other.prepare_viewer(grid.duplicate(), func() -> Transform3D: return camera.global_transform)
	other.set_viewer_limit(grid.resident)
	_check(other.point_limit() == grid.resident and raster.point_limit() == grid.start_budget,
		"manual settings are independent across models")
	other.set_viewer_limit(0)
	_check(other.viewer_limit == 0 and other.point_limit() == grid.start_budget, "reset restores the active model")
	other.free()
	raster.set_viewer_limit(display.resident)
	root.add_child(raster)
	await _settle(raster)
	var stats := raster.render_metrics()
	_check(not raster._budget.adaptive and stats.budget == display.resident and
		stats.kernel == NativeRaster.Kernel.EXACT, "inspection uses all resident points and original falloff")
	_check(stats.drawn > grid.drawn and stats.drawn == stats.candidates and
		raster.material_override.get_shader_parameter("point_count") == stats.drawn, "inspection submits all visible centres")
	_check(grid.drawn == 64 and grid.start_budget == 64, "inspection leaves decoration limits alone")
	var original_bytes := raster._visibility.front_bytes()
	var normal := Probe.apply(raster, display, "original")
	_check(raster.batch_size() == 128 and Probe.apply(raster, display, "live").has("error"),
		"small models stay on the original path and cannot pass as live wide runs")
	var expected := await Probe.capture(raster)
	_check(not expected.has("error") and expected.left != expected.right, "fixed cameras see distinct views")
	for mode in ["specialized", "stream", "wide", "pairs", "fused", "projection", "blend", "nostore", "unorm", "grouped", "spread"]:
		var test := Probe.apply(raster, display, mode)
		_check(not test.has("error") and test.order_sha == normal.order_sha, mode + " preserves source ID order")
		var batch := Probe.WIDE if mode in ["wide", "fused", "nostore", "unorm", "grouped", "spread"] else NativeRaster.Batch.SPLATS_PER_INSTANCE
		_check(raster.multimesh.visible_instance_count == ceili(float(stats.drawn) / batch), mode + " covers last batch")
		if mode == "fused": _check(test.pack_us == 0, "reuse static texture across views")
		var rendered := await Probe.capture(raster)
		_check(rendered == expected, mode + " preserves both RGBA images")
		if mode in Probe.COST_ONLY:
			_check(test.get("cost_only", false), "label diagnostic frames")
			Probe.begin_timing(raster, mode)
			var altered := await Probe.capture(raster)
			if mode in ["projection", "nostore"]:
				_check(altered.get("error", "") == "No rendered inspection pixels", mode + " has no color writes")
			else:
				_check(not altered.has("error") and altered != expected, "constant alpha only during cost probe")
		if mode in Probe.TILED:
			_check(test.has("scheduled_sha"), mode + " records the submitted order separately")
			raster.material_override.set_shader_parameter("tile_reference", Transform3D(Basis.IDENTITY, Vector3(5,0,0)))
			var outside := await Probe.capture(raster)
			_check(outside.get("error", "") == "No rendered inspection pixels", "reject fallback during preflight")
			Probe.begin_timing(raster, mode)
			_check(await Probe.capture(raster) == expected, "restore original order outside the certified pose")
	var invalid := PackedByteArray([255, 255, 255, 255])
	var color_bytes: PackedByteArray = display.color_image.get_data()
	_check(display.cloud.call(&"viewer_schedule", invalid, 1, invalid, 0).is_empty(), "reject malformed schedule")
	_check(display.cloud.call(&"viewer_pairs", invalid, color_bytes).is_empty(), "reject short paired atlas")
	_check(display.cloud.call(&"viewer_gather", color_bytes, invalid, 1, 4).is_empty(), "reject malformed draw indices")
	_check(display.cloud.call(&"viewer_gather", color_bytes, invalid, 2, 4).is_empty(), "reject short draw indices")
	_check(display.cloud.call(&"viewer_gather", invalid, raster._visibility.front_bytes(), 1, 4).is_empty(), "reject short atlas")
	Probe.apply(raster, display, "original")
	# Use a partial final batch, force a point-kernel switch, then exercise
	# the viewer's own selection binding without substituting a material.
	raster._wide_viewer = true
	raster.configure_kernel(NativeRaster.Kernel.POINTS, 2.4)
	_check(raster.batch_size() == 128 and raster.multimesh.visible_instance_count == ceili(float(stats.drawn) / 128),
		"point kernel always uses its original mesh width")
	raster.configure_kernel(NativeRaster.Kernel.EXACT, 2.4)
	var live := Probe.apply(raster, display, "live")
	_check(live.get("batch_size", 0) == 2048 and live.order_sha == normal.order_sha, "live viewer binds the last batch")
	_check(await Probe.capture(raster) == expected, "live material preserves both eyes")
	var old_updates := raster._visibility.updates
	raster._visibility.distance_lod = true
	raster._visibility.balanced = true
	await _settle(raster)
	var mid := Probe.apply(raster, display, "balanced")
	_check(raster._visibility.updates > old_updates and mid.get("order_sha", "") == normal.order_sha,
		"balanced preserves all nearby points")
	old_updates = raster._visibility.updates
	raster._visibility.balanced = false
	await _settle(raster)
	var near := Probe.apply(raster, display, "distance")
	_check(raster._visibility.updates > old_updates and near.get("order_sha", "") == normal.order_sha,
		"switching to distance policy reselects and retains every nearby point")
	_check(await Probe.capture(raster) == expected, "near stereo unchanged with distance policy")
	var raw := PackedByteArray()
	raw.resize(1280 * 1280 * 4)
	raw[3] = 255
	var faded := raw.duplicate()
	faded[3] = 0
	var difference := Probe.difference(raw, faded)
	_check(difference.holes == 1 and difference.changed == 1 and difference.peak == 255,
		"distance preflight catches a missing opaque pixel")
	for percent in [50, 75, 25, 85]:
		var target := roundi(display.resident * percent * .01)
		raster.set_viewer_limit(target)
		await _settle(raster)
		_check(raster.drawn_count() == mini(target, stats.candidates) and not raster._budget.adaptive and
			raster.material_override.get_shader_parameter("tail_floor") == 0.0, "slider total applies at " + str(percent))
	raster.set_viewer_limit(0)
	_check(raster.viewer_limit == 0 and raster.point_limit() == grid.start_budget, "restore fixed default")
	raster.set_viewer_limit(display.resident)
	raster.set_viewer_limit(display.resident + 1)
	await _settle(raster)
	_check(not raster._visibility.distance_lod and raster.viewer_limit == display.resident and
		raster._visibility.front_bytes() == original_bytes, "fine and invalid selections preserve every visible point and its order")
	_check(await Probe.capture(raster) == expected, "slider maximum restores both eyes exactly")
	camera.rotate_y(PI)
	await _settle(raster)
	_check(raster.drawn_count() == 0 and raster.multimesh.visible_instance_count == 0, "inspection still culls outside both eyes")
	camera.rotate_y(-PI)
	await _settle(raster)
	_check(raster.multimesh.visible_instance_count == 1 and raster.drawn_count() == stats.drawn,
		"turning back restores the partial batch and every visible splat")
	raster.free()
	camera.free()

func _motion(grid: Dictionary) -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	var raster := NativeRaster.new()
	raster.basis = Basis(Vector3.RIGHT, PI)
	raster.prepare(grid, func() -> Transform3D: return camera.global_transform)
	root.add_child(raster)
	await _settle(raster)
	var start := raster.render_metrics()
	_check(start.drawn == 64 and start.native and start.groups > 0, "fixed cap")
	_check(start.uploads == 1, "initial upload")
	await _settle(raster)
	_check(raster.render_metrics().updates == start.updates, "stationary eyes reuse order")
	for mode in [NativeRaster.Kernel.POINTS, NativeRaster.Kernel.COMPACT, NativeRaster.Kernel.EXACT]:
		raster.configure_kernel(mode, 2.05)
		await _settle(raster)
		var primitive := Mesh.PRIMITIVE_POINTS if mode == NativeRaster.Kernel.POINTS else Mesh.PRIMITIVE_TRIANGLES
		_check((raster.multimesh.mesh as ArrayMesh).surface_get_primitive_type(0) == primitive and
			raster.render_metrics().updates == start.updates and raster.drawn_count() == 64, "switch the kernel without resorting")
		_check(raster.material_override.get_shader_parameter("point_count") == 64 and
			raster.material_override.get_shader_parameter("order_data") == raster._order_texture, "preserve live uniforms")
	raster.configure_kernel(NativeRaster.Kernel.GRID, 1.70)
	await _settle(raster)
	var focused := raster.render_metrics()
	raster.configure_kernel(NativeRaster.Kernel.GRID_QUAD, 1.70)
	await _settle(raster)
	_check(focused.updates > start.updates and raster.render_metrics().updates == focused.updates
		and raster.drawn_count() == 64, "changing the grid primitive reuses the focused order")
	raster.configure_kernel(NativeRaster.Kernel.EXACT, 2.05)
	await _settle(raster)
	camera.position.x = 8
	await _settle(raster)
	_check(raster.drawn_count() == 0 and raster.multimesh.visible_instance_count == 0, "translation culls all")
	await _card(raster, false)
	await _card(raster, true)
	camera.position.x = 0
	await _settle(raster)
	_check(raster.drawn_count() == 64, "translation restores visible points")
	_check(raster.material_override.get_shader_parameter("point_count") == 64 and raster.multimesh.visible_instance_count > 0,
		"returning from an empty view rebinds the count without a new texture")
	var sharp: bool = raster._sharp
	var available: int = raster._visibility.candidates
	raster._sharp = true
	raster._visibility.candidates = 65
	raster._bind_selection(raster.material_override)
	_check(raster.material_override.get_shader_parameter("tail_floor") == .0625, "sampling can start at an unchanged point count")
	raster._visibility.candidates = 64
	raster._bind_selection(raster.material_override)
	_check(raster.material_override.get_shader_parameter("tail_floor") == 0.0, "restore full coverage at the same draw count")
	raster._visibility.candidates = available
	raster._sharp = sharp
	raster._bind_selection(raster.material_override)
	_check(raster.render_metrics().uploads == start.uploads, "invisible interval and return reuse the same order texture")
	raster._budget.limit = 32
	await _settle(raster)
	_check(raster.drawn_count() == 32 and raster.render_metrics().uploads == start.uploads + 1,
		"a changed selection updates the existing texture")
	_check(raster.material_override.get_shader_parameter("point_count") == 32, "a partial batch updates the count independently of the order texture")
	camera.fov = 25
	await _settle(raster)
	_check(raster.render_metrics().updates >= start.updates + 3, "projection changes resubmit")
	raster.scale = Vector3.ONE * 1.4
	await _settle(raster)
	_check(raster.render_metrics().updates >= start.updates + 4, "scale changes resubmit")
	raster.rotation.y = PI
	raster._process(.01)
	raster.free()
	camera.free()

func _wait_props(props: SceneProps) -> void:
	for step in 300:
		if not props.busy: return
		await process_frame
	_check(false, "prop import finished")

func _group_order(props: SceneProps) -> int:
	for step in 3:
		props._gaussian_budget._next = 0
		await process_frame
		for item in props.items: await _settle(item.gaussian)
	var drawn := 0
	for item in props.items: drawn += item.gaussian.drawn_count()
	return drawn

class SampleHost extends Node:
	var display: Node
	func _head_tracked() -> bool: return true
	func _input_focused() -> bool: return true
	func render_fraction() -> float: return 1.0

func _placements(path: String) -> void:
	var props := SceneProps.new()
	root.add_child(props)
	props.setup(null)
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.current = true
	props.head_source = func() -> Transform3D: return camera.global_transform
	var settings := props.limits(Tier.HIGH)
	var low := props.limits(Tier.LOW)
	_check(low.count == 6 and settings.count == 8 and low.splats == 120_000 and settings.splats == 300_000, "maintain the shared model count and native per-item caps")
	_check(props.gaussian_file_limit("data.PLY", Tier.LOW) == Loader.MAX_BYTES and
		props.gaussian_file_limit("data.splat", Tier.LOW) == Loader.MAX_BYTES, "stream large raw props in bounded batches")
	_check(props.gaussian_file_limit("data.spz", Tier.LOW) == low.file_bytes and
		props.gaussian_file_limit("data.sog", Tier.LOW) == low.file_bytes and low.file_bytes < Loader.MAX_BYTES, "preserve compressed file and mesh limits")
	_check(settings.total_splats >= 4 * settings.splats and settings.visible_splats < settings.total_splats, "placement and frame limits are independent")
	_check(low.resident_splats == 1_920_000 and settings.resident_splats == 4_800_000, "four independent close-up reserves per tier")
	settings.merge({"splats": 128, "total_splats": 1024, "resident_splats": 512, "visible_splats": 192}, true)
	props.limit_override = settings
	var facing := Transform3D(Basis.IDENTITY, Vector3(0,0,-1.1))
	for i in 4:
		props.add(path, Tier.HIGH, Transform3D.IDENTITY, "grid", "gaussian", facing)
		await _wait_props(props)
		_check(props.items.size() == i+1 and props.error.is_empty(), "shared prop %d" % i)
	if props.items.size() != 4:
		props.free()
		camera.free()
		return
	var first: NativeRaster = props.items[0].gaussian
	var copy: NativeRaster = props.items[1].gaussian
	_check(props.resident_splats() == 512 and props.splats() == 512, "one resident grid charged once")
	var shared := first.shared_model()
	_check(shared.cloud == copy._visibility.cloud and shared.shapes == copy.shared_model().shapes and shared.colors == copy.shared_model().colors, "shared geometry and GPU textures")
	_check(not shared.has("shape_image") and not shared.has("color_image") and not shared.has("points"), "no retained import images or ground data")
	_check(first._order_texture != copy._order_texture and first._visibility != copy._visibility, "independent view orders")
	_check(await _group_order(props) == 192, "visible copies share the exact cap")
	_check(props.drawn_splats() == 192 and props.splats() == 512, "decoration page and placement reservations have independent counters")
	props.add(path, Tier.HIGH, Transform3D.IDENTITY, "other", "gaussian", facing)
	_check(not props.busy and not props._gaussian_thread and props._gaussian_load.is_empty(), "reject before allocating a fifth full source")
	await _wait_props(props)
	_check(props.error == SceneProps.GAUSSIAN_FULL and props.items.size() == 4, "reject a distinct asset exceeding resident memory")
	for i in range(1, 4): props.items[i].node.position.z = 4
	_check(await _group_order(props) == 128 and copy.drawn_count() == 0, "turning away releases budget to front prop")
	var readout := props.snapshot()
	_check(readout.drawn_splats == 128 and readout.reserved_splats == 512 and readout.resident_splats == 512,
		"culled copies leave the frame count without releasing their data")
	_check(first._visibility.selected == 128 and first._visibility.updates > 1, "front prop regains detail")
	camera.rotation.y = PI
	var back := await _group_order(props)
	# A culled view can ask for up to three points (192 / 4 / 16)
	# before the total is apportioned to all four views.
	_check(back >= 189 and back + first._budget.limit == 192 and first.drawn_count() == 0 and copy.drawn_count() > 0,
		"turning back preserves independent ordering (%d, front %d, back %d)" % [back, first.drawn_count(), copy.drawn_count()])
	var host := SampleHost.new()
	host.display = host
	var scene_bench := preload("res://scripts/scene_import/gaussian_bench.gd").new()
	var prior := props.global_transform
	var prior_adaptive := props._gaussian_budget.controller.adaptive
	var stats := await scene_bench.measure(props, camera, {"seconds": .2, "warmup": .1,
		"budget": 16, "quality": .25, "sweep": 10, "z": 2, "radius": 1.0}, host, true)
	_check(stats.get("reserved_splats") == 512 and stats.get("reused") == 3 and stats.get("points", [0])[0] >= 189,
		"read live placements without overriding the cap")
	_check(props.global_transform == prior and props._gaussian_budget.controller.adaptive == prior_adaptive
		and props._gaussian_budget.controller.radius != 1.0, "sampling cannot move or reconfigure saved decorations")
	host.free()
	props.remove(props.items[0])
	_check(props.resident_splats() == 512 and props.items.size() == 3, "removing first copy preserves shared data")
	props.add(path, Tier.HIGH, Transform3D.IDENTITY, "grid", "gaussian", facing)
	props.clear()
	await process_frame
	_check(props.items.is_empty() and props.resident_splats() == 0 and not props.busy and not props._gaussian_budget, "clear cancels reuse and releases the pool")
	props.free()
	camera.free()
