extends RefCounted
## Media server home (2026-12-02, phase 2 of docs/design/MEDIA_SERVER_HOME_AND_SCROLL_CN.md): a
## featured banner over the newest films, then rows of libraries, recently opened items and each
## library's newest additions, the way the official Emby apps lay out their home. The page scrolls
## up and down a section at a time and each row sideways. Emby keeps the full row geometry,
## but only cards in and near the viewport need buttons, labels and artwork.
const I18n := preload("res://scripts/i18n.gd")
const EpisodeLabel := preload("res://scripts/episode_label.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const TOP := 0.425
const BOTTOM := -0.665
const GAP := 0.02
const HEADER := 0.058
const SECTION_GAP := 0.03
const TITLE_BAND := 0.052
const HEADING_SIZE := 24 # Row headings, a step above the 17–18 card captions.
const HERO_SLIDES := 8
const HERO_ROTATE_MS := 8000
## Banner drag (2026-12-03): the backdrop follows the ray one to one with the neighbour sliding in
## beside it; a release (carried on by its fling) past this part of the width glides on to it.
const HERO_RELEASE := 0.12
const ROW_LIMIT := 40
## Card picture sizes; the row shows [visible] cards across the content width.
const KINDS := {
	"library": {"visible": 5, "wide": 7, "image": Vector2(0.256, 0.152)}, # 0.20 m tall: image cards lift on hover
	"wide": {"visible": 4, "wide": 6, "image": Vector2(0.325, 0.183)},
	"poster": {"visible": 7, "wide": 10, "image": Vector2(0.177, 0.266)},
	"portrait": {"visible": 8, "wide": 12, "image": Vector2(0.1525, 0.21)},
	"words": {"visible": 4, "wide": 6, "image": Vector2(0.325, 0.0)}, # no picture to show: the caption band alone
}
## Rows show their arrows only while the ray is on them (2026-12-03: "too many arrows").
const ARROW_MARGIN := 0.09
## How far a sliding card may hang over the row's edge. Nothing clips a card, so one further out
## would show past the panel and be cut off where the menu layer ends.
const EDGE_SLACK := 0.03
const LATEST := 30000 # + section * 100 + card
const BOOK_STAR := 970000 # offset from the card's own target
const STRIP_ARROWS := 36000 # + section * 2 (+1 next)
const LATEST_ALL := 36500 # + section
const HERO_OPEN := 37000
const HERO_PLAY := 37001
const HERO_PREVIOUS := 37002
const HERO_NEXT := 37003

var _owner: WeakRef
var gallery: RefCounted:
	get: return _owner.get_ref()
var browser: RefCounted:
	get: return gallery.browser
var sections: Array = [] # {name, node, top (from top_edge, metres down), height, strip}
var strips := {} # name -> {node, offset, target, count, cards, pitch, visible, section, arrows}
var column: Node3D
var scroll := 0.0
var scroll_target := 0.0
var hero := {}
var hero_index := 0
var latest_starts := {}
var capture := {}
var stick_at := 0
var hovered_strip := ""
var arrow_buttons := {} # row name -> its two arrow buttons
## The top of the content window; the detail page has no tab bar and starts higher.
var top_edge := TOP
var _thumb: MeshInstance3D
var _track_height := 0.0
var _tick_ms := 0
var _preload_dirty := false
var _vertical_direction := 1
var _previous_scroll := 0.0
static var _shade: GradientTexture2D

func _init(owner: RefCounted) -> void: _owner = weakref(owner)

## The rows run from edge to edge of the board, which a layout may make wider.
func edge_left() -> float: return -0.50 - browser.menu._media_reach()
func span() -> float: return 1.36 + browser.menu._media_reach() * 2.0
func edge_right() -> float: return edge_left() + span()
func hero_height() -> float: return 0.40 if browser.menu._media_reach() == 0.0 else 0.47

## For the Debug device probe: where the banner picture stands.
func debug_state() -> Dictionary:
	var result := {"sections": sections.map(func(section): return section.name), "scroll": scroll_target, "max_scroll": max_scroll(), "slides": slides().size()}
	if not hero.is_empty():
		var node := _backdrop(hero.slides[hero_index])
		var req: Dictionary = browser._image_request(node)
		var key: String = browser._request_image_key(req)
		result.hero = {"key": key, "covers": browser.covers.has(key), "textures": browser.textures.has(key), "failed": browser.failed_covers.has(key),
			"waiting": browser._waiting.has(key), "decoding": browser._decoding.has(key), "queued": browser._cover_queue.has(key),
			"pending": browser.pending.values().any(func(value): return value.action == "cover" and browser._request_image_key(value) == key),
			"textured": is_instance_valid(hero.picture) and hero.picture.material_override is BaseMaterial3D and hero.picture.material_override.albedo_texture != null,
			"image_type": req.get("image_type", "")}
	return result

func state() -> Dictionary: return {"home_scroll": scroll_target, "latest_starts": latest_starts.duplicate(), "hero_index": hero_index}
func restore(value: Dictionary) -> void:
	scroll_target = float(value.get("home_scroll", 0.0)); scroll = scroll_target
	latest_starts = value.get("latest_starts", {}).duplicate(); hero_index = int(value.get("hero_index", 0))
func reset() -> void:
	scroll = 0.0; scroll_target = 0.0; latest_starts.clear(); hero_index = 0; capture.clear()

func libraries() -> Array:
	if browser.shelf.active() and gallery.libraries().size() == 1: return []
	return gallery.libraries()
func recent() -> Array: return gallery.recent()
func latest() -> Array:
	return browser.home_data.get("latest", []).filter(func(section): return section is Dictionary and not section.get("items", []).is_empty())

## The library whose newest items hold [item]; "" when none does.
func _library_of(item: Dictionary) -> String:
	for section in latest():
		if section.items.any(func(other): return other.get("id") == item.get("id")): return str(section.get("library", {}).get("id", ""))
	return ""

## Newest items with a backdrop, alternating between libraries, for the banner.
func slides() -> Array:
	var result: Array = []
	var lists: Array = latest().map(func(section): return section.items.filter(func(item): return item.get("image_variants", {}).has("Backdrop")))
	var depth := 0
	while result.size() < HERO_SLIDES:
		var added := false
		for items in lists:
			if depth < items.size() and result.size() < HERO_SLIDES: result.append(items[depth]); added = true
		if not added: break
		depth += 1
	return result

## The banner picture: the backdrop, or the wide thumbnail and then the poster when it fails. 1024
## wide is the most the native image request accepts (EmbyClient.image).
func _backdrop(item: Dictionary) -> Dictionary:
	var variants: Dictionary = item.get("image_variants", {})
	var fallback := {}
	for type in ["Backdrop", "Thumb", "Primary"]:
		if not variants.has(type): continue
		var node := {"id": item.get("id", ""), "has_cover": true, "cover_image": variants[type].merged({"max_width": 1024 if type != "Primary" else 512}, true)}
		if fallback.is_empty(): fallback = node
		if not browser.failed_covers.has(browser._request_image_key(browser._image_request(node))): return node
	return fallback

## Pictures the page shows now or after a short glide; their requests survive a redraw.
func priority_nodes() -> Array:
	var nodes: Array = []
	var shown := slides()
	if not shown.is_empty(): nodes.append(_backdrop(shown[posmod(hero_index, shown.size())]))
	for name in strips:
		var strip: Dictionary = strips[name]
		var start := int(strip.target)
		for card in strip.cards:
			if card.index >= start - 1 and card.index < start + strip.visible + 2: nodes.append(card.picture)
	return nodes

## --- Drawing -------------------------------------------------------------------------------

func draw() -> void:
	var menu: Node = browser.menu
	_preload_dirty = false
	_vertical_direction = 1
	_previous_scroll = scroll_target
	sections.clear(); strips.clear(); hero = {}; _thumb = null; arrow_buttons.clear()
	column = Node3D.new(); menu.add_child(column); menu._decorations.append(column)
	var top := 0.0
	var shown := slides()
	if not shown.is_empty(): top = _draw_hero(shown, top)
	if not libraries().is_empty():
		top = _draw_row("libraries", I18n.t("Libraries"), "library", libraries(), gallery.LIBRARY, top, gallery.library_start, [browser.ACTION + 36, browser.ACTION + 37])
	var history := recent()
	if not history.is_empty():
		top = _draw_row("recent", I18n.t("Recently opened"), "wide", history, gallery.RECENT, top, gallery.recent_start, [browser.ACTION + 43, browser.ACTION + 44])
	elif not str(browser.home_data.get("recent_error", "")).is_empty() and sections.size() < 3:
		var note: Label3D = menu._label(I18n.t(str(browser.home_data.recent_error)), Vector3(edge_left(), top_edge - top - 0.03, 0.007), 16, column)
		note.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; note.modulate = menu.MUTED
		top += 0.07
	var groups := latest()
	for k in groups.size():
		var group: Dictionary = groups[k]
		var place := str(group.get("library", {}).get("title", ""))
		var title := I18n.t(str(group.library.title)) if browser.shelf.active() else I18n.t("Latest") + (" · " + place if not place.is_empty() else "")
		# Photos are mostly landscape; films, records and books keep the upright card.
		var shape := "wide" if browser.wide_covers() or str(group.get("library", {}).get("collection_type", "")) == "photos" else "poster"
		top = _draw_row("latest:%d" % k, title, shape, group.items, LATEST + k * 100, top, int(latest_starts.get(str(group.get("library", {}).get("id", k)), 0)),
			[STRIP_ARROWS + k * 2, STRIP_ARROWS + k * 2 + 1], LATEST_ALL + k)
	if sections.is_empty() and not browser.busy and menu.status.is_empty():
		var empty: Label3D = menu._label(I18n.t("No items"), Vector3(0.18, 0.0, 0.004), 18); empty.modulate = menu.MUTED
	_draw_scrollbar(top)
	scroll_target = clampf(scroll_target, 0.0, max_scroll()); scroll = scroll_target
	_place_column(false)
	if browser.emby_home():
		_preload_cards()
	else:
		for name in strips: _place_strip(name, false)

## The drawn page is still in the menu (another section's redraw frees it).
func alive() -> bool:
	return is_instance_valid(column) and column.is_inside_tree()

func total_height() -> float:
	return 0.0 if sections.is_empty() else float(sections.back().top) + float(sections.back().height)

## The page ends with the last sections top-aligned: the first section top from which the rest fits.
## Scrolling to the exact bottom would hide a half-cut section above and leave a gap.
func max_scroll() -> float:
	var total := total_height()
	for section in sections:
		if total - float(section.top) - SECTION_GAP <= top_edge - BOTTOM + 0.001: return float(section.top)
	return maxf(0.0, total - (top_edge - BOTTOM))

func _section(name: String, top: float, height: float) -> Node3D:
	var node := Node3D.new(); column.add_child(node)
	node.position = Vector3(0, top_edge - top, 0)
	sections.append({"name": name, "node": node, "top": top, "height": height})
	return node

func _draw_hero(shown: Array, top: float) -> float:
	var menu: Node = browser.menu
	var node := _section("hero", top, hero_height() + SECTION_GAP)
	var size := Vector2(span(), hero_height())
	menu._button(HERO_OPEN, "", Vector2(edge_left() + span() / 2, -hero_height() / 2), size, true, "", false, node)
	var plate: Dictionary = menu._buttons.back()
	plate["hover_color"] = plate.base_color
	var picture: MeshInstance3D = menu._quad(size - Vector2(0.008, 0.008), Vector3(0, 0, 0.003), menu.TILE, 12); plate.node.add_child(picture)
	# The neighbouring slide's backdrop, shown beside the dragged one.
	var beside: MeshInstance3D = menu._quad(size - Vector2(0.008, 0.008), Vector3(0, 0, 0.003), menu.TILE, 12); plate.node.add_child(beside)
	beside.visible = false
	var shade: MeshInstance3D = menu._quad(size - Vector2(0.008, 0.008), Vector3(0, 0, 0.004), Color.WHITE, 13)
	var shade_material: StandardMaterial3D = menu._material(Color(menu.PANEL, 1.0), 13); shade_material.albedo_texture = _shade_texture()
	shade.material_override = shade_material; plate.node.add_child(shade)
	var x := -span() / 2 + 0.06
	var title: Label3D = menu._label("", Vector3(x, 0.115, 0.006), 30, plate.node)
	title.font = menu.ui_bold_font(); title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; title.render_priority = 14
	var meta: Label3D = menu._label("", Vector3(x, 0.062, 0.006), 16, plate.node)
	meta.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; meta.modulate = menu.MUTED; meta.render_priority = 14
	var overview: Label3D = menu._label("", Vector3(x, 0.036, 0.006), 17, plate.node)
	overview.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; overview.vertical_alignment = VERTICAL_ALIGNMENT_TOP; overview.render_priority = 14
	menu._button(HERO_PLAY, I18n.t("Play / resume"), Vector2(x + 0.13, -0.12), Vector2(0.26, 0.075), not browser.busy, "play", false, plate.node)
	menu._style_action(menu._buttons.back())
	var play: Dictionary = menu._buttons.back()
	_raise(play.node, 4) # Above the backdrop and its shade.
	var dots: Array = []
	for i in shown.size():
		var dot: MeshInstance3D = menu._quad(Vector2(0.014, 0.014), Vector3(span() / 2 - 0.05 - (shown.size() - 1 - i) * 0.026, -hero_height() / 2 + 0.03, 0.006), menu.MUTED, 14)
		dot.material_override = menu._material(menu.MUTED, 14)
		plate.node.add_child(dot); dots.append(dot)
	if shown.size() > 1:
		menu._button(HERO_PREVIOUS, "‹", Vector2(edge_left() - 0.035, -hero_height() / 2), Vector2(0.05, 0.10), true, "", false, node)
		menu._button(HERO_NEXT, "›", Vector2(edge_right() + 0.035, -hero_height() / 2), Vector2(0.05, 0.10), true, "", false, node)
		arrow_buttons["hero"] = menu._buttons.slice(-2)
		for button in arrow_buttons.hero: menu._style_action(button); button.node.visible = hovered_strip == "hero"
	hero = {"node": node, "plate": plate, "picture": picture, "beside": beside, "beside_index": -1, "area": size - Vector2(0.008, 0.008), "slide": 0.0, "slide_to": 0.0, "title": title, "meta": meta, "overview": overview, "play": play, "dots": dots, "slides": shown, "shown": -1, "next_at": Time.get_ticks_msec() + HERO_ROTATE_MS}
	_show_slide(posmod(hero_index, shown.size()), false)
	return top + hero_height() + SECTION_GAP

static func _shade_texture() -> GradientTexture2D:
	if _shade: return _shade
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1, 1, 1, 0.92)); gradient.set_color(1, Color(1, 1, 1, 0.0))
	gradient.add_point(0.42, Color(1, 1, 1, 0.68))
	gradient.set_offset(gradient.get_point_count() - 1, 0.78)
	_shade = GradientTexture2D.new(); _shade.gradient = gradient; _shade.width = 256; _shade.height = 4
	return _shade

