extends SceneTree
## Fits a synthetic PICO controller stream to our aim poses and follows rays onto the keyboard.

const Outside := preload("res://scripts/pico_keyboard_outside.gd")
var checks := 0
var failures: Array[String] = []

class FakePlatform extends RefCounted:
	var sample := PackedByteArray()
	var activity := 0
	var hidden := 0
	func pico_controller_sample() -> PackedByteArray: return sample
	func ime_activity() -> int: return activity
	func hide_system_keyboard() -> void: hidden += 1
	func has_java_method(_name: String) -> bool: return true

class FakeMenu extends Node3D:
	var platform: Object
	var editing := true
	var dismissed := 0
	func system_keyboard_editing() -> bool: return editing
	func dismiss_system_keyboard() -> String: dismissed += 1; editing = false; return "text"

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

const W_YAW := deg_to_rad(37.0)
const OFFSET := Vector3(0.4, -0.2, 1.1)
const AIM_TILT := Basis(Vector3.RIGHT, deg_to_rad(-30.0))

const TRIGGER_BYTE := 53

## Raw block for a true runtime pose: quaternion stored w first, position in millimetres, z flipped.
static func raw(q: Quaternion, p: Vector3) -> Array:
	return [q.w, q.x, q.y, q.z, p.x * 1000.0, p.y * 1000.0, -p.z * 1000.0]

static func pack(hands: Array, triggers: Array) -> PackedByteArray:
	var out := PackedByteArray(); out.resize(Outside.RAW_SIZE)
	out.encode_s32(0, 0)
	for index in 2:
		var base := 4 + index * Outside.POSE_BYTES
		var values: Array = hands[index]
		out.encode_s64(base, 123456789)
		for i in 3: out.encode_double(base + 8 + i * 8, values[4 + i])
		for i in 4: out.encode_double(base + 32 + i * 8, values[i])
		var keys := 4 + 2 * Outside.POSE_BYTES + index * (4 + Outside.KEY_BYTES)
		out.encode_s32(keys, 0)
		out.encode_s32(keys + 4, index + 1)
		out[keys + 4 + 54] = 128; out[keys + 4 + 55] = 128; out[keys + 4 + 56] = 5
		out[keys + 4 + TRIGGER_BYTE] = int(clampf(triggers[index], 0.0, 1.0) * 255.0)
	return out

## Godot aim pose for a true runtime pose: yawed into our space, aim tilted from grip.
static func aim(q: Quaternion, p: Vector3) -> Transform3D:
	var w := Basis(Vector3.UP, W_YAW)
	return Transform3D(w * Basis(q) * AIM_TILT, w * p + OFFSET)

