extends "res://tests/test_gaussian_viewer.gd"
## Drive the real desktop GL path. File arguments come from tools/gaussian/quality.py.
## Keep all source-specific images in the run's build directory.
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const Probe := preload("res://scripts/scene_import/gaussian_probe.gd")
const ANGLES := {"front": 66, "zoom": 30, "side": 37, "far": 37}
const POSITIONS := {"front": Vector3.ZERO, "zoom": Vector3.ZERO,
	"side": Vector3(0.12, 0, 0.08), "far": Vector3(0, 0, 1.1)}
const MODES := {"exact": Raster.Kernel.EXACT, "quad": Raster.Kernel.COMPACT, "point": Raster.Kernel.POINTS,
	"grid": Raster.Kernel.GRID, "gridquad": Raster.Kernel.GRID_QUAD}
const DETAIL := ["portrait", "detail", "inspect_l", "inspect_r", "tilt", "framed", "open", "zoom_l", "zoom_r", "max_l", "max_r"]

var _reference_bounds: AABB

# Parallel desktop cameras share one centre-eye selection, including the
# production stereo guard. Only the draw matrix changes between the eyes.
class StereoSelection:
	extends "res://scripts/model_viewer/gaussian_visibility.gd"
	var projection: Projection

	func _lens(viewport: Viewport) -> void:
		projection = viewport.get_camera_3d().get_camera_projection()
		_project(viewport.get_visible_rect().size, null, self)

	func get_projection_for_view(_side: int, _aspect: float, _near: float, _far: float) -> Projection:
		return projection

	func get_transform_for_view(side: int, _origin: Transform3D) -> Transform3D:
		return Transform3D(Basis.IDENTITY, Vector3(-.032 if side == 0 else .032, 0, 0))

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 3 or not Loader.Native.available() or DisplayServer.get_name() == "headless":
		push_error("Use tools/gaussian/quality.py with a native extension and a graphics device")
		quit(1)
		return
	output = args[1]
	var cam := Camera3D.new()
	root.add_child(cam)
	cam.current = true
	root.transparent_bg = true
	if OS.get_environment("THRU_GAUSSIAN_MSAA4") == "1":
		root.msaa_3d = Viewport.MSAA_4X
	RenderingServer.set_default_clear_color(Color(0, 0, 0, 0))
	if OS.get_environment("THRU_GAUSSIAN_PROFILE") == "1":
		RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	for spec in ["reference"] + Array(args.slice(2)):
		if not await _render(cam, args[0], spec):
			quit(1)
			return
	quit(0)

