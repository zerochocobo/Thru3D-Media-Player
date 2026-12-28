extends SceneTree
## Check data against packaged room geometry without starting any audio players.
const Acoustics := preload("res://scripts/environments/cinema_acoustics.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const COUNTS := {
	Halls.GRAND: {"screen":5, "side":10, "rear":2},
	Halls.SCOPE: {"screen":5, "side":8, "rear":2, "top":6},
	Halls.STUDIO: {"screen":3, "side":4, "rear":2, "top":4},
	Halls.VHS: {"tv":2}
}
var checks := 0
var failures := 0

func check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", detail)

func _initialize() -> void:
	check(Acoustics.layout("unknown").is_empty(), "Unknown halls have no layout")
	for id in COUNTS:
		_check_room(id)
	var copy := Acoustics.layout(Halls.VHS)
	copy.speakers[0].position = Vector3.ZERO
	check(Acoustics.layout(Halls.VHS).speakers[0].position.x < 0, "Layouts are independent")
	print("CINEMA_ACOUSTICS checks=%d failures=%d" % [checks, failures])
	quit(int(failures > 0))

func _v(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])

func _check_room(id: String) -> void:
	var layout := Acoustics.layout(id)
	var data := Halls.manifest(id)
	check(not layout.is_empty() and layout.hall == id and not data.is_empty(), id + " layout and manifest")
	if data.is_empty() or layout.is_empty(): return
	check(layout.default_seat == data.default_seat and layout.listener.is_equal_approx(_v(data.spawn.eye_position)),
		id + " reference seat and eye position")
	var counts := {}
	var sources := {}
	for source in layout.speakers:
		var label: String = id + "/" + source.id
		check(not sources.has(source.id), label + " unique ID")
		sources[source.id] = source
		counts[source.role] = counts.get(source.role, 0) + 1
		check(source.direction.is_normalized() and source.direction.is_equal_approx(source.position.direction_to(source.target)),
			label + " beam axis")
		check(source.virtual == (source.role == "screen"), label + " only screen channels are virtual")
		if source.role == "screen":
			var centre := _v(data.screen.position)
			check(source.target == layout.listener and source.position.z < centre.z
				and is_equal_approx(source.position.y, centre.y) and absf(source.position.x) < data.screen.width * .5,
				label + " behind the screen, pointed at the reference seat")
	check(counts == COUNTS[id], "%s speaker counts %s" % [id, counts])
	if id == Halls.VHS:
		for i in 2:
			var speaker: Dictionary = sources[["tv_L", "tv_R"][i]]
			check(speaker.position.is_equal_approx(_v(data.design.tv_speakers[i])) and speaker.target == layout.listener,
				"TV speaker matches the cabinet and points at the sofa")
		return
	check(sources.screen_C.position.x == 0 and sources.screen_L.position.x < 0 and sources.screen_R.position.x > 0,
		id + " screen left, centre, right")
	if id != Halls.STUDIO:
		check(sources.screen_L.position.x < sources.screen_LC.position.x and sources.screen_LC.position.x < 0
			and sources.screen_RC.position.x > 0 and sources.screen_RC.position.x < sources.screen_R.position.x,
			id + " intermediate screen channels")
	_check_grilles(id, sources)

func _check_grilles(id: String, sources: Dictionary) -> void:
	# As in test_cinema_geometry, read the actual GLB without editor import.
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var error := doc.append_from_file(Halls.path(id, "cinema.glb"), state)
	check(error == OK, id + " GLB readable")
	if error != OK: return
	var scene := doc.generate_scene(state)
	check(scene != null, id + " GLB scene")
	if scene == null: return
	var hall := scene.find_child("Hall", true, false) as MeshInstance3D
	check(hall != null and hall.mesh != null, id + " hall mesh")
	if hall == null or hall.mesh == null:
		scene.free()
		return
	var matches := {}
	var area := .53 * .83 * (.49 if id == Halls.STUDIO else 1.0)
	for index in hall.mesh.get_surface_count():
		if hall.mesh.surface_get_material(index).resource_name != "HallSpeaker": continue
		var arrays := hall.mesh.surface_get_arrays(index)
		var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		for i in range(0, indices.size(), 3):
			var a := hall.transform * vertices[indices[i]]
			var b := hall.transform * vertices[indices[i + 1]]
			var c := hall.transform * vertices[indices[i + 2]]
			# Each 0.53 x 0.83 m grille consists of two clockwise triangles.
			# The boutique hall hangs smaller cabinets.
			var normal := (c - a).cross(b - a)
			if a.z <= 0 or absf(normal.length() - area) > .001: continue
			# The longest edge is the rectangle's diagonal.
			var longest := maxf(a.distance_squared_to(b), maxf(a.distance_squared_to(c), b.distance_squared_to(c)))
			var centre := (a + b) * .5
			if a.distance_squared_to(c) == longest: centre = (a + c) * .5
			elif b.distance_squared_to(c) == longest: centre = (b + c) * .5
			var found := false
			for source in sources.values():
				if source.virtual or centre.distance_to(source.position) > .001: continue
				found = true
				matches[source.id] = matches.get(source.id, 0) + 1
				check(normal.normalized().dot(source.direction) > .99999, id + "/" + source.id + " facing")
				break
			check(found, "%s grille centre %s" % [id, centre])
	scene.free()
	for source in sources.values():
		if not source.virtual:
			check(matches.get(source.id, 0) == 2, id + "/" + source.id + " matches both grille triangles")
