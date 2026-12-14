class_name CinemaBlueprint
extends RefCounted
## Reproducible, metre-scaled giant-screen auditorium layout. This blueprint is the
## single source for seats, navigation and colliders; tools/cinema/build_hall.py
## reads the generated manifest and models, lights and bakes the visible hall.

const SCREEN_WIDTH := 32.0
const SCREEN_HEIGHT := SCREEN_WIDTH / 1.43
# Lowered with the steeper rake so the middle rows look near the screen centre.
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
# Align the rear row's neutral eye line with the picture centre. Divide each
# 0.769 m rise into five 154 mm steps, keeping the original viewing distances.
const ROW_RISER := (SCREEN_BOTTOM + SCREEN_HEIGHT * 0.5 - SEATED_EYE_HEIGHT) / ROW_COUNT
const STEPS_PER_ROW := 5
const STAIR_TREAD := ROW_PITCH / STEPS_PER_ROW
const STAIR_RISER := ROW_RISER / STEPS_PER_ROW
# Premium lounge chairs: roomier than a real auditorium, because VR rewards
# presence. Neighbours share one wide armrest console, as real halls do.
const SEAT_PITCH := 0.90
const SEAT_Z_OFFSET := -0.40
const SEAT_EXIT_Z_OFFSET := -1.30
# Seated eye height used in cinema sightline design (1120 mm), with the eye a head
# depth in front of the headrest: at 1.2 m and 0.37 m forward the viewer's head
# floated above and ahead of the chair.
const SEAT_LINE_FROM_EYE := -0.10
# Chair envelope relative to the seat line; matches tools/cinema/seat_model.py.
const SEAT_FRONT := 0.42
const SEAT_REAR := 0.38
const SEAT_BACK_TOP := 1.16
# The collider stops below the seated head band (eye - 0.1 m): the headrest above
# it is visual, and walking is already blocked by a 1 m back.
const SEAT_BACK_COLLIDER_TOP := 1.0
const SEAT_HALF_WIDTH := 0.45
const TIER_FRONT_OFFSET := -ROW_PITCH + SEAT_Z_OFFSET + SEAT_REAR
const PLATFORM_HALF_WIDTH := 11.3
const AISLE_OUTER_X := 13.7
const RAIL_X := 14.1
const CEILING_REAR_CLEARANCE := 7.5
const DEFAULT_ROW := 9
const DEFAULT_COLUMN := (COLUMN_COUNT + 1) / 2
const SOURCE_VERSION := 10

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
	var row_riser := ROW_RISER if grand else 0.54
	var steps_per_row := STEPS_PER_ROW if grand else 3
	var stair_tread := ROW_PITCH / steps_per_row
	var stair_riser := row_riser / steps_per_row
	var screen_width := SCREEN_WIDTH if grand else (18.0 if scope else 8.0)
	var aspect := 1.43 if grand else (2.39 if scope else 16.0 / 9.0)
	var screen_height := screen_width / aspect
	var level_row := ROW_COUNT if grand else (6 if scope else 3)
	var screen_bottom := SCREEN_BOTTOM if grand else SEATED_EYE_HEIGHT + row_riser * level_row - screen_height * .5
	var room_half_width := ROOM_HALF_WIDTH if grand else (10.8 if scope else 5.95)
	var room_back := ROOM_BACK if grand else (21.6 if scope else 11.9)
	var room_height := ROOM_HEIGHT if grand else (10.8 if scope else 6.8)
	var room_depth := room_back - ROOM_FRONT
	var platform_half_width := PLATFORM_HALF_WIDTH if grand else (7.45 if scope else 3.65)
	var aisle_outer_x := AISLE_OUTER_X if grand else (9.3 if scope else 5.2)
	var rail_x := RAIL_X if grand else 0.0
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
	# Extents describe floor support; adjoining rectangles share their boundary.
	walkable.append(_floor("front", -platform_half_width, SCREEN_Z + 0.3,
		platform_half_width, first_edge, 0.0))
	for side in [-1.0, 1.0]:
		var x0 := platform_half_width if side > 0 else -room_half_width + wall_margin
		var x1 := room_half_width - wall_margin if side > 0 else -platform_half_width
		walkable.append(_floor("front_side_%s" % side, x0, SCREEN_Z + 0.3, x1, stair_start, 0.0))
		walkable.append(_floor("rear_side_%s" % side, x0, stair_end, x1, room_back - wall_margin, row_count * row_riser))
	for row in range(row_count):
		var z := first_row_z + row * ROW_PITCH
		var seat_z := z + SEAT_Z_OFFSET
		var level := (row + 1) * row_riser
		walkable.append(_floor("row_%02d" % (row + 1), -platform_half_width, z + TIER_FRONT_OFFSET,
			platform_half_width, z + TIER_FRONT_OFFSET + ROW_PITCH, level))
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
			var top := (row * steps_per_row + step + 1) * stair_riser
			walkable.append(_floor("stair_left_%02d_%d" % [row + 1, step], -aisle_outer_x, start_z,
				-platform_half_width, start_z + stair_tread, top))
			walkable.append(_floor("stair_right_%02d_%d" % [row + 1, step], platform_half_width, start_z,
				aisle_outer_x, start_z + stair_tread, top))
	walkable.append(_floor("rear", -platform_half_width, rear_edge,
		platform_half_width, room_back - wall_margin, row_count * row_riser))
	# Outer service aisles follow the same small steps and provide room to turn.
	for side in [-1.0, 1.0]:
		for step in range(row_count * steps_per_row):
			var start_z := stair_start + step * stair_tread
			var inner_x := aisle_outer_x if side > 0 else -room_half_width + wall_margin
			var outer_x := room_half_width - wall_margin if side > 0 else -aisle_outer_x
			walkable.append(_floor("outer_%s_%02d" % ["right" if side > 0 else "left", step],
				inner_x, start_z, outer_x, start_z + stair_tread, (step + 1) * stair_riser))
			if rail_x == 0.0: continue
			# Segmented AABBs follow the sloped handrail without a triangle collider.
			var floor_y := (step + 1) * stair_riser
			colliders.append(_box_bounds("rail_%s_%02d" % ["right" if side > 0 else "left", step],
				Vector3(side * rail_x - 0.045, floor_y + 0.88, start_z),
				Vector3(side * rail_x + 0.045, floor_y + 1.24, start_z + stair_tread)))
	for bounds in [
		_box_bounds("wall_left", Vector3(-room_half_width - 0.3, 0, ROOM_FRONT - 0.3), Vector3(-room_half_width + wall_margin, room_height, room_back + 0.3)),
		_box_bounds("wall_right", Vector3(room_half_width - wall_margin, 0, ROOM_FRONT - 0.3), Vector3(room_half_width + 0.3, room_height, room_back + 0.3)),
		_box_bounds("wall_front", Vector3(-room_half_width - 0.3, 0, ROOM_FRONT - 0.3), Vector3(room_half_width + 0.3, room_height, SCREEN_Z + 0.3)),
		_box_bounds("wall_rear", Vector3(-room_half_width - 0.3, 0, room_back - wall_margin), Vector3(room_half_width + 0.3, room_height, room_back + 0.3))]:
		colliders.append(bounds)
	var default_seat: Dictionary = seats[(default_row - 1) * column_count + default_column - 1]
	return {"schema_version": 1, "id": hall, "name": title, "units": "metres",
		"source_version": SOURCE_VERSION, "model": "cinema.glb",
		"screen": {"position": [0.0, screen_bottom + screen_height * 0.5, SCREEN_Z],
			"width": screen_width, "height": screen_height, "aspect_ratio": aspect, "yaw": 0.0},
		"room": {"width": room_half_width * 2.0, "depth": room_depth, "height": room_height},
		"seats": seats, "default_seat": default_seat.id, "spawn": {"seat_id": default_seat.id, "eye_position": default_seat.eye_position,
			"yaw": 0.0}, "walkable": walkable, "colliders": colliders,
		"design": {"row_count": row_count, "seats_per_row": column_count, "row_pitch": ROW_PITCH,
			"row_riser": row_riser, "stair_riser": stair_riser, "stair_tread": stair_tread,
			"steps_per_row": steps_per_row, "side_aisle_width": aisle_outer_x - platform_half_width,
			"seat_pitch": SEAT_PITCH, "seat_z_offset": SEAT_Z_OFFSET,
			"clear_row_passage": ROW_PITCH - SEAT_FRONT - SEAT_REAR,
			"tier_front_offset": TIER_FRONT_OFFSET, "stair_start_z": stair_start,
			"rake_degrees": rad_to_deg(atan(row_riser / ROW_PITCH)), "seated_eye_height": SEATED_EYE_HEIGHT,
			"first_row_z": first_row_z, "screen_bottom": screen_bottom,
			"room_front": ROOM_FRONT, "room_back": room_back, "room_half_width": room_half_width,
			"wall_margin": wall_margin, "platform_half_width": platform_half_width,
			"aisle_outer_x": aisle_outer_x, "rail_x": rail_x,
			"ceiling_rear": row_count * row_riser + CEILING_REAR_CLEARANCE if grand else room_height,
			"seat_front": SEAT_FRONT, "seat_rear": SEAT_REAR, "seat_back_top": SEAT_BACK_TOP,
			"seat_line_from_eye": SEAT_LINE_FROM_EYE,
			"reference": "Original GT-scale 1.43 auditorium study; independent prototype, not a certified venue." if grand else title}}

static func _floor(id: String, x0: float, z0: float, x1: float, z1: float, height: float) -> Dictionary:
	return {"id": id, "min": [x0, height, z0], "max": [x1, height, z1], "height": height}

static func _box_bounds(id: String, minimum: Vector3, maximum: Vector3) -> Dictionary:
	return {"id": id, "min": [minimum.x, minimum.y, minimum.z], "max": [maximum.x, maximum.y, maximum.z]}
