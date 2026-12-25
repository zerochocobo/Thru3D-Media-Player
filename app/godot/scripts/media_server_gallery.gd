extends RefCounted
const UiTheme := preload("res://scripts/ui_theme.gd")
## Fixed library and detail carousels, operated by rays and scroll input.
const I18n := preload("res://scripts/i18n.gd")
const BUTTON_OUTLINE := preload("res://shaders/menu_outline.gdshader")
const HOVER_PICTURE := preload("res://shaders/media_picture.gdshader")
const Naming := preload("res://scripts/media_naming.gd")
static var FAVORITE_COLOR: Color:
	get: return UiTheme.color("favorite")
const ACTORS_VISIBLE := 5
const DETAIL_TITLE_SIZE := 30
const OVERVIEW_SIZE := 28
const OVERVIEW_LINE_SPACING := 8
const OVERVIEW_PAGE_LINES := 10
const LIBRARY := 4000
const POSTER_HOVER := 3999
const PHOTO := 6000
const ACTOR := 8000
const PART := 10000
const RECENT := 12000
const TAG := 14000
const CHAPTER := 16000
const CHAPTERS_VISIBLE := 4
var _owner: WeakRef
var browser: RefCounted:
	get: return _owner.get_ref()
var library_start := 0
var recent_start := 0
var home_strip := "libraries"
var image_start := 0
var actor_start := 0
var selected_image := 0
var part_start := 0
var selected_part := 0
var selected_versions := {}
var detail_start := 0
var tag_start := 0
var chapter_start := 0
var overview_start := 0
var detail_strip := "parts"
var _overview_text := ""
var _overview_language := ""
var _overview_lines: Array[String] = []
var capture := {}
var _eye_textures := {}
var stick_at := 0
## The home page (banner and rows); see media_server_home.gd.
var home_page: RefCounted = preload("res://scripts/media_server_home.gd").new(self)
## The film detail page (banner-less, same scrolling rows); see media_server_detail_page.gd.
var detail_page: RefCounted = preload("res://scripts/media_server_detail_page.gd").new(self)
var _tick_ms := 0

func _init(owner: RefCounted) -> void: _owner = weakref(owner)
func home() -> bool: return browser.view == "home" and browser.capabilities.get("home_layout", "") == "libraries"
func rich_detail() -> bool: return browser.view == "detail" and browser.capabilities.get("artwork", false)
func fixed() -> bool: return home() or rich_detail() or browser.view in ["picture", "overview"]
func state() -> Dictionary: return {"library_start": library_start, "recent_start": recent_start, "home_strip": home_strip, "image_start": image_start, "actor_start": actor_start, "selected_image": selected_image, "part_start": part_start, "selected_part": selected_part, "selected_versions": selected_versions.duplicate(), "detail_start": detail_start, "tag_start": tag_start, "chapter_start": chapter_start, "overview_start": overview_start, "home": home_page.state(), "detail_page": detail_page.state()}
func restore(value: Dictionary) -> void:
	home_page.restore(value.get("home", {})); detail_page.restore(value.get("detail_page", {}))
	library_start = int(value.get("library_start", 0)); image_start = int(value.get("image_start", 0))
	recent_start = int(value.get("recent_start", 0)); home_strip = str(value.get("home_strip", "libraries"))
	actor_start = int(value.get("actor_start", 0)); selected_image = int(value.get("selected_image", 0))
	part_start = int(value.get("part_start", 0)); selected_part = int(value.get("selected_part", 0))
	selected_versions = value.get("selected_versions", {}).duplicate()
	detail_start = int(value.get("detail_start", 0)); tag_start = int(value.get("tag_start", 0)); overview_start = int(value.get("overview_start", 0))
	chapter_start = int(value.get("chapter_start", 0))
func libraries() -> Array: return browser.home_data.get("libraries", [])
func recent() -> Array: return browser.home_recent_entries()
func images() -> Array: return browser.detail.get("images", [])
func actors() -> Array: return browser.detail.get("actors", [])
func parts() -> Array: return browser.detail.get("parts", [])
## Chapters of the part and version that Play would open; a lone chapter is not a choice.
func chapters() -> Array:
	var markers: Array = playback_node().get("markers", [])
	return markers if markers.size() > 1 else []
func chapter_picture(chapter: Dictionary) -> Dictionary:
	return {"cover_image": chapter.image.merged({"max_width": 320})} if chapter.get("image") is Dictionary else {}

