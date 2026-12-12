extends Node3D
## Attach to the actual picture mesh. Its pose, roll, visibility, head tracking and parent
## scale then apply to every part, including the TV stand, without a second pose update.
const TV := preload("res://scripts/screen_style_tv.gd")
const Surface := preload("res://scripts/media_surface.gd")
const Sphere := preload("res://scripts/screen_sphere.gd")
const RIM := preload("res://shaders/screen_surround.gdshader")
const PALETTE := ["12141c", "fafafa", "ffcf8d", "ff8767", "fb83b6", "bf9aff", "73acff", "58e3fb", "79ebc1"]
var _tv: Node3D
var _rim: MeshInstance3D
var _style := {}
var _aspect := 0.0
var _radius := 0.0
var _rotation := 0.0
var _sphere := false

func rear_z() -> float:
	return _tv.rear_z() * scale.z if _tv else 0.0

func configure(profile: Dictionary, size: Vector2, bend: Dictionary) -> void:
	# Resizing at a fixed aspect and bend changes one transform, never the mesh.
	if scale.x != size.y: scale = Vector3.ONE * size.y
	var aspect := size.x / size.y
	var radius := float(bend.get("radius", 0.0)) / size.y
	var rotation := float(bend.get("rotation", 0.0))
	var sphere: bool = bend.get("mode", "") == "spherical"
	if is_equal_approx(aspect, _aspect) and is_equal_approx(radius, _radius) and is_equal_approx(rotation, _rotation) and sphere == _sphere and _style == profile: return
	_aspect = aspect
	_radius = radius
	_rotation = rotation
	_sphere = sphere
	_style = profile.duplicate()
	var television: bool = profile.frame in TV.TYPES and bend.is_empty()
	if television:
		if not _tv:
			_tv = TV.new()
			add_child(_tv)
		_tv.configure(profile.frame, aspect, profile.stand)
	elif _tv:
		_tv.queue_free()
		_tv = null
	var line := float(profile.line_width) * .01 if profile.frame in ["line", "neon"] else 0.0
	var reach := float(profile.extent) * .01 if profile.back != "off" else 0.0
	if line == 0 and reach == 0:
		if _rim: _rim.visible = false
		return
	if not _rim:
		_rim = MeshInstance3D.new()
		_rim.name = "OuterRim"
		_rim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var shader := ShaderMaterial.new()
		shader.shader = RIM
		shader.render_priority = -127
		_rim.material_override = shader
		add_child(_rim)
	_rim.visible = true
	# Behind the cabinet, including its speaker and knobs, even in a side view.
	_rim.position.z = _tv.rear_z() - .01 if television else 0.0
	var short := minf(aspect, 1.0)
	var half := Vector2(aspect, 1.0) * .5
	var neon: bool = profile.frame == "neon"
	var margin := maxf(reach, line * (6.0 if neon else 1.0)) * short
	# A closed cabinet obscures the centre. Extend its backing inwards so it still
	# meets the narrower rear of the tube when seen from an angle.
	_rim.mesh = _ring(half, margin, .55 if television else 1.0)
	var mat: ShaderMaterial = _rim.material_override
	mat.set_shader_parameter("half_size", half)
	mat.set_shader_parameter("line_width", line * short)
	mat.set_shader_parameter("neon", neon)
	mat.set_shader_parameter("line_color", Color(PALETTE[profile.line_color]))
	mat.set_shader_parameter("shade", profile.back == "shade")
	mat.set_shader_parameter("back_color", Color(PALETTE[profile.back_color]))
	mat.set_shader_parameter("reach", reach * short)
	mat.set_shader_parameter("opacity", float(profile.opacity) * .01)

## Expand along the tangent at the edge. Continuing a large arc beyond the edge could
## fold the backing into the viewer. Match the player's tessellation at the inner seam.
func _vertex(at: Vector2, offset: Vector2) -> Vector3:
	var p := Vector3(at.x, at.y, 0)
	var v := Vector3(offset.x, offset.y, 0)
	if _radius <= 0: return p + v
	if _sphere: return Sphere.point(p, _radius) + Sphere.tangent(p, v, _radius)
	var angle := p.rotated(Vector3.FORWARD, _rotation).x / _radius
	v = v.rotated(Vector3.FORWARD, _rotation)
	return Surface._bend_point(p, _radius, _rotation) + Vector3(cos(angle)*v.x, v.y, sin(angle)*v.x).rotated(Vector3.FORWARD, -_rotation)

## Four strips leave the entire video untouched and avoid shading even a single centre pixel.
func _ring(half: Vector2, margin: float, inner: float) -> ArrayMesh:
	var segments := Vector2i.ONE
	if _radius > 0:
		var span := half if _sphere else half * Vector2(cos(_rotation), sin(_rotation)).abs()
		var runs := span * 48.0 / (maxf(span.x, span.y) if _sphere else span.x + span.y)
		segments = Vector2i(runs.ceil()).max(Vector2i.ONE * (2 if _sphere else 1))
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	for side in 4:
		var horizontal := side % 2 == 0
		var steps := segments.x if horizontal else segments.y
		var sign_side := 1.0 if side < 2 else -1.0
		for i in steps + 1:
			var t := float(i) * 2 / steps - 1.0
			var axis := Vector2(t, sign_side) if horizontal else Vector2(sign_side, t)
			var at := half * axis
			var offset := margin * axis
			var a := vertices.size()
			vertices.append(_vertex(at * inner, Vector2.ZERO))
			vertices.append(_vertex(at, offset))
			uv.append(at * inner)
			uv.append(at + offset)
			if i < steps: indices.append_array(PackedInt32Array([a, a+1, a+2, a+2, a+1, a+3]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
