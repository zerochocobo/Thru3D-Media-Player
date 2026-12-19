extends RefCounted
## Bounded hand-gesture evidence for exported logs. A PICO log said hands were hard to use
## and could not show whether pinches went unrecognized, landed beside a control, slid into a drag or
## lost tracking. A "hand_gesture" event for each pinch that went wrong (pressed beside a control, slid
## off it, lost tracking, kept by the hand lock, pressed again within 300 ms of a release), each near miss of the joint recognizer and each pinch
## held while it was not armed; clean pinches are only counted, in a "hand_gesture_window" every 30 s, so
## the exported tail of 1500 events keeps its playback evidence. Menu labels, booleans, ratios and angles
## only: never what a ray points at.
const Log := preload("res://scripts/diagnostic_log.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Pointer := preload("res://scripts/hand_pointer.gd")
const HANDS := ["left_hand", "right_hand"]
## A joint ratio under ATTEMPT_RATIO while armed reads as an attempt to pinch. It ends above END_RATIO.
const ATTEMPT_RATIO := 0.4
const END_RATIO := 0.45
## A press this soon after a release is more likely a pinch that flickered open than a second click.
const REPRESS_MS := 300
const RECENT_LIMIT := 24
const EVENTS_PER_MINUTE := 20
const SUMMARY_MS := 30000
const COUNTERS := ["pinches", "released", "clean", "lost", "source_changed", "near_misses", "unarmed", "ray_lost",
	"off_target_presses", "slid_off", "represses", "lock_consumed", "runtime_pinches", "absorbed",
	"aim_native", "aim_near_head", "aim_unavailable", "aim_joints", "aim_held"]

var recent: Array[Dictionary] = []
var totals := {}
var suppressed := 0
var _hands := {}
var _pending: Array[Dictionary] = []
var _window_ms := -1
var _window_count := 0
var _summary_ms := -1
var _summarized := {}

static func enabled() -> bool:
	return Privacy.mode == Privacy.ALL

func clear() -> void:
	recent.clear(); totals.clear(); _hands.clear(); _pending.clear()
	suppressed = 0; _window_ms = -1; _window_count = 0; _summary_ms = -1; _summarized.clear()

## Once per XR frame and hand, right after HandPointer.update. pointer is that HandPointer; probe(hand, ray)
## returns the routing context with on_menu, hit_enabled and an internal "_hit" (compared, never logged).
func observe(now: int, hand: String, sample: Dictionary, event: Dictionary, pointer: RefCounted, probe: Callable) -> void:
	if not enabled(): clear(); return
	if hand not in HANDS: return
	var state: Dictionary = _hands.get(hand, {})
	if state.is_empty():
		state = {"tracked": false, "open": false, "attempt": {}, "unarmed": {}, "gesture": {}, "released_ms": -1}
		_hands[hand] = state
	var tracked: bool = pointer.ray != null
	if sample.has("space_aim"):
		# Once per hand and reason, then just counts. No positions or gaze data.
		var kind := "aim_" + str(sample.space_aim)
		if not state.has(kind):
			state[kind] = true
			Log.record("space_hand_aim", {"hand": hand, "source": sample.space_aim})
		_count(kind)
	var hand_source: bool = pointer.source == "hand"
	# Losing the hand turns the pointer's source to "none" in the same update.
	if state.tracked and not (tracked and hand_source): _count("ray_lost")
	state.tracked = tracked and hand_source
	var ratio := float(sample.get("ratio", sample.get("joint_ratio", INF)))
	var joints: bool = hand_source and pointer.provider == "joints"
	var gesture: Dictionary = state.gesture
	if not gesture.is_empty():
		if is_finite(ratio): gesture.min_ratio = minf(float(gesture.get("min_ratio", INF)), ratio)
		if sample.get("pinch_value") is float and gesture.has("press_value"):
			gesture.min_value = snappedf(minf(float(gesture.get("min_value", 1.0)), sample.pinch_value), 0.01)
		if tracked: gesture.max_travel = maxf(float(gesture.max_travel), _angle(gesture._direction, pointer.ray[1]))
		if event.get("released", false):
			_finish(now, hand, gesture, "released", pointer, probe)
			state.gesture = {}
			state.released_ms = now
		elif event.get("cancelled", false):
			_finish(now, hand, gesture, "lost" if not tracked else "source_changed", pointer, probe)
			state.gesture = {}
			state.released_ms = -1
	if joints: _watch_joints(now, hand, state, ratio, tracked, pointer, event)
	else:
		if not state.attempt.is_empty(): _near_miss(now, hand, state.attempt, "lost")
		state.attempt = {}
		state.open = false
		_end_unarmed(now, hand, state)
	if event.get("pressed", false) and hand_source and tracked:
		var attempt: Dictionary = state.attempt
		var context: Dictionary = probe.call(hand, pointer.ray) if probe.is_valid() else {}
		gesture = {"kind": "pinch", "hand": hand, "provider": pointer.provider, "_start": now,
			"_direction": pointer.ray[1], "max_travel": 0.0,
			"press_ratio": _ratio(ratio), "min_ratio": float(attempt.get("min_ratio", ratio)),
			"close_ms": now - int(attempt.get("start_ms", now)), "press": _public(context), "_hit": context.get("_hit")}
		# The runtime's pinch_ext/value on PICO (hand_pointer.gd runtime_value_pinch).
		if sample.get("pinch_value") is float: gesture["press_value"] = snappedf(sample.pinch_value, 0.01)
		if not context.get("on_menu", false) and not str(context.get("menu", "")).is_empty(): _count("off_target_presses")
		if int(state.released_ms) >= 0 and now - int(state.released_ms) <= REPRESS_MS:
			gesture["repress_ms"] = now - int(state.released_ms)
			_count("represses")
		state.gesture = gesture
		state.attempt = {}
		_count("pinches")
		# The runtime's own select (hand trial on PICO, hand aim on Quest) rather than the joint ratio.
		if pointer.provider != "joints": _count("runtime_pinches")
		_pending.append({"hand": hand, "edge": "press", "gesture": gesture})

## After the frame's hand inputs were routed. delivered is what reached routing after the hand lock;
## probe gives the context the press or release left behind.
func dispatched(now: int, delivered: Dictionary, probe: Callable) -> void:
	if not enabled(): clear(); return
	_summarize(now)
	if _pending.is_empty(): return
	for item in _pending:
		var gesture: Dictionary = item.gesture
		var edge := str(item.edge)
		var input: Dictionary = delivered.get(item.hand, {})
		var reached: bool = edge == "cancel" or input.get("pressed" if edge == "press" else "released", false)
		if edge != "cancel":
			gesture[edge + "_delivered"] = reached
			if not reached and edge == "press": _count("lock_consumed")
		var after: Dictionary = probe.call(item.hand, null) if probe.is_valid() else {}
		gesture[edge + "_after"] = {"menu": after.get("menu", ""), "picture_capture": after.get("picture_capture", false)}
		if edge != "press": _emit(now, gesture)
	_pending.clear()

func _watch_joints(now: int, hand: String, state: Dictionary, ratio: float, tracked: bool, pointer: RefCounted, event: Dictionary) -> void:
	# Reacquired while pinching: the recognizer waits for the hand to open first (hand_pointer.gd).
	var unarmed: Dictionary = state.unarmed
	if tracked and not pointer.armed and is_finite(ratio) and ratio <= Pointer.PRESS_RATIO:
		if unarmed.is_empty(): state.unarmed = {"start_ms": now, "min_ratio": ratio}
		else: unarmed.min_ratio = minf(float(unarmed.min_ratio), ratio)
	elif not unarmed.is_empty() and (not tracked or pointer.armed or (is_finite(ratio) and ratio > Pointer.RELEASE_RATIO)):
		_end_unarmed(now, hand, state)
	# A re-close right after a release that the recognizer held back as the same pinch.
	if pointer.absorbing and not state.get("absorbing", false): _count("absorbed")
	state.absorbing = pointer.absorbing
	var attempt: Dictionary = state.attempt
	if pointer.absorbing and not attempt.is_empty(): attempt.absorbed = true
	# Only a hand seen open starts an attempt: the slack after a release is not a new pinch.
	if not tracked or event.get("pressed", false): state.open = false
	elif is_finite(ratio) and ratio > END_RATIO: state.open = true
	if event.get("cancelled", false) and not attempt.is_empty():
		_near_miss(now, hand, attempt, "lost")
		state.attempt = {}
		return
	if not tracked or not pointer.armed or pointer.down or not state.gesture.is_empty() or event.get("pressed", false):
		if not tracked and not attempt.is_empty():
			_near_miss(now, hand, attempt, "lost")
			state.attempt = {}
		return
	# Brief joint dropouts are held by the recognizer; the attempt simply waits for the next ratio.
	if not is_finite(ratio): return
	if attempt.is_empty():
		if ratio < ATTEMPT_RATIO and state.open:
			state.open = false
			state.attempt = {"start_ms": now, "min_ratio": ratio, "closed_samples": int(ratio <= Pointer.PRESS_RATIO)}
		return
	attempt.min_ratio = minf(float(attempt.min_ratio), ratio)
	if ratio <= Pointer.PRESS_RATIO: attempt.closed_samples = int(attempt.closed_samples) + 1
	if ratio > END_RATIO:
		_near_miss(now, hand, attempt, "opened")
		state.attempt = {}

func _near_miss(now: int, hand: String, attempt: Dictionary, ended: String) -> void:
	var absorbed: bool = attempt.get("absorbed", false)
	if not absorbed: _count("near_misses")
	_emit(now, {"kind": "absorbed" if absorbed else "near_miss", "hand": hand, "provider": "joints", "min_ratio": _ratio(float(attempt.min_ratio)),
		"closed_samples": int(attempt.closed_samples), "ms": now - int(attempt.start_ms), "ended": ended})

func _end_unarmed(now: int, hand: String, state: Dictionary) -> void:
	var unarmed: Dictionary = state.unarmed
	if unarmed.is_empty(): return
	state.unarmed = {}
	_count("unarmed")
	_emit(now, {"kind": "unarmed", "hand": hand, "provider": "joints", "min_ratio": _ratio(float(unarmed.min_ratio)),
		"ms": now - int(unarmed.start_ms)})

func _finish(now: int, hand: String, gesture: Dictionary, outcome: String, pointer: RefCounted, probe: Callable) -> void:
	_count(outcome)
	gesture.outcome = outcome
	gesture.ms = now - int(gesture._start)
	if pointer.ray != null:
		gesture.travel = _round(_angle(gesture._direction, pointer.ray[1]))
		var context: Dictionary = probe.call(hand, pointer.ray) if probe.is_valid() else {}
		gesture.release_on_menu = context.get("on_menu", false)
		gesture.same_target = gesture.get("_hit") != null and context.get("_hit") == gesture.get("_hit")
		if gesture.press.get("on_menu", false) and not gesture.same_target: _count("slid_off")
	gesture.max_travel = _round(float(gesture.max_travel))
	_pending.append({"hand": hand, "edge": "release" if outcome == "released" else "cancel", "gesture": gesture})

func _emit(now: int, gesture: Dictionary) -> void:
	var event := {}
	for key in gesture:
		if not str(key).begins_with("_"): event[key] = gesture[key]
	if event.get("min_ratio") is float: event.min_ratio = _ratio(event.min_ratio)
	recent.append(event)
	if recent.size() > RECENT_LIMIT: recent.pop_front()
	if not _problem(event):
		_count("clean"); return
	if _window_ms < 0 or now - _window_ms >= 60000 or now < _window_ms:
		_window_ms = now; _window_count = 0
	if _window_count >= EVENTS_PER_MINUTE:
		suppressed += 1; return
	_window_count += 1
	Log.record("hand_gesture", event)

static func _problem(event: Dictionary) -> bool:
	if event.get("kind") != "pinch" or event.get("outcome") != "released" or event.get("press_delivered", true) == false: return true
	if event.has("repress_ms"): return true
	var press: Dictionary = event.get("press", {})
	if press.get("hand_lock", false): return true
	if not str(press.get("menu", "")).is_empty() and not press.get("on_menu", false): return true
	return press.get("on_menu", false) and not event.get("same_target", false)

## Counts since the last window, while anything happened: how many pinches were clean among the rest.
func _summarize(now: int) -> void:
	if _summary_ms < 0 or now < _summary_ms: _summary_ms = now; return
	if now - _summary_ms < SUMMARY_MS: return
	var counts := {}
	for key in COUNTERS:
		var step := int(totals.get(key, 0)) - int(_summarized.get(key, 0))
		if step > 0: counts[key] = step
	if not counts.is_empty():
		Log.record("hand_gesture_window", {"window_ms": now - _summary_ms, "counts": counts, "rate_limited": suppressed})
	_summarized = totals.duplicate()
	_summary_ms = now

func _count(key: String) -> void:
	totals[key] = int(totals.get(key, 0)) + 1

static func _public(context: Dictionary) -> Dictionary:
	var result := {}
	for key in context:
		if not str(key).begins_with("_"): result[key] = context[key]
	return result

static func _angle(a: Vector3, b: Vector3) -> float:
	if not a.is_finite() or not b.is_finite() or a.length_squared() < 0.000001 or b.length_squared() < 0.000001: return 0.0
	return rad_to_deg(a.normalized().angle_to(b.normalized()))

static func _round(value: float) -> float:
	return snappedf(value, 0.1) if is_finite(value) else -1.0

static func _ratio(value: float) -> Variant:
	return snappedf(value, 0.01) if is_finite(value) else null

func snapshot() -> Dictionary:
	if not enabled():
		clear()
		return {"recording": false, "reason": "privacy"}
	var counts := {}
	for key in COUNTERS: counts[key] = int(totals.get(key, 0))
	return {"recording": true, "totals": counts, "rate_limited": suppressed, "recent": recent.duplicate(true)}
