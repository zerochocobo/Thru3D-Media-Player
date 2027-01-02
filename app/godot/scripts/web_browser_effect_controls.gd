extends "res://scripts/ray_menu.gd"
## Independent HD controls, below the page and clear of its resize handles.
const MATTE := 986021
const DEPTH := 986016
const STRENGTH := 986022
const FOCUS := 986019
const BOOST := 986023
const OFF := 986024
const CHROME := 986025
const KEYBOARD := 986026
const VIDEO_FOCUS := 986034
const PICTURE := 986035
const HAND_LOCK := 986036
const HandLockIndicator := preload("res://scripts/hand_lock_indicator.gd")
const SLIDER_X := 0.225
const ENTER_MS := 120
const LEAVE_MS := 650
## Just outside the image. Leave time to turn from the screen to a bar moved to the side.
const CINEMA_REVEAL := Rect2(0, 1, 1, 0.16)
const CINEMA_REACH_MS := 1500
var _reach_until := 0
const GLOBAL_CENTRE := Vector2(0, -0.14)
## Page bottom to the footer's centre: clears the bottom resize grip (0.01–0.09 m below) by 0.02 m.
const PAGE_GAP := 0.17
# PlayerMenu._draw_depth: the normal 0–100% rail rises from the icon;
# Boost adds the separate amber 100–200% segment above it.
const RAIL := Vector2(0.16, 0.40)
const BOOST_HEIGHT := 0.14
const BOOST_BUTTON_SIZE := Vector2(0.078, 0.052)
var window_ref: WeakRef
var near_hands := {}
var entered := -1
var last_near := -1
var capture_hand := ""
var state_key: Array = []
var fill: MeshInstance3D
var knob: MeshInstance3D
var value_label: Label3D
var boost_fill: MeshInstance3D
var boosted := false
var busy_ring: MeshInstance3D
var matte_ring: MeshInstance3D
var hand_lock_ring: MeshInstance3D
var strength_open := false
var global_footer := false
var _last_effect_error := ""
## A held strength rail clears the footer and the open popup down to the rail, as the player's does.
const RAIL_HOLD_MS := 250
var _rail_nodes: Array[Node3D] = []
var _rail_pressed_ms := 0
var _rail_cleared: Array[Node3D] = []
var _error_until := 0
var host: Node3D:
	get: return window_ref.get_ref() if window_ref else null

func configure(window: Node3D) -> void:
	window_ref = weakref(window)
	set_meta("browser_world_pointer", true)
	set_meta("menu_capture_region", "browser_effects_%d" % window.window_id)
	set_meta("menu_capture_tight", true)
	set_meta("menu_capture_priority", 1)
	ray_max_distance = 100.0

func _ready() -> void:
	super(); _backdrop.visible = false
	global_footer = host.browser.footer_window_id == host.window_id
	refresh()

func set_global_footer(value: bool) -> void:
	if global_footer == value: return
	global_footer = value
	clear_pointer_visuals(); near_hands.clear(); entered = -1; last_near = -1
	refresh()

func refresh_session_controls(force: bool = false) -> void:
	if global_footer: super(force)

