extends RefCounted
## The decorating page of the scene menu: the viewer's own models and pictures, seven to a page
## beside the card that adds one. A press on a card puts a copy in front of the viewer. Drawn
## into the menu with the menu's own parts; the menu only branches here for this one view.
const I18n := preload("res://scripts/i18n.gd")
const COLUMNS := 4
const ROWS := 2
## The first card of every page adds a thing.
const PER_PAGE := COLUMNS * ROWS - 1
const HEIGHT := 1.0
## Room for the line that says the headset is being asked for more than it draws at full rate.
const WARNING := 0.07
const FIRST_ROW := 0.42
## Menu targets of this page; the per-card ones carry the card's index.
const ADD := 10140
const ADD_MODEL := 10141
const ADD_IMAGE := 10142
const TAKE := 10143
const TAKE_ALL := 10144
const AS_SCENE := 10145
const AS_PROP := 10146
const AS_VIEW := 10147
const ANIMATION := 10148
const PLACE_POSE := 10149
const REMOVES := 700000
const ENTERS := 800000
const VIEWS := 1400000
const ADDING := "decor-adding"

static func state(menu: Node) -> Dictionary:
	var decor: Variant = menu._state.get("scene_decor")
	return decor if decor is Dictionary else {}

static func offered(menu: Node) -> bool:
	return menu.mode == "global" and is_instance_valid(menu.scene_decor)

## The line at the foot of the page: what went wrong, else what is being brought in.
static func status(menu: Node) -> String:
	var decor := state(menu)
	if not str(decor.get("error", "")).is_empty(): return I18n.t(str(decor.error))
	if decor.get("busy", false):
		var progress := float(decor.get("progress", -1.0))
		return "%s · %s" % [str(decor.get("adding", "")).get_basename(), I18n.t("Copying file") + (" %d%%" % roundi(progress * 100.0) if progress > 0.0 else "…")]
	if int(decor.get("waiting", 0)) > 0: return I18n.t("Loading…")
	if int(decor.get("unread", 0)) > 0: return I18n.t("%d items are too detailed for this headset") % int(decor.unread)
	return ""

## The row under the scene cards that leads here, saying how much is out.
static func entry_text(menu: Node) -> String:
	var out := int(state(menu).get("out", 0))
	return I18n.t("Decorate") + (" · %d" % out if out > 0 else "")

## The page grows by a line while what is on show passes what the headset draws at full rate.
static func height(menu: Node) -> float:
	return HEIGHT + (WARNING if int(state(menu).get("load", {}).get("over", 0)) > 0 else 0.0)

## What is being drawn here: "1340K triangles in all (scene 380K + items 960K)".
static func load_text(drawn: Dictionary) -> String:
	var text := I18n.t("%s triangles in all") % count(int(drawn.get("total", 0)))
	if int(drawn.get("scene", 0)) > 0: text += I18n.t(" (") + I18n.t("scene %s + items %s") % [count(int(drawn.scene)), count(int(drawn.get("items", 0)))] + I18n.t(")")
	return text

static func over_text(drawn: Dictionary) -> String:
	return I18n.t("Over the smooth-playback limit (%s) by %s: playback may drop frames") % [count(int(drawn.get("smooth", 0))), count(int(drawn.get("over", 0)))]

## A line that has to be seen: tinted plate, warning ink. Returns the line.
static func warn(menu: Node, text: String, y: float) -> void:
	# The plate is the panel's own colour leaning towards the warning one, and opaque: over a scene
	# the menu's shader draws a see-through plate solid, in the full warning colour, and the words are lost.
	var danger: Color = menu.UiTheme.color("danger")
	var plate: MeshInstance3D = menu._decoration(Vector2(1.36, 0.056), Vector2(0.01, y), Color(menu.PANEL.lerp(danger, 0.28), 1.0))
	plate.material_override.set_shader_parameter("corner_radius", 0.012)
	menu._icon("info", Vector3(menu.LEFT + 0.022, y, 0.009), 0.03, danger.lerp(menu.UiTheme.color("label"), 0.5)).material_override.render_priority = 14
	menu._left(text, Vector2(menu.LEFT + 0.05, y), menu.TEXT_BODY, 1.26, menu.UiTheme.color("label"))

