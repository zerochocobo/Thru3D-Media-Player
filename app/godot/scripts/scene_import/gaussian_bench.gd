extends RefCounted
## Instrument the actual scene node in the isolated QUEST benchmark app.
## Inputs are local, disposable assets in this package's private files folder.
const Source := preload("res://scripts/model_viewer/gaussian_file.gd")
const Scene := preload("res://scripts/scene_import/scene_import_gaussian.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Timing := preload("res://scripts/background_resource_budget.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const Probe := preload("res://scripts/scene_import/gaussian_probe.gd")
var _inspection := {}

func load_props(host: Node, command: Dictionary) -> Dictionary:
	var filename := str(command.file)
	if filename != filename.get_file() or not filename.get_extension().to_lower() in Source.EXTENSIONS:
		return {"error": "Invalid test asset"}
	var path := ProjectSettings.globalize_path("user://" + filename)
	var tier := Budget.LOW if command.get("low", false) else Budget.HIGH
	var props := Props.new()
	host.add_child(props)
	props.setup(host)
	var camera: Node3D = host.xr_camera
	props.head_source = func() -> Transform3D: return camera.global_transform
	props.global_transform = camera.global_transform
	var n := clampi(int(command.copies), 1, 8)
	var limits := props.limits(tier).duplicate()
	if command.has("prop_cap"):
		limits.splats = clampi(int(command.prop_cap), 30000, 600000)
		limits.total_splats = mini(2_400_000, n * limits.splats)
		limits.resident_splats = limits.total_splats * Source.Native.PROP_RESERVE
		props.limit_override = limits
	var span := float(command.get("size", 1.35))
	for i in n:
		var source_id := "fixture%d" % i if command.get("distinct", false) else "fixture"
		props.add(path, tier, camera.global_transform, source_id, "gaussian", Transform3D.IDENTITY)
		while props.busy: await host.get_tree().process_frame
		if not str(props.error).is_empty() or props.items.size() != i + 1:
			var failure := {"error": str(props.error), "placed": props.items.size()}
			props.queue_free()
			return failure
		var item: Dictionary = props.items[i]
		var width := mini(3, n)
		var row := i / width
		var x := (i % width - .5 * (width - 1)) * span * .84
		var y := (.5 * (ceili(float(n) / width) - 1) - row) * span * .86
		if command.get("around", false):
			var spin := Basis(Vector3.UP, i * TAU / n)
			item.node.transform = Transform3D(spin.scaled(Vector3.ONE * span / item.longest), spin * Vector3(0,0,-1.9))
		else:
			item.node.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * span / item.longest), Vector3(x,y,-1.9))
	return {"root": props}

func load_scene(owner: Node, command: Dictionary) -> Dictionary:
	var filename := str(command.file)
	if filename != filename.get_file() or not filename.get_extension().to_lower() in Source.EXTENSIONS:
		return {"error": "Invalid test asset"}
	var path := ProjectSettings.globalize_path("user://" + filename)
	var cap := clampi(int(command.get("baseline", 0)), 0, 1_200_000)
	var low := bool(command.get("low", false))
	var inspect := command.has("inspection")
	if inspect and (cap > 0 or not command.inspection in Probe.MODES or
			not command.get("pose", "open") in ["open", "hand", "max", "distant", "middle", "large_far", "close"]):
		return {"error": "Invalid inspection"}
	var worker := Thread.new()
	var build := func() -> Dictionary:
		var model: Dictionary
		if inspect:
			return Source.new().read_for_viewer(path, low)
		if cap > 0:
			model = Source.new().read(path, cap)
			if not model.has("error"): model["drawn"] = model.points.size()
		else:
			model = Source.new().read_for_display(path, low, 0, true)
		if model.has("error"): return model
		if cap == 0 and not model.has("cloud"): return {"error": "Native renderer unavailable"}
		return Scene.build(model, path, Budget.LOW if low else Budget.HIGH, 1.0)
	if worker.start(build, Thread.PRIORITY_LOW) != OK: return {"error": "Cannot start import"}
	while worker.is_alive(): await owner.get_tree().process_frame
	var result: Dictionary = worker.wait_to_finish()
	if not inspect or result.has("error"): return result
	if not result.has("cloud"): return {"error": "Native viewer unavailable"}
	_inspection = result
	var node := Node3D.new()
	var visual := Raster.new()
	visual.name = "Splats"
	var fixed_head := func() -> Transform3D: return Transform3D.IDENTITY
	if command.inspection in ["live", "distance", "balanced", "flow", "half", "q75"]:
		visual.prepare_viewer(result, fixed_head)
		if command.inspection in ["distance", "balanced"] and not result.cloud.has_method(&"viewer_distance"):
			visual.free()
			node.free()
			_inspection = {}
			return {"error": "No automatic viewer distance policy"}
	else: visual.prepare_viewer(result, fixed_head, false)
	visual.set_viewer_limit(int(result.resident))
	node.add_child(visual)
	return {"root": node}

