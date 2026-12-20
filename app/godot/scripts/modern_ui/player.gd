extends "res://scripts/player_menu.gd"
## The existing menu still owns playback, capabilities, tooltips, live updates
## and dispatch. Only the placement of registered actions changes.
const LayoutPrefs := preload("res://scripts/modern_ui/preferences.gd")
const Transport := preload("res://scripts/modern_ui/transport.gd")
const BarEditor := preload("res://scripts/modern_ui/toolbar_editor.gd")
const MORE := 989570
const EDIT := 989571
const FOLD := 989572
const TARGETS := {
	BookmarkMenu.LIST: "video.bookmarks", FAVORITE: "video.favorite", 108: "video.recenter",
	PICTURE_OPEN: "video.picture", CAPTURE_PICTURE: "video.screenshot", CAPTURE_RECORD: "video.record",
	PIP: "video.pip",
	MUSIC_OPEN: "video.music", DANMAKU_OPEN: "video.danmaku", DiscPanel.BUTTON: "video.disc",
}
var ui_prefs := LayoutPrefs.new()
var toolbar_editor := BarEditor.new()
var _more := false
var _overflow := {}
var _overflow_bounds := Rect2()
var _recent_action := NONE
var _recent_media := []

func _ready() -> void:
	super()
	# A hidden player can miss both redraws when switching layouts twice.
	ui_prefs.layout_changed.connect(_forget_recent)

func _media_identity() -> Array:
	return [_state.get("picture_open_id", 0), _state.get("source_uri", "")]

func _remember_overflow(target: int) -> void:
	if not _more or not TARGETS.has(target): return
	var entry: Dictionary = _overflow.get(TARGETS[target], {})
	if not entry.get("enabled", false): return
	_recent_action = target
	_recent_media = _media_identity()

func _forget_recent() -> void:
	_recent_action = NONE
	_recent_media.clear()

func _modern_finish() -> bool:
	return ui_prefs.modern()

func _draw_menu() -> void:
	if _recent_action != NONE:
		if not _state.get("has_video", false) or _recent_media != _media_identity():
			_danmaku_open = false
			_pip_open = false
			_more = false
			_forget_recent()
		elif TARGETS[_recent_action] in ui_prefs.toolbar:
			_forget_recent()
	# LIST commits on release in BookmarkMenu. Timeline groups open a subset
	# of the same list and must not count as a selection from More.
	if _more and bookmarks.opened and bookmarks.subset.is_empty():
		_remember_overflow(BookmarkMenu.LIST)
	if bookmarks.opened or section != 0 or _subtitle_open or _audio_open or _volume_open or _failure_open or not _adjustment.is_empty():
		_close_tools()
	if not ui_prefs.modern():
		_close_tools()
	set_meta("ui_rendered", LayoutPrefs.MODERN if ui_prefs.modern() else LayoutPrefs.CLASSIC)
	set_meta("ui_page", "video")
	if toolbar_editor.opened():
		toolbar_editor.draw(self, 0)
		# A sender is waiting for the answer; the draft stays open underneath.
		CastPanel.draw(self, cast_state, BarEditor.CAST_Y, false)
		if cinema_world_anchor: apply_scene_overlay()
		return
	if get_meta("menu_capture_region", "") == "toolbar-editor":
		remove_meta("menu_capture_region")
		if is_instance_valid(device_status): device_status.visible = true
	super._draw_menu()

func refresh_session_controls(force: bool = false) -> void:
	if not toolbar_editor.opened(): super.refresh_session_controls(force)

func tools_open() -> bool:
	return _more or toolbar_editor.opened()

func _can_edit() -> bool:
	return not clone_panel.opened and _adjustment != "bar_transparency" and not _failure_open

func _close_tools() -> void:
	_more = false
	toolbar_editor.cancel()

func _reset_navigation() -> void:
	_close_tools()
	super._reset_navigation()

func dismiss() -> void:
	_close_tools()
	super.dismiss()