static func draw(menu: Node) -> void:
	var decor := state(menu)
	var available: bool = decor.get("available", false)
	var drawn: Dictionary = decor.get("load", {})
	var top: float = menu._top
	var y := top - 0.235
	if available:
		menu._left(I18n.t("%d placed here") % int(decor.get("out", 0)) + (" · " + load_text(drawn) if int(drawn.get("total", 0)) > 0 else ""), Vector2(menu.LEFT, y), menu.TEXT_BODY, 0.84, menu.MUTED)
		if int(drawn.get("over", 0)) > 0:
			warn(menu, over_text(drawn), y - 0.068)
			top -= WARNING
		menu._left(I18n.t("Decorating"), Vector2(0.20, y), menu.TEXT_BODY, 0.33)
		menu.choices.field(null, {"key": "decor_mode", "value": decor.get("decorating", false), "choices": [], "switch": true,
			"hint": "Grip to pick up · Stick pushes and turns · Both grips resize"}, Vector2(0.61, y), 0.11, 0.07)
	else: menu._left(I18n.t(str(decor.get("why", "Decoration is not available in this scene"))), Vector2(menu.LEFT, y), menu.TEXT_BODY, 1.30, menu.MUTED)
	var rows: Array = decor.get("rows", [])
	var pages := maxi(1, ceili(rows.size() / float(PER_PAGE)))
	menu.page = clampi(menu.page, 0, pages - 1)
	menu._cards.clear()
	# The add card leads every page.
	var busy: bool = decor.get("busy", false)
	menu._button(ADD, "", menu._scene_slot(0, top - FIRST_ROW), menu.SCENE_CARD, not busy)
	var add_card: Node3D = menu._buttons.back().node
	var add_layout: Dictionary = menu._card_layout(menu.SCENE_CARD)
	menu._icon("plus", Vector3(0, add_layout.image_y, 0.007), 0.06, menu.MUTED, add_card)
	menu._left(I18n.t("Add"), add_layout.caption, menu.TEXT_AUX, add_layout.caption_width, menu.MUTED if busy else menu.UiTheme.color("label"), add_card)
	menu._tips[ADD] = I18n.t("3D model") + " · " + I18n.t("Picture")
	for index in range(menu.page * PER_PAGE, mini(rows.size(), menu.page * PER_PAGE + PER_PAGE)):
		var card: Dictionary = rows[index].duplicate()
		menu._cards.append(card)
		var slot: int = index - menu.page * PER_PAGE + 1
		_card(menu, card, menu._cards.size() - 1, menu._scene_slot(slot % COLUMNS, top - FIRST_ROW - (slot / COLUMNS) * menu.SCENE_PITCH.y), available, decor)
	menu._paging(pages, menu._bottom + 0.13)
	if not decor.get("animations", []).is_empty():
		menu._button(ANIMATION, I18n.t("Animation"), Vector2(-0.28, menu._bottom + 0.13), Vector2(0.20, 0.07))
	var held := str(decor.get("selected", ""))
	menu._button(TAKE, "", Vector2(0.09, menu._bottom + 0.13), Vector2(0.52, 0.07), not held.is_empty())
	var take: Node3D = menu._buttons.back().node
	var ink: Color = menu.UiTheme.color("label") if not held.is_empty() else menu.MUTED
	menu._icon("undo", Vector3(-0.22, 0, 0.006), 0.034, ink, take)
	menu._left(I18n.t("Put away") + (" · " + held if not held.is_empty() else ""), Vector2(-0.185, 0), menu.TEXT_AUX, 0.42, ink, take)
	menu._tips[TAKE] = I18n.t("Takes the item you last held out of this scene")
	menu._button(TAKE_ALL, I18n.t("Put all away"), Vector2(0.53, menu._bottom + 0.13), Vector2(0.28, 0.07), int(decor.get("out", 0)) + int(decor.get("unread", 0)) > 0)