func sync(now: int = -1) -> void:
	if not host or not host.visible or not host.browser.active():
		finish_drag(); _hide_controls(); near_hands.clear(); entered = -1; last_near = -1; return
	_sync_rail_hold()
	if now < 0: now = Time.get_ticks_msec()
	if host.depth.error != _last_effect_error:
		_last_effect_error = host.depth.error
		_error_until = now + 6000 if not _last_effect_error.is_empty() else 0
	var layout: Dictionary = host.full_page_layout()
	var factor: float = float(layout.size.x) / host.page_size.x
	# Stay under the page actually shown, including a reshaped focused window.
	layout = host.page_frame()
	# Just below the bottom resize grip (window RESIZE_OFFSET + half RESIZE_EDGE_SIZE.x), with a small gap.
	var below := Vector2(0, -layout.size.y / 2 - PAGE_GAP * factor)
	# Under a bent page the bar follows its lower edge, tilted with it.
	var shape: Dictionary = host.page_shape(layout.size)
	var place: Transform3D = Transform3D(Basis.IDENTITY, Vector3(below.x, below.y, 0)) if shape.is_empty() else host.Bend.frame(below, shape.radius, shape.mode)
	var pose: Transform3D = layout.pose * place * Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * factor), Vector3(0, 0, 0.03 * factor))
	if host.on_screen():
		var bounds := near_menu_bounds()
		pose = host.global_transform * Transform3D(Basis.IDENTITY, Vector3(bounds.get_center().x,bounds.position.y-0.12,0.03))
	if not global_transform.is_equal_approx(pose):
		global_transform = pose; composition_layout_changed.emit()
	if not host.depth.enabled: strength_open = false
	if host.depth.strength > host.depth.Strength.VIDEO_NORMAL: boosted = true
	var next := _state()
	if next != state_key: state_key = next; refresh()
	refresh_session_controls()
	_refresh_strength()
	if busy_ring: busy_ring.visible=depth_preparing()
	_tips[DEPTH]=_depth_tip()
	_update_tooltip()
	var near: bool = has_pointer_capture() or near_hands.values().has(true) or now < _error_until or host.video_missing() or not _matte_caption().is_empty()
	if near:
		last_near = now
		if entered < 0: entered = now
		if now - entered >= ENTER_MS or not capture_hand.is_empty():
			if not visible: visible = true; composition_layout_changed.emit()
	else:
		entered = -1
		if last_near < 0 or (now - last_near >= LEAVE_MS and now >= _reach_until): _hide_controls()

func _state() -> Array:
	if not host: return []
	var cinema: bool = host.on_screen()
	return [cinema, host.toolbar_shown, cinema and host.cinema_toolbar_required(),
		host.picture_settings, host.depth_settings, host.browser.picture_quality, host.depth.enabled, host.depth.matte,
		host.depth.error, _matte_caption(), host.selecting, host.is_focused(), host.is_video_focused(), host.locating_video(),
		host.video_missing(), host.browser.keyboard_visible(host.window_id), host.browser.hand_locked,
		boosted, strength_open, I18n.language]

func set_hand_lock_progress(value: float) -> void:
	if not is_instance_valid(hand_lock_ring): return
	hand_lock_ring.visible = value > 0
	hand_lock_ring.material_override.set_shader_parameter("progress", value)

func set_strength_open(value: bool) -> void:
	if strength_open == value: return
	strength_open=value; refresh()

func _hide_controls() -> void:
	var shown:=visible
	_reach_until = 0
	visible=false; set_strength_open(false); clear_pointer_visuals()
	if shown: composition_layout_changed.emit()

func observe_ray(hand: String, origin: Vector3, direction: Vector3, tracked: bool, now: int = -1) -> void:
	if now < 0: now = Time.get_ticks_msec()
	var near := false
	var below_screen := false
	var cinema: bool = host and host.on_screen()
	if tracked and host and host.visible:
		var uv: Variant = host.page_point(origin, direction, cinema)
		var on_page: bool = uv != null and uv.x >= 0.0 and uv.x <= 1.0 and uv.y >= 0.0 and uv.y <= 1.0
		if cinema:
			below_screen = uv != null and uv.y > 1.0 and CINEMA_REVEAL.has_point(uv)
			near = below_screen
			if host.toolbar_shown and not on_page:
				var menu_point: Variant = host.project_pointer(origin,direction,Transform3D.IDENTITY,false)
				if menu_point != null: near = near or near_menu_bounds().grow(.12).has_point(Vector2(menu_point.x,menu_point.y))
		else:
			near = on_page and not host.eyes_watch(hand)
		var point: Variant = project_pointer(origin, direction, Transform3D.IDENTITY, false)
		# A hidden bar dragged across the film cannot be woken by watching or clicking the film.
		if point != null and (not cinema or visible or not on_page):
			near = near or reveal_bounds().has_point(Vector2(point.x,point.y))
			if host.depth.enabled and strength_open: near = near or strength_bounds().has_point(Vector2(point.x,point.y))
	if cinema and near and (host.grip_capture.has("web_projection") or host.browser.hand == hand or not host.projection_hit(origin, direction).is_empty()):
		near = false
		below_screen = false
	near_hands[hand] = near
	sync(now)
	if below_screen and visible: _reach_until = now + CINEMA_REACH_MS
	var hit: Dictionary = host.ray_hit(origin,direction) if tracked and host else {}
	if cinema and host.toolbar_shown and hit.get("window",0) == host.window_id and hit.target not in [host.WEB, host.PROJECTION_RESIZE, NONE]:
		host.touch_cinema_toolbar(now)
	if not hit.get("footer",false) or int(hit.get("window",0)) != host.window_id:
		hit = {}
	elif not hit.is_empty():
		hit.point = to_local(host.to_global(hit.point))
	_update_app_actions(hand, hit, tracked)
	_update_hover(hand, int(hit.get("target", NONE)), now, tracked)
	_update_highlights()

