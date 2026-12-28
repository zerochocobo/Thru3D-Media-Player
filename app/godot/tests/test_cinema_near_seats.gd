extends SceneTree
## The finely built chairs around the viewer (cinema_near_seats.gd): at every seat of the three
## auditoriums the right ones appear, and exactly those ordinary chairs step aside.
## godot --headless --xr-mode off --path app/godot --script res://tests/test_cinema_near_seats.gd
const NearSeats := preload("res://scripts/environments/cinema_near_seats.gd")
const Loader := preload("res://scripts/environments/cinema_loader.gd")
const HALLS := ["grand_cinema", "scope_cinema", "studio_cinema"]
## One chair with its share of the row, and what the nine of them may come to.
const CHAIR_TRIANGLES := 31000

var checks := 0
var failures := 0

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		if failures < 20: push_error(text)

func _initialize() -> void:
	for adapter in [["Adreno (TM) 650", false], ["Adreno (TM) 740", true], ["Adreno (TM) 830", true], ["NVIDIA GeForce", true]]:
		check(NearSeats.suits(adapter[0]) == adapter[1], "Fine chairs on " + adapter[0])
	_shrunk_copies()
	for hall in HALLS:
		_hall(hall)
		_runs(hall)
	print("CINEMA_NEAR_SEATS checks=%d failures=%d" % [checks, failures])
	quit(1 if failures else 0)

## Rough surfaces read their blur from the smaller copies of the reflected room, and fine edges break
## into dots without those of the relief. A texture imported before its settings were pinned has none.
func _shrunk_copies() -> void:
	var paths := [NearSeats.GRAIN]
	for hall in HALLS + ["vhs_cinema"]:
		for file in [NearSeats.SURROUNDINGS, "cinema_seat_albedo.jpg", Loader.SEAT_DETAIL_NAME]: paths.append("res://environments/%s/%s" % [hall, file])
	for part in ["props", "furniture"]:
		for file in ["color.jpg", "detail.png"]: paths.append("res://environments/vhs_cinema/cinema_%s_%s" % [part, file])
	for path in paths:
		var image: Image = (load(path) as Texture2D).get_image()
		check(image.has_mipmaps() and image.is_compressed(), path + " was imported with its smaller copies")


## Near and far chairs take turns: at every seat exactly one of the two is drawn wherever the head
## is, and a head that only sways exchanges none. Viewers saw chairs vanish and tremble otherwise.
func _runs(hall: String) -> void:
	var folder := "res://environments/" + hall + "/"
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder + "manifest.json"))
	for reach in [Loader.SEAT_DETAIL_RANGE, Loader.SEAT_DETAIL_FAR]:
		var room: Node3D = load(folder + "cinema.glb").instantiate()
		root.add_child(room)
		var pairs := []
		for near: MeshInstance3D in room.find_children("Seats_*_near", "MeshInstance3D", true, false):
			pairs.append([near, room.find_child(str(near.name).replace("_near", "_far"), true, false)])
		check(pairs.size() > 0 and Loader.follow_seat_detail(room, reach) == pairs.size(), hall + ": every run of chairs has its plain twin")
		var runs := room.get_node("SeatRuns")
		var broken := 0
		var exchanged := 0
		var detailed := 0
		for seat in data.seats:
			var eye := Vector3(seat.eye_position[0], seat.eye_position[1], seat.eye_position[2])
			runs._held = Vector3.INF
			runs.follow(eye)
			var shown := pairs.map(func(pair): return pair[0].visible)
			detailed += shown.count(true)
			for sway in [Vector3(.004, 0, 0), Vector3(-.03, .01, .02), Vector3(.12, 0, -.1), Vector3(-.15, -.05, .12), Vector3(.2, .05, .2)]:
				runs.follow(eye + sway)
				broken += pairs.filter(func(pair): return pair[0].visible == pair[1].visible).size()
				exchanged += int(shown != pairs.map(func(pair): return pair[0].visible))
		check(detailed > data.seats.size(), "%s: chairs near the viewer are drawn in detail" % hall)
		check(broken == 0, "%s: %d times a run was drawn twice or not at all" % [hall, broken])
		check(exchanged == 0, "%s: %d times swaying exchanged chairs" % [hall, exchanged])
		if reach == Loader.SEAT_DETAIL_RANGE:
			for pair in pairs: _twins(hall, pair[0], pair[1])
		room.free()

## The plain chair reaches as far as the near one on every side, and is lit alike at shared points.
func _twins(hall: String, near: MeshInstance3D, far: MeshInstance3D) -> void:
	var a := near.get_aabb()
	var b := far.get_aabb()
	var gaps := [absf(a.position.x - b.position.x), absf(a.end.x - b.end.x), absf(a.position.z - b.position.z), absf(a.end.z - b.end.z), absf(a.end.y - b.end.y)]
	check(near.transform.is_equal_approx(far.transform) and gaps.max() < .02, "%s %s: the plain chairs fill the same room, %s" % [hall, far.name, gaps])
	var here: Array = near.mesh.surface_get_arrays(0)
	var there: Array = far.mesh.surface_get_arrays(0)
	var lit := {}
	for index in here[Mesh.ARRAY_VERTEX].size():
		var place := [Vector3i((here[Mesh.ARRAY_VERTEX][index] * 2000).round()), Vector2i((here[Mesh.ARRAY_TEX_UV][index] * 8192).round())]
		var light: Color = here[Mesh.ARRAY_COLOR][index]
		if not lit.has(place) or lit[place].get_luminance() < light.get_luminance(): lit[place] = light
	var shared := 0
	var unlike := 0
	for index in there[Mesh.ARRAY_VERTEX].size():
		var key := [Vector3i((there[Mesh.ARRAY_VERTEX][index] * 2000).round()), Vector2i((there[Mesh.ARRAY_TEX_UV][index] * 8192).round())]
		if not lit.has(key): continue
		var other: Color = lit[key]
		var own: Color = there[Mesh.ARRAY_COLOR][index]
		shared += 1
		unlike += int(maxf(maxf(absf(own.r - other.r), absf(own.g - other.g)), absf(own.b - other.b)) > .02)
	check(shared > there[Mesh.ARRAY_VERTEX].size() * .6 and unlike == 0, "%s %s: %d of %d shared points, %d lit differently" % [hall, far.name, shared, there[Mesh.ARRAY_VERTEX].size(), unlike])