## Shows slide [index]; its backdrop fills in place when it arrives, and the next one loads ahead.
func _show_slide(index: int, repaint: bool = true) -> void:
	if hero.is_empty() or not is_instance_valid(hero.node): return
	var shown: Array = hero.slides
	index = posmod(index, shown.size()); hero_index = index
	var item: Dictionary = browser.gallery.card_progress(shown[index])
	var menu: Node = browser.menu
	hero.title.text = menu._fit_title(EpisodeLabel.full(item, menu._fit_title.bind(0.56, 30)), "", 0.80, 30)
	var meta: Array[String] = []
	if int(item.get("year", 0)) > 0: meta.append(str(int(item.year)))
	if int(item.get("duration_ms", 0)) > 0: meta.append(_duration(int(item.duration_ms)))
	if int(item.get("rating", 0)) > 0: meta.append("★ %.1f" % (float(item.rating) / 10.0))
	hero.meta.text = " · ".join(meta)
	var lines: Array[String] = browser.wrapped_lines(str(item.get("description", "")), 0.64, 17, 2)
	if lines.size() > 2: lines = lines.slice(0, 2); lines[1] = menu._fit_title(lines[1] + "…", "", 0.64, 17)
	hero.overview.text = "\n".join(lines)
	var caption: Label3D = hero.play.node.get_child(0)
	caption.text = I18n.t("Open" if item.get("container", false) else "Continue watching" if int(item.get("position_ms", 0)) > 0 else "Play / resume")
	for i in hero.dots.size(): hero.dots[i].material_override.albedo_color = menu.ACCENT if i == index else menu.MUTED
	hero.shown = index
	var picture: MeshInstance3D = hero.picture
	var area: Vector2 = hero.area
	var fill := func(texture: Texture2D) -> Array:
		if hero.is_empty() or int(hero.shown) != index: return []
		_crop(picture, texture, area); menu._apply_overlay_node(picture); _lay_slide(); return [picture]
	var texture: Texture2D = browser.image_texture(_backdrop(item), {"fill": fill, "picture": picture, "fallback": _backdrop.bind(item)})
	if texture: _crop(picture, texture, area)
	else: picture.material_override = menu._material(menu.TILE, 12); picture.remove_meta("cover_uv")
	if shown.size() > 1: browser.preload_cover(_backdrop(shown[posmod(index + 1, shown.size())]))
	hero.next_at = Time.get_ticks_msec() + HERO_ROTATE_MS
	hero.slide = 0.0; hero.slide_to = 0.0; _lay_slide()
	if repaint: menu._repainted([hero.node])