## main.gd tells the browser window it drives, not the bars under the pages, what the hands hold.
func _pressing(hand: String) -> bool:
	var menu: Variant = host.browser.input_host() if host and host.browser else null
	return menu != null and menu.press_held.is_valid() and menu.press_held.call(hand)

func reveal_bounds() -> Rect2:
	var bounds := Rect2(-0.605,-0.065,1.21,0.13)
	if not global_footer: return bounds
	# Derive the width from shared controls, including disabled scene actions.
	for button in _buttons: bounds = bounds.merge(button.rect)
	return bounds.grow(0.025)

func near_menu_bounds() -> Rect2:
	if not host.toolbar_shown: return host.HEADER
	var centre: Vector3 = host._backdrop.position
	var size: Vector2 = host._backdrop.mesh.size
	return Rect2(Vector2(centre.x,centre.y)-size/2,size)

func depth_preparing() -> bool:
	return host and host.depth.enabled and host.depth.state!="ready" and host.depth.error.is_empty()

func _matte_caption() -> String:
	return host.depth.matte_caption() if host and not host.selecting else ""

func _depth_tip() -> String:
	if host and not host.depth.error.is_empty(): return I18n.t(host.depth.error)
	if depth_preparing(): return I18n.t("First use: preparing the model" if host.browser.depth_cold() else "Starting 3D")
	return I18n.t("2D to 3D effect")

