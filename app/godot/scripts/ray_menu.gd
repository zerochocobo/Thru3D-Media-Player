extends Node3D

signal session_control_requested(operation: String)
signal cinema_tilt_requested(degrees: int)
signal scenery_requested
signal placement_changed
signal composition_changed
signal composition_layout_changed
## Nodes added to an already captured plane (recycled list rows), beside [sibling].
signal composition_nodes_added(nodes: Array, sibling: Node3D)
## Only the planes holding [nodes] changed (a scrolled list).
signal composition_nodes_changed(nodes: Array)
signal app_action_requested(operation: String)
signal app_action_feedback(hand: String)

const PAGE_SIZE := 7
const NONE := -1
const PREVIOUS := -2
const NEXT := -3
const CLOSE := -4
const MAX_RAY_METRES := 5.0
var ray_max_distance := MAX_RAY_METRES
var scene_overlay := false
static var _overlay_shaders: Dictionary = {}
const FOLLOW := -1001
const TEMP_PASSTHROUGH := -1002
const FREE_MOVEMENT := -1003
const CINEMA_LIGHTS := -1004
const SCENERY := -1005
## Beside the stance button in the viewer's own scene: straight to that scene's settings.
const SCENE_SETTINGS := -1006
## Last on the right while the viewer is decorating: steps out of it.
const DECOR_EXIT := -1007
const CINEMA_SEATS := -1008
const SEAT_POSTURE := -1009
## Shared items. A built-in seat offers postures and a reset. Imported
## scenes have their own landing, movement and saved entry instead.
const SCENE_STANCE := -1010
const SCENE_STANCES := [["stand", "standing", "Stand"], ["sit", "seated", "Sit"], ["recline", "reclining", "Recline"],
	["lie", "lying", "Lie down"], ["walk", "walking", "Free movement"], ["fly", "fly", "Fly"],
	["entry", "entry_point", "Set as entry point"], ["recenter", "recenter", "Recenter seat"]]
const SEAT_CHOICES := [1, 2, 3, 7]
var _scene_stances_open := false
## Resting the ray on the passthrough button lays its modes out beneath it; choosing one only
## decides what the button does next. Redraw draws a new window at once.
const PASSTHROUGH_FULL := -1020
const PASSTHROUGH_WINDOW := -1021
const PASSTHROUGH_REDRAW := -1022
const EYE_SWITCH := -1023
const SWITCH_QUEST_MODE := -1024
const VIEW_TILT := -1031 # The next target belongs to the reset button: keep both free.
var _tilt_fields := preload("res://scripts/choice_fields.gd").new(self, VIEW_TILT)
const PASSTHROUGH_CHOICES := [PASSTHROUGH_FULL, PASSTHROUGH_WINDOW, PASSTHROUGH_REDRAW]
const PASSTHROUGH_DWELL_MS := 450
const PASSTHROUGH_GRACE_MS := 600
var _passthrough_choices_open := false
var _passthrough_hover_since := -1
var _passthrough_left_at := -1
const LIGHT_ICONS := {"auto": "light_auto", "on": "light", "off": "light_off"}
const LIGHT_TIPS := {"auto": "Auto lights: off while a film plays, on when it stops", "on": "Lights on", "off": "Lights off"}
const FOOTER_DIAMETER := 0.09
const FOOTER_HIT_SIZE := 0.105
const FOOTER_GAP := 0.025
const STATUS_WIDTH := 0.30
const SURFACE := preload("res://shaders/menu_surface.gdshader")
const PointerRay := preload("res://scripts/pointer_ray.gd")
const Icons := preload("res://scripts/menu_icons.gd")
const I18n := preload("res://scripts/i18n.gd")
const DeviceStatus := preload("res://scripts/device_status.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
static var PANEL: Color:
	get: return UiTheme.color("panel")
static var TILE: Color:
	get: return UiTheme.color("tile")
static var ACCENT: Color:
	get: return UiTheme.color("accent")
static var MUTED: Color:
	get: return UiTheme.color("muted")
var _theme_pending := false
var _captions_queued := false
var _theme_queued := false
## Rasterize twice as large, then prefilter when projected into an eye buffer. The logical
## typography and physical dimensions stay the same, including labels resized after creation.
const TEXT_RASTER_SCALE := 2
const TEXT_PIXEL_SIZE := 0.0012 / TEXT_RASTER_SCALE
const TEXT_BODY := 18
const TEXT_AUX := 16
const TEXT_TITLE := 20
const TEXT_PAGE_TITLE := 24
## Captions on buttons and rows are set this much larger where the control has room for it.
const CAPTION_GROW := 1.14
## Visual roles in menu_surface.gdshader. PLAIN keeps utility quads (swatches,
## masks, progress, markers) on their own colours and corner rules.
enum Finish { PLAIN, SHELL, BUTTON, FLOATING, CURRENT_TAB, CURRENT_NAV, CURRENT_CHOICE, FIELD, TRANSPORT }
const PANEL_RIM := 0.16
const PANEL_SHEEN := 0.035
const CONTROL_RIM := 0.07
const BRACKET_FONT := preload("res://assets/fonts/cjk-brackets.otf")
const HeadDot := preload("res://scripts/head_dot.gd")
const POINTER_LINE_PRIORITY := 126
const POINTER_DOT_PRIORITY := 127
# File names and the menu are often Chinese/Japanese: fall back to the system CJK font.
static var FONT: Font = _make_font()
static var _font_language := I18n.language
static var _bold_font: Font
static var _bold_font_language := ""
static var _title_cache := {}
static func _make_font(weight: int = 400) -> Font:
	var font := SystemFont.new()
	font.font_weight = weight
	font.font_names = PackedStringArray(I18n.info().get("fonts", []) + ["sans-serif"])
	font.generate_mipmaps = true
	# Keep the engine's shared font untouched. Missing CJK/Latin characters must use the same
	# sampling policy as the chosen system font, including Android's theme/system fallback.
	var fallback := ThemeDB.fallback_font.duplicate() as FontFile
	fallback.generate_mipmaps = true
	font.fallbacks = [fallback]
	# Some headset system-font selections report CJK punctuation without drawable
	# glyphs. Give brackets an explicit, tiny OFL font before the system font chain.
	var brackets := BRACKET_FONT.duplicate() as FontFile
	brackets.generate_mipmaps = true
	brackets.fallbacks = [font]
	return brackets

static func ui_font() -> Font:
	if _font_language != I18n.language:
		_font_language = I18n.language
		FONT = _make_font()
	return FONT

static func ui_bold_font() -> Font:
	if _bold_font == null or _bold_font_language != I18n.language:
		_bold_font_language = I18n.language
		_bold_font = _make_font(700)
	return _bold_font

## Text seen in the eye buffer needs its smaller copies, or it shimmers as the head moves. On layers
## of their own (MenuComposition) menus are drawn head-on and stay still, and the copies only soften
## them: on a low-end headset small text kept 74% of its edge contrast, 88% without.
static var text_filter := BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS

static func set_label_size(label: Label3D, logical_size: int) -> void:
	label.font_size = logical_size * TEXT_RASTER_SCALE
	label.pixel_size = TEXT_PIXEL_SIZE

static func text_width(text: String, logical_size: int) -> float:
	return ui_font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, logical_size * TEXT_RASTER_SCALE).x * TEXT_PIXEL_SIZE

var _buttons: Array[Dictionary] = []
var _labels: Array[Label3D] = []
var _hover: Dictionary = {}
## Hit testing, holds and tips stay immediate: a pinch takes what the eyes are on, lit or not. Only the
## paint waits for a steady gaze, and what was lit stays lit meanwhile: going dark between two buttons
## was one more flash for every glance, and a sample astray for one frame put the button out.
const EYE_HIGHLIGHT_MS := 150
## The lit button's time left once the eyes are over others, too quick for any of them to light.
const EYE_KEEP_MS := 250
## And once they are over nothing: short, since a pinch there does not take the lit button.
const EYE_KEEP_EMPTY_MS := 100
## Hand -> what the eyes lit for it: `lit`, the button they are on (`wanted`) and when they came to it
## (`since`), when they were last on `lit` (`left`), whether the hand pinches, and whether the pinch
## lit it before they had rested there (`quick`).
var _eye_lights := {}
## Set while a button's colour at rest is asked for (_rest_color).
var _highlights_off := false
## Hands whose ray comes from the head (external keyboard/gamepad): no beam, only the dot,
## which stays at the menu's depth as the gaze reticle when nothing is hit.
var head_pointers: Dictionary = {}
## Those of them aimed by the eyes: no dot off the menu, where it would cover what the viewer watches.
var eye_pointers: Dictionary = {}
## Hand -> the eyes' ray now, or null. A held gaze pinch's own ray stays where the pinch closed and
## turns only with the hand (gaze_pinch.gd); what follows the eyes during a pinch reads this.
var eye_aims: Dictionary = {}
## The menu the controllers are aiming at keeps their dot at the beam's end when it misses a panel.
var idle_dot := false
## Where a beam that misses the panels stops, per hand: the screen it reaches, set by the app.
## The beam draws over everything, so without it the beam runs on through the picture.
var miss_points: Dictionary = {}
## Whether a hand's trigger is down, from the app: a release routed elsewhere never reaches this
## menu. Without an answer a held control keeps the menu, and tooltips show as usual.
var pointer_held: Callable
## The same, but true for a pinch as well: pointer_held knows the trigger only.
var press_held: Callable
var _pointers: Dictionary = {}
var _decorations: Array[Node3D] = []
## Modal surfaces stop rays in the gaps between their controls.
var _ray_blockers: Array[Dictionary] = []
## Passive surfaces stop the visual pointer without becoming clickable controls.
var _pointer_panels: Array[MeshInstance3D] = []
## Passive content can receive pointer focus without becoming a trigger or grab target.
var _hover_regions: Array[Dictionary] = []
var _backdrop: MeshInstance3D
## Hover names of icon-only buttons (target -> text), shown over the hovered button.
var _tips: Dictionary = {}
var _tooltip: MeshInstance3D
## The button whose tip is showing, and when a head ray last rested on it or its tip.
var _tooltip_owner: Dictionary = {}
var _tooltip_gaze_ms := -1
const TOOLTIP_GAZE_MARGIN := 0.02
## Eye smoothing and overshoot cross the gap between a button and its tip in a few frames.
const TOOLTIP_GAZE_GRACE_MS := 300
## A hand's ray is put on a button to read about it; the eyes cross buttons on their way anywhere,
## and rest on one to pinch it. A tip that came up at once covered the row above before the eyes
## got there. From a head ray it waits until they have stayed this long.
const TOOLTIP_GAZE_DWELL_MS := 700
## Per head-ray hand: the button it is on and since when.
var _tip_dwell := {}
## Per head-ray hand: it is on a button the showing tip covers. That button lights and takes the
## pinch, and its own tip waits: the eyes are reading the one in front of it.
var _tip_covers := {}
## Battery and clock pill under the panel; kept across redraws.
var device_status: Node3D
var app_actions := preload("res://scripts/app_actions.gd").new(self)
var session_controls_provider: Callable
var _footer_state := {}
## Only the Quest and PICO packages have one, see quest_hybrid.gd.
var quest_hybrid: Node
var _footer_centre := Vector2.ZERO
const SurfaceLayout := preload("res://scripts/menu_surface_layout.gd")
var _layout_eye: Variant = null
var _layout_up := Vector3.UP
var layout_head_provider: Callable
var _layout_following := false
var music_quick: RefCounted
## Bumped whenever the buttons are rebuilt; with the hover it decides when the highlight pass reruns.
var _buttons_generation := 0
var _highlight_pass := []
## The colour pass walks every button and reads its shader parameters, a cost proportional to the
## page. It reruns when the hover or the buttons change; colours that follow menu state without a
## rebuild (refresh_values calls the pass itself) show within this interval otherwise.
const HIGHLIGHT_REFRESH_MS := 100
var _highlight_due := 0

func panel_centre() -> Vector3:
	return _backdrop.position if is_instance_valid(_backdrop) else Vector3.ZERO

## Store the viewer in menu space so refreshes cannot chase head motion during a click.
func set_layout_viewer(head: Transform3D, following: bool = false, orient: bool = true) -> void:
	if not is_inside_tree() or space_locked(): return
	var up := head.basis.y.normalized() if following else Vector3.UP
	if orient: global_transform = SurfaceLayout.facing(global_transform, head.origin, panel_centre(), up)
	_layout_following = following
	_layout_eye = to_local(head.origin)
	_layout_up = global_basis.inverse() * up
	arrange_surfaces()

func space_locked() -> bool:
	var node: Node = self
	while node is Node3D:
		if node.get_meta("space_locked", false): return true
		node = node.get_parent()
	return false

## Only explicit opens/layout changes refresh this reference; ordinary redraws keep it frozen.
func refresh_layout_reference() -> void:
	if not layout_head_provider.is_valid(): return
	var head: Variant = layout_head_provider.call()
	if head is Transform3D: set_layout_viewer(head, _layout_following, false)

func arrange_surfaces() -> void:
	pass

func panel_bounds() -> Rect2:
	var nodes: Array = [_backdrop]
	nodes.append_array(_labels); nodes.append_array(_decorations)
	for button in _buttons: nodes.append(button.node)
	return SurfaceLayout.bounds(nodes, self)

## Captures use the actual pressed plane, including angled popups and raised choice lists.
func control_plane(target: int) -> Transform3D:
	for button in _buttons:
		if button.target == target: return global_transform.affine_inverse() * button.node.global_transform
	return Transform3D.IDENTITY

