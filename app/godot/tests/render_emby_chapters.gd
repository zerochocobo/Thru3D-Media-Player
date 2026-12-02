extends SceneTree
## Renders the detail page chapter strip to build/output/emby-chapters for a visual check.
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/emby-chapters")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1600, 1100); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 72; viewport.add_child(camera)
	var menu := Menu.new(); camera.add_child(menu)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER
	var b: RefCounted = menu.server_browser; b.server = {"id": "profile", "name": "Emby · NAS", "provider": "emby"}
	b.capabilities = {"home_layout": "libraries", "artwork": true, "navigation": [], "favorite_scope": "server"}
	var names := ["开场", "第二幕 · 客厅", "第三幕", "第四幕 · 一个特别长的章节名称用来测试卡片上的文字截断效果", "尾声", ""]
	var markers: Array = []
	for i in names.size():
		var marker := {"title": names[i], "position_ms": i * 60000}
		var frame := output.path_join("frames/c%d.jpg" % i)
		if FileAccess.file_exists(frame):
			marker.image = {"id": "film", "image_type": "Chapter", "image_index": i, "image_tag": "c%d" % i}
			b.textures[b._request_image_key(b._image_request({"cover_image": marker.image.merged({"max_width": 320})}))] = ImageTexture.create_from_image(Image.load_from_file(frame))
		markers.append(marker)
	var actors: Array = []
	for i in 3: actors.append({"id": "a%d" % i, "name": "演员 %d" % (i + 1)})
	for language in ["zh", "en", "ja"]:
		preload("res://scripts/i18n.gd").use(language)
		for page in ["chapters", "with_actors"]:
			b.view = "detail"
			b.detail = {"id": "film", "uri": "medialib://profile/scene/film", "title": "IPVR-031 章节测试", "description": "旅途从群山之间开始。", "duration_ms": 300000, "year": 2019, "width": 4096, "height": 2048, "markers": markers}
			if page == "with_actors": b.detail.actors = actors
			b.gallery.chapter_start = 0; b.gallery.detail_start = 0
			menu._reset_navigation(); menu.refresh()
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join(language + "-" + page + ".png"))
	menu.free(); platform.free()
	print("Rendered emby chapters to ", output)
	quit()
