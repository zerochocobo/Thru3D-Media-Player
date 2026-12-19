extends RefCounted
## PICO can consume a Bluetooth mouse in the spatial runtime instead of delivering
## MotionEvents to the app window. Read its independent OpenXR tracker in that case.
const TRACKER := "/user/mouse"
const PROFILE := "/interaction_profiles/android/mouse_interaction_android"
const DEVICE := -20
const BUTTONS := [&"mouse_left", &"mouse_right", &"mouse_middle"]
const QUIET_MS := 550

var buttons := 0
var _last := Vector3.ZERO
var _armed := false
var _active := false
var _until := 0
var _reported := {}
var _channels := {}

## Some runtimes also send Android events. Pick the first working source separately
## for motion, clicks and scrolling, so a hover cannot disable OpenXR clicks.
func accepts(kind: String, xr: bool) -> bool:
	if not _channels.has(kind): _channels[kind] = xr
	return _channels[kind] == xr

func busy() -> bool:
	return buttons != 0 or Time.get_ticks_msec() < _until

func reset() -> void:
	_last = Vector3.ZERO
	_armed = false
	_active = false
	buttons = 0
	_until = 0
	_channels.clear()

func _report(phase: String) -> void:
	if _reported.has(phase): return
	_reported[phase] = true
	preload("res://scripts/diagnostic_log.gd").record("xr_mouse", {"phase": phase})

## Compare in tracking space. A recenter, head turn or a static pose on connection
## must not take the pointer away from a controller or pinch.
func poll(tracker: XRPositionalTracker, basis: Basis, head: Transform3D, pointer: RefCounted, send: Callable, remote := false) -> void:
	if tracker == null or tracker.get_tracker_profile() != PROFILE:
		if _active:
			if buttons: send.call({"kind": "mouse", "device": DEVICE, "buttons": 0})
			if _channels.values().has(true): pointer.release()
			reset()
		return
	_active = true
	_report("profile")
	var direction := Vector3.ZERO
	if tracker.has_pose("mouse_ray"):
		var pose := tracker.get_pose("mouse_ray")
		if pose.has_tracking_data and pose.tracking_confidence != XRPose.XR_TRACKING_CONFIDENCE_NONE and pose.transform.is_finite():
			direction = -pose.transform.basis.z.normalized()
	var moved := false
	var previous := _last
	if direction != Vector3.ZERO:
		_report("pose")
		moved = _last != Vector3.ZERO and not direction.is_equal_approx(_last)
		_last = direction
	var mask := 0
	for i in BUTTONS.size():
		if tracker.get_input(BUTTONS[i]) == true: mask |= 1 << i
	var scroll: Variant = tracker.get_input("mouse_scroll")
	var wheel: bool = scroll is Vector2 and scroll.is_finite() and scroll != Vector2.ZERO
	# Wait for neutral on focus/connection. Never replay a held button after pause.
	if mask == 0: _armed = true
	var click := _armed and mask != buttons and accepts("mouse", true)
	var turn := wheel and accepts("mouse_scroll", true)
	var motion := moved and accepts("mouse_motion", true)
	if not (motion or click or turn): return
	_until = Time.get_ticks_msec() + QUIET_MS
	if motion: _report("motion")
	if remote:
		# Compare the two tracking-space directions in the same basis. Head motion
		# alone must never move a remote cursor or claim the headset's local pointer.
		if motion:
			var local := head.basis.inverse() * basis
			var from := local * previous
			var to := local * direction
			var step := Vector2(wrapf(atan2(to.x,-to.z)-atan2(from.x,-from.z),-PI,PI),
				asin(clampf(from.y,-1,1))-asin(clampf(to.y,-1,1)))
			step /= deg_to_rad(preload("res://scripts/mouse_pointer.gd").DEGREES_PER_COUNT)
			send.call({"kind":"mouse_motion","device":DEVICE,"dx":step.x,"dy":step.y})
	elif direction != Vector3.ZERO and (motion or not _channels.has("mouse_motion") or _channels.mouse_motion):
		pointer.aim(basis * direction, head)
	elif turn: pointer.press(head)
	if click:
		buttons = mask
		_report("button")
		send.call({"kind": "mouse", "device": DEVICE, "buttons": mask})
	if turn:
		_report("scroll")
		send.call({"kind": "mouse_scroll", "device": DEVICE, "vertical": scroll.y, "horizontal": scroll.x})
