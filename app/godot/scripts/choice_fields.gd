extends RefCounted
const UiTheme := preload("res://scripts/ui_theme.gd")
const ColorField := preload("res://scripts/color_field.gd")
## One setting per field. Choice actions commit on the owning hand's release.
signal changed(key: String, value: Variant)
signal previewed(key: String, value: Variant)
var sliders: Dictionary = {}
var color_fields: Dictionary = {}
const BASE := 8000
const POPUP_ROWS := 6
const PITCH := 0.071
const CLOSE_PITCH := 0.056 # rows of a list that would otherwise have to scroll
const ARROWS := 0.030 # what a list gains in height when it scrolls
const FIELD_ARROWS := 0.073 # the same for a field's list, which has no spare room at its foot
const SIDE_LIMIT := 0.42 # how far out a list beside its field may reach
## Controls of a settings row (metres).
const SWITCH_SIZE := Vector2(0.085, 0.046)
const SELECT_WIDTH := 0.32
const SLIDER_WIDTH := 0.60
const SEGMENTS_LIMIT := 0.78
const ROW_FILL := 0.66 # how much of a row's height a control on it takes at most
const SEGMENTS_MOST := 8
var menu: Node3D
var _base: int
var targets: Dictionary = {}
var capture: Dictionary = {}
var scope := ""
var opened := ""
var offset := 0
var page := -1 # of a grid of choices too many for its first view; -1 is that view
var scroll := 0.0
var popup: Dictionary = {}
var anchor := Vector2.ZERO
var bounds := Vector2(-0.44, 0.35)

func _init(owner: Node3D, first_target: int = BASE) -> void:
	menu = owner
	_base = first_target

func reset() -> void:
	_finish_slider()
	opened = ""; offset = 0; page = -1; scroll = 0.0; capture.clear(); popup.clear()

func begin(context: String, vertical_bounds: Vector2 = Vector2(-0.44, 0.35)) -> void:
	if scope != context: reset()
	scope = context; bounds = vertical_bounds; targets.clear(); sliders.clear(); popup.clear()
	color_fields.clear()

static func same(a: Variant, b: Variant) -> bool:
	if (a is int or a is float) and (b is int or b is float): return is_equal_approx(float(a), float(b))
	return a == b

## Inline saturation/brightness plane plus a hue strip. Both belong to one setting
## and send a single HSV triple through the existing preview/release signals.
func color_field(key: String, hsv: Vector3, centre: Vector2, size: Vector2, enabled: bool = true) -> void:
	var pair := {"hsv":hsv}
	color_fields[key] = pair
	_fill = menu._card_fill() if _on_card or menu._card_pages() else menu.TILE
	for strip in [false, true]:
		var rect := Vector2(size.x, ColorField.STRIP_HEIGHT) if strip else size
		var at := centre
		if strip: at.y -= (size.y + rect.y) * 0.5 + ColorField.GAP
		var item := {"kind":"color_field", "key":key, "strip":strip, "size":rect, "disabled":not enabled}
		var target := _button(item, "", at, rect)
		var button: Dictionary = menu._buttons.back()
		_refuse(item)
		# Floating hints over this inline picker cover the live swatch or the other control.
		if not enabled:
			menu._tips[target] = menu.I18n.t("Hue") if strip else menu.I18n.t("Choose color saturation and brightness")
		pair["strip" if strip else "field"] = button.node
		pair["line" if strip else "dot"] = ColorField.decorate(menu, button, rect, strip)
		if not enabled:
			button.node.material_override.set_shader_parameter("picker_disabled", true)
	if capture.get("item", {}).get("key") == key:
		if not _owns_color():
			_finish_slider()
		else:
			hsv = capture.get("value", hsv)
	show_color(key, hsv)

func show_color(key: String, hsv: Vector3) -> void:
	var pair: Dictionary = color_fields.get(key, {})
	if not is_instance_valid(pair.get("field")) or not is_instance_valid(pair.get("strip")): return
	pair.hsv = hsv
	ColorField.show_hsv(pair.field, pair.dot, pair.line, hsv)

func _owns_color() -> bool:
	var item: Dictionary = targets.get(capture.target, {})
	return item == capture.item and not item.get("disabled", false) and color_fields.has(item.key)

func _preview_color(point: Vector3) -> void:
	var item: Dictionary = capture.item
	var value := ColorField.pick(capture.cancel_value, point, item.size, item.strip)
	if capture.has("value") and value.is_equal_approx(capture.value): return
	capture.value = value
	show_color(item.key, value)
	previewed.emit(item.key, value)

var _on_card := false
var _shown := POPUP_ROWS # options of the open list on show at once
var _fill := Color.WHITE # of the controls of the field being drawn

func _button(item: Dictionary, label: String, centre: Vector2, size: Vector2, parent: Node3D = null, selected: bool = false) -> int:
	var target := _base + targets.size()
	targets[target] = item
	var field_z := 0.0
	if parent != null:
		# Registered buttons are siblings: clearing a container must not free
		# another registered button before RayMenu retires it.
		var container: Node3D = parent.get_parent()
		var local: Vector3 = container.to_local(parent.to_global(Vector3(centre.x, centre.y, 0)))
		centre = Vector2(local.x, local.y); field_z = local.z + 0.004; parent = container
	menu._button(target, menu._fit_title(label, "", size.x - 0.025, menu.TEXT_BODY), centre, size, true, "", false, parent)
	var button: Dictionary = menu._buttons.back()
	if field_z > 0: button.node.position.z = field_z
	button.base_color = menu.SELECTED if selected else _fill
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	button.node.material_override.render_priority = 13
	menu.set_label_size(button.node.get_child(0), menu.TEXT_BODY)
	(button.node.get_child(0) as Label3D).render_priority = 14
	return target

## Closes the open list, or goes from the pages of a grid to its first view. False when neither shows.
func back() -> bool:
	if opened.is_empty() and page < 0: return false
	reset(); menu.refresh()
	return true

## "‹ 2 / 4 ›" under a grid that is turned page by page.
func pager(count: int, centre: Vector2, height: float) -> void:
	_fill = menu._card_fill() if _on_card or menu._card_pages() else menu.TILE
	for step: int in [-1, 1]:
		_button({"kind": "page", "key": "", "to": clampi(page + step, 0, count - 1)}, "", centre + Vector2(step * 0.11, 0), Vector2(0.09, height))
		var button: Dictionary = menu._buttons.back()
		button.enabled = page + step >= 0 and page + step < count
		button.node.material_override.set_shader_parameter("corner_radius", height * 0.5)
		menu._icon("previous" if step < 0 else "next", Vector3(0, 0, 0.004), 0.030, button.foreground if button.enabled else menu.MUTED, button.node).material_override.render_priority = 14
		menu._tips[button.target] = menu.I18n.t("Previous page" if step < 0 else "Next page")
	menu._label("%d / %d" % [page + 1, count], Vector3(centre.x, centre.y, 0.004), menu.TEXT_BODY)

