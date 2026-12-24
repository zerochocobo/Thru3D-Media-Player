extends SceneTree
const EpisodeFixture := preload("res://tests/test_emby_episode_picker.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Test := preload("res://tests/test_media_server_browser.gd")
const Capture := preload("res://scripts/menu_composition.gd")
const Display := preload("res://scripts/xr_display.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Palette := preload("res://scripts/ui_theme.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")

func _hover_material(button: Dictionary) -> ShaderMaterial:
	return button.hover_picture.material_override if button.has("hover_picture") else button.node.material_override

func _hover_pixel(button: Dictionary, camera: Camera3D) -> Vector2i:
	if button.has("hover_picture"):
		var picture: MeshInstance3D = button.hover_picture
		var size: Vector2 = picture.material_override.get_shader_parameter("image_size")
		return Vector2i(camera.unproject_position(picture.to_global(Vector3(0, size.y * 0.5 + 0.0015, 0))))
	return Vector2i(camera.unproject_position(button.node.to_global(Vector3(-button.rect.size.x / 2 + 0.0015, 0, 0))))

func _check_hover_sweep(menu: Node, page: String, viewport: SubViewport, camera: Camera3D, output: String) -> void:
	var sample := {}; var visited := 0
	for button in menu._buttons:
		if not button.node is MeshInstance3D or not button.node.is_visible_in_tree(): continue
		var material = button.node.material_override
		if not material is ShaderMaterial or material.shader not in [menu.SURFACE, menu.server_browser.gallery.BUTTON_OUTLINE]: continue
		if not button.enabled:
			menu._hover["right_hand"] = button.target; menu._update_highlights()
			check(not _hover_material(button).get_shader_parameter("hovered"), "Disabled controls cannot light up: " + page)
			continue
		var pose: Transform3D = button.node.global_transform
		var colors := {}
		for child in button.node.get_children():
			if child is Label3D: colors[child] = child.modulate
			elif child is MeshInstance3D and child.material_override is StandardMaterial3D: colors[child] = child.material_override.albedo_color
		menu.update_pointer("right_hand", pose.origin + pose.basis.z * 0.3, -pose.basis.z, true)
		check(menu._hover.get("right_hand") == button.target, "Ray reaches media control: %s/%d" % [page, button.target])
		check(_hover_material(button).get_shader_parameter("hovered"), "Ray gives visible feedback: %s/%d" % [page, button.target])
		if button.has("hover_picture"):
			check(not material.get_shader_parameter("hovered"), "Image feedback leaves the card frame quiet: " + page)
		check(button.node.global_transform == pose, "Hover keeps hit geometry stable: " + page)
		for child in colors:
			var color: Color = child.modulate if child is Label3D else child.material_override.albedo_color
			check(color == colors[child], "Hover preserves caption/icon ink: %s/%d" % [page, button.target])
		visited += 1
		# Prefer a picture card so the GPU check covers images obscuring the plate.
		if sample.is_empty() or (button.rect.size.y > 0.15 and button.rect.size.x > 0.20): sample = button
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)
	check(visited > 0, "Media page has inspected interactions: " + page)
	for button in menu._buttons:
		if button.node is MeshInstance3D and button.node.material_override is ShaderMaterial:
			if button.node.material_override.shader in [menu.SURFACE, menu.server_browser.gallery.BUTTON_OUTLINE]:
				check(not _hover_material(button).get_shader_parameter("hovered"), "Tracking loss clears feedback: " + page)
	await process_frame; await RenderingServer.frame_post_draw
	var before := viewport.get_texture().get_image()
	var pose: Transform3D = sample.node.global_transform
	menu.update_pointer("right_hand", pose.origin + pose.basis.z * 0.3, -pose.basis.z, true)
	var signals := [0]; var on_change := func(): signals[0] += 1
	menu.composition_changed.connect(on_change)
	for i in 10: menu.update_pointer("right_hand", pose.origin + pose.basis.z * 0.3, -pose.basis.z, true)
	check(signals[0] == 0, "Steady hover does not request continuous repaint: " + page)
	menu.composition_changed.disconnect(on_change)
	await process_frame; await RenderingServer.frame_post_draw
	var after := viewport.get_texture().get_image()
	var edge := _hover_pixel(sample, camera)
	var delta := 0.0
	for x in range(-2, 3):
		for y in range(-2, 3):
			var a := after.get_pixelv(edge + Vector2i(x, y)); var b := before.get_pixelv(edge + Vector2i(x, y))
			delta = maxf(delta, maxf(absf(a.r-b.r), maxf(absf(a.g-b.g), absf(a.b-b.b))))
	# A poster can match a theme's paper at the single edge probe. In new
	# palettes also measure actual changed pixels inside that card, excluding tips.
	check(delta > 0.12 or (Palette.current != Palette.DEFAULT and _card_hover_pixels(before, after, sample, camera) > 40), "Hover feedback is visible in rendered pixels: " + page)
	after.save_png(output.path_join("hover-" + page + ".png"))
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)

