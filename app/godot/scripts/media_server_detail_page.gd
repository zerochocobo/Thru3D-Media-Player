extends "res://scripts/media_server_home.gd"
## Media server detail page (2026-12-03): the film's poster, title, facts, synopsis and actions on
## top, then rows of parts, chapters, performers and images, and the tags, on one page that scrolls
## up and down a section at a time like the home page. Replaces the two-sections-at-a-time page with
## up/down buttons, whose headings drifted away from their rows and whose every row had arrows
## (user feedback 2026-12-03: "各种错位，各种箭头太多了").
const DETAIL_ARROWS := 38000 # + row * 2 (+1 next)
const HEADER_HEIGHT := 0.40
const POSTER := Vector2(0.26, 0.39)
const CHIP_HEIGHT := 0.052
const CHIP_LIMIT := 24
const PLACE_SIZE := 19 # the show and episode above an episode's title

var row_starts := {}

## Right of the poster.
func text_left() -> float: return edge_left() + POSTER.x + 0.045

func _init(owner: RefCounted) -> void:
	super(owner); top_edge = 0.555

func state() -> Dictionary: return {"detail_scroll": scroll_target, "row_starts": row_starts.duplicate()}
func restore(value: Dictionary) -> void:
	scroll_target = float(value.get("detail_scroll", 0.0)); scroll = scroll_target
	row_starts = value.get("row_starts", {}).duplicate()
func reset() -> void:
	browser.episodes.group = {}
	scroll = 0.0; scroll_target = 0.0; row_starts.clear(); capture.clear(); hovered_strip = ""

func pointed() -> String: return gallery.detail_strip
func _point(name: String) -> void: gallery.detail_strip = name
func slides() -> Array: return []
func _remember_start(name: String, start: int) -> void: row_starts[name] = start

func priority_nodes() -> Array:
	var nodes: Array = [browser.display_node(browser.detail, "poster")]
	nodes.append_array(browser.backdrop.nodes())
	for name in strips:
		var strip: Dictionary = strips[name]
		for card in strip.cards:
			if card.index >= int(strip.target) - 1 and card.index < int(strip.target) + int(strip.visible) + 2 and not card.picture.is_empty(): nodes.append(card.picture)
	return nodes

func draw() -> void:
	var menu: Node = browser.menu
	browser.backdrop.draw()
	sections.clear(); strips.clear(); hero = {}; _thumb = null; arrow_buttons.clear()
	column = Node3D.new(); menu.add_child(column); menu._decorations.append(column)
	var top := _draw_header(0.0)
	top = browser.episodes.draw(self, top)
	var rows: Array = []
	if gallery.parts().size() > 1:
		rows.append(["parts", I18n.t("Parts"), "wide", gallery.parts(), gallery.PART, {
			"picture": func(part, _i): return gallery.part_picture(part),
			"caption": func(part, i): return str(part.get("part_label", "#%d" % (i + 1))),
			"selected": gallery.selected_part}])
	if not gallery.chapters().is_empty():
		rows.append(["chapters", I18n.t("Chapters"), "wide", gallery.chapters(), gallery.CHAPTER, {
			"picture": func(chapter, _i): return gallery.chapter_picture(chapter),
			"caption": func(chapter, _i):
				var name := str(chapter.get("title", "")).strip_edges()
				return browser._time(int(chapter.position_ms)) + ("  " + name if not name.is_empty() else ""),
			"eye": gallery.chapter_eye()}])
	if not gallery.images().is_empty():
		rows.append(["images", I18n.t("Images"), "wide", gallery.images(), gallery.PHOTO, {
			"picture": func(image, _i): return {"cover_image": image.merged({"max_width": 512}, true)},
			"caption": func(_image, i): return "%d / %d" % [i + 1, gallery.images().size()]}])
	if not gallery.actors().is_empty():
		rows.append(["actors", I18n.t("Performers"), "portrait", gallery.actors(), gallery.ACTOR, {
			"picture": func(actor, _i): return actor,
			"caption": func(actor, _i): return str(actor.get("name", "")),
			"monogram": func(actor, _i): return "" if actor.has("cover_image") or actor.get("has_cover", false) else str(actor.get("name", "")).strip_edges().left(1).to_upper()}])
	for k in rows.size():
		var row: Array = rows[k]
		top = _draw_row(row[0], row[1], row[2], row[3], row[4], top, int(row_starts.get(row[0], 0)), [DETAIL_ARROWS + k * 2, DETAIL_ARROWS + k * 2 + 1], -1, row[5])
	if not gallery.tags().is_empty(): top = _draw_tags(top)
	_draw_scrollbar(top)
	scroll_target = clampf(scroll_target, 0.0, max_scroll()); scroll = scroll_target
	_place_column(false)
	for name in strips: _place_strip(name, false)

func _line_height(size: int) -> float:
	var menu: Node = browser.menu
	return menu.ui_font().get_height(size * menu.TEXT_RASTER_SCALE) * menu.TEXT_PIXEL_SIZE

