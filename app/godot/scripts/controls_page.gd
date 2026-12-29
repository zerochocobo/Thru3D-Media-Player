extends RefCounted
const UiTheme := preload("res://scripts/ui_theme.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
const ExternalInput := preload("res://scripts/external_input.gd")
const Demo := preload("res://scripts/gesture_demo.gd")
const I18n := preload("res://scripts/i18n.gd")
static var INK: Color:
	get: return UiTheme.color("text")
const MODE := 7000
const RESET_ALL := 7011
const REPLACE := 7057
const CANCEL := 7058
const CLEAR_KEY := 7059
const MODES := ["Controllers", "Gestures", "Combinations", "Key mapping"]
const MAPPING := 3
const REPLAY := 7070
const PINCH_HAND := 7071
const PINCH_HANDS := ["left_hand", "right_hand", "both"]
const HAND_TRIAL := 7075
## The eye pointing row: On, then Off.
const GAZE_PINCH := 7076
## The row under it, only while the eyes point: the dot at the place looked at, On then Off.
const GAZE_DOT := 7078
## Whether that dot is drawn; the player keeps it (ui/eye_dot).
var eye_dot := false
## How far the eye pointing row pushes the Gestures tab's hand row, list and preview down.
const GAZE_ROW := 0.07
const SCENE := 7100
const LAYER := 7110
const SLOT := 7200
const SLOT_SPAN := 16
const SLOT_KEY := "control_slot/"
const KEY_ROW_PITCH := 0.0625
const SCENES := [{"title": "Flat video", "context": "video_flat"}, {"title": "Immersive video", "context": "video_immersive"},
	{"title": "Images", "context": "photo"}, {"title": "Web page", "context": "web"},
	{"title": "Scene roaming", "context": "roam"}, {"title": "Scene decor", "context": "decor"}]
const LAYER_TITLES := {"single": "Single key", "grip": "Hold grip", "trigger": "Hold trigger", "chord": "Grip + trigger",
	"walk": "Walk", "fly": "Fly", "turn": "Rotate + distance", "scale": "Scale + tilt"}
## Rows of one controller, top to bottom; the right hand has no menu button.
const INPUTS := ["trigger_click", "grip_click", "by_button", "ax_button", "stick_up", "stick_down", "stick_left", "stick_right", "primary_click", "menu_button"]
const SCOPE_LABELS := {"panel": "This panel", "media": "Picture + controls", "all": "All interfaces"}
const SCOPE_KEY := "control_move_scope"
## One hand positions the video. The other zooms and adjusts either stereo size or alignment.
const ROLES_KEY := "control_stick_roles/"
const ROLES_LAYER := "video_immersive/grip"
const ROLES := [{"value": "position", "label": "Horizontal / vertical position"},
	{"value": "size", "label": "Stereo size + depth / zoom"}, {"value": "alignment", "label": "Stereo alignment + depth / zoom"}]
const COMBINATION_BASE_ACTIONS := ["volume_up", "volume_down", "library_video"]
const GESTURES := [
	{"title": "Pinch to select", "kind": "select", "scope": "Menus", "hint": "Point, pinch, release"},
	{"title": "Show controls", "kind": "controls", "scope": "Menus hidden", "hint": "Pinch and release"},
	{"title": "Two-hand zoom", "kind": "zoom", "scope": "Flat photos", "hint": "Pinch with both hands and pull apart"},
	{"title": "Pinch to change photo", "kind": "swipe", "scope": "Single photo", "hint": "Pinch, slide sideways, release"},
	{"title": "Palm sweep", "kind": "palm", "scope": "Photo wall / shards", "hint": "Open palm, sweep sideways"},
	{"title": "Drag video picture", "kind": "drag", "scope": "Video", "hint": "Hold the pinch and move"}]
var menu: Node3D
var bindings := Bindings.new()
var external := ExternalInput.new()
## Standard controller slot waiting for an external key; "" when not capturing.
var capture_slot := ""
var mode := 0
var scene := 0
var layer := "single"
var selected_gesture := 0
var pending: Dictionary = {}
var selection: Dictionary = {}
var notice := ""
var demo: Node3D
## hand_trial.gd, set by the player. Offered on PICO OS 6 only: one run with the headset's own hand ray
## and pinch, always behind a restart; a second press confirms it.
var hand_trial: RefCounted
var trial_armed := false
## Settings displays the saved choice. The footer can temporarily point the other way.
var gaze_pinch: RefCounted

func _init(owner: Node3D) -> void: menu = owner

func active() -> bool:
	return menu.visible and menu.section == menu.Section.SETTINGS and menu.tab == menu.CONTROLS_TAB

func reset() -> void:
	pending.clear(); selection.clear(); notice = ""; capture_slot = ""; trial_armed = false

func modal() -> bool:
	return not pending.is_empty() or not menu.choices.opened.is_empty() or not capture_slot.is_empty()

func capturing() -> bool:
	return active() and mode == MAPPING and not capture_slot.is_empty()

## The next external key or button binds to the waiting slot. A stick slot waits for a stick.
func capture(source: String) -> bool:
	if not capturing() or not ExternalInput.accepts(capture_slot, source): return false
	external.assign(capture_slot, source); save(); reset(); menu.refresh()
	return true

## The tabs along the top, and the kinds of device whose signs show beside the mapping.
func tabs() -> Array: return [0, 1, MAPPING]
func device_kinds() -> Array: return ["keyboard", "gamepad", "mouse"]

func items() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if mode == 1: result.assign(GESTURES)
	elif mode == MAPPING:
		for slot in ExternalInput.slots():
			result.append({"slot": slot, "title": ExternalInput.slot_name(slot),
				"scope": "Left hand" if slot.begins_with("left_hand") else "Right hand"})
	return result

func context() -> String: return SCENES[scene].context

## Layers of the chosen scene: what each key does alone, and while grip or trigger is held.
func layers() -> Array:
	match context():
		"web": return ["chord"]
		"roam": return ["walk", "fly"]
		"decor": return ["turn", "scale"]
		"photo": return ["single", "grip", "trigger", "chord"]
	return ["single", "grip", "chord"]

func chord() -> bool: return mode == 0 and layer == "chord"

func wanted(hand: String, input: String) -> Dictionary:
	return Bindings.bind(hand, input, Bindings.MODIFIERS if chord() else [])

static func key_name(input: String, hand: String) -> String:
	if input == "menu_button": return I18n.t("Menu button")
	return I18n.t("Stick") + " " + Bindings.input_name(input, hand) if input in Bindings.AXES else Bindings.input_name(input, hand)

static func key_label(binding: Dictionary) -> String:
	return I18n.t("Left" if binding.hand == "left_hand" else "Right") + " · " + Bindings.input_name(binding.input, binding.hand)

## What a key does where the player decides it, not the user; "" where the user may choose or
## the key does nothing. "|" joins two jobs of one key.
## [swapped]: the immersive grip jobs trade hands (Settings → Controls).
static func guide(context: String, layer: String, hand: String, input: String, swapped := false, stereo_axis := "stereo_size") -> String:
	if input == "menu_button":
		return "Show / hide controls" if hand == "left_hand" and layer in ["single", "walk", "fly", "turn", "scale"] else ""
	var keys := {}
	match layer:
		"single":
			if context != "photo": keys = {"trigger_click": "Select|Show controls", "by_button": "Back|Close video"}
		"grip":
			keys = {"stick_left": "Shrink", "stick_right": "Enlarge", "stick_up": "Push away", "stick_down": "Pull closer"}
			if context == "video_immersive":
				var aligning := (hand == "left_hand") == swapped
				var across := "Stereo horizontal alignment" if aligning else "Horizontal position"
				var along := "Depth / zoom" if aligning else "Vertical position"
				keys = {"stick_left": across, "stick_right": across, "stick_up": along, "stick_down": along, "primary_click": "Reset VR adjustments"}
				if aligning and stereo_axis == "stereo_size":
					keys.stick_left = "Stereo size −"
					keys.stick_right = "Stereo size +"
			keys["grip_click"] = "Hold"
		"trigger": keys = {"trigger_click": "Hold", "stick_up": "Push away", "stick_down": "Pull closer"}
		"chord": keys = {"grip_click": "Hold", "trigger_click": "Hold"}
		"walk", "fly":
			keys = {"trigger_click": "Show controls", "by_button": "Back to viewing", "grip_click": "Same as viewing", "ax_button": "Same as viewing",
				"primary_click": "Same as viewing", "stick_left": "Turn left", "stick_right": "Turn right",
				"stick_up": "Teleport" if layer == "walk" else "Fly forward", "stick_down": "Turn around" if layer == "walk" else "Fly backward"}
		"turn", "scale":
			var turning := layer == "turn"
			var across := "Rotate item" if turning else "Scale item"
			keys = {"trigger_click": "Select", "grip_click": "Grab item", "by_button": "Exit decorating", "ax_button": "Switch stick use",
				"stick_left": across, "stick_right": across, "stick_up": "Push item away" if turning else "Tilt item",
				"stick_down": "Pull item closer" if turning else "Tilt item"}
	return keys.get(input, "")

## Actions of this scene bound to the key in the shown layer.
func holders(hand: String, input: String) -> Array:
	var binding := wanted(hand, input)
	var result: Array = []
	for item in bindings.definitions():
		if Bindings.applies(item.scope, context()) and binding in bindings.bindings(item.id): result.append(item.id)
	return result

## Actions the key may take here, one entry per name: ids that only differ by projection or by a
## legacy second key share it. `value` is the id a choice binds.
func options(hand: String, input: String) -> Array:
	var binding := wanted(hand, input)
	var groups: Array = []
	if input == "menu_button" or layer not in ["single", "chord"]: return groups
	for item in bindings.definitions():
		if Bindings.is_fixed(item.id) or not Bindings.applies(item.scope, context()): continue
		if chord() and (item.hold or (item.defaults.any(func(value): return value.modifiers.is_empty()) and item.id not in COMBINATION_BASE_ACTIONS) or item.id in ["flat_volume_up", "flat_volume_down"]): continue
		if bindings.clean_binding(binding, item.id).is_empty(): continue
		var here: bool = binding in bindings.bindings(item.id)
		var exact: bool = item.scope == context()
		var keys: Array = bindings.bindings(item.id).filter(func(value): return value.modifiers.is_empty() != chord()).map(func(value): return key_label(value))
		var known: Array = groups.filter(func(group): return group.title == item.title)
		if known.is_empty():
			groups.append({"value": item.id, "title": item.title, "keys": keys, "here": here, "exact": exact})
			continue
		var group: Dictionary = known[0]
		for key in keys:
			if key not in group.keys: group.keys.append(key)
		if (here and not group.here) or (exact and not group.here and not group.exact): group.value = item.id
		group.here = group.here or here; group.exact = group.exact or exact
	return groups

func slot(hand: String, input: String) -> Dictionary:
	if input == "menu_button" and hand != "left_hand": return {}
	if input == "grip_click" and layer == "single":
		return {"text": I18n.t("Move") + " · " + I18n.t(SCOPE_LABELS.get(bindings.move_scope, "This panel")), "scope": true}
	var fixed := guide(context(), layer, hand, input, bindings.swapped(ROLES_LAYER), bindings.grip_stereo_axis)
	if context() + "/" + layer == ROLES_LAYER and input in Bindings.AXES:
		return {"text": I18n.t(fixed), "roles": true}
	if not fixed.is_empty():
		return {"text": " / ".join(Array(fixed.split("|")).map(func(part): return I18n.t(part))), "locked": true}
	if options(hand, input).is_empty(): return {"text": "—", "locked": true, "empty": true}
	var titles: Array = []
	for id in holders(hand, input):
		var title := I18n.t(bindings.definition(id).title)
		if title not in titles: titles.append(title)
	if not titles.is_empty(): return {"text": " / ".join(titles)}
	# Plain B / Y still steps back while nothing else claims it.
	if input == "by_button" and layer == "single": return {"text": I18n.t("Back")}
	return {"text": I18n.t("Unassigned"), "empty": true}

func action(target: int) -> bool:
	if not active(): return false
	if mode == 1 and target in range(PINCH_HAND, PINCH_HAND + 3):
		bindings.pinch_hand = PINCH_HANDS[target - PINCH_HAND]
		save(); menu.refresh(); return true
	if mode == 1 and target == HAND_TRIAL and hand_trial and hand_trial.offered:
		if hand_trial.state == hand_trial.UNAVAILABLE: return true
		if not trial_armed:
			trial_armed = true; menu._draw(); return true
		trial_armed = false
		menu.setting_changed.emit("hand_trial", not hand_trial.active()); return true
	if mode == 1 and target in [GAZE_PINCH, GAZE_PINCH + 1] and gaze_pinch and gaze_pinch.offered():
		menu.setting_changed.emit("gaze_pinch", target == GAZE_PINCH); return true
	if mode == 1 and target in [GAZE_DOT, GAZE_DOT + 1] and gaze_pinch and gaze_pinch.active():
		menu.setting_changed.emit("eye_dot", target == GAZE_DOT); return true
	if target in range(MODE, MODE + MODES.size()):
		if target - MODE == 2: return true
		menu.choices.reset(); mode = target - MODE; menu.scroll = 0; reset(); menu.refresh(); return true
	if mode == 0 and target in range(SCENE, SCENE + SCENES.size()):
		menu.choices.reset(); scene = target - SCENE; layer = layers()[0]; reset(); menu.refresh(); return true
	if mode == 0 and target in range(LAYER, LAYER + layers().size()):
		menu.choices.reset(); layer = layers()[target - LAYER]; reset(); menu.refresh(); return true
	if target == RESET_ALL:
		menu.choices.reset()
		if notice != "Restore all bindings?": reset(); notice = "Restore all bindings?"; menu._draw(); return true
		if mode == MAPPING: external.restore_all()
		else: bindings.restore_all()
		save(); reset(); menu.refresh(); return true
	if target == CLEAR_KEY and not capture_slot.is_empty():
		external.clear(capture_slot); save(); reset(); menu.refresh(); return true
	if target == CANCEL:
		menu.choices.reset(); reset(); menu.refresh(); return true
	if target == REPLACE and not pending.is_empty():
		if bindings.place(str(pending.id), pending.binding, context(), true).ok: save()
		reset(); menu.refresh(); return true
	if target == REPLAY:
		if is_instance_valid(demo): demo.show_phase(0)
		return true
	if mode == 0 and target >= SLOT and target < SLOT + 2 * SLOT_SPAN:
		if modal(): return true
		var index := (target - SLOT) % SLOT_SPAN
		if index >= INPUTS.size(): return true
		var hand: String = Bindings.HANDS[(target - SLOT) / SLOT_SPAN]
		var state := slot(hand, INPUTS[index])
		if state.is_empty() or state.get("locked", false): return true
		# Build only this key's choices, and keep just one dialog alive.
		selection = scope_field() if state.has("scope") else roles_field(hand) if state.has("roles") else pick_field(hand, INPUTS[index])
		menu.choices.opened = str(selection.key); menu.choices.offset = 0
		menu._fling = 0.0; menu.refresh(); return true
	if mode != 0 and target >= menu.ROW_BASE and target < menu.ROW_BASE + menu._drawn_slots():
		if modal(): return true
		var index: int = menu._first_line() + target - menu.ROW_BASE
		var rows := items()
		if index >= rows.size(): return true
		if mode == 1:
			selected_gesture = index; menu._draw(); return true
		capture_slot = rows[index].slot; notice = ""; menu.refresh(); return true
	return false

func choose(key: String, value: Variant) -> bool:
	if not active(): return false
	if not pending.is_empty(): return key == SCOPE_KEY or key.begins_with(SLOT_KEY)
	if key == SCOPE_KEY:
		if value in ["panel", "media", "all"]: bindings.move_scope = value; save()
		reset(); return true
	if key.begins_with(ROLES_KEY):
		if choose_role(key.trim_prefix(ROLES_KEY), value): save()
		reset(); return true
	if not key.begins_with(SLOT_KEY): return false
	var parts: PackedStringArray = key.trim_prefix(SLOT_KEY).split("/")
	reset()
	if parts.size() != 2 or parts[0] not in Bindings.HANDS or not value is String: return true
	var binding := wanted(parts[0], parts[1])
	if value == "__clear":
		bindings.vacate(binding, context()); save(); return true
	if value in ["trash_video", "trash_photo"] and bindings.bindings(value).is_empty() and not bindings.clean_binding(binding, value).is_empty():
		pending = {"id":value, "binding":binding, "conflicts":bindings.conflicts(value, binding), "trash":true}
		return true
	var result := bindings.place(value, binding, context())
	if result.ok: save()
	# The key also serves another scene: taking it there needs a second look.
	elif result.has("conflicts"): pending = {"id": value, "binding": binding, "conflicts": result.conflicts}
	return true

func save() -> void:
	if mode == MAPPING: menu.setting_changed.emit("external_bindings", external.snapshot())
	else: menu.setting_changed.emit("controller_bindings", bindings.snapshot())

func scope_field() -> Dictionary:
	return {"key": SCOPE_KEY, "value": bindings.move_scope, "choices": [
		{"value": "panel", "label": "This panel"}, {"value": "media", "label": "Picture + controls"}, {"value": "all", "label": "All interfaces"}], "heading": "Movement range", "all_visible": true}

## Switching the position hand preserves the other stick's selected stereo adjustment.
func choose_role(hand: String, value: Variant) -> bool:
	if hand not in Bindings.HANDS or value not in ["position", "size", "alignment"] or value == role(hand): return false
	if value != "position":
		bindings.grip_stereo_axis = "stereo_size" if value == "size" else "stereo_horizontal"
	bindings.set_swapped(ROLES_LAYER, (value != "position") == (hand == "left_hand"))
	return true

func role(hand: String) -> String:
	if hand != bindings.alignment_hand(): return "position"
	return "size" if bindings.grip_stereo_axis == "stereo_size" else "alignment"

func roles_field(hand: String) -> Dictionary:
	var heading: String = I18n.t("Left hand" if hand == "left_hand" else "Right hand") + " · " + I18n.t("Hold grip") + " + " + I18n.t("Stick")
	return {"key": ROLES_KEY + hand, "value": role(hand), "choices": ROLES.duplicate(true), "heading": heading, "all_visible": true}

## Free actions come first: they are the ones a key list cannot show. An action already on a key
## names it only as a hover tip, so the list stays a list of names.
func pick_field(hand: String, input: String) -> Dictionary:
	var current := "__clear"
	var free: Array = []
	var bound: Array = []
	for group in options(hand, input):
		if group.here: current = group.value
		if group.keys.is_empty(): free.append({"value": group.value, "label": I18n.t(group.title)})
		else: bound.append({"value": group.value, "label": I18n.t(group.title), "hint": " / ".join(group.keys)})
	var heading: String = I18n.t(SCENES[scene].title) + " · " + I18n.t("Left hand" if hand == "left_hand" else "Right hand") + " " + key_name(input, hand)
	if chord(): heading += " · " + I18n.t("Grip + trigger")
	return {"key": SLOT_KEY + hand + "/" + input, "value": current, "all_visible": true, "heading": heading,
		"choices": [{"value": "__clear", "label": "Unassigned"}] + free + bound}

func draw() -> void:
	demo = null
	menu.choices.begin("controls/" + str(mode), Vector2(-0.40, 0.20))
	if not selection.is_empty():
		if menu.choices.opened == str(selection.key):
			menu.choices.present(selection, Vector2.ZERO, Vector2(-0.55, 0.37))
			if str(selection.key).begins_with(SLOT_KEY): draw_picker()
			else: draw_selection()
			menu._update_highlights(); return
		selection.clear()
	var shown := tabs()
	for i in shown.size():
		menu._button(MODE + shown[i], I18n.t("Gestures / Eyes" if shown[i] == 1 and gesture_drop() > 0.0 else MODES[shown[i]]), Vector2(-0.38 + i * 0.25, 0.35), Vector2(0.235, 0.065), true, "", mode == shown[i])
		menu.set_label_size(menu._buttons.back().node.get_child(0), 18)
	menu._style_tabs(menu._buttons.slice(-shown.size()), true)
	if mode != 1: menu._glyph(RESET_ALL, "refresh", Vector2(0.77, 0.35), 0.065, true, I18n.t("Restore defaults"))
	if mode == 0:
		draw_controllers()
		menu.choices.finish()
		if not pending.is_empty(): draw_conflict()
		menu._update_highlights(); return
	if mode == 1:
		draw_experiments()
		if gesture_drop() > 0.0: draw_gaze_pinch(0.265)
		if gesture_drop() > GAZE_ROW: draw_gaze_dot(0.265 - GAZE_ROW)
		label("Picture gesture hand", Vector2(-0.51, 0.265 - gesture_drop()), 18, INK, menu, 0.49)
		for i in PINCH_HANDS.size():
			menu._button(PINCH_HAND + i, I18n.t(["Left hand", "Right hand", "Both hands"][i]),
				Vector2(0.10 + i * 0.25, 0.265 - gesture_drop()), Vector2(0.235, 0.06), true, "", bindings.pinch_hand == PINCH_HANDS[i])
			menu._tips[PINCH_HAND + i] = I18n.t("Pinch to move the picture or show controls")
			menu.set_label_size(menu._buttons.back().node.get_child(0), 18)
		menu._style_tabs(menu._buttons.slice(-PINCH_HANDS.size()), true)
	else: draw_mapping_head()
	var rows := items()
	menu._list = Node3D.new(); menu.add_child(menu._list); menu._decorations.append(menu._list)
	for slot in mini(menu._drawn_slots(), rows.size() - menu._first_line()):
		var row: Dictionary = rows[menu._first_line() + slot]
		var target: int = menu.ROW_BASE + slot
		var y := (0.15 - gesture_drop() if mode == 1 else mapping_top()) - slot * 0.10
		if mode == 1:
			menu._button(target, "", Vector2(-0.29, y), Vector2(0.46, 0.087), true, "", selected_gesture == menu._first_line() + slot, menu._list)
			var node: Node3D = menu._buttons.back().node
			var selected: bool = selected_gesture == menu._first_line() + slot
			label(row.title, Vector2(-0.205, 0.015), 18, menu._buttons.back().foreground if selected else INK, node, 0.41)
			label(row.scope, Vector2(-0.205, -0.020), 16, menu._buttons.back().foreground if selected else INK, node, 0.41)
		else: draw_mapping(row, target, y)
	if mode == 1: draw_gesture()
	elif not notice.is_empty() and pending.is_empty():
		label(notice, Vector2(-0.48, -0.50), menu.TEXT_AUX, menu.ACCENT, menu, 0.64)
	if menu._max_scroll() > 0:
		var span: Vector2 = menu._bar_span()
		menu._button(menu.SCROLLBAR, "", Vector2(0.82, span.x - span.y / 2), Vector2(0.035, span.y), not modal())
		var height: float = span.y * menu._lines() / menu._line_count()
		menu._bar_thumb = menu._decoration(Vector2(0.01, height), Vector2(0.82, span.x - height / 2), menu.MUTED)
	menu._place_list()
	menu.choices.finish()
	if not capture_slot.is_empty(): draw_capture()
	menu._update_highlights()

## The first mapping row's middle; what stands above the rows ends at its headings.
func mapping_top() -> float: return 0.15

func draw_mapping_head() -> void:
	# Connected keyboards, gamepads and mice light up; the list itself always shows the mapping.
	var kinds := device_kinds()
	for index in kinds.size():
		var kind: String = kinds[index]
		menu._icon(kind, Vector3(0.665 - (kinds.size() - 1 - index) * 0.085, 0.35, 0.006), 0.055, menu.ACCENT if external.connected(kind) else Color(menu.MUTED, 0.45))
	header("Standard controller", Vector2(-0.365, mapping_top() + 0.085), 0.42)
	header("External input", Vector2(0.24, mapping_top() + 0.085), 0.49)

## A mapping row is not a dropdown: choosing it waits for the next external key.
func draw_mapping(row: Dictionary, target: int, y: float) -> void:
	menu._text_button(target, "", Vector2(0.12, y), Vector2(1.28, 0.087), not modal(), menu._list)
	var button: Dictionary = menu._buttons.back()
	label(I18n.t(row.scope), Vector2(-0.60, 0), 18, INK, button.node, 0.19, false)
	label(row.title, Vector2(-0.365, 0), 18, INK, button.node, 0.39)
	var text: String = external.summary(row.slot)
	var value := label(text, Vector2(0.12, 0), menu.TEXT_BODY, INK, button.node, 0.49, false)
	button.hover_labels.append(value)
	if value.text != text: menu._tips[target] = text

## Scene first, then both controllers, then what each key does there.
func draw_controllers() -> void:
	var free := pending.is_empty()
	var pitch := 1.30 / SCENES.size()
	for i in SCENES.size():
		menu._button(SCENE + i, I18n.t(SCENES[i].title), Vector2(-0.52 + (i + 0.5) * pitch, 0.262), Vector2(pitch - 0.01, 0.06), free)
		chip(i == scene)
	menu._style_tabs(menu._buttons.slice(-SCENES.size()))
	if not notice.is_empty() and free:
		label(notice, Vector2(-0.48, -0.505), menu.TEXT_AUX, menu.ACCENT, menu, 0.64)
	else:
		var names: Array = layers().map(func(id): return I18n.t(LAYER_TITLES[id]))
		var widths: Array = names.map(func(text): return maxf(0.13, menu.ui_font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 18 * menu.TEXT_RASTER_SCALE).x * menu.TEXT_PIXEL_SIZE + 0.07))
		var left := 0.13 + 0.006
		for width in widths: left -= (width + 0.012) / 2
		for i in names.size():
			menu._button(LAYER + i, names[i], Vector2(left + widths[i] / 2, -0.505), Vector2(widths[i], 0.056), free)
			chip(layers()[i] == layer)
			left += widths[i] + 0.012
		menu._style_tabs(menu._buttons.slice(-names.size()), true)
	for column in 2:
		var hand: String = Bindings.HANDS[column]
		var side := -1.0 if column == 0 else 1.0
		var centre := 0.13 + side * 0.43
		header("Left hand" if column == 0 else "Right hand", Vector2(centre - 0.035 if column == 0 else centre - 0.005, 0.192), 0.3)
		var marks := draw_controller(hand, 0.13 + side * 0.105, side)
		for index in INPUTS.size():
			var input: String = INPUTS[index]
			var state := slot(hand, input)
			if state.is_empty(): continue
			var y := 0.133 - index * KEY_ROW_PITCH
			var target: int = SLOT + column * SLOT_SPAN + index
			# Fixed rows cannot show a tip, so a long name steps down a size before it is cut.
			var size := 18 if menu._fit_title(str(state.text), "", 0.235, 18) == str(state.text) else 14
			var text: String = menu._fit_title(str(state.text), "", 0.235, size)
			menu._button(target, text, Vector2(centre + side * 0.07, y), Vector2(0.30, 0.054), free and not state.get("locked", false))
			var button: Dictionary = menu._buttons.back()
			var caption: Label3D = button.node.get_child(0)
			menu.set_label_size(caption, size)
			caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			caption.position.x = -0.132
			if state.get("empty", false): caption.modulate = menu.MUTED
			if text != str(state.text): menu._tips[target] = str(state.text)
			if state.get("locked", false):
				if not state.get("empty", false): menu._icon("lock", Vector3(0.125, 0, 0.004), 0.028, menu.MUTED, button.node)
			else:
				menu._icon("chevron_down", Vector3(0.125, 0, 0.004), 0.034, button.foreground, button.node)
				button["hover_marks"] = marks.get("stick" if input.begins_with("stick_") or input == "primary_click" else input, [])
			# Key names stay whole in every language: a long one steps down before it is cut.
			var name_size := 16 if fit_bold(key_name(input, hand), 0.15, 16) == key_name(input, hand) else 13
			var badge: Label3D = menu._label(fit_bold(key_name(input, hand), 0.15, name_size), Vector3(centre - side * 0.16, y, 0.008), name_size)
			badge.font = menu.ui_bold_font(); badge.modulate = INK

