extends SceneTree
## The speakers and walls of "Match the scene" against the scenes as built. Prints the descriptions for
## tools/media/test_scene_sound.py, which plays and measures them: every scene, then far corners of the halls.
const SceneSound := preload("res://scripts/scene_sound.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const Library := preload("res://scripts/background_library.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func near(a: float, b: float) -> bool: return absf(a - b) < .011

## One line of a speaker against where it hangs and what it points at.
func spot(line: Array, speaker: Array) -> bool:
	return Vector3(line[1], line[2], line[3]).distance_to(speaker[2]) < .001 and Vector3(line[4], line[5], line[6]).distance_to(speaker[3]) < .001

func read(id: String) -> Dictionary:
	var lines := {}
	for line in SceneSound.describe(id).split("\n"):
		var words := line.split(" ")
		if not lines.has(words[0]): lines[words[0]] = []
		lines[words[0]].append(Array(words.slice(1)).map(func(word): return word.to_float()))
	return lines

## Every seat of a hall. Returns the outermost ones and one on the side for measuring.
func check_seats(hall: String) -> Dictionary:
	var data := Halls.manifest(hall)
	var at := {}
	for seat in data.seats: at[seat.id] = Vector3(seat.eye_position[0], seat.eye_position[1], seat.eye_position[2])
	var usual := read(hall)
	check(not usual.has("front") and SceneSound.scene("cinema", hall, at[data.default_seat]) == hall and SceneSound.front(hall) == 0., "The usual seat: " + hall)
	var picture: Array = data.screen.position
	var ok := true
	for id in at:
		var place := SceneSound.scene("cinema", hall, at[id])
		if place == hall: continue
		var lines := read(place); var seat: Array = lines.seat[0]
		var other := read(SceneSound.scene("cinema", hall, at[id] * Vector3(-1, 1, 1)))
		var way := Vector3(picture[0], 0, picture[2]) - Vector3(at[id].x, 0, at[id].z)
		ok = ok and near(seat[0], at[id].x) and near(seat[1], at[id].y) and near(seat[2], at[id].z) \
			and Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(-lines.front[0][0])).is_equal_approx(way.normalized()) \
			and lines.echo[0][0] <= usual.echo[0][0] + 2.001 and lines.echo[0][0] >= usual.echo[0][0] - 6.001 \
			and near(lines.echo[0][0] - lines.echo[0][1], usual.echo[0][0] - usual.echo[0][1]) and lines.echo[0].slice(2) == usual.echo[0].slice(2)
		for pair in [["FL", "FR"], ["SL", "SR"], ["BL", "BR"], ["FC", "FC"]]:
			ok = ok and lines[pair[0]].size() == usual[pair[0]].size()
			var built := SceneSound._hall_speakers(hall).filter(func(speaker): return speaker[0] == pair[0])
			for i in lines[pair[0]].size():
				ok = ok and near(lines[pair[0]][i][0], other[pair[1]][i][0]) and spot(lines[pair[0]][i], built[i]) and lines[pair[0]][i][0] > .4 and lines[pair[0]][i][0] < 2.4
		if not ok: check(false, "Seat %s of %s: %s" % [id, hall, SceneSound.describe(place)]); break
	check(ok, "All seats: " + hall)
	var first := read(SceneSound.scene("cinema", hall, at[data.seats[0].id])); var last := read(SceneSound.scene("cinema", hall, at[data.seats[-1].id]))
	check(first.echo[0][0] < usual.echo[0][0] - 1 and last.echo[0][0] > usual.echo[0][0] + .5 and first.front[0][0] > 15 and last.front[0][0] < -5, "Drier in front, more room at the back: " + hall)
	var rows: Array = data.seats.map(func(seat): return seat.id.left(1))
	var middle: String = str(data.default_seat).substr(1)
	var found := {}
	for id in [data.seats[0].id, rows[0] + middle, str(data.default_seat).left(1) + data.seats[-1].id.substr(1), rows[-1] + middle, data.seats[-1].id]:
		if at.has(id): found["%s_%s" % [hall, id]] = SceneSound.describe(SceneSound.scene("cinema", hall, at[id]))
	check(found.size() == 5, "Corners to measure: " + hall)
	return found

func _initialize() -> void:
	var all := {}
	var seats := {}
	for hall in Halls.PUBLIC: seats.merge(check_seats(hall))
	check(SceneSound.scene("cinema", Halls.VHS, Vector3(0, 1.12, 1.95)) == Halls.VHS and SceneSound.scene("cinema", "nowhere", Vector3.ZERO).is_empty(), "One seat, no hall")
	for id in SceneSound.ECHO:
		var lines := read(id)
		all[id] = SceneSound.describe(id)
		check(SceneSound.LEVEL.has(id) and lines.has("seat") and (lines.has("room") or lines.has("open")), "Complete: " + id)
		for pair in [["FL", "FR"], ["SL", "SR"], ["BL", "BR"]]:
			var left: Array = lines.get(pair[0], []); var right: Array = lines.get(pair[1], [])
			check(left.size() == right.size() and range(left.size()).all(func(i): return left[i][1] < 0 and near(left[i][1], -right[i][1]) and left[i][2] == right[i][2] and left[i][3] == right[i][3]), "Mirrored: %s %s" % [id, pair[0]])
		check(lines.has("FC") and lines.has("FL") and lines.has("SL"), "Front and surrounds: " + id)
		if SceneSound.WALLS.has(id):
			var hall := Halls.manifest(id); var walls: Array = SceneSound.WALLS[id]
			check(near(walls[0], hall.design.room_half_width) and near(walls[1], hall.design.room_front) and near(walls[2], hall.design.room_back) and near(walls[3], hall.room.height), "Walls as built: " + id)
	var attic := load("res://environments/magic_cottage/film_screen.gd")
	check(all.attic.contains("seat 0.0 1.15 1.82") and attic.SEAT.is_equal_approx(Vector3(0, 1.15, 1.82)) and attic.HOME.origin.is_equal_approx(Vector3(0, 1.75, -4.725)), "Attic seat and screen")
	var concert := load("res://environments/galaxy_concert/layout.gd")
	check(concert.EYE == Vector3(0, 1.6, 38) and concert.SIZE.x == 40. and all.concert.contains("seat 0.0 1.6 38.0"), "Concert seat and screen")
	for choice in ["cinema", "magic_cottage", "christmas_cabin", "private_beach", "galaxy_concert", "aegean_terrace"]:
		for hall in Halls.PUBLIC + [Halls.VHS]: check(all.has(SceneSound.scene(choice, hall)), "Has a sound: %s %s" % [choice, hall])
	for choice in ["", "dark", "passthrough", "belfast", "night", "wireframe", "custom"]: check(SceneSound.scene(choice, Halls.GRAND).is_empty(), "No room: " + choice)
	check(SceneSound.describe("nowhere").is_empty(), "Unknown scene")
	# To the letter what the user listened to and approved on 2026-12-28. Ask before changing it.
	check(str(all[Halls.GRAND]).md5_text() == "fa0dc497fb5cf0ee897c87be0cfa9cf4", "The giant hall's usual seat sounds as approved")
	print("SCENES " + JSON.stringify(all))
	print("SEATS " + JSON.stringify(seats))
	print("Scene sound: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