func _card_hover_pixels(before: Image, after: Image, button: Dictionary, camera: Camera3D) -> int:
	var low := Vector2(INF, INF); var high := Vector2(-INF, -INF)
	for x in [-0.5, 0.5]:
		for y in [-0.5, 0.5]:
			var point := camera.unproject_position(button.node.to_global(Vector3(button.rect.size.x*x, button.rect.size.y*y, 0)))
			low = low.min(point); high = high.max(point)
	var area := Rect2i(Vector2i(low.floor()), Vector2i((high-low).ceil())).intersection(Rect2i(Vector2i.ZERO, after.get_size()))
	var count := 0
	for y in range(area.position.y, area.end.y, 2):
		for x in range(area.position.x, area.end.x, 2):
			var a := before.get_pixel(x,y); var b := after.get_pixel(x,y)
			if maxf(absf(a.r-b.r),maxf(absf(a.g-b.g),absf(a.b-b.b))) > 0.035: count += 1
	return count

## The detail page's Play is a hollow outline over the artwork: bright edge, see-through centre.
func _check_play_outline(image: Image, camera: Camera3D, menu: Node) -> void:
	var play: Array = menu._buttons.filter(func(button): return button.target == Browser.ACTION + 30 and button.node.is_visible_in_tree())
	check(play.size() == 1, "Detail page shows one Play button")
	if play.size() != 1: return
	var size: Vector2 = play[0].rect.size
	var border := Vector2i(camera.unproject_position(play[0].node.to_global(Vector3(-size.x * 0.25, size.y / 2 - 0.0015, 0))))
	var brightness := 0.0
	for x in range(-1, 2):
		for y in range(-1, 2):
			var color := image.get_pixelv(border + Vector2i(x, y))
			brightness = maxf(brightness, maxf(color.r, maxf(color.g, color.b)))
	check(brightness > 0.35, "Play outline remains visible over detail artwork")
	var inside := image.get_pixelv(Vector2i(camera.unproject_position(play[0].node.to_global(Vector3(size.x * 0.35, 0, 0)))))
	if Palette.light():
		var background := Palette.color("panel")
		check(Vector3(inside.r, inside.g, inside.b).distance_to(Vector3(background.r, background.g, background.b)) < 0.12, "Play outline keeps its centre transparent over light artwork")
	else:
		check(maxf(inside.r, maxf(inside.g, inside.b)) < 0.20, "Play outline keeps its centre transparent over dark artwork")

func _check_native_hover(capture: Node, menu: Node, page: String, output: String) -> void:
	var target: int = Menu.ROW_BASE if page == "scenes" else (menu.server_browser.gallery.PART + 1 if page == "detail_favorite" else Browser.ACTION + 170)
	if page == "settings": target = Browser.ACTION + 183
	if page == "home_horizontal": target = menu.server_browser.gallery.LIBRARY + 8
	if page == "home_vertical": target = menu.server_browser.gallery.home_page.LATEST + 100
	if page == "episode_jump": target = menu.server_browser.episodes.CELL + 24
	if page == "episode_pad": target = menu.server_browser.episodes.ACCEPT
	var button: Dictionary = menu._buttons.filter(func(item): return item.target == target)[0]
	var hit_slots: Array = capture.slots.filter(func(item): return item.used and item.nodes.has(button.node))
	check(not hit_slots.is_empty() and button.node.is_visible_in_tree(), "Visible button belongs to a captured plane: " + page)
	if hit_slots.is_empty() or not button.node.is_visible_in_tree(): return
	var slot: Dictionary = hit_slots[0]
	var pixel := _hover_pixel(button, slot.camera)
	var before: Image = slot.raw.get_texture().get_image()
	var pixels: Array = capture.slots.map(func(item): return item.raw.size)
	var tip = menu._tips.get(target); menu._tips.erase(target) # Test feedback independently of the existing tooltip layer.
	var pose: Transform3D = button.node.global_transform
	menu.update_pointer("right_hand", pose.origin + pose.basis.z*0.3, -pose.basis.z, true)
	capture.update(); await process_frame; await RenderingServer.frame_post_draw
	capture.update(); await process_frame; await RenderingServer.frame_post_draw
	var after: Image = slot.raw.get_texture().get_image(); var delta := 0.0
	for x in range(-2, 3):
		for y in range(-2, 3):
			var a := after.get_pixelv(pixel+Vector2i(x, y)); var b := before.get_pixelv(pixel+Vector2i(x, y))
			delta = maxf(delta, maxf(absf(a.r-b.r), maxf(absf(a.g-b.g), absf(a.b-b.b))))
	check(delta > 0.12, "Native capture visibly highlights the ray target: " + page)
	var repaints: int = capture.repaints
	for i in 8:
		menu.update_pointer("right_hand", pose.origin + pose.basis.z*0.3, -pose.basis.z, true)
		capture._painted_ms = 0; capture.update()
		await process_frame; await RenderingServer.frame_post_draw
	check(capture.repaints == repaints, "Native stationary hover remains cached: " + page)
	check(capture.slots.map(func(item): return item.raw.size) == pixels, "Hover does not allocate larger capture textures: " + page)
	after.save_png(output.path_join("native-hover-" + page + ".png"))
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)
	if tip != null: menu._tips[target] = tip

