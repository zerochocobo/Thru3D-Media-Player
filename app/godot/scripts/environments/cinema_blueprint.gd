class_name CinemaBlueprint
extends RefCounted
## Reproducible, metre-scaled giant-screen auditorium layout. This blueprint is the
## single source for seats, navigation and colliders; tools/cinema/build_hall.py
## reads the generated manifest and models, lights and bakes the visible hall.

const SCREEN_WIDTH := 32.0
const SCREEN_HEIGHT := SCREEN_WIDTH / 1.43
const SCREEN_BOTTOM := 0.7
const SCREEN_Z := -4.0
# The screen spans almost wall to wall, like a GT laser hall; walls frame nothing.
const ROOM_HALF_WIDTH := 17.0
const ROOM_FRONT := -5.0
const ROOM_BACK := 32.4
const ROOM_HEIGHT := 26.0
const WALL_MARGIN := 0.4
const ROOM_DEPTH := ROOM_BACK - ROOM_FRONT
const ROW_COUNT := 14
# Odd runs put a real chair (not the shared console) on the screen axis.
const COLUMN_COUNT := 23
const FIRST_ROW_Z := 6.0
const ROW_PITCH := 1.8
const SEATED_EYE_HEIGHT := 1.12
# Seated viewers rest their eyes 10-15 degrees below the horizon (SMPTE EG 18, UNIC),
# so each hall's default seat looks very slightly down at the picture centre. Every
# stair everywhere rises 190 mm, four to a row: a rake of 23 degrees in all three halls keeps
# every row clear of the one ahead. Five to a row (28 degrees) put the giant hall's last row at
# the top of the picture and a blank riser behind every viewer (user, 2026-12-29).
const STAIR_RISER := 0.19
const STAIR_TREAD := 0.36
const STEPS_PER_ROW := 4
const ROW_RISER := STAIR_RISER * STEPS_PER_ROW
# The giant block stands on a front cross-aisle reached by one flight from the exits.
const FRONT_STEPS := 16
# 26 in (660 mm) is the usual minimum for a guard ahead of sightline-constrained seats.
const GUARD_HEIGHT := 0.68
const KERB_HEIGHT := 0.37
const GUARD_DEPTH := 0.08
const FRONT_TREAD := 0.28
const LANDING_Z := 2.4
const FLIGHT_START := LANDING_Z - (FRONT_STEPS - 1) * FRONT_TREAD
# In the middle the guard stands further back, below the line from the front row to
# the foot of the picture. Low kerbs close the two ends, open to the landings.
const GUARD_Z := 3.12
const GUARD_X := 10.0
# No low wall behind the rows. One of 0.45 m stood there for a day, while the decks rose 0.95 m
# (user, 2026-12-28): it closed the view of every row ahead. Its height is the user's to decide.
const ROW_WALL_HEIGHT := 0.0
const ROW_WALL_DEPTH := 0.0
# Premium lounge chairs: roomier than a real auditorium, because VR rewards
# presence. Neighbours share one wide armrest console, as real halls do.
const SEAT_PITCH := 0.90
const SEAT_Z_OFFSET := -0.40
const SEAT_EXIT_Z_OFFSET := -1.30
# Seated eye height used in cinema sightline design (1120 mm). The back of a head is
# about 0.19 m behind its eyes and the headrest 0.18 m behind the seat line, so this
# leaves 0.38 m: the head clears the headrest and can still lean back 0.19 m. At
# -0.10 every viewer sat with the head inside the chair (worn check, 2026-12-28).
const SEAT_LINE_FROM_EYE := 0.20
# Chair envelope relative to the seat line; matches tools/cinema/lounge_seat.py.
const SEAT_FRONT := 0.42
const SEAT_REAR := 0.38
const SEAT_BACK_TOP := 1.09
# The collider stops below the seated head band (eye - 0.1 m): the headrest above
# it is visual, and walking is already blocked by a 1 m back.
const SEAT_BACK_COLLIDER_TOP := 1.0
const SEAT_HALF_WIDTH := 0.45
const TIER_FRONT_OFFSET := -ROW_PITCH + SEAT_Z_OFFSET + SEAT_REAR
const PLATFORM_HALF_WIDTH := 11.3
const AISLE_OUTER_X := 13.7
const CEILING_REAR_CLEARANCE := 9.8
const DEFAULT_ROW := 9
const DEFAULT_COLUMN := (COLUMN_COUNT + 1) / 2
const SOURCE_VERSION := 13

