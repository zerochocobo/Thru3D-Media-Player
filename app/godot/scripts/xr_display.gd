class_name XrDisplay extends RefCounted

const QiyuController := preload("res://scripts/qiyu_controller.gd")
const PlatformMethods := preload("res://scripts/platform_methods.gd")

signal status_changed

var xr: XRInterface
var viewport: Viewport
var environment: Environment
var preview := true
var requested_passthrough := false
var applied_passthrough := false
## Shows the room where the runtime itself has no passthrough (qiyu_sxr.gd).
var room: Node
var session_state := "uninitialized"
var error_code := ""
var render_scale := 1.0
var scenery: Sky
var scenery_rotation := Vector3.ZERO
const FALLBACK_COLOR := Color(0.035, 0.045, 0.06)
var _plain_color := FALLBACK_COLOR
## The video is on a compositor layer beneath the eye buffers: they render transparent (only then does
## Godot's blending keep correct alpha over the hole) and the backdrop draws the sky instead.
var video_layer := false
var menu_layers := false
var browser_layer := false
var pc_layer := false
## The reading mode's pages lie on layers beneath the eye buffer too.
var book_layers := false
var backdrop: MeshInstance3D
var _panorama_backdrop: ShaderMaterial
var _spatial_backdrop: ShaderMaterial
const BACKDROP_RADIUS := 900.0

## parent: the XR camera, so the backdrop sphere stays centred on the eyes.
func attach_backdrop(parent: Node3D) -> void:
	backdrop = MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = BACKDROP_RADIUS
	sphere.height = BACKDROP_RADIUS * 2.0
	backdrop.mesh = sphere
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/layer_backdrop.gdshader")
	_panorama_backdrop = material
	backdrop.material_override = material
	backdrop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	set_backdrop_last(true)
	backdrop.visible = false
	parent.add_child(backdrop)

## GLES3 sorts opaque draws by a coarse depth from the eyes to each object's centre. This sphere is
## centred on the eyes, so it came first: every eye pixel ran the sky shader (the beach's clouds and
## time of day) and the scene then painted over it. Sorted last, the depth test drops it wherever the
## scene covers it, as the engine's own sky is. Debug A/B: perf_tune backdrop_last.
func set_backdrop_last(last: bool) -> void:
	if backdrop: backdrop.sorting_offset = -1.0e7 if last else 0.0

## Debug A/B only (perf_tune render_fraction): a fixed eye-buffer fraction that wins over the
## render scale policy below; below 0 returns to the policy.
var debug_render_fraction := -1.0
func set_render_fraction(fraction: float) -> void:
	debug_render_fraction = fraction
	_apply_render_region()

## Debug A/B only (perf_tune backdrop_hidden): no render layer, so no camera draws the sphere.
func set_backdrop_hidden(hidden: bool) -> void:
	if backdrop: backdrop.layers = 0 if hidden else 1

func set_video_layer(active: bool) -> void:
	if active == video_layer: return
	video_layer = active
	if environment: _set_background(applied_passthrough)

func set_menu_layers(active: bool) -> void:
	if active == menu_layers: return
	menu_layers = active
	_scale_hold = SCALE_HOLD_USEC; _scale_raised = false
	if environment: _set_background(applied_passthrough)

func set_book_layers(active: bool) -> void:
	if active == book_layers: return
	book_layers = active
	if environment: _set_background(applied_passthrough)

func set_browser_layer(active: bool) -> void:
	if active == browser_layer: return
	browser_layer = active
	if environment: _set_background(applied_passthrough)

func set_pc_layer(active: bool) -> void:
	if active == pc_layer: return
	pc_layer = active
	if environment: _set_background(applied_passthrough)

func set_scenery(value: Sky, yaw_degrees: float = 0.0, spatial_backdrop: ShaderMaterial = null, plain_color: Color = FALLBACK_COLOR) -> void:
	scenery = value
	_plain_color = plain_color
	_spatial_backdrop = spatial_backdrop
	# PanoramaSkyMaterial puts the texture seam along the viewer's default -Z axis.
	# Treat 0 degrees as the image centre facing forward; keep user rotation relative to it.
	scenery_rotation = Vector3(0, deg_to_rad(yaw_degrees) + (0.0 if spatial_backdrop else PI), 0)
	if environment: _set_background(applied_passthrough)

