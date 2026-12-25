extends RefCounted
## The parser validates the container and hands spans to a per-model RefCounted.
## The import thread returns immutable atlas Images. Only the render thread
## creates textures. The visibility task keeps just the small spatial index.
const CLASS := &"ThruGaussianModel"
const ROW := 512
const MAX_RESIDENT := 1 << 21
const MAX_GROUND := 240_000
# Four times the current draw limit leaves detail for a close-up of a
# quarter of the model. A full camera grid fits the higher mobile tier.
const PROP_RESERVE := 4

var cloud: RefCounted
var resident_limit := MAX_RESIDENT
var draw_limit := 1_200_000
# Scene and decoration startup budgets. The standalone viewer owns its limit.
static func _scene_start(low: bool) -> int:
	return 120_000 if low else 300_000

var initial := _scene_start(false)
var need_ground := false
var low_gpu := false
var placement := false
var remaining := -1
var over_capacity := false

static func available() -> bool:
	return ClassDB.class_exists(CLASS) and ClassDB.can_instantiate(CLASS)

func configure(low: bool, prop_limit: int, ground: bool) -> void:
	cloud = ClassDB.instantiate(CLASS)
	need_ground = ground
	low_gpu = low
	var mobile := OS.get_name() == "Android"
	if mobile:
		resident_limit = 1_200_000 if low else MAX_RESIDENT
		draw_limit = 480_000 if low else 1_200_000
		initial = _scene_start(low)
	else:
		initial = draw_limit
	placement = prop_limit > 0
	if placement:
		# Independent of the other props' current visibility and load order.
		draw_limit = mini(prop_limit, draw_limit)
		initial = mini(initial, (60_000 if low else 150_000) if mobile else draw_limit)
		resident_limit = mini(resident_limit, prop_limit * PROP_RESERVE)

func fits_pool(count: int) -> bool:
	# The source may contain transparent rows, but the decoder has to
	# reserve its entire input quota before it can reject any of them.
	over_capacity = remaining >= 0 and mini(count, resident_limit) > remaining
	return not over_capacity

func begin(count: int, span := Vector2.ZERO) -> bool:
	if not fits_pool(count): return false
	# A decoration never uses the viewer's per-point density and priority.
	var data := PackedFloat32Array([span.x, span.y, 1.0 if placement else 0.0])
	return cloud.call(&"begin_cloud", count, resident_limit, data.to_byte_array()) == 1

func records(file: FileAccess, start: int, count: int, stride: int, fields := PackedInt32Array(),
		table := PackedByteArray(), block_stride := 0, span := Vector2.ZERO) -> bool:
	if not begin(count, span): return false
	file.seek(start)
	var offsets := fields.to_byte_array()
	var batch := maxi(1, 2097152 / stride)
	var left := count
	while left > 0:
		var take := mini(left, batch)
		var data := file.get_buffer(take * stride)
		if data.size() != take * stride: return false
		if fields.is_empty():
			if not cloud.call(&"add_splat", data): return false
		elif not cloud.call(&"add_ply", data, stride, offsets, table, block_stride):
			return false
		left -= take
	return true

func finish(result: Dictionary) -> Dictionary:
	var count := int(cloud.call(&"seal_cloud"))
	if count <= 0: return {"error": "Model has nothing to show"}
	var metrics: PackedFloat32Array = cloud.call(&"metrics").to_float32_array()
	var lo := Vector3(metrics[0], metrics[1], metrics[2])
	var hi := Vector3(metrics[3], metrics[4], metrics[5])
	var rows := ceili(float(count) / ROW)
	var shapes: PackedByteArray = cloud.call(&"take_shapes")
	var colors: PackedByteArray = cloud.call(&"take_colors")
	if shapes.size() != rows * ROW * 24 or colors.size() != rows * ROW * 4:
		return {"error": "Could not read Gaussian splats"}
	if result.erase("spz"):
		result["camera_frame"] = lo.z > 0.0 and lo.x <= 0.0 and hi.x >= 0.0 and lo.y <= 0.0 and hi.y >= 0.0
	var cap := mini(count, draw_limit)
	result.merge({"bounds": AABB(lo, (hi - lo).max(Vector3.ONE * 0.001)),
		"cloud": cloud, "sharp_area": metrics[6], "resident": count,
		"grid_overlap": metrics[13] if metrics.size() > 13 else 0.0, "placement": placement,
		"ranked_grid": metrics.size() > 14 and metrics[14] > 0,
		"drawn": cap, "start_budget": mini(initial, cap), "low_gpu": low_gpu,
		"sampled": count < int(result.count) or cap < count, "unthinned": int(result.count) <= resident_limit,
		"texture_bytes": shapes.size() + colors.size() + 4 * cap,
		"shape_image": Image.create_from_data(ROW * 3, rows, false, Image.FORMAT_RGBAH, shapes),
		"color_image": Image.create_from_data(ROW, rows, false, Image.FORMAT_RGBA8, colors)})
	if need_ground:
		result["points"] = cloud.call(&"centres", MAX_GROUND)
	return result

## The editable CPU image is also the export source. Keep it in its original
## order, orientation and format. Skip the unused padding at the end.
static func generated(model: Dictionary, low: bool = false) -> Dictionary:
	if not available() or not model.has("image") or not model.has("points"): return model
	var source: Image = model.image
	var count: int = model.points.size()
	if source == null or source.get_format() != Image.FORMAT_RGBAF or count <= 0: return model
	var native := new()
	native.configure(low, 0, false)
	if not native.begin(count): return model
	var raw := source.get_data()
	if raw.size() < count * 64: return model
	raw.resize(count * 64)
	if not native.cloud.call(&"add_generated", raw): return model
	var compact := native.finish({"count": count})
	if compact.has("error"): return model
	compact.bounds = model.bounds
	model["display"] = compact
	return model
