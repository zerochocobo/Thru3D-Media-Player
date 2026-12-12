extends RefCounted
## Gaze and pinch on PICO OS 6 (Space Pro): the eyes point, a pinch with a hand anywhere selects, and
## a held pinch drags by the hand's travel, not the eyes'. Space Pro's system works this way; an
## OpenXR app has to build it itself (docs/PICO_EYE_GAZE_RESEARCH_20261203_CN.md).
##
## Always on there: the native wrapper requests XR_EXT_eye_gaze_interaction on PICO OS 6
## (layer_extensions.cpp) and the eye tracking permission is asked at start. Only optical hands use
## the eyes; controllers keep their own rays. Without a gaze pose (permission refused, eyes not
## calibrated) the hands keep their own rays too. Once the eyes were seen they never do: a blink or a lost
## frame keeps the last gaze ray for GAZE_HOLD, and a hand without gaze has no pointer, so there is
## never a hand beam in this mode (log KDEABEGK: gaze in 45% of the first minute). A hand the runtime
## tracks without joints (low in the lap) is aimed by the eyes too: KDEABEGK's recording shows such a
## hand on the runtime's aim, which starts at the eye, drawn as a beam with its mark in front of the eye.
## PICO decides the pinch: the runtime's click (XR_EXT_hand_interaction, requested with the gaze; the
## trigger_click action, with the runtime's own thresholds) is what its system selects with, so a
## pinch here is the same as everywhere else on the headset. In KDEABEGK that click opened and closed
## for each of eight quick pinches, while the second test build, which read the pinch value with
## 4 Ultra's thresholds (release at 0.25), held them as one 7.4 s press. The joints only give the drag
## its hand travel, and decide the pinch only where the runtime gives no click.
## The log tells the whole run: start, permission, first gaze, and a summary every minute.
##
## The eyes can be set aside (Settings > Controls > Gestures, `choose`), and the choice is kept for
## later starts once a hand has selected with it (`start`'s `aside`). Nothing restarts: the gaze is simply not read, and a hand points by itself
## with its own joint ray (hand_pointer.gd, what 0.18.10 pointed with on this headset) and PICO's
## click. The runtime's own hand aim is not used for that: KDEABEGK's recording shows it leaving the
## eye. Whether a raised hand then points well enough on a Space Pro is not known, and its user may
## have no controller, so setting the eyes aside has to be confirmed by selecting something with a
## hand: HAND_GUARD_SECONDS without that and the eyes point again.
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const Pointer := preload("res://scripts/hand_pointer.gd")
const TRACKER := "/user/eyes_ext"
const PERMISSION := "com.picovr.permission.EYE_TRACKING"
## A dragged target moves DRAG_GAIN times the hand's travel past DRAG_HOLD, measured at DRAG_DISTANCE:
## 10 cm of hand is about 6 degrees, so a seek bar or list can be crossed without moving far.
const DRAG_DISTANCE := 1.4
const DRAG_GAIN := 2.0
## Closing the fingers carries the pinch point a centimetre or two. Within DRAG_HOLD of where the pinch
## closed the ray stays where the eyes were, so a casual pinch is a click, not a 2.5 cm list drag
## (log DEDXMST3: 27 of 59 pinches slid off their row before release).
const DRAG_HOLD := 0.03
const SUMMARY_SECONDS := 60.0
const GAZE_HOLD := 1.0
## The eyes never rest still: a fixation shakes about a degree (the trackers' noise and the eyes' own
## tremor), and the dot drawn at the gaze shows it as a dot hopping around a small patch. PICO's system
## draws no dot, so its jitter goes unseen there. The ray is smoothed in the head's frame, so a head
## turn moves it at once: while it stays within FOLLOW_FROM degrees of the smoothed ray it eases over
## SMOOTH_SECONDS; from there to FOLLOW_AT it follows faster, and a jump past FOLLOW_AT (a glance to
## another button) is taken whole, once it proves to be one (JUMP_SECONDS).
const SMOOTH_SECONDS := 0.12
## On a menu button (ray_menu.gd's snapping says so) the eyes need no precision, so within FOLLOW_FROM
## the dot eases slower and stops floating about the button; past it, a glance away, as ever.
const BUTTON_SMOOTH_SECONDS := 0.3
const FOLLOW_FROM := 1.5
const FOLLOW_AT := 6.0
## One Space Pro's eye tracker gives a stray sample four times a second, some 2 to 19 degrees off and back
## (recording of 2026-12-08: only with an opaque background, never over passthrough), and the dot and the
## hovered button flashed with it. While a tracker does that, a gaze that jumps off the resting ray by
## more than FOLLOW_FROM is followed only after staying away for JUMP_SECONDS: until then the ray is
## given the sample before the jump, origin and direction, and a real glance arrives 42 ms later.
## Easing a sixth of a degree towards each stray frame and passing its origin on still showed
## (that user's recording of 0.19.12): the dot twitched a few millimetres four times a second, and at
## times stepped 3 cm sideways for a frame with the direction held.
## That wait is a cost to every small glance, so it is paid only where strays are seen. A stray is a
## sample STRAY_DEGREES or more from the one before it with the gaze back there within JUMP_SECONDS,
## which no eye does; STRAY_COUNT of them within STRAY_SPAN turn the wait on, and it stays on for
## STRAY_MEMORY after the last. A tracker without strays is smoothed exactly as before this existed.
## Only a jump from rest is waited on. A gaze drifting off the ray (the head turning past what the eyes
## hold) or still catching up with a move is followed as ever: with the wait re-armed on every catch-up,
## a head turning at 60 to 130 degrees a second had the ray fall 6 degrees behind and snap back 15 times
## a second.
## While the tracker strays, one more jump is waited on: STRAY_DEGREES or more off a gaze that held
## still the frame before, while the ray is still catching up with it (the tenth of a second after
## every glance, where four strays in ten went through). One such wait per move: a jump that proves
## to be the eyes moving on is not waited on again until the ray rests.
const JUMP_SECONDS := 0.05
const STRAY_DEGREES := 3.0
const STRAY_COUNT := 3
const STRAY_SPAN := 2.0
const STRAY_MEMORY := 10.0
## For the log: a jump followed as a move that is back where it left within this long of leaving
## was a stray longer than JUMP_SECONDS.
const LATE_SECONDS := 0.15
## For the log: a stray whose origin is this far (metres) from the one before it.
const ORIGIN_STRAY := 0.01
## For the log: frame-to-frame turns under this many degrees count as the eyes resting.
const JITTER_LIMIT := 3.0
## A held pinch that turned the ray more than this counts as a drag in the summary.
const DRAG_LOG_DEGREES := 2.0
## A pinch is aimed where the eyes were when it began, not where they are when PICO's click arrives.
## The click comes after the fingers have closed and the runtime has judged them, and by then the
## eyes have often moved on to the next thing (a Space Pro user's advice of 2026-12-11: the app takes
## the gaze at the moment of the click, so it selects what the eyes have just moved to). The ray is kept
## for GAZE_HISTORY; on the click the gaze at the pinch's onset is taken: the last frame the joints
## showed the fingers apart (ONSET_RATIO), or PRESS_LATENCY back without joints, never more than
## PRESS_LOOKBACK. If the eyes were mid-move then, the first frame they settled after it
## (SETTLE_SECONDS). Within
## FOLLOW_FROM of the gaze now nothing changes, so a steady pinch is aimed exactly as before.
## The onset, the latency and the shift are logged each minute, to set these from Space Pro logs.
const GAZE_HISTORY := 0.4
const PRESS_LOOKBACK := 0.3
const PRESS_LATENCY := 0.1
const ONSET_RATIO := 0.45
## The eyes have settled on a place when the ray was already there this long before.
const SETTLE_SECONDS := 0.04
## The plugin's gaze_pinch_state() & 3; bit 4 says the runtime's hand interaction is on too.
enum {OFF, UNAVAILABLE, ON}
const SYSTEM_PINCH := 4
var state := OFF
## This run has the runtime's hand interaction, so the runtime's click decides the pinch.
var system_pinch := false
## For the log only: a runtime click while the joints show fingers further apart than this (a hand at
## rest; hand_gesture_diagnostics.gd counts attempts from 0.4) counts as a click with open fingers.
const SYSTEM_JOINT_LIMIT := 0.4
var confirmed := false
## The eyes are set aside for the rest of this run.
var paused := false
const HAND_GUARD_SECONDS := 20.0
## While paused: the focused seconds since, and whether a hand has selected something.
var _guard := 0.0
var _hand_confirmed := false
var _plugin: Object
## Hand -> {origin, direction, point}: the gaze ray and pinch point when the pinch closed.
var _locks := {}
## Hand -> whether its ray came from the eyes this frame.
var _driving := {}
var _elapsed := 0.0
var _gaze_reported := false
var _no_gaze_reported := false
## This frame's gaze ray, or null. Unlike a pinching hand's ray it never stays where the pinch closed.
var ray: Variant = null
var _last_gaze: Variant = null
## Seconds since the eyes last gave a ray, while they have given one before.
var _gaze_gap := 0.0
## The smoothed gaze direction in the head's frame, and this frame's raw one, or null.
var _smooth_local: Variant = null
var _raw_local: Variant = null
## The gaze's last sample before it jumped away, or null; then the seconds, frames and furthest degrees
## it has been away from there (JUMP_SECONDS).
var _left: Variant = null
var _left_origin := Vector3.ZERO
var _away := 0.0
var _away_origin := 0.0
var _away_frames := 0
var _away_degrees := 0.0
## Seconds the gaze has rested by the ray; a jump is watched only from JUMP_SECONDS of rest.
var _rest := JUMP_SECONDS
## The last sample's origin and its turn from the one before (degrees; INF without one).
var _raw_origin := Vector3.ZERO
var _turn := INF
## A jump off a gaze the ray was still catching up with was waited on and proved to be a move.
var _chased := false
## Where a jump followed as a move left from, and the seconds since it left.
var _late: Variant = null
var _late_age := 0.0
## When (_elapsed) the last strays came, and the seconds the wait for them stays on.
var _strays: Array[float] = []
var _filter := 0.0
## The current minute.
var _minute := {}
## [elapsed, ray] of the last GAZE_HISTORY, oldest first (PRESS_LOOKBACK).
var _history: Array = []
## Per hand: the runtime's click last frame, and when the joints last showed the fingers apart.
var _clicked := {}
var _apart_at := {}

