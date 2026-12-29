extends Node3D
## Android Surface producer and OpenXR consumer have independent threads. Keep this root outside
## the menu's visibility tree; a menu refresh/hide must not destroy a Surface still used by Gecko.
const AppTeardown := preload("res://scripts/app_teardown.gd")
const LOGICAL := Vector2i(1440, 900)
const CSS_UNITS := 3
# Keep a 720 CSS-pixel short edge in either orientation. A fixed 1280-pixel
# minimum width plus a fixed area budget would prohibit portrait viewports.
const MIN_COLUMNS := 240
const MIN_ROWS := 240
const MIN_RATIO := float(MIN_COLUMNS * CSS_UNITS * MIN_COLUMNS * CSS_UNITS) / (LOGICAL.x * LOGICAL.y)
const MAX_RATIO := float(LOGICAL.x * LOGICAL.y) / (MIN_ROWS * CSS_UNITS * MIN_ROWS * CSS_UNITS)
const PIXEL_UNITS := 5
const LOW_END_PIXEL_UNITS := 4
const PIXELS := Vector2i(2400, 1500)
const LOW_END_PIXELS := Vector2i(1920, 1200)
const HOLE := preload("res://shaders/web_browser_hole.gdshader")
const Layer := preload("res://scripts/web_browser_layer.gd")
const Page := preload("res://scripts/web_browser_page.gd")
const Bend := preload("res://scripts/web_browser_bend.gd")
const ScreenEdge := preload("res://scripts/screen_edge_mask.gd")
var target: WeakRef
var platform: Object
var layer: RefCounted
var hole: MeshInstance3D
var bridge: Object
var xr: OpenXRInterface
var window_id := 1
var generation := 0
var attached := false
var ending := false
var shown := false
var rect := Rect2(-0.59, -0.48, 1.44, 0.90)
var status := ""
var retry_at := 0
var state_poll := 0
var state := {}
var _state_raw := ""
var surface_retries := 0
var pixels := PIXELS
var resize_at := 0
var requested_pixels := PIXELS
var preparation_api: Object
var _trail_at := 0
var _trail_sent := ""
var _quad := Vector2.ZERO
var _flat_mesh: QuadMesh
var _hole_material: ShaderMaterial
static var _overlay_hole: Shader
var _bent_mesh: ArrayMesh
var _bent_key := []
var _screen_edge := Vector2.ZERO
var _feather_strength := 1.0
var _passthrough := false
var _edge_material: ShaderMaterial
var _edge_applied := Vector4.ZERO
## Why the layer's effect thread is being stopped ("idle" or "recovery"); empty when it is not.
var _stopping := ""

## Radius and inward feather in short-side units. The owner controls which windows get the style.
func set_screen_style(edge: Vector2, passthrough := true, strength := 1.0) -> void:
	if edge == _screen_edge and passthrough == _passthrough and strength == _feather_strength: return
	_feather_strength = strength
	_edge_material = null
	_screen_edge = edge.clamp(Vector2.ZERO, Vector2.ONE * 0.5) if edge.is_finite() else Vector2.ZERO
	_passthrough = passthrough

func screen_feather_active() -> bool:
	return _screen_edge.y > 0.0

func screen_halo(peak: float) -> Dictionary:
	var joined := peak > 0.0 and _screen_edge.y > 0.0
	var overlay := _passthrough and layer is Layer
	if layer is Layer:
		layer.halo_alpha = peak if joined and overlay else 0.0
		if overlay and (layer.alpha or not (layer.quality or layer.stereo)): return {}
	if not joined: return {}
	return {"edge": _screen_edge, "overlay": overlay, "strength":_feather_strength}

## Against virtual scenery the projection's hole controls coverage. Over the camera it is
## already clear, so the Android producer must instead supply the page layer's own alpha.
func _apply_screen_style(size: Vector2) -> void:
	var edge := ScreenEdge.parameters(size.aspect(), _screen_edge)
	var material: ShaderMaterial = hole.material_override
	if layer is Layer:
		layer.screen_edge = edge if _passthrough else Vector4.ZERO
		layer.feather_strength = _feather_strength
		if _passthrough: edge = Vector4.ZERO
	if material == _edge_material and edge == _edge_applied: return
	material.set_shader_parameter("screen_edge", edge)
	material.set_shader_parameter("screen_feather_strength", _feather_strength)
	_edge_material = material
	_edge_applied = edge