func configure(target_viewport: Viewport, target_environment: Environment, interface: XRInterface, desktop_preview: bool) -> bool:
	viewport = target_viewport
	environment = target_environment
	xr = interface
	preview = desktop_preview
	_set_background(false)
	_apply_msaa()
	if preview:
		session_state = "desktop_preview"
		status_changed.emit()
		return true
	if xr != null and "render_target_size_multiplier" in xr:
		xr.render_target_size_multiplier = render_scale
	if xr == null or (not xr.is_initialized() and not xr.initialize()):
		error_code = "XR_INITIALIZATION_FAILED"
		session_state = "failed"
		DiagnosticLog.record("xr_initialization_failed")
		status_changed.emit()
		return false
	viewport.use_xr = true
	var info: Dictionary = xr.get_system_info() if xr.has_method("get_system_info") else {}
	wave = wave_runtime(str(info.get("XRRuntimeName", "")), str(info.get("OpenXRSystemName", "")))
	yvr = PlatformMethods.yvr_openxr()
	qiyu = QiyuController.runtime or QiyuController.vr700_runtime(str(info.get("OpenXRSystemName", "")))
	if wave or yvr or qiyu: climb_enabled = true
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	for event in ["session_begun", "session_focussed", "session_visible", "session_synchronized", "session_stopping", "session_loss_pending", "instance_exiting"]:
		if xr.has_signal(event):
			xr.connect(event, _on_session_event.bind(event))
	if xr.has_signal("user_presence_changed"):
		xr.connect("user_presence_changed", _on_presence_changed)
	session_state = "initialized"
	DiagnosticLog.record("xr_initialized", capabilities())
	status_changed.emit()
	_join_session.call_deferred()
	return true

## launch.gd may already have the session running, and its events only fire once.
func _join_session() -> void:
	if session_state != "initialized" or not xr.has_method("get_session_state"): return
	match xr.get_session_state():
		OpenXRInterface.SESSION_STATE_READY: _on_session_event("session_begun")
		OpenXRInterface.SESSION_STATE_SYNCHRONIZED: _on_session_event("session_synchronized")
		OpenXRInterface.SESSION_STATE_VISIBLE: _on_session_event("session_visible")
		OpenXRInterface.SESSION_STATE_FOCUSED: _on_session_event("session_focussed")

## A package without the Quest device declarations on a Meta runtime ("Oculus Generic", 72 Hz only,
## no passthrough). The runtime withholds what the Quest package would get.
static func wrong_package(runtime_name: String, quest_build: bool) -> bool:
	return not quest_build and runtime_name == "Oculus"

static func package_kind() -> String:
	return "quest" if OS.has_feature("quest") else "pico" if OS.has_feature("pico") else "openxr"

func on_wrong_package() -> bool:
	return xr != null and xr.is_initialized() and wrong_package(str(xr.get_system_info().get("XRRuntimeName", "")), OS.has_feature("quest"))

func supports_passthrough() -> bool:
	return not preview and xr != null and xr.is_initialized() and (room != null or XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND in xr.get_supported_environment_blend_modes())

func set_passthrough(enabled: bool) -> bool:
	if enabled and not supports_passthrough():
		error_code = "XR_PASSTHROUGH_UNAVAILABLE"
		DiagnosticLog.record("display_mode_rejected", {"requested": enabled, "reason": error_code})
		status_changed.emit()
		return false
	requested_passthrough = enabled
	return _apply_requested_mode()

func _apply_requested_mode() -> bool:
	if room:
		room.show_room(requested_passthrough)
	elif xr != null and xr.is_initialized() and not preview:
		var mode := XRInterface.XR_ENV_BLEND_MODE_ALPHA_BLEND if requested_passthrough else XRInterface.XR_ENV_BLEND_MODE_OPAQUE
		xr.environment_blend_mode = mode
		if xr.environment_blend_mode != mode:
			error_code = "XR_BLEND_MODE_REJECTED"
			DiagnosticLog.record("display_mode_rejected", {"requested": requested_passthrough, "reason": error_code})
			status_changed.emit()
			return false
	_set_background(requested_passthrough)
	applied_passthrough = requested_passthrough
	error_code = ""
	DiagnosticLog.record("display_mode_applied", {"passthrough": applied_passthrough, "session": session_state})
	status_changed.emit()
	return true

## Window passthrough: the camera runs (alpha blend) but the scenery stays, drawn by the backdrop;
## only the window's hole in the eye buffers lets the room through.
var keep_scenery := false

func set_keep_scenery(enabled: bool) -> void:
	if enabled == keep_scenery: return
	keep_scenery = enabled
	if environment: _set_background(applied_passthrough)

func _set_background(transparent: bool) -> void:
	# Browser pages and PC desktops can remain underlays with every menu hidden.
	var layer := (video_layer or menu_layers or browser_layer or pc_layer or book_layers) and not preview
	var keep := transparent and keep_scenery and backdrop != null
	viewport.transparent_bg = transparent or layer
	environment.sky = null if transparent or layer else scenery
	environment.sky_rotation = scenery_rotation
	# Meta reconstruction passthrough needs a transparent environment color too.
	# BG_CLEAR_COLOR inherits the project's opaque dark clear color.
	environment.background_mode = Environment.BG_SKY if scenery and not transparent and not layer else Environment.BG_COLOR
	environment.background_color = Color(0, 0, 0, 0) if transparent or layer else _plain_color
	if backdrop:
		backdrop.visible = (layer and not transparent) or keep
		backdrop.material_override = _spatial_backdrop if _spatial_backdrop else _panorama_backdrop
		var material := backdrop.material_override as ShaderMaterial
		material.set_shader_parameter("orientation", Basis.from_euler(scenery_rotation).inverse())
		if _spatial_backdrop: return
		var sky_material := scenery.sky_material as PanoramaSkyMaterial if scenery else null
		var panorama: Texture2D = sky_material.panorama if sky_material else null
		material.set_shader_parameter("background", _plain_color)
		material.set_shader_parameter("has_panorama", panorama != null)
		material.set_shader_parameter("panorama", panorama)
		material.set_shader_parameter("energy_multiplier", sky_material.energy_multiplier if sky_material else 1.0)
		# Godot samples the sky with the inverse sky rotation applied to the world direction.
		material.set_shader_parameter("orientation", Basis.from_euler(scenery_rotation).inverse())

