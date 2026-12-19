extends "res://scripts/ray_menu.gd"
## The node stays open for navigation while the palette is tucked away.
## Only the presented surface participates in ray picking or XR quad capture.
signal action(command: String, value: Variant)

const Swatches := preload("res://scripts/toolbox/doodle_swatches.gd")
const Quick := preload("res://scripts/music_quick_controls.gd")
const COLORS := [Color("26e8bb"), Color("339bff"), Color("ab7aff"), Color("ff5078"),
	Color("ff8536"), Color("ffe34b"), Color("ffffff"), Color("191b29")]
const DIAMETERS := [0.005, 0.012, 0.025]
const BRUSHES := ["round", "neon", "ribbon", "stars", "eraser", "lightning", "butterflies"]
const BRUSH_TITLES := ["Round brush", "Neon", "Rainbow ribbon", "Stardust", "Erase stroke", "Lightning", "Butterflies"]
const COLOR_TITLES := ["Mint", "Blue", "Violet", "Rose", "Orange", "Yellow", "White", "Black"]
const BRUSH := 500
const COLOR := 510
const DIAMETER := 520
enum { UNDO = 530, REDO, MUSIC, MOVE, ADJUST, FINISH, NEW, RESUME, CONFIRM_NEW,
	SAVE, PLACE, EXPORT, SIMPLIFY, BRING, LARGER, SMALLER, RETURN,
	SWAP, STRAIGHT, MIRROR, PICK, RESET_POSE, HIDE_PALETTE }
const COMMANDS := {UNDO:"undo", REDO:"redo", MUSIC:"music", MOVE:"move", ADJUST:"adjust",
	BRING:"bring", LARGER:"larger", SMALLER:"smaller", SAVE:"save", PLACE:"place", EXPORT:"export",
	SWAP:"swap", STRAIGHT:"straight", MIRROR:"mirror", PICK:"pick", RESET_POSE:"reset_pose"}
const LAYOUT_KEYS := ["brush", "color", "diameter", "undo", "redo", "empty", "can_place",
	"can_move", "moving", "flying", "adjusting", "busy", "limit", "status", "status_args",
	"wrist", "floating", "stick_toggle", "straight", "mirror", "picking"]
const MUSIC_KEYS := ["audio_current", "audio_title", "audio_paused", "audio_active"]
const WIDTH := 1.20
const PALETTE_HEIGHT := .886
const SURFACE_PRIORITY := 27 # Above input models (26), below tooltips (40) and rays.
const PRIORITY_OFFSET := SURFACE_PRIORITY - 10 # RayMenu backdrop

var _state := {}
var _page := ""
var _before_new := ""
var _simplify := false
var _wrist := preload("res://scripts/toolbox/doodle_wrist.gd").new()
var _present := false
var _tucked := 0.
var _scale_label: Label3D
var _scale_next := 0
var _track: Label3D
var _transport: MeshInstance3D

func _ready() -> void:
	super._ready()
	set_meta("menu_capture_tight", true)
	# Keep the raised controls together on the full-resolution panel quad.
	set_meta("menu_popup_priority", 40)
	_backdrop.set_meta("menu_hole_priority", SURFACE_PRIORITY)
	_backdrop.material_override.render_priority = SURFACE_PRIORITY
	set_scene_overlay(true)

func _place_device_status(_centre: Vector2) -> void: pass
func has_pointer_capture() -> bool: return false
func blocked() -> bool: return not _page.is_empty() or _state.get("busy", false)
func presented() -> bool: return visible and _present
func composition_root() -> Node3D: return self
func composition_visible() -> bool: return presented()

func open(state: Dictionary) -> void:
	_wrist.reset()
	_tucked = 0.
	_present = false
	_state = state.duplicate()
	_simplify = false
	visible = true
	_show("draft" if state.get("draft", false) else "")

func dismiss() -> void:
	_wrist.reset()
	_present = false
	super.dismiss()