func _release_for_transition() -> bool:
	if AppTeardown.active: return true
	if not attached: return true
	var complete := int(bridge.windowReleaseState(window_id,generation)) == 1
	if OS.get_name()=="Android" and JavaClassWrapper.get_exception(): status="surface_release_failed";return false
	if not complete:
		bridge.requestWindowRelease(window_id,generation)
		if OS.get_name()=="Android": JavaClassWrapper.get_exception()
	return complete

static func logical_for(size: Vector2) -> Vector2i:
	var ratio := clampf(size.x / size.y, MIN_RATIO, MAX_RATIO)
	var width := sqrt(float(LOGICAL.x * LOGICAL.y) * ratio)
	var height := width / ratio
	# One CSS geometry for both tiers, with a shared limit matching the smaller
	# device's existing 2560-pixel edge budget. Quantize before applying density so
	# both Surfaces represent exactly the same CSS width/height at every breakpoint.
	var factor := minf(1.0, 1920.0 / maxf(width, height))
	# Stabilize exact multiples (including 1440x900) carried through Vector2 floats.
	var columns := maxi(MIN_COLUMNS, floori(width * factor / CSS_UNITS + 0.0001))
	# Derive height from the quantized width: independently rounding both down
	# magnifies the aspect error on very wide windows. Still respect the area cap.
	var rows := maxi(MIN_ROWS, mini(roundi(columns / ratio), floori(float(LOGICAL.x * LOGICAL.y) / (columns * CSS_UNITS * CSS_UNITS))))
	return Vector2i(columns, rows) * CSS_UNITS

static func pixels_for(size: Vector2, low_end: bool) -> Vector2i:
	return pixels_at(size, LOW_END_PIXEL_UNITS if low_end else PIXEL_UNITS)

## Surface pixels for Gecko's process-wide raster tier (browser clarity: 3, 4 or 5 units).
static func pixels_at(size: Vector2, units: int) -> Vector2i:
	return logical_for(size) / CSS_UNITS * units

func configure(menu: Node3D, backend: Object, id: int = 1) -> void:
	window_id = id
	target = weakref(menu); platform = backend
	pixels = LOGICAL / CSS_UNITS * menu.browser.pixel_units
	requested_pixels = pixels
	set_meta("menu_eye_buffer", true)

func _ready() -> void:
	if OS.get_name() != "Android": status = "headset_only"; set_process(false); return
	xr = XRServer.find_interface("OpenXR") as OpenXRInterface
	if not xr or not xr.is_initialized(): status = "xr_unavailable"; set_process(false); return
	bridge = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserSurfaceBridge")
	if not bridge or JavaClassWrapper.get_exception(): status = "bridge_unavailable"; set_process(false); return
	xr.session_stopping.connect(_session_stop)
	xr.session_loss_pending.connect(_session_stop)
	xr.instance_exiting.connect(_session_stop)
	xr.session_begun.connect(_session_start)
	# Allocate the producer in _process once the session is running. Opening while
	# XR is resuming must not permanently disable this window's processing.
	hole = MeshInstance3D.new()
	_flat_mesh = QuadMesh.new()
	hole.mesh = _flat_mesh
	_hole_material = ShaderMaterial.new(); _hole_material.shader = HOLE; _hole_material.render_priority = 25
	hole.material_override = _hole_material; hole.visible = false
	hole.set_meta("menu_eye_buffer", true); add_child(hole)
	var menu: Node = target.get_ref()
	if menu: menu.set_meta("menu_browser_layer", true)

const LayerLook := preload("res://scripts/layer_picture_look.gd")
var _look := LayerLook.new("page")
var _look_source := LayerLook.Page.new(self)

