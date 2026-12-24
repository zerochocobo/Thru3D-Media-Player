extends RefCounted
## The decorating page of the scene menu: the viewer's own models and pictures, seven to a page
## beside the card that adds one. A press on a card puts a copy in front of the viewer. Drawn
## into the menu with the menu's own parts; the menu only branches here for this one view.
const I18n := preload("res://scripts/i18n.gd")
const PropsLibrary := preload("res://scripts/scene_import/scene_props_library.gd")
const SceneLibrary := preload("res://scripts/scene_import/scene_import_library.gd")
const Art := preload("res://scripts/scene_import/model_choice_art.gd")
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
const DRAWING_MOVE := 10150
const DRAWING_TAKE := 10151
const LOCATES := 1500000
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
	var total := int(drawn.get("total", 0))
	var splats := int(drawn.get("splats", 0))
	var text := I18n.t("%s triangles in all") % count(total) if total > 0 else ""
	if splats > 0: text += (" · " if not text.is_empty() else "") + I18n.t("%s splats") % _splat_count(splats)
	elif int(drawn.get("scene", 0)) > 0: text += I18n.t(" (") + I18n.t("scene %s + items %s") % [count(int(drawn.scene)), count(int(drawn.get("items", 0)))] + I18n.t(")")
	return text

static func _splat_count(amount: int) -> String:
	return "%.0fK" % (amount / 1000.0) if amount >= 1000 else str(amount)

static func over_text(drawn: Dictionary) -> String:
	return I18n.t("Over the smooth limit (%s) by %s: it can still be placed, frames may drop") % [count(int(drawn.get("smooth", 0))), count(int(drawn.get("over", 0)))]

## A line that has to be seen: tinted plate, warning ink. Returns the line.
static func warn(menu: Node, text: String, y: float) -> void:
	# The plate is the panel's own colour leaning towards the warning one, and opaque: over a scene
	# the menu's shader draws a see-through plate solid, in the full warning colour, and the words are lost.
	var danger: Color = menu.UiTheme.color("danger")
	var plate: MeshInstance3D = menu._decoration(Vector2(1.36, 0.056), Vector2(0.01, y), Color(menu.PANEL.lerp(danger, 0.28), 1.0))
	plate.material_override.set_shader_parameter("corner_radius", 0.012)
	menu._icon("info", Vector3(menu.LEFT + 0.022, y, 0.009), 0.03, danger.lerp(menu.UiTheme.color("label"), 0.5)).material_override.render_priority = 14
	menu._left(text, Vector2(menu.LEFT + 0.05, y), menu.TEXT_BODY, 1.26, menu.UiTheme.color("label"))

static func _placed_text(decor: Dictionary) -> String:
	var line := load_text(decor.get("load", {}))
	return I18n.t("%d placed here") % int(decor.get("out", 0)) + (" · " + line if not line.is_empty() else "")

static func update_load(menu: Node, latest: Dictionary) -> void:
	var current := state(menu)
	var drawn: Dictionary = latest.get("load", {})
	if current.get("load", {}).get("splats", 0) == drawn.get("splats", 0): return
	current.load = drawn
	var text: String = menu._fit_title(_placed_text(current), "", 0.84, menu.TEXT_BODY)
	if menu._decor_load.text == text: return
	menu._decor_load.text = text
	menu.composition_nodes_changed.emit([menu._decor_load])

static func draw(menu: Node) -> void:
	var decor := state(menu)
	var available: bool = decor.get("available", false)
	var drawn: Dictionary = decor.get("load", {})
	var top: float = menu._top
	var y := top - 0.235
	if available:
		menu._decor_load = menu._left(_placed_text(decor), Vector2(menu.LEFT, y), menu.TEXT_BODY, 0.84, menu.MUTED)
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
	menu._tips[ADD] = I18n.t("3D model") + " · " + I18n.t("Gaussian splat") + " · " + I18n.t("Picture")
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

