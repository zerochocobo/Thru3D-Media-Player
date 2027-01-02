extends "res://scripts/floating_window.gd"
## Independent browser chrome. Reuses RayMenu hit testing and InterfaceMove placement math.
const Move := preload("res://scripts/interface_move.gd")
const Surface := preload("res://scripts/web_browser_surface.gd")
const Focus := preload("res://scripts/web_browser_focus.gd")
const Bend := preload("res://scripts/web_browser_bend.gd")
const DepthBackend := preload("res://scripts/depth_backend.gd")
const DepthModel := preload("res://scripts/depth_model.gd")
const DepthMotion := preload("res://scripts/depth_motion.gd")
const DepthEyes := preload("res://scripts/depth_eyes.gd")
const RECT := Rect2(-0.59, -0.48, 1.44, 0.90)
const HEADER := Rect2(-0.60, 0.42, 1.46, 0.416)
const TOOL_SIZE := Vector2(0.12, 0.12)
const PLAY_Y := 0.50
const NAV_Y := 0.632
const TABS_Y := 0.764
const ROW_PITCH := 0.132
var toolbar_shown := true
var _page_beta_signature := ""
var _fullscreen_context := Vector2i(-1, -1)
var _fullscreen_active := false
var _fullscreen_restore: Variant = null
## Gecko lays out DOM fullscreen at its fixed screen size (1440x900 CSS), whatever
## the window's shape; the viewport follows it meanwhile, or the page shows a blank
## side and loses an edge.
var web_fullscreen := false
## Focus video: the pending request to the page's frames ({request, context, at}).
var _video_locate := {}
var _video_missing_until := 0
const VIDEO_LOCATE_MS := 800
const VIDEO_MISSING_MS := 2500
const MOVE := 986030
const WEB := 986020
const RESIZE := 986031
const RESIZE_RIGHT := 986032
const RESIZE_BOTTOM := 986033
const PROJECTION_RESIZE := 986043
const Corners := preload("res://scripts/projection_corners.gd")
var projection_scale := 1.0
var _corners := Corners.new()
var _corner_hand := ""
const SELECT := 986019
const MIN_PAGE := Vector2(1.44, 1.44 / Surface.MAX_RATIO)
const MAX_PAGE := Vector2(2.88, MIN_PAGE.x / Surface.MIN_RATIO)
const MIN_DISPLAY := RECT.size * 0.6
# A floating window: about 46° wide at the 8 m distance limit. Push it away for a larger view.
const MAX_DISPLAY := Vector2(6.75, 6.75)
const GRIP_ZOOM_RATE := 0.5 # natural-log scale per second at full deflection (≈1.6×)
# Grip targets hug the frame: wide enough to aim at, without pushing the footer away from the page.
const RESIZE_OFFSET := Vector2(0.05, 0.05)
const RESIZE_EDGE_SIZE := Vector2(0.08, 0.26)
const RESIZE_CORNER_SIZE := Vector2(0.11, 0.11)
## How far the visible grip marks sit outside the page edge.
const RESIZE_MARK_GAP := 0.025
var page_size := RECT.size
# The other orientation's local page width, height and uniform scale for this window.
var _alternate_layout := Vector3.ZERO
var selecting := false
## Pick mode: a page drag selects text and a click opens the menu for the picture, video or link under it.
var picking := false
var depth := preload("res://scripts/web_browser_depth.gd").new()
var depth_settings := false
const DEPTH_GROUP := 986040
const GENERAL_TAB := 986041
const MATTE_TAB := 986042
var settings_tab := GENERAL_TAB
var picture_settings := false
var depth_choices := preload("res://scripts/choice_fields.gd").new(self)
var SELECTED: Color:
	get: return UiTheme.color("selected")
var selection := Rect2()
var _selection_context := Vector2i.ZERO
var _feedback: Node3D
var _press_uv := Vector2.ZERO
var _press_until := 0
var _progress: MeshInstance3D
var _progress_value := 0.0
var _was_loading := false
var _progress_until := 0
var _feedback_page := -1
var _feedback_error := ""
var CENTRE: Vector3:
	get: return Vector3(0.13 + (page_size.x - RECT.size.x) / 2, -(page_size.y - RECT.size.y) / 2, 0)
var controller: WeakRef
var window_id := 1
var mode := "floating"
var surface: Node3D
var effect_controls: Node3D
var drag := {}
var title_move := Move.new()
var placed := false
var _save_at := 0
var _last_pose := Transform3D.IDENTITY
var _screen_attached := false
var _floating_pose := Transform3D.IDENTITY
# Cinema mode: the page fills the far screen while its controls float near the viewer,
# placed once like the cinema playback bar and left in place as the head turns.
const CinemaMenuLayout := preload("res://scripts/environments/cinema_menu_layout.gd")
const CINEMA_IDLE_MS := 3000
enum CinemaView { PAGE, VIDEO, FULLSCREEN }
var _cinema_hide_at := 0
var _cinema_view := CinemaView.PAGE
## Remember the floating toolbar only while projecting, even across a recenter.
var _floating_toolbar: Variant = null
## Main owns the grip drag. InterfaceMove.cancel() clears this same dictionary.
var grip_capture := {}
var _near_pose: Variant = null
var _near_applied: Variant = null
## Recentering puts the controls back in front once; entering the screen otherwise reuses the remembered place.
var _near_default := false
var _near_save_at := 0
## Some runtimes already draw menus above the scene before entering a hall.
var _overlay_before: Variant = null
var browser: RefCounted:
	get: return controller.get_ref()

func configure(owner: RefCounted, id: int) -> void:
	controller = weakref(owner); window_id = id
	set_meta("menu_browser_layer", true)
	ray_max_distance = 100.0
func composition_root() -> Node3D: return self

func window_follow_allowed() -> bool:
	return browser != null and browser.active() and not on_screen() and super()

func window_follow_applied() -> void:
	_last_pose = global_transform # Head motion is not a user layout edit.

func relocate_view(delta: Transform3D) -> void:
	end_drag()
	global_transform = delta * global_transform
	_last_pose = delta * _last_pose
	# Cinema controls and the saved floating page both belong to the old view frame.
	# The far page itself remains anchored to the cinema's physical screen.
	if _screen_attached: _floating_pose = delta * _floating_pose
	if _near_pose != null: _near_pose = delta * _near_pose
	if _near_applied != null: _near_applied = delta * _near_applied
	if visible: refresh()
func _ready() -> void:
	super()
	depth.load_preferences()
	depth_choices.changed.connect(_depth_changed)
	depth_choices.previewed.connect(_depth_preview)
	surface = Surface.new()
	surface.configure(self, browser.menu.platform, window_id)
	get_tree().root.add_child(surface)
	effect_controls = preload("res://scripts/web_browser_effect_controls.gd").new()
	effect_controls.configure(self); add_child(effect_controls)
	effect_controls.composition_changed.connect(func(): composition_changed.emit())
	effect_controls.composition_layout_changed.connect(func(): composition_layout_changed.emit())
func page_input_blocked() -> bool: return depth.matte and not selecting
func chrome_hidden() -> bool: return not toolbar_shown or (page_input_blocked() and not on_screen())

func cinema_toolbar_required() -> bool:
	# The start page, history and tab list live on the near panel itself.
	return browser.start_page.active(window_id) or browser.overlay_open(window_id) \
		or (browser.focused_window == window_id and browser.menu.system_text_input.active("web_browser"))

func touch_cinema_toolbar(now: int) -> void:
	_cinema_hide_at = now + CINEMA_IDLE_MS

func _open_cinema_toolbar() -> void:
	toolbar_shown = true
	_cinema_view = CinemaView.PAGE
	touch_cinema_toolbar(Time.get_ticks_msec())

func _cinema_busy() -> bool:
	return not drag.is_empty() or not grip_capture.is_empty() or not depth_choices.capture.is_empty() \
		or depth_settings or picture_settings or selecting or picking or browser.keyboard_visible(window_id) \
		or browser.prompts.logins_window == window_id or browser.dialog_open(window_id) \
		or (browser.handoff and browser.owns_handoff(self, browser.handoff_context)) \
		or (effect_controls and (effect_controls.has_pointer_capture() or effect_controls.strength_open))

## Only change the three near rows. The floating window's hide command can start
## 3D, cancel input and close another window's tabs or history.
func _sync_cinema_toolbar(now: int) -> void:
	var view := CinemaView.PAGE
	if web_fullscreen: view = CinemaView.FULLSCREEN
	elif is_video_focused(): view = CinemaView.VIDEO
	if cinema_toolbar_required():
		toolbar_shown = true
		touch_cinema_toolbar(now)
	elif toolbar_shown:
		if _cinema_busy():
			touch_cinema_toolbar(now)
		elif now >= _cinema_hide_at or (view != CinemaView.PAGE and view != _cinema_view):
			toolbar_shown = false
	# Only collapse on entry. The user can reopen the toolbar while still watching.
	_cinema_view = view

func sync_page_beta_visibility() -> void:
	if not browser or not browser.active(): return
	var current: Dictionary = browser.window_state(window_id)
	var tab := int(current.get("tab_id", 0))
	var navigation := int(current.get("navigation", 0))
	if tab <= 0: return
	var hidden := chrome_hidden() or is_focused() or selecting or locating_video()
	var signature := str([tab, navigation, hidden])
	if signature == _page_beta_signature: return
	_page_beta_signature = signature
	browser.menu.platform.web_browser_command(JSON.stringify({"action": "page_beta_visibility", "window": window_id,
		"tab": tab, "navigation": navigation, "hidden": hidden}))

func set_toolbar_shown(shown: bool) -> void:
	if on_screen():
		if not shown and cinema_toolbar_required(): return
		if shown: touch_cinema_toolbar(Time.get_ticks_msec())
	if toolbar_shown == shown: return
	toolbar_shown = shown; depth_settings = false; picture_settings = false; depth_choices.reset()
	if not shown and depth.auto_3d_hidden and not depth.enabled:
		depth.enabled = true; depth.error = ""; depth.state = "preparing"
		if depth.strength <= 0.0: depth.strength = depth.Strength.VIDEO_DEFAULT
	end_drag(); clear_pointer_visuals(); browser.tabs_open = false
	browser.history.reset()
	refresh(); effect_controls.sync()

func close_popups() -> void:
	depth_settings = false; picture_settings = false; depth_choices.reset()
	if selecting: toggle_focus()
	else: refresh()

func sync_fullscreen(current: Dictionary) -> void:
	var fullscreen_page: bool = current.get("fullscreen", false)
	if fullscreen_page != web_fullscreen:
		web_fullscreen = fullscreen_page; refresh()
	if on_screen(): return
	var context := Vector2i(int(current.get("tab_id", 0)), int(current.get("navigation", 0)))
	var fullscreen: bool = current.get("fullscreen", false)
	if context != _fullscreen_context or (not fullscreen and _fullscreen_active):
		if _fullscreen_restore != null: set_toolbar_shown(bool(_fullscreen_restore))
		_fullscreen_restore = null; _fullscreen_active = false; _fullscreen_context = context
	if fullscreen and not _fullscreen_active:
		_fullscreen_restore = toolbar_shown
		set_toolbar_shown(false)
	_fullscreen_active = fullscreen
func head() -> Transform3D:
	var provider: Callable = browser.menu.layout_head_provider
	var value: Variant = provider.call() if provider.is_valid() else null
	return value if value is Transform3D else Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
func show_window() -> void:
	if not visible and on_screen() and _floating_toolbar != null: _open_cinema_toolbar()
	visible = true
	# A hidden page keeps its world pose while the viewer turns, recenters or watches
	# a VR video. Reopen it where it can be seen instead of behind the viewer.
	if not placed or (not on_screen() and not offset_in_view(view_offset())):
		placed = true; recenter(true)
	refresh()
