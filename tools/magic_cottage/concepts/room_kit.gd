extends RefCounted
## Sketch geometry for comparing views at the player's actual seating height.
## Colours represent the intended screen values. Faces are two-sided for these studies.
var vertices := PackedVector3Array()
var colors := PackedColorArray()
## One tag per triangle. Static faces stay in the original position/colour format.
var tags := PackedVector4Array()
var tag := Vector4.ZERO
var layer := 0 # Opaque vertex alpha selects masonry, sky or canopy.

func motion(kind: int, a := 0., b := 0., c := 0.) -> void:
	tag = Vector4(kind, a, b, c)

func tri_colors(a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color) -> void:
	tags.append(tag)
	if layer and tag.x == 0.:
		ca.a = layer / 255.
		cb.a = ca.a
		cc.a = ca.a
	vertices.append(a)
	vertices.append(b)
	vertices.append(c)
	colors.append(ca)
	colors.append(cb)
	colors.append(cc)

func tri(a: Vector3, b: Vector3, c: Vector3, color: Color) -> void:
	tri_colors(a, b, c, color, color, color)

func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	tri(a, b, c, color)
	tri(a, c, d, color)

func disc(center: Vector3, right: Vector3, up: Vector3, color: Color, sides: int = 32) -> void:
	var last := center + right
	for i in range(1, sides + 1):
		var angle := TAU * i / sides
		var point := center + right * cos(angle) + up * sin(angle)
		tri(center, last, point, color)
		last = point

func band(center: Vector3, right: Vector3, up: Vector3, inner_ratio: float, color: Color,
		sides: int = 48, start: float = 0., end: float = TAU) -> void:
	var last := right * cos(start) + up * sin(start)
	for i in range(1, sides + 1):
		var a := lerpf(start, end, float(i) / sides)
		var next := right * cos(a) + up * sin(a)
		quad(center + last, center + next, center + next * inner_ratio, center + last * inner_ratio, color)
		last = next

func box(center: Vector3, size: Vector3, color: Color, basis: Basis = Basis.IDENTITY) -> void:
	var half := basis.scaled_local(size * .5)
	for i in 3:
		var a := half[(i + 1) % 3]
		var b := half[(i + 2) % 3]
		for s in [-1, 1]:
			var p: Vector3 = center + s * half[i]
			var normal: Vector3 = basis[i].normalized() * s
			var amount := .79 + .21 * normal.y + .10 * normal.z - .07 * normal.x
			quad(p-a-b, p+a-b, p+a+b, p-a+b, Color(color.r * amount, color.g * amount, color.b * amount))

func beam(a: Vector3, b: Vector3, width: float, depth: float, color: Color) -> void:
	if a.is_equal_approx(b): return
	var z := (b-a).normalized()
	var x := (Vector3.RIGHT if absf(z.y) > .98 else Vector3.UP).cross(z).normalized()
	box((a + b) * .5, Vector3(width, depth, a.distance_to(b)), color, Basis(x, z.cross(x), z))

func instance() -> MeshInstance3D:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_COLOR] = colors
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var item := MeshInstance3D.new()
	item.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	item.material_override = mat
	return item
