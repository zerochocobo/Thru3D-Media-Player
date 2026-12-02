extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Gallery := preload("res://scripts/media_server_gallery.gd")
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("_run")

func chapter(index: int, title: String, image := true) -> Dictionary:
	var result := {"title": title, "position_ms": index * 60000}
	if image: result.image = {"id": "film", "image_type": "Chapter", "image_index": index, "image_tag": "c%d" % index}
	return result

func movie(markers: Array) -> Dictionary:
	return {"id": "film", "uri": "medialib://profile/scene/film", "title": "A film", "description": "Short.", "duration_ms": 300000, "markers": markers}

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
	check(menu.text_snapshot().contains("Chapters"), "strip has its section title")
	var cards := _buttons(menu, Gallery.CHAPTER, 100)
	check(cards.size() == Gallery.CHAPTERS_VISIBLE, "four chapter cards are visible at once")
	check(menu._tips.get(Gallery.CHAPTER + 0) == "0:00  Intro" and menu._tips.get(Gallery.CHAPTER + 2) == "2:00", "card caption is start time and name")
	var wanted: Array = b.gallery.priority_nodes().filter(func(node): return node.get("cover_image", {}).get("image_type") == "Chapter")
	check(wanted.map(func(node): return node.cover_image.image_index) == [0, 2, 3], "only chapters with a server image request one")
	check(wanted.all(func(node): return node.cover_image.max_width == 320), "chapter images use a small width")
	check(b.artwork.binding({"cover_image": wanted[0].cover_image}, cards[0].node, null) .is_empty(), "chapter images never probe for animation")

	b.gallery.action(Browser.ACTION + 61)
	check(b.gallery.chapter_start == 2 and _buttons(menu, Gallery.CHAPTER, 100).map(func(button): return button.target - Gallery.CHAPTER) == [2, 3, 4, 5], "next arrow pages to the last chapters")
	b.gallery.action(Browser.ACTION + 60)
	check(b.gallery.chapter_start == 0, "previous arrow returns")
	b.gallery.detail_strip = "chapters"
	b.gallery.stick_at = 0; b.gallery.stick_scroll(1.0, 0.1)
	check(b.gallery.chapter_start == 2, "stick scrolls the chapter strip")

	# Stereo films show only the left eye of each server still.
	var still := Image.create_empty(320, 160, false, Image.FORMAT_RGBA8); still.fill(Color.BLUE); still.fill_rect(Rect2i(0, 0, 160, 160), Color.RED)
	var key: String = b._request_image_key(b._image_request(b.gallery.chapter_picture(markers[0])))
	b.textures[key] = ImageTexture.create_from_image(still)
	b.gallery.chapter_start = 0; b.detail.width = 4096; b.detail.height = 2048; menu.refresh()
	var shown: Texture2D = _buttons(menu, Gallery.CHAPTER, 1)[0].hover_picture.material_override.get_shader_parameter("picture")
	check(shown.get_size() == Vector2(160, 160) and shown.get_image().get_pixel(80, 80).is_equal_approx(Color.RED), "2:1 VR chapter still is cropped to the left eye")
	b.detail.width = 1920; b.detail.height = 1080; menu.refresh()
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
