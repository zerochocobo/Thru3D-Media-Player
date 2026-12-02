extends RefCounted
## Space lock (2026-12-02, user request): an immersive sphere stays where the head was when it
## locked, so head movement shows parallax instead of carrying the picture along. The whole
## picture moves as if it were [radius] metres away; the source has no depth to do better.
## Position and depth/zoom offsets are suspended while locked (kept, not cleared) and the radius
## is frozen, so only real head movement moves the viewer off the sphere's centre.
const DEFAULT_RADIUS := 3.0
## A smaller sphere bends the picture violently for an ordinary lean.
const MIN_RADIUS := 1.5
const MAX_RADIUS := 50.0
## The lock is hard: the sphere never follows the head (2026-12-02, the user walked forward and
## the picture backed away like an unlocked one). Walking out through the picture is allowed too:
## the user asked for it. Only recentering moves the anchor.
## Automatic focus may not have measured when the lock is taken: its first measurement within
## this window, while the head is still at the anchor, becomes the radius.
const PENDING_MS := 4000
const PENDING_HEAD_METRES := 0.05

var enabled := false
var anchor: Variant = null # world position of the sphere's centre, or null until captured
var radius := DEFAULT_RADIUS
var _pending_until := 0
var _last_ms := -1

static func clamp_radius(metres: float) -> float:
	if not is_finite(metres) or metres <= 0.0: return DEFAULT_RADIUS
	return clampf(metres, MIN_RADIUS, MAX_RADIUS)

func capture(head: Vector3, metres: float, pending: bool, now: int = Time.get_ticks_msec()) -> void:
	anchor = head
	radius = clamp_radius(metres)
	_pending_until = now + PENDING_MS if pending else 0
	_last_ms = now

func release() -> void:
	anchor = null
	_pending_until = 0
	_last_ms = -1

func pending(now: int = Time.get_ticks_msec()) -> bool:
	return _pending_until > 0 and now < _pending_until

## A measured distance replaces the default only while the head has not left the anchor: the
## picture then cannot slide when the radius changes.
func offer_radius(metres: float, head: Vector3, now: int = Time.get_ticks_msec()) -> bool:
	if not pending(now) or anchor == null or not is_finite(metres) or metres <= 0.0: return false
	_pending_until = 0
	if head.distance_to(anchor) > PENDING_HEAD_METRES: return false
	radius = clamp_radius(metres)
	return true

## The sphere's centre for this head position.
func centre(head: Vector3, now: int = Time.get_ticks_msec()) -> Vector3:
	if anchor == null:
		anchor = head; _last_ms = now
		return head
	_last_ms = now
	return anchor
