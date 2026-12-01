extends RefCounted
## A browser page bent towards the viewer about its centre: left/right or up/down round a cylinder,
## or both ways over a sphere laid out by longitude and latitude (the shapes the compositor's own
## cylinder and equirect layers draw). Coordinates are the page's: x right, y up, z towards the
## viewer; a flat point is measured on the unbent page from its centre. The bent page keeps its
## centre and its width and height along the surface.
const MODES := ["horizontal", "vertical", "spherical"]
const MAX_DEGREES := 180.0
const TICKS := [30.0, 60.0, 120.0]

static func normalize_mode(value: Variant) -> String:
	return str(value) if str(value) in MODES else "horizontal"

static func normalize_degrees(value: Variant) -> float:
	var degrees := float(value)
	return clampf(degrees, 0.0, MAX_DEGREES) if is_finite(degrees) else 0.0

## The arc is the page's width, its height, or (a sphere) its diagonal, as on the player's screen.
static func radius(size: Vector2, degrees: float, mode: String) -> float:
	var span := size.y if mode == "vertical" else size.length() if mode == "spherical" else size.x
	return span / deg_to_rad(clampf(degrees, 0.001, MAX_DEGREES))

static func bend(at: Vector2, radius: float, mode: String) -> Vector3:
	var across := at.x / radius
	var up := at.y / radius
	match mode:
		"vertical": return Vector3(at.x, sin(up) * radius, (1.0 - cos(up)) * radius)
		"spherical": return Vector3(sin(across) * cos(up), sin(up), 1.0 - cos(across) * cos(up)) * radius
	return Vector3(sin(across) * radius, at.y, (1.0 - cos(across)) * radius)

## The surface's own axes at a flat point: a small flat tile placed with it lies on the page.
static func frame(at: Vector2, radius: float, mode: String) -> Transform3D:
	var across := at.x / radius
	var up := at.y / radius
	var right := Vector3.RIGHT
	var rise := Vector3.UP
	match mode:
		"vertical": rise = Vector3(0, cos(up), sin(up))
		"spherical":
			right = Vector3(cos(across), 0, sin(across))
			rise = Vector3(-sin(across) * sin(up), cos(up), cos(across) * sin(up))
		_: right = Vector3(cos(across), 0, sin(across))
	return Transform3D(Basis(right, rise, right.cross(rise)), bend(at, radius, mode))

## Where a ray meets the whole surface the page is part of: Vector3(flat x, flat y, distance), or
## null. The page is the far side of its cylinder or sphere from a viewer in front of it, so the
## ray's exit is taken; a point off the page comes back outside its width or height.
static func hit(origin: Vector3, ray: Vector3, radius: float, mode: String) -> Variant:
	if not origin.is_finite() or not ray.is_finite() or ray.length_squared() < 0.000001: return null
	ray = ray.normalized()
	var from := origin - Vector3(0, 0, radius)
	var along := ray
	match mode:
		"vertical": from.x = 0.0; along.x = 0.0
		"spherical": pass
		_: from.y = 0.0; along.y = 0.0
	var a := along.length_squared()
	if a < 0.000001: return null
	var b := from.dot(along)
	var discriminant := b * b - a * (from.length_squared() - radius * radius)
	if discriminant < 0.0: return null
	var distance := (-b + sqrt(discriminant)) / a
	if distance <= 0.0: return null
	var at := origin + ray * distance - Vector3(0, 0, radius)
	match mode:
		"vertical": return Vector3(at.x, atan2(at.y, -at.z) * radius, distance)
		"spherical": return Vector3(atan2(at.x, -at.z) * radius, asin(clampf(at.y / radius, -1.0, 1.0)) * radius, distance)
	return Vector3(atan2(at.x, -at.z) * radius, at.y, distance)

## The bent page as a mesh, UV (0, 0) at its top left: the eye buffer's hole over the compositor's
## layer, or the page itself where it is drawn in the eye buffer.
static func mesh(size: Vector2, radius: float, mode: String, segments: int = 48) -> ArrayMesh:
	var columns := 1 if mode == "vertical" else segments
	var rows := 1 if mode == "horizontal" else segments
	var vertices := PackedVector3Array()
	var uv := PackedVector2Array()
	var indices := PackedInt32Array()
	for row in rows + 1:
		for column in columns + 1:
			var at := Vector2(float(column) / columns, float(row) / rows)
			vertices.append(bend(Vector2((at.x - 0.5) * size.x, (0.5 - at.y) * size.y), radius, mode))
			uv.append(at)
			if row < rows and column < columns:
				var first := row * (columns + 1) + column
				var below := first + columns + 1
				indices.append_array(PackedInt32Array([first, first + 1, below, first + 1, below + 1, below]))
	var arrays := []; arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices; arrays[Mesh.ARRAY_TEX_UV] = uv; arrays[Mesh.ARRAY_INDEX] = indices
	var result := ArrayMesh.new(); result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return result
