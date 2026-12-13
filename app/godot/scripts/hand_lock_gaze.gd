extends RefCounted
## Unlocking where the eyes point (gaze_pinch.gd): the hands rest in the lap, so nothing asks for a
## raised hand. Two pinches close together, or one held, bring up the unlock mark; looking at it while
## holding a new pinch unlocks. The mark never comes up under the eyes, so a pinch made while
## watching cannot run on into unlocking. Distances are metres.
const Gesture := preload("res://scripts/hand_lock_gesture.gd")
const AGAIN_SECONDS := 2.0
const HELD_SECONDS := 0.5
const SHOWN_SECONDS := 4.0
## The eyes may leave the mark this long (a blink, a stray sample) without losing the hold.
const GRACE := 0.25
## Keep the old eye distance and hit size, clear of the picture centre and subtitles.
const DISTANCE := 0.60
const SIDE := deg_to_rad(28.0)
const DOWN := deg_to_rad(20.0)
const APART := deg_to_rad(10.0)
var target := Transform3D.IDENTITY
var shown := false
var holding := false
var progress := 0.0
var hit := false
var cursor := Vector3.ZERO
var _left := 0.0
var _off := INF
var _elapsed := 0.0
var _hand := ""
## Hand -> seconds its pinch has been held, while it is.
var _down := {}
## Hands seen open since the mark came up.
var _armed := {}
var _since_pinch := INF

func reset() -> void:
	shown = false; _left = 0.0; _since_pinch = INF
	_down.clear(); _armed.clear(); hit = false; _off = INF
	_drop()

func _drop() -> void:
	holding = false; progress = 0.0; _elapsed = 0.0; _hand = ""

func offer(ray: Variant, head: Transform3D, scale: float) -> void:
	if shown:
		_left = SHOWN_SECONDS
		return
	var basis := head.basis.orthonormalized()
	var place := Vector3.FORWARD.rotated(Vector3.RIGHT, -DOWN).rotated(Vector3.UP, -SIDE) * (DISTANCE * scale)
	if ray != null and (head.origin + basis * place - ray[0]).angle_to(ray[1]) < APART:
		place.x = -place.x
	target = Transform3D(basis * Basis.looking_at(place), head.origin + basis * place)
	cursor = target.origin
	shown = true; _left = SHOWN_SECONDS
	_since_pinch = INF; _armed.clear(); hit = false; _off = INF
	_drop()

## `pinches`: hand -> whether it pinches. True once, when a hold on the mark is full.
func update(ray: Variant, pinches: Dictionary, head: Transform3D, scale: float, delta: float) -> bool:
	var dt := clampf(delta, 0.0, 0.05)
	_since_pinch += dt
	var wanted := false
	var closed := []
	for hand in pinches:
		if not pinches[hand]:
			_down.erase(hand)
			if shown: _armed[hand] = true
			continue
		if not _down.has(hand):
			closed.append(hand)
			wanted = wanted or _since_pinch <= AGAIN_SECONDS
			_since_pinch = 0.0
		_down[hand] = float(_down.get(hand, 0.0)) + dt
		if _down[hand] >= HELD_SECONDS and _down[hand] - dt < HELD_SECONDS: wanted = true
	for hand in _down.keys():
		if not pinches.has(hand): _down.erase(hand)
	if not shown:
		if wanted: offer(ray, head, scale)
		return false
	_aim(ray, scale)
	_off = 0.0 if hit else _off + dt
	_left = SHOWN_SECONDS if hit else _left - dt
	if _left <= 0.0:
		reset(); return false
	if holding and (not pinches.get(_hand, false) or _off > GRACE): _drop()
	if not holding and _off <= GRACE:
		# Only a pinch that closes on the mark: one already held when the eyes arrive is not for it.
		for hand in closed:
			if _armed.get(hand, false):
				holding = true; _hand = hand
	if not holding or not hit: return false
	_elapsed += dt
	progress = minf(1.0, _elapsed / Gesture.HOLD)
	if _elapsed < Gesture.HOLD: return false
	reset()
	return true

func _aim(ray: Variant, scale: float) -> void:
	hit = false
	if ray == null: return
	var origin: Vector3 = target.affine_inverse() * ray[0]
	var direction: Vector3 = target.basis.inverse() * ray[1]
	if direction.z > -0.0001 or origin.z <= 0.0: return
	var point := origin + direction * (-origin.z / direction.z)
	hit = Vector2(point.x, point.y).length() <= Gesture.RADIUS * scale
	if hit: cursor = target * Vector3(point.x, point.y, 0.002 * scale)