## `aside`: the eyes were set aside in an earlier run and a hand selected then (main.gd saves that), so
## this run starts with the hands pointing and waits for nothing.
func start(plugin: Object, pico: bool, aside := false) -> void:
	if not (pico and PlatformMethods.supports(plugin, "gaze_pinch_state")): return
	_plugin = plugin
	var reported := int(plugin.gaze_pinch_state())
	state = clampi(reported & 3, OFF, ON)
	if state == OFF: return
	system_pinch = reported & SYSTEM_PINCH != 0
	_minute = _fresh_minute()
	var granted := _granted()
	Log.record("gaze_pinch", {"phase": "start", "enabled": state == ON, "system_pinch": system_pinch, "permission": granted})
	if aside and state == ON:
		paused = true
		_hand_confirmed = true
		Log.record("gaze_pinch", {"phase": "paused", "reason": "saved", "ms": 0})
	if granted: return
	var tree := Engine.get_main_loop() as SceneTree
	if tree: tree.on_request_permissions_result.connect(_permission_result)
	var answered := OS.request_permission(PERMISSION)
	Log.record("gaze_pinch", {"phase": "permission_asked", "granted_now": answered})

func _permission_result(permission: String, granted: bool) -> void:
	if permission == PERMISSION: Log.record("gaze_pinch", {"phase": "permission", "granted": granted, "ms": int(_elapsed * 1000.0)})