func navigate_back() -> bool:
	if _more and (_volume_open or _depth_open): return super.navigate_back()
	if not toolbar_editor.opened() and not _more: return super.navigate_back()
	_close_tools()
	refresh()
	return true

func _refresh_values() -> void:
	if toolbar_editor.opened():
		_refresh_ms = _next_values_ms(Time.get_ticks_msec())
		return
	super._refresh_values()

func _capture_popup_allowed() -> bool:
	return not tools_open() and super._capture_popup_allowed()

func _capture_hover_allowed() -> bool:
	return not ui_prefs.modern() and super._capture_hover_allowed()

func allows_playback_sticks() -> bool:
	return not toolbar_editor.opened() and not _more and super.allows_playback_sticks()

func allows_pip_input() -> bool:
	return not toolbar_editor.opened() and not _more and super.allows_pip_input()

func _activate(target: int) -> void:
	if toolbar_editor.opened() and CastPanel.action(target).is_empty():
		toolbar_editor.press(target, ui_prefs)
		refresh()
		return
	if target in [MORE, EDIT, FOLD]:
		if not ui_prefs.modern() or _controls_pointer_capture() or not _can_edit(): return
		var open := not _more and target == MORE
		_reset_navigation()
		if target == EDIT: toolbar_editor.open(ui_prefs)
		else: _more = open
		refresh()
		return
	var was_open := _more
	var generation := _buttons_generation
	_remember_overflow(target)
	_more = false
	super._activate(target)
	# Some instantaneous operations only emit a signal.
	if was_open and not _more and visible and generation == _buttons_generation: refresh()

func _shortcut_x(target: int) -> float:
	var slot := ui_prefs.toolbar.find(TARGETS[target])
	if slot >= 0: return BarEditor.SLOT_X[slot]
	return BarEditor.RECENT_X if target == _recent_action and not _more else BarEditor.MORE_X

func _draw_music_entry(show_bookmarks: bool) -> void:
	if not ui_prefs.modern():
		super._draw_music_entry(show_bookmarks)
		return
	music_quick.draw_entry(MUSIC_OPEN, Vector2(_shortcut_x(MUSIC_OPEN), 0.215), _state)

func _draw_music_strip() -> void:
	var x := clampf(music_quick.anchor.x, -0.25, 0.25)
	music_quick.draw_transport(Vector2(x, 0.357), _state, true)

func _pip_button_x() -> float:
	return _shortcut_x(PIP) if ui_prefs.modern() else super._pip_button_x()

func _draw_danmaku_button(centre: Vector2) -> void:
	if not ui_prefs.modern():
		super._draw_danmaku_button(centre)
		return
	var enabled := bool(_state.danmaku.get("enabled", false))
	_round(DANMAKU_OPEN, "danmaku", centre, 0.08, true, enabled, I18n.t("Danmaku") + " · " + I18n.t("On" if enabled else "Off"))

func _danmaku_panel_x(width: float) -> float:
	if not ui_prefs.modern(): return super._danmaku_panel_x(width)
	return clampf(_shortcut_x(DANMAKU_OPEN), -0.58 + width * 0.5, 0.58 - width * 0.5)

func _draw_capture_action() -> void:
	if not ui_prefs.modern():
		super._draw_capture_action()
		return
	_capture_time = null
	var value: Dictionary = _state.get("capture", {})
	if not value.get("available", false): return
	_draw_capture_buttons(value, value.get("recording", false))
	_capture_time.position = Vector3(0.144, 0.1, 0.008)

func _expand_bar_action_hits() -> void:
	if ui_prefs.modern(): _arrange_bar()
	super._expand_bar_action_hits()

func _setting_choices(operation: String) -> Dictionary:
	return ui_prefs.order_choices(super._setting_choices(operation))

