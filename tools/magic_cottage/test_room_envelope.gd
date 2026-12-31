extends SceneTree
## Run with --headless --xr-mode off --path app/godot --script <absolute path to this file>
##   -- [--baseline <old room.res>] [<candidate room.res> ...]
##   -- --report <room.res> ...  (measure existing skins without enforcing the new envelope)
## With no candidate, check every installed skin. Use absolute or res:// paths.
## The baseline reports restrictions in an older room without requiring it to be unrestricted.
## A candidate must fit the full centred screen and keep all saved values through room switches.

const Film := preload("res://environments/magic_cottage/film_screen.gd")
const Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
const FORMATS := {"16:9": 16. / 9., "scope": 2.39, "4:3": 4. / 3., "1:1": 1., "9:16": 9. / 16.,
	"arch": 4.5 / 2.55, "1.9:1": 1.9, "2.2:1": 2.2, "21:9": 21. / 9., "2.76:1": 2.76}
const EPS := .0001
const LOW := Vector3(-Film.SKIN_SIDE, .08, -4.78)
const HIGH := Vector3(Film.SKIN_SIDE, 4.64, 1.22)
var errors := 0

# The real screen controller drives this minimal flat video. No media file, XR, or user config.
class VideoProbe extends Node3D:
	var local_uri := "test"
	var media := {"session_id": 1}
	var cinema := {"enabled": false}
	var flat_pose := Transform3D.IDENTITY
	var screen_preset := ""
	var screen_scale := 1.
	var screen_distance := 0.
	var screen_rotation := 0.
	var base_screen_rotation: float:
		get: return screen_rotation
	var screen_curve := 0.
	var curve_radius := 0.
	var _screen_base := Vector2.ONE

	func screen_base_at(_degrees: float) -> Vector2:
		return _screen_base

	func set_screen_scale(value: float) -> void:
		screen_scale = value

	func set_flat_world_pose(value: Transform3D) -> void:
		flat_pose = value

	func _apply_geometry() -> void:
		pass

var video := VideoProbe.new()
var front: PackedFloat32Array
var opening: float
var over: PackedFloat32Array
var stats: Dictionary

func check(ok: bool, message: String) -> void:
	if not ok:
		errors += 1
		if errors <= 10: push_error(message)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	root.add_child(video)
	var paths := OS.get_cmdline_user_args()
	var report := not paths.is_empty() and paths[0] == "--report"
	if report:
		paths = paths.slice(1)
	elif paths.size() > 0 and paths[0] == "--baseline":
		if paths.size() < 2:
			push_error("--baseline needs an old room.res")
			quit(2)
			return
		test_room(paths[1], false)
		paths = paths.slice(2)
	if paths.is_empty():
		for id in Skins.SKINS: paths.append("res://environments/magic_cottage/skins/%s/room.res" % id)
	for path in paths: test_room(path, not report)
	video.free()
	print("ROOM ENVELOPE failures ", errors)
	quit(1 if errors else 0)

func test_room(path: String, strict: bool) -> void:
	print("ROOM ENVELOPE ", "candidate " if strict else "baseline ", path)
	var scene := load(path) as PackedScene
	check(scene != null, "Cannot load room " + path)
	if not scene: return
	var room := scene.instantiate() as Node3D
	front = room.get_meta("screen_front", PackedFloat32Array())
	opening = room.get_meta("screen_opening", 0.)
	if strict: check(opening > Film.SKIN_CORNER, "Narrow screen opening " + path)
	print(" front opening half width ", opening)
	over = room.get_meta("screen_over", PackedFloat32Array())
	check(front.size() == Film.FRONT_COLS * Film.FRONT_ROWS, "Missing wall map")
	check(over.size() == Film.FRONT_COLS * Film.OVER_ROWS, "Missing ceiling map")
	for value in front: check(is_finite(value), "Non-finite wall depth")
	for value in over: check(is_finite(value), "Non-finite roof height")
	test_geometry(room, strict)
	room.free()
	stats = {}
	for format in FORMATS:
		video._screen_base = Vector2(FORMATS[format], 1.)
		for depth: float in [.6, 1.2, 3.4, 6.545, 6.6]:
			for height: float in [.08, Film.HOME.origin.y, 4.64]:
				for size: float in [.20, .35, 1., 1.35, 1.6]:
					probe(format, depth, height, size, 0., 0.)
				for roll: float in [-90., 90., -14., -12., -10., -6., 6., 10., 11., 12., 13., 14., 15., 17., 20.]:
					probe(format, depth, height, 1.6, roll, 0.)
				for yaw: float in [-20., 20.]:
					probe(format, depth, height, 1.6, 0., yaw)
		probe(format, 3., 1.25, .8, 28., 15., true)
		if strict:
			for x: float in [-4.55, 4.55]:
				for depth: float in [.6, 3.4, 6.6]:
					probe(format, depth, 1.75, 1., 0., 0., false, x)
	for group in stats:
		var s: Dictionary = stats[group]
		print(" %s  adjusted %d/%d  max depth lost %.4f m  max top lost %.4f m  max scale lost %.2f pp" %
			[group, s.changed, s.total, s.depth, s.top, s.size * 100.], "  e.g. " + s.example if s.changed else "")
		# A yawed plane may reach behind the normal far stop, or a rolled corner past
		# the side limit. Report those placements separately from the promised volume.
		if strict:
			check(s.changed == 0, "%s screen restricted by %s  %s" % [group, path, s.example])

