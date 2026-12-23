extends RefCounted
## The same editor is drawn in Display and in the video menu. Its targets never
## overlap live playback commands, including double-tap volume and seek.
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
const BOARD := Vector2(1.30, 0.85)
## Centre of a cast request above the board, clear of its top edge.
const CAST_Y := 0.54
var draft: Array = []
var selected := -1

func opened() -> bool:
	return not draft.is_empty()

func open(prefs: RefCounted) -> void:
	draft = prefs.toolbar.duplicate()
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
	elif target >= ACTION and target < ACTION + Prefs.ACTIONS.size() and selected >= 0:
		var key: String = Prefs.ACTIONS.keys()[target - ACTION]
		var old := draft.find(key)
		if old >= 0: draft[old] = draft[selected]
		draft[selected] = key
		selected = -1
	elif target == EMPTY and selected >= 0:
		draft[selected] = ""
		selected = -1
	elif target == RESET:
		draft = Prefs.DEFAULT_BAR.duplicate()
		selected = -1
	elif target == CANCEL:
		cancel()
	elif target == APPLY:
		var result := draft.duplicate()
		cancel()
		prefs.apply_toolbar(result)

static func icon(key: String) -> String:
	return Prefs.ACTIONS[key][0] if Prefs.ACTIONS.has(key) else "plus"

static func title(key: String) -> String:
	return I18n.t(Prefs.ACTIONS[key][1] if Prefs.ACTIONS.has(key) else "Empty slot")

func draw(menu: Node3D, centre: float) -> void:
	menu._clear_layout()
	menu._backdrop.visible = true
	menu._set_backdrop(BOARD, Vector2(centre, 0))
	menu.set_meta("menu_capture_region", "toolbar-editor")
	menu.set_meta("ui_page", "toolbar_editor")
	menu.set_meta("ui_rendered", Prefs.MODERN)
	if is_instance_valid(menu.device_status): menu.device_status.visible = false
	var guidance := I18n.t("Select a slot") if selected < 0 else title(draft[selected])
	var heading: Label3D = menu._label(I18n.t("Edit playback bar") + "  ·  " + guidance, Vector3(centre, 0.36, 0.005), menu.TEXT_PAGE_TITLE)
	heading.font = menu.ui_bold_font()
	for pair in [["folder", FOLDER_X], ["close", CLOSE_X], ["more", MORE_X]]:
		menu._icon(pair[0], Vector3(centre + pair[1], 0.242, 0.006), 0.038, menu.MUTED)
	for i in draft.size():
		var key: String = draft[i]
		menu._button(SLOT + i, "", Vector2(centre + SLOT_X[i], 0.242), Vector2(ICON_WIDTH, 0.09), true, icon(key), selected == i)
		menu._tips[SLOT + i] = title(key)
		var slot: Dictionary = menu._buttons.back()
		slot.node.material_override.set_shader_parameter("corner_radius", slot.rect.size.x * 0.5)
		if selected == i:
			load("res://scripts/modern_ui/transport.gd").quiet(menu, slot)
			menu._style_face(slot.node, menu.Finish.CURRENT_CHOICE)
	menu._decoration(Vector2(1.20, 0.002), Vector2(centre, 0.167), menu.UiTheme.color("divider"))
	for i in Prefs.ACTIONS.size():
		var key: String = Prefs.ACTIONS.keys()[i]
		var x := centre + (i % 5 - 2) * 0.244
		var y := 0.085 - (i / 5) * 0.128
		var text := title(key)
		menu._button(ACTION + i, menu._fit_title(text, "", 0.216, menu.TEXT_BODY), Vector2(x, y),
			Vector2(0.23, 0.112), selected >= 0, icon(key))
		menu._tips[ACTION + i] = text
		if draft.has(key):
			var node: Node3D = menu._buttons.back().node
			menu._icon("check", Vector3(0.085, 0.028, 0.005), 0.025, menu.ACCENT, node)
	menu._button(EMPTY, I18n.t("Move to More"), Vector2(centre - 0.18, -0.185),
		Vector2(0.32, 0.09), selected >= 0 and not draft[selected].is_empty(), "more")
	menu._buttons.back().base_color = Color(menu.TILE, 0.32)
	menu._button(RESET, I18n.t("Restore defaults"), Vector2(centre + 0.18, -0.185), Vector2(0.32, 0.09), true, "refresh")
	menu._buttons.back().base_color = Color(menu.TILE, 0.32)
	menu._button(CANCEL, I18n.t("Cancel"), Vector2(centre - 0.18, -0.327), Vector2(0.32, 0.09))
	menu._button(APPLY, I18n.t("Done"), Vector2(centre + 0.18, -0.327), Vector2(0.32, 0.09), true, "", true)
	for button in menu._buttons:
		if button.target in [EMPTY, RESET, CANCEL, APPLY]: Chrome.action(menu, button, [])
	menu._update_highlights()