func _option_label(option: Dictionary) -> String:
	if option.get("literal", false): return str(option.label)
	if option.has("text_color"): return "A"
	return menu.I18n.t(option.label)

func _appearance(option: Dictionary) -> void:
	if option.has("theme_preview"):
		var button: Dictionary = menu._buttons.back()
		var caption: Label3D = button.node.get_child(0)
		var size: Vector2 = button.rect.size
		caption.text = menu._fit_title(caption.text, "", size.x - 0.19, menu.TEXT_BODY)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		caption.position.x = -size.x / 2 + 0.02
		for index in 3:
			var tile: MeshInstance3D = menu._quad(Vector2(0.025, 0.028), Vector3(size.x / 2 - 0.16 + index * 0.028, 0, 0.007), option.theme_preview[index], caption.render_priority + 1)
			tile.material_override.set_shader_parameter("corner_radius", 0.006)
			button.node.add_child(tile)
	if not option.has("text_color"): return
	# Preview both bright and dark footage inside the normal selection ring.
	var sample: Dictionary = menu._buttons.back()
	var size: Vector2 = sample.rect.size - Vector2.ONE * 0.012
	var plate: MeshInstance3D = menu._quad(size, Vector3(0, 0, 0.002), Color("424955"), 14)
	plate.material_override.set_shader_parameter("corner_radius", size.y / 2.0)
	plate.material_override.set_shader_parameter("swatch_split", true)
	plate.material_override.set_shader_parameter("swatch_accent", Color("d3d7de"))
	sample.node.add_child(plate)
	var label: Label3D = sample.node.get_child(0)
	sample.caption_grown = true # Keep the sample's fill-to-outline ratio through menu relayout.
	menu.set_label_size(label, 30)
	label.modulate = option.text_color
	label.outline_modulate = option.get("outline_color", Color.BLACK)
	label.outline_size = preload("res://scripts/subtitle_style.gd").outline_size(option, label.font_size / 40.0)
	label.outline_render_priority = 15
	label.render_priority = 16

## An on/off setting, whichever way round its two options are listed: {"on": option, "off": option}.
static func toggle_options(row: Dictionary) -> Dictionary:
	if row.get("switch", false): return {"on": {"value": true, "hint": row.get("hint", "")}, "off": {"value": false, "hint": row.get("hint", "")}}
	var options: Array = row.get("choices", [])
	if options.size() != 2 or row.get("dropdown", false) or row.get("swatches", false): return {}
	for index in 2:
		if str(options[index].label) == "On" and str(options[1 - index].label) == "Off": return {"on": options[index], "off": options[1 - index]}
	return {}

## Makes a whole settings row the switch it holds: the row takes the ray, the pill at its end shows
## the state. The option values stay as the setting stores them.
func toggle_row(button: Dictionary, row: Dictionary, right: float) -> void:
	var pair := toggle_options(row)
	var on := same(row.value, pair.on.value)
	var target := _base + targets.size()
	targets[target] = {"kind": "choose", "key": str(row.key), "value": pair.off.value if on else pair.on.value, "row": true}
	button.target = target
	button.enabled = bool(row.get("enabled", true))
	_switch_pill(button.node, right - SWITCH_SIZE.x * 0.5, on, button.enabled)

## Off on the left and dim, on on the right in the accent colour: place and colour both tell.
func _switch_pill(node: MeshInstance3D, x: float, on: bool, enabled: bool = true) -> void:
	var pill: MeshInstance3D = menu._quad(SWITCH_SIZE, Vector3(x, 0, 0.004), Color(menu.ACCENT if on else UiTheme.color("track"), 1.0 if enabled else 0.45), 13)
	pill.name = "Switch"
	pill.set_meta("switch_on", on)
	pill.material_override.set_shader_parameter("corner_radius", SWITCH_SIZE.y * 0.5)
	node.add_child(pill)
	var diameter := SWITCH_SIZE.y - 0.012
	var travel := (SWITCH_SIZE.x - SWITCH_SIZE.y) * 0.5
	var knob: MeshInstance3D = menu._quad(Vector2.ONE * diameter, Vector3(x + (travel if on else -travel), 0, 0.006), UiTheme.color("primary_ink" if on else "knob"), 14)
	knob.material_override.set_shader_parameter("corner_radius", diameter * 0.5)
	node.add_child(knob)

## A row that opens a tool of its own: the whole row reports the setting.
func link_row(button: Dictionary, row: Dictionary) -> void:
	var target := _base + targets.size()
	targets[target] = {"kind": "choose", "key": str(row.setting[0]), "value": row.setting[1]}
	button.target = target
	button.enabled = bool(row.get("enabled", true))

## What pointing at an on/off setting says: its explanation, once per state where they differ.
func toggle_tip(row: Dictionary) -> String:
	var info := str(row.get("info", row.get("tooltip", "")))
	var pair := toggle_options(row)
	var shared := str(row.get("hint", "")) # said once for both states
	var on := str(pair.on.get("hint", shared)); var off := str(pair.off.get("hint", shared))
	if on != off:
		var lines := PackedStringArray()
		if not info.is_empty(): lines.append(menu.I18n.t(info))
		if not on.is_empty(): lines.append(menu.I18n.t("On") + " · " + menu.I18n.t(on))
		if not off.is_empty(): lines.append(menu.I18n.t("Off") + " · " + menu.I18n.t(off))
		return "\n".join(lines)
	if info.is_empty(): info = on
	var text: String = menu.I18n.t(info)
	return "" if text == str(row.get("title", "")) else text