func control_point(hit: Dictionary) -> Vector3:
	return control_plane(int(hit.target)).affine_inverse() * Vector3(hit.point)

## A zero-disparity capture has one angular cursor shared by both eyes. Project
## the controller beam's visible far endpoint from that capture's viewing centre.
## Descendant menus inherit the same projection, including an attached browser.
func _mono_pointer_projection() -> Dictionary:
	var node: Node = self
	while node is Node3D:
		if node.has_meta("menu_mono_pointer"):
			var projection: Dictionary = node.get_meta("menu_mono_pointer")
			var eye: Node3D = projection.eye
			return projection if is_instance_valid(eye) else {}
		node = node.get_parent()
	return {}

func _interaction_ray(origin: Vector3, direction: Vector3) -> Array[Vector3]:
	var projection := _mono_pointer_projection()
	if not projection.is_empty():
		var endpoint := origin + direction.normalized() * float(projection.distance)
		return [projection.eye.global_position, (endpoint - projection.eye.global_position).normalized()]
	return [origin, direction]

func project_pointer(origin: Vector3, direction: Vector3, plane: Transform3D, mono: bool = true) -> Variant:
	if not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.000001: return null
	var input: Array = _interaction_ray(origin, direction) if mono else [origin, direction]
	origin = input[0]; direction = input[1]
	var inverse := (global_transform * plane).affine_inverse()
	var start := inverse * origin
	var delta := inverse.basis * direction.normalized()
	if delta.z >= -0.00001 or start.z <= 0: return null
	return start + delta * (-start.z / delta.z)

func _init() -> void:
	add_child(app_actions)
	_tilt_fields.previewed.connect(_tilt_previewed)
	_tilt_fields.changed.connect(_tilt_changed)

func _ready() -> void:
	_connect_theme()
	position = Vector3(0, -0.03, -1.55)
	_backdrop = _quad(Vector2(1.55, 1.08), Vector3.ZERO, PANEL, 10)
	add_child(_backdrop)
	visible = false

func _connect_theme() -> void:
	if not UiTheme.events.changed.is_connected(_on_theme_changed):
		UiTheme.events.changed.connect(_on_theme_changed)
		visibility_changed.connect(_queue_theme_refresh)

func _on_theme_changed() -> void:
	_theme_pending = true
	_queue_theme_refresh()

func _queue_theme_refresh() -> void:
	if not _theme_pending or _theme_queued or not is_inside_tree() or not is_visible_in_tree(): return
	_theme_queued = true
	_refresh_theme.call_deferred()

func _refresh_theme() -> void:
	_theme_queued = false
	if not _theme_pending or not is_inside_tree() or not is_visible_in_tree(): return
	if has_method("has_pointer_capture") and call("has_pointer_capture"):
		await get_tree().process_frame
		_queue_theme_refresh()
		return
	_theme_pending = false
	var pose := transform
	var hover := _hover.duplicate()
	var lights := _eye_lights.duplicate(true)
	# The tooltip and footer outlive ordinary layouts, so refresh them explicitly.
	if is_instance_valid(_tooltip): _tooltip.free()
	_tooltip = null
	# Disc and capture overlays retain the shell but draw their own footers.
	# The picture-in-picture window has no board at all.
	if is_instance_valid(_backdrop) and _backdrop.get_meta("menu_original_shader", _backdrop.material_override.shader) == SURFACE:
		_backdrop.material_override.set_shader_parameter("accent", ACCENT)
	_redraw_theme()
	transform = pose
	_hover = hover
	_eye_lights = lights
	_update_highlights()
	if is_instance_valid(device_status): device_status.refresh(true)
	composition_layout_changed.emit()

func _redraw_theme() -> void:
	refresh()

func toggle() -> void:
	if visible:
		dismiss()
	else:
		visible = true
		_reset_navigation()
		refresh()

func dismiss() -> void:
	if music_quick: music_quick.reset()
	_scene_stances_open = false
	_passthrough_choices_open = false; _passthrough_hover_since = -1; _passthrough_left_at = -1
	visible = false
	clear_pointer_visuals()

func clear_pointer_visuals() -> void:
	app_actions.reset()
	if footer_captured(): _tilt_fields.reset()
	_hover.clear()
	_eye_lights.clear()
	_hide_tooltip()
	for pointer in _pointers.values():
		pointer.line.visible = false
		pointer.dot.visible = false

func _reset_navigation() -> void:
	pass

func refresh() -> void:
	_draw()

func refresh_music_quick_controls() -> void:
	refresh()

func _activate(_target: int) -> void:
	pass

func _draw() -> void:
	pass

# Origins/directions are in world space, including recenter/origin/menu transforms. Each button is
# tested on its own plane, so panels may be angled (the library's side column); the nearest wins.
# "point" is in this menu's space.
func ray_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	return _snap(origin, direction, _nearest_hit(origin, direction, _buttons + _ray_blockers))

## The eyes shake a degree and land a little off what they look at (a Space Pro user's advice of
## 2026-12-11), so a gaze ray resting on a menu's panel in the gaps between its buttons counts as the
## button within SNAP_DEGREES, and the one it was on stays until KEEP_DEGREES. Only the target moves: the
## point stays where the eyes are, so the dot is never held at a button's edge, and a ray that hits
## another button takes it at once.
## Only on the menu's own surface (its panels and ray blockers): off it nothing is snapped, so a menu
## takes no pinch from the film, page or other menu beside it, and every `ray_hit(...).is_empty()`
## in the app still means the eyes are off the menu. And only a button no farther than that surface:
## a popup's panel hides the buttons under it from the eyes as it does from a ray.
## Gaze rays only (eye_rays, set by main.gd each frame): mice and controllers aim exactly.
const SNAP_DEGREES := 1.0
const KEEP_DEGREES := 1.5
## A button up to this wide or high (degrees) asks no precision of the eyes, and the dot is steadied on
## it (gaze_pinch.gd BUTTON_SMOOTH_SECONDS). Not a page, a seek bar or a slider row: the place on
## those is what is aimed at.
const STEADY_SPAN_DEGREES := 12.0
## Hand -> the gaze-driven pointer's ray this frame ([origin, direction]); absent for other hands.
static var eye_rays: Dictionary = {}
## The process frame a gaze ray last rested on an enabled button of at most STEADY_SPAN_DEGREES.
static var eye_on_button_frame := -1
## Hand -> the button target a gaze ray was on, for KEEP_DEGREES.
var _eye_target: Dictionary = {}

func _eye_hand(origin: Vector3, direction: Vector3) -> String:
	for hand in eye_rays:
		var ray: Array = eye_rays[hand]
		if (ray[0] as Vector3).is_equal_approx(origin) and (ray[1] as Vector3).is_equal_approx(direction): return hand
	return ""

func _snap(origin: Vector3, direction: Vector3, hit: Dictionary) -> Dictionary:
	if eye_rays.is_empty() or not visible: return hit
	var hand := _eye_hand(origin, direction)
	if hand.is_empty(): return hit
	var input := _interaction_ray(origin, direction)
	if not hit.is_empty() and int(hit.target) != NONE:
		if hit.enabled:
			_eye_target[hand] = int(hit.target)
			for button in _buttons:
				if int(button.target) != int(hit.target) or not button.enabled or not button.node.is_visible_in_tree(): continue
				var on := _button_near(origin, direction, input, button)
				if on.is_empty() or on.degrees > 0.0: continue
				if on.span <= STEADY_SPAN_DEGREES: eye_on_button_frame = Engine.get_process_frames()
				break
		else: _eye_target.erase(hand)
		return hit
	# The menu's surface under the eyes: a blocker (`hit`) or a panel.
	var surface := _pointer_hit_over(origin, direction, hit)
	var kept := int(_eye_target.get(hand, NONE))
	var best := {}
	var best_angle := INF
	if not surface.is_empty():
		for button in _buttons:
			if not button.enabled or not button.node.is_visible_in_tree(): continue
			var limit := KEEP_DEGREES if int(button.target) == kept else SNAP_DEGREES
			var near := _button_near(origin, direction, input, button)
			if near.is_empty() or near.degrees > limit or near.degrees >= best_angle: continue
			if float(near.distance) > float(surface.distance) + 0.0005: continue
			best_angle = near.degrees
			best = {"target": button.target, "point": near.point, "distance": near.distance, "enabled": true, "snapped": true,
				"steady": near.span <= STEADY_SPAN_DEGREES}
	if best.is_empty():
		_eye_target.erase(hand)
		return hit
	_eye_target[hand] = int(best.target)
	if best.steady: eye_on_button_frame = Engine.get_process_frames()
	best.erase("steady")
	return best

## How far a ray passes outside a button (degrees, 0 on it), where it crosses the button's plane, and
## the button's larger side seen from there (`span`, degrees).
func _button_near(origin: Vector3, direction: Vector3, input: Array[Vector3], button: Dictionary) -> Dictionary:
	var world_pointer := _eye_buffer_pointer(button.node)
	var from: Vector3 = origin if world_pointer else input[0]
	var inverse: Transform3D = button.node.global_transform.affine_inverse()
	var start: Vector3 = inverse * from
	var delta: Vector3 = inverse.basis * (direction if world_pointer else input[1]).normalized()
	if delta.z >= -0.00001 or start.z <= 0.0: return {}
	var local := start + delta * (-start.z / delta.z)
	var half: Vector2 = button.rect.size * 0.5
	var radius := minf(float(button.get("radius", 0.012)), minf(half.x, half.y))
	var q := Vector2(absf(local.x), absf(local.y)) - (half - Vector2.ONE * radius)
	var outside := q.max(Vector2.ZERO).length() + minf(maxf(q.x, q.y), 0.0) - radius
	var world: Vector3 = button.node.global_transform * Vector3(local.x, local.y, 0)
	var distance := from.distance_to(world)
	if distance > ray_max_distance or distance < 0.001: return {}
	# Measured in the button's own scale, as the rect is.
	var scale: float = (button.node as Node3D).global_transform.basis.get_scale().x
	return {"degrees": rad_to_deg(atan2(maxf(outside, 0.0) * scale, distance)), "point": to_local(world), "distance": distance,
		"span": rad_to_deg(2.0 * atan2(maxf(half.x, half.y) * scale, distance))}

func _nearest_hit(origin: Vector3, direction: Vector3, surfaces: Array, best: Dictionary = {}) -> Dictionary:
	if not visible or not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.000001:
		return {}
	var input := _interaction_ray(origin, direction)
	# With one ray for every surface, most buttons are ruled out by the circle around them alone.
	var aim := direction.normalized()
	var single: bool = input[0] == origin and input[1] == direction
	for button in surfaces:
		if single:
			var placed: Transform3D = button.node.global_transform
			var size: Vector2 = button.rect.size
			var reach := (placed.basis.x.length() * size.x + placed.basis.y.length() * size.y) * 0.5 + 0.0001
			if (placed.origin - origin).cross(aim).length_squared() > reach * reach: continue
		if (not button.enabled and not button.get("hover_disabled", false)) or not button.node.is_visible_in_tree():
			continue
		var inverse: Transform3D = button.node.global_transform.affine_inverse()
		var world_pointer := _eye_buffer_pointer(button.node)
		var start: Vector3 = inverse * (origin if world_pointer else input[0])
		var delta: Vector3 = inverse.basis * (direction if world_pointer else input[1]).normalized()
		# Only the front face accepts input; parallel, rear and behind-origin hits fail.
		if delta.z >= -0.00001 or start.z <= 0.0:
			continue
		var local := start + delta * (-start.z / delta.z)
		var half: Vector2 = button.rect.size * 0.5
		var radius := minf(float(button.get("radius", 0.012)), minf(half.x, half.y))
		var corner := Vector2(absf(local.x), absf(local.y)) - (half - Vector2.ONE * radius)
		if corner.x > radius or corner.y > radius or corner.max(Vector2.ZERO).length() > radius:
			continue
		var world: Vector3 = button.node.global_transform * Vector3(local.x, local.y, 0)
		var distance := (origin if world_pointer else input[0]).distance_to(world)
		if distance > ray_max_distance or (not best.is_empty() and distance >= float(best.distance)):
			continue
		best = {"target": button.target, "point": to_local(world), "distance": distance, "enabled": button.enabled}
	return best

func _eye_buffer_pointer(node: Node) -> bool:
	while node != null:
		if node.get_meta("browser_world_pointer", false): return true
		if node == self: break
		node = node.get_parent()
	return false

## Use the current mesh size/radius: backgrounds can resize or move on every refresh.
func pointer_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	return _pointer_hit_over(origin, direction, ray_hit(origin, direction))

## [button_hit]: ray_hit() for the same ray; the panels behind the buttons are added to it.
func _pointer_hit_over(origin: Vector3, direction: Vector3, button_hit: Dictionary) -> Dictionary:
	var surfaces: Array = []
	var panels: Array = [_backdrop]
	panels.append_array(_pointer_panels)
	if is_instance_valid(device_status): panels.append(device_status._pill)
	for panel in panels:
		if not is_instance_valid(panel): continue
		var size: Vector2 = panel.mesh.size
		surfaces.append({"target": NONE, "rect": Rect2(-size / 2, size), "enabled": false,
			"hover_disabled": true, "node": panel,
			"radius": panel.material_override.get_shader_parameter("corner_radius")})
	surfaces.append_array(_hover_regions)
	return _nearest_hit(origin, direction, surfaces, button_hit)