func _check_artwork_capture(capture: Node, menu: Node) -> void:
	var art = menu.server_browser.backdrop
	check(art.surface == menu._backdrop, "Detail artwork owns the panel fill; no competing panel quad")
	var original: Texture2D = art.current
	for overlay in [false, true]:
		menu.set_scene_overlay(overlay)
		for tint in [Color.RED, Color.BLUE]:
			var image := Image.create(2, 2, false, Image.FORMAT_RGB8); image.fill(tint)
			var material: ShaderMaterial = menu._backdrop.material_override
			material.set_shader_parameter("picture", ImageTexture.create_from_image(image))
			material.set_shader_parameter("transition", 0.0)
			menu.composition_changed.emit(); capture.update()
			await process_frame; await RenderingServer.frame_post_draw
			capture.update(); await process_frame; await RenderingServer.frame_post_draw
			var slot: Dictionary = capture.slots.filter(func(item): return item.used and item.nodes.has(menu._backdrop))[0]
			var pixel := Vector2i(slot.camera.unproject_position(menu.to_global(Vector3(0.75, 0.54, 0))))
			var color: Color = slot.raw.get_texture().get_image().get_pixelv(pixel)
			if Palette.light():
				var expected := Palette.color("panel").lerp(tint, 0.045)
				check(Vector3(color.r, color.g, color.b).distance_to(Vector3(expected.r, expected.g, expected.b)) < 0.06,
					"Light artwork preserves theme text contrast, overlay=%s tint=%s" % [overlay, tint])
			else:
				check(color.r > color.b + 0.15 if tint == Color.RED else color.b > color.r + 0.15,
					"Artwork remains visible in actual capture, overlay=%s tint=%s" % [overlay, tint])
		menu._backdrop.material_override.set_shader_parameter("picture", original)
	menu.set_scene_overlay(false)
	menu.composition_changed.emit(); capture.update()
	await process_frame; await RenderingServer.frame_post_draw

func _check_detail_text(menu: Node, page: String, language: String) -> void:
	var b: RefCounted = menu.server_browser
	if page in ["detail_long", "detail_title"]:
		var more: Array = menu._buttons.filter(func(item): return item.target == Browser.ACTION + 56)
		var expected: String = {"zh": "更多", "zh_Hant": "更多", "ja": "もっと見る", "en": "More"}[language]
		check(more.size() == 1 and more[0].node.get_children().any(func(node): return node is Label3D and node.text == expected),
			"Synopsis disclosure uses the visible localized label: " + language)
	if page == "detail_title":
		var header: Node3D = b.gallery.detail_page.sections[0].node
		var titles: Array = header.get_children().filter(func(label): return label is Label3D and label.font_size == b.gallery.DETAIL_TITLE_SIZE * menu.TEXT_RASTER_SCALE)
		var metadata: Array = header.get_children().filter(func(label): return label is Label3D and label.font_size == 16 * menu.TEXT_RASTER_SCALE)
		check(titles.size() == 1 and titles[0].text.count("\n") <= 1, "Long film title takes at most two lines: " + language)
		if titles.size() == 1 and metadata.size() == 1:
			var title: Label3D = titles[0]; var meta: Label3D = metadata[0]
			check(title.get_aabb().size.x <= b.gallery.detail_page.edge_right() - b.gallery.detail_page.text_left() + 0.005, "Larger title stays within its column: " + language)
			check(title.position.y + title.get_aabb().position.y > meta.position.y + meta.get_aabb().end.y + 0.005,
				"Two-line film title clears the metadata: " + language)
	if page in ["overview", "overview_end"]:
		var labels: Array = menu._labels.filter(func(label): return label.position.is_equal_approx(Vector3(-0.46, 0.32, 0.007)))
		check(labels.size() == 1, "Synopsis body is present: " + language + "/" + page)
		if labels.size() == 1:
			var body: Label3D = labels[0]; var box := body.get_aabb()
			check(body.position.y + box.position.y >= -0.48 and body.position.y + box.end.y <= 0.35,
				"Synopsis with larger type and spacing stays inside the reading area: " + language + "/" + page)
			check(body.position.x + box.end.x <= 0.83, "Synopsis lines clear the scroll buttons: " + language)
			if page == "overview_end":
				check(body.text.replace("\n", "").ends_with("End of synopsis." if language == "en" else "简介结束。"),
					"Last synopsis page reaches the final text: " + language)