## Saved offsets are head-relative. Distance alone accepted pages behind the viewer,
## which then reopened out of sight on every launch.
static func offset_in_view(offset: Vector3) -> bool:
	if not offset.is_finite() or offset.length() < 0.6 or offset.length() > 8: return false
	return offset.z < -0.3 and absf(offset.x) <= -offset.z * 1.2 and absf(offset.y) <= -offset.z
func view_offset() -> Vector3:
	var pose := _floating_pose if _screen_attached else global_transform
	return Move.menu_head(head(), following_head()).affine_inverse() * (pose * CENTRE)
func recenter(load_saved: bool = false) -> void:
	_screen_attached = false; _near_pose = null; _near_applied = null; _near_default = not load_saved
	var frame := Move.menu_head(head(), following_head())
	var offset: Vector3 = browser.default_window_offset(window_id)
	var factor := 1.0
	if load_saved and OS.get_name() == "Android":
		var config := ConfigFile.new()
		if config.load("user://browser_windows.cfg") == OK:
			var section := layout_section()
			# Migrate the old layouts once; peers retain one placement regardless of count.
			if not config.has_section(section): section = ("pair_" if browser.paired_layout else "single_") + str(window_id)
			if not config.has_section(section): section = str(window_id)
			var saved: Variant = config.get_value(section, "offset", offset)
			if saved is Vector3 and offset_in_view(saved): offset = saved
			factor = _load_page_layout(config, section)
			mode = str(config.get_value(section, "mode", mode))
			if mode not in ["floating", "cinema"]: mode = "floating"
	var centre := frame * offset
	global_transform = Transform3D(Move.face_viewer(centre, head(), following_head()).scaled(Vector3.ONE * factor), centre)
	global_position -= global_basis * CENTRE
	_sync_presentation()
	_save_at = Time.get_ticks_msec() + 700
func layout_section() -> String:
	return "window_" + str(window_id)
func _load_page_layout(config: ConfigFile, section: String) -> float:
	var projection := float(config.get_value(section, "projection_scale", 1.0))
	projection_scale = clampf(projection, Corners.MIN_SCALE, 1.0) if is_finite(projection) else 1.0
	var dimensions: Variant = config.get_value(section, "page_size", RECT.size)
	page_size = clamp_page_size(dimensions) if dimensions is Vector2 and dimensions.is_finite() else RECT.size
	var other: Variant = config.get_value(section, "alternate_layout", Vector3.ZERO)
	_alternate_layout = other if other is Vector3 and other.is_finite() and other.x > 0 and other.y > 0 and other.z > 0 else Vector3.ZERO
	var saved_scale := float(config.get_value(section, "scale", 1.0))
	return clampf(saved_scale, minimum_scale(), maximum_scale()) if is_finite(saved_scale) else 1.0
func _store_page_layout(config: ConfigFile, factor: float) -> void:
	config.set_value(layout_section(), "projection_scale", projection_scale)
	config.set_value(layout_section(), "scale", factor)
	config.set_value(layout_section(), "page_size", page_size)
	config.set_value(layout_section(), "alternate_layout", _alternate_layout)
func save_layout() -> void:
	if not placed or OS.get_name() != "Android": return
	# Keep the last usable placement rather than one the next launch would discard.
	var offset := view_offset()
	if not offset_in_view(offset): return
	var config := ConfigFile.new(); config.load("user://browser_windows.cfg")
	var pose := _floating_pose if _screen_attached else global_transform
	config.set_value(layout_section(), "offset", offset)
	_store_page_layout(config, pose.basis.get_scale().x)
	config.set_value(layout_section(), "mode", mode)
	config.save("user://browser_windows.cfg")
func cinema() -> Dictionary:
	return browser.cinema_provider.call() if browser.cinema_provider.is_valid() else {}
func on_screen() -> bool: return mode == "cinema" and not cinema().is_empty()
func move_centre() -> Vector3:
	return Vector3(0.13, 0.04 if browser.overlay_open(window_id) else 0.158 if browser.start_page.active(window_id) else HEADER.get_center().y, 0) if on_screen() else CENTRE
func move_target(key: String) -> Dictionary:
	return {"node": self, "kind": "detail", "key": key, "pose": global_transform, "upright_facing": true, "face_center": move_centre()}
func set_mode(value: String) -> void:
	end_drag(); clear_pointer_visuals()
	mode = value
	_sync_presentation()
func page_rect() -> Rect2:
	return Rect2(Vector2(RECT.position.x, RECT.end.y - page_size.y), page_size)
static func clamp_page_size(value: Vector2, edge: int = RESIZE) -> Vector2:
	var dimensions := value.clamp(MIN_PAGE, MAX_PAGE)
	# Stop the dragged edge at the shared portrait/landscape viewport bounds.
	# Keep the other axis fixed, and apply the same bound when restoring old layouts.
	if edge == RESIZE_RIGHT:
		dimensions.x = clampf(dimensions.x, dimensions.y * Surface.MIN_RATIO, dimensions.y * Surface.MAX_RATIO)
	else:
		dimensions.y = clampf(dimensions.y, dimensions.x / Surface.MAX_RATIO, dimensions.x / Surface.MIN_RATIO)
	return dimensions

func minimum_scale() -> float:
	# Keep both the page and its controls usable at the smallest physical size.
	return maxf(0.6, maxf(MIN_DISPLAY.x / page_size.x, MIN_DISPLAY.y / page_size.y))

func maximum_scale() -> float:
	return minf(MAX_DISPLAY.x / page_size.x, MAX_DISPLAY.y / page_size.y)

func can_switch_orientation() -> bool:
	return not on_screen() and not web_fullscreen and not selecting and not is_focused() and not locating_video() \
		and not browser.start_page.active(window_id)

func _current_layout() -> Vector3:
	return Vector3(page_size.x, page_size.y, global_basis.get_scale().x)

func switch_orientation() -> void:
	if not can_switch_orientation() or has_pointer_capture(): return
	var centre := to_global(CENTRE)
	var previous := _current_layout()
	var target := clamp_page_size(Vector2(_alternate_layout.x, _alternate_layout.y))
	var factor := _alternate_layout.z
	if factor <= 0.0 or (target.x < target.y) == (page_size.x < page_size.y):
		# First switch: transpose the visible rectangle. The toolbar requires a minimum
		# local width, so compensate with uniform scale instead of stretching the page.
		target = Vector2(page_size.y, page_size.x)
		if is_equal_approx(target.x, target.y): target = RECT.size if page_size.x < page_size.y else Vector2(RECT.size.y, RECT.size.x)
		var fit := clampf(1.0, MIN_PAGE.x / target.x, minf(MAX_PAGE.x / target.x, MAX_PAGE.y / target.y))
		target *= fit
		factor = previous.z / fit
	_alternate_layout = previous
	page_size = target
	_place_about_centre(clampf(factor, minimum_scale(), maximum_scale()), global_basis, centre)
	clear_pointer_visuals()
	refresh()
	save_layout()

static func _resize_scale_delta(change: Vector2, size: Vector2) -> float:
	var handle := size + RESIZE_OFFSET + Vector2.ONE * 0.01
	return change.dot(handle) / handle.length_squared()

static func _layout_resize_fraction(size: Vector2, change: Vector2) -> float:
	# Intersect the drag with the shared portrait/landscape bounds. Stop at the
	# first boundary, including aspect limits, before consuming the rest as zoom.
	var fraction := 1.0
	for bound in [Vector3(1, 0, MAX_PAGE.x), Vector3(-1, 0, -MIN_PAGE.x),
		Vector3(0, 1, MAX_PAGE.y), Vector3(0, -1, -MIN_PAGE.y),
		Vector3(1, -Surface.MAX_RATIO, 0), Vector3(-1, Surface.MIN_RATIO, 0)]:
		var normal := Vector2(bound.x, bound.y)
		var step := normal.dot(change)
		if step > 0.000001:
			fraction = minf(fraction, maxf(0.0, (bound.z - normal.dot(size)) / step))
	return fraction

func resize_by(change: Vector2, edge: int, reference_scale: float = -1.0) -> void:
	if on_screen() or not change.is_finite(): return
	if sideways():
		# The right grip now changes the source height. Keep the displayed top left fixed.
		var before := display_rect()
		var anchor := to_global(Vector3(before.position.x, before.end.y, 0))
		var source_edge := RESIZE_BOTTOM if edge == RESIZE_RIGHT else RESIZE_RIGHT if edge == RESIZE_BOTTOM else edge
		_resize_source(Vector2(change.y, change.x), source_edge, reference_scale)
		var after := display_rect()
		global_position += anchor - to_global(Vector3(after.position.x, after.end.y, 0))
		return
	_resize_source(change, edge, reference_scale)

func _resize_source(change: Vector2, edge: int, reference_scale: float) -> void:
	if edge in [RESIZE_RIGHT, RESIZE_BOTTOM]:
		_reshape_edge(change, edge, reference_scale)
		return
	var pose := global_transform
	var factor := pose.basis.get_scale().x
	# Corner drags keep a scaled window's viewport across releases and restores.
	# Only crossing back through 1:1 resumes independent width/height changes.
	if not is_equal_approx(factor, 1.0):
		var step := _resize_scale_delta(change, page_size)
		if (factor < 1.0 and factor + step >= 1.0) or (factor > 1.0 and factor + step <= 1.0):
			change *= 1.0 - (1.0 - factor) / step
			factor = 1.0
		else:
			factor += step
			change = Vector2.ZERO
	if not change.is_zero_approx():
		var fraction := _layout_resize_fraction(page_size, change)
		page_size += change * fraction
		factor += _resize_scale_delta(change * (1.0 - fraction), page_size)
	factor = clampf(factor, minimum_scale(), maximum_scale())
	# Preserve the top-left page anchor through layout/zoom transitions.
	var anchor := Vector3(RECT.position.x, RECT.end.y, 0)
	var basis := pose.basis.orthonormalized().scaled(Vector3.ONE * factor)
	global_transform = Transform3D(basis, pose * anchor - basis * anchor)

func _reshape_edge(change: Vector2, edge: int, reference_scale: float) -> void:
	var pose := global_transform
	var factor := pose.basis.get_scale().x
	var dimensions := page_size * factor
	# Edge handles change shape at any zoom. Keep the opposite physical edge
	# fixed, including when the local layout has already reached its old cap.
	if edge == RESIZE_RIGHT:
		dimensions.x = clampf(dimensions.x + change.x,
			maxf(MIN_DISPLAY.x, dimensions.y * Surface.MIN_RATIO),
			minf(MAX_DISPLAY.x, dimensions.y * Surface.MAX_RATIO))
	else:
		dimensions.y = clampf(dimensions.y + change.y,
			maxf(MIN_DISPLAY.y, dimensions.x / Surface.MAX_RATIO),
			minf(MAX_DISPLAY.y, dimensions.x / Surface.MIN_RATIO))
	# Re-express the same physical rectangle using the existing saved layout
	# bounds. A fixed per-drag reference avoids accumulating chrome scale on
	# repeated pointer updates or reversing across a layout boundary.
	var lower := maxf(0.6, maxf(dimensions.x / MAX_PAGE.x, dimensions.y / MAX_PAGE.y))
	var upper := minf(dimensions.x / MIN_PAGE.x, dimensions.y / MIN_PAGE.y)
	factor = clampf(reference_scale if reference_scale > 0.0 else factor, lower, upper)
	page_size = dimensions / factor
	var anchor := Vector3(RECT.position.x, RECT.end.y, 0)
	var basis := pose.basis.orthonormalized().scaled(Vector3.ONE * factor)
	global_transform = Transform3D(basis, pose * anchor - basis * anchor)

## The remembered controls keep their place towards the screen, wherever the viewer happens to look.
func cinema_frame() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, float(cinema().get("yaw", 0.0))), head().origin)

