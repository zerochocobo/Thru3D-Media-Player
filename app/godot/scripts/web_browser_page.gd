extends RefCounted
## web_browser_layer.gd's stand-in on runtimes without Android-surface swapchains (the QIYU
## factory runtime): Gecko draws into a SurfaceTexture behind an ExternalTexture, and the owner's
## hole quad shows it in the eye buffer through `material`. Browser 3D draws its side-by-side
## pair into the same texture and each eye samples its half.
const AppTeardown := preload("res://scripts/app_teardown.gd")
const Layer := preload("res://scripts/web_browser_layer.gd")
const LayerRoute := preload("res://scripts/layer_route.gd")
const SHADER := preload("res://shaders/web_browser_page.gdshader")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
static var bridge: JavaClass
static var _retired: Array = [] # [token, texture]: alive until the render thread let go of it
static var _checked := 0
static var _needed := false
## Menus are drawn in the eye buffer and over the scenery (main.gd): so is the page.
static var over_scene := false
static var _over_shader: Shader
var id := 0
var surface: JavaObject
var session := 0
var sort_order := -7
var stereo := false
var alpha := false
var source_crop := Rect2(0, 0, 1, 1)
var effect_state := "preparing"
var effect_info := {}
var effects: JavaClass
var pixels := Vector2i.ZERO
var _effect_sent := ""
var _effect_poll := 0
var _effect_error := ""
var material: ShaderMaterial
var _texture: ExternalTexture
var _token := 0
var _frame := ""
## No 2D picture quality here: the page has no thread of its own between Gecko and the eye buffer.
var quality := false
var _picture_sent := PackedFloat32Array()

## Whether this runtime cannot give the browser a compositor layer, or would not show it (QIYU) or not upright (Wave). Asked once per instance.
## The viewer's own choice is asked every time: it applies at once. There [window]'s page is copied to an ordinary layer
## where that works (web_browser_layer.gd copies): drawn in the eye buffers its text was very blurred (user, 2026-12-25).
static func needed(window: int = 1) -> bool:
	if LayerRoute.eye_buffer: return not Layer.copies(window)
	var api: OpenXRAPIExtension = Layer.api
	if not api or not api.is_running(): return false
	var instance := api.get_instance()
	if instance != _checked:
		_checked = instance
		_needed = layerless(api.get_instance_proc_addr("xrCreateSwapchainAndroidSurfaceKHR")) \
			or (OS.is_debug_build() and FileAccess.file_exists("user://browser_page_texture"))
	return _needed

## A page was drawn in the eye buffers just now: their resolution is the page's own (main.gd set_scale_allowed).
static var _shown_ms := -SHOWN_FOR_MS
const SHOWN_FOR_MS := 500
static func on_screen(now_ms: int) -> bool: return now_ms - _shown_ms < SHOWN_FOR_MS

static func layerless(create_swapchain: int) -> bool: return create_swapchain == 0 or QiyuController.sharp or Layer.unflippable()

func create(window: int, size: Vector2i, convert: bool = false, crop: Rect2 = Rect2(0, 0, 1, 1), edge_limit: int = 1536, matte: bool = false, _quality: bool = false) -> bool:
	if not Layer.api or not Layer.api.is_running(): return false
	if not bridge:
		bridge = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserTextureBridge")
		if not bridge or JavaClassWrapper.get_exception(): bridge = null; return false
	_retired = _retired.filter(func(old: Array) -> bool: return not bridge.released(old[0]))
	id = window; session = Layer.api.get_session()
	stereo = convert; alpha = matte; source_crop = crop; pixels = size
	if stereo: pixels = Layer.pair_pixels(size, crop, edge_limit, id)
	_texture = ExternalTexture.new(); _texture.size = pixels
	_token = int(bridge.create(id, _texture.get_external_texture_id(), pixels.x, pixels.y))
	if JavaClassWrapper.get_exception() or _token <= 0: _token = 0; _texture = null; return false
	surface = bridge.surface(id, _token)
	if JavaClassWrapper.get_exception() or not surface: destroy(); return false
	if stereo:
		effects = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserDepthBridge")
		if not effects or JavaClassWrapper.get_exception(): effects = null; destroy(); return false
		var started: bool = effects.start(id, surface, size.x, size.y, pixels.x / 2, pixels.y,
			PackedFloat32Array([crop.position.x, crop.position.y, crop.size.x, crop.size.y]), matte)
		if JavaClassWrapper.get_exception() or not started: effects = null; destroy(); return false
	material = ShaderMaterial.new(); material.shader = shader_for_scene(); material.render_priority = 25
	material.set_shader_parameter("page", _texture)
	material.set_shader_parameter("page_size", Vector2(pixels))
	material.set_shader_parameter("stereo", stereo)
	material.set_shader_parameter("matte", alpha)
	DiagnosticLog.record("web_browser_page_texture", {"window": id, "size": [pixels.x, pixels.y], "stereo": stereo, "matte": alpha,
		"decode": QiyuController.runtime and QiyuController.page_decode})
	return true

