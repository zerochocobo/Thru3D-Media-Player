extends RefCounted
const I18n := preload("res://scripts/i18n.gd")
const Presentation := preload("res://scripts/library_presentation.gd")
const Banner := preload("res://shaders/modern_library_banner.gdshader")
const Landscape := preload("res://backgrounds/previews/belfast.jpg")
const FEATURE := 989591

## The panel of the ordinary pages keeps a margin above its header, where the source rail comes
## down, and below its last row. Everything on it lines up with the media cards' edges.
const BOARD_TOP := 0.57
const BOARD_BOTTOM := -0.59
const FOOTER_Y := -0.675
const LEFT := -0.51
const RIGHT := 0.78
## Sources, folders and settings use a 16:9 board, the shape of PICO's own windows, about the same
## middle. Forms, which would only grow gaps, keep the ordinary one.
const WIDE := 0.33
## From the edge of the content to the edge of the board, both sides together.
const MARGINS := 0.17
const TRAY_PAD := 0.005

static func title(menu: Node3D, text: String, x: float, y: float = 0.46) -> void:
	var heading: Label3D = menu._label(text, Vector3(x, y, 0.004), menu.TEXT_PAGE_TITLE)
	heading.font = menu.ui_bold_font()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT

static func move(button: Dictionary, centre: Vector2) -> void:
	button.node.position.x = centre.x; button.node.position.y = centre.y
	button.rect.position = centre - button.rect.size * 0.5

## Neighbouring tools or filters in one capsule. Only the chosen one has a fill of its own.
static func tray(menu: Node3D, buttons: Array) -> void:
	var span: Rect2 = buttons[0].rect
	for button in buttons: span = span.merge(button.rect)
	menu._tray(span.grow(TRAY_PAD), 11)
	for button in buttons:
		raise(button.node, 12)
		button.node.material_override.set_shader_parameter("corner_radius", button.rect.size.y * 0.5)
		if button.base_color == menu.TILE: menu._quiet_face(button)

## Pages of one place. The current one is the filled capsule in heavier ink.
static func tabs(menu: Node3D, buttons: Array, framed: bool) -> void:
	for button in buttons:
		var current: bool = button.base_color != menu.TILE and button.base_color.a > 0.0
		button.base_color = menu.SELECTED if current else Color(menu.TILE, 0.0)
		button.foreground = menu.UiTheme.color("text")
		menu._style_face(button.node, menu.Finish.CURRENT_TAB if current else menu.Finish.BUTTON)
		button.node.material_override.set_shader_parameter("surface_color", button.base_color)
		button.node.material_override.set_shader_parameter("corner_radius", button.rect.size.y * 0.5)
		var caption: Label3D = button.node.get_child(0)
		if button.enabled: caption.modulate = button.foreground
		if current: caption.font = menu.ui_bold_font()
	if framed: tray(menu, buttons)

static func raise(node: Node, priority: int) -> void:
	if node is GeometryInstance3D and node.material_override: node.material_override.render_priority = priority
	if node is Label3D: node.render_priority = priority
	for child in node.get_children(): raise(child, priority + 1)

## A lone action: a capsule, its icon in front of the words rather than over them.
static func action(menu: Node3D, button: Dictionary, captions: Array) -> void:
	var node: MeshInstance3D = button.node
	var size: Vector2 = button.rect.size
	node.material_override.set_shader_parameter("corner_radius", size.y * 0.5)
	var caption: Label3D = node.get_child(0)
	if caption.text in ["‹", "›"]:
		# The same arrows as every other button that has one.
		var ink: Color = button.foreground if button.enabled else menu.MUTED
		menu._icon("previous" if caption.text == "‹" else "next", Vector3(0, 0, 0.004), 0.034, ink, node)
		caption.text = ""
	elif node.get_child_count() > 1 and not caption.text.is_empty():
		button["caption_grown"] = true
		var wide: float = menu.text_width(caption.text, menu.TEXT_BODY)
		for text in captions: wide = maxf(wide, menu.text_width(I18n.t(text), menu.TEXT_BODY))
		var glyph: MeshInstance3D = node.get_child(1)
		glyph.mesh.size = Vector2.ONE * 0.032
		glyph.position = Vector3(maxf(-wide * 0.5 - 0.012, -size.x * 0.5 + 0.030), 0, 0.004)
		caption.position = Vector3(0.018, 0, 0.004)

static func empty(menu: Node3D, text: String = "No items", icon: String = "folder", ink: Color = Color.TRANSPARENT) -> Label3D:
	var mark: Label3D = menu._label(I18n.t(text), Vector3((LEFT + RIGHT) * 0.5, -0.05, 0.004), menu.TEXT_BODY, menu._list)
	mark.set_meta("empty_list", true)
	menu._icon(icon, Vector3(0, 0.075, 0), 0.10, ink if ink.a > 0.0 else Color(menu.MUTED, 0.55), mark)
	return mark

