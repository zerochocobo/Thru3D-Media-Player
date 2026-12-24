extends SceneTree

const Loader := preload("res://scripts/model_viewer/gaussian_file.gd")
const Viewer := preload("res://scripts/model_viewer/model_viewer.gd")
const Library := preload("res://scripts/scene_import/scene_props_library.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/gaussian-viewer")
var failures := 0

static func load_test_renderer() -> bool:
	var extension := OS.get_environment("THRU_GAUSSIAN_EXTENSION")
	if extension.is_empty() or Loader.Native.available(): return true
	if GDExtensionManager.load_extension(extension) == OK and Loader.Native.available(): return true
	push_error("Cannot load Gaussian native test library")
	return false

func _initialize() -> void:
	if not load_test_renderer():
		quit(1)
		return
	_run.call_deferred()

func _check(value: bool, what: String) -> void:
	if not value:
		failures += 1
		push_error(what)

func _sog_fixture(path: String) -> bool:
	var zip := ZIPPacker.new()
	if zip.open(path) != OK:
		return false
	var codebook := []
	codebook.resize(256)
	codebook.fill(-2.0)
	var metadata := {"version": 3, "count": 2,
		"means": {"mins": [-0.2, -0.1, 0.0], "maxs": [0.2, 0.1, 0.1], "files": ["low.webp", "high.webp"]},
		"scales": {"codebook": codebook, "files": ["scale.webp"]},
		"quats": {"files": ["quat.webp"]}, "sh0": {"codebook": codebook, "files": ["color.webp"]}}
	zip.start_file("meta.json")
	zip.write_file(JSON.stringify(metadata).to_utf8_buffer())
	zip.close_file()
	var pixels := {"low.webp": [0, 0, 0, 255, 255, 255, 255, 255],
		"high.webp": [0, 0, 0, 255, 255, 255, 255, 255],
		"scale.webp": [0, 0, 0, 255, 0, 0, 0, 255],
		"quat.webp": [128, 128, 128, 255, 128, 128, 128, 255],
		"color.webp": [0, 0, 0, 204, 0, 0, 0, 255]}
	for name in pixels:
		var image := Image.create_from_data(2, 1, false, Image.FORMAT_RGBA8, PackedByteArray(pixels[name]))
		zip.start_file(name)
		zip.write_file(image.save_webp_to_buffer())
		zip.close_file()
	return zip.close() == OK

func _spz_fixture(path: String, version: int, damaged_toc: bool = false, camera_frame: bool = false) -> void:
	var positions := PackedByteArray()
	var length := 6 if version == 1 else 9
	positions.resize(length * 2)
	var coordinates := [-0.25, 0.125, -0.5, 0.25, -0.125, -0.75]
	if camera_frame:
		coordinates = [-0.25, -0.125, 0.5, 0.25, 0.125, 0.75]
	for axis in coordinates.size():
		if version == 1:
			positions.encode_half(axis * 2, coordinates[axis])
		else:
			var fixed := int(coordinates[axis] * 4096.0)
			for byte in 3:
				positions[axis * 3 + byte] = (fixed >> (byte * 8)) & 255
	var rotation := PackedByteArray([128, 128, 128, 128, 128, 128])
	if version >= 3:
		rotation = PackedByteArray([0, 0, 0, 192, 0, 0, 0, 192])
	var streams := [positions, PackedByteArray([200, 240]), PackedByteArray([150, 110, 128, 150, 110, 128]),
		PackedByteArray([128, 112, 128, 128, 112, 128]), rotation]
	var data := PackedByteArray()
	data.resize(16 if version < 4 else 32)
	data.encode_u32(0, Loader.SPZ_MAGIC)
	data.encode_u32(4, version)
	data.encode_u32(8, 2)
	data[13] = 12
	if version < 4:
		for stream: PackedByteArray in streams:
			data.append_array(stream)
		data = data.compress(FileAccess.COMPRESSION_GZIP)
	else:
		data[15] = streams.size()
		data.encode_u32(16, 32)
		data.resize(32 + streams.size() * 16)
		for i in streams.size():
			var raw: PackedByteArray = streams[i]
			var packed := raw.compress(FileAccess.COMPRESSION_ZSTD)
			data.encode_u64(32 + i * 16, packed.size())
			data.encode_u64(40 + i * 16, raw.size() + (1 if damaged_toc else 0))
			data.append_array(packed)
	FileAccess.open(path, FileAccess.WRITE).store_buffer(data)