func _on_session_event(event: String) -> void:
	session_state = event
	DiagnosticLog.record(event, {"requested_passthrough": requested_passthrough})
	if event in ["session_begun", "session_focussed"]:
		# Reapply the user's mode after session resume; do not destroy the runtime.
		_apply_requested_mode()
		apply_performance_levels()
		_requested_refresh = 0.0
		_apply_refresh()
	status_changed.emit()

# Playback and photo depth request sustained-high CPU/GPU levels (GPU inference and network demux
# are invisible to the runtime's frame timing). Menus and idle request sustained-low: the Quest 3
# idle menu then runs at levels 2/1 instead of 4/4.
var performance_levels := "default"
# Fixed foveated rendering for the eye buffers (0 off .. 3 high); the 8K video is sampled
# for every eye pixel at the display rate, so the periphery is a large bandwidth cost.
var foveation_level := 0
func set_foveation(level: int) -> void:
	foveation_level = clampi(level, 0, 3)
	_apply_foveation()

func wanted_foveation() -> int:
	if not scene_relief: return foveation_level
	var relief := SCENE_RELIEF_FOVEATION if debug_relief_foveation < 0 else debug_relief_foveation
	return maxi(foveation_level, relief)

func _apply_foveation() -> void:
	if xr is OpenXRInterface and xr.is_initialized() and "foveation_level" in xr:
		var level := wanted_foveation()
		xr.foveation_dynamic = false
		xr.foveation_level = level
		DiagnosticLog.record("xr_foveation", {"level": level, "applied": xr.foveation_level, "scene_relief": scene_relief})

## The beach at any rate and cinema halls above 90 Hz use high fixed foveation.
## Only eye-buffer content loses peripheral detail. Compositor layers keep their resolution.
## The eye-buffer size never changes while the session runs: every live render_target_size_multiplier
## change leaks the old GLES3 targets on Quest (Godot 4.7.2, 8K playback: +44..82 MB per change, never
## freed). Shrinking per video open (layer relief, scene relief's 1.0x cap) reached 3 GB and froze the
## headset on 2026-11-13.
const SCENE_RELIEF_FOVEATION := 3
## Debug A/B only: replaces SCENE_RELIEF_FOVEATION when 0 or more.
var debug_relief_foveation := -1
## Keep the scene request while the switch is off so re-enabling it applies immediately.
var _scene_relief_requested := false
var scene_foveation := true:
	set(enabled):
		if scene_foveation == enabled: return
		scene_foveation = enabled
		set_scene_relief(_scene_relief_requested)
var scene_relief := false
var _space_pro := false

## Display policies use the headset identity, independent of eye permissions.
func configure_headset(platform: Object) -> void:
	_space_pro = PlatformMethods.supports(platform, "is_space_pro") and platform.is_space_pro()

func set_scene_relief(requested: bool) -> void:
	_scene_relief_requested = requested
	var enabled := requested and (scene_foveation or debug_relief_foveation >= 0)
	if enabled == scene_relief: return
	scene_relief = enabled
	_apply_foveation()
	DiagnosticLog.record("xr_scene_relief", {"enabled": enabled, "render_scale": render_scale})

## Every eye-buffer edge (beach and cinema silhouettes, menu panels, controllers, rays) steps and
## crawls without multisampling. Quest 3, separate cold starts at 545 MHz: cinema 7.5 -> 8.8 ms, beach
## about +1.3 ms too; low-end GPUs have no such headroom and keep it off. Applied once before the
## session renders: a later change does not rebuild the XR eye-buffer targets and has no effect.
const EYE_MSAA := Viewport.MSAA_4X
var eye_msaa := EYE_MSAA
func _apply_msaa() -> void:
	if viewport == null or viewport.msaa_3d == eye_msaa: return
	viewport.msaa_3d = eye_msaa
	DiagnosticLog.record("xr_msaa", {"msaa_3d": eye_msaa})

## Debug A/B only: one of PERFORMANCE_LEVELS' keys.
var debug_performance_level := ""
var performance_demand := false
func set_performance_demand(high: bool) -> void:
	if high == performance_demand: return
	performance_demand = high
	_climb = 0; _short_windows = 0; _scene_short = 0
	if xr != null and xr.is_initialized(): apply_performance_levels()