## Chapter stills are whole frames; a stereo film shows only its left eye.
func chapter_eye() -> Dictionary:
	var node := playback_node()
	var name := str(node.get("basename", ""))
	# Chapter cards have no picture check. Only crop an unmarked still if the
	# user chose size inference alone. Otherwise a flat 2:1 film loses half its picture.
	var settings: Dictionary = browser.menu.settings_provider.call() if browser.menu.settings_provider.is_valid() else {}
	var options: Dictionary = settings.get("video_matching", {})
	var names := bool(options.get("match_filename", true))
	var stated := Naming.from_metadata(name, node, names)
	var ratio_only: bool = options.get("match_ratio", false) and not options.get("match_frames", true)
	var layout: Dictionary = Naming.complete(stated, int(node.get("width", 0)), int(node.get("height", 0)), {},
		name if names else "", ratio_only)
	if not layout.stereo: return {}
	return {"top_bottom": layout.top_bottom, "second": layout.swap, "half": layout.stereo_half}

func eye_texture(texture: Texture2D, eye: Dictionary) -> Texture2D:
	if eye.is_empty() or texture == null: return texture
	var key := [texture.get_instance_id(), eye.top_bottom, eye.second, eye.half]
	if _eye_textures.has(key): return _eye_textures[key]
	var image := texture.get_image()
	if image == null or image.is_empty(): return texture
	var size := image.get_size()
	var part := Vector2i(size.x, size.y / 2) if eye.top_bottom else Vector2i(size.x / 2, size.y)
	if part.x < 2 or part.y < 2: return texture
	var start := Vector2i(0, part.y if eye.second else 0) if eye.top_bottom else Vector2i(part.x if eye.second else 0, 0)
	var cropped := image.get_region(Rect2i(start, part))
	# A half-packed eye was squeezed into its half; restore the frame's shape.
	if eye.half: cropped.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
	if _eye_textures.size() >= 32: _eye_textures.clear()
	_eye_textures[key] = ImageTexture.create_from_image(cropped)
	return _eye_textures[key]
func base_playback_node() -> Dictionary:
	return parts()[clampi(selected_part, 0, parts().size() - 1)] if parts().size() > 1 else browser.detail
func versions() -> Array: return base_playback_node().get("versions", [])
func playback_node() -> Dictionary:
	return version_node(base_playback_node())
func version_node(base: Dictionary) -> Dictionary:
	var choices: Array = base.get("versions", [])
	if choices.size() < 2: return _current_progress(base)
	var wanted := str(selected_versions.get(str(base.get("id", "")), ""))
	for version in choices:
		if str(version.source_id) == wanted: return _current_progress(base.merged(version, true))
	for version in choices:
		if version.get("default_version", false): return _current_progress(base.merged(version, true))
	return _current_progress(base.merged(choices[0], true))

func card_progress(node: Dictionary) -> Dictionary:
	if browser.server.get("provider") != "emby" or node.get("container", false): return node
	return _current_progress(node)

func _current_progress(node: Dictionary) -> Dictionary:
	# Retained detail pages can predate the current viewing session. Use the
	# selected version's latest local record for both its caption and Play action.
	var local: Dictionary = browser.menu.Presentation.local_record(browser.menu.catalog, str(node.get("uri", "")))
	return node.merged({"position_ms": int(local.get("position_ms", 0))}, true) if browser.menu.Presentation.use_local_progress(node, local) else node
func part_picture(part: Dictionary) -> Dictionary:
	return part.merged({"cover_image": part.get("part_image", part.get("cover_image", {}))}, true)

func priority_nodes() -> Array:
	var nodes: Array = []
	if home(): return home_page.priority_nodes()
	if rich_detail(): return detail_page.priority_nodes()
	if false:
		nodes.append(browser.display_node(browser.detail, "poster"))
		nodes.append_array(browser.backdrop.nodes())
		if "parts" in visible_sections():
			for part in parts().slice(part_start, part_start + 2): nodes.append(part_picture(part))
		if "chapters" in visible_sections():
			for chapter in chapters().slice(chapter_start, chapter_start + CHAPTERS_VISIBLE):
				if not chapter_picture(chapter).is_empty(): nodes.append(chapter_picture(chapter))
		if "images" in visible_sections():
			for item in images().slice(image_start, image_start + 3): nodes.append({"cover_image": item.merged({"max_width": 512})})
		if "actors" in visible_sections():
			for actor in actors().slice(actor_start, actor_start + ACTORS_VISIBLE): nodes.append(actor)
	elif browser.view == "picture" and not images().is_empty():
		selected_image = clampi(selected_image, 0, images().size() - 1)
		nodes.append({"cover_image": images()[selected_image].merged({"max_width": 1024})})
	return nodes

