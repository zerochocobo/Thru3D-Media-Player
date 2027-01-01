extends RefCounted
## DualSense effects are per-trigger, whereas OpenXR haptics act on a whole
## hand. Read the zone under the finger and pulse only the corresponding side.
## Java methods never show up in Object.has_method on a headset, so ask the plugin's own list.
const Methods := preload("res://scripts/platform_methods.gd")
const STRIDE := 11
const RELEASE := 8
# Chiaki button bit positions. Both Touch controllers form one DualSense.
# Stick Y conversion is done once in JNI.
const SYMBOLS := ["×","○","□","△"] # bits 0..3
## Which symbols the A, B, X and Y keys are. The left thumb leaves its stick to reach X and Y, so the
## player picks the two keys the game needs most for the right hand.
const LAYOUTS := [[0,1,2,3],[0,2,1,3],[2,3,0,1]]
const SHOULDER_STICK := [[256,1024],[512,2048]]
## The same keys for a computer, which sees an Xbox gamepad (flags of Limelight.h): A, B, X and Y sit
## where cross, circle, square and triangle do, so a layout means the same places on both.
const PC_FACE := 0x1000
const PC_SHOULDER_STICK := [[0x100,0x40],[0x200,0x80]]
var pc := false
var layout := 0
## Changes handed to the console or computer in this session. Diagnostics count them without naming a key.
var changes := 0
var _sent := false
var _last_pad := Vector4i.ZERO
var _last_buttons := 0
var _blocked_buttons := [0,0]
var _wait_neutral := [true,true]

## The bit for key [index] of a hand: lower key, upper key, grip, stick.
func key_bit(side: int, index: int) -> int:
	if index >= 2: return (PC_SHOULDER_STICK if pc else SHOULDER_STICK)[side][index-2]
	return (PC_FACE if pc else 1) << int(LAYOUTS[layout][index if side == 1 else index+2])

static func stick_axis(value: Vector2) -> Vector2i:
	if not value.is_finite(): return Vector2i.ZERO
	var length := value.length()
	if length <= .14: return Vector2i.ZERO
	return Vector2i((value.normalized()*clampf((length-.14)/.86,0.0,1.0)*32767.0).round())

func _publish_xr(platform: Object, epoch: int, mask: int, axes: Vector4i) -> void:
	if _last_buttons == mask and _last_pad == axes: return
	_last_buttons = mask
	_last_pad = axes
	if epoch >= 0 and Methods.supports(platform,"ps5_xr"):
		platform.ps5_xr(epoch,mask,axes.x,axes.y,axes.z,axes.w)
		changes += 1

func _sample_xr(tracker: XRControllerTracker, side: int, sticks: Array) -> int:
	if not tracker:
		_wait_neutral[side] = true
		return 0
	var bits := 0
	var actions := ["ax_button","by_button","grip_click","primary_click"]
	for i in 4:
		if tracker.get_input(actions[i]) == true:
			bits |= key_bit(side,i)
	var stick: Variant = tracker.get_input("primary")
	var point := stick_axis(stick) if stick is Vector2 else Vector2i.ZERO
	if _wait_neutral[side]:
		_blocked_buttons[side] = bits
		if point == Vector2i.ZERO: _wait_neutral[side] = false
		else: return 0
	_blocked_buttons[side] &= bits
	sticks[side] = point
	return bits & ~int(_blocked_buttons[side])

## The left stick pushed all the way presses a key for the player: clicking a VR controller's stick while
## pushing it is awkward. Most games start running with a click of the stick; others while a key is held.
const RUN_KEYS := ["off","stick","circle","shoulder"]
const RUN_FULL := .95
const RUN_KEEP := .8
const RUN_AFTER_MS := 250 # a flick of the stick is not a run
const RUN_CLICK_MS := 120
const RUN_HOLD_MS := 600 # a key let go of sooner counts as a tap, which is a dodge in many games
var run := "off"
var _full_since := -1
var _run_since := -1

func _run_bit() -> int:
	match run:
		"stick": return key_bit(0,3)
		"shoulder": return key_bit(0,2)
		"circle": return (PC_FACE if pc else 1) << 1
	return 0

func _run_key(left: Vector2i, now: int) -> int:
	var reach := Vector2(left).length()/32767.0
	if reach < RUN_KEEP: _full_since = -1
	elif reach >= RUN_FULL and _full_since < 0: _full_since = now
	if _run_since < 0:
		if _full_since < 0 or now-_full_since < RUN_AFTER_MS: return 0
		_run_since = now
	var pressed := now-_run_since
	if run == "stick":
		# One click for each push. The stick has to come back before the next one.
		if pressed >= RUN_CLICK_MS:
			if _full_since < 0: _run_since = -1
			return 0
	elif _full_since < 0 and pressed >= RUN_HOLD_MS:
		_run_since = -1
		return 0
	return _run_bit()

var last := [0,0]
var armed := [false,false]
## This hand points at the keys under the picture: a pull that starts there presses a key, not L2 or R2.
var pointing := [false,false]
## This hand is playing: its controller is there and nothing else has it.
var playing := [false,false]
const RUMBLE_MS := 50
var _rumble_due := 0
var next := [0,0]
var previous := [0,0]