static func _granted() -> bool: return PERMISSION in OS.get_granted_permissions()

func enabled() -> bool: return state != OFF

## Whether a hand that points by itself reads PICO's pinch value with our 0.8 / 0.25 thresholds
## (hand_pointer.gd runtime_value_pinch, for the 4 Ultra's flickering click, TW55YY5H). Not where
## gaze is on: there the hands click with PICO's own trigger_click even before the eyes are seen
## or after eye tracking was refused, as gaze pinches do. KDEABEGK: on Space Pro the click opened
## and closed right for 8 quick pinches the value's 0.25 release merged into one long press.
func runtime_value_pinch(pico: bool) -> bool: return pico and not enabled()

func active() -> bool: return state == ON and not paused

## The settings page has a switch wherever the eyes can point in this run.
func offered() -> bool: return state == ON

## A pinch this hand holds: its ray turns with the hand, not the eyes.
func pinching(hand: String) -> bool: return _locks.has(hand)

## Sets the eyes aside, or takes them back. True when that changed anything.
func choose(on: bool, reason := "user") -> bool:
	if state != ON or paused != on: return false
	if not _minute.is_empty() and _minute.frames > 0: _flush()
	paused = not on
	_guard = 0.0
	_hand_confirmed = false
	_locks.clear()
	_driving.clear()
	ray = null
	_last_gaze = null
	_gaze_gap = 0.0
	_smooth_local = null
	_raw_local = null
	_back()
	_rest = JUMP_SECONDS
	_history.clear()
	_clicked.clear()
	_apart_at.clear()
	Log.record("gaze_pinch", {"phase": "paused" if paused else "resumed", "reason": reason, "ms": int(_elapsed * 1000.0)})
	return true

