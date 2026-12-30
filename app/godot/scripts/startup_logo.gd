extends "res://scripts/main_logo.gd"

const LogoLayer := preload("res://scripts/logo_layer.gd")

signal finished

const HOLD_SECONDS := 1.2
const FADE_SECONDS := 0.25
var ready_to_present: Callable
var interrupted: Callable
var elapsed := 0.0
var _layer: OpenXRCompositionLayerQuad

## [seen]: seconds the viewer already had the logo in the launch scene. Seen long enough, it only stays
## until the menu is there: building the menu can take seconds, and nothing else is in view meanwhile.
func _init(seen := 0.0) -> void:
	super()
	elapsed = HOLD_SECONDS + FADE_SECONDS if seen >= HOLD_SECONDS else seen

func _ready() -> void:
	name = "StartupLogo"
	position = Vector3(0, 0, -1.8)
	(material_override as StandardMaterial3D).no_depth_test = true
	_layer = LogoLayer.over(self, get_parent() as Node3D, TEXTURE)

func _process(delta: float) -> void:
	# Count visible frames only: OpenXR may start before the user wears the headset.
	if interrupted.is_valid() and interrupted.call():
		_finish()
		return
	if ready_to_present.is_valid() and not ready_to_present.call(): return
	if elapsed >= HOLD_SECONDS + FADE_SECONDS:
		_finish()
		return
	elapsed += minf(delta, 0.1)
	var material := material_override as StandardMaterial3D
	material.albedo_color.a = 1.0 - clampf((elapsed - HOLD_SECONDS) / FADE_SECONDS, 0.0, 1.0)
	if material.albedo_color.a < 1.0 and is_instance_valid(_layer): _layer.give_back()
	if elapsed >= HOLD_SECONDS + FADE_SECONDS: _finish()

func _finish() -> void:
	set_process(false)
	finished.emit()
	if is_instance_valid(_layer): _layer.queue_free()
	hide()
	queue_free()