func set_scene_overlay(enabled: bool) -> void:
	# RayMenu visits existing children. The footer also builds new controls independently,
	# and the page lives outside this window's tree for the lifetime of the native surface.
	if effect_controls: effect_controls.scene_overlay = enabled
	super(enabled)
	if surface: surface.set_scene_overlay(enabled)

func _sync_presentation() -> void:
	var in_hall := not cinema().is_empty()
	# The floating page shares its library's protection even in rooms without web projection.
	var over: bool = in_hall or browser.menu.scene_overlay
	if over and _overlay_before == null:
		_overlay_before = scene_overlay; set_scene_overlay(true)
	elif not over and _overlay_before != null:
		set_scene_overlay(bool(_overlay_before)); _overlay_before = null
	var projected := in_hall and mode == "cinema"
	if projected and _floating_toolbar == null:
		_floating_toolbar = toolbar_shown
		_open_cinema_toolbar()
	elif not projected and _floating_toolbar != null:
		if drag.get("kind") == PROJECTION_RESIZE: end_drag()
		_hide_corner()
		toolbar_shown = _floating_toolbar; _floating_toolbar = null
	if projected:
		if not _screen_attached: _floating_pose = global_transform; _screen_attached = true
		var anchor := move_centre()
		# A title or grip drag moved the bar: keep it where it was put.
		if _near_pose != null and _near_applied != null and not global_transform.is_equal_approx(_near_applied):
			_near_pose = Transform3D(global_basis, global_transform * anchor)
			browser.remember_cinema_bar(cinema_frame().affine_inverse() * _near_pose)
			_near_save_at = Time.get_ticks_msec() + 700
		if _near_pose == null:
			var saved: Variant = null if _near_default else browser.cinema_bar()
			_near_pose = cinema_frame() * saved if saved is Transform3D else CinemaMenuLayout.near_transport_pose(head())
			_near_default = false
		var near: Transform3D = _near_pose
		global_transform = Transform3D(near.basis, near.origin - near.basis * anchor)
		_near_applied = global_transform
	elif _screen_attached:
		global_transform = _floating_pose; _screen_attached = false; _near_pose = null; _near_applied = null
## Size the webpage is laid out at: the window's page, or the screen during fullscreen.
func render_size() -> Vector2:
	return RECT.size if web_fullscreen else page_size

func quarter_turns() -> int:
	if browser.page_turns.is_empty() or browser.start_page.active(window_id): return 0
	return browser.page_turns.get(focus_tab(), 0)

func sideways() -> bool:
	return quarter_turns() % 2 == 1

func page_shortcuts_available() -> bool:
	return visible and not browser.start_page.active(window_id) and not browser.overlay_open(window_id) \
		and not browser.dialog_open(window_id) and not browser.keyboard_visible(window_id) and not browser.handoff \
		and not (selecting or locating_video() or picking or depth_settings or picture_settings or page_input_blocked() or has_pointer_capture())

func turn_page(direction: int) -> void:
	var tab := focus_tab()
	var turns := posmod(quarter_turns() + direction, 4)
	if turns == 0: browser.page_turns.erase(tab)
	else: browser.page_turns[tab] = turns
	clear_pointer_visuals()
	refresh()
	effect_controls.sync()

func full_page_layout() -> Dictionary:
	if on_screen():
		var screen := cinema()
		var render := render_size()
		if sideways(): render = Vector2(render.y, render.x)
		var size := render * minf(float(screen.width) / render.x, float(screen.height) / render.y) * projection_scale
		var basis := Basis(Vector3.UP, float(screen.get("yaw", 0.0)))
		basis *= Basis(Vector3.RIGHT, float(screen.get("pitch", 0.0)))
		var pose := Transform3D(basis, Vector3(float(screen.position[0]), float(screen.position[1]), float(screen.position[2])) + basis.z * 0.06)
		return {"pose": pose, "size": size}
	return _floating_layout(page_rect())
func _floating_layout(bounds: Rect2) -> Dictionary:
	var pose := global_transform * Transform3D(Basis.IDENTITY, Vector3(bounds.get_center().x, bounds.get_center().y, 0.012))
	var size := bounds.size * Vector2(pose.basis.get_scale().x, pose.basis.get_scale().y)
	pose.basis = pose.basis.orthonormalized()
	return {"pose": pose, "size": size}
func focus_tab() -> int:
	return int(browser.window_state(window_id).get("tab_id", window_id))
## The region the viewer drew; focus_crop() is what is actually shown of it.
func focus_region() -> Rect2:
	# Fullscreen relays the page out, so a region drawn on the normal layout no longer applies.
	return Focus.FULL if web_fullscreen else browser.focus_regions.get(focus_tab(), Focus.FULL)
func focus_crop() -> Rect2:
	var region := focus_region()
	if on_screen():
		# The distant screen keeps the page's shape: fill it with surrounding page.
		var aspect := page_size.x / page_size.y
		return Focus.framed(region, page_size, aspect, aspect)
	return Focus.framed(region, page_size, Focus.MIN_ASPECT, Focus.MAX_ASPECT)
func is_focused() -> bool: return focus_region() != Focus.FULL
func is_video_focused() -> bool: return is_focused() and browser.video_regions.get(focus_tab()) == focus_region()
func locating_video() -> bool: return not _video_locate.is_empty()
## Picture quality mode works on whatever the window shows whenever it is on: many sites (Douyin) have no
## fullscreen to wait for. A window whose 2D quality thread failed shows its page as it is until the next attempt.
var picture_failed := false
func picture_enhanced() -> bool:
	return browser.picture_quality and not picture_failed
## WebBrowserPicture's values: the player's look over the focused region (the whole page when none), within
## the page (2D) or within focus_crop(), the part a 3D pair shows. Empty when there is nothing to enhance.
func picture_values(pair: bool) -> PackedFloat32Array:
	if not picture_enhanced(): return PackedFloat32Array()
	var values: PackedFloat32Array = browser.picture_look().duplicate()
	if values.is_empty(): return values
	var region := focus_region()
	if pair:
		var crop := focus_crop()
		region = Rect2((region.position - crop.position) / crop.size, region.size / crop.size)
	values.append_array([region.position.x, region.position.y, region.size.x, region.size.y])
	return values
func video_missing() -> bool: return Time.get_ticks_msec() < _video_missing_until
## Local rectangle of the visible page. A focused floating window takes the crop's
## shape at the page's area, hanging centred under the toolbar, so the frame wraps
## the picture instead of leaving margins. The viewport never reflows.
func display_rect() -> Rect2:
	var page := page_rect()
	if on_screen(): return page
	var size := Focus.area_size(page_size, render_size().aspect()) if web_fullscreen else Focus.focused_size(page_size, focus_crop())
	if sideways():
		var centre := Vector2(page.get_center().x, page.end.y - size.y / 2)
		size = Vector2(size.y, size.x)
		return Rect2(centre - size / 2, size)
	if size.is_equal_approx(page.size): return page
	return Rect2(Vector2(page.get_center().x - size.x / 2, page.end.y - size.y), size)
func source_point(uv: Vector2) -> Vector2:
	return Focus.map_point(uv, focus_crop())
# CSS pixels covered by one unit of page_point() UV, including focus zoom.
func page_css_scale() -> Vector2:
	return Vector2(Surface.logical_for(render_size())) * focus_crop().size
## The frame, grips and footer stay upright. The page layer, hit tile and source UVs
## share a rotated pose so the same pixels stay under the pointer without reflow.
func page_frame() -> Dictionary:
	if not on_screen(): return _floating_layout(display_rect())
	var layout := full_page_layout()
	var crop := focus_crop()
	if sideways(): crop.size = Vector2(crop.size.y, crop.size.x)
	layout.size = Focus.fitted(layout.size, Vector2(Surface.pixels_at(render_size(), browser.pixel_units)), crop)
	return layout

func _turned_layout(layout: Dictionary) -> Dictionary:
	var turns := quarter_turns()
	if turns % 2 == 1: layout.size = Vector2(layout.size.y, layout.size.x)
	if turns != 0: layout.pose.basis *= Basis(Vector3.FORWARD, turns * PI / 2.0)
	return layout

func page_layout() -> Dictionary:
	return _turned_layout(page_frame())
## The floating page's bend for a page of [size]: {} when flat, else {"mode", "radius"} in the units of
## [size]. Pages bend left/right only, on the compositor's cylinder layer: drawn in the eye buffer a
## bent page covered the menus (an up/down page hid the settings popup for good). Without that layer
## the page stays flat. The far cinema screen stays flat, and so does the page while a region is drawn.
func page_shape(size: Vector2) -> Dictionary:
	# Rolling the cylinder sideways would bend it vertically across the controls.
	if browser.curve <= 0.0 or on_screen() or selecting or sideways() or size.x <= 0.0 or size.y <= 0.0: return {}
	if Surface.Page.needed() or Surface.Layer.shape_kind("horizontal").is_empty(): return {}
	return {"mode": "horizontal", "radius": Bend.radius(size, browser.curve, "horizontal")}
## Puts a small flat control, drawn at its place beside the flat page, on the bent page's surface.
func _bend_node(node: Node3D) -> void:
	var shown := display_rect()
	var shape := page_shape(shown.size)
	if shape.is_empty(): return
	var centre := shown.get_center()
	var frame := Bend.frame(Vector2(node.position.x, node.position.y) - centre, shape.radius, shape.mode)
	node.transform = Transform3D(Basis.IDENTITY, Vector3(centre.x, centre.y, 0)) * frame * Transform3D(node.basis, Vector3(0, 0, node.position.z))
func toggle_focus() -> void:
	end_drag(); _video_locate = {}; _video_missing_until = 0
	if selecting: selecting = false
	elif is_focused() and not is_video_focused(): browser.focus_regions.erase(focus_tab())
	else:
		# From a focused video the free box is drawn on the whole page again.
		browser.focus_regions.erase(focus_tab())
		selecting = true; selection = Rect2()
		_selection_context = Vector2i(focus_tab(), int(browser.window_state(window_id).get("navigation", 0)))
	refresh()
	browser.effects_changed.emit()
## Focus video: every frame reports where its videos are; the reply is applied in sync_page_state().
func toggle_video_focus() -> void:
	end_drag(); selecting = false; _video_missing_until = 0
	if locating_video() or is_video_focused():
		if is_video_focused(): browser.focus_regions.erase(focus_tab())
		_video_locate = {}
	else:
		browser.video_locate_request += 1
		var navigation := int(browser.window_state(window_id).get("navigation", 0))
		_video_locate = {"request": browser.video_locate_request, "context": Vector2i(focus_tab(), navigation), "at": Time.get_ticks_msec()}
		browser._video_command("locate_video", {"window": window_id, "tab": focus_tab(), "navigation": navigation, "request": _video_locate.request})
	refresh()
	browser.effects_changed.emit()
func sync_page_state() -> void:
	var current: Dictionary = browser.window_state(window_id)
	var context := Vector2i(focus_tab(), int(current.get("navigation", 0)))
	if selecting and context != _selection_context:
		selecting = false; end_drag(); refresh()
	if _video_missing_until > 0 and not video_missing():
		_video_missing_until = 0; refresh(); browser.effects_changed.emit()
	if locating_video(): _sync_video_locate(current, context)
func _sync_video_locate(current: Dictionary, context: Vector2i) -> void:
	if context != _video_locate.context:
		_video_locate = {}; refresh(); browser.effects_changed.emit(); return
	var reply: Dictionary = current.get("video_locate", {})
	var frames: Array = reply.get("frames", []) if int(reply.get("request", 0)) == int(_video_locate.request) else []
	var waited := Time.get_ticks_msec() - int(_video_locate.at)
	if waited < VIDEO_LOCATE_MS and (frames.is_empty() or frames.size() < int(reply.get("ports", 0))): return
	_video_locate = {}
	var region := Focus.video_region(frames)
	if region.has_area():
		browser.focus_regions[context.x] = region; browser.video_regions[context.x] = region
	else: _video_missing_until = Time.get_ticks_msec() + VIDEO_MISSING_MS
	refresh()
	browser.effects_changed.emit()
