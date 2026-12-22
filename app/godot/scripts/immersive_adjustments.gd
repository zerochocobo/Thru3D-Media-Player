extends RefCounted
## Grip-stick controls. The three positioning values are fractions of the projection sphere radius.
const StereoView := preload("res://scripts/stereo_view.gd")
const SIZE_SPEED := 10.0 # signed scale steps per second at full deflection
const KEYS := ["view_horizontal", "view_vertical", "view_zoom"]
const OFFSET_LIMIT := 0.5
## Past 1 the viewer stands outside the sphere and sees the far side as a bowl: about 0.25x at 3,
## the far zoom-out users asked for to ease eye strain (2026-11-28).
const ZOOM_LIMITS := Vector2(-0.5, 3.0)
const MOVE_SPEED := 0.25
const ALIGNMENT_SPEED := 2.0 # percent of one eye per second
const FEEDBACK_HOLD_MS := 850
const FEEDBACK_FADE_MS := 350
const TITLES := {"view_horizontal": "Horizontal position", "view_vertical": "Vertical position", "view_zoom": "Depth / zoom", "stereo_horizontal": "Stereo horizontal alignment", "stereo_size": "Stereo size"}
var ready := {}
var axes := {}
var stereo_axis := "stereo_size"
var stereo_value := NAN
## The hand whose grip + stick adjusts size or alignment (x) and zooms (y).
var alignment_hand := "right_hand"
var feedback := {}
var feedback_source := ""

## Keep one changing axis per hand visible; simultaneous hands get separate gauges.
## [locked]: space lock suspends this axis; the gauge says so instead of showing a value that
## does not move.
func show_feedback(key: String, value: float, identity: String, now: int = Time.get_ticks_msec(), locked := false) -> void:
	if not TITLES.has(key) or not is_finite(value): return
	if feedback_source != identity: feedback.clear()
	feedback_source = identity
	var group := ["view_horizontal", "view_vertical"] if key in ["view_horizontal", "view_vertical"] else ["view_zoom", "stereo_horizontal", "stereo_size"]
	for other in group: feedback.erase(other)
	var span := limits(key) * 100.0
	if key in ["stereo_horizontal", "stereo_size"]:
		var bounds := StereoView.SIZE if key == "stereo_size" else StereoView.HORIZONTAL
		span = Vector2(bounds.x, bounds.y)
	else: value *= 100.0
	feedback[key] = {"key": key, "title": TITLES[key], "value": value, "span": span, "time": now, "locked": locked}

func clear_feedback() -> void:
	feedback.clear(); feedback_source = ""

func feedback_snapshot(identity: String, now: int = Time.get_ticks_msec()) -> Array[Dictionary]:
	if identity != feedback_source: clear_feedback()
	var result: Array[Dictionary] = []
	for key in TITLES:
		if not feedback.has(key): continue
		var age := maxi(0, now - int(feedback[key].time))
		if age >= FEEDBACK_HOLD_MS + FEEDBACK_FADE_MS:
			feedback.erase(key); continue
		var sample: Dictionary = feedback[key].duplicate()
		sample["alpha"] = clampf(float(FEEDBACK_HOLD_MS + FEEDBACK_FADE_MS - age) / FEEDBACK_FADE_MS, 0.0, 1.0)
		result.append(sample)
	return result

static func value_text(key: String, value: float) -> String:
	if key == "stereo_size": return "%+.0f" % value if value != 0 else "0"
	var precision := 0.01 if key == "stereo_horizontal" else 0.1
	if absf(value) < precision * 0.5: value = 0.0
	return ("%+.2f%%" if key == "stereo_horizontal" else "%+.1f%%") % value

static func limits(key: String) -> Vector2:
	return ZOOM_LIMITS if key == "view_zoom" else Vector2(-OFFSET_LIMIT, OFFSET_LIMIT)

## Zooming out speeds up with distance, so the stick reaches the far end in about two seconds
## while the familiar range near 0 keeps its old pace.
static func zoom_rate(zoom: float) -> float:
	return 1.0 + maxf(zoom, 0.0)

static func valid(value: Dictionary) -> bool:
	for key in KEYS:
		if not value.has(key): continue
		var number: Variant = value[key]
		var span := limits(key)
		if not (number is int or number is float) or not is_finite(float(number)) or float(number) < span.x or float(number) > span.y: return false
	return true

func suspend() -> void:
	ready.clear(); axes.clear(); stereo_value = NAN

## A newly held grip, lost focus or reset requires a centred stick first. Lock the
## selected axis until centre, so a diagonal cannot silently change another setting.
func poll(hand: String, stick: Vector2, held: bool) -> Dictionary:
	if not held or not stick.is_finite():
		ready.erase(hand); axes.erase(hand)
		if hand == alignment_hand: stereo_value = NAN
		return {}
	if stick.length() < 0.3:
		ready[hand] = true; axes.erase(hand)
		if hand == alignment_hand: stereo_value = NAN
		return {}
	if not ready.get(hand, false): return {}
	if not axes.has(hand): axes[hand] = "x" if absf(stick.x) > absf(stick.y) else "y"
	var axis: String = axes[hand]
	var value: float = stick.x if axis == "x" else stick.y
	if absf(value) <= 0.2: return {}
	var key := (stereo_axis if axis == "x" else "view_zoom") if hand == alignment_hand else ("view_horizontal" if axis == "x" else "view_vertical")
	return {"key": key, "amount": signf(value) * (absf(value) - 0.2) / 0.8}