static func _duration(ms: int) -> String:
	var seconds := ms / 1000
	return "%d:%02d:%02d" % [seconds / 3600, seconds % 3600 / 60, seconds % 60] if seconds >= 3600 else "%d:%02d" % [seconds / 60, seconds % 60]

static func _raise(node: Node, by: int) -> void:
	if node is Label3D: node.render_priority += by
	elif node is GeometryInstance3D and node.material_override: node.material_override.render_priority += by
	for child in node.get_children(): _raise(child, by)

## Fills [area] with the middle of [texture], cut a little above centre where faces usually are.
func _crop(picture: MeshInstance3D, texture: Texture2D, area: Vector2) -> void:
	var material: StandardMaterial3D = browser.menu._material(Color.WHITE, 12); material.albedo_texture = texture
	var aspect := float(texture.get_width()) / maxf(1.0, texture.get_height())
	var wanted := area.x / area.y
	if wanted > aspect:
		var part := aspect / wanted
		material.uv1_scale = Vector3(1, part, 1); material.uv1_offset = Vector3(0, (1.0 - part) * 0.35, 0)
	else:
		var part := wanted / aspect
		material.uv1_scale = Vector3(part, 1, 1); material.uv1_offset = Vector3((1.0 - part) * 0.5, 0, 0)
	picture.material_override = material
	picture.set_meta("cover_uv", Vector2(material.uv1_scale.x, material.uv1_offset.x))