func _text(node: Node3D, text: String, position: Vector2, size: int) -> Label3D:
	var label: Label3D = browser.menu._label(text, Vector3(position.x, position.y, 0.007), size, node)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	return label

## Poster on the left; title, facts, version, synopsis and the actions beside it, top-aligned.
func _draw_header(top: float) -> float:
	var menu: Node = browser.menu; var detail: Dictionary = browser.detail
	var node := _section("header", top, HEADER_HEIGHT + SECTION_GAP)
	var poster: MeshInstance3D = menu._quad(POSTER, Vector3(edge_left() + POSTER.x / 2, -POSTER.y / 2, 0.005), menu.TILE, 12)
	node.add_child(poster)
	var poster_node: Dictionary = browser.display_node(detail, "poster")
	var texture: Texture2D = browser.image_texture(poster_node)
	if texture:
		var material = menu._material(Color.WHITE, 12); material.albedo_texture = texture
		poster.material_override = material; browser._fit_picture(poster, texture, POSTER)
		poster.position.y = -poster.mesh.size.y / 2
		gallery.bind_poster(poster_node, poster, texture)
	else: menu._icon("image", Vector3(edge_left() + POSTER.x / 2, -POSTER.y / 2, 0.008), 0.08, menu.MUTED, node)
	var width := edge_right() - text_left()
	var y := 0.0
	var place := EpisodeLabel.place(detail, menu._fit_title.bind(width, PLACE_SIZE))
	if not place.is_empty():
		_text(node, place, Vector2(text_left(), y), PLACE_SIZE)
		y -= _line_height(PLACE_SIZE) + 0.006
	# Bold runs wider than the regular font the wrap measures with.
	var title_lines: Array[String] = browser.wrapped_lines(EpisodeLabel.own_title(detail), width * 0.9, gallery.DETAIL_TITLE_SIZE)
	if title_lines.size() > 2: title_lines = title_lines.slice(0, 2); title_lines[1] = menu._fit_title(title_lines[1] + "…", "", width, gallery.DETAIL_TITLE_SIZE)
	var title := _text(node, "\n".join(title_lines), Vector2(text_left(), y), gallery.DETAIL_TITLE_SIZE); title.font = menu.ui_bold_font()
	y -= _line_height(gallery.DETAIL_TITLE_SIZE) * title_lines.size() + 0.012
	var playback: Dictionary = gallery.playback_node(); var meta: Array[String] = []
	if int(detail.get("year", 0)) > 0: meta.append(str(int(detail.year)))
	if int(playback.get("duration_ms", 0)) > 0: meta.append(_duration(int(playback.duration_ms)))
	if int(detail.get("rating", 0)) > 0: meta.append("★ %.1f" % (float(detail.rating) / 10.0))
	var pixels_wide := int(playback.get("width", 0)); var pixels_high := int(playback.get("height", 0))
	if pixels_wide > 0 and pixels_high > 0:
		var resolution := "8K" if pixels_wide >= 7680 else ("6K" if pixels_wide >= 6000 else ("4K" if pixels_wide >= 3840 else ""))
		meta.append((resolution + " · " if not resolution.is_empty() else "") + "%d × %d" % [pixels_wide, pixels_high])
	if not meta.is_empty():
		_text(node, " · ".join(meta), Vector2(text_left(), y), 16).modulate = menu.MUTED
		y -= _line_height(16) + 0.014
	if gallery.versions().size() > 1:
		var version_label := I18n.t("Version") + ": " + str(playback.get("version_name", ""))
		menu._button(browser.ACTION + 59, menu._fit_title(version_label, "", 0.46, 17) + " ▾", Vector2(text_left() + 0.25, y - 0.028), Vector2(0.50, 0.056), not browser.busy, "", false, node)
		menu._tips[browser.ACTION + 59] = version_label + "\n" + str(playback.get("basename", ""))
		menu._buttons.back().node.get_child(0).horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		y -= 0.07
	# The synopsis fills what the actions leave; "More" opens the whole text.
	var actions_y := -POSTER.y + 0.0375
	var room := y - (actions_y + 0.0375 + 0.02)
	var line_count := clampi(int(room / _line_height(18)), 0, 4)
	var lines: Array[String] = browser.wrapped_lines(str(detail.get("description", "")), width - 0.02, 18)
	if line_count > 0 and not lines.is_empty():
		var shown: Array[String] = lines.slice(0, line_count)
		if lines.size() > line_count: shown[-1] = menu._fit_title(shown[-1] + "…", "", width - 0.18, 18)
		_text(node, "\n".join(shown), Vector2(text_left(), y), 18)
		if lines.size() > line_count:
			menu._button(browser.ACTION + 56, I18n.t("More"), Vector2(edge_right() - 0.07, y - _line_height(18) * (line_count - 0.5)), Vector2(0.14, 0.05), true, "", false, node)
			menu._style_action(menu._buttons.back())
	var play_label := I18n.t("Continue watching" if int(playback.get("position_ms", 0)) > 0 else "Play / resume")
	if gallery.parts().size() > 1: play_label += " · " + str(playback.get("part_label", ""))
	var x := text_left()
	menu._button(browser.ACTION + 30, play_label, Vector2(x + 0.17, actions_y), Vector2(0.34, 0.075), not browser.busy, "play", false, node)
	menu._style_action(menu._buttons.back())
	# The plate becomes one hollow outline over the artwork, as before; no extra surface or capture.
	var play_button: Dictionary = menu._buttons.back()
	play_button.node.material_override.shader = gallery.BUTTON_OUTLINE
	play_button.node.material_override.render_priority = 12
	play_button.base_color = UiTheme.color("outline")
	play_button.node.material_override.set_shader_parameter("surface_color", play_button.base_color)
	if play_button.node.has_meta("menu_original_shader"): play_button.node.remove_meta("menu_original_shader")
	menu._apply_overlay_node(play_button.node)
	x += 0.36
	var favorite: bool = browser._is_favorite(detail)
	menu._button(browser.ACTION + 31, "", Vector2(x + 0.0375, actions_y), Vector2(0.075, 0.075), not browser.busy, "heart_filled" if favorite else "heart", false, node)
	menu._style_action(menu._buttons.back())
	menu._tips[browser.ACTION + 31] = I18n.t("Favorited" if favorite else "Favorite")
	if favorite:
		var favorite_button: Dictionary = menu._buttons.back()
		favorite_button.node.get_child(1).material_override.albedo_color = gallery.FAVORITE_COLOR
		var caption: Label3D = menu._label(I18n.t("Favorited"), Vector3(0, -0.05, 0.004), 16, favorite_button.node)
		caption.modulate = UiTheme.color("text")
	x += 0.09
	menu._button(browser.ACTION + 38, "", Vector2(x + 0.0375, actions_y), Vector2(0.075, 0.075), true, "info", false, node)
	menu._style_action(menu._buttons.back())
	menu._tips[browser.ACTION + 38] = I18n.t("Info")
	x += 0.09
	if browser.has_detail_actions():
		menu._button(browser.DETAIL_MORE, "", Vector2(x + 0.0375, actions_y), Vector2(0.075, 0.075), not browser.busy, "more", false, node)
		menu._style_action(menu._buttons.back())
		menu._tips[browser.DETAIL_MORE] = I18n.t("More options")
	return top + HEADER_HEIGHT + SECTION_GAP