## PICO keeps the requested clocks even while the app misses frames (PICO 4, 2026-12-05, menus
## hidden: beach 52 fps at sustained-high and 65 at boost, cinema with its menu open 56 and 70; 20
## minutes of beach at boost, unworn, held 587 MHz at 66-69 °C and 72 fps). There, two straight
## seconds under 92% of the refresh rate raise the level one step, up to boost, until the demand
## changes. Quest raises clocks itself and keeps the plain levels. Every PICO model climbs the same
## way; one that keeps up never climbs.
const CLIMB_LEVELS: Array[String] = ["sustained_low", "sustained_high", "boost"]
const CLIMB_WINDOW_USEC := 1000000
const CLIMB_SHORT := .92
const CLIMB_WINDOWS := 2
var climb_enabled := OS.has_feature("pico")
var _climb := 0
var _short_windows := 0
## Short windows in a row that no menu work explains: only these make the picture smaller.
var _scene_short := 0
var _menu_quiet_until := 0
var _window_start := 0
var _window_frames := 0
var _window_fps := 0.0 # of the window before this one
var _last_frame := 0

## The viewer just worked a menu. Rebuilding a page misses frames on the CPU, which a smaller picture
## does not win back, and each step moves the menu outlines, cut in the eye buffer, against their text
## (Space Pro G8PZNGBV: 113 steps in one log). In the logs those frames fell within 2.5 s of the press.
## Clocks still climb: they do help the CPU.
const MENU_QUIET_USEC := 3000000
func note_menu_input(now_usec: int) -> void:
	_menu_quiet_until = now_usec + MENU_QUIET_USEC

## Once per frame. steady: a frame the app is meant to keep up in (session focused, nothing
## compiling); anything else, or a gap of a quarter second, starts the count again.
func note_frame(now_usec: int, refresh: float, steady: bool) -> void:
	if refresh <= 0.0 or (not climb_enabled and not dynamic_resolution): return
	if qiyu: refresh = minf(refresh, QIYU_REFRESH)
	if not steady or _last_frame == 0 or now_usec - _last_frame > 250000:
		_last_frame = now_usec; _window_start = now_usec; _window_frames = 0
		if not steady: _short_windows = 0; _scene_short = 0
		return
	_last_frame = now_usec
	_window_frames += 1
	var elapsed := now_usec - _window_start
	if elapsed < CLIMB_WINDOW_USEC: return
	var fps := _window_frames * 1000000.0 / elapsed
	var short := fps < refresh * CLIMB_SHORT
	_short_windows = _short_windows + 1 if short else 0
	# A window that began while the menu was being worked says nothing about the scene.
	_scene_short = _scene_short + 1 if short and _window_start >= _menu_quiet_until else 0
	var quiet := _window_start >= _menu_quiet_until
	var recent := (fps + _window_fps) * .5 if _window_fps > 0.0 else fps
	_window_fps = fps
	_window_start = now_usec; _window_frames = 0
	if quiet: _judge_scale(now_usec, fps, refresh)
	if fps >= refresh * SCALE_GOOD: _raise_scale(now_usec, fps)
	if not climb_enabled or _base_level() + _climb >= CLIMB_LEVELS.size() - 1:
		_short_windows = 0
		if _scene_short < CLIMB_WINDOWS: return
		_scene_short = 0
		if dynamic_resolution and scale_allowed and not QiyuController.fixed_eye_buffer(): _lower_scale(now_usec, recent)
		return
	if _short_windows < CLIMB_WINDOWS: return
	_short_windows = 0; _scene_short = 0
	_climb += 1
	DiagnosticLog.record("xr_performance_climb", {"fps": snappedf(fps, .1), "refresh": refresh, "level": CLIMB_LEVELS[_base_level() + _climb]})
	if xr != null and xr.is_initialized(): apply_performance_levels()

## Every headset can reduce scene resolution after two slow seconds with no menu just worked. PICO
## raises clocks to boost first. Godot's OpenXR render region draws into the top-left of each
## swapchain image and the compositor scales it to the full view; nothing is reallocated (a live
## render_target_size_multiplier change leaks, see above). Native layers keep their resolution,
## but the translucent control bar and coverage masks still depend on the projection.
## PICO 4, beach at 490 MHz, menus hidden: 0.85 saved 4.8 ms a frame, 0.75 saved 7.2; at boost with
## the menu open (the compositor then blends the whole eye buffer) 0.7 held 62-72 fps depending on
## the view, 0.6 held 72. The floor stays 0.7 (user's choice): at 0.6 the scene and the menu
## outlines, which are cut in the eye buffer, turned visibly coarse (2026-12-06). After a hold at 72 the scale tries one step up; falling short within
## SCALE_HOLD_USEC of that doubles the hold, so a scene at its limit settles instead of pumping
## (each failed try costs about two seconds near 60 fps). Opening or closing the menus changes the
## load: the hold starts again short. Another scene starts again at full size.
## A smaller picture only helps a headset its GPU holds back. Quest 2, flat film with dense comments
## (2027-01-01): 61 fps at 0.7 and at full size alike, for 0.65 ms of GPU time, and every comment and
## subtitle drawn here turned soft. So the size is given back when the frames do not come, and the next
## try waits: a minute, then twice as long each time, or until the load has clearly grown.
## QIYU sharp display hands Godot's whole swapchain image to SXR, which knows nothing of the
## render region: a smaller region showed the stale border with it and warped with the head
## (VR700, 0.20.1). There the eye buffer always stays full.
const SCALE_STEPS: Array[float] = [1.0, .9, .8, .7]
const SCALE_GOOD := .97
const SCALE_HOLD_USEC := 10000000
const SCALE_HOLD_MAX_USEC := 640000000
const SCALE_GAIN := 1.06 # fps a smaller picture must bring; a second's count wavers by 3 %
const SCALE_JUDGE_WINDOWS := 3
const SCALE_VAIN_USEC := 60000000
const SCALE_HEAVIER := .9
var _scale_step := 0
var _scale_hold := SCALE_HOLD_USEC
var _scale_since := 0
var _scale_raised := false
var _scene_key := ""
var _judge_from := 0.0 # fps at full size before the steps being judged, 0 when none are
var _judge_sum := 0.0
var _judge_windows := 0
var _vain_fps := 0.0
var _vain_until := 0
var _vain_hold := 0
var _render_api: OpenXRAPIExtension