func sync(state: Dictionary) -> void:
	var old := _state
	_state = state.duplicate()
	if not visible: return
	if old.get("wrist", "left_hand") != state.get("wrist", "left_hand") or old.get("floating") != state.get("floating"):
		_wrist.reset()
		_tucked = 0.
		_present = false
		clear_pointer_visuals()
	for key in LAYOUT_KEYS:
		if old.get(key) != state.get(key):
			refresh()
			return
	# Playback time, geometry counters and continuous two-hand scaling never
	# rebuild the controls under a ray. Only a changed visible label repaints.
	if is_instance_valid(_track):
		for key in MUSIC_KEYS:
			if old.get("music", {}).get(key) != state.get("music", {}).get(key):
				_update_track()
				break
	if is_instance_valid(_scale_label): _update_scale()

func set_status(text: String, args: Array = []) -> void:
	_state.status = text
	_state.status_args = args
	if visible: refresh()

func show_floating() -> void:
	_tucked = 0.

func tuck_floating() -> void:
	if not _state.get("floating", false) or blocked(): return
	# A simple controller has no stick click. Give it the palette back
	# automatically after a pause between strokes.
	_tucked = INF if _state.get("stick_toggle", false) else 1.2
	if not _present: return
	_present = false
	clear_pointer_visuals()
	_set_surface_visibility()

func _in_view(head: Transform3D) -> bool:
	var toward := global_position - head.origin
	var distance := toward.length() / XRServer.world_scale
	return distance > .35 and distance < 1.7 and toward.normalized().dot(-head.basis.z) > .65

func toggle_floating(head: Transform3D) -> void:
	if not visible or not _state.get("floating", false): return
	if _present and not blocked() and _in_view(head):
		tuck_floating()
	else:
		show_floating()
		clear_pointer_visuals()
		_present = false
		tick(head, 0.)

func _floating_pose(head: Variant, delta: float, busy: bool, right: bool) -> Variant:
	if busy or not head is Transform3D or not head.is_finite(): return null
	_tucked = maxf(0., _tucked - delta)
	if _tucked > 0. and not blocked(): return null
	# Anchor on reveal, never chase the viewer's head while pointing. Keep
	# the dominant hand's side of the drawing space clear for the first line.
	if _present and (_state.get("stick_toggle", false) or _in_view(head)): return global_transform
	var offset := Vector3(0., -.10, -.96) if blocked() else Vector3(.27 if right else -.27, -.22, -.96)
	var unit := XRServer.world_scale
	var pose: Transform3D = head.orthonormalized().translated_local(offset * unit)
	pose.basis = pose.basis.scaled(Vector3.ONE * (.49 * unit))
	return SurfaceLayout.facing(pose, head.origin, Vector3.ZERO, head.basis.y)

func tick(head: Variant, delta: float, wrist: Variant = null, inking: bool = false) -> void:
	if not visible: return
	var right: bool = _state.get("wrist", "left_hand") == "right_hand"
	var aiming: bool = _hover.get("left_hand" if right else "right_hand", NONE) != NONE
	var pose: Variant = _floating_pose(head, delta, inking, right) if _state.get("floating", false) \
		else _wrist.step(head, delta, wrist, inking, right, aiming)
	if pose != null and pose != global_transform: global_transform = pose
	if _present != (pose != null):
		_present = pose != null
		if not _present: clear_pointer_visuals()
		_set_surface_visibility()
	if _present and is_instance_valid(_scale_label): _update_scale()

func _set_surface_visibility() -> void:
	# Also hide the ordinary 3D fallback when this runtime has no native quad.
	_backdrop.visible = _present
	for button in _buttons: button.node.visible = _present
	for label in _labels: label.visible = _present
	for decoration in _decorations: decoration.visible = _present

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if not presented(): return
	super.update_pointer(hand, origin, direction, tracked and hand != _state.get("wrist", "left_hand"))

func press_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if not presented() or hand == _state.get("wrist", "left_hand"): return false
	return super.press_pointer(hand, origin, direction, tracked)

func request_close() -> void:
	if not visible or _state.get("busy", false): return
	if _page == "new": _show(_before_new)
	elif _page == "finish": _show("")
	elif _state.get("adjusting", false): action.emit("adjust", null)
	elif _state.get("moving", false): action.emit("move", null)
	elif _state.get("picking", false): action.emit("pick", null)
	else: action.emit("close", null)

