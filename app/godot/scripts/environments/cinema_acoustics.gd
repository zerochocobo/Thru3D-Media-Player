extends RefCounted
## Local metres. This is layout data only, independent of the live audio path.
const Halls := preload("res://scripts/environments/cinema_halls.gd")

# Left grille centres and aim points. The opposite side mirrors both about x=0.
# Derived from the giant hall's baked GLB and the two modern builders' speaker
# exports. test_cinema_acoustics checks all three against their shipped meshes.
const GRILLES := {
	Halls.GRAND: [
		["side_L1", Vector3(-16.3253, 9.73291, 7.0246), Vector3(9.9, 5.49, 7.2)],
		["side_L2", Vector3(-16.32502, 11.98917, 12.36848), Vector3(9.9, 7.77, 12.6)],
		["side_L3", Vector3(-16.32473, 14.24543, 17.71236), Vector3(9.9, 10.05, 18)],
		["side_L4", Vector3(-16.32445, 16.50168, 23.05623), Vector3(9.9, 12.33, 23.4)],
		["side_L5", Vector3(-16.32914, 18.42158, 28.40004), Vector3(9.9, 14.61, 28.8)],
		["rear_L", Vector3(-6.3, 17.61252, 31.83069), Vector3(-6.3, 4.73, 5.4)]
	],
	Halls.SCOPE: [
		["side_L1", Vector3(-9.94331, 3.65476, 5.5), Vector3(6.3, 1.69, 5.5)],
		["side_L2", Vector3(-9.94331, 5.17476, 9.1), Vector3(6.3, 3.21, 9.1)],
		["side_L3", Vector3(-9.94331, 6.69476, 12.7), Vector3(6.3, 4.73, 12.7)],
		["side_L4", Vector3(-9.94331, 8.21476, 16.3), Vector3(6.3, 6.25, 16.3)],
		["rear_L", Vector3(-5.4, 8.77819, 20.77578), Vector3(-5.4, 1.69, 5.5)],
		["top_L1", Vector3(-3.77145, 9.62417, 5.5), Vector3(-1.755, 1.69, 5.5)],
		["top_L2", Vector3(-3.71374, 9.59509, 10.9), Vector3(-1.755, 3.97, 10.9)],
		["top_L3", Vector3(-3.57817, 9.54785, 16.3), Vector3(-1.755, 6.25, 16.3)]
	],
	Halls.STUDIO: [
		["side_L1", Vector3(-5.09213, 3.16342, 3), Vector3(2.7, 1.69, 3)],
		["side_L2", Vector3(-5.09213, 4.68342, 6.6), Vector3(2.7, 3.21, 6.6)],
		["rear_L", Vector3(-2.7, 5.34298, 11.13448), Vector3(-2.7, 1.69, 3)],
		["top_L1", Vector3(-2.02346, 5.65488, 3), Vector3(-0.9675, 1.69, 3)],
		["top_L2", Vector3(-1.86733, 5.61366, 8.4), Vector3(-0.9675, 3.97, 8.4)]
	],
	Halls.VHS: [
		["tv_L", Vector3(-.603, 1.165, .010), Vector3(0, 1.12, 1.95)]
	]
}

# Reference ear position, screen centre and width. No manifest I/O or model load.
const ROOMS := {
	Halls.GRAND: ["I12", Vector3(0, 10.81, 19.8), Vector3(0, 11.88881, -4), 32.0],
	Halls.SCOPE: ["E08", Vector3(0, 4.73, 12.7), Vector3(0, 4.36, -4), 18.0],
	Halls.STUDIO: ["C04", Vector3(0, 3.21, 6.6), Vector3(0, 2.74, -4), 8.0],
	Halls.VHS: ["A01", Vector3(0, 1.12, 1.95), Vector3.ZERO, 0.0]
}

## The hall as built, or with another listener and other grilles than its own.
static func layout(hall_id: String, room: Array = ROOMS.get(hall_id, []), grilles: Array = GRILLES.get(hall_id, [])) -> Dictionary:
	if room.is_empty(): return {}
	var listener: Vector3 = room[1]
	var speakers: Array[Dictionary] = []
	if hall_id != Halls.VHS:
		# Proposed screen channels sit 35 cm behind the picture, aimed at the default seat.
		var channels := ["L", "C", "R"] if hall_id == Halls.STUDIO else ["L", "LC", "C", "RC", "R"]
		for i in channels.size():
			var offset := lerpf(-.4, .4, float(i) / (channels.size() - 1))
			var position: Vector3 = room[2] + Vector3(room[3] * offset, 0, -.35)
			speakers.append(_source("screen_" + channels[i], position, listener))
	for grille in grilles:
		var id: String = grille[0]
		var mirror := Vector3(-1, 1, 1)
		speakers.append(_source(id, grille[1], grille[2]))
		speakers.append(_source(id.replace("_L", "_R"), grille[1] * mirror, grille[2] * mirror))
	return {"hall":hall_id, "default_seat":room[0], "listener":listener, "speakers":speakers}

static func _source(id: String, position: Vector3, target: Vector3) -> Dictionary:
	var role := id.get_slice("_", 0)
	return {"id":id, "role":role, "virtual":role == "screen", "position":position,
		"target":target, "direction":position.direction_to(target)}
