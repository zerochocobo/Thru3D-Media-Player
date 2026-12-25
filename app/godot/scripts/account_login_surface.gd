extends Node3D
## Dedicated account slot; same provider and acknowledged Surface lifetime as the browser.
const AppTeardown := preload("res://scripts/app_teardown.gd")
const Layer := preload("res://scripts/web_browser_layer.gd")
const LayerLook := preload("res://scripts/layer_picture_look.gd")
const Page := preload("res://scripts/web_browser_page.gd")
const BrowserSurface := preload("res://scripts/web_browser_surface.gd")
const ATTACH_TIMEOUT_MS := 3000
const ChineseInput := preload("res://scripts/chinese_input.gd")
const I18n := preload("res://scripts/i18n.gd")
var target: WeakRef
var bridge: JavaClass
var layer: RefCounted
var hole: MeshInstance3D
var _hole_material: ShaderMaterial
var _attach_deadline := 0
var identity := ""
var generation := 0
var attached := false
var pixels := Vector2i.ZERO
var retry_at := 0
var status := ""
var _keyboard_mode := -1
var _keyboard_seen := 0
var _look := LayerLook.new("signin")
var _look_source := LayerLook.Page.new(self)

func configure(menu: Node) -> void: target = weakref(menu)
static func pixel_size(info: Dictionary) -> Vector2i:
	# Phone widths need not divide by three; round after applying the shared runtime density.
	return Vector2i((Vector2(info.get("width", 440), info.get("height", 600)) * float(info.get("pixel_units", 4)) / 3.0).round())
func _ready() -> void:
	if OS.get_name() != "Android": set_process(false); return
	bridge = JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.GeckoLoginSurfaceBridge")
	if not bridge or JavaClassWrapper.get_exception(): status = "surface_unavailable"; set_process(false); return
	var xr := XRServer.find_interface("OpenXR") as OpenXRInterface
	if not xr: set_process(false); return
	xr.session_stopping.connect(_release)
	xr.session_loss_pending.connect(_release)
	xr.instance_exiting.connect(_release)
	_setup_hole()

func _setup_hole() -> void:
	hole = MeshInstance3D.new(); hole.mesh = QuadMesh.new()
	_hole_material = ShaderMaterial.new(); _hole_material.shader = BrowserSurface.HOLE; _hole_material.render_priority = 25
	hole.material_override = _hole_material; hole.visible = false; hole.set_meta("menu_overlay_own", true); add_child(hole)
	set_meta("menu_eye_buffer", true)

func _release() -> bool:
	# Engine shutdown: JavaClassWrapper is already deleted (app_teardown.gd).
	if AppTeardown.active: return true
	_close_keyboard()
	if hole: hole.visible = false
	if not layer: return true
	layer.hide()
	if attached:
		var stopped: bool = bridge.detach(identity, generation)
		if JavaClassWrapper.get_exception() or not stopped:
			status = "surface_stop_timeout"; retry_at = Time.get_ticks_msec() + 2000; return false
	layer.destroy(); layer = null; attached = false; identity = ""; status = ""
	var menu: Node = target.get_ref() if target else null
	if menu: menu.remove_meta("menu_browser_layer")
	return true