## Everything in [from] keeps its place in it as it grows to the edges the media cards have.
static func stretch(button: Dictionary, from: Rect2) -> void:
	var ratio := (RIGHT - LEFT) / from.size.x
	var centre: Vector2 = button.rect.get_center()
	var grown: float = button.rect.size.x * (ratio - 1.0)
	button.rect.size.x += grown
	move(button, Vector2(LEFT + (centre.x - from.position.x) * ratio, centre.y))
	button.node.mesh.size.x = button.rect.size.x
	button.node.material_override.set_shader_parameter("surface_size", button.node.mesh.size)
	var words: Array = button.node.get_children()
	if words.any(func(node): return node is Label3D and node.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT):
		for node in words: node.position.x -= grown * 0.5

## A form's rows of fields and keys run from edge to edge. What stands alone in the middle keeps the
## middle, and the keys that end the form its right end, across from the other way to type.
static func form(buttons: Array, labels: Array, keyboard: int = -1, columns: bool = false) -> void:
	var middle := (LEFT + RIGHT) * 0.5
	var lines := {}
	for button in buttons:
		var line := 0 if columns else roundi(button.rect.get_center().y * 200.0)
		if not lines.has(line): lines[line] = []
		lines[line].append(button)
	for line: Array in lines.values():
		var ends := false
		for button in line.filter(func(entry): return entry.target == keyboard):
			move(button, Vector2(LEFT + button.rect.size.x * 0.5, button.rect.get_center().y))
			line.erase(button); ends = true
		if line.is_empty(): continue
		var span: Rect2 = line[0].rect
		for button in line: span = span.merge(button.rect)
		if span.size.x > 0.9 and not ends:
			for button in line: stretch(button, span)
			continue
		var aside := RIGHT - span.end.x if ends or absf(span.get_center().x - middle) > 0.06 else middle - span.get_center().x
		for button in line: move(button, button.rect.get_center() + Vector2(aside, 0))
	for label: Label3D in labels:
		if label.horizontal_alignment == HORIZONTAL_ALIGNMENT_CENTER and absf(label.position.x - middle) < 0.06: label.position.x = middle

## A list row reaches the edges the media cards have. What is on it, and the keys laid over it, keep
## their distance from the end they stand at.
static func fill_rows(buttons: Array, middle: float, width: float) -> void:
	var out := (width - (RIGHT - LEFT)) * 0.5
	var rows := buttons.filter(func(button): return button.node is MeshInstance3D and (is_equal_approx(button.rect.size.x, 1.24) \
		or out > 0.0 and is_equal_approx(button.rect.size.x, 1.13)))
	if rows.is_empty(): return
	for button in buttons:
		if button in rows:
			button.rect = button.rect.grow_individual((width - 1.24) * 0.5, 0, (width - 1.24) * 0.5, 0)
			button.node.mesh.size.x = button.rect.size.x
			button.node.material_override.set_shader_parameter("surface_size", button.node.mesh.size)
			button.node.material_override.set_shader_parameter("corner_radius", 0.022)
			for part in button.node.get_children(): part.position.x += out if part.position.x > 0.0 else -out
		else:
			var centre: Vector2 = button.rect.get_center()
			var aside := out if centre.x > middle else -out
			button.rect.position.x += aside
			if button.node.get_parent().get_parent() is MeshInstance3D: continue
			button.node.position.x += aside

## Settings rows of one group read as a single card: a seam of panel between them, and round corners
## only where the group starts and ends.
const ROW_SEAM := 0.004
static func card_row(button: Dictionary, top: bool, bottom: bool) -> void:
	var surface: ShaderMaterial = button.node.material_override
	surface.set_shader_parameter("corner_radius", 0.028)
	surface.set_shader_parameter("round_top", top)
	surface.set_shader_parameter("round_bottom", bottom)

## Keep thumbnail bindings, selection badges, progress, and row reuse on their
## original nodes. The frame and the hit rectangle share one measured size.
static func media_card(menu: Node3D, button: Dictionary) -> void:
	var node: MeshInstance3D = button.node
	var has_cover := button.has("thumbnail_area")
	if button.base_color.a == 0:
		button.base_color = Color(menu.TILE, 0.27 if has_cover else 0.54)
		node.material_override.set_shader_parameter("surface_color", button.base_color)
	node.material_override.set_shader_parameter("corner_radius", 0.026)
	if has_cover:
		var frame: MeshInstance3D = button.thumbnail_area
		var size := Vector2(button.rect.size.x - 0.012, 0.165)
		frame.mesh.size = size
		frame.material_override.set_shader_parameter("surface_size", size)
	else:
		var label: Label3D = node.get_child(0)
		label.font = menu.ui_bold_font()

