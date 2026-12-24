extends MultiMeshInstance3D
## The shared order is calculated from the head direction. Godot still projects
## each covariance with that eye's view and projection matrices in the shader.
const ShaderCode := preload("res://addons/gdgs/runtime/render/raster/materials/gaussian_raster.gdshader")
const Batch := preload("res://addons/gdgs/runtime/render/raster/raster_splat_mesh.gd")
const SortJob := preload("res://addons/gdgs/runtime/render/raster/raster_sort_job.gd")
const CompactShader := preload("res://shaders/gaussian_compact.gdshader")
const MobileShader := preload("res://shaders/gaussian_mobile.gdshader")
const PointShader := preload("res://shaders/gaussian_points.gdshader")
const GridShader := preload("res://shaders/gaussian_grid.gdshader")
const GridQuadShader := preload("res://shaders/gaussian_grid_quad.gdshader")
enum Kernel { EXACT, COMPACT, POINTS, GRID, GRID_QUAD }
const Visibility := preload("res://scripts/model_viewer/gaussian_visibility.gd")
const BudgetController := preload("res://scripts/model_viewer/gaussian_frame_budget.gd")
const ORDER_WIDTH := 1024
const SORT_COS := 0.9961947 # 5 degrees
# Older native builds have no density flags. Keep their quad fallback.
const BROAD_GRID := 6.0

var head_provider: Callable
var _job: RefCounted
var _visibility: Visibility
var _budget: BudgetController
var _resident := 0
var _shared := {}
var _managed := false
var _kernel := Kernel.EXACT
var _radius := 2.4
var _sharp := false
var _upload_us := 0
var _order_uploads := 0
var _bound_count := -1
var _bound_sampled := false
var _direction := Vector3.ZERO
var _order_image: Image
var _order_texture: ImageTexture
var _rows := 0
var _headless := false
var _brightness := 1.0

func set_dim(level: float) -> void:
	var value := clampf(level, 0.0, 1.0)
	if is_equal_approx(value, _brightness): return
	_brightness = value
	if material_override is ShaderMaterial:
		material_override.set_shader_parameter("scene_brightness", _brightness)

## Only immutable GPU resources, spatial data and its worker lock are
## shared. No source Images, node references, ground samples or draw order.
func shared_model() -> Dictionary:
	return _shared.duplicate()

func camera_grid() -> bool:
	return _sharp

static func mobile_kernel(model: Dictionary) -> Kernel:
	if float(model.sharp_area) <= 0.0: return Kernel.COMPACT
	if not model.get("placement", false) and float(model.get("grid_overlap", 0)) >= BROAD_GRID:
		return Kernel.GRID if model.get("ranked_grid", false) else Kernel.COMPACT
	return Kernel.POINTS

## Standalone inspection owns a separate draw order. Never propagate this
## policy to a thumbnail or decoration that reuses the immutable atlases.
func prepare_viewer(model: Dictionary, viewer_head: Callable) -> void:
	if model.has("cloud"):
		var resident := int(model.resident)
		model.texture_bytes += 4 * (resident - int(model.drawn))
		model.drawn = resident
		model.start_budget = resident
		model.sampled = resident < int(model.count)
	prepare(model, viewer_head, true)

