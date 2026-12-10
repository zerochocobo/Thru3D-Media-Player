extends Node
## Dream Pro on the community VR700 runtime: its 1465x1536 eye target leaves everything soft on 1832x1920
## panels. Gives Qualcomm SXR the eye images as drawn (native/sxr-layer), at a raised render scale. Only
## main.gd's VR700 branch makes one. The runtime composites extra layers into the images this replaces, so
## while [QiyuController.sharp] everything stays in the eye buffer. Passthrough, which that runtime lacks, lays
## the same images over SXR's picture from the headset's tracking cameras,
## or from the MIX's colour ones.
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const Quality := preload("res://scripts/display_quality.gd")
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
const Trial := preload("res://scripts/qiyu_sxr_trial.gd")
## The runtime loads SXR some time after the session starts.
const PREPARE_FRAMES := 72
const PREPARE_TRIES := 10
const CAMERA := "android.permission.CAMERA"
const COLOR_MODELS := ["A081", "A091"]
## Left behind by a run that the colour cameras took down: no more colour in this version.
const COLOR_MARKER := "user://qiyu_color2_%s"
var platform: Object
var display: RefCounted
var _trial := Trial.new()
var _ready_native := false
var _tries := 0
var _frames := 0
var _focused := true
var _room := false
var _color := false
var _color_trial := Trial.new(color_marker())

## Before any frame, and before anything asks for composition layers.
static func start(parent: Node, platform: Object, display: RefCounted, settings: ConfigFile, path: String, choice: int, low_end: bool) -> void:
	QiyuController.sharp_supported = PlatformMethods.supports(platform, "qiyu_sxr_supported") and platform.qiyu_sxr_supported()
	if not QiyuController.sharp_supported:
		DiagnosticLog.record("qiyu_sxr", {"state": "off", "reason": "unrecognised SXR library"})
		return
	if not QiyuController.sharp_wanted(settings): return
	var failures := Trial.take_failure()
	if failures >= 2:
		settings.set_value("video", QiyuController.SHARP_KEY, false)
		settings.save(path)
		DiagnosticLog.record("qiyu_sxr", {"state": "off", "reason": "the last two runs ended during their trial"})
		return
	if failures == 1: DiagnosticLog.record("qiyu_sxr", {"state": "kept", "reason": "last run ended during its trial"})
	QiyuController.sharp = true
	display.render_scale = Quality.render_scale(choice, low_end, true)
	display.xr.render_target_size_multiplier = display.render_scale
	var node := new()
	node.platform = platform
	node.display = display
	display.room = node
	node.name = "QiyuSxr"
	parent.add_child(node)

static func color_marker() -> String: return COLOR_MARKER % ProjectSettings.get_setting("application/config/version", "")

## Whether passthrough tries the colour cameras.
func choose_color(model: String) -> void:
	_color = COLOR_MODELS.any(func(name): return model.contains(name)) and not FileAccess.file_exists(color_marker())
	DiagnosticLog.record("qiyu_sxr", {"color": _color})

func _ready() -> void:
	choose_color(OS.get_model_name())
	RenderingServer.frame_post_draw.connect(_frame_drawn)
	get_window().focus_exited.connect(_suspend)
	get_window().focus_entered.connect(func(): _focused = true)

## Passthrough (xr_display.gd). Black until the user lets the player use the cameras.
func show_room(on: bool) -> void:
	if on and not _room: OS.request_permission(CAMERA)
	_room = on
	if not on: _color_trial.end()

func _lose_room(reason: String) -> void:
	DiagnosticLog.record("qiyu_sxr", {"room": "off", "reason": reason})
	_room = false
	display.room = null
	get_parent()._update_background()

func _suspend() -> void:
	_focused = false
	_trial.end()
	_color_trial.end()
	if _ready_native: platform.stop_qiyu_sxr()

func _frame_drawn() -> void:
	if not _focused: return
	if not _ready_native:
		_frames += 1
		if _tries >= PREPARE_TRIES or _frames % PREPARE_FRAMES != 0: return
		_tries += 1
		_trial.begin() # before the hook is installed
		_ready_native = platform.prepare_qiyu_sxr()
		if not _ready_native:
			_trial.end()
			if _tries == PREPARE_TRIES:
				DiagnosticLog.record("qiyu_sxr", {"state": "off", "reason": "SXR not found"})
				_lose_room("SXR not found")
			return
		DiagnosticLog.record("qiyu_sxr", {"state": "on", "tries": _tries})
	_trial.begin()
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	if not xr or not xr.is_initialized(): return
	# The runtime submits its own tracking rotation, so no origin here: seats turn the origin.
	var q := xr.get_transform_for_view(0, Transform3D.IDENTITY).basis.get_rotation_quaternion()
	var head := PackedFloat32Array([q.x, q.y, q.z, q.w])
	# How each eye is projected: SXR draws the cameras the same way, see sxr_camera.inc.
	for view in 2:
		var p := xr.get_projection_for_view(view, 1.0, 0.05, 100.0)
		head.append_array([p.x.x, p.y.y, p.z.x, p.z.y])
	var eyes := RenderingServer.viewport_get_texture(get_viewport().get_viewport_rid())
	if _room and _color: _color_trial.begin()
	if platform.draw_qiyu_sxr(RenderingServer.texture_get_native_handle(eyes), head, _room, _color):
		_trial.frame()
		if _room and _color: _color_trial.frame()
	if _room and platform.qiyu_sxr_room_failed(): _lose_room("no picture from the cameras")
