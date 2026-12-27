extends RefCounted
## UI-only state. Loading a scenery menu must not load the venue or any of its textures.
const DEFAULT := "#37ecfa"
const PRESETS := {
	DEFAULT: "Ice blue", "#467aff": "Blue", "#b259ff": "Violet", "#ff4fb5": "Rose",
	"#ff3045": "Red", "#ffba32": "Amber", "#32f599": "Mint", "#ffffff": "White",
}
const CHANNELS := ["concert_hue", "concert_saturation", "concert_brightness"]

const PICKER_KEY := "concert_pick"
const HEX := "concert_hex"
const TextInput := preload("res://scripts/system_text_input.gd")

var current := ""
var custom := "#ff7645"
# HSV cannot be recovered completely from white or black. Keep it while editing,
# including hue when saturation is zero, and round just once for the saved RGB.
var _hsv := Vector3.ZERO
var _sample: MeshInstance3D
var _code: Label3D
var _draft := ""

func rows(state: Dictionary) -> Array:
	var color := Color.from_string(str(state.get("concert_color", DEFAULT)), Color(DEFAULT))
	var html := "#" + color.to_html(false)
	if current != html:
		current = html
		_hsv = Vector3(color.h, color.s, color.v)
		if current not in PRESETS: custom = current
	var swatches := []
	for preset in PRESETS:
		swatches.append({"value":preset, "swatch":Color(preset), "label":PRESETS[preset]})
	swatches.append({"value":custom, "swatch":Color(custom), "label":"Custom"})
	return [
		{"key":"concert_lights", "value":state.get("concert_lights", true), "choices":[], "switch":true, "hint":"Audience light sticks"},
		{"key":"concert_wave", "value":state.get("concert_wave", false), "choices":[], "switch":true, "hint":"Wave your light stick to lead the crowd"},
		{"key":"concert_color", "value":current, "choices":swatches, "swatches":true},
	]

## Quick colors stay visible alongside a free color plane and the three fine controls.
func draw(menu: Node3D, state: Dictionary) -> void:
	var items := rows(state)
	var choices: RefCounted = menu.choices
	var names := ["Audience light sticks", "Lead the crowd", "Light stick color", "Hue", "Saturation", "Brightness"]
	for i in 3:
		var y: float = menu._top - .24 - i * .10
		menu._left(menu.I18n.t(names[i]), Vector2(menu.LEFT, y), menu.TEXT_BODY, .49 if i == 2 else 1.15)
		choices.field(null, items[i], Vector2(.25 if i == 2 else .61, y), .82 if i == 2 else .11, .07)
	var capture: Dictionary = choices.capture
	var key: String = capture.get("item", {}).get("key", "")
	var hsv := _adjusted(key, capture.value) if edits(key) and capture.has("value") else _hsv
	var html := _rgb(hsv)
	menu._left(menu.I18n.t("Custom"), Vector2(menu.LEFT, -.005), menu.TEXT_BODY, .227)
	_chip(menu, Vector2(-.404, -.005), Vector2(.064, .05), Color(html))
	menu._button(menu.EDIT, html.to_upper(), Vector2(-.250, -.005), Vector2(.200, .068))
	menu._tips[menu.EDIT] = menu.I18n.t("Edit")
	_code = menu._buttons.back().node.get_child(0)
	choices.color_field(PICKER_KEY, hsv, Vector2(-.41, -.176), Vector2(.52, .242))
	for i in 3:
		var y := -.085 - i * .136
		menu._left(menu.I18n.t(names[i + 3]), Vector2(-.092, y), menu.TEXT_BODY, .226)
		choices.field(null, _slider(i, hsv[i]), Vector2(.408, y), .512, .07)

func _chip(menu: Node3D, centre: Vector2, size: Vector2, color: Color) -> void:
	_sample = menu._quad(size, Vector3(centre.x, centre.y, .006), color, 14)
	_sample.material_override.set_shader_parameter("corner_radius", .013)
	_sample.material_override.set_shader_parameter("marker_outline", menu.UiTheme.color("muted"))
	_sample.material_override.set_shader_parameter("marker_outline_width", .0015)
	menu.add_child(_sample)
	menu._decorations.append(_sample)

