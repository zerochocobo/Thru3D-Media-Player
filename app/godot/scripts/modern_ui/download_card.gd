extends RefCounted
## A downloadable model as one card: its name, what it costs or how far it is, and the one thing
## pressing it does. The same card stands in the settings, the player's panel and the tools.
## A view is {"id", "title", "state", "bytes", "percent", "problem", "recommended", "removable", "hint"};
## states are missing, loading, failed, ready, current and remove. Presses go out through the menu's
## choices as [key, id | "stop" | "remove_<id>" | "erase" | "keep"].
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const PAD := 0.026
const SIDE := 0.052

static func megabytes(bytes: int) -> String: return "%d MB" % ceili(bytes / 1000000.0)

static func line(view: Dictionary) -> String:
	if view.has("caption"): return str(view.caption) # Nothing to download: it says for itself what it is.
	match str(view.state):
		"loading": return str(view.get("note", "%d%%" % int(view.get("percent", 0)))) + " · " + megabytes(int(view.bytes))
		"failed": return I18n.t(str(view.problem)) + " · " + megabytes(int(view.bytes))
		"remove": return I18n.t("Remove this download?")
		"current": return I18n.t("In use")
		"ready": return I18n.t(str(view.problem)) if not str(view.get("problem", "")).is_empty() else I18n.t("Downloaded")
	return I18n.t("Download") + " · " + megabytes(int(view.bytes))

static func draw(menu: Node3D, area: Rect2, view: Dictionary, key: String) -> void:
	var state := str(view.state)
	var pressable := state in ["missing", "failed", "ready"]
	var centre := area.get_center()
	var target: int = menu.choices._button({"kind": "choose", "key": key, "value": view.id}, "", centre, area.size, null, false)
	var button: Dictionary = menu._buttons.back()
	var node: MeshInstance3D = button.node
	menu._style_face(node, menu.Finish.FIELD)
	button.base_color = menu.SELECTED if state == "current" else menu._card_fill()
	node.material_override.set_shader_parameter("surface_color", button.base_color)
	node.material_override.set_shader_parameter("corner_radius", 0.022)
	button.enabled = pressable; button["fixed_current"] = not pressable
	button["caption_grown"] = true; button["fixed_ink"] = true
	if not str(view.get("hint", "")).is_empty(): menu._tips[target] = str(view.hint)
	var sides := []
	match state:
		"loading": sides = [["close", "stop", "Cancel"]]
		"remove": sides = [["close", "keep", "Cancel"], ["trash", "erase", "Remove"]]
		_:
			if view.get("removable", false): sides = [["trash", "remove_" + str(view.id), "Remove"]]
			if view.get("editable", false): sides.append(["edit", "edit_" + str(view.id), "Edit"])
	# What pressing the card does stands at its right end; the smaller buttons take their place before it.
	var mark: String = {"missing": "download", "failed": "refresh", "current": "check"}.get(state, "")
	if not str(view.get("mark", "")).is_empty(): mark = str(view.mark)
	var left := -area.size.x * 0.5 + PAD
	var right := area.size.x * 0.5 - PAD
	if not mark.is_empty():
		_ink(menu._icon(mark, Vector3(right - 0.016, 0, 0.004), 0.034, menu.ACCENT if state != "failed" else UiTheme.color("danger"), node))
		right -= 0.044
	for side: Array in sides:
		var x := centre.x + right - SIDE * 0.5
		menu.choices._button({"kind": "choose", "key": key, "value": side[1]}, "", Vector2(x, centre.y), Vector2.ONE * SIDE)
		var small: Dictionary = menu._buttons.back()
		small.base_color = Color(menu.TILE, 0.0)
		small.node.position.z = 0.014
		small.node.material_override.set_shader_parameter("surface_color", small.base_color)
		small.node.material_override.set_shader_parameter("corner_radius", SIDE * 0.5)
		small.node.material_override.render_priority = 15
		var ink: Color = UiTheme.color("danger") if side[1] == "erase" else menu.MUTED
		_ink(menu._icon(side[0], Vector3(0, 0, 0.004), 0.030, ink, small.node), 16)
		small["fixed_ink"] = true
		menu._tips[small.target] = I18n.t(side[2])
		right -= SIDE + 0.006
	var room := right - left
	var name := str(view.title)
	var pill := I18n.t("Recommended") if view.get("recommended", false) else ""
	var pill_width: float = menu.text_width(pill, menu.TEXT_AUX) + 0.026 if not pill.is_empty() else 0.0
	var title: Label3D = menu._label(name, Vector3(left, 0.021, 0.004), menu.TEXT_BODY, node)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; title.font = menu.ui_bold_font(); title.render_priority = 14
	menu._fit_label(title, room - (pill_width + 0.012 if pill_width > 0.0 else 0.0))
	if pill_width > 0.0:
		var x: float = left + title.font.get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, title.font_size).x * title.pixel_size + 0.012
		var plate: MeshInstance3D = menu._tray(Rect2(x, 0.007, pill_width, 0.029), 14, node, 0.004, menu.ACCENT)
		plate.material_override.render_priority = 14
		var words: Label3D = menu._label(pill, Vector3(x + pill_width * 0.5, 0.0215, 0.006), menu.TEXT_AUX, node)
		words.modulate = UiTheme.color("primary_ink"); words.render_priority = 16
	var detail: Label3D = menu._label(line(view), Vector3(left, -0.022, 0.004), menu.TEXT_AUX, node)
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; detail.render_priority = 14
	detail.modulate = UiTheme.color("danger") if state in ["failed", "remove"] or not str(view.get("problem", "")).is_empty() else menu.MUTED
	if menu._fit_label(detail, room) and not menu._tips.has(target): menu._tips[target] = line(view)
	if state == "loading":
		var width := area.size.x - PAD * 2.0
		var y := -area.size.y * 0.5 + 0.010
		node.add_child(menu._quad(Vector2(width, 0.004), Vector3(0, y, 0.004), UiTheme.color("preview_track"), 14))
		var filled := width * clampf(float(view.percent) / 100.0, 0.0, 1.0)
		if filled > 0.001: node.add_child(menu._quad(Vector2(filled, 0.004), Vector3((filled - width) * 0.5, y, 0.005), menu.ACCENT, 15))

static func _ink(icon: MeshInstance3D, priority: int = 14) -> void:
	icon.set_meta("own_ink", true)
	icon.material_override.render_priority = priority