func _freeze(root: Node3D, visual: Raster, command: Dictionary, pose: Transform3D) -> Dictionary:
	# Sort in a reproducible coordinate system, independent of tracking
	# jitter between runs. XR still draws both eyes with the live matrices.
	root.global_transform = Transform3D.IDENTITY
	var bounds: AABB = _inspection.bounds
	var longest := bounds.size[bounds.size.max_axis_index()]
	var basis := Basis(Vector3.RIGHT, Vector3.DOWN, Vector3.FORWARD) if _inspection.get("camera_frame", true) else Basis.IDENTITY
	var scale := 1.0
	var offset := Vector3.ZERO
	match command.get("pose", "open"):
		"distant": offset.z = -5.0
		"middle": offset.z = -3.0
		"close":
			# Move up to the upper centre of the SHARP sample. Keep the
			# actual XR optics so the frustum can never artificially narrow.
			offset = Vector3(.018, -.125, .49)
		"large_far":
			scale = 4.0
			offset.z = -6.0
		"hand":
			scale = 0.3 / longest
			offset = Vector3(0, -0.35, -0.55) - basis * bounds.get_center() * scale
		"max":
			scale = minf(10.0, 8.0 / longest)
			offset.z = bounds.position.z * scale - maxf(bounds.position.z, .45)
	visual.transform = Transform3D(basis * scale, offset)
	var reference := {}
	var before := {"collect": true}
	var calibration := {}
	if command.inspection == "flow":
		# The fixed origin is for the two offscreen readbacks only. Let the
		# controller see the real XR workload at the same pose used for timing.
		var fixed_head := visual.head_provider
		root.global_transform = pose
		visual.head_provider = func() -> Transform3D: return pose
		# Only the historical flow experiment enables feedback. A reset in the
		# normal viewer stays at its fixed default, even with GPU headroom.
		visual.set_viewer_limit(0)
		visual._budget.start_viewer(visual.point_limit(), true)
		if not visual._budget.adaptive: return {"error": "Viewer feedback unavailable"}
		calibration["start"] = visual.point_limit()
		await visual.get_tree().create_timer(7.0).timeout
		if not is_instance_valid(visual): return {"error": "Lost viewer"}
		calibration["limit"] = visual.point_limit()
		calibration["frame_ms"] = visual._budget.frame_ms
		calibration["gpu_ms"] = visual._budget.gpu_ms
		calibration["changes"] = visual._budget.changes
		if calibration.frame_ms <= 0: return {"error": "No viewer calibration frames"}
		visual.set_viewer_limit(int(_inspection.resident))
		visual._budget.changes = 0
		# Finish any selection with the real-world pose before taking the
		# canonical full reference. Rebuild even if feedback reached full.
		if not await _settle_viewer(visual): return {"error": "Unsettled viewer calibration"}
		visual.head_provider = fixed_head
		root.global_transform = Transform3D.IDENTITY
		visual._visibility._last_budget = -1
	if command.inspection in ["distance", "balanced", "flow", "half", "q75"]:
		if not command.get("capture", false): return {"error": "Distance test requires stereo preflight"}
		if not await _settle_viewer(visual): return {"error": "Unsettled full reference"}
		reference = Probe.apply(visual, _inspection, "live")
		if reference.has("error"): return reference
		reference["pixels"] = await Probe.capture(visual, before)
		if reference.pixels.has("error"): return reference.pixels
		if command.inspection in ["distance", "balanced"]:
			visual._visibility.distance_lod = true
			visual._visibility.balanced = command.inspection == "balanced"
		elif command.inspection == "flow":
			visual.set_viewer_limit(int(calibration.limit))
		else:
			var fraction := .5 if command.inspection == "half" else .75
			visual.set_viewer_limit(roundi(_inspection.resident * fraction))
	if not await _settle_viewer(visual): return {"error": "Viewer never settled"}
	var report := await _measure_frozen(visual, command, scale, reference, before)
	if not calibration.is_empty(): report["calibration"] = calibration
	return report

static func _settle_viewer(visual: Raster) -> bool:
	var settled := 0
	for i in 180:
		await RenderingServer.frame_post_draw
		if not is_instance_valid(visual): return false
		settled = 0 if visual._job.is_running() or not visual.drawn_count() else settled + 1
		if settled >= 2: break
	return settled >= 2

