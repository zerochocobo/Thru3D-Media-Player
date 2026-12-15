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
	_rim.mesh = ring(half, margin, .55 if television else 1.0, _radius, _rotation, _sphere)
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
static func _vertex(at: Vector2, offset: Vector2, radius: float, rotation: float, sphere: bool) -> Vector3:
	var p := Vector3(at.x, at.y, 0)
	var v := Vector3(offset.x, offset.y, 0)
	if radius <= 0: return p + v
	if sphere: return Sphere.point(p, radius) + Sphere.tangent(p, v, radius)
	var angle := p.rotated(Vector3.FORWARD, rotation).x / radius
	v = v.rotated(Vector3.FORWARD, rotation)
	return Surface._bend_point(p, radius, rotation) + Vector3(cos(angle)*v.x, v.y, sin(angle)*v.x).rotated(Vector3.FORWARD, -rotation)

static func _segments(half: Vector2, radius: float, rotation: float, sphere: bool) -> Vector2i:
	var segments := Vector2i.ONE
	if radius > 0:
		var span := half if sphere else half * Vector2(cos(rotation), sin(rotation)).abs()
		var runs := span * 48.0 / (maxf(span.x, span.y) if sphere else span.x + span.y)
		segments = Vector2i(runs.ceil()).max(Vector2i.ONE * (2 if sphere else 1))
	return segments

## A separate inner band lets the browser draw it over its aperture while
## leaving the outer strips underneath neighbouring windows. Subdivide on
## the same grid as the movie, including the original boundary vertices.
static func feather_band(half: Vector2, edge: Vector2, radius: float, rotation: float, sphere: bool) -> ArrayMesh:
	var depth := edge.y + maxf(0.0, edge.x - edge.y) * (1.0 - sqrt(.5))
	if radius <= 0.0:
		return ring(half, 0., 1. - depth / minf(half.x,half.y), 0., 0., false)
	var segments := _segments(half, radius, rotation, sphere)
	var inner := half - Vector2.ONE * depth
	var axes := []
	for i in 2:
		var lines := PackedFloat32Array()
		for n in segments[i]+1:
			lines.append(half[i] * (2.0 * n / segments[i] - 1.0))
		if segments[i] == 1:
			lines.append(-inner[i])
			lines.append(inner[i])
			lines.sort()
		axes.append(lines)
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	var cols: int = axes[0].size()
	for y in axes[1].size():
		for x in cols:
			var at := Vector2(axes[0][x], axes[1][y])
			vertices.append(_vertex(at, Vector2.ZERO, radius, rotation, sphere))
			uv.append(at)
			if x == 0 or y == 0: continue
			if axes[0][x-1] >= -inner.x and at.x <= inner.x and axes[1][y-1] >= -inner.y and at.y <= inner.y: continue
			var b := vertices.size() - 1
			var a := b - cols - 1
			indices.append_array(PackedInt32Array([a, a+1, b-1, b-1, a+1, b]))
	return _mesh(vertices, uv, indices)

## Four strips leave the entire video untouched and avoid shading even a single centre pixel.
static func ring(half: Vector2, margin: float, inner: float, radius: float, rotation: float, sphere: bool) -> ArrayMesh:
	var segments := _segments(half, radius, rotation, sphere)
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
			vertices.append(_vertex(at * inner, Vector2.ZERO, radius, rotation, sphere))
			vertices.append(_vertex(at, offset, radius, rotation, sphere))
			uv.append(at * inner)
			uv.append(at + offset)
			if i < steps: indices.append_array(PackedInt32Array([a, a+1, a+2, a+2, a+1, a+3]))
	return _mesh(vertices, uv, indices)

## Geometry outside the video only. Keep anchors on the actual screen grid,
## unbent UVs for lighting and a second coordinate for the vertex shader.
## Insert the end of the short strips into the halo so both meshes tessellate
## identically throughout the crossfade.
static func wrap_ring(half: Vector2, margin: float, bend: Dictionary, height: float, join_at := 0.0, straight := false) -> ArrayMesh:
	var radius := float(bend.get("radius", 0.0)) / height
	var rotation := float(bend.get("rotation", 0.0))
	var sphere: bool = bend.get("mode", "") == "spherical"
	var segments := _segments(half, radius, rotation, sphere)
	var short := minf(half.x, half.y) * 2.0
	var rings := PackedFloat32Array([0.0, .004 * short, margin])
	for step in [.015,.03,.05,.075,.10,.125,.15,.18,.21,.24,.27,.30,.34,.38,.42,.47,.52,.58,.65,.73,.82,.93,1.06,1.2,1.4,1.7,2.2,3.,4.,6.,9.,13.]:
		var distance: float = step * short
		if distance < margin: rings.append(distance)
	if join_at > 0.0 and join_at < margin: rings.append(join_at)
	rings.sort()
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var spokes := PackedVector2Array()
	var indices := PackedInt32Array()
	for side in 4:
		var horizontal := side % 2 == 0
		var cells := segments.x if horizontal else segments.y
		var divisions := maxi(1, ceili(24.0 / cells))
		var steps := cells * divisions
		var sign_side := 1.0 if side < 2 else -1.0
		for i in steps + 1:
			var t := float(i) * 2 / steps - 1.0
			var axis := Vector2(t, sign_side) if horizontal else Vector2(sign_side, t)
			var at := half * axis
			var anchor := _vertex(at, Vector2.ZERO, radius, rotation, sphere)
			var tangent := _vertex(at, axis.normalized(), radius, rotation, sphere) - anchor
			var slope := clampf(tangent.normalized().z, 0., 1.)
			for j in rings.size():
				var offset := axis * rings[j]
				# A long, straight extension uses the same sampling grid, but
				# already lies on the edge tangent without any shader bending.
				vertices.append(anchor + tangent * offset.length() if straight else anchor)
				uv.append(at + offset)
				spokes.append(Vector2(offset.length(), slope))
				if i == 0 or j == 0: continue
				var b := vertices.size() - 1
				var a := b - rings.size() - 1
				# The boundary must have the exact same vertices as the movie.
				# A T junction here leaves isolated black samples at grazing angles.
				if j == 1 and divisions > 1:
					var start := a - ((i-1) % divisions) * rings.size()
					indices.append_array(PackedInt32Array([start, a+1, b]))
					if i % divisions == 0:
						indices.append_array(PackedInt32Array([start, b, b-1]))
					continue
				indices.append_array(PackedInt32Array([a,a+1,b-1,b-1,a+1,b]))
	return _mesh(vertices, uv, indices, spokes)

static func _mesh(vertices: PackedVector3Array, uv: PackedVector2Array, indices: PackedInt32Array, spokes := PackedVector2Array()) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uv
	if not spokes.is_empty(): arrays[Mesh.ARRAY_TEX_UV2] = spokes
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