func chip(selected: bool) -> void:
	menu.set_label_size(menu._buttons.back().node.get_child(0), 18)
	menu._lit(selected)

## Generic outline shared by every headset; a hovered row lights its key. Returns the lit
## overlays by input.
func draw_controller(hand: String, x: float, side: float) -> Dictionary:
	var y := -0.12
	var marks := {}
	shape(Vector2(0.066, 0.27), Vector2(x + side * 0.012, y - 0.115), 0.033, Color(menu.MUTED, 0.30), 12)
	shape(Vector2(0.17, 0.17), Vector2(x, y + 0.06), 0.085, Color(menu.MUTED, 0.42), 13)
	marks["trigger_click"] = key(Vector2(0.075, 0.034), Vector2(x - side * 0.01, y + 0.162), 0.012)
	marks["grip_click"] = key(Vector2(0.026, 0.095), Vector2(x - side * 0.028, y - 0.085), 0.012)
	var stick := Vector2(x - side * 0.030, y + 0.088)
	marks["stick"] = key(Vector2(0.066, 0.066), stick, 0.033)
	shape(Vector2(0.040, 0.040), stick, 0.020, menu.PANEL, 16)
	marks["by_button"] = key(Vector2(0.038, 0.038), Vector2(x + side * 0.040, y + 0.070), 0.019, Bindings.input_name("by_button", hand))
	marks["ax_button"] = key(Vector2(0.038, 0.038), Vector2(x + side * 0.022, y + 0.018), 0.019, Bindings.input_name("ax_button", hand))
	if hand == "left_hand": marks["menu_button"] = key(Vector2(0.022, 0.022), Vector2(x - side * 0.035, y + 0.020), 0.011)
	return marks

