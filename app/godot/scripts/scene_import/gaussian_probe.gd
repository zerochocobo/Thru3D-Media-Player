extends RefCounted
## Fixed-pose experiments. Only desktop tests and the isolated diagnostic
## package call this, after the viewer has submitted its complete order.
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const WIDE := Raster.WIDE
const COST_ONLY := ["projection", "blend", "nostore"]
const TILED := ["grouped", "spread"]
const MODES := ["original", "specialized", "stream", "wide", "pairs", "fused", "live", "distance", "balanced", "flow", "half", "q75", "unorm",
	"storage", "flat", "sprite", "compactquad", "compactpoint"] + COST_ONLY + TILED

static func apply(visual: Raster, data: Dictionary, mode: String) -> Dictionary:
	var vis := visual._visibility
	if mode not in MODES or not vis or vis.is_running() or not vis.full_detail or vis.selected <= 0 or (mode not in ["distance", "balanced", "flow", "half", "q75"] and vis.selected != vis.candidates):
		return {"error": "Unsettled inspection"}
	if not data.get("unthinned", false): return {"error": "Need a file within the resident limit"}
	var order := vis.front_bytes()
	var stats := {"variant": mode, "order_sha": _digest(order, vis.selected), "pack_us": 0, "block_bytes": 0}
	if mode in ["live", "distance", "balanced", "flow", "half", "q75"]:
		if mode in ["flow", "half", "q75"]:
			var limit := visual.point_limit()
			if vis.selected != mini(limit, vis.candidates) or visual.material_override.get_shader_parameter("tail_floor") != 0.0:
				return {"error": "Viewer limit or tail mismatch"}
			stats["point_limit"] = limit
		if mode in ["distance", "balanced"] and (not vis.distance_lod or vis.balanced != (mode == "balanced") or visual.material_override.get_shader_parameter("tail_floor") != 0.0):
			return {"error": "Missing distance policy or modified tail"}
		# Validate the real viewer without substituting a material or geometry.
		if visual.batch_size() != WIDE or visual.multimesh.visible_instance_count != ceili(float(vis.selected) / WIDE) or \
				visual.material_override.get_shader_parameter("point_count") != vis.selected:
			return {"error": "Viewer did not bind full wide batches"}
		stats["batch_size"] = visual.batch_size()
		return stats
	var wide := mode in ["wide", "fused", "unorm", "nostore"] or mode in TILED
	if wide:
		if not visual.has_meta(&"normal_quads"):
			visual.set_meta(&"normal_quads", visual.multimesh.mesh)
			visual.set_meta(&"wide_quads", Raster._wide_mesh())
		visual.multimesh.mesh = visual.get_meta(&"wide_quads")
		visual.multimesh.visible_instance_count = ceili(float(vis.selected) / WIDE)
	else:
		reset_batch(visual)
	if mode in ["compactpoint", "compactquad"]:
		visual.configure_kernel(Raster.Kernel.POINTS if mode == "compactpoint" else Raster.Kernel.COMPACT, 2.4)
		return stats
	var shader := Raster.CompactShader
	var tiled: Texture2D
	var reference := Transform3D.IDENTITY
	var shapes: Texture2D = visual._shared.shapes
	var colors: Texture2D = visual._shared.colors
	if mode != "original":
		var defines := "" if wide or mode == "pairs" or mode in COST_ONLY else "#define GS_FULL\n"
		if mode in COST_ONLY:
			stats["cost_only"] = true
			defines += "#define GS_COST\n"
			match mode:
				"projection": defines += "#define GS_COST_VERTEX\n"
				"blend": defines += "#define GS_COST_BLEND\n"
				"nostore": defines += "#define GS_COST_NOSTORE\n"
		if wide: defines += "#define GS_WIDE %d\n" % WIDE
		if mode == "unorm": defines += "#define GS_UNORM_PROBE\n"
		if mode in TILED:
			if not data.cloud.has_method(&"viewer_schedule"): return {"error": "Need viewer_schedule extension"}
			defines += "#define GS_TILE_ORDER\n"
			# In the headset the frozen viewer is still in head space here.
			reference = visual.global_transform
			var viewport := visual.get_viewport()
			if not viewport.use_xr:
				reference = viewport.get_camera_3d().global_transform.affine_inverse() * reference
			var b := reference.basis.transposed()
			var p := reference.origin
			var frame := PackedFloat32Array([b.x.x,b.x.y,b.x.z,b.y.x,b.y.y,b.y.z,-b.z.x,-b.z.y,-b.z.z,p.x,p.y,-p.z])
			var start := Time.get_ticks_usec()
			var ids: PackedByteArray = data.cloud.call(&"viewer_schedule", order, vis.selected, frame.to_byte_array(), int(mode == "spread"))
			stats.pack_us = Time.get_ticks_usec() - start
			if ids.size() != order.size(): return {"error": "Invalid tile schedule or conflicting fragment order"}
			stats.block_bytes = ids.size()
			stats["scheduled_sha"] = _digest(ids, vis.selected)
			stats["batch_size"] = WIDE
			tiled = ImageTexture.create_from_image(Image.create_from_data(1024, ids.size() / 4096, false, Image.FORMAT_RF, ids))
		if mode in ["pairs", "fused"]:
			defines += "#define GS_PAIRS\n"
			var rows := ceili(float(data.resident) / 512)
			stats.block_bytes = rows * 512 * 32
			if not visual.has_meta(&"pair_atlas"):
				if not data.cloud.has_method(&"viewer_pairs"): return {"error": "Need updated Gaussian extension"}
				var start := Time.get_ticks_usec()
				var raw: PackedByteArray = data.cloud.call(&"viewer_pairs", data.shape_image.get_data(), data.color_image.get_data())
				if raw.size() != stats.block_bytes: return {"error": "Cannot encode viewer atlas"}
				stats.pack_us = Time.get_ticks_usec() - start
				var image := Image.create_from_data(1024, rows, false, Image.FORMAT_RGBAF, raw)
				visual.set_meta(&"pair_atlas", ImageTexture.create_from_image(image))
			shapes = visual.get_meta(&"pair_atlas")
		if mode == "stream":
			var start := Time.get_ticks_usec()
			var n := vis.selected
			var rows := (n + 511) / 512
			var shape: PackedByteArray = data.cloud.call(&"viewer_gather", data.shape_image.get_data(), order, n, 24)
			var rgba: PackedByteArray = data.cloud.call(&"viewer_gather", data.color_image.get_data(), order, n, 4)
			if shape.size() != rows * 512 * 24 or rgba.size() != rows * 512 * 4:
				return {"error": "Cannot gather viewer atlas"}
			stats.pack_us = Time.get_ticks_usec() - start
			stats.block_bytes = shape.size() + rgba.size()
			shapes = ImageTexture.create_from_image(Image.create_from_data(1536, rows, false, Image.FORMAT_RGBAH, shape))
			colors = ImageTexture.create_from_image(Image.create_from_data(512, rows, false, Image.FORMAT_RGBA8, rgba))
		if mode in ["stream", "storage"]: defines += "#define GS_SEQUENTIAL\n"
		if mode == "flat": defines += "#define GS_FLAT\n"
		if mode == "sprite":
			defines += "#define GS_POINTS\n"
			visual.multimesh.mesh = Raster._points()
		shader = Shader.new()
		shader.code = "shader_type spatial;\n" + defines + "#include \"res://shaders/gaussian_project.gdshaderinc\"\n"
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("shapes", shapes)
	mat.set_shader_parameter("colors", colors)
	mat.set_shader_parameter("sharp_area", visual._shared.sharp_area)
	mat.set_shader_parameter("sog3", visual._shared.get("sog3", false))
	mat.set_shader_parameter("order_data", visual._order_texture)
	if tiled:
		mat.set_shader_parameter("tile_order", tiled)
		mat.set_shader_parameter("tile_reference", reference)
		mat.set_shader_parameter("require_tile_pose", true)
	mat.set_shader_parameter("splat_transform", visual.global_transform)
	mat.set_shader_parameter("scene_brightness", visual._brightness)
	mat.set_shader_parameter("point_count", vis.selected)
	visual.material_override = mat
	return stats