func probe(format: String, depth: float, height: float, scale: float, roll: float, yaw: float, reset := false, lateral := 0.) -> void:
	var film := Film.new()
	var cfg := ConfigFile.new()
	var pos := Vector3(lateral, height, Film.SEAT.z - depth)
	cfg.set_value(Film.SECTION, "near", .6)
	cfg.set_value(Film.SECTION, "far", 5. if reset else 6.6)
	cfg.set_value(Film.SECTION, "minimum", 20.)
	cfg.set_value(Film.SECTION, "maximum", 160.)
	cfg.set_value(Film.SECTION, "pose", Transform3D(Basis(Vector3.UP, deg_to_rad(yaw)), pos))
	cfg.set_value(Film.SECTION, "scale", scale)
	cfg.set_value(Film.SECTION, "rotation", roll)
	if reset: check(film.change(cfg, "reset", 0.), "Reset failed")
	# Let the controller with the attic's own universal limits establish the valid pose.
	film.sync(video, Transform3D.IDENTITY, cfg)
	var pose := film.shown_pose
	var factor := film.shown_factor
	var actual_size := video._screen_base * video.screen_scale
	var angle := video.screen_rotation
	var oriented := pose.basis * Basis(Vector3.FORWARD, deg_to_rad(angle))
	var half := (oriented.x.abs() * actual_size.x + oriented.y.abs() * actual_size.y) * .5
	var group := "straight"
	if reset:
		group = "reset"
		check(film.at_arch_depth and pose.is_equal_approx(Film.HOME) and is_equal_approx(factor, 1.) and is_zero_approx(angle), "Reset must override the personal far stop")
	else:
		if roll == 0. and yaw == 0.:
			var fit := minf(4.5 / FORMATS[format], 2.55)
			check(actual_size.is_equal_approx(video._screen_base * fit * scale), "Universal size changed")
			check(is_equal_approx(Film.SEAT.z - pose.origin.z, depth), "Universal depth changed")
			check(is_equal_approx(pose.origin.y, clampf(height, LOW.y + half.y, HIGH.y - half.y)), "Universal height changed")
		# Height requests deliberately overshoot. Save the legal pose, as after a drag.
		cfg.set_value(Film.SECTION, "pose", film.local_pose)
		cfg.set_value(Film.SECTION, "scale", film.factor)
		if roll != 0. or yaw != 0.: group = "turned"
		if half.x > HIGH.x + EPS or pose.origin.z - half.z < LOW.z - EPS or pose.origin.z + half.z > HIGH.z + EPS:
			group = "outside"
	film.dirty = false
	var saved := cfg.encode_to_text()
	film.front = front
	film.opening = opening
	film.over = over
	film.sync(video, Transform3D.IDENTITY, cfg)
	var shown := video.flat_pose
	var expected := pose
	var expected_ratio := 1.
	if half.x > Film.SKIN_CORNER and opening > Film.SKIN_CORNER:
		group = "rolled corner"
		expected_ratio = Film.SKIN_CORNER / half.x
	if lateral != 0.:
		group = "lateral"
		expected.origin.x = signf(lateral) * (Film.SKIN_SIDE - half.x)
	var drawn := video.screen_scale
	var ratio := film.shown_factor / factor
	var dz := shown.origin.z - pose.origin.z
	var lost_top := pose.origin.y - shown.origin.y + half.y * (1. - ratio)
	var desc := "%s %.0f%% depth=%.3f y=%.3f roll=%.0f yaw=%.0f" % [format, factor * 100., Film.SEAT.z - pose.origin.z, pose.origin.y, angle, yaw]
	check((video._screen_base * drawn).is_equal_approx(actual_size * ratio) and is_equal_approx(video.screen_rotation, angle), "Video geometry mismatch " + desc)
	check(film.local_pose.is_equal_approx(pose) and is_equal_approx(film.factor, factor) and film.at_arch_depth == reset, "Room modified chosen placement " + desc)
	if not stats.has(group): stats[group] = {"total":0, "changed":0, "top":0., "depth":0., "size":0., "example":""}
	var s: Dictionary = stats[group]
	s.total += 1
	if not shown.is_equal_approx(expected) or absf(expected_ratio - ratio) > EPS:
		s.changed += 1
		if s.example == "" or lost_top > s.top: s.example = desc
	s.top = maxf(s.top, lost_top)
	s.depth = maxf(s.depth, dz)
	s.size = maxf(s.size, factor - film.shown_factor)
	if format == "16:9" and (reset or (height == 4.64 and depth == 6.6 and scale >= 1. and yaw == 0. and roll == 0.)):
		print(" 16:9 ", "reset" if reset else "%.0f%% high" % (scale * 100.), "  width %.4f  top %.4f  depth %.4f" %
			[actual_size.x * ratio, shown.origin.y + half.y * ratio, Film.SEAT.z - shown.origin.z])
	# A second frame must not mistake the adjusted display pose for a user drag.
	film.sync(video, Transform3D.IDENTITY, cfg)
	check(shown.is_equal_approx(video.flat_pose) and is_equal_approx(drawn, video.screen_scale) and is_equal_approx(video.screen_rotation, angle), "Unstable placement " + desc)
	film.front = PackedFloat32Array()
	film.opening = 0.
	film.over = PackedFloat32Array()
	film.sync(video, Transform3D.IDENTITY, cfg)
	check(video.flat_pose.is_equal_approx(pose) and (video._screen_base * video.screen_scale).is_equal_approx(actual_size), "Did not restore " + desc)
	check(not film.dirty and cfg.encode_to_text() == saved, "Room switch modified saved placement " + desc)

