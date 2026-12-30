extends RefCounted
## Neighbours past the terrace walls, for whoever leans out. Metres; +z looks towards the seat, y = 0 is the
## top of the parapet. COLOR: the plaster at dusk, how much of the lamp by the door it gets.
## UV: metres from the middle of the nearest window's sill, far out where there is none.
const NONE := Vector2(100, 100)
## Between the terrace's own walls and the roofs next door as they were baked: what faces the sky, us, neither.
const SKYWARD := Vector3(.245, .25, .41)
const FACING := Vector3(.165, .167, .262)
const ASIDE := Vector3(.115, .12, .195)
var _mesh := SurfaceTool.new()
## Where the lane lies: no light comes up from there.
var _ground := -12.

func _init(ground := -12.) -> void:
	_ground = ground
	_mesh.begin(Mesh.PRIMITIVE_TRIANGLES)

## Smooth by itself: every corner is lit by its own direction and by how deep in the lane it lies.
func _corner(p: Vector3, n: Vector3, window: Vector2) -> void:
	var side := ASIDE.lerp(FACING, clampf(n.z, 0., 1.))
	var c := side.lerp(SKYWARD, smoothstep(-.1, 1., n.y)) * lerpf(.42, 1., smoothstep(_ground, _ground + 9., p.y))
	# Stored as the pictures are, or eight bits would band.
	_mesh.set_color(Color(sqrt(c.x / (1. + c.x)), sqrt(c.y / (1. + c.y)), sqrt(c.z / (1. + c.z)), 1.))
	_mesh.set_uv(NONE if window == NONE else Vector2(p.x, p.y) - window)
	_mesh.set_uv2(Vector2(p.x + p.z, p.y - p.z * .3) / 2.4)
	_mesh.add_vertex(p)

func _quad(p: Array[Vector3], n: Array[Vector3], window: Vector2) -> void:
	for i in [0, 1, 2, 0, 2, 3]: _corner(p[i], n[i], window)

## A cube of a house, its edges rounded by a hundred coats of whitewash. [windows]: x from the middle, y of the sill.
func block(at: Vector3, size: Vector3, windows: Array[Vector2] = []) -> void:
	# Height below the top, how far in, and which way it leans: up the wall, over the rim and down behind it.
	var rim: Array[Vector3] = [Vector3(-size.y, 0, 0), Vector3(-6., 0, 0), Vector3(-.30, 0, 0), Vector3(-.13, .04, .35), Vector3(-.03, .13, .75), Vector3(0, .26, 1.), Vector3(-.05, .40, .8), Vector3(-.42, .44, .6)]
	var half := Vector2(size.x, size.z) * .5
	for k in rim.size() - 1:
		for side in 4:
			var points: Array[Vector3] = []
			var normals: Array[Vector3] = []
			for q: Array in [[k, -1.], [k, 1.], [k + 1, 1.], [k + 1, -1.]]:
				var r: Vector3 = rim[q[0]]
				var out := half - Vector2.ONE * r.y
				var turn: float = side * PI * .5
				var reach := out.y if side % 2 == 0 else out.x
				var along := out.x if side % 2 == 0 else out.y
				var flat := Vector2(along * q[1], reach).rotated(-turn)
				var face := Vector2(0, 1).rotated(-turn)
				points.append(at + Vector3(flat.x, r.x, flat.y))
				normals.append(Vector3(face.x * (1. - r.z), r.z, face.y * (1. - r.z)).normalized())
			# Between two windows the wall is split, so that each half measures from its own.
			if side == 0 and k < 2 and not windows.is_empty(): _front(points, normals, windows, at)
			else: _quad(points, normals, NONE)
	var roof := half - Vector2.ONE * .44
	var y := at.y - .42
	_quad([Vector3(at.x - roof.x, y, at.z + roof.y), Vector3(at.x + roof.x, y, at.z + roof.y), Vector3(at.x + roof.x, y, at.z - roof.y), Vector3(at.x - roof.x, y, at.z - roof.y)],
		[Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP], NONE)

func _front(p: Array[Vector3], n: Array[Vector3], windows: Array[Vector2], at: Vector3) -> void:
	var from := 0.
	for i in windows.size():
		var next := 1. if i == windows.size() - 1 else inverse_lerp(p[0].x, p[1].x, at.x + (windows[i].x + windows[i + 1].x) * .5)
		var part: Array[Vector3] = [p[0].lerp(p[1], from), p[0].lerp(p[1], next), p[3].lerp(p[2], next), p[3].lerp(p[2], from)]
		_quad(part, n, Vector2(at.x, at.y) + windows[i])
		from = next

## A cave house's barrel vault with its gable towards us, standing on y = at.y - rise.
func vault(at: Vector3, size: Vector3, rise: float, window := NONE) -> void:
	const STEPS := 14
	var r := size.x * .5
	var eave := at.y - rise
	var front := at.z + size.z * .5
	var back := at.z - size.z * .5
	var sill := NONE if window == NONE else Vector2(at.x, at.y) + window
	var forward: Array[Vector3] = [Vector3.BACK, Vector3.BACK, Vector3.BACK, Vector3.BACK]
	var lip := .16
	for i in STEPS:
		var a := PI * (1. - float(i) / STEPS)
		var b := PI * (1. - float(i + 1) / STEPS)
		var one := Vector3(cos(a) * r, sin(a) * rise, 0)
		var two := Vector3(cos(b) * r, sin(b) * rise, 0)
		var lean_one := Vector3(cos(a) * rise, sin(a) * r, 0).normalized()
		var lean_two := Vector3(cos(b) * rise, sin(b) * r, 0).normalized()
		var base := Vector3(at.x, eave, 0)
		var f := Vector3(0, 0, front)
		_quad([base + one + f, base + two + f, base + two + Vector3(0, 0, back), base + one + Vector3(0, 0, back)], [lean_one, lean_two, lean_two, lean_one], NONE)
		# The coping round the gable leans to the sky, and so stands out from it.
		var inner := 1. - lip / r
		var out_one := (lean_one + Vector3.BACK).normalized()
		var out_two := (lean_two + Vector3.BACK).normalized()
		_quad([base + one * inner + f, base + two * inner + f, base + two + f, base + one + f], [out_one, out_two, lean_two, lean_one], NONE)
		_quad([Vector3(at.x + one.x * inner, eave, front), Vector3(at.x + two.x * inner, eave, front), base + two * inner + f, base + one * inner + f], forward, sill)
	var wall: Array[Vector3] = [Vector3(at.x - r, eave - 5., front), Vector3(at.x + r, eave - 5., front), Vector3(at.x + r, eave, front), Vector3(at.x - r, eave, front)]
	_quad(wall, forward, sill)
	_quad([Vector3(at.x - r, at.y - size.y, front), Vector3(at.x + r, at.y - size.y, front), wall[1], wall[0]], forward, NONE)
	for s in [-1., 1.]:
		var n: Array[Vector3] = [Vector3(s, 0, 0), Vector3(s, 0, 0), Vector3(s, 0, 0), Vector3(s, 0, 0)]
		_quad([Vector3(at.x + s * r, at.y - size.y, front), Vector3(at.x + s * r, at.y - size.y, back), Vector3(at.x + s * r, eave, back), Vector3(at.x + s * r, eave, front)], n, NONE)

## A chimney: a whitewashed post and its little roof.
func chimney(at: Vector3, height: float) -> void:
	block(at, Vector3(.95, height, .95))
	block(at + Vector3(0, .34, 0), Vector3(1.15, .3, 1.15))

func commit() -> ArrayMesh:
	return _mesh.commit()