## Lays the banner out for a drag of [code]hero.slide[/code] widths (positive: towards the next
## slide). The pictures are cut by their meshes, not moved: the mono menu capture puts leaf nodes'
## transforms back after each frame.
func _lay_slide() -> void:
	if hero.is_empty() or not hero.has("beside"): return
	var f := clampf(float(hero.slide), -1.0, 1.0)
	var beside: MeshInstance3D = hero.beside
	beside.visible = absf(f) > 0.001
	if beside.visible: _fill_beside(hero_index + (1 if f > 0 else -1))
	if f > 0: _slice(hero.picture, 0.0, 1.0 - f, f); _slice(beside, 1.0 - f, 1.0, 0.0)
	elif f < 0: _slice(hero.picture, -f, 1.0, 0.0); _slice(beside, 0.0, -f, 1.0 + f)
	else: _slice(hero.picture, 0.0, 1.0, 0.0)
	# Words and the play button belong to the settled slide; they come back once it settles.
	var still := absf(f) < 0.01
	for key in ["title", "meta", "overview"]: hero[key].visible = still
	hero.play.node.visible = still

## Shows [picture] only from [s0] to [s1] of the banner width, its image starting [t0] across.
func _slice(picture: MeshInstance3D, s0: float, s1: float, t0: float) -> void:
	var area: Vector2 = hero.area
	var width := maxf(s1 - s0, 0.0)
	if picture != hero.beside: picture.visible = width > 0.001
	picture.mesh.size = Vector2(maxf(width, 0.001) * area.x, area.y)
	picture.mesh.center_offset = Vector3(area.x * ((s0 + s1) / 2 - 0.5), 0, 0)
	var material := picture.material_override as StandardMaterial3D
	if material == null or not picture.has_meta("cover_uv"): return
	var cover: Vector2 = picture.get_meta("cover_uv")
	material.uv1_scale.x = cover.x * width
	material.uv1_offset.x = cover.y + cover.x * t0

func _fill_beside(index: int) -> void:
	index = posmod(index, hero.slides.size())
	if int(hero.beside_index) == index: return
	hero.beside_index = index
	var beside: MeshInstance3D = hero.beside
	var menu: Node = browser.menu
	var fill := func(texture: Texture2D) -> Array:
		if hero.is_empty() or int(hero.beside_index) != index: return []
		_crop(beside, texture, hero.area); menu._apply_overlay_node(beside); _lay_slide(); return [beside]
	var texture: Texture2D = browser.image_texture(_backdrop(hero.slides[index]), {"fill": fill, "picture": beside, "fallback": _backdrop.bind(hero.slides[index])})
	if texture: _crop(beside, texture, hero.area)
	else: beside.material_override = menu._material(menu.TILE, 12); beside.remove_meta("cover_uv")

## Ends a banner glide at once: on the neighbour it was heading to, or back where it was.
func _settle_hero() -> void:
	if hero.is_empty() or (float(hero.slide) == 0.0 and float(hero.slide_to) == 0.0): return
	if float(hero.slide_to) != 0.0: _show_slide(hero_index + int(hero.slide_to))
	else: hero.slide = 0.0; _lay_slide(); browser.menu._repainted([hero.node])

## One row: a heading, then [items] as cards of [kind]. [options]: "picture" (Callable(item, index)
## -> the image node), "caption" (Callable(item, index) -> String), "selected" (a card index lit as
## chosen), "eye" (the stereo half chapter stills show), "monogram" (Callable(item, index) -> the
## letter a card without a picture shows instead of the image icon).
func _draw_row(name: String, title: String, kind: String, items: Array, base: int, top: float, start: int, arrows: Array, all_target: int = -1, options: Dictionary = {}) -> float:
	var menu: Node = browser.menu
	var spec: Dictionary = KINDS[kind]
	var image: Vector2 = spec.image
	var shown: int = spec.wide if browser.menu._media_reach() > 0.0 else spec.visible
	var card_size := Vector2(image.x, image.y + TITLE_BAND)
	var height := HEADER + card_size.y + SECTION_GAP
	var node := _section(name, top, height)
	var heading: Label3D = menu._label(menu._fit_title(title, "", 0.9, HEADING_SIZE), Vector3(edge_left(), -0.026, 0.007), HEADING_SIZE, node)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; heading.font = menu.ui_bold_font()
	if all_target >= 0:
		menu._button(all_target, I18n.t("All") + " ›", Vector2(edge_right() - 0.08, -0.026), Vector2(0.16, 0.045), true, "", false, node)
		menu._style_action(menu._buttons.back())
	var count := mini(items.size(), ROW_LIMIT)
	# Whole cards from edge to edge.
	var pitch := image.x + GAP if shown == spec.visible else (span() - image.x) / (shown - 1)
	start = clampi(start, 0, maxi(0, count - shown))
	var shelf := Node3D.new(); node.add_child(shelf)
	var centre_y := -HEADER - card_size.y / 2
	var strip := {"node": shelf, "offset": float(start), "target": start, "count": count, "cards": [], "pitch": pitch,
		"visible": shown, "section": sections.back(), "arrows": arrows, "base": base, "items": items, "kind": kind}
	strips[name] = strip
	sections.back()["strip"] = name
	if browser.emby_home():
		# Restore the scroll offset before deciding which rows to populate.
		strip.window_start = -1
		strip.options = options
		strip.direction = 1
	else:
		_add_cards(strip, _order(start, count, shown), options)
	if count > shown:
		menu._button(arrows[0], "‹", Vector2(edge_left() - 0.035, centre_y), Vector2(0.05, 0.10), start > 0, "", false, node)
		menu._button(arrows[1], "›", Vector2(edge_right() + 0.035, centre_y), Vector2(0.05, 0.10), start < count - shown, "", false, node)
		arrow_buttons[name] = menu._buttons.slice(-2)
		for button in arrow_buttons[name]: menu._style_action(button); button.node.visible = hovered_strip == name
	return top + height

