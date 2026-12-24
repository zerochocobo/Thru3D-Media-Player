extends RefCounted
## Instrument the actual scene node in the isolated QUEST benchmark app.
## Inputs are local, disposable assets in this package's private files folder.
const Source := preload("res://scripts/model_viewer/gaussian_file.gd")
const Scene := preload("res://scripts/scene_import/scene_import_gaussian.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Timing := preload("res://scripts/background_resource_budget.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")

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
	var worker := Thread.new()
	var build := func() -> Dictionary:
		var model: Dictionary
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
	return worker.wait_to_finish()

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
	if not placed:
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
