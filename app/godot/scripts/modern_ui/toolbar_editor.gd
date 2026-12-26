extends RefCounted
## The same editor is drawn in Display and over the bar it is about, the video's or the images'. Its
## targets never overlap live playback commands, including double-tap volume and seek.
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const I18n := preload("res://scripts/i18n.gd")
const Chrome := preload("res://scripts/modern_ui/library_chrome.gd")
const SLOT := 989600
const ACTION := 989620
const EMPTY := 989660
const RESET := 989661
const CANCEL := 989662
const APPLY := 989663
const FOLDER_X := -0.522
const CLOSE_X := -0.426
const SLOT_X := [-0.322, -0.230, -0.138, -0.046, 0.046, 0.138, 0.230, 0.322]
const MORE_X := 0.426
const RECENT_X := 0.522
const ICON_WIDTH := 0.086
## Any flatter and the layers take it for a bar, whose layer is less sharp than a panel's.
const BOARD := Vector2(1.42, 1.022)
const PHOTO_BOARD := Vector2(1.25, 0.82)
## The first places of the image bar, taken by the photo layout (preferences.gd).
const LAYOUT_PLACES := 2
## One line of actions per group, its name in the margin on the left.
const EDGE := 0.025
const FIRST := 0.242
const PITCH := Vector2(0.1745, 0.112)
const TILE := Vector2(0.1645, 0.104)
var draft: Array = []
var selected := -1
var photo := false

func board() -> Vector2: return PHOTO_BOARD if photo else BOARD
## Centre of a cast request above the board, clear of its top edge.
func cast_y() -> float: return 0.57 if photo else 0.626
func actions() -> Dictionary: return Prefs.PHOTO_ACTIONS if photo else Prefs.ACTIONS
func groups() -> Array: return Prefs.PHOTO_GROUPS if photo else Prefs.GROUPS
func places() -> Array: return SLOT_X.slice(LAYOUT_PLACES) if photo else SLOT_X

func opened() -> bool:
	return not draft.is_empty()

func open(prefs: RefCounted, images := false) -> void:
	photo = images
	draft = (prefs.photo_toolbar if photo else prefs.toolbar).duplicate()
	selected = -1

func cancel() -> void:
	draft.clear()
	selected = -1

func press(target: int, prefs: RefCounted) -> void:
	if not opened(): return
	if target >= SLOT and target < SLOT + draft.size():
		var next := target - SLOT
		if selected >= 0 and selected != next:
			var previous: String = draft[selected]
			draft[selected] = draft[next]
			draft[next] = previous
		selected = next if selected < 0 else -1
	elif target >= ACTION and target < ACTION + actions().size() and selected >= 0:
		var key: String = actions().keys()[target - ACTION]
		var old := draft.find(key)
		if old >= 0: draft[old] = draft[selected]
		draft[selected] = key
		selected = -1
	elif target == EMPTY and selected >= 0:
		draft[selected] = ""
		selected = -1
	elif target == RESET:
		draft = (Prefs.DEFAULT_PHOTO_BAR if photo else Prefs.DEFAULT_BAR).duplicate()
		selected = -1
	elif target == CANCEL:
		cancel()
	elif target == APPLY:
		var result := draft.duplicate()
		cancel()
		prefs.apply_toolbar(result, photo)

static func icon(key: String) -> String:
	return "plus" if key.is_empty() else Prefs.action(key)[0]

static func title(key: String) -> String:
	return I18n.t("Empty slot" if key.is_empty() else Prefs.action(key)[1])

