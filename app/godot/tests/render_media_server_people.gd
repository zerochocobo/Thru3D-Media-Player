extends SceneTree
## Pictures of the starred performers of a media server, in both layouts: the list, the empty tab, the films
## beside it and a performer's page. Nothing on the line above the covers may touch its neighbour.
## User args: classic or modern draws one layout only.
const Classic := preload("res://scripts/library_menu.gd")
const Modern := preload("res://scripts/modern_ui/library.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const PAGES := ["people", "people_empty", "films", "person", "person_starred"]
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/media-server-people")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1600, 1000); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 66; viewport.add_child(camera)
	var wanted := OS.get_cmdline_user_args()
	for layout in ["classic", "modern"]:
		if not wanted.is_empty() and layout not in wanted: continue
		await _draw(layout, camera, viewport, output)
	viewport.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Media server people render: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _draw(layout: String, camera: Camera3D, viewport: SubViewport, output: String) -> void:
	var menu: Node3D = (Modern if layout == "modern" else Classic).new(); camera.add_child(menu)
	if layout == "modern": menu.ui_prefs.layout = "modern"
	check(menu._modern_finish() == (layout == "modern"), "The layout drawn is " + layout)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle(); menu.section = menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser; b.server = {"id": "profile", "name": "Emby · NAS", "provider": "emby"}
	b.display_preferences = {"profile": {"mode": "poster", "size": 1}}
	b.capabilities = {"home_layout": "libraries", "artwork": true, "navigation": ["genres", "tags", "folders"], "facets": ["performers"], "favorite_scope": "server",
		"sorts": ["created_at", "title"], "search": true, "favorite_people": true}
	var people: Array = []; var films: Array = []
	for i in 14:
		var portrait := {"id": "p%d" % i, "image_type": "Primary", "image_index": 0, "image_tag": "t"}
		var name: String = ["Mira Holloway", "林之远", "Alexandrina Castellanos-Whitmore", "佐野 遥", "Theo Brandt"][i % 5]
		# Every fifth has no portrait on the server.
		people.append({"id": "p%d" % i, "name": name, "title": name, "kind": "person", "favorite": true, "has_cover": i % 5 != 4}.merged({"cover_image": portrait} if i % 5 != 4 else {}))
		films.append({"id": "f%d" % i, "title": ["海的尽头", "Letters from the Mountains", "雨后温室"][i % 3], "kind": "video", "year": 2018 + i % 7, "has_cover": true,
			"cover_image": portrait.merged({"id": "f%d" % i}, true)})
	for node in people + films:
		if node.has_cover: b.textures[b._request_image_key(b._image_request(b.display_node(node, "poster")))] = _portrait(hash(node.id))
	for language in ["zh", "en", "de", "es", "ja", "ko", "zh_Hant"]:
		preload("res://scripts/i18n.gd").use(language)
		for page in PAGES:
			b.view = "scenes"; b.history.clear(); b.people.person = {}
			b.query = {"page": 1, "q": "", "favorites": true}
			b.entries = [] if page == "people_empty" else films
			if page.begins_with("people"):
				b.query.mode = "people"
				if page == "people": b.entries = people
			if page.begins_with("person"):
				b.query = {"page": 1, "q": "", "performers": ["p2"], "all_libraries": true}
				b.labels = {"performers/p2": people[2].name}; b.actor_name = people[2].name
				b.people.person = {"id": "p2", "name": people[2].name, "favorite": page == "person_starred"}
			b.total = b.entries.size(); b.loaded_page = 1; b.end_reached = true
			menu.status = ""; menu._reset_navigation(); menu.refresh()
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join("%s-%s-%s.png" % [layout, language, page]))
			_check_line(menu, b, "%s/%s/%s" % [layout, language, page])
	menu.free(); platform.free()

## The tabs or the performer, then sort, views, size and filter: one line, none over another, every caption in its button.
func _check_line(menu: Node3D, b: RefCounted, place: String) -> void:
	var line: Array = menu._buttons.filter(func(item): return absf(item.rect.get_center().y - 0.365) < 0.02 and item.node.is_visible_in_tree())
	check(line.size() == (2 if place.contains("/people") else 8 if place.ends_with("films") else 7), place + ": what the line offers, " + str(line.size()))
	for item in line:
		var caption: Label3D = item.node.get_child(0)
		if not caption.text.is_empty(): check(caption.get_aabb().size.x <= item.rect.size.x + 0.002, "%s: %s fits its button" % [place, caption.text])
		for other in line:
			if other.target > item.target: check(not item.rect.grow(-0.001).intersects(other.rect.grow(-0.001)), "%s: %d and %d apart" % [place, item.target, other.target])
	for label in menu._labels:
		if not is_instance_valid(label) or label.get_parent() != menu or absf(label.position.y - 0.365) > 0.02: continue
		var box: AABB = label.get_aabb()
		for item in line: check(not Rect2(label.position.x + box.position.x, label.position.y - 0.01, box.size.x, 0.02).intersects(item.rect), "%s: the name keeps clear of %d" % [place, item.target])

## A flat backdrop with a head and shoulders: enough to judge the framing by.
static func _portrait(seed_value: int) -> ImageTexture:
	var picture := Image.create(200, 300, false, Image.FORMAT_RGB8)
	var tone := Color.from_hsv(posmod(seed_value, 360) / 360.0, 0.35, 0.55)
	for y in 300:
		for x in 200:
			var head := Vector2((x - 100) / 42.0, (y - 115) / 55.0).length() < 1.0
			var body := Vector2((x - 100) / 85.0, (y - 300) / 115.0).length() < 1.0
			picture.set_pixel(x, y, tone.lightened(0.45) if head else tone.darkened(0.35) if body else tone.darkened(y / 900.0))
	return ImageTexture.create_from_image(picture)