func _hall(hall: String) -> void:
	var folder := "res://environments/" + hall + "/"
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder + "manifest.json"))
	var light: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(folder + NearSeats.LIGHT))
	var room: Node3D = load(folder + "cinema.glb").instantiate()
	# Where each ordinary chair's vertices say their chair stands.
	var ordinary := {}
	var runs := 0
	for node in room.find_children("Seats_*", "MeshInstance3D", true, false):
		if str(node.name).ends_with("_far") or node.name == "Seats_Props": continue
		runs += 1
		for surface in node.mesh.get_surface_count():
			var arrays: Array = node.mesh.surface_get_arrays(surface)
			var custom: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
			for index in range(3, custom.size(), 4):
				var at: Vector3 = node.transform * Vector3(custom[index], 0, 0)
				ordinary[Vector3i((at * 100).round())] = at
	room.free()
	check(runs > 0 and ordinary.size() == data.seats.size(), "%s: %d chairs know their own place, of %d" % [hall, ordinary.size(), data.seats.size()])
	var seats := NearSeats.new()
	var plain := ShaderMaterial.new()
	plain.shader = Loader.NEAR_SEAT_SHADER
	var blank := ImageTexture.create_from_image(Image.create_empty(4, 4, false, Image.FORMAT_RGBA8))
	var eye := Node3D.new()
	root.add_child(eye)
	check(seats.setup(data, load(folder + NearSeats.MODEL), light, plain, blank, blank, eye), hall + ": the fine chair loads")
	root.add_child(seats)
	# Baked with a step close behind it; the backs of the last row stand in the open.
	var rear: Array = light.get("rear", [])
	check(rear.size() == 3 and rear.all(func(part): return part.size() == 6) and rear[0][3] > .02, "%s: what falls on the backs of the last row %s" % [hall, rear])
	var triangles := 0
	for mesh: Mesh in [seats._chairs[0].mesh, seats._ends[0].mesh]:
		for surface in mesh.get_surface_count(): triangles += mesh.surface_get_array_index_len(surface) / 3
	check(triangles > 8000 and triangles <= CHAIR_TRIANGLES, "%s: %d triangles in a fine chair" % [hall, triangles])
	for seat in data.seats:
		eye.position = Vector3(seat.eye_position[0], seat.eye_position[1], seat.eye_position[2])
		seats.follow(eye.transform)
		var places: PackedVector3Array = plain.get_shader_parameter("replaced")
		check(places.size() == plain.get_shader_parameter("replaced_count") and places.size() >= 2 and places.size() <= NearSeats.COUNT, "%s %s: %d fine chairs" % [hall, seat.id, places.size()])
		check(seats._own == 0 and places[0].distance_to(eye.position - Vector3(0, float(data.design.seated_eye_height), -float(data.design.seat_line_from_eye))) < .01, "%s %s: the viewer's own chair is one of them" % [hall, seat.id])
		for slot in NearSeats.COUNT:
			check(seats._chairs[slot].visible == (slot < places.size()), "%s %s: only chosen chairs are drawn" % [hall, seat.id])
			if slot >= places.size(): continue
			var place := places[slot]
			var row: int = data.seats.filter(func(s): return absf(s.eye_position[0] - place.x) < .01 and absf(s.eye_position[2] + data.design.seat_line_from_eye - place.z) < .01)[0].row
			check(seats.materials[slot].get_shader_parameter("rear_open") == float(row == int(data.design.row_count)), "%s %s: only backs with nothing behind them are lit as such" % [hall, seat.id])
			check(seats._chairs[slot].position.is_equal_approx(places[slot]), "%s %s: a fine chair stands where one steps aside" % [hall, seat.id])
			var hidden := 0
			for at: Vector3 in ordinary.values(): hidden += int(at.distance_to(places[slot]) < .2)
			check(hidden == 1, "%s %s: %d ordinary chairs step aside for one" % [hall, seat.id, hidden])
		var gain: Array = light.get(seat.id, [])
		check(gain.size() == 9 and gain.all(func(value): return value > 0 and value <= 8.), "%s %s: its share of light" % [hall, seat.id])
	# Up the aisle and gone: nothing may stay hidden behind the viewer.
	eye.position = Vector3(0, 90, 0)
	seats.follow(eye.transform)
	check(plain.get_shader_parameter("replaced_count") == 0 and not seats._chairs[0].visible, hall + ": every ordinary chair is back once the viewer leaves")
	seats.free()
	eye.free()
	print("%s seats=%d fine_triangles=%d" % [hall, data.seats.size(), triangles])