## Setting the eyes aside waits for a hand (or controller) to select something.
func awaiting_hand() -> bool: return paused and not _hand_confirmed

## Seconds left to select with a hand before the eyes point again.
func guard_left() -> int: return ceili(maxf(HAND_GUARD_SECONDS - _guard, 0.0)) if awaiting_hand() else 0

## A control was selected without the eyes (main.gd): the hands can point, the eyes stay aside.
func hand_selected(source: String, provider: String) -> bool:
	if not awaiting_hand(): return false
	_hand_confirmed = true
	Log.record("gaze_pinch", {"phase": "hand_confirmed", "source": source, "provider": provider, "ms": int(_guard * 1000.0)})
	return true

## A hand pointing by itself while the eyes are set aside: `joints` is hand_pointer.gd's joint_sample,
## whose ray it keeps (smoothed as a joint ray is); PICO's click selects while the pointer's audit
## trusts it (`trust`), the joints' pinch otherwise.
func hand_sample(joints: Dictionary, interaction: XRPositionalTracker, trust: bool) -> Dictionary:
	if not system_pinch or not trust: return joints
	var click: Variant = system_click(interaction)
	if click == null: return joints
	var result := {"source": "hand", "provider": "hand_profile", "smooth": true}
	if joints.has("ray"):
		result["ray"] = joints.ray
		result["pinched"] = click
		result["scale"] = joints.scale
		result["joint_ratio"] = joints.ratio
	return result

## The eyes' ray in world space, or null while the runtime gives no gaze.
static func gaze_ray(tracker: XRPositionalTracker, space: Transform3D, scale: float) -> Variant:
	if tracker == null or not tracker.has_pose("default"): return null
	var pose := tracker.get_pose("default")
	if not pose.has_tracking_data or pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return null
	var transform := pose.transform
	if not transform.is_finite() or not space.is_finite() or not is_finite(scale) or scale <= 0: return null
	var direction := space.basis * -transform.basis.z
	if direction.length_squared() < 0.001: return null
	return [space * (transform.origin * scale), direction.normalized()]

## A pinch aimed by the eyes. Unlike the hand ray it asks nothing of where the hand is: a hand
## resting in the lap selects. While the pinch is held the ray turns with the hand from where the
## eyes were when it closed, so sliders, lists and drags follow the hand while the eyes look around.
## `interaction` is the hand's action tracker (main.gd's left_hand / right_hand); by default the
## XRServer's.
## `tracker` is the hand's joints, null or empty when the runtime gives none; `interaction` is its
## action tracker (main.gd's left_hand / right_hand), by default the XRServer's.
func sample(hand: String, tracker: XRHandTracker, gaze: Variant, point: Variant, held: bool, scale: float,
		interaction: XRPositionalTracker = null) -> Dictionary:
	var ratio := Pointer.pinch_ratio(tracker)
	if not is_finite(ratio) and not _minute.is_empty(): _minute.joint_missing_frames += 1
	if is_finite(ratio) and ratio >= ONSET_RATIO: _apart_at[hand] = _elapsed
	var ray: Variant = drag_ray(_locks.get(hand, {}), point, scale) if held and _locks.has(hand) else gaze
	var click: Variant = null
	if system_pinch:
		if interaction == null: interaction = XRServer.get_tracker(hand) as XRPositionalTracker
		click = system_click(interaction)
		if not _minute.is_empty():
			if click == null: _minute.system_missing_frames += 1
			else:
				_minute.system_frames += 1
				if click and is_finite(ratio) and ratio > SYSTEM_JOINT_LIMIT: _minute.system_open_highs += 1
	var clicked_before := bool(_clicked.get(hand, false))
	_clicked[hand] = click == true
	if click != null:
		if ray == null: return {}
		if click and not clicked_before and not held and gaze != null: ray = press_ray(hand, gaze)
		# hand_pointer.gd takes a runtime's select as it is: no thresholds or delay of its own.
		return {"source": "hand", "provider": "hand_profile", "ray": ray, "pinched": click, "scale": scale, "gaze": true}
	var result := {"source": "hand", "provider": "joints"}
	if not is_finite(ratio) or ray == null: return result
	result["ray"] = ray
	result["ratio"] = ratio
	result["scale"] = scale
	result["gaze"] = true
	return result

