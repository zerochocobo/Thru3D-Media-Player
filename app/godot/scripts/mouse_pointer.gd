extends RefCounted
## An external mouse aims for the right hand. Its moves turn a ray that starts at the head and
## stays put in the room, like a cursor on a wall: turning the head does not drag it along until
## it would leave the view, where it waits at the edge. A real controller button hands aiming
## back to the controllers; the next mouse move takes it again from where the cursor was.
const HAND := "right_hand"
## Android reports accelerated pointer pixels; about 0.05° each crosses a menu in a short swipe.
const DEGREES_PER_COUNT := 0.05
## The cursor never strays further than this from the view centre.
const MAX_OFF_VIEW := deg_to_rad(48.0)
const MAX_PITCH := deg_to_rad(85.0)

var owning := false
var _yaw := 0.0
var _pitch := 0.0
var _placed := false

## OpenXR supplies an absolute direction, already accelerated by the runtime.
func aim(value: Vector3, head: Transform3D) -> void:
	if not value.is_finite() or value.is_zero_approx(): return
	_aim(value)
	_placed = true
	owning = true
	_keep_in_view(head)

## A mouse move of (dx, dy) pointer counts; +y moves the cursor down as on a desktop.
func move(dx: float, dy: float, head: Variant) -> void:
	if not head is Transform3D or not is_finite(dx) or not is_finite(dy): return
	if not _placed: _aim(-head.basis.z); _placed = true
	owning = true
	_yaw -= deg_to_rad(dx * DEGREES_PER_COUNT)
	_pitch = clampf(_pitch - deg_to_rad(dy * DEGREES_PER_COUNT), -MAX_PITCH, MAX_PITCH)
	_keep_in_view(head)

## A mouse button: the cursor takes over where it was, or at the view centre the first time.
func press(head: Variant) -> void:
	if not head is Transform3D: return
	if not _placed: _aim(-head.basis.z); _placed = true
	owning = true
	_keep_in_view(head)

func release() -> void:
	owning = false

## Forget the cursor (mouse gone): the next mouse starts at the view centre.
func reset() -> void:
	owning = false; _placed = false

func direction() -> Vector3:
	return Basis(Vector3.UP, _yaw) * Basis(Vector3.RIGHT, _pitch) * Vector3.FORWARD

## [origin, direction] from the head, or null while another input aims.
func ray(head: Variant) -> Variant:
	if not owning or not head is Transform3D: return null
	_keep_in_view(head)
	return [head.origin, direction()]

func _aim(value: Vector3) -> void:
	value = value.normalized()
	_pitch = clampf(asin(clampf(value.y, -1.0, 1.0)), -MAX_PITCH, MAX_PITCH)
	_yaw = atan2(-value.x, -value.z)

func _keep_in_view(head: Transform3D) -> void:
	var forward := (-head.basis.z).normalized()
	var current := direction()
	var angle := current.angle_to(forward)
	if angle <= MAX_OFF_VIEW or not forward.is_finite(): return
	_aim(forward.slerp(current, MAX_OFF_VIEW / angle))
