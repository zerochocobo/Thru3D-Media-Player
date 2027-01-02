extends RefCounted
## Normal video playback on OpenXR compositor layers: the decoder writes into one Android-surface
## swapchain (native/xr-layer) and the runtime samples it once at display time, instead of the video
## being drawn into the eye buffers. This script registers itself with Godot's frame end as a
## composition layer provider and keeps the layer shapes in step with the video surface.
## Stereo uses two layers (left/right eye visibility) over the halves of the same swapchain.

const Geometry := preload("res://scripts/video_geometry.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const STRIDE := 28 # floats per layer, see VideoLayerNative.setLayers
const MAX_LAYERS := 16 # native storage bound; capacity() additionally budgets all providers
const SURFACE_SIZE := 4096.0 # nominal swapchain units (MpvVideoBridge.LAYER_SURFACE_SIZE)
const ORDER := LayerProviders.Video.ORDER
## Layer sources: the decoder's surface, or the RGBA picture swapchain (2D->3D pairs, photos).
const SURFACE := 0
const PICTURE := 1
## Picture swapchain slots (native kSlots): photos and 2D->3D pairs, subtitles, the photo magnifier.
const PICTURE_SLOT := 0
const SUBTITLE_SLOT := 1
const MAGNIFIER_SLOT := 2
const PIP_SLOT := 3
const DETAIL_SLOT := 4 # to 7: the parts of a photo larger than one picture (photo_detail.gd)
const SPARE_SLOT := 8 # the next photo, filled ahead; it trades places with PICTURE_SLOT
## Five persistent menu slots, passthrough and projection. Never let content consume their budget.
var reserved_layers := 7
var runtime_layers := 0
var runtime_image_size := Vector2i.ZERO
## Layer blending (values[27]): opaque, or the texture's premultiplied alpha.
const OPAQUE := 0
const SOURCE_ALPHA := 1
## Overlays (subtitles, magnifier) above the video, still beneath the menu layers and eye buffers.
const OVERLAY_ORDER := -30
const DETAIL_ORDER := -31 # above the picture they sharpen
## Pixels a part keeps back where the next one joins it. The compositor filters across a swapchain's edge
## into black, blended or not: a dark hairline on Quest 3. The picture beneath shows through this gap instead.
const DETAIL_JOIN := 2.0
## The same black where the two ends of a whole 360 picture of ours meet is a dark line straight behind the viewer. The
## outermost pixels stay out and the rest closes the circle. Panoramas we stitch from a camera's own film go to the
## decoder's surface drawn that much longer (Stitcher, insv_gpu.h), so their ends meet exactly. Any other film on that
## surface keeps every pixel: it shows no black there (Quest 3) and would miss the columns, 7 of 7680.
const WRAP_INSET := 2.0
const PIP_ORDER := -29 # Three adjacent mask/video pairs: -29/-28, -27/-26, -25/-24.
## XR_FB_composition_layer_alpha_blend (values[27] bits 2 and 3): a mask layer beneath the video writes
## destination colour x (1 - m) and destination alpha m; the video above adds its colour x m.
const MASK_WRITE := 4
const MASKED := 8
const MASK_ORDER := -33 # beneath the video (ORDER), above whatever the mask keeps (passthrough)

const LayerProviders := preload("res://scripts/layer_providers.gd")
const Provider := LayerProviders.Video

var platform: Object
var _api: OpenXRAPIExtension
var _provider: Provider
## iQIYI QIYU factory runtime (XR_QIYU_passthrough): ALPHA_BLEND alone composites over black; the
## runtime opens the camera only while its passthrough layer is in the frame, beneath every other layer.
const QIYU_PASSTHROUGH_ORDER := -64
var _qiyu_provider: Provider
var _qiyu_on := false
var _qiyu_session := 0
var _session := 0
var _space := 0
var _types := {} # Geometry -> natively supported
## YVR 1 rejects the equirect video layer at xrEndFrame and drops the entire frame, including UI.
## Apply the workaround across the YVR SDK family. Photos share this provider and retain _types.
## yvr_trial is the viewer's way back to the layer.
const YvrVrLayer := preload("res://scripts/yvr_vr_layer.gd")
const LayerRoute := preload("res://scripts/layer_route.gd")
var yvr_trial := YvrVrLayer.new()
var immersive_video_eye_buffer := PlatformMethods.yvr_openxr():
	get: return immersive_video_eye_buffer and not yvr_trial.on()
var bound := false
## Bumped on every session bind: a new session destroyed the previous swapchain and its surface.
var generation := 0
## Availability of XR_FB_composition_layer_image_layout; uploaded GL pictures require it.
## Decoder Surface orientation is runtime-specific and independent of picture uploads.
var _flip := false
var _surface_flip := true
## Debug builds only: force the image-layout field for every layer (-1 omit, 0 no flip, 1 flip;
## -2 the runtime policy) to observe what a runtime actually does with it.
var debug_image_layout := -2
var _settings := false
## XR_KHR_composition_layer_color_scale_bias, requested by the player plugin's GDExtension: the colour
## grade stays on the layer as a per-channel scale and bias instead of sending playback to the eye buffers.
var color_scale_bias := false
## The vendors plugin enabled XR_FB_composition_layer_alpha_blend (Alpha prototype, plan B).
var alpha_blend := false
const NORMAL_SUPER_SAMPLING := 1
const QUALITY_SUPER_SAMPLING := 2
const NORMAL_SHARPENING := 4
const QUALITY_SHARPENING := 8
## Compositor supersampling of video and photo layers: 0 off, 1 normal, 2 quality.
var supersampling := 1
var _sent := PackedFloat32Array()
var _sent_count := -1
## Video and photo share the one provider: whoever showed the layers last owns them, and only the
## owner's per-frame hide removes them.
var _owner: Object
## A scene may repeat the final, opaque flat picture on two more quads. Their
## records are always a suffix, after everything the player itself requested.
var _side_screens: Node
var _side_count := 0
var _side_rejected_generation := -1
## Size of the dynamic picture swapchain (2D->3D pairs): it is recreated, and its layers dropped, on change.
var picture_size := Vector2.ZERO

## The next show()'s picture at its own resolution (photo_detail.gd layout); empty shows the slot alone.
var detail := {}
## Whether the last show() used it.
var detail_shown := false

func _init(target_platform: Object) -> void:
	platform = target_platform
	# Godot accepts providers only before the session runs: launch.gd registered this one, or it is done here.
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	if not xr or not xr.is_initialized() or not PlatformMethods.supports(platform, "bind_video_layer") or QiyuController.sharp:
		return
	_api = OpenXRAPIExtension.new()
	_provider = LayerProviders.take_video(_api)
	if not _provider:
		DiagnosticLog.record("video_layer_unavailable", {"reason": "session_already_running"})
		_api = null
		return
	if PlatformMethods.supports(platform, "video_layer_qiyu_passthrough_layer") and bool(platform.video_layer_qiyu_passthrough()):
		_qiyu_provider = Provider.new()
		_qiyu_provider.addresses = PackedInt64Array([0])
		_qiyu_provider.orders = PackedInt32Array([QIYU_PASSTHROUGH_ORDER])
		_api.register_composition_layer_provider(_qiyu_provider)
	# Godot's own layer nodes report whether the runtime enabled each layer extension.
	for probe in [["quad", OpenXRCompositionLayerQuad.new()], ["cylinder", OpenXRCompositionLayerCylinder.new()],
			["equirect", OpenXRCompositionLayerEquirect.new()]]:
		_types[probe[0]] = probe[1].is_natively_supported()
		probe[1].free()

## Compositor cadence for the decoder surface: MPV releases each MediaCodec frame half a refresh
## before the compositor latch it aims for, instead of drifting across latches (59.94 fps on 120 Hz
## otherwise judders for about a second every ~11 s). Refreshed four times a second; the native side
## treats data older than two seconds as absent and then releases as before.
const CADENCE_INTERVAL_MS := 250
## How long before a predicted display time the compositor takes the surface's newest buffer.
## Quest 3 atrace: latches 14.9/17.1/16.2 ms before display at 120/90/72 Hz; one 16 ms lead keeps
## releases within ~1 ms of mid-interval at each rate (docs/PLAYBACK_CADENCE_NOISE_20261024_CN.md).
const META_LATCH_LEAD_NS := 16_000_000
var latch_lead_ns := META_LATCH_LEAD_NS
## Measured on the Meta compositor only; other runtimes release as before until calibrated.
var cadence_supported := false
## Frame interpolation's copy thread draws for the same latches. Where they are not measured (PICO...) it
## still gets the display times, with Meta's lead as a guess, and MPV keeps releasing at its own targets:
## the user opened it there as a Beta for PICO users to try and send logs from (2026-11-25).
var copy_cadence := false
## The compositor shows an HDR10/HLG decoder surface as SDR itself: Quest 3, 2026-11-13, close to the
## SDR reference and better than MPV's conversion. PICO shows it washed out (user report).
var hdr_surface := false
## Picture quality mode (the layer copy sharpens and grades the picture): a 10-bit copy tagged with the
## source's colour space matches the decoder's own surface on the Meta compositor (Quest 3, 2026-11-19).
## Offered on every runtime (unverified beyond Meta's): where HDR to SDR converts, an HDR file is off the
## layer and the mode works on MPV's SDR frames, so the compositor's reading of the tag does not matter.
var picture_quality := false
var cadence_enabled := true
var _cadence_ms := -CADENCE_INTERVAL_MS

static func cadence_runtime(runtime_name: String, pico_build: bool) -> bool:
	var runtime := runtime_name.strip_edges().to_lower()
	return not pico_build and (runtime.begins_with("oculus") or runtime.begins_with("meta"))

static func hdr_surface_runtime(runtime_name: String, pico_build: bool) -> bool:
	return cadence_runtime(runtime_name, pico_build)

## Runtime extensions about eyes, hands and interaction profiles, sorted, from the offered list.
static func input_extensions(names: Array) -> Array:
	var found := names.filter(func(name: String):
		var lower := name.to_lower()
		return lower.contains("eye") or lower.contains("gaze") or lower.contains("hand") or lower.contains("interaction"))
	found.sort()
	return found

## Debug A/B: off sends no-cadence data, so MPV releases at its own targets again.
func set_cadence_enabled(enabled: bool) -> void:
	cadence_enabled = enabled; _cadence_ms = -CADENCE_INTERVAL_MS
	if not enabled and PlatformMethods.supports(platform, "set_mpv_vsync"): platform.set_mpv_vsync(0, 0, 0)

func sync_cadence(active: bool) -> void:
	if not active or not cadence_enabled or not (cadence_supported or copy_cadence) or not _api or not bound: return
	var now := Time.get_ticks_msec()
	if now - _cadence_ms < CADENCE_INTERVAL_MS: return
	_cadence_ms = now
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	var rate := xr.display_refresh_rate if xr and xr.is_initialized() else 0.0
	var display := _api.get_predicted_display_time()
	if rate < 30.0 or display <= 0: return
	if not cadence_supported:
		# Refused only for a refresh rate or lead out of reach; display times on another clock are converted.
		if not PlatformMethods.supports(platform, "set_copy_vsync") or not platform.set_copy_vsync(display, roundi(1e9 / rate), latch_lead_ns):
			copy_cadence = false
			DiagnosticLog.record("copy_cadence_refused", {"display": display, "rate": rate})
		return
	if not PlatformMethods.supports(platform, "set_mpv_vsync") or not platform.set_mpv_vsync(display, roundi(1e9 / rate), latch_lead_ns):
		cadence_supported = false

## The display time (ns on the runtime's clock) of the frame Godot is drawing, and the refresh period;
## 0 where the runtime gives none. 2D->3D's frame interpolation places its pictures by them.
func predicted_display_ns() -> int:
	return _api.get_predicted_display_time() if _api and bound else 0

func refresh_period_ns() -> int:
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	var rate := xr.display_refresh_rate if xr and xr.is_initialized() else 0.0
	return roundi(1e9 / rate) if rate >= 30.0 else 0

func frame_timed() -> bool:
	return predicted_display_ns() > 0 and refresh_period_ns() > 0

## This runtime has the layers (session bound, swapchain functions present).
func offered() -> bool:
	return bound and _flip

## Normal playback can use them: the viewer may have sent everything to the eye buffers.
func available() -> bool:
	return offered() and not LayerRoute.eye_buffer

func capacity() -> int:
	return mini(MAX_LAYERS, maxi(0, runtime_layers - reserved_layers)) if runtime_layers > 0 else 6

func debug_layers() -> Array:
	var result: Array = []
	if not OS.is_debug_build(): return result
	for offset in range(0, _sent.size(), STRIDE):
		result.append({"type": int(_sent[offset]), "eye": int(_sent[offset + 1]), "source": int(_sent[offset + 19]),
			"slot": int(_sent[offset + 26]), "rect": [_sent[offset + 9], _sent[offset + 10], _sent[offset + 11], _sent[offset + 12]]})
	return result

func pip_supported() -> bool:
	return available() and runtime_layers > 0 and PlatformMethods.supports(platform, "render_pip_atlas")

static func _enabled(singleton: String) -> bool:
	if not Engine.has_singleton(singleton):
		return false
	var wrapper := Engine.get_singleton(singleton)
	return wrapper.has_method("is_enabled") and bool(wrapper.is_enabled())

## Android Surface swapchains have different orientation conventions across runtimes/backends.
## GodotVR's MediaPlayer example documents PICO as upright on GLES and Oculus as bottom-up:
## https://github.com/GodotVR/godot-openxr-android-surface-javaclasswrapper-example/blob/main/main.gd
## Unknown runtimes retain the existing flip; this policy does not apply to our uploaded GL pictures.
static func _surface_vertical_flip(runtime_name: String, driver: String, pico_build: bool = false, system_name: String = "") -> bool:
	var runtime := runtime_name.strip_edges().to_lower()
	if runtime.begins_with("oculus") or runtime.begins_with("meta"):
		return driver == "opengl3" or driver == "opengl3_es"
	# The PICO export carries this feature. Do not lose its convention when the runtime name
	# has a vendor prefix, is empty, or changes between PICO system versions.
	if runtime.contains("pico") or runtime.begins_with("pxr") or pico_build or system_name.to_lower().contains("pico"):
		return driver == "vulkan"
	return true

## The layer can show [grade] (a ColorGrade): ungraded, or graded linearly with the extension enabled.
func grades(grade: RefCounted) -> bool:
	if grade == null: return true
	var terms: Dictionary = grade.linear_terms()
	return not terms.is_empty() and (color_scale_bias or (terms.scale == Vector3.ONE and terms.bias == Vector3.ZERO))

func supports(geometry: int, curved: bool) -> bool:
	match geometry:
		Geometry.Geometry.FLAT:
			return _types.get("cylinder" if curved else "quad", false)
		Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.EQUIRECT_360:
			return _types.get("equirect", false)
	return false

func video_requires_eye_buffer(projection: int) -> bool:
	return immersive_video_eye_buffer and projection != Geometry.Geometry.FLAT

## The viewer's choice of the sphere layer on YVR. Its Surface is made another way, so a video playing on
## the layer opens again, as after a new XR session.
func choose_vr_layer(value: int) -> void:
	var was := yvr_trial.on()
	yvr_trial.choose(value)
	if yvr_trial.on() != was: generation += 1

func supports_surface(surface: Node3D, projection: int = -1) -> bool:
	var shape: int = surface.geometry if projection < 0 else projection
	return not video_requires_eye_buffer(shape) and surface.cylinder_layer_compatible() and supports(shape, surface.screen_curve > 0.0)

func _after_bind() -> void:
	# Native bind may have destroyed the old swapchains. Withdraw their
	# addresses before playback can return early to reopen the decoder.
	invalidate()
	# A new binding can omit the limit query. Do not offer optional layers
	# or size picture swapchains from a previous XR session's report.
	runtime_layers = 0
	runtime_image_size = Vector2i.ZERO
	if bound and PlatformMethods.supports(platform, "video_layer_limits"):
		var limits := str(platform.video_layer_limits()).split(" ", false)
		if limits.size() == 3:
			runtime_layers = int(limits[0])
			runtime_image_size = Vector2i(int(limits[1]), int(limits[2]))

## Call every frame: binds the provider to the running session.
func update_session() -> void:
	if not _api or not _api.is_running():
		return
	var session := _api.get_session()
	var space := _api.get_play_space()
	if session == _session and space == _space:
		return
	if session != _session:
		generation += 1 # the native side drops the old session's swapchain on this bind
	_session = session
	_space = space
	_flip = _enabled("OpenXRFbCompositionLayerImageLayoutExtension")
	_settings = _enabled("OpenXRFbCompositionLayerSettingsExtension")
	alpha_blend = _enabled("OpenXRFbCompositionLayerAlphaBlendExtension")
	color_scale_bias = PlatformMethods.supports(platform, "video_layer_color_scale_bias") and bool(platform.video_layer_color_scale_bias())
	bound = platform.bind_video_layer(_api.get_instance(), session, _api.get_instance_proc_addr("xrGetInstanceProcAddr"), space)
	_after_bind()
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	var info := xr.get_system_info() if xr else {}
	var runtime_name := str(info.get("XRRuntimeName", ""))
	var system_name := str(info.get("OpenXRSystemName", ""))
	var pico_build := OS.has_feature("pico")
	var driver := RenderingServer.get_current_rendering_driver_name()
	_surface_flip = _surface_vertical_flip(runtime_name, driver, pico_build, system_name)
	cadence_supported = cadence_runtime(runtime_name, pico_build)
	copy_cadence = not cadence_supported
	hdr_surface = hdr_surface_runtime(runtime_name, pico_build)
	picture_quality = true
	DiagnosticLog.record("video_layer_bound", {"bound": bound, "types": _types, "vertical_flip": _flip,
		"immersive_video_eye_buffer": immersive_video_eye_buffer,
		"surface_vertical_flip": _surface_flip, "runtime": runtime_name, "system": system_name,
		"pico_build": pico_build, "hdr_surface": hdr_surface, "driver": driver, "settings": _settings, "color_scale_bias": color_scale_bias, "alpha_blend": alpha_blend})
	if PlatformMethods.supports(platform, "video_layer_runtime_extensions"):
		# Layer features the runtime offers (colour scale, blending, swapchain state...): one short line.
		var offered := Array(str(platform.video_layer_runtime_extensions()).split(" ", false))
		var layer_extensions := offered.filter(func(name: String):
			return name.contains("composition_layer") or name.contains("swapchain") or name.contains("passthrough") or name.contains("color") or name.contains("space_warp"))
		var qiyu_passthrough := PlatformMethods.supports(platform, "video_layer_qiyu_passthrough") and bool(platform.video_layer_qiyu_passthrough())
		DiagnosticLog.record("xr_layer_extensions", {"names": " ".join(PackedStringArray(layer_extensions)), "qiyu_passthrough_enabled": qiyu_passthrough})
		# Eye, hand and interaction extensions the runtime offers, for gaze-and-pinch on PICO OS 6
		# (docs/PICO_EYE_GAZE_RESEARCH_20261203_CN.md): offered, not necessarily enabled.
		DiagnosticLog.record("xr_input_extensions", {"names": " ".join(PackedStringArray(input_extensions(offered)))})

## Call every frame: follows the environment blend mode, which is ALPHA_BLEND exactly while Thru3D
## shows passthrough (xr_display.gd).
func sync_qiyu_passthrough() -> void:
	if not _qiyu_provider or not _api or not _api.is_running(): return
	update_session()
	# Not `bound`: the QIYU factory runtime lacks Android-surface swapchains, so the video layer bind
	# fails there, after the native side has already kept the session handles passthrough needs.
	if _session == 0: return
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	var wanted := xr != null and xr.environment_blend_mode == XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND
	if wanted == _qiyu_on and _session == _qiyu_session: return
	_qiyu_on = wanted
	_qiyu_session = _session
	var result := int(platform.video_layer_qiyu_passthrough_layer(wanted))
	_qiyu_provider.addresses[0] = maxi(result, 0)
	_qiyu_provider.count = 1 if result > 0 else 0
	DiagnosticLog.record("qiyu_passthrough", {"enabled": wanted, "layer": result > 0, "result": mini(result, 0)})

## A picture swapchain was replaced: the native layers were dropped, send them again.
func invalidate() -> void:
	_sent_count = -1
	_side_count = 0
	if _provider: _provider.count = 0

func set_side_screens(screens: Node) -> void:
	if _side_screens == screens: return
	# A scene can go away while the movie is paused, or between show() and
	# frame end. Withdraw its quads immediately, keeping subtitles and PiP.
	if _side_count > 0 and _sent_count > _side_count:
		var keep := _sent_count - _side_count
		_apply(keep, _sent.slice(0, keep * STRIDE), _provider.orders.slice(0, keep))
	_side_screens = screens
	_side_rejected_generation = -1

func side_screens_shown(screens: Node) -> bool:
	return _side_screens == screens and _side_count > 0 and _sent_count > _side_count

## The caller omits the copies from this show(). Subsequent frames skip them
## until the scene is detached or the runtime provides a new session.
func reject_side_screens(screens: Node) -> void:
	if side_screens_shown(screens): _side_rejected_generation = generation

func hide(owner: Object = null) -> void:
	if owner != null and _owner != null and owner != _owner and _sent_count > 0:
		return
	_apply(0, PackedFloat32Array())

## surface: the video or photo node (media_surface); origin: the XR origin the play space belongs to.
## source PICTURE shows the picture swapchain of [size] pixels; stereo: 1 side by side whatever the
## surface says (a 2D->3D pair), 0 mono, -1 as the surface. blend: OPAQUE, or SOURCE_ALPHA for a
## cut-out picture. extras: overlay layers drawn above it ({"values": STRIDE floats, "order": int}).
## processed: colour, sharpening, logical eyes and alignment are already baked into the picture.
func show(surface: Node3D, origin: XROrigin3D, source: int = SURFACE, size := Vector2(SURFACE_SIZE, SURFACE_SIZE), stereo: int = -1,
		inset := Vector2.ZERO, pano := Vector4(0, 0, 1, 1), blend := OPAQUE, extras: Array = [], processed := false) -> bool:
	var parts := detail
	detail = {}; detail_shown = false
	if not surface.cylinder_layer_compatible(): return false
	var values := layer_values(surface, origin, source, size, stereo, inset, pano, blend, processed)
	if values.is_empty() or values.size() / STRIDE > capacity(): return false
	if yvr_trial.on() and _trial_video(surface) and values[0] == 2.0 and not yvr_trial.may_submit(): return false
	# Window passthrough: an opaque picture becomes masked over the window mask beneath it. Without
	# room for the mask the video shows as before (the window then shows the video, not the room).
	window_mask_applied = window_mask_owner == surface and not window_mask.is_empty() and blend == OPAQUE and alpha_blend \
		and values.size() / STRIDE + extras.size() + 1 <= capacity()
	if window_mask_applied:
		for start in range(0, values.size(), STRIDE): values[start + 27] = MASKED
		extras = extras.duplicate()
		extras.push_front({"values": window_mask, "order": MASK_ORDER})
	var orders := PackedInt32Array()
	for i in values.size() / STRIDE: orders.append(ORDER)
	if not parts.is_empty() and not window_mask_applied and values[0] == 2.0:
		var whole := Vector2(Vector2i(int(parts.across), int(parts.down)) * parts.part)
		var sharp := detail_layers(layer_values(surface, origin, source, whole, stereo, inset, pano, blend, processed), parts)
		# Every eye in one piece needs nothing beneath it. Otherwise the picture itself closes the joins.
		var single := sharp.size() == values.size()
		var under := PackedFloat32Array() if single else values
		if not sharp.is_empty() and (under.size() + sharp.size()) / STRIDE + extras.size() <= capacity():
			var all := under + sharp
			var all_orders := PackedInt32Array() if single else orders.duplicate()
			for i in sharp.size() / STRIDE: all_orders.append(DETAIL_ORDER)
			for extra in extras:
				all.append_array(extra.values); all_orders.append(int(extra.order))
			_owner = surface
			detail_shown = _apply(all.size() / STRIDE, all, all_orders)
			if detail_shown: return true
	# Callers reserve complete eye pairs before preparing them. Reject an overfull
	# transaction rather than silently submitting one eye or dropping a subtitle.
	if values.size() / STRIDE + extras.size() > capacity(): return false
	var eyes := orders.size()
	for extra in extras:
		values.append_array(extra.values)
		orders.append(int(extra.order))
	_owner = surface
	if _side_screens and _side_rejected_generation != generation and runtime_layers > 0 \
			and values[0] == 0.0 and blend == OPAQUE and not processed and not window_mask_applied \
			and inset == Vector2.ZERO and orders.size() + eyes * 2 <= capacity():
		# OpenXR permits the same swapchain image in several frame-end records.
		# Share only the main picture, never the subtitle, mask or PiP entries.
		var sides: PackedFloat32Array = _side_screens.layer_copies(surface, origin, values.slice(0, eyes * STRIDE))
		if sides.size() == eyes * 2 * STRIDE:
			var combined := orders.duplicate()
			for i in eyes * 2: combined.append(ORDER)
			if _apply(combined.size(), values + sides, combined):
				_side_count = eyes * 2
				return true
			# Retry the unchanged main transaction in this frame. Do not cause
			# a decoder reopen or retry failing extra layers on every refresh.
			_side_rejected_generation = generation
	return _apply(values.size() / STRIDE, values, orders)

## A picture that is on the layer in its parts alone, nothing beneath them: a fisheye photo, which the
## decoded picture's own slot cannot show.
func show_parts(surface: Node3D, origin: XROrigin3D, parts: Dictionary) -> bool:
	detail = {}; detail_shown = false
	if parts.is_empty() or not surface.cylinder_layer_compatible() or not window_mask.is_empty(): return false
	var values := detail_layers(layer_values(surface, origin, PICTURE, Vector2(Vector2i(int(parts.across), int(parts.down)) * parts.part)), parts)
	if values.is_empty() or values.size() / STRIDE > capacity(): return false
	var orders := PackedInt32Array()
	for i in values.size() / STRIDE: orders.append(DETAIL_ORDER)
	_owner = surface
	window_mask_applied = false
	detail_shown = _apply(orders.size(), values, orders)
	return detail_shown

## [values] (equirect layers over a picture of the parts' joint size) as one layer per part each eye sees.
static func detail_layers(values: PackedFloat32Array, parts: Dictionary) -> PackedFloat32Array:
	var part := Vector2(parts.part)
	var result := PackedFloat32Array()
	for start in range(0, values.size(), STRIDE):
		var view := Rect2(values[start + 9], values[start + 10], values[start + 11], values[start + 12])
		var turn := Basis(Quaternion(values[start + 5], values[start + 6], values[start + 7], values[start + 8]))
		var across := values[start + 14]; var upper := values[start + 15]; var height := upper - values[start + 16]
		# Read from its last row up, a flipped picture has its last parts on top.
		var reversed := values[start + 17] == 0.0
		for row in int(parts.down):
			for column in int(parts.across):
				var cell := Rect2(Vector2(column, row) * part, part)
				var seen := view.intersection(cell)
				if seen.size.x < 1.0 or seen.size.y < 1.0: continue
				seen = seen.grow_individual(-DETAIL_JOIN if seen.position.x > view.position.x else 0.0, -DETAIL_JOIN if seen.position.y > view.position.y else 0.0,
					-DETAIL_JOIN if seen.end.x < view.end.x else 0.0, -DETAIL_JOIN if seen.end.y < view.end.y else 0.0)
				# The window of the eye's picture this part holds, as fractions from its top left.
				var from := (seen.position - view.position) / view.size
				var to := (seen.end - view.position) / view.size
				var top := 1.0 - to.y if reversed else from.y
				var bottom := 1.0 - from.y if reversed else to.y
				var layer := values.slice(start, start + STRIDE)
				var quat := (turn * Basis(Vector3.UP, -((from.x + to.x) * 0.5 - 0.5) * across)).get_rotation_quaternion()
				layer[5] = quat.x; layer[6] = quat.y; layer[7] = quat.z; layer[8] = quat.w
				layer[9] = seen.position.x - cell.position.x; layer[10] = seen.position.y - cell.position.y
				layer[11] = seen.size.x; layer[12] = seen.size.y
				layer[14] = across * (to.x - from.x)
				layer[15] = upper - top * height; layer[16] = upper - bottom * height
				layer[26] = DETAIL_SLOT + row * int(parts.across) + column
				result.append_array(layer)
	return result

func show_overlays(owner: Object, extras: Array) -> bool:
	if extras.is_empty() or extras.size() > capacity(): return false
	var values := PackedFloat32Array(); var orders := PackedInt32Array()
	for extra in extras:
		values.append_array(extra.values); orders.append(int(extra.order))
	_owner = owner
	return _apply(extras.size(), values, orders)

## Window passthrough (PassthroughWindow): one mask layer for both eyes, set by its surface each frame.
var window_mask := PackedFloat32Array()
var window_mask_owner: Object
## Whether the last show() put the mask beneath the video.
var window_mask_applied := false

## The window mask's layer: the flat screen's own quad or cylinder, or a whole sphere about the panel
## (it only has to cover the video), showing [image] pixels of the mask slot.
func window_mask_values(surface: Node3D, origin: Node3D, image: Vector2) -> PackedFloat32Array:
	var panel: MeshInstance3D = surface.panel
	var pose := origin.global_transform.affine_inverse() * panel.global_transform
	var scale := pose.basis.get_scale()
	pose.basis = pose.basis.orthonormalized()
	var type := 0
	var shape := PackedFloat32Array()
	if surface.geometry == Geometry.Geometry.FLAT:
		var size: Vector2 = surface._flat.size * Vector2(scale.x, scale.y)
		if surface.screen_curve <= 0.0:
			shape = PackedFloat32Array([size.x, size.y])
		else:
			type = 1
			var radius: float = surface._curve_radius() * scale.x
			pose.origin += pose.basis * Vector3(0, 0, radius)
			shape = PackedFloat32Array([radius, size.x / radius, size.x / size.y])
	else:
		type = 2
		shape = PackedFloat32Array([surface.SPHERE_RADIUS * scale.x, TAU, PI * 0.5, -PI * 0.5])
	var quat := pose.basis.get_rotation_quaternion()
	var values := PackedFloat32Array([float(type), 0.0, pose.origin.x, pose.origin.y, pose.origin.z, quat.x, quat.y, quat.z, quat.w,
		0.0, 0.0, image.x, image.y])
	values.append_array(shape)
	values.resize(STRIDE)
	values[17] = 1.0 if _flip else -1.0 # GL pictures are top-first
	values[18] = 0 # no compositor filters: they widen the soft edge into a halo
	values[19] = PICTURE
	values[20] = 1.0; values[21] = 1.0; values[22] = 1.0
	values[26] = MAGNIFIER_SLOT
	values[27] = MASK_WRITE | SOURCE_ALPHA
	return values

## One quad over a picture slot, posed in the origin's space ([pose] places its centre), [size] metres,
## showing [rect] (pixels) of the slot's [image]: subtitles, the magnifier. eye 0 both, 1 left, 2 right.
func quad_values(origin: Node3D, pose: Transform3D, size: Vector2, slot: int, image: Vector2,
		rect := Rect2(), blend := SOURCE_ALPHA, eye := 0) -> PackedFloat32Array:
	var local := origin.global_transform.affine_inverse() * pose
	local.basis = local.basis.orthonormalized()
	var quat := local.basis.get_rotation_quaternion()
	if rect.size == Vector2.ZERO: rect = Rect2(Vector2.ZERO, image)
	var values := PackedFloat32Array([0.0, float(eye), local.origin.x, local.origin.y, local.origin.z, quat.x, quat.y, quat.z, quat.w,
		rect.position.x, rect.position.y, rect.size.x, rect.size.y, size.x, size.y])
	values.resize(STRIDE)
	values[17] = 1.0 if _flip else -1.0 # GL pictures are top-first
	values[18] = NORMAL_SUPER_SAMPLING if _settings else 0
	values[19] = PICTURE
	values[20] = 1.0; values[21] = 1.0; values[22] = 1.0
	values[26] = slot
	values[27] = blend
	return values

## A section of a cylinder over a picture slot: [pose] is the cylinder's centre with the section's
## middle along its -Z; [angle] radians wide, [aspect] its arc length over its height.
func cylinder_values(origin: Node3D, pose: Transform3D, radius: float, angle: float, aspect: float, slot: int,
		image: Vector2, rect := Rect2(), blend := SOURCE_ALPHA) -> PackedFloat32Array:
	var values := quad_values(origin, pose, Vector2.ONE, slot, image, rect, blend)
	values[0] = 1.0
	values[13] = radius; values[14] = angle; values[15] = aspect
	return values

const FISHEYE_PIXELS_PER_DEGREE := 16.0

## Shared angular-density policy for ordinary and transparent main-view caches.
static func fisheye_picture_size(source: Vector2i, span: Vector2, sbs: bool, top_bottom: bool, density: float) -> Vector2i:
	var view_source := Vector2(source.x * (0.5 if sbs and not top_bottom else 1.0), source.y * (0.5 if sbs and top_bottom else 1.0))
	# Snap first so 180 degrees x 16 does not round up an entire allocation step.
	var across := snappedf(minf(rad_to_deg(span.x) * density, maxf(view_source.x, view_source.y)), 0.01)
	var view := Vector2i(ceili(across / 16.0) * 16, ceili(snappedf(across * span.y / span.x, 0.01) / 16.0) * 16)
	if not sbs: return view
	return Vector2i(view.x, view.y * 2) if top_bottom else Vector2i(view.x * 2, view.y)

## Equirect angles (radians): lens width across, at most 180 degrees high.
static func fisheye_span(fov_degrees: float) -> Vector2:
	var across := deg_to_rad(clampf(fov_degrees, 90.0, 360.0))
	return Vector2(across, minf(across, PI))

## STRIDE floats per layer (one, or left and right). The supersampling and sharpness settings become
## the compositor's own filters (no shader on this path).
## inset: the fraction of a flat screen's width/height left to the eye buffers on each side (a photo's
## soft edge drawn there); the layer shows the inner part of the screen and of each eye's picture.
func layer_values(surface: Node3D, origin: Node3D, source_kind: int = SURFACE, image := Vector2(SURFACE_SIZE, SURFACE_SIZE),
		stereo: int = -1, inset := Vector2.ZERO, pano := Vector4(0, 0, 1, 1), blend := OPAQUE, processed := false) -> PackedFloat32Array:
	if not surface.cylinder_layer_compatible(): return PackedFloat32Array()
	var mirror: Vector2i = surface.active_mirror() if surface.has_method("active_mirror") else Vector2i.ZERO
	if mirror != Vector2i.ZERO and not _flip: return PackedFloat32Array()
	# A partial panorama flipped lies on the other side of straight ahead, or of the horizon.
	if mirror.x != 0: pano.x = 1.0 - pano.x - pano.z
	if mirror.y != 0: pano.y = 1.0 - pano.y - pano.w
	var encoded_mirror := mirror
	var sbs: bool = surface.stereo_sbs if stereo < 0 else stereo == 1
	var top_bottom: bool = surface.top_bottom and stereo < 0
	var viewing: int = int(surface.get("viewing_eye")) if not processed and surface.stereo_sbs and surface.get("viewing_eye") != null else 0
	# Picture quality mode: the layer copy has sharpened and graded the decoder's picture already.
	var baked: bool = surface.has_method("layer_picture_baked") and surface.layer_picture_baked(source_kind)
	var filters := 0
	if _settings:
		filters = [0, NORMAL_SUPER_SAMPLING, QUALITY_SUPER_SAMPLING][clampi(supersampling, 0, 2)]
		if not processed and not baked:
			if surface.sharpness >= 0.4: filters |= QUALITY_SHARPENING
			elif surface.sharpness > 0.0: filters |= NORMAL_SHARPENING
	var panel: MeshInstance3D = surface.panel
	var layers: Array = []
	var pose := origin.global_transform.affine_inverse() * panel.global_transform
	var scale := pose.basis.get_scale()
	pose.basis = pose.basis.orthonormalized()
	var shape := PackedFloat32Array()
	var type := 0
	var source_trim := Rect2(0, 0, 1, 1)
	var whole_circle: bool = surface.geometry == Geometry.Geometry.EQUIRECT_360 and pano == Vector4(0, 0, 1, 1)
	var overdrawn: bool = surface.has_method("insta360_recording") and surface.insta360_recording()
	if surface.geometry == Geometry.Geometry.FLAT:
		var size: Vector2 = surface._flat.size * Vector2(scale.x, scale.y) * (Vector2.ONE - 2.0 * inset)
		if surface.has_method("layer_trim"):
			source_trim = surface.layer_trim(surface.layer_rotation if source_kind == SURFACE else 0)
		if surface.has_method("layer_content_scale"): size *= surface.layer_content_scale()
		if surface.screen_curve <= 0.0:
			shape = PackedFloat32Array([size.x, size.y])
			# A rotated source on the decoder surface keeps its coded orientation: turn the quad about its
			# normal (clockwise as the rotation metadata says) with its sides swapped for 90/270.
			var turn: int = int(surface.get("layer_rotation")) if source_kind == SURFACE and surface.get("layer_rotation") != null else 0
			if turn != 0:
				if turn % 180 != 0: encoded_mirror = Vector2i(mirror.y, mirror.x)
				if turn % 180 != 0: shape = PackedFloat32Array([size.y, size.x])
				pose.basis = pose.basis * Basis(Vector3.BACK, -deg_to_rad(turn))
		else:
			type = 1
			var radius: float = surface._curve_radius() * scale.x
			# The mesh bends towards the viewer from the panel origin; the cylinder centre sits on that axis.
			pose.origin += pose.basis * Vector3(0, 0, radius)
			shape = PackedFloat32Array([radius, size.x / radius, size.x / size.y])
	else:
		type = 2
		var span := TAU if surface.geometry == Geometry.Geometry.EQUIRECT_360 else PI
		var upper := PI * 0.5
		var lower := -PI * 0.5
		if surface.geometry == Geometry.Geometry.FISHEYE:
			# A fisheye picture is remapped to equirect over the lens (equirect layers stop at +-90 degrees).
			var fisheye := fisheye_span(float(surface.fisheye_fov))
			span = fisheye.x; upper = fisheye.y * 0.5; lower = -upper
		if surface.geometry == Geometry.Geometry.EQUIRECT_360 and pano != Vector4(0, 0, 1, 1):
			# A partial panorama (photo sphere crop): the image spans only its window of the sphere,
			# centred where its middle column lies (u 0.5 looks along -Z; larger u turns right).
			span = TAU * pano.z
			upper = (0.5 - pano.y) * PI
			lower = (0.5 - (pano.y + pano.w)) * PI
			pose.basis = pose.basis * Basis(Vector3.UP, -(pano.x + pano.z * 0.5 - 0.5) * TAU)
		shape = PackedFloat32Array([surface.SPHERE_RADIUS * scale.x, span, upper, lower])
	# Stereo focus: (radius, half eye separation) in metres for native stereo spheres; zero when off.
	# A processed picture takes it only where AI Alpha plays on one (VideoPipCompositor.alpha_picture).
	# Space lock gives every sphere (mono, generated pairs too) one layer per eye about that eye's
	# place beside the anchor: see MpvVideoDisplay.stereo_focus_shape.
	var locked: bool = type == 2 and surface.has_method("space_locked_view") and surface.space_locked_view()
	var stereo_sphere: bool = type == 2 and sbs and (not processed or surface.get("_alpha_picture_allowed") == true)
	var focus: Vector2 = surface.stereo_focus_shape() * XRServer.world_scale \
		if (locked or stereo_sphere) and surface.has_method("stereo_focus_shape") else Vector2.ZERO
	# Size uses the actual displayed radius, including the ordinary unfocused sphere.
	var size_offset := Vector3.ZERO
	if stereo_sphere and not locked and surface.has_method("stereo_size_offset"):
		size_offset = pose.basis * surface.stereo_size_offset()
	for eye in ([0] if not sbs and not locked else [1, 2]):
		var source := 0
		if sbs:
			var view: int = eye - 1 if viewing == 0 else viewing - 1
			if mirror.x != 0 and viewing == 0: view = 1 - view
			source = 1 - view if surface.swap_eyes and surface.stereo_sbs and not processed else view
		var rect := Rect2(Vector2.ZERO, image)
		var shift := Vector2.ZERO
		if sbs:
			var offset: Vector2 = surface.stereo_offset_uv() if not processed and surface.stereo_sbs and viewing == 0 and surface.has_method("stereo_offset_uv") else Vector2.ZERO
			var sign := -0.5 if eye == 1 else 0.5
			shift = sign * offset
			if mirror.x != 0: shift = -shift # Alignment follows the original logical eye.
			shift *= Vector2.ONE - 2.0 * Vector2(mirror)
			if top_bottom:
				rect = Rect2(0, source * image.y * 0.5, image.x, image.y * 0.5)
			else:
				rect = Rect2(source * image.x * 0.5, 0, image.x * 0.5, image.y)
		if source_trim != Rect2(0, 0, 1, 1):
			rect = Rect2(rect.position + source_trim.position * rect.size, rect.size * source_trim.size)
		if surface.geometry == Geometry.Geometry.FLAT and inset != Vector2.ZERO:
			rect = Rect2(rect.position + rect.size * inset, rect.size * (Vector2.ONE - 2.0 * inset))
		var pixel_start := Vector2(roundf(rect.position.x), roundf(rect.position.y))
		rect = Rect2(pixel_start, Vector2(roundf(rect.end.x), roundf(rect.end.y)) - pixel_start)
		# UV shifts cannot move imageRect outside its eye or the swapchain. Crop valid
		# pixels and move/shrink their destination geometry instead. 360 longitude wraps
		# by rotating the full eye image, without dropping the seam or adding a layer.
		var eye_bounds := rect
		var aligned := _aligned_layer(rect, shift, type, shape, pose, surface.geometry == Geometry.Geometry.EQUIRECT_360)
		rect = aligned.rect
		if whole_circle and rect.size.x > 256.0 and (source_kind == PICTURE or overdrawn): rect = rect.grow_individual(-WRAP_INSET, 0, -WRAP_INSET, 0)
		var eye_pose: Transform3D = aligned.pose
		if encoded_mirror.x != 0:
			rect.position.x = eye_bounds.position.x + eye_bounds.end.x - rect.end.x
			eye_pose.basis *= Basis(Vector3.BACK, PI)
		if encoded_mirror.y != 0:
			rect.position.y = eye_bounds.position.y + eye_bounds.end.y - rect.end.y
		# Only which end of the rectangle is up changes. The rectangle itself counts rows as they are stored, whatever
		# the flag says: turned over as well, an over-under pair gave each eye the other's half (Quest 3, 2026-12-31).
		var invert_origin := encoded_mirror.x != encoded_mirror.y
		var eye_shape: PackedFloat32Array = aligned.shape
		if type == 2 and encoded_mirror.x != 0:
			# The half-turn also exchanges the poles. Keep the vertically aligned
			# latitude window in the same place after rotating the sphere.
			var upper := eye_shape[2]
			eye_shape[2] = -eye_shape[3]
			eye_shape[3] = -upper
		if focus.x > 0.0:
			# Each eye's sphere centred on that eye with its radius at the focused depth.
			var across: Vector3 = surface.stereo_focus_axis() if surface.has_method("stereo_focus_axis") else Vector3.RIGHT
			eye_pose.origin += pose.basis * across * (focus.y if eye == 2 else -focus.y)
			# Zoom and position keep their fraction of the smaller sphere.
			if surface.has_method("stereo_focus_shift"): eye_pose.origin += origin.global_transform.affine_inverse().basis * surface.stereo_focus_shift()
			eye_shape[0] = focus.x
		if size_offset != Vector3.ZERO:
			eye_pose.origin += size_offset * (eye_shape[0] if eye == 2 else -eye_shape[0])
		var quat := eye_pose.basis.get_rotation_quaternion()
		var values := PackedFloat32Array([float(type), float(eye), eye_pose.origin.x, eye_pose.origin.y, eye_pose.origin.z, quat.x, quat.y, quat.z, quat.w])
		values.append_array(PackedFloat32Array([rect.position.x, rect.position.y, rect.size.x, rect.size.y]))
		values.append_array(eye_shape)
		values.resize(STRIDE)
		# Our GL picture textures are top-first. An Android Surface has a producer/runtime
		# convention of its own; never apply the uploaded-picture rule to it unconditionally.
		# -1 omits an unsupported extension; 0 explicitly submits flags=0, as Godot's
		# native layer wrapper does. No flip and no image-layout structure are distinct states.
		values[17] = -1.0 if not _flip else (1.0 if source_kind == PICTURE or _surface_flip else 0.0)
		if invert_origin: values[17] = 1.0 - values[17]
		if type == 2 and _flip and yvr_trial.mode == YvrVrLayer.FLIPPED and _trial_video(surface): values[17] = 1.0 - values[17]
		if debug_image_layout != -2: values[17] = debug_image_layout
		values[18] = filters
		values[19] = source_kind
		var color: Dictionary = {"scale": Vector3.ONE, "bias": Vector3.ZERO} if processed or baked else _color_terms(surface)
		values[20] = color.scale.x; values[21] = color.scale.y; values[22] = color.scale.z
		values[23] = color.bias.x; values[24] = color.bias.y; values[25] = color.bias.z
		values[26] = PICTURE_SLOT
		values[27] = blend
		layers.append(values)
	var packed := PackedFloat32Array()
	for values in layers:
		packed.append_array(values)
	return packed

## Pictures share this class and keep their own rule on YVR (photo_display.gd): the trial is the video's.
static func _trial_video(surface: Object) -> bool: return surface.has_method("layer_capable")

## The surface's colour grade as the layer's linear-light scale/bias; identity when absent or not representable.
func _color_terms(surface: Node3D) -> Dictionary:
	var grade: RefCounted = surface.get("color_grade") as RefCounted
	var terms: Dictionary = grade.layer_terms() if grade and color_scale_bias else {}
	return terms if not terms.is_empty() else {"scale": Vector3.ONE, "bias": Vector3.ZERO}

static func _aligned_layer(eye_rect: Rect2, shift: Vector2, type: int, shape: PackedFloat32Array,
		pose: Transform3D, wrap: bool) -> Dictionary:
	if shift == Vector2.ZERO:
		return {"rect": eye_rect, "shape": shape, "pose": pose}
	var crop_shift := Vector2(0.0 if wrap else shift.x, shift.y)
	var destination := Rect2(Vector2.ZERO, Vector2.ONE).intersection(Rect2(-crop_shift, Vector2.ONE))
	var start := eye_rect.position + (destination.position + crop_shift) * eye_rect.size
	var end := eye_rect.position + (destination.end + crop_shift) * eye_rect.size
	# Integer pixel endpoints keep independent rounding from overflowing a swapchain,
	# while the destination follows the actual quantized source window (no rescaling drift).
	start = Vector2(ceilf(start.x), ceilf(start.y))
	end = Vector2(floorf(end.x), floorf(end.y))
	var rect := Rect2(start, end - start)
	destination = Rect2((start - eye_rect.position) / eye_rect.size - crop_shift, rect.size / eye_rect.size)
	var centre := destination.get_center() - Vector2(0.5, 0.5)
	var mapped := shape.duplicate()
	if type == 0:
		pose.origin += pose.basis * Vector3(centre.x * shape[0], -centre.y * shape[1], 0)
		mapped[0] *= destination.size.x
		mapped[1] *= destination.size.y
	elif type == 1:
		var height := shape[0] * shape[1] / shape[2]
		pose.origin += pose.basis * Vector3(0, -centre.y * height, 0)
		pose.basis *= Basis(Vector3.UP, -centre.x * shape[1])
		mapped[1] *= destination.size.x
		mapped[2] *= destination.size.x / destination.size.y
	else:
		pose.basis *= Basis(Vector3.UP, shift.x * shape[1] if wrap else -centre.x * shape[1])
		mapped[1] *= destination.size.x
		mapped[2] = shape[2] - destination.position.y * (shape[2] - shape[3])
		mapped[3] = shape[2] - destination.end.y * (shape[2] - shape[3])
	return {"rect": rect, "shape": mapped, "pose": pose}

func _apply(count: int, values: PackedFloat32Array, orders := PackedInt32Array()) -> bool:
	_side_count = 0
	if not _provider:
		return false
	if count == _sent_count and values == _sent:
		return true
	if count > 0 and not platform.set_video_layers(count, values):
		DiagnosticLog.record("video_layer_rejected", {"count": count, "values": Array(values)})
		count = 0
		values = PackedFloat32Array()
		platform.set_video_layers(0, values)
	elif count == 0:
		platform.set_video_layers(0, values)
	_sent_count = count
	_sent = values
	var addresses := PackedInt64Array()
	for i in count:
		addresses.append(platform.video_layer_address(i))
	_provider.addresses = addresses
	_provider.orders = orders
	_provider.count = count
	return count > 0