func _run() -> void:
	var platform := FakePlatform.new()
	var menu := FakeMenu.new()
	menu.platform = platform
	root.add_child(menu)
	var node := Outside.new()
	node.menu = menu
	node._checked = true
	node._supported = true
	var rng := RandomNumberGenerator.new(); rng.seed = 7
	var truths := []
	for step in 50:
		var hands := []; var aims := []; var truth := []
		for hand in 2:
			var q := Quaternion.from_euler(Vector3(rng.randf_range(-0.8, 0.8), rng.randf_range(-1.2, 1.2), rng.randf_range(-0.6, 0.6)))
			var p := Vector3(rng.randf_range(-0.4, 0.4), rng.randf_range(0.8, 1.4), rng.randf_range(-0.6, 0.0))
			truth.append([q, p])
		# Left Godot hand is runtime hand 1, right is runtime hand 0.
		hands = [raw(truth[1][0], truth[1][1]), raw(truth[0][0], truth[0][1])]
		aims = [aim(truth[0][0], truth[0][1]), aim(truth[1][0], truth[1][1])]
		node._samples.append({"t": step * 0.1, "head": Transform3D(Basis(Vector3.UP, W_YAW), OFFSET + Vector3(0, 1.6, 0)), "aim": aims, "pxr": pack(hands, [0.0, 0.0])})
		truths.append(truth)
	node._clock = 5.0
	# Trigger byte: found from presses and releases we also saw through OpenXR.
	for i in 4:
		node._trigger_evidence[0].high.append(pack([raw(truths[i][1][0], truths[i][1][1]), raw(truths[i][0][0], truths[i][0][1])], [0.1, 0.9 + i * 0.02]))
		node._trigger_evidence[0].low.append(pack([raw(truths[i][1][0], truths[i][1][1]), raw(truths[i][0][0], truths[i][0][1])], [0.8, 0.0]))
	node._find_trigger()
	check(node._trigger_offset == TRIGGER_BYTE, "trigger byte found, got %d" % node._trigger_offset)
	var fit := node._fit()
	check(not fit.is_empty(), "fit found")
	if fit.is_empty(): return _finish(node)
	check(fit.quat == 0, "quaternion convention 0, got %s" % fit.quat)
	check(fit.pos == 1, "position convention 1 (mm, z flipped), got %s" % fit.pos)
	check(fit.map == [1, 0], "hand map, got %s" % [fit.map])
	check(absf(angle_difference(fit.yaw, W_YAW)) < deg_to_rad(1.0), "yaw %.2f" % rad_to_deg(fit.yaw))
	check(fit.position_error < 0.05, "position error %.3f" % fit.position_error)
	# Conventions cached while only the right hand moved still pick up the left hand later.
	node._conventions = {"quat": 0, "pos": 1, "map": [-1, 0]}
	var later := node._fit()
	check(later.map == [1, 0] and node._conventions.map == [1, 0], "left hand found after caching, got %s" % [node._conventions.map])

	# Session: the keyboard sits below and ahead of the head; point at it, then away.
	node._begin()
	check(node._session.auto, "auto close available")
	var plane: Transform3D = node._session.plane
	var ref: Dictionary = node._session.reference
	var last: Array = truths[truths.size() - 1]
	var w := Basis(Vector3.UP, W_YAW)
	# Turn the left controller so its aim ray hits a target, keeping its position.
	var aim_at := func(target: Vector3) -> PackedByteArray:
		var origin: Vector3 = (ref.aim[0] as Transform3D).origin
		var godot_basis := Basis.looking_at(target - origin, Vector3.UP)
		var runtime := Quaternion((w.inverse() * godot_basis * AIM_TILT.inverse()).orthonormalized())
		return pack([raw(last[1][0], last[1][1]), raw(runtime, last[0][1])], [0.0, 0.0])
	var on_keyboard: PackedByteArray = aim_at.call(plane.origin + plane.basis.x * 0.3)
	var hit: Dictionary = node._hit(on_keyboard, 0, 1)
	check(hit.get("inside", false) and absf(hit.x - 0.3) < 0.02, "ray onto the keyboard lands at x 0.3: %s" % hit)
	var outside: PackedByteArray = aim_at.call(plane.origin + plane.basis.x * 1.5)
	check(not node._hit(outside, 0, 1).get("inside", true), "ray beside the keyboard misses both placements")
	var beside: PackedByteArray = aim_at.call(plane.origin + plane.basis.x * 0.84 - plane.basis.y * 0.3)
	check(not node._hit(beside, 0, 1).get("inside", true), "ray just past the near keyboard's edge misses it")
	var near_miss: PackedByteArray = aim_at.call(plane.origin + plane.basis.x * 0.7 + plane.basis.y * 0.4)
	check(node._hit(near_miss, 0, 1).get("inside", false), "a click 17 cm past the edge still counts as the keyboard")

	# A light click beside the keyboard (XRShell counts above 0.1): no typing → closed after settling.
	var press := func(sample: PackedByteArray, value: float) -> void:
		var copy := sample.duplicate()
		copy[4 + 2 * Outside.POSE_BYTES + 1 * (4 + Outside.KEY_BYTES) + 4 + TRIGGER_BYTE] = int(value * 255.0)
		platform.sample = copy
	node._session.started = node._clock - 1.0
	press.call(outside, 0.0); node._clock += 0.02; node._follow()
	press.call(outside, 0.2); node._clock += 0.02; node._follow()
	press.call(outside, 0.0); node._clock += 0.1; node._follow()
	check(menu.dismissed == 0, "not dismissed before settling")
	node._clock += 0.3; node._follow()
	check(menu.dismissed == 1 and platform.hidden == 1, "dismissed after an outside click")
	check(node._session.is_empty(), "session ended")

	# A click past our estimate that types: the keyboard is there, so the estimate slides over.
	menu.editing = true
	node._samples[node._samples.size() - 1].t = node._clock
	node._begin()
	node._session.started = node._clock - 1.0
	press.call(beside, 0.0); node._clock += 0.02; node._follow()
	press.call(beside, 1.0); node._clock += 0.02; node._follow()
	platform.activity += 1
	press.call(beside, 0.0); node._clock += 0.1; node._follow()
	node._clock += 0.3; node._follow()
	check(menu.dismissed == 1, "typing blocks the close")
	check(node._session.auto and node._session.boards[0].alive and node._session.boards[0].shift.x > 0.1, "near placement slid right: %s" % [node._session.boards[0].shift])
	check(node._hit(beside, 0, 1).get("inside", false), "the typed spot now counts as keyboard")
	# Typing far beyond any placement's reach means we do not know where it is: stop closing.
	press.call(outside, 1.0); node._clock += 0.02; node._follow()
	platform.activity += 1
	press.call(outside, 0.0); node._clock += 0.1; node._follow()
	node._clock += 0.3; node._follow()
	check(menu.dismissed == 1 and not node._session.auto and node._session.result == "geometry_suspect", "auto close turned off")
	node._end("test")

	# A click on the keyboard never closes it; a trigger already held at start is ignored.
	menu.editing = true
	press.call(on_keyboard, 1.0)
	node._samples[node._samples.size() - 1].t = node._clock
	node._begin()
	node._session.started = node._clock - 1.0
	node._clock += 0.02; node._follow()
	press.call(outside, 0.0); node._clock += 0.4; node._follow()
	check(menu.dismissed == 1, "held trigger at start does not count")
	press.call(on_keyboard, 1.0); node._clock += 0.02; node._follow()
	press.call(on_keyboard, 0.0); node._clock += 0.4; node._follow()
	check(menu.dismissed == 1, "click on the keyboard keeps it")
	# Backspace held for most of a second with the hand wobbling 6 cm is not a keyboard move.
	var wobble: PackedByteArray = aim_at.call(plane.origin + plane.basis.x * 0.36)
	press.call(on_keyboard, 1.0); node._clock += 0.02; node._follow()
	node._clock += 0.8; press.call(wobble, 1.0); node._follow()
	press.call(wobble, 0.0); node._clock += 0.4; node._follow()
	check(node._session.auto and node._session.result == "", "held key that wobbles keeps auto close: %s" % node._session.result)
	node._end("test")

	# Outside clicks 0.2 s apart: the second does not cancel the first; the keyboard closes.
	menu.editing = true
	press.call(outside, 0.0)
	node._samples[node._samples.size() - 1].t = node._clock
	node._begin()
	node._session.started = node._clock - 1.0
	for i in 2:
		press.call(outside, 0.5); node._clock += 0.02; node._follow()
		press.call(outside, 0.0); node._clock += 0.18; node._follow()
	node._clock += 0.3; node._follow()
	check(menu.dismissed == 2, "repeated outside clicks close the keyboard")
	_finish(node)

func _finish(node: Node) -> void:
	node.free() # The synthetic tracker is intentionally outside the scene tree.
	if failures.is_empty(): print("PICO keyboard outside: %d checks passed" % checks)
	else:
		for failure in failures: push_error(failure)
		print("PICO keyboard outside: %d of %d checks failed" % [failures.size(), checks])
	quit(0 if failures.is_empty() else 1)
