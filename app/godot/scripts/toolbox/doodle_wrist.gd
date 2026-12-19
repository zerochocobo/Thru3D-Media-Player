extends RefCounted
## Wrist and head are world-space poses. The wrist places the palette, the two
## eyes supply its reading direction. Grip and optical joint axes need not agree.
const SCALE := .27
# The full palette extends 12 cm below its centre. Leave another 10 cm for
# the fingers / controller above the tracked wrist or grip, in view space.
const LIFT := .22
const LOST_SECONDS := .16
const REVEAL_SECONDS := .12
var _pose: Variant
var _lost := 0.
var _lowered := false
var _reveal := 0.

func reset() -> void:
	_pose = null
	_lost = 0.
	_lowered = false
	_reveal = 0.

func step(head: Variant, delta: float, wrist: Variant, drawing: bool, right: bool, aiming: bool) -> Variant:
	if drawing:
		_reveal = REVEAL_SECONDS
		_pose = null
		return null
	_reveal = maxf(0, _reveal - delta)
	if _reveal > 0: return null
	if not head is Transform3D or not head.is_finite():
		_pose = null
		return null
	if not wrist is Transform3D or not wrist.is_finite():
		_lost += delta
		if _lost >= LOST_SECONDS: _pose = null
		return _pose
	_lost = 0.
	var unit := XRServer.world_scale
	var view: Basis = head.basis.orthonormalized()
	var reach: Vector3 = (wrist.origin - head.origin) / unit
	# A relaxed arm tucks the palette away. A small dead band stops the lower
	# edge of the tracking volume toggling it in and out at every sample.
	var height := reach.dot(view.y)
	_lowered = height < (-.44 if _lowered else -.51)
	if _lowered or reach.dot(view.z) > -.08 or reach.length() > 1.15:
		_pose = null
		return null
	var offset := Vector3(.04 if right else -.04, LIFT, -.052)
	var center: Vector3 = wrist.origin + view * (offset * unit)
	var towards: Vector3 = head.origin - center
	if towards.length() < .29 * unit:
		_pose = null
		return null
	var target := Transform3D(Basis.looking_at(-towards.normalized(), view.y), center)
	if _pose != null:
		var distance := center.distance_to(_pose.origin) / unit
		# Freeze the target under the pointing hand, then follow deliberate moves.
		if aiming and distance < .018 and _pose.basis.z.normalized().dot(target.basis.z) > .995: return _pose
		if distance < .18 and delta > 0:
			var speed := lerpf(9. if aiming else 16., 42., smoothstep(.012, .10, distance))
			var previous: Transform3D = _pose.orthonormalized()
			target = previous.interpolate_with(target, 1. - exp(-delta * speed))
	target.basis = target.basis.scaled(Vector3.ONE * (unit * SCALE))
	_pose = target
	return target
