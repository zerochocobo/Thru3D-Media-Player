extends "res://scripts/puzzle/puzzle_photo_menu.gd"
## Inherit the end of the photo chain, including all live model and gallery updates.
const LayoutPrefs := preload("res://scripts/modern_ui/preferences.gd")
const Transport := preload("res://scripts/modern_ui/transport.gd")
const BarEditor := preload("res://scripts/modern_ui/toolbar_editor.gd")
const PhotoActions := preload("res://scripts/modern_ui/photo_actions.gd")
const BAR_X := {
	PHOTO_GALLERY: -0.50, PHOTO_INSPECT: -0.41, PHOTO_ADJUST: -0.32, PHOTO_AUTOPLAY: -0.23,
	PHOTO_SPLAT: 0.32, PHOTO_TRANSLATION: 0.41,
}
## The movable buttons of the upper row. The library, closing, the layout and More stay where they are.
# A static map on the menu keeps its inherited scripts and textures alive at Godot exit.
var _bar_targets := bar_targets()

static func bar_targets() -> Dictionary:
	return {
		PHOTO_AUDIO: "photo.music", PHOTO_PUZZLE: "photo.puzzle", FAVORITE: "photo.favorite",
		PHOTO_SAVE: "photo.save", 108: "photo.recenter",
	}.merged(PhotoActions.targets())

var ui_prefs := LayoutPrefs.new()
var toolbar_editor := BarEditor.new()
var quick := PhotoActions.new(self)
var _more := false
var _overflow := {}
var _overflow_bounds := Rect2()
var _recent_action := NONE

func _ready() -> void:
	super()
	ui_prefs.layout_changed.connect(func(): _recent_action = NONE)

func bar_keys() -> Array: return ui_prefs.photo_toolbar

func tools_open() -> bool:
	return _more or toolbar_editor.opened()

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
	if not tools_open(): return super.navigate_back()
	_close_tools()
	refresh()
	return true

func refresh_values() -> void:
	if toolbar_editor.opened():
		_refresh_ms = Time.get_ticks_msec() + VALUES_REFRESH_MS
		return
	super.refresh_values()

func refresh_session_controls(force: bool = false) -> void:
	if not toolbar_editor.opened(): super.refresh_session_controls(force)

func _draw_menu() -> void:
	if not ui_prefs.modern() or section != 0 or not _adjustment.is_empty(): _close_tools()
	if toolbar_editor.opened():
		toolbar_editor.draw(self, 0)
		# A sender is waiting for the answer; the draft stays open underneath.
		CastPanel.draw(self, cast_state, toolbar_editor.cast_y(), false)
		return
	if get_meta("menu_capture_region", "") == "toolbar-editor":
		remove_meta("menu_capture_region")
		if is_instance_valid(device_status): device_status.visible = true
	super._draw_menu()

func _activate(target: int) -> void:
	if toolbar_editor.opened() and CastPanel.action(target).is_empty():
		toolbar_editor.press(target, ui_prefs)
		refresh()
		return
	if target in [Transport.MORE, Transport.EDIT, Transport.FOLD]:
		if not ui_prefs.modern(): return
		var open := not _more and target == Transport.MORE
		_reset_navigation()
		if target == Transport.EDIT: toolbar_editor.open(ui_prefs, true)
		else: _more = open
		refresh()
		return
	var was_open := _more
	var generation := _buttons_generation
	if _more and _overflow.get(_bar_targets.get(target, ""), {}).get("enabled", false): _recent_action = target
	_more = false
	if not PhotoActions.owns(target): super._activate(target)
	elif ui_prefs.modern(): quick.press(target)
	if was_open and not _more and visible and generation == _buttons_generation: refresh()

func _modern_finish() -> bool:
	return ui_prefs.modern()

func _draw() -> void:
	set_meta("ui_page", "photo")
	set_meta("ui_rendered", LayoutPrefs.CLASSIC)
	super._draw()

func _depth_span() -> Vector2:
	return DEPTH_SPAN + Vector2.ONE * Transport.POPUP_LIFT if ui_prefs.modern() else super._depth_span()

