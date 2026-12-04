extends RefCounted
## One launch with the runtime's own hand ray and pinch (XR_EXT_hand_interaction) on PICO, where the
## joint recognizer is the default because that extension cost PICO 4 / 4 Pro / 4 Ultra their
## controller poses. OpenXR fixes its extensions at start, so trying is a restart the player arms
## (HandTrial.kt, layer_extensions.cpp). Nothing is saved: any other launch is a compatible one.
## A trial in which nobody manages to point and select within GUARD_MS restarts normally.
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const GUARD_MS := 20000
## The plugin's hand_trial_state(): UNAVAILABLE is a trial launch whose runtime lacks the extension.
enum {COMPATIBLE, UNAVAILABLE, TRIAL}
var offered := false
var state := COMPATIBLE
var confirmed := false
var expired := false
var _plugin: Object
var _waited := 0.0
var _distrusted := {}

func start(plugin: Object, pico: bool) -> void:
	_plugin = plugin
	if not (pico and PlatformMethods.supports(plugin, "arm_hand_trial") and PlatformMethods.supports(plugin, "hand_trial_state")): return
	state = clampi(int(plugin.hand_trial_state()), COMPATIBLE, TRIAL)
	if state != COMPATIBLE: Log.record("hand_trial", {"phase": "start", "enabled": state == TRIAL})
	# PICO OS 6 (Space Pro) only: on PICO 4 / 4 Ultra the trial lost the controllers (HandTrial.offered).
	# Where gaze and pinch is on (gaze_pinch.gd) every launch already has the runtime's hand
	# interaction, so there is nothing to try and no entry.
	if PlatformMethods.supports(plugin, "gaze_pinch_state") and int(plugin.gaze_pinch_state()) != 0: return
	offered = state != COMPATIBLE or (PlatformMethods.supports(plugin, "hand_trial_offered") and bool(plugin.hand_trial_offered()))

func active() -> bool: return state == TRIAL

## Time counts only while the player has input focus. True once, when the guard runs out.
func tick(delta: float, focused: bool) -> bool:
	if state != TRIAL or confirmed or expired or not focused or not is_finite(delta): return false
	_waited += clampf(delta, 0.0, 0.1)
	if _waited * 1000.0 < GUARD_MS: return false
	expired = true
	Log.record("hand_trial", {"phase": "timeout"})
	return true

## A select pressed along a tracked ray, from a hand or a controller: pointing works in this run.
func confirm(source: String, provider: String) -> void:
	if state != TRIAL or confirmed or expired: return
	confirmed = true
	Log.record("hand_trial", {"phase": "confirmed", "source": source, "provider": provider, "ms": int(_waited * 1000.0)})

## hand_pointer.gd stops trusting a hand profile that stays silent while joints are tracked and
## returns to the joint recognizer for the run: the trial then tells nothing about that hand.
func audit(hand: String, trusted: bool) -> void:
	if state != TRIAL or trusted or _distrusted.has(hand): return
	_distrusted[hand] = true
	Log.record("hand_trial", {"phase": "distrusted", "hand": hand, "ms": int(_waited * 1000.0)})

## Right before the restart that should be the trial; false restarts into a compatible launch.
func arm() -> bool:
	var armed := offered and bool(_plugin.arm_hand_trial())
	Log.record("hand_trial", {"phase": "request", "armed": armed})
	return armed

func snapshot() -> Dictionary:
	return {"offered": offered, "state": ["compatible", "unavailable", "trial"][state], "confirmed": confirmed,
		"expired": expired, "waited_ms": int(_waited * 1000.0), "distrusted": _distrusted.keys()}