func prepare(model: Dictionary, viewer_head: Callable, full_detail := false) -> void:
	head_provider = viewer_head
	_sharp = float(model.get("sharp_area", 0.0)) > 0.0 or model.get("sharp_camera", false)
	_bound_count = -1
	_headless = DisplayServer.get_name() == "headless"
	if model.has("cloud"):
		_shared = model.duplicate()
		for key in ["points", "shape_image", "color_image"]: _shared.erase(key)
		_resident = int(model.resident)
		if not _shared.has("selection_lock"):
			_shared.selection_lock = Mutex.new()
			if not _headless:
				_shared.shapes = ImageTexture.create_from_image(model.shape_image)
				_shared.colors = ImageTexture.create_from_image(model.color_image)
	if _headless:
		return
	var material := ShaderMaterial.new()
	var capacity := 0
	if model.has("cloud"):
		_visibility = Visibility.new()
		_visibility.setup(_shared)
		_job = _visibility
		_budget = BudgetController.new()
		_budget.setup(int(model.start_budget), int(model.drawn))
		capacity = int(model.drawn)
		if full_detail:
			# Draw the original ellipses with the exponential falloff. Only
			# the stereo frustum can reduce the resident set while viewing.
			_budget.adaptive = false
			_visibility.full_detail = true
			_kernel = Kernel.EXACT
		elif OS.get_name() == "Android":
			_kernel = mobile_kernel(model)
			if _sharp:
				if _kernel == Kernel.GRID:
					_budget.start_grid(model.get("low_gpu", false))
				elif _kernel == Kernel.COMPACT:
					_budget.detail_radius = 1.62
					_budget.radius = _budget.detail_radius
					_budget.limit = mini(_budget.limit, 120_000)
				else:
					_budget.radius = 1.85
			_radius = _budget.radius
		_bind_kernel(material)
		_rows = 1
	else:
		var points: PackedVector3Array = model.points
		_resident = points.size()
		capacity = _resident
		_rows = ceili(float(_resident) / ORDER_WIDTH)
		_job = SortJob.new()
		_job.set_positions(points)
		_job.set_texel_count(ORDER_WIDTH * _rows)
		var core: Image = model.image
		material.shader = ShaderCode
		material.set_shader_parameter("splat_core", ImageTexture.create_from_image(core))
		material.set_shader_parameter("core_width", core.get_width())
		material.set_shader_parameter("order_width", ORDER_WIDTH)
		material.set_shader_parameter("point_count", _resident)
		if model.get("sharp_sampled", false):
			material.set_shader_parameter("tail_floor", 0.0625)
	_order_image = Image.create_empty(ORDER_WIDTH, _rows, false, Image.FORMAT_RF)
	_order_texture = ImageTexture.create_from_image(_order_image)
	material.set_shader_parameter("scene_brightness", _brightness)
	material.set_shader_parameter("order_data", _order_texture)
	material_override = material
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.mesh = _points() if _kernel in [Kernel.POINTS, Kernel.GRID] else Batch.build()
	instances.instance_count = ceili(float(capacity) / Batch.SPLATS_PER_INSTANCE)
	for index in instances.instance_count:
		instances.set_instance_transform(index, Transform3D.IDENTITY)
	instances.custom_aabb = (model.bounds as AABB).grow(0.1)
	instances.visible_instance_count = 0
	multimesh = instances
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Compatibility rendered collapsed splats with the instanced model matrix.
	# Batches carry no separate transform, so supply the holder transform directly.
	set_notify_transform(true)

static func _points() -> ArrayMesh:
	var data := []
	data.resize(Mesh.ARRAY_MAX)
	var points := PackedVector3Array()
	points.resize(Batch.SPLATS_PER_INSTANCE)
	data[Mesh.ARRAY_VERTEX] = points
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_POINTS, data)
	return mesh

func _bind_kernel(material: ShaderMaterial) -> void:
	_visibility.focus = _kernel in [Kernel.GRID, Kernel.GRID_QUAD]
	material.shader = [CompactShader, MobileShader, PointShader, GridShader, GridQuadShader][_kernel]
	material.set_shader_parameter("shapes", _shared.shapes)
	material.set_shader_parameter("colors", _shared.colors)
	material.set_shader_parameter("sharp_area", _shared.sharp_area)
	material.set_shader_parameter("sog3", _shared.get("sog3", false))
	_bind_support(material)

func _bind_support(material: ShaderMaterial) -> void:
	material.set_shader_parameter("kernel_radius", _radius)
	var ratio := BudgetController.FULL_RADIUS / _radius
	material.set_shader_parameter("kernel_gain", clampf(2.0 * (ratio * ratio - 1.0), 0.0, 2.0))

func configure_kernel(mode: int, radius: float) -> void:
	if not _visibility: return
	var material := material_override as ShaderMaterial
	if _kernel != mode:
		_kernel = mode as Kernel
		multimesh.mesh = _points() if _kernel in [Kernel.POINTS, Kernel.GRID] else Batch.build()
		_bind_kernel(material)
		material.set_shader_parameter("scene_brightness", _brightness)
		material.set_shader_parameter("order_data", _order_texture)
		material.set_shader_parameter("splat_transform", global_transform)
		_bind_selection(material, true)
	radius = clampf(radius, 0.5, 3.5)
	_budget.radius = radius
	if _radius != radius:
		_radius = radius
		_bind_support(material)

