extends SceneTree
## Adversarial support and clearance cases, in scan metres around the camera.
const Floor := preload("res://scripts/scene_import/scene_import_gaussian_floor.gd")
var checks := 0
var failures := 0

func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(message)

func _grid(height: float, angle: float = 0.0, extent: int = 10) -> PackedVector3Array:
	var points := PackedVector3Array()
	for iz in range(-extent, extent + 1):
		for ix in range(-extent, extent + 1):
			for offset: float in [-.05, 0.0, .05]:
				var x := ix * .2 + offset
				points.append(Vector3(x, height + x * tan(deg_to_rad(angle)), iz * .2 + offset))
	return points

func _limits() -> void:
	for pair: Array in [[-.8, 0.0], [.1, 0.0], [-4.0, 0.0], [-1.6, 31.0], [-1.6, 50.0]]:
		_check(Floor.build(_grid(pair[0], pair[1]), Basis.IDENTITY, Vector3.ZERO) == null,
			"No landing on a tabletop, ceiling, remote plane or steep bank: %s" % [pair])
	_check(Floor.build(_grid(-1.6, 0, 2), Basis.IDENTITY, Vector3.ZERO) == null, "Small disconnected pads are ignored")
	var sparse := PackedVector3Array()
	for i in 160: sparse.append(Vector3(i % 16, -1.6, -i / 16))
	_check(Floor.build(sparse, Basis.IDENTITY, Vector3.ZERO) == null, "Sparse outliers do not make a floor")
	var limit := Floor.build(_grid(-1.6, 30.0), Basis.IDENTITY, Vector3.ZERO)
	_check(limit != null and limit.standable(Vector3(0, -1.6, 0)), "Exactly 30 degrees remains usable")

func _room() -> void:
	var points := PackedVector3Array()
	for p in _grid(-1.6, 0, 15):
		if absf(p.x + 1) < .30 and absf(p.z + 1) < .30: continue
		if p.z > 1.1: p.y += .32
		points.append(p)
		if p.z < -1.7 and absf(p.x) < .3: points.append(p + Vector3.UP * 1.4)
		if p.x > 1.5 and p.z < -.8: points.append(p + Vector3.UP * .85)
	for iy in 50:
		for iz in range(-14, 15):
			points.append(Vector3(1.2, -1.6 + iy * .04, iz * .04))
	points.append(Vector3(0, -4, 0))
	points.append(Vector3(NAN, 0, 0))
	var ground := Floor.build(points, Basis.IDENTITY, Vector3.ZERO)
	_check(ground != null, "The open part of the room is usable")
	if not ground: return
	_check(ground.standable(ground.spawn.origin) and ground.spawn.origin.y < -1.5, "Start on the large floor, not on the raised platform")
	_check(ground.standable(Vector3(0, -1.6, 0)), "An isolated low outlier does not pull down the floor")
	_check(ground.segment(Vector3(-1, 0, -1), Vector3(-1, -3, -1)).is_empty(), "No plane spans an unseen hole")
	_check(not ground.standable(Vector3(-.6, -1.6, -1)), "Footprint at the edge of the hole has no support")
	_check(not ground.standable(Vector3(0, -1.6, 1)), "A footprint over a step cannot land")
	_check(ground.standable(Vector3(0, -1.28, 2)), "A broad upper landing works at its own height")
	_check(not ground.standable(Vector3(0, -1.6, -2)), "Low overhang blocks standing")
	_check(ground.standable(Vector3(0, -1.6, -2), .5), "A room enlarged twice has enough clearance")
	_check(not ground.standable(Vector3(2, -1.6, -2)), "A table blocks the floor below it")
	for sign_x: float in [1.0, -1.0]:
		var wall: Dictionary = ground.segment(Vector3(1.2 - sign_x, -.4, 0), Vector3(1.2 + sign_x, -.4, 0))
		_check(not wall.get("surface", true), "A wall intercepts a crossing arc in either direction")

func _split() -> void:
	var points := _grid(-1.6, 0, 14)
	for p in points.duplicate():
		if absf(p.x + .4) < .1: points.append(p + Vector3.UP * 1.35)
	var room := Floor.build(points, Basis.IDENTITY, Vector3.ZERO)
	_check(room != null and room.spawn.origin.x > .8 and room.spawn.origin.x < 1.6, "Low clearance splits the room, entry chooses the open side")
	var large := Floor.build(points, Basis.IDENTITY, Vector3.ZERO, .5)
	_check(large != null and absf(large.spawn.origin.x) < .1, "A doubled room has clearance under the beam")
	_check(Floor.build(points, Basis.IDENTITY, Vector3.ZERO, 20) == null, "No grounded entry in a miniature with no standing room")

func _wide() -> void:
	var points := PackedVector3Array()
	# Sparse distant noise comes before a good floor near the capture eye.
	for iz in range(-100, 0):
		for ix in range(-140, 141):
			points.append(Vector3(.2 * ix, .1, .2 * iz - 5))
	points.append_array(_grid(-1.6))
	var ground := Floor.build(points, Basis.IDENTITY, Vector3.ZERO)
	_check(ground != null and ground.standable(Vector3(0, -1.6, 0)), "Large scans keep nearby support within the column budget")

func _initialize() -> void:
	_limits()
	_room()
	_split()
	_wide()
	print("Gaussian floor: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
