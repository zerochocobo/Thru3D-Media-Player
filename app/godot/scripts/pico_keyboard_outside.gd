extends Node3D
## PICO's system keyboard takes XR input focus from this app, and the PICO shell ignores clicks
## outside it in immersive apps (SystemExt handleClickBlankAreaLocked returns while the IME is
## shown), so the keyboard never closes the way it does over PICO's own 2D apps. While it is up
## the app gets no controller input from OpenXR, but the PICO runtime in our process reads the
## controllers through the public libtrackingclient.pxr.so, which keeps answering (the plugin's
## pico_controller_sample copies its raw pose and key blocks). This node learns, while we have
## focus, how those blocks map onto our tracking space and which key byte is the trigger, then
## follows the rays while the keyboard is up and closes the keyboard on a short trigger click
## that misses where the keyboard sits. XRShell puts the keyboard near or far and not always
## square to the head, so both placements are kept and each is slid to cover the clicks that
## typed something. A hint above the keyboard always offers B, the only way that works without
## the private reads.
## Runtime keyboard calibration for PICO OS 5; OS 6 retains the B-button hint.

const Menu := preload("res://scripts/ray_menu.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const I18n := preload("res://scripts/i18n.gd")

## pico_controller_sample: int32 pose result, left and right six_dof (0x70 bytes: int64 time,
## three position doubles, four quaternion doubles, ...), then per hand int32 result and the
## 80-byte controller_data_t (first int32 is the hand id).
const POSE_BYTES := 0x70
const KEY_BYTES := 80
const RAW_SIZE := 4 + 2 * POSE_BYTES + 2 * (4 + KEY_BYTES)
const TRIGGER_EVIDENCE := 24
const SAMPLE_INTERVAL := 0.05
const SAMPLE_KEEP := 6.0
## XRShell ScenesPanels.json: NearKeyboard and FarKeyboard under DockRoot, turned -45° about X
## to face the user, 1065×460 px at 1 mm per pixel. Which one shows is XRShell's choice (worn
## test 2026-12-06): fitted against XRShell's own click coordinates, most openings had the near
## keyboard about 0.33 m above where the seated user's head height puts it (as if DockRoot kept a
## standing height), a few had it at head height, and one run looked more like the far one.
const BOARDS := [{"name": "near", "offset": Vector3(0.0, -0.8081, -0.7611)},
	{"name": "raised", "offset": Vector3(0.0, -0.8081 + 0.33, -0.7611)},
	{"name": "far", "offset": Vector3(0.0, -0.7039, -1.2555)}]
const SAVED := "user://pico_keyboard.cfg"
## A press that starts here, below the middle of the keyboard, is on XRShell's grab bar.
const GRAB_HALF_WIDTH := 0.2
const GRAB_MOVE := 0.08
const KEYBOARD_TILT := -PI / 4.0
const KEYBOARD_HALF := Vector2(0.5325, 0.23)
## Where the keyboard really is wanders ±0.2–0.3 m from our estimate between openings (worn test
## 2026-12-06, XRShell's own click coordinates), and a Chinese pinyin tap changes nothing we can
## see until a character is picked, so a near miss cannot be told from a key: only clicks well
## clear of every placement close the keyboard.
const MARGIN_SIDE := 0.25
const MARGIN_TOP := 0.25
const MARGIN_BOTTOM := 0.25
## How far a placement may slide to cover clicks that typed; further and it is dropped.
const MAX_SHIFT := Vector2(0.35, 0.25)
## XRShell's own click: above 0.1 is down, 0.1 or less is up (its logcat, PICO OS 5.13.7). Light
## taps that type never reach a firmer threshold.
const PRESS_ON := 0.1
const PRESS_OFF := 0.1
const CLICK_SECONDS := 0.7
const SETTLE_SECONDS := 0.25
const START_COOLDOWN := 0.3
const DRAG_SECONDS := 0.35
const MIN_PAIR_ANGLE := deg_to_rad(8.0)
const HINT_FONT := 20

var menu: Node
## The menu gets its platform after it enters the tree.
var platform: Object:
	get: return menu.platform if menu else null
var _xr: XRInterface
var _supported := false
var _checked := false
## Only focused frames teach the mapping: unfocused, our aim poses are stale or missing.
var _focused := true
var _samples: Array[Dictionary] = []
var _sample_clock := 0.0
var _clock := 0.0
## Conventions found once per run: {quat, pos, map: [raw hand for our left, right]}.
var _conventions := {}
## Byte in the key block that follows our trigger, found once per run from focused presses.
var _trigger_offset := -1
## Per our hand: raw samples taken with the trigger pressed and released.
var _trigger_evidence := [{"high": [], "low": []}, {"high": [], "low": []}]
var _session := {}
var _hint: Label3D

func _ready() -> void:
	set_process(OS.has_feature("pico"))
	if not OS.has_feature("pico"): return
	top_level = true
	_xr = XRServer.find_interface("OpenXR")
	if _xr:
		for event in ["session_focussed", "session_visible"]:
			if _xr.has_signal(event): _xr.connect(event, _on_session_event.bind(event))
	_hint = Label3D.new()
	_hint.font = Menu.ui_font()
	Menu.set_label_size(_hint, HINT_FONT)
	_hint.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	_hint.no_depth_test = true
	_hint.render_priority = 14
	_hint.outline_size = 10
	_hint.outline_modulate = Color(0, 0, 0, 0.75)
	_hint.modulate = Color(1, 1, 1, 0.95)
	_hint.visible = false
	add_child(_hint)
	_load()

## The trigger byte and the block conventions do not change between runs; without them the first
## keyboard of a run could only offer B.
func _load() -> void:
	var config := ConfigFile.new()
	if config.load(SAVED) != OK: return
	var offset := int(config.get_value("learned", "trigger_offset", -1))
	if offset >= 4 and offset < KEY_BYTES: _trigger_offset = offset
	var quat := int(config.get_value("learned", "quat", -1))
	var pos := int(config.get_value("learned", "pos", -1))
	var map: Variant = config.get_value("learned", "map", [])
	if quat >= 0 and quat < 8 and pos >= 0 and pos < 4 and map is Array and map.size() == 2:
		_conventions = {"quat": quat, "pos": pos, "map": [int(map[0]), int(map[1])]}

func _save() -> void:
	if not OS.has_feature("pico"): return
	var config := ConfigFile.new()
	config.set_value("learned", "trigger_offset", _trigger_offset)
	if not _conventions.is_empty():
		config.set_value("learned", "quat", _conventions.quat)
		config.set_value("learned", "pos", _conventions.pos)
		config.set_value("learned", "map", _conventions.map)
	config.save(SAVED)

func _process(delta: float) -> void:
	if not _checked:
		if platform == null: return
		_checked = true
		_supported = PlatformMethods.supports(platform, "pico_controller_sample")
	_clock += delta
	if not _session.is_empty():
		if _supported: _follow()
		else: _place_hint()
		return
	if not _supported or not _focused or not menu or not menu.visible: return
	_sample_clock -= delta
	if _sample_clock > 0.0: return
	_sample_clock = SAMPLE_INTERVAL
	var sample := _sample()
	if sample.is_empty(): return
	_samples.append(sample)
	while not _samples.is_empty() and _clock - float(_samples[0].t) > SAMPLE_KEEP: _samples.pop_front()

func _sample() -> Dictionary:
	var pxr: PackedByteArray = platform.pico_controller_sample()
	if _status(pxr) != 2: return {}
	var aims := []
	for hand in 2:
		var name: String = ["left_hand", "right_hand"][hand]
		aims.append(_aim(name))
		if _trigger_offset < 0: _collect_trigger(hand, name, pxr)
	if aims[0] == null and aims[1] == null: return {}
	return {"t": _clock, "head": XRServer.get_hmd_transform(), "aim": aims, "pxr": pxr}

static func _aim(name: String) -> Variant:
	var tracker := XRServer.get_tracker(name) as XRPositionalTracker
	if tracker == null or not tracker.has_pose("aim"): return null
	var pose := tracker.get_pose("aim")
	if not pose.has_tracking_data or pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return null
	return pose.transform if pose.transform.is_finite() else null

# ---------------------------------------------------------------- reading the private blocks

## 0: nothing to read; 1: the client answered without a pose; 2: poses present.
static func _status(pxr: PackedByteArray) -> int:
	if pxr.size() < RAW_SIZE: return 0
	return 2 if pxr.decode_s32(0) == 0 else 1

static func _hand_valid(pxr: PackedByteArray, index: int) -> bool:
	if _status(pxr) != 2: return false
	var b := 4 + index * POSE_BYTES + 32
	var length := 0.0
	for i in 4: length += pow(pxr.decode_double(b + i * 8), 2)
	return absf(length - 1.0) < 0.1

## Order and signs of the four quaternion doubles: 0–3 w first, 4–7 w last; then sign patterns.
static func _quat(pxr: PackedByteArray, index: int, convention: int) -> Quaternion:
	var b := 4 + index * POSE_BYTES + 32
	var v := [pxr.decode_double(b), pxr.decode_double(b + 8), pxr.decode_double(b + 16), pxr.decode_double(b + 24)]
	var w: float; var x: float; var y: float; var z: float
	if convention < 4: w = v[0]; x = v[1]; y = v[2]; z = v[3]
	else: x = v[0]; y = v[1]; z = v[2]; w = v[3]
	var q: Quaternion
	match convention % 4:
		0: q = Quaternion(x, y, z, w)
		1: q = Quaternion(-x, -y, z, w)
		2: q = Quaternion(x, y, -z, w)
		_: q = Quaternion(-x, -y, -z, w)
	return q.normalized() if q.length_squared() > 0.25 else Quaternion.IDENTITY

## 0–1 millimetres, 2–3 metres; odd conventions flip z.
static func _position(pxr: PackedByteArray, index: int, convention: int) -> Vector3:
	var b := 4 + index * POSE_BYTES + 8
	var p := Vector3(pxr.decode_double(b), pxr.decode_double(b + 8), pxr.decode_double(b + 16)) * (0.001 if convention < 2 else 1.0)
	return Vector3(p.x, p.y, -p.z) if convention % 2 == 1 else p

static func _key_byte(pxr: PackedByteArray, index: int, offset: int) -> float:
	var b := 4 + 2 * POSE_BYTES + index * (4 + KEY_BYTES)
	if pxr.size() < RAW_SIZE or pxr.decode_s32(b) != 0: return -1.0
	return pxr[b + 4 + offset] / 255.0

func _trigger(pxr: PackedByteArray, index: int) -> float:
	return _key_byte(pxr, index, _trigger_offset) if _trigger_offset >= 0 else -1.0

func _collect_trigger(hand: int, name: String, pxr: PackedByteArray) -> void:
	var tracker := XRServer.get_tracker(name) as XRPositionalTracker
	var value: Variant = tracker.get_input("trigger") if tracker else null
	if not (value is float or value is int): return
	var pressed := float(value) > 0.7
	if not pressed and float(value) >= 0.15: return
	var bucket: Array = _trigger_evidence[hand].high if pressed else _trigger_evidence[hand].low
	if bucket.size() >= TRIGGER_EVIDENCE: bucket.pop_front()
	bucket.append(pxr)
	if pressed: _find_trigger()

## The key byte (either raw hand) that is high in every pressed sample and low in every released
## one. Bytes 0–3 hold the hand id.
func _find_trigger() -> void:
	var best := -1; var best_gap := 0.0
	for offset in range(4, KEY_BYTES):
		var gap := INF
		var seen := 0
		for hand in 2:
			var evidence: Dictionary = _trigger_evidence[hand]
			if evidence.high.size() < 3 or evidence.low.size() < 3: continue
			var hand_gap := -INF
			for index in 2:
				var low_max := 0.0; var high_min := 1.0
				for raw in evidence.low: low_max = maxf(low_max, _key_byte(raw, index, offset))
				for raw in evidence.high: high_min = minf(high_min, _key_byte(raw, index, offset))
				hand_gap = maxf(hand_gap, high_min - low_max)
			gap = minf(gap, hand_gap); seen += 1
		if seen > 0 and gap > best_gap: best_gap = gap; best = offset
	if best >= 0 and best_gap >= 0.4:
		_trigger_offset = best
		DiagnosticLog.record("pico_keyboard_trigger", {"offset": best, "gap": snappedf(best_gap, 0.01)})
		_save()

static func _canonical(q: Quaternion) -> Quaternion:
	return -q if q.w < 0.0 else q

static func _yaw(v: Vector3) -> float: return atan2(-v.x, -v.z)

# ---------------------------------------------------------------- fitting

## Rotation deltas must agree up to a yaw between the two spaces: equal angle, equal vertical
## axis component. The yaw comes from the horizontal axis directions.
func _fit() -> Dictionary:
	var pairs := []
	for i in _samples.size():
		for stride in [6, 12, 20, 40]:
			var j: int = i + stride
			if j < _samples.size(): pairs.append([_samples[i], _samples[j]])
	if pairs.is_empty(): return {}
	var cached := not _conventions.is_empty()
	var best := {}
	for quat in ([_conventions.quat] if cached else range(8)):
		var total := 0.0; var count := 0
		var yaw_sum := Vector2.ZERO
		var map := [-1, -1]
		for hand in 2:
			var hand_best := {}
			# A hand not seen moving yet when the conventions were cached is still looked for.
			for index in ([_conventions.map[hand]] if cached and _conventions.map[hand] >= 0 else [0, 1]):
				var score := _rotation_score(pairs, hand, index, quat)
				if score.n > 0 and (hand_best.is_empty() or score.error < hand_best.error):
					hand_best = score; hand_best.index = index
			if hand_best.is_empty(): continue
			map[hand] = hand_best.index
			total += hand_best.error * hand_best.n; count += hand_best.n
			yaw_sum += hand_best.yaw
		if count == 0: continue
		var error := total / count
		if best.is_empty() or error < best.error:
			best = {"quat": quat, "map": map, "error": error, "pairs": count, "yaw": atan2(yaw_sum.y, yaw_sum.x)}
	if best.is_empty() or best.pairs < (2 if cached else 6) or best.error > deg_to_rad(12.0): return {}
	# Position convention: the one whose deltas match ours after the yaw.
	var w := Basis(Vector3.UP, best.yaw)
	var pos_best := -1; var pos_error := INF
	for pos in ([_conventions.pos] if cached else range(4)):
		var error := _position_error(pairs, best.map, pos, w)
		if error < pos_error: pos_error = error; pos_best = pos
	best.pos = pos_best
	best.position_error = pos_error
	if not cached and best.pairs >= 10:
		_conventions = {"quat": best.quat, "pos": best.pos, "map": best.map.duplicate()}
		_save()
	elif cached:
		var changed := false
		for hand in 2:
			if _conventions.map[hand] < 0 and best.map[hand] >= 0: _conventions.map[hand] = best.map[hand]; changed = true
		if changed: _save()
	return best

func _rotation_score(pairs: Array, hand: int, index: int, quat: int) -> Dictionary:
	var error := 0.0; var n := 0; var yaw := Vector2.ZERO
	for pair in pairs:
		var a: Dictionary = pair[0]; var b: Dictionary = pair[1]
		if a.aim[hand] == null or b.aim[hand] == null: continue
		if not _hand_valid(a.pxr, index) or not _hand_valid(b.pxr, index): continue
		var dg := _canonical(Quaternion((b.aim[hand] as Transform3D).basis.orthonormalized()) * Quaternion((a.aim[hand] as Transform3D).basis.orthonormalized()).inverse())
		var angle := dg.get_angle()
		if angle < MIN_PAIR_ANGLE: continue
		var dp := _canonical(_quat(b.pxr, index, quat) * _quat(a.pxr, index, quat).inverse())
		var axis_g := dg.get_axis(); var axis_p := dp.get_axis()
		error += absf(angle - dp.get_angle()) + absf(axis_g.y - axis_p.y) * angle
		var horizontal := Vector2(axis_g.x, axis_g.z).length() * Vector2(axis_p.x, axis_p.z).length()
		var turn := atan2(axis_p.z, axis_p.x) - atan2(axis_g.z, axis_g.x)
		yaw += Vector2(cos(turn), sin(turn)) * horizontal * angle
		n += 1
	return {"error": error / maxi(n, 1), "n": n, "yaw": yaw}

func _position_error(pairs: Array, map: Array, pos: int, w: Basis) -> float:
	var error := 0.0; var n := 0
	for pair in pairs:
		var a: Dictionary = pair[0]; var b: Dictionary = pair[1]
		for hand in 2:
			var index: int = map[hand]
			if index < 0 or a.aim[hand] == null or b.aim[hand] == null: continue
			if not _hand_valid(a.pxr, index) or not _hand_valid(b.pxr, index): continue
			var dg: Vector3 = (b.aim[hand] as Transform3D).origin - (a.aim[hand] as Transform3D).origin
			if dg.length() < 0.05: continue
			var dp := w * (_position(b.pxr, index, pos) - _position(a.pxr, index, pos))
			error += (dg - dp).length() / dg.length(); n += 1
	return error / n if n > 0 else INF

# ---------------------------------------------------------------- keyboard session

func _on_session_event(event: String) -> void:
	_focused = event == "session_focussed"
	if event == "session_focussed":
		if not _session.is_empty(): _end("focus")
		return
	if not _session.is_empty() or not menu or not menu.has_method("system_keyboard_editing"): return
	if not _checked or not menu.system_keyboard_editing(): return
	_begin()

func _begin() -> void:
	var reference := {}
	for index in range(_samples.size() - 1, -1, -1):
		if _clock - float(_samples[index].t) > 1.0: break
		reference = _samples[index]; break
	var head: Transform3D = reference.head if not reference.is_empty() else XRServer.get_hmd_transform()
	var forward := -head.basis.z; forward.y = 0.0
	var yaw := atan2(-forward.x, -forward.z) if forward.length() > 0.1 else 0.0
	var yaw_basis := Basis(Vector3.UP, yaw)
	var boards := []
	for board in BOARDS:
		boards.append({"name": board.name, "plane": Transform3D(yaw_basis * Basis(Vector3.RIGHT, KEYBOARD_TILT), head.origin + yaw_basis * board.offset),
			"shift": Vector2.ZERO, "points": [], "alive": true})
	var fit := _fit() if _supported and not reference.is_empty() else {}
	_session = {"started": _clock, "boards": boards, "plane": boards[0].plane, "fit": fit, "reference": reference,
		"head": {"yaw_deg": snappedf(rad_to_deg(yaw), 0.1), "y": snappedf(head.origin.y, 0.01),
			"pitch_deg": snappedf(rad_to_deg(asin(clampf((-head.basis.z).normalized().y, -1.0, 1.0))), 0.1)},
		"armed": [false, false], "down": [{}, {}], "pending": {}, "auto": not fit.is_empty() and _trigger_offset >= 0,
		"presses": [], "result": "", "status_seen": {}, "activity": _activity()}
	_place_hint()

func _activity() -> int:
	return int(platform.ime_activity()) if PlatformMethods.supports(platform, "ime_activity") else 0

func _follow() -> void:
	var pxr: PackedByteArray = platform.pico_controller_sample()
	var status := _status(pxr)
	_session.status_seen[status] = int(_session.status_seen.get(status, 0)) + 1
	_place_hint()
	if not _session.auto or status != 2: return
	var fit: Dictionary = _session.fit
	var since := _clock - float(_session.started)
	for hand in 2:
		var index: int = fit.map[hand]
		var ref: Dictionary = _session.reference
		if index < 0 or ref.aim[hand] == null or not _hand_valid(pxr, index) or not _hand_valid(ref.pxr, index): continue
		var value := _trigger(pxr, index)
		if value < 0.0: continue
		if not _session.armed[hand]:
			if value <= PRESS_OFF: _session.armed[hand] = true
			continue
		var down: Dictionary = _session.down[hand]
		if down.is_empty() and value > PRESS_ON and since >= START_COOLDOWN:
			var hit := _hit(pxr, hand, index)
			# Clicking outside again while the last outside click settles keeps it going; a press on
			# the keyboard decides it now.
			var pending: Dictionary = _session.pending
			if not pending.is_empty() and (hit.inside or pending.press.press.get("inside", false)): _settle(false)
			if _session.is_empty() or not _session.auto: return
			_session.down[hand] = {"t": _clock, "hit": hit, "activity": _activity()}
		elif not down.is_empty() and value <= PRESS_OFF:
			_session.down[hand] = {}
			_release(down, _hit(pxr, hand, index), hand)
	if not _session.pending.is_empty() and _clock >= float(_session.pending.at): _settle(true)

## Decides a released click: typing after it means it landed on the keyboard, which then moves
## our idea of where the keyboard is; an outside click with no typing closes the keyboard once
## the settle time has passed (another press first only cancels it).
func _settle(waited: bool) -> void:
	var pending: Dictionary = _session.pending
	_session.pending = {}
	var press: Dictionary = pending.press
	var outside: bool = not press.press.get("inside", false)
	if _activity() != int(pending.activity):
		press.action = "typed" if outside else "key"
		_learn(pending.points)
		if not _session.boards.any(func(board): return board.alive):
			_session.auto = false
			_session.result = "geometry_suspect"
	elif outside and waited:
		press.action = "dismiss"
		_dismiss()
	elif outside:
		press.action = "cancelled"

## Slides each placement the least it takes to hold every point that typed, leaning towards
## their mean as they add up; a placement that cannot hold them is dropped.
func _learn(points: Array) -> void:
	for i in _session.boards.size():
		var board: Dictionary = _session.boards[i]
		if not board.alive: continue
		if i >= points.size() or points[i] == null: board.alive = false; continue
		board.points.append(points[i])
		var low := Vector2(INF, INF); var high := -low; var mean := Vector2.ZERO
		for point: Vector2 in board.points:
			low = low.min(point); high = high.max(point); mean += point
		mean /= board.points.size()
		var edge := KEYBOARD_HALF - Vector2(0.01, 0.01)
		var from: Vector2 = (high - edge).max(-MAX_SHIFT)
		var to: Vector2 = (low + edge).min(MAX_SHIFT)
		if from.x > to.x or from.y > to.y: board.alive = false; continue
		var lean: Vector2 = mean * (board.points.size() / (board.points.size() + 3.0))
		board.shift = lean.clamp(from, to)

## Ray hits on each placement in keyboard units (x right, y up the keyboard, before its shift);
## inside when any live placement holds it. x and y are for the near one, for the log.
func _hit(pxr: PackedByteArray, hand: int, index: int) -> Dictionary:
	var fit: Dictionary = _session.fit
	var ref: Dictionary = _session.reference
	var aim: Transform3D = ref.aim[hand]
	var w := Basis(Vector3.UP, float(fit.yaw))
	var delta := Basis(_quat(pxr, index, fit.quat) * _quat(ref.pxr, index, fit.quat).inverse())
	var direction := (w * delta * w.inverse() * aim.basis * Vector3.FORWARD).normalized()
	var origin := aim.origin + w * (_position(pxr, index, fit.pos) - _position(ref.pxr, index, fit.pos))
	var points := []
	var within := []
	var inside := false
	for board in _session.boards:
		var point: Variant = _on_plane(board.plane, origin, direction)
		points.append(point)
		var held := false
		if point != null and board.alive:
			var local: Vector2 = point - board.shift
			held = absf(local.x) <= KEYBOARD_HALF.x + MARGIN_SIDE and local.y <= KEYBOARD_HALF.y + MARGIN_TOP and local.y >= -KEYBOARD_HALF.y - MARGIN_BOTTOM
		within.append(held)
		inside = inside or held
	var hit := {"inside": inside, "in": within, "points": points}
	if points[0] == null: hit.miss = true
	else: hit.x = snappedf(points[0].x, 0.01); hit.y = snappedf(points[0].y, 0.01)
	if points.size() > 1 and points[1] != null: hit.far = [snappedf(points[1].x, 0.01), snappedf(points[1].y, 0.01)]
	return hit

static func _on_plane(plane: Transform3D, origin: Vector3, direction: Vector3) -> Variant:
	var normal := plane.basis.z
	var facing := direction.dot(normal)
	if facing > -0.05: return null
	var distance := (plane.origin - origin).dot(normal) / facing
	if distance < 0.0: return null
	var local := plane.affine_inverse() * (origin + direction * distance)
	return Vector2(local.x, local.y)

func _release(down: Dictionary, hit: Dictionary, hand: int) -> void:
	var held := _clock - float(down.t)
	var start: Dictionary = down.hit.duplicate()
	var points: Array = start.get("points", [])
	start.erase("points")
	var end := hit.duplicate()
	var end_points: Array = end.get("points", [])
	end.erase("points")
	var press := {"hand": hand, "held": snappedf(held, 0.01), "press": start, "release": end, "action": ""}
	if _session.presses.size() < 40: _session.presses.append(press)
	if start.get("inside", false):
		# A drag that starts on XRShell's grab bar below the keyboard moves it, and our idea of
		# where it is goes stale. Held keys (backspace) wobble a few centimetres: not a move.
		if held >= DRAG_SECONDS and _grabbed(points, end_points):
			press.action = "moved"
			_session.auto = false
			_session.result = "keyboard_moved"
			return
	elif hit.get("inside", false): return
	if held > CLICK_SECONDS: return
	_session.pending = {"at": _clock + SETTLE_SECONDS, "activity": down.activity, "press": press, "points": points}

func _grabbed(from: Array, to: Array) -> bool:
	for i in _session.boards.size():
		var board: Dictionary = _session.boards[i]
		if not board.alive or i >= from.size() or i >= to.size() or from[i] == null or to[i] == null: continue
		var start: Vector2 = from[i] - board.shift
		if absf(start.x) <= GRAB_HALF_WIDTH and start.y <= -KEYBOARD_HALF.y + 0.02 and start.y >= -KEYBOARD_HALF.y - MARGIN_BOTTOM 				and (to[i] - from[i]).length() >= GRAB_MOVE: return true
	return false

func _dismiss() -> void:
	var closed: String = menu.dismiss_system_keyboard() if menu.has_method("dismiss_system_keyboard") else ""
	if PlatformMethods.supports(platform, "hide_system_keyboard"): platform.hide_system_keyboard()
	_end("outside_click:" + (closed if not closed.is_empty() else "ime"))

func _end(reason: String) -> void:
	var fit: Dictionary = _session.fit
	var details := {"reason": reason, "result": _session.result, "seconds": snappedf(_clock - float(_session.started), 0.1),
		"auto": not fit.is_empty() and _trigger_offset >= 0, "trigger_offset": _trigger_offset, "status": _session.status_seen, "presses": _session.presses,
		"typed": _activity() - int(_session.activity), "samples": _samples.size(), "head": _session.head,
		"boards": _session.boards.map(func(board): return {"name": board.name, "alive": board.alive, "typed": board.points.size(),
			"shift": [snappedf(board.shift.x, 0.01), snappedf(board.shift.y, 0.01)]})}
	if not fit.is_empty():
		details.fit = {"quat": fit.quat, "pos": fit.pos, "map": fit.map, "pairs": fit.pairs,
			"error_deg": snappedf(rad_to_deg(fit.error), 0.1), "yaw_deg": snappedf(rad_to_deg(fit.yaw), 0.1),
			"position_error": snappedf(fit.position_error, 0.01) if is_finite(fit.position_error) else -1.0}
	DiagnosticLog.record("pico_keyboard", details)
	_session = {}
	if _hint: _hint.visible = false

func _place_hint() -> void:
	if _hint == null: return
	var camera := get_viewport().get_camera_3d() if is_inside_tree() else null
	var origin := camera.get_parent() as Node3D if camera else null
	if origin == null: _hint.visible = false; return
	var base := origin.global_transform * XRServer.get_reference_frame()
	# Upright, a little above the top edge of the highest placement still in play: anything above
	# the edge is seen past the keyboard, which XRShell draws over our frame.
	var boards: Array = _session.boards.filter(func(board): return board.alive)
	if boards.is_empty(): boards = _session.boards
	var top := Vector3(0.0, -INF, 0.0)
	for board in boards:
		var plane: Transform3D = board.plane
		var edge: Vector3 = plane * Vector3(board.shift.x, board.shift.y + KEYBOARD_HALF.y, 0.0)
		if edge.y > top.y: top = edge
	var yaw_basis := Basis(Vector3.UP, deg_to_rad(float(_session.head.yaw_deg)))
	_hint.global_transform = base * Transform3D(yaw_basis, top + Vector3.UP * 0.08)
	var auto: bool = _session.auto and int(_session.status_seen.get(2, 0)) > 0
	_hint.text = I18n.t("Click outside the keyboard or press B to close it") if auto else I18n.t("Press B to close the keyboard")
	_hint.visible = true
