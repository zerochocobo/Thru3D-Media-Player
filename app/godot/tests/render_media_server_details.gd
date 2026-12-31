extends SceneTree
## Emby, Stash and XBVR side by side, in both layouts: home, wall, detail, synopsis and full info.
## MEDIA_DETAIL_OUT names the output folder; MEDIA_DETAIL_OLD=1 draws with the old capabilities.
const Menu := preload("res://scripts/modern_ui/library.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const I18n := preload("res://scripts/i18n.gd")
var menu: Node
var platform: Object
var browser: RefCounted
var viewport: SubViewport
var output := ""

func _initialize() -> void: call_deferred("_run")

## A made-up picture: a sky, two ridges and a sun, so cropping and stretching both show.
static func picture(size: Vector2i, hue: float) -> Texture2D:
	var image := Image.create(size.x, size.y, false, Image.FORMAT_RGB8)
	var sun := Vector2(size.x * 0.68, size.y * 0.30)
	for y in size.y:
		for x in size.x:
			var v := float(y) / size.y; var u := float(x) / size.x
			var color := Color.from_hsv(hue, 0.35 + v * 0.2, 0.85 - v * 0.35)
			if Vector2(x, y).distance_to(sun) < size.y * 0.09: color = Color(1.0, 0.93, 0.75)
			if v > 0.62 + sin(u * 7.0 + hue * 9.0) * 0.07: color = Color.from_hsv(hue + 0.05, 0.5, 0.42)
			if v > 0.80 + sin(u * 4.0 + 2.0) * 0.05: color = Color.from_hsv(hue + 0.1, 0.55, 0.24)
			image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)

static func scene(i: int) -> Dictionary:
	var titles := ["山川与湖泊 · 全景旅程", "海岸晨光", "雨后的温室", "Letters from the Northern Mountains, extended director's cut", "城市夜行", "雪线之上"]
	return {"id": str(i + 1), "title": titles[i % titles.size()], "uri": "medialib://preview/scene/%d" % (i + 1), "kind": "video",
		"basename": "scene_%02d_180_sbs.mp4" % (i + 1), "duration_ms": 2645000 + i * 151000, "width": 7680, "height": 3840, "rating": 86, "year": 2026}

## What MediaLibraryPresentation.still adds to a Stash or XBVR scene.
static func still(node: Dictionary) -> Dictionary:
	var image := {"id": node.id, "image_type": "Thumb", "image_index": 0, "image_tag": "r"}
	return node.merged({"has_cover": true, "cover_image": image, "image_variants": {"Thumb": image, "Backdrop": image}}, true)

static func film(provider: String) -> Dictionary:
	var result := scene(0)
	result.description = "旅途从群山之间开始，穿过宁静的湖泊与古老的森林。镜头跟着一支小队走过四季，记录他们在高原上的营地、风雪和清晨。\n".repeat(4)
	result.tags = []
	for name in ["自然风光", "高山", "湖泊", "180°", "航拍", "纪录", "8K", "清晨", "徒步", "营地", "冬季", "Behind the scenes"]: result.tags.append({"id": "t" + name, "name": name})
	result.performers = []
	for name in ["林一", "Maria Olsen", "陈远", "J. Ström"]: result.performers.append({"id": "p" + name, "name": name})
	result.markers = []
	for i in 6: result.markers.append({"position_ms": i * 412000, "title": ["起点", "湖畔", "森林", "营地", "风雪", "日出"][i]})
	if provider == "emby":
		result.actors = result.performers
		var primary := {"id": "1", "image_type": "Primary", "image_index": 0, "image_tag": "p"}
		var art := {"id": "1", "image_type": "Backdrop", "image_index": 0, "image_tag": "b"}
		result.merge({"image_variants": {"Primary": primary, "Backdrop": art}, "cover_image": primary, "has_cover": true, "images": [art], "backdrops": [art]}, true)
	else:
		result = still(result)
		result.backdrops = [result.cover_image]
		result.studio = {"id": "9", "name": "北岸影像 North Shore"}; result.studios = [result.studio]
		result.actors = []
		for i in result.performers.size():
			var actor: Dictionary = result.performers[i].duplicate()
			if i != 2: actor.cover_image = {"id": "9%d" % i, "image_type": "Performer", "image_index": 0, "image_tag": "f"}
			actor.has_cover = actor.has("cover_image"); result.actors.append(actor)
		if provider == "stash":
			for i in result.markers.size(): result.markers[i].image = {"id": "1", "image_type": "Chapter", "image_index": 70 + i, "image_tag": "r"}
		else: result.images = range(5).map(func(i): return {"id": "1", "image_type": "Screenshot", "image_index": i, "image_tag": "g%d" % i})
	return result