static func draw_pose(menu: Node) -> void:
	var card: Dictionary = {}
	for row in state(menu).get("rows", []):
		if row.id == menu.pose_item:
			card = row
			break
	menu._left(str(card.get("title", "")), Vector2(menu.LEFT, menu._top-0.22), menu.TEXT_BODY, 1.30)
	var options: Array = [{"label": "Original pose", "value": ""}]
	for pose in card.get("poses", {}):
		options.append({"label": pose, "value": pose, "literal": true})
	menu.choices.field(null, {"key": "decor_pose", "value": menu.place_pose, "choices": options,
		"dropdown": true, "rows": 4}, Vector2(0, menu._top-0.33), 1.27, 0.075)
	menu._button(PLACE_POSE, I18n.t("Place in this scene"), Vector2(0.45, menu._bottom+0.11), Vector2(0.43, 0.075), not card.is_empty())

static func draw_animation(menu: Node) -> void:
	var rows: Array = state(menu).get("animations", [])
	if rows.is_empty(): return
	var chosen: Dictionary = rows[0]
	var instances: Array = []
	for row in rows:
		instances.append({"label": row.title, "value": row.instance, "literal": true})
		if row.instance == menu.decor_animation_instance: chosen = row
	menu.decor_animation_instance = chosen.instance
	const FIELD_WIDTH := 0.62
	const FIELD_Y := 0.13
	menu._left(I18n.t("3D model"), Vector2(-0.65, 0.20), menu.TEXT_BODY, FIELD_WIDTH)
	if instances.size() > 1:
		menu.choices.field(null, {"key": "decor_animation_instance", "value": chosen.instance, "choices": instances,
			"dropdown": true, "rows": 5, "width": FIELD_WIDTH}, Vector2(-0.34, FIELD_Y), FIELD_WIDTH, 0.07)
	else:
		menu._left(str(chosen.title), Vector2(-0.65, FIELD_Y), menu.TEXT_BODY, FIELD_WIDTH)
	var actions: Array = [{"label": "Off", "value": {}}]
	if chosen.clips.size() > 1: actions.append({"label": "Random", "value": {"random": true}})
	for clip in chosen.clips:
		actions.append({"label": str(clip).strip_escapes(), "value": {"clip": clip}, "literal": true})
	menu._left(I18n.t("Loop"), Vector2(0.03, 0.20), menu.TEXT_BODY, FIELD_WIDTH)
	menu.choices.field(null, {"key": "decor_animation", "value": chosen.animation, "choices": actions,
		"dropdown": true, "rows": 5, "width": FIELD_WIDTH}, Vector2(0.34, FIELD_Y), FIELD_WIDTH, 0.07)