## The control at the end of a settings row, its right edge at [right]. What the setting is decides
## the control, so the same kind of setting looks and works alike on every page. Returns the left
## edge, which bounds the row's title.
func setting(node: MeshInstance3D, row: Dictionary, right: float) -> float:
	if not toggle_options(row).is_empty(): return right - SWITCH_SIZE.x
	var width := SELECT_WIDTH
	var shown := row
	if row.get("slider", false):
		# Every slider keeps the reset column, so values line up down the page.
		var share := 0.70 if row.get("nudge_sides", false) else 0.64
		width = minf(SLIDER_WIDTH, node.mesh.size.x * share) - (0.0 if row.has("reset_value") else 0.08)
		if not row.has("reset_value"): right -= 0.08
		shown = row.merged({"reset_when_changed": true, "plain_midpoint": true})
	elif row.get("swatches", false):
		width = _swatch_width(row, 0.06, 0.020)
	else:
		var options: Array = row.choices
		var samples: bool = options.any(func(option): return option.has("text_color"))
		# The control may take whatever the title leaves of the row.
		var room := minf(SEGMENTS_LIMIT, node.mesh.size.x - 0.12 - _longest_name(str(row.title)) - (0.05 if row.has("info") else 0.0))
		var cell := clampf(room / options.size(), 0.052, 0.072) if samples else maxf(0.11 if options.size() <= 3 else 0.085, _widest(options) * 1.12 + 0.036)
		if not row.get("dropdown", false) and options.size() <= SEGMENTS_MOST and cell * options.size() <= room:
			width = cell * options.size()
			shown = row.merged({"compact": true}, true)
		else:
			shown = row.duplicate()
			shown.dropdown = true; shown.erase("compact")
			var widest := SELECT_WIDTH
			var chosen := str(row.get("display_value", row.value))
			for option in options:
				var need: float = menu.text_width(_option_label(option), menu.TEXT_BODY) + (0.25 if option.has("theme_preview") else 0.10)
				widest = maxf(widest, need)
				if same(row.value, option.value): width = clampf(need, SELECT_WIDTH, 0.52); chosen = _option_label(option)
			if node.mesh.size.x < 0.6: width = _shared_width(node.mesh.size.x, str(row.title), chosen, right + node.mesh.size.x * 0.5)
			shown.width = clampf(widest + 0.07, 0.40, 0.72); shown.align_right = true
	_on_card = true
	field(node, shown, Vector2(right - width * 0.5, 0), width, minf(0.06, node.mesh.size.y * ROW_FILL))
	_on_card = false
	return right - width

## How wide a list is on a row that shares its line: its choice in full while the title fits beside it,
## then both give way by the same measure.
func _shared_width(width: float, title: String, chosen: String, end: float) -> float:
	var room := end - 0.048 - 0.095
	var text: float = menu.text_width(chosen, menu.TEXT_BODY)
	var name: float = menu.text_width(title, menu.TEXT_BODY)
	return maxf(width * 0.42 if name + text < room * 0.9 else 0.0, 0.095 + text * minf(1.0, room / maxf(0.001, name + text)))

## Whether a setting can share its line with another on [width], names and choices still readable.
func shares(row: Dictionary, title: String, width: float) -> bool:
	if row.get("slider", false) or row.get("swatches", false): return false
	var name: float = menu.text_width(menu.I18n.t(title), menu.TEXT_BODY) * 0.84
	if not toggle_options(row).is_empty(): return name <= width - 0.076 - SWITCH_SIZE.x
	var chosen := str(row.get("display_value", row.value))
	for option in row.choices:
		if same(row.value, option.value): chosen = _option_label(option)
	return name + menu.text_width(chosen, menu.TEXT_BODY) * 0.84 <= width - 0.171

## How wide a name is in the language it is longest in, of those sharing their widths (I18n.width_ids).
static var _names := {}
func _longest_name(text: String) -> float:
	var known: String = menu.I18n.language + text
	if not _names.has(known):
		var source: Variant = menu.I18n.texts(menu.I18n.language).find_key(text)
		_names[known] = _widest([{"label": text if source == null else source}])
	return _names[known]

## The longest label in any language that shares its widths with the one on show, so a setting is the
## same control in all of those; a language on its own never widens theirs.
static var _widths := {}
func _widest(options: Array) -> float:
	var languages: Array = menu.I18n.width_ids()
	var key := str(languages[0]) + "|" + "|".join(options.map(func(option): return str(option.label)))
	if not _widths.has(key):
		var widest := 0.0
		for option in options:
			if option.get("literal", false): widest = maxf(widest, menu.text_width(str(option.label), menu.TEXT_BODY)); continue
			for language in languages: widest = maxf(widest, menu.text_width(str(menu.I18n.texts(language).get(option.label, option.label)), menu.TEXT_BODY))
		_widths[key] = widest
	return _widths[key]

func _swatch_width(row: Dictionary, height: float, gap: float) -> float:
	var total := 0.0
	for option in row.choices:
		total += (height if option.has("swatch") or option.has("picture") else maxf(height * 2.1, menu.text_width(_option_label(option), menu.TEXT_BODY) + 0.03)) + gap
	var edit: Dictionary = row.get("edit", {})
	return minf(0.72, total - gap if edit.is_empty() else total + maxf(0.11, menu.text_width(menu.I18n.t(str(edit.get("label", ""))), menu.TEXT_BODY) + 0.025))

