extends SceneTree
## The speakers and walls of "Match the scene" against the scenes as built. Prints the descriptions for
## tools/media/test_scene_sound.py, which plays and measures them.
const SceneSound := preload("res://scripts/scene_sound.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const Library := preload("res://scripts/background_library.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func near(a: float, b: float) -> bool: return absf(a - b) < .011

func _initialize() -> void:
	var all := {}
	for id in SceneSound.ECHO:
		var lines := {}
		for line in SceneSound.describe(id).split("\n"):
			var words := line.split(" ")
			if not lines.has(words[0]): lines[words[0]] = []
			lines[words[0]].append(Array(words.slice(1)).map(func(word): return word.to_float()))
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
	for choice in ["cinema", "magic_cottage", "christmas_cabin", "private_beach", "galaxy_concert"]:
		for hall in Halls.PUBLIC + [Halls.VHS]: check(all.has(SceneSound.scene(choice, hall)), "Has a sound: %s %s" % [choice, hall])
	for choice in ["", "dark", "passthrough", "belfast", "night", "wireframe", "custom"]: check(SceneSound.scene(choice, Halls.GRAND).is_empty(), "No room: " + choice)
	check(SceneSound.describe("nowhere").is_empty(), "Unknown scene")
	print("SCENES " + JSON.stringify(all))
	print("Scene sound: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
