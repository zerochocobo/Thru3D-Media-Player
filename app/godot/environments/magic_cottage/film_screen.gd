extends RefCounted
## Placement is relative to the seated room. Screen size is a fraction of the
## picture fitted into the stone arch, so changing films preserves its proportions.
const SECTION := "magic_cottage"
const HOME := Transform3D(Basis.IDENTITY, Vector3(0, 1.75, -4.725))
const SEAT := Vector3(0, 1.15, 1.82)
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
## Empty in the attic itself, whose arch is known.
var front := PackedFloat32Array()
var shown_pose := HOME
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
	var roll: Variant = config.get_value(SECTION, "rotation", 0.)
	angle = float(roll) if (roll is float or roll is int) and is_finite(float(roll)) else 0.

static func front_cell(value: float, count: int, start: float) -> int:
	return clampi(int(floor((value - start) / FRONT_CELL)), 0, count - 1)

## The nearest the wall comes to the room anywhere behind a picture of these half extents.
func front_depth(pos: Vector3, extents: Vector3) -> float:
	if front.size() != FRONT_COLS * FRONT_ROWS: return -4.87
	var depth := FRONT_NONE
	for row in range(front_cell(pos.y - extents.y, FRONT_ROWS, 0.), front_cell(pos.y + extents.y, FRONT_ROWS, 0.) + 1):
		for col in range(front_cell(pos.x - extents.x, FRONT_COLS, FRONT_LEFT), front_cell(pos.x + extents.x, FRONT_COLS, FRONT_LEFT) + 1):
			depth = maxf(depth, front[row * FRONT_COLS + col])
	return maxf(depth + .03, -4.87)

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

func sync(video: Node3D, frame: Transform3D, config: ConfigFile, requested_factor := -1.) -> void:
	if not attached: attach(config)
	var world: Transform3D = video.global_transform * video.flat_pose
	if attached and last_uri == video.local_uri and last_session == video.media.session_id:
		if not world.is_equal_approx(last_world):
			var moved := (last_frame.affine_inverse() * world).orthonormalized()
			if not is_equal_approx(moved.origin.z, shown_pose.origin.z): at_arch_depth = false
			local_pose = moved
			mark_changed()
		if not is_equal_approx(video.screen_scale, last_scale):
			factor *= video.screen_scale / last_scale
			mark_changed()
		if not is_equal_approx(video.screen_rotation, last_angle):
			angle = video.screen_rotation
			mark_changed()
	var standing := upright(local_pose.basis, local_pose.origin)
	if not standing.is_equal_approx(local_pose.basis):
		local_pose.basis = standing
		mark_changed()
	var base: Vector2 = video._screen_base
	var fit := minf(4.5 / maxf(.01, base.x), 2.55 / maxf(.01, base.y))
	var oriented := local_pose.basis * Basis(Vector3.FORWARD, deg_to_rad(angle))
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
	var wall_z := -4.87 + extents.z
	# Returning to the arch overrides personal depth limits until the next depth edit.
	pos.z = maxf(wall_z, HOME.origin.z if at_arch_depth else clampf(pos.z, SEAT.z - limits.far, SEAT.z - limits.near))
	local_pose.origin = pos
	# A skin's wall can stand nearer than the attic's. The picture waits in front of it and goes
	# back to its own depth in a room that has the space.
	shown_pose = local_pose
	shown_pose.origin.z = maxf(pos.z, front_depth(pos, extents) + extents.z)
	pos = shown_pose.origin
	last_world = frame * shown_pose
	last_frame = frame
	last_uri = video.local_uri
	last_session = video.media.session_id
	last_scale = fit * factor
	last_angle = angle
	video.cinema.enabled = false
	video.screen_preset = ""
	if not is_equal_approx(video.screen_rotation, angle) or video.screen_curve != 0. or video.curve_radius != 0.:
		video.screen_rotation = angle
		video.screen_curve = 0.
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

func flush(config: ConfigFile, path: String, force: bool = false) -> void:
	if dirty and (force or Time.get_ticks_msec() - changed_at >= 650):
		if config.save(path) == OK: dirty = false

func detach(config: ConfigFile, path: String) -> void:
	flush(config, path, true)
	attached = false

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