func _bookmark_caption(text: String, point: Vector3, size: int) -> void:
	if not ui_prefs.modern():
		super._bookmark_caption(text, point, size)
		return
	if size == 13 and not _buttons.is_empty() and _buttons.back().target == BookmarkMenu.LIST:
		var count := _label(text, Vector3(0.032, 0.025, 0.006), size, _buttons.back().node)
		super._back_filename(count, 0.09)
		return
	var label := _label(_fit_title(text, "", 0.94, size), point + Vector3(0, 0, 0.004), size)
	super._back_filename(label, 0.94)

func _back_filename(label: Label3D, width: float) -> void:
	if ui_prefs.modern(): width = Transport.title(self, label)
	super._back_filename(label, width)
	if ui_prefs.modern(): Transport.align_plate(label)

func _arrange_bar() -> void:
	_overflow.clear()
	Transport.header(self, false, not _volume_open)
	if _volume_open: return
	var found_recent := false
	for button in _buttons:
		match button.target:
			100: Transport.upper_icon(self, button, BarEditor.FOLDER_X)
			107: Transport.upper_icon(self, button, BarEditor.CLOSE_X)
		if not TARGETS.has(button.target): continue
		var key: String = TARGETS[button.target]
		var slot := ui_prefs.toolbar.find(key)
		var recent: bool = button.target == _recent_action
		if recent: found_recent = true
		var stopping: bool = button.target == CAPTURE_RECORD and _state.capture.get("recording", false)
		var under_depth: bool = slot >= 0 and _depth_open and absf(BarEditor.SLOT_X[slot] - _depth_x()) < 0.055
		if stopping and (under_depth or (slot < 0 and (not recent or _more))):
			Transport.place(button, Vector2(0.004, 0.11), Vector2(0.075, 0.066))
		elif slot >= 0:
			Transport.upper_icon(self, button, BarEditor.SLOT_X[slot])
		elif recent and not _more:
			# Move the original action rather than registering a duplicate hit.
			Transport.upper_icon(self, button, BarEditor.RECENT_X)
			_decoration(Vector2(0.026, 0.003), Vector2(BarEditor.RECENT_X, 0.178), ACCENT)
		else:
			button.node.visible = false
			_overflow[key] = button
	if not found_recent: _forget_recent()
	_glyph(MORE, "more", Vector2(BarEditor.MORE_X, 0.215), 0.078, _can_edit(), I18n.t("More"))
	Transport.upper_icon(self, _buttons.back(), BarEditor.MORE_X)
	if music_quick and music_quick.active:
		var hidden_in_more := _overflow.has(TARGETS[MUSIC_OPEN])
		if hidden_in_more != _more or not super._capture_popup_allowed() or has_expanded_library():
			music_quick.reset()
		elif music_quick.expanded and not _more:
			_draw_popup(_draw_music_strip)
	if _more:
		_buttons.back().base_color = SELECTED
		_draw_popup(_draw_overflow)