## Beside the strength rail, resting on the same line, instead of far above it.
func _photo_modes_at(alone: bool) -> Vector2:
	if not ui_prefs.modern(): return super._photo_modes_at(alone)
	return Vector2(DEPTH_X if alone else DEPTH_X - 0.237, 0.392)

func _back_filename(label: Label3D, width: float) -> void:
	if ui_prefs.modern(): width = Transport.title(self, label, true)
	super._back_filename(label, width)
	if ui_prefs.modern(): Transport.align_plate(label)

func _bar_action_x(target: int) -> float:
	if not ui_prefs.modern(): return super._bar_action_x(target)
	match target:
		100: return BarEditor.FOLDER_X
		107: return BarEditor.CLOSE_X
		PHOTO_LAYOUT: return BarEditor.SLOT_X[0] if _layout_shares() else (BarEditor.SLOT_X[0] + BarEditor.SLOT_X[1]) * 0.5
		PHOTO_RETURN, PHOTO_SHUFFLE: return BarEditor.SLOT_X[1]
	var slot := bar_keys().find(_bar_targets.get(target, ""))
	if slot >= 0: return BarEditor.SLOT_X[BarEditor.LAYOUT_PLACES + slot]
	return BarEditor.RECENT_X

## The layout has two places. A wall and fragments have a button for the next group, and a picture
## taken out of them one for the way back: that takes the second, where the name stands otherwise.
func _layout_shares() -> bool:
	return _bar_has_return() or int(_state.get("layout", 0)) in [2, 3]

func _expand_bar_action_hits() -> void:
	if not ui_prefs.modern(): super._expand_bar_action_hits()

func _draw_photo_music() -> void:
	if ui_prefs.modern(): music_quick.draw_entry(PHOTO_AUDIO, Vector2(_bar_action_x(PHOTO_AUDIO), 0.215), _state)
	else: super._draw_photo_music()

func _draw_layout_choice(layout: int, caption: String, enabled: bool) -> void:
	if not ui_prefs.modern():
		super._draw_layout_choice(layout, caption, enabled)
		return
	var centre := Vector2(_bar_action_x(PHOTO_LAYOUT), 0.215)
	var tip := I18n.t("Photo layout") + " · " + caption
	if _layout_shares():
		_round(PHOTO_LAYOUT, LAYOUT_ICONS[layout], centre, 0.08, enabled, false, tip)
		return
	const WIDTH := 0.178
	var name := caption.get_slice(" · ", 0)
	_button(PHOTO_LAYOUT, name, centre, Vector2(WIDTH, 0.078), enabled, LAYOUT_ICONS[layout])
	var button: Dictionary = _buttons.back()
	button.caption_grown = true
	var label: Label3D = button.node.get_child(0)
	label.position = Vector3(0.024, 0, 0.004)
	label.line_spacing = -4.0
	button.node.get_child(1).position = Vector3(BarEditor.SLOT_X[0] - centre.x, 0, 0.004)
	if text_width(name, TEXT_AUX) > WIDTH - 0.078 and "/" in name: label.text = name.get_slice("/", 0).strip_edges()
	if text_width(label.text, TEXT_AUX) <= WIDTH - 0.078 or not Transport.two_lines(self, label, label.text, WIDTH - 0.078, [TEXT_AUX, TEXT_AUX - 1]):
		_fit_label(label, WIDTH - 0.078)
	_tips[PHOTO_LAYOUT] = tip

func _draw_bar() -> void:
	super._draw_bar()
	if not ui_prefs.modern(): return
	set_meta("ui_rendered", LayoutPrefs.MODERN)
	if not _shortcuts_yield():
		quick.draw()
		_rest_shortcuts()
	Transport.header(self, true, not _shortcuts_yield())
	# One set of columns either side of the counter, and the second row under the right one.
	for button in _buttons:
		if button.target == PHOTO_PUZZLE and _shortcuts_yield(): button.node.visible = false # drawn after the rest of its row
		if BAR_X.has(button.target): Transport.place(button, Vector2(BAR_X[button.target], button.node.position.y), button.rect.size)

	if not _shortcuts_yield(): _arrange_shortcuts()

