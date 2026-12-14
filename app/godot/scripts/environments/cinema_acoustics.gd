extends RefCounted
## Local metres. This is layout data only, independent of the live audio path.
const Halls := preload("res://scripts/environments/cinema_halls.gd")

# Left grille centres and aim points. The opposite side mirrors both about x=0.
# Derived from the giant hall's baked GLB and the two modern builders' speaker
# exports. test_cinema_acoustics checks all three against their shipped meshes.
const GRILLES := {
	Halls.GRAND: [
		["side_L1", Vector3(-16.31561, 7.34304, 7.03011), Vector3(9.9, 2.658402, 7.5)],
		["side_L2", Vector3(-16.31532, 9.62662, 12.37401), Vector3(9.9, 4.966004, 12.9)],
		["side_L3", Vector3(-16.31505, 11.91019, 17.71791), Vector3(9.9, 7.273606, 18.3)],
		["side_L4", Vector3(-16.31477, 14.19377, 23.06181), Vector3(9.9, 9.581209, 23.7)],
		["side_L5", Vector3(-16.31723, 16.28781, 28.40564), Vector3(9.9, 11.888811, 29.1)],
		["rear_L", Vector3(-6.3, 14.88462, 31.82861), Vector3(-6.3, 1.889201, 5.7)]
	],
	Halls.SCOPE: [
		["side_L1", Vector3(-9.94331, 3.62476, 5.8), Vector3(6.3, 1.66, 5.8)],
		["side_L2", Vector3(-9.94331, 4.70476, 9.4), Vector3(6.3, 2.74, 9.4)],
		["side_L3", Vector3(-9.94331, 5.78476, 13.0), Vector3(6.3, 3.82, 13.0)],
		["side_L4", Vector3(-9.94331, 6.86476, 16.6), Vector3(6.3, 4.9, 16.6)],
		["rear_L", Vector3(-5.4, 7.26736, 20.79799), Vector3(-5.4, 1.66, 5.8)],
		["top_L1", Vector3(-3.77198, 9.62447, 5.8), Vector3(-1.755, 1.66, 5.8)],
		["top_L2", Vector3(-3.73572, 9.60538, 11.2), Vector3(-1.755, 3.28, 11.2)],
		["top_L3", Vector3(-3.67383, 9.57855, 16.6), Vector3(-1.755, 4.9, 16.6)]
	],
	Halls.STUDIO: [
		["side_L1", Vector3(-5.06705, 3.12868, 3.3), Vector3(2.7, 1.66, 3.3)],
		["side_L2", Vector3(-5.06705, 4.20868, 6.9), Vector3(2.7, 2.74, 6.9)],
		["rear_L", Vector3(-2.7, 4.66948, 11.09473), Vector3(-2.7, 1.66, 3.3)],
		["top_L1", Vector3(-2.01528, 5.62072, 3.3), Vector3(-.9675, 1.66, 3.3)],
		["top_L2", Vector3(-1.92070, 5.57736, 8.7), Vector3(-.9675, 3.28, 8.7)]
	],
	Halls.VHS: [
		["tv_L", Vector3(-.603, 1.165, .010), Vector3(0, 1.12, 1.95)]
	]
}

# Reference ear position, screen centre and width. No manifest I/O or model load.
const ROOMS := {
	Halls.GRAND: ["I12", Vector3(0, 8.042807, 20.1), Vector3(0, 11.888811, -4), 32.0],
	Halls.SCOPE: ["E08", Vector3(0, 3.82, 13.0), Vector3(0, 4.36, -4), 18.0],
	Halls.STUDIO: ["C04", Vector3(0, 2.74, 6.9), Vector3(0, 2.74, -4), 8.0],
	Halls.VHS: ["A01", Vector3(0, 1.12, 1.95), Vector3.ZERO, 0.0]
}

static func layout(hall_id: String) -> Dictionary:
	if not ROOMS.has(hall_id): return {}
	var room: Array = ROOMS[hall_id]
	var listener: Vector3 = room[1]
	var speakers: Array[Dictionary] = []
	if hall_id != Halls.VHS:
		# Proposed screen channels sit 35 cm behind the picture, aimed at the default seat.
		var channels := ["L", "C", "R"] if hall_id == Halls.STUDIO else ["L", "LC", "C", "RC", "R"]
		for i in channels.size():
			var offset := lerpf(-.4, .4, float(i) / (channels.size() - 1))
			var position: Vector3 = room[2] + Vector3(room[3] * offset, 0, -.35)
			speakers.append(_source("screen_" + channels[i], position, listener))
	for grille in GRILLES[hall_id]:
		var id: String = grille[0]
		var mirror := Vector3(-1, 1, 1)
		speakers.append(_source(id, grille[1], grille[2]))
		speakers.append(_source(id.replace("_L", "_R"), grille[1] * mirror, grille[2] * mirror))
	return {"hall":hall_id, "default_seat":room[0], "listener":listener, "speakers":speakers}

static func _source(id: String, position: Vector3, target: Vector3) -> Dictionary:
	var role := id.get_slice("_", 0)
	return {"id":id, "role":role, "virtual":role == "screen", "position":position,
		"target":target, "direction":position.direction_to(target)}