## Where the depth model ran when the layer's effect started (web_browser_panel.gd depth_backend): the
## effect keeps its model, so a changed setting makes a new layer.
var _layer_backend := ""
var _layer_model := "" # and which model it was (depth_model)
var _package_kind := preload("res://scripts/xr_display.gd").package_kind()
var _layer_edge_limit := 0

## Only web 3D gets the larger per-eye output. Matte alone shares the producer but keeps its budget.
static func effect_edge_limit(low_end: bool, depth: bool, package_kind: String) -> int:
	if depth and package_kind in ["pico", "quest"]: return 1536 if low_end else 1920
	return 1024 if low_end else 1536

func _create_layer() -> void:
	# A page can be composited with the scenery or submitted as a native underlay.
	var menu: Node = target.get_ref() if target else null
	var page := _eye_page(menu)
	layer = Page.new() if page else Layer.new()
	var convert: bool = menu != null and (menu.depth.enabled or menu.depth.matte) and not menu.selecting
	var matte: bool = menu != null and menu.depth.matte and not menu.selecting
	var crop: Rect2 = menu.focus_crop() if menu else Rect2(0, 0, 1, 1)
	var enhance := menu != null and _processed_2d(menu, convert)
	_layer_edge_limit = effect_edge_limit(menu.browser.low_end, menu.depth.enabled, _package_kind) if convert else 0
	if not layer.create(window_id, pixels, convert, crop, _layer_edge_limit, matte, enhance):
		# The copied way was refused just now: the next attempt draws the page in the eye buffers.
		if not page and layer.copied and Page.needed(): pass
		elif convert and menu:
			menu.depth.enabled = false; menu.depth.matte = false; menu.depth.error = "3D unavailable"; menu.refresh(); menu.browser.effects_changed.emit()
		elif enhance: menu.picture_failed = true
		status = "surface_unavailable"; layer = null; return
	if page:
		# The page keeps updating this material: a menu overlay must not swap in a copy.
		hole.material_override = layer.material; hole.set_meta("menu_overlay_own", true)
	else:
		hole.material_override = _hole_material; hole.remove_meta("menu_overlay_own")
	if menu:
		set_scene_overlay(menu.scene_overlay)
		menu.set_meta("menu_browser_layer", true)

## The XR aperture and the directly textured page both meet scenery depth. Only swap
## the shader, keeping the producer's material, texture and screen mask across scene changes.
func set_scene_overlay(enabled: bool) -> void:
	if not hole: return
	apply_scene_overlay(hole.material_override, hole.material_override == _hole_material, enabled)

static func apply_scene_overlay(material: ShaderMaterial, aperture: bool, enabled: bool) -> void:
	if aperture and enabled and not _overlay_hole:
		_overlay_hole = preload("res://scripts/video_scene_overlay.gd").overlay_shader(HOLE)
	var shader := (_overlay_hole if enabled else HOLE) if aperture else Page.shader_for_scene(enabled)
	if material.shader != shader: material.shader = shader

## The existing quality producer also draws at native resolution with just the screen mask.
## Without either effect, Gecko continues to write directly into the OpenXR layer.
func _processed_2d(menu: Node, conversion: bool) -> bool:
	return not conversion and not menu.picture_failed and (menu.picture_enhanced() or
		(_passthrough and _screen_edge != Vector2.ZERO)) and not _eye_page(menu)

## A projection hole would erase the scene behind transparent pixels in a native
## underlay. Composite the masked page into the scene as we do for the PC desktop.
static func _eye_page(menu: Node) -> bool:
	return Page.needed() or (menu != null and menu.page_input_blocked() and menu.browser.keep_background)

## The eye buffer's hole (or eye-buffer page) in the page's shape.
func _shape_hole(size: Vector2, shape: Dictionary) -> void:
	if shape.is_empty():
		_bent_mesh = null; _bent_key = []
		if not _flat_mesh: _flat_mesh = hole.mesh if hole.mesh is QuadMesh else QuadMesh.new()
		if hole.mesh != _flat_mesh: hole.mesh = _flat_mesh
		_flat_mesh.size = size
		return
	var key := [size, shape.mode, shape.radius]
	if key != _bent_key or not _bent_mesh:
		_bent_key = key; _bent_mesh = Bend.mesh(size, shape.radius, shape.mode)
	if hole.mesh != _bent_mesh: hole.mesh = _bent_mesh

