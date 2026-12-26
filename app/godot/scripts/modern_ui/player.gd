extends "res://scripts/player_menu.gd"
## The existing menu still owns playback, capabilities, tooltips, live updates
## and dispatch. Only the placement of registered actions changes.
const LayoutPrefs := preload("res://scripts/modern_ui/preferences.gd")
const Transport := preload("res://scripts/modern_ui/transport.gd")
const BarEditor := preload("res://scripts/modern_ui/toolbar_editor.gd")
const QuickActions := preload("res://scripts/modern_ui/quick_actions.gd")
const MORE := Transport.MORE
const EDIT := Transport.EDIT
const FOLD := Transport.FOLD
# A static map on the menu keeps its inherited scripts and textures alive at Godot exit.
var _bar_targets := bar_targets()

static func bar_targets() -> Dictionary:
	return {
		BookmarkMenu.LIST: "video.bookmarks", FAVORITE: "video.favorite", 108: "video.recenter",
		PICTURE_OPEN: "video.picture", CAPTURE_PICTURE: "video.screenshot", CAPTURE_RECORD: "video.record",
		PIP: "video.pip",
		MUSIC_OPEN: "video.music", DANMAKU_OPEN: "video.danmaku", DiscPanel.BUTTON: "video.disc",
	}.merged(QuickActions.targets())

var ui_prefs := LayoutPrefs.new()
var toolbar_editor := BarEditor.new()
var quick := QuickActions.new(self)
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
	if not _more or not _bar_targets.has(target): return
	var entry: Dictionary = _overflow.get(_bar_targets[target], {})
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
		elif _bar_targets[_recent_action] in ui_prefs.toolbar:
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
		CastPanel.draw(self, cast_state, toolbar_editor.cast_y(), false)
		if scene_overlay: apply_scene_overlay()
		return
	if get_meta("menu_capture_region", "") == "toolbar-editor":
		remove_meta("menu_capture_region")
		if is_instance_valid(device_status): device_status.visible = true
	super._draw_menu()

func refresh_session_controls(force: bool = false) -> void:
	if not toolbar_editor.opened(): super.refresh_session_controls(force)

func tools_open() -> bool:
	return _more or toolbar_editor.opened()

func bar_keys() -> Array: return ui_prefs.toolbar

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
	if not QuickActions.owns(target): super._activate(target)
	elif ui_prefs.modern() and not clone_panel.opened:
		_danmaku_open = false
		_pip_open = false
		quick.press(target)
	# Some instantaneous operations only emit a signal.
	if was_open and not _more and visible and generation == _buttons_generation: refresh()

## The bar under this panel already shows the volume and the subtitles.
func _playback_summary() -> String:
	return "" if ui_prefs.modern() else super._playback_summary()

func _shortcut_x(target: int) -> float:
	var slot := ui_prefs.toolbar.find(_bar_targets[target])
	if slot >= 0: return BarEditor.SLOT_X[slot]
	return BarEditor.RECENT_X if target == _recent_action and not _more else BarEditor.MORE_X

func _draw_bar_shortcuts(show_bookmarks: bool) -> void:
	super._draw_bar_shortcuts(show_bookmarks)
	if not ui_prefs.modern(): return
	quick.draw()

## A place the user filled never goes blank: what this film cannot use rests there, greyed.
func _rest_shortcuts() -> void:
	var drawn := _buttons.map(func(button: Dictionary) -> int: return button.target)
	for target in _bar_targets:
		if not _bar_targets[target] in ui_prefs.toolbar or target in drawn: continue
		var reason := I18n.t("Unavailable for this video")
		if target == MUSIC_OPEN: reason = I18n.t("Play music during video") + ": " + I18n.t("Off")
		Transport.rest(self, target, _bar_targets[target], reason if _state.get("has_video", false) else "")

func _bar_content_key() -> String:
	return super._bar_content_key() + (quick.state_key() if ui_prefs.modern() else "")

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

## A panel as wide as the bar and opened from it takes the row's place: close to its button, and lower
## over the film. The picture panel opens from the row, and a failed film needs the row's folder and close.
func _shortcuts_yield() -> bool:
	if super._shortcuts_yield(): return true
	if not ui_prefs.modern() or _failure_open: return false
	return _mode_open or _subtitle_open or _audio_open or (_settings_open() and not editing_picture())

func _depth_span() -> Vector2:
	return super._depth_span() + (Vector2.ONE * Transport.POPUP_LIFT if ui_prefs.modern() else Vector2.ZERO)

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
	Transport.header(self, false, not _shortcuts_yield())
	if _shortcuts_yield(): return
	_rest_shortcuts() # once the bookmarks, the last of the row, are there
	var found_recent := false
	for button in _buttons:
		match button.target:
			100: Transport.upper_icon(self, button, BarEditor.FOLDER_X)
			107: Transport.upper_icon(self, button, BarEditor.CLOSE_X)
		if not _bar_targets.has(button.target): continue
		var key: String = _bar_targets[button.target]
		var slot := ui_prefs.toolbar.find(key)
		var recent: bool = button.target == _recent_action
		if recent: found_recent = true
		_mark_running(button)
		var stopping: bool = button.target == CAPTURE_RECORD and _state.get("capture", {}).get("recording", false)
		if stopping and slot < 0 and (not recent or _more):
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
	Transport.more(self, _can_edit(), _more)
	if music_quick and music_quick.active:
		var hidden_in_more := _overflow.has(_bar_targets[MUSIC_OPEN])
		if hidden_in_more != _more or not super._capture_popup_allowed() or has_expanded_library():
			music_quick.reset()
		elif music_quick.expanded and not _more:
			_draw_popup(_draw_music_strip)
	if _more: _draw_popup(_draw_overflow)

## A filled face is for the button whose panel is open. What runs without one is marked as on.
func _mark_running(button: Dictionary) -> void:
	var opened: Variant = {PIP: _pip_open, DANMAKU_OPEN: _danmaku_open, FAVORITE: false, MUSIC_OPEN: false}.get(button.target)
	if opened != false or button.base_color.a == 0.0 or button.base_color == TILE: return
	_quiet_face(button)
	button.foreground = UiTheme.color("text")
	_mark_active(button)

func _draw_overflow() -> void:
	_overflow_bounds = Transport.overflow(self, _overflow, LayoutPrefs.ACTIONS, "Edit playback bar")

## Which part of a panel stands over the bar. Every panel opens in front, where the bar already is:
## nothing asks for a turn of the head, or ends up in a wall beside the seat.
func _place_upper_surface(surface: Node3D, rect: Rect2) -> void:
	var key := str(surface.get_meta("cinema_popup_key", ""))
	if "_draw_music_strip" in key:
		var half: float = music_quick.WIDTH * 0.5
		surface.set_meta("popup_anchor_bounds", Rect2(Vector2(-half, rect.position.y), Vector2(half * 2, rect.size.y)))
	elif "_draw_overflow" in key:
		# The music strip can extend past the edge of More. Keep the original
		# button under the same pointer as the strip opens and closes.
		surface.set_meta("popup_anchor_bounds", _overflow_bounds)
	super._place_upper_surface(surface, rect)
