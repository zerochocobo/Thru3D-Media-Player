extends RefCounted
## Geometry of a comic on the inside of a cylinder around the reader. One frame serves both layouts: content
## runs along the arc, angles grow with it. Upright (pages) it runs to the right; lying (strip) the whole
## cylinder is turned a quarter, so it runs downwards and the picture's top edge is the strip's right side.
## The compositor only knows the first kind, hence a strip's tiles are stored turned as well.
const TILE := 4096    # pixels along one swapchain
const STEP := 4000    # new pixels each tile brings
const MARGIN := 48    # shared with the neighbours on both sides, so that no join meets a swapchain's edge
const OVERLAP := 1    # two neighbouring layers both draw this much: no gap between them

static func turned(lying: bool) -> Basis:
	return Basis(Vector3.BACK, -PI * 0.5) if lying else Basis.IDENTITY

## The cylinder's own frame with [angle] straight ahead (-Z).
static func pose(anchor: Transform3D, lying: bool, angle: float) -> Transform3D:
	return Transform3D(anchor.basis * turned(lying) * Basis(Vector3.UP, -angle), anchor.origin)

static func point(frame: Transform3D, radius: float, angle: float, across: float) -> Vector3:
	return frame * Vector3(radius * sin(angle), across, -radius * cos(angle))

## Something flat on the wall at that place, upright for the reader and facing the middle.
static func facing(anchor: Transform3D, lying: bool, radius: float, angle: float, across: float) -> Transform3D:
	var basis := anchor.basis * (Basis(Vector3.RIGHT, -angle) if lying else Basis(Vector3.UP, -angle))
	return Transform3D(basis, point(pose(anchor, lying, 0.0), radius, angle, across))

## Where a ray from inside meets the cylinder: x the angle in [frame], y metres across. null when it never does.
static func hit(frame: Transform3D, radius: float, origin: Vector3, direction: Vector3) -> Variant:
	var from := frame.affine_inverse() * origin
	var along := (frame.basis.inverse() * direction).normalized()
	var a := along.x * along.x + along.z * along.z
	if a < 0.000001: return null
	var b := from.x * along.x + from.z * along.z
	var c := from.x * from.x + from.z * from.z - radius * radius
	var inside := b * b - a * c
	if inside < 0.0: return null
	var t := (-b + sqrt(inside)) / a
	if t <= 0.0: return null
	var at := from + along * t
	return Vector2(atan2(at.x, -at.z), at.y)

## The content pixels tile [index] brings, without the margins it shares.
static func tile_range(index: int) -> Vector2i: return Vector2i(index * STEP, (index + 1) * STEP)

static func tiles_of(from: float, to: float) -> Array:
	return range(floori(from / STEP), floori((to - 0.001) / STEP) + 1) if to > from else []

## A wall to be bent in the vertex shader: UV 0..1 both ways.
static func sheet(steps: int) -> ArrayMesh:
	var points := PackedVector3Array(); var uvs := PackedVector2Array(); var order := PackedInt32Array()
	for step in steps + 1:
		for side in 2:
			points.append(Vector3(step / float(steps) - 0.5, 0.5 - side, 0)); uvs.append(Vector2(step / float(steps), side))
		if step < steps:
			var n := step * 2
			order.append_array([n, n + 2, n + 1, n + 1, n + 2, n + 3])
	var arrays := []; arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points; arrays[Mesh.ARRAY_TEX_UV] = uvs; arrays[Mesh.ARRAY_INDEX] = order
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