func show_press(uv: Vector2) -> void:
	_press_uv = uv; _press_until = Time.get_ticks_msec() + 280
func finish_selection() -> void:
	if Focus.valid(selection):
		browser.focus_regions[focus_tab()] = selection
		selecting = false
	end_drag(); refresh()
	browser.effects_changed.emit()
func _create_feedback() -> void:
	if is_instance_valid(_feedback): return
	_feedback = Node3D.new(); _feedback.set_meta("menu_eye_buffer", true); _feedback.set_meta("browser_world_pointer", true); add_child(_feedback)
	# Persistent, inexpensive eye-buffer overlays; never rebuild the chrome for each progress tick.
	for spec in [["background", UiTheme.color("browser_feedback"), 24], ["progress", ACCENT, 27], ["press", ACCENT, 27]]:
		var mesh := _quad(Vector2.ONE, Vector3.ZERO, spec[1], spec[2])
		mesh.name = spec[0]; mesh.visible = false
		mesh.material_override.set_shader_parameter("corner_radius", 0.0)
		_feedback.add_child(mesh)
	for index in 8:
		var mesh := _quad(Vector2.ONE, Vector3.ZERO, UiTheme.color("browser_rim") if index < 4 else ACCENT, 26)
		mesh.name = "selection" + str(index); mesh.visible = false
		mesh.material_override.set_shader_parameter("corner_radius", 0.0)
		_feedback.add_child(mesh)
	_progress = _feedback.get_node("progress")
func _feedback_rect(mesh: MeshInstance3D, rect: Rect2, z: float = 0.003) -> void:
	mesh.visible = rect.size.x > 0.00001 and rect.size.y > 0.00001
	if not mesh.visible: return
	if mesh.mesh.size != rect.size:
		mesh.mesh.size = rect.size
		mesh.material_override.set_shader_parameter("surface_size", rect.size)
	mesh.position = Vector3(rect.get_center().x, rect.get_center().y, z)
func _update_feedback() -> void:
	_create_feedback()
	_feedback.visible = visible and not page_input_blocked() and not browser.start_page.active(window_id) and not browser.overlay_open(window_id)
	if not _feedback.visible: return
	# A reshaped floating page is its own frame: loading and press feedback follow it.
	var frame := _turned_layout(full_page_layout()) if on_screen() else page_layout()
	_feedback.global_transform = frame.pose
	var size: Vector2 = frame.size
	var page: Vector2 = page_layout().size
	var backing: MeshInstance3D = _feedback.get_node("background")
	_feedback_rect(backing, Rect2(-size / 2, size), -0.001)
	backing.visible = is_focused() and toolbar_shown and on_screen()
	var state: Dictionary = browser.window_state(window_id)
	var now := Time.get_ticks_msec()
	if _feedback_page != focus_tab():
		_feedback_page = focus_tab(); _was_loading = false; _progress_until = 0; _progress_value = 0; _press_until = 0; _feedback_error = ""
	var loading: bool = state.get("loading", false)
	var error := str(state.get("error", ""))
	if loading:
		if not _was_loading: _progress_value = 0
		_progress_value = maxf(_progress_value, clampf(float(state.get("progress", 0)) / 100.0, 0.035, 0.97))
	elif _was_loading: _progress_value = 1.0; _progress_until = now + (900 if not error.is_empty() else 250)
	if not error.is_empty() and error != _feedback_error:
		_progress_value = 1.0; _progress_until = now + 900
	_was_loading = loading; _feedback_error = error
	# Under a bent page its lower edge is an arc: the bar runs along the flat toolbar's edge instead.
	var shape := page_shape(page)
	_feedback_rect(_progress, Rect2(-size.x / 2, -size.y / 2 - 0.004 if shape.is_empty() else size.y / 2, size.x * _progress_value, 0.004))
	_progress.material_override.set_shader_parameter("surface_color", UiTheme.color("browser_error") if not error.is_empty() else ACCENT)
	_progress.visible = toolbar_shown and (loading or now < _progress_until)
	var press: MeshInstance3D = _feedback.get_node("press")
	var remaining := clampf(float(_press_until - now) / 280.0, 0, 1)
	var diameter := minf(page.x, page.y) * (0.018 + 0.018 * (1.0 - remaining))
	var centre := Vector2((_press_uv.x - 0.5) * page.x, (0.5 - _press_uv.y) * page.y)
	_feedback_rect(press, Rect2(centre - Vector2.ONE * diameter / 2, Vector2.ONE * diameter))
	press.material_override.set_shader_parameter("corner_radius", diameter / 2)
	press.material_override.set_shader_parameter("surface_color", Color(ACCENT, remaining * 0.8))
	press.visible = remaining > 0 and not selecting
	press.transform = Transform3D(Basis.IDENTITY, press.position) if shape.is_empty() else Bend.frame(centre, shape.radius, shape.mode) * Transform3D(Basis.IDENTITY, Vector3(0, 0, press.position.z))
	if not selecting or not selection.has_area():
		for index in 8: _feedback.get_node("selection" + str(index)).visible = false
		return
	# Dim only outside the selected rectangle; the content inside remains readable.
	var box := Rect2(Vector2((selection.position.x - 0.5) * size.x, (0.5 - selection.end.y) * size.y), selection.size * size)
	var masks := [Rect2(-size / 2, Vector2(box.position.x + size.x / 2, size.y)),
		Rect2(Vector2(box.end.x, -size.y / 2), Vector2(size.x / 2 - box.end.x, size.y)),
		Rect2(Vector2(box.position.x, -size.y / 2), Vector2(box.size.x, box.position.y + size.y / 2)),
		Rect2(Vector2(box.position.x, box.end.y), Vector2(box.size.x, size.y / 2 - box.end.y))]
	var thickness := minf(size.x, size.y) * 0.003
	masks.append_array([Rect2(box.position, Vector2(box.size.x, thickness)), Rect2(Vector2(box.position.x, box.end.y - thickness), Vector2(box.size.x, thickness)),
		Rect2(box.position, Vector2(thickness, box.size.y)), Rect2(Vector2(box.end.x - thickness, box.position.y), Vector2(thickness, box.size.y))])
	for index in 8:
		var mesh: MeshInstance3D = _feedback.get_node("selection" + str(index))
		_feedback_rect(mesh, masks[index])
		mesh.visible = mesh.visible and selecting and selection.has_area()
func page_world_point(uv: Vector2) -> Vector3:
	var layout := page_layout()
	var at := Vector2((uv.x - 0.5) * layout.size.x, (0.5 - uv.y) * layout.size.y)
	var shape := page_shape(layout.size)
	return layout.pose * (Vector3(at.x, at.y, 0.0) if shape.is_empty() else Bend.bend(at, shape.radius, shape.mode))
## For waking the footer use the physical screen edge, even for a letterboxed or very tall page.
func page_point(origin: Vector3, direction: Vector3, screen_bounds: bool = false) -> Variant:
	var layout := full_page_layout() if screen_bounds and on_screen() else page_layout()
	var shape := page_shape(layout.size)
	if not shape.is_empty():
		var inverse: Transform3D = layout.pose.affine_inverse()
		var bent: Variant = Bend.hit(inverse * origin, inverse.basis * direction, shape.radius, shape.mode)
		if bent == null: return null
		return Vector2(bent.x / layout.size.x + 0.5, 0.5 - bent.y / layout.size.y)
	# The page is its own XR surface, outside the mono toolbar capture.
	var point: Variant = project_pointer(origin, direction, global_transform.affine_inverse() * layout.pose, false)
	if point == null: return null
	var size: Vector2 = layout.size
	if screen_bounds and on_screen():
		var screen := cinema()
		size = Vector2(screen.width, screen.height) * projection_scale
	return Vector2(point.x / size.x + 0.5, 0.5 - point.y / size.y)
func _process(_delta: float) -> void:
	if not browser: queue_free(); return
	if effect_controls: effect_controls.sync()
	if not browser.active():
		if visible: dismiss()
		if surface: surface.present(false, RECT)
		return
	if visible:
		_sync_presentation()
		if _screen_attached and toolbar_shown:
			_sync_cinema_toolbar(Time.get_ticks_msec())
			if not toolbar_shown: refresh()
		_update_feedback()
		_sync_picture_hold()
		if not _screen_attached and not global_transform.is_equal_approx(_last_pose):
			_last_pose = global_transform; _save_at = Time.get_ticks_msec() + 700
		if _save_at > 0 and drag.is_empty() and Time.get_ticks_msec() >= _save_at:
			_save_at = 0; save_layout()
		if _near_save_at > 0 and drag.is_empty() and Time.get_ticks_msec() >= _near_save_at:
			_near_save_at = 0; browser.save_cinema_bar()
		for button in _buttons:
			if button.target == WEB:
				var layout := page_layout()
				button.node.global_transform = layout.pose
				button.node.mesh.size = layout.size
				button.rect.size = layout.size
	if surface: surface.present(visible and not browser.start_page.active(window_id) and not browser.overlay_open(window_id), RECT)
func _place_device_status(_centre: Vector2) -> void: pass
func _redraw_theme() -> void:
	super._redraw_theme()
	if not is_instance_valid(_feedback): return
	# These eye-buffer overlays intentionally survive chrome redraws.
	_feedback.get_node("background").material_override.set_shader_parameter("surface_color", UiTheme.color("browser_feedback"))
	for index in 8:
		_feedback.get_node("selection" + str(index)).material_override.set_shader_parameter("surface_color", UiTheme.color("browser_rim") if index < 4 else ACCENT)
	_update_feedback()

func _draw() -> void:
	_clear_layout()
	_picture_nodes.clear()
	_hold_nodes.clear()
	_sync_presentation()
	if _screen_attached: _sync_cinema_toolbar(Time.get_ticks_msec())
	sync_page_beta_visibility()
	_backdrop.visible = not chrome_hidden()
	if browser and (not page_input_blocked() or on_screen()): browser.draw_window(self)
	depth_choices.begin("browser_depth_" + str(window_id))
	if depth_settings and (not chrome_hidden() or page_input_blocked()): _draw_depth_settings()
	# The footer's picture button stays when the frame is hidden, so its menu shows then too.
	elif picture_settings: _draw_picture_settings()
	if browser:
		_create_feedback()
		_pointer_panels.append(_feedback.get_node("background"))
	if page_input_blocked():
		_feedback.visible = false
		_pointer_panels.assign(_pointer_panels.filter(func(panel): return panel in _hold_nodes))
		if not on_screen(): _ray_blockers.assign(_ray_blockers.filter(func(blocker): return blocker.node in _hold_nodes))
	# Disabled controls still occlude other windows and the header drag surface.
	for button in _buttons:
		button.hover_disabled = true
		# Keep the last pixels of a rectangular projection clickable.
		if _screen_attached and button.target == WEB: button.radius = 0.0
	# Above the distant page's alpha hole (25) yet below MenuComposition.POPUP_PRIORITY (30):
	# popup-classed chrome was squeezed into a 0.93 m popup slot and blurred.
	_backdrop.material_override.render_priority = 26 if on_screen() else 10
	if on_screen() and not chrome_hidden():
		if not browser.start_page.active(window_id) and not browser.overlay_open(window_id):
			# The near bar uses the same empty-header drag surface as floating windows.
			_ray_blockers.append({"target": MOVE, "rect": Rect2(-_backdrop.mesh.size / 2, _backdrop.mesh.size), "enabled": true, "node": _backdrop, "radius": 0.025})
		# Transparent menu tiles do not write depth. Draw near controls after the
		# distant page's alpha hole (priority 25), without raising its hit tile.
		for button in _buttons:
			if button.target != WEB: _raise_chrome(button.node)
		for label in _labels: _raise_chrome(label)
		for decoration in _decorations: _raise_chrome(decoration)