func key(size: Vector2, centre: Vector2, radius: float, text: String = "") -> Array:
	var node := shape(size, centre, radius, Color(INK, 0.55), 14)
	var lit := shape(size, centre, radius, menu.ACCENT, 15)
	lit.visible = false
	if not text.is_empty():
		var caption: Label3D = menu._label(text, Vector3(0, 0, 0.004), 13, node)
		caption.font = menu.ui_bold_font(); caption.render_priority = 17; caption.modulate = menu.PANEL
	return [lit]

func shape(size: Vector2, centre: Vector2, radius: float, color: Color, priority: int) -> MeshInstance3D:
	var node: MeshInstance3D = menu._decoration(size, centre, color)
	node.position.z = 0.003 + (priority - 12) * 0.0012
	node.material_override.render_priority = priority
	node.material_override.set_shader_parameter("corner_radius", radius)
	return node

func draw_picker() -> void:
	var rows := ceili(selection.choices.size() / 3.0)
	# Twelve rows need the controller grid's spacing to clear the footer.
	var pitch := KEY_ROW_PITCH if rows > 11 else 0.069
	var bottom := 0.215 - rows * pitch - 0.02
	var panel: MeshInstance3D = menu._decoration(Vector2(1.26, 0.37 - bottom), Vector2(0.12, (0.37 + bottom) / 2), menu.PANEL)
	panel.position.z = 0.028; panel.material_override.render_priority = 30
	selection_label(str(selection.heading), Vector2(0.12, 0.323), 1.0, menu.TEXT_TITLE, true)
	for index in selection.choices.size():
		var option: Dictionary = selection.choices[index].duplicate()
		var full := I18n.t(str(option.label))
		option.label = menu._fit_title(full, "", 0.365, 17)
		menu.choices.option(option, Vector2(-0.285 + (index / rows) * 0.405, 0.235 - (index % rows) * pitch), Vector2(0.395, 0.059))
		menu.set_label_size(menu._buttons.back().node.get_child(0), 17)
		if option.label != full: menu._tips[menu._buttons.back().target] = full + ("   " + str(option.hint) if option.has("hint") else "")
	menu._glyph(CANCEL, "close", Vector2(0.12 + 0.63 - 0.04, 0.323), 0.045, true, I18n.t("Cancel"))
	var close: Dictionary = menu._buttons.back()
	close.node.position.z = 0.045; close.node.material_override.render_priority = 33
	close.node.get_child(1).material_override.render_priority = 34