func _run() -> void:
	var output := OS.get_environment("QUEST_SERVER_PREVIEW_DIR")
	if output.is_empty(): quit(1); return
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1600, 1100); viewport.own_world_3d = true; viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 72; viewport.add_child(camera)
	var menu := Menu.new(); camera.add_child(menu)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser; b.server = {"id": "profile", "name": "Emby · Demo Library", "provider": "emby"}; b.capabilities = Test.CAPS.merged({"home_layout": "libraries", "artwork": true, "sorts": Browser.SORTS}, true); b.library_id = "lib1"; b.total = 250; b.end_reached = false; b.loaded_page = 1
	var capture_detail := {}
	var movies: Array = []
	var names := ["远山来信", "蓝色时刻", "深海回声", "月面航行", "夜行列车", "北境之光", "城市边缘", "荒野之路"]
	for i in 8:
		var node := {"id": str(i + 1), "title": names[i], "basename": names[i] + "_完整文件名_180_SBS_2160p_2026.mp4", "uri": "medialib://profile/scene/%d" % (i + 1), "duration_ms": 6540000, "position_ms": 2322000 if i == 1 else 0, "tags": [{"id": "自然", "name": "自然"}], "genres": [{"id": "纪录", "name": "纪录"}], "markers": [{"title": "起点", "position_ms": 0}, {"title": "山间", "position_ms": 180000}]}
		movies.append(node)
		var image := Image.create(256, 360, false, Image.FORMAT_RGB8)
		var hue := 0.48 + i * 0.055
		for y in 360:
			for x in 256:
				var color := Color.from_hsv(fmod(hue, 1.0), 0.42, 0.40 - float(y) / 1300.0)
				var d := Vector2(x - 140, y - 107).length()
				if d < 65: color = color.lerp(Color.from_hsv(fmod(hue + 0.15, 1.0), 0.21, 0.8), (1.0 - d / 65.0) * 0.8)
				if y > 230 + sin(float(x) / 40.0 + i) * 29: color = color.darkened(0.45)
				image.set_pixel(x, y, color)
		b.textures["profile/%d" % (i + 1)] = ImageTexture.create_from_image(image)
	var libraries: Array = []
	var library_names := ["电影", "剧集", "VR180", "VR360", "纪录片", "动画", "音乐现场", "家庭影像", "短片"]
	for i in library_names.size():
		libraries.append({"id": "lib%d" % (i + 1), "title": library_names[i], "collection_type": "movies", "has_cover": true})
		b.textures["profile/lib%d" % (i + 1)] = b.textures["profile/%d" % (i % 8 + 1)]
	var images: Array = []; var actors: Array = []
	for i in 7:
		var item := {"id": "2", "image_type": "Backdrop", "image_index": i, "image_tag": "demo%d" % i}
		images.append(item)
		var image := Image.create(512, 342 if i % 2 == 0 else 376, false, Image.FORMAT_RGB8)
		for y in image.get_height():
			for x in 512:
				var color := Color.from_hsv(0.49 + i * 0.035, 0.34, 0.52 - float(y) / 900.0)
				if y > 170 + sin(float(x) / 80.0 + i) * 30: color = color.darkened(0.45)
				image.set_pixel(x, y, color)
		var texture := ImageTexture.create_from_image(image)
		for width in [256, 512, 1024]: b.textures[b._request_image_key(b._image_request({"cover_image": item.merged({"max_width": width})}))] = texture
	for i in 6:
		# The last performer has no photo and shows an initial.
		actors.append({"id": "actor%d" % i, "name": ["林雨", "周明", "沈青", "顾川", "陈月", "Ye Xing"][i], "has_cover": i < 5})
		if i < 5: b.textures["profile/actor%d" % i] = b.textures["profile/%d" % (i + 1)]
	b.home_data = {"recent": [], "resume": [], "recent_opened": movies, "libraries": libraries}
	for i in movies.size():
		var movie: Dictionary = movies[i]
		var poster := {"id": str(movie.id), "image_type": "Primary", "image_tag": "poster"}
		var thumb := {"id": str(movie.id), "image_type": "Thumb", "image_tag": "thumb"}
		movie.cover_image = poster; movie.image_variants = {"Primary": poster, "Thumb": thumb}
		for width in [128, 512]:
			b.textures[b._request_image_key(b._image_request({"cover_image": poster.merged({"max_width": width})}))] = b.textures["profile/" + str(movie.id)]
			b.textures[b._request_image_key(b._image_request({"cover_image": thumb.merged({"max_width": width})}))] = b.textures[b._request_image_key(b._image_request({"cover_image": images[i % images.size()].merged({"max_width": 256})}))]
	# Home "Latest" rows and the banner: each film gets a wide backdrop.
	var latest_movies: Array = []
	var latest_series: Array = []
	for i in movies.size():
		var movie: Dictionary = movies[i]
		var backdrop := {"id": str(movie.id), "image_type": "Backdrop", "image_index": 0, "image_tag": "bd"}
		var wide := Image.create(640, 360, false, Image.FORMAT_RGB8)
		var hue := 0.52 + i * 0.07
		for y in 360:
			for x in 640:
				var color := Color.from_hsv(fmod(hue, 1.0), 0.45, 0.55 - float(y) / 1000.0)
				var d := Vector2(x - 430, y - 120).length()
				if d < 90: color = color.lerp(Color.from_hsv(fmod(hue + 0.12, 1.0), 0.2, 0.92), (1.0 - d / 90.0) * 0.85)
				if y > 240 + sin(float(x) / 60.0 + i) * 35: color = color.darkened(0.5)
				wide.set_pixel(x, y, color)
		b.textures[b._request_image_key(b._image_request({"cover_image": backdrop.merged({"max_width": 1024})}))] = ImageTexture.create_from_image(wide)
		var latest_movie: Dictionary = movie.duplicate(true)
		latest_movie.image_variants = movie.image_variants.merged({"Backdrop": backdrop}, true); latest_movie.year = 2026 - i
		latest_movie.description = "当暮色落在城市边缘，一场安静的旅程缓缓展开。沿着群山与海岸，寻找生活中的细微光芒，也寻找迟迟未寄出的那封信。"
		latest_movie.rating = 78 - i
		latest_movies.append(latest_movie)
		latest_series.append(movie.merged({"id": "series%d" % i, "title": names[(i + 3) % names.size()] + "（剧集）", "container": true, "type": "Series"}, true))
		b.textures[b._request_image_key(b._image_request({"cover_image": movie.cover_image.merged({"id": "series%d" % i, "max_width": 512}, true)}))] = b.textures["profile/%d" % ((i + 3) % 8 + 1)]
	for series in latest_series: series.cover_image = series.cover_image.merged({"id": series.id}, true); series.image_variants = {"Primary": series.cover_image}
	var latest := [{"library": libraries[0], "items": latest_movies}, {"library": libraries[1], "items": latest_series}]
	# QUEST_SERVER_PREVIEW_ONLY="zh:detail,detail_images" renders just those (a quick look while iterating).
	var only := OS.get_environment("QUEST_SERVER_PREVIEW_ONLY")
	for language in preload("res://scripts/i18n.gd").ids():
		if not only.is_empty() and language != only.get_slice(":", 0): continue
		preload("res://scripts/i18n.gd").use(language)
		for page in ["servers", "server_settings", "home_settings", "home", "home_drag", "home_scrolled", "home_classic", "home_more", "home_single", "home_recent_more", "home_empty", "scenes", "scenes_small", "scenes_large", "scenes_thumb", "scenes_list", "sort", "facets", "candidates", "folders", "folders_sources", "detail", "episode_groups", "episode_jump", "episode_pad", "detail_favorite", "detail_cd2", "detail_parts_more", "detail_images", "detail_long", "detail_title", "overview", "overview_end", "picture", "filters", "filters_sources", "options", "saved", "search", "favorites"]:
			if not only.is_empty() and not page in only.get_slice(":", 1).split(","): continue
			b.view = page; b.query = {"page": 1, "q": "", "all_tags": true}; b.folder_path.clear(); b.entries = movies.duplicate(true); b.candidates = []; b.detail = {}
			b.sort_query.clear()
			b.episodes.cancel()
			b.episodes.group = {}
			if page.begins_with("episode_"):
				var number := 37 if page == "episode_groups" else 837
				b.view = "detail"
				b.detail = movies[1].merged(EpisodeFixture.episode(number), true)
				b.detail.title = ("Blue Hour" if language == "en" else "蓝色时刻") + " · E%d" % number
				b.detail.has_cover = true
				b.detail.backdrops = images
				b.episodes.group = EpisodeFixture.batch(2, 100) if number == 37 else EpisodeFixture.batch(34, 1000)
				if page == "episode_pad":
					b.episodes.mode = b.episodes.JUMP
					b.episodes.digits = "837"
			b.settings_open = page in ["server_settings", "home_settings"]
			if page == "server_settings": b.view = "servers"
			if page == "sort": b.view = "scenes"; b.sort_query = {"sort": "duration", "direction": "ASC"}
			b.sources_open = page in ["folders_sources", "filters_sources"]; b.keyboard = ""
			if page == "search": b.view = "scenes"; b.keyboard = "search"; b.text = "寻找影片 / Find a movie"
			if page == "filters_sources": b.view = "filters"
			b.display_preferences.profile = {"mode": "list" if page == "scenes_list" else ("thumb" if page == "scenes_thumb" else "poster"), "size": 0 if page == "scenes_small" else (2 if page == "scenes_large" else 1)}
			if page.begins_with("scenes_"): b.view = "scenes"
			b.gallery.detail_start = 1 if page == "detail_images" else 0; b.gallery.overview_start = 0; b.gallery.tag_start = 0
			if page in ["facets", "candidates"]: b.kind = "genres"; b.candidate_total = 33; b.candidates = [{"id": "纪录", "name": "纪录", "count": 18}, {"id": "剧情", "name": "剧情", "count": 22}, {"id": "科幻", "name": "科幻", "count": 12}, {"id": "冒险", "name": "冒险", "count": 6}, {"id": "动画", "name": "动画", "count": 7}, {"id": "自然", "name": "自然", "count": 9}, {"id": "音乐", "name": "音乐", "count": 4}]
			if page in ["folders", "folders_sources"]:
				b.view = "scenes"; b.query.mode = "folders"; b.query.collection_type = "movies"; b.folder_path = [{"id": "a", "title": "资料"}, {"id": "b", "title": "VR"}]
				b.entries = [{"id": "folder1", "title": "蓝色时刻", "type": "Folder", "container": true, "has_cover": false, "child_count": 1}, {"id": "folder2", "title": "深海回声", "type": "Folder", "container": true, "has_cover": true, "child_count": 1, "image_variants": {"Thumb": movies[2].image_variants.Thumb}}, {"id": "folder3", "title": "纪录片合集", "type": "Folder", "container": true, "has_cover": false, "child_count": 10}] + movies.slice(0, 1)
				b._cache_folder_artwork("folder1", {"Thumb": movies[1].image_variants.Thumb})
			b.gallery.library_start = 5 if page == "home_more" else 0
			b.gallery.recent_start = 4 if page == "home_recent_more" else 0
			b.home_data.libraries = [libraries[0].merged({"title": "Movie"}, true)] if page in ["home_single", "home_empty"] else libraries
			b.home_data.recent_opened = [] if page == "home_empty" else movies
			# "Latest" rows come from Emby and Jellyfin; home_classic is a server without them (Plex).
			b.home_data.latest = [] if page in ["home_classic", "home_single", "home_empty"] else latest
			b.gallery.home_page.reset()
			if page.begins_with("home_"): b.view = "home"
			b.library_id = "" if b.view == "home" else "lib1"
			if page in ["detail", "detail_favorite", "detail_cd2", "detail_parts_more", "detail_images", "detail_long", "detail_title", "overview", "overview_end", "picture"]:
				b.detail = movies[1].duplicate(true); b.detail.description = "当暮色落在城市边缘，一场安静的旅程缓缓展开。"
				b.detail.images = images; b.detail.backdrops = images; b.detail.actors = actors; b.detail.year = 2026; b.detail.favorite = page == "detail_favorite"
				if page in ["detail_long", "detail_title", "overview", "overview_end"]:
					b.detail.description = ("Along the mountains and coast, a quiet journey unfolds. We discover the small moments that illuminate everyday life. ".repeat(90) + "End of synopsis.") if language == "en" else ("当暮色落在城市边缘，一场安静的旅程缓缓展开。沿着群山与海岸，寻找生活中的细微光芒。".repeat(90) + "简介结束。")
				if page == "detail_title": b.detail.title = "Letters from the Distant Mountains: A Journey Along the Coast" if language == "en" else "远山来信：沿着群山与海岸寻找生活中的细微光芒与城市记忆"
				b.detail.parts = [movies[1].merged({"title": "蓝色时刻 · cd1", "part_label": "cd1"}, true), movies[2].merged({"title": "蓝色时刻 · cd2", "part_label": "cd2"}, true)]
				if page == "detail_parts_more":
					for i in range(3, 6): b.detail.parts.append(movies[i].merged({"title": "蓝色时刻 · cd%d" % i, "part_label": "cd%d" % i}, true))
				for i in b.detail.parts.size():
					var part_image: Dictionary = images[i].merged({"id": str(b.detail.parts[i].id)}, true)
					b.detail.parts[i].part_image = part_image
					b.textures[b._request_image_key(b._image_request({"cover_image": part_image}))] = b.textures[b._request_image_key(b._image_request({"cover_image": images[i].merged({"max_width": 256})}))]
				b.gallery.part_start = 0; b.gallery.selected_part = 1 if page == "detail_cd2" else 0
				if page in ["detail_favorite", "detail_cd2", "detail_parts_more", "detail_images", "detail_long", "detail_title"]: b.view = "detail"
				if page == "overview_end": b.view = "overview"; b.gallery.overview_start = b.gallery.overview_lines().size() + 10
				if page == "detail_parts_more": b.gallery.part_start = 2
			if page == "favorites": b.view = "scenes"; b.query.favorites = true; b.entries = []; b.total = 0
			else: b.total = 250
			menu._reset_navigation(); menu.refresh()
			if page == "home_scrolled": b.gallery.home_page.step(1); b.gallery.home_page.step(1); b.gallery.home_page.settle()
			# Held mid-drag (a drag capture stops the banner springing back while frames render).
			if page == "home_drag": b.gallery.home_page.capture = {"strip": "hero", "axis": "x"}; b.gallery.home_page.hero.slide = 0.35; b.gallery.home_page._lay_slide()
			# Detail pages share one page object here (no real navigation), so each starts from the top.
			if b.gallery.rich_detail(): b.gallery.detail_page.scroll_to(b.gallery.detail_page.max_scroll() if page == "detail_images" else 0.0); b.gallery.detail_page.settle()
			if page == "detail": capture_detail = b.detail.duplicate(true)
			check(menu._side.visible == (not b.focused() or b.sources_open), "Source navigation follows the explicit choice: " + language + "/" + page)
			if b.media_content() and not b.sorting():
				for item in menu._buttons:
					if not item.node.is_visible_in_tree() or not menu._row_target(int(item.target)): continue
					var center: Vector3 = menu.to_local(item.node.global_position)
					check(center.y + item.rect.size.y / 2 < 0.335, "Content stays below display controls: " + language + "/" + page)
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			_check_detail_text(menu, page, language)
			if page.begins_with("episode_"):
				var picker: Array = menu._buttons.filter(func(btn): return btn.target >= b.episodes.PREV and btn.target <= b.episodes.ACCEPT)
				check(picker.size() == (16 if page == "episode_pad" else 29 if page == "episode_groups" else 33), "Episode picker control count " + page)
				for btn in picker:
					check(btn.node.is_visible_in_tree(), "Whole picker fits below the header " + language + "/" + page)
					var caption: Label3D = btn.node.get_child(0)
					check(caption.get_aabb().size.x <= btn.rect.size.x, "Picker label fits: " + language + "/" + caption.text)
			if page == "detail_favorite": _check_play_outline(viewport.get_texture().get_image(), camera, menu)
			viewport.get_texture().get_image().save_png(output.path_join(language + "-" + page + ".png"))
			if language == "zh" and page in ["home", "scenes", "scenes_thumb", "scenes_list", "detail_favorite", "detail_images", "sort", "server_settings", "home_settings", "folders_sources", "filters", "options", "search"]:
				await _check_hover_sweep(menu, page, viewport, camera, output)
	var capture := Capture.new(); viewport.add_child(capture)
	capture.configure(camera, camera, Display.new(), [menu], false, true); capture.set_process(false)
	b.gallery.detail_page.reset()
	for page in ["scenes", "detail", "detail_favorite", "sources", "sort", "settings"]:
		b.settings_open = page == "settings"
		b.sources_open = page == "sources"; b.keyboard = ""; b.view = "scenes" if page in ["sources", "sort"] else page; b.entries = movies; b.detail = capture_detail; b.display_preferences.profile = {"mode": "poster", "size": 1}; b.sort_query = {"sort": "title", "direction": "DESC"} if page == "sort" else {}; menu.refresh()
		if page == "settings": b.view = "home"; menu.refresh()
		if page == "detail_favorite": b.view = "detail"; b.detail = capture_detail.merged({"favorite": true}, true); menu.refresh()
		capture.update(); await process_frame; await RenderingServer.frame_post_draw; capture.update()
		check(capture.active == menu, "Compositor activates the complete media page: " + page)
		check(capture.slots.any(func(slot): return slot.used and slot.nodes.has(menu._backdrop)), "Compositor captures the larger backdrop: " + page)
		if page == "sources": check(capture.slots.any(func(slot): return slot.used and slot.nodes.has(menu._side.get_child(0))), "Compositor captures the visible source sidebar")
		if page == "sort":
			for slot in capture.slots:
				if not slot.used or not slot.nodes.has(menu._backdrop): continue
				var image: Image = slot.raw.get_texture().get_image()
				var pixel: Vector2i = Vector2i(slot.camera.unproject_position(menu.to_global(Vector3(-0.46, 0.08, 0.01))))
				var color := image.get_pixelv(pixel)
				check(maxf(color.r, maxf(color.g, color.b)) > 0.05, "Sort popup keeps the background artwork visible in the actual compositor capture")
		for slot in capture.slots:
			if page == "detail_favorite" and slot.used and slot.nodes.has(menu._backdrop):
				_check_play_outline(slot.raw.get_texture().get_image(), slot.camera, menu)
			if slot.used: slot.raw.get_texture().get_image().save_png(output.path_join("composition-" + page + "-%d.png" % slot.index))
		if page in ["scenes", "detail_favorite", "sort", "settings"]: await _check_native_hover(capture, menu, page, output)
		if page == "detail_favorite": await _check_artwork_capture(capture, menu)
		if page == "sources": check(menu._backdrop.material_override.shader == menu.SURFACE, "Leaving details restores the ordinary library panel")
	b.settings_open = false; b.view = "detail"; b.detail = EpisodeFixture.episode(837)
	b.episodes.group = EpisodeFixture.batch(34, 1000)
	b.gallery.detail_page.scroll_to(0.0)
	menu.refresh()
	for page in ["episode_jump", "episode_pad"]:
		if page == "episode_pad": b.action(b.episodes.JUMP)
		capture.update(); await process_frame; await RenderingServer.frame_post_draw; capture.update()
		if page == "episode_pad":
			for digit in [8, 3, 7]: b.action(b.episodes.DIGIT + digit)
			capture.update(); await process_frame; await RenderingServer.frame_post_draw; capture.update()
		await _check_native_hover(capture, menu, page, output)
	b.episodes.cancel(); b.episodes.group = {}
	# Exercise both adoption into a live strip and the first cards built in a new strip.
	b.settings_open = false; b.view = "home"; b.home_data.libraries = libraries
	b.home_data.latest = latest; b.home_data.recent_opened = movies
	b.gallery.library_start = 0; b.gallery.recent_start = 0; b.gallery.home_page.reset()
	menu.refresh(); capture.update(); await process_frame; await RenderingServer.frame_post_draw
	for page in ["home_horizontal", "home_vertical"]:
		if page == "home_horizontal": b.gallery.home_page.glide("libraries", 4)
		else: b.gallery.home_page.scroll_to(b.gallery.home_page.max_scroll())
		b.gallery.home_page.settle()
		capture.update(); await process_frame; await RenderingServer.frame_post_draw
		capture.update(); await process_frame; await RenderingServer.frame_post_draw
		await _check_native_hover(capture, menu, page, output)
	capture.shutdown("test_complete")
	FileAccess.open(output.path_join("verification.json"), FileAccess.WRITE).store_string(JSON.stringify({"checks": checks, "failures": failures, "scope": "Desktop media layouts and production menu capture; native XR and physical headset viewing unverified"}, "\t"))
	for failure in failures: push_error(failure)
	menu.free(); platform.free(); viewport.queue_free(); await process_frame
	print("Media server layout render checks=%d failures=%d" % [checks, failures.size()]); quit(0 if failures.is_empty() else 1)