func toolbar_bounds() -> Rect2:
	if on_screen(): return HEADER
	# Never narrower than its own controls, centred over a narrower focused page.
	var shown := display_rect()
	var width := toolbar_width()
	var height := HEADER.size.y - (ROW_PITCH if wide_toolbar() else 0.0)
	return Rect2(Vector2(shown.get_center().x - width / 2, shown.end.y), Vector2(width, height))
func toolbar_width() -> float: return maxf(display_rect().size.x, RECT.size.x) + 0.02
## A wide floating page carries its toolbar in two rows: tabs above, everything else by the page.
func wide_toolbar() -> bool:
	return not on_screen() and browser != null and browser.bar(self, browser.window_state(window_id)).wide

func _raise_chrome(node: Node) -> void:
	if node is Label3D:
		if not node.has_meta("browser_priority"): node.set_meta("browser_priority", node.render_priority)
		node.render_priority = int(node.get_meta("browser_priority")) + 16
	elif node is MeshInstance3D and node.material_override:
		var material: Material = node.material_override
		if not material.has_meta("browser_priority"): material.set_meta("browser_priority", material.render_priority)
		material.render_priority = int(material.get_meta("browser_priority")) + 16
	for child in node.get_children(): _raise_chrome(child)
func _activate(target: int) -> void:
	if on_screen(): touch_cinema_toolbar(Time.get_ticks_msec())
	browser.focus_window(window_id)
	if depth_choices.action(target): return
	if target == browser.SWITCH_ORIENTATION:
		switch_orientation(); return
	if target == effect_controls.CHROME:
		if page_input_blocked() and not on_screen():
			depth_settings = not depth_settings
			picture_settings = false
			settings_tab = MATTE_TAB
			depth_choices.reset(); refresh(); effect_controls.refresh(); return
		if not on_screen(): _fullscreen_restore = null
		set_toolbar_shown(not toolbar_shown); return
	if target == effect_controls.PICTURE:
		picture_settings = not picture_settings; depth_settings = false; depth_choices.reset(); refresh(); effect_controls.refresh()
		return
	if target == effect_controls.VIDEO_FOCUS:
		if not browser.start_page.active(window_id): browser.cancel(); toggle_video_focus()
		return
	if target == effect_controls.KEYBOARD:
		browser.toggle_keyboard(window_id); effect_controls.sync(); return
	if target == browser.BASE + 21:
		depth.matte = not depth.matte; depth.error = ""; depth.state = "preparing"; depth_settings = false
		refresh(); browser.effects_changed.emit(); return
	if target == browser.BASE + 16:
		depth.error = ""; depth.state = "preparing"
		if not depth.enabled and depth.strength <= 0.0: depth.strength = depth.Strength.VIDEO_DEFAULT
		depth.enabled = not depth.enabled
		if effect_controls: effect_controls.set_strength_open(depth.enabled)
		refresh(); return
	if target == browser.BASE + 17:
		depth_settings = not depth_settings; picture_settings = false; settings_tab = GENERAL_TAB; depth_choices.reset(); refresh(); effect_controls.refresh(); return
	if target in [DEPTH_GROUP, GENERAL_TAB, MATTE_TAB]:
		settings_tab = target; depth_choices.reset(); refresh(); return
	browser.action(target)

func _depth_preview(key: String, value: Variant) -> void:
	if key == "strength": depth.strength = float(value) / 100.0
	elif key == "position": depth.position = depth.Position.normalize(value)
	elif key == "foreground": depth.foreground = depth.Foreground.normalize(value)
	elif key == "web_curve": browser.curve = Bend.normalize_degrees(value)
	elif key == WINDOW_SIZE: set_size_percent(float(value), false)
	elif key == "web_picture_sharpness": browser.picture_preview = {"picture_sharpness": float(value) / 100.0}
	elif key == "web_picture_denoise": browser.picture_preview = {"picture_denoise": int(value)}

func _depth_changed(key: String, value: Variant) -> void:
	if key in ["web_picture_sharpness", "web_picture_denoise"]: browser.picture_preview = {}
	if key == "web_curve":
		# One curve for every browser window, like the page clarity.
		browser.curve = Bend.normalize_degrees(value)
		browser.menu.setting_changed.emit(key, value)
		for peer in browser.windows.values(): peer.refresh()
		return
	if key == WINDOW_SIZE:
		set_size_percent(float(value), true); refresh(); return
	if key == "web_login_offer":
		# Kept with the saved passwords in the browser's own sealed store.
		browser.menu.platform.web_browser_command(JSON.stringify({"action": "logins_offer", "window": window_id, "on": bool(value)}))
		browser.data["login_offer"] = bool(value); browser.next_poll = 0; refresh(); return
	if key in ["web_clarity", "web_webxr", "web_pause_on_handoff", "web_cinema_screen", "web_picture_quality", "web_picture_sharpness", "web_picture_denoise", "alpha_keep_background", DepthModel.KEY, DepthBackend.KEY, DepthMotion.KEY, DepthEyes.KEY]:
		browser.menu.setting_changed.emit(key, value); refresh(); return
	depth.change(key, float(value) / 100.0 if key == "strength" else value)
	if key == "auto_3d_hidden":
		for peer in browser.windows.values():
			peer.depth.auto_3d_hidden = depth.auto_3d_hidden
			if peer != self and peer.depth_settings: peer.refresh()
	if key == "matte": depth.error = ""; depth.state = "preparing"
	if key == "strength" and depth.strength <= 0.0: depth.enabled = false
	refresh()
	browser.effects_changed.emit()

## The settings popup shares one tab bar for page, depth and portrait controls.
## A floating page shows it over its upper part, lifted
## clear of the effect bar under a short page; on the cinema screen it opens above the near bar.
const SETTINGS_SIZE_X := 0.86
const SETTINGS_PITCH := 0.08
const SETTINGS_LABEL := 0.25
func settings_rect(height: float) -> Rect2:
	var left := 0.13 - SETTINGS_SIZE_X / 2
	if on_screen():
		var bar_top: float = _backdrop.position.y + _backdrop.mesh.size.y / 2
		return Rect2(left, bar_top + 0.03, SETTINGS_SIZE_X, height)
	var top := display_rect().end.y - 0.045
	var floor_y := display_rect().position.y + 0.02
	return Rect2(left, maxf(top - height, floor_y), SETTINGS_SIZE_X, height)

func _settings_label(text: String, x: float, y: float, room: float = SETTINGS_LABEL) -> void:
	var label := _label(I18n.t(text), Vector3(x, y, 0.04), 18)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.render_priority = 32
	# A long name wraps onto two smaller lines inside its column rather than running under the control.
	if text_width(label.text, 18) > room:
		set_label_size(label, 15); label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.width = room / label.pixel_size

## A tray under choices in an open popup goes above the popup's own panel.
func _tray(span: Rect2, priority: int, parent: Node3D = null, z: float = 0.001, fill: Color = TILE) -> MeshInstance3D:
	var plate := super(span, priority, parent, z, fill)
	if parent == null and (depth_settings or picture_settings):
		plate.position.z = 0.030
		plate.material_override.render_priority = 30
		plate.sorting_offset = 0.01
	return plate

func _settings_field(row: Dictionary, x: float, y: float, width: float, align_right: bool = false) -> void:
	var first := _buttons.size()
	var field_width := 0.09 if row.get("switch", false) else width
	var centre := Vector2(x + width - field_width / 2 if align_right or row.get("switch", false) else x + width / 2, y)
	depth_choices.field(null, row, centre, field_width, 0.055)
	for button in _buttons.slice(first):
		button.node.position.z += 0.038; _depth_overlay_priority(button.node)