func _render(cam: Camera3D, path: String, spec: String) -> bool:
	var native := spec != "reference"
	var mode := spec.get_slice("_", 0)
	if mode == "repeat": mode = "original"
	var inspection := mode == "full" or mode in Probe.MODES
	var fixed := native and not inspection
	var limit := int(spec.get_slice("_", 1)) if fixed else 1200000
	var placement := int(spec.get_slice("_", 3)) if fixed else 0
	var loader := Loader.new()
	var data := loader.read_for_display(path, false, placement) if native else loader.read(path, limit)
	if data.has("error") or native and not data.has("cloud"):
		push_error(str(data.get("error", "Missing native path")))
		return false
	if not native and data.count > limit:
		push_error("Reference must fit in the full display budget")
		return false
	if fixed:
		data.drawn = mini(data.drawn, limit)
		data.start_budget = data.drawn
	var visual := Raster.new()
	if data.get("camera_frame", true): visual.basis = Basis(Vector3.RIGHT, Vector3.DOWN, Vector3.FORWARD)
	var head_pose := func() -> Transform3D: return cam.global_transform
	if inspection:
		visual.prepare_viewer(data, head_pose, mode in ["live", "distance", "balanced", "half", "q75"])
		var share := .5 if mode == "half" else .75 if mode == "q75" else 1.0
		visual.set_viewer_limit(roundi(data.resident * share))
		visual._visibility.distance_lod = mode in ["distance", "balanced"]
		visual._visibility.balanced = mode == "balanced"
	else: visual.prepare(data, head_pose)
	var presets := OS.get_environment("THRU_GAUSSIAN_PRESETS") == "1"
	if native and (presets or OS.get_environment("THRU_GAUSSIAN_DETAIL") == "1"):
		var stereo := StereoSelection.new()
		stereo.full_detail = visual._visibility.full_detail
		stereo.distance_lod = visual._visibility.distance_lod
		stereo.balanced = visual._visibility.balanced
		stereo.setup(visual.shared_model())
		visual._visibility = stereo
		visual._job = stereo
	root.add_child(visual)
	if fixed:
		var kernel: int = Raster.mobile_kernel(data) if mode == "viewer" else MODES[mode]
		visual.configure_kernel(kernel, float(spec.get_slice("_", 2)))
	var ok := true
	var source_axes := visual.basis
	if not native: _reference_bounds = data.bounds
	var views := ANGLES.keys()
	if OS.get_environment("THRU_GAUSSIAN_PLACED") == "1":
		views.append_array(["placed", "enlarged", "left", "right", "aim_left", "aim_right", "eye_left", "eye_right"])
	if OS.get_environment("THRU_GAUSSIAN_DETAIL") == "1": views = DETAIL.duplicate()
	if presets: views = ["hand", "open", "max"]
	if OS.get_environment("THRU_GAUSSIAN_DISTANCE") == "1": views = ["distant", "middle", "large_far", "open", "hand", "max"]
	for view in views:
		if presets:
			cam.transform = Transform3D.IDENTITY
			cam.fov = 86
			var longest := _reference_bounds.size[_reference_bounds.size.max_axis_index()]
			var scale := 1.0
			var offset := Vector3.ZERO
			if view == "distant": offset.z = -5.0
			elif view == "middle": offset.z = -3.0
			elif view == "large_far":
				scale = 4.0
				offset.z = -6.0
			elif view == "hand":
				scale = .3 / longest
				offset = Vector3(0, -.35, -.55) - source_axes * _reference_bounds.get_center() * scale
			elif view == "max":
				scale = minf(10., 8. / longest)
				offset.z = _reference_bounds.position.z * scale - maxf(_reference_bounds.position.z, .45)
			visual.transform = Transform3D(source_axes * scale, offset)
		elif view in DETAIL:
			visual.transform = Transform3D(source_axes, Vector3.ZERO)
			# Inspect the upper centre of a camera grid, including a parallel
			# stereo pair near the surface and a view across the same edges.
			var pivot := Vector3(-.030, .19, -.69)
			var head := Vector3.ZERO
			var shift := 0.0
			cam.fov = 86
			if view == "detail": cam.fov = 27
			if view == "open": pivot = Vector3.FORWARD
			if view in ["zoom_l", "zoom_r", "max_l", "max_r"]:
				var near_z := _reference_bounds.position.z
				var factor := minf(10.0, 8.0 / _reference_bounds.size[_reference_bounds.size.max_axis_index()]) if str(view).begins_with("max") else 1.6
				visual.basis = source_axes.scaled(Vector3.ONE * factor)
				visual.position.z = near_z * factor - maxf(near_z, .45)
				pivot = visual.position + Vector3(-.022, .16, -.54) * factor
				shift = -.032 if str(view).ends_with("_l") else .032
			if view in ["inspect_l", "inspect_r", "tilt"]:
				head = Vector3(-.018, .125, -.43)
				shift = -.032 if view == "inspect_l" else .032
				if view == "tilt": head.x += .12
			if view == "framed":
				var extent := _reference_bounds.size
				visual.basis = source_axes.scaled(Vector3.ONE * 1.6)
				visual.position = Vector3(0, extent.y * .5 - 1.55, -extent.z * .5 - maxf(1.0, extent[extent.max_axis_index()] * .5)) - visual.basis * _reference_bounds.get_center()
				pivot = visual.position + pivot * 1.6
			var axis := Basis.looking_at((pivot - head).normalized())
			cam.transform = Transform3D(axis, head + axis.x * shift)
			var centre_eye := Transform3D(axis, head)
			visual.head_provider = func() -> Transform3D: return centre_eye
		elif ANGLES.has(view):
			cam.fov = ANGLES[view]
			cam.position = POSITIONS[view]
			cam.look_at(Vector3(0, -.04, -.73) if view in ["zoom", "side"] else Vector3(0, 0, -1))
		else:
			# Same floor distance as ModelViewer._place at 1:1. Hold the
			# centre fixed while scaling, then move 55 cm closer with a
			# 64 mm eye separation. Use identical geometry for all samples.
			var extent := _reference_bounds.size
			var distance := extent.z * .5 + maxf(1.0, extent[extent.max_axis_index()] * .5)
			var pivot := Vector3(0, extent.y * .5 - 1.55, -distance)
			visual.basis = source_axes.scaled(Vector3.ONE * (1.0 if view == "placed" else 1.6))
			visual.position = pivot - visual.basis * _reference_bounds.get_center()
			var shift := Vector3.ZERO
			if view in ["left", "right"]: shift = Vector3(-.032 if view == "left" else .032, 0, -.55)
			cam.fov = 86
			cam.transform = Transform3D(Basis.looking_at(pivot.normalized()), shift)
			# A bounding box can centre the background. Turn toward the
			# original camera's subject too, keeping parallel eye axes.
			if view in ["aim_left", "aim_right", "eye_left", "eye_right"]:
				var on_axis: bool = view in ["eye_left", "eye_right"]
				if on_axis: visual.position = Vector3.ZERO
				var head := Vector3(0, 0, -.55 if on_axis else -.25)
				var focus := visual.position + Vector3(0, -.04, -.73) * 1.6
				var axis := Basis.looking_at((focus - head).normalized())
				cam.transform = Transform3D(axis, head + axis.x * (-.032 if str(view).ends_with("left") else .032))
		var start := Time.get_ticks_msec()
		# poll() can start a second job after a changed view. Wait for two
		# complete frames with no pending order, including the upload.
		var settled := 0
		while settled < 2 and Time.get_ticks_msec() - start < 30000:
			await RenderingServer.frame_post_draw
			settled = 0 if visual._job.is_running() or visual.multimesh.visible_instance_count == 0 else settled + 1
		if settled < 2:
			push_error("No visible splats for %s %s" % [spec, view])
			ok = false
			break
		if mode == "viewer":
			var state := visual.render_metrics()
			var kernel := Raster.grid_kernel(visual._kernel, state.budget, state.projected_area / state.drawn)
			if kernel != visual._kernel:
				visual.configure_kernel(kernel, state.radius)
				for i in 3: await RenderingServer.frame_post_draw
		var experiment := {}
		if mode in Probe.MODES:
			experiment = Probe.apply(visual, data, mode)
			if experiment.has("error"):
				push_error(experiment.error)
				ok = false
				break
			for i in 3: await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		if image.save_png(output.path_join("%s_%s.png" % [spec, view])) != OK:
			push_error("Could not save the quality test image")
			ok = false
			break
		print("%s %s resident %d drawn %d" % [spec, view, visual._resident, visual.drawn_count()])
		if native and OS.get_environment("THRU_GAUSSIAN_PROFILE") == "1":
			Probe.begin_timing(visual, mode)
			var gpu := PackedFloat32Array()
			var times := PackedFloat32Array()
			var last := Time.get_ticks_usec()
			for frame in 42:
				await RenderingServer.frame_post_draw
				var now := Time.get_ticks_usec()
				if frame >= 10:
					gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(root.get_viewport_rid()))
					times.append((now - last) * .001)
				last = now
			gpu.sort()
			times.sort()
			var metrics := visual.render_metrics()
			metrics.merge(experiment)
			metrics["msaa"] = root.msaa_3d
			metrics.merge({"gpu_median_ms": gpu[16], "gpu_p95_ms": gpu[30], "wall_median_ms": times[16], "wall_p95_ms": times[30]})
			print("PROFILE ", spec, " ", view, " ", JSON.stringify(metrics))
		Probe.reset_batch(visual)
	visual.free()
	return ok