static func _card(menu: Node, card: Dictionary, index: int, point: Vector2, available: bool, decor: Dictionary) -> void:
	var size: Vector2 = menu.SCENE_CARD
	var model := str(card.get("kind", "")) == "model"
	menu._button(menu.CARD + index, "", point, size, available)
	var node: Node3D = menu._buttons.back().node
	var layout: Dictionary = menu._card_layout(size)
	var texture: Texture2D = menu.scene_decor.thumbnail(str(card.id)) if card.get("thumb", false) and is_instance_valid(menu.scene_decor) else null
	if texture:
		var image := MeshInstance3D.new()
		var mesh := QuadMesh.new()
		# A picture keeps its own shape inside the card's frame.
		var shape := float(texture.get_width()) / maxf(1.0, float(texture.get_height()))
		var frame: Vector2 = layout.image
		mesh.size = Vector2(frame.y * shape, frame.y) if shape < frame.x / frame.y else Vector2(frame.x, frame.x / shape)
		image.mesh = mesh
		image.position = Vector3(0, layout.image_y, 0.006)
		image.material_override = menu._material(Color.WHITE if available else Color(1, 1, 1, 0.4), 12)
		image.material_override.albedo_texture = texture
		node.add_child(image)
	else: menu._icon("cube" if model else "image", Vector3(0, layout.image_y, 0.007), 0.065, menu.MUTED, node)
	menu._left(str(card.title), layout.caption, menu.TEXT_AUX, layout.caption_width - (0.06 + (0.06 if model and decor.get("scenes", false) else 0.0) + (0.06 if model and decor.get("viewer", false) else 0.0)), menu.UiTheme.color("label") if available else menu.MUTED, node)
	var placed := int(card.get("placed", 0))
	# How heavy a model is, once it has been read; then how many of it stand here.
	var marks: Array = []
	if int(card.get("triangles", 0)) > 0: marks.append(count(int(card.triangles)))
	if placed > 0: marks.append("×%d" % placed)
	var text := " ".join(PackedStringArray(marks))
	var width: float = (menu.text_width(text, 14) + 0.066) if not text.is_empty() else 0.05
	var centre := Vector3(-size.x * 0.5 + 0.02 + width * 0.5, layout.badge.y + 0.002, 0.012)
	var chip: MeshInstance3D = menu._quad(Vector2(width, 0.042), centre, menu.PANEL, 14)
	chip.material_override.set_shader_parameter("corner_radius", 0.008)
	node.add_child(chip)
	menu._icon("cube" if model else "image", centre + Vector3(-width * 0.5 + 0.025 if not text.is_empty() else 0.0, 0, 0.003), 0.026, menu.UiTheme.color("label"), node).material_override.render_priority = 16
	if not text.is_empty(): menu._label(text, centre + Vector3(0.015, 0, 0.003), 14, node).render_priority = 16
	menu._tips[menu.CARD + index] = str(card.title) + " · " + I18n.t("3D model" if model else "Picture") + " · " + I18n.t("Press to place it in front of you" if available else "Decoration is not available in this scene")
	var actions: Array = [[REMOVES + index, "trash", 0.125, "Remove"]]
	if model and decor.get("scenes", false): actions.append([ENTERS + index, "entry_point", 0.065, "Open as a scene"])
	if model and decor.get("viewer", false): actions.append([VIEWS + index, "zoom", 0.005, "Open in the model viewer"])
	for action in actions:
		var at := point + Vector2(float(action[2]), -0.094)
		menu._glyph(int(action[0]), str(action[1]), at, 0.047, true, I18n.t(str(action[3])))
		menu._buttons.back().rect = Rect2(at - Vector2.ONE * 0.030, Vector2.ONE * 0.060)
		menu._buttons.back().node.position.z = 0.017
		menu._buttons.back().node.material_override.render_priority = 14
		menu._buttons.back().node.material_override.set_shader_parameter("surface_color", Color(menu.TILE, 0))
		for child in menu._buttons.back().node.get_children():
			if child is MeshInstance3D: child.material_override.render_priority = 15

## Two kinds of thing can be put in a scene; each opens its own file picker.
static func draw_add(menu: Node) -> void:
	var decor := state(menu)
	var free: bool = not decor.get("busy", false)
	for option in [[ADD_MODEL, "cube", "3D model", "GLB · FBX · " + I18n.t("Smooth up to %s triangles") % count(int(decor.get("smooth_limit", 1000000))), -0.345],
			[ADD_IMAGE, "image", "Picture", "JPG · PNG · WebP", 0.345]]:
		menu._button(option[0], "", Vector2(option[4], menu._top - 0.30), Vector2(0.65, 0.22), free)
		var node: Node3D = menu._buttons.back().node
		# What can be brought in is written on the button, not kept for a tip.
		menu._icon(option[1], Vector3(0, 0.05, 0.007), 0.07, menu.UiTheme.color("label") if free else menu.MUTED, node)
		menu._label(I18n.t(option[2]), Vector3(0, -0.025, 0.009), menu.TEXT_BODY, node).modulate = menu.UiTheme.color("label") if free else menu.MUTED
		menu._label(str(option[3]), Vector3(0, -0.07, 0.009), menu.TEXT_BODY - 3, node).modulate = menu.MUTED
	menu._left(I18n.t("Models can be downloaded from sites such as sketchfab.com (GLB format)"), Vector2(menu.LEFT, menu._top - 0.47), menu.TEXT_BODY, 1.30, menu.MUTED)

