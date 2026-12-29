extends "res://scripts/controls_page.gd"
## The same page with this PC's keyboard and mouse. Hand gestures have no use here.
const Desk := preload("res://pcvr/desk_input.gd")
const TOP := 0.02
const LINES := 5
var desk: Node

func tabs() -> Array: return [0, MAPPING]
func device_kinds() -> Array: return ["keyboard", "mouse"]
func mapping_top() -> float: return TOP

func items() -> Array[Dictionary]:
	if mode != MAPPING: return super()
	# The keyboard and the mouse stand in for the right hand, so its keys come first; a whole stick needs a gamepad's.
	var rows := super().filter(func(row): return not row.slot.ends_with("/stick"))
	var result: Array[Dictionary] = []
	for hand in ["right_hand/", "left_hand/"]: result.append_array(rows.filter(func(row): return row.slot.begins_with(hand)))
	return result

func mouse_rows() -> Array[Dictionary]:
	if not is_instance_valid(desk): return []
	return [{"title": I18n.t("Mouse speed"), "key": Desk.SPEED, "value": desk.speed, "slider": true, "span": Desk.SPEEDS,
			"unit": "%", "decimals": 0, "reset_value": Desk.USUAL},
		{"title": I18n.t("Use the mouse right after starting"), "key": Desk.AT_START, "value": desk.at_start, "switch": true,
			"hint": "Off: click the player's window on the desktop to use the mouse"}]

## How the mouse behaves stands above what its buttons do, and stays there while the list moves.
func draw_mapping_head() -> void:
	super()
	var rows := mouse_rows()
	for index in rows.size():
		var row: Dictionary = rows[index]
		menu._button(menu.NONE, "", Vector2(0.12, 0.262 - index * 0.078), Vector2(1.28, 0.072), true)
		var button: Dictionary = menu._buttons.back()
		# The surface of a settings row, whatever it holds.
		menu._style_face(button.node, menu.Finish.FIELD)
		button.base_color = menu._card_color()
		button["settings_row"] = index
		button.node.material_override.set_shader_parameter("surface_color", button.base_color)
		label(row.title, Vector2(-0.60, 0), 18, INK, button.node, 0.62, false)
		var right: float = button.node.mesh.size.x * 0.5 - 0.035
		var first: int = menu._buttons.size()
		menu.choices.setting(button.node, row, right)
		if row.get("switch", false):
			menu.choices.toggle_row(button, row, right)
			menu._tips[button.target] = I18n.t(row.hint)
		else: button.enabled = false
		if modal():
			for part in menu._buttons.slice(first) + [button]: part.enabled = false