## The runtime's click (its own thresholds), or null when its hand interaction gives none.
static func system_click(interaction: XRPositionalTracker) -> Variant:
	if not Pointer.is_hand_profile(interaction): return null
	var click: Variant = interaction.get_input("trigger_click")
	return click if click is bool else null

## The ray a click that arrives now is aimed along: the gaze at the pinch's onset (PRESS_LOOKBACK).
## main.gd: whether a ray of this hand lands on something a pinch would act on (a menu's control).
var lands: Callable

func press_ray(hand: String, gaze: Array) -> Array:
	var now := _elapsed
	var onset := now - PRESS_LATENCY
	var known := _apart_at.has(hand) and now - float(_apart_at[hand]) <= PRESS_LOOKBACK
	if known: onset = float(_apart_at[hand])
	var counted := not _minute.is_empty()
	if counted:
		if known:
			var latency := int(round((now - onset) * 1000.0))
			_minute.onsets += 1
			_minute.onset_ms += latency
			_minute.max_onset_ms = maxi(_minute.max_onset_ms, latency)
		else: _minute.onsets_unknown += 1
	var chosen: Variant = history_ray(_history, onset)
	if chosen == null: return gaze
	var shift := rad_to_deg((chosen[1] as Vector3).angle_to(gaze[1]))
	if counted: _minute.max_press_shift = maxf(_minute.max_press_shift, snappedf(shift, 0.1))
	if shift <= FOLLOW_FROM: return gaze
	# What lit up under the eyes is what the viewer pinched at: when the earlier gaze lands on
	# nothing and the eyes are on a control now, they were settling onto it (a short hop from beside
	# it), not leaving for the next thing.
	if lands.is_valid() and not lands.call(hand, chosen) and lands.call(hand, gaze):
		if counted: _minute.press_kept += 1
		return gaze
	if counted: _minute.press_lookbacks += 1
	return chosen

## The ray at `at` in `history` ([elapsed, ray], oldest first); if the eyes were still arriving there
## (more than FOLLOW_FROM from where the ray was SETTLE_SECONDS before), the first frame they had
## settled, or the newest. A step between two frames is not the test: the smoothed ray eases a hop of a
## few degrees (the next key of a keyboard) over several frames. Leaving it the next frame does not
## count: that is the glance away the lookback is for. Null when the history does not reach back.
static func history_ray(history: Array, at: float) -> Variant:
	if history.is_empty() or float(history[0][0]) > at: return null
	var index := 0
	while index + 1 < history.size() and float(history[index + 1][0]) <= at: index += 1
	while index + 1 < history.size() and not _settled(history, index): index += 1
	return history[index][1]

static func _settled(history: Array, index: int) -> bool:
	var since := float(history[index][0]) - SETTLE_SECONDS
	var before := index
	while before > 0 and float(history[before][0]) > since: before -= 1
	return rad_to_deg((history[before][1][1] as Vector3).angle_to(history[index][1][1])) <= FOLLOW_FROM

static func drag_ray(lock: Dictionary, point: Variant, scale: float) -> Array:
	var origin: Vector3 = lock.origin
	var direction: Vector3 = lock.direction
	if not point is Vector3 or not lock.point is Vector3: return [origin, direction]
	var offset: Vector3 = point - lock.point
	var hold := DRAG_HOLD * scale
	if offset.length() <= hold: return [origin, direction]
	offset -= offset.normalized() * hold
	var target: Vector3 = origin + direction * DRAG_DISTANCE * scale + offset * DRAG_GAIN
	var turned := target - origin
	return [origin, turned.normalized() if turned.length_squared() > 0.000001 else direction]