## Tags and genres as chips that wrap, at most three lines.
func _draw_tags(top: float) -> float:
	var menu: Node = browser.menu
	var values: Array = gallery.tags().slice(0, CHIP_LIMIT)
	var x := edge_left(); var line := 0
	var places: Array = []
	for i in values.size():
		var name := str(values[i].item.name)
		var chip_width := clampf(menu.text_width(name, 17) + 0.05, 0.10, 0.40)
		if x + chip_width > edge_right() + 0.001 and x > edge_left():
			line += 1; x = edge_left()
		if line >= 3: break
		places.append([i, name, x, chip_width, line]); x += chip_width + 0.014
	var height := HEADER + (line + 1) * (CHIP_HEIGHT + 0.014) + SECTION_GAP
	var node := _section("tags", top, height)
	var heading: Label3D = menu._label(I18n.t("Tags"), Vector3(edge_left(), -0.026, 0.007), HEADING_SIZE, node)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; heading.font = menu.ui_bold_font()
	for place in places:
		var row: int = place[4]
		menu._button(gallery.TAG + int(place[0]), menu._fit_title(place[1], "", float(place[3]) - 0.03, 17), Vector2(float(place[2]) + float(place[3]) / 2, -HEADER - CHIP_HEIGHT / 2 - row * (CHIP_HEIGHT + 0.014)), Vector2(place[3], CHIP_HEIGHT), true, "", false, node)
		menu._tips[gallery.TAG + int(place[0])] = place[1]
	return top + height

func action(target: int) -> bool:
	if browser.episodes.action(target): return true
	for name in strips:
		var index: int = strips[name].arrows.find(target)
		if index >= 0:
			_point(name); glide(name, int(strips[name].target) + (1 if index == 1 else -1)); return true
	return false

## Parts glide two at a time are now cards in a row; choosing one redraws the page for its chapters.
func stick_horizontal(x: float) -> void:
	if not capture.is_empty() or not is_finite(x) or absf(x) < 0.55 or Time.get_ticks_msec() < stick_at: return
	stick_at = Time.get_ticks_msec() + 220
	var name := pointed()
	if not strips.has(name):
		for candidate in strips:
			if strip_limit(candidate) > 0: name = candidate; break
	if strips.has(name): glide(name, int(strips[name].target) + (1 if x > 0 else -1))
