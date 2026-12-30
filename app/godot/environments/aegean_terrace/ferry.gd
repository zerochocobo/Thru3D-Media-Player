extends RefCounted
## Coastal car ferry. In metres, +X towards the bow. Each station gives the
## lengthwise position, half beam and rise from the base line of a deck.
var _mesh := SurfaceTool.new()

func _face(a: Vector3, b: Vector3, c: Vector3, d: Vector3, paint: Color, lamp: float) -> void:
	var normal := (b - a).cross(c - a).normalized()
	var sky := .45 + .32 * normal.y + .18 * normal.dot(Vector3(-.8, .1, .6))
	_mesh.set_color(Color(paint.r * sky, paint.g * sky, paint.b * sky, lamp))
	for point: Vector3 in [a, b, c, a, c, d]:
		_mesh.add_vertex(point)

## Build a closed deck from two horizontal contours. The sides can flare
## out at the waterline or rake back like the windscreen of the bridge.
func _deck(stations: Array[Vector3], y: float, height: float, paint: Color, lamp := 0., flare := 0., rake := 0.) -> void:
	var lower: Array[Vector3] = []
	var upper: Array[Vector3] = []
	for side in [-1., 1.]:
		var row := stations.duplicate()
		if side > 0: row.reverse()
		for q: Vector3 in row:
			lower.append(Vector3(q.x, y + q.z, side * q.y))
			upper.append(Vector3(q.x + rake, y + height + q.z, side * (q.y + flare)))
	for i in lower.size():
		var j := (i + 1) % lower.size()
		_face(lower[i], upper[i], upper[j], lower[j], paint, lamp if absf(lower[i].x - lower[j].x) > .1 else lamp * .45)
	# Close the roof across the beam, keeping the raised foredeck.
	for i in stations.size() - 1:
		var k := upper.size() - i - 1
		_face(upper[i], upper[k], upper[k - 1], upper[i + 1], paint, 0.)

func _block(aft: float, fore: float, beam: float, y: float, height: float, paint: Color, lamp := 0., rake := 0.) -> void:
	_deck([Vector3(aft, beam, 0), Vector3(fore, beam, 0)], y, height, paint, lamp, 0., rake)

func build() -> ArrayMesh:
	_mesh.begin(Mesh.PRIMITIVE_TRIANGLES)
	var white := Color(.58, .56, .53)
	var blue := Color(.022, .052, .125)
	var glass := Color(.023, .049, .063)
	# Square transom, parallel midbody, flared bow and raised forecastle.
	var hull: Array[Vector3] = [Vector3(-56, 7, 0), Vector3(-50, 9, 0), Vector3(-36, 9.8, 0),
		Vector3(30, 9.8, 0), Vector3(43, 8, .45), Vector3(52, 4, 1.4), Vector3(57, .15, 2.1)]
	_deck(hull, -.65, 5.6, blue, 0., .65, 1.6)
	_deck(hull, 4.95, .65, white, 0., .65, 1.6)
	# Recessed promenades between projecting deck edges.
	for i in 3:
		var y := 5.6 + i * 2.8
		var aft := -49. + i * 5.
		var fore := 39. - i * 1.8
		_block(aft, fore, 9.1, y, 1., white)
		_block(aft, fore, 9.1, y + 1., 1.28, glass, .32)
		_block(aft - 1., fore + .5, 9.65, y + 2.28, .52, white)
	# Bridge wings, sloped glass, sun visor and signal mast.
	_block(16, 33, 10.3, 14., .9, white)
	_block(17, 33, 9.9, 14.9, 1.75, glass, .12, .8)
	_block(16, 35, 10.35, 16.65, .45, white)
	_block(21, 21.68, .42, 17.1, 5., white)
	_block(20, 23, 1.8, 19., .45, white)
	_block(21, 21.68, .42, 22.1, .7, white, 1.)
	# Lifeboat housings and a raked stack with a black exhaust cap.
	_block(-34, -24, 3.4, 14., 5.3, blue, 0., -1.6)
	_block(-35.6, -25.6, 3.4, 19.3, .95, Color(.013, .018, .024))
	_block(-9, 9, 5., 14., 1.15, white)
	for x in [-19., -8., 3.]:
		_block(x, x + 8., 9.7, 10.55, 1.2, Color(.72, .16, .032))
	return _mesh.commit()