func _process(_delta: float) -> void:
	var menu: Node = target.get_ref() if target else null
	if not menu:
		if _release(): queue_free()
		return
	if Time.get_ticks_msec() < retry_at: return
	var panel: RefCounted = menu.account_panel
	var info: Dictionary = panel.data.get("web", {})
	if not menu.is_visible_in_tree() or not panel.web_gecko() or panel.paused or str(info.get("surface_id", "")).is_empty():
		_release(); return
	_sync_keyboard(menu, panel, info)
	var desired := pixel_size(info)
	var next_id := str(info.surface_id)
	var recreate: bool = int(info.get("generation", 0)) == generation and info.get("needs_surface", false)
	var page := Page.needed(5)
	if layer and (identity != next_id or pixels != desired or recreate or (layer is Page) != page or (layer is Layer and layer.stale()) or (Layer.api and layer.session != Layer.api.get_session())):
		if not _release(): return
	if not layer:
		layer = Page.new() if page else Layer.new(); pixels = desired; identity = next_id
		if not layer.create(5, pixels):
			layer = null; status = "surface_unavailable"; retry_at = Time.get_ticks_msec() + 1000; return
		# Preserve the producer's live material, including when a new session switches paths.
		hole.material_override = layer.material if page else _hole_material
		menu.set_meta("menu_browser_layer", true)
	if not attached:
		generation = maxi(generation, int(info.get("generation", 0))) + 1
		attached = bool(bridge.attach(identity, layer.surface, pixels.x, pixels.y, generation))
		if JavaClassWrapper.get_exception(): attached = false
		_attach_deadline = Time.get_ticks_msec() + ATTACH_TIMEOUT_MS
		retry_at = Time.get_ticks_msec() + 100
	if _attachment_ready(info, Time.get_ticks_msec()):
		_present(menu, panel)
		status = ""

# attach() only queues a UI-thread request. A Surface invalidated while asleep may
# be rejected outright or go unacknowledged. Retire it before retrying the same page.
func _attachment_ready(info: Dictionary, now: int) -> bool:
	if attached and int(info.get("generation", 0)) == generation and info.get("attached", false): return true
	layer.hide(); hole.visible = false
	if not attached or now >= _attach_deadline:
		if _release(): retry_at = now + 500
	return false

func _present(menu: Node3D, panel: RefCounted) -> void:
	BrowserSurface.apply_scene_overlay(hole.material_override, hole.material_override == _hole_material, menu.scene_overlay)
	var rect: Rect2 = panel.web_rect()
	global_transform = menu.global_transform * Transform3D(Basis.IDENTITY, Vector3(rect.get_center().x, rect.get_center().y, 0.007))
	hole.mesh.size = rect.size
	# OpenXR takes an orthonormal pose and explicit metres, unlike the local hit quad.
	var size := rect.size * Vector2(global_basis.x.length(), global_basis.y.length())
	hole.visible = layer.present(global_transform, size, panel.web_focus)
	if not layer is Page: _look.tick(Time.get_ticks_msec(), layer.get_instance_id(), hole.visible, _look_source)

## Generic OpenXR runtimes (QIYU) may not show the system IME in VR: as in the browser
## (web_browser_panel.gd), the player's keyboard types into the focused login field.
## Quest and PICO keep the system keyboard.
func _sync_keyboard(menu: Node, panel: RefCounted, info: Dictionary) -> void:
	var mode := int(ChineseInput.is_generic_openxr() and ChineseInput.browser_enabled())
	if mode != _keyboard_mode:
		_keyboard_mode = mode
		bridge.keyboardMode(bool(mode)); JavaClassWrapper.get_exception()
	var epoch := int(info.get("keyboard_epoch", 0))
	if not mode or not info.get("editing", false) or epoch <= 0:
		_close_keyboard(); return
	if epoch == _keyboard_seen and ChineseInput.active(): return
	_keyboard_seen = epoch
	var surface_id := str(info.get("surface_id", ""))
	# Bound to the editor this popup opened for: a newer connection on the same page replaces
	# the popup, and the old one's close must not blur that new field (QIYU 115 login).
	var current := func() -> bool:
		var web: Dictionary = panel.data.get("web", {})
		return str(web.get("surface_id", "")) == surface_id and web.get("editing", false) \
			and int(web.get("keyboard_epoch", 0)) == epoch
	ChineseInput.open(menu, "account_web", func(operation: String, value: String) -> bool:
		if not current.call(): return false
		match operation:
			"close": panel.web_action("keyboard_close")
			"text", "backspace", "enter", "left", "right": panel.web_action(operation, Vector2.ZERO, value)
			_: return false
		return true,
		current, Callable(), bool(info.get("keyboard_latin", false)) or I18n.language != "zh")

func _close_keyboard() -> void:
	_keyboard_seen = 0
	if ChineseInput.active() and ChineseInput.popup.owner_id == "account_web": ChineseInput.close("account_web")

func _exit_tree() -> void: _release()