func _card_picture(strip: Dictionary, index: int, options: Dictionary) -> Dictionary:
	var item: Dictionary = strip.items[index]
	if options.has("picture"): return options.picture.call(item, index)
	if strip.kind == "library": return item
	return browser.display_node(item, "poster" if strip.kind == "poster" else "thumb")

func _add_cards(strip: Dictionary, indices: Array, options: Dictionary) -> void:
	var menu: Node = browser.menu
	var kind: String = strip.kind
	var image: Vector2 = KINDS[kind].image
	var card_size := Vector2(image.x, image.y + TITLE_BAND)
	var centre_y := -HEADER - card_size.y / 2
	var base: int = strip.base
	var mode := "poster" if kind == "poster" else "thumb"
	for i in indices:
		var item: Dictionary = strip.items[i]
		menu._button(base + i, "", Vector2(edge_left() + image.x / 2 + i * strip.pitch, centre_y), card_size, true, "", false, strip.node)
		var card: MeshInstance3D = menu._buttons.back().node
		card.set_meta("cover_fill", true)
		if int(options.get("selected", -1)) == i: menu._lit(true)
		var picture_node := _card_picture(strip, i, options)
		strip.cards.append({"index": i, "node": card, "picture": picture_node, "button": menu._buttons.back()})
		var picture_centre := Vector2(0, card_size.y / 2 - image.y / 2)
		var letter: String = options.monogram.call(item, i) if options.has("monogram") else ""
		var mark := Callable()
		if not letter.is_empty(): mark = _monogram.bind(letter, picture_centre, card)
		if image.y > 0.0: gallery._picture(picture_node, picture_centre, image - Vector2(0.01, 0.01), card, options.get("eye", {}), mark, mode if strip.has("window_start") else "")
		var label: String = options.caption.call(item, i) if options.has("caption") else EpisodeLabel.numbered(item, " · ")
		var caption: Label3D = menu._label(menu._fit_title(label, "", image.x - 0.02, 17 if kind == "poster" else 18), Vector3(-image.x / 2 + 0.01, -card_size.y / 2 + TITLE_BAND / 2, 0.008), 17 if kind == "poster" else 18, card)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		var show: String = "" if options.has("caption") else EpisodeLabel.series(item)
		menu._tips[base + i] = options.tip.call(item, i) if options.has("tip") else label + ("\n" + show if not show.is_empty() and not label.contains(show) else "")
		if browser.shelf.active() and kind != "library" and menu.collections.store:
			var target: int = BOOK_STAR + base + i
			browser.shelf.stars.star_button(target,item,Vector2(-image.x/2 + 0.041,card_size.y/2 - 0.040),card)
			if menu._buttons.back().target == target: strip.cards.back().star = menu._buttons.back()
		if browser.shelf.active() and kind == "poster":
			var data: Dictionary = browser.shelf.info(item)
			menu._tips[base + i] = label + "\n" + str(data.subtitle)
			menu._progress_on(card,data.ratio,Vector2(0, card_size.y / 2 - image.y + 0.009), image.x - 0.03)
			var badge: Label3D = menu._label(I18n.t(str(item.get("format",""))),Vector3(image.x / 2 - 0.012,card_size.y / 2 - 0.021,0.012),13,card)
			badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			badge.outline_size = 7
			badge.render_priority = 15
		var duration := int(item.get("duration_ms", 0)); var position := int(browser.gallery.card_progress(item).get("position_ms", 0))
		if kind != "library" and duration > 0 and position > 0:
			var progress := clampf(float(position) / duration, 0, 1)
			var bar_y := card_size.y / 2 - image.y + 0.009
			card.add_child(menu._quad(Vector2((image.x - 0.03) * progress, 0.006), Vector3(-(image.x - 0.03) / 2 + (image.x - 0.03) * progress / 2, bar_y, 0.009), menu.ACCENT, 14))

## Retain one extra card at each end and the rows that are about to scroll into view.
## Targets use the original item indices even during a fling or a jump to the last row.
func _window_cards(strip: Dictionary, repaint: bool) -> void:
	var top := float(strip.section.top) - scroll
	var near := top < top_edge - BOTTOM + 0.10 and top + float(strip.section.height) > -0.10
	var start := clampi(roundi(strip.offset), 0, maxi(0, strip.count - strip.visible)) if near else -1
	if strip.window_start == start: return
	if start >= 0 and strip.window_start >= 0:
		strip.direction = signi(start - int(strip.window_start))
	_preload_dirty = true
	strip.window_start = start
	var menu: Node = browser.menu
	var indices := range(maxi(0, start - 1), mini(strip.count, start + strip.visible + 1)) if near else []
	for slot in strip.cards.duplicate():
		if slot.index in indices:
			indices.erase(slot.index)
			continue
		var target: int = slot.button.target
		menu._tips.erase(target)
		menu._buttons.erase(slot.button)
		if slot.has("star"):
			menu._tips.erase(slot.star.target)
			menu._buttons.erase(slot.star)
		for hand in menu._hover:
			if menu._hover[hand] == target:
				menu._hover[hand] = menu.NONE
				menu._hide_tooltip()
		strip.cards.erase(slot)
		slot.node.free()
	if repaint:
		menu._buttons_generation += 1
		browser.prune_home_waits()
	if indices.is_empty(): return
	if indices.front() < start: indices.append(indices.pop_front())
	# Reuse LibraryMenu._recycle_rows' compositor path when a sibling is still present.
	var kept: int = strip.cards.size()
	var adopt := repaint and kept > 0
	if adopt: menu.set_meta("composition_adopting", true)
	_add_cards(strip, indices, strip.options)
	if adopt:
		menu.set_meta("composition_adopting", false)
		menu.composition_nodes_added.emit(strip.cards.slice(kept).map(func(slot): return slot.node), strip.cards.front().node)
	elif repaint:
		menu.composition_layout_changed.emit()

