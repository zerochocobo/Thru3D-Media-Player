extends RefCounted
const I18n := preload("res://scripts/i18n.gd")
const Logo := preload("res://scripts/main_logo.gd")
const Cast := preload("res://scripts/cast_panel.gd")
const Presentation := preload("res://scripts/library_presentation.gd")
const Banner := preload("res://shaders/modern_library_banner.gdshader")
const Landscape := preload("res://backgrounds/previews/belfast.jpg")
const FEATURE := 989591
const LABELS := ["Home", "Local", "SMB", "DLNA", "Cloud", "", "Servers", "Web", ""]
const RAIL_HEIGHT := 0.072
const RAIL_GAP := 0.025

static func header_y(menu: Node3D) -> float:
	var board: MeshInstance3D = menu._backdrop
	return board.position.y + board.mesh.size.y * 0.5 + RAIL_GAP + RAIL_HEIGHT * 0.5

## Keep all source targets, including regional restrictions, version and cast.
## The rail shares the main plane so it needs no additional composition slot.
static func navigation(menu: Node3D, items: Array, reminder: String, receiver: bool) -> void:
	var y := header_y(menu)
	var rail: MeshInstance3D = menu._quad(Vector2(1.46, RAIL_HEIGHT), Vector3(0.13, y, 0), menu.PANEL, 10)
	menu.add_child(rail)
	menu._decorations.append(rail)
	menu._block_rays(rail, rail.mesh.size)
	menu._style_face(rail, menu.Finish.SHELL)
	rail.material_override.set_shader_parameter("corner_radius", 0.036)
	menu._backdrop.material_override.set_shader_parameter("corner_radius", 0.054)
	var logo := Logo.new(0.142)
	logo.position = Vector3(-0.493, y, 0.004)
	logo.align_navigation(-0.545, -0.519)
	menu.add_child(logo)
	menu._decorations.append(logo)
	var x := -0.397
	var pitch := (1.235 - 0.084 * (int(receiver) + int(not reminder.is_empty()))) / items.size()
	for source in items:
		var id: int = menu.NAV_BASE + source
		var short_label: String = LABELS[source]
		var label: String = I18n.t(short_label) if not short_label.is_empty() else ""
		var icon: String = menu.NAV_ICONS[source] if label.is_empty() or menu.text_width(label, menu.TEXT_BODY) > pitch - 0.016 else ""
		menu._button(id, label if icon.is_empty() else "", Vector2(x + pitch * 0.5, y), Vector2(pitch - 0.006, 0.066), true, icon)
		menu._tab_face(source == menu.section)
		menu._buttons.back().node.material_override.set_shader_parameter("corner_radius", 0.033)
		if source == menu.Section.LOCAL and menu.section == menu.Section.RECENT and menu._experience_browse_mode() \
				and menu.experience_seen_version < menu.Experience.GUIDE_VERSION:
			var dot: MeshInstance3D = menu._quad(Vector2.ONE * 0.012, Vector3(pitch * 0.5 - 0.016, 0.019, 0.005), menu.ACCENT, 13)
			menu._buttons.back().node.add_child(dot)
		menu._tips[id] = I18n.t(menu.NAV[source]) + (" · Beta" if source == menu.Section.WEB else "")
		x += pitch
	if receiver:
		menu._glyph(Cast.TOGGLE, "cast", Vector2(x + 0.042, y), 0.066, true, Cast.receiver_tooltip(menu.cast_state))
		var enabled := bool(menu.cast_state.get("enabled", false))
		menu._tab_face(enabled)
		if enabled: menu._buttons.back().node.get_child(1).material_override.albedo_color = menu.ACCENT
		x += 0.084
	if not reminder.is_empty():
		menu._round(menu.WHATS_NEW, "info", Vector2(x + 0.042, y), 0.058, true, true, I18n.t("What's new in %s") % reminder)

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
	if not button.has("thumbnail_list"): return
	var preview: MeshInstance3D = button.thumbnail_area
	preview.mesh.size = Vector2(0.104, 0.0585)
	preview.position.x += 0.005
	button.thumbnail_placeholder.position.x = preview.position.x

## Recent rows can have their privacy fields stripped. Use bundled artwork only.
static func cover(menu: Node3D, y: float, height: float, art: Texture2D = null) -> void:
	var surface := _artwork(menu, Vector2(1.29, height), art if art else Landscape, 1 if art else 0)
	surface.position = Vector3(0.135, y, 0.002)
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
	var size := Vector2(0.634, 0.295)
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
	caption.position = Vector3(-0.278, -0.091, 0.005)
	caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	caption.modulate = ink
	caption.font = menu.ui_bold_font()
	menu.set_label_size(caption, menu.TEXT_TITLE)
	caption.render_priority = 14
	var arrow: MeshInstance3D = menu._icon("next", Vector3(0.27, -0.091, 0.005), 0.032, ink, button.node)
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
	var heading: Label3D = menu._label("", Vector3(-0.451, 0.297, 0.005), menu.TEXT_PAGE_TITLE)
	heading.font = menu.ui_bold_font()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	heading.render_priority = 13
	var width := 0.305
	for title in ["Continue watching", "Browse files"]:
		width = maxf(width, menu.text_width(I18n.t(title), menu.TEXT_BODY) + 0.124)
	var banner := feature_button(menu, FEATURE, "", "folder", Vector2(-0.451 + width * 0.5, 0.198), width)
	banner.heading = heading
	banner.elapsed = menu._label("", Vector3(-0.451 + width + 0.09, 0.198, 0.005), menu.TEXT_BODY)
	banner.elapsed.render_priority = 15
	update_feature(menu, banner, row)
	return banner

static func update_feature(menu: Node3D, banner: Dictionary, row: Dictionary) -> void:
	var resume := not row.is_empty()
	banner.heading.text = menu._fit_title(str(row.get("title", I18n.t("Library"))), "", 0.60, menu.TEXT_PAGE_TITLE)
	banner.caption.text = I18n.t("Continue watching" if resume else "Browse files")
	banner.icon.material_override.albedo_texture = menu.Icons.texture("play" if resume else "folder")
	banner.elapsed.text = Presentation.time(int(row.get("position_ms", 0))) if resume else ""