func _draw_overflow() -> void:
	var compact := _overflow.size() <= 2
	var lines := ceili(_overflow.size() / 4.0)
	var size := Vector2(0.55 + 0.28 * _overflow.size(), 0.18) if compact else Vector2(1.16, lines * 0.15 + 0.17)
	var centre := Vector2(0, 0.32 + size.y * 0.5)
	_overflow_bounds = Rect2(centre - size * 0.5, size)
	var panel := _quad(size, Vector3(centre.x, centre.y, 0), PANEL, 10)
	add_child(panel)
	_decorations.append(panel)
	_style_face(panel, Finish.SHELL)
	_block_rays(panel, size)
	var i := 0
	for key in LayoutPrefs.ACTIONS:
		if not _overflow.has(key): continue
		var button: Dictionary = _overflow[key]
		var columns := mini(4, _overflow.size() - (i / 4) * 4)
		var at := Vector2((i % 4 - (columns - 1) * 0.5) * 0.28, size.y * 0.5 - 0.098 - (i / 4) * 0.15)
		if compact: at = Vector2(-size.x * 0.5 + 0.157 + 0.28 * i, 0)
		button.node.reparent(panel, false)
		button.node.visible = true
		var tile_size := Vector2(0.264, 0.133)
		Transport.place(button, at, tile_size)
		button.node.mesh.size = tile_size
		button.node.material_override.set_shader_parameter("surface_size", tile_size)
		button.node.material_override.set_shader_parameter("corner_radius", 0.022)
		_style_face(button.node, Finish.BUTTON)
		if button.base_color.a == 0.0: button.base_color = TILE
		for child in button.node.get_children():
			if child is MeshInstance3D: child.position.y += 0.022
		button.rect.position += centre
		if button.target == MUSIC_OPEN and music_quick.active:
			music_quick.anchor = at + centre
			if music_quick.expanded:
				music_quick.draw_transport(Vector2(clampf(at.x, -0.25, 0.25), centre.y + size.y * 0.5 + 0.077), _state, true)
		var title := BarEditor.title(key)
		var caption := _label(_fit_title(title, "", 0.244, TEXT_BODY), Vector3(0, -0.032, 0.005), TEXT_BODY, button.node)
		caption.modulate = button.foreground if button.enabled else UiTheme.color("disabled_ink")
		i += 1
	var y := centre.y if compact else 0.397
	var edit_x := size.x * 0.5 - 0.328 if compact else 0.0
	_button(EDIT, I18n.t("Edit playback bar"), Vector2(edit_x, y), Vector2(0.395 if compact else 0.55, 0.082))
	_glyph(FOLD, "close", Vector2(size.x * 0.5 - 0.075, y), 0.08, true, I18n.t("Close"))

## Arc around the same eye and keep the existing surface's logical coordinates.
## Cinema and the attached library retain their calibrated placement.
func _place_upper_surface(surface: Node3D, rect: Rect2) -> void:
	var key := str(surface.get_meta("cinema_popup_key", ""))
	if "_draw_music_strip" in key:
		var half: float = music_quick.WIDTH * 0.5
		surface.set_meta("popup_anchor_bounds", Rect2(Vector2(-half, rect.position.y), Vector2(half * 2, rect.size.y)))
	elif "_draw_overflow" in key:
		# The music strip can extend past the edge of More. Keep the original
		# button under the same pointer as the strip opens and closes.
		surface.set_meta("popup_anchor_bounds", _overflow_bounds)
	var settings := section in [1, 2] and ("_draw_panel" in key or "_draw_adjustments" in key or "_draw_picture_panel" in key)
	if not ui_prefs.modern() or cinema_world_anchor or _layout_eye == null or not settings:
		super._place_upper_surface(surface, rect)
		return
	var bounds: Rect2 = surface.get_meta("popup_anchor_bounds", rect)
	var eye := to_global(_layout_eye)
	var anchor := panel_centre()
	var ray := to_global(anchor) - eye
	var distance := ray.length()
	if distance < 0.01: return
	var forward := ray.normalized()
	var up := global_basis * _layout_up
	var right := forward.cross(up).normalized()
	var scale_x := global_basis.x.length()
	var edge := to_global(Vector3(_bar_bounds().end.x, anchor.y, anchor.z)) - eye
	var angle := atan2(edge.dot(right), edge.dot(forward)) + atan2(bounds.size.x * scale_x * 0.5, distance) + atan2(SurfaceLayout.GAP_METRES * scale_x, distance)
	var point := eye + distance * (forward * cos(angle) + right * sin(angle))
	var pose := Transform3D(Basis.IDENTITY.scaled(global_basis.get_scale()), point)
	var mid := Vector2(bounds.get_center().x, bounds.end.y - 0.32)
	surface.global_transform = SurfaceLayout.facing(pose, eye, Vector3.ZERO, up).translated_local(-Vector3(mid.x, mid.y, 0))
	surface.set_meta("menu_surface_bounds", rect)
	composition_layout_changed.emit()
