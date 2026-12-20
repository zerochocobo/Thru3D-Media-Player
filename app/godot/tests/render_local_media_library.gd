extends SceneTree

## Desktop OpenGL render of the local media library pages: the Local files root with its entry, the
## flat list in grid and list views, the folders page and the folder picker with ticks.
const Menu := preload("res://scripts/modern_ui/library.gd")
const Test := preload("res://tests/test_local_media_library.gd")
const Pages := preload("res://scripts/local_library_pages.gd")

func _initialize() -> void: call_deferred("_run")

func shot(viewport: SubViewport, output: String, name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join(name + ".png"))

func request_id(platform: Test.LocalPlatform, action_name: String) -> int:
	var found := -1
	for id in platform.requests:
		if platform.requests[id].get("action") == action_name: found = maxi(found, int(id))
	return found

func last_browse(platform: Test.LocalPlatform) -> int:
	var found := -1
	for id in platform.browses: found = maxi(found, int(id))
	return found

func answer_covers(platform: Test.LocalPlatform, covers: Array[String]) -> void:
	for round in 6:
		await process_frame
		for id in platform.requests.keys():
			var req: Dictionary = platform.requests[id]
			if req.get("action") == "cover" and not req.get("answered", false):
				req.answered = true
				platform.answer(id, {"path": covers[absi(hash(str(req.scene_id))) % covers.size()], "scene_id": req.scene_id})