func draw_selection() -> void:
	# Three choices fill the panel down to y = 0; fewer end it below the last one.
	var bottom: float = 0.15 - (selection.choices.size() - 1) * 0.075
	var panel: MeshInstance3D = menu._decoration(Vector2(0.66, 0.37 - bottom), Vector2(0.12, (0.37 + bottom) / 2), menu.PANEL)
	panel.position.z = 0.028; panel.material_override.render_priority = 30
	selection_label(I18n.t(selection.heading), Vector2(0.12, 0.323), 0.51, menu.TEXT_TITLE, true)
	for index in selection.choices.size():
		menu.choices.option(selection.choices[index], Vector2(0.12, 0.235 - index * 0.075), Vector2(0.56, 0.06))
	menu._glyph(CANCEL, "close", Vector2(0.12 + 0.33 - 0.04, 0.323), 0.045, true, I18n.t("Cancel"))
	var close: Dictionary = menu._buttons.back()
	close.node.position.z = 0.045; close.node.material_override.render_priority = 33
	close.node.get_child(1).material_override.render_priority = 34

func selection_label(text: String, point: Vector2, width: float, size: int, bold: bool = false) -> void:
	var font: Font = menu.ui_bold_font() if bold else menu.ui_font()
	var value: String = fit_bold(text, width, size) if bold else menu._fit_title(text, "", width, size)
	var caption: Label3D = menu._label(value, Vector3(point.x, point.y, 0.039), size)
	caption.font = font
	caption.render_priority = 32; caption.modulate = INK