func _draw_depth_settings() -> void:
	var first_node := get_child_count()
	var rows: Array = depth.rows()
	var portrait: Dictionary = rows[4]
	portrait.merge({"switch":true,"hint":"AI passthrough"})
	var matte_fields := [["AI passthrough",portrait],
		["Keep background during passthrough",{"key":"alpha_keep_background","value":browser.keep_background,
			"switch":true,"choices":[],"hint":"Keep background during passthrough"}]]
	var depth_fields := [["3D strength", rows[0]], [depth.Position.TITLE, rows[1]], [depth.Foreground.TITLE, rows[2]], ["3D rendering", rows[3]],
		[DepthEyes.TITLE, DepthEyes.choice()],
		["3D when menus hide", {"key":"auto_3d_hidden", "value":depth.auto_3d_hidden, "switch":true,
			"choices":[{"value":false,"label":"Off"},{"value":true,"label":"On"}],
			"hint":"Automatically enable 2D to 3D when browser menus are hidden."}],
		[DepthMotion.TITLE, DepthMotion.choice(browser.depth_motion)],
		[DepthModel.TITLE, DepthModel.choice(browser.depth_model)],
		[DepthBackend.TITLE, DepthBackend.choice(browser.depth_backend)]]
	var page_fields := [["Screen curve", {"key": "web_curve", "value": roundf(browser.curve), "slider": true, "span": Vector3(0, Bend.MAX_DEGREES, 1),
		"unit": "°", "decimals": 0, "ticks": Bend.TICKS}]]
	# The window's own size, as the player's screen size (the cinema screen sets its own).
	if not on_screen():
		var low := ceilf(minimum_scale() * 100.0); var high := maxf(low + 1.0, floorf(maximum_scale() * 100.0))
		page_fields.append(["Window size", {"key": WINDOW_SIZE, "value": clampf(roundf(global_basis.get_scale().x * 100.0), low, high), "slider": true,
			"span": Vector3(low, high, 5), "unit": "%", "decimals": 0, "ticks": [100]}])
	page_fields.append(["Page clarity", {"key": "web_clarity", "value": browser.clarity, "choices": [
		{"value": "low", "label": "Low", "hint": "Smoother pages"}, {"value": "medium", "label": "Medium"},
		{"value": "high", "label": "High", "hint": "Sharper text"}], "dropdown": true}])
	page_fields.append(["Pause page while opening player", {"key": "web_pause_on_handoff", "value": browser.pause_on_handoff, "switch": true,
		"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}],
		"hint": "Pause the page's video as soon as you choose Play in player, instead of when the player is ready."}])
	# Only where there is a big screen to open on: the cinema and the beach.
	if not cinema().is_empty():
		page_fields.append(["Open pages on the big screen", {"key": "web_cinema_screen", "value": browser.cinema_screen_default, "switch": true,
			"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}],
			"hint": "In the cinema and on the beach, pages open on the big screen, including when you come back from the player."}])
	if browser.WebVr.offered:
		page_fields.append(["VR websites", {"key": "web_webxr", "value": browser.web_vr, "switch": true,
			"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}],
			"hint": "Lets websites with a VR button show their VR view. Leave with the left controller's menu button."}])
	# Passwords: whether to offer saving after a login, and the saved ones behind a button.
	page_fields.append(["Offer to save passwords", {"key": "web_login_offer", "value": bool(browser.data.get("login_offer", true)), "switch": true,
		"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}],
		"hint": "After you sign in, ask whether to save the password. Saved passwords fill in on your next visit."}])
	if browser.sites.available():
		page_fields.append(["Website data", {"key": "web_site_data", "hint": "Cookies, sign-ins and stored files of each website"}])
	const PAD := 0.05
	const TITLE_H := 0.10
	const TABS_H := 0.10
	var waiting := {"web_clarity": browser.clarity_pending(), "web_webxr": browser.WebVr.offered and browser.web_vr_pending()}
	var pending := 0.035 * waiting.values().count(true)
	# Keep the tab bar in place when switching between pages.
	var rows_n := maxf(maxi(depth_fields.size(),matte_fields.size()), page_fields.size() + pending / SETTINGS_PITCH)
	var height := TITLE_H + TABS_H + SETTINGS_PITCH * rows_n + PAD * 0.5
	var area := settings_rect(height)
	var top := area.end.y
	if settings_tab == MATTE_TAB:
		area.size.y = TITLE_H + TABS_H + SETTINGS_PITCH * matte_fields.size() + PAD * 0.5
		area.position.y = top - area.size.y
	var panel := _quad(area.size, Vector3(area.get_center().x, area.get_center().y, 0.028), PANEL, 30)
	add_child(panel); _decorations.append(panel); _pointer_panels.append(panel)
	var title := _label(I18n.t("Settings"), Vector3(area.position.x + PAD, top - TITLE_H / 2 - 0.005, 0.04), 22)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; title.render_priority = 32
	_button(browser.BASE + 17, "", Vector2(area.end.x - PAD - 0.03, top - TITLE_H / 2 - 0.005), Vector2(0.07, 0.07), true, "close")
	_modern_panel(panel, _buttons.back())
	_buttons.back().node.position.z = 0.04
	_depth_overlay_priority(_buttons.back().node)
	var x := area.position.x + PAD
	var inner := area.size.x - PAD * 2
	var tab_y := top - TITLE_H - TABS_H / 2 + 0.01
	var tabs := [[GENERAL_TAB,"General",page_fields],[DEPTH_GROUP,"2D to 3D",depth_fields],[MATTE_TAB,"AI passthrough",matte_fields]]
	var tab_w := (inner - 0.014 * (tabs.size()-1)) / tabs.size()
	var fields: Array = page_fields
	for index in tabs.size():
		var tab: Array = tabs[index]
		_button(tab[0], I18n.t(tab[1]), Vector2(x + tab_w / 2 + index * (tab_w + 0.014), tab_y), Vector2(tab_w, 0.065))
		var tab_button: Dictionary = _buttons.back()
		if tab[0] == settings_tab:
			fields = tab[2]
			tab_button.base_color = SELECTED
			tab_button.node.material_override.set_shader_parameter("surface_color", SELECTED)
	cards.segments(tabs.size())
	for tab_button in _buttons.slice(-tabs.size()):
		tab_button.node.position.z += 0.038; _depth_overlay_priority(tab_button.node)
	var label_w := 0.30
	var control_x: float = x + label_w + 0.02
	var control_w: float = inner - label_w - 0.02
	var y := top - TITLE_H - TABS_H - SETTINGS_PITCH / 2 + 0.01
	for field in fields:
		var row: Dictionary = field[1]
		# A lone switch leaves its name the row up to the switch.
		var alone: bool = row.get("switch", false) and row.key != "web_login_offer"
		_settings_label(field[0], x, y, inner - 0.12 if alone else label_w)
		if row.key == "web_login_offer":
			var saved: int = browser.data.get("logins", []).size()
			_button(browser.prompts.MANAGE, I18n.t("Saved · %d") % saved, Vector2(control_x + 0.11, y), Vector2(0.22, 0.055))
			_tips[browser.prompts.MANAGE] = I18n.t("Saved passwords")
			_buttons.back().node.position.z += 0.038; _depth_overlay_priority(_buttons.back().node)
		if row.key == "web_site_data":
			_button(browser.sites.OPEN, I18n.t("Manage"), Vector2(control_x + control_w - 0.11, y), Vector2(0.22, 0.055))
			_tips[browser.sites.OPEN] = I18n.t(row.hint)
			_buttons.back().node.position.z += 0.038; _depth_overlay_priority(_buttons.back().node)
		else: _settings_field(row, control_x, y, control_w)
		y -= SETTINGS_PITCH
		if waiting.get(row.key, false):
			var note := _label(I18n.t("Restart to apply"), Vector3(control_x + control_w, y + SETTINGS_PITCH / 2 - 0.004, 0.04), 14)
			note.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT; note.modulate = MUTED; note.render_priority = 32
			y -= 0.035
	_finish_choice_popups()
	for index in range(first_node, get_child_count()):
		var node := get_child(index) as Node3D
		if node: _hold_nodes.append(node)
	_sync_picture_hold()