## A count of triangles the way the menus write large numbers.
static func count(triangles: int) -> String:
	return I18n.t("%d0K") % roundi(triangles / 10000.0)

## Something asked for could not be done: what it was and why, until the viewer has read it.
static func draw_notice(menu: Node) -> void:
	var notice: Dictionary = state(menu).get("notice", {})
	var args: Array = (notice.get("args", []) as Array).map(func(number: Variant) -> String: return count(int(number)))
	var text := I18n.t(str(notice.get("text", "")))
	if not args.is_empty(): text = text % args
	if notice.get("removed", false): text += "\n" + I18n.t("It was not added to My items.")
	menu._left(str(notice.get("title", "")), Vector2(menu.LEFT, menu._top - 0.235), menu.TEXT_TITLE, 1.30)
	# One sentence to a line: a line that ran past the page would be cut short.
	for mark in ["; ", ". ", "；", "。"]: text = text.replace(mark, mark.strip_edges() + "\n")
	var y: float = menu._top - 0.335
	for line in text.split("\n", false):
		menu._left(line.strip_edges(), Vector2(menu.LEFT, y), menu.TEXT_BODY, 1.30, menu.UiTheme.color("danger").lerp(menu.UiTheme.color("label"), 0.35))
		y -= 0.06
	menu._button(menu.BACK, I18n.t("Got it"), Vector2(0.51, menu._bottom + 0.10), Vector2(0.30, 0.075))

## A model file was pressed in the file browser: it can be the scene, or a thing in the scene on show.
static func draw_model_file(menu: Node) -> void:
	var decor := state(menu)
	var file: Dictionary = menu.model_file
	var scenes: Dictionary = menu._scene_state()
	var as_scene: bool = is_instance_valid(menu.scene_import) and not scenes.get("busy", false) and str(scenes.get("pending", "")).is_empty()
	var holdable := preload("res://scripts/scene_import/scene_props_library.gd").kind_of(str(file.get("title", "")), str(file.get("uri", ""))) == "model"
	var as_prop: bool = holdable and decor.get("available", false) and not decor.get("busy", false)
	var viewable: bool = holdable and decor.get("viewer", false)
	menu._left(str(file.get("title", "")), Vector2(menu.LEFT, menu._top - 0.215), menu.TEXT_BODY, 1.30, menu.MUTED)
	# Looking at it first: it changes nothing, wherever the viewer is.
	for option in [[AS_VIEW, "zoom", "View it", "Look at it, turn it and measure it", -0.45, viewable],
			[AS_SCENE, "entry_point", "Enter as a scene", "Walk around inside it", 0.0, as_scene],
			[AS_PROP, "cube", "Place in this scene", "Hold it, turn it and resize it", 0.45, as_prop]]:
		menu._button(option[0], "", Vector2(option[4], menu._top - 0.40), Vector2(0.43, 0.22), option[5])
		var node: Node3D = menu._buttons.back().node
		var ink: Color = menu.UiTheme.color("label") if option[5] else menu.MUTED
		# What each choice does is written on it: a tip only shows on a button that can be pressed.
		menu._icon(option[1], Vector3(0, 0.05, 0.007), 0.07, ink, node)
		menu._label(I18n.t(option[2]), Vector3(0, -0.025, 0.009), menu.TEXT_BODY, node).modulate = ink
		menu._label(I18n.t(option[3]), Vector3(0, -0.07, 0.009), menu.TEXT_BODY - 3, node).modulate = menu.MUTED
	# Why the model cannot be placed here is said in the open, under the choices.
	var why := ""
	if not holdable: why = "Unity scene bundles cannot be placed"
	elif not decor.get("available", false): why = str(decor.get("why", "Decoration is not available in this scene"))
	if not why.is_empty(): menu._left(I18n.t(why), Vector2(menu.LEFT, menu._top - 0.56), menu.TEXT_BODY, 1.30, menu.UiTheme.color("danger").lerp(menu.UiTheme.color("label"), 0.35))