static func begin_timing(visual: Raster, mode: String) -> void:
	if mode in TILED:
		visual.material_override.set_shader_parameter("require_tile_pose", false)
	if mode in COST_ONLY:
		visual.material_override.set_shader_parameter("measure_cost", true)

static func reset_batch(visual: Raster) -> void:
	# A later asynchronous update binds the normal width before the next
	# pose settles. Restore the matching mesh before allowing it to run.
	if visual.has_meta(&"wide_quads") and visual.multimesh.mesh == visual.get_meta(&"wide_quads"):
		visual.material_override.shader = Raster.CompactShader
		visual.multimesh.mesh = visual.get_meta(&"normal_quads")
		visual.material_override.set_shader_parameter("shapes", visual._shared.shapes)
		visual.multimesh.visible_instance_count = ceili(float(visual.drawn_count()) / Raster.Batch.SPLATS_PER_INSTANCE)

static func _digest(order: PackedByteArray, n: int) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(order.slice(0, 4 * n))
	return hash.finish().hex_encode()

## Test on the device GPU with the same mesh, textures and sort. Read back
## the fixed cameras outside the timed section. No user image leaves memory.
static func capture(visual: Raster, images: Dictionary = {}) -> Dictionary:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 1280)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.msaa_3d = visual.get_viewport().msaa_3d
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	visual.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 86
	viewport.add_child(camera)
	camera.current = true
	var copy := MultiMeshInstance3D.new()
	copy.multimesh = visual.multimesh
	copy.material_override = visual.material_override
	copy.transform = visual.global_transform
	copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	viewport.add_child(copy)
	var report := {}
	for side in ["left", "right"]:
		camera.position.x = -.032 if side == "left" else .032
		for i in 3:
			viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
			await RenderingServer.frame_post_draw
			if not is_instance_valid(viewport): return {"error": "Readback interrupted"}
		var image := viewport.get_texture().get_image()
		if not image or image.is_empty() or image.get_used_rect().get_area() < 256:
			report = {"error": "No rendered inspection pixels"}
			break
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		var rgba := image.get_data()
		if images.get("collect", false): images[side] = rgba
		hash.update(rgba)
		report[side] = hash.finish().hex_encode()
		report["format"] = image.get_format()
	viewport.queue_free()
	return report

## Run outside the measured interval. Only counts leave the device.
static func difference(a: PackedByteArray, b: PackedByteArray) -> Dictionary:
	if a.size() != 1280 * 1280 * 4 or a.size() != b.size(): return {}
	var peak := 0
	var holes := 0
	var covered := 0
	var squared := 0
	var changed := 0
	for i in range(0, a.size(), 4):
		if a[i+3] > 0: covered += 1
		if a[i+3] >= 250 and b[i+3] < 128: holes += 1
		if a.decode_u32(i) == b.decode_u32(i): continue
		changed += 1
		for j in 4:
			var delta := absi(a[i+j] - b[i+j])
			peak = maxi(peak, delta)
			squared += delta * delta
	if not covered: return {}
	return {"changed": changed, "peak": peak, "holes": holes, "covered": covered,
		"rmse": sqrt(squared / (4.0 * covered))}