func _draw() -> void:
	state_key = _state()
	_clear_layout(); fill = null; knob = null; value_label = null; boost_fill = null; busy_ring = null; hand_lock_ring = null
	matte_ring = null
	_backdrop.visible = false
	if device_status: device_status.visible = global_footer
	if not host: return
	var free_focused: bool = host.is_focused() and not host.is_video_focused()
	var focus_icon := "close" if host.selecting else "expand" if free_focused else "region_focus"
	var focus_tip := "Cancel selection" if host.selecting else "Exit focus" if free_focused else "Focus free region"
	var video_icon := "close" if host.locating_video() else "expand" if host.is_video_focused() else "video_focus"
	var video_tip := "No video found" if host.video_missing() else "Cancel" if host.locating_video() else "Exit focus" if host.is_video_focused() else "Focus video"
	for item in [[CHROME,"browser_frame",-0.375,not host.toolbar_shown,"Hide browser frame" if host.toolbar_shown else "Show browser frame"],[VIDEO_FOCUS,video_icon,-0.225,host.locating_video() or host.is_video_focused(),video_tip],[FOCUS,focus_icon,-0.075,host.selecting or free_focused,focus_tip],[MATTE,"alpha",0.075,host.depth.matte,"Person passthrough"],[DEPTH,"depth",0.225,host.depth.enabled,"2D to 3D effect"]]:
		var enabled: bool = not host.page_input_blocked() if item[0] in [FOCUS,VIDEO_FOCUS] else true
		if item[0] == CHROME and host.page_input_blocked() and not host.on_screen():
			item = [CHROME,"settings",item[2],host.depth_settings,"Settings"]
		if item[0] == CHROME and host.on_screen(): enabled = not host.cinema_toolbar_required()
		_button(item[0],"",Vector2(item[2],0),Vector2.ONE*0.12,enabled,item[1],item[3])
		_mark_on()
		_tips[item[0]] = I18n.t(item[4])
		if item[0] == MATTE and not _matte_caption().is_empty():
			matte_ring = preload("res://scripts/ui_busy_ring.gd").create(_buttons.back().node, 0.096, _buttons.back().foreground)
			matte_ring.set_meta("menu_eye_buffer", true)
			matte_ring.visible = true
			_tips[MATTE] = ""
		if item[0]==DEPTH:
			busy_ring=preload("res://scripts/ui_busy_ring.gd").create(_buttons.back().node,0.12,ACCENT)
			busy_ring.set_meta("menu_eye_buffer",true) # shader-clock animation stays live
			busy_ring.visible=depth_preparing()
			_tips[DEPTH]=_depth_tip()
	# Always in the bar: while it came only with the frame hidden, users watching a page's video took
	# it for missing (2026-12-26).
	var hands_locked: bool = host.browser.hand_locked
	_button(HAND_LOCK,"",Vector2(-0.525,0),Vector2.ONE*0.12,true,"hand_locked" if hands_locked else "hand_unlocked",hands_locked)
	_mark_on()
	_tips[HAND_LOCK] = I18n.t("Unlock hand gestures" if hands_locked else "Lock hand gestures")
	hand_lock_ring = HandLockIndicator.make_ring(_buttons.back().node,0.128)
	hand_lock_ring.material_override.render_priority = HandLockIndicator.PRIORITY
	hand_lock_ring.set_meta("menu_eye_buffer",true) # fills every frame while held
	hand_lock_ring.visible = false
	if not host.depth.error.is_empty():
		var issue := _label(I18n.t(host.depth.error), Vector3(0,0.095,0.006), 14)
		issue.modulate = UiTheme.color("browser_error")
		_tips[MATTE] = I18n.t(host.depth.error)
	elif not _matte_caption().is_empty():
		# The page loses its opaque background on passthrough. Keep the caption
		# legible over a bright room and clear of the 3D strength rail.
		var caption := I18n.t(_matte_caption())
		var x := -0.14 if strength_open else 0.0
		var plate := _quad(Vector2(text_width(caption, 17) + 0.044, 0.046),
			Vector3(x, 0.094, 0.003), Color(PANEL, 0.96), 10)
		plate.material_override.set_shader_parameter("corner_radius", 0.023)
		add_child(plate); _decorations.append(plate)
		_label(caption, Vector3(x, 0.094, 0.006), 17)
	elif host.video_missing():
		_label(I18n.t("No video found"), Vector3(0,0.095,0.006), 14).modulate = UiTheme.color("browser_error")
	var keyboard_shown: bool = host.browser.keyboard_visible(host.window_id)
	_button(KEYBOARD,"",Vector2(0.375,0),Vector2.ONE*0.12,true,"keyboard_hide" if keyboard_shown else "keyboard",keyboard_shown)
	_mark_on()
	_tips[KEYBOARD] = I18n.t("Close keyboard" if keyboard_shown else "Show keyboard")
	_button(PICTURE,"",Vector2(0.525,0),Vector2.ONE*0.12,true,"quality",host.picture_settings or host.browser.picture_quality)
	_mark_on()
	_tips[PICTURE] = I18n.t("Picture quality mode")
	if global_footer: place_session_controls(GLOBAL_CENTRE)
	if not host.depth.enabled or not strength_open: return
	var before := get_children()
	var top := RAIL.y + (BOOST_HEIGHT if boosted else 0.0)
	var cap_y := top + 0.09
	var bounds := strength_bounds()
	var panel := _quad(bounds.size,Vector3(bounds.get_center().x,bounds.get_center().y,0.001),Color(PANEL,1.0),10)
	panel.material_override.set_shader_parameter("corner_radius",0.05)
	add_child(panel); _decorations.append(panel); _block_rays(panel,panel.mesh.size,0.04)
	_button(STRENGTH,"",Vector2(SLIDER_X,(RAIL.x+top)/2),Vector2(0.11,top-RAIL.x+0.04))
	var button: Dictionary = _buttons.back()
	button.base_color = Color(TILE,0); button.node.material_override.set_shader_parameter("surface_color",button.base_color)
	var rail := _quad(Vector2(0.012,RAIL.y-RAIL.x),Vector3(SLIDER_X,(RAIL.x+RAIL.y)/2,0.004),UiTheme.color("track"),14)
	add_child(rail); _decorations.append(rail)
	for value in [1.0,2.0]: _decoration(Vector2(0.035,0.003),Vector2(SLIDER_X,lerpf(RAIL.x,RAIL.y,host.depth.Strength.video_to_fraction(value))),MUTED)
	fill = _quad(rail.mesh.size,rail.position,ACCENT,15); add_child(fill); _decorations.append(fill)
	if boosted:
		_decoration(Vector2(0.012,BOOST_HEIGHT),Vector2(SLIDER_X,RAIL.y+BOOST_HEIGHT/2),Color(UiTheme.color("warning"),0.35))
		boost_fill = _quad(Vector2(0.012,BOOST_HEIGHT),Vector3(SLIDER_X,RAIL.y+BOOST_HEIGHT/2,0.004),UiTheme.color("warning"),15)
		add_child(boost_fill); _decorations.append(boost_fill)
		_decoration(Vector2(0.08,0.004),Vector2(SLIDER_X,RAIL.y),UiTheme.color("track_tick"))
	knob = _quad(Vector2.ONE*0.03,Vector3(SLIDER_X,RAIL.x,0.006),UiTheme.color("knob"),17)
	_style_slider_marker(knob); knob.material_override.set_shader_parameter("corner_radius",0.015); add_child(knob); _decorations.append(knob)
	value_label = _label("",Vector3(SLIDER_X,top+0.038,0.006),16)
	_button(BOOST,I18n.t("Boost"),Vector2(SLIDER_X,cap_y),BOOST_BUTTON_SIZE,true,"",boosted)
	var caption: Label3D = _buttons.back().node.get_child(0)
	var font_size := 13
	while font_size>10 and text_width(caption.text,font_size)>BOOST_BUTTON_SIZE.x-0.014: font_size -= 1
	set_label_size(caption,font_size)
	caption.modulate = UiTheme.color("warning") if boosted else UiTheme.color("label")
	_round(OFF,"power",Vector2(SLIDER_X,RAIL.x-0.055),0.075,true,false,I18n.t("Turn off 3D"))
	var power: Dictionary = _buttons.back()
	power.base_color=UiTheme.color("danger_surface");power.foreground=UiTheme.color("danger")
	power.node.material_override.set_shader_parameter("surface_color",power.base_color)
	power.node.get_child(1).material_override.albedo_color=power.foreground
	_rail_nodes.clear()
	for child in get_children():
		if child is Node3D and not before.has(child):
			child.position.z += 0.02
			_raise_rail(child)
			_rail_nodes.append(child)
	_refresh_strength()
	_sync_rail_hold()