func _show(page: String) -> void:
	if _state.get("floating", false) and page.is_empty() != _page.is_empty():
		_present = false
		_tucked = 0.
		clear_pointer_visuals()
	_page = page
	refresh()

func _activate(target: int) -> void:
	if _state.get("busy", false): return
	match target:
		CLOSE: action.emit("close", null)
		HIDE_PALETTE: tuck_floating()
		RETURN: request_close()
		Quick.PLAY:
			action.emit("music" if str(_state.get("music", {}).get("audio_current", "")).is_empty() else "music_toggle", null)
		FINISH:
			_simplify = false
			_show("finish")
		SIMPLIFY:
			_simplify = not _simplify
			refresh()
		NEW:
			_before_new = _page
			_show("new")
		RESUME, CONFIRM_NEW:
			_show("")
			action.emit("resume" if target == RESUME else "new", null)
		_:
			if COMMANDS.has(target):
				action.emit(COMMANDS[target], _simplify if target in [SAVE, PLACE, EXPORT] else null)
			elif target >= BRUSH and target < BRUSH + BRUSHES.size():
				action.emit("brush", BRUSHES[target - BRUSH])
			elif target >= COLOR and target < COLOR + COLORS.size():
				action.emit("color", COLORS[target - COLOR])
			elif target >= DIAMETER and target < DIAMETER + DIAMETERS.size():
				action.emit("diameter", DIAMETERS[target - DIAMETER])

func _draw() -> void:
	_clear_layout()
	_track = null
	_transport = null
	_scale_label = null
	var status := str(_state.get("status", ""))
	if status.is_empty() and _state.get("limit", false): status = "Drawing is full"
	var height := PALETTE_HEIGHT
	if _page == "finish":
		height = .46
		_finish()
	elif _page in ["draft", "new"]:
		height = .315
		_draft()
	elif _state.get("adjusting", false):
		height = .6
		_reposition()
	elif _state.get("moving", false):
		height = .313
		_movement()
	else:
		_palette()
	if not status.is_empty():
		var message := I18n.t(status)
		var args: Array = _state.get("status_args", [])
		if not args.is_empty(): message = message % args
		var line := _label(_fit_title(message, "", 1.12, 23), Vector3(0, height * .5 + .015, .004), 23)
		match status:
			"Drawing is full", "Drawing is nearly full", "Saved to My items. Could not place here.":
				line.modulate = UiTheme.color("warning")
			"Draft could not be saved", "Could not save draft. Close again to discard changes.", \
			"Could not save drawing", "Could not export drawing", "Could not open draft":
				line.modulate = UiTheme.color("danger")
			_: line.modulate = ACCENT
	var extra := .065 if not status.is_empty() else 0.
	_set_backdrop(Vector2(WIDTH, height + extra), Vector2(0, extra * .5))
	_block_rays(_backdrop, _backdrop.mesh.size)
	# Eye-buffer fallback has no XR mask. Raise only newly built controls,
	# preserving the relative order of tiles, labels and colour swatches.
	for button in _buttons: _raise_control(button.node)
	for label in _labels: _raise_control(label)
	for decoration in _decorations: _raise_control(decoration)
	_update_highlights()
	_set_surface_visibility()

func _raise_control(node: Node) -> void:
	if node is MeshInstance3D: node.material_override.render_priority += PRIORITY_OFFSET
	elif node is Label3D: node.render_priority += PRIORITY_OFFSET
	for child in node.get_children(): _raise_control(child)

func _art(parent: Node3D, kind: String, ink: Color, at: Vector2, size: Vector2) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = size
	node.mesh = quad
	node.position = Vector3(at.x, at.y, .005)
	var mat := _material(Color.WHITE, 14)
	mat.albedo_texture = Swatches.texture(kind, ink)
	node.material_override = mat
	parent.add_child(node)
	if parent == self: _decorations.append(node)
	return node

