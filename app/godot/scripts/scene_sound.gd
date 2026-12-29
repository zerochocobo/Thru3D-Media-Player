extends RefCounted
## Where film and music sound comes from in the player's own scenes, and how each scene echoes. The native
## player works the sound out from this text (native/mpv/scene_sound.h lists the lines). Positions follow the
## scenes as built, seen from the usual seat; test_scene_sound compares them. ECHO and LEVEL are chosen by
## ear and by measurement: after changing anything here run tools/media/test_scene_sound.py.
const Acoustics := preload("res://scripts/environments/cinema_acoustics.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const ATTIC := "attic" # Also its other styles and the Christmas cabin: one floor plan, one seat.
const BEACH := "beach"
const CONCERT := "concert"
## Early and late echo against the direct sound in dB, seconds until low, middle and high notes are gone,
## milliseconds before the late echo, walls a reflection may touch, the pitch above which walls swallow it.
const ECHO := {
	# Cinemas are damped rooms. These die away sooner than Dolby and THX ask for (0.45 s at 920 cubic metres),
	# and far below a real hall's level: films carry their own echo, and voices must stay clear.
	Halls.GRAND: [-13., -17., .85, .65, .40, 28., 2, 3500.],
	Halls.SCOPE: [-13., -18., .60, .46, .30, 20., 2, 3700.],
	Halls.STUDIO: [-12., -18., .40, .32, .22, 12., 3, 4000.],
	Halls.VHS: [-9., -14., .34, .28, .20, 6., 3, 4500.],
	ATTIC: [-9., -12., .60, .52, .36, 10., 3, 5500.],
	BEACH: [-24., -200., 0., 0., 0., 0., 1, 1600.],
	CONCERT: [-19., -13., 2.2, 1.7, .9, 70., 1, 3000.],
	# The rooms of imported scenes. None echoes noticeably more than the player's own of its size.
	"room_40": [-11., -17., .32, .27, .20, 6., 3, 4500.],
	"room_110": [-10., -15., .42, .36, .26, 8., 3, 5000.],
	"room_380": [-10., -14., .55, .46, .32, 11., 3, 4800.],
	"room_1500": [-12., -15., .75, .60, .40, 16., 3, 4200.],
	"room_6300": [-13., -15., 1.0, .80, .50, 24., 2, 3800.],
	"room_25000": [-14., -14.5, 1.5, 1.15, .65, 36., 2, 3400.]}
## Treble given back for what the echo takes, and loudness: every scene as loud as plain stereo. Then what the
## echo adds to the low end, for the low bass channel, which has no echo. All in dB.
const LEVEL := {Halls.GRAND: [0., -2.2, 2.7], Halls.SCOPE: [0., -1.7, 1.8], Halls.STUDIO: [1.6, -2.4, 2.3], Halls.VHS: [2., -2.4, 0.],
	ATTIC: [.6, -3.3, 5.4], BEACH: [0., -1.1, 1.4], CONCERT: [0., -1.9, 1.1],
	"room_40": [0., -1.9, .1], "room_110": [.3, -2.2, 1.3], "room_380": [.3, -2.2, 2.6], "room_1500": [0., -2., 2.7],
	"room_6300": [0., -2., 3.5], "room_25000": [0., -2., 4.]}
## Half width, front, back and height of each hall, from its manifest.
const WALLS := {Halls.GRAND: [17., -5., 32.4, 26.], Halls.SCOPE: [10.8, -5., 21.6, 10.8],
	Halls.STUDIO: [5.95, -5., 11.9, 6.8], Halls.VHS: [1.84, -.95, 3.35, 2.42]}
## Imported scenes: how much air there is around the viewer is only an estimate, and nobody hears half a metre.
## So the nearest of these stands for it, named by its cubic metres: width, height and depth.
const ROOMS := {"room_40": Vector3(3.6, 2.5, 4.4), "room_110": Vector3(5.5, 2.9, 7), "room_380": Vector3(9, 3.8, 11),
	"room_1500": Vector3(15, 5.5, 18), "room_6300": Vector3(22, 9.5, 30), "room_25000": Vector3(34, 16.5, 44)}
## The giant hall's usual seat keeps, to the letter, the sound the user listened to and approved on 2026-12-28. Its rows
## rose more steeply then: in the hall of today the picture is four degrees higher than this says.
## Every other seat follows the hall as built.
const HEARD := {Halls.GRAND: {"room": ["I12", Vector3(0, 12.52, 19.8), Vector3(0, 11.88881, -4), 32.0], "grilles": [
		["side_L1", Vector3(-16.32374, 10.22063, 7.02461), Vector3(9.9, 5.87, 7.2)],
		["side_L2", Vector3(-16.32353, 13.04097, 12.36849), Vector3(9.9, 8.72, 12.6)],
		["side_L3", Vector3(-16.32333, 15.86132, 17.71237), Vector3(9.9, 11.57, 18)],
		["side_L4", Vector3(-16.32313, 18.68167, 23.05625), Vector3(9.9, 14.42, 23.4)],
		["side_L5", Vector3(-16.32914, 21.08158, 28.40004), Vector3(9.9, 17.27, 28.8)],
		["rear_L", Vector3(-6.3, 20.21035, 31.81328), Vector3(-6.3, 4.92, 5.4)]
	]}}
const SMALLEST := 4.
const MIRROR := Vector3(-1, 1, 1)
## Another seat of a hall. The three channels of the screen stay as loud as each other, so that voices never
## lean to one side; the surrounds change by half of what they do in a real hall, by so many dB at most. The
## echo grows and fades with the way to the screen, but grows only a little. A third of that is what it does to
## the loudness, as measured.
const SEAT_LEVEL := 4.
const SEAT_ECHO := [-6., 2.]
const SEAT_TRIM := -1. / 3
static var _written := {}

## The scene behind a background choice, or nothing where a film has no room around it. In a hall the seat
## belongs to it: "grand_cinema -9.90 4.73 5.40" is its first row, far left. The usual seat goes without.
static func scene(choice: String, hall: String, seat := Vector3.INF) -> String:
	match choice:
		"cinema":
			if not WALLS.has(hall): return ""
			return hall if not seat.is_finite() or seat.distance_to(Acoustics.ROOMS[hall][1]) < .05 else "%s %.2f %.2f %.2f" % [hall, seat.x, seat.y, seat.z]
		"magic_cottage", "christmas_cabin": return ATTIC
		"private_beach", "aegean_terrace": return BEACH # Open air, the picture as wide and nearly as far.
		"galaxy_concert": return CONCERT
	return ""

## What sounds like a place of an imported scene (scene_import_room.gd) shown at this size, or nothing where that
## is not known. About as near to [before] it stays with that: a step to the side must not change the sound.
static func surroundings(found: Dictionary, size: float, before := "") -> String:
	if found.is_empty(): return ""
	if found.open: return BEACH
	var volume := maxf(found.volume * size * size * size, .001)
	if volume < SMALLEST: return "" # A gap the entry fell into, not a room.
	var best := ""
	var nearest := INF
	for id: String in ROOMS:
		var away := absf(log(volume / (ROOMS[id].x * ROOMS[id].y * ROOMS[id].z)))
		if id == before: away -= .4
		if away < nearest: nearest = away; best = id
	return best

static func describe(id: String) -> String:
	if not ECHO.has(id.get_slice(" ", 0)): return ""
	if not _written.has(id): _written[id] = "\n".join(_lines(id))
	return _written[id]

static func _line(name: String, values: Array) -> String:
	return name + "".join(values.map(func(value): return " " + String.num(value, 4)))

static func _speaker(name: String, at: Vector3, aim: Vector3, gain := 1.) -> String:
	return _line(name, [gain, at.x, at.y, at.z, aim.x, aim.y, aim.z])

## The left one and its mirror image.
static func _both(name: String, at: Vector3, aim: Vector3, gain := 1.) -> Array:
	return [_speaker(name + "L", at, aim, gain), _speaker(name + "R", at * MIRROR, aim * MIRROR, gain)]

## Degrees to the right that a seat of a hall looks at the middle of its screen, seen from above.
static func front(id: String) -> float:
	var words := id.split(" ")
	if words.size() < 4: return 0.
	var way: Vector3 = Acoustics.ROOMS[words[0]][2] - Vector3(words[1].to_float(), words[2].to_float(), words[3].to_float())
	return rad_to_deg(atan2(way.x, -way.z))

## The speakers of a hall, as [name, gain, position, aim].
static func _hall_speakers(id: String, heard := {}) -> Array:
	var hall := Acoustics.layout(id) if heard.is_empty() else Acoustics.layout(id, heard.room, heard.grilles)
	var found := []
	var both := func(name: String, at: Vector3, aim: Vector3, gain := 1.):
		found.append([name + "L", gain, at, aim]); found.append([name + "R", gain, at * MIRROR, aim * MIRROR])
	for speaker in hall.speakers:
		var at: Vector3 = speaker.position
		if speaker.id == "screen_C": found.append(["FC", 1., at, hall.listener])
		elif speaker.id == "screen_L": both.call("F", at, hall.listener)
		elif speaker.role == "side" and at.x < 0: both.call("S", at, speaker.target)
		elif speaker.role == "rear" and at.x < 0: both.call("B", at, speaker.target)
		elif speaker.id == "tv_L":
			# A television set with two small speakers plays everything.
			both.call("F", at, speaker.target); both.call("S", at, speaker.target, .7071)
			found.append(["FC", 1., at, speaker.target]); found.append(["FC", 1., at * MIRROR, speaker.target * MIRROR])
	return found

## How loud one channel's speakers are at a seat, and how loud the native player makes them there: it brings
## every channel to the same distance (SceneRoom::direct).
static func _loudness(speakers: Array, name: String, seat: Vector3) -> Vector2:
	var arrives := 0.; var evened := 0.
	for speaker in speakers:
		if speaker[0] != name: continue
		var way: Vector3 = seat - speaker[2]
		var toward: float = (speaker[3] - speaker[2]).normalized().dot(way.normalized())
		arrives += pow(speaker[1] * (.5 + .5 * toward) / way.length(), 2); evened += 1 / way.length_squared()
	return Vector2(sqrt(arrives), sqrt(arrives / evened) if evened > 0 else 0.)

## The hall from another seat than the usual one: the speakers' levels against the voice from the screen, whose
## own level stays, and in dB how much more echo there is.
static func _move(speakers: Array, usual: Vector3, seat: Vector3) -> float:
	var change := {}
	for name in ["FC", "FL", "FR", "SL", "SR", "BL", "BR"]:
		var before := _loudness(speakers, name, usual); var after := _loudness(speakers, name, seat)
		if before.x > 0: change[name] = [linear_to_db(after.x / before.x), before.y / after.y]
	var screen: float = change.FC[0]
	for speaker in speakers:
		speaker[1] *= change[speaker[0]][1]
		if not speaker[0].begins_with("F"): speaker[1] *= db_to_linear(clampf((change[speaker[0]][0] - screen) * .5, -SEAT_LEVEL, SEAT_LEVEL))
	return clampf(-screen, SEAT_ECHO[0], SEAT_ECHO[1])

static func _lines(place: String) -> Array:
	var id := place.get_slice(" ", 0)
	var echo: Array = ECHO[id].duplicate(); var level: Array = LEVEL[id].duplicate()
	var lines := []
	var seat: Vector3
	if WALLS.has(id):
		var heard: Dictionary = HEARD.get(id, {}) if place == id else {}
		var speakers := _hall_speakers(id, heard)
		seat = Acoustics.ROOMS[id][1] if heard.is_empty() else heard.room[1]
		if place != id:
			var words := place.split(" ")
			var usual := seat
			seat = Vector3(words[1].to_float(), words[2].to_float(), words[3].to_float())
			var more := _move(speakers, usual, seat)
			echo[0] += more; echo[1] += more
			level[1] += more * SEAT_TRIM; level[2] = linear_to_db(1 + (db_to_linear(level[2]) - 1) * db_to_linear(more))
			lines.append(_line("front", [front(place)]))
		lines.append(_line("room", [-WALLS[id][0], 0, WALLS[id][1], WALLS[id][0], WALLS[id][3], WALLS[id][2]]))
		for speaker in speakers: lines.append(_speaker(speaker[0], speaker[2], speaker[3], speaker[1]))
		if id == Halls.VHS: lines.append(_line("band", [110, 11000]))
	elif id == ATTIC:
		seat = Vector3(0, 1.15, 1.82) # film_screen.gd SEAT and HOME; the surrounds are beside the seat by choice.
		lines.append(_line("room", [-4.5, 0, -4.87, 4.5, 4.2, 2.33]))
		lines.append_array(_both("F", Vector3(-2.25, 1.75, -4.72), seat)); lines.append(_speaker("FC", Vector3(0, 1.75, -4.72), seat))
		lines.append_array(_both("S", Vector3(-4.1, 1.9, 2.), seat))
	elif id == BEACH:
		seat = Vector3(0, 1.15, 6) # The usual screen: 10 m wide, 12 m away.
		lines.append("open")
		lines.append_array(_both("F", Vector3(-5, 3.26, -6), seat)); lines.append(_speaker("FC", Vector3(0, 3.26, -6), seat))
		lines.append_array(_both("S", _around(seat, -110, 5, 9), seat))
	elif ROOMS.has(id):
		# A viewer in the rear half looks along it, the picture and the speakers inside its walls.
		var size: Vector3 = ROOMS[id]
		var ahead := minf(size.x * .8, size.z * .5); var beside := size.x * .4; var behind := size.z * .3
		seat = Vector3(0, 1.3, size.z * .12)
		lines.append(_line("room", [-size.x / 2, 0, -size.z / 2, size.x / 2, size.y, size.z / 2]))
		lines.append_array(_both("F", _around(seat, -30, 4, ahead), seat)); lines.append(_speaker("FC", _around(seat, 0, 4, ahead * cos(deg_to_rad(30))), seat))
		lines.append_array(_both("S", _around(seat, -100, 10, beside), seat)); lines.append_array(_both("B", _around(seat, -145, 10, minf(behind, beside * 1.5)), seat))
	else:
		seat = Vector3(0, 1.6, 38) # galaxy_concert/layout.gd: the speaker towers stand beside the 40 m screen.
		lines.append(_line("room", [-90, -14, -100, 90, 70, 125]))
		lines.append_array(_both("F", Vector3(-22, 9, 1), seat)); lines.append(_speaker("FC", Vector3(0, 1.6, 0), seat))
		for turn in [-65, -90, -115]: lines.append_array(_both("S", _around(seat, turn, 8, 60), seat))
		for turn in [-135, -160]: lines.append_array(_both("B", _around(seat, turn, 8, 60), seat))
	lines.append(_line("seat", [seat.x, seat.y, seat.z]))
	return [_line("echo", echo), _line("shelf", [level[0]]), _line("trim", [level[1]]), _line("bass", [level[2]])] + lines

## Degrees to the right of straight ahead, degrees up, metres.
static func _around(seat: Vector3, turn: float, up: float, far: float) -> Vector3:
	var flat := cos(deg_to_rad(up)) * far
	return seat + Vector3(sin(deg_to_rad(turn)) * flat, sin(deg_to_rad(up)) * far, -cos(deg_to_rad(turn)) * flat)
