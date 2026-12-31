extends RefCounted
## Settings > Video > Naming rule for screenshots and recordings: how saved screenshots, recordings and loop clips are called. On top the names the next
## ones would get, from the film that is open or an example; below them four usual makes, and the parts to press together.
## Each part keeps its place and shows its number in the name. Nothing counts before Save; Back leaves all as it was.
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const CaptureName := preload("res://scripts/capture_name.gd")
const TextInput := preload("res://scripts/system_text_input.gd")
const Keyboard := preload("res://scripts/ray_keyboard_layout.gd")
const PAGE := "names"
const KEY := "capture_name_page"
const GAP := "capture_name_gap"
const TAG := "capture_name_text"
const BASE := 28800                     # The keyboard's, for words of one's own.
const FIELD := BASE + 20
const KEYS := BASE + 40
const TAKE := BASE + 6
const SYSTEM := BASE + 8
const COLUMNS := 4

var menu: Node3D
## The open film's (video_capture.gd), which knows its names.
var captures: RefCounted
var parts: Array = []
var gap := "_"
var text := ""
var typed := ""
var writing := false
var system_keyboard := false
var shift := false
var symbols := false
var _open := false

func _init(library: Node3D) -> void: menu = library

func shown() -> bool:
	return captures != null and menu.visible and menu.section == menu.Section.SETTINGS and menu.settings_page == PAGE and not menu.archives.browsing

## Filled in on the ordinary board, as every form.
func form_shown() -> bool: return writing and shown()

func _saved() -> Dictionary: return captures.name_rule

func open() -> void:
	_open = true
	_take(_saved())

func shut() -> void:
	hush()
	_open = false; writing = false; system_keyboard = false

## The menu closes; what was put together stays for its next opening.
func hush() -> void: _end_input()

func _take(rule: Dictionary) -> void:
	parts = rule.get("parts", CaptureName.USUAL).duplicate(); gap = rule.get("gap", CaptureName.GAPS[0]); text = rule.get("text", "")

func _rule() -> Dictionary: return CaptureName.normalize({"parts": parts, "gap": gap, "text": text})

func choose(key: String, value: Variant) -> bool:
	if key != KEY and key != GAP: return false
	if not shown() or writing: return true
	if key == GAP: gap = str(value)
	elif value is int: parts = CaptureName.PRESETS[value].duplicate()
	else:
		match value:
			"usual": _take({})
			"edit": _write()
			"save":
				menu.setting_changed.emit(CaptureName.KEY, _rule())
				menu.close_settings_page()
				return true
			_:
				if value in parts: parts.erase(value)
				elif value == CaptureName.TEXT and text.is_empty(): _write()
				elif value in CaptureName.PARTS: parts.append(value)
	menu.refresh()
	return true

## Back from the keyboard is back to the parts, with the words as they were.
func back() -> bool:
	if not form_shown(): return false
	_leave_form()
	return true

func _leave_form() -> void:
	_end_input()
	writing = false; system_keyboard = false
	menu.refresh()

# --- Words of one's own ---------------------------------------------------------------

func _write() -> void:
	typed = text; writing = true; shift = false; symbols = false
	_begin_input()

func _context() -> String:
	return TAG if form_shown() and (system_keyboard or TextInput.uses_custom(TAG)) else ""

func _begin_input() -> void:
	_end_input()
	if _context().is_empty(): return
	menu.system_text_input.begin(TAG, typed, CaptureName.LETTERS, func(value): typed = value; menu.refresh.call_deferred(),
		func(_value): _done(), Callable(), form_shown, system_keyboard, false)

func _end_input() -> void:
	if menu.system_text_input.context == TAG: typed = menu.system_text_input.finish(TAG, typed)

func _done() -> void:
	_end_input()
	text = typed.strip_edges()
	if text.is_empty(): parts.erase(CaptureName.TEXT)
	elif CaptureName.TEXT not in parts: parts.append(CaptureName.TEXT)
	_leave_form()

func action(target: int) -> bool:
	if target < BASE or target >= BASE + 100 or not form_shown(): return false
	if target >= KEYS and target < KEYS + 40:
		var value: String = (menu.SYMBOLS if symbols else menu.KEYS)[(target - KEYS) / 10][(target - KEYS) % 10]
		_add(value.to_upper() if shift else value); shift = false
	else:
		match target:
			FIELD: _begin_input()
			BASE + 1: shift = not shift
			BASE + 2: symbols = not symbols
			BASE + 3: _add(" ")
			BASE + 4: if _context().is_empty(): typed = typed.left(-1)
			BASE + 5: _add(TextInput.clean(menu.translation_settings.form._clipboard(), CaptureName.LETTERS))
			TAKE: _done(); return true
			SYSTEM:
				system_keyboard = true
				if not menu.system_text_input.active(TAG) or not menu.system_text_input.use_system_keyboard(): _begin_input()
	menu.refresh()
	return true