func _draw_picture_settings() -> void:
	var first_node := get_child_count()
	var panel := _quad(Vector2(0.98, 0.50), Vector3(0.13, 0.125, 0.028), PANEL, 30)
	add_child(panel); _decorations.append(panel); _pointer_panels.append(panel)
	var title := _label(I18n.t("Picture quality"), Vector3(-0.30, 0.325, 0.04), 24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; title.render_priority = 32
	_button(effect_controls.PICTURE, "", Vector2(0.54, 0.325), Vector2(0.08, 0.08), true, "close")
	_modern_panel(panel, _buttons.back())
	_buttons.back().node.position.z = 0.04
	_depth_overlay_priority(_buttons.back().node)
	var look: Variant = browser.picture_provider.call() if browser.picture_provider.is_valid() else null
	var picture: Dictionary = look if look is Dictionary else {}
	var rows := [
		["Picture quality mode", {"key": "web_picture_quality", "value": browser.picture_quality, "switch": true,
			"choices": [{"value": false, "label": "Off"}, {"value": true, "label": "On"}],
			"hint": "Sharpens, denoises and colours the page and its video with the player's picture settings; a focused region alone when one is focused."},
			Vector2(0.50, 0.21), 0.09],
		["Sharpness", {"key": "web_picture_sharpness", "value": roundf(float(picture.get("picture_sharpness", 0.5)) * 100.0),
			"slider": true, "span": Vector3(0, 200, 5), "unit": "%", "decimals": 0}, Vector2(0.26, 0.08), 0.56],
		# The player's four denoise levels, as stops along a rail.
		["Denoise", {"key": "web_picture_denoise", "value": int(picture.get("picture_denoise", 0)), "slider": true,
			"span": Vector3(0, browser.Video.DENOISE.size() - 1, 1), "unit": "", "ticks": [1, 2],
			"value_labels": ["Off", "Low", "Medium", "High"]}, Vector2(0.26, -0.05), 0.56]]
	for row in rows:
		var label := _label(I18n.t(row[0]), Vector3(-0.30, row[2].y, 0.04), 20)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.render_priority = 32
		var first := _buttons.size()
		depth_choices.field(null, row[1], row[2], row[3], 0.055)
		for button in _buttons.slice(first):
			button.node.position.z += 0.038; _depth_overlay_priority(button.node)
	_finish_choice_popups()
	_picture_nodes.clear()
	for index in range(first_node, get_child_count()):
		var node := get_child(index) as Node3D
		if node: _picture_nodes.append(node)
	_hold_nodes.assign(_picture_nodes)
	_sync_picture_hold()

## Holding a picture control clears the menu off the page, as the player's menu does: the sharpness
## slider while it is dragged (the page follows it), an option or the switch once held (it applies
## then). Only the held row stays; letting go brings the menu back. The settings popup's 3D sliders
## clear it the same way, and the footer's strength rail clears the open popup (effect controls).
const PICTURE_HOLD_MS := 250
const PICTURE_HOLD_KEYS := ["web_picture_quality", "web_picture_sharpness", "web_picture_denoise"]
const DEPTH_HOLD_KEYS := ["strength", "position", "foreground", "web_curve", WINDOW_SIZE]
var _picture_nodes: Array[Node3D] = []
## The open popup's nodes (picture or settings), which a hold clears.
var _hold_nodes: Array[Node3D] = []
var _picture_hold := {}
func _sync_picture_hold() -> void:
	if effect_controls and effect_controls.rail_holding(): return # the rail's hold owns the popup
	var capture: Dictionary = depth_choices.capture
	var item: Dictionary = capture.get("item", {})
	var keys: Array = PICTURE_HOLD_KEYS if picture_settings else DEPTH_HOLD_KEYS if depth_settings else []
	if capture.is_empty() or str(item.get("key", "")) not in keys:
		_picture_hold.clear(); _show_picture_menu([]); return
	if _picture_hold.get("hand") != capture.hand or _picture_hold.get("target") != capture.target:
		_picture_hold = {"hand": capture.hand, "target": capture.target, "since": Time.get_ticks_msec()}
	var slider: bool = item.kind == "slider"
	if not _picture_hold.has("applied") and (Time.get_ticks_msec() - int(_picture_hold.since) < PICTURE_HOLD_MS or (capture.moved and not slider)):
		_show_picture_menu([]); return
	if not slider and not _picture_hold.has("applied"):
		_picture_hold.applied = true
		capture.moved = true # Applied by the hold: the release must not apply it again.
		_depth_changed(str(item.key), item.value)
	var keep: Array = []
	for button in _buttons:
		if depth_choices.targets.get(int(button.target), {}).get("key", "") == item.key: keep.append(button.node)
	_show_picture_menu(keep)
func _show_picture_menu(keep: Array) -> void:
	for node in _hold_nodes:
		if is_instance_valid(node): node.visible = keep.is_empty() or keep.has(node)

## Open choice lists over the settings or picture popup's own fields.
func _finish_choice_popups() -> void:
	var popup_buttons := _buttons.size()
	var popup_panels := _decorations.size()
	var popup_labels := _labels.size()
	depth_choices.finish()
	for button in _buttons.slice(popup_buttons):
		button.node.position.z += 0.04; _depth_overlay_priority(button.node, 35)
	for decoration in _decorations.slice(popup_panels):
		decoration.position.z += 0.04
		decoration.material_override.render_priority = 34
	for label in _labels.slice(popup_labels):
		label.position.z += 0.04; label.render_priority = 36

func _depth_overlay_priority(node: Node, priority: int = 31, base: int = -1000) -> void:
	var original := int(node.get_meta("browser_effect_priority", node.material_override.render_priority if node is MeshInstance3D and node.material_override else node.render_priority if node is Label3D else 0))
	node.set_meta("browser_effect_priority", original)
	if base == -1000: base = original
	# Preserve the icon/rail/fill/knob order when raising the whole field above its panel.
	if node is MeshInstance3D and node.material_override: node.material_override.render_priority = priority + maxi(0, original - base)
	if node is Label3D:
		node.render_priority = priority + maxi(1, original - base)
		node.outline_render_priority = node.render_priority - 1
	for child in node.get_children(): _depth_overlay_priority(child, priority, base)
func _activate_hit(hit: Dictionary) -> void:
	if not hit.get("enabled", true): return
	var peer: Node = browser.windows.get(int(hit.get("window", window_id)), self)
	if peer != self: peer._activate(int(hit.target))
	else: super(hit)
func projection_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	if not visible or not on_screen() or page_input_blocked() or not browser.hand.is_empty(): return {}
	var frame := page_frame()
	var hit := Corners.pick(frame.pose, frame.size, {}, origin, direction)
	if hit.is_empty() or hit.distance > ray_max_distance or _cinema_busy() or cinema_toolbar_required(): return {}
	var uv: Variant = page_point(origin, direction)
	if uv == null or (uv.x >= 0 and uv.x <= 1 and uv.y >= 0 and uv.y <= 1): return {}
	hit.point = to_local(hit.point)
	hit.target = PROJECTION_RESIZE
	return hit

func _hide_corner() -> void:
	_corner_hand = ""
	_corners.hide()

func _show_corner(hand: String, corner: int) -> Vector3:
	_corner_hand = hand
	_create_feedback()
	var frame := page_frame()
	return _corners.show_corner(_feedback, frame.pose, frame.size, {}, corner, head().origin)

func local_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	# Include the whole visible frame before choosing the nearest window. Otherwise
	# the secondary's empty chrome is invisible to both the ray and trigger routing.
	# Keep the settings and picture popups interactive without re-enabling page clicks.
	var hit := {} if page_input_blocked() and not on_screen() and not (picture_settings or depth_settings) else _pointer_hit_over(origin, direction, super.ray_hit(origin, direction))
	if effect_controls:
		var footer: Dictionary = effect_controls.ray_hit(origin,direction)
		if not footer.is_empty() and (hit.is_empty() or footer.distance < hit.distance):
			footer.point = to_local(effect_controls.to_global(footer.point)); footer.footer = true; hit = footer
	if hit.is_empty() and mode == "cinema": hit = projection_hit(origin, direction)
	if not hit.is_empty(): hit.window = window_id
	return hit
## A bent page takes the ray on its own surface; its flat hit tile stands in for it everywhere else.
func _nearest_hit(origin: Vector3, direction: Vector3, surfaces: Array, best: Dictionary = {}) -> Dictionary:
	var layout := page_layout()
	var shape := page_shape(layout.size)
	if shape.is_empty(): return super(origin, direction, surfaces, best)
	var tile: Variant = null
	var others: Array = []
	for item in surfaces:
		if int(item.target) == WEB: tile = item
		else: others.append(item)
	best = super(origin, direction, others, best)
	if tile == null or not visible or not tile.node.is_visible_in_tree() or not (tile.enabled or tile.get("hover_disabled", false)): return best
	var inverse: Transform3D = layout.pose.affine_inverse()
	var bent: Variant = Bend.hit(inverse * origin, inverse.basis * direction, shape.radius, shape.mode)
	if bent == null or absf(bent.x) > layout.size.x / 2 or absf(bent.y) > layout.size.y / 2: return best
	if bent.z > ray_max_distance or (not best.is_empty() and bent.z >= float(best.distance)): return best
	var world: Vector3 = layout.pose * Bend.bend(Vector2(bent.x, bent.y), shape.radius, shape.mode)
	return {"target": WEB, "point": to_local(world), "distance": bent.z, "enabled": tile.enabled}
func ray_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var hit := local_hit(origin, direction)
	if browser:
		for peer in browser.windows.values():
			if peer == self or not peer.visible: continue
			var candidate: Dictionary = peer.local_hit(origin, direction)
			if not candidate.is_empty() and (hit.is_empty() or candidate.distance < hit.distance):
				candidate.point = to_local(peer.to_global(candidate.point)); hit = candidate
	return hit
func grab_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var hit := _local_grab_hit(origin, direction)
	if browser:
		for peer in browser.windows.values():
			if peer == self: continue
			var candidate: Dictionary = peer._local_grab_hit(origin, direction)
			if not candidate.is_empty() and (hit.is_empty() or candidate.distance < hit.distance):
				candidate.point = to_local(peer.to_global(candidate.point)); hit = candidate
	return hit
func _local_grab_hit(origin: Vector3, direction: Vector3) -> Dictionary:
	if not visible: return {}
	var hit := local_hit(origin, direction)
	# In cinema mode only the near controls move; the page stays on the far screen.
	if on_screen() and int(hit.get("target", -1)) in [WEB, PROJECTION_RESIZE, NONE]: return {}
	if not hit.is_empty(): hit.window = window_id
	return hit
func draw_frame_panels() -> void:
	# The separate web layer sits below the menu layers. Capture a transparent
	# centre rather than an opaque backdrop that would paint over the page.
	var header := toolbar_bounds()
	# The side and bottom strips wrap the shown page under the toolbar.
	var page := display_rect()
	var bent := not page_shape(page.size).is_empty()
	for bounds in [header, Rect2(page.position.x - 0.01, page.position.y - 0.02, page.size.x + 0.02, 0.02),
		Rect2(page.position.x - 0.01, page.position.y, 0.01, page.size.y), Rect2(page.end.x, page.position.y, 0.01, page.size.y)]:
		# The flat side and bottom strips cannot follow a bent page: it goes without them.
		if bent and bounds != header: continue
		var centre: Vector2 = bounds.get_center()
		var panel := _quad(bounds.size, Vector3(centre.x, centre.y, 0), UiTheme.private_tint(PANEL) if browser.is_private(window_id) else PANEL, 10)
		panel.material_override.set_shader_parameter("corner_radius", 0.004)
		add_child(panel); _decorations.append(panel); _pointer_panels.append(panel)
		if bounds == header:
			panel.set_meta("browser_header", true)
			# The existing header mesh doubles as a drag surface behind its controls.
			_ray_blockers.append({"target": MOVE, "rect": bounds, "enabled": true, "node": panel, "radius": 0.004})
		else:
			# Long, plain frame strips must not stretch the fixed-pixel chrome capture.
			panel.set_meta("menu_eye_buffer", true)
			panel.set_meta("browser_world_pointer", true)
## A frameless page shows each grip only while the ray highlights its target.
func draw_resize_handles(hover_only: bool = false) -> void:
	# All three hit regions stay outside the webpage, including its fullscreen button.
	var page := display_rect()
	var first_grip := _buttons.size()
	for spec in [[RESIZE_RIGHT, Vector2(page.end.x + RESIZE_OFFSET.x, page.get_center().y), RESIZE_EDGE_SIZE],
		[RESIZE_BOTTOM, Vector2(page.get_center().x, page.position.y - RESIZE_OFFSET.y), Vector2(RESIZE_EDGE_SIZE.y, RESIZE_EDGE_SIZE.x)],
		[RESIZE, Vector2(page.end.x + RESIZE_OFFSET.x + 0.01, page.position.y - RESIZE_OFFSET.y - 0.01), RESIZE_CORNER_SIZE]]:
		_button(spec[0], "", spec[1], spec[2])
		var tile: Dictionary = _buttons.back()
		# Simple resize marks remain in the eye buffer; the distant bottom grip
		# must not lower the title bar's compositor pixels per metre.
		tile.node.set_meta("menu_eye_buffer", true)
		tile.node.set_meta("browser_world_pointer", true)
		tile.node.position.z = 0.025
		tile.base_color = Color(0, 0, 0, 0); tile.node.material_override.set_shader_parameter("surface_color", tile.base_color)
		# Keep the visible grips by the frame; the generous transparent targets
		# extend outward so aiming need not be as precise as the glyph itself.
		var mark_offset := Vector2(RESIZE_MARK_GAP - RESIZE_OFFSET.x, 0) if spec[0] == RESIZE_RIGHT else Vector2(0, RESIZE_OFFSET.y - RESIZE_MARK_GAP) if spec[0] == RESIZE_BOTTOM else Vector2(-RESIZE_OFFSET.x - 0.01, RESIZE_OFFSET.y + 0.01)
		var marks := [Vector4(0, 0, 0.008, 0.12)] if spec[0] == RESIZE_RIGHT else [Vector4(0, 0, 0.12, 0.008)] if spec[0] == RESIZE_BOTTOM else [Vector4(0.025, 0, 0.009, 0.06), Vector4(0, -0.025, 0.06, 0.009)]
		for edge in marks:
			var mark := _quad(Vector2(edge.z, edge.w), Vector3(edge.x + mark_offset.x, edge.y + mark_offset.y, 0.005), UiTheme.color("browser_mark"), 12)
			tile.node.add_child(mark)
			if hover_only:
				mark.visible = false; tile.get_or_add("hover_marks", []).append(mark)
	# The corner glyph hugs both edges. Extend the same target along those edges
	# without putting a rectangular hit area over the website's fullscreen button.
	for bounds in [Rect2(page.end.x + 0.01, page.position.y - 0.02, 0.07, 0.09),
		Rect2(page.end.x - 0.08, page.position.y - 0.09, 0.09, 0.07)]:
		_text_button(RESIZE, "", bounds.get_center(), bounds.size)
	for button in _buttons.slice(first_grip): _bend_node(button.node)
func end_drag() -> void:
	_hide_corner()
	# A single edge drag can cross from landscape to portrait. Keep the size
	# from the press, before any intermediate, nearly square frames.
	if drag.has("start_layout"):
		var start: Vector3 = drag.start_layout
		if (start.x < start.y) != (page_size.x < page_size.y): _alternate_layout = start
	drag.clear(); title_move.cancel()
## Where the dot that moves this window rests (eye_move_handle.gd), in this window's space: under
## the page and the bar below it, so it is there with the toolbar hidden too. None on a cinema screen.
const MOVE_DOT_GAP := 0.08
func move_dot_point() -> Variant:
	if on_screen() or selecting or not is_visible_in_tree(): return null
	var rect := display_rect() if sideways() else page_rect()
	var low := rect.position.y
	if effect_controls and effect_controls.is_visible_in_tree():
		var inverse := global_transform.affine_inverse()
		for item in effect_controls._buttons + effect_controls._ray_blockers:
			var node: Variant = item.get("node")
			if not is_instance_valid(node) or not (node is Node3D) or not node.is_visible_in_tree(): continue
			var frame: Transform3D = inverse * node.global_transform
			var half: Vector2 = item.rect.size / 2
			for corner in [Vector2(-1, -1), Vector2(1, -1)]:
				low = minf(low, (frame * Vector3(corner.x * half.x, corner.y * half.y, 0)).y)
	return Vector3(rect.get_center().x, low - MOVE_DOT_GAP, 0.0)
## The dot was pinched: the window moves as by its title bar.
func begin_dot_move(hand: String, origin: Vector3, direction: Vector3, point: Vector3) -> bool:
	if on_screen() or not drag.is_empty(): return false
	browser.focus_window(window_id)
	if not title_move.begin(hand, "trigger", ray_pose(origin, direction), [move_target("browser")], point, head(), following_head()): return false
	drag = {"hand": hand, "kind": MOVE, "dot": true}
	return true
func dismiss() -> void:
	depth_choices.reset(); depth_settings = false; picture_settings = false
	selecting = false; end_drag(); super()
	if browser: browser.effects_changed.emit()
static func ray_pose(origin: Vector3, direction: Vector3) -> Transform3D:
	var up := Vector3.FORWARD if absf(direction.normalized().dot(Vector3.UP)) > 0.99 else Vector3.UP
	return Transform3D(Basis.looking_at(direction.normalized(), up), origin)
func has_pointer_capture() -> bool:
	return not browser.hand.is_empty() or browser.windows.values().any(func(item): return not item.drag.is_empty() or item.grip_capture.has("web_projection") or not item.depth_choices.capture.is_empty() or (item.effect_controls and item.effect_controls.has_pointer_capture()))
## This hand pressed something on a page or a window and has not let go.
func holds(hand: String) -> bool:
	for item in browser.windows.values():
		if hand in [item.drag.get("hand", ""), item.depth_choices.capture.get("hand", "")]: return true
		if item.effect_controls and (item.effect_controls.capture_hand == hand or item.effect_controls.footer_captured(hand)): return true
	return browser.hand == hand
func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if has_pointer_capture(): return true
	var hit := ray_hit(origin, direction) if tracked else {}
	# Browser windows close explicitly. A generic menu dismiss would hide this
	# window for one frame, then native tab synchronisation would reopen it.
	if hit.is_empty():
		if tracked: browser.recall_cinema_toolbar()
		return browser.active()
	if not hit.get("enabled", true): return true
	var peer: Node = browser.windows.get(int(hit.get("window", window_id)), self)
	if hit.get("footer", false): return peer.effect_controls.press_pointer(hand,origin,direction,tracked)
	if int(hit.target) == PROJECTION_RESIZE:
		var frame: Dictionary = peer.page_frame()
		var capture := Corners.begin(frame.pose, frame.size, hit.corner, [origin, direction], peer.projection_scale)
		if not capture.is_empty():
			peer.drag = {"hand": hand, "kind": PROJECTION_RESIZE, "capture": capture}
			peer._show_corner(hand, hit.corner)
		return true
	browser.focus_window(peer.window_id)
	if peer.depth_choices.press(hand, origin, direction, tracked): return true
	if int(hit.target) == MOVE:
		if peer.title_move.begin(hand, "trigger", ray_pose(origin, direction),
			[peer.move_target("browser")], to_global(hit.point), peer.head(), peer.following_head()):
			peer.drag = {"hand": hand, "kind": MOVE}
		return true
	if int(hit.target) in [RESIZE_RIGHT, RESIZE_BOTTOM, RESIZE] and not peer.on_screen():
		var point: Variant = peer.project_pointer(origin, direction, Transform3D.IDENTITY)
		if point != null:
			peer.drag = {"hand": hand, "kind": int(hit.target), "pose": peer.global_transform, "previous": point, "start_layout": peer._current_layout()}
		return true
	if int(hit.target) == WEB:
		if peer.selecting:
			var uv: Variant = peer.page_point(origin, direction)
			if uv != null:
				peer.selection = Rect2(uv, Vector2.ZERO)
				peer.drag = {"hand": hand, "kind": SELECT, "start": uv}
			return true
		return browser.press(hand, origin, direction, tracked)
	peer._activate(int(hit.target)); return true
## A focused region is being watched, and the eyes' dot sits on what they watch. It stays off that
## page; the pinch still lands there, and shows its dot for as long as it is held, so a seek bar in
## the page can be dragged. The buttons around the page show the dot as ever.
## The eyes on this window's focused page are watching it, not pointing at it: their dot rests
## (eye_dot_rests) and they do not call the footer up, which only the eyes on the footer's own place do.
func eyes_watch(hand: String) -> bool:
	return bool(browser.input_host().eye_pointers.get(hand, false)) and is_focused() and not selecting
## A page shows nothing under the eyes by itself, so the dot stays on it whatever the viewer chose
## for menus; a focused region still rests it (eye_dot_rests).
func _eye_dot_needed(hand: String) -> bool:
	var id := int(_hover.get(hand, NONE))
	return id == WEB or (browser != null and browser.menu.system_text_input.mirror.points_at(self, id))
func eye_dot_rests(hand: String, origin: Vector3, direction: Vector3) -> bool:
	if not eye_pointers.get(hand, false) or int(_hover.get(hand, NONE)) != WEB: return false
	if browser.hand == hand or (pointer_held.is_valid() and pointer_held.call(hand)): return false
	var peer: Node = browser.windows.get(int(ray_hit(origin, direction).get("window", window_id)), self)
	return peer.is_focused() and not peer.selecting
## A focus box is drawn from where the eyes were when the pinch closed to where they look now. The
## pinch's own ray would stay at the first corner unless the hand travelled half a metre: from a hand
## in the lap every pinch made an empty box, and the page, waiting for its box, took no other click.
func _select_ray(hand: String, origin: Vector3, direction: Vector3) -> Array:
	var eyes: Variant = eye_aims.get(hand) if eye_pointers.get(hand, false) else null
	return [eyes[0], eyes[1]] if eyes is Array and eyes.size() == 2 else [origin, direction]
func _selecting_hand(hand: String) -> bool:
	return browser.windows.values().any(func(peer): return peer.drag.get("hand", "") == hand and peer.drag.kind == SELECT)
func _draw_pointer(hand: String, origin: Vector3, endpoint: Vector3, valid: bool, hit: bool) -> void:
	super(hand, origin, endpoint, valid, hit)
	if valid and hit and eye_dot_rests(hand, origin, endpoint - origin): _pointer(hand).dot.visible = false
func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	for peer in browser.windows.values():
		if peer.drag.get("kind") != PROJECTION_RESIZE: continue
		if peer.drag.hand != hand:
			update_move_pointer(hand, origin, Vector3.ZERO, false)
			return
		if not tracked or not origin.is_finite() or not direction.is_finite() or direction.length_squared() < .000001 or not peer.on_screen():
			peer.end_drag()
			super(hand, origin, direction, false)
			return
		peer.projection_scale = Corners.scale_at(peer.drag.capture, [origin, direction])
		var point: Vector3 = peer._show_corner(hand, peer.drag.capture.corner)
		update_move_pointer(hand, origin, origin + direction.normalized() * origin.distance_to(point), true)
		return
	if tracked and _selecting_hand(hand):
		var aim := _select_ray(hand, origin, direction)
		origin = aim[0]; direction = aim[1]
	for peer in browser.windows.values():
		if peer.effect_controls:
			peer.effect_controls.observe_ray(hand,origin,direction,tracked)
			peer.effect_controls.drag_pointer(hand,origin,direction,tracked)
	browser.menu.clear_pointer_visuals()
	for peer in browser.windows.values():
		if peer != self: peer.clear_pointer_visuals()
	super(hand, origin, direction, tracked)
	for peer in browser.windows.values():
		if peer._corner_hand == hand: peer._hide_corner()
	if tracked and _hover.get(hand) == PROJECTION_RESIZE:
		var hit := ray_hit(origin, direction)
		if hit.has("corner"): browser.windows[hit.window]._show_corner(hand, hit.corner)
	for peer in browser.windows.values(): peer.depth_choices.update(hand, origin, direction, tracked)
	for peer in browser.windows.values():
		if peer.drag.get("hand", "") != hand: continue
		if not tracked or not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.00001: peer.end_drag(); return
		if peer.drag.kind == MOVE:
			# main.gd: the hand went toward or away from the head, and the window goes nearer or further.
			peer.title_move.update(peer.title_move.capture.last_pose if peer.drag.get("depth", false) else ray_pose(origin, direction), peer.head(), null)
			if peer.title_move.capture.is_empty(): peer.end_drag()
			return
		if peer.drag.kind == SELECT:
			var uv: Variant = peer.page_point(origin, direction)
			if uv != null: peer.selection = Focus.selection(peer.drag.start, uv, peer.page_size)
			return
		var capture: Dictionary = peer.drag
		var point: Variant = peer.project_pointer(origin, direction, peer.global_transform.affine_inverse() * capture.pose)
		if point != null:
			var change: Vector3 = Vector3(point) - Vector3(capture.previous)
			capture.previous = point
			var old_size: Vector2 = peer.page_size
			var old_pose: Transform3D = peer.global_transform
			peer.resize_by(Vector2(change.x, -change.y) * capture.pose.basis.get_scale().x, capture.kind, capture.pose.basis.get_scale().x)
			if not peer.page_size.is_equal_approx(old_size) or not peer.global_transform.is_equal_approx(old_pose): peer.refresh()
		return
	browser.move(hand, origin, direction, tracked)
func release_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	for peer in browser.windows.values():
		if peer.effect_controls: peer.effect_controls.app_actions.release(hand)
	for peer in browser.windows.values():
		if peer.effect_controls and (peer.effect_controls.capture_hand == hand or peer.effect_controls.footer_captured(hand)):
			peer.effect_controls.release_pointer(hand,origin,direction,tracked); return
	for peer in browser.windows.values():
		if peer.depth_choices.capture.get("hand", "") == hand:
			peer.depth_choices.release(hand, origin, direction, tracked); return
	for peer in browser.windows.values():
		if peer.drag.get("hand", "") == hand:
			if peer.drag.kind == SELECT:
				var aim := _select_ray(hand, origin, direction)
				var uv: Variant = peer.page_point(aim[0], aim[1]) if tracked else null
				if uv != null:
					peer.selection = Focus.selection(peer.drag.start, uv, peer.page_size); peer.finish_selection()
				else: peer.end_drag(); peer.selection = Rect2()
			else: peer.end_drag(); peer.save_layout()
			return
	browser.release(hand, origin, direction, tracked)
func cancel_pointer(hand: String) -> void:
	for peer in browser.windows.values():
		if peer._corner_hand == hand: peer._hide_corner()
		if peer.effect_controls: peer.effect_controls.cancel_pointer(hand)
		peer.depth_choices.cancel(hand)
		if peer.drag.get("hand", "") == hand: peer.end_drag()
	if browser.hand == hand: browser.cancel()
	super(hand)
func stick_scroll(amount: float, delta: float) -> void:
	if page_input_blocked() or has_pointer_capture(): return
	for peer in browser.windows.values():
		if not peer.drag.is_empty(): return
	browser.scroll(amount, delta)
func _scale_about_centre(factor: float, pose: Transform3D) -> void:
	_place_about_centre(factor, pose.basis, pose * CENTRE)
func _place_about_centre(factor: float, orientation: Basis, centre: Vector3) -> void:
	var basis := orientation.orthonormalized().scaled(Vector3.ONE * factor)
	global_transform = Transform3D(basis, centre - basis * CENTRE)
## Settings slider: this window's scale in percent, about its centre like grip zoom.
const WINDOW_SIZE := "web_window_size"
func set_size_percent(percent: float, save: bool) -> void:
	if on_screen() or not is_finite(percent): return
	_scale_about_centre(clampf(percent / 100.0, minimum_scale(), maximum_scale()), global_transform)
	if save: save_layout()
## The size slider scales its own popup with the window. Keep reading the ray against the
## pose from the press, or the growing slider would slide away under it and fight the drag.
var _size_drag_pose: Variant = null
func project_pointer(origin: Vector3, direction: Vector3, plane: Transform3D, mono: bool = true) -> Variant:
	var capture: Dictionary = depth_choices.capture
	if str(capture.get("item", {}).get("key", "")) != WINDOW_SIZE:
		_size_drag_pose = null; return super(origin, direction, plane, mono)
	# A new press (its own press point) takes the pose of that moment.
	if _size_drag_pose == null or _size_drag_pose[0] != capture.get("point"): _size_drag_pose = [capture.get("point"), global_transform]
	if not origin.is_finite() or not direction.is_finite() or direction.length_squared() < 0.000001: return null
	var input: Array = _interaction_ray(origin, direction) if mono else [origin, direction]
	var inverse: Transform3D = (_size_drag_pose[1] * plane).affine_inverse()
	var start: Vector3 = inverse * input[0]
	var delta: Vector3 = inverse.basis * input[1].normalized()
	if delta.z >= -0.00001 or start.z <= 0: return null
	return start + delta * (-start.z / delta.z)
func adjust_size(amount: float) -> void:
	if on_screen(): return
	var factor := clampf(global_basis.get_scale().x + amount, minimum_scale(), maximum_scale())
	_scale_about_centre(factor, global_transform); save_layout()
## Grip + stick left/right. Scaling the captured pose keeps the ongoing grip move in step.
func grip_zoom(stick_x: float, delta: float, target: Dictionary) -> bool:
	if absf(stick_x) <= 0.2: return false
	var amount := signf(stick_x) * (absf(stick_x) - 0.2) / 0.8 * GRIP_ZOOM_RATE * minf(delta, 0.1)
	if target.kind == "web_projection":
		if not on_screen(): return false
		var next := clampf(projection_scale * exp(amount), Corners.MIN_SCALE, 1.0)
		if is_equal_approx(next, projection_scale): return false
		projection_scale = next
		return true
	if on_screen(): return false
	amount *= Move.far_size_gain(to_global(CENTRE).distance_to(head().origin))
	var current := global_basis.get_scale().x
	var factor := clampf(current * exp(amount), minimum_scale(), maximum_scale())
	if is_equal_approx(factor, current): return false
	var ratio := factor / current
	var pose: Transform3D = target.pose
	var basis := pose.basis.scaled(Vector3.ONE * ratio)
	target.pose = Transform3D(basis, pose * CENTRE - basis * CENTRE)
	_scale_about_centre(factor, global_transform)
	refresh(); return true
func adjust_distance(amount: float) -> void:
	var centre := to_global(CENTRE); var offset := centre - head().origin
	var distance := clampf(offset.length() + amount, 0.6, 8.0)
	global_position += offset.normalized() * (distance - offset.length()); save_layout()
func _exit_tree() -> void:
	if is_instance_valid(surface): surface.queue_free()
