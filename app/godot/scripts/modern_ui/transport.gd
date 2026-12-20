extends RefCounted
const BarEditor := preload("res://scripts/modern_ui/toolbar_editor.gd")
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
	if button.base_color == menu.TILE: menu._quiet_face(button)

static func place(button: Dictionary, centre: Vector2, size: Vector2) -> void:
	button.node.position.x = centre.x
	button.node.position.y = centre.y
	button.rect = Rect2(centre - size * 0.5, size)

static func header(menu: Node3D, photo := false, show_actions := true) -> void:
	menu._backdrop.material_override.set_shader_parameter("corner_radius", 0.066)
	menu._title.modulate = menu.UiTheme.color("text")
	if show_actions: rail(menu, Vector2(1.16, 0.108), Vector2(0, 0.215))
	if not photo and show_actions:
		for x in [(BarEditor.CLOSE_X + BarEditor.SLOT_X.front()) * 0.5, (BarEditor.MORE_X + BarEditor.SLOT_X.back()) * 0.5]:
			menu._decoration(Vector2(0.0016, 0.041), Vector2(x, 0.215), menu.UiTheme.color("divider"))
	if not photo:
		# Quiet separators leave transport and slider hit areas intact.
		for x in [-0.176, 0.18]:
			menu._decoration(Vector2(0.0016, 0.045), Vector2(x, 0.025), menu.UiTheme.color("divider"))
		return
	for button in menu._buttons:
		if is_equal_approx(button.node.position.y, 0.215) and button.target != menu.PHOTO_LAYOUT and button.base_color == menu.TILE:
			menu._quiet_face(button)