func _add(value: String) -> void:
	if _context().is_empty(): typed = (typed + value).left(CaptureName.LETTERS)

# --- Drawing --------------------------------------------------------------------------

func draw() -> void:
	if not _open: open()
	if writing: _draw_form(); return
	menu.choices.begin(PAGE)
	var width: float = menu._row_width(); var left: float = menu._row_x() - width * 0.5
	var examples: Dictionary = captures.name_examples(_rule()) if not parts.is_empty() else {}
	_line(I18n.t("Example"), left, 0.374, width, 16, menu.MUTED)
	_plate(Rect2(left, 0.222, width, 0.130))
	if parts.is_empty(): _line(I18n.t("Pick at least one part"), left + 0.03, 0.287, width - 0.06, 18, UiTheme.color("text"))
	else:
		var lead: float = maxf(menu.text_width(I18n.t("Screenshot"), 16), menu.text_width(I18n.t("Recording"), 16)) + 0.03
		for spec in [["Screenshot", "screenshot", 0.317], ["Recording", "recording", 0.257]]:
			_line(I18n.t(spec[0]), left + 0.03, spec[2], lead, 16, menu.MUTED)
			var name := _line("", left + 0.03 + lead, spec[2], width, 18, UiTheme.color("text"))
			name.text = _middle(str(examples.get(spec[1], "")), width - 0.06 - lead); name.set_meta("example", spec[1])
	_line(I18n.t("Ready-made"), left, 0.184, width, 16, menu.MUTED)
	var half := (width - 0.016) * 0.5
	for index in CaptureName.PRESETS.size():
		var preset: Array = CaptureName.PRESETS[index]
		var chosen := parts == preset
		var button := _press(index, CaptureName.words(preset), Rect2(left + (index % 2) * (half + 0.016), 0.092 - (index / 2) * 0.080, half, 0.070), chosen)
		var caption: Label3D = button.node.get_child(0)
		if chosen: caption.font = menu.ui_bold_font()
		menu._fit_label(caption, half - 0.040)
		if caption.text != CaptureName.words(preset): menu._tips[button.target] = CaptureName.words(preset)
	_line(I18n.t("Or put it together: press to add at the end, press again to take out"), left, -0.026, width, 16, menu.MUTED)
	var each := (width - 0.012 * (COLUMNS - 1)) / COLUMNS
	var stands: Dictionary = captures.name_examples({}).get("parts", {})
	for index in CaptureName.PARTS.size(): _part(CaptureName.PARTS[index], stands, Rect2(left + (index % COLUMNS) * (each + 0.012), -0.140 - (index / COLUMNS) * 0.104, each, 0.092))
	_line(I18n.t("Between the parts"), left, -0.302, width * 0.5, 18, UiTheme.color("text"))
	menu.choices.field(null, {"key": GAP, "value": gap, "compact": true,
		"choices": CaptureName.GAPS.map(func(value): return {"value": value, "label": "A%sB" % value, "literal": true})}, Vector2(left + width - 0.24, -0.302), 0.48)
	var rule := _rule()
	for spec in [["usual", "Use the default", 0, parts != CaptureName.USUAL or gap != CaptureName.GAPS[0]], ["save", "Save", 1, not parts.is_empty() and rule != _saved()]]:
		var button := _press(spec[0], I18n.t(spec[1]), menu._session_action(spec[2]), false, spec[0] == "save" and spec[3])
		menu._set_button_enabled(button, spec[3])

