extends RefCounted
## Reuses VideoLayer's early provider registration and Android-surface lifetime protocol.
## Godot's built-in quad has no subImage rectangle; this provider crops the existing producer.
const AppTeardown := preload("res://scripts/app_teardown.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const LayerRoute := preload("res://scripts/layer_route.gd")
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
class Provider extends OpenXRExtensionWrapper:
	var entries := {}
	var frame: Array = []
	func _get_composition_layer_count() -> int:
		frame = entries.values()
		return frame.size()
	func _get_composition_layer(index: int) -> int: return frame[index][0]
	func _get_composition_layer_order(index: int) -> int: return frame[index][1]

static var api: OpenXRAPIExtension
static var provider: Provider
## HTC's VIVE Wave runtime shows an Android-surface swapchain bottom-up and has no
## XR_FB_composition_layer_image_layout to flip it (GitHub issue 23: browser and cloud sign-in
## pages upside down). There pages and mirrors go through the eye buffer (web_browser_page.gd,
## AirPlay's texture), whose sampling follows the SurfaceTexture's own transform.
static var _unflippable_instance := 0
static var _unflippable := false
static var bridge: JavaClass
var id := 0
var surface: JavaObject
## "Compatible" (layer_route.gd): the page is drawn into a SurfaceTexture and each frame copied into an
## ordinary swapchain, the kind the menus' layers have, so it stays as sharp as in the Standard way.
var copied := false
static var copy_refused := false # this runtime would not make one: pages go to the eye buffers
static var textures: JavaClass
static var _retired: Array = [] # [token, texture]: alive until the render thread let go of it
var _producer := 0
var _texture: ExternalTexture
var session := 0
var pixels := Vector2i.ZERO
var flip_mode := -1.0
var sort_order := -7
var _sent := PackedFloat32Array()
var _space := 0
var _address := 0
var stereo := false
# A decoder can already contain a pair. Keep it independent of the AI producer.
var packed_sbs := false
var swap_eyes := false
var alpha := false
var effects: JavaClass
var source_pixels := Vector2i.ZERO
var source_crop := Rect2(0, 0, 1, 1)
var _effect_sent := ""
var _effect_poll := 0
var _effect_error := ""
var effect_state := "preparing"
var effect_info := {}
## Picture quality mode on a 2D page: Gecko draws into WebBrowserQualityBridge, which draws into this layer.
## A 3D pair takes the mode on its own thread (effects) without this.
var quality := false
var picture: JavaClass
var _picture_sent := PackedFloat32Array()
var _picture_poll := 0
var picture_error := ""
## The mask is relative to the actual OpenXR subimage, even for a focused or curved page.
var screen_edge := Vector4.ZERO
var halo_alpha := 0.0
var feather_strength := 1.0
var _strength_sent := 1.0
var _halo_sent := 0.0
var _edge_sent := Vector4.ZERO
var _edge_rect := Rect2i()

static func initialize() -> void:
	if provider or OS.get_name() != "Android": return
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	if not xr or not xr.is_initialized(): return
	api = OpenXRAPIExtension.new()
	if api.is_running(): api = null; return
	bridge = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserLayerNative")
	if not bridge or JavaClassWrapper.get_exception(): api = null; return
	provider = Provider.new()
	api.register_composition_layer_provider(provider)

## Whether the runtime draws a bent page itself: "cylinder" (left/right) or "equirect" (a sphere).
## Godot's own layer nodes report whether each layer extension was enabled.
static var _shapes := {}
static func shape_supported(kind: String) -> bool:
	if _shapes.has(kind): return _shapes[kind]
	if not api or not provider or not api.is_running(): return false
	if not _shapes.has(kind):
		var probe: OpenXRCompositionLayer = OpenXRCompositionLayerCylinder.new() if kind == "cylinder" else OpenXRCompositionLayerEquirect.new()
		_shapes[kind] = probe.is_natively_supported()
		probe.free()
	return _shapes[kind]

## The layer shape for a page bent in [mode] (web_browser_bend.gd); "" when it has to be drawn in the
## eye buffer instead: no layer bends up/down, and a runtime may lack the other two.
static func shape_kind(mode: String) -> String:
	var kind := "cylinder" if mode == "horizontal" else "equirect" if mode == "spherical" else ""
	return kind if not kind.is_empty() and shape_supported(kind) else ""

## Whether a layer here would show upside down with no way to flip it (see _unflippable).
static func unflippable() -> bool:
	if not api or not api.is_running(): return false
	var instance := api.get_instance()
	if instance != _unflippable_instance:
		_unflippable_instance = instance
		var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
		var info: Dictionary = xr.get_system_info() if xr else {}
		_unflippable = upside_down_runtime(str(info.get("XRRuntimeName", "")), str(info.get("OpenXRSystemName", "")),
			preload("res://scripts/video_layer.gd")._enabled("OpenXRFbCompositionLayerImageLayoutExtension"))
	return _unflippable

static func upside_down_runtime(runtime_name: String, system_name: String, image_layout: bool) -> bool:
	return not image_layout and XrDisplay.wave_runtime(runtime_name, system_name)

## Whether window [window]'s page is copied while the viewer keeps everything off the Surface layers. Mirrors and
## the PC desktop (6 to 9) are a decoder's own Surface: they take the eye buffers.
static func copies(window: int) -> bool:
	return copy_wanted(window, LayerRoute.eye_buffer, copy_refused, QiyuController.sharp) and provider != null and api != null and api.is_running() \
		and preload("res://scripts/video_layer.gd")._enabled("OpenXRFbCompositionLayerImageLayoutExtension")

static func copy_wanted(window: int, eye_buffer: bool, refused: bool, sharp: bool) -> bool:
	return eye_buffer and not refused and not sharp and window >= 1 and window <= 5

## The viewer changed the way since this layer was made.
func stale() -> bool: return copied != LayerRoute.eye_buffer

## Crop the Gecko raster before limiting the longer edge of each eye. The layer and the eye-buffer
## page both take one side-by-side surface, so only the final width is doubled.
static func pair_pixels(size: Vector2i, crop: Rect2, edge_limit: int, window := 0) -> Vector2i:
	var selected := Vector2(size) * crop.size
	var limit := clampi(edge_limit, 512, 1920)
	var scale := minf(1.0, float(limit) / maxf(selected.x, selected.y))
	# Only the PC stereo producer can request the player's larger per-eye widths.
	if window == 9 and edge_limit > 1920:
		limit = mini(edge_limit, preload("res://scripts/depth_full_size.gd").FULL_WIDTH)
		scale = minf(1.0, minf(float(limit) / maxf(selected.x,1), 2160.0 / maxf(selected.y,1)))
	return Vector2i(maxi(16, roundi(selected.x * scale)) * 2, maxi(16, roundi(selected.y * scale)))

func create(window: int, size: Vector2i, convert: bool = false, crop: Rect2 = Rect2(0, 0, 1, 1), edge_limit: int = 1536, matte: bool = false, enhance: bool = false) -> bool:
	# The sharp QIYU display would not show it, and Wave would show it upside down.
	# Their pages are web_browser_page.gd's.
	if QiyuController.sharp or unflippable() or not api or not provider or not api.is_running(): return false
	copied = LayerRoute.eye_buffer
	if copied and not copies(window): return false
	id = window; pixels = size; source_pixels = size; session = api.get_session()
	stereo = convert; source_crop = crop
	alpha = matte
	if stereo: pixels = pair_pixels(size, crop, edge_limit, id)
	if copied:
		if not _create_copied(): destroy(); copy_refused = true; DiagnosticLog.trail("layer.route", "page_copy refused"); return false
	else:
		surface = bridge.create(id, api.get_instance(), session, api.get_instance_proc_addr("xrGetInstanceProcAddr"), pixels.x, pixels.y)
		if JavaClassWrapper.get_exception() or not surface: return false
	if stereo:
		effects = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserDepthBridge")
		if not effects or JavaClassWrapper.get_exception(): destroy(); return false
		var started: bool = effects.start(id, surface, size.x, size.y, pixels.x / 2, pixels.y,
			PackedFloat32Array([crop.position.x, crop.position.y, crop.size.x, crop.size.y]), matte)
		if JavaClassWrapper.get_exception() or not started: destroy(); return false
	elif enhance:
		picture = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserQualityBridge")
		if not picture or JavaClassWrapper.get_exception(): picture = null; destroy(); return false
		var running: bool = picture.start(id, surface, pixels.x, pixels.y)
		if JavaClassWrapper.get_exception() or not running: destroy(); return false
		quality = true
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	var flip: bool = preload("res://scripts/video_layer.gd")._surface_vertical_flip(str(xr.get_system_info().get("XRRuntimeName", "")), RenderingServer.get_current_rendering_driver_name(), OS.has_feature("pico"))
	if preload("res://scripts/video_layer.gd")._enabled("OpenXRFbCompositionLayerImageLayoutExtension"):
		flip_mode = 1.0 if flip or copied else 0.0 # our own GL pictures are top-first (video_layer.gd)
	return true

func _create_copied() -> bool:
	if not textures:
		textures = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserTextureBridge")
		if not textures or JavaClassWrapper.get_exception(): textures = null; return false
	_retired = _retired.filter(func(old: Array) -> bool: return not textures.released(old[0]))
	var made: bool = bridge.createImage(id, api.get_instance(), session, api.get_instance_proc_addr("xrGetInstanceProcAddr"), pixels.x, pixels.y)
	if JavaClassWrapper.get_exception() or not made: return false
	_texture = ExternalTexture.new(); _texture.size = pixels
	_producer = int(textures.createForLayer(id, _texture.get_external_texture_id(), pixels.x, pixels.y))
	if JavaClassWrapper.get_exception() or _producer <= 0: _producer = 0; return false
	surface = textures.surface(id, _producer)
	return not JavaClassWrapper.get_exception() and surface != null

func hide() -> void:
	if provider:
		provider.entries.erase(id); provider.entries.erase(-id)

func set_packed_sbs(enabled: bool, swap: bool) -> void:
	if packed_sbs == enabled and swap_eyes == swap: return
	hide()
	_address = 0
	packed_sbs = enabled
	swap_eyes = swap

func resize_decoder_producer(size: Vector2i) -> bool:
	if id not in [6, 7]: return false
	if size == pixels: return true
	var changed: bool = bridge.producerSize(id, size.x, size.y)
	if JavaClassWrapper.get_exception() or not changed: return false
	pixels = size
	return true

func destroy(asynchronous: bool = false) -> bool:
	# Engine shutdown: JavaClassWrapper is already deleted, so drop the bridges without calling them.
	if AppTeardown.active:
		hide(); quality = false; surface = null; return true
	if stereo and effects:
		if asynchronous:
			if int(effects.stopState(id)) != 1:
				effects.requestStop(id); JavaClassWrapper.get_exception(); return false
		var stopped: bool = true if asynchronous else effects.stop(id)
		if JavaClassWrapper.get_exception() or not stopped: return false
	if quality and picture:
		if asynchronous:
			if int(picture.stopState(id)) != 1:
				picture.requestStop(id); JavaClassWrapper.get_exception(); return false
		var ended: bool = true if asynchronous else picture.stop(id)
		if JavaClassWrapper.get_exception() or not ended: return false
		quality = false
	hide()
	if _producer != 0:
		textures.release(id, _producer)
		JavaClassWrapper.get_exception()
		_retired.append([_producer, _texture])
	_producer = 0; _texture = null
	if (surface or copied) and api and api.get_session() == session:
		bridge.destroy(id)
		JavaClassWrapper.get_exception()
	surface = null
	return true

func input_surface() -> JavaObject:
	if not stereo and not quality: return surface
	var input: JavaObject = effects.surface(id) if stereo else picture.surface(id)
	JavaClassWrapper.get_exception()
	return input

## Picture quality mode's look and region (WebBrowserPicture.look's 19 values; empty for none), sent when changed.
func configure_picture(values: PackedFloat32Array) -> void:
	if values == _picture_sent: return
	if stereo and effects: effects.quality(id, values)
	elif quality and picture: picture.configure(id, values)
	else: return
	JavaClassWrapper.get_exception()
	_picture_sent = values

## The 3D producer already has the crop in each eye. The 2D one draws the entire page, so turn
## the exact rounded subimage back into a top-left UV rectangle for its shader.
func _edge_values(edge: Vector4, rect: Rect2i) -> PackedFloat32Array:
	if edge == Vector4.ZERO: return PackedFloat32Array()
	var size := Vector2(pixels)
	var offset := Vector2(rect.position) / size
	var extent := Vector2(rect.size) / size
	var values := PackedFloat32Array([edge.x, edge.y, edge.z, edge.w, offset.x, offset.y, extent.x, extent.y])
	if edge.w > 0.0 and (halo_alpha > 0.0 or feather_strength != 1.0):
		values.append(halo_alpha)
		if feather_strength != 1.0: values.append(feather_strength)
	return values

func _configure_screen_edge(rect: Rect2i) -> bool:
	var edge := screen_edge if (quality or stereo) and not alpha else Vector4.ZERO
	if edge != _edge_sent or (edge != Vector4.ZERO and (rect != _edge_rect or _halo_sent != halo_alpha or _strength_sent != feather_strength)):
		var values := _edge_values(edge, rect)
		if stereo and effects: effects.screenEdge(id, values)
		elif quality and picture: picture.screenEdge(id, values)
		else: return false
		if JavaClassWrapper.get_exception(): return false
		_edge_sent = edge
		_halo_sent = halo_alpha
		_strength_sent = feather_strength
		_edge_rect = rect
	return edge != Vector4.ZERO

## The 2D quality thread's failure (its page then shows nothing), polled at most every 250 ms.
func picture_failure() -> String:
	if not quality or not picture or Time.get_ticks_msec() < _picture_poll: return picture_error
	_picture_poll = Time.get_ticks_msec() + 250
	var info: Variant = JSON.parse_string(str(picture.status(id)))
	JavaClassWrapper.get_exception()
	picture_error = str(info.get("error", "")) if info is Dictionary else ""
	return picture_error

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

## [shape]: {} for a flat page, or {"mode", "radius"} for one bent about its centre at [pose].
func present(pose: Transform3D, size: Vector2, crop: Rect2, shape: Dictionary = {}) -> bool:
	if not surface or not api or not api.is_running() or api.get_session() != session:
		hide(); return false
	# Match OpenXRCompositionLayer's world -> XROrigin -> reference-frame transform.
	var kind := 0.0
	var radius := 0.0
	if not shape.is_empty():
		# The layer is placed by the centre of its cylinder or sphere, the page's middle along -Z.
		kind = 1.0 if shape.mode == "horizontal" else 2.0
		radius = float(shape.radius)
		pose = pose * Transform3D(Basis.IDENTITY, Vector3(0, 0, radius))
	var local := XRServer.get_reference_frame().affine_inverse() * XRServer.world_origin.affine_inverse() * pose
	var q := local.basis.orthonormalized().get_rotation_quaternion()
	var begin := Vector2i((crop.position * Vector2(pixels)).round())
	var end := Vector2i((crop.end * Vector2(pixels)).round())
	var pair := stereo or packed_sbs
	if pair: begin = Vector2i.ZERO; end = pixels
	var values := PackedFloat32Array([local.origin.x, local.origin.y, local.origin.z,
		q.x, q.y, q.z, q.w, size.x, size.y, begin.x, begin.y, end.x - begin.x, end.y - begin.y, flip_mode, kind, radius])
	if _configure_screen_edge(Rect2i(begin, end - begin)): values.append(1.0)
	if packed_sbs and swap_eyes:
		if values.size() == 16: values.append(0.0)
		values.append(1.0)
	var space := api.get_play_space()
	if values != _sent or space != _space or _address == 0:
		_address = bridge.updateEyeAlpha(id, space, values, 1, alpha) if pair else bridge.update(id, space, values)
		if JavaClassWrapper.get_exception() or _address == 0: hide(); return false
		_sent = values; _space = space
	provider.entries[id] = [_address, sort_order]
	if pair:
		var right: int = bridge.updateEyeAlpha(id, space, values, 2, alpha)
		if JavaClassWrapper.get_exception() or right == 0: hide(); return false
		provider.entries[-id] = [right, sort_order]
	return true