func _measure_frozen(visual: Raster, command: Dictionary, scale: float, reference: Dictionary, before: Dictionary) -> Dictionary:
	visual.set_process(false)
	var result := Probe.apply(visual, _inspection, command.inspection)
	_inspection = {}
	if result.has("error"): return result
	if command.get("capture", false):
		var after := {"collect": not reference.is_empty()}
		var pixels := await Probe.capture(visual, after)
		if pixels.has("error"): return pixels
		result["pixels"] = pixels
		if not reference.is_empty():
			result["reference"] = reference
			result["difference"] = {}
			for side in ["left","right"]:
				result.difference[side] = Probe.difference(before[side], after[side])
	if command.inspection in Probe.COST_ONLY or command.inspection in Probe.TILED:
		if not result.has("pixels"): return {"error": "Cost probes require stereo preflight"}
		Probe.begin_timing(visual, command.inspection)
	result["scale"] = scale
	result["msaa"] = visual.get_viewport().msaa_3d
	result["eye_size"] = str(XRServer.primary_interface.get_render_target_size())
	return result

## Check the predicted XR views separately from the two fixed captures.
## The shader still makes the final decision for each actual eye matrix.
static func _tile_pose_valid(camera: Node3D, pose: Transform3D, model: Transform3D) -> bool:
	var xr := XRServer.primary_interface
	if not xr or xr.get_view_count() != 2: return false
	var origin: Transform3D = camera.get_parent().global_transform
	var size := xr.get_render_target_size()
	var bound := model.basis.x.length() * .019
	for eye in 2:
		var view := xr.get_transform_for_view(eye, origin)
		var projection := xr.get_projection_for_view(eye, 1.0, .05, 100.0)
		var focal := .5 * minf(size.x * absf(projection.x.x), size.y * absf(projection.y.y))
		var mv := view.affine_inverse() * pose * model
		var change := (mv.origin - model.origin).abs()
		if focal < 256 or change.x >= .055 or change.y >= .020 or change.z >= .020: return false
		for axis in 3:
			if mv.basis[axis].distance_to(model.basis[axis]) >= bound: return false
	return true

static func _summary(data: PackedFloat32Array) -> Array:
	if data.is_empty(): return []
	data.sort()
	return [data[data.size() / 2], data[int(data.size() * .95)], data[data.size() - 1]]

