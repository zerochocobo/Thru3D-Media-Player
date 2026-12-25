extends RefCounted
const BarEditor := preload("res://scripts/modern_ui/toolbar_editor.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const I18n := preload("res://scripts/i18n.gd")
const MORE := 989570
const EDIT := 989571
const FOLD := 989572
const POPUP_LIFT := 0.19 # quick popups that rose from the main bar now start above the row of shortcuts
const POPUP_SEAT := 0.175 # bottom of a wide panel that takes the row of shortcuts' place
const POPUP_ABOVE := 0.30 # bottom of one opened from that row, which stays
## Shared title geometry for the two media hosts. Recompute on in-place updates.
static func title(menu: Node3D, label: Label3D, photo := false) -> float:
	var left := -0.522
	var right := 0.475 - 0.07 * (int(menu._state.get("watch_available", false)) + int(menu._state.get("hand_lock_available", false)))
	var capture: Dictionary = menu._state.get("capture", {})
	if not photo and (capture.get("recording", false) or capture.get("clip_busy", false)):
		right = -0.045
	var width := right - left - 0.018
	label.position.x = left
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	# The host has already cut the name to its own narrower bar. Fit the full name once,
	# so the next value refresh finds nothing to change.
	if not label.text.is_empty(): label.text = menu._fit_title(str(menu._state.get("title", "")), "", width, 15)
	return width

static func align_plate(label: Label3D) -> void:
	var plate: MeshInstance3D = label.get_meta("filename_plate")
	plate.position.x = (plate.mesh.size.x - 0.024) * 0.5

static func rail(menu: Node3D, size: Vector2, at: Vector2) -> void:
	var tray: MeshInstance3D = menu._quad(size, Vector3(at.x, at.y, 0), menu.PANEL, 10)
	tray.set_meta("menu_capture_priority", 1)
	menu.add_child(tray)
	menu._decorations.append(tray)
	menu._style_face(tray, menu.Finish.SHELL)
	tray.material_override.set_shader_parameter("corner_radius", size.y * 0.5)
	menu._block_rays(tray, size, size.y * 0.5)

static func upper_icon(menu: Node3D, button: Dictionary, x: float) -> void:
	place(button, Vector2(x, 0.215), Vector2(BarEditor.ICON_WIDTH, 0.092))
	quiet(menu, button)

## A function that is on is marked like a chosen page. The strong fill stays with play, the one
## main action of the bar.
static func quiet(menu: Node3D, button: Dictionary) -> void:
	if button.base_color == menu.TILE: menu._quiet_face(button)
	elif button.base_color == menu.ACCENT:
		button.base_color = menu.SELECTED
		button.foreground = menu.UiTheme.color("text")
		button.node.material_override.set_shader_parameter("surface_color", button.base_color)
		if not button.enabled: return
		for child in button.node.get_children():
			if child is Label3D: child.modulate = button.foreground
			elif child is MeshInstance3D and child.material_override is BaseMaterial3D: child.material_override.albedo_color = button.foreground

## A place the user filled never goes blank. What cannot be used now rests there, greyed, and says why.
static func rest(menu: Node3D, target: int, key: String, reason := "") -> void:
	var tip := I18n.t(Prefs.action(key)[1])
	if not reason.is_empty(): tip += "\n" + reason
	menu._round(target, Prefs.action(key)[0], Vector2(0, 0.215), 0.08, false, false, tip)
	menu._buttons.back()["hover_disabled"] = true
	menu._buttons.back()["resting"] = true

static func more(menu: Node3D, enabled: bool, opened: bool) -> void:
	menu._glyph(MORE, "more", Vector2(BarEditor.MORE_X, 0.215), 0.078, enabled, I18n.t("More"))
	upper_icon(menu, menu._buttons.back(), BarEditor.MORE_X)
	if opened: menu._buttons.back().base_color = menu.SELECTED

## What the bar has no place for, as tiles above it: [entries] are the buttons by their keys, in the
## order of [actions]. More to a line rather than more lines, so the panel stays low over the picture.
static func overflow(menu: Node3D, entries: Dictionary, actions: Dictionary, edit: String) -> Rect2:
	var count := entries.size()
	var compact := count <= 2
	var across := 4 if count <= 8 else 6 if count <= 18 else 7
	var lines := ceili(count / float(across))
	var pitch := Vector2(1.12 / across, 0.15 if across == 4 else 0.12)
	var tile_size := Vector2(pitch.x - 0.012, pitch.y - 0.012) if not compact else Vector2(0.264, 0.133)
	var size := Vector2(0.55 + 0.28 * count, 0.18) if compact else Vector2(1.16, lines * pitch.y + 0.158)
	var centre := Vector2(0, 0.32 + size.y * 0.5)
	var panel: MeshInstance3D = menu._quad(size, Vector3(centre.x, centre.y, 0), menu.PANEL, 10)
	menu.add_child(panel)
	menu._decorations.append(panel)
	menu._style_face(panel, menu.Finish.SHELL)
	menu._block_rays(panel, size)
	var music: RefCounted = menu.music_quick
	var i := 0
	for key in actions:
		if not entries.has(key): continue
		var button: Dictionary = entries[key]
		var columns := mini(across, count - (i / across) * across) if lines == 1 else across
		var at := Vector2((i % across - (columns - 1) * 0.5) * pitch.x, size.y * 0.5 - 0.022 - pitch.y * 0.5 - (i / across) * pitch.y)
		if compact: at = Vector2(-size.x * 0.5 + 0.157 + 0.28 * i, 0)
		button.node.reparent(panel, false)
		button.node.visible = true
		place(button, at, tile_size)
		button.node.mesh.size = tile_size
		button.node.material_override.set_shader_parameter("surface_size", tile_size)
		button.node.material_override.set_shader_parameter("corner_radius", 0.022)
		menu._style_face(button.node, menu.Finish.BUTTON)
		quiet(menu, button)
		button.rect.position += centre
		if music and music.active and button.target == music.open_target:
			music.anchor = at + centre
			if music.expanded:
				music.draw_transport(Vector2(clampf(at.x, -0.25, 0.25), centre.y + size.y * 0.5 + 0.077), menu._state, true)
		tile_name(menu, button, I18n.t(Prefs.action(key)[1]))
		i += 1
	var y := centre.y if compact else 0.397
	var edit_x := size.x * 0.5 - 0.328 if compact else 0.0
	menu._button(EDIT, I18n.t(edit), Vector2(edit_x, y), Vector2(0.395 if compact else 0.55, 0.082))
	menu._glyph(FOLD, "close", Vector2(size.x * 0.5 - 0.075, y), 0.08, true, I18n.t("Close"))
	return Rect2(centre - size * 0.5, size)

## The dot of a function that is on follows its icon.
static func seat_mark(button: Dictionary) -> void:
	if not button.has("on_mark"): return
	var icon: MeshInstance3D = button.node.get_child(1)
	button.on_mark.position.y = icon.position.y - icon.mesh.size.y * 0.5 - 0.0045

## Sets [text] on two lines, broken at the space that leaves them most alike (Korean would otherwise break
## inside a word), at the first of [sizes] that fits, the last a little narrower if need be.
static func two_lines(menu: Node3D, label: Label3D, text: String, room: float, sizes: Array) -> bool:
	var best := PackedStringArray()
	var least := INF
	for at in text.length():
		if text[at] != " ": continue
		var lines := PackedStringArray([text.left(at), text.substr(at + 1)])
		var width := maxf(menu.text_width(lines[0], sizes.back()), menu.text_width(lines[1], sizes.back()))
		if width < least: least = width; best = lines
	if best.is_empty() or least * 0.86 > room: return false
	for size in sizes:
		var width := maxf(menu.text_width(best[0], size), menu.text_width(best[1], size))
		if width > room and size != sizes.back(): continue
		menu.set_label_size(label, size)
		label.pixel_size *= minf(1.0, room / width)
		label.text = "\n".join(best)
		return true
	return false

## The name on a tile under its icon. One that runs longer than the tile goes on a second line, a
## little smaller, and the icon makes room: shrinking it to one line left German and Spanish unreadable.
static func tile_name(menu: Node3D, button: Dictionary, text: String) -> void:
	const BREAKS := TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	var small: int = menu.TEXT_AUX - 2
	var tile: Vector2 = button.node.mesh.size
	var room := tile.x - 0.012
	var icon: MeshInstance3D = button.node.get_child(1)
	var name: Label3D = button.node.get_child(0)
	name.text = text
	name.position = Vector3(0, -tile.y * 0.25, 0.005)
	name.modulate = button.foreground if button.enabled else menu.UiTheme.color("disabled_ink")
	icon.position.y = tile.y * 0.16
	seat_mark(button)
	# A single word, or Chinese and Japanese without spaces, breaks badly: that stays whole while it can.
	for size in [menu.TEXT_BODY, menu.TEXT_AUX] + ([menu.TEXT_AUX - 1, small] if not " " in text else []):
		if menu.text_width(text, size) > room: continue
		menu.set_label_size(name, size)
		if size != menu.TEXT_BODY: button["caption_grown"] = true
		return
	icon.position.y = tile.y * 0.25
	seat_mark(button)
	name.position.y = -tile.y * 0.22
	name.line_spacing = -4.0
	button["caption_grown"] = true
	if two_lines(menu, name, text, room, [menu.TEXT_AUX, menu.TEXT_AUX - 1, small]): return
	name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	for size in [menu.TEXT_AUX, menu.TEXT_AUX - 1, small]:
		menu.set_label_size(name, size)
		name.width = room / name.pixel_size
		var line: float = name.font.get_height(name.font_size)
		if name.font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_CENTER, name.width, name.font_size, -1, BREAKS).y <= line * 2.1: return

