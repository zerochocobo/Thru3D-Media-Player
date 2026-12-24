extends RefCounted
## One editable placement. The library keeps the original full-size file for all copies.
const OPAQUE := preload("res://shaders/scene_picture.gdshader")
const SOFT := preload("res://shaders/scene_picture_soft.gdshader")
const Handles := preload("res://scripts/picture_handles.gd")
const FULL := Handles.FULL
const MIN_SPAN := Handles.MIN_SPAN
const MIN_STRENGTH := 0.1
const MAX_STRENGTH := preload("res://scripts/depth_strength.gd").PHOTO_MAX
const DEFAULT := {"crop": FULL, "stereo": false, "strength": 0.6, "feather": 0.0}

static func _number(value: Variant, fallback: float) -> float:
	return float(value) if (value is float or value is int) and is_finite(value) else fallback

static func config(raw: Variant) -> Dictionary:
	var result := DEFAULT.duplicate()
	if not raw is Dictionary: return result
	result.stereo = raw.get("stereo") is bool and raw.stereo
	result.strength = clampf(_number(raw.get("strength"), DEFAULT.strength), MIN_STRENGTH, MAX_STRENGTH)
	result.feather = clampf(_number(raw.get("feather"), 0.0), 0.0, 0.3)
	var rect: Variant = raw.get("crop")
	if rect is Array and rect.size() == 4 and rect.all(func(n): return is_finite(_number(n, NAN))):
		rect = Rect2(rect[0], rect[1], rect[2], rect[3])
	if rect is Rect2 and rect.is_finite():
		var span := (rect.size as Vector2).clamp(Vector2.ONE * MIN_SPAN, Vector2.ONE)
		result.crop = Rect2((rect.position as Vector2).clamp(Vector2.ZERO, Vector2.ONE - span), span)
	return result

static func pack(value: Dictionary) -> Dictionary:
	if value == DEFAULT: return {}
	var rect: Rect2 = value.crop
	return {"crop": [rect.position.x, rect.position.y, rect.size.x, rect.size.y],
		"stereo": value.stereo, "strength": value.strength, "feather": value.feather}

static func apply(item: Dictionary) -> void:
	var rect: Rect2 = item.picture.crop
	var quad: QuadMesh = item.picture_quad
	var size: Vector2 = item.full_size * rect.size
	quad.size = size
	item.longest = maxf(size.x, size.y)
	item.extent = Vector3(size.x, size.y, 0.02)
	item.radius = size.length() * 0.5
	var surface: StandardMaterial3D = item.surface
	var pair: Array = item.get("eyes", []) if item.picture.stereo else []
	var feather := float(item.picture.feather)
	if pair.is_empty() and feather == 0.0:
		surface.uv1_scale = Vector3(rect.size.x, rect.size.y, 1)
		surface.uv1_offset = Vector3(rect.position.x, rect.position.y, 0)
		quad.material = surface
		return
	var material := quad.material as ShaderMaterial
	if not material:
		material = ShaderMaterial.new()
		quad.material = material
	var shader := SOFT if feather > 0.0 else OPAQUE
	if material.shader != shader: material.shader = shader
	material.set_shader_parameter("left_image", surface.albedo_texture if pair.is_empty() else pair[0])
	material.set_shader_parameter("right_image", surface.albedo_texture if pair.is_empty() else pair[1])
	material.set_shader_parameter("crop", Vector4(rect.position.x, rect.position.y, rect.size.x, rect.size.y))
	material.set_shader_parameter("feather", Vector2.ONE * (feather * minf(size.x, size.y)) / size)
	material.set_shader_parameter("tint", surface.albedo_color)

static func dim(item: Dictionary, tint: Color) -> void:
	item.surface.albedo_color = tint
	var material := item.picture_quad.material as ShaderMaterial
	if material: material.set_shader_parameter("tint", tint)
