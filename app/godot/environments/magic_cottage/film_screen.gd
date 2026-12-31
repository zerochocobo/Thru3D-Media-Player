extends RefCounted
## Placement is relative to the seated room. Screen size is a fraction of the
## picture fitted into the arch, so changing films preserves its proportions.
const Surface := preload("res://scripts/media_surface.gd")
const SECTION := "magic_cottage"
const HOME := Transform3D(Basis.IDENTITY, Vector3(0, 1.75, -4.725))
const SEAT := Vector3(0, 1.15, 1.82)
## All open rooms reserve the same 7.20 m aisle, including the space in front
## of the side tables. Keep the chosen depth and height when dragging sideways.
const SKIN_SIDE := 3.60
## A 160% scope film tilted about 12 degrees has a wider horizontal projection.
## Allow its corners out to the common inner edges of the tables. Only the
## displayed scale is bounded here. The saved zoom returns when straightened.
const SKIN_CORNER := 3.81
const DEFAULTS := {"near":1.2, "far":6.6, "minimum":35., "maximum":135., "play_dim":.25}
const RANGES := {"near":Vector3(.6, 4., .1), "far":Vector3(2., 6.6, .1),
	"minimum":Vector3(20., 100., 5.), "maximum":Vector3(100., 160., 5.)}
# A skin's front wall as a grid of depths: how far frames, sills and drapes reach into the room,
# in cells of FRONT_CELL metres from x = FRONT_LEFT and the floor. Written by pack_workshop.gd.
const FRONT_COLS := 46
const FRONT_ROWS := 24
const FRONT_CELL := .2
const FRONT_LEFT := -4.6
const FRONT_ZONE := -3.8
const FRONT_NONE := -99.
const WALL_STOP := -4.87
const WALL_GAP := .03
# The roof as a grid of heights over the floor between the front wall and the seat: the underside of
# the lowest rafter, vault or hanging lamp in each cell. The same columns as the front wall, rows of
# OVER_STEP from z = OVER_BACK toward the seat. Written by pack_workshop.gd for each skin.
const OVER_ROWS := 70
const OVER_STEP := .1
const OVER_BACK := -5.
const OVER_FROM := 2.
const OVER_NONE := 99.
## Read the packed clearance maps for the current room, including the default attic.
var front := PackedFloat32Array()
## Half-width of a known clear opening in the front wall. Earlier rooms use the grid alone.
var opening := 0.
var over := PackedFloat32Array()
var _roof_map := PackedFloat32Array()
var _roof_cells := Vector4i(-1, -1, -1, -1)
var _roof_height := OVER_NONE
var shown_pose := HOME
## The size drawn: the chosen size, or less where this room's roof comes down over the picture.
var shown_factor := 1.
var attached := false
var dirty := false
var changed_at := 0
var local_pose := HOME
var at_arch_depth := false
var factor := 1.
var angle := 0.
var last_world := Transform3D.IDENTITY
var last_frame := Transform3D.IDENTITY
var last_scale := 1.
var last_angle := 0.
var last_uri := ""
var last_session := -1
var limits := DEFAULTS.duplicate()

static func option(config: ConfigFile, key: String) -> float:
	var value: Variant = config.get_value(SECTION, key, DEFAULTS[key])
	if not (value is float or value is int) or not is_finite(float(value)): return DEFAULTS[key]
	if key == "play_dim": return value if float(value) in [1., .5, .25, .1] else DEFAULTS[key]
	var span: Vector3 = RANGES[key]
	return clampf(value, span.x, span.y)

func load_options(config: ConfigFile) -> void:
	for key in DEFAULTS: limits[key] = option(config, key)
	limits.far = maxf(limits.far, limits.near + .1)

func attach(config: ConfigFile) -> void:
	load_options(config)
	at_arch_depth = config.get_value(SECTION, "at_arch_depth", false) == true
	var saved: Variant = config.get_value(SECTION, "pose", HOME)
	local_pose = HOME
	if saved is Transform3D and saved.is_finite() and saved.basis.determinant() > .001:
		local_pose = saved.orthonormalized()
	var size: Variant = config.get_value(SECTION, "scale", 1.)
	factor = float(size) if (size is float or size is int) and is_finite(float(size)) else 1.
	shown_factor = factor
	var roll: Variant = config.get_value(SECTION, "rotation", 0.)
	angle = float(roll) if (roll is float or roll is int) and is_finite(float(roll)) else 0.

static func over_row(z: float) -> int:
	return clampi(int(floor((z - OVER_BACK) / OVER_STEP)), 0, OVER_ROWS - 1)

