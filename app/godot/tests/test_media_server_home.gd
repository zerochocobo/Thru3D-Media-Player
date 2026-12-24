extends SceneTree
## Media server home (2026-12-02): banner, "Latest" rows, vertical scroll by section, row clicks.
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Gallery := preload("res://scripts/media_server_gallery.gd")
const Home := preload("res://scripts/media_server_home.gd")
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)
func _initialize() -> void: call_deferred("_run")
func request_id(b: RefCounted, action: String) -> int:
	for id in b.pending:
		if b.pending[id].action == action: return id
	return -1
func visible_targets(menu: Node, low: int, high: int) -> Array:
	return menu._buttons.filter(func(button): return button.target >= low and button.target < high and button.node.is_visible_in_tree()).map(func(button): return button.target)
func item(id: String, backdrop: bool, container := false) -> Dictionary:
	var variants := {"Primary": {"id": id, "image_type": "Primary", "image_tag": "p"}}
	if backdrop: variants.Backdrop = {"id": id, "image_type": "Backdrop", "image_index": 0, "image_tag": "b"}
	return {"id": id, "uri": "medialib://profile/scene/" + id, "title": "Film " + id, "year": 2026, "duration_ms": 5400000,
		"description": "Overview of " + id, "image_variants": variants, "cover_image": variants.Primary, "has_cover": true, "container": container, "kind": "container" if container else "video"}

