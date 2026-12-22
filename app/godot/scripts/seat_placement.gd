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

## The attic and cabin move the room to the viewer when seating. Only the
## tilt moves tracking. Share its angle for this run, never its origin.
signal view_relocated(previous: Transform3D, current: Transform3D)
var view_tilt_degrees := 0
var _rig: Node3D
var _camera: Node3D
var _room: Node3D
var _level: Variant = null

func configure(rig: Node3D, camera: Node3D) -> void:
	_rig = rig
	_camera = camera

func set_view_tilt(degrees: int) -> void:
	var value := clampi(degrees, 0, 90)
	if not _room or value == view_tilt_degrees: return
	view_tilt_degrees = value
	_apply_tilt(false)

## A full recenter must use the uncorrected heading even at 90 degrees.
func level_head(head: Transform3D) -> Transform3D:
	return _level * _camera.transform if _level != null else head

func present(room: Node3D, recenter := false) -> void:
	if room == _room and not recenter: return
	_room = room
	_apply_tilt(true)

func _apply_tilt(reseat: bool) -> void:
	var previous := _rig.global_transform
	if _room and view_tilt_degrees > 0:
		if _level == null: _level = previous
		elif reseat: _rig.global_transform = _level
		pitch_view(_rig, _camera, _level.basis, _room.global_basis.x, view_tilt_degrees)
	else:
		if _level == null: return
		_rig.global_transform = _level
		_level = null
	view_relocated.emit(previous, _rig.global_transform)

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