## After HandPointer.update: remembers where a pinch closed, forgets it when it opens.
func observe(hand: String, sample: Dictionary, event: Dictionary, pointer: RefCounted, point: Variant) -> void:
	_driving[hand] = bool(sample.get("gaze", false)) and pointer.ray != null
	if _locks.has(hand) and (event.get("released", false) or event.get("cancelled", false) or not pointer.down or not _driving[hand]):
		var lock: Dictionary = _locks[hand]
		if event.get("released", false) and pointer.ray != null and not _minute.is_empty():
			var turn := rad_to_deg((lock.direction as Vector3).angle_to(pointer.ray[1]))
			if turn > DRAG_LOG_DEGREES:
				_minute.drags += 1
				_minute.max_drag_degrees = maxf(_minute.max_drag_degrees, snappedf(turn, 0.1))
		_locks.erase(hand)
	if event.get("pressed", false) and _driving[hand]:
		_locks[hand] = {"origin": pointer.ray[0], "direction": pointer.ray[1], "point": point}
		if not _minute.is_empty():
			_minute.presses += 1
			if sample.get("provider", "") == "hand_profile": _minute.runtime_presses += 1
			if point == null: _minute.presses_without_point += 1

## This hand's ray is the eyes': menus draw only its dot (a beam from between the eyes reads as two).
func drives(hand: String) -> bool: return bool(_driving.get(hand, false))

## The eyes have given a ray in this run: from then on no hand points by itself (main.gd).
func owns_hands() -> bool: return active() and _gaze_reported

## Once per frame with the gaze ray or null; returns the ray to point with: during a gap of up to
## GAZE_HOLD the last one.
## `focused` is false while the app has no input focus or no head pose (a system menu, the headset
## taken off): no gaze is read then, which is not the eyes failing, so it counts as neither a gap
## nor a frame without gaze (Y7CW678K: a 6.5 s system overlay logged as the longest gap). The
## old ray is dropped rather than held into the refocus.
## `head` is the head's world basis: the smoothing works in it (SMOOTH_SECONDS). `on_button`: the
## gaze rested on a menu button last frame (BUTTON_SMOOTH_SECONDS).
func track(gaze: Variant, delta: float, focused := true, head := Basis.IDENTITY, on_button := false) -> Variant:
	if paused: return null
	if state != ON or not is_finite(delta): return gaze
	var step := clampf(delta, 0.0, 0.1)
	_elapsed += step
	_minute.seconds += step
	if not focused:
		_minute.unfocused_ms += int(step * 1000.0)
		_last_gaze = null
		_gaze_gap = 0.0
		_smooth_local = null
		_raw_local = null
		_back()
		_rest = JUMP_SECONDS
		_history.clear()
		if _minute.seconds >= SUMMARY_SECONDS: _flush()
		return null
	_minute.frames += 1
	if gaze == null: _back()
	if gaze == null and _last_gaze != null:
		if _gaze_gap == 0.0: _minute.gaze_gaps += 1
		_gaze_gap += step
		_minute.longest_gap_ms = maxi(_minute.longest_gap_ms, int(_gaze_gap * 1000.0))
	if gaze != null:
		gaze = _smooth(gaze, step, head, on_button)
		_last_gaze = gaze
		_gaze_gap = 0.0
		_minute.gaze_frames += 1
		if not _gaze_reported:
			_gaze_reported = true
			Log.record("gaze_pinch", {"phase": "gaze", "ms": int(_elapsed * 1000.0), "permission": _granted()})
	elif not _gaze_reported and not _no_gaze_reported and _elapsed >= 15.0:
		_no_gaze_reported = true
		Log.record("gaze_pinch", {"phase": "no_gaze", "permission": _granted()})
	if _minute.seconds >= SUMMARY_SECONDS: _flush()
	if gaze == null and _last_gaze != null and _gaze_gap <= GAZE_HOLD: gaze = _last_gaze
	elif gaze == null and _gaze_gap > GAZE_HOLD:
		_smooth_local = null
		_raw_local = null
	_remember(gaze)
	return gaze

## Keeps the ray pointed with for GAZE_HISTORY (press_ray); a frame without one starts it afresh.
func _remember(gaze: Variant) -> void:
	if gaze == null:
		_history.clear()
		return
	_history.append([_elapsed, gaze])
	while _history.size() > 1 and _elapsed - float(_history[1][0]) >= GAZE_HISTORY: _history.pop_front()