func _caption(item: Dictionary, width: float, point_size: int = 23) -> Label3D:
	item.caption_grown = true
	var label: Label3D = item.node.get_child(0)
	while point_size > 16 and text_width(label.text, point_size) > width: point_size -= 1
	set_label_size(label, point_size)
	return label

func _control(target: int, key: String, icon: String, at: Vector2, width: float,
		enabled := true, selected := false, height := .101) -> void:
	_button(target, I18n.t(key), at, Vector2(width, height), enabled, "", selected)
	var item: Dictionary = _buttons.back()
	var label := _caption(item, width - (.096 if icon else .027))
	if icon.is_empty(): return
	var ink: Color = item.foreground if enabled else MUTED
	var x := -(text_width(label.text, label.font_size / TEXT_RASTER_SCALE) + .018) * .5
	label.position.x = .034
	if Swatches.MARKS.has(icon):
		_art(item.node, icon, ink, Vector2(x, 0), Vector2.ONE * .047)
	else:
		_icon(icon, Vector3(x, 0, .005), .047, ink, item.node)

func _heading(key: String, y: float, icon := "tool_doodle") -> void:
	_icon(icon, Vector3(-.523, y, .005), .071, ACCENT)
	var title := _label(I18n.t(key), Vector3(-.462, y, .004), 28)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	title.font = ui_bold_font()
	_round(CLOSE, "close", Vector2(.519, y), .098, not _state.get("busy", false), false, I18n.t("Close"))

func _hand_control(y: float, x: float) -> void:
	if _state.get("floating", false):
		if _state.get("stick_toggle", false) and not blocked():
			_control(HIDE_PALETTE, "Press stick to toggle", "collapse", Vector2(x, y), .285)
		return
	_control(SWAP, "Swap hands", "mirror_horizontal", Vector2(x, y), .265)
	_tips[SWAP] = I18n.t("Palette on right wrist" if _state.get("wrist") == "right_hand" else "Palette on left wrist")

func _palette() -> void:
	_heading("Spatial drawing", .363)
	_hand_control(.363, .042)
	_round(UNDO, "undo", Vector2(.254, .363), .098, _state.get("undo", false), false, I18n.t("Undo"))
	_round(REDO, "redo", Vector2(.378, .363), .098, _state.get("redo", false), false, I18n.t("Redo"))
	var brush := str(_state.get("brush", "round"))
	var picking: bool = _state.get("picking", false)
	var order := [0,1,2,3,5,6]
	for slot in order.size():
		var i: int = order[slot]
		var chosen: bool = BRUSHES[i] == brush and not picking
		_button(BRUSH + i, I18n.t(BRUSH_TITLES[i]), Vector2(-.48 + .192 * slot, .198), Vector2(.18, .177))
		var item: Dictionary = _buttons.back()
		var caption := _caption(item, .17, 21)
		caption.position.y = -.05
		var tint: Color = [COLORS[0], COLORS[3], COLORS[0], COLORS[5], COLORS[1], COLORS[2]][slot]
		if chosen:
			tint = _state.get("color", COLORS[0])
			item.base_color = UiTheme.color("selected")
			caption.modulate = ACCENT
			var selection := _quad(Vector2(.097, .007), Vector3(0, -.081, .004), ACCENT, 14)
			item.node.add_child(selection)
		# Ink previews retain their real highlights against both light and dark themes.
		var plate := _quad(Vector2(.165, .093), Vector3(0, .033, .002), Color("171e2e"), 12)
		item.node.add_child(plate)
		_art(item.node, BRUSHES[i], tint, Vector2(0, .033), Vector2(.157, .0785))
	_ink_controls(brush, picking)
	_decoration(Vector2(1.125, .002), Vector2(0, -.038), UiTheme.color("divider"))
	_control(STRAIGHT, "Straight edge", "straight", Vector2(-.432, -.112), .274, true, _state.get("straight", false))
	_control(MIRROR, "Mirror", "mirror", Vector2(-.144, -.112), .274, true, _state.get("mirror", false))
	_control(PICK, "Eyedropper", "pick", Vector2(.144, -.112), .274, picking or not _state.get("empty", true), picking)
	_control(BRUSH + 4, "Erase stroke", "doodle_eraser", Vector2(.432, -.112), .274, true, brush == "eraser" and not picking)
	_music(-.234, .732)
	_control(NEW, "New drawing", "plus", Vector2(.375, -.234), .39)
	_decoration(Vector2(1.125, .002), Vector2(0, -.302), UiTheme.color("divider"))
	var can_move: bool = _state.get("can_move", false)
	var editable: bool = not _state.get("empty", true)
	if can_move:
		_control(MOVE, "Free movement", "walking", Vector2(-.384, -.366), .37)
	_control(ADJUST, "Adjust drawing", "move", Vector2(0 if can_move else -.192, -.366), .37 if can_move else .754, editable)
	_control(FINISH, "Done", "check", Vector2(.384, -.366), .37, editable, true)