func rail_holding() -> bool:
	return not capture_hand.is_empty() and Time.get_ticks_msec() - _rail_pressed_ms >= RAIL_HOLD_MS

func _sync_rail_hold() -> void:
	if not rail_holding():
		for node in _rail_cleared:
			if is_instance_valid(node): node.visible = true
		if not _rail_cleared.is_empty(): _rail_cleared.clear(); composition_layout_changed.emit()
		return
	var hidden: Array[Node3D] = []
	for child in get_children():
		if child is Node3D and child != _backdrop and not _rail_nodes.has(child): hidden.append(child)
	if host: hidden.append_array(host._hold_nodes)
	var changed := false
	for node in hidden:
		if is_instance_valid(node) and node.visible:
			node.visible = false; changed = true
			if not _rail_cleared.has(node): _rail_cleared.append(node)
	if changed: composition_layout_changed.emit()

func strength_bounds() -> Rect2:
	var bottom := RAIL.x-0.095
	var top := RAIL.y+(BOOST_HEIGHT if boosted else 0.0)+0.128
	return Rect2(SLIDER_X-0.065,bottom,0.13,top-bottom)

func _raise_rail(node: Node) -> void:
	# The independent XR texture is behind the eye buffer. Its coverage mask
	# must also clear the browser frame (10), page hole (25) and near chrome (26).
	node.set_meta("menu_hole_priority",29)
	if node is MeshInstance3D and node.material_override: node.material_override.render_priority += 20
	elif node is Label3D: node.render_priority += 20
	for child in node.get_children(): _raise_rail(child)