static func front_cell(value: float, count: int, start: float) -> int:
	return clampi(int(floor((value - start) / FRONT_CELL)), 0, count - 1)

## The nearest the wall comes to the room anywhere behind a picture of these half extents.
func front_depth(pos: Vector3, extents: Vector3) -> float:
	if front.size() != FRONT_COLS * FRONT_ROWS or absf(pos.x) + extents.x < opening: return WALL_STOP
	var depth := FRONT_NONE
	for row in range(front_cell(pos.y - extents.y, FRONT_ROWS, 0.), front_cell(pos.y + extents.y, FRONT_ROWS, 0.) + 1):
		for col in range(front_cell(pos.x - extents.x, FRONT_COLS, FRONT_LEFT), front_cell(pos.x + extents.x, FRONT_COLS, FRONT_LEFT) + 1):
			depth = maxf(depth, front[row * FRONT_COLS + col])
	return maxf(depth + WALL_GAP, WALL_STOP)

## The lowest the roof comes over a picture standing at pos, reaching `half` to either side along `right`.
func headroom(pos: Vector3, right: Vector3, half: float) -> float:
	if over.size() != FRONT_COLS * OVER_ROWS: return OVER_NONE
	var low := OVER_NONE
	var steps := int(ceil(half * 2. / (FRONT_CELL * .5))) + 1
	for i in steps + 1:
		var at := pos + right * lerpf(-half, half, i / float(steps))
		var col := front_cell(at.x, FRONT_COLS, FRONT_LEFT)
		# Only what stands on the seat's side of the picture: an arch or a window head behind it hides nothing.
		var first := over_row(at.z) + 1
		for row in range(first, mini(first + 3, OVER_ROWS)):
			low = minf(low, over[row * FRONT_COLS + col])
	return low

func _roof_limit(pos: Vector3, across: Vector3, extents: Vector3, forward: float) -> float:
	var height: float
	if forward < 0.:
		height = headroom(pos, across, Vector2(extents.x, extents.z).length())
	else:
		height = _arc_headroom(pos, extents, forward)
	return minf(4.64, height - .04)

## The arch and lamps can overhang the middle of an arc as well as its ends.
## Check the swept floor area once per occupied set of cells, including the same
## three rows toward the viewer as for the flat screen.
func _arc_headroom(pos: Vector3, extents: Vector3, forward: float) -> float:
	if over.size() != FRONT_COLS * OVER_ROWS: return OVER_NONE
	var cells := Vector4i(front_cell(pos.x - extents.x, FRONT_COLS, FRONT_LEFT),
		front_cell(pos.x + extents.x, FRONT_COLS, FRONT_LEFT),
		over_row(pos.z - extents.z), mini(over_row(pos.z + forward) + 3, OVER_ROWS - 1))
	if cells == _roof_cells and _roof_map == over: return _roof_height
	_roof_cells = cells
	_roof_map = over
	_roof_height = OVER_NONE
	for row in range(cells.z, cells.w + 1):
		for col in range(cells.x, cells.y + 1):
			_roof_height = minf(_roof_height, over[row * FRONT_COLS + col])
	return _roof_height

## Bend after content rotation, then bank the cylinder with the wrist. Its
## projection is symmetric in X and Y, while the edges extend toward the seat.
func _arc_bounds(size: Vector2, shown_angle: float, arc: float, flat: Vector3) -> AABB:
	var rotation := deg_to_rad(angle)
	var axis := local_pose.basis * Basis(Vector3.FORWARD, deg_to_rad(shown_angle - angle))
	var width := Surface.curve_span(size, rotation)
	var height := Surface.curve_span(Vector2(size.y, size.x), rotation)
	var half := deg_to_rad(maxf(arc, .001)) * .5
	var radius := width / (2. * half)
	var chord := radius * sin(half)
	var rise := radius * (1. - cos(half))
	var tangent := axis.x.abs() * chord + axis.y.abs() * (height * .5)
	# When both rotations apply, also bound displacement from the unbent corners.
	tangent = tangent.min(flat + axis.x.abs() * (width * .5 - chord))
	var footprint := tangent + Vector3(absf(axis.z.x) * rise, 0., 0.)
	var low := -footprint + Vector3.BACK * minf(0., axis.z.z * rise)
	return AABB(low, footprint * 2. + Vector3.BACK * absf(axis.z.z * rise))