func _ink_controls(brush: String, picking: bool) -> void:
	const Y := .036
	if picking or brush == "eraser":
		var hint := "Touch a stroke to sample its brush" if picking else "Touch a stroke and select to erase"
		_label(I18n.t(hint), Vector3(-.213, Y, .004), 22).modulate = ACCENT
	elif brush in ["stars", "ribbon"]:
		_art(self, brush, Color.WHITE, Vector2(-.44, Y), Vector2(.18,.09))
		_label(I18n.t("Stardust" if brush == "stars" else "Rainbow ribbon"), Vector3(-.095, Y, .004), 22)
	else:
		for i in COLORS.size():
			_round(COLOR + i, "", Vector2(-.53 + .089 * i, Y), .083, true, false, I18n.t(COLOR_TITLES[i]))
			var chip := _quad(Vector2.ONE * .069, Vector3(0, 0, .003), COLORS[i], 13)
			chip.material_override.set_shader_parameter("corner_radius", .035)
			_buttons.back().node.add_child(chip)
			if COLORS[i].is_equal_approx(_state.get("color", COLORS[0])):
				var ink := Color("111622") if COLORS[i].get_luminance() > .52 else Color.WHITE
				_icon("check", Vector3(0, 0, .002), .046, ink, chip).material_override.render_priority = 14
	_decoration(Vector2(.002,.063), Vector2(.157, Y), UiTheme.color("divider"))
	for i in DIAMETERS.size():
		var chosen := is_equal_approx(_state.get("diameter", .012), DIAMETERS[i])
		_button(DIAMETER + i, "%d mm" % roundi(DIAMETERS[i] * 1000), Vector2(.247 + .132 * i, Y), Vector2(.119, .095), true, "", chosen)
		var item: Dictionary = _buttons.back()
		_caption(item, .112, 20).position.y = -.017
		var line := _quad(Vector2(.071, [.005, .012, .025][i]), Vector3(0, .021, .003), item.foreground, 13)
		item.node.add_child(line)

func _music(y: float, width: float) -> void:
	# Keep the song and play/pause reachable on the wrist, even when a popup
	# opening to the left of that wrist would be beyond the headset's view.
	_button(MUSIC, "", Vector2(-.57 + (width-.116)*.5, y), Vector2(width-.116, .101))
	var item: Dictionary = _buttons.back()
	item.caption_grown = true
	_icon("music", Vector3(-item.rect.size.x * .5 + .055, 0, .004), .052, ACCENT, item.node)
	_track = item.node.get_child(0)
	_track.position.x = -item.rect.size.x * .5 + .105
	_track.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_track.set_meta("max_width", item.rect.size.x - .18)
	set_label_size(_track, 22)
	_icon("expand", Vector3(item.rect.size.x * .5 - .044, 0, .004), .037, item.foreground, item.node)
	_tips[MUSIC] = I18n.t("Manage music")
	_round(Quick.PLAY, "play", Vector2(-.57 + width - .05, y), .099)
	_transport = _buttons.back().node.get_child(1)
	_update_track()