func fit_bold(text: String, width: float, size: int) -> String:
	var font: Font = menu.ui_bold_font()
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size * menu.TEXT_RASTER_SCALE).x * menu.TEXT_PIXEL_SIZE <= width: return text
	var end := text.length()
	while end > 0:
		end -= 1
		var value := text.substr(0, end) + "…"
		if font.get_string_size(value, HORIZONTAL_ALIGNMENT_LEFT, -1, size * menu.TEXT_RASTER_SCALE).x * menu.TEXT_PIXEL_SIZE <= width: return value
	return ""

func header(text: String, point: Vector2, width: float = 0.6, translate: bool = true) -> void:
	var value := I18n.t(text) if translate else text
	var caption := label(fit_bold(value, width, menu.TEXT_TITLE), point, menu.TEXT_TITLE, INK, menu, width, false)
	caption.font = menu.ui_bold_font()

func draw_conflict() -> void:
	var panel: MeshInstance3D = menu._decoration(Vector2(1.12, 0.54), Vector2(0.12, -0.04), menu.PANEL)
	panel.position.z = 0.034; panel.material_override.render_priority = 30
	var trash: bool = pending.get("trash", false)
	conflict_label(I18n.t("Quick delete" if trash else "Binding conflict"), 0.16, menu.TEXT_TITLE)
	conflict_label(I18n.t(bindings.definition(pending.id).title) + " · " + key_label(pending.binding), 0.09, 18)
	var occupied: String = " / ".join(pending.conflicts.map(func(id): return Bindings.scope_name(bindings.definition(id).scope) + " · " + I18n.t(bindings.definition(id).title)))
	if trash:
		conflict_label(I18n.t("Moves to .thru3d_deleted without asking."), 0.025, 17)
		conflict_label(I18n.t("Requires file management. Space is not freed."), -0.042, 16)
		if not occupied.is_empty(): conflict_label(I18n.t("Replace") + " · " + occupied, -0.11, 16)
	else:
		conflict_label(occupied, 0.025, 18)
		conflict_label(I18n.t("The other scene loses this key. Continue?"), -0.07, 18)
	for index in 2:
		menu._button([CANCEL, REPLACE][index], I18n.t(["Cancel", "Confirm" if trash else "Replace"][index]), Vector2(-0.09 + index * 0.42, -0.205), Vector2(0.38, 0.065))
		var button: Dictionary = menu._buttons.back()
		button.node.position.z = 0.045; button.node.material_override.render_priority = 31
		var text: Label3D = button.node.get_child(0)
		menu.set_label_size(text, 18); text.render_priority = 32