## The attic's screen always stands upright and only turns about the vertical. A drag that ran into the
## walls used to keep the pitch it picked up on the way, so the screen tipped further each time until it
## lay on the floor. A screen saved tipped past usefulness turns to face the seat.
static func upright(basis: Basis, origin: Vector3) -> Basis:
	var back := basis.z
	back.y = 0.
	if back.length() < .35:
		back = SEAT - origin
		back.y = 0.
	if back.length() < .001: back = Vector3.BACK
	return Basis.looking_at(-back.normalized(), Vector3.UP)

func mark_changed() -> void:
	dirty = true
	changed_at = Time.get_ticks_msec()

func sync(video: Node3D, frame: Transform3D, config: ConfigFile, requested_factor := -1., arc := 0.) -> void:
	if not attached: attach(config)
	var world: Transform3D = video.global_transform * video.flat_pose
	if attached and last_uri == video.local_uri and last_session == video.media.session_id:
		if not world.is_equal_approx(last_world):
			var moved := (last_frame.affine_inverse() * world).orthonormalized()
			if not is_equal_approx(moved.origin.z, shown_pose.origin.z): at_arch_depth = false
			local_pose = moved
			mark_changed()
		if not is_equal_approx(video.screen_scale, last_scale):
			# From the size on show, so a picture held down by the roof answers the first step.
			factor = shown_factor * video.screen_scale / last_scale
			mark_changed()
		if not is_equal_approx(video.base_screen_rotation, last_angle):
			angle = video.base_screen_rotation
			mark_changed()
	var standing := upright(local_pose.basis, local_pose.origin)
	if not standing.is_equal_approx(local_pose.basis):
		local_pose.basis = standing
		mark_changed()
	var base: Vector2 = video.screen_base_at(angle)
	var fit := minf(4.5 / maxf(.01, base.x), 2.55 / maxf(.01, base.y))
	# Fit the actual corners, but never save a 2D wrist tilt as the room's orientation.
	var shown_angle: float = video.screen_rotation if is_equal_approx(video.base_screen_rotation, angle) else angle
	var oriented := local_pose.basis * Basis(Vector3.FORWARD, deg_to_rad(shown_angle))
	var half_extents := (oriented.x.abs() * base.x + oriented.y.abs() * base.y) * (.5 * fit)
	# All four corners stay above the floor and inside the stone walls, even after a quarter turn.
	var room_limit := minf(4.55 / maxf(.01, half_extents.x), 2.28 / maxf(.01, half_extents.y))
	var largest := minf(room_limit, limits.maximum / 100.)
	var size := clampf(requested_factor if requested_factor >= 0. else factor, minf(limits.minimum / 100., largest), largest)
	if not is_equal_approx(size, factor): mark_changed()
	factor = size
	var extents := half_extents * factor
	var pos := local_pose.origin
	pos.x = clampf(pos.x, -4.55 + extents.x, 4.55 - extents.x)
	pos.y = clampf(pos.y, .08 + extents.y, 4.64 - extents.y)
	var wall_z := WALL_STOP + extents.z
	# Returning to the arch overrides personal depth limits until the next depth edit.
	pos.z = maxf(wall_z, HOME.origin.z if at_arch_depth else clampf(pos.z, SEAT.z - limits.far, SEAT.z - limits.near))
	local_pose.origin = pos
	# Limit only the displayed offset. Preserve the original saved placement on
	# return to the attic. A wide rolled picture can use the space past the aisle
	# on both sides when centred. Its corners still use the measured clearance.
	shown_pose = local_pose
	shown_factor = factor
	var forward := -1. # Flat screens use the original line of roof samples.
	if arc > 0.:
		# The curved outline may limit the display, never the saved placement.
		var bounds := _arc_bounds(base * fit, shown_angle, arc, half_extents)
		half_extents = -bounds.position
		forward = bounds.end.z
		var room_depth := SEAT.z - RANGES.near.x - WALL_STOP
		shown_factor = minf(factor, minf(2.28 / maxf(.01, half_extents.y), room_depth / maxf(.01, bounds.size.z)))
		extents = half_extents * shown_factor
	if opening > SKIN_CORNER:
		shown_factor = minf(shown_factor, SKIN_CORNER / maxf(.01, half_extents.x))
		extents = half_extents * shown_factor
		var travel := maxf(0., SKIN_SIDE - extents.x)
		shown_pose.origin.x = clampf(pos.x, -travel, travel)
		pos = shown_pose.origin
	if arc > 0.:
		# Keep both wings in the clear aisle, in front of the seat.
		pos.z = minf(pos.z, SEAT.z - RANGES.near.x - forward * shown_factor)
	shown_pose.origin.z = maxf(pos.z, front_depth(pos, extents) + extents.z)
	pos = shown_pose.origin
	# Under a low roof the picture first comes down, then draws smaller, so its top corners stay in
	# the room. Like the depth above this is only what is shown: the chosen size comes back elsewhere.
	var across := oriented.x.normalized()
	var roof := _roof_limit(pos, across, extents, forward * shown_factor)
	# A float32 corner rounded up at the exact height limit must not trigger
	# a whole step of the roof-fit search (for example 1.9:1 at 15 degrees).
	if half_extents.y * shown_factor * 2. > roof - .08 + .000001:
		# A narrower picture reaches under a higher part of the roof: the largest size that fits.
		var fits := .2
		var fails := shown_factor
		for attempt in 7:
			var size_tried := (fits + fails) * .5
			var available := _roof_limit(pos, across, half_extents * size_tried, forward * size_tried)
			if half_extents.y * size_tried * 2. <= available - .08: fits = size_tried
			else: fails = size_tried
		shown_factor = fits
		extents = half_extents * shown_factor
		roof = _roof_limit(pos, across, extents, forward * fits)
	pos.y = clampf(pos.y, .08 + extents.y, maxf(.08 + extents.y, roof - extents.y))
	shown_pose.origin = pos
	last_world = frame * shown_pose
	last_frame = frame
	last_uri = video.local_uri
	last_session = video.media.session_id
	last_scale = fit * shown_factor
	last_angle = angle
	video.cinema.enabled = false
	video.screen_preset = ""
	if not is_equal_approx(video.base_screen_rotation, angle) or video.screen_curve != arc or video.curve_radius != 0.:
		if not is_equal_approx(video.base_screen_rotation, angle): video.screen_rotation = angle
		video.screen_curve = arc
		video.curve_radius = 0.
		video._apply_geometry()
	if not is_equal_approx(video.screen_scale, last_scale):
		video.set_screen_scale(last_scale)
	if not world.is_equal_approx(last_world): video.set_flat_world_pose(last_world)
	video.screen_distance = pos.distance_to(SEAT)
	attached = true
	if dirty:
		config.set_value(SECTION, "at_arch_depth", at_arch_depth)
		config.set_value(SECTION, "pose", local_pose)
		config.set_value(SECTION, "scale", factor)
		config.set_value(SECTION, "rotation", angle)