static func draw_drawing(menu: Node) -> void:
	var rows: Array = state(menu).get("drawings", [])
	var options := []
	var title := ""
	for row in rows:
		options.append({"label": row.title, "literal": true, "value": row.instance})
		if row.instance == menu.drawing_instance: title = str(row.title)
	if menu.modal == "drawing_move":
		menu._left(title, Vector2(menu.LEFT, .06), menu.TEXT_BODY)
		menu._left(I18n.t("Move this copy in front of you?"), Vector2(menu.LEFT, -.02), menu.TEXT_BODY)
		menu._button(menu.BACK, I18n.t("Cancel"), Vector2(.16, -.15), Vector2(.30, .075))
		menu._button(menu.CONFIRM, I18n.t("Move"), Vector2(.51, -.15), Vector2(.30, .075), true, "", true)
		return
	if rows.size() > 1:
		menu.choices.field(null, {"key": "drawing_instance", "value": menu.drawing_instance, "choices": options,
			"dropdown": true, "rows": 5, "width": 1.28}, Vector2(0, .126), 1.28, .08)
	else: menu._left(title, Vector2(menu.LEFT, .126), menu.TEXT_BODY)
	var compass: Dictionary = menu.drawing_compass
	compass.distance = menu._label("", Vector3(-.41, -.03, .009), menu.TEXT_TITLE)
	compass.yaw = menu._label("", Vector3(.05, -.03, .009), menu.TEXT_TITLE)
	compass.pitch = menu._label("", Vector3(.47, -.03, .009), menu.TEXT_TITLE)
	compass.horizontal = menu._icon("next", Vector3(-.08, -.03, .009), .067, menu.ACCENT)
	compass.vertical = menu._icon("arrow_up", Vector3(.34, -.03, .009), .067, menu.ACCENT)
	update_compass(menu)
	var unlocked: bool = not menu._state.get("scene_locked", false)
	menu._button(DRAWING_TAKE, I18n.t("Put away"), Vector2(-.33, -.21), Vector2(.61, .08), unlocked)
	menu._button(DRAWING_MOVE, I18n.t("Bring closer"), Vector2(.33, -.21), Vector2(.61, .08), unlocked)

static func update_compass(menu: Node) -> void:
	var compass: Dictionary = menu.drawing_compass
	if compass.is_empty() or not is_instance_valid(menu.scene_decor): return
	var angles: Dictionary = menu.scene_decor.locate_drawing(menu.drawing_instance)
	if angles.is_empty(): return
	var distance := "%.2f m" % angles.distance
	var yaw := "%d°" % absi(roundi(angles.yaw))
	var pitch := "%d°" % absi(roundi(angles.pitch))
	var horizontal := PI if angles.yaw < 0 else 0.0
	var vertical := PI if angles.pitch < 0 else 0.0
	var reading := [distance, yaw, pitch, horizontal, vertical]
	if compass.get("reading") == reading: return
	compass.reading = reading
	compass.distance.text = distance
	compass.yaw.text = yaw
	compass.pitch.text = pitch
	compass.horizontal.rotation.z = horizontal
	compass.vertical.rotation.z = vertical
	menu.composition_nodes_changed.emit([compass.distance, compass.yaw, compass.pitch, compass.horizontal, compass.vertical])