# Clip actual packed triangles against all six planes. A triangle's corners may all be
# outside the volume and its middle still cut through the film. No dependence on grid data.
func intersects(a: Vector3, b: Vector3, c: Vector3, low: Vector3, high: Vector3) -> bool:
	var lo := a.min(b).min(c)
	var hi := a.max(b).max(c)
	for axis in 3:
		if hi[axis] < low[axis] or lo[axis] > high[axis]: return false
	if (b - a).cross(c - a).length_squared() < 1e-18: return false
	var polygon := PackedVector3Array([a, b, c])
	for axis in 3:
		for side in 2:
			var limit := low[axis] if side == 0 else high[axis]
			var sign_dir := 1. if side == 0 else -1.
			var clipped := PackedVector3Array()
			var prev := polygon[-1]
			for p in polygon:
				var inside := (p[axis] - limit) * sign_dir >= 0.
				if inside != ((prev[axis] - limit) * sign_dir >= 0.):
					clipped.append(prev.lerp(p, (limit - prev[axis]) / (p[axis] - prev[axis])))
				if inside: clipped.append(p)
				prev = p
			if clipped.is_empty(): return false
			polygon = clipped
	return true

func test_geometry(room: Node3D, strict: bool) -> void:
	var triangles := 0
	var hits := {}
	var obstructions := {}
	var first := ""
	# The volume ends at the closest permissible screen. Also check the last 60 cm
	# up to the eyes. For a full-width screen at 6.6 m this box conservatively covers
	# all sightlines at both eye heights. The settle moves together with the eye.
	var t := (Film.SEAT.z - HIGH.z) / (Film.SEAT.z - LOW.z)
	var eye_low := Film.SEAT.lerp(Vector3(LOW.x, LOW.y, LOW.z), t)
	var eye_high := Vector3(HIGH.x * t, lerpf(Film.SEAT.y, HIGH.y, t), Film.SEAT.z)
	root.add_child(room)
	for mesh: MeshInstance3D in room.find_children("*", "MeshInstance3D", true, false):
		if not mesh.mesh or not mesh.is_visible_in_tree(): continue
		var faces := mesh.global_transform * mesh.mesh.get_faces()
		var upper := eye_high if mesh.name == &"Settle" else eye_high + Vector3.UP * .6
		triangles += faces.size() / 3
		for i in range(0, faces.size(), 3):
			var a := faces[i]
			var b := faces[i+1]
			var c := faces[i+2]
			if intersects(a, b, c, eye_low, upper):
				obstructions[mesh.name] = obstructions.get(mesh.name, 0) + 1
			if not intersects(a, b, c, LOW, HIGH): continue
			hits[mesh.name] = hits.get(mesh.name, 0) + 1
			if first == "": first = "%s at %s %s %s" % [mesh.name, a, b, c]
	print(" geometry  triangles ", triangles, "  in centred envelope ", hits, "  near eyes ", obstructions, "  ", first)
	check(triangles > 0, "No room geometry")
	if strict:
		check(hits.is_empty(), "Room intersects the centred film volume " + first)
		check(obstructions.is_empty(), "Obstruction near the viewer " + str(obstructions))