func _refresh_strength() -> void:
	if not knob or not host: return
	var value: float = host.depth.Strength.video_to_fraction(host.depth.strength)
	var extra: float = clampf(host.depth.strength-host.depth.Strength.VIDEO_NORMAL,0,1) if boosted else 0.0
	knob.position.y = RAIL.y+BOOST_HEIGHT*extra if extra>0 else lerpf(RAIL.x,RAIL.y,value)
	knob.material_override.set_shader_parameter("surface_color",UiTheme.color("warning") if extra>0 else UiTheme.color("knob"))
	fill.mesh.size.y = maxf(0.001,(RAIL.y-RAIL.x)*value)
	fill.position.y = RAIL.x+fill.mesh.size.y/2
	fill.material_override.set_shader_parameter("surface_size",fill.mesh.size)
	value_label.text = "%d%%" % roundi(host.depth.strength*100)
	value_label.modulate = UiTheme.color("warning") if extra>0 else UiTheme.color("label")
	if boost_fill:
		boost_fill.visible = extra>0
		boost_fill.mesh.size.y = maxf(0.001,BOOST_HEIGHT*extra)
		boost_fill.position.y = RAIL.y+boost_fill.mesh.size.y/2
		boost_fill.material_override.set_shader_parameter("surface_size",boost_fill.mesh.size)

func _activate(target: int) -> void:
	if target in [CHROME,FOCUS,VIDEO_FOCUS,MATTE,KEYBOARD,PICTURE]: host._activate(target)
	elif target == HAND_LOCK: host.browser.hand_lock_requested.emit()
	elif target == DEPTH:
		if host.depth.enabled: set_strength_open(not strength_open)
		else: host._activate(DEPTH)
	elif target == OFF:
		if host.depth.enabled: host._activate(DEPTH)
	elif target == BOOST:
		boosted = not boosted
		if not boosted and host.depth.strength>host.depth.Strength.VIDEO_NORMAL: host._depth_changed("strength",host.depth.Strength.VIDEO_NORMAL*100.0)
		refresh()

func has_pointer_capture() -> bool: return footer_captured() or not capture_hand.is_empty()
func drag_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	_tilt_fields.update(hand, origin, direction, tracked)
	if capture_hand != hand: return
	if not tracked: finish_drag(); return
	var point: Variant = project_pointer(origin,direction,Transform3D.IDENTITY,false)
	if point == null: return
	var fraction: float = inverse_lerp(RAIL.x,RAIL.y,point.y)
	host.depth.strength = host.depth.Strength.video_from_fraction(fraction)
	if boosted and point.y>RAIL.y:
		host.depth.strength = host.depth.Strength.clamp_value(host.depth.Strength.VIDEO_NORMAL+(point.y-RAIL.y)/BOOST_HEIGHT,host.depth.Strength.VIDEO_MAX)
	if fraction<0.02: host.depth.strength=0.0
	_refresh_strength()
	_sync_rail_hold()
func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	var hit := ray_hit(origin,direction) if tracked else {}
	if hit.is_empty(): return false
	if hit.target == STRENGTH:
		capture_hand = hand; _rail_pressed_ms = Time.get_ticks_msec(); drag_pointer(hand,origin,direction,tracked)
	else:
		hit.hand = hand
		_activate_hit(hit)
	return true
func finish_drag() -> void:
	if capture_hand.is_empty(): return
	capture_hand = ""
	_sync_rail_hold()
	if host: host._depth_changed("strength",host.depth.strength*100.0)
func release_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	_release_footer(hand, origin, direction, tracked)
	if capture_hand == hand: drag_pointer(hand,origin,direction,tracked); finish_drag()
func cancel_pointer(hand: String) -> void:
	app_actions.cancel_hand(hand)
	_tilt_fields.cancel(hand)
	near_hands.erase(hand); _hover.erase(hand)
	if capture_hand == hand: finish_drag()
