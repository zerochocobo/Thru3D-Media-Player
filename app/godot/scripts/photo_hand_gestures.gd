extends RefCounted
## Content ownership lasts until release, including after UI/tracking/content cancellation.
const HANDS := ["left_hand", "right_hand"]
const SWIPE_METRES := 0.065
const RETURN_METRES := 0.04
const JOINT_GRACE_SECONDS := 0.08
const MOVE_METRES := 0.015
const MIN_SPAN := 0.08
var owners := {}
var mode := ""
var hand := ""
var start: Variant = null
var swipe_sign := 0
var missing_seconds := 0.0
var last_preview := 0.0
var basis := Basis.IDENTITY
var world_scale := 1.0
var start_span := 0.0
var start_zoom := 1.0
var moved := false
var epoch := -1

func cancel() -> void:
	mode = ""
	start = null
	swipe_sign = 0
	missing_seconds = 0.0
	last_preview = 0.0
	moved = false

func _point(inputs: Dictionary, side: String) -> Variant:
	var point: Variant = inputs.get(side, {}).get("position")
	return point if point is Vector3 and point.is_finite() else null

func update(inputs: Dictionary, enabled: bool, zoom: float,
		head_basis: Basis, scale: float, content_epoch: int, delta: float = 1.0 / 72.0) -> Dictionary:
	var consumed: Array = owners.keys()
	var actions: Array[Dictionary] = []
	var preview := 0.0
	if content_epoch != epoch:
		cancel()
		epoch = content_epoch
	enabled = enabled and is_finite(scale) and scale > 0 and head_basis.is_finite()
	if not enabled: cancel()
	for side in HANDS:
		var sample: Dictionary = inputs.get(side, {})
		if sample.get("cancelled", false) or sample.get("source", "none") != "hand" or not sample.get("tracked", false):
			if owners.has(side): cancel()
			owners.erase(side)
			continue
		if enabled and sample.get("pressed", false) and not owners.has(side):
			owners[side] = true
			if side not in consumed: consumed.append(side)
			if mode.is_empty() and owners.size() == 1:
				mode = "single"
				hand = side
				start = _point(inputs, side)
				# Freeze the axes at gesture start; head turns do not become swipes.
				var forward := -head_basis.z
				forward.y = 0
				if forward.length_squared() < 0.001: cancel(); continue
				basis = Basis(forward.normalized().cross(Vector3.UP), Vector3.UP, -forward.normalized())
				world_scale = scale
				moved = false
			elif mode == "single" and side != hand:
				var left: Variant = _point(inputs, HANDS[0])
				var right: Variant = _point(inputs, HANDS[1])
				if left == null or right == null: cancel(); continue
				start_span = left.distance_to(right) / scale
				if start_span < MIN_SPAN: cancel(); continue
				mode = "dual"
				start_zoom = zoom
	if mode == "dual":
		var left: Variant = _point(inputs, HANDS[0])
		var right: Variant = _point(inputs, HANDS[1])
		if not inputs.get(HANDS[0], {}).get("down", false) or not inputs.get(HANDS[1], {}).get("down", false):
			actions.append({"operation": "finish"})
			cancel()
			# Finish and release the two-hand gesture before starting a new swipe.
		elif left == null or right == null or not is_equal_approx(scale, world_scale):
			cancel()
		else:
			var span: float = left.distance_to(right) / world_scale
			if span < MIN_SPAN * 0.5: cancel()
			else: actions.append({"operation": "zoom", "value": start_zoom * span / start_span})
	elif mode == "single":
		var sample: Dictionary = inputs.get(hand, {})
		var point: Variant = _point(inputs, hand)
		if not is_equal_approx(scale, world_scale) or (start == null and point != null):
			cancel()
		elif start != null and point == null:
			# Only bridge missing fingertips while the runtime still reports a held pinch.
			missing_seconds += delta
			if missing_seconds > JOINT_GRACE_SECONDS or not sample.get("down", false): cancel()
			else: preview = last_preview
		elif missing_seconds > 0.0 and sample.get("released", false) and swipe_sign == 0:
			# A jump on reacquisition alone must never turn a page.
			cancel()
		else:
			missing_seconds = 0.0
			var offset: Vector3 = Vector3.ZERO if start == null else basis.inverse() * (point - start) / world_scale
			if offset.length() >= MOVE_METRES: moved = true
			var across := absf(offset.x)
			var other := maxf(absf(offset.y), absf(offset.z))
			# Once committed, tolerate a small recoil as the fingers open. Returning
			# toward the starting point or turning clearly vertical cancels the turn.
			if swipe_sign != 0 and (offset.x * swipe_sign < RETURN_METRES or other > across * 1.5):
				swipe_sign = 0
			if across >= SWIPE_METRES and across > other * 1.15:
				swipe_sign = 1 if offset.x > 0 else -1
			if sample.get("down", false) and (swipe_sign != 0 or across > other):
				preview = offset.x
			last_preview = preview
			if sample.get("released", false):
				if not moved: actions.append({"operation": "tap", "hand": hand})
				elif swipe_sign != 0:
					actions.append({"operation": "navigate", "direction": -swipe_sign, "hand": hand})
				cancel()
	for side in HANDS:
		if not inputs.get(side, {}).get("down", false): owners.erase(side)
	return {"consumed": consumed, "actions": actions, "preview": preview}