func present(value: bool, bounds: Rect2) -> void:
	shown = value; rect = bounds

func _session_start() -> void:
	if layer and layer.session != Layer.api.get_session():
		if not layer.destroy(): status = "surface_stop_timeout"; return
		layer = null
	attached = false; ending = false; retry_at = 0; state = {}; _state_raw = ""; surface_retries = 0

func _session_stop() -> void:
	# Engine shutdown: JavaClassWrapper is already deleted (app_teardown.gd).
	if AppTeardown.active: ending = true; return
	if layer: layer.hide()
	if not bridge or generation <= 0:
		if layer:
			if not layer.destroy(): status = "surface_stop_timeout"; return
			layer = null
		ending = true
		return
	var stopped: bool = bridge.detachWindowBeforeSessionStop(window_id, generation)
	var failed := JavaClassWrapper.get_exception() != null
	if not stopped or failed: status = "surface_stop_timeout"
	else:
		attached = false
		if layer:
			if not layer.destroy(): status = "surface_stop_timeout"; return
			layer = null
	ending = true
	if hole: hole.visible = false

func _process(_delta: float) -> void:
	var menu: Node3D = target.get_ref() if target else null
	if not menu:
		_session_stop(); queue_free(); return
	_trail_layer(menu)
	if not menu.browser.active() or not menu.visible:
		_release_idle_surface()
		return
	if ending: return
	# A half-stopped layer has no input surface left for Gecko: finish its cleanup, then make a new one.
	if not _stopping.is_empty():
		if layer and not layer.destroy(true): hole.visible = false; return
		if _stopping == "recovery": surface_retries += 1
		layer = null; attached = false; state = {}; _state_raw = ""; _stopping = ""
		menu.remove_meta("menu_browser_layer")
	var conversion: bool = (menu.depth.enabled or menu.depth.matte) and not menu.selecting
	var matte: bool = menu.depth.matte and not menu.selecting
	# While matte stays on, toggling depth keeps both stereo and alpha true. Reallocate only if the
	# selected region actually changes output size, following the same release handshake as a new crop.
	var resize_pair := false
	if conversion and matte and layer and layer.stereo and layer.alpha:
		var limit := effect_edge_limit(menu.browser.low_end, menu.depth.enabled, _package_kind)
		resize_pair = limit != _layer_edge_limit and Layer.pair_pixels(pixels, menu.focus_crop(), limit) != layer.pixels
	var preparation_pending := false
	if not matte: menu.depth.matte_status = ""
	if conversion and (not layer or not layer.stereo or layer.alpha != matte or resize_pair):
		if not preparation_api: preparation_api = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserDepthBridge")
		var prepared: Variant = JSON.parse_string(str(preparation_api.prepare(window_id,menu.depth.enabled,matte))) if preparation_api else null
		if OS.get_name()=="Android": JavaClassWrapper.get_exception()
		preparation_pending = not prepared is Dictionary or prepared.get("state") != "ready"
		menu.depth.preparing_matte(prepared)
		if prepared is Dictionary and prepared.get("state") == "failed":
			menu.depth.enabled=false;menu.depth.matte=false;menu.depth.state="failed";menu.depth.error="3D unavailable";menu.refresh();menu.browser.effects_changed.emit()
		elif preparation_pending: menu.depth.state="preparing"
	elif not conversion and preparation_api:
		preparation_api.clearPreparation(window_id)
		if OS.get_name()=="Android": JavaClassWrapper.get_exception()
	if layer and layer.quality and not layer.picture_failure().is_empty():
		menu.picture_failed = true; status = "picture_" + layer.picture_error
	var enhance := _processed_2d(menu, conversion)
	if layer and not preparation_pending and (layer.stereo != conversion or layer.alpha != matte or resize_pair or (conversion and layer.source_crop != menu.focus_crop())
			or (conversion and menu.depth.enabled and (_layer_backend != menu.browser.depth_backend or _layer_model != menu.browser.depth_model))
			or (not conversion and layer.quality != enhance) or (layer is Page) != _eye_page(menu) or (layer is Layer and layer.stale())):
		if attached:
			if not _release_for_transition(): status="surface_switch_pending";return
		if not layer.destroy(true): status = "surface_switch_pending"; return
		layer = null; attached = false; state = {}; _state_raw = ""; retry_at = 0
	# Recreate only after a completed drag, with Gecko's release acknowledgement.
	# Keep the pixel budget bounded even for an extremely wide or tall window.
	var desired := pixels_at(menu.render_size(), menu.browser.pixel_units)
	if desired != requested_pixels:
		requested_pixels = desired; resize_at = Time.get_ticks_msec() + 250
	if pixels != requested_pixels and menu.drag.is_empty() and Time.get_ticks_msec() >= resize_at:
		if attached:
			if not _release_for_transition(): status="surface_resize_pending";return
		if layer:
			if not layer.destroy(true): status="surface_resize_pending";return
			layer = null
		attached = false; pixels = requested_pixels; state = {}; _state_raw = ""; retry_at = 0
		if hole: hole.visible = false
	if not layer:
		if preparation_pending: return
		if Time.get_ticks_msec() < retry_at: return
		_create_layer(); retry_at = Time.get_ticks_msec() + 500
		if not layer: return
		_layer_backend = menu.browser.depth_backend
		_layer_model = menu.browser.depth_model
	if layer.stereo:
		var current: Dictionary = menu.browser.window_state(window_id)
		var issue: String = layer.configure_effect(menu.depth.strength, menu.depth.position,
			str(current.get("tab_id", 0)) + ":" + str(current.get("navigation", 0)), menu.depth.render_mode == "fill", menu.depth.enabled,
			menu.depth.Foreground.scale(menu.depth.foreground))
		if matte and not preparation_pending and layer.alpha:
			menu.depth.matte_status = "" if layer.effect_state == "ready" or int(layer.effect_info.get("matte_frames", 0)) > 0 else "extracting"
		if not preparation_pending and menu.depth.state != layer.effect_state:
			menu.depth.state = layer.effect_state; menu.refresh()
		if not issue.is_empty():
			status = issue; menu.depth.enabled = false; menu.depth.matte = false; menu.depth.error = "3D unavailable"; menu.refresh(); menu.browser.effects_changed.emit(); layer.hide(); hole.visible = false; return
	layer.configure_picture(menu.picture_values(layer.stereo))
	var layout: Dictionary = menu.page_layout()
	global_transform = layout.pose
	var distance: float = global_position.distance_to(menu.head().origin)
	var nearer := 0
	for peer in menu.browser.windows.values():
		if peer != menu and peer.visible and peer.page_layout().pose.origin.distance_to(menu.head().origin) < distance: nearer += 1
	layer.sort_order = -7 - nearer
	var visible_now := shown and menu.is_visible_in_tree()
	if not visible_now:
		layer.hide()
		hole.visible = false
		return
	if ending: return
	if Time.get_ticks_msec() >= state_poll:
		state_poll = Time.get_ticks_msec() + 250
		var raw := str(platform.web_browser_status())
		var parsed: Variant = null if raw == _state_raw else JSON.parse_string(raw)
		_state_raw = raw
		if parsed is Dictionary:
			for item in parsed.get("windows", []):
				if int(item.id) == window_id: state = item
	if state.has("tab_id") and int(state.tab_id) == 0:
		_release_idle_surface(); return
	if int(state.get("generation", 0)) == generation and state.get("needs_surface", false):
		hole.visible = false; layer.hide()
		if surface_retries >= 3: status = "surface_recreate_failed"; return
		if Time.get_ticks_msec() < retry_at: return
		if attached:
			var stopped: bool = bridge.detachWindowBeforeSessionStop(window_id, generation)
			if JavaClassWrapper.get_exception() or not stopped: status = "surface_stop_timeout"; retry_at = Time.get_ticks_msec() + 2000; return
			attached = false
		# Gecko has acknowledged release; only now destroy the OpenXR producer. The effect threads stop
		# off this thread: a blocking stop that timed out was retried every frame and froze the view.
		_stopping = "recovery"
		if not layer.destroy(true): status = "surface_stop_timeout"; return
		_stopping = ""; layer = null; state = {}; _state_raw = ""; surface_retries += 1
		_create_layer(); retry_at = Time.get_ticks_msec() + 250
		# The next attach binds the selected page. A global resume could recreate
		# a blank tab if the user closed the last window during surface recovery.
		return
	if not attached and Time.get_ticks_msec() >= retry_at:
		retry_at = Time.get_ticks_msec() + 500
		var surface: JavaObject = layer.input_surface()
		if surface:
			generation += 1
			attached = bool(bridge.attachWindow(window_id, surface, pixels.x, pixels.y, generation))
			if JavaClassWrapper.get_exception(): attached = false; status = "surface_attach_failed"
	if attached and int(state.get("generation", 0)) == generation and state.get("attached", false):
		var shape: Dictionary = menu.page_shape(layout.size)
		_apply_screen_style(layout.size)
		var ready: bool = layer.present(layout.pose, layout.size, menu.focus_crop(), shape)
		_quad = layout.size
		_shape_hole(layout.size, shape)
		hole.visible = ready
		if not layer is Page: _look.tick(Time.get_ticks_msec(), layer.get_instance_id(), ready, _look_source)
	else:
		layer.hide(); hole.visible = false