## The gaze ray with its direction smoothed in the head's frame (SMOOTH_SECONDS); the origin stays.
func _smooth(gaze: Array, step: float, head: Basis, on_button := false) -> Array:
	var basis := head.orthonormalized() if head.is_finite() and head.determinant() > 0.000001 else Basis.IDENTITY
	var raw: Vector3 = basis.inverse() * (gaze[1] as Vector3)
	var previous_raw: Variant = _raw_local
	var previous_origin := _raw_origin
	_raw_local = raw
	_raw_origin = gaze[0]
	if _smooth_local == null:
		_smooth_local = raw
		_back()
		_rest = JUMP_SECONDS
		_turn = INF
		_chased = false
		_late = null
		return gaze
	var smoothed: Vector3 = _smooth_local
	var apart := rad_to_deg(smoothed.angle_to(raw))
	var follow := 1.0 - exp(-step / (BUTTON_SMOOTH_SECONDS if on_button else SMOOTH_SECONDS))
	# Perhaps a stray sample: the ray is given the sample before the jump instead.
	var held := _watch(raw, previous_raw, previous_origin, gaze[0], apart, step)
	var target := raw
	if held:
		target = _left
		apart = rad_to_deg(smoothed.angle_to(target))
	if apart >= FOLLOW_AT or apart < 0.0001: follow = 1.0
	elif apart > FOLLOW_FROM: follow = lerpf(follow, 1.0, smoothstep(FOLLOW_FROM, FOLLOW_AT, apart))
	var next := target if follow >= 1.0 else smoothed.slerp(target, follow).normalized()
	if previous_raw is Vector3:
		var raw_turn := rad_to_deg((previous_raw as Vector3).angle_to(raw))
		if raw_turn < JITTER_LIMIT:
			_minute.rest_frames += 1
			_minute.raw_turn += raw_turn
			_minute.smoothed_turn += rad_to_deg(smoothed.angle_to(next))
	_smooth_local = next
	if held: return [_left_origin, (basis * next).normalized()]
	if follow >= 1.0: return gaze
	return [gaze[0], (basis * next).normalized()]

## Watches the gaze jumping off the resting ray. True while this frame's sample may be a stray on a
## tracker that gives them, and so is not to be followed yet.
func _watch(raw: Vector3, previous: Variant, previous_origin: Vector3, origin: Vector3, apart: float, step: float) -> bool:
	_filter = maxf(_filter - step, 0.0)
	if _filter > 0.0: _minute.filter_seconds += step
	var steady := _turn <= FOLLOW_FROM
	_turn = rad_to_deg((previous as Vector3).angle_to(raw)) if previous is Vector3 else INF
	if _late != null:
		_late_age += step
		if _late_age > LATE_SECONDS: _late = null
		elif rad_to_deg((_late as Vector3).angle_to(raw)) <= FOLLOW_FROM:
			_minute.late_strays += 1
			_late = null
	if _left == null:
		if apart <= FOLLOW_FROM:
			_rest += step
			if _rest >= JUMP_SECONDS: _chased = false
			return false
		if not previous is Vector3:
			_rest = 0.0
			return false
		if _rest < JUMP_SECONDS:
			# The ray is still catching up. The eyes moving on, or the gaze drifting through the head,
			# are followed; off a gaze that held still, a tracker that strays may have strayed again.
			if _filter <= 0.0 or _chased or not steady or _turn < STRAY_DEGREES:
				_rest = 0.0
				return false
			_chased = true
		# Drifting off rather than jumping: the eyes are moving.
		elif _turn <= FOLLOW_FROM:
			_rest = 0.0
			return false
		_left = previous
		_left_origin = previous_origin
	var off := rad_to_deg((_left as Vector3).angle_to(raw))
	if off <= FOLLOW_FROM:
		_minute.strays += 1
		_minute.longest_stray_frames = maxi(_minute.longest_stray_frames, _away_frames)
		_minute.max_stray_degrees = maxf(_minute.max_stray_degrees, snappedf(_away_degrees, 0.1))
		_minute.max_stray_origin_mm = maxi(_minute.max_stray_origin_mm, int(round(_away_origin * 1000.0)))
		if _away_origin >= ORIGIN_STRAY: _minute.origin_strays += 1
		if _away_degrees >= STRAY_DEGREES:
			_strays = _strays.filter(func(at: float) -> bool: return _elapsed - at < STRAY_SPAN)
			_strays.append(_elapsed)
			if _filter > 0.0 or _strays.size() >= STRAY_COUNT: _filter = STRAY_MEMORY
		_back()
		_chased = false
		return false
	_away += step
	_away_frames += 1
	_away_degrees = maxf(_away_degrees, off)
	_away_origin = maxf(_away_origin, origin.distance_to(_left_origin))
	if _away >= JUMP_SECONDS:
		_late = _left
		_late_age = _away
		_back()
		_rest = 0.0
		return false
	return _filter > 0.0