## No scene nodes or fill callbacks for the next page. Only plan again on a
## card/row boundary, a change of direction, or a new glide destination.
func _preload_cards() -> void:
	if not _preload_dirty: return
	_preload_dirty = false
	if not browser.emby_home(): return
	browser._home_preloads.clear()
	var rows: Array = strips.values()
	var first := rows.size()
	var last := -1
	for k in rows.size():
		var row: Dictionary = rows[k]
		if row.window_start < 0: continue
		first = mini(first, k)
		last = k
		# A fast fling can land beyond the immediate neighbour. Start those
		# downloads while the row is still gliding towards its target.
		if int(row.target) != int(row.window_start) and capture.get("axis", "") != "x":
			_preload_range(row, row.target, 1)
	if last < 0: return
	var adjacent := first - 1 if _vertical_direction < 0 else last + 1
	if adjacent >= 0 and adjacent < rows.size():
		_preload_range(rows[adjacent], rows[adjacent].target, 1)
	for k in range(first, last + 1):
		var row: Dictionary = rows[k]
		var forward: bool = row.direction > 0
		var start: int = row.window_start + row.visible if forward else row.window_start - 1
		_preload_range(row, start, row.direction)

func _preload_range(row: Dictionary, start: int, direction: int) -> void:
	for offset in int(row.visible):
		var i := start + offset * direction
		if i < 0 or i >= row.count: break
		if row.window_start >= 0 and i >= row.window_start - 1 and i <= row.window_start + row.visible: continue
		browser.preload_cover(_card_picture(row, i, row.options), true)

## The letter a card without a picture shows, in place of the image icon.
func _monogram(letter: String, centre: Vector2, card: Node3D) -> Node3D:
	var menu: Node = browser.menu
	var glyph: Label3D = menu._label(letter, Vector3(centre.x, centre.y, 0.008), 64, card)
	glyph.font = menu.ui_bold_font(); glyph.modulate = menu.MUTED
	# Above the picture: the headset's menu layer flattens card ink onto the card plane, where equal
	# priorities leave the placeholder free to cover the letter.
	glyph.render_priority = 13
	return glyph

## Window cards first, so their pictures are requested before those beside it.
static func _order(start: int, count: int, visible: int) -> Array:
	var order := range(count)
	var distance := func(i: int) -> int: return 0 if i >= start and i < start + visible else (i - start - visible + 1 if i >= start else start - i)
	order.sort_custom(func(a: int, b: int) -> bool: return distance.call(a) < distance.call(b) or (distance.call(a) == distance.call(b) and a < b))
	return order

func _draw_scrollbar(height: float) -> void:
	if height <= top_edge - BOTTOM + 0.001: return
	var menu: Node = browser.menu
	_track_height = top_edge - BOTTOM
	var track: MeshInstance3D = menu._decoration(Vector2(0.006, _track_height), Vector2(edge_right() + 0.085, (top_edge + BOTTOM) / 2), Color(menu.MUTED, 0.25))
	track.material_override.render_priority = 12
	track.visible = not menu._modern_finish()
	_thumb = menu._decoration(Vector2(menu._bar_width() if menu._modern_finish() else 0.01, _track_height * _track_height / height), Vector2(edge_right() + 0.085, top_edge), menu._bar_color())
	_thumb.material_override.render_priority = 13

## --- Placement -----------------------------------------------------------------------------

## Moves the column to [scroll]; a section shows only while it lies within the content window.
func _place_column(repaint: bool = true) -> void:
	if not alive() and repaint: return
	if not is_instance_valid(column): return
	if browser.emby_home() and scroll != _previous_scroll:
		var direction := 1 if scroll > _previous_scroll else -1
		if direction != _vertical_direction: _preload_dirty = true
		_vertical_direction = direction
		_previous_scroll = scroll
	column.position.y = scroll
	var window := top_edge - BOTTOM
	for section in sections:
		var upper: float = float(section.top) - scroll
		var lower: float = upper + float(section.height) - SECTION_GAP
		section.node.visible = upper >= -0.03 and lower <= window + 0.03
		if section.has("strip") and strips[section.strip].has("window_start"):
			_place_strip(section.strip, false, repaint)
	if is_instance_valid(_thumb):
		var size: float = _thumb.mesh.size.y
		var travel := _track_height - size
		_thumb.position.y = top_edge - size / 2 - (travel * scroll / max_scroll() if max_scroll() > 0.0 else 0.0)
	if repaint:
		var changed: Array = [column]
		if is_instance_valid(_thumb): changed.append(_thumb)
		browser.menu.composition_nodes_changed.emit(changed)

func _place_strip(name: String, repaint: bool = true, moving_column: bool = false) -> void:
	var strip: Dictionary = strips[name]
	if not is_instance_valid(strip.node): return
	strip.node.position.x = -float(strip.offset) * float(strip.pitch)
	if strip.has("window_start"): _window_cards(strip, repaint or moving_column)
	var slack := EDGE_SLACK / float(strip.pitch)
	for card in strip.cards:
		var place: float = int(card.index) - float(strip.offset)
		card.node.visible = place >= -slack and place <= int(strip.visible) - 1 + slack
	if repaint: browser.menu.composition_nodes_changed.emit([strip.node])

func strip_limit(name: String) -> int:
	return maxi(0, int(strips[name].count) - int(strips[name].visible))

## Glides row [name] to start at card [start]; the row's remembered position changes at once.
func glide(name: String, start: int) -> void:
	if not strips.has(name): return
	var strip: Dictionary = strips[name]
	strip.target = clampi(start, 0, strip_limit(name))
	if strip.has("window_start"): _preload_dirty = true
	_remember_start(name, strip.target)
	var menu: Node = browser.menu
	var changed: Array = []
	for button in menu._buttons:
		var index: int = strip.arrows.find(int(button.target))
		if index < 0: continue
		var enabled: bool = strip.target > 0 if index == 0 else strip.target < strip_limit(name)
		if button.enabled != enabled: menu._set_button_enabled(button, enabled); changed.append(button.node)
	if not changed.is_empty(): menu._repainted(changed)