## The input field follows the scene menu's rename dialog. A typed draft changes
## only its own swatch until Enter/Save; cancellation never has to restore a setting.
func draw_hex(menu: Node3D) -> void:
	var y: float = menu._top - .27
	var html := _hex(_draft)
	menu._button(menu.EDIT, "", Vector2(-.07, y), Vector2(1.20, .09))
	menu._left(_draft, Vector2(menu.LEFT + .02, y), menu.TEXT_BODY, .90)
	menu._left("#RRGGBB", Vector2(.335, y), menu.TEXT_BODY, .17, menu.MUTED)
	_chip(menu, Vector2(.61, y), Vector2(.104, .09), Color(html) if not html.is_empty() else menu.TILE)
	menu._button(menu.SAVE, menu.I18n.t("Save"), Vector2(.51, menu._bottom + .09), Vector2(.30, .075), not html.is_empty(), "", true)
	menu._button(menu.BACK, menu.I18n.t("Cancel"), Vector2(.16, menu._bottom + .09), Vector2(.30, .075))

static func _hex(value: String) -> String:
	var digits := value.strip_edges()
	if digits.begins_with("#") or digits.begins_with("＃"): digits = digits.substr(1)
	digits = TextInput.half_width(digits)
	if digits.length() != 6 or not Color.html_is_valid("#" + digits): return ""
	return "#" + digits.to_lower()

func _current(menu: Node3D) -> bool:
	return menu.visible and menu.modal == HEX and menu.view == "adjust" and menu.mode == "global" and menu._state.get("choice") == "galaxy_concert"

func edit_hex(menu: Node3D) -> void:
	if menu.modal.is_empty():
		menu.modal = HEX
		_draft = current.trim_prefix("#").to_upper()
	if not _current(menu): return
	# Reserve enough input length to reject pasted alpha or trailing characters
	# instead of silently truncating them to a different valid color.
	menu.editor.begin(HEX, _draft, 32, _hex_change.bind(menu, false), _hex_change.bind(menu, true),
		_hex_cancel.bind(menu), _current.bind(menu))
	if menu.editor.custom: menu.editor.editor.select_all()

func _hex_change(value: String, menu: Node3D, submit: bool) -> void:
	if not _current(menu): return
	_draft = value
	if submit: save_hex(menu)
	else: menu.refresh()

func _hex_cancel(_value: String, menu: Node3D) -> void:
	if _current(menu): menu.navigate_back()

func save_hex(menu: Node3D) -> void:
	if not _current(menu): return
	_draft = menu.editor.finish(HEX, _draft)
	var html := _hex(_draft)
	if html.is_empty():
		menu.refresh()
		return
	menu.modal = ""
	menu._choice_changed("concert_color", html)

func edits(key: String) -> bool:
	return key == PICKER_KEY or key in CHANNELS

func _slider(channel: int, fraction: float) -> Dictionary:
	var hue := channel == 0
	var value := roundi(fraction * (360.0 if hue else 100.0))
	return {"key":CHANNELS[channel], "value":value % 360 if hue else value, "slider":true,
		"span":Vector3(0, 359 if hue else 100, 1), "unit":"°" if hue else "%", "decimals":0,
		"nudge_step":1, "nudge_sides":true, "wrap":hue, "release_only":true}

func _adjusted(key: String, value: Variant) -> Vector3:
	if key == PICKER_KEY: return value
	var hsv := _hsv
	var channel := CHANNELS.find(key)
	hsv[channel] = float(value) / (360.0 if channel == 0 else 100.0)
	return hsv

func _rgb(hsv: Vector3) -> String:
	return "#" + Color.from_hsv(hsv.x, hsv.y, hsv.z).to_html(false)

func commit(key: String, value: Variant) -> String:
	_hsv = _adjusted(key, value)
	current = _rgb(_hsv)
	if current not in PRESETS: custom = current
	return current

func preview(menu: Node3D, key: String, value: Variant) -> void:
	# Release-only controls clear capture before reporting a cancellation.
	var choices: RefCounted = menu.choices
	var cancelled: bool = choices.capture.is_empty()
	var hsv := _hsv if cancelled else _adjusted(key, value)
	var html := current if cancelled else _rgb(hsv)
	menu.command.emit("preview_concert_color", html)
	if not is_instance_valid(_sample) or not is_instance_valid(_code): return
	_sample.material_override.set_shader_parameter("surface_color", Color(html))
	_code.text = html.to_upper()
	var nodes := [_sample, _code]
	var picker: Dictionary = choices.color_fields.get(PICKER_KEY, {})
	if not picker.is_empty():
		if key != PICKER_KEY: choices.show_color(PICKER_KEY, hsv)
		nodes.append_array([picker.field, picker.strip])
	for target in choices.sliders:
		var channel := CHANNELS.find(choices.targets[target].key)
		if channel < 0: continue
		if key == PICKER_KEY:
			choices._refresh_slider(target, _slider(channel, hsv[channel]).value)
		elif channel != CHANNELS.find(key):
			continue
		var slider: Dictionary = choices.sliders[target]
		nodes.append(slider.node)
		for nudge in slider.nudges: nodes.append(nudge.node)
	menu.composition_nodes_changed.emit(nodes)