## The console drives a heavy motor in the left grip and a light one in the right. Two separate
## controllers do not share a housing, so each hand also gets part of the other motor. A game made
## for the PS5 plays a separate wave in each grip instead (WAVE is set): each hand gets its own.
const WAVE := 1<<16
static func rumble_strength(motors: int, side: int) -> float:
	var heavy := float(motors >> 8 & 255) / 255.0
	var light := float(motors & 255) / 255.0
	var share := 0.0 if motors & WAVE else .6
	var felt := maxf(heavy,light*share) if side == 0 else maxf(light,heavy*share)
	return 0.0 if felt <= 0.0 else .12 + .88*pow(felt,.75)

## The gamepad connected to the headset vibrates by itself: the plugin only has to be asked often enough.
func shake_gamepad(platform: Object, epoch: int, now: int) -> void:
	if now < _rumble_due or not Methods.supports(platform,"ps5_rumble"): return
	_rumble_due = now + RUMBLE_MS
	platform.ps5_rumble(epoch)

func _shake(devices: Array, platform: Object, epoch: int, now: int, gain: float) -> void:
	if gain <= 0.0 or now < _rumble_due or not Methods.supports(platform,"ps5_rumble"): return
	_rumble_due = now + RUMBLE_MS
	var motors: int = platform.ps5_rumble(epoch)
	if motors <= 0: return
	for i in 2:
		# Overlap the next pulse a little, so a steady rumble has no gaps.
		var felt := rumble_strength(motors,i)
		if playing[i] and felt > 0.0: devices[i].trigger_haptic_pulse("haptic",0.0,gain*felt,RUMBLE_MS*.0016,0.0)

static func amount(value: float) -> int:
	if not is_finite(value) or value <= .03: return 0
	return clampi(roundi(value*255.0),0,255)

# Return 0..8 for the active zone. Weapon resistance ends at the break point.
static func strength(fx: PackedByteArray, side: int, travel: int) -> int:
	if fx.size() != 2*STRIDE or travel <= RELEASE: return 0
	var pos := side * STRIDE
	var kind := fx[pos]
	var base := pos + 1
	match kind:
		0x01,0x02:
			if travel < fx[base] or (kind == 2 and travel > fx[base+1]): return 0
			return ceili(fx[base+(2 if kind == 2 else 1)]/32.0)
		0x21,0x25,0x26:
			var mask := fx.decode_u16(base) & 1023
			var zone := mini(9,travel*10/256)
			if kind == 0x25:
				if not mask or mask == (mask & -mask): return 0
				var start := mask & -mask
				var end := 1 << 9
				while not (mask & end): end >>= 1
				return (fx[base+2] & 7) + 1 if (1<<zone) >= start and (1<<zone) < end else 0
			if not (mask & (1<<zone)): return 0
			if kind == 0x26 and fx[base+8] == 0: return 0
			return 1 + ((fx.decode_u32(base+2) >> (zone*3)) & 7)
	return 0

func reset(platform: Object, epoch: int) -> void:
	_publish_xr(platform,epoch,0,Vector4i.ZERO)
	_wait_neutral.fill(true)
	_blocked_buttons.fill(0)
	if _sent:
		if epoch >= 0 and Methods.supports(platform,"ps5_triggers"):
			platform.ps5_triggers(epoch,0,0)
	_sent = false
	_full_since = -1
	_run_since = -1
	_rumble_due = 0
	for i in 2:
		armed[i] = false
		pointing[i] = false
		playing[i] = false
		last[i] = 0
		next[i] = 0
		previous[i] = 0

func update(app: Node, platform: Object, epoch: int, now: int, gain: float) -> void:
	playing.fill(false)
	if not Methods.supports(platform,"ps5_triggers"): return
	var devices := [app.left_controller,app.right_controller]
	var mask := 0
	var sticks := [Vector2i.ZERO,Vector2i.ZERO]
	for i in 2:
		var hand := "left_hand" if i == 0 else "right_hand"
		var controller: XRController3D = devices[i]
		if not controller or not controller.get_is_active() or not controller.get_has_tracking_data() \
				or app._gripless(hand) or not app._controller_allowed(hand) or (app.hand_lock and app.hand_lock.blocked(hand)):
			_wait_neutral[i] = true
			armed[i] = false
			last[i] = 0
			continue
		playing[i] = true
		var tracker := XRServer.get_tracker(controller.tracker) as XRControllerTracker
		mask |= _sample_xr(tracker,i,sticks)
		var value: Variant = tracker.get_input("trigger") if tracker else null
		var level := amount(value) if value is float else 0
		# Never fire the shot that closed the controls or recaptured focus.
		if value is float and level <= RELEASE: armed[i] = true
		if pointing[i] and last[i] == 0: armed[i] = false
		last[i] = level if armed[i] else 0
	if run != "off": mask |= _run_key(sticks[0],now)
	_publish_xr(platform,epoch,mask,Vector4i(sticks[0].x,sticks[0].y,sticks[1].x,sticks[1].y))
	_shake(devices,platform,epoch,now,gain)
	if last[0] == 0 and last[1] == 0 and not _sent: return
	var effects: Variant = platform.ps5_triggers(epoch,last[0],last[1])
	_sent = last[0] > 0 or last[1] > 0
	for i in 2:
		var pressure: int = strength(effects,i,last[i]) if effects is PackedByteArray else 0
		if pressure and gain > 0 and (not previous[i] or now >= next[i]):
			var mode: int = effects[i * STRIDE]
			var pulse := mode == 0x26
			var interval := clampi(1000 / maxi(1,int(effects[i*STRIDE+9])),22,180) if pulse else 100
			var duration := minf(.038,interval*.0007)
			devices[i].trigger_haptic_pulse("haptic",0.0,gain*(.10+pressure*.085),duration,0.0)
			next[i] = now + interval
		previous[i] = pressure