static func media_line(button: Dictionary) -> void:
	# A name with nothing under it stands in the middle of its row.
	var words: Array = button.node.get_children().filter(func(node): return node is Label3D)
	if words.size() == 2 and words[1].text.is_empty(): words[0].position.y = 0.0
	if not button.has("thumbnail_list"): return
	var preview: MeshInstance3D = button.thumbnail_area
	preview.mesh.size = Vector2(0.104, 0.0585)
	preview.position.x += 0.005
	button.thumbnail_placeholder.position.x = preview.position.x

## Recent rows can have their privacy fields stripped. Use bundled artwork only.
static func cover(menu: Node3D, y: float, height: float, art: Texture2D = null) -> void:
	var surface := _artwork(menu, Vector2(menu._cover_span().y, height), art if art else Landscape, 1 if art else 0)
	surface.position = Vector3(menu._cover_span().x + menu._cover_span().y * 0.5, y, 0.002)
	menu.add_child(surface)
	menu._decorations.append(surface)

static func _artwork(menu: Node3D, size: Vector2, picture: Texture2D, style: int) -> MeshInstance3D:
	var surface := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = size
	surface.mesh = mesh
	surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = Banner
	material.render_priority = 12 if style == 2 else 11
	material.set_shader_parameter("panorama", picture)
	material.set_shader_parameter("artwork", style)
	material.set_shader_parameter("panel", menu.UiTheme.color("hud_outline") if style else menu.TILE)
	material.set_shader_parameter("surface_size", size)
	surface.material_override = material
	return surface

static func picture_action(menu: Node3D, target: int, title: String, picture: Texture2D, center: Vector2, enabled := true) -> Dictionary:
	var size := Vector2((menu._cover_span().y - 0.022) * 0.5, 0.295)
	menu._button(target, title, center, size, enabled)
	var button: Dictionary = menu._buttons.back()
	button.caption_grown = true
	button.base_color = Color(menu.TILE, 0)
	button.foreground = menu.UiTheme.color("hud_text")
	var frame := _artwork(menu, size - Vector2.ONE * 0.012, picture, 2)
	frame.position.z = 0.002
	button.node.add_child(frame)
	button.picture = frame
	var ink: Color = button.foreground if enabled else menu.MUTED
	var caption: Label3D = button.node.get_child(0)
	caption.position = Vector3(-size.x * 0.5 + 0.039, -0.091, 0.005)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	caption.modulate = ink
	caption.font = menu.ui_bold_font()
	menu.set_label_size(caption, menu.TEXT_TITLE)
	caption.render_priority = 14
	var arrow: MeshInstance3D = menu._icon("next", Vector3(size.x * 0.5 - 0.047, -0.091, 0.005), 0.032, ink, button.node)
	arrow.material_override.render_priority = 14
	return button

static func feature_button(menu: Node3D, target: int, caption: String, glyph: String, center: Vector2, width: float) -> Dictionary:
	menu._button(target, caption, center, Vector2(width, 0.073), true, "", true)
	menu._buttons.back().caption_grown = true
	var button: MeshInstance3D = menu._buttons.back().node
	button.position.z = 0.005
	button.material_override.render_priority = 13
	button.material_override.set_shader_parameter("corner_radius", 0.036)
	button.get_child(0).position.x = 0.021
	button.get_child(0).render_priority = 15
	var icon: MeshInstance3D = menu._icon(glyph, Vector3(-width * 0.5 + 0.046, 0, 0.004),
		0.032, menu.UiTheme.color("primary_ink"), button)
	icon.material_override.render_priority = 15
	return {"caption":button.get_child(0), "icon":icon}

## The shortcut opens a row through the same selection and playback policy as its tile.
static func feature(menu: Node3D, row: Dictionary) -> Dictionary:
	cover(menu, 0.2475, 0.265)
	var left: float = menu._cover_span().x + 0.059
	var heading: Label3D = menu._label("", Vector3(left, 0.297, 0.005), menu.TEXT_PAGE_TITLE)
	heading.font = menu.ui_bold_font()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	heading.render_priority = 13
	var width := 0.305
	for title in ["Continue watching", "Browse files"]:
		width = maxf(width, menu.text_width(I18n.t(title), menu.TEXT_BODY) + 0.124)
	var banner := feature_button(menu, FEATURE, "", "folder", Vector2(left + width * 0.5, 0.198), width)
	banner.heading = heading
	banner.elapsed = menu._label("", Vector3(left + width + 0.09, 0.198, 0.005), menu.TEXT_BODY)
	banner.elapsed.render_priority = 15
	update_feature(menu, banner, row)
	return banner

static func update_feature(menu: Node3D, banner: Dictionary, row: Dictionary) -> void:
	var resume := not row.is_empty()
	banner.heading.text = menu._fit_title(str(row.get("title", I18n.t("Library"))), "", 0.60, menu.TEXT_PAGE_TITLE)
	banner.caption.text = I18n.t("Continue watching" if resume else "Browse files")
	banner.icon.material_override.albedo_texture = menu.Icons.texture("play" if resume else "folder")
	banner.elapsed.text = Presentation.time(int(row.get("position_ms", 0))) if resume else ""