## The saved switch is independent of the current media path and PICO clock control.
var dynamic_resolution := true:
	set(enabled):
		if dynamic_resolution == enabled: return
		dynamic_resolution = enabled
		_short_windows = 0; _scene_short = 0
		_last_frame = 0
		_vain_until = 0; _vain_hold = 0
		_reset_scale()

## A video, photo or PC stream drawn into the eye buffer always keeps the selected resolution.
var scale_allowed := true
func set_scale_allowed(allowed: bool) -> void:
	if allowed == scale_allowed: return
	scale_allowed = allowed
	if not allowed: _reset_scale()

func set_scene_key(key: String) -> void:
	if key == _scene_key: return
	_scene_key = key
	_vain_until = 0; _vain_hold = 0
	_reset_scale()

func _reset_scale() -> void:
	_scale_hold = SCALE_HOLD_USEC; _scale_raised = false; _judge_from = 0.0
	if _scale_step != 0:
		_scale_step = 0
		_apply_render_region()

func render_fraction() -> float:
	return debug_render_fraction if debug_render_fraction > 0.0 else SCALE_STEPS[_scale_step]

func _lower_scale(now_usec: int, fps: float) -> void:
	# Still short at the floor: the hold counts from here.
	if _scale_step >= SCALE_STEPS.size() - 1:
		_scale_since = now_usec; _scale_raised = false
		return
	if _scale_raised and now_usec - _scale_since < SCALE_HOLD_USEC:
		_scale_hold = mini(_scale_hold * 2, SCALE_HOLD_MAX_USEC)
	if _scale_step == 0:
		if now_usec < _vain_until and fps >= _vain_fps * SCALE_HEAVIER: return
		_judge_from = fps
	_judge_sum = 0.0; _judge_windows = 0
	_scale_raised = false; _scale_since = now_usec
	_scale_step += 1
	_apply_render_region(fps)

## Each second after a step down, until it has settled: did the smaller picture bring frames?
func _judge_scale(now_usec: int, fps: float, refresh: float) -> void:
	if _judge_from <= 0.0: return
	_judge_sum += fps; _judge_windows += 1
	if _judge_windows < SCALE_JUDGE_WINDOWS: return
	var mean := _judge_sum / _judge_windows
	var before := _judge_from
	_judge_from = 0.0
	if mean >= minf(before * SCALE_GAIN, refresh * SCALE_GOOD): return
	_vain_fps = mean
	_vain_hold = clampi(_vain_hold * 2, SCALE_VAIN_USEC, SCALE_HOLD_MAX_USEC); _vain_until = now_usec + _vain_hold
	DiagnosticLog.record("xr_render_scale_vain", {"fps": snappedf(mean, .1), "before": snappedf(before, .1), "fraction": render_fraction(), "hold_s": _vain_hold / 1000000})
	_reset_scale()

func _raise_scale(now_usec: int, fps: float) -> void:
	if _scale_step == 0 or now_usec - _scale_since < _scale_hold: return
	_scale_raised = true; _scale_since = now_usec
	_scale_step -= 1
	_apply_render_region(fps)

func _apply_render_region(fps: float = 0.0) -> void:
	if xr == null or not xr.is_initialized(): return
	if _render_api == null: _render_api = OpenXRAPIExtension.new()
	var fraction := 1.0 if QiyuController.sharp else clampf(render_fraction(), .5, 1.0)
	var full: Vector2 = xr.get_render_target_size()
	var region := Rect2i() if fraction >= .999 else Rect2i(Vector2i.ZERO, Vector2i((full * fraction).round()))
	_render_api.set_render_region(region)
	DiagnosticLog.record("xr_render_scale", {"fraction": fraction, "region": [region.size.x, region.size.y],
		"fps": snappedf(fps, .1), "hold_s": _scale_hold / 1000000})