func field(parent: Node3D, row: Dictionary, centre: Vector2, width: float, height: float = 0.06) -> void:
	_fill = menu._card_fill() if _on_card or menu._card_pages() else menu.TILE
	if row.get("range_slider", false):
		_range_slider(parent, row, centre, width, height)
		return
	if row.get("slider", false):
		_slider(parent, row, centre, width, height)
		return
	if row.has("button_label"):
		var label: String = menu.I18n.t(row.button_label)
		var button_width: float = row.get("button_width", minf(width, maxf(0.20, menu.text_width(label, menu.TEXT_BODY) + 0.05)))
		_button({"kind": "choose", "key": row.setting[0], "value": row.setting[1]}, label,
			centre + Vector2((width - button_width) / 2, 0), Vector2(button_width, height), parent)
		return
	var options: Array = row.choices
	var key: String = row.key
	if row.get("swatches", false):
		var widths: Array[float] = []
		var edit: Dictionary = row.get("edit", {})
		var edit_width := maxf(0.11, menu.text_width(menu.I18n.t(str(edit.get("label", ""))), menu.TEXT_BODY) + 0.025) if not edit.is_empty() else 0.0
		var used := edit_width
		for option in options:
			var cell := height if option.has("swatch") or option.has("picture") else maxf(height * 2.1, menu.text_width(_option_label(option), menu.TEXT_BODY) + 0.03)
			widths.append(cell); used += cell
		# A full row makes the swatches smaller, never the words behind them.
		var scale := minf(1, (width - edit_width) / (used - edit_width))
		var diameter := height * scale
		var gap := minf(0.032, maxf(0, (width - edit_width - (used - edit_width) * scale) / maxi(1, options.size() - (1 if edit.is_empty() else 0))))
		var left := centre.x - width / 2
		for index in options.size():
			var option: Dictionary = options[index]
			var selected := same(row.value, option.value)
			var swatch := option.has("swatch") or option.has("picture")
			var cell_width := widths[index] * scale
			var target := _button({"kind": "choose", "key": key, "value": option.value}, "" if swatch else _option_label(option),
				Vector2(left + cell_width / 2, centre.y), Vector2(cell_width, diameter), parent, selected)
			left += cell_width + gap
			menu._tips[target] = menu.I18n.t(option.label)
			var tip := str(option.get("hint", row.get("tooltip", "")))
			if not tip.is_empty(): menu._tips[target] += "\n" + menu.I18n.t(tip)
			if not swatch: continue
			var button: Dictionary = menu._buttons.back()
			button.base_color = UiTheme.color("swatch_ring") if selected else menu.TILE
			button.hover_color = UiTheme.color("swatch_ring"); button["hover_frame"] = true
			button.node.material_override.set_shader_parameter("surface_color", button.base_color)
			button.node.material_override.set_shader_parameter("corner_radius", diameter / 2)
			if option.has("picture"):
				# A picture of the choice itself (a wand, say); the lit ring marks the chosen one.
				var picture: MeshInstance3D = menu._icon("info", Vector3(0, 0, 0.004), diameter * 0.86, Color.WHITE, button.node)
				picture.material_override.albedo_texture = option.picture
				picture.material_override.render_priority = 15
				continue
			var disc: MeshInstance3D = menu._quad(Vector2.ONE * (diameter - 0.012), Vector3(0, 0, 0.004), option.swatch, 14)
			disc.name = "ColorSwatch"
			disc.material_override.set_shader_parameter("corner_radius", diameter / 2)
			disc.material_override.set_shader_parameter("marker_outline", UiTheme.color("muted"))
			disc.material_override.set_shader_parameter("marker_outline_width", 0.0015)
			var split := option.has("swatch_accent")
			if split:
				disc.material_override.set_shader_parameter("swatch_split", true)
				disc.material_override.set_shader_parameter("swatch_accent", option.swatch_accent)
			button.node.add_child(disc)
			if selected:
				# Keep the check inside the panel half, with ink chosen for that surface.
				var mark: MeshInstance3D = menu._icon("check", Vector3(-diameter * 0.15 if split else 0.0, 0, 0.006), diameter * (0.34 if split else 0.44), UiTheme.swatch_ink(option.swatch), button.node)
				mark.material_override.render_priority = 15
		if not edit.is_empty():
			var target := _button({"kind": "choose", "key": edit.key, "value": true}, menu.I18n.t(str(edit.label)),
				Vector2(left + edit_width / 2, centre.y), Vector2(edit_width, diameter), parent)
			menu._tips[target] = menu.I18n.t("Edit custom theme")
		return
	if row.get("switch", false):
		var on := bool(row.value)
		var target := _button({"kind": "choose", "key": key, "value": not on}, "", centre, Vector2(width, height), parent)
		var button: Dictionary = menu._buttons.back()
		menu._quiet_face(button)
		button.node.material_override.set_shader_parameter("corner_radius", height * 0.5)
		_switch_pill(button.node, 0.0, on)
		menu._tips[target] = menu.I18n.t(str(row.get("hint", ""))) + " · " + menu.I18n.t("On" if on else "Off")
		return
	if (options.size() <= 2 and not row.get("dropdown", false)) or row.get("compact", false):
		var grouped: bool = menu._modern_finish()
		var gap := 0.0 if grouped else 0.014
		var cell := (width - gap * (options.size() - 1)) / options.size()
		if grouped: menu._tray(Rect2(centre - Vector2(width, height) * 0.5, Vector2(width, height)).grow(0.004), 12, parent, 0.002, _fill)
		for index in options.size():
			var option: Dictionary = options[index]
			var selected := same(row.value, option.value)
			var target := _button({"kind": "choose", "key": key, "value": option.value}, _option_label(option),
				Vector2(centre.x - width/2 + cell/2 + index*(cell+gap), centre.y), Vector2(cell, height), parent, selected)
			var face: MeshInstance3D = menu._buttons.back().node
			face.material_override.set_shader_parameter("corner_radius", height * 0.5)
			if grouped: menu._tab_face(selected)
			elif selected: menu._style_face(face, menu.Finish.CURRENT_CHOICE)
			_appearance(option)
			_refuse(option)
			menu._tips[target] = menu.I18n.t(str(option.get("hint", row.get("hint", ""))))
	else:
		var label := ""
		var selected: Dictionary = {}
		for option in options:
			if same(row.value, option.value):
				label = _option_label(option); selected = option; break
		if label.is_empty(): label = str(row.get("display_value", row.value))
		if row.has("display_format"): label = menu.I18n.t(str(row.display_format)) % label
		var target := _button({"kind": "open", "key": key}, label if not label.is_empty() else " ", centre, Vector2(width, height), parent)
		var button: Dictionary = menu._buttons.back()
		menu._select_face(button, button.node.get_child(0), Vector2.ZERO, Vector2(width, height))
		_appearance(selected)
		menu._buttons.back().foreground = (menu._buttons.back().node.get_child(0) as Label3D).modulate
		var hint: String = menu.I18n.t(str(row.get("hint", "")))
		menu._tips[target] = label if hint.is_empty() and button.select_caption.text != label else hint
		if opened == key:
			popup = row.duplicate(true)
			popup["field"] = true
			var point: Vector3 = menu.to_local(menu._buttons.back().node.global_position)
			anchor = Vector2(point.x, point.y)
			popup["field_ends"] = Vector2(point.x - width * 0.5, point.x + width * 0.5)
			if row.get("align_right", false): anchor.x += (width - float(row.get("width", 0.72))) * 0.5

# A single available value still has a position, but no draggable range.
# Symmetric scales can reserve the middle half of the rail for small adjustments.
static func _slider_fraction(span: Vector3, value: float, fine_center: float = 0.0) -> float:
	if fine_center > 0.0:
		var magnitude := minf(absf(value), span.y)
		var distance := magnitude / fine_center if magnitude <= fine_center else 1.0 + inverse_lerp(fine_center, span.y, magnitude)
		return 0.5 + signf(value) * distance * 0.25
	return 0.0 if span.x == span.y else clampf(inverse_lerp(span.x, span.y, value), 0, 1)

static func _slider_value(span: Vector3, fraction: float, fine_center: float = 0.0) -> float:
	if fine_center > 0.0:
		var distance := absf(fraction - 0.5) * 4.0
		var magnitude := distance * fine_center if distance <= 1.0 else lerpf(fine_center, span.y, distance - 1.0)
		return signf(fraction - 0.5) * magnitude
	return lerpf(span.x, span.y, fraction)

static func _same_step(span: Vector3, a: float, b: float) -> bool:
	# Relative tolerance alone can swallow a whole step on large counters.
	return is_equal_approx(a, b) and (span.z <= 0 or absf(a - b) < span.z * 0.5)

