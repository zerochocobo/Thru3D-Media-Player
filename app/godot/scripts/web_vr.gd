extends RefCounted
## WebXR pages ("enter VR" on a website). Native code (native/xr-layer/web_vr.cpp) hands Gecko the head and
## the controllers and submits the page's two eyes over everything else; this script feeds it, clears the
## room away meanwhile and gives the headset back.
## Off by default (web/webxr): Gecko then has to run without its GPU process, chosen once at its start, so
## the switch waits for a restart. Checked on Quest 3 only, so only Quest packages offer it.
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
const Layer := preload("res://scripts/web_browser_layer.gd")
const I18n := preload("res://scripts/i18n.gd")
const Fonts := preload("res://scripts/ray_menu.gd")
const XrFloor := preload("res://scripts/xr_floor.gd")
const HANDS := ["left_hand", "right_hand"]
## Values per hand: grip and aim pose (position, quaternion), then trigger, grip, stick x and y, stick
## click, A or X, B or Y, and whether the hand is there. As in web_vr.cpp.
const HAND_VALUES := 22
const CLOSING_FRAMES := 30
const HINT_SECONDS := 6.0
const HINT_DISTANCE := 1.4
const HINT_ORDER := 101 # over the page's picture (layer_providers.gd)

static var native: JavaClass
## This process's browser has WebXR.
static var running := false

## The page's picture has the headset.
var shown := false
## Presses made while it had: their releases are the page's too.
var _pressed := {}
var _camera: Camera3D
var _mask := 0
var _environment: Environment
var _hint: Node3D
var _hint_until := 0
var _started := 0
var _closing := 0
## Debug builds: a scripted right controller for a headset on the desk, relative to the head
## [yaw, pitch (degrees), trigger, grip, stick x, stick y, A, B, height, side].
var scripted := PackedFloat32Array()

## Whether this package has the switch.
static var offered := OS.has_feature("quest")

## Before the browser first starts; later calls only tell what this process has.
static func prepare(wanted: bool) -> bool:
	running = false
	if OS.get_name() != "Android" or not offered: return false
	var bridge := JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserSurfaceBridge")
	if not bridge or JavaClassWrapper.get_exception(): return false
	running = bool(bridge.configureWebVr(wanted))
	if JavaClassWrapper.get_exception(): running = false
	return running

## Each frame, before anything reads the controllers. [browsing]: a page may ask for the headset. True while
## a page has it: nothing of the player's own is drawn or listens then.
func tick(camera: Camera3D, browsing: bool, focused: bool, refresh: float) -> bool:
	if not running or Layer.api == null or Layer.provider == null or not Layer.api.is_running(): return _end()
	if native == null:
		native = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebVrNative")
		if native == null or JavaClassWrapper.get_exception(): native = null; running = false; return _end()
	# A browser that closed under its page: the headset goes back at once, and Gecko gets a few frames to
	# end the session and let go of the picture.
	if browsing: _closing = CLOSING_FRAMES
	elif _closing <= 0: return _end()
	else:
		if _closing == CLOSING_FRAMES: leave()
		_closing -= 1
	var api := Layer.api
	var presenting: bool = native.frame(api.get_instance(), api.get_session(), api.get_system_id(), api.get_instance_proc_addr("xrGetInstanceProcAddr"),
		api.get_play_space(), api.get_predicted_display_time(), refresh, XrFloor.offset(), _hands(camera, focused))
	if JavaClassWrapper.get_exception(): presenting = false
	Layer.provider.immersive = _picture if browsing or _closing > 0 else Callable()
	# The page keeps the browser's own picture until it has drawn its first.
	if presenting and browsing and Layer.provider.picture != 0: _begin(camera)
	elif not presenting: _end()
	if shown: _tick_hint()
	return shown

## Frame end (layer_providers.gd).
static func _picture() -> int:
	var address: int = native.take()
	return 0 if JavaClassWrapper.get_exception() else address

## A controller button while a page has the headset: the menu button leaves, everything else is the page's.
func press(action: String, hand: String) -> void:
	_pressed[hand + "/" + action] = true
	if action == "menu_button": leave()

## Whether this release belongs to a press the page got.
func released(action: String, hand: String) -> bool: return _pressed.erase(hand + "/" + action)

func leave() -> void:
	if native: native.leave(); JavaClassWrapper.get_exception()
	_end()

func recenter() -> void:
	if running and native: native.recenter(); JavaClassWrapper.get_exception()

func _begin(camera: Camera3D) -> void:
	if shown: return
	shown = true; _started = Time.get_ticks_msec()
	_camera = camera; _mask = camera.cull_mask; _environment = camera.environment
	# The page's picture covers the eye buffers: draw nothing into them.
	var black := Environment.new()
	black.background_mode = Environment.BG_COLOR; black.background_color = Color.BLACK
	camera.cull_mask = 0; camera.environment = black
	_show_hint(camera)
	DiagnosticLog.trail("web.vr", "begin " + status())

func _end() -> bool:
	if not shown: return false
	shown = false
	if is_instance_valid(_camera): _camera.cull_mask = _mask; _camera.environment = _environment
	_camera = null; _environment = null
	_drop_hint()
	DiagnosticLog.trail("web.vr", "end seconds=%d %s" % [(Time.get_ticks_msec() - _started) / 1000, status()])
	return false