## HTC's VIVE Wave runtime (Focus 3, XR Elite...). At sustained-low its menus ran 5-15 fps and the
## Christmas cabin about 5; at sustained-high 13-26 (GitHub issue 23, 2026-12-16). There the
## level never drops below sustained-high and climbs to boost like PICO.
var wave := false
static func wave_runtime(runtime_name: String, system_name: String) -> bool:
	return runtime_name.strip_edges().to_upper().begins_with("VIVE WAVE") or system_name.strip_edges().to_upper().begins_with("WAVE:")

## YVR (YVR 1, YVR 2, MR) raises no clocks by itself either: one test device stayed at its 3/3
## levels for 16 minutes under sustained-low, the GPU at 94 % and a median of 46 fps. Same rule.
var yvr := false

## QIYU, on either runtime, climbs too (user, 2026-12-27) from the plain levels: TAKT7PAH (A091, 0.20.5)
## showed 4K24 2D to 3D at 35 fps for its whole length under sustained-high. No headset here: what boost
## gains and how warm it gets are unknown until a user's log says (xr_performance_climb). Its runtimes
## may report 90 Hz while showing 72 (no log ever passed 72 fps), so a steady 72 must not count as short.
var qiyu := false
const QIYU_REFRESH := 72.0

func _base_level() -> int:
	return 1 if performance_demand or wave or yvr else 0

## The level the policy asks for: sustained-high under demand, sustained-low without, plus any climb.
func wanted_level() -> String:
	return CLIMB_LEVELS[mini(_base_level() + _climb, CLIMB_LEVELS.size() - 1)]

## A seek reopens the video and briefly leaves the playing state. Dropping to sustained-low for
## those 20-300 ms (every seek, PICO 4 Ultra 2026-11-09) lets PICO lower clocks it then raises
## slowly: the seconds after a seek stuttered. Raises apply at once; drops must hold this long.
const PERFORMANCE_SETTLE_MS := 3000
var _performance_low_since := -1
func request_performance_demand(high: bool, now_ms: int) -> void:
	if high or not performance_demand:
		_performance_low_since = -1
		set_performance_demand(high)
	elif _performance_low_since < 0:
		_performance_low_since = now_ms
	elif now_ms - _performance_low_since >= PERFORMANCE_SETTLE_MS:
		_performance_low_since = -1
		set_performance_demand(false)
const PERFORMANCE_LEVELS := {"power_savings": OpenXRInterface.PERF_SETTINGS_LEVEL_POWER_SAVINGS,
	"sustained_low": OpenXRInterface.PERF_SETTINGS_LEVEL_SUSTAINED_LOW,
	"sustained_high": OpenXRInterface.PERF_SETTINGS_LEVEL_SUSTAINED_HIGH,
	"boost": OpenXRInterface.PERF_SETTINGS_LEVEL_BOOST}
func apply_performance_levels() -> void:
	if not (xr is OpenXRInterface) or not xr.has_method("set_gpu_level"):
		performance_levels = "unsupported"
		return
	var level := debug_performance_level if PERFORMANCE_LEVELS.has(debug_performance_level) else wanted_level()
	xr.set_cpu_level(PERFORMANCE_LEVELS[level])
	xr.set_gpu_level(PERFORMANCE_LEVELS[level])
	performance_levels = level
	_apply_foveation()
	DiagnosticLog.record("xr_performance_levels", {"cpu": performance_levels, "gpu": performance_levels})

## Wanted display refresh rate; 0 is the menu rate: the lowest rate from 72 Hz, the cheapest for the
## compositor menu layers (the runtime otherwise keeps whatever rate the app last requested).
var refresh_preference := 0.0
## The runtime switches rates asynchronously, so its reported rate can still be the old one right
## after a request; compare against the last request and re-request if the runtime diverges.
var _requested_refresh := 0.0
var _requested_ms := 0
const REFRESH_RETRY_MS := 2000
func set_refresh_preference(rate: float) -> void:
	if is_equal_approx(rate, refresh_preference): return
	refresh_preference = rate
	_apply_refresh()

## Debug A/B only: a fixed rate that wins over the policy (0 = policy).
var debug_refresh := 0.0
func set_debug_refresh(rate: float) -> void:
	debug_refresh = rate; _requested_refresh = 0.0; _apply_refresh()

func _apply_refresh() -> void:
	if not (xr is OpenXRInterface) or not xr.is_initialized() or preview: return
	var rate := refresh_preference if refresh_preference > 0.0 else menu_refresh_rate(available_refresh_rates())
	if debug_refresh > 0.0: rate = debug_refresh
	if rate <= 0.0 or is_equal_approx(rate, _requested_refresh): return
	_requested_refresh = rate; _requested_ms = Time.get_ticks_msec()
	if _refresh_fixed(): return
	if not is_equal_approx(rate, xr.display_refresh_rate): set_refresh_rate(rate)