func _remember_start(name: String, start: int) -> void:
	if name == "libraries": gallery.library_start = start
	elif name == "recent": gallery.recent_start = start
	else:
		var k := int(name.get_slice(":", 1))
		latest_starts[str(latest()[k].get("library", {}).get("id", k))] = start

## Scroll stops: each section's top, and the end of the page.
func _stops() -> Array:
	var result: Array = []
	for section in sections:
		var stop := minf(float(section.top), max_scroll())
		if result.is_empty() or absf(float(result.back()) - stop) > 0.001: result.append(stop)
	if result.is_empty() or absf(float(result.back()) - max_scroll()) > 0.001: result.append(max_scroll())
	return result

func scroll_to(value: float) -> void:
	var best := 0.0
	for stop in _stops():
		if absf(float(stop) - value) < absf(best - value): best = float(stop)
	scroll_target = best

func step(direction: int) -> void:
	var stops := _stops()
	var current := 0
	for i in stops.size():
		if absf(float(stops[i]) - scroll_target) < absf(float(stops[current]) - scroll_target): current = i
	scroll_target = float(stops[clampi(current + direction, 0, stops.size() - 1)])

func settle() -> void:
	for name in strips:
		strips[name].offset = float(strips[name].target); _place_strip(name)
	scroll = scroll_target; _place_column()
	_preload_cards()
	if capture.is_empty(): _settle_hero()

func tick(elapsed: float) -> void:
	if not alive(): return
	var ease := 1.0 - exp(-14.0 * elapsed)
	for name in strips:
		var strip: Dictionary = strips[name]
		if capture.get("strip", "") == name and capture.get("axis", "") == "x": continue
		if float(strip.offset) == float(strip.target): continue
		strip.offset = lerpf(strip.offset, float(strip.target), ease)
		if absf(strip.offset - strip.target) < 0.003: strip.offset = float(strip.target)
		_place_strip(name)
	if capture.get("axis", "") != "y" and scroll != scroll_target:
		scroll = lerpf(scroll, scroll_target, ease)
		if absf(scroll - scroll_target) < 0.001: scroll = scroll_target
		_place_column()
	_preload_cards()
	if not hero.is_empty() and capture.get("strip", "") != "hero" and (float(hero.slide) != 0.0 or float(hero.slide_to) != 0.0):
		hero.slide = lerpf(float(hero.slide), float(hero.slide_to), ease)
		if absf(float(hero.slide) - float(hero.slide_to)) < 0.004: _settle_hero()
		else: _lay_slide(); browser.menu._repainted([hero.node])
	elif not hero.is_empty() and hero.slides.size() > 1 and Time.get_ticks_msec() >= int(hero.next_at) and capture.is_empty() and hero.node.is_visible_in_tree():
		var hovered: Array = browser.menu._hover.values()
		var next: Dictionary = hero.slides[posmod(hero_index + 1, hero.slides.size())]
		# Wait on a pointed banner, and for the next backdrop, so the slide never flashes empty.
		if hovered.any(func(target): return target in [HERO_OPEN, HERO_PLAY, HERO_PREVIOUS, HERO_NEXT]) or not browser.cover_ready(_backdrop(next)):
			if browser.emby_home(): browser.preload_cover(_backdrop(next))
			hero.next_at = Time.get_ticks_msec() + 1000
		else: _show_slide(hero_index + 1)

## --- Input ---------------------------------------------------------------------------------

func action(target: int) -> bool:
	if browser.shelf.active() and target >= BOOK_STAR:
		for strip in strips.values():
			var index: int = target-BOOK_STAR-strip.base
			if index >= 0 and index < strip.items.size():
				browser.shelf.stars.toggle(strip.items[index])
				return true
		return false
	if target in [HERO_OPEN, HERO_PLAY] and not hero.is_empty():
		var item: Dictionary = hero.slides[hero_index]
		# A newest series is a folder of episodes, with nothing of its own to play: open it as its row's card does.
		if item.get("container", false): _point("hero"); browser.open_container(item, _library_of(item))
		elif target == HERO_OPEN: _point("hero"); browser.choose({"scene": item})
		else: browser.play_card(item)
		return true
	if target in [HERO_PREVIOUS, HERO_NEXT] and not hero.is_empty():
		_show_slide(hero_index + (1 if target == HERO_NEXT else -1)); return true
	for name in strips:
		var index: int = strips[name].arrows.find(target)
		if index >= 0:
			_point(name); glide(name, int(strips[name].target) + (1 if index == 1 else -1)); return true
	var groups := latest()
	if target >= LATEST_ALL and target < LATEST_ALL + groups.size():
		browser.open_latest(groups[target - LATEST_ALL].get("library", {})); return true
	if target >= LATEST and target < LATEST + groups.size() * 100:
		var k := (target - LATEST) / 100; var i := (target - LATEST) % 100
		var items: Array = groups[k].items
		if i >= items.size(): return false
		var item: Dictionary = items[i]
		_point("latest:%d" % k)
		if item.get("container", false): browser.open_container(item, str(groups[k].get("library", {}).get("id", "")))
		else: browser.choose({"scene": item})
		return true
	return false

## The row (or the banner) under [point], [margin] metres past the sides counting (the arrows).
func strip_at(point: Vector3, margin: float = 0.01) -> String:
	if not alive(): return ""
	if point.x < edge_left() - margin or point.x > edge_right() + margin or point.y > top_edge + 0.01 or point.y < BOTTOM - 0.01: return ""
	for section in sections:
		if not section.node.visible: continue
		var upper: float = top_edge - float(section.top) + scroll
		if point.y <= upper and point.y >= upper - float(section.height) + SECTION_GAP:
			return str(section.get("strip", section.name))
	return ""

func pointed() -> String: return gallery.home_strip
func _point(name: String) -> void: gallery.home_strip = name

