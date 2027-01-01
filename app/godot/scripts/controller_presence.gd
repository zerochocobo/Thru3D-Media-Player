extends RefCounted
## Runtimes with simultaneous hands and controllers (PICO enterprise mixed interaction) keep
## reporting an optical hand while that hand holds a controller. A controller in use owns its
## hand; one left lying still hands it back to gestures after IDLE_SECONDS. A palm at the
## controller's grip is holding it: the controller keeps that hand however still it is held.
const Hand := preload("res://scripts/hand_pointer.gd")
const MOVE_METRES := 0.01
const TURN_RADIANS := deg_to_rad(3.0)
const IDLE_SECONDS := 3.0
const ANALOG := 0.1
## Palm to grip pose is a few centimetres while held; a hand beside a controller set down is further.
const HOLD_METRES := 0.12
const PALM_FLAGS := XRHandTracker.HAND_JOINT_FLAG_POSITION_VALID
## Both models load together (1333 records, 12 logs with two controllers); this is margin for a slow one.
const ABSENT_SECONDS := 1.0
var _anchor := {}
var _idle := {}
var _no_model := {}
var _absent := {}
var _used := {}
var pico := OS.has_feature("pico")
## Space Pro only: every other PICO reports a controller that is switched off as untracked.
var space_pro := false

func engaged(hand: String) -> bool: return _idle.has(hand)

## PICO mixed interaction can keep sending joint and action input for the free hand.
func controllers_only() -> bool: return pico and not _idle.is_empty()

func suppresses_gestures(hand: String) -> bool: return controllers_only() or engaged(hand)

## With one controller switched on, Space Pro reports the other hand as a tracked controller too.
## Only the runtime's own models tell them apart: it has none for the one that is not there.
func absent(hand: String) -> bool:
	return _absent.has(hand) and _physical_profile(XRServer.get_tracker(hand) as XRPositionalTracker)

## `ready`: which hands have a drawable runtime model. A controller the runtime has no model for is
## believed as soon as it is used, until that hand is tracked bare. The absent verdict outlives a spell
## of hand tracking, so nothing flashes.
func note_models(ready: Dictionary, delta: float) -> void:
	if not space_pro: return
	for hand in ready:
		var tracker := XRServer.get_tracker(hand) as XRPositionalTracker
		if ready[hand]:
			_absent.erase(hand); _used.erase(hand); _no_model.erase(hand)
		elif not _physical_profile(tracker): _used.erase(hand); _no_model.erase(hand)
		elif _analog_active(tracker): _believe(hand)
		elif _used.has(hand) or not ready.get("right_hand" if hand == "left_hand" else "left_hand", false): _no_model.erase(hand)
		else:
			_no_model[hand] = float(_no_model.get(hand, 0.0)) + delta
			if _no_model[hand] >= ABSENT_SECONDS: _absent[hand] = true

func _believe(hand: String) -> void:
	_used[hand] = true
	_absent.erase(hand); _no_model.erase(hand)

func blocks_hand_route(hand: String) -> bool:
	return controllers_only() and not _physical_profile(XRServer.get_tracker(hand) as XRPositionalTracker)

## A button signal can arrive before this frame's update.
func touch(hand: String) -> void:
	var tracker := XRServer.get_tracker(hand) as XRPositionalTracker
	if _physical_profile(tracker): _believe(hand)
	if _candidate(tracker) != null: _idle[hand] = 0.0

func update(hand: String, delta: float) -> void:
	var tracker := XRServer.get_tracker(hand) as XRPositionalTracker
	var pose: Variant = null if absent(hand) else _candidate(tracker)
	if pose == null:
		_anchor.erase(hand); _idle.erase(hand)
		return
	var active := _analog_active(tracker) \
		or _holding(tracker, XRServer.get_tracker("/user/hand_tracker/" + hand.trim_suffix("_hand")) as XRHandTracker)
	var anchor: Variant = _anchor.get(hand)
	if anchor == null or (anchor as Transform3D).origin.distance_to(pose.origin) > MOVE_METRES \
		or Quaternion((anchor as Transform3D).basis.orthonormalized()).angle_to(Quaternion(pose.basis.orthonormalized())) > TURN_RADIANS:
		# The first sample only anchors: a controller resting on a table never engages.
		if anchor != null: active = true
		_anchor[hand] = pose
	if active: _idle[hand] = 0.0
	elif _idle.has(hand):
		_idle[hand] += delta
		if _idle[hand] >= IDLE_SECONDS: _idle.erase(hand)

## Only a physical controller profile with a tracked aim pose counts.
static func _candidate(tracker: XRPositionalTracker) -> Variant:
	if not _physical_profile(tracker): return null
	if not tracker.has_pose("aim"): return null
	var pose := tracker.get_pose("aim")
	if not pose.has_tracking_data or pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE: return null
	return pose.transform if pose.transform.is_finite() else null

static func _physical_profile(tracker: XRPositionalTracker) -> bool:
	return tracker != null and not str(tracker.get_tracker_profile()).is_empty() and not Hand.is_hand_profile(tracker, true)

## Both poses are in tracking space. The grip pose is where the hand closes; aim is the fallback.
static func _holding(tracker: XRPositionalTracker, joints: XRHandTracker) -> bool:
	if joints == null or not joints.has_tracking_data: return false
	if joints.get_hand_joint_flags(XRHandTracker.HAND_JOINT_PALM) & PALM_FLAGS != PALM_FLAGS: return false
	var palm := joints.get_hand_joint_transform(XRHandTracker.HAND_JOINT_PALM).origin
	for name in ["grip", "aim"]:
		if not tracker.has_pose(name): continue
		var pose := tracker.get_pose(name)
		if not pose.has_tracking_data or pose.tracking_confidence == XRPose.XR_TRACKING_CONFIDENCE_NONE or not pose.transform.is_finite(): continue
		return palm.is_finite() and palm.distance_to(pose.transform.origin) <= HOLD_METRES
	return false

static func _analog_active(tracker: XRPositionalTracker) -> bool:
	for name in ["trigger", "grip"]:
		var value: Variant = tracker.get_input(name)
		if (value is float or value is int) and float(value) > ANALOG: return true
	var stick: Variant = tracker.get_input("primary")
	return stick is Vector2 and (stick as Vector2).length() > ANALOG * 2