func _block_rays(panel: MeshInstance3D, size: Vector2, radius: float = 0.025) -> void:
	_ray_blockers.append({"target": NONE, "rect": Rect2(-size / 2, size), "enabled": false,
		"hover_disabled": true, "node": panel, "radius": radius})

## Grabbing includes the panel's empty background without making it a clickable control.
func grab_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var hit := ray_hit(origin, direction)
	if not visible or not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.000001: return hit
	var input := _interaction_ray(origin, direction)
	origin = input[0]; direction = input[1]
	var inverse := _backdrop.global_transform.affine_inverse()
	var start: Vector3 = inverse * origin
	var delta: Vector3 = inverse.basis * direction.normalized()
	if delta.z >= -0.00001 or start.z <= 0: return hit
	var local: Vector3 = start + delta * (-start.z / delta.z)
	var half: Vector2 = _backdrop.mesh.size / 2
	if absf(local.x) > half.x or absf(local.y) > half.y: return hit
	var world: Vector3 = _backdrop.global_transform * Vector3(local.x, local.y, 0)
	var distance := origin.distance_to(world)
	if distance > ray_max_distance or (not hit.is_empty() and float(hit.distance) <= distance): return hit
	return {"target": NONE, "point": to_local(world), "distance": distance, "enabled": false}

## Whether this hand's ray is the eyes'. main.gd tells every menu through eye_rays, the active one and
## its side menus through eye_pointers too.
func _eyes_aim(hand: String) -> bool: return eye_pointers.get(hand, false) or eye_rays.has(hand)

func _pressing(hand: String) -> bool: return press_held.is_valid() and press_held.call(hand)

func _update_hover(hand: String, target: int, now: int, tracked := true) -> void:
	var light: Dictionary = _eye_lights.get(hand, {})
	# The layout was redrawn, or the button taken out of it, since the last update.
	var redrawn: bool = not light.is_empty() and (not _hover.has(hand) or int(_hover[hand]) != int(light.wanted))
	_hover[hand] = target
	if not tracked or not _eyes_aim(hand):
		_eye_lights.erase(hand); return
	if light.is_empty():
		light = {"lit": NONE, "wanted": NONE, "since": now, "left": now, "pressed": false, "quick": false}
		_eye_lights[hand] = light
	if target != int(light.wanted):
		light.wanted = target; light.since = now
	var pressing := _pressing(hand)
	if pressing and not light.pressed: _light_press(hand, now)
	light.pressed = pressing
	if pressing and int(light.lit) != target:
		light.lit = target; light.quick = true
	elif redrawn and int(light.lit) != target: light.lit = NONE
	var rested: bool = now - int(light.since) >= EYE_HIGHLIGHT_MS
	if target == int(light.lit):
		light.left = now
		if rested and not pressing: light.quick = false
	elif target != NONE and rested:
		light.lit = target; light.left = now; light.quick = false
	elif now - int(light.left) >= (EYE_KEEP_EMPTY_MS if target == NONE else EYE_KEEP_MS): light.lit = NONE

## A pinch answers at once: what it takes lights for both hands (one pair of eyes aims them), and what
## was still lit goes out, so nothing the pinch missed is left looking chosen.
func _light_press(hand: String, now: int) -> void:
	if not _eye_lights.has(hand): return
	var target := int(_hover.get(hand, NONE))
	for light: Dictionary in _eye_lights.values():
		if int(light.lit) != target: light.lit = target; light.quick = true
		light.left = now

func _lit_target(hand: String, settled := false) -> int:
	var light: Dictionary = _eye_lights.get(hand, {})
	if light.is_empty(): return int(_hover[hand])
	return int(light.lit) if int(_hover[hand]) == int(light.wanted) and not (settled and light.quick) else NONE

## What is painted as hovered. [settled] leaves out what only a quick pinch lit: a control that comes
## up under a hover must not come up under the pinch that is already on its way.
func highlighted_targets(settled := false) -> Array:
	var targets := []
	if _highlights_off: return targets
	for hand in _hover:
		var target := _lit_target(hand, settled)
		if target != NONE: targets.append(target)
	return targets

## Lit by the eyes alone: a controller or a hand on the same button gives it the full fill.
func _eyes_only(target: int) -> bool:
	var eyes := false
	for hand in _hover:
		if _lit_target(hand) != target: continue
		if not _eye_lights.has(hand): return false
		eyes = true
	return eyes

func _rest_color(button: Dictionary) -> Color:
	_highlights_off = true
	var color := _surface_color(button, button.base_color)
	_highlights_off = false
	return color

## [fill] as this button's hover: quieter under the eyes (UiTheme.eye_hover).
func _hover_fill(button: Dictionary, fill: Color) -> Color:
	if not _eyes_only(button.target): return fill
	var rest := _rest_color(button)
	return UiTheme.eye_hover(rest, fill, button.get("hover_frame", false), UiTheme.color("panel") if rest.a >= 1.0 else _ground(button))

## The colour a bare control (a slider, a reset, a choice in a tray) is drawn on. It may stand on a card
## or a tray, lighter than the panel: a hover measured from the panel would sink into those.
func _ground(button: Dictionary) -> Color:
	# Looked up once: the buttons are made anew with every layout.
	if not button.has("ground"): button["ground"] = _plate_under(button.node)
	return button.ground.material_override.get_shader_parameter("surface_color") if is_instance_valid(button.ground) else UiTheme.color("panel")

## The topmost filled plate under the middle of [face], among what is laid out with it: beside it, in
## what holds it, or on the row it stands on (the tray of a row's choices).
func _plate_under(face: MeshInstance3D) -> MeshInstance3D:
	var best: MeshInstance3D
	var level: Node = face.get_parent()
	while level is Node3D and not best:
		best = _top_plate(face, level.get_children() + [level])
		if level == self: break
		level = level.get_parent()
	var inner := _top_plate(face, best.get_children()) if best else null
	return inner if inner else best

static func _top_plate(face: MeshInstance3D, plates: Array) -> MeshInstance3D:
	var best: MeshInstance3D
	var own := Vector2(face.material_override.render_priority, face.sorting_offset)
	var top := Vector2(-INF, -INF)
	for plate: Node in plates:
		if plate == face or not plate is MeshInstance3D or not plate.visible or not plate.mesh is QuadMesh or not plate.material_override is ShaderMaterial: continue
		var rank := Vector2(plate.material_override.render_priority, plate.sorting_offset)
		if rank >= own or rank <= top: continue
		var fill: Variant = plate.material_override.get_shader_parameter("surface_color")
		if not fill is Color or fill.a < 0.05: continue
		var at: Vector3 = plate.global_transform.affine_inverse() * face.global_position
		if absf(at.x) > plate.mesh.size.x * 0.5 or absf(at.y) > plate.mesh.size.y * 0.5 or absf(at.z) > 0.05: continue
		best = plate; top = rank
	return best

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if not visible:
		return
	_tilt_fields.update(hand, origin, direction, tracked)
	# One button hit test per hand: the quick controls and the pointer share it, unless the quick
	# controls just rebuilt the buttons.
	var button_hit := _gaze_button_hit(hand, origin, direction) if tracked else {}
	var action_generation := _buttons_generation
	_update_app_actions(hand, button_hit, tracked)
	if action_generation != _buttons_generation and tracked: button_hit = _gaze_button_hit(hand, origin, direction)
	if music_quick:
		var generation := _buttons_generation
		music_quick.update(hand, origin, direction, tracked, button_hit)
		if generation != _buttons_generation and tracked: button_hit = _gaze_button_hit(hand, origin, direction)
	var hit := _pointer_hit_over(origin, direction, button_hit) if tracked else {}
	var now := Time.get_ticks_msec()
	_update_hover(hand, int(hit.get("target", NONE)), now, tracked)
	_sync_passthrough_choices()
	var valid := tracked and origin.is_finite() and direction.is_finite() and direction.length_squared() > 0.000001
	var endpoint := Vector3.ZERO
	if valid and not hit.is_empty(): endpoint = to_global(hit.point)
	elif valid:
		var stop: Variant = miss_points.get(hand)
		endpoint = stop if stop is Vector3 and origin.distance_to(stop) < ray_max_distance else origin + direction.normalized() * ray_max_distance
	_draw_pointer(hand, origin, endpoint, valid, not hit.is_empty())
	# Both hands update every frame; the colour pass reruns only for a change (or the refresh
	# interval). The tooltip (cheap) always follows the current tips.
	var pass_key := [_buttons_generation, highlighted_targets()]
	if pass_key != _highlight_pass or now >= _highlight_due:
		_highlight_pass = pass_key; _highlight_due = now + HIGHLIGHT_REFRESH_MS
		_update_highlights()
	else:
		_update_tooltip()

## Eyes go where the tip appears, so a ray from the head (eye gaze, mouse, head pointing) reading
## the tip keeps its button hovered. Where the tip lies over another button that button is the
## eyes' as ever (it lights and a pinch clicks it): a tip must not take away what it covers. The
## tip stays up while they are inside it, until the covered button's own tip is due.
## Controller rays click through the tip as before.
func _gaze_button_hit(hand: String, origin: Vector3, direction: Vector3) -> Dictionary:
	var hit := ray_hit(origin, direction)
	var tip := _tooltip_gaze_hit(hand, origin, direction)
	_tip_covers[hand] = not tip.is_empty() and not hit.is_empty() and hit.get("target") != tip.get("target")
	if tip.is_empty(): return hit
	if hit.is_empty(): return tip
	if not (press_held.is_valid() and press_held.call(hand)): _tooltip_gaze_ms = Time.get_ticks_msec()
	return hit

## Not enabled, so no click path can fire from it; the margin covers the gap above the button.
func _tooltip_gaze_hit(hand: String, origin: Vector3, direction: Vector3) -> Dictionary:
	if not bool(head_pointers.get(hand, false)) or _tooltip_owner.is_empty() or not is_instance_valid(_tooltip) \
		or not _tooltip.is_visible_in_tree() or not is_instance_valid(_tooltip_owner.get("node")): return {}
	var size: Vector2 = _tooltip.mesh.size + Vector2.ONE * TOOLTIP_GAZE_MARGIN * 2
	var hit := _nearest_hit(origin, direction, [{"target": _tooltip_owner.target, "rect": Rect2(-size / 2, size),
		"enabled": false, "hover_disabled": true, "node": _tooltip, "radius": TOOLTIP_GAZE_MARGIN}])
	if not hit.is_empty(): hit["tooltip"] = true
	return hit

func update_move_pointer(hand: String, origin: Vector3, point: Vector3, tracked: bool) -> void:
	_update_hover(hand, NONE, 0, false)
	_draw_pointer(hand, origin, point, tracked and visible and origin.is_finite() and point.is_finite(), true)
	_update_highlights()

## With the eyes' dot off (head_dot.gd unseen), what this hand is on still needs one: nothing there
## lights up under the eyes. A web page's links do not; a menu's buttons do.
func _eye_dot_needed(_hand: String) -> bool: return false

func _draw_pointer(hand: String, origin: Vector3, endpoint: Vector3, valid: bool, hit: bool) -> void:
	var pointer := _pointer(hand)
	var head := bool(head_pointers.get(hand, false))
	# A beam leaving the point between the eyes reads as a different streak in each eye.
	pointer.line.visible = valid and not head
	_style_dot(pointer, head)
	pointer.dot.visible = valid and (hit or ((head or idle_dot) and not eye_pointers.get(hand, false))) and (HeadDot.shown(hand) or _eye_dot_needed(hand))
	if valid:
		var mono := not _mono_pointer_projection().is_empty()
		var tip := to_local(endpoint)
		# Mono capture draws the reticle at zero parallax above the menu. Separate Z biases
		# would move its angular centre away from the eye-buffer line's endpoint.
		var line_tip := tip if mono else tip + Vector3(0, 0, 0.006)
		PointerRay.draw(pointer.line, origin, to_global(line_tip))
		if hit:
			pointer.dot.position = tip if mono else tip + Vector3(0, 0, 0.008)
		elif head:
			pointer.dot.position = to_local(origin + (endpoint - origin).normalized() * origin.distance_to(global_position))
		elif idle_dot:
			pointer.dot.position = tip

func cancel_pointer(hand: String) -> void:
	if _hold: _hold.release(hand)
	app_actions.cancel_hand(hand)
	_tilt_fields.cancel(hand)
	update_pointer(hand, Vector3.ZERO, Vector3.ZERO, false)

func footer_captured(hand: String = "") -> bool:
	return not _tilt_fields.capture.is_empty() and (hand.is_empty() or _tilt_fields.capture.hand == hand)

func _release_footer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if _hold: _hold.release(hand)
	app_actions.release(hand)
	_tilt_fields.release(hand, origin, direction, tracked)

func _update_app_actions(hand: String, hit: Dictionary, tracked: bool) -> void:
	app_actions.update(hand, hit, tracked)
	if app_actions.expanded: _close_tilt_panel()

## Status, passthrough and tilt all use the same space below the footer.
func _close_tilt_panel() -> void:
	if _tilt_fields.targets.is_empty(): return
	_scene_stances_open = false
	refresh_session_controls(true)

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	# Recompute at trigger time. A stale hover or the other hand cannot click.
	# A pinch while reading a tip neither clicks what the tip covers nor the button it describes.
	# Decided before the update: a held trigger hides the tip.
	var reading: bool = tracked and _gaze_button_hit(hand, origin, direction).get("tooltip", false)
	update_pointer(hand, origin, direction, tracked)
	_light_press(hand, Time.get_ticks_msec())
	if reading: return true
	var hit := ray_hit(origin, direction) if tracked else {}
	if hit.is_empty():
		return false
	hit["hand"] = hand
	_activate_hit(hit)
	return true

