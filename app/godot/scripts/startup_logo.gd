extends "res://scripts/main_logo.gd"

const LogoLayer := preload("res://scripts/logo_layer.gd")
const LaunchProgress := preload("res://scripts/launch_progress.gd")

signal finished

const HOLD_SECONDS := 1.2
const FADE_SECONDS := 0.25
## Compiling a large scene took about ten seconds on PICO 4. Past this the library opens anyway.
const PREPARE_LIMIT_MS := 30000
var ready_to_present: Callable
var interrupted: Callable
## True while the room behind the logo is still being read or compiled: the logo waits for it, so that the
## library opens in a finished room and no black veil follows it (user, 2027-01-02).
var preparing: Callable
## How much of its shaders is compiled, 0 to 1, and -1 while the room is still being read.
var compiled: Callable
## Opens the library while the logo is still there. Built after the logo had gone, the first one left the
## viewer in the dark with a full progress bar just seen: about two seconds on Space Pro (2027-01-02).
var opening: Callable
var _opened := false
var elapsed := 0.0
var _layer: OpenXRCompositionLayerQuad
var _progress: LaunchProgress
var _waiting := false
var _waiting_since := 0
var _waited := false

## [seen]: seconds the viewer already had the logo in the launch scene. Seen long enough, it only stays
## until the menu is there: building the menu can take seconds, and nothing else is in view meanwhile.
func _init(seen := 0.0) -> void:
	super()
	elapsed = HOLD_SECONDS + FADE_SECONDS if seen >= HOLD_SECONDS else seen

func _ready() -> void:
	name = "StartupLogo"
	position = Vector3(0, 0, -1.8)
	(material_override as StandardMaterial3D).no_depth_test = true
	# In front of the shader veil as well, where the eye buffers draw the logo.
	material_override.render_priority = Material.RENDER_PRIORITY_MAX
	_layer = LogoLayer.over(self, get_parent() as Node3D, TEXTURE)
	if preparing.is_valid():
		_progress = LaunchProgress.new()
		add_child(_progress)
		LaunchProgress.enter(LaunchProgress.SCENE)
		_progress.refresh()
		_progress.sharpen(get_parent() as Node3D)

func _process(delta: float) -> void:
	_follow_progress(delta)
	# Count visible frames only: OpenXR may start before the user wears the headset.
	if not _opened and interrupted.is_valid() and interrupted.call():
		_finish()
		return
	if ready_to_present.is_valid() and not ready_to_present.call(): return
	if _prepares() and elapsed >= HOLD_SECONDS:
		elapsed = HOLD_SECONDS # having waited, it fades while the bar fills up
		return
	if not _opened and opening.is_valid() and elapsed >= HOLD_SECONDS:
		_opened = true
		opening.call()
		return
	if elapsed >= HOLD_SECONDS + FADE_SECONDS:
		_finish()
		return
	elapsed += minf(delta, 0.1)
	if not _waited: elapsed = minf(elapsed, HOLD_SECONDS) # the fade waits for the room as well
	var material := material_override as StandardMaterial3D
	material.albedo_color.a = 1.0 - clampf((elapsed - HOLD_SECONDS) / FADE_SECONDS, 0.0, 1.0)
	if material.albedo_color.a < 1.0 and is_instance_valid(_layer): _layer.give_back()
	if _progress: _progress.fade(material.albedo_color.a)
	if elapsed >= HOLD_SECONDS + FADE_SECONDS: _finish()

## Asked from the first frame; once over, the wait does not come back: the logo may already be fading.
func _prepares() -> bool:
	if _waited: return false
	var now := Time.get_ticks_msec()
	var wanted: bool = preparing.is_valid() and preparing.call()
	if wanted and not _waiting:
		_waiting = true
		_waiting_since = now
	if wanted and now - _waiting_since < PREPARE_LIMIT_MS: return true
	_waited = true
	if _progress: LaunchProgress.finish(not wanted)
	if _waiting:
		DiagnosticLog.record("startup_scene", {"waited_ms": now - _waiting_since, "ready": not wanted,
			"first": LaunchProgress.first, "stages": LaunchProgress.took})
	return false

func _follow_progress(delta: float) -> void:
	if _progress == null: return
	var part: float = compiled.call() if compiled.is_valid() else -1.0
	if part >= 0.0: LaunchProgress.enter(LaunchProgress.SHADERS)
	LaunchProgress.advance(delta, part)
	_progress.refresh()

func _finish() -> void:
	set_process(false)
	# Opened from outside or called away: these times are no measure for the next launch.
	if _progress: LaunchProgress.finish(false)
	finished.emit()
	if is_instance_valid(_layer): _layer.queue_free()
	if _progress: _progress.give_back()
	hide()
	queue_free()
