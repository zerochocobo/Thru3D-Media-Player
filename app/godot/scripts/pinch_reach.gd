extends RefCounted
## What a held pinch does with the hand itself when the eyes point (gaze_pinch.gd): the ray stays
## where the eyes were, so the hand is free to mean something.
##  - One hand: moving it across the view drags (the ray's own business); moving it away from or
##    toward the head pushes what it holds further or nearer. Whichever travels START first owns the
##    pinch to its end, so turning a picture never changes its depth.
##  - Two hands held at once: the distance between them scales the picture.
## Depth is the hand's distance from the head, not a world axis: a turn of the head changes nothing.
const HANDS := ["left_hand", "right_hand"]
const START := 0.03
## The other hand may be held or just closing; a span outside these is a tracking fault.
const SPAN_LIMITS := Vector2(0.06, 2.0)
## Per hand: {origin, reach, last, axis} from where the pinch closed. axis: "" undecided, "depth", "side".
var hands := {}
## {span, ratio, blocked} while both hands hold.
var dual := {}
var _pushed := {}

## Once a frame, before anything acts on the hands. `eligible` hands are the ones the eyes aim.
func update(inputs: Dictionary, head: Variant, scale: float, eligible: Callable) -> void:
	_pushed.clear()
	for hand in HANDS:
		var input: Dictionary = inputs.get(hand, {})
		var held: bool = input.get("down", false) and input.get("source") == "hand" and eligible.call(hand)
		if not held or not head is Transform3D:
			hands.erase(hand); continue
		var point: Variant = input.get("position")
		# A frame without joints keeps the last value: no step, and no jump when they return.
		if not point is Vector3 or not point.is_finite(): continue
		var reach: float = point.distance_to(head.origin)
		if not hands.has(hand) or input.get("pressed", false):
			hands[hand] = {"origin": point, "reach": reach, "last": reach, "axis": ""}
			continue
		var state: Dictionary = hands[hand]
		if state.axis == "":
			var depth: float = reach - float(state.reach)
			var offset: Vector3 = point - state.origin
			var radial: Vector3 = (state.origin - head.origin).normalized()
			var side: float = (offset - radial * offset.dot(radial)).length()
			if maxf(absf(depth), side) >= START * scale:
				state.axis = "depth" if absf(depth) > side else "side"
				state.last = reach
		elif state.axis == "depth":
			_pushed[hand] = (reach - float(state.last)) / scale
			state.last = reach
	_update_dual(inputs, scale)

func _update_dual(inputs: Dictionary, scale: float) -> void:
	var both: bool = hands.has("left_hand") and hands.has("right_hand")
	var span := -1.0
	if both and inputs.left_hand.get("position") is Vector3 and inputs.right_hand.get("position") is Vector3:
		span = inputs.left_hand.position.distance_to(inputs.right_hand.position) / scale
	if dual.is_empty():
		if both and span >= SPAN_LIMITS.x and span <= SPAN_LIMITS.y and HANDS.any(func(hand): return inputs[hand].get("pressed", false)):
			dual = {"span": span, "last": span, "step": 1.0, "blocked": false}
		return
	dual.step = 1.0
	if hands.is_empty(): dual = {}; return
	# One hand let go: the other does not fall back to dragging with what is left of this pinch.
	if not both: dual.blocked = true
	if dual.blocked or span < SPAN_LIMITS.x or span > SPAN_LIMITS.y: return
	dual.step = span / float(dual.last)
	dual.last = span

func axis(hand: String) -> String: return str(hands.get(hand, {}).get("axis", ""))

## Metres the hand moved away from the head this frame (negative toward), once its pinch is a push.
func pushed(hand: String) -> float: return float(_pushed.get(hand, 0.0))

## Both hands hold (or one still does after the other let go): neither is a single pinch.
func scaling() -> bool: return not dual.is_empty()

## How much the hands' span grew this frame (1 = unchanged).
func spread() -> float: return float(dual.get("step", 1.0)) if not dual.is_empty() else 1.0

func cancel() -> void: hands.clear(); dual = {}; _pushed.clear()