static func _card(menu: Node, card: Dictionary, index: int, point: Vector2, available: bool, decor: Dictionary) -> void:
	var size: Vector2 = menu.SCENE_CARD
	var gaussian := str(card.get("kind", "")) == "gaussian"
	var model := gaussian or str(card.get("kind", "")) == "model"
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
	if gaussian: marks.append(I18n.t("%s splats") % _splat_count(int(card.splats)) if int(card.get("splats", 0)) > 0 else "3DGS")
	if int(card.get("triangles", 0)) > 0: marks.append(count(int(card.triangles)))
	if placed > 0: marks.append("×%d" % placed)
	var text := " ".join(PackedStringArray(marks))
	var width: float = (menu.text_width(text, 14) + 0.066) if not text.is_empty() else 0.05
	var centre := Vector3(-size.x * 0.5 + 0.02 + width * 0.5, layout.badge.y + 0.002, 0.012)
	var chip: MeshInstance3D = menu._quad(Vector2(width, 0.042), centre, menu.PANEL, 14)
	chip.material_override.set_shader_parameter("corner_radius", 0.008)
	node.add_child(chip)
	var drawing: bool = card.get("drawing", false)
	menu._icon("tool_doodle" if drawing else "cube" if model else "image", centre + Vector3(-width * 0.5 + 0.025 if not text.is_empty() else 0.0, 0, 0.003), 0.026, menu.UiTheme.color("label"), node).material_override.render_priority = 16
	if not text.is_empty(): menu._label(text, centre + Vector3(0.015, 0, 0.003), 14, node).render_priority = 16
	var kind := "Gaussian splat" if gaussian else "3D model" if model else "Picture"
	menu._tips[menu.CARD + index] = str(card.title) + " · " + I18n.t(kind) + " · " + I18n.t("Press to place it in front of you" if available else "Decoration is not available in this scene")
	if drawing and available and decor.get("drawings", []).any(func(row): return row.id == card.id):
		menu._round(LOCATES + index, "recenter", point + Vector2(.112, .067), .063, true, false, I18n.t("Locate"))
		var locator: MeshInstance3D = menu._buttons.back().node
		locator.position.z = .017
		locator.material_override.render_priority = 14
		for child in locator.get_children():
			if child is MeshInstance3D: child.material_override.render_priority = 15
	var actions: Array = [[REMOVES + index, "trash", 0.125, "Remove"]]
	if model and (not gaussian or SceneLibrary.GAUSSIAN_SCENES) and decor.get("scenes", false):
		actions.append([ENTERS + index, "entry_point", 0.065, "Open as a scene"])
	if model and decor.get("viewer", false):
		actions.append([VIEWS + index, "zoom", 0.065 if actions.size() == 1 else 0.005, "Open in the model viewer"])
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
	for option in [[ADD_MODEL, "cube", "3D model", "GLB · FBX · PLY · SOG · SPZ · SPLAT", -0.345],
			[ADD_IMAGE, "image", "Image", "JPG · PNG · WebP", 0.345]]:
		menu._button(option[0], "", Vector2(option[4], menu._top - 0.30), Vector2(0.65, 0.22), free)
		var node: Node3D = menu._buttons.back().node
		# What can be brought in is written on the button, not kept for a tip.
		menu._icon(option[1], Vector3(0, 0.05, 0.007), 0.07, menu.UiTheme.color("label") if free else menu.MUTED, node)
		var label := I18n.t(option[2]) + (" · " + I18n.t("Gaussian splat") if option[0] == ADD_MODEL else "")
		menu._label(label, Vector3(0, -0.025, 0.009), menu.TEXT_BODY, node).modulate = menu.UiTheme.color("label") if free else menu.MUTED
		menu._label(str(option[3]), Vector3(0, -0.07, 0.009), menu.TEXT_BODY - 3, node).modulate = menu.MUTED
	menu._left(I18n.t("Smooth up to %s triangles; larger models can still be placed, frames may drop") % count(int(decor.get("smooth_limit", 1000000))), Vector2(menu.LEFT, menu._top - 0.465), menu.TEXT_BODY, 1.30, menu.MUTED)
	menu._left(I18n.t("Models can be downloaded from sites such as sketchfab.com (GLB format)"), Vector2(menu.LEFT, menu._top - 0.525), menu.TEXT_BODY, 1.30, menu.MUTED)

## A count of triangles the way the menus write large numbers.
static func count(triangles: int) -> String:
	if triangles < 5000: return str(triangles)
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

## Opening a file leaves the room intact by default. Keep its centre ray on
## the viewer, with the two operations that change the room below it.
static func can_view(file: Dictionary) -> bool:
	return PropsLibrary.viewable(str(file.get("title", "")), str(file.get("uri", "")))

