extends RefCounted
## Local eye offsets from each model's seated reference. Never feed tracked
## movement back into placement once the viewer has settled.
const POSTURES := ["sit", "recline", "lie"]
const STABLE_MS := 180
const MAX_WAIT_MS := 900
const POSITION_TOLERANCE := .03
const HEADING_TOLERANCE := .08727 # five degrees

static func offset(posture: String) -> Vector3:
	match posture:
		"recline": return Vector3(0, -.14, -.18)
		"lie": return Vector3(0, -.29, -.31)
	return Vector3.ZERO

## Project the head's right axis when the viewer looks straight up. Looking
## slightly past the zenith must not spin the room through half a turn.
static func upright(basis: Basis) -> Basis:
	var forward := -basis.z
	forward.y = 0.
	if forward.length_squared() < .0625: forward = Vector3.UP.cross(basis.x)
	return Basis.looking_at(forward.normalized(), Vector3.UP)

## Rotate tracking around the viewer's eyes. Use a fixed horizontal axis and
## the level basis so looking around or adjusting the angle never adds roll.
static func pitch_view(rig: Node3D, camera: Node3D, level: Basis, right: Vector3, degrees: int) -> void:
	var eye := camera.global_position
	rig.global_basis = Basis(right, -deg_to_rad(degrees)) * level
	rig.global_position += eye - camera.global_position

var _start := -1
var _since := -1
var _sample := Transform3D.IDENTITY

func reset() -> void:
	_start = -1
	_since = -1

## Compare against the beginning of the interval so slow drift counts too.
func ready(pose: Variant, now: int) -> bool:
	if not pose is Transform3D or not pose.is_finite():
		reset()
		return false
	if _start < 0: _start = now
	var facing := upright(pose.basis)
	if _since < 0 or pose.origin.distance_to(_sample.origin) > POSITION_TOLERANCE \
			or facing.z.angle_to(_sample.basis.z) > HEADING_TOLERANCE:
		_sample = Transform3D(facing, pose.origin)
		_since = now
	return now - _since >= STABLE_MS or now - _start >= MAX_WAIT_MS
