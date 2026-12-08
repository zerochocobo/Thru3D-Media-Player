extends RefCounted
## Bare hands take props the way grips do (docs/design/MODEL_VIEWER_PLAN_20261204_CN.md, section 3):
## a pinch takes what the hand touches or its ray points at, a fist takes what it touches, the other
## hand pinching or closing anywhere joins in to resize and turn, and opening the hand lets go.
## A pinch whose ray is on a menu stays a menu click, unless a prop is already held.
##
## main.gd hands each frame's pointer inputs through `update`; the hands it took are left out of
## what comes back, so no menu, photo or scene sees a pinch that is holding a prop.
const Pointer := preload("res://scripts/hand_pointer.gd")
## Fingers curled: middle, ring and little fingertips to the palm, over the wrist-to-knuckle length.
## Open about 1.3, relaxed about 1.0, a pinch with the others loose stays above 0.8, a fist about 0.4.
const FIST_CLOSE := 0.6
const FIST_OPEN := 0.8
## Closing has to hold this many samples, like the pinch (hand_pointer.gd); joints that drop out
## keep the state this long before the fist counts as open.
const CONFIRM_SAMPLES := 2
const LOST_SECONDS := 0.25
const CURLED := [
	[XRHandTracker.HAND_JOINT_MIDDLE_FINGER_TIP, XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL],
	[XRHandTracker.HAND_JOINT_RING_FINGER_TIP, XRHandTracker.HAND_JOINT_RING_FINGER_PHALANX_PROXIMAL],
	[XRHandTracker.HAND_JOINT_PINKY_FINGER_TIP, XRHandTracker.HAND_JOINT_PINKY_FINGER_PHALANX_PROXIMAL]]

var props: Node
## hand -> "pinch" or "fist": what is holding. Kept until that lets go, even after the prop was
## dropped some other way, so the release never reaches a menu as a click.
var owned := {}
## hand -> {closed, count, lost}
var _fists := {}

func _init(scene_props: Node = null) -> void:
	props = scene_props

## How far the fingers are curled (see FIST_CLOSE), or null when the joints are not there.
static func curl(tracker: XRHandTracker) -> Variant:
	if not Pointer.is_optical(tracker): return null
	var palm := XRHandTracker.HAND_JOINT_PALM
	var wrist := XRHandTracker.HAND_JOINT_WRIST
	var knuckle := XRHandTracker.HAND_JOINT_MIDDLE_FINGER_PHALANX_PROXIMAL
	for joint in [palm, wrist, knuckle]:
		if tracker.get_hand_joint_flags(joint) & Pointer.JOINT_FLAGS != Pointer.JOINT_FLAGS: return null
	var span := tracker.get_hand_joint_transform(wrist).origin.distance_to(tracker.get_hand_joint_transform(knuckle).origin)
	if span < 0.03 or not is_finite(span): return null
	var centre := tracker.get_hand_joint_transform(palm).origin
	var total := 0.0
	for finger in CURLED:
		# Curled fingertips hide behind the palm; the runtime's estimate is what there is.
		if tracker.get_hand_joint_flags(finger[0]) & Pointer.JOINT_FLAGS != Pointer.JOINT_FLAGS: return null
		total += tracker.get_hand_joint_transform(finger[0]).origin.distance_to(centre)
	return total / CURLED.size() / span

## Fist state for `hand` from this sample's curl (null when not seen). Returns [closed, just_closed].
func fist(hand: String, value: Variant, delta: float) -> Array:
	var state: Dictionary = _fists.get(hand, {"closed": false, "count": 0, "lost": 0.0})
	_fists[hand] = state
	if value == null:
		state.count = 0
		state.lost += delta
		if state.lost > LOST_SECONDS: state.closed = false
		return [state.closed, false]
	state.lost = 0.0
	if state.closed:
		if float(value) > FIST_OPEN: state.closed = false
		return [state.closed, false]
	state.count = state.count + 1 if float(value) < FIST_CLOSE else 0
	if state.count < CONFIRM_SAMPLES: return [false, false]
	state.closed = true
	state.count = 0
	return [true, true]

## `inputs`: hand -> the pointer input main.gd dispatches (source, pressed, released, cancelled,
## down, tracked). `curls`: hand -> curl() for this frame. `on_menu`: (hand) -> the hand's ray is on
## a menu. Returns `inputs` without the hands that are holding or just took or let go of a prop.
func update(inputs: Dictionary, curls: Dictionary, on_menu: Callable, delta: float) -> Dictionary:
	if props == null: return inputs
	var left := inputs
	var settled := {}
	for hand in owned.keys():
		settled[hand] = true
		var input: Dictionary = inputs.get(hand, {})
		var closed: bool = fist(hand, curls.get(hand), delta)[0]
		var lost: bool = input.is_empty() or input.get("cancelled", false) or not input.get("tracked", false) or input.get("source") != "hand"
		var open: bool = (not input.get("down", false) or input.get("released", false)) if owned[hand] == "pinch" else not closed
		# A fist that also pinches is let go by opening the hand, not by the pinch alone.
		if owned[hand] == "fist" and closed: open = false
		if lost or open:
			owned.erase(hand)
			props.release(hand)
		left = _without(left, hand)
	for hand in inputs:
		if settled.has(hand): continue
		var input: Dictionary = inputs[hand]
		if input.get("source") != "hand":
			_fists.erase(hand)
			continue
		var just_closed: bool = fist(hand, curls.get(hand), delta)[1]
		if not props.active or not props.visible: continue
		var holding: bool = props.holding()
		if input.get("pressed", false):
			if not holding and on_menu.call(hand): continue
			if props.press(hand, true, props.touch_only):
				owned[hand] = "pinch"
				left = _without(left, hand)
		elif just_closed and not input.get("down", false):
			# A fist points at nothing: only what the hand touches, or joining the other hand. In the
			# model viewer it does not join: a hand at rest curls too, and would start resizing it.
			if props.touch_only and holding: continue
			if props.press(hand, true, true):
				owned[hand] = "fist"
				left = _without(left, hand)
	return left

func cancel() -> void:
	for hand in owned: props.release(hand)
	owned.clear()
	_fists.clear()

static func _without(inputs: Dictionary, hand: String) -> Dictionary:
	if not inputs.has(hand): return inputs
	var copy := inputs.duplicate()
	copy.erase(hand)
	return copy