## Shows the arrows of row [name] (and hides every other row's).
func _reveal(name: String) -> void:
	hovered_strip = name
	var changed: Array = []
	for group in arrow_buttons:
		for button in arrow_buttons[group]:
			if not is_instance_valid(button.node): continue
			var shown: bool = group == name
			if button.node.visible != shown: button.node.visible = shown; changed.append(button.node)
	if not changed.is_empty(): browser.menu.composition_nodes_changed.emit(changed)

func in_content(point: Vector3) -> bool:
	return point.x >= edge_left() - 0.01 and point.x <= edge_right() + 0.01 and point.y <= top_edge + 0.01 and point.y >= BOTTOM - 0.01

func _card_target(target: int) -> bool:
	if target == HERO_OPEN: return true
	for name in strips:
		var base: int = strips[name].base
		if target >= base and target < base + int(strips[name].count): return true
	return false

func press(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if not alive(): capture.clear(); return false
	if not capture.is_empty(): return true
	var point: Variant = browser.menu._plane_point(origin, direction) if tracked else null
	if point == null or not in_content(point): return false
	var hit: Dictionary = browser.menu.ray_hit(origin, direction)
	var target := int(hit.get("target", -1))
	# Buttons on the page (play, arrows, "All") take the press as a click.
	if target >= 0 and not _card_target(target): return false
	var strip := strip_at(point)
	if not strip.is_empty(): _point(strip)
	if strip == "hero" and not hero.is_empty():
		_settle_hero()
		for turn in [-1, 1]: browser.preload_cover(_backdrop(hero.slides[posmod(hero_index + turn, hero.slides.size())]))
	var start: float = strips[strip].offset if strips.has(strip) else 0.0
	capture = {"hand": hand, "x": float(point.x), "y": float(point.y), "start": start, "scroll": scroll, "target": target,
		"moved": false, "axis": "", "strip": strip, "last": start, "at": Time.get_ticks_msec(), "speed": 0.0}
	return true

func move(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if not alive(): capture.clear(); return
	if capture.is_empty() and tracked:
		var hover: Variant = browser.menu._plane_point(origin, direction)
		if hover != null:
			var strip := strip_at(hover, ARROW_MARGIN)
			if not strip.is_empty(): _point(strip)
			if strip != hovered_strip: _reveal(strip)
	if capture.get("hand", "") != hand: return
	if not tracked: capture.clear(); return
	var point: Variant = browser.menu._plane_point(origin, direction)
	if point == null: return
	var across := float(capture.x) - float(point.x)
	var along := float(point.y) - float(capture.y)
	if capture.axis == "" and maxf(absf(across), absf(along)) > 0.015:
		capture.moved = true
		capture.axis = "x" if absf(across) > absf(along) and (strips.has(capture.strip) or capture.strip == "hero") else "y"
	var now := Time.get_ticks_msec()
	if capture.axis == "x" and strips.has(capture.strip):
		var strip: Dictionary = strips[capture.strip]
		var value := clampf(float(capture.start) + across / float(strip.pitch), -EDGE_SLACK / float(strip.pitch), strip_limit(capture.strip) + EDGE_SLACK / float(strip.pitch))
		_track(value, now)
		strip.offset = value; _place_strip(capture.strip)
	elif capture.axis == "x" and capture.strip == "hero" and not hero.is_empty() and hero.slides.size() > 1:
		# The backdrop follows the ray one to one; a whole width turns the slide and dragging goes on.
		var total := across / span()
		_track(total, now)
		var f := total - float(capture.get("turns", 0))
		if absf(f) >= 1.0:
			var turn := 1 if f > 0 else -1
			capture.turns = int(capture.get("turns", 0)) + turn; f -= turn
			_show_slide(hero_index + turn, false)
		hero.slide = f; capture.across = f
		_lay_slide(); browser.menu._repainted([hero.node])
	elif capture.axis == "y":
		var value := clampf(float(capture.scroll) + along, -0.05, max_scroll() + 0.05)
		_track(value, now)
		scroll = value; _place_column()

func _track(value: float, now: int) -> void:
	var elapsed := (now - int(capture.at)) / 1000.0
	if elapsed > 0.005:
		capture.speed = lerpf(float(capture.speed), (value - float(capture.last)) / elapsed, 0.5)
		capture.last = value; capture.at = now

func release(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if capture.get("hand", "") != hand: return false
	var held := capture.duplicate(); capture.clear()
	# A released fling carries on by its speed; a ray that stopped first settles where it is.
	var speed: float = held.speed if Time.get_ticks_msec() - int(held.at) < 80 else 0.0
	if held.axis == "x" and strips.has(held.strip):
		glide(held.strip, roundi(float(strips[held.strip].offset) + speed * 0.15))
	elif held.axis == "x" and held.strip == "hero" and not hero.is_empty():
		# The last drag sample decides (the ray may be off the panel by now), carried on by a fling.
		var f := float(held.get("across", 0.0))
		var reach := f + speed * 0.15
		hero.slide_to = signf(f) if absf(reach) > HERO_RELEASE and signf(reach) == signf(f) else 0.0
	elif held.axis == "y":
		scroll_to(scroll + speed * 0.12)
	if tracked and not held.moved:
		var hit: Dictionary = browser.menu.ray_hit(origin, direction)
		if int(hit.get("target", -2)) == int(held.target) and int(held.target) >= 0: gallery.action(int(held.target))
	return true

func stick_horizontal(x: float) -> void:
	if not capture.is_empty() or not is_finite(x) or absf(x) < 0.55 or Time.get_ticks_msec() < stick_at: return
	stick_at = Time.get_ticks_msec() + 220
	var name: String = pointed()
	if name == "hero" and not hero.is_empty():
		_show_slide(hero_index + (1 if x > 0 else -1)); return
	if not strips.has(name):
		# Unpointed: the first row that can move, as the single carousel row did.
		for candidate in strips:
			if strip_limit(candidate) > 0: name = candidate; break
	if strips.has(name): glide(name, int(strips[name].target) + (1 if x > 0 else -1))

func stick_vertical(y: float) -> void:
	if not capture.is_empty() or not is_finite(y) or absf(y) < 0.55 or Time.get_ticks_msec() < stick_at: return
	stick_at = Time.get_ticks_msec() + 260
	step(-1 if y > 0 else 1)