func fill_pictures() -> void:
	# Whatever the page asks for arrives: portrait for Emby posters, landscape for scene stills.
	for _pass in 3:
		var asked: Array = browser._waiting.keys() + browser._redraw_keys.keys() + browser._cover_queue.keys()
		for value in browser.pending.values():
			if value.action == "cover": asked.append(browser._request_image_key(value))
		if asked.is_empty(): return
		for key in asked:
			if browser.textures.has(key): continue
			var portrait: bool = str(key).contains("Performer") or (browser.server.provider == "emby" and str(key).contains("Primary"))
			browser.textures[key] = picture(Vector2i(400, 600) if portrait else Vector2i(1024, 576), fmod(absf(hash(str(key))) * 0.137, 1.0))
		menu.refresh()

func shot(name: String) -> void:
	menu._reset_navigation(); menu.refresh(); fill_pictures(); browser.gallery.settle()
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join(name + ".png"))

func _run() -> void:
	output = OS.get_environment("MEDIA_DETAIL_OUT")
	if output.is_empty(): output = ProjectSettings.globalize_path("res://../../build/output/media-server-details")
	DirAccess.make_dir_recursive_absolute(output)
	I18n.use(OS.get_environment("MEDIA_DETAIL_LANG") if not OS.get_environment("MEDIA_DETAIL_LANG").is_empty() else "zh")
	viewport = SubViewport.new(); viewport.size = Vector2i(1700, 1050); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 44; viewport.add_child(camera)
	menu = Menu.new(); camera.add_child(menu); menu.position = Vector3(-0.14, 0.04, -2)
	platform = Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	browser = menu.server_browser
	var old := OS.get_environment("MEDIA_DETAIL_OLD") == "1"
	for layout in ["modern", "classic"]:
		menu.ui_prefs.layout = layout
		menu.section = Menu.Section.MEDIA_SERVER
		for provider in ["emby", "stash", "xbvr"]:
			browser.cancel(); browser.textures.clear(); browser.covers.clear(); browser.history.clear()
			browser.server = {"id": "preview", "name": {"emby": "Emby · NAS", "stash": "Stash · NAS", "xbvr": "XBVR · NAS"}[provider], "provider": provider}
			var facets := ["tags", "performers", "studios"]
			browser.capabilities = {"facets": facets, "navigation": facets, "filters": ["watched"], "sorts": ["created_at", "title", "date", "rating100"], "search": provider != "xbvr", "favorite_scope": "local"}
			if provider == "emby": browser.capabilities.merge({"home_layout": "libraries", "artwork": true, "navigation": ["genres", "folders"], "favorite_scope": "server"}, true)
			elif not old: browser.capabilities.merge({"home_layout": "libraries", "artwork": true, "cover_shape": "wide"}, true)
			var name: String = layout + "-" + provider
			browser.entries = range(24).map(func(i): return scene(i) if old or provider == "emby" else still(scene(i)))
			browser.total = 1545; browser.home_data = {"recent": browser.entries.slice(0, 4), "resume": [], "libraries": [],
				"latest": [{"library": {"id": "", "title": ""}, "items": browser.entries}]}
			for page in ["home", "scenes", "detail", "metadata"]:
				if page == "home" and provider == "emby": continue
				browser.view = page; browser.query = {"page": 1, "q": "", "sort": "created_at", "direction": "DESC"}
				browser.detail = film(provider) if page in ["detail", "metadata"] else {}
				browser.gallery.detail_page.reset(); browser.gallery.home_page.reset()
				await shot(name + "-" + page)
				if page == "detail" and browser.gallery.rich_detail() and browser.gallery.detail_page.max_scroll() > 0:
					browser.gallery.detail_page.scroll_target = browser.gallery.detail_page.max_scroll()
					await shot(name + "-detail-end")
	menu.free(); platform.free(); viewport.queue_free(); await process_frame
	print("media server details rendered")
	quit()
