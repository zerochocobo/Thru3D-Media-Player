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
	CONCERT: [-19., -13., 2.2, 1.7, .9, 70., 1, 3000.]}
## Treble given back for what the echo takes, and loudness, both in dB: every scene as loud as plain stereo.
const LEVEL := {Halls.GRAND: [0., -2.2], Halls.SCOPE: [0., -1.7], Halls.STUDIO: [1.6, -2.4], Halls.VHS: [2., -2.4],
	ATTIC: [.6, -3.3], BEACH: [0., -1.1], CONCERT: [0., -1.9]}
## Half width, front, back and height of each hall, from its manifest.
const WALLS := {Halls.GRAND: [17., -5., 32.4, 26.], Halls.SCOPE: [10.8, -5., 21.6, 10.8],
	Halls.STUDIO: [5.95, -5., 11.9, 6.8], Halls.VHS: [1.84, -.95, 3.35, 2.42]}
const MIRROR := Vector3(-1, 1, 1)
static var _written := {}

## The scene behind a background choice, or nothing where a film has no room around it.
static func scene(choice: String, hall: String) -> String:
	match choice:
		"cinema": return hall if WALLS.has(hall) else ""
		"magic_cottage", "christmas_cabin": return ATTIC
		"private_beach": return BEACH
		"galaxy_concert": return CONCERT
	return ""

static func describe(id: String) -> String:
	if not ECHO.has(id): return ""
	if not _written.has(id): _written[id] = "\n".join(_lines(id))
	return _written[id]

static func _line(name: String, values: Array) -> String:
	return name + "".join(values.map(func(value): return " " + String.num(value, 4)))

static func _speaker(name: String, at: Vector3, aim: Vector3, gain := 1.) -> String:
	return _line(name, [gain, at.x, at.y, at.z, aim.x, aim.y, aim.z])

## The left one and its mirror image.
static func _both(name: String, at: Vector3, aim: Vector3, gain := 1.) -> Array:
	return [_speaker(name + "L", at, aim, gain), _speaker(name + "R", at * MIRROR, aim * MIRROR, gain)]

static func _lines(id: String) -> Array:
	var lines := [_line("echo", ECHO[id]), _line("shelf", [LEVEL[id][0]]), _line("trim", [LEVEL[id][1]])]
	var seat: Vector3
	if WALLS.has(id):
		var hall := Acoustics.layout(id)
		seat = hall.listener
		lines.append(_line("room", [-WALLS[id][0], 0, WALLS[id][1], WALLS[id][0], WALLS[id][3], WALLS[id][2]]))
		for speaker in hall.speakers:
			var at: Vector3 = speaker.position
			if speaker.id == "screen_C": lines.append(_speaker("FC", at, seat))
			elif speaker.id == "screen_L": lines.append_array(_both("F", at, seat))
			elif speaker.role == "side" and at.x < 0: lines.append_array(_both("S", at, speaker.target))
			elif speaker.role == "rear" and at.x < 0: lines.append_array(_both("B", at, speaker.target))
			elif speaker.id == "tv_L":
				# A television set with two small speakers plays everything.
				lines.append_array(_both("F", at, speaker.target)); lines.append_array(_both("S", at, speaker.target, .7071))
				lines.append(_speaker("FC", at, speaker.target)); lines.append(_speaker("FC", at * MIRROR, speaker.target * MIRROR))
				lines.append(_line("band", [110, 11000]))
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
	else:
		seat = Vector3(0, 1.6, 38) # galaxy_concert/layout.gd: the speaker towers stand beside the 40 m screen.
		lines.append(_line("room", [-90, -14, -100, 90, 70, 125]))
		lines.append_array(_both("F", Vector3(-22, 9, 1), seat)); lines.append(_speaker("FC", Vector3(0, 1.6, 0), seat))
		for turn in [-65, -90, -115]: lines.append_array(_both("S", _around(seat, turn, 8, 60), seat))
		for turn in [-135, -160]: lines.append_array(_both("B", _around(seat, turn, 8, 60), seat))
	lines.append(_line("seat", [seat.x, seat.y, seat.z]))
	return lines

## Degrees to the right of straight ahead, degrees up, metres.
static func _around(seat: Vector3, turn: float, up: float, far: float) -> Vector3:
	var flat := cos(deg_to_rad(up)) * far
	return seat + Vector3(sin(deg_to_rad(turn)) * flat, sin(deg_to_rad(up)) * far, -cos(deg_to_rad(turn)) * flat)