## Called every frame: repeats the last request while the runtime reports another rate.
func check_refresh() -> void:
	if _requested_refresh <= 0.0 or not (xr is OpenXRInterface) or not xr.is_initialized() or preview: return
	if is_equal_approx(xr.display_refresh_rate, _requested_refresh): return
	if Time.get_ticks_msec() - _requested_ms < REFRESH_RETRY_MS: return
	if _refresh_fixed(): return
	_requested_ms = Time.get_ticks_msec()
	set_refresh_rate(_requested_refresh)

## A runtime whose current rate is missing from its own list cannot be switched: the Dream Pro (A7-P / A7-B)
## Monado (VR700/SXR) lists only 90 Hz, shows 72, and every request reset its frame pacer for a
## second before SXR pulled it back to 72 - one reset every 2 s for a whole session (
## 2026-11-30). Quest and PICO always report a listed rate; 0 (not known yet) keeps requesting.
static func refresh_unswitchable(current: float, available: Array) -> bool:
	if not is_finite(current) or current <= 0.0 or available.is_empty(): return false
	return not available.any(func(rate): return absf(float(rate) - current) < 0.5)

var _refresh_fixed_logged := false
func _refresh_fixed() -> bool:
	var current: float = xr.display_refresh_rate
	var available := available_refresh_rates()
	if not refresh_unswitchable(current, available): return false
	if not _refresh_fixed_logged:
		_refresh_fixed_logged = true
		DiagnosticLog.record("xr_refresh_fixed", {"current": current, "available": available, "requested": _requested_refresh})
	return true

func available_refresh_rates() -> Array:
	if not (xr is OpenXRInterface) or not xr.is_initialized() or preview: return []
	return xr.get_available_display_refresh_rates()

## Listed rates from 72 Hz up, slowest first. Quest 2 also lists 60 Hz, where its panel visibly flickers:
## 30 and 60 fps videos went there at every cap (issue 27).
static func steady_refresh_rates(available: Array) -> Array:
	var rates: Array = available.map(func(rate): return float(rate)).filter(func(rate): return rate >= 71.5)
	rates.sort()
	return rates

static func menu_refresh_rate(available: Array) -> float:
	var rates := steady_refresh_rates(available)
	return rates[0] if not rates.is_empty() else 0.0

## Interpolation can fill any refresh. Only Space Pro opts into the shorter 90 Hz
## frame budget, and only if both the user's cap and the runtime allow it.
func interpolation_refresh_rate(available: Array, cap: float) -> float:
	if _space_pro and cap >= 90.0:
		var high := listed_refresh_rate(90.0, available)
		if high > 0.0: return high
	return listed_refresh_rate(72.0, available)

## Display rate for a video: the lowest rate up to [cap] Hz showing every frame for the same number
## of refreshes (24 -> 72, 30 -> 90, 60 -> 120 Hz). Without one, a 120 Hz cap or a cap at the panel's
## top rate shortens the uneven repeats with the fastest panel; lower caps keep the menu rate. PICO
## Space Pro lists only 72 and 90 Hz, so "Up to 90 Hz" left 60 fps at 72 while "Up to 120 Hz" gave it
## 90 (log user 2026-12-06).
static func video_refresh_rate(fps: float, available: Array, cap: float) -> float:
	if not is_finite(fps) or fps < 10.0 or fps > 130.0: return 0.0
	var panel := steady_refresh_rates(available)
	var rates: Array = panel.filter(func(rate): return rate <= cap + 0.5)
	for rate in rates:
		var repeats := roundf(rate / fps)
		if repeats >= 1.0 and absf(rate - repeats * fps) <= rate * 0.005: return rate
	if rates.is_empty(): return 0.0
	return rates[-1] if cap > 90.5 or rates[-1] >= panel[-1] - 0.5 else 0.0

## Playback above 90 Hz that the app cannot fill is worse than a slower panel: Quest 3 at 120 Hz with
## passthrough, a sharpening picture copy and 1.25 render scale drew 62-72 frames a second, 50 with the
## control bar up (22 on a user's headset), and a steady 72 at 72 Hz (2026-11-26). A second counts as
## slow below 80% of the rate, with a menu up or not: plain passthrough playback measured 108-111 of 120
## and stays, its 88-92 with the control bar up (46 late frames a second) moves the file to 72 Hz.
## A switch blanks the panel for a moment and the file keeps the slower rate, so a control bar that
## only waits out its 5 idle seconds does not count: a slow run that had a menu up in any of its
## seconds takes 10 of them (the frame counter still reads low for a second after the bar hides).
const REFRESH_SLOW_RATIO := 0.8
const REFRESH_SLOW_SECONDS := 5
const REFRESH_SLOW_MENU_SECONDS := 10
static func refresh_slow(fps: float, rate: float) -> bool:
	return rate > 90.5 and fps < rate * REFRESH_SLOW_RATIO

## Use the same tolerance for showing a mode and requesting it. Keep the runtime's exact value.
static func listed_refresh_rate(rate: float, available: Array) -> float:
	var chosen := 0.0
	for candidate in available:
		if absf(float(candidate) - rate) < 0.5: chosen = float(candidate)
	return chosen