## The gaze is where the ray rested, or gone, or proved to have moved.
func _back() -> void:
	_left = null
	_away = 0.0
	_away_frames = 0
	_away_degrees = 0.0
	_away_origin = 0.0

## The minute so far: how much of it had gaze, and what the gaze pinches did.
func _flush() -> void:
	var minute := _minute
	_minute = _fresh_minute()
	Log.record("gaze_pinch", {"phase": "minute", "gaze_percent": int(round(100.0 * minute.gaze_frames / maxf(minute.frames, 1))),
		"presses": minute.presses, "presses_without_point": minute.presses_without_point, "drags": minute.drags,
		"system_frames": minute.system_frames, "system_missing_frames": minute.system_missing_frames, "system_open_highs": minute.system_open_highs,
		"runtime_presses": minute.runtime_presses, "gaze_gaps": minute.gaze_gaps, "longest_gap_ms": minute.longest_gap_ms, "joint_missing_frames": minute.joint_missing_frames,
		"max_drag_degrees": minute.max_drag_degrees, "unfocused_ms": minute.unfocused_ms,
		"strays": minute.strays, "longest_stray_frames": minute.longest_stray_frames, "max_stray_degrees": minute.max_stray_degrees,
		"stray_filter_ms": int(minute.filter_seconds * 1000.0),
		"origin_strays": minute.origin_strays, "max_stray_origin_mm": minute.max_stray_origin_mm, "late_strays": minute.late_strays,
		"jitter_mdeg": int(round(1000.0 * minute.raw_turn / maxf(minute.rest_frames, 1))),
		"smoothed_jitter_mdeg": int(round(1000.0 * minute.smoothed_turn / maxf(minute.rest_frames, 1))),
		"press_lookbacks": minute.press_lookbacks, "press_kept": minute.press_kept, "max_press_shift": minute.max_press_shift,
		"onset_ms": int(round(float(minute.onset_ms) / maxf(minute.onsets, 1))), "max_onset_ms": minute.max_onset_ms,
		"onsets": minute.onsets, "onsets_unknown": minute.onsets_unknown})

static func _fresh_minute() -> Dictionary:
	return {"seconds": 0.0, "frames": 0, "gaze_frames": 0, "presses": 0, "presses_without_point": 0, "drags": 0,
		"system_frames": 0, "system_missing_frames": 0, "system_open_highs": 0,
		"runtime_presses": 0, "gaze_gaps": 0, "longest_gap_ms": 0, "joint_missing_frames": 0, "max_drag_degrees": 0.0, "unfocused_ms": 0,
		"strays": 0, "longest_stray_frames": 0, "max_stray_degrees": 0.0, "filter_seconds": 0.0,
		"origin_strays": 0, "max_stray_origin_mm": 0, "late_strays": 0,
		"rest_frames": 0, "raw_turn": 0.0, "smoothed_turn": 0.0,
		"press_lookbacks": 0, "press_kept": 0, "max_press_shift": 0.0, "onsets": 0, "onsets_unknown": 0, "onset_ms": 0, "max_onset_ms": 0}

## True once, when nobody selected with a hand within HAND_GUARD_SECONDS of setting the eyes aside:
## they point again. Only focused time counts.
func tick(delta: float, focused: bool) -> bool:
	if not awaiting_hand() or not focused or not is_finite(delta): return false
	_guard += clampf(delta, 0.0, 0.1)
	if _guard < HAND_GUARD_SECONDS: return false
	return choose(true, "no_hand_selection")

## The run's first select along a tracked ray (main.gd): logs which input made it.
func confirm(source: String, provider: String, gaze: bool) -> void:
	if state == OFF or confirmed: return
	confirmed = true
	Log.record("gaze_pinch", {"phase": "first_selection", "source": source, "provider": provider, "gaze": gaze,
		"ms": int(_elapsed * 1000.0)})

func snapshot() -> Dictionary:
	return {"state": ["off", "unavailable", "on"][state], "system_pinch": system_pinch,
		"confirmed": confirmed, "paused": paused, "hand_confirmed": _hand_confirmed, "elapsed_ms": int(_elapsed * 1000.0),
		"gaze_seen": _gaze_reported, "driving": _driving.keys().filter(func(hand): return _driving[hand]),
		"permission": _granted(), "minute": _minute.duplicate()}