static func draw_delete(menu: Node) -> void:
	menu._left(I18n.t("Remove from My items?"), Vector2(menu.LEFT, menu._top - 0.24), menu.TEXT_TITLE)
	menu._left(I18n.t("Every copy placed in a scene is removed too. Original files are kept."), Vector2(menu.LEFT, menu._top - 0.33), menu.TEXT_BODY, 1.30, menu.MUTED)
	menu._button(menu.BACK, I18n.t("Cancel"), Vector2(0.16, menu._bottom + 0.10), Vector2(0.30, 0.075))
	menu._danger(menu.CONFIRM, I18n.t("Remove"), Vector2(0.51, menu._bottom + 0.10), Vector2(0.30, 0.075), true)

## A press on this page; false when the target is not one of its own.
static func activate(menu: Node, target: int) -> bool:
	if menu.modal == "decor_pose" and target == PLACE_POSE:
		menu.modal = ""
		menu.command.emit("decor_put", {"id": menu.pose_item, "pose": menu.place_pose})
		return true
	if target == AS_SCENE or target == AS_PROP or target == AS_VIEW:
		menu.modal = ""
		menu.command.emit({AS_SCENE: "model_as_scene", AS_PROP: "model_as_prop", AS_VIEW: "model_view"}[target], menu.model_file)
		return true
	if menu.modal == "decor_delete" and target == menu.CONFIRM:
		menu.command.emit("decor_remove", menu.selected.duplicate())
		menu.modal = ""
		menu.selected.clear()
		menu.refresh()
		return true
	if menu.modal == "decor_add" and target in [ADD_MODEL, ADD_IMAGE]:
		menu.modal = ""
		menu.command.emit("decor_add", "model" if target == ADD_MODEL else "image")
		menu.refresh()
		return true
	if menu.view != "decor" or not menu.modal.is_empty(): return false
	if target == ADD: menu.modal = "decor_add"
	elif target == ANIMATION and not state(menu).get("animations", []).is_empty():
		menu.decor_animation_instance = int(state(menu).get("selected_animation", 0))
		menu.modal = "decor_animation"
	elif target == TAKE: menu.command.emit("decor_take_back", "selected")
	elif target == TAKE_ALL: menu.command.emit("decor_take_back", "all")
	elif target >= VIEWS and target < VIEWS + menu._cards.size():
		menu.command.emit("decor_view", str(menu._cards[target - VIEWS].id))
		return true
	elif target >= ENTERS and target < ENTERS + menu._cards.size():
		menu.command.emit("decor_enter", str(menu._cards[target - ENTERS].id))
		return true
	elif target >= REMOVES and target < REMOVES + menu._cards.size():
		menu.selected = [str(menu._cards[target - REMOVES].id)]
		menu.modal = "decor_delete"
	elif target >= menu.CARD and target < menu.CARD + menu._cards.size():
		var card: Dictionary = menu._cards[target - menu.CARD]
		if card.get("poses", {}).is_empty():
			menu.command.emit("decor_put", str(card.id))
			return true
		menu.pose_item = str(card.id)
		menu.place_pose = ""
		menu.modal = "decor_pose"
	else: return false
	menu.refresh()
	return true