## Waiting for the external key: the slot, its current keys, and clear / cancel.
func draw_capture() -> void:
	for button in menu._buttons:
		if menu._row_target(button.target) or button.target == RESET_ALL: button.enabled = false
	var panel: MeshInstance3D = menu._decoration(Vector2(1.36, 0.44), Vector2(0.12, -0.04), menu.PANEL)
	panel.position.z = 0.034; panel.material_override.render_priority = 30
	var hand := I18n.t("Left hand" if capture_slot.begins_with("left_hand") else "Right hand")
	conflict_label(hand + " · " + ExternalInput.slot_name(capture_slot), 0.11, menu.TEXT_TITLE)
	var detected: bool = external.connected("keyboard") or external.connected("gamepad") or external.connected("mouse")
	# Keys still bind without a detected device: a missed report must not trap the dialog.
	conflict_label(I18n.t("Press a key or button" if detected else "No external device detected"), 0.03, 18)
	conflict_label(external.summary(capture_slot), -0.04, 18)
	for index in 2:
		menu._button([CLEAR_KEY, CANCEL][index], I18n.t(["Unassigned", "Cancel"][index]), Vector2(-0.09 + index * 0.42, -0.165), Vector2(0.38, 0.065))
		var button: Dictionary = menu._buttons.back()
		button.node.position.z = 0.045; button.node.material_override.render_priority = 31
		var text: Label3D = button.node.get_child(0)
		menu.set_label_size(text, 18); text.render_priority = 32