## This window's page-layer state for the white-page trail (WebBrowserTrail "web.layer"), sent on
## change: whether the XR layer is submitted, its pixels and quad size, and the Gecko Surface binding.
func _trail_layer(menu: Node3D) -> void:
	if Time.get_ticks_msec() < _trail_at: return
	_trail_at = Time.get_ticks_msec() + 500
	var path := "none" if not layer else ("eye" if layer is Page else "copy" if layer.copied else "xr")
	var submitted := false
	if layer is Page: submitted = hole.visible
	elif layer and Layer.provider: submitted = Layer.provider.entries.has(window_id)
	var detail := "w=%d path=%s on=%d menu=%d att=%d gen=%d/%d bound=%d sub=%d px=%dx%d quad=%.2fx%.2f st=%s" % [window_id, path,
		int(shown), int(menu.is_visible_in_tree()), int(attached), generation, int(state.get("generation", 0)),
		int(state.get("attached", false)), int(submitted), pixels.x, pixels.y, _quad.x, _quad.y, status]
	if layer and layer.stereo:
		detail += " eye=%dx%d" % [layer.pixels.x / 2, layer.pixels.y]
	if detail == _trail_sent: return
	_trail_sent = detail
	DiagnosticLog.trail("web.layer", detail)

func _release_idle_surface() -> void:
	if AppTeardown.active: return
	if hole: hole.visible = false
	if not layer: return
	layer.hide()
	if attached:
		# Each attempt can block this thread for up to 1.5 s; never retry every frame.
		if Time.get_ticks_msec() < retry_at: return
		# Producer acknowledgement is required before destroying its swapchain.
		var stopped: bool = bridge.detachWindowBeforeSessionStop(window_id, generation)
		if JavaClassWrapper.get_exception() or not stopped:
			status = "surface_stop_timeout"; retry_at = Time.get_ticks_msec() + 2000; return
	attached = false; state = {}; _state_raw = ""; surface_retries = 0
	# Polled each frame without blocking: picture quality's or 3D's thread stops on its own executor.
	_stopping = "idle"
	if not layer.destroy(true): status = "surface_stop_timeout"; return
	_stopping = ""; layer = null
	var menu: Node = target.get_ref() if target else null
	if menu: menu.remove_meta("menu_browser_layer")

func _exit_tree() -> void:
	_session_stop()
	var menu: Node = target.get_ref() if target else null
	if menu: menu.remove_meta("menu_browser_layer")