# A wide invisible hit target surrounds the rail. Graphics follow the button's plane.
func _slider(parent: Node3D, row: Dictionary, centre: Vector2, width: float, height: float) -> void:
	var reset_width := 0.08 if row.has("reset_value") else 0.0
	var nudge_sides: bool = row.get("nudge_sides", false) and row.has("nudge_step")
	# A settings row has a dedicated reset column. Only freestanding controls
	# have room for a second line above the plus button.
	var raised_reset := nudge_sides and not _on_card
	var reset_centre := centre + Vector2(width / 2 - 0.0325, 0.055 if raised_reset else 0.0)
	if nudge_sides and _on_card:
		width -= reset_width
		centre.x -= reset_width * 0.5
	var nudge_width := (0.14 if nudge_sides else 0.12) if row.has("nudge_step") else 0.0
	var field_width := width - (0.0 if nudge_sides else reset_width) - nudge_width
	var field_centre := centre if nudge_sides else centre - Vector2((width - field_width) * 0.5, 0)
	var rail_width := field_width - (0.03 if nudge_sides or row.get("hide_value", false) else float(row.get("value_width", .15)))
	var target := _button({"kind": "slider", "key": row.key, "span": row.span}, "", field_centre, Vector2(field_width, height), parent)
	var fine_center := float(row.get("fine_center", 0.0))
	if row.span.x != -row.span.y or fine_center >= row.span.y: fine_center = 0.0
	targets[target].fine_center = fine_center
	if row.get("release_only", false): targets[target].release_only = true
	if row.has("hint"): menu._tips[target] = menu.I18n.t(str(row.hint))
	if row.has("source_uri"): targets[target].source_uri = row.source_uri
	if row.has("subtitle_key"): targets[target].subtitle_key = row.subtitle_key
	if row.has("audio_key"): targets[target].audio_key = row.audio_key
	var button: Dictionary = menu._buttons.back()
	button.base_color = Color(menu.TILE, 0)
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	var node: MeshInstance3D = button.node
	var left := -field_width / 2 + 0.015
	if row.span.x == row.span.y:
		_refuse({"disabled": true})
		targets[target].disabled = true
	var worded: bool = row.get("midpoint", false) and not row.get("plain_midpoint", false)
	var y := -0.008 if worded else 0.0
	var rail: MeshInstance3D = menu._quad(Vector2(rail_width, 0.007), Vector3(left + rail_width / 2, y, 0.004), UiTheme.color("track"), 14)
	node.add_child(rail)
	var fill: MeshInstance3D = menu._quad(Vector2(rail_width, 0.007), rail.position, menu.ACCENT, 15)
	node.add_child(fill)
	if row.get("midpoint", false):
		var tick: MeshInstance3D = menu._quad(Vector2(0.003, 0.023), Vector3(left + rail_width / 2, y, 0.005), UiTheme.color("knob"), 16)
		menu._style_slider_marker(tick)
		node.add_child(tick)
		if worded:
			var middle: Label3D = menu._label(menu.I18n.t("Middle"), Vector3(left + rail_width / 2, 0.023, 0.006), 12, node)
			middle.render_priority = 16
	var ticks: Array = row.get("ticks", [])
	if row.has("tick"): ticks = [row.tick]
	if fine_center > 0.0: ticks = ticks + [-fine_center, fine_center]
	for tick in ticks:
		var mark: MeshInstance3D = menu._quad(Vector2(0.003, 0.023),
			Vector3(left + rail_width * _slider_fraction(row.span, float(tick), fine_center), y, 0.005), UiTheme.color("knob"), 16)
		menu._style_slider_marker(mark)
		node.add_child(mark)
	var knob: MeshInstance3D = menu._quad(Vector2(0.022, 0.022), Vector3(left, y, 0.006), UiTheme.color("knob") if button.enabled else menu.MUTED, 17)
	menu._style_slider_marker(knob)
	node.add_child(knob)
	var label: Label3D = node.get_child(0)
	label.visible = not row.get("hide_value", false)
	label.position = Vector3(field_width / 2 - 0.005, 0, 0.006)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	if nudge_sides:
		label.position = Vector3(0, minf(0.045, height * 0.5), 0.006)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sliders[target] = {"span": row.span, "left": left, "width": rail_width, "fill": fill, "knob": knob,
		"label": label, "unit": row.unit, "node": node, "signed": row.get("signed", false), "decimals": row.get("decimals", 1),
		"value_labels": row.get("value_labels", []), "times": float(row.get("times", 0.0)),
		# A range with a middle fills from there, so nothing is filled at rest.
		"origin": 0.5 if row.get("midpoint", false) else clampf(inverse_lerp(row.span.x, row.span.y, 0.0), 0.0, 1.0) if row.span.x < 0.0 and row.span.y > 0.0 else 0.0}
	if row.has("nudge_step"):
		sliders[target].nudges = []
		for index in 2:
			var step := float(row.nudge_step) * (-1 if index == 0 else 1)
			var item := {"kind": "nudge", "key": row.key, "value": row.value, "step": step, "span": row.span}
			if row.get("wrap", false): item.wrap = true
			if row.has("source_uri"): item.source_uri = row.source_uri
			if row.has("subtitle_key"): item.subtitle_key = row.subtitle_key
			if row.has("audio_key"): item.audio_key = row.audio_key
			var position := centre + Vector2((-1 if index == 0 else 1) * (width / 2 - 0.035), 0) if nudge_sides else centre + Vector2(width / 2 - reset_width - nudge_width + 0.03 + index * 0.06, 0)
			_button(item, "−" if index == 0 else "+", position, Vector2(0.07 if nudge_sides else 0.055, height), parent)
			var nudge: Dictionary = menu._buttons.back()
			# Flanking steppers are the primary fine control, so their signs read at a glance.
			if nudge_sides: menu.set_label_size(nudge.node.get_child(0), menu.TEXT_PAGE_TITLE + 4)
			sliders[target].nudges.append(nudge)
	if row.has("reset_value"):
		var reset_target := _button({"kind": "reset", "key": row.key, "value": row.reset_value}, "",
			reset_centre, Vector2(0.065, 0.04 if raised_reset else height), parent)
		var reset: Dictionary = menu._buttons.back()
		if row.has("source_uri"): targets[reset_target].source_uri = row.source_uri
		if row.has("subtitle_key"): targets[reset_target].subtitle_key = row.subtitle_key
		if row.has("audio_key"): targets[reset_target].audio_key = row.audio_key
		reset.base_color = Color(menu.TILE, 0)
		reset.node.material_override.set_shader_parameter("surface_color", reset.base_color)
		menu._icon("reset", Vector3(0, 0, 0.006), 0.032, menu.MUTED, reset.node)
		menu._tips[reset_target] = menu.I18n.t("Reset")
		sliders[target]["reset"] = reset
		sliders[target]["reset_value"] = row.reset_value
		sliders[target]["reset_when_changed"] = row.get("reset_when_changed", false)
	# Capture retains the last preview through ordinary menu redraws.
	var value := float(capture.value) if capture.get("item", {}).get("key", "") == row.key and capture.has("value") else float(row.value)
	_refresh_slider(target, value)