func conflict_label(text: String, y: float, size: int) -> void:
	var node: Label3D = menu._label(menu._fit_title(text, "", 1.02, size), Vector3(0.12, y, 0.049), size)
	node.render_priority = 32; node.modulate = INK

func label(text: String, point: Vector2, size: int, color: Color, parent: Node3D = null, width: float = 0.6, translate: bool = true) -> Label3D:
	var value: String = I18n.t(text) if translate else text
	var result: Label3D = menu._label(menu._fit_title(value, "", width, size), Vector3(point.x, point.y, 0.008), size, parent if parent else menu)
	result.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; result.modulate = color
	return result

## The native gesture trial sits right of the tabs.
func draw_experiments() -> void:
	if hand_trial != null and hand_trial.offered: draw_hand_trial(Vector2(0.555, 0.35), Vector2(0.50, 0.065), "Native gestures (experimental)")

func gesture_drop() -> float:
	if gaze_pinch == null or not gaze_pinch.offered(): return 0.0
	return GAZE_ROW * (2 if gaze_pinch.active() else 1)

func draw_hand_trial(centre: Vector2, size: Vector2, title: String) -> void:
	var on: bool = hand_trial.active()
	var missing: bool = hand_trial.state == hand_trial.UNAVAILABLE
	var text := "Not supported on this headset" if missing else "Restart?" if trial_armed else title
	menu._button(HAND_TRIAL, menu._fit_title(I18n.t(text), "", size.x - 0.02, 18), centre, size, not missing, "", on)
	menu.set_label_size(menu._buttons.back().node.get_child(0), 18)
	menu._tips[HAND_TRIAL] = I18n.t("On for this run; the next start returns to the default" if on else "Restarts to try the headset's own hand ray and pinch once")