static func place(button: Dictionary, centre: Vector2, size: Vector2) -> void:
	button.node.position.x = centre.x
	button.node.position.y = centre.y
	button.rect = Rect2(centre - size * 0.5, size)

## Moves what was drawn from child [from] on, as one, to stand on [bottom].
static func seat(menu: Node3D, from: int, bottom: float) -> void:
	var low := INF
	for i in range(from, menu.get_child_count()):
		var node := menu.get_child(i)
		if node is MeshInstance3D and node.mesh is QuadMesh: low = minf(low, node.position.y - node.mesh.size.y * 0.5)
	if not is_finite(low): return
	for button in menu._buttons:
		if button.node.get_parent() == menu and button.node.get_index() >= from: button.rect.position.y += bottom - low
	for i in range(from, menu.get_child_count()): menu.get_child(i).position.y += bottom - low

static func header(menu: Node3D, photo := false, show_actions := true) -> void:
	menu._backdrop.material_override.set_shader_parameter("corner_radius", 0.066)
	menu._title.modulate = menu.UiTheme.color("text")
	if show_actions: rail(menu, Vector2(1.16, 0.108), Vector2(0, 0.215))
	if show_actions:
		for x in [(BarEditor.CLOSE_X + BarEditor.SLOT_X.front()) * 0.5, (BarEditor.MORE_X + BarEditor.SLOT_X.back()) * 0.5]:
			menu._decoration(Vector2(0.0016, 0.041), Vector2(x, 0.215), menu.UiTheme.color("divider"))
	if not photo:
		# Quiet separators leave transport and slider hit areas intact.
		for x in [-0.176, 0.18]:
			menu._decoration(Vector2(0.0016, 0.045), Vector2(x, 0.025), menu.UiTheme.color("divider"))
		return
	for button in menu._buttons:
		if button.target == menu.PHOTO_LAYOUT and not button.node.get_child(0).text.is_empty(): button.node.material_override.set_shader_parameter("corner_radius", button.rect.size.y * 0.5)
		elif button.node.get_parent() == menu and button.node.position.y > -0.1 and button.node.position.y < (0.22 if show_actions else 0.14): quiet(menu, button)