func _activate_hit(hit: Dictionary) -> void:
	if not hit.get("enabled", true): return
	if _hold and _hold.press(hit): return
	if _tilt_fields.targets.has(int(hit.target)):
		_tilt_fields.press_hit(str(hit.hand), hit)
		return
	if app_actions.activate(int(hit.target), str(hit.get("hand", ""))):
		if app_actions.expanded: _close_tilt_panel()
		return
	if music_quick and music_quick.activate(int(hit.target)): return
	if _activate_footer(int(hit.target)): return
	_activate(int(hit.target))

func _activate_footer(target: int) -> bool:
	if target == SWITCH_QUEST_MODE:
		if quest_hybrid: quest_hybrid.switch_mode(self)
		return true
	if target == EYE_SWITCH:
		session_control_requested.emit("toggle_eye_pointing")
		return true
	if target == SCENERY:
		scenery_requested.emit(); return true
	if target == SCENE_SETTINGS:
		session_control_requested.emit("scene_settings"); return true
	if target == CINEMA_SEATS:
		session_control_requested.emit("cinema_seats"); return true
	if target == DECOR_EXIT:
		session_control_requested.emit("decor_exit")
		refresh_session_controls(true)
		return true
	if target == SEAT_POSTURE:
		_toggle_stances()
		refresh_session_controls(true)
		return true
	if _scene_stance_target(target):
		var index := SCENE_STANCE - target
		var seated := not str(_session_controls().get("seat_posture","")).is_empty()
		if seated and index not in SEAT_CHOICES: return true
		_scene_stances_open = false
		session_control_requested.emit(("seat_" if seated else "scene_") + str(SCENE_STANCES[index][0]))
		refresh_session_controls(true)
		return true
	if target in PASSTHROUGH_CHOICES:
		session_control_requested.emit({PASSTHROUGH_FULL: "passthrough_mode_full", PASSTHROUGH_WINDOW: "passthrough_mode_window",
			PASSTHROUGH_REDRAW: "passthrough_redraw"}[target])
		if target == PASSTHROUGH_REDRAW: _passthrough_choices_open = false
		refresh_session_controls(true)
		return true
	if target not in [FOLLOW, TEMP_PASSTHROUGH, FREE_MOVEMENT, CINEMA_LIGHTS]: return false
	var state := _session_controls()
	if target == CINEMA_LIGHTS:
		if state.get("cinema_visible", false) or state.get("terrace_visible", false): session_control_requested.emit("cinema_lights_cycle")
	elif target == FREE_MOVEMENT:
		if state.get("cinema_visible", false): session_control_requested.emit("cinema_move_toggle")
		elif not str(state.get("scene_move", "")).is_empty(): _toggle_stances()
	elif target == FOLLOW:
		session_control_requested.emit("follow")
	elif state.get("passthrough_visible", false) and state.get("passthrough_supported", true) and not state.get("alpha", false):
		session_control_requested.emit("temporary_passthrough")
	refresh_session_controls(true)
	return true

func _toggle_stances() -> void:
	_scene_stances_open = not _scene_stances_open
	if _scene_stances_open and _footer_state.get("cinema_tilt") != null:
		if app_actions.expanded: app_actions.reset()
		_passthrough_choices_open = false
		_passthrough_hover_since = -1

## The ray resting on the passthrough button opens its choices; leaving both for a moment closes them.
func _sync_passthrough_choices() -> void:
	var now := Time.get_ticks_msec()
	var targets: Array = _hover.values()
	var on_button := targets.has(TEMP_PASSTHROUGH)
	var on_choices := _passthrough_choices_open and targets.any(func(target): return target in PASSTHROUGH_CHOICES)
	if on_button and not _passthrough_choices_open:
		var button := _buttons.filter(func(item): return item.target == TEMP_PASSTHROUGH)
		if button.is_empty() or not button[0].enabled: _passthrough_hover_since = -1; return
		if _passthrough_hover_since < 0: _passthrough_hover_since = now
		if now - _passthrough_hover_since >= PASSTHROUGH_DWELL_MS:
			if footer_captured(): return
			if not _tilt_fields.targets.is_empty(): _scene_stances_open = false
			_passthrough_choices_open = true; _passthrough_left_at = -1
			refresh_session_controls(true)
		return
	if not on_button: _passthrough_hover_since = -1
	if not _passthrough_choices_open: return
	if on_button or on_choices: _passthrough_left_at = -1; return
	if _passthrough_left_at < 0: _passthrough_left_at = now
	elif now - _passthrough_left_at >= PASSTHROUGH_GRACE_MS:
		_passthrough_choices_open = false; _passthrough_left_at = -1
		refresh_session_controls(true)

func _scene_stance_target(target: int) -> bool:
	return target <= SCENE_STANCE and target > SCENE_STANCE - SCENE_STANCES.size()

func _set_backdrop(size: Vector2, centre: Vector2 = Vector2.ZERO) -> void:
	if _backdrop.get_meta("control_bar", false):
		_backdrop.remove_meta("control_bar"); _backdrop.remove_meta("menu_eye_buffer")
		_backdrop.material_override.render_priority = 10
		_backdrop.material_override.set_shader_parameter("keep_opacity", false)
	# Every ordinary layout starts with a panel; embedded pages may opt out afterwards.
	_backdrop.material_override.set_shader_parameter("surface_color", PANEL)
	# The backdrop survives a theme change, unlike the controls on it.
	_style_face(_backdrop, Finish.SHELL)
	_backdrop.mesh.size = size
	_backdrop.position = Vector3(centre.x, centre.y, 0)
	_backdrop.material_override.set_shader_parameter("surface_size", size)
	# All views, including modal/web/adjustment branches, get the same footer.
	_place_device_status(Vector2(centre.x, centre.y - size.y * 0.5 - 0.085))

func _clear_layout() -> void:
	app_actions.begin_layout()
	if music_quick: music_quick.begin_layout()
	composition_layout_changed.emit()
	for button in _buttons:
		# A badge nested in another button's tile is freed with it.
		if is_instance_valid(button.node): button.node.free()
	_buttons.clear()
	_buttons_generation += 1
	_ray_blockers.clear()
	_pointer_panels.clear()
	_hover_regions.clear()
	for label in _labels:
		label.free()
	_labels.clear()
	for decoration in _decorations:
		decoration.free()
	_decorations.clear()
	_tips.clear()
	_invited.clear()
	_footer_state.clear()
	if _tooltip:
		_tooltip.visible = false
	_hover.clear() # _update_hover sees it: what stays under the eyes stays lit in the new layout.
	for pointer in _pointers.values():
		pointer.dot.visible = false

func _button(target: int, text: String, centre: Vector2, size: Vector2, enabled: bool = true,
		icon: String = "", primary: bool = false, parent: Node3D = null) -> void:
	var base := ACCENT if primary else TILE
	var foreground := UiTheme.color("primary_ink") if primary else UiTheme.color("text")
	var node := _quad(size, Vector3(centre.x, centre.y, 0.002), base, 11)
	_style_face(node, Finish.BUTTON)
	node.material_override.set_shader_parameter("corner_radius", minf(0.022, size.y * 0.31))
	(parent if parent else self).add_child(node)
	var label := _label(text, Vector3(0, -size.y * 0.26 if not icon.is_empty() else 0, 0.004), TEXT_BODY, node)
	label.modulate = foreground if enabled else UiTheme.color("disabled_ink")
	if not icon.is_empty():
		# Icon-only buttons centre a larger glyph; captioned buttons stack icon over text.
		var alone := text.is_empty()
		_icon(icon, Vector3(0, 0 if alone else size.y * 0.15, 0.004), minf(size.y * (0.55 if alone else 0.38), 0.05 if alone else 0.045),
			foreground if enabled else MUTED, node)
	_buttons.append({"target": target, "rect": Rect2(centre - size / 2, size), "enabled": enabled, "node": node,
		"base_color": base, "foreground": foreground})
	if not _captions_queued:
		_captions_queued = true
		_grow_captions.call_deferred()

## The button just drawn acts only after being held down (hold_confirm.gd).
var _hold: Node
func _hold_button(done: Callable) -> void:
	if not _hold:
		_hold = preload("res://scripts/hold_confirm.gd").new(self)
		add_child(_hold)
	_hold.arm(_buttons.back(), done)

func holding() -> bool: return _hold != null and _hold.active()

## Enables or disables a drawn button in place, with the inks _button gives it. A button whose
## icon keeps its own ink (fixed_ink) changes only its caption.
func _set_button_enabled(button: Dictionary, enabled: bool) -> void:
	if button.enabled == enabled or not is_instance_valid(button.node): return
	button.enabled = enabled
	var ink: Color = button.foreground if enabled else UiTheme.color("disabled_ink")
	for child in button.node.get_children():
		if child is Label3D: child.modulate = ink
		elif child is MeshInstance3D and child.material_override is BaseMaterial3D and not button.get("fixed_ink", false):
			child.material_override.albedo_color = button.foreground if enabled else MUTED
	_update_highlights()

## Runs once the layout that added the buttons is complete, so it sees each control as its caller
## left it. A full-width row sets all its captions larger, any other button its lone caption, each
## by the largest step that still fits beside what is around it.
func _grow_captions() -> void:
	_captions_queued = false
	var changed: Array[Node] = []
	for button in _buttons:
		if not button.has("caption_held"): _hold_caption(button, changed)
	for button in _buttons:
		if button.has("caption_grown"): continue
		button["caption_grown"] = true
		var node: Node3D = button.node
		if not is_instance_valid(node) or not node is MeshInstance3D or not node.mesh is QuadMesh: continue
		var captions: Array[Label3D] = []
		for child in node.get_children():
			if child is Label3D and not child.text.is_empty(): captions.append(child)
		if captions.is_empty() or captions[0].autowrap_mode != TextServer.AUTOWRAP_OFF: continue
		var row: bool = node.mesh.size.x > 1.0 or button.has("card_row")
		if not row and captions.size() != 1: continue
		var neighbours := _caption_neighbours(button)
		# The padding menus keep inside a control: 0.025 across both sides.
		var half: float = node.mesh.size.x * 0.5 - 0.0125
		for caption in captions:
			if caption.autowrap_mode != TextServer.AUTOWRAP_OFF: continue
			# The largest step that reaches nothing new: text is never cut to make room.
			for grow: float in CAPTION_STEPS:
				var moved := _caption_fits(caption, grow, neighbours, half, node)
				if moved.is_empty(): continue
				var before := _caption_box(caption, 1.0)
				caption.font_size = roundi(caption.font_size * grow)
				for mark: Node3D in moved.marks: mark.position.x += before.size.x * (grow - 1.0)
				caption.set_meta("caption_grow", grow)
				changed.append(node); changed.append_array(moved.marks)
				break
	if not changed.is_empty(): _repainted(changed)
	if _modern_finish(): cards.reach()

const CAPTION_STEPS := [CAPTION_GROW, 1.10, 1.07, 1.04]
## The smallest a text is set to fit its control, as a TEXT_ size. Past it the text is cut.
const LEAST_CAPTION := 12

## Sets a one-line text within [room], smaller at first and then cut. Returns whether it was cut:
## its button then takes the whole as "whole_caption", for the tooltip.
func _fit_label(label: Label3D, room: float) -> bool:
	var width := label.font.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size
	if width <= room or room <= 0.0: return false
	var least := minf(1.0, LEAST_CAPTION * TEXT_RASTER_SCALE * TEXT_PIXEL_SIZE / (label.font_size * label.pixel_size))
	label.pixel_size *= maxf(least, room / width)
	if room / width >= least: return false
	# Bold runs a little wider than the font _fit_title measures.
	label.text = _fit_title(label.text, "", room * (0.94 if label.font == ui_bold_font() else 1.0), roundi(label.font_size * label.pixel_size / (TEXT_RASTER_SCALE * TEXT_PIXEL_SIZE)))
	return true

## Keeps a button's name inside it however long a language makes it. What else stands on the button
## is laid out by the button's owner.
func _hold_caption(button: Dictionary, changed: Array[Node]) -> void:
	button["caption_held"] = true
	var node: Node3D = button.node
	if not is_instance_valid(node) or not node is MeshInstance3D or not node.mesh is QuadMesh: return
	var half: float = node.mesh.size.x * 0.5
	var name: Label3D = node.get_child(0) if node.get_child_count() > 0 and node.get_child(0) is Label3D else null
	# A name under its tile runs past the tile's sides.
	if name != null and not name.text.is_empty() and not name.text.contains("\n") and name.autowrap_mode == TextServer.AUTOWRAP_OFF \
			and absf(name.position.y) <= node.mesh.size.y * 0.5:
		var box := _caption_box(name, 1.0)
		if box.position.x < -half or box.end.x > half:
			var room: float = half - name.position.x if name.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT \
				else half + name.position.x if name.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT else (half - absf(name.position.x)) * 2.0 - 0.0125
			var whole: String = name.text
			if _fit_label(name, room - 0.0125): button["whole_caption"] = whole
			changed.append(node)
	if not button.has("whole_caption"): return
	var tip := str(_tips.get(button.target, ""))
	if not tip.contains(button.whole_caption): _tips[button.target] = button.whole_caption + ("" if tip.is_empty() else "\n" + tip)

