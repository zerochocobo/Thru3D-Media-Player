extends RefCounted
const UiTheme := preload("res://scripts/ui_theme.gd")
## The entry stays in place when its compact transport opens beside it.
const PLAY := -5401
const ENTER_MS := 120
const LEAVE_MS := 650
const WIDTH := 0.66
var host: Node3D
var toggle_playback: Callable
var expanded := false
var active := false
var anchor := Vector2.ZERO
var open_target := 0
var _inside := {}
var _entered := {}
var _last_inside := 0
var _panel: MeshInstance3D

func _init(menu: Node3D, toggle_action: Callable) -> void:
	host = menu; toggle_playback = toggle_action

func reset() -> void:
	expanded = false; active = false; _inside.clear(); _entered.clear()

func begin_layout() -> void:
	active = false
	_panel = null # The host frees the previous layout.

## Music changes must not recreate the browser's rows, thumbnails or navigation.
func redraw(state: Dictionary) -> void:
	if not active: return
	for index in range(host._buttons.size() - 1, -1, -1):
		var button: Dictionary = host._buttons[index]
		if button.target not in [open_target, PLAY]: continue
		host._tips.erase(button.target)
		button.node.free()
		host._buttons.remove_at(index)
	if is_instance_valid(_panel):
		for index in range(host._ray_blockers.size() - 1, -1, -1):
			if host._ray_blockers[index].node == _panel: host._ray_blockers.remove_at(index)
		host._decorations.erase(_panel)
		_panel.free(); _panel = null
	host._buttons_generation += 1
	draw(open_target, anchor, state)
	host._update_highlights()
	host.composition_layout_changed.emit()

## [size]: the entry's diameter, to match the host's other buttons (the reading ring's are larger).
func draw(target: int, point: Vector2, state: Dictionary, size: float = 0.08) -> void:
	active = true; anchor = point; open_target = target
	if not expanded:
		draw_entry(target, point, state, size)
		return
	var centre := point - Vector2((WIDTH - 0.08) / 2, 0)
	draw_transport(centre, state)
	host._round(target, "expand", point, 0.075, true, false, host.I18n.t("Manage music"))
	host._buttons.back().node.position.z = 0.012
	_popup_button(host._buttons.back().node)

## An editable toolbar keeps the entry under the pointer while the transport
## opens on its own row. Other hosts still use draw() for the inline version.
func draw_entry(target: int, point: Vector2, state: Dictionary, size: float = 0.08) -> void:
	active = true; anchor = point; open_target = target
	host._round(target, "music", point, size, true, false, host.I18n.t("Manage music" if expanded else "Music"))
	if state.get("audio_active", false):
		host._buttons.back().base_color = UiTheme.color("selected")
		host._buttons.back().node.material_override.set_shader_parameter("surface_color", UiTheme.color("selected"))

func draw_transport(centre: Vector2, state: Dictionary, detached := false) -> void:
	# This is a popup plane: growing the main panel's capture to include this leftward
	# extension can stretch its previous XR image for a frame and changes stereo depth.
	var panel: MeshInstance3D = host._quad(Vector2(WIDTH, 0.115), Vector3(centre.x, centre.y, 0.004), host.PANEL, 30)
	_panel = panel
	panel.material_override.set_shader_parameter("corner_radius", 0.035)
	host.add_child(panel); host._decorations.append(panel); host._block_rays(panel, Vector2(WIDTH, 0.115), 0.035)
	var title: String = host.I18n.t(str(state.get("audio_title", "Choose audio")))
	var play_left := detached and anchor.x <= centre.x
	var text_x := -WIDTH / 2 + (0.13 if play_left else 0.025)
	var label: Label3D = host._label(host._fit_title(title, "", 0.40, 20), Vector3(text_x, 0, 0.008), 20, panel)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.render_priority = 32
	label.set_meta("music_text_width", 0.40)
	var paused: bool = state.get("audio_paused", true) or str(state.get("audio_current", "")).is_empty()
	var play_at := anchor - Vector2(0.105, 0)
	if detached: play_at = centre + Vector2((WIDTH * 0.5 - 0.067) * (-1 if play_left else 1), 0)
	host._round(PLAY, "play" if paused else "pause", play_at, 0.082, true, true, host.I18n.t("Play" if paused else "Pause"))
	host._buttons.back().node.position.z = 0.012
	_popup_button(host._buttons.back().node)

func _popup_button(node: MeshInstance3D) -> void:
	node.material_override.render_priority = 31
	for child in node.get_children():
		if child is Label3D: child.render_priority = 32
		elif child is MeshInstance3D: child.material_override.render_priority = 32

func activate(target: int) -> bool:
	if not active or not expanded or target != PLAY: return false
	if toggle_playback.is_valid(): toggle_playback.call()
	return true

## [known_hit]: the host's ray_hit() for this ray when the caller already has it.
func update(hand: String, origin: Vector3, direction: Vector3, tracked: bool, known_hit: Variant = null) -> void:
	if not active or not host.visible:
		reset(); return
	var now := Time.get_ticks_msec()
	var hit: Dictionary = (known_hit if known_hit is Dictionary else host.ray_hit(origin, direction)) if tracked else {}
	var target := int(hit.get("target", host.NONE))
	var over := target == open_target or (expanded and target == PLAY)
	if expanded and is_instance_valid(_panel) and not hit.is_empty() and target == host.NONE:
		var local := _panel.to_local(host.to_global(hit.point))
		over = absf(local.x) <= WIDTH * 0.5 and absf(local.y) <= 0.0575 and absf(local.z) < 0.001
	_inside[hand] = over
	if over:
		_last_inside = now
		if not _entered.has(hand): _entered[hand] = now
	else: _entered.erase(hand)
	var next := expanded
	if not expanded and over and now - int(_entered[hand]) >= ENTER_MS and not host.has_pointer_capture(): next = true
	elif expanded and not _inside.values().has(true) and now - _last_inside >= LEAVE_MS: next = false
	if next != expanded:
		expanded = next; host.refresh_music_quick_controls(); host.composition_layout_changed.emit()