func draw_gaze_pinch(y: float) -> void:
	var eye_pointing: bool = gaze_pinch.startup_on
	var title := "Eye pointing" if eye_pointing == gaze_pinch.active() else "Eye pointing at startup"
	label(I18n.t(title), Vector2(-0.51, y), 18, INK, menu, 0.49, false)
	for i in 2:
		menu._button(GAZE_PINCH + i, I18n.t("On" if i == 0 else "Off"), Vector2(0.10 + i * 0.25, y), Vector2(0.235, 0.06), true, "", eye_pointing == (i == 0))
		menu.set_label_size(menu._buttons.back().node.get_child(0), 18)
	menu._tips[GAZE_PINCH] = I18n.t("Use eye pointing now and at startup")
	menu._tips[GAZE_PINCH + 1] = I18n.t("Use hand pointing now and at startup")

## Under the eye pointing row while the eyes point: whether a dot marks the place looked at.
func draw_gaze_dot(y: float) -> void:
	label(I18n.t("Show eye dot"), Vector2(-0.51, y), 18, INK, menu, 0.49, false)
	for i in 2:
		menu._button(GAZE_DOT + i, I18n.t("Off") if i == 1 else I18n.t("On"), Vector2(0.10 + i * 0.25, y), Vector2(0.235, 0.06), true, "", eye_dot == (i == 0))
		menu.set_label_size(menu._buttons.back().node.get_child(0), 18)
	menu._tips[GAZE_DOT] = I18n.t("A dot marks where you look on menus")
	menu._tips[GAZE_DOT + 1] = I18n.t("No dot follows your eyes; the button you look at lights up, and the dot shows while you hold a pinch")

func draw_gesture() -> void:
	var row: Dictionary = GESTURES[selected_gesture]
	var drop := gesture_drop()
	menu._decoration(Vector2(0.68, 0.49), Vector2(0.38, -0.02 - drop), UiTheme.color("gesture_surface"))
	demo = Demo.new(); demo.kind = row.kind; demo.position = Vector3(0.38, -drop, 0.015)
	if row.kind in ["controls", "drag"] and bindings.pinch_hand == "left_hand": demo.scale.x = -1
	menu.add_child(demo); menu._decorations.append(demo)
	label(row.title, Vector2(0.07, 0.18 - drop), 20, INK, menu, 0.60)
	label("Look, pinch, release" if row.kind == "select" and gaze_pinch != null and gaze_pinch.active() else row.hint, Vector2(0.07, -0.20 - drop), 18, INK, menu, 0.60)
	label(row.scope, Vector2(0.07, -0.32 - drop), 18, menu.ACCENT, menu, 0.60)
	menu._glyph(REPLAY, "play", Vector2(0.71, -0.32 - drop), 0.065, true, I18n.t("Replay"))
