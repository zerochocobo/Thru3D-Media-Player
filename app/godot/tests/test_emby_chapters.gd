extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Gallery := preload("res://scripts/media_server_gallery.gd")
const Track := preload("res://scripts/media_artwork_track.gd")
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("_run")

class Player extends RefCounted:
	var pixels: PackedByteArray
	func media_artwork_frame(_id: int) -> String: return JSON.stringify({"token": 1, "width": 320, "height": 160})
	func media_artwork_upload(_id: int, _token: int, _handle: int) -> bool: return false
	func media_artwork_pixels(_id: int, _token: int) -> PackedByteArray: return pixels
	func media_artwork_stop(_id: int) -> void: pass
	func media_server_cancel(_id: int) -> void: pass

func chapter(index: int, title: String, image := true) -> Dictionary:
	var result := {"title": title, "position_ms": index * 60000}
	if image: result.image = {"id": "film", "image_type": "Chapter", "image_index": index, "image_tag": "c%d" % index}
	return result

func movie(markers: Array) -> Dictionary:
	return {"id": "film", "uri": "medialib://profile/scene/film", "title": "A film", "description": "Short.", "duration_ms": 300000, "markers": markers}

## Captions anywhere on the scrolling detail page, headings included.
func _page_text(b: RefCounted) -> String:
	var found := PackedStringArray(); var stack: Array = [b.gallery.detail_page.column]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Label3D: found.append(node.text)
		stack.append_array(node.get_children())
	return "\n".join(found)

func _shown(menu: Node, first: int, count: int) -> Array:
	return _buttons(menu, first, count).filter(func(button): return button.node.is_visible_in_tree()).map(func(button): return button.target - first)