static func status() -> String:
	if native == null: return "{}"
	var value := str(native.status())
	return "{}" if JavaClassWrapper.get_exception() else value

func _hands(camera: Camera3D, focused: bool) -> PackedFloat32Array:
	var values := PackedFloat32Array(); values.resize(HAND_VALUES * HANDS.size())
	for index in HANDS.size():
		var tracker := XRServer.get_tracker(HANDS[index]) as XRPositionalTracker
		if tracker and focused: write_hand(values, index * HAND_VALUES, tracker)
	if scripted.size() == 10 and OS.is_debug_build(): _write_scripted(values, HAND_VALUES)
	return values

static func write_hand(values: PackedFloat32Array, at: int, tracker: XRPositionalTracker) -> void:
	var grip := tracker.get_pose("grip"); var aim := tracker.get_pose("aim")
	if grip == null: grip = aim
	if aim == null: aim = grip
	if aim == null or not aim.has_tracking_data or not grip.has_tracking_data: return
	# Raw poses: the play space's, without the player's own moves of the room.
	write_pose(values, at, grip.transform); write_pose(values, at + 7, aim.transform)
	var stick: Variant = tracker.get_input("primary")
	values[at + 14] = _amount(tracker, "trigger"); values[at + 15] = _amount(tracker, "grip")
	if stick is Vector2: values[at + 16] = stick.x; values[at + 17] = stick.y
	values[at + 18] = _amount(tracker, "primary_click")
	values[at + 19] = _amount(tracker, "ax_button"); values[at + 20] = _amount(tracker, "by_button")
	values[at + 21] = 1.0

static func write_pose(values: PackedFloat32Array, at: int, pose: Transform3D) -> void:
	var q := pose.basis.orthonormalized().get_rotation_quaternion()
	var list := [pose.origin.x, pose.origin.y, pose.origin.z, q.x, q.y, q.z, q.w]
	for index in list.size(): values[at + index] = list[index]

static func _amount(tracker: XRPositionalTracker, input: String) -> float:
	var value: Variant = tracker.get_input(input)
	if value is bool: return 1.0 if value else 0.0
	return float(value) if value is float or value is int else 0.0

func _write_scripted(values: PackedFloat32Array, at: int) -> void:
	var head := XRServer.get_tracker("head") as XRPositionalTracker
	var seen := head.get_pose("default") if head else null
	if seen == null: return
	var turned := Basis(Vector3.UP, deg_to_rad(scripted[0])) * Basis(Vector3.RIGHT, deg_to_rad(scripted[1]))
	var pose := Transform3D(turned, seen.transform.origin + Vector3(scripted[9], scripted[8], 0))
	write_pose(values, at, pose); write_pose(values, at + 7, pose)
	values[at + 14] = scripted[2]; values[at + 15] = scripted[3]; values[at + 16] = scripted[4]; values[at + 17] = scripted[5]
	values[at + 18] = 0.0; values[at + 19] = scripted[6]; values[at + 20] = scripted[7]; values[at + 21] = 1.0

## How to leave, for a moment, over the page's own picture.
func _show_hint(camera: Camera3D) -> void:
	_drop_hint()
	var origin := camera.get_parent()
	if not ClassDB.class_exists("OpenXRCompositionLayerQuad") or origin == null: return
	var layer := OpenXRCompositionLayerQuad.new()
	if not layer.is_natively_supported(): layer.free(); return
	var view := SubViewport.new()
	view.size = Vector2i(1024, 128); view.transparent_bg = true; view.disable_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	var plate := PanelContainer.new(); plate.set_anchors_preset(Control.PRESET_FULL_RECT)
	var box := StyleBoxFlat.new(); box.bg_color = Color(0.05, 0.06, 0.08, 0.85); box.set_corner_radius_all(40)
	plate.add_theme_stylebox_override("panel", box)
	var label := Label.new(); label.text = I18n.t("Press the left controller's menu button to leave VR")
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_override("font", Fonts.ui_font()); label.add_theme_font_size_override("font_size", 38)
	plate.add_child(label); view.add_child(plate); layer.add_child(view)
	layer.sort_order = HINT_ORDER; layer.alpha_blend = true; layer.enable_hole_punch = false
	layer.quad_size = Vector2(0.72, 0.09)
	origin.add_child(layer)
	layer.layer_viewport = view
	_hint = layer; _hint_until = Time.get_ticks_msec() + int(HINT_SECONDS * 1000)
	_tick_hint()

func _tick_hint() -> void:
	if _hint == null: return
	if Time.get_ticks_msec() >= _hint_until or not is_instance_valid(_camera): _drop_hint(); return
	# Low in the view, following the head: the room it could hang in is gone.
	_hint.transform = _camera.transform * Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-14.0)), Basis(Vector3.RIGHT, deg_to_rad(-14.0)) * Vector3(0, 0, -HINT_DISTANCE))

func _drop_hint() -> void:
	if is_instance_valid(_hint): _hint.queue_free()
	_hint = null