## A part of the name: its number in it, or a plus; what it is, and what it says for this film.
func _part(part: String, stands: Dictionary, span: Rect2) -> void:
	var at := parts.find(part)
	var own := part == CaptureName.TEXT
	if own: span.size.x -= 0.074
	var button := _press(part, "", span, at >= 0)
	button.node.material_override.set_shader_parameter("corner_radius", 0.020)
	button["part"] = part
	var x := 0.036 - span.size.x * 0.5
	if at >= 0:
		var disc: MeshInstance3D = menu._quad(Vector2.ONE * 0.040, Vector3(x, 0, 0.004), UiTheme.color("text"), 14)
		disc.material_override.set_shader_parameter("corner_radius", 0.020); disc.material_override.set_shader_parameter("rim", 0.0)
		button.node.add_child(disc)
		var number: Label3D = menu._label(str(at + 1), Vector3(x, 0, 0.007), 16, button.node)
		number.font = menu.ui_bold_font(); number.modulate = Color(UiTheme.color("panel"), 1.0); number.render_priority = 16
	else: menu._icon("plus", Vector3(x, 0, 0.004), 0.026, menu.MUTED, button.node).material_override.render_priority = 15
	var room := span.size.x - 0.078
	var said := str(stands.get(part, "")) if not own else text if not text.is_empty() else I18n.t("Not set")
	for spec in [[I18n.t(CaptureName.LABELS[part]), 0.018, 18, button.foreground], [menu._fit_title(said, "", room, 16), -0.020, 16, button.foreground if at >= 0 else menu.MUTED]]:
		var label: Label3D = menu._label(spec[0], Vector3(x + 0.030, spec[1], 0.004), spec[2], button.node)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.modulate = spec[3]; label.render_priority = 15
		if at >= 0 and spec[2] == 18: label.font = menu.ui_bold_font()
		menu._fit_label(label, room)
	if not own: return
	var edit := _press("edit", "", Rect2(span.end.x + 0.008, span.position.y, 0.066, span.size.y), false)
	menu._icon("edit", Vector3(0, 0, 0.004), 0.032, edit.foreground, edit.node).material_override.render_priority = 15
	menu._tips[edit.target] = I18n.t("Your own text")

func _press(value: Variant, caption: String, span: Rect2, chosen: bool, primary := false) -> Dictionary:
	menu.choices._button({"kind": "choose", "key": KEY, "value": value}, caption, span.get_center(), span.size, null, chosen)
	var button: Dictionary = menu._buttons.back()
	button["caption_grown"] = true
	if primary: button.base_color = menu.ACCENT; button.foreground = UiTheme.color("primary_ink")
	elif not chosen: button.base_color = menu._card_fill()
	button.node.material_override.set_shader_parameter("surface_color", button.base_color)
	button.node.material_override.set_shader_parameter("corner_radius", span.size.y * 0.5)
	(button.node.get_child(0) as Label3D).modulate = button.foreground
	return button

func _plate(span: Rect2) -> void:
	var centre := span.get_center()
	var node: MeshInstance3D = menu._quad(span.size, Vector3(centre.x, centre.y, 0.001), menu._card_fill(), 11)
	node.material_override.set_shader_parameter("corner_radius", 0.022)
	menu.add_child(node); menu._decorations.append(node)

func _line(caption: String, left: float, y: float, room: float, size: int, ink: Color) -> Label3D:
	var label: Label3D = menu._label(caption, Vector3(left, y, 0.006), size)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.modulate = ink
	menu._fit_label(label, room)
	return label

## A name too long for its line loses its middle: what the rule puts at either end stays.
func _middle(name: String, room: float) -> String:
	if menu.text_width(name, 18) <= room: return name
	var tail := name.right(mini(34, name.length() / 2))
	return menu._fit_title(name.left(name.length() - tail.length()), tail, room, 18)

func _draw_form() -> void:
	var typing := not _context().is_empty()
	var width := 1.2; var y := 0.27
	menu._button(FIELD, "", Vector2(0.17, y), Vector2(width, 0.09), true, "", true)
	var button: Dictionary = menu._buttons.back()
	var name: Label3D = button.node.get_child(0)
	name.text = I18n.t("Your own text"); menu.set_label_size(name, 16)
	name.position = Vector3(0.03 - width / 2, 0.017, 0.004); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var detail: Label3D = menu._label("", Vector3(0.03 - width / 2, -0.017, 0.004), 21, button.node)
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; detail.modulate = UiTheme.color("account_editor_ink")
	var input: RefCounted = menu.system_text_input
	input.mirror.draw(menu, button, detail, typed, width - 0.08, 21, input.editor if input.active(TAG) else null)
	if not typing: Keyboard.draw(menu, BASE, KEYS, true, shift, symbols, Vector2.ZERO)
	var actions := 0.14 if typing else -0.51
	if not typing and not TextInput.system_keyboard_hidden():
		menu._button(SYSTEM, I18n.t("System input method"), Vector2(-0.245, actions), Vector2(0.39, 0.07))
	menu._button(TAKE, I18n.t("Done"), Vector2(0.585, actions), Vector2(0.37, 0.07), true, "", true)