func _buttons(menu: Node, first: int, count: int) -> Array:
	return menu._buttons.filter(func(button): return button.target >= first and button.target < first + count)

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser
	b.server = {"id": "profile", "name": "NAS", "provider": "emby"}; b.capabilities = {"artwork": true, "home_layout": "libraries", "navigation": []}
	b.view = "detail"

	b.detail = movie([chapter(0, "Intro")]); menu.refresh()
	check(not "chapters" in b.gallery.sections(), "a single chapter adds no strip")
	var titles := ["Intro", "Living room", "", "A very long chapter name that has to be shortened on the card", "End", "Credits"]
	var markers: Array = []
	for i in titles.size(): markers.append(chapter(i, titles[i], i != 1))
	b.detail = movie(markers); b.gallery.chapter_start = 0; menu.refresh()
	check(b.gallery.sections() == ["chapters"], "chapters form their own detail strip")
	check(_page_text(b).contains("Chapters"), "strip has its section title")
	var cards := _buttons(menu, Gallery.CHAPTER, 100)
	check(_shown(menu, Gallery.CHAPTER, 100) == [0, 1, 2, 3], "four chapter cards are visible at once")
	check(menu._tips.get(Gallery.CHAPTER + 0) == "0:00  Intro" and menu._tips.get(Gallery.CHAPTER + 2) == "2:00", "card caption is start time and name")
	var wanted: Array = b.gallery.priority_nodes().filter(func(node): return node.get("cover_image", {}).get("image_type") == "Chapter")
	check(wanted.map(func(node): return node.cover_image.image_index) == [0, 2, 3, 4, 5], "only chapters with a server image request one")
	check(wanted.all(func(node): return node.cover_image.max_width == 320), "chapter images use a small width")

	var page: RefCounted = b.gallery.detail_page
	b.gallery.action(page.DETAIL_ARROWS + 1); b.gallery.settle()
	check(page.row_starts.get("chapters", 0) == 1 and _shown(menu, Gallery.CHAPTER, 100) == [1, 2, 3, 4], "next arrow glides the row a card on")
	b.gallery.action(page.DETAIL_ARROWS); b.gallery.settle()
	check(page.row_starts.get("chapters", 0) == 0, "previous arrow returns")
	b.gallery.detail_strip = "chapters"
	page.stick_at = 0; b.gallery.stick_scroll(1.0, 0.1); b.gallery.settle()
	check(page.row_starts.get("chapters", 0) == 1 and _shown(menu, Gallery.CHAPTER, 100) == [1, 2, 3, 4], "stick scrolls the chapter strip")
	# A sliding row never shows a card hanging past its edges: nothing would clip it at the panel.
	var strip: Dictionary = page.strips["chapters"]
	strip.offset = 0.5; page._place_strip("chapters", false)
	var inside := true
	for slot in strip.cards:
		var middle: float = page.edge_left() + (strip.pitch - page.GAP) / 2 + (slot.index - 0.5) * strip.pitch
		var half: float = (strip.pitch - page.GAP) / 2
		if slot.node.visible and (middle - half < page.edge_left() - page.EDGE_SLACK - 0.001 or middle + half > page.edge_right() + page.EDGE_SLACK + 0.001): inside = false
	check(inside and strip.cards.filter(func(slot): return slot.node.visible).size() == 3, "half-way through a slide only the cards wholly inside the row show")
	strip.offset = float(strip.target); page._place_strip("chapters", false)
	check(_shown(menu, Gallery.CHAPTER, 100) == [1, 2, 3, 4], "at rest the row is full again")

	# Stereo films show only the left eye of each server still.
	var still := Image.create_empty(320, 160, false, Image.FORMAT_RGBA8); still.fill(Color.BLUE); still.fill_rect(Rect2i(0, 0, 160, 160), Color.RED)
	var key: String = b._request_image_key(b._image_request(b.gallery.chapter_picture(markers[0])))
	b.textures[key] = ImageTexture.create_from_image(still)
	b.gallery.chapter_start = 0; b.detail.width = 4096; b.detail.height = 2048; menu.refresh()
	check(b.gallery.chapter_eye().is_empty(), "An unmarked 2:1 chapter keeps the whole picture by default")
	menu.settings_provider = func(): return {"video_matching":{"match_ratio":true,"match_frames":true}}
	check(b.gallery.chapter_eye().is_empty(), "With frame checks enabled the chapter card cannot assume VR from dimensions")
	menu.settings_provider = func(): return {"video_matching":{"match_ratio":true,"match_frames":false}}
	check(not b.gallery.chapter_eye().is_empty(), "Size-only matching also applies to chapter thumbnails")
	b.detail.basename = "Film_180_SBS.mp4"
	menu.settings_provider = func(): return {"video_matching":{"match_filename":false}}
	check(b.gallery.chapter_eye().is_empty(), "Filename preference applies to chapter pictures")
	menu.settings_provider = Callable()
	menu.refresh()
	var shown: Texture2D = _buttons(menu, Gallery.CHAPTER, 1)[0].hover_picture.material_override.get_shader_parameter("picture")
	check(shown.get_size() == Vector2(160, 160) and shown.get_image().get_pixel(80, 80).is_equal_approx(Color.RED), "2:1 VR chapter still is cropped to the left eye")
	# A chapter image that is an animated original plays on its card, the same eye as its still.
	var moving: Dictionary = _buttons(menu, Gallery.CHAPTER, 1)[0].get("artwork", {})
	check(moving.get("req", {}).get("image_type") == "Chapter" and int(moving.req.image_index) == 0 and moving.candidates.size() == 1
		and moving.eye == {"top_bottom": false, "half": false, "second": false}, "a chapter card offers its own image for animation")
	var player := Player.new(); player.pixels = still.get_data()
	var real: Object = menu.platform; menu.platform = player
	var track := Track.new(moving, 0); track.session = 7
	track.tick(b, {}, {}, 1)
	check(track.texture != null and track.texture.get_size() == Vector2(160, 160) and track.texture.get_image().get_pixel(80, 80).is_equal_approx(Color.RED)
		and track._native_handle == 0 and moving.surface.material_override.get_shader_parameter("picture") == track.texture, "its moving frames are cut to the left eye too")
	track.close(menu); menu.platform = real
	check(moving.surface.material_override.get_shader_parameter("picture") == shown, "and the still returns when it stops")
	b.detail.basename = "Film.mp4"; b.detail.width = 1920; b.detail.height = 1080; menu.refresh()
	shown = _buttons(menu, Gallery.CHAPTER, 1)[0].hover_picture.material_override.get_shader_parameter("picture")
	check(shown.get_size() == Vector2(320, 160), "a flat film keeps the whole still")
	b.detail.basename = "Film.HSBS.mkv"; menu.refresh()
	shown = _buttons(menu, Gallery.CHAPTER, 1)[0].hover_picture.material_override.get_shader_parameter("picture")
	check(shown.get_size() == Vector2(320, 160) and shown.get_image().get_pixel(300, 80).is_equal_approx(Color.RED), "half SBS eye is stretched back to the frame shape")
	b.detail.erase("basename"); b.detail.erase("width"); b.detail.erase("height"); b.textures.erase(key); menu.refresh()

	var chosen: Array = []; menu.chosen.connect(func(uri, title): chosen.append(uri))
	b.entries = [{"id": "film", "uri": "medialib://profile/scene/film"}]
	var card: Dictionary = _buttons(menu, Gallery.CHAPTER + 3, 1)[0]
	var pose: Transform3D = card.node.global_transform
	check(menu.press_pointer("right_hand", pose.origin + pose.basis.z * 0.3, -pose.basis.z, true), "ray press lands on a chapter card")
	menu.release_pointer("right_hand", pose.origin + pose.basis.z * 0.3, -pose.basis.z, true)
	check(chosen == ["medialib://profile/scene/film"] and int(b.selection.get("start_ms", -1)) == 180000, "clicking a chapter plays from its start")

	menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("Emby chapters checks=%d failures=%d" % [checks, failures.size()])
	quit(1 if failures.size() > 0 else 0)