## A place the user filled never goes blank: what this image cannot use rests there, greyed.
func _rest_shortcuts() -> void:
	var drawn := _buttons.map(func(button: Dictionary) -> int: return button.target)
	for target in _bar_targets:
		var placed: bool = _bar_targets[target] in bar_keys() or target == _recent_action and not _more
		if placed and not target in drawn:
			Transport.rest(self, target, _bar_targets[target], I18n.t(PhotoActions.UNFIT) if _state.get("has_image", false) else "")
	if _layout_shares() and not PHOTO_RETURN in drawn and not PHOTO_SHUFFLE in drawn:
		var wall: bool = int(_state.get("layout", 0)) == 2
		_round(PHOTO_SHUFFLE, "photo_batch" if wall else "dice", Vector2(0, 0.215), 0.08, false, false, I18n.t("Next group" if wall else "Shuffle memories"))
		_buttons.back()["resting"] = true

func _arrange_shortcuts() -> void:
	_overflow.clear()
	if _bar_targets.get(_recent_action, "") in bar_keys(): _recent_action = NONE
	for button in _buttons:
		if button.target in [100, 107, PHOTO_RETURN, PHOTO_SHUFFLE] or button.target == PHOTO_LAYOUT and _layout_shares():
			Transport.upper_icon(self, button, _bar_action_x(button.target))
		if not _bar_targets.has(button.target): continue
		var key: String = _bar_targets[button.target]
		_mark_running(button)
		if key in bar_keys(): Transport.upper_icon(self, button, _bar_action_x(button.target))
		elif button.target == _recent_action and not _more:
			Transport.upper_icon(self, button, BarEditor.RECENT_X)
			_decoration(Vector2(0.026, 0.003), Vector2(BarEditor.RECENT_X, 0.178), ACCENT)
		else:
			button.node.visible = false
			_overflow[key] = button
	Transport.more(self, true, _more)
	var last: Node3D = _buttons.back().node
	if music_quick.active:
		if _overflow.has(_bar_targets[PHOTO_AUDIO]) != _more or _layout_open or _depth_open: music_quick.reset()
		elif music_quick.expanded and not _more:
			music_quick.draw_transport(Vector2(clampf(music_quick.anchor.x, -0.25, 0.25), 0.357), _state, true)
	if _more: _overflow_bounds = Transport.overflow(self, _overflow, LayoutPrefs.PHOTO_ACTIONS, "Edit image bar")
	# From the node, not from a count: the tiles of More have left the bar for the panel.
	for i in range(last.get_index() + 1, get_child_count()): get_child(i).set_meta("menu_capture_region", "photo_options")

## A filled face is for the button whose panel is open. What is on without one gets the mark.
func _mark_running(button: Dictionary) -> void:
	if button.target not in [FAVORITE, PHOTO_AUDIO, PHOTO_PUZZLE, PHOTO_SAVE] or button.base_color.a == 0.0 or button.base_color == TILE: return
	_quiet_face(button)
	button.foreground = UiTheme.color("text")
	_mark_active(button)

## Picture modes and the strip of pictures are as wide as the bar and open from it: they take the
## row's place. The layouts open from that row, so it stays.
func _shortcuts_yield() -> bool:
	return ui_prefs.modern() and (_mode_open or _gallery_open)

func _draw_photo_options() -> void:
	if not ui_prefs.modern() or not (_layout_open or _mode_open or _gallery_open):
		super._draw_photo_options()
		return
	if _shortcuts_yield():
		for button in _buttons:
			if absf(button.node.position.y - 0.215) < 0.03: button.node.visible = false
		if music_quick: music_quick.reset()
	var start := get_child_count()
	super._draw_photo_options()
	Transport.seat(self, start, Transport.POPUP_SEAT if _shortcuts_yield() else Transport.POPUP_ABOVE)
	for i in range(start, get_child_count()):
		get_child(i).set_meta("menu_capture_region", "photo_options")