## {"marks": [...]} when [caption] set [grow] times larger stays inside its control and clear of
## everything it did not already touch; empty when it does not fit. A small mark set just after a
## left-aligned title (an info glyph) belongs to it and moves along.
func _caption_fits(caption: Label3D, grow: float, neighbours: Array, half: float, node: Node3D) -> Dictionary:
	var before := _caption_box(caption, 1.0)
	var after := _caption_box(caption, grow)
	# Only the added width can reach a neighbour; the line keeps its place in the row.
	after = Rect2(after.position.x, before.position.y, after.size.x, before.size.y)
	# Growth may not reach the control's edge, even for a caption that already sat close to it.
	if (after.position.x < -half and after.position.x < before.position.x) or (after.end.x > half and after.end.x > before.end.x): return {}
	# A caption its menu fitted to a width of its own (music_text_width) stays within it.
	if caption.has_meta("music_text_width") and after.size.x > float(caption.get_meta("music_text_width")): return {}
	var marks: Array[Node3D] = []
	for item: Dictionary in neighbours:
		if item.node == caption or not after.intersects(item.box) or before.intersects(item.box): continue
		var gap: float = item.box.position.x - before.end.x
		var mark: bool = item.node.get_parent() == node and item.node is MeshInstance3D and item.box.size.x < 0.06
		if not mark or caption.horizontal_alignment != HORIZONTAL_ALIGNMENT_LEFT or gap < 0.0 or gap >= 0.03: return {}
		marks.append(item.node)
	# A moved mark must itself stay clear of the rest.
	for mark in marks:
		var shifted := Rect2(mark.position.x - mark.mesh.size.x * 0.5 + before.size.x * (grow - 1.0), mark.position.y - mark.mesh.size.y * 0.5, mark.mesh.size.x, mark.mesh.size.y)
		if shifted.end.x > half: return {}
		for item: Dictionary in neighbours:
			if item.node != mark and item.node != caption and shifted.intersects(item.box) and not after.intersects(item.box): return {}
	return {"marks": marks}

## Everything a caption of this button could run into, in the button's own space: its other
## children, and the controls, labels and marks laid over it by the same parent.
func _caption_neighbours(button: Dictionary) -> Array:
	var result: Array = []
	var node: MeshInstance3D = button.node
	for child in node.get_children():
		if child is Label3D and not child.text.is_empty(): result.append({"node": child, "box": _caption_box(child, 1.0)})
		elif child is MeshInstance3D and child.mesh is QuadMesh and child.visible:
			result.append({"node": child, "box": Rect2(Vector2(child.position.x, child.position.y) - child.mesh.size * 0.5, child.mesh.size)})
	var offset := Vector2(node.position.x, node.position.y)
	for other in _buttons:
		var peer: Node3D = other.node
		if peer == node or not is_instance_valid(peer) or peer.get_parent() != node.get_parent(): continue
		var size: Vector2 = other.rect.size
		if size.x >= node.mesh.size.x: continue
		result.append({"node": peer, "box": Rect2(Vector2(peer.position.x, peer.position.y) - offset - size * 0.5, size)})
	for item: Node3D in _labels + _decorations:
		if not is_instance_valid(item) or item.get_parent() != node.get_parent() or not item.visible: continue
		if item is Label3D and not item.text.is_empty():
			var box := _caption_box(item, 1.0)
			result.append({"node": item, "box": Rect2(box.position - offset, box.size)})
		elif item is MeshInstance3D and item.mesh is QuadMesh and item.mesh.size.x < node.mesh.size.x:
			result.append({"node": item, "box": Rect2(Vector2(item.position.x, item.position.y) - offset - item.mesh.size * 0.5, item.mesh.size)})
	return result

static func _caption_box(caption: Label3D, grow: float) -> Rect2:
	var size := caption.font.get_multiline_string_size(caption.text, HORIZONTAL_ALIGNMENT_LEFT, -1, caption.font_size) * caption.pixel_size * grow
	var left := caption.position.x - size.x * 0.5
	if caption.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT: left = caption.position.x
	elif caption.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT: left = caption.position.x - size.x
	return Rect2(left, caption.position.y - size.y * 0.5, size.x, size.y)

## A ray hit area with no surface, material or empty caption. Only the supplied labels render.
func _text_button(target: int, text: String, centre: Vector2, size: Vector2, enabled: bool = true,
		parent: Node3D = null) -> void:
	var node := Node3D.new()
	node.position = Vector3(centre.x, centre.y, 0.006)
	(parent if parent else self).add_child(node)
	var foreground := UiTheme.color("text")
	var hover_labels: Array[Label3D] = []
	if not text.is_empty():
		var caption := _label(text, Vector3.ZERO, TEXT_BODY, node)
		caption.modulate = foreground; hover_labels.append(caption)
	_buttons.append({"target": target, "rect": Rect2(centre - size / 2, size), "enabled": enabled,
		"node": node, "base_color": Color(TILE, 0), "foreground": foreground, "hover_labels": hover_labels})

## A select keeps one input target; its value and vector arrow share that target.
## Text-only table rows get a surface just behind the editable value column.
func _select_face(button: Dictionary, caption: Label3D, centre: Vector2, size: Vector2) -> void:
	set_label_size(caption, TEXT_BODY)
	# A choice slightly too long for its field is set smaller before it is cut.
	var room := maxf(0.01, size.x - 0.09)
	var squeeze := clampf(room / maxf(0.001, text_width(caption.text, TEXT_BODY)), 0.84, 1.0)
	caption.pixel_size *= squeeze
	caption.text = _fit_title(caption.text, "", room / squeeze, TEXT_BODY)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	caption.position.x = centre.x - size.x / 2 + 0.018
	caption.position.y = centre.y
	if not button.node is MeshInstance3D:
		var surface := _quad(size, Vector3(centre.x, centre.y, caption.position.z - 0.003), TILE, caption.render_priority - 1)
		button.node.add_child(surface)
		button["select_surface"] = surface
	var arrow := _icon("chevron_down", Vector3(centre.x + size.x / 2 - 0.032, centre.y, caption.position.z), minf(0.040, size.y * 0.65), button.foreground, button.node)
	arrow.material_override.render_priority = caption.render_priority
	button["select_arrow"] = arrow
	button["select_caption"] = caption

## Icon-only round button (play, floating actions); [tip] names it while a ray hovers it.
func _round(target: int, icon: String, centre: Vector2, diameter: float, enabled: bool = true,
		primary: bool = false, tip: String = "") -> void:
	_button(target, "", centre, Vector2.ONE * diameter, enabled, icon, primary)
	_style_face(_buttons.back().node, Finish.FLOATING)
	_buttons.back().node.material_override.set_shader_parameter("corner_radius", diameter * 0.5)
	if not tip.is_empty():
		_tips[target] = tip

## Icon over the panel without a tile of its own: only hover lights it up.
func _glyph(target: int, icon: String, centre: Vector2, size: float, enabled: bool = true, tip: String = "") -> void:
	_button(target, "", centre, Vector2.ONE * size, enabled, icon)
	var button: Dictionary = _buttons.back()
	button.base_color = Color(TILE, 0.0)
	if _modern_finish(): _quiet_face(button) # no tile at rest, as after the first hover
	button.node.material_override.set_shader_parameter("corner_radius", size * 0.5)
	if not tip.is_empty():
		_tips[target] = tip

## Puts the battery and clock pill centred at [centre], under the panel like SKYBOX.
func _place_device_status(centre: Vector2) -> void:
	var bottom: float = _backdrop.position.y - _backdrop.mesh.size.y * 0.5
	place_session_controls(Vector2(centre.x, minf(centre.y - 0.025, bottom - 0.085)))

## Shared footer at an explicit anchor, also used by panel-free browser controls.
func place_session_controls(centre: Vector2) -> void:
	if not device_status:
		device_status = DeviceStatus.new()
		device_status.minimum_width = STATUS_WIDTH
		add_child(device_status)
	_footer_centre = centre
	device_status.set_corner(DeviceStatus.HEIGHT * 0.5 if _modern_finish() else 0.022)
	refresh_session_controls(true)
	if scene_overlay: _apply_overlay_node(device_status)

func _session_controls() -> Dictionary:
	return session_controls_provider.call() if session_controls_provider.is_valid() else {}