func action(target: int) -> bool:
	if rich_detail() and detail_page.action(target): return true
	if rich_detail() and target >= TAG and target < TAG + tags().size():
		var value: Dictionary = tags()[target - TAG]
		browser._remember(); browser.labels.clear(); browser.folder_path.clear()
		browser.query = {"page": 1, "q": "", value.category: [str(value.item.id)]}
		browser.labels[str(value.category) + "/" + str(value.item.id)] = str(value.item.name)
		browser.browse(); return true
	var extra: int = target - browser.ACTION
	if rich_detail() and extra in [52, 53, 54, 55, 56]:
		match extra:
			52: tag_start = maxi(0, tag_start - 4)
			53: tag_start = mini(maxi(0, tags().size() - 4), tag_start + 4)
			54: detail_start = maxi(0, detail_start - 1)
			55: detail_start = mini(maxi(0, sections().size() - 2), detail_start + 1)
			56: browser._remember(); browser.cancel(); browser.view = "overview"; overview_start = 0; browser.menu._reset_navigation()
		browser.menu.refresh(); return true
	if browser.view == "overview" and extra in [57, 58]:
		overview_start = clampi(overview_start + (-OVERVIEW_PAGE_LINES if extra == 57 else OVERVIEW_PAGE_LINES), 0, maxi(0, overview_lines().size() - OVERVIEW_PAGE_LINES))
		browser.menu.refresh(); return true
	if home() and home_page.action(target): return true
	if home() and target >= LIBRARY and target < LIBRARY + libraries().size():
		browser.choose({"library": libraries()[target - LIBRARY]}); return true
	if home() and target >= RECENT and target < RECENT + recent().size():
		home_strip = "recent"; browser.choose({"scene": recent()[target - RECENT], "recent_opened": true}); return true
	if home(): return false
	if rich_detail() and target >= ACTOR and target < ACTOR + actors().size():
		browser.open_actor(actors()[target - ACTOR]); return true
	if rich_detail() and target >= PART and target < PART + parts().size():
		selected_part = target - PART; chapter_start = 0; browser.menu.refresh(); return true
	if rich_detail() and target >= CHAPTER and target < CHAPTER + chapters().size():
		browser._play(playback_node(), int(chapters()[target - CHAPTER].position_ms)); return true
	if rich_detail() and extra in [60, 61]:
		chapter_start = clampi(chapter_start + (-CHAPTERS_VISIBLE if extra == 60 else CHAPTERS_VISIBLE), 0, maxi(0, chapters().size() - CHAPTERS_VISIBLE))
		browser.menu.refresh(); return true
	if rich_detail() and target == browser.ACTION + 59:
		browser.open_versions(); return true
	if rich_detail() and target >= PHOTO and target < PHOTO + images().size():
		browser._remember(); browser.cancel(); selected_image = target - PHOTO
		browser.view = "picture"; browser.menu._reset_navigation(); browser.menu.refresh(); return true
	if not fixed(): return false
	var operation: int = target - browser.ACTION
	if operation in [30, 31, 32, 33, 34, 35, 38, 41, 42] and not rich_detail(): return false
	if operation in [39, 40] and browser.view != "picture": return false
	match target - browser.ACTION:
		30: browser._play(playback_node(), int(playback_node().get("position_ms", -1)))
		31: browser._toggle_favorite()
		32: image_start = maxi(0, image_start - 3)
		33: image_start = mini(maxi(0, images().size() - 3), image_start + 3)
		34: actor_start = maxi(0, actor_start - ACTORS_VISIBLE)
		35: actor_start = mini(maxi(0, actors().size() - ACTORS_VISIBLE), actor_start + ACTORS_VISIBLE)
		38: browser._remember(); browser.cancel(); browser.view = "metadata"; browser.menu._reset_navigation()
		39: selected_image = maxi(0, selected_image - 1)
		40: selected_image = mini(images().size() - 1, selected_image + 1)
		41: part_start = maxi(0, part_start - 2)
		42: part_start = mini(maxi(0, parts().size() - 2), part_start + 2)
		_: return false
	browser.menu.refresh(); return true