func draw(menu: Node3D, centre: float) -> void:
	menu._clear_layout()
	menu._backdrop.visible = true
	var size := board()
	var top := size.y * 0.5
	menu._set_backdrop(size, Vector2(centre, 0))
	menu.set_meta("menu_capture_region", "toolbar-editor")
	menu.set_meta("ui_page", "toolbar_editor")
	menu.set_meta("ui_rendered", Prefs.MODERN)
	if is_instance_valid(menu.device_status): menu.device_status.visible = false
	var guidance := I18n.t("Select a slot") if selected < 0 else title(draft[selected])
	var heading: Label3D = menu._label(I18n.t("Edit image bar" if photo else "Edit playback bar") + "  ·  " + guidance, Vector3(centre, top - 0.062, 0.005), menu.TEXT_PAGE_TITLE)
	heading.font = menu.ui_bold_font()
	for pair in [["folder", FOLDER_X], ["close", CLOSE_X], ["more", MORE_X]]:
		menu._icon(pair[0], Vector3(centre + pair[1], top - 0.17, 0.006), 0.038, menu.MUTED)
	if photo: _draw_layout_places(menu, Vector2(centre, top - 0.17))
	for i in draft.size():
		var key: String = draft[i]
		menu._button(SLOT + i, "", Vector2(centre + places()[i], top - 0.17), Vector2(ICON_WIDTH, 0.09), true, icon(key), selected == i)
		menu._tips[SLOT + i] = title(key)
		var slot: Dictionary = menu._buttons.back()
		slot.node.material_override.set_shader_parameter("corner_radius", slot.rect.size.x * 0.5)
		if selected == i:
			load("res://scripts/modern_ui/transport.gd").quiet(menu, slot)
			menu._style_face(slot.node, menu.Finish.CURRENT_CHOICE)
	menu._decoration(Vector2(size.x - EDGE * 2.0, 0.002), Vector2(centre, top - 0.237), menu.UiTheme.color("divider"))
	var i := 0
	var left := centre - size.x * 0.5 + EDGE
	for line in groups().size():
		var y := top - 0.306 - line * PITCH.y
		var name: Label3D = menu._label(I18n.t(groups()[line][0]), Vector3(left, y, 0.005), menu.TEXT_AUX)
		name.modulate = menu.MUTED
		name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		name.width = (FIRST - TILE.x * 0.5 - 0.012) / name.pixel_size
		for column in int(groups()[line][1]):
			_draw_action(menu, i, Vector2(left + FIRST + column * PITCH.x, y))
			i += 1
	var foot := 0.087 - top
	var wide := Vector2(0.36 if not photo else 0.35, 0.086)
	var narrow := Vector2(0.22 if not photo else 0.19, 0.086)
	for item in [[EMPTY, "Move to More", 0.5, selected >= 0 and not draft[selected].is_empty(), "more"], [RESET, "Restore defaults", 1.5, true, "refresh"]]:
		menu._button(item[0], I18n.t(item[1]), Vector2(left + wide.x * item[2] + (0.01 if item[0] == RESET else 0.0), foot), wide, item[3], item[4])
		menu._buttons.back().base_color = Color(menu.TILE, 0.32)
	var right := centre + size.x * 0.5 - EDGE
	menu._button(CANCEL, I18n.t("Cancel"), Vector2(right - narrow.x * 1.5 - 0.03, foot), narrow)
	menu._button(APPLY, I18n.t("Done"), Vector2(right - narrow.x * 0.5, foot), narrow, true, "", true)
	for button in menu._buttons:
		if button.target in [EMPTY, RESET, CANCEL, APPLY]: Chrome.action(menu, button, [])
	menu._update_highlights()

## The photo layout keeps its two places: shown, not offered.
func _draw_layout_places(menu: Node3D, at: Vector2) -> void:
	var centre := at + Vector2((SLOT_X[0] + SLOT_X[1]) * 0.5, 0)
	var size := Vector2(SLOT_X[1] - SLOT_X[0] + ICON_WIDTH, 0.066)
	menu._decoration(size, centre, Color(menu.TILE, 0.45))
	menu._decorations.back().material_override.set_shader_parameter("corner_radius", size.y * 0.5)
	menu._icon("image", Vector3(at.x + SLOT_X[0], at.y, 0.006), 0.034, menu.MUTED)
	var name: Label3D = menu._label(I18n.t("Photo layout"), Vector3(at.x + SLOT_X[1] - 0.009, at.y, 0.006), menu.TEXT_AUX)
	name.modulate = menu.MUTED
	name.line_spacing = -4.0
	if menu.text_width(name.text, menu.TEXT_AUX) > 0.104 and \
			not load("res://scripts/modern_ui/transport.gd").two_lines(menu, name, name.text, 0.104, [menu.TEXT_AUX, menu.TEXT_AUX - 1]):
		menu._fit_label(name, 0.104)

func _draw_action(menu: Node3D, index: int, at: Vector2) -> void:
	var key: String = actions().keys()[index]
	menu._button(ACTION + index, " ", at, TILE, selected >= 0, icon(key))
	load("res://scripts/modern_ui/transport.gd").tile_name(menu, menu._buttons.back(), title(key))
	menu._tips[ACTION + index] = title(key)
	if draft.has(key): menu._icon("check", Vector3(0.063, 0.031, 0.005), 0.025, menu.ACCENT, menu._buttons.back().node)
