extends RefCounted
## Space lock (2026-12-02, user request): an immersive sphere stays where the head was when it
## locked, so head movement shows parallax instead of carrying the picture along. The whole
## picture moves as if it were [radius] metres away; the source has no depth to do better.
## Position and depth/zoom offsets are suspended while locked (kept, not cleared) and the radius
## is the lock distance the viewer chose, so only real head movement moves the viewer off the
## sphere's centre.
## Lock distance (2026-12-11): the user found the lock too insensitive. A 3 m sphere turns a 0.3 m
## lean into a tenth of its radius (4XVR's far end, 3 m, felt the same); people in VR video stand
## about a metre away, so the default is 1 m and the viewer sets the sensitivity (Settings →
## Screen). 4XVR goes down to 0.18 m, where a small head movement bends the picture badly.
const DEFAULT_RADIUS := 1.0
const MIN_RADIUS := 0.3
const MAX_RADIUS := 3.0
## The lock is hard: the sphere never follows the head (2026-12-02, the user walked forward and
## the picture backed away like an unlocked one). Walking out through the picture is allowed too:
## the user asked for it. Only recentering moves the anchor.

var enabled := false
var anchor: Variant = null # world position of the sphere's centre, or null until captured
var radius := DEFAULT_RADIUS

static func clamp_radius(metres: float) -> float:
	if not is_finite(metres) or metres <= 0.0: return DEFAULT_RADIUS
	return clampf(metres, MIN_RADIUS, MAX_RADIUS)

func capture(head: Vector3) -> void:
	anchor = head

func release() -> void:
	anchor = null

## The sphere's centre for this head position.
func centre(head: Vector3) -> Vector3:
	if anchor == null: anchor = head
	return anchor