static func file_header(menu: Node, y: float) -> void:
	var file: Dictionary = menu.model_file
	var title := str(file.get("title", "")).replace("\n", " ").replace("\r", " ").strip_edges()
	var ext := PropsLibrary._extension(title, str(file.get("uri", "")))
	var name := title.get_basename() if not title.get_extension().is_empty() else title
	if name.is_empty(): name = I18n.t("3D model")
	var bytes := int(file.get("bytes", -1))
	var details := ext.to_upper()
	if bytes > 0: details += ("  ·  " if not details.is_empty() else "") + String.humanize_size(bytes)
	var metadata: Label3D = menu._label(details, Vector3(.545, y, .009), menu.TEXT_AUX)
	metadata.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	metadata.modulate = menu.MUTED
	var width: float = .99 - menu.text_width(details, menu.TEXT_AUX)
	menu._left(name, Vector2(-.54, y), menu.TEXT_PAGE_TITLE, width).font = menu.ui_bold_font()

static func draw_model_file(menu: Node) -> void:
	var decor := state(menu)
	var scenes: Dictionary = menu._scene_state()
	var file: Dictionary = menu.model_file
	var title := str(file.get("title", ""))
	var uri := str(file.get("uri", ""))
	var as_scene := SceneLibrary.supported(title, uri)
	var developing := not SceneLibrary.GAUSSIAN_SCENES and SceneLibrary.is_gaussian(title, uri)
	var locked := bool(menu._state.get("scene_locked", false))
	var enter: bool = not locked and is_instance_valid(menu.scene_import) and not scenes.get("busy", false) and str(scenes.get("pending", "")).is_empty()
	var enter_hint := "Scene locked while in a room" if locked else "Loading…" if not enter else "Replaces your current surroundings"
	if not can_view(file):
		# A Unity bundle cannot be displayed in the viewer or placed.
		if as_scene: _main_choice(menu, AS_SCENE, "Enter as a scene", "This file only opens as a scene" if enter else enter_hint, enter)
		return
	_main_choice(menu, AS_VIEW, "View model", "Rotate, zoom and measure without changing scenes", decor.get("viewer", false))
	var place: bool = not locked and decor.get("available", false) and not decor.get("busy", false)
	var place_hint := "Move and resize it as a decoration"
	if locked: place_hint = "Scene locked while in a room"
	elif not decor.get("available", false): place_hint = "Decoration is not available in this scene"
	elif decor.get("busy", false): place_hint = "Loading…"
	_secondary_choice(menu, AS_PROP, -.3425 if as_scene or developing else 0.0, "Place in this scene", place_hint, Art.PLACE, place)
	if as_scene or developing:
		_secondary_choice(menu, AS_SCENE, .3425, "Enter as a scene", "In development" if developing else enter_hint, Art.ENTER, as_scene and enter)

static func _choice_hint(menu: Node, target: int, node: MeshInstance3D, hint: String, point: Vector2, width: float, ink: Color) -> void:
	# Give the common one-line fitter the full translation before ellipsis.
	var text := I18n.t(hint)
	var label: Label3D = menu._left(text, point, 19, INF, ink, node)
	if menu._fit_label(label, width): menu._tips[target] = text

static func _main_choice(menu: Node, target: int, title: String, hint: String, enabled: bool) -> void:
	menu._button(target, "", Vector2(0, menu._top - .328), Vector2(1.34, .30), enabled, "", true)
	var button: Dictionary = menu._buttons.back()
	button.caption_grown = true
	var node: MeshInstance3D = button.node
	node.material_override.set_shader_parameter("corner_radius", .036)
	var ink: Color = button.foreground if enabled else menu.MUTED
	var size := Vector2(.49, .276) if target == AS_VIEW else Vector2(.242, .242)
	Art.draw(menu, node, Art.VIEW if target == AS_VIEW else Art.ENTER, Vector2(-.405, 0), size, enabled)
	var x := -.125
	menu._left(I18n.t(title), Vector2(x, .045), 36, .60, ink, node).font = menu.ui_bold_font()
	_choice_hint(menu, target, node, hint, Vector2(x, -.032), .60, Color(ink, .92))
	if enabled:
		var circle: MeshInstance3D = menu._quad(Vector2.ONE * .095, Vector3(.554, 0, .005), ink, 12)
		circle.material_override.set_shader_parameter("corner_radius", .0475)
		node.add_child(circle)
		var arrow: MeshInstance3D = menu._icon("next", Vector3(.554, 0, .009), .064, menu.ACCENT, node)
		arrow.material_override.render_priority = 13