func _compressed_fixture(path: String, multipart: bool) -> void:
	var header := "ply\nformat binary_little_endian 1.0\nelement chunk 1\n"
	var properties := Loader.CHUNK_FIELDS + (Loader.CHUNK_COLORS if multipart else [])
	for property in properties:
		header += "property float %s\n" % property
	header += "element vertex 2\n"
	for property in Loader.PACKED_FIELDS:
		header += "property uint %s\n" % property
	header += "end_header\n"
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(header)
	var ranges := [-0.25, -0.125, 0.5, 0.25, 0.125, 0.75, -2, -3, -2, -2, -3, -2]
	if multipart: ranges.append_array([0.2, 0.3, 0.4, 0.8, 0.9, 1.0])
	for value: float in ranges: file.store_float(value)
	for packed: int in [0, 0xffffffff]:
		file.store_32(packed)
		file.store_32((512 << 20) | (512 << 10) | 512)
		file.store_32(0)
		file.store_32(0xff0080ff)

func _splat_fixture(path: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	for x: float in [-0.25, 0.25]:
		for value: float in [x, 0.0, 0.75, 0.15, 0.06, 0.15]:
			file.store_float(value)
		file.store_buffer(PackedByteArray([210, 30, 20, 240, 255, 128, 128, 128]))

func _camera_fixture(path: String, mode: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_check(false, "write camera fixture")
		return
	file.store_string("ply\nformat binary_little_endian 1.0\nelement vertex 512\n")
	for property in Loader.PLY_FIELDS:
		file.store_string("property float %s\n" % property)
	if mode != "ordinary":
		file.store_string("element extrinsic 16\nproperty float extrinsic\nelement intrinsic 9\nproperty float intrinsic\n")
		file.store_string("element image_size 2\nproperty uint image_size\nelement frame 2\nproperty int frame\n")
		file.store_string("element disparity 2\nproperty float disparity\n")
	file.store_string("end_header\n")
	for z: float in [1.0, 2.0]:
		for y in 16:
			for x in 16:
				var sigma := log(z / 64.0)
				for value: float in [(x - 7.5) * z / 32.0, (y - 7.5) * z / 16.0, z, sigma, sigma, sigma,
					1, 0, 0, 0, 4, 0, 0, 0]:
					file.store_float(value)
	if mode == "ordinary" or mode == "truncated": return
	for i in 16: file.store_float(float(i % 5 == 0))
	for value: float in [0 if mode == "bad_focal" else 100, 0, 25, 0, 100, 50, 0, 0, 1]:
		file.store_float(value)
	for value: int in [50, 100, 1, 511 if mode == "bad_count" else 512]:
		file.store_32(value)
	file.store_float(0.5)
	file.store_float(1.0)

func _test_camera_sampling() -> void:
	var path := output.path_join("grid.ply")
	_camera_fixture(path, "ordinary")
	var ordinary := Loader.new().read(path, 65)
	var full := Loader.new().read(path, 512)
	if ordinary.has("error") or full.has("error"):
		_check(false, "read camera fixture")
		return
	_check(not ordinary.get("sharp_sampled", false) and ordinary.points.size() == 65, "grid size alone does not identify SHARP")
	for mode in ["truncated", "bad_focal", "bad_count"]:
		_camera_fixture(path, mode)
		var fallback := Loader.new().read(path, 65)
		_check(fallback.has("image") and fallback.image.get_data() == ordinary.image.get_data(), "ignore invalid camera metadata: " + mode)
	_camera_fixture(path, "sharp")
	var original := Loader.new().read(path, 512)
	_check(original.has("image") and not original.get("sharp_sampled", false) and original.image.get_data() == full.image.get_data(),
		"full resolution retains trained covariances")
	var reduced := Loader.new().read(path, 65)
	var points: PackedVector3Array = reduced.get("points", PackedVector3Array())
	_check(reduced.get("sharp_sampled", false) and reduced.count == 512 and points.size() == 64,
		"sample both camera layers within an odd budget")
	if points.size() != 64: return
	var staggered := true
	for i in 32:
		var a := points[i]
		var b := points[32 + i]
		staggered = staggered and a.z == 1.0 and b.z == 2.0 and (b * 0.5 - a).is_equal_approx(Vector3(0.0625, 0.0625, 0))
	_check(staggered, "both depth layers cover complementary locations")
	var near_cov: Color = reduced.image.get_pixel(1, 0)
	var far_cov: Color = reduced.image.get_pixel(32 * 4 + 1, 0)
	_check(near_cov.r > 0.05 ** 2 and near_cov.a > 0.05 ** 2 and is_equal_approx(far_cov.r, 4 * near_cov.r),
		"widen sparse footprints in both axes at equal angular size")
	if DisplayServer.get_name() != "headless":
		await _check_grid_coverage(reduced)

func _check_grid_coverage(model: Dictionary, kernel := -1, support := 2.4) -> void:
	var transparent := root.transparent_bg
	root.transparent_bg = true
	var camera := Camera3D.new()
	camera.fov = 24.0
	root.add_child(camera)
	var raster := preload("res://scripts/model_viewer/gaussian_raster.gd").new()
	raster.basis = Basis(Vector3.RIGHT, PI)
	raster.prepare(model, func() -> Transform3D: return camera.global_transform)
	root.add_child(raster)
	if kernel >= 0: raster.configure_kernel(kernel, support)
	var start := Time.get_ticks_msec()
	while raster.multimesh.visible_instance_count == 0 and Time.get_ticks_msec() - start < 5000:
		await create_timer(0.02).timeout
	for i in 3: await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var centre := image.get_size() / 2
	var radius := mini(centre.x, centre.y) / 2
	var minimum := 1.0
	for y in range(centre.y - radius, centre.y + radius, 3):
		for x in range(centre.x - radius, centre.x + radius, 3):
			minimum = minf(minimum, image.get_pixel(x, y).a)
	_check(minimum > 0.65, "zoomed grid has no gaps (kernel %d, minimum alpha %.3f)" % [kernel, minimum])
	raster.free()
	camera.free()
	root.transparent_bg = transparent

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	await _test_camera_sampling()
	var sample := output.path_join("fixture.ply")
	var invalid := output.path_join("invalid.ply")
	var header := "ply\nformat binary_little_endian 1.0\nelement vertex 2\n"
	for property in Loader.PLY_FIELDS:
		header += "property float %s\n" % property
	header += "end_header\n"
	var file := FileAccess.open(sample, FileAccess.WRITE)
	if file == null:
		push_error("Cannot write fixture")
		quit(1)
		return
	file.store_string(header)
	for coordinates in [Vector3(-0.3, -0.1, 0.6), Vector3(0.3, 0.1, 0.8)]:
		for value in [coordinates.x, coordinates.y, coordinates.z, -2.0, -3.0, -2.0,
			1.0, 0.0, 0.0, 0.0, 4.0, 1.0, -1.0, -1.0]:
			file.store_float(value)
	file.close()
	file = FileAccess.open(invalid, FileAccess.WRITE)
	file.store_string(header)
	file.close()
	_check(Loader.new().read(invalid, 2).has("error"), "reject truncated PLY")
	var fixture := Loader.new().read(sample, 10)
	_check(fixture.get("count") == 2 and fixture.get("points", []).size() == 2, "read fields by name")
	_check(Loader.new().read(sample, 1).get("sampled", false), "apply point budget")
	var sog := output.path_join("fixture.sog")
	if _sog_fixture(sog):
		var compact := Loader.new().read(sog, 10)
		_check(compact.get("count") == 2 and compact.get("points", []).size() == 2, "SOG v3 lossless WebP and identity rotation")
	else:
		_check(false, "write SOG v3 fixture")
	var compact_ply := output.path_join("fixture.compressed.ply")
	_compressed_fixture(compact_ply, true)
	var compressed := Loader.new().read(compact_ply, 10)
	_check(compressed.get("count") == 2 and compressed.get("points", []).size() == 2, "read compressed PLY")
	if compressed.has("image"):
		var image: Image = compressed.image
		_check(is_equal_approx(image.get_pixel(3, 0).r, 0.8) and is_equal_approx(image.get_pixel(3, 0).g, 0.3), "apply compressed PLY colour ranges")
	_compressed_fixture(compact_ply, false)
	_check(Loader.new().read(compact_ply, 10).get("count") == 2, "read old compressed PLY with 12-value chunks")
	var splat := output.path_join("fixture.splat")
	_splat_fixture(splat)
	_check(Loader.new().read(splat, 10).get("count") == 2, "read SPLAT records")
	var spz := output.path_join("fixture.spz")
	for version in range(1, 5):
		_spz_fixture(spz, version)
		var decoded := Loader.new().read(spz, 10)
		var points: PackedVector3Array = decoded.get("points", PackedVector3Array())
		_check(points.size() == 2 and points[0].is_equal_approx(Vector3(-0.25, 0.125, -0.5)) and not decoded.get("camera_frame", true),
			"read SPZ v%d in its conventional coordinate frame" % version)
	var bad_spz := output.path_join("invalid.spz")
	_spz_fixture(bad_spz, 4, true)
	_check(Loader.new().read(bad_spz, 10).has("error"), "reject SPZ v4 with incorrect stream sizes")
	_spz_fixture(spz, 4, false, true)
	_check(Loader.new().read(spz, 10).get("camera_frame", false), "recognise SPZ in a forward-facing PLY camera frame")
	_check(Library.viewable("rabbit.SOG") and Library.kind_of("rabbit.sog") == "gaussian", "Gaussian file classification")
	var sources := OS.get_cmdline_user_args()
	if sources.is_empty():
		sources.append_array([sample, compact_ply, spz, splat])
	var library := Library.new()
	library.directory = output.path_join("library")
	root.add_child(library)
	library.load_catalog()
	var viewer := Viewer.new()
	root.add_child(viewer)
	viewer.setup(null, library, null)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0.65, 0)
	camera.current = true
	root.add_child(camera)
	viewer.head_provider = func() -> Transform3D: return camera.global_transform
	var rows := []
	for path in sources:
		var input := FileAccess.open(path, FileAccess.READ)
		_check(input != null, "test asset exists: " + path)
		if input != null:
			rows.append({"title": path.get_file(), "uri": path, "bytes": input.get_length()})
	for row in rows:
		var started := Time.get_ticks_msec()
		viewer.open(row, rows)
		while viewer.item().is_empty() and viewer.status in ["Copying file", "Loading…"] and Time.get_ticks_msec() - started < 45000:
			await create_timer(0.02).timeout
		var item := viewer.item()
		_check(not item.is_empty() and item.get("kind") == "gaussian", "opens in model viewer: " + str(row.title) + " " + viewer.status)
		if item.is_empty(): continue
		if str(row.title).begins_with("rabbit"):
			_check(int(item.splats) == 1179648 and int(item.drawn) > 1000000, "rabbit point count")
		print(row.title, " points=", item.splats, " drawn=", item.drawn, " size=", item.extent, " load_ms=", Time.get_ticks_msec() - started)
		viewer.command("keep", null)
		_check(library.items[viewer.current].kept, "splat can be kept in My items")
		if DisplayServer.get_name() != "headless":
			viewer.bar.visible = false
			viewer.space.visible = false
			var holder: Node3D = item.node
			holder.position = Vector3(0, 0.65, -1.3)
			var raster: MultiMeshInstance3D = holder.get_child(0)
			while raster.multimesh.visible_instance_count == 0 and Time.get_ticks_msec() - started < 45000:
				await create_timer(0.02).timeout
			var ordered: PackedFloat32Array = raster._job.front_bytes().to_float32_array()
			var actual := int(raster.drawn_count())
			_check(actual > 0 and actual <= int(item.drawn) and ordered.size() >= actual and ordered[0] != ordered[1],
				"render receives distinct sorted indices within its visible budget")
			if Loader.Native.available():
				_check(raster.render_metrics().native and raster.multimesh.visible_instance_count == ceili(actual / 128.0),
					"only visible batches reach the native renderer")
			for frame in 4:
				await RenderingServer.frame_post_draw
			var image := root.get_texture().get_image()
			var outside := image.get_pixel(0, 0)
			var covered := 0
			for y in range(0, image.get_height(), 16):
				for x in range(0, image.get_width(), 16):
					if not image.get_pixel(x, y).is_equal_approx(outside):
						covered += 1
			_check(covered > 20, "raster draws visible coverage (%d samples)" % covered)
			image.save_png(output.path_join(row.title + ".png"))
	viewer.close()
	await process_frame
	await process_frame
	print("Gaussian viewer failures: ", failures)
	quit(0 if failures == 0 else 1)
