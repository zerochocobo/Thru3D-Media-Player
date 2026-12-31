extends RefCounted
## The right VR controller as the motion sensors of a DualSense: how fast it turns, what it would feel
## as pull, and which way it lies. Sent only when the viewer chose it; otherwise the console sees a pad
## lying still, as before. X is to the right, Y out of the pad's face, Z to the player, in OpenXR too.
const Methods := preload("res://scripts/platform_methods.gd")
const GRAVITY := 9.80665
## A hand resting in the lap is no way to hold a pad: past this only its heading becomes the middle.
const LEVEL_LIMIT := deg_to_rad(50)
## Pointing at a key under the picture is slow. A swing that crosses the keys goes on.
const POINTING_SPEED := 1.5 # rad/s
const GAP := .1 # seconds without a sample after which speed starts afresh

var enabled := false
## Times the middle was set in this session, for diagnostics.
var centred := 0
var _sent := false
var _due := true
var _whole := false # the game asked: take the pose as it is, however it is held
var _asked := -1 # the console's count of such requests
var _lean := Quaternion.IDENTITY # from the controller to a pad that was level at the middle
var _heading := Quaternion.IDENTITY
var _lying := Quaternion.IDENTITY # the pad in the room, last known
var _resting := false
var _known := false
var _last := Transform3D.IDENTITY
var _speed := Vector3.ZERO
var _pull := Vector3.ZERO

## Which way [held] points along the floor. Close to upright, its face tells instead of its nose.
static func heading(held: Quaternion) -> Quaternion:
	var ahead := held * Vector3.FORWARD
	if absf(ahead.y) > .9: ahead = held * Vector3.UP * -signf(ahead.y)
	return Quaternion(Vector3.UP,atan2(-ahead.x,-ahead.z))

func reset(platform: Object, epoch: int) -> void:
	if _sent and epoch >= 0 and Methods.supports(platform,"ps5_motion"):
		platform.ps5_motion(epoch,PackedFloat32Array())
	_sent = false
	_due = true
	_whole = false
	_resting = false
	_known = false
	_heading = Quaternion.IDENTITY
	_lying = Quaternion.IDENTITY

func _centre(held: Quaternion) -> void:
	_heading = heading(held)
	var level := _whole or (held * Vector3.UP).angle_to(Vector3.UP) <= LEVEL_LIMIT
	_lean = held.inverse() * _heading if level else Quaternion.IDENTITY
	_due = false
	_whole = false
	centred += 1

## [pose] is null while the hand is not playing. [pointing]: its ray is on a key under the picture.
func update(platform: Object, epoch: int, pose: XRPose, pointing: bool, delta: float) -> void:
	if not enabled or epoch < 0 or not Methods.supports(platform,"ps5_motion"): return
	var turning := Vector3.ZERO
	var felt := Vector3.UP * GRAVITY
	if pose:
		var now := pose.transform
		var held := now.basis.get_rotation_quaternion()
		var follows := _known and delta > .001 and delta < GAP
		var spin := pose.angular_velocity
		var speed := pose.linear_velocity
		if follows:
			# A headset that leaves the speeds out: take them from the way covered.
			if spin == Vector3.ZERO:
				var step := held * _last.basis.get_rotation_quaternion().inverse()
				if step.w < 0.0: step = -step
				spin = Vector3(step.x,step.y,step.z) * 2.0 / delta
			if speed == Vector3.ZERO: speed = (now.origin - _last.origin) / delta
			# A difference of speeds is noisy. Half of the last one keeps shakes sharp.
			_pull = _pull.lerp((speed - _speed) / delta,.5)
		else: _pull = Vector3.ZERO
		_known = true
		_last = now
		_speed = speed
		_resting = pointing and (_resting or spin.length() < POINTING_SPEED)
		if not _resting:
			if _due: _centre(held)
			_lying = held * _lean
			turning = spin
			felt += _pull
	else:
		_known = false
		# Nothing was held yet: say nothing rather than guess.
		if _due: return
	var pad := _lying.inverse()
	turning = pad * turning
	felt = pad * felt / GRAVITY
	var lying := (_heading.inverse() * _lying).normalized()
	_sent = true
	var asked: int = platform.ps5_motion(epoch,PackedFloat32Array([turning.x,turning.y,turning.z,
		felt.x,felt.y,felt.z,lying.x,lying.y,lying.z,lying.w]))
	if asked < 0: return
	if _asked >= 0 and asked != _asked:
		_due = true
		_whole = true
	_asked = asked