func refresh_session_controls(force: bool = false) -> void:
	if not device_status: return
	var state := _session_controls()
	if not force and state == _footer_state: return
	_footer_state = state.duplicate()
	for index in range(_buttons.size() - 1, -1, -1):
		var target: int = _buttons[index].target
		if target in [EYE_SWITCH, FOLLOW, TEMP_PASSTHROUGH, FREE_MOVEMENT, SEAT_POSTURE, CINEMA_LIGHTS, CINEMA_SEATS, SCENERY, SCENE_SETTINGS, DECOR_EXIT, app_actions.STATUS] \
				or target in PASSTHROUGH_CHOICES or _scene_stance_target(target) or _tilt_fields.targets.has(target):
			_buttons[index].node.free()
			_buttons.remove_at(index)
	var tilt_scope := "tilt" if str(state.get("scene_move", "")).is_empty() else "scene_tilt"
	_tilt_fields.begin(tilt_scope if _scene_stances_open and state.get("cinema_tilt") != null else "")
	var show_passthrough: bool = state.get("passthrough_visible", false)
	# Status is the anchor. Optional controls never shift it or the scenery entry.
	var left := _footer_centre.x - STATUS_WIDTH * 0.5 - FOOTER_GAP - 2 * (FOOTER_DIAMETER + FOOTER_GAP)
	var follow_left := left
	device_status.position = Vector3(_footer_centre.x, _footer_centre.y, 0.002)
	app_actions.draw_anchor()
	var scene_centre := Vector2(_footer_centre.x + STATUS_WIDTH * 0.5 + FOOTER_GAP + .09, _footer_centre.y)
	_button(SCENERY, "", scene_centre, Vector2(.18, FOOTER_DIAMETER), state.get("scenery_enabled", true))
	var scenery_button: Node3D = _buttons.back().node
	var scenery_ink:=UiTheme.color("label") if state.get("scenery_enabled",true) else UiTheme.color("disabled_ink")
	_icon("panorama",Vector3(-.053,0,.006),.034,scenery_ink,scenery_button)
	_label(I18n.t("Scene"),Vector3(.024,0,.006),TEXT_BODY,scenery_button).modulate=scenery_ink
	if _buttons.back().enabled and state.get("new_scenery", false):
		_scene_notice_dot(scenery_button, Vector3(.074, .030, .009))
	_buttons.back().node.material_override.set_shader_parameter("corner_radius", FOOTER_DIAMETER * .5)
	var posture := str(state.get("seat_posture",""))
	var movement := str(state.get("scene_move",""))
	if posture.is_empty() and movement.is_empty(): _scene_stances_open = false
	if state.get("cinema_visible", false):
		# Keep cinema controls beside Scene, clear of the music entry on the left.
		var cinema_left:=scene_centre.x+.09+FOOTER_GAP
		var pitch:=FOOTER_DIAMETER+FOOTER_GAP
		_light_button(state,cinema_left+FOOTER_DIAMETER*.5)
		# Walking the auditorium, it turns into the way back to the seat.
		var seat_return: bool = state.get("cinema_seat_return",false)
		_footer_button(FREE_MOVEMENT,str(state.get("cinema_return_icon","seated")) if seat_return else "standing",Vector2(cinema_left+pitch+FOOTER_DIAMETER*.5,_footer_centre.y),
			state.get("cinema_moving",false) and not seat_return,true,I18n.t(str(state.get("cinema_return_tip","Return to seat")) if seat_return else "Free movement"))
		if state.get("cinema_seats", false):
			var tip := I18n.t("Halls & seats")
			var start := cinema_left + pitch*2
			if state.get("decorating", false):
				# Keep space for the adjacent exit control while decorating.
				_footer_button(CINEMA_SEATS, "cinema_seats", Vector2(start+FOOTER_DIAMETER*.5,_footer_centre.y),false,true,tip)
			else:
				var width := maxf(.19, text_width(tip,TEXT_BODY)+.085)
				_button(CINEMA_SEATS,tip,Vector2(start+width*.5,_footer_centre.y),Vector2(width,FOOTER_DIAMETER))
				var seat: Dictionary = _buttons.back()
				seat.node.material_override.set_shader_parameter("corner_radius",FOOTER_DIAMETER*.5)
				seat.node.get_child(0).position.x = .025
				seat.caption_grown = true
				_icon("cinema_seats",Vector3(.042-width*.5,0,.006),.039,seat.foreground,seat.node)
	elif not movement.is_empty():
		# The viewer's own scene shows what the viewer is doing there; pressing it lays the choices
		# out in a row beneath: every one a single press, none hidden behind another.
		var chosen:=SCENE_STANCES.filter(func(item): return item[0]==movement)
		var gaussian:=bool(state.get("scene_gaussian",false))
		var movement_tip:=str(chosen[0][2]) if not chosen.is_empty() else "Stand"
		if gaussian and movement=="walk": movement_tip="Teleport"
		var anchor:=Vector2(scene_centre.x+.09+FOOTER_GAP+FOOTER_DIAMETER*.5,_footer_centre.y)
		_footer_button(FREE_MOVEMENT,str(chosen[0][1]) if not chosen.is_empty() else "standing",anchor,_scene_stances_open,true,
			I18n.t(movement_tip))
		# Its light, brightness and panorama are one press away, where the cinema keeps its second shortcut.
		_footer_button(SCENE_SETTINGS,"adjust",Vector2(anchor.x+FOOTER_DIAMETER+FOOTER_GAP,_footer_centre.y),false,true,I18n.t("Scene settings"))
		if _scene_stances_open:
			var pitch:=FOOTER_DIAMETER+FOOTER_GAP
			# A rule in a wider gap sets the postures, the ways of moving and the entry point apart.
			var can_walk:=bool(state.get("scene_can_walk",not gaussian))
			var x:=anchor.x-pitch*(5.0 if can_walk else 4.0)-FOOTER_GAP*4.0
			if state.get("cinema_tilt") != null:
				# Centre the wider row with the same short rail as the cinema.
				x += pitch
				_draw_view_tilt(Vector2(x - pitch * .5, anchor.y - pitch), state.cinema_tilt)
			for index in SCENE_STANCES.size()-1:
				if not can_walk and index==4: continue
				var grouped:=index==6 or index==(4 if can_walk else 5)
				if grouped: x+=FOOTER_GAP*2.0
				var item: Array=SCENE_STANCES[index]
				var tip: String = "Teleport" if gaussian and item[0]=="walk" else str(item[2])
				_footer_button(SCENE_STANCE-index,str(item[1]),Vector2(x,_footer_centre.y-pitch),item[0]==movement,true,I18n.t(tip))
				if grouped: _buttons.back().node.add_child(_quad(Vector2(.003,FOOTER_DIAMETER*.6),Vector3(-pitch*.5-FOOTER_GAP,0,0),UiTheme.color("divider"),11))
				x+=pitch
	else:
		var next := scene_centre.x+.09+FOOTER_GAP+FOOTER_DIAMETER*.5
		if state.get("terrace_visible",false):
			_light_button(state,next)
			next += FOOTER_DIAMETER+FOOTER_GAP
		if state.get("attic_settings",false):
			_footer_button(SCENE_SETTINGS,"adjust",Vector2(next,_footer_centre.y),false,true,I18n.t("Scene settings"))
	# Append to the actual right edge, including the localised hall picker.
	if not posture.is_empty():
		var pitch := FOOTER_DIAMETER + FOOTER_GAP
		var anchor := Vector2(_buttons.back().rect.end.x+FOOTER_GAP+FOOTER_DIAMETER*.5,_footer_centre.y)
		var current: Array = SCENE_STANCES[1]
		for index in SEAT_CHOICES:
			if SCENE_STANCES[index][0] == posture: current = SCENE_STANCES[index]
		_footer_button(SEAT_POSTURE,current[1],anchor,_scene_stances_open,true,I18n.t("Seat posture"))
		if _scene_stances_open:
			var x := anchor.x - 3. * pitch - FOOTER_GAP
			if state.get("cinema_tilt") != null:
				_draw_view_tilt(Vector2(x - pitch * .5, anchor.y - pitch), state.cinema_tilt)
			for index in SEAT_CHOICES:
				var item: Array = SCENE_STANCES[index]
				if item[0] == "recenter": x += FOOTER_GAP
				_footer_button(SCENE_STANCE-index,item[1],Vector2(x,anchor.y-pitch),item[0]==posture,true,I18n.t(item[2]))
				x += pitch
	if state.get("decorating",false):
		var right: float = _buttons.back().rect.end.x
		_footer_button(DECOR_EXIT, "decor_exit", Vector2(right+FOOTER_GAP+FOOTER_DIAMETER*.5,_footer_centre.y),
			true, true, I18n.t("Exit decorating"))
	if state.get("eye_switch", false):
		var eyes: bool = state.get("eye_pointing", false)
		var centre := Vector2(follow_left - FOOTER_GAP - FOOTER_DIAMETER * 0.5, _footer_centre.y)
		_footer_button(EYE_SWITCH, "eye_pointing" if eyes else "hand_pointing", centre, eyes, true,
			I18n.t("Switch to hand pointing" if eyes else "Switch to eye pointing"))
	_footer_button(FOLLOW, "head_follow", Vector2(follow_left + FOOTER_DIAMETER * 0.5, _footer_centre.y),
		state.get("follow", false), state.get("follow_enabled", true), I18n.t("Disable follow" if state.get("follow", false) else "Enable follow"))
	if show_passthrough:
		var alpha: bool = state.get("alpha", false)
		# Unsupported stays visible but disabled, so a missing runtime capability is not mistaken for a missing feature.
		var supported: bool = state.get("passthrough_supported", true)
		var window_mode: bool = state.get("passthrough_mode", "full") == "window"
		var on: bool = state.get("passthrough", false)
		var choices: bool = _passthrough_choices_open and supported and not alpha
		var centre := Vector2(follow_left + FOOTER_DIAMETER * 1.5 + FOOTER_GAP, _footer_centre.y)
		var tip := "" if choices else I18n.t(("This is not the Quest package. Install the Quest version to use passthrough." if state.get("wrong_package", false)
			else "Passthrough unavailable on this headset right now") if not supported
			else "Cannot switch during person passthrough" if alpha else
			("Disable window passthrough" if state.get("passthrough_window", false) else "Disable temporary passthrough") if on
			else ("Enable window passthrough" if window_mode else "Enable temporary passthrough"))
		_tips.erase(TEMP_PASSTHROUGH)
		_footer_button(TEMP_PASSTHROUGH, "passthrough_window" if window_mode and not (on and not state.get("passthrough_window", false)) else "passthrough",
			centre, on and supported, supported and not alpha, tip)
		if choices:
			var pitch := FOOTER_DIAMETER + FOOTER_GAP
			var row := centre.y - pitch
			_footer_button(PASSTHROUGH_FULL, "passthrough", Vector2(centre.x - pitch * 0.5, row), not window_mode, true, I18n.t("Full passthrough"))
			_footer_button(PASSTHROUGH_WINDOW, "passthrough_window", Vector2(centre.x + pitch * 0.5, row), window_mode, true, I18n.t("Window passthrough"))
			if window_mode and state.get("passthrough_redraw", false):
				_footer_button(PASSTHROUGH_REDRAW, "edit", Vector2(centre.x + pitch * 1.5, row), false, true, I18n.t("Redraw passthrough window"))
	_buttons_generation += 1
	_update_highlights()
	composition_layout_changed.emit()

## The house lights, or the hour outside where a scene has one.
func _light_button(state: Dictionary, x: float) -> void:
	var lights := str(state.get("cinema_lights","auto"))
	_footer_button(CINEMA_LIGHTS,LIGHT_ICONS.get(lights,"light_auto"),Vector2(x,_footer_centre.y),
		false,true,I18n.t(state.get("cinema_light_tip",LIGHT_TIPS.get(lights,LIGHT_TIPS.auto))))

# An unclickable child of the existing control, with a rim for bright thumbnails.
func _scene_notice_dot(parent: Node3D, at: Vector3) -> void:
	var rim := _quad(Vector2.ONE * .027, at, PANEL, 16)
	rim.name = "NewSceneDot"
	rim.material_override.set_shader_parameter("corner_radius", .0135)
	parent.add_child(rim)
	var dot := _quad(Vector2.ONE * .020, Vector3(0, 0, .001), ACCENT, 17)
	dot.material_override.set_shader_parameter("corner_radius", .010)
	rim.add_child(dot)

func _draw_view_tilt(right: Vector2, degrees: int) -> void:
	const WIDTH := .39
	var title := I18n.t("View tilt")
	var title_width := text_width(title, TEXT_BODY) + .04
	_tilt_fields.field(null, {"key": "cinema_tilt", "slider": true, "release_only": true, "span": Vector3(0, 90, 1),
		"value": degrees, "unit": "°", "decimals": 0, "value_width": .09, "reset_value": 0},
		right - Vector2(WIDTH * .5, 0), WIDTH, FOOTER_DIAMETER)
	var slider: Dictionary = _tilt_fields.sliders[VIEW_TILT]
	var plate := _quad(Vector2(WIDTH + title_width, FOOTER_DIAMETER),
		Vector3(.04 - title_width * .5, 0, -.001), PANEL, 11)
	plate.material_override.set_shader_parameter("corner_radius", FOOTER_DIAMETER * .5)
	slider.node.add_child(plate)
	_label(title, Vector3(slider.left - .015 - title_width * .5, 0, .004), TEXT_BODY, slider.node)

func _tilt_previewed(_key: String, _value: Variant) -> void:
	var slider: Dictionary = _tilt_fields.sliders[VIEW_TILT]
	_repainted([slider.node, slider.reset.node])

func _tilt_changed(_key: String, value: Variant) -> void:
	var previous: Variant = _footer_state.get("cinema_tilt")
	if previous == null or previous == int(value) or not _tilt_fields.sliders.has(VIEW_TILT): return
	_footer_state.cinema_tilt = int(value)
	cinema_tilt_requested.emit(int(value))

func _footer_button(target: int, icon: String, centre: Vector2, active: bool, enabled: bool, tip: String) -> void:
	_round(target, icon, centre, FOOTER_DIAMETER, enabled, active, tip)
	var button: Dictionary = _buttons.back()
	button.rect = Rect2(centre - Vector2.ONE * FOOTER_HIT_SIZE * 0.5, Vector2.ONE * FOOTER_HIT_SIZE)
	button["hover_disabled"] = true
	button["tip_below"] = true
	if active:
		var marker := _quad(Vector2(0.014, 0.004), Vector3(0, -0.032, 0.005), button.foreground if enabled else MUTED, 12)
		button.node.add_child(marker)

func _decoration(size: Vector2, centre: Vector2, color: Color) -> MeshInstance3D:
	var node := _quad(size, Vector3(centre.x, centre.y, 0.003), color, 12)
	add_child(node)
	_decorations.append(node)
	return node

func _icon(key: String, location: Vector3, size: float, color: Color, parent: Node = self) -> MeshInstance3D:
	if Icons.Providers.TEXTURES.has(key):
		if key in Icons.Providers.WHITE_ON_DARK and not UiTheme.light():
			color = Color(Color.WHITE, color.a)
		elif key in Icons.Providers.COLORED:
			color = Color(1, 1, 1, color.a)
		elif UiTheme.light() and Icons.Providers.LIGHT_COLORS.has(key):
			var brand: Color = Icons.Providers.LIGHT_COLORS[key]
			color = UiTheme.site_icon_color(key, Color(brand, color.a))
		else:
			var gray := maxf(color.r, maxf(color.g, color.b))
			color = Color(gray, gray, gray, color.a)
		size *= float(Icons.Providers.MARK_SCALE.get(key, 1.0))
	var node := MeshInstance3D.new()
	if Icons.Providers.TEXTURES.has(key): node.set_meta("own_ink", true) # A mark keeps its own colours.
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE * size
	node.mesh = mesh
	node.position = location
	var material := _material(color, 12)
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_texture = Icons.texture(key)
	node.material_override = material
	parent.add_child(node)
	if parent == self: _decorations.append(node)
	return node

func _style_face(node: MeshInstance3D, role: Finish) -> void:
	node.material_override.set_shader_parameter("finish", role)
	node.material_override.set_shader_parameter("modern_surface", _modern_finish())
	if role in [Finish.SHELL, Finish.CURRENT_TAB, Finish.CURRENT_NAV, Finish.CURRENT_CHOICE, Finish.TRANSPORT]:
		node.material_override.set_shader_parameter("accent", ACCENT)

## Inactive tabs share the panel, like _glyph. The normal highlight pass still
## gives the whole button its hover colour and restores its resting appearance.
func _tab_face(current: bool) -> void:
	var button: Dictionary = _buttons.back()
	if _modern_finish(): button.node.material_override.set_shader_parameter("corner_radius", button.rect.size.y * 0.5)
	if current:
		_style_face(button.node, Finish.CURRENT_TAB)
		var label: Label3D = button.node.get_child(0)
		if _modern_finish():
			# Ink of its own accent hue reads at about 3.4:1 on the selected fill of the light palettes.
			button.foreground = UiTheme.color("text")
			if button.enabled: label.modulate = button.foreground
		_embolden(label, button.rect.size.x - 0.025)
	else:
		_quiet_face(button)

## The current choice is set in bold, a little smaller where bold is too wide for [room].
static func _embolden(label: Label3D, room: float) -> void:
	var width := ui_bold_font().get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size
	if width > room * 1.12: return
	label.font = ui_bold_font()
	if width > room: label.pixel_size *= room / width

## A dot on a tab marks what is running, whichever tab is open.
func _tab_dot(tab: Dictionary, shown: bool) -> MeshInstance3D:
	var dot := _quad(Vector2.ONE * 0.010, Vector3(tab.rect.size.x * 0.5 - 0.013, 0.019, 0.006), ACCENT, 14)
	dot.material_override.set_shader_parameter("corner_radius", 0.005)
	dot.visible = shown
	tab.node.add_child(dot)
	return dot

## A card standing on a panel: whiter in light schemes, a shade lighter in dark ones. Always a solid
## colour: a menu's own layer paints every translucent plate solid, so a faint wash of white is a white
## card in the headset, under white words.
static func _card_tone() -> Color:
	return Color(UiTheme.color("panel").lerp(Color.WHITE, 0.72 if UiTheme.light() else 0.11 if UiTheme.glass else 0.07), 1.0)

## The fill of a control standing on a card. A dark card is as bright as TILE, so it goes further there.
static func _card_fill() -> Color:
	return UiTheme.color("tile") if UiTheme.light() else Color(UiTheme.color("panel").lerp(Color.WHITE, 0.185 if UiTheme.glass else 0.16), 1.0)