func _run() -> void:
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser; b.server = {"id": "profile", "name": "NAS", "provider": "emby"}; b.open_home()
	var libraries: Array = []
	for i in 3: libraries.append({"id": "lib%d" % i, "title": "Library %d" % i, "collection_type": "movies" if i == 0 else "tvshows", "has_cover": false})
	platform.answer(request_id(b, "home"), {"capabilities": {"home_layout": "libraries", "artwork": true, "navigation": [], "home_latest": true}, "libraries": libraries})
	var latest_id := request_id(b, "home_latest")
	check(latest_id > 0 and not b.busy and b.view == "home", "Home asks for each library's newest items in the background")
	check(menu._buttons.filter(func(button): return button.target == Home.HERO_OPEN).is_empty(), "No banner before the newest items arrive")
	var films: Array = []; var series: Array = []
	for i in 12: films.append(item("f%d" % i, i % 3 != 2))
	for i in 9: series.append(item("s%d" % i, false, true))
	platform.answer(latest_id, {"latest": [{"library": libraries[0], "items": films}, {"library": libraries[1], "items": series}, {"library": libraries[2], "items": []}]})
	var home: RefCounted = b.gallery.home_page
	# The banner's backdrop arrives later and fills the banner in place.
	var backdrop_id := -1
	for id in b.pending:
		if b.pending[id].action == "cover" and b.pending[id].get("image_type", "") == "Backdrop" and b.pending[id].scene_id == "f0": backdrop_id = id
	check(backdrop_id > 0 and int(b.pending[backdrop_id].max_width) == 1024, "Banner requests its backdrop")
	# EmbyClient.image accepts 64–1024 wide and rejects the rest as "Invalid server request".
	check(b.pending.values().all(func(req): return req.action != "cover" or (int(req.get("max_width", 512)) >= 64 and int(req.get("max_width", 512)) <= 1024)), "Every cover request stays within the widths the server client accepts")
	var still := Image.create(64, 36, false, Image.FORMAT_RGB8); still.fill(Color(0.8, 0.2, 0.2))
	var still_path := OS.get_user_data_dir().path_join("home_backdrop_test.png"); still.save_png(still_path)
	if backdrop_id > 0: platform.answer(backdrop_id, {"path": still_path})
	for frame in 30:
		b.poll(); await process_frame
		if home.hero.picture.material_override.albedo_texture != null: break
	check(home.hero.picture.material_override.albedo_texture != null, "Banner backdrop fills in place when it arrives")
	# A wide still on a portrait poster card fills the card, cropped to its centre.
	var poster_id := -1
	for id in b.pending:
		if b.pending[id].action == "cover" and b.pending[id].get("image_type", "") == "Primary" and b.pending[id].scene_id == "f0": poster_id = id
	if poster_id > 0: platform.answer(poster_id, {"path": still_path})
	var card: Dictionary = {}
	for frame in 30:
		b.poll(); await process_frame
		var found: Array = menu._buttons.filter(func(button): return button.target == Home.LATEST and button.has("hover_picture"))
		if not found.is_empty(): card = found[0]; break
	var crop: Variant = card.hover_picture.material_override.get_shader_parameter("crop") if not card.is_empty() else null
	var shown: Vector2 = card.hover_picture.material_override.get_shader_parameter("image_size") if not card.is_empty() else Vector2.ZERO
	check(crop is Vector4 and crop.z < 0.5 and is_equal_approx(crop.w, 1.0) and is_equal_approx(crop.x, (1.0 - crop.z) / 2) and is_equal_approx(shown.x / shown.y, 0.167 / 0.256),
		"Row cards fill their frame with the picture's centre instead of letterboxing")
	check(home.latest().size() == 2, "Empty libraries make no row")
	check(home.slides().size() == Home.HERO_SLIDES and home.slides().all(func(slide): return slide.image_variants.has("Backdrop")), "Banner takes up to eight newest films that have a backdrop")
	check(not menu._buttons.filter(func(button): return button.target == Home.HERO_OPEN).is_empty(), "Banner shows once the newest items arrive")
	check(home.hero.title.text == "Film f0" and home.hero.overview.text.contains("Overview of f0"), "Banner shows the first film's title and overview")
	home.action(Home.HERO_NEXT)
	check(home.hero_index == 1 and home.hero.title.text == "Film f1", "Banner arrow shows the next film in place")
	# Dragging the banner: the backdrop follows the ray one to one and the next film slides in beside it.
	var centre: Vector3 = menu.to_local(home.hero.plate.node.global_position) + Vector3(0, 0.05, 0)
	var aim := func(offset: float) -> Array:
		var at: Vector3 = menu.to_global(centre + Vector3(offset, 0, 0))
		var from: Vector3 = menu.to_global(centre + Vector3(offset, 0, 1))
		return [from, (at - from).normalized()]
	var area: Vector2 = home.hero.area
	var ray: Array = aim.call(0.0)
	check(home.press("right", ray[0], ray[1], true), "The banner takes a press")
	for offset in [-0.03, -0.08, -0.204]:
		ray = aim.call(offset); home.move("right", ray[0], ray[1], true)
	var picture_mesh: QuadMesh = home.hero.picture.mesh
	var beside_mesh: QuadMesh = home.hero.beside.mesh
	check(home.hero_index == 1 and absf(float(home.hero.slide) - 0.15) < 0.002 and absf(picture_mesh.size.x - area.x * 0.85) < 0.002
		and home.hero.beside.visible and int(home.hero.beside_index) == 2 and absf(beside_mesh.size.x - area.x * 0.15) < 0.002
		and absf(beside_mesh.center_offset.x - area.x * 0.425) < 0.002 and not home.hero.title.visible and not home.hero.play.node.visible,
		"Dragging left moves the backdrop with the ray and slides the next film in from the right")
	ray = aim.call(5.0) # Off the panel on release: the last drag sample still counts.
	home.release("right", ray[0], ray[1], true)
	check(home.hero_index == 1 and float(home.hero.slide_to) == 1.0, "A release past the threshold glides on to the next film")
	for frame in 60:
		home.tick(1.0 / 72.0)
		if home.hero_index == 2: break
	check(home.hero_index == 2 and float(home.hero.slide) == 0.0 and not home.hero.beside.visible and home.hero.title.visible and home.hero.play.node.visible
		and absf(picture_mesh.size.x - area.x) < 0.001 and home.hero.title.text == str(home.slides()[2].title), "The glide ends on the next film with its words back")
	# A short drag back to the right springs back; a whole width turns during the drag.
	ray = aim.call(0.0); home.press("right", ray[0], ray[1], true)
	for offset in [0.03, 0.05]:
		ray = aim.call(offset); home.move("right", ray[0], ray[1], true)
	check(float(home.hero.slide) < 0.0 and int(home.hero.beside_index) == 1 and absf(beside_mesh.center_offset.x + area.x * (0.5 + float(home.hero.slide) / 2)) < 0.002, "Dragging right shows the previous film on the left")
	home.release("right", ray[0], ray[1], true); home.settle()
	check(home.hero_index == 2 and float(home.hero.slide) == 0.0 and not home.hero.beside.visible, "A short drag springs back")
	ray = aim.call(0.0); home.press("right", ray[0], ray[1], true)
	for offset in [-0.3, -0.7, -1.1, -1.40]:
		ray = aim.call(offset); home.move("right", ray[0], ray[1], true)
	check(home.hero_index == 3 and float(home.hero.slide) > 0.0 and float(home.hero.slide) < 0.1, "A drag of a whole width turns the slide while the trigger is held")
	for offset in [-1.38, -1.37]:
		ray = aim.call(offset); home.move("right", ray[0], ray[1], true)
	home.release("right", ray[0], ray[1], true); home.settle()
	check(home.hero_index == 3 and float(home.hero.slide) == 0.0, "A slow small rest after the turn settles where it is")
	check(menu._max_scroll() == 0 and home.max_scroll() > 0, "The home scrolls itself, not the menu's list")
	# Vertical: the stick steps a section at a time and rows below come into view.
	var before := visible_targets(menu, Home.LATEST + 100, Home.LATEST + 200)
	check(before.is_empty(), "The second Latest row starts below the window")
	for i in 4:
		home.stick_at = 0; menu.stick_scroll(-1.0, 0.1)
	home.settle()
	check(home.scroll_target > 0.0 and absf(home.scroll_target - home.max_scroll()) < 0.001, "Stick down reaches the end of the page")
	check(visible_targets(menu, Home.LATEST + 100, Home.LATEST + 200).size() == 7, "Seven posters of the series row show at the end")
	check(menu._buttons.filter(func(button): return button.target == Home.HERO_OPEN)[0].node.is_visible_in_tree() == false, "The banner hides once scrolled away")
	home.stick_at = 0; menu.stick_scroll(1.0, 0.1); home.settle()
	check(home.scroll_target < home.max_scroll(), "Stick up steps back a section")
	# Rows glide sideways without a page redraw.
	var list_before: Node = home.column
	home.action(Home.STRIP_ARROWS + 1)
	home.settle()
	check(home.column == list_before and home.latest_starts.get("lib0", 0) == 1, "A row arrow glides the row without redrawing the page")
	# Clicks: films open their detail, series open as folders, "All" opens the library newest first.
	b.gallery.action(Home.LATEST + 3)
	var detail := request_id(b, "detail")
	check(detail > 0 and platform.requests[detail].scene_id == "f3", "A newest film opens its detail")
	b.back(); b.open_home(); platform.answer(request_id(b, "home"), {"capabilities": {"home_layout": "libraries", "artwork": true, "navigation": [], "home_latest": true}, "libraries": libraries})
	platform.answer(request_id(b, "home_latest"), {"latest": [{"library": libraries[0], "items": films}, {"library": libraries[1], "items": series}]})
	b.gallery.action(Home.LATEST + 100 + 2)
	var browse := request_id(b, "browse")
	check(browse > 0 and platform.requests[browse].mode == "folders" and platform.requests[browse].parent_id == "s2" and b.library_id == "lib1", "A newest series opens as a folder in its library")
	b.back(); b.open_home(); platform.answer(request_id(b, "home"), {"capabilities": {"home_layout": "libraries", "artwork": true, "navigation": [], "home_latest": true}, "libraries": libraries})
	platform.answer(request_id(b, "home_latest"), {"latest": [{"library": libraries[0], "items": films}]})
	b.gallery.action(Home.LATEST_ALL)
	browse = request_id(b, "browse")
	check(browse > 0 and platform.requests[browse].sort == "created_at" and platform.requests[browse].direction == "DESC" and b.library_id == "lib0", "All opens the library sorted newest first")
	# A series in the banner: its button and the banner itself open its episodes; there is nothing to play in it.
	var show := item("show", true, true); show.erase("uri")
	for target in [Home.HERO_PLAY, Home.HERO_OPEN]:
		b.back(); b.open_home(); platform.answer(request_id(b, "home"), {"capabilities": {"home_layout": "libraries", "artwork": true, "navigation": [], "home_latest": true}, "libraries": libraries})
		platform.answer(request_id(b, "home_latest"), {"latest": [{"library": libraries[0], "items": []}, {"library": libraries[1], "items": [show]}]})
		check(b.gallery.home_page.slides().size() == 1 and b.gallery.home_page.hero.play.node.get_child(0).text == preload("res://scripts/i18n.gd").t("Open"), "The banner's button says Open for a series")
		b.gallery.action(target)
		browse = request_id(b, "browse")
		check(browse > 0 and platform.requests[browse].mode == "folders" and platform.requests[browse].parent_id == "show" and b.library_id == "lib1", "The banner opens a series as a folder in its library")
	# Whatever else asks to play a series without an address opens it instead.
	var sent: Array = []; menu.chosen.connect(func(uri, _title): sent.append(uri))
	b._play(show, -1)
	browse = request_id(b, "browse")
	check(sent.is_empty() and browse > 0 and platform.requests[browse].parent_id == "show", "Playing a series without an address opens it")
	# A server without the newest-items request (Plex) keeps libraries and history only.
	b.open_home(); platform.answer(request_id(b, "home"), {"capabilities": {"home_layout": "libraries", "artwork": true, "navigation": []}, "libraries": libraries})
	check(request_id(b, "home_latest") < 0 and b.gallery.home_page.slides().is_empty(), "Servers without newest rows ask nothing and show no banner")
	menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("Media server home checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