static func _secondary_choice(menu: Node, target: int, x: float, title: String, hint: String, art: String, enabled: bool) -> void:
	menu._button(target, "", Vector2(x, menu._top - .602), Vector2(.655, .194), enabled)
	var button: Dictionary = menu._buttons.back()
	button.caption_grown = true
	var node: MeshInstance3D = button.node
	node.material_override.set_shader_parameter("corner_radius", .028)
	Art.draw(menu, node, art, Vector2(-.226, 0), Vector2.ONE * .146, enabled)
	var ink: Color = button.foreground if enabled else menu.MUTED
	menu._left(I18n.t(title), Vector2(-.122, .028), 23, .37, ink, node).font = menu.ui_bold_font()
	var secondary: Color = menu.MUTED.lerp(ink, .25) if enabled else menu.MUTED
	_choice_hint(menu, target, node, hint, Vector2(-.122, -.031), .423, secondary)
	if enabled: menu._icon("next", Vector3(.278, .024, .008), .038, menu.MUTED, node)

static func draw_delete(menu: Node) -> void:
	menu._left(I18n.t("Remove from My items?"), Vector2(menu.LEFT, menu._top - 0.24), menu.TEXT_TITLE)
	menu._left(I18n.t("Every copy placed in a scene is removed too. Original files are kept."), Vector2(menu.LEFT, menu._top - 0.33), menu.TEXT_BODY, 1.30, menu.MUTED)
	menu._button(menu.BACK, I18n.t("Cancel"), Vector2(0.16, menu._bottom + 0.10), Vector2(0.30, 0.075))
	menu._danger(menu.CONFIRM, I18n.t("Remove"), Vector2(0.51, menu._bottom + 0.10), Vector2(0.30, 0.075), true)

## A press on this page; false when the target is not one of its own.
static func activate(menu: Node, target: int) -> bool:
	if menu.modal == "drawing_move" and target == menu.CONFIRM:
		menu.modal = ""
		menu.command.emit("drawing_move", menu.drawing_instance)
		if menu.visible: menu.refresh()
		return true
	if menu.modal == "drawing" and target in [DRAWING_MOVE, DRAWING_TAKE]:
		if menu._state.get("scene_locked", false): return true
		if target == DRAWING_TAKE:
			menu.modal = ""
			menu.command.emit("drawing_put_away", menu.drawing_instance)
		else: menu.modal = "drawing_move"
		menu.choices.reset()
		menu.refresh()
		return true
	if menu.modal == "decor_pose" and target == PLACE_POSE:
		menu.modal = ""
		menu.command.emit("decor_put", {"id": menu.pose_item, "pose": menu.place_pose})
		return true
	if target == AS_SCENE or target == AS_PROP or target == AS_VIEW:
		if menu.modal != "model_file" or not menu._buttons.any(func(b): return b.target == target and b.enabled): return true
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
	if target >= LOCATES and target < LOCATES + menu._cards.size():
		var id := str(menu._cards[target - LOCATES].id)
		for row in state(menu).get("drawings", []):
			if str(row.id) == id:
				menu.drawing_instance = row.instance
				menu.modal = "drawing"
				break
	elif target == ADD: menu.modal = "decor_add"
	elif target == ANIMATION and not state(menu).get("animations", []).is_empty():
		menu.decor_animation_instance = int(state(menu).get("selected_animation", 0))
		menu.modal = "decor_animation"
	elif target == TAKE: menu.command.emit("decor_take_back", "selected")
	elif target == TAKE_ALL: menu.command.emit("decor_take_back", "all")
	elif target >= VIEWS and target < VIEWS + menu._cards.size():
		menu.command.emit("decor_view", str(menu._cards[target - VIEWS].id))
		return true
	elif target >= ENTERS and target < ENTERS + menu._cards.size():
		if not menu._buttons.any(func(b): return b.target == target and b.enabled): return true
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
