extends MultiMeshInstance3D
## The shared order is calculated from the head direction. Godot still projects
## each covariance with that eye's view and projection matrices in the shader.
const ShaderCode := preload("res://addons/gdgs/runtime/render/raster/materials/gaussian_raster.gdshader")
const Batch := preload("res://addons/gdgs/runtime/render/raster/raster_splat_mesh.gd")
const SortJob := preload("res://addons/gdgs/runtime/render/raster/raster_sort_job.gd")
const ORDER_WIDTH := 1024
const SORT_COS := 0.9961947 # 5 degrees

var head_provider: Callable
var _job := SortJob.new()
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

func prepare(model: Dictionary, viewer_head: Callable) -> void:
	head_provider = viewer_head
	_headless = DisplayServer.get_name() == "headless"
	if _headless:
		return
	var points: PackedVector3Array = model.points
	_rows = ceili(float(points.size()) / ORDER_WIDTH)
	_order_image = Image.create_empty(ORDER_WIDTH, _rows, false, Image.FORMAT_RF)
	_order_texture = ImageTexture.create_from_image(_order_image)
	_job.set_positions(points)
	_job.set_texel_count(ORDER_WIDTH * _rows)
	var core: Image = model.image
	var material := ShaderMaterial.new()
	material.shader = ShaderCode
	material.set_shader_parameter("scene_brightness", _brightness)
	material.set_shader_parameter("splat_core", ImageTexture.create_from_image(core))
	material.set_shader_parameter("core_width", core.get_width())
	material.set_shader_parameter("order_data", _order_texture)
	material.set_shader_parameter("order_width", ORDER_WIDTH)
	material.set_shader_parameter("point_count", points.size())
	material_override = material
	var instances := MultiMesh.new()
	instances.transform_format = MultiMesh.TRANSFORM_3D
	instances.mesh = Batch.build()
	instances.instance_count = ceili(float(points.size()) / Batch.SPLATS_PER_INSTANCE)
	for index in instances.instance_count:
		instances.set_instance_transform(index, Transform3D.IDENTITY)
	instances.custom_aabb = (model.bounds as AABB).grow(0.1)
	instances.visible_instance_count = 0
	multimesh = instances
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# Compatibility rendered collapsed splats with the instanced model matrix.
	# Batches carry no separate transform, so supply the holder transform directly.
	set_notify_transform(true)

func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSFORM_CHANGED and material_override is ShaderMaterial:
		material_override.set_shader_parameter("splat_transform", global_transform)

func _process(_delta: float) -> void:
	if _headless or not multimesh: return
	if _job.poll():
		_order_image.set_data(ORDER_WIDTH, _rows, false, Image.FORMAT_RF, _job.front_bytes())
		_order_texture.update(_order_image)
		multimesh.visible_instance_count = -1
	if not is_visible_in_tree() or not head_provider.is_valid() or not is_finite(global_basis.determinant()) or global_basis.determinant() == 0.0: return
	var head: Variant = head_provider.call()
	if not head is Transform3D: return
	var direction := (global_basis.inverse() * -(head as Transform3D).basis.z).normalized()
	if not _job.is_running() and _direction.dot(direction) < SORT_COS:
		_direction = direction
		_job.kick(direction)

func _exit_tree() -> void:
	_job.flush()