## In-place samples only read the live decoration pool. Never move or
## override properties on nodes the user can actually save.
func measure(root: Node3D, camera: Node3D, command: Dictionary, host: Node, placed := false) -> Dictionary:
	var rasters: Array[Raster] = []
	if root is Props:
		for item in root.items:
			if item.has("gaussian"): rasters.append(item.gaussian)
		if rasters.is_empty(): return {"error": "No Gaussian decorations"}
	else:
		rasters.append(root.get_node("Splats"))
	var raster := rasters[0]
	var pool = root._gaussian_budget if root is Props else null
	var pose := root.global_transform
	var experiment := {}
	if not _inspection.is_empty():
		pose = camera.global_transform
		experiment = await _freeze(root, raster, command, pose)
		if experiment.has("error"): return experiment
		root.global_transform = pose
	elif not placed:
		var cap := int(command.get("budget", 0))
		var radius := clampf(float(command.get("radius", 2.4)), .5, 3.5)
		if pool:
			pool.controller.adaptive = cap <= 0
			if cap > 0: pool.controller.limit = mini(cap, pool.controller.maximum)
			if command.has("radius"): pool.controller.radius = radius
		for visual in rasters:
			if visual._budget:
				visual._budget.adaptive = cap <= 0
				if not pool and cap > 0: visual._budget.limit = mini(cap, visual._budget.maximum)
				if command.has("kernel") or command.has("radius"):
					visual.configure_kernel(clampi(int(command.get("kernel", visual._kernel)), 0, Raster.Kernel.GRID_QUAD),
						radius if command.has("radius") else visual._budget.radius)
				visual._visibility.quality = clampf(float(command.get("quality", 1.25)), .1, 8.0)
		var basis := Basis(Vector3.UP, deg_to_rad(float(command.get("yaw", 0.0))))
		var offset := Vector3(float(command.get("x", 0.0)), float(command.get("y", 0.0)), float(command.get("z", 0.0)))
		pose = camera.global_transform * Transform3D(basis, offset)
		root.global_transform = pose
	var duration := int(1000000 * clampf(float(command.get("seconds", 6)), .2, 90))
	var warmup := int(1000000 * clampf(float(command.get("warmup", 2)), .1, 30))
	var sweep := deg_to_rad(float(command.get("sweep", 0.0)))
	var walk := float(command.get("walk", 0.0))
	var dolly := float(command.get("dolly", 0.0))
	var tracked := true
	var tiled: bool = command.get("inspection", "") in Probe.TILED
	var outside_pose := 0
	var next_check := warmup
	var history := []
	var controller = pool.controller if pool else raster._budget
	var min_fraction := 1.0
	var support := PackedFloat32Array()
	var platform := Engine.get_singleton("QuestPlayer") if Engine.has_singleton("QuestPlayer") else null
	var timer := Timing.new()
	var start := Time.get_ticks_usec()
	var last := start
	var samples := PackedFloat32Array()
	var gpu := PackedFloat32Array()
	var points := PackedFloat32Array()
	var workers := PackedFloat32Array()
	var uploads := PackedFloat32Array()
	var changes := -1
	var over := 0
	var rate := timer.refresh_rate()
	var target := 1000.0 / (rate if rate >= 30 else 72.0)
	while is_instance_valid(root) and not root.is_queued_for_deletion():
		var now := Time.get_ticks_usec()
		var elapsed := now - start
		if elapsed >= duration + warmup: break
		if placed:
			for visual in rasters:
				if not is_instance_valid(visual) or visual.is_queued_for_deletion():
					timer.stop_measurement()
					return {"error": "Decorations changed during measurement"}
		elif sweep != 0.0 or walk != 0.0 or dolly != 0.0:
			var t := float(elapsed) * .000001
			var delta_pos := Vector3(walk * sin(t * 2.0), 0, dolly * .5 * (1.0 - cos(t)))
			root.global_transform = pose * Transform3D(Basis(Vector3.UP, sweep * sin(t)), delta_pos)
		var gpu_ms := timer.native_gpu_ms(platform, now) if platform else 0.0
		if elapsed >= warmup:
			if tiled and not _tile_pose_valid(camera, pose, raster.transform): outside_pose += 1
			if not experiment.is_empty() and (not host._bench_ignore_hands or host.recent_menu.visible
					or host.video.has_active_presentation() or host.photo_active):
				timer.stop_measurement()
				return {"error": "Unexpected input, menu or media during inspection"}
			if elapsed >= next_check:
				tracked = tracked and host._head_tracked() and host._input_focused()
				min_fraction = minf(min_fraction, host.display.render_fraction())
				if controller and raster._visibility:
					var area := 0.0
					var visible := 0
					for visual in rasters:
						area += visual._visibility.projected_area
						visible += visual.drawn_count()
					history.append({"ms": (elapsed - warmup) / 1000, "gpu_ms": gpu_ms, "limit": controller.limit,
						"radius": controller.radius, "drawn": visible, "area": area})
				next_check = elapsed + 500000
			support.append(raster._radius)
			var wall := float(now - last) * .001
			samples.append(wall)
			if wall > target * 1.36: over += 1
			var total_points := 0
			for visual in rasters: total_points += visual.drawn_count()
			points.append(total_points)
			if gpu_ms > 0.0 and gpu_ms < 250.0: gpu.append(gpu_ms)
			if raster._visibility and changes != raster._visibility.updates:
				changes = raster._visibility.updates
				workers.append(raster._visibility.worker_us * .001)
				uploads.append(raster._upload_us * .001)
		last = now
		await root.get_tree().process_frame
	timer.stop_measurement()
	if not is_instance_valid(root): return {"error": "Scene cleared"}
	var stats := raster.render_metrics()
	stats.merge(experiment)
	if tiled: stats["outside_pose"] = outside_pose
	if root is Props:
		stats["resident_total"] = root.resident_splats()
		stats["reserved_splats"] = root.splats()
		stats["reused"] = root.items.filter(func(item: Dictionary) -> bool: return item.has("gaussian") and item.cached).size()
	if pool:
		stats["view_budget"] = int(pool.controller.limit)
		stats["changes"] = int(pool.controller.changes)
	stats["models"] = rasters.map(func(r: Raster) -> Dictionary: return r.render_metrics())
	var total := 0.0
	for sample in samples: total += sample
	stats.merge({"fps": samples.size() * 1000.0 / maxf(1.0, total), "hz": rate, "frames": samples.size(),
		"late": over, "wall": _summary(samples), "gpu": _summary(gpu), "points": _summary(points),
		"history": history, "support": _summary(support), "tracked": tracked, "min_fraction": min_fraction,
		"worker": _summary(workers), "upload": _summary(uploads), "sort_samples": workers.size()})
	return stats