## Display refresh rate; unsupported rates are ignored.
func set_refresh_rate(rate: float) -> bool:
	if not (xr is OpenXRInterface) or not xr.is_initialized() or preview: return false
	var chosen := listed_refresh_rate(rate, xr.get_available_display_refresh_rates())
	if chosen <= 0.0: return false
	xr.display_refresh_rate = chosen
	DiagnosticLog.record("xr_refresh_rate", {"requested": rate, "applied": xr.display_refresh_rate})
	return true

func _on_presence_changed(present: bool) -> void:
	DiagnosticLog.record("user_presence_changed", {"present": present})

func capabilities() -> Dictionary:
	var report := {
		"preview": preview,
		"session_state": session_state,
		"requested_passthrough": requested_passthrough,
		"applied_passthrough": applied_passthrough,
		"error_code": error_code,
		"initialized": xr != null and xr.is_initialized(),
		"supported_blend_modes": [],
		"passthrough_supported": supports_passthrough(),
		"viewport_use_xr": viewport != null and viewport.use_xr,
		"viewport_transparent_bg": viewport != null and viewport.transparent_bg,
		"performance_levels": performance_levels,
		"foveation_level": foveation_level,
		"scene_foveation": scene_foveation,
		"render_scale": render_scale,
		"dynamic_resolution": dynamic_resolution and not QiyuController.fixed_eye_buffer(),
		"render_fraction": render_fraction(),
		"menu_layers": menu_layers,
		"browser_layer": browser_layer,
		"pc_layer": pc_layer,
		# Vendors can shrink the actual render region without changing the allocated eye buffers.
		"meta_dynamic_resolution_enabled": bool(ProjectSettings.get_setting("xr/openxr/extensions/meta/dynamic_resolution", true)),
		"render_target_size_scope": "allocated_eye_buffer",
		"viewport_scaling_3d_scale": viewport.scaling_3d_scale if viewport else 1.0,
		"viewport_msaa_3d": viewport.msaa_3d if viewport else 0,
		"captured_ticks_usec": Time.get_ticks_usec(),
	}
	if xr != null and xr.is_initialized() and not preview:
		var target_size := xr.get_render_target_size()
		report["render_target_size"] = [int(target_size.x), int(target_size.y)]
		report["system_info"] = xr.get_system_info()
		# foveation_level is only the request; a runtime without the extension ignores it.
		if xr.has_method("is_foveation_supported"): report["foveation_supported"] = xr.is_foveation_supported()
		report["view_count"] = xr.get_view_count()
		report["tracking_status"] = xr.get_tracking_status()
		report["tracking_status_enum_valid"] = int(report["tracking_status"]) in [0, 1, 2, 3, 4]
		# Godot 4.7.2's OpenXR tracking_state is not assigned in the upstream
		# implementation. Use the registered head pose to assess live tracking.
		var head := XRServer.get_tracker("head") as XRPositionalTracker
		report["head_tracker_registered"] = head != null
		if head != null:
			var head_pose := head.get_pose("default")
			if head_pose != null:
				report["head_has_tracking_data"] = head_pose.has_tracking_data
				report["head_tracking_confidence"] = head_pose.tracking_confidence
				report["head_position"] = [head_pose.transform.origin.x, head_pose.transform.origin.y, head_pose.transform.origin.z]
		report["actual_blend_mode"] = xr.environment_blend_mode
		report["eye_origins"] = []
		report["eye_quaternions"] = []
		for eye in range(xr.get_view_count()):
			var pose := xr.get_transform_for_view(eye, Transform3D.IDENTITY)
			var orientation := pose.basis.get_rotation_quaternion()
			report["eye_origins"].append([pose.origin.x, pose.origin.y, pose.origin.z])
			report["eye_quaternions"].append([orientation.x, orientation.y, orientation.z, orientation.w])
		# Qiyu only: what each runtime tells us about the eyes, to compare the factory runtime with VR700.
		if QiyuController.runtime or QiyuController.vr700:
			report["eye_projections"] = []
			for eye in range(xr.get_view_count()):
				var p := xr.get_projection_for_view(eye, 1.0, 0.05, 100.0)
				report["eye_projections"].append([p.x.x, p.y.y, p.z.x, p.z.y])
		report["supported_blend_modes"] = xr.get_supported_environment_blend_modes()
		if xr is OpenXRInterface:
			report["applied_render_scale"] = xr.render_target_size_multiplier
			report["applied_foveation_level"] = xr.foveation_level
			report["refresh_rates"] = xr.get_available_display_refresh_rates()
			report["refresh_rate"] = xr.display_refresh_rate
	if not preview and Engine.has_singleton("OpenXRFbPassthroughExtension"):
		var fb := Engine.get_singleton("OpenXRFbPassthroughExtension")
		report["fb_passthrough_supported"] = fb.is_passthrough_supported()
		report["fb_passthrough_started"] = fb.is_passthrough_started()
		report["color_passthrough_capability"] = fb.has_color_passthrough_capability()
	return report