## A strip of tabs between [from] and [to]. Each is [target, title, current, enabled] and as wide as its
## name asks for; when the names are too long together they all become smaller by the same measure.
func _tab_strip(tabs: Array, from: float, to: float, y: float) -> void:
	var widths := tabs.map(func(tab: Array) -> float: return ui_bold_font().get_string_size(I18n.t(tab[1]), HORIZONTAL_ALIGNMENT_LEFT, -1, TEXT_BODY * TEXT_RASTER_SCALE).x * TEXT_PIXEL_SIZE)
	var total: float = widths.reduce(func(sum: float, width: float) -> float: return sum + width, 0.0)
	var scale := minf(CAPTION_GROW, (to - from - tabs.size() * 0.030) / maxf(0.001, total))
	var pad := (to - from - total * scale) / tabs.size()
	var x := from
	for index in tabs.size():
		var tab: Array = tabs[index]
		var width: float = widths[index] * scale + pad
		_button(tab[0], I18n.t(tab[1]), Vector2(x + width * 0.5, y), Vector2(width - 0.006, 0.058), tab[3])
		var button: Dictionary = _buttons.back()
		set_label_size(button.node.get_child(0), TEXT_BODY)
		button.node.get_child(0).pixel_size *= scale
		button["caption_grown"] = true
		if tab[2]: button.base_color = UiTheme.color("selected")
		_tab_face(tab[2])
		x += width

func _quiet_face(button: Dictionary) -> void:
	button.base_color = Color(TILE, 0.0)
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)

## The player's layout choice, for the menus that have no layout of their own (scenes, music, browser,
## floating windows): they keep their places and take the same surfaces and segmented choices.
static var layout_prefs: RefCounted

func _modern_finish() -> bool:
	return layout_prefs != null and layout_prefs.modern()

## Card rows and joined choices of the modern panels; off in the classic layout.
var cards := preload("res://scripts/modern_ui/panel_rows.gd").new(self)

## Whether what is open is drawn in cards in the classic layout too.
func _card_pages() -> bool: return false

## The modern outline of a menu panel, and its close button without a tile. Call after drawing them.
func _modern_panel(panel: MeshInstance3D, close: Dictionary = {}) -> void:
	if not _modern_finish(): return
	panel.material_override.set_shader_parameter("corner_radius", 0.045)
	if not close.is_empty(): _quiet_face(close)

## The arrow of every way back; the classic layout keeps the double one some panels had.
func _back_icon() -> String: return "previous" if _modern_finish() else "back"

## A tool that is on, drawn last: the selection fill. The strong one stays with a panel's main action.
func _mark_on() -> void:
	var button: Dictionary = _buttons.back()
	if not _modern_finish() or button.base_color != ACCENT: return
	button.base_color = UiTheme.color("selected"); button.foreground = UiTheme.color("text")
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	if not button.enabled: return
	for child in button.node.get_children():
		if child is Label3D: child.modulate = button.foreground
		elif child is MeshInstance3D and child.material_override is BaseMaterial3D: child.material_override.albedo_color = button.foreground

## One capsule behind choices or tools that belong together, in the modern layout. Whatever is
## chosen in it has the only fill, so its place and shape tell it apart as well as its colour.
func _tray(span: Rect2, priority: int, parent: Node3D = null, z: float = 0.001, fill: Color = TILE) -> MeshInstance3D:
	var centre := span.get_center()
	var plate := _quad(span.size, Vector3(centre.x, centre.y, z), fill, priority)
	plate.material_override.set_shader_parameter("corner_radius", span.size.y * 0.5)
	if parent: parent.add_child(plate)
	else: add_child(plate); _decorations.append(plate)
	return plate

func _quad(size: Vector2, location: Vector3, color: Color, priority: int) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = size
	node.mesh = mesh
	node.position = location
	var surface := ShaderMaterial.new()
	surface.shader = SURFACE
	surface.render_priority = priority
	surface.set_shader_parameter("surface_color", color)
	surface.set_shader_parameter("glass", true)
	var edge_color := UiTheme.color("hover_border")
	surface.set_shader_parameter("hover_border", Vector3(edge_color.r, edge_color.g, edge_color.b))
	surface.set_shader_parameter("surface_size", size)
	surface.set_shader_parameter("corner_radius", 0.028 if priority == 10 else 0.012)
	# Panels get a rim and a sheen, controls a fainter rim. A plate painted in the panel's own
	# colour is there to hide what is behind it, so it stays invisible.
	if priority == 10:
		surface.set_shader_parameter("rim", PANEL_RIM); surface.set_shader_parameter("sheen", PANEL_SHEEN)
	elif not Color(color, 1.0).is_equal_approx(Color(PANEL, 1.0)):
		surface.set_shader_parameter("rim", CONTROL_RIM)
	node.material_override = surface
	if priority == 10 and Color(color, 1.0).is_equal_approx(Color(PANEL, 1.0)):
		_style_face(node, Finish.SHELL)
	_apply_overlay_node(node)
	return node

func _style_slider_marker(node: MeshInstance3D) -> void:
	if not UiTheme.original():
		node.material_override.set_shader_parameter("marker_outline", UiTheme.slider_outline())

func _material(color: Color, priority: int, overlay: bool = false) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_color = color
	# Keep icons/thumbnails in the ordered UI pass without writing depth over other UI.
	# Only the interaction ray/reticle bypass the depth of tracked input models.
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	material.no_depth_test = overlay
	material.render_priority = priority
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if scene_overlay:
		material.set_meta("menu_creation_depth", overlay)
		material.no_depth_test = true
	return material

func _label(text: String, location: Vector3, size: int, parent: Node = self) -> Label3D:
	var label := Label3D.new()
	label.text = text
	label.font = ui_font()
	label.language = I18n.language
	set_label_size(label, size)
	label.texture_filter = text_filter
	label.position = location
	label.no_depth_test = false
	label.render_priority = 12
	label.outline_size = 0
	label.modulate = UiTheme.color("label")
	parent.add_child(label)
	if parent == self:
		_labels.append(label)
	_apply_overlay_node(label)
	return label

## This opt-in policy belongs to one menu. Preserve each node's original depth
## setting and shader so leaving the cinema restores normal scene occlusion.
func set_scene_overlay(enabled: bool) -> void:
	var changed := scene_overlay != enabled
	scene_overlay = enabled
	apply_scene_overlay()
	# A stationary HD menu also needs its projection hole reassigned on a depth change.
	if changed: composition_layout_changed.emit()

func apply_scene_overlay() -> void:
	_apply_overlay_node(self)

func _apply_overlay_node(node: Node) -> void:
	# Pointers already bypass depth. Their mono shader is owned by the capture,
	# not the cinema overlay's shader save/restore cycle.
	if node.has_meta("menu_pointer") or node.has_meta("menu_overlay_own"): return
	if node is Label3D:
		if scene_overlay:
			if not node.has_meta("menu_original_label_depth"): node.set_meta("menu_original_label_depth", node.no_depth_test)
			node.no_depth_test = true
		elif node.has_meta("menu_original_label_depth"):
			node.no_depth_test = node.get_meta("menu_original_label_depth")
			node.remove_meta("menu_original_label_depth")
	elif node is GeometryInstance3D and node.material_override:
		var material: Material = node.material_override
		if material is ShaderMaterial:
			if scene_overlay and material.shader and not node.has_meta("menu_original_shader"):
				var original: Shader = material.shader
				var key := original.get_instance_id()
				if not _overlay_shaders.has(key):
					var shader := Shader.new()
					shader.code = original.code if "depth_test_disabled" in original.code else original.code.replace("render_mode ", "render_mode depth_test_disabled, ")
					_overlay_shaders[key] = shader
				node.set_meta("menu_original_shader", original)
				var copy := material.duplicate() as ShaderMaterial
				copy.shader = _overlay_shaders[key]
				node.material_override = copy
			elif not scene_overlay and node.has_meta("menu_original_shader"):
				material.shader = node.get_meta("menu_original_shader")
				node.remove_meta("menu_original_shader")
		elif material is BaseMaterial3D:
			if scene_overlay:
				if not node.has_meta("menu_original_material_depth"):
					node.set_meta("menu_original_material_depth", material.get_meta("menu_creation_depth", material.no_depth_test))
					node.material_override = material.duplicate()
				node.material_override.no_depth_test = true
			elif node.has_meta("menu_original_material_depth"):
				material.no_depth_test = node.get_meta("menu_original_material_depth")
				node.remove_meta("menu_original_material_depth")
			elif material.has_meta("menu_creation_depth"):
				material.no_depth_test = material.get_meta("menu_creation_depth")
			if not scene_overlay and material.has_meta("menu_creation_depth"): material.remove_meta("menu_creation_depth")
	for child in node.get_children():
		_apply_overlay_node(child)

func _pointer(hand: String) -> Dictionary:
	if _pointers.has(hand):
		return _pointers[hand]
	var color := Color(0.15, 0.9, 1.0) if hand == "left_hand" else Color(1.0, 0.65, 0.15)
	# Interaction feedback must draw after every popup, label and tooltip in the menu.
	var line := PointerRay.create(Color(color, 0.5), POINTER_LINE_PRIORITY)
	line.set_meta("menu_pointer", true)
	add_child(line)
	var dot := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.009
	sphere.height = 0.018
	dot.mesh = sphere
	dot.material_override = _material(color, POINTER_DOT_PRIORITY, true)
	dot.set_meta("menu_pointer", true)
	add_child(dot)
	var rim := HeadDot.add_rim(dot)
	rim.set_meta("menu_pointer", true)
	_pointers[hand] = {"line": line, "dot": dot, "rim": rim, "color": color, "material": dot.material_override, "head": false}
	return _pointers[hand]

func _style_dot(pointer: Dictionary, head: bool) -> void:
	if pointer.head == head: return
	pointer.head = head
	pointer.rim.visible = head
	pointer.dot.scale = Vector3.ONE * (HeadDot.SCALE if head else 1.0)
	# The mono capture swaps the dot's own material out and back, so colour both.
	pointer.material.albedo_color = HeadDot.color() if head else pointer.color
	if pointer.dot.has_meta("mono_dot_material"):
		pointer.dot.get_meta("mono_dot_material").set_shader_parameter("dot_color", pointer.material.albedo_color)

## Menus whose captures can follow single nodes (the library) repaint only the planes a highlight
## or caption change touched; [_repaint_batch], while an Array, gathers them for one repaint.
var partial_repaints := false
var _repaint_batch: Variant = null
func _repainted(nodes: Array) -> void:
	if _repaint_batch is Array: _repaint_batch.append_array(nodes)
	elif partial_repaints: composition_nodes_changed.emit(nodes)
	else: composition_changed.emit()

func _update_highlights() -> void:
	var changed: Array[Node] = []
	# Runs for each hand every frame while a menu is open: build the hovered set once.
	var hovered_targets: Array = highlighted_targets()
	for button in _buttons:
		var hovered: bool = button.enabled and hovered_targets.has(button.target)
		for mark: Node3D in button.get("hover_marks", []):
			if mark.visible != hovered: mark.visible = hovered; changed.append(mark)
		if button.has("select_arrow"):
			var ink: Color = (ACCENT if hovered and button.has("hover_labels") else button.foreground) if button.enabled else MUTED
			if button.select_arrow.material_override.albedo_color != ink:
				button.select_arrow.material_override.albedo_color = ink; changed.append(button.select_arrow)
		if button.has("select_surface"):
			var fill: Color = TILE
			if hovered: fill = UiTheme.eye_hover(TILE, UiTheme.color("hover")) if _eyes_only(button.target) else UiTheme.color("hover")
			if not button.enabled: fill = UiTheme.color("disabled")
			if button.select_surface.material_override.get_shader_parameter("surface_color") != fill:
				button.select_surface.material_override.set_shader_parameter("surface_color", fill); changed.append(button.select_surface)
		if button.has("hover_labels"):
			var ink: Color = ACCENT if hovered else button.foreground
			if not button.enabled: ink = button.get("disabled_ink", MUTED)
			for caption: Label3D in button.hover_labels:
				if caption.modulate != ink: caption.modulate = ink; changed.append(caption)
			continue
		var color: Color = button.base_color
		# Callers may change an initially primary button into a selected/quiet tile.
		# Classify its final surface exactly as before; palette accents stay distinct.
		var primary: bool = button.base_color == ACCENT
		if not button.enabled: color = UiTheme.color("primary_disabled") if button.get("hover_disabled", false) and primary else Color(UiTheme.color("disabled"), button.base_color.a)
		elif hovered: color = _hover_fill(button, button.get("hover_color", UiTheme.color("primary_hover") if primary else UiTheme.color("hover")))
		color = _surface_color(button, color)
		var filled: bool = button.node.material_override.get_shader_parameter("surface_color") != color
		if filled:
			button.node.material_override.set_shader_parameter("surface_color", color)
			changed.append(button.node)
		if hovered or button.get("lit_inks", false): _light_inks(button, color, hovered, filled, changed)
	_update_tooltip()
	if not changed.is_empty(): _repainted(changed)

