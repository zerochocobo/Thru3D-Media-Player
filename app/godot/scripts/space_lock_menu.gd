extends RefCounted
## Presentation of the space lock in the VR screen page and the stereo focus controls: what it
## pauses shows a lock where its value was, and touching it points back at the switch.
const KEYS := ["view_horizontal", "view_vertical", "view_zoom", "stereo_focus", "stereo_size"]
var menu: Node3D
var flash_until := 0

func _init(owner: Node3D) -> void: menu = owner

func active() -> bool:
	return menu._state.get("space_lock", false) and int(menu._state.get("geometry", 0)) != 0

func protected_target(target: int) -> bool:
	if target == menu.NUDGE_UP + menu.STEREO_SIZE or target == menu.NUDGE_DOWN + menu.STEREO_SIZE: return true
	if target >= menu.STEREO_FOCUS_MODE and target < menu.STEREO_FOCUS_MODE + menu.FOCUS_MODES.size(): return true
	if menu._adjust_rows.has(target): return menu._adjust_rows[target].key in KEYS
	if menu._adjust_rows.has(target - menu.SLIDER_RESET_BASE): return menu._adjust_rows[target - menu.SLIDER_RESET_BASE].key in KEYS
	return false

func blocked(target: int, hand: String = "") -> bool:
	if not active() or not protected_target(target): return false
	menu.space_lock_blocked.emit(hand)
	flash_until = Time.get_ticks_msec() + 1500
	menu.refresh_values()
	return true

func _lock(parent: Node, holder: Dictionary, location: Vector3, size: float) -> void:
	if not is_instance_valid(holder.get("space_lock_icon")):
		holder["space_lock_icon"] = menu._icon("lock", location, size, menu.ACCENT, parent)

func apply() -> void:
	if not active(): return
	var flashing := Time.get_ticks_msec() < flash_until
	for button in menu._buttons:
		var target := int(button.target)
		if target == menu.VR_LOCK_GROUP:
			button.base_color = menu.ACCENT if flashing else menu.TILE
			continue
		if target == menu.VR_SPACE_LOCK_ON:
			button.base_color = menu.ACCENT if flashing else menu.SELECTED
			_lock(button.node, button, Vector3(-0.12, 0, 0.004), 0.026)
			continue
		if not protected_target(target): continue
		if menu._adjust_rows.has(target - menu.SLIDER_RESET_BASE):
			button.enabled = false; button.node.visible = false
			continue
		if menu._adjust_rows.has(target): continue
		button.enabled = false; button["hover_disabled"] = true
		for child in button.node.get_children():
			if child is Label3D: child.modulate = menu.UiTheme.color("disabled_ink")
		if button.base_color == menu.SELECTED: _lock(button.node, button, Vector3(-0.12, 0, 0.004), 0.024)
	for row in menu._adjust_rows.values():
		if row.key not in KEYS: continue
		row.button.enabled = false; row.button["hover_disabled"] = true
		row.heading.modulate = menu.UiTheme.color("disabled_ink")
		row.label.text = ""
		row.fill.visible = false; row.knob.visible = false
		row.track.material_override.set_shader_parameter("surface_color", menu.UiTheme.color("disabled"))
		_lock(row.label.get_parent(), row, Vector3(row.label.position.x - 0.016, row.label.position.y, 0.004), 0.03)