# Keep the original public constants for tools which measure the giant hall.
# All three floor plans use the same chair envelope and collision rules.
static func manifest(hall := "grand_cinema") -> Dictionary:
	var grand := hall == "grand_cinema"
	var scope := hall == "scope_cinema"
	if not grand and not scope and hall != "studio_cinema": return {}
	var title := "Grand Cinema" if grand else ("Scope Cinema" if scope else "Studio Cinema")
	var row_count := ROW_COUNT if grand else (8 if scope else 4)
	var column_count := COLUMN_COUNT if grand else (15 if scope else 7)
	var default_row := DEFAULT_ROW if grand else (5 if scope else 3)
	var default_column := (column_count + 1) / 2
	var first_row_z := FIRST_ROW_Z if grand else (6.10 if scope else 3.60)
	var steps_per_row := STEPS_PER_ROW if grand else 4
	var stair_tread := STAIR_TREAD
	var stair_riser := STAIR_RISER
	var row_riser := stair_riser * steps_per_row
	var front_steps := FRONT_STEPS if grand else 0
	var front_level := front_steps * stair_riser
	# The last stair of a row group is its landing, level with the deck beside it.
	var first_level := front_level + (steps_per_row - 1) * stair_riser
	var top_level := first_level + (row_count - 1) * row_riser
	var screen_width := SCREEN_WIDTH if grand else (18.0 if scope else 8.0)
	var aspect := 1.43 if grand else (2.39 if scope else 16.0 / 9.0)
	var screen_height := screen_width / aspect
	var screen_bottom := SCREEN_BOTTOM if grand else (4.36 if scope else 2.74) - screen_height * .5
	var room_half_width := ROOM_HALF_WIDTH if grand else (10.8 if scope else 5.95)
	var room_back := ROOM_BACK if grand else (21.6 if scope else 11.9)
	var room_height := ROOM_HEIGHT if grand else (10.8 if scope else 6.8)
	var room_depth := room_back - ROOM_FRONT
	var platform_half_width := PLATFORM_HALF_WIDTH if grand else (7.45 if scope else 3.65)
	var aisle_outer_x := AISLE_OUTER_X if grand else (9.3 if scope else 5.2)
	var wall_margin := WALL_MARGIN if grand else 0.5
	var seats: Array = []
	var walkable: Array = []
	var colliders: Array = []
	# Each deck begins at the previous chair's back, leaving the viewer's feet
	# and the entire front passage on the same level as their own chair.
	var first_edge := first_row_z + TIER_FRONT_OFFSET
	var stair_start := first_edge - (steps_per_row - 1) * stair_tread
	var rear_edge := first_edge + row_count * ROW_PITCH
	var stair_end := stair_start + row_count * ROW_PITCH
	var foot := first_edge
	# Extents describe floor support; adjoining rectangles share their boundary.
	for side in [-1.0, 1.0]:
		var name := "right" if side > 0 else "left"
		var span := _across(side, platform_half_width, room_half_width - wall_margin)
		walkable.append(_floor("rear_side_" + name, span.x, stair_end, span.y, room_back - wall_margin, top_level))
		walkable.append(_floor("front_side_" + name, span.x, SCREEN_Z + 0.3, span.y, FLIGHT_START if grand else stair_start, 0.0))
	if grand:
		foot = GUARD_Z - GUARD_DEPTH
		_front_flight(walkable, colliders, first_edge, stair_start, front_level)
	walkable.append(_floor("front", -(GUARD_X if grand else platform_half_width), SCREEN_Z + 0.3,
		GUARD_X if grand else platform_half_width, foot, 0.0))
	for row in range(row_count):
		var z := first_row_z + row * ROW_PITCH
		var seat_z := z + SEAT_Z_OFFSET
		var level := first_level + row * row_riser
		walkable.append(_floor("row_%02d" % (row + 1), -platform_half_width, z + TIER_FRONT_OFFSET,
			platform_half_width, z + TIER_FRONT_OFFSET + ROW_PITCH, level))
		if grand and row and ROW_WALL_DEPTH > 0.0:
			var edge := z + TIER_FRONT_OFFSET
			colliders.append(_box_bounds("row_wall_%s" % String.chr(65 + row), Vector3(-platform_half_width, level - row_riser, edge),
				Vector3(platform_half_width, level + ROW_WALL_HEIGHT, edge + ROW_WALL_DEPTH)))
		for column in range(column_count):
			var x := (column - (column_count - 1) * 0.5) * SEAT_PITCH
			var id := "%s%02d" % [String.chr(65 + row), column + 1]
			seats.append({"id": id, "label": id, "row": row + 1, "column": column + 1,
				"eye_position": [x, level + SEATED_EYE_HEIGHT, seat_z - SEAT_LINE_FROM_EYE], "yaw": 0.0,
				"exit_position": [x, level, z + SEAT_EXIT_Z_OFFSET]})
			# Seat backs and cushions block free walking; selecting a seat is explicit.
			colliders.append(_box_bounds("seat_%s_back" % id, Vector3(x - SEAT_HALF_WIDTH + 0.01, level + 0.45, seat_z + 0.10),
				Vector3(x + SEAT_HALF_WIDTH - 0.01, level + SEAT_BACK_COLLIDER_TOP, seat_z + SEAT_REAR)))
			colliders.append(_box_bounds("seat_%s_base" % id, Vector3(x - SEAT_HALF_WIDTH, level, seat_z - SEAT_FRONT),
				Vector3(x + SEAT_HALF_WIDTH, level + 0.66, seat_z + 0.25)))
		for step in range(steps_per_row):
			var start_z := stair_start + row * ROW_PITCH + step * stair_tread
			var end_z := start_z + stair_tread if step < steps_per_row - 1 else stair_start + (row + 1) * ROW_PITCH
			var top := front_level + (row * steps_per_row + step) * stair_riser
			walkable.append(_floor("stair_left_%02d_%d" % [row + 1, step], -aisle_outer_x, start_z,
				-platform_half_width, end_z, top))
			walkable.append(_floor("stair_right_%02d_%d" % [row + 1, step], platform_half_width, start_z,
				aisle_outer_x, end_z, top))
			# A solid balustrade closes the aisle and hides the wall washing lights.
			for side in [-1.0, 1.0]:
				var x0 := aisle_outer_x if side > 0 else -room_half_width
				colliders.append(_box_bounds("balustrade_%s_%02d_%d" % ["right" if side > 0 else "left", row + 1, step],
					Vector3(x0, 0, start_z), Vector3(x0 + room_half_width - aisle_outer_x, top + 0.86, end_z)))
	walkable.append(_floor("rear", -platform_half_width, rear_edge,
		platform_half_width, room_back - wall_margin, top_level))
	for bounds in [
		_box_bounds("wall_left", Vector3(-room_half_width - 0.3, 0, ROOM_FRONT - 0.3), Vector3(-room_half_width + wall_margin, room_height, room_back + 0.3)),
		_box_bounds("wall_right", Vector3(room_half_width - wall_margin, 0, ROOM_FRONT - 0.3), Vector3(room_half_width + 0.3, room_height, room_back + 0.3)),
		_box_bounds("wall_front", Vector3(-room_half_width - 0.3, 0, ROOM_FRONT - 0.3), Vector3(room_half_width + 0.3, room_height, SCREEN_Z + 0.3)),
		_box_bounds("wall_rear", Vector3(-room_half_width - 0.3, 0, room_back - wall_margin), Vector3(room_half_width + 0.3, room_height, room_back + 0.3))]:
		colliders.append(bounds)
	var default_seat: Dictionary = seats[(default_row - 1) * column_count + default_column - 1]
	return {"schema_version": 1, "id": hall, "name": title, "units": "metres",
		"source_version": SOURCE_VERSION, "model": "cinema.glb",
		"screen_light_scale": 4.0 if grand else 2.0,
		"screen": {"position": [0.0, screen_bottom + screen_height * 0.5, SCREEN_Z],
			"width": screen_width, "height": screen_height, "aspect_ratio": aspect, "yaw": 0.0},
		"room": {"width": room_half_width * 2.0, "depth": room_depth, "height": room_height},
		"seats": seats, "default_seat": default_seat.id, "spawn": {"seat_id": default_seat.id, "eye_position": default_seat.eye_position,
			"yaw": 0.0}, "walkable": walkable, "colliders": colliders,
		"design": {"row_count": row_count, "seats_per_row": column_count, "row_pitch": ROW_PITCH,
			"row_riser": row_riser, "stair_riser": stair_riser, "stair_tread": stair_tread,
			"steps_per_row": steps_per_row, "side_aisle_width": aisle_outer_x - platform_half_width,
			"seat_pitch": SEAT_PITCH, "seat_z_offset": SEAT_Z_OFFSET,
			"clear_row_passage": ROW_PITCH - SEAT_FRONT - SEAT_REAR - (ROW_WALL_DEPTH if grand else 0.0),
			"row_wall_height": ROW_WALL_HEIGHT if grand else 0.0, "row_wall_depth": ROW_WALL_DEPTH if grand else 0.0,
			"tier_front_offset": TIER_FRONT_OFFSET, "stair_start_z": stair_start,
			"rake_degrees": rad_to_deg(atan(row_riser / ROW_PITCH)), "seated_eye_height": SEATED_EYE_HEIGHT,
			"first_row_z": first_row_z, "screen_bottom": screen_bottom,
			"room_front": ROOM_FRONT, "room_back": room_back, "room_half_width": room_half_width,
			"wall_margin": wall_margin, "platform_half_width": platform_half_width,
			"aisle_outer_x": aisle_outer_x,
			"front_steps": front_steps, "front_level": front_level, "first_level": first_level, "top_level": top_level,
			"front_tread": FRONT_TREAD, "flight_start": FLIGHT_START, "landing": LANDING_Z,
			"guard_z": GUARD_Z, "guard_x": GUARD_X, "guard_depth": GUARD_DEPTH,
			"guard_height": GUARD_HEIGHT, "kerb_height": KERB_HEIGHT,
			"ceiling_rear": top_level + CEILING_REAR_CLEARANCE if grand else room_height,
			"seat_front": SEAT_FRONT, "seat_rear": SEAT_REAR, "seat_back_top": SEAT_BACK_TOP,
			"seat_line_from_eye": SEAT_LINE_FROM_EYE,
			"reference": "Original GT-scale 1.43 auditorium study; independent prototype, not a certified venue." if grand else title}}

