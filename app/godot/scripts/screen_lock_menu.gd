extends RefCounted
## Presentation-only adapter: existing slider/choice code and numeric ranges stay unchanged.
const Guard := preload("res://scripts/screen_edit_lock.gd")
const TOGGLE := 618
const SAVE := 619
const TIP := "Unlock to adjust"
var menu: Node3D
var flash_until := 0

func _init(owner: Node3D) -> void: menu = owner

func row(y: float) -> void:
	var on: bool = menu._state.get("screen_edit_locked", false)
	menu.cards.toggle(TOGGLE, TOGGLE, menu.I18n.t("Lock screen"), on, y)
	menu._tips[TOGGLE] = menu.I18n.t("Unlock screen" if on else "Lock screen")

## The switch is on the first page: a page behind it, all of it locked, carries the way out in its heading.
func header(centre: Vector2) -> void:
	if not menu._state.get("screen_edit_locked", false): return
	menu._glyph(TOGGLE, "lock", centre, 0.055, true, menu.I18n.t("Unlock screen"))
	menu._buttons.back().base_color = menu.TILE

func protected_target(target: int) -> bool:
	if target >= menu.trim_panel.BASE and target < menu.trim_panel.BASE + 3: return not menu.trim_panel.blocked()
	if target in [menu.SCREEN_SET_DEFAULT, menu.SCREEN_AUTO_DEFAULT, SAVE, menu.SCREEN_CINEMA, menu.SCREEN_CINEMA_OFF, menu.ROTATION_RESET, menu.SPATIAL_FOV]: return true
	if target >= menu.ROTATION_PRESET and target < menu.ROTATION_PRESET + menu.ROTATION_ANGLES.size(): return true
	if target >= menu.SCREEN_PRESET and target < menu.SCREEN_PRESET + menu.ScreenPresets.ITEMS.size(): return true
	if target >= menu.SCREEN_EYE_LEVEL and target < menu.SCREEN_EYE_LEVEL + menu.EYE_LEVELS.size(): return true
	if menu._adjust_rows.has(target): return menu._adjust_rows[target].key in Guard.KEYS
	var nudged: Dictionary = menu._nudge_row(target)
	if not nudged.is_empty(): return nudged.key in Guard.KEYS
	if menu._adjust_rows.has(target - menu.SLIDER_RESET_BASE): return menu._adjust_rows[target - menu.SLIDER_RESET_BASE].key in Guard.KEYS
	return str(menu.choices.targets.get(target, {}).get("key", "")) in Guard.KEYS

func blocked(target: int, hand: String = "", feedback: bool = true) -> bool:
	if not menu._state.get("screen_edit_locked", false) or not protected_target(target): return false
	if feedback: menu.screen_lock_blocked.emit(hand); flash_until = Time.get_ticks_msec() + 1500
	return true

func apply() -> void:
	if not menu._state.get("screen_edit_locked", false): return
	for button in menu._buttons:
		if int(button.target) == TOGGLE: button.base_color = (menu.SELECTED if button.has("card_row") else menu.ACCENT) if Time.get_ticks_msec() < flash_until else menu.cards.rest(button) if button.has("card_row") else menu.SELECTED
		if not protected_target(int(button.target)): continue
		button.enabled = false; button["hover_disabled"] = true
		menu._tips[button.target] = menu.I18n.t(TIP)
		menu.quiet(button)
	for row in menu._adjust_rows.values():
		if row.key not in Guard.KEYS: continue
		menu.cards.lock(row.heading, row)
		row.label.modulate = menu.UiTheme.color("disabled_ink")
		row.fill.material_override.set_shader_parameter("surface_color", menu.UiTheme.color("disabled"))
		row.knob.material_override.set_shader_parameter("surface_color", menu.MUTED)

func activate(target: int) -> bool:
	if target == TOGGLE:
		menu.setting_requested.emit("screen_edit_locked", not menu._state.get("screen_edit_locked", false)); return true
	if blocked(target): return true
	if target == SAVE:
		menu.adjustment_requested.emit("screen_set_default", true); menu.refresh_values(); return true
	return false