func _refresh_slider(target: int, value: float) -> void:
	if not sliders.has(target): return
	var slider: Dictionary = sliders[target]
	slider.value = value
	# A nudge can arrive after release but before the next menu redraw.
	for button in slider.get("nudges", []):
		var item: Dictionary = targets[button.target]
		item.value = value
		button.enabled = not same(_nudge_value(item), value)
		button.node.get_child(0).modulate = UiTheme.color("text") if button.enabled else menu.MUTED
	var fraction := _slider_fraction(slider.span, value, targets[target].fine_center)
	var filled := absf(fraction - slider.origin)
	slider.fill.visible = filled > 0.0
	slider.fill.mesh.size.x = maxf(0.001, filled * slider.width)
	slider.fill.position.x = slider.left + (fraction + slider.origin) * slider.width / 2
	slider.fill.material_override.set_shader_parameter("surface_size", slider.fill.mesh.size)
	slider.knob.position.x = slider.left + fraction * slider.width
	slider.label.text = ("%.0f" % value if slider.unit in ["%", " FPS"] else ("%+.0f" % value if slider.unit == "°" and value != 0 else ("%.0f" % value if slider.unit == "°" else "%.1f" % value))) + slider.unit
	if slider.get("signed", false): slider.label.text = ((("%+.2f" if not is_zero_approx(value) else "%.2f") if slider.get("decimals", 1) == 2 else ("%+.1f" if not is_zero_approx(value) else "%.1f")) % value) + slider.unit
	if slider.get("decimals", 1) == 0: slider.label.text = (("%+.0f" if slider.get("signed", false) and not is_zero_approx(value) else "%.0f") % value) + slider.unit
	if slider.get("decimals",1) == 2 and slider.unit == " m": slider.label.text = ("%.2f" % value) + slider.unit
	# Stepped levels read as their names (Off, Low...) rather than numbers.
	var names: Array = slider.get("value_labels", [])
	if not names.is_empty(): slider.label.text = menu.I18n.t(str(names[clampi(roundi((value - slider.span.x) / slider.span.z), 0, names.size() - 1)]))
	# A share of something else also reads as the product, e.g. "80% · ×4.0".
	var times: float = slider.get("times", 0.0)
	if times > 0.0: slider.label.text += " · ×" + _short_number(times * value / 100.0)
	if slider.has("reset"):
		slider.reset.enabled = slider.span.x != slider.span.y and not _same_step(slider.span, value, slider.reset_value)
		if slider.get("reset_when_changed", false):
			slider.reset.node.visible = slider.reset.enabled
			slider.reset.node.set_meta("idle", not slider.reset.enabled)
		slider.reset.node.get_child(1).material_override.albedo_color = menu.ACCENT if slider.reset.enabled else menu.MUTED

func _range_slider(parent: Node3D, row: Dictionary, centre: Vector2, width: float, height: float) -> void:
	var target := _button({"kind": "range_slider", "key": row.key, "span": row.span, "gap": row.get("gap", 3.0), "value": row.value}, "", centre, Vector2(width, height), parent)
	var button: Dictionary = menu._buttons.back()
	button.enabled = not row.get("disabled", false)
	button.base_color = Color(menu.TILE, 0)
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	var node: MeshInstance3D = button.node
	var left := -width / 2 + 0.025
	var rail_width := width - 0.05
	var rail: MeshInstance3D = menu._quad(Vector2(rail_width, 0.006), Vector3(0, 0, 0.004), menu.MUTED, 14)
	node.add_child(rail)
	var fill: MeshInstance3D = menu._quad(Vector2(rail_width, 0.008), Vector3(0, 0, 0.005), menu.ACCENT, 15)
	node.add_child(fill)
	var bars: Array = []
	var wave: Array = row.get("waveform", [])
	var maximum := 0.001
	for v in wave: maximum = maxf(maximum, float(v))
	for i in wave.size():
		var bar: MeshInstance3D = menu._quad(Vector2(0.004, maxf(0.004, float(wave[i]) / maximum * 0.033)), Vector3(left + (i + 0.5) / wave.size() * rail_width, 0, 0.006), menu.ACCENT, 16)
		node.add_child(bar); bars.append(bar)
	var handles: Array = []
	for i in 2:
		var knob: MeshInstance3D = menu._quad(Vector2(0.018, 0.050), Vector3(left + i * rail_width, 0, 0.008), UiTheme.color("knob"), 17)
		menu._style_slider_marker(knob)
		node.add_child(knob); handles.append(knob)
	sliders[target] = {"span": row.span, "left": left, "width": rail_width, "fill": fill, "handles": handles, "bars": bars}
	var value: Vector2 = capture.value if capture.get("item", {}).get("key", "") == row.key and capture.has("value") else row.value
	_refresh_range(target, value)
	if not row.has("tip"): menu._tips[target] = menu.I18n.t("Drag either end to trim. Minimum 3 seconds.")
	elif not str(row.tip).is_empty(): menu._tips[target] = menu.I18n.t(row.tip)

func _refresh_range(target: int, value: Vector2) -> void:
	if not sliders.has(target): return
	var slider: Dictionary = sliders[target]
	var lower := clampf(inverse_lerp(slider.span.x, slider.span.y, value.x), 0, 1)
	var upper := clampf(inverse_lerp(slider.span.x, slider.span.y, value.y), lower, 1)
	slider.fill.mesh.size.x = maxf(0.001, (upper - lower) * slider.width)
	slider.fill.position.x = slider.left + (lower + upper) * slider.width / 2
	slider.fill.material_override.set_shader_parameter("surface_size", slider.fill.mesh.size)
	slider.handles[0].position.x = slider.left + lower * slider.width
	slider.handles[1].position.x = slider.left + upper * slider.width
	for i in slider.bars.size():
		var fraction: float = (i + 0.5) / slider.bars.size()
		slider.bars[i].material_override.set_shader_parameter("surface_color", menu.ACCENT if fraction >= lower and fraction <= upper else menu.MUTED)

static func trim_range(value: Vector2, edge: int, position: float, span: Vector3, gap: float) -> Vector2:
	var number := clampf(span.x + snappedf(position - span.x, span.z), span.x, span.y)
	if edge == 0: value.x = clampf(number, span.x, value.y - gap)
	else: value.y = clampf(number, value.x + gap, span.y)
	return value

static func _short_number(value: float) -> String:
	if value >= 10.0: return "%.0f" % value
	if value >= 1.0: return "%.1f" % value
	if value >= 0.1: return "%.2f" % value
	return "%.3f" % value