func _run() -> void:
	preload("res://scripts/i18n.gd").use(OS.get_environment("QUEST_UI_LANGUAGE") if OS.has_environment("QUEST_UI_LANGUAGE") else "zh")
	var output := OS.get_environment("QUEST_LIBRARY_PREVIEW_DIR")
	if output.is_empty(): quit(1); return
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1400, 900); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 60; viewport.add_child(camera)
	var platform := Test.LocalPlatform.new()
	var menu := Menu.new()
	if OS.get_cmdline_user_args().has("modern"):
		menu.ui_prefs.layout = "modern"
		menu.ui_prefs.apply_theme(ConfigFile.new())
	camera.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.local_library.mode_path = output.path_join("local_library_mode.cfg")
	menu.local_library.save_mode("files") # The previous render ended in server mode.
	menu._activate(Menu.NAV_BASE + Menu.Section.LOCAL)
	platform.listing(last_browse(platform), [
		{"id": "/storage/emulated/0", "title": "内部存储", "volume": true, "container": true},
		{"id": "/storage/ABCD-1234", "title": "U 盘", "volume": true, "container": true, "removable": true}], {})
	await shot(viewport, output, "1_local_root")
	var tip := preload("res://scripts/i18n.gd").t("Scan chosen local folders for all your media")
	for target in menu._tips:
		if menu._tips[target] != tip: continue
		var entry: Node3D = menu._buttons.filter(func(item): return item.target == target)[0].node
		menu.update_pointer("right_hand", entry.to_global(Vector3(0, 0, 0.5)), -entry.global_basis.z, true)
		await shot(viewport, output, "1b_entry_tip")
		menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)

	menu._choose(menu.rows.filter(func(item): return item.has("local_library_open"))[0])
	# Both modes receive the same simulated native artwork, without any playback thumbnails.
	var palette := [Color("#3d6e8f"), Color("#8f5a3d"), Color("#5f8f3d"), Color("#7a3d8f"), Color("#8f3d55"), Color("#3d8f7f"), Color("#8f803d")]
	var covers: Array[String] = []
	for index in palette.size():
		var image := Image.create(320, 320, false, Image.FORMAT_RGB8); image.fill(palette[index])
		image.fill_rect(Rect2i(0, 200, 320, 120), palette[index].darkened(0.35))
		var cover_path := output.path_join("cover_%d.png" % index); image.save_png(cover_path); covers.append(cover_path)
	var files: Array = []
	var names := ["阿凡达 Avatar.mkv", "旅行 2026-11-02.jpg", "周杰伦 - 晴天.flac", "三体.epub", "VR180 演唱会.mp4", "海边日落.jpg",
		"说明书.pdf", "城市夜景 8K.mp4", "猫.png", "古典 Bach.mp3", "工作室.glb", "孩子生日.mp4"]
	var kinds := ["video", "image", "audio", "book", "video", "image", "book", "video", "image", "audio", "scene", "video"]
	for index in names.size():
		files.append({"id": "/s/%d" % index, "title": names[index], "uri": "file:///s/%d" % index, "kind": kinds[index],
			"size": 1048576 * (index * 37 + 5), "modified": (1796000000 - index * 86400) * 1000, "can_delete": true, "can_rename": true})
		if kinds[index] != "scene": files.back().library_cover = {"id": "file-%d" % index, "image_tag": "art-%d" % index}
	platform.listing(last_browse(platform), files, {"built": 1, "locations": 4, "scan": {"phase": "discover", "found": 216}})
	await answer_covers(platform, covers)
	await shot(viewport, output, "2_flat_grid")
	menu.view_mode = "list"; menu.refresh()
	await answer_covers(platform, covers)
	platform.progress({"phase": "organize", "organized": 16500, "total": 20000})
	await shot(viewport, output, "3_flat_list")
	platform.finish("done", 20000)
	platform.listing(last_browse(platform), files, {"built": 2, "locations": 4})
	await shot(viewport, output, "3b_flat_done")
	menu.view_mode = "grid"; menu.refresh()

	menu._activate(Pages.SETTINGS_BUTTON)
	platform.reply(request_id(platform, "local_status"), {"all_files": true, "local": {"built": 1}, "chosen": [
		{"path": "/storage/emulated/0/Movies", "name": "Movies", "state": "ok", "files": 128},
		{"path": "/storage/emulated/0/Music", "name": "Music", "state": "ok", "files": 54},
		{"path": "/storage/emulated/0/Download", "name": "Download", "state": "ok", "files": 31},
		{"path": "/storage/emulated/0/Pictures", "name": "Pictures", "state": "ok", "files": 3}],
		"covers": {"state": "running", "done": 1284, "total": 3460, "generated": 1088}})
	await shot(viewport, output, "4_folders")
	platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_covers", "covers": {"state": "paused", "done": 1290, "total": 3460, "generated": 1092}}))
	await shot(viewport, output, "4b_folders_paused")
	menu._choose(menu.rows.filter(func(item): return item.has("library_covers"))[0])
	await shot(viewport, output, "4c_folders_stopped")
	platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_covers", "covers": {"state": "done", "done": 3460, "total": 3460, "generated": 3107}}))
	await shot(viewport, output, "4d_folders_done")

	menu._choose(menu.rows.filter(func(item): return item.has("library_add"))[0])
	platform.reply(request_id(platform, "local_folders"), {"path": "", "all_files": true, "folders": [
		{"path": "/storage/emulated/0", "name": "内部存储"}, {"path": "/storage/ABCD-1234", "name": "U 盘"}]})
	menu._choose(menu.rows.filter(func(item): return item.has("library_folder"))[0])
	platform.reply(request_id(platform, "local_folders"), {"path": "/storage/emulated/0", "all_files": true, "folders": [
		{"path": "/storage/emulated/0/Movies", "name": "Movies"}, {"path": "/storage/emulated/0/Music", "name": "Music"},
		{"path": "/storage/emulated/0/Books", "name": "Books"}, {"path": "/storage/emulated/0/Comics", "name": "Comics"},
		{"path": "/storage/emulated/0/Oculus", "name": "Oculus"}]})
	menu.refresh()
	for button in menu._buttons:
		if button.target >= Pages.TICK + 2 and button.target < Pages.TICK + 4:
			menu._activate(button.target)
	menu.refresh()
	await shot(viewport, output, "5_picker")

	# The media-server view with pictures, music and books.
	menu.local_library.open()
	platform.listing(last_browse(platform), files, {"built": 1, "locations": 4})
	menu._activate(Pages.SERVER_MODE)
	var b: RefCounted = menu.server_browser
	var image_node := func(id: String) -> Dictionary: return {"id": id, "image_type": "Primary", "image_index": 0, "image_tag": "art-" + id}
	var node := func(id: String, title: String, kind: String, extra := {}) -> Dictionary:
		var made := {"id": id, "title": title, "kind": kind, "container": kind == "container", "has_cover": true, "uri": "file:///s/" + id,
			"cover_image": image_node.call(id), "image_variants": {"Primary": image_node.call(id)}, "child_count": 12}
		made.merge(extra, true); return made
	var library := func(key: String, title: String, type: String) -> Dictionary:
		return node.call("lib-" + key, title, "container", {"local_library": key, "collection_type": type, "type": "CollectionFolder"})
	var libraries := [library.call("movies", "Movies", "movies"), library.call("tvshows", "TV shows", "tvshows"), library.call("photos", "Photos", "photos"),
		library.call("music", "Music", "music"), library.call("books", "Books", "books"), library.call("folders", "Folders", "homevideos")]
	platform.answer(request_id(platform, "home"), {"capabilities": preload("res://scripts/local_media_library.gd").server_entry().capabilities.merged({"navigation": ["genres"], "facets": ["genres"]}, true),
		"total": libraries.size(), "library_id": "", "local": {"built": 1}, "libraries": libraries, "recent_opened": []})
	var latest := [
		{"library": library.call("movies", "Movies", "movies"), "items": range(8).map(func(i): return node.call("v%d" % i, ["阿凡达", "城市夜景 8K", "孩子生日", "VR180 演唱会", "海底世界", "雪山", "极光", "长城"][i], "video"))},
		{"library": library.call("photos", "Photos", "photos"), "items": range(8).map(func(i): return node.call("p%d" % i, "IMG_20261%03d.jpg" % (120 + i), "image"))},
		{"library": library.call("music", "Music", "music"), "items": range(6).map(func(i): return node.call("m%d" % i, ["周杰伦 - 叶惠美", "Bach Cello Suites", "Blue", "Kind of Blue", "范特西", "Abbey Road"][i], "container", {"type": "MusicAlbum"}))},
		{"library": library.call("books", "Books", "books"), "items": range(6).map(func(i): return node.call("b%d" % i, ["三体", "活着", "百年孤独", "说明书", "Sapiens", "围城"][i], "book"))}]
	platform.answer(request_id(platform, "home_latest"), {"latest": latest})
	await answer_covers(platform, covers)
	await shot(viewport, output, "6_server_home")
	menu._activate(Menu.REFRESH)
	platform.progress({"phase": "discover", "found": 4210})
	await shot(viewport, output, "6b_server_update")
	platform.progress({"phase": "organize", "organized": 16500, "total": 20000})
	await shot(viewport, output, "6c_server_organize")
	b.gallery.home_page.scroll_target = 0.9; menu.refresh()
	await answer_covers(platform, covers)
	await shot(viewport, output, "7_server_home_rows")
	platform.finish("done", 20000)
	await shot(viewport, output, "7b_server_done")

	menu.queue_free(); viewport.queue_free()
	await process_frame
	platform.free()
	quit(0)