func _update_track() -> void:
	var music: Dictionary = _state.get("music", {})
	var empty := str(music.get("audio_current", "")).is_empty()
	var paused: bool = empty or music.get("audio_paused", true)
	var title := I18n.t("Music") if empty else str(music.get("audio_title", I18n.t("Music")))
	_track.text = _fit_title(title, "", float(_track.get_meta("max_width")), 22)
	_transport.material_override.albedo_texture = Icons.texture("play" if paused else "pause")
	_tips[Quick.PLAY] = I18n.t("Play" if paused else "Pause")
	composition_changed.emit()

func _movement() -> void:
	var flying: bool = _state.get("flying", false)
	_heading("Fly" if flying else "Free movement", .073, "fly" if flying else "walking")
	_hand_control(.073, .288)
	_music(-.066, .65)
	_control(RETURN, "Back to drawing", "tool_doodle", Vector2(.34, -.066), .458, true, true)

func _reposition() -> void:
	_heading("Adjust drawing", .22, "move")
	_hand_control(.22, .288)
	if _state.get("floating", false):
		var hint := I18n.t("Hold trigger to move")
		_icon("move", Vector3(-.02 - text_width(hint, 23) * .5, .073, .005), .062, ACCENT)
		_label(hint, Vector3(.04, .073, .004), 23)
	else:
		_art(self, "resize", ACCENT, Vector2(-.401, .073), Vector2(.30, .15))
		_label(I18n.t("Grip or pinch with both hands"), Vector3(.16, .073, .004), 24)
	_round(SMALLER, "minus", Vector2(-.519, -.073), .098, true, false, I18n.t("Shrink drawing"))
	_scale_label = _label("", Vector3(-.363, -.073, .004), 25)
	_scale_label.font = ui_bold_font()
	_scale_next = 0
	_update_scale()
	_round(LARGER, "plus", Vector2(-.208, -.073), .098, true, false, I18n.t("Enlarge drawing"))
	_control(RESET_POSE, "Reset", "undo", Vector2(.006, -.073), .265)
	_control(BRING, "Bring closer", "move", Vector2(.367, -.073), .405)
	_music(-.215, .65)
	_control(RETURN, "Back to drawing", "tool_doodle", Vector2(.34, -.215), .458, true, true)

func _update_scale() -> void:
	var now := Time.get_ticks_msec()
	if now < _scale_next: return
	var value := "%.2f×" % float(_state.get("scale", 1.))
	if _scale_label.text == value: return
	_scale_label.text = value
	_scale_next = now + 100
	composition_changed.emit()

func _draft() -> void:
	var replace := _page == "new"
	_heading("Replace this draft?" if replace else "Spatial drawing", .073)
	_hand_control(.073, .288)
	_control(RETURN if replace else NEW, "Cancel" if replace else "New drawing", "back" if replace else "plus", Vector2(-.29, -.066), .558)
	_control(CONFIRM_NEW if replace else RESUME, "New drawing" if replace else "Resume drawing", "plus" if replace else "tool_doodle", Vector2(.29, -.066), .558, true, not replace)

func _finish() -> void:
	var ready: bool = not _state.get("busy", false)
	var place: bool = _state.get("can_place", false)
	_heading("Spatial drawing", .15)
	_control(RETURN, "Back to drawing", "back", Vector2(.206, .15), .445, ready)
	_control(SIMPLIFY, "Simplify model", "check" if _simplify else "", Vector2(-.352, .006), .436, ready, _simplify)
	var detail := I18n.t("Placement unavailable here")
	if place:
		detail = I18n.t("Drawing") + " · " + I18n.t("%d triangles") % int(_state.get("triangles", 0))
	_label(detail, Vector3(.213, .006, .004), 22).modulate = MUTED
	if place:
		_control(PLACE, "Save and keep here", "check", Vector2(-.332, -.139), .476, ready, true)
		_control(SAVE, "Save only", "save", Vector2(.079, -.139), .31, ready)
		_control(EXPORT, "Export GLB", "download", Vector2(.412, -.139), .314, ready)
	else:
		_control(SAVE, "Save only", "save", Vector2(-.289, -.139), .56, ready, true)
		_control(EXPORT, "Export GLB", "download", Vector2(.289, -.139), .56, ready)