## True when this call wrote a changed placement to disk.
func flush(config: ConfigFile, path: String, force: bool = false) -> bool:
	if dirty and (force or Time.get_ticks_msec() - changed_at >= 650):
		if config.save(path) == OK:
			dirty = false
			return true
	return false

func detach(config: ConfigFile, path: String) -> bool:
	var saved := flush(config, path, true)
	attached = false
	return saved

## Degrees a direction in the room is turned to the left of straight ahead (toward the arch).
static func yaw_left(direction: Vector3) -> float:
	return snappedf(rad_to_deg(atan2(-direction.x, -direction.z)), .1)

## For the diagnostic log: how the picture stands in the room. `turn` is the way it faces, `bearing`
## the direction of its centre from the seat, both left-positive, so a picture that is only turned
## and one that has moved aside read differently.
func describe() -> Dictionary:
	var at := shown_pose.origin
	return {"turn": yaw_left(-local_pose.basis.z), "bearing": yaw_left(at - SEAT),
		"x": snappedf(at.x, .01), "y": snappedf(at.y, .01), "z": snappedf(at.z, .01),
		"size": snappedf(factor, .01), "shown_size": snappedf(shown_factor, .01),
		"rotation": snappedf(angle, .1), "arch_depth": at_arch_depth}

func change(config: ConfigFile, key: String, value: Variant) -> bool:
	if key == "reset":
		for field in ["pose", "scale", "rotation"]:
			if config.has_section_key(SECTION, field): config.erase_section_key(SECTION, field)
		config.set_value(SECTION, "at_arch_depth", true)
		dirty = false
		attached = false
		return true
	if not DEFAULTS.has(key) or not (value is int or value is float) or not is_finite(float(value)): return false
	if key == "play_dim":
		if float(value) not in [1., .5, .25, .1]: return false
	else:
		var range_value: Vector3 = RANGES[key]
		value = clampf(snappedf(value, range_value.z), range_value.x, range_value.y)
		if key == "near": value = minf(value, option(config, "far") - .1)
		if key == "far": value = maxf(value, option(config, "near") + .1)
		if key in ["near", "far"] and not is_equal_approx(value, option(config, key)):
			at_arch_depth = false
			config.set_value(SECTION, "at_arch_depth", false)
	config.set_value(SECTION, key, value)
	load_options(config)
	if attached and key != "play_dim": mark_changed()
	return true