func _preview_slider(point: Vector3) -> void:
	var span: Vector3 = capture.item.span
	var fraction := clampf((point.x - float(capture.left)) / float(capture.width), 0, 1)
	if capture.item.kind == "range_slider":
		var range_value := trim_range(capture.get("value", capture.item.value), int(capture.edge), lerpf(span.x, span.y, fraction), span, float(capture.item.gap))
		if capture.has("value") and absf(capture.value.x - range_value.x) < 0.0001 and absf(capture.value.y - range_value.y) < 0.0001: return
		capture.value = range_value
		_refresh_range(int(capture.target), range_value)
		previewed.emit(str(capture.item.key), range_value)
		return
	var raw := _slider_value(span, fraction, capture.item.fine_center)
	var value := clampf(snappedf(raw, span.z), span.x, span.y)
	if capture.has("value") and _same_step(span, capture.value, value): return
	capture.value = value
	_refresh_slider(int(capture.target), value)
	previewed.emit(str(capture.item.key), _scoped_value(capture.item, value))

func _finish_slider(released: bool = false) -> bool:
	if capture.get("item", {}).get("kind", "") not in ["slider", "range_slider", "color_field"]: return false
	var request := capture.duplicate(true)
	capture.clear()
	if request.item.kind == "color_field":
		if released and request.has("value"):
			changed.emit(request.item.key, request.value)
		else:
			show_color(request.item.key, request.cancel_value)
			previewed.emit(request.item.key, request.cancel_value)
		return true
	# Most sliders keep their last preview on interruption. A release-only slider
	# rolls back its controls unless its owner actually released it.
	if not released and request.has("cancel_value"):
		var slider: Dictionary = sliders.get(request.target, {})
		if is_instance_valid(slider.get("node")):
			_refresh_slider(request.target, request.cancel_value)
			previewed.emit(str(request.item.key), _scoped_value(request.item, request.cancel_value))
		return true
	if request.has("value"): changed.emit(str(request.item.key), _scoped_value(request.item, request.value))
	return true

static func _scoped_value(item: Dictionary, value: Variant) -> Variant:
	if not item.has("source_uri"): return value
	var result := {"value": value, "source_uri": item.source_uri}
	if item.has("subtitle_key"): result.subtitle_key = item.subtitle_key
	if item.has("audio_key"): result.audio_key = item.audio_key
	return result

## Icon-triggered lists share the same ownership, scrolling and selection as settings fields.
func present(row: Dictionary, centre: Vector2, vertical_bounds: Vector2) -> void:
	if opened != str(row.key): return
	popup = row.duplicate(true); anchor = centre; bounds = vertical_bounds

## An owner can lay out a complete dialog while retaining ordinary release/cancel ownership.
func option(option: Dictionary, centre: Vector2, size: Vector2) -> void:
	var target := _button({"kind": "choose", "key": opened, "value": option.value}, _option_label(option),
		centre, size, null, same(popup.value, option.value))
	var node: MeshInstance3D = menu._buttons.back().node
	node.position.z = 0.036; node.material_override.render_priority = 31
	(node.get_child(0) as Label3D).render_priority = 32
	_appearance(option)
	_refuse(option)
	menu._tips[target] = menu.I18n.t(str(option.get("hint", "")))

## A choice that cannot be taken now ("disabled") stays on show, with the reason as its hint.
func _refuse(option: Dictionary) -> void:
	if not option.get("disabled", false): return
	var button: Dictionary = menu._buttons.back()
	button.enabled = false; button["hover_disabled"] = true
	(button.node.get_child(0) as Label3D).modulate = menu.MUTED

func finish() -> void:
	if opened.is_empty(): return
	if popup.is_empty(): reset(); return
	# Fields behind the open list cannot consume its gaps or selection presses.
	for button in menu._buttons:
		if targets.has(button.target):
			var item: Dictionary = targets[button.target]
			button.enabled = item.kind == "open" and item.key == opened
	_fill = menu.TILE
	var options: Array = popup.choices
	var header: String = str(popup.get("heading", ""))
	var footer: String = str(popup.get("footer", ""))
	var header_height := 0.065 if not header.is_empty() else 0.0
	var footer_height := (0.085 + 0.035 * footer.count("\n")) if not footer.is_empty() else 0.0
	var width := float(popup.get("width", 0.72))
	var field: bool = popup.has("field")
	var fixed := (0.012 if field else 0.055) + header_height + footer_height
	var arrows := FIELD_ARROWS if field else ARROWS
	# A list hangs under its field, or stands on it, whichever side shows more of it: a second press on
	# the field must not land on an option.
	_shown = mini(clampi(int(popup.get("rows", POPUP_ROWS)), 1, POPUP_ROWS), options.size())
	var below := anchor.y - 0.04 - bounds.x
	var above := bounds.y - anchor.y - 0.04
	var under := below >= _shown * PITCH + fixed or (field and below >= above)
	var room := below if under else above
	var pitch := PITCH
	if field and _shown * PITCH + fixed + (arrows if _shown < options.size() else 0.0) > room:
		# A little closer together before anything has to scroll.
		if _shown == options.size() and _shown * CLOSE_PITCH + fixed <= room: pitch = (room - fixed) / _shown
		else:
			_shown = clampi(floori((room - fixed - arrows) / CLOSE_PITCH + 0.01), mini(3, _shown), _shown)
			pitch = clampf((room - fixed - arrows) / _shown, CLOSE_PITCH, PITCH)
	# A long list that shows little of itself there stands beside its field, as tall as the panel allows.
	var beside := NAN
	if field and _shown < options.size():
		var rows := mini(mini(int(popup.get("rows", POPUP_ROWS)), POPUP_ROWS), floori((bounds.y - bounds.x - fixed - arrows) / CLOSE_PITCH + 0.01))
		var ends: Vector2 = popup.field_ends
		var side := ends.x - 0.012 - width * 0.5
		if side - width * 0.5 < -SIDE_LIMIT: side = ends.y + 0.012 + width * 0.5
		if rows > _shown + 1 and side + width * 0.5 <= SIDE_LIMIT:
			beside = side; _shown = rows
			pitch = clampf((bounds.y - bounds.x - fixed - arrows) / _shown, CLOSE_PITCH, PITCH)
	var scrolls := _shown < options.size()
	offset = clampi(offset, 0, options.size() - _shown)
	var count := _shown
	var height := count * pitch + fixed + (arrows if scrolls else 0.0)
	var first := 0.006 + pitch * 0.5 if field else 0.039
	var top := clampf(anchor.y - 0.04 if under else anchor.y + 0.04 + height, bounds.x + height, maxf(bounds.y, bounds.x + height))
	var x := clampf(anchor.x, -0.39, 0.46)
	if not is_nan(beside):
		top = clampf(anchor.y + height * 0.5, bounds.x + height, bounds.y)
		x = beside
	var panel: MeshInstance3D = menu._quad(Vector2(width, height), Vector3(x, top-height/2, 0.028), menu.PANEL, 30)
	menu._pointer_panels.append(panel)
	menu.add_child(panel); menu._decorations.append(panel)
	if not header.is_empty():
		var heading: Label3D = menu._label(menu.I18n.t(header), Vector3(x, top - 0.032, 0.039), 20)
		heading.render_priority = 32
	for row_index in count:
		option(options[offset + row_index], Vector2(x, top - header_height - first - row_index * pitch), Vector2(width - 0.07, minf(0.061, pitch - 0.006)))
	if not footer.is_empty():
		var hint: Label3D = menu._label(menu.I18n.t(footer), Vector3(x, top-height + footer_height / 2, 0.039), 16)
		hint.modulate = menu.MUTED; hint.render_priority = 32
	if scrolls:
		_button({"kind": "scroll", "step": -1}, "↑", Vector2(x-width/2+0.095, top-height+footer_height+0.032), Vector2(0.12, 0.05))
		menu._buttons.back().node.position.z = 0.038
		menu._buttons.back().node.material_override.render_priority = 31
		(menu._buttons.back().node.get_child(0) as Label3D).render_priority = 32
		_button({"kind": "scroll", "step": 1}, "↓", Vector2(x+width/2-0.095, top-height+footer_height+0.032), Vector2(0.12, 0.05))
		menu._buttons.back().node.position.z = 0.038
		menu._buttons.back().node.material_override.render_priority = 31
		(menu._buttons.back().node.get_child(0) as Label3D).render_priority = 32