static func shader_for_scene(overlay := false) -> Shader:
	if not (over_scene or overlay): return SHADER
	if not _over_shader:
		_over_shader = preload("res://scripts/video_scene_overlay.gd").overlay_shader(SHADER)
	return _over_shader

func hide() -> void: pass

func destroy(asynchronous: bool = false) -> bool:
	# Engine shutdown: JavaClassWrapper is already deleted, so drop the bridges without calling them.
	if AppTeardown.active:
		effects = null; _token = 0; _texture = null; surface = null; _frame = ""; return true
	# The depth producer draws into the texture's Surface: stop it first (web_browser_layer.gd).
	if stereo and effects:
		if asynchronous:
			if int(effects.stopState(id)) != 1:
				effects.requestStop(id); JavaClassWrapper.get_exception(); return false
		var stopped: bool = true if asynchronous else effects.stop(id)
		if JavaClassWrapper.get_exception() or not stopped: return false
		effects = null
	if _token != 0:
		bridge.release(id, _token)
		JavaClassWrapper.get_exception()
		_retired.append([_token, _texture])
	if material: material.set_shader_parameter("page", null)
	_token = 0; _texture = null; surface = null; _frame = ""
	return true

func input_surface() -> JavaObject:
	if not stereo: return surface
	var input: JavaObject = effects.surface(id) if effects else null
	JavaClassWrapper.get_exception()
	return input

## Picture quality mode over a 3D pair (web_browser_layer.gd); nothing for a 2D page.
func configure_picture(values: PackedFloat32Array) -> void:
	if not stereo or not effects or values == _picture_sent: return
	effects.quality(id, values)
	JavaClassWrapper.get_exception()
	_picture_sent = values

func configure_effect(strength: float, position: float, identity: String, fill: bool = false, depth: bool = true, foreground: float = 0.0) -> String:
	if not stereo or not effects: return ""
	var signature := str([strength, position, identity, fill, depth, foreground])
	if signature != _effect_sent:
		effects.foreground(id, foreground)
		JavaClassWrapper.get_exception()
		effects.configure(id, strength, position, identity, fill, depth)
		JavaClassWrapper.get_exception()
		_effect_sent = signature
	if Time.get_ticks_msec() < _effect_poll: return _effect_error
	_effect_poll = Time.get_ticks_msec() + 250
	var raw := str(effects.status(id))
	JavaClassWrapper.get_exception()
	var info: Variant = JSON.parse_string(raw)
	effect_info = info if info is Dictionary else {}
	_effect_error = str(info.get("error", "")) if info is Dictionary else ""
	effect_state = str(info.get("state", "preparing")) if info is Dictionary else "preparing"
	return _effect_error

func present(_pose: Transform3D, _size: Vector2, crop: Rect2, _shape: Dictionary = {}) -> bool:
	if _token == 0 or not Layer.api or not Layer.api.is_running() or Layer.api.get_session() != session: return false
	var frame := str(bridge.frame(id, _token))
	if JavaClassWrapper.get_exception() or frame.is_empty(): return false
	if frame != _frame:
		var m := frame.split_floats(",")
		if m.size() != 16: return false
		_frame = frame
		material.set_shader_parameter("surface_transform", Projection(Vector4(m[0], m[1], m[2], m[3]), Vector4(m[4], m[5], m[6], m[7]), Vector4(m[8], m[9], m[10], m[11]), Vector4(m[12], m[13], m[14], m[15])))
	# The pair already holds the crop (web_browser_layer.gd presents it whole too).
	var shown := Rect2(0, 0, 1, 1) if stereo else crop
	material.set_shader_parameter("crop", Vector4(shown.position.x, shown.position.y, shown.size.x, shown.size.y))
	QiyuController.apply_page_decode(material)
	_shown_ms = Time.get_ticks_msec()
	return true
