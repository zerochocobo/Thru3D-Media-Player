extends SceneTree
## End-to-end stereo floor fixture. Each eye projects the same continuous
## world-space texture, so both disparity and the observed tilt vary by row.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const Floor := preload("res://scripts/scene_import/scene_import_gaussian_floor.gd")
const W := 512
const H := 384
const F := 325.0
const CX := (W - 1) * 0.5
const CY := (H - 1) * 0.5
const BASELINE := 0.064
const EYE_HEIGHT := 1.6
const TILE := 512
const KNOT := 0.021
var _texture := PackedByteArray()
var _failures := 0
var _checks := 0

func _check(condition: bool, label: String) -> void:
	_checks += 1
	if not condition:
		_failures += 1
		push_error(label)

func _eye(pose: Transform3D, grade: float, right: bool, seed_value: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value + int(right)
	var pixels := PackedByteArray()
	pixels.resize(W * H)
	var origin := pose.origin + pose.basis.x * (BASELINE if right else 0.0)
	# The actual plane is y = -grade * z. A slightly offset vertical sample,
	# unequal exposure and independent noise make the two eyes non-identical.
	var normal := Vector3(0, 1, grade)
	var distance := -normal.dot(origin)
	var dx := pose.basis.x / F
	for y in H:
		var left_ray := pose.basis * Vector3(-CX / F, (CY - y + (0.15 if right else 0.0)) / F, -1)
		for x in W:
			var ray := left_ray + dx * x
			var point := origin + ray * (distance / normal.dot(ray))
			var u := point.x / KNOT
			var v := point.z / KNOT
			var x0 := floori(u)
			var y0 := floori(v)
			u -= x0
			v -= y0
			var a := x0 & (TILE - 1)
			var b := (x0 + 1) & (TILE - 1)
			var row := (y0 & (TILE - 1)) * TILE
			var next := ((y0 + 1) & (TILE - 1)) * TILE
			var level := lerpf(lerpf(_texture[row+a], _texture[row+b], u), lerpf(_texture[next+a], _texture[next+b], u), v)
			if right: level = level * 0.98 + 6.0
			pixels[y*W+x] = clampi(roundi(level) + rng.randi_range(-3,3), 0, 255)
	var image := Image.create_from_data(W, H, false, Image.FORMAT_L8, pixels)
	image.convert(Image.FORMAT_RGB8)
	return image

func scan_model(grade: float) -> Dictionary:
	if _texture.is_empty():
		var rng := RandomNumberGenerator.new()
		rng.seed = 73921
		_texture.resize(TILE * TILE)
		for i in _texture.size(): _texture[i] = rng.randi_range(24, 225)
	var scanner := Scan.new()
	var elapsed := 0
	var poses := [
		Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-64.0)), Vector3(0, EYE_HEIGHT, 0)),
		Transform3D(Basis(Vector3.UP, 0.12) * Basis(Vector3.RIGHT, deg_to_rad(-48.0)), Vector3(0.22, EYE_HEIGHT, -0.55))
	]
	for i in poses.size():
		var pose: Transform3D = poses[i]
		var pair := {"scene": true, "pose": pose, "left": _eye(pose, grade, false, 971+i*2),
			"right": _eye(pose, grade, true, 971+i*2), "fx": F, "fy": F, "cx": CX, "cy": CY, "baseline": BASELINE}
		var start := Time.get_ticks_usec()
		var count := scanner.add(pair)
		elapsed += Time.get_ticks_usec() - start
		_check(count > 1500, "Textured floor accepted in view %d at %.0f%% grade" % [i, grade * 100.0])
	var finish_start := Time.get_ticks_usec()
	var model := scanner.finish(120000)
	print("Scan.add x2 %.2f ms, finish %.2f ms" % [elapsed / 1000.0, (Time.get_ticks_usec()-finish_start)/1000.0])
	var points: PackedVector3Array = model.get("points", PackedVector3Array())
	_check(points.size() > 5000, "Stereo reconstruction has broad floor coverage")
	if points.is_empty(): return {}
	var errors := PackedFloat32Array()
	for p in points: errors.append(absf(p.y + EYE_HEIGHT + grade * p.z))
	errors.sort()
	var n := errors.size()
	print("Scan grade=%.0f%% n=%d bounds=%s height error (m) median=%.4f p90=%.4f p99=%.4f max=%.4f" % [
		grade*100.0, n, model.bounds, errors[n/2], errors[int(n*.90)], errors[int(n*.99)], errors[n-1]])
	_check(errors[n/2] < 0.04 and errors[int(n*.9)] < 0.12, "Recovered height follows the known plane")
	return model

