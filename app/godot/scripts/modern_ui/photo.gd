extends "res://scripts/puzzle/puzzle_photo_menu.gd"
## Inherit the end of the photo chain, including all live model and gallery updates.
const LayoutPrefs := preload("res://scripts/modern_ui/preferences.gd")
const Transport := preload("res://scripts/modern_ui/transport.gd")
const BAR_X := {
	PHOTO_GALLERY: -0.50, PHOTO_INSPECT: -0.41, PHOTO_ADJUST: -0.32, PHOTO_AUTOPLAY: -0.23,
	PHOTO_SPLAT: 0.32, PHOTO_TRANSLATION: 0.41,
}
var ui_prefs := LayoutPrefs.new()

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
	# Music grows to the left on its own surface. Return and next group are exclusive.
	match target:
		PHOTO_AUDIO: return -0.519
		100: return -0.415
		107: return -0.311
		PHOTO_LAYOUT: return -0.146
		PHOTO_RETURN, PHOTO_SHUFFLE: return 0.011
		PHOTO_PUZZLE: return 0.112
		108: return 0.213
		FAVORITE: return 0.314
		PHOTO_ONLINE: return 0.415
		PHOTO_SAVE: return 0.516
	return super._bar_action_x(target)

func _draw_layout_choice(layout: int, caption: String, enabled: bool) -> void:
	if not ui_prefs.modern():
		super._draw_layout_choice(layout, caption, enabled)
		return
	var centre := Vector2(_bar_action_x(PHOTO_LAYOUT), 0.215)
	_button(PHOTO_LAYOUT, _fit_title(caption, "", 0.145, TEXT_BODY), centre, Vector2(0.204, 0.084), enabled, LAYOUT_ICONS[layout])
	var button: Dictionary = _buttons.back()
	button.caption_grown = true
	button.node.get_child(0).position = Vector3(0.022, 0, 0.004)
	button.node.get_child(1).position = Vector3(-0.075, 0, 0.004)
	_tips[PHOTO_LAYOUT] = I18n.t("Photo layout") + " · " + caption

func _draw_bar() -> void:
	super._draw_bar()
	if not ui_prefs.modern(): return
	set_meta("ui_rendered", LayoutPrefs.MODERN)
	Transport.header(self, true, not _shortcuts_yield())
	# One set of columns either side of the counter, and the second row under the right one.
	for button in _buttons:
		if button.target == PHOTO_PUZZLE and _shortcuts_yield(): button.node.visible = false # drawn after the rest of its row
		if BAR_X.has(button.target): Transport.place(button, Vector2(BAR_X[button.target], button.node.position.y), button.rect.size)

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