## Quiet and coloured inks standing straight on a hovered button turn towards the text just as far as
## the hover fill asks, and back once the ray leaves. What has a plate of its own is left alone, and so is
## an ink its owner writes on every pass (own_ink): that one asks _ink_over.
func _light_inks(button: Dictionary, fill: Color, hovered: bool, filled: bool, changed: Array[Node]) -> void:
	for child: Node in button.node.get_children():
		if child.has_meta("own_ink"): continue
		var words := child is Label3D
		if not words and not (child is MeshInstance3D and child.mesh is QuadMesh and child.mesh.size.x < 0.11 and child.material_override is StandardMaterial3D and child.material_override.albedo_texture != null): continue
		var ink: Color = child.modulate if words else child.material_override.albedo_color
		var kept: Array = child.get_meta("rest_ink", [])
		if not kept.is_empty() and ink != kept[1]: kept = [] # Its owner has repainted it meanwhile.
		elif hovered and not filled: continue
		var rest: Color = ink if kept.is_empty() else kept[0]
		var next := rest
		if hovered and not _on_own_plate(child, button.node): next = UiTheme.ink_on(rest, fill, 4.5 if words else 3.0)
		if next != rest: child.set_meta("rest_ink", [rest, next])
		elif child.has_meta("rest_ink"): child.remove_meta("rest_ink")
		if next == ink: continue
		if words: child.modulate = next
		else: child.material_override.albedo_color = next
		changed.append(child)
	button["lit_inks"] = hovered

static func _on_own_plate(ink: Node3D, face: Node3D) -> bool:
	for plate in face.get_children():
		if plate == ink or not plate is MeshInstance3D or not plate.visible or not plate.mesh is QuadMesh: continue
		var material: Material = plate.material_override
		if material is StandardMaterial3D and material.albedo_texture != null: continue
		if material is ShaderMaterial and material.get_shader_parameter("surface_color") is Color and material.get_shader_parameter("surface_color").a <= 0.0: continue
		var away: Vector3 = ink.position - plate.position
		if absf(away.x) < plate.mesh.size.x * 0.5 and absf(away.y) < plate.mesh.size.y * 0.5: return true
	return false

## [ink] of an icon on [button], as it reads on the button's fill of the moment.
func _ink_over(button: Dictionary, ink: Color) -> Color:
	if not button.enabled or not highlighted_targets().has(button.target): return ink
	return UiTheme.ink_on(ink, button.node.material_override.get_shader_parameter("surface_color"), 3.0)

## Menus with state-driven surfaces (current section, active toggles) decide them here, inside the
## single highlight write: a colour reapplied after this pass would differ from it on every pass and
## repaint the menu layers each frame.
func _surface_color(_button: Dictionary, color: Color) -> Color:
	return color

func _update_tooltip() -> void:
	var shown := {}
	var tip := ""
	# Cheap checks first: only a hovered button's tip is translated (same result, far less work).
	# A hand holding its trigger, or a pinch, is using the control under it, not reading about it.
	var hovered_targets: Array = []
	var now := Time.get_ticks_msec()
	for hand in _hover:
		if _hover[hand] == NONE:
			_tip_dwell.erase(hand)
			continue
		if press_held.is_valid() and press_held.call(hand): continue
		if bool(head_pointers.get(hand, false)):
			if _tip_covers.get(hand, false): _tip_dwell.erase(hand); continue
			var dwell: Dictionary = _tip_dwell.get(hand, {})
			if dwell.get("target") != _hover[hand]:
				dwell = {"target": _hover[hand], "since": now}; _tip_dwell[hand] = dwell
			# The tip already up for this button stays; a new one waits for the eyes to settle.
			var showing: bool = is_instance_valid(_tooltip) and _tooltip.visible and _tooltip_owner.get("target") == _hover[hand]
			if not showing and now - int(dwell.since) < TOOLTIP_GAZE_DWELL_MS: continue
		else: _tip_dwell.erase(hand)
		hovered_targets.append(_hover[hand])
	# Idle hands need no search through the decoration cards. A gaze tip
	# can still be crossing the gap between its button and its text.
	if hovered_targets.is_empty() and _tooltip_owner.is_empty(): return
	for button in _buttons if not hovered_targets.is_empty() else []:
		if not hovered_targets.has(button.target) or not (button.enabled or button.get("hover_disabled", false)): continue
		if not button.node.is_visible_in_tree() or button.get("tip_muted", false): continue
		var candidate := tooltip_text(_tips.get(button.target))
		if not candidate.is_empty():
			shown = button
			tip = candidate
			break
	if shown.is_empty():
		if not _tooltip_gaze_grace(now): _hide_tooltip()
		return
	_tooltip_owner = shown
	for hand in _hover:
		if _hover[hand] == shown.target and bool(head_pointers.get(hand, false)) and hovered_targets.has(shown.target):
			_tooltip_gaze_ms = now
	if not _tooltip:
		_tooltip = _quad(Vector2(0.2, 0.05), Vector3.ZERO, UiTheme.color("tooltip"), 40)
		_tooltip.set_meta("menu_tooltip", true)
		add_child(_tooltip)
		var text := _label("", Vector3(0, 0, 0.002), TEXT_BODY, _tooltip)
		text.render_priority = 41
	var label: Label3D = _tooltip.get_child(0)
	var changed := not _tooltip.visible or label.text != tip
	if changed: _set_plate_text(_tooltip, tip)
	var size: Vector2 = _tooltip.mesh.size
	var rect: Rect2 = shown.rect
	# List tiles move with their scrolling parent; use their actual menu-space centre.
	var surface: Node3D = self
	var parent: Node = shown.node.get_parent()
	while parent != self and parent is Node3D:
		if parent.has_meta("menu_surface_bounds"): surface = parent; break
		parent = parent.get_parent()
	if _tooltip.get_parent() != surface: _tooltip.reparent(surface, false)
	_tooltip.basis = Basis.IDENTITY
	var centre := surface.to_local(shown.node.global_position)
	var bounds: Rect2 = surface.get_meta("menu_surface_bounds") if surface != self else Rect2(Vector2(_backdrop.position.x, _backdrop.position.y) - _backdrop.mesh.size / 2, _backdrop.mesh.size)
	var x := clampf(centre.x, bounds.position.x + size.x * 0.5, bounds.end.x - size.x * 0.5) if bounds.size.x >= size.x else bounds.get_center().x
	_tooltip.position = Vector3(x, centre.y + (-1 if shown.get("tip_below", false) else 1) * (rect.size.y * 0.5 + size.y * 0.5 + 0.017), 0.012)
	_tooltip.visible = true
	if changed: composition_layout_changed.emit()

## A caption plate (hover tips, invitations) sized to its wrapped text.
func _set_plate_text(plate: MeshInstance3D, tip: String, compact := false) -> void:
	var label: Label3D = plate.get_child(0)
	label.text = tip; label.font = ui_font()
	var size := TEXT_AUX if compact else TEXT_BODY
	set_label_size(label, size)
	var width := minf(text_width(tip, size) + 0.006, 0.86)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.width = width / label.pixel_size
	var measured := ui_font().get_multiline_string_size(tip, HORIZONTAL_ALIGNMENT_CENTER, label.width, label.font_size, -1, TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE)
	plate.mesh.size = Vector2(width + (0.016 if compact else 0.04), maxf(0.046, measured.y * label.pixel_size + 0.02))
	plate.material_override.set_shader_parameter("surface_size", plate.mesh.size)

## A sample points out the effect above the control. Leave the button face entirely to gaze and ray feedback.
const INVITE_GAP := 0.008
const INVITE_ARROW := Vector2(0.020, 0.011)
var _invited: Array[Dictionary] = []

func _invite(button: Dictionary, caption: String) -> void:
	# Below the popups' priority: it stays, so it belongs to the menu's own layer instead of costing one more.
	var plate := _quad(Vector2(0.2, 0.05), Vector3(0, 0, 0.01), UiTheme.color("tooltip"), 16)
	_label(caption, Vector3(0, 0, 0.002), TEXT_BODY, plate).render_priority = 17
	button.node.add_child(plate)
	var arrow := _icon("invite_pointer", Vector3(0, 0, 0.002), INVITE_ARROW.x, UiTheme.ink_on(ACCENT, PANEL, 3.0), plate)
	arrow.mesh.size = INVITE_ARROW
	arrow.material_override.render_priority = 17
	arrow.material_override.texture_repeat = false
	# Its name already stands there.
	button["tip_muted"] = true
	button["invite_plate"] = plate
	button["invite_arrow"] = arrow
	_invited.append(button)

func inviting() -> bool:
	return not _invited.is_empty()

## Plates of neighbouring controls share one row: each stands over its own control as far as the others, the
## menu's edges and the buttons in that row allow. A plate that stays must not cover something to press.
func _spread_invites() -> void:
	if _invited.is_empty(): return
	var row := _invited.duplicate()
	row.sort_custom(func(a, b): return a.node.position.x < b.node.position.x)
	var total := -INVITE_GAP
	var middle := 0.0
	var overlapping := false
	for i in row.size():
		# Use the smaller caption size for a pair, keeping both arrows clear of the watch button.
		var tag: MeshInstance3D = row[i].invite_plate
		_set_plate_text(tag, tag.get_child(0).text, row.size() > 1)
		tag.position.y = (row[i].rect.size.y + tag.mesh.size.y) * 0.5 + 0.017
		row[i].invite_arrow.position.y = -(tag.mesh.size.y + INVITE_ARROW.y) * 0.5
		var width: float = tag.mesh.size.x
		total += width + INVITE_GAP
		middle += row[i].node.position.x / row.size()
		if i > 0 and row[i].node.position.x - row[i - 1].node.position.x < (width + row[i - 1].invite_plate.mesh.size.x) * 0.5 + INVITE_GAP: overlapping = true
	var centres: Array[float] = []
	var x := middle - total * 0.5
	for button in row:
		var width: float = button.invite_plate.mesh.size.x
		centres.append(x + width * 0.5 if overlapping else button.node.position.x)
		x += width + INVITE_GAP
	var left: float = _backdrop.position.x - _backdrop.mesh.size.x * 0.5
	var right: float = left + _backdrop.mesh.size.x
	var plate: MeshInstance3D = row[0].invite_plate
	var y: float = row[0].node.position.y + plate.position.y
	for button in _buttons:
		if button.has("invite_plate") or button.node.get_parent() != self or not button.node.visible: continue
		var at: Vector2 = button.rect.get_center()
		var half: Vector2 = button.rect.size * 0.5
		if absf(at.y - y) >= half.y + plate.mesh.size.y * 0.5: continue
		if at.x > row.back().node.position.x: right = minf(right, at.x - half.x - 0.004)
		elif at.x < row.front().node.position.x: left = maxf(left, at.x + half.x + 0.004)
	var shift := minf(0.0, right - (centres.back() + row.back().invite_plate.mesh.size.x * 0.5))
	if shift == 0.0: shift = maxf(0.0, left - (centres.front() - row.front().invite_plate.mesh.size.x * 0.5))
	for i in row.size():
		row[i].invite_plate.position.x = centres[i] + shift - row[i].node.position.x
		row[i].invite_arrow.position.x = -row[i].invite_plate.position.x

## Dynamic filenames and optional metadata can bypass _round/_glyph's empty-string guard.
## Decide in the shared renderer so no menu can draw an empty background or stale caption.
static func tooltip_text(value: Variant) -> String:
	if not value is String and not value is StringName: return ""
	var text := str(value).replace("\u200b", "").replace("\ufeff", "").strip_edges()
	if text.replace("\u00a0", " ").replace("\u3000", " ").strip_edges().is_empty(): return ""
	return text

## A tip a head ray just left stays a moment so the eyes can reach it; a held trigger still hides it.
func _tooltip_gaze_grace(now: int) -> bool:
	if _tooltip_gaze_ms < 0 or now - _tooltip_gaze_ms >= TOOLTIP_GAZE_GRACE_MS: return false
	if not is_instance_valid(_tooltip) or not _tooltip.visible or _tooltip_owner.is_empty(): return false
	var node: Variant = _tooltip_owner.get("node")
	if not is_instance_valid(node) or not (node as Node3D).is_visible_in_tree(): return false
	for hand in head_pointers:
		if head_pointers[hand] and press_held.is_valid() and press_held.call(hand): return false
	return true

func _hide_tooltip() -> void:
	_tooltip_owner = {}
	_tooltip_gaze_ms = -1
	if _tooltip:
		var changed := _tooltip.visible
		_tooltip.visible = false
		(_tooltip.get_child(0) as Label3D).text = ""
		# Visibility changes the set of planes competing for the fixed HD slots.
		# Repaint alone leaves an overflow plane in the eye buffer after this tip hides.
		if changed: composition_layout_changed.emit()

func _fit_title(title: String, suffix: String, width: float = 1.32, font_size: int = 26) -> String:
	var key := str([ui_font().get_instance_id(), I18n.language, title, suffix, width, font_size])
	if _title_cache.has(key): return _title_cache[key]
	var fits := func(text: String) -> bool:
		return text_width(text, font_size) <= width
	if title.is_empty() or fits.call(title + suffix):
		return _cache_title(key, title + suffix)
	# Longest prefix that fits with the ellipsis, by bisection: every measure shapes the text.
	var low := 0
	var high := title.length() - 1
	while low < high:
		var middle := (low + high + 1) / 2
		if fits.call(title.left(middle) + "…" + suffix):
			low = middle
		else:
			high = middle - 1
	return _cache_title(key, title.left(low) + "…" + suffix)

static func _cache_title(key: String, text: String) -> String:
	_title_cache[key] = text
	while _title_cache.size() > 256: _title_cache.erase(_title_cache.keys()[0])
	return text

func text_snapshot() -> String:
	var lines := PackedStringArray()
	for label in _labels:
		lines.append(label.text)
	for button in _buttons:
		for child in button.node.get_children():
			if child is Label3D: lines.append(child.text)
	return "\n".join(lines)