## Very close ellipses are limited by fragment work. A quad costs four
## vertices but avoids the empty corners of the enclosing square. Use
## separate entry/exit thresholds so one budget update cannot flip back.
static func grid_kernel(current: Kernel, limit: int, area_per_point := 0.0) -> Kernel:
	if current == Kernel.GRID and (limit <= 120_000 or area_per_point >= 18.0): return Kernel.GRID_QUAD
	if current == Kernel.GRID_QUAD and limit >= 180_000 and area_per_point < 12.0: return Kernel.GRID
	return current

func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and material_override is ShaderMaterial:
		material_override.set_shader_parameter("splat_transform", global_transform)

func _process(_delta: float) -> void:
	if _headless or not multimesh: return
	if _job.poll():
		_upload()
	if not is_visible_in_tree() or not head_provider.is_valid():
		if _budget: _budget.stop()
		return
	var model := global_transform
	var determinant := model.basis.determinant()
	if not is_finite(determinant) or determinant == 0.0:
		if _budget: _budget.stop()
		return
	var head: Variant = head_provider.call()
	if not head is Transform3D: return
	if _visibility:
		var viewport := get_viewport()
		if not _managed: _budget.tick(viewport, _visibility.selected, _visibility.eligible, _visibility.projected_area)
		var mode := _kernel
		if _budget.adaptive and not _managed and _visibility.focus and _visibility.selected > 0:
			mode = grid_kernel(_kernel, _budget.limit, _visibility.projected_area / _visibility.selected)
		if mode != _kernel or (_kernel != Kernel.EXACT and _radius != _budget.radius):
			configure_kernel(mode, _budget.radius)
		_visibility.update(viewport, head, model, _budget.limit)
		return
	var direction := (model.basis.inverse() * -(head as Transform3D).basis.z).normalized()
	if not _job.is_running() and _direction.dot(direction) < SORT_COS:
		_direction = direction
		_job.kick(direction)

# A moving view often changes the order but keeps the same draw count.
# A shader switch still needs both uniforms, even with a cached order.
func _bind_selection(material: ShaderMaterial, force: bool = false) -> void:
	var drawn := _visibility.selected
	var sampled := _sharp and drawn < _visibility.candidates
	if force or drawn != _bound_count:
		material.set_shader_parameter("point_count", drawn)
		var batches := ceili(float(drawn) / Batch.SPLATS_PER_INSTANCE)
		if multimesh.visible_instance_count != batches:
			multimesh.visible_instance_count = batches
	if force or _bound_count < 0 or sampled != _bound_sampled:
		material.set_shader_parameter("tail_floor", 0.0625 if sampled else 0.0)
	_bound_count = drawn
	_bound_sampled = sampled

func _upload() -> void:
	var start := Time.get_ticks_usec()
	if not _visibility or _visibility.order_changed:
		var order: PackedByteArray = _job.front_bytes()
		var rows := order.size() / (4 * ORDER_WIDTH)
		_order_image.set_data(ORDER_WIDTH, rows, false, Image.FORMAT_RF, order)
		if rows != _rows:
			_rows = rows
			_order_texture.set_image(_order_image)
		else:
			_order_texture.update(_order_image)
		_order_uploads += 1
	if _visibility:
		_bind_selection(material_override as ShaderMaterial)
	else:
		multimesh.visible_instance_count = -1
	_upload_us = Time.get_ticks_usec() - start

func drawn_count() -> int:
	return _visibility.selected if _visibility else _resident

func render_metrics() -> Dictionary:
	var report := {"native": _visibility != null, "resident": _resident, "drawn": drawn_count(), "upload_us": _upload_us, "uploads": _order_uploads,
		"kernel": _kernel, "radius": _radius, "grid_overlap": _shared.get("grid_overlap", 0.0)}
	if _visibility:
		report.merge({"groups": _visibility.groups, "candidates": _visibility.candidates,
			"eligible": _visibility.eligible, "projected_area": _visibility.projected_area, "worker_us": _visibility.worker_us,
			"updates": _visibility.updates, "budget": _budget.limit, "changes": _budget.changes,
			"gpu_ms": _budget.gpu_ms, "frame_ms": _budget.frame_ms, "target_ms": _budget.target_ms,
			"focal": _visibility.focal, "tan_x": _visibility.tangents.x, "tan_y": _visibility.tangents.y})
	return report

func _exit_tree() -> void:
	if _budget: _budget.stop()
	if _job: _job.flush()