static func _nudge_value(item: Dictionary) -> float:
	var span: Vector3 = item.span
	var value := snappedf(float(item.value) + float(item.step), span.z)
	if item.get("wrap", false): return wrapf(value, span.x, span.y + span.z)
	return clampf(value, span.x, span.y)

func action(target: int) -> bool:
	if not targets.has(target): return false
	var item: Dictionary = targets[target]
	# Disabled rows still participate in ray hits for their tooltips. Check again
	# on release, including actions invoked directly by the player.
	if item.kind in ["open", "choose", "nudge", "reset", "page"] and not menu._buttons.any(func(button): return button.target == target and button.enabled): return true
	match item.kind:
		"nudge":
			changed.emit(str(item.key), _scoped_value(item, _nudge_value(item)))
			menu.refresh()
		"reset":
			changed.emit(str(item.key), _scoped_value(item, item.value))
			menu.refresh()
		"open":
			opened = "" if opened == item.key else str(item.key)
			offset = 0; menu.refresh()
		"choose":
			var key: String = item.key
			var value: Variant = item.value
			reset(); changed.emit(key, value); menu.refresh()
		"page":
			page = int(item.to); menu.refresh()
		"scroll":
			offset = clampi(offset + int(item.step), 0, maxi(0, popup.choices.size() - _shown)); menu.refresh()
	return true

func press(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if not capture.is_empty(): return true
	var hit: Dictionary = menu.ray_hit(origin, direction) if tracked else {}
	return press_hit(hand, hit)

func press_hit(hand: String, hit: Dictionary) -> bool:
	if not capture.is_empty(): return true
	var target := int(hit.get("target", -1))
	if not targets.has(target):
		if not opened.is_empty():
			reset(); menu.refresh()
			return target >= 100 or target < 0 # Consume outside content presses; navigation can proceed.
		return false
	if targets[target].get("disabled", false) or (targets[target].get("row", false) and not hit.get("enabled", true)): return true
	capture = {"hand": hand, "target": target, "scope": scope, "item": targets[target].duplicate(true),
		"point": menu.control_point(hit), "plane": menu.control_plane(target), "offset": offset, "moved": false}
	if capture.item.kind == "color_field":
		capture.cancel_value = color_fields[capture.item.key].hsv
		_preview_color(capture.point)
	elif capture.item.kind in ["slider", "range_slider"]:
		var slider: Dictionary = sliders[target]
		capture.left = slider.left
		capture.width = slider.width
		if capture.item.get("release_only", false): capture.cancel_value = slider.value
		if capture.item.kind == "range_slider":
			capture.edge = 0 if absf(capture.point.x - slider.handles[0].position.x) <= absf(capture.point.x - slider.handles[1].position.x) else 1
		_preview_slider(capture.point)
	return true

func update(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if capture.is_empty() or capture.hand != hand: return
	if not tracked or not menu.visible or capture.scope != scope:
		if not _finish_slider(): capture.clear()
		return
	var point: Variant = _capture_point(origin, direction)
	if point == null:
		if not _finish_slider(): capture.clear()
		return
	if capture.item.kind == "color_field":
		if _owns_color(): _preview_color(point)
		else: _finish_slider()
		return
	if capture.item.kind in ["slider", "range_slider"]:
		_preview_slider(point)
		return
	var delta: Vector2 = Vector2(point.x-capture.point.x, point.y-capture.point.y)
	if _strayed(capture.item, delta): capture.moved = true
	if capture.moved and not opened.is_empty() and not popup.get("all_visible", false):
		var next := clampi(int(capture.offset) + roundi(delta.y / PITCH), 0, maxi(0, popup.choices.size() - _shown))
		if next != offset: offset = next; menu.refresh()

func _capture_point(origin: Vector3, direction: Vector3) -> Variant:
	return menu.project_pointer(origin, direction, capture.plane)

func release(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if capture.is_empty() or capture.hand != hand: return
	var valid_release: bool = tracked and menu.visible and capture.scope == scope
	if valid_release and capture.item.kind == "color_field":
		var point: Variant = _capture_point(origin, direction)
		valid_release = point != null and _owns_color()
		if valid_release: _preview_color(point)
	if _finish_slider(valid_release): return
	var request := capture.duplicate(true)
	capture.clear()
	if not valid_release or request.moved: return
	var hit: Dictionary = menu.ray_hit(origin, direction)
	if int(hit.get("target", -1)) != request.target or targets.get(request.target, {}) != request.item: return
	var point: Vector3 = menu.control_point(hit)
	if _strayed(request.item, Vector2(point.x-request.point.x, point.y-request.point.y)): return
	action(int(request.target))

const ROW_DRAG := 0.025 # as a settings page starts to scroll (library_menu DRAG_START)
## A pinch shakes the ray. A switch is its whole row, so only leaving the row, or moving far enough to
## be scrolling, gives the press up.
func _strayed(item: Dictionary, delta: Vector2) -> bool:
	return absf(delta.y) > ROW_DRAG if item.get("row", false) else delta.length() > 0.018

func cancel(hand: String) -> void:
	if capture.get("hand", "") == hand:
		if not _finish_slider(): capture.clear()

func stick_scroll(y: float, delta: float) -> bool:
	if opened.is_empty(): return false
	if popup.get("all_visible", false): return true
	if not capture.is_empty() or not is_finite(y) or absf(y) < 0.3: return true
	scroll -= y*delta*7
	if absf(scroll) >= 1:
		offset = clampi(offset + int(scroll), 0, maxi(0, popup.choices.size() - _shown)); scroll -= int(scroll); menu.refresh()
	return true