func _test_floor(grade: float) -> void:
	var points: PackedVector3Array = scan_model(grade).get("points", PackedVector3Array())
	var started := Time.get_ticks_usec()
	var ground := Floor.build(points, Basis.IDENTITY, Vector3.ZERO)
	var built := Time.get_ticks_usec() - started
	_check(ground != null, "Noisy stereo produced a walkable ground")
	if not ground: return
	var spawn: Transform3D = ground.spawn
	_check(ground.standable(spawn.origin) and absf(spawn.origin.y + EYE_HEIGHT + grade * spawn.origin.z) < .05,
		"Automatic entry has support on the measured surface")
	_check(spawn.basis.y.is_equal_approx(Vector3.UP), "A ramp never tilts the viewer's horizon")
	var summary: Dictionary = ground.summary()
	print("Floor %.2f ms " % (built / 1000.0), summary)
	var expected := int(summary.flat_cells if grade == 0.0 else summary.ramp_cells)
	_check(expected > 0.8 * (summary.flat_cells + summary.ramp_cells), "Most fitted cells agree on flat ground versus ramp")
	var target := Vector3(0,1,grade).normalized()
	var slopes := PackedFloat32Array()
	var grades := PackedFloat32Array()
	var normal_errors := PackedFloat32Array()
	var height_errors := PackedFloat32Array()
	var tested := 0
	var usable := 0
	var oblique := 0
	started = Time.get_ticks_usec()
	# This rectangle lies inside both scans. Count misses rather than seeking
	# out a favourable hit. Exclude the unobserved area behind the camera.
	for row in range(2, 14):
		for col in range(-4, 5):
			var z := -row * 0.2
			var p := Vector3(col * 0.2, -EYE_HEIGHT - grade * z, z)
			tested += 1
			# An oblique segment crosses multiple cells and lands between their
			# centres. The analytical crossing is at the segment's midpoint.
			var aim := p + Vector3(0.051, grade * 0.063, -0.063)
			var descent := Vector3(0.11, -0.22, -0.24)
			var arc: Dictionary = ground.segment(aim - descent, aim + descent)
			if arc.get("surface", false) and (arc.position as Vector3).distance_to(aim) < .08 and ground.standable(arc.position, 1.0):
				oblique += 1
			var hit: Dictionary = ground.segment(p + Vector3.UP, p + Vector3.DOWN)
			if not hit.get("surface", false): continue
			var position: Vector3 = hit.position
			var normal: Vector3 = hit.normal
			height_errors.append(absf(position.y - p.y))
			slopes.append(rad_to_deg(normal.angle_to(Vector3.UP)))
			grades.append(rad_to_deg(atan2(normal.z,normal.y)))
			normal_errors.append(rad_to_deg(normal.angle_to(target)))
			if ground.standable(position, 1.0): usable += 1
	var elapsed := Time.get_ticks_usec() - started
	var hits := slopes.size()
	print("Floor probes=%d surfaces=%d (%.1f%%) standable=%d (%.1f%%) oblique=%d (%.1f%%) %.2f ms" % [
		tested, hits, 100.0 * hits / tested, usable, 100.0 * usable / tested, oblique, 100.0 * oblique / tested, elapsed / 1000.0])
	_check(hits >= tested * .90 and usable >= tested * .80, "Most of the observed floor supports landing")
	_check(oblique >= tested * .80, "Off-centre oblique segments can land at the measured height")
	if hits == 0: return
	height_errors.sort()
	slopes.sort()
	grades.sort()
	normal_errors.sort()
	var median := hits / 2
	var p90 := int(hits*.9)
	print("Floor slope true=%.2f signed=%.2f median=%.2f p90=%.2f normal error degrees=%.2f/%.2f height error (m)=%.4f/%.4f" % [
		rad_to_deg(atan(grade)), grades[median], slopes[median], slopes[p90], normal_errors[median], normal_errors[p90], height_errors[median], height_errors[p90]])
	_check(height_errors[p90] < .03, "Landing height follows the measured plane")
	_check(normal_errors[p90] < 5.0, "The fitted normal tracks the actual floor angle")
	_check(absf(grades[median] - rad_to_deg(atan(grade))) < 3.0, "An uphill slope is neither flattened nor reversed")
	var outside := Vector3(0,-EYE_HEIGHT,1.0)
	_check(ground.segment(outside+Vector3.UP, outside+Vector3.DOWN).is_empty() and not ground.standable(outside,1.0), "An unseen region cannot become a landing")

func _initialize() -> void:
	_test_floor(0.0)
	_test_floor(0.12)
	print("Scan floor: %d checks, %d failures" % [_checks, _failures])
	quit(1 if _failures else 0)