## The giant hall's front: a flight on either side climbs from the exits to a landing,
## which opens onto the cross-aisle in front of the first row.
static func _front_flight(walkable: Array, colliders: Array, first_edge: float, stair_start: float, level: float) -> void:
	walkable.append(_floor("cross_aisle", -GUARD_X, GUARD_Z, GUARD_X, first_edge, level))
	colliders.append(_box_bounds("guard_front", Vector3(-GUARD_X, 0, GUARD_Z - GUARD_DEPTH), Vector3(GUARD_X, level + GUARD_HEIGHT, GUARD_Z)))
	for side in [-1.0, 1.0]:
		var name := "right" if side > 0 else "left"
		var aisle := _across(side, PLATFORM_HALF_WIDTH, AISLE_OUTER_X)
		var foyer := _across(side, AISLE_OUTER_X, ROOM_HALF_WIDTH - WALL_MARGIN)
		var end := _across(side, GUARD_X, PLATFORM_HALF_WIDTH)
		var flanks := [_across(side, PLATFORM_HALF_WIDTH - GUARD_DEPTH, PLATFORM_HALF_WIDTH), _across(side, AISLE_OUTER_X, AISLE_OUTER_X + GUARD_DEPTH)]
		walkable.append(_floor("exit_" + name, foyer.x, FLIGHT_START, foyer.y, stair_start, 0.0))
		walkable.append(_floor("landing_" + name, aisle.x, LANDING_Z, aisle.y, stair_start, level))
		walkable.append(_floor("front_end_" + name, end.x, SCREEN_Z + 0.3, end.y, LANDING_Z - GUARD_DEPTH, 0.0))
		walkable.append(_floor("cross_aisle_" + name, end.x, LANDING_Z, end.y, first_edge, level))
		for step in range(FRONT_STEPS - 1):
			var start_z := FLIGHT_START + step * FRONT_TREAD
			var top := (step + 1) * STAIR_RISER
			walkable.append(_floor("approach_%s_%02d" % [name, step], aisle.x, start_z, aisle.y, start_z + FRONT_TREAD, top))
			for flank: Vector2 in flanks:
				colliders.append(_box_bounds("flank_%s_%02d" % [name, step], Vector3(flank.x, 0, start_z), Vector3(flank.y, top + KERB_HEIGHT, start_z + FRONT_TREAD)))
		var outer: Vector2 = flanks[1]
		colliders.append(_box_bounds("landing_guard_" + name, Vector3(outer.x, 0, LANDING_Z), Vector3(outer.y, level + KERB_HEIGHT, stair_start)))
		var inner := _across(side, GUARD_X - GUARD_DEPTH, GUARD_X)
		colliders.append(_box_bounds("kerb_" + name, Vector3(end.x, 0, LANDING_Z - GUARD_DEPTH), Vector3(end.y, level + KERB_HEIGHT, LANDING_Z)))
		colliders.append(_box_bounds("kerb_side_" + name, Vector3(inner.x, 0, LANDING_Z - GUARD_DEPTH), Vector3(inner.y, level + KERB_HEIGHT, GUARD_Z)))

## Spans run outwards from the seating block; the left side mirrors the right.
static func _across(side: float, inner: float, outer: float) -> Vector2:
	return Vector2(inner, outer) if side > 0 else Vector2(-outer, -inner)

static func _floor(id: String, x0: float, z0: float, x1: float, z1: float, height: float) -> Dictionary:
	return {"id": id, "min": [x0, height, z0], "max": [x1, height, z1], "height": height}

static func _box_bounds(id: String, minimum: Vector3, maximum: Vector3) -> Dictionary:
	return {"id": id, "min": [minimum.x, minimum.y, minimum.z], "max": [maximum.x, maximum.y, maximum.z]}