func stick_scroll(x: float, delta: float) -> void:
	if browser.view == "picture":
		if not capture.is_empty() or browser.menu.has_pointer_capture() or not browser.keyboard.is_empty() or browser.modal_open(): return
		if images().size() < 2 or not is_finite(x) or absf(x) < 0.55 or Time.get_ticks_msec() < stick_at: return
		stick_at = Time.get_ticks_msec() + 300
		var next_image := clampi(selected_image + (1 if x > 0 else -1), 0, images().size() - 1)
		if next_image != selected_image: action(browser.ACTION + (40 if x > 0 else 39))
		return
	if rich_detail(): detail_page.stick_horizontal(x); return
	if home(): home_page.stick_horizontal(x)

func press(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if browser.modal_open(): return false
	if rich_detail(): return detail_page.press(hand, origin, direction, tracked)
	if browser.view == "overview": return detail_press(hand, origin, direction, tracked)
	if home(): return home_page.press(hand, origin, direction, tracked)
	return false

func move(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if rich_detail(): detail_page.move(hand, origin, direction, tracked); return
	if browser.view == "overview":
		detail_move(hand, origin, direction, tracked); return
	if home(): home_page.move(hand, origin, direction, tracked)

func release(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if home() and home_page.release(hand, origin, direction, tracked): return true
	if rich_detail() and detail_page.release(hand, origin, direction, tracked): return true
	if capture.get("hand", "") != hand: return false
	var held := capture.duplicate(); capture.clear()
	if tracked and not held.moved:
		var hit: Dictionary = browser.menu.ray_hit(origin, direction)
		if int(hit.get("target", -2)) == int(held.target): action(int(held.target))
	return true

func _label(text: String, position: Vector2, size: int = 17) -> Label3D:
	var label: Label3D = browser.menu._label(text, Vector3(position.x, position.y, 0.007), size)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	return label

## [mark] draws the placeholder shown until (or instead of) the picture; a muted image icon by default.
func _picture(node: Dictionary, center: Vector2, area: Vector2, parent: Node3D = null, eye := {}, mark := Callable(), home_mode := "") -> void:
	var menu: Node = browser.menu
	var picture: MeshInstance3D = menu._quad(area, Vector3(center.x, center.y, 0.005), menu.TILE, 12)
	if parent: parent.add_child(picture)
	else: menu.add_child(picture); menu._decorations.append(picture)
	# Cards fill in place when the cover arrives; whole-page pictures keep redrawing.
	if parent and not menu._buttons.is_empty() and menu._buttons.back().node == parent:
		browser.cover_picture(picture, node, area, menu._buttons.back(), mark if mark.is_valid() else
			func() -> Node3D: return menu._icon("image", Vector3(center.x, center.y, 0.008), minf(area.x, area.y) * 0.4, menu.MUTED, parent), eye, home_mode)
		return
	var texture: Texture2D = eye_texture(browser.image_texture(node), eye)
	if texture:
		var material = menu._material(Color.WHITE, 12); material.albedo_texture = texture
		picture.material_override = material; browser._fit_picture(picture, texture, area)
		if parent: style_hover_picture(picture, node)
		elif browser.view == "picture": browser.artwork.autoplay = browser.artwork.binding(node, picture, texture, false)
		else: bind_poster(node, picture, texture)
	else:
		menu._icon("image", Vector3(center.x, center.y, 0.008), minf(area.x, area.y) * 0.4, menu.MUTED, parent if parent else menu)

func bind_poster(node: Dictionary, picture: MeshInstance3D, texture: Texture2D) -> void:
	var size: Vector2 = picture.mesh.size
	browser.menu._hover_regions.append({"target": POSTER_HOVER, "rect": Rect2(-size / 2, size),
		"node": picture, "enabled": false, "hover_disabled": true, "radius": 0.0,
		"artwork": browser.artwork.binding(node, picture, texture)})

func style_hover_picture(picture: MeshInstance3D, node: Dictionary, button: Dictionary = {}) -> void:
	var menu: Node = browser.menu
	if button.is_empty():
		if menu._buttons.is_empty(): return
		button = menu._buttons.back()
	# Compact list thumbnails keep row feedback; image-led cards lift only the picture.
	if picture.get_parent() != button.node: return
	button["artwork"] = browser.artwork.binding(node, picture, picture.material_override.albedo_texture)
	if button.rect.size.y < 0.20: return
	var image_size: Vector2 = picture.mesh.size
	var material := ShaderMaterial.new(); material.shader = HOVER_PICTURE; material.render_priority = 12
	material.set_shader_parameter("picture", picture.material_override.albedo_texture)
	material.set_shader_parameter("image_size", image_size)
	if picture.has_meta("cover_fill"):
		var old: BaseMaterial3D = picture.material_override
		material.set_shader_parameter("crop", Vector4(old.uv1_offset.x, old.uv1_offset.y, old.uv1_scale.x, old.uv1_scale.y))
	# Fixed bounds contain the enlarged image/shadow; hovering never resizes capture textures.
	picture.mesh.size = image_size * 1.025 + Vector2(0.02, 0.02)
	material.set_shader_parameter("surface_size", picture.mesh.size)
	picture.material_override = material
	if picture.has_meta("menu_original_shader"): picture.remove_meta("menu_original_shader")
	menu._apply_overlay_node(picture)
	button["hover_picture"] = picture

func _arrows(previous: int, next: int, y: float, start: int, total: int, count: int) -> void:
	# Clear of the first card (it once overlapped the arrow by 1.5 cm).
	browser.menu._button(browser.ACTION + previous, "‹", Vector2(-0.535, y), Vector2(0.06, 0.065), start > 0)
	browser.menu._button(browser.ACTION + next, "›", Vector2(0.845, y), Vector2(0.06, 0.065), start + count < total)

func draw_home() -> void:
	home_page.draw()

## Ends any glide at its target (tests step no frames).
func settle() -> void:
	if home(): home_page.settle()
	if rich_detail(): detail_page.settle()

func tick() -> void:
	var now := Time.get_ticks_msec()
	var elapsed := clampf((now - _tick_ms) / 1000.0, 0.0, 0.05); _tick_ms = now
	if home(): home_page.tick(elapsed)
	if rich_detail(): detail_page.tick(elapsed)

func draw_detail() -> void:
	detail_page.draw()

func draw_picture() -> void:
	if images().is_empty(): return
	_picture({"cover_image": images()[selected_image].merged({"max_width": 1024})}, Vector2(0.16, -0.1), Vector2(1.24, 0.58))
	_arrows(39, 40, -0.1, selected_image, images().size(), 1)
	_label("%d / %d" % [selected_image + 1, images().size()], Vector2(0.08, -0.46), 17)

func sections() -> Array:
	var result: Array = []
	if parts().size() > 1: result.append("parts")
	if not chapters().is_empty(): result.append("chapters")
	if not actors().is_empty(): result.append("actors")
	if not images().is_empty(): result.append("images")
	return result

func visible_sections() -> Array:
	detail_start = clampi(detail_start, 0, maxi(0, sections().size() - 2))
	return sections().slice(detail_start, detail_start + 2)

func section_y(strip: String) -> float:
	return -0.10 - visible_sections().find(strip) * 0.29

func tags() -> Array:
	var result: Array = []; var seen := {}
	for category in ["tags", "genres"]:
		for item in browser.detail.get(category, []):
			var name := str(item.get("name", ""))
			if name.is_empty() or seen.has(name): continue
			seen[name] = true; result.append({"category": category, "item": item})
	return result

func overview_lines() -> Array[String]:
	var text := str(browser.detail.get("description", ""))
	if text != _overview_text or _overview_language != I18n.language:
		_overview_text = text; _overview_language = I18n.language
		_overview_lines = browser.wrapped_lines(text, 1.25, OVERVIEW_SIZE)
	return _overview_lines

func overview_line_height() -> float:
	var menu: Node = browser.menu
	return (menu.ui_font().get_height(OVERVIEW_SIZE * menu.TEXT_RASTER_SCALE) + OVERVIEW_LINE_SPACING * menu.TEXT_RASTER_SCALE) * menu.TEXT_PIXEL_SIZE

func draw_overview() -> void:
	_label(I18n.t("Synopsis"), Vector2(-0.46, 0.45), DETAIL_TITLE_SIZE)
	var lines := overview_lines(); overview_start = clampi(overview_start, 0, maxi(0, lines.size() - OVERVIEW_PAGE_LINES))
	var text := _label("\n".join(lines.slice(overview_start, overview_start + OVERVIEW_PAGE_LINES)), Vector2(-0.46, 0.32), OVERVIEW_SIZE)
	text.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	text.line_spacing = OVERVIEW_LINE_SPACING * browser.menu.TEXT_RASTER_SCALE
	if lines.size() > OVERVIEW_PAGE_LINES:
		browser.menu._button(browser.ACTION + 57, "", Vector2(0.925, 0.25), Vector2(0.075, 0.065), overview_start > 0, "scroll_up")
		browser.menu._button(browser.ACTION + 58, "", Vector2(0.925, -0.45), Vector2(0.075, 0.065), overview_start + OVERVIEW_PAGE_LINES < lines.size(), "scroll_down")

func vertical_scroll(y: float, _delta: float) -> void:
	if home(): home_page.stick_vertical(y); return
	if rich_detail(): detail_page.stick_vertical(y); return
	if browser.view != "overview": return
	if not capture.is_empty() or not is_finite(y) or absf(y) < 0.55 or Time.get_ticks_msec() < stick_at: return
	stick_at = Time.get_ticks_msec() + 220
	if rich_detail(): action(browser.ACTION + (54 if y > 0 else 55))
	elif browser.view == "overview": action(browser.ACTION + (57 if y > 0 else 58))

func detail_strip_at(point: Vector3) -> String:
	if point.x < -0.5 or point.x > 0.81: return ""
	if browser.view == "overview": return "overview" if point.y <= 0.32 and point.y >= -0.48 else ""
	if not tags().is_empty() and absf(point.y + 0.565) < 0.05: return "tags"
	for strip in visible_sections():
		if absf(point.y - section_y(strip)) < 0.13: return strip
	return "body" if point.y <= 0.065 and point.y >= -0.52 else ""

func detail_press(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> bool:
	if not capture.is_empty(): return true
	var point: Variant = browser.menu._plane_point(origin, direction) if tracked else null
	if point == null: return false
	var strip := detail_strip_at(point)
	if strip.is_empty(): return false
	var hit: Dictionary = browser.menu.ray_hit(origin, direction); var target := int(hit.get("target", -1))
	var minimum: int = {"parts": PART, "chapters": CHAPTER, "actors": ACTOR, "images": PHOTO, "tags": TAG}.get(strip, 99999)
	if target >= 0 and target < minimum: return false
	var start: int = {"parts": part_start, "chapters": chapter_start, "actors": actor_start, "images": image_start, "tags": tag_start}.get(strip, 0)
	capture = {"hand": hand, "x": float(point.x), "y": float(point.y), "start": start, "vertical_start": overview_start if browser.view == "overview" else detail_start, "target": target, "moved": false, "strip": strip, "axis": ""}
	return true

func detail_move(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	var point: Variant = browser.menu._plane_point(origin, direction) if tracked else null
	if capture.is_empty():
		if point != null:
			var strip := detail_strip_at(point)
			if strip in ["parts", "chapters", "actors", "images", "tags"]: detail_strip = strip
		return
	if capture.get("hand", "") != hand: return
	if not tracked: capture.clear(); return
	if point == null: return
	var travel := float(capture.x) - float(point.x); var vertical := float(point.y) - float(capture.y)
	if not capture.moved and maxf(absf(travel), absf(vertical)) > 0.015:
		capture.moved = true; capture.axis = "vertical" if absf(vertical) > absf(travel) or capture.strip in ["body", "overview"] else "horizontal"
	if not capture.moved: return
	if capture.axis == "vertical":
		if browser.view == "overview": overview_start = clampi(int(capture.vertical_start) + roundi(vertical / overview_line_height()), 0, maxi(0, overview_lines().size() - OVERVIEW_PAGE_LINES))
		else: detail_start = clampi(int(capture.vertical_start) + roundi(vertical / 0.18), 0, maxi(0, sections().size() - 2))
	else:
		var limits := {"parts": parts().size() - 2, "chapters": chapters().size() - CHAPTERS_VISIBLE, "actors": actors().size() - ACTORS_VISIBLE, "images": images().size() - 3, "tags": tags().size() - 4}
		var next := clampi(int(capture.start) + roundi(travel / (0.265 if capture.strip == "actors" else 0.30)), 0, maxi(0, int(limits.get(capture.strip, 0))))
		match capture.strip:
			"parts": part_start = next
			"chapters": chapter_start = next
			"actors": actor_start = next
			"images": image_start = next
			"tags": tag_start = next
	browser.menu.refresh()
