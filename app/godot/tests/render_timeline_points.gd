extends SceneTree
## Renders the player bar with chapter ticks and the chapter list to build/output/timeline-points.
const Menu := preload("res://scripts/player_menu.gd")
const Points := preload("res://scripts/timeline_points.gd")

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	preload("res://scripts/i18n.gd").use("zh")
	var output := ProjectSettings.globalize_path("res://../../build/output/timeline-points")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1280, 1100); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 56; viewport.add_child(camera)
	var names := ["开场", "第二幕 · 客厅", "第三幕", "第四幕 · 一个特别长的章节名称用来测试行内文字截断效果", "尾声"]
	var chapters: Array = []
	for i in names.size(): chapters.append({"title": names[i], "position_ms": i * 60000})
	var bookmarks: Array = []
	for i in 3: bookmarks.append({"id": str(i), "position_ms": i * 70000 + 45000, "created_at_ms": 1})
	var state := {"has_video": true, "title": "IPVR-031 章节测试", "duration_ms": 300000, "position_ms": 130000,
		"bookmark_scope": "render", "bookmarks": [], "timeline_points": Points.from_metadata({"markers": chapters}),
		"bookmark_ready": true, "bookmark_seekable": true, "bookmark_revision": 1}
	var menu := Menu.new(); menu.state_provider = func(): return state
	camera.add_child(menu); menu.toggle()
	for mode in ["bar", "bar_with_bookmarks", "list_chapters", "list_bookmarks", "drag"]:
		menu.bookmarks.reset(); menu._seek_preview = -1
		state.bookmarks = bookmarks if mode in ["bar_with_bookmarks", "list_chapters", "list_bookmarks"] else []
		if mode.begins_with("list"): menu.bookmarks.opened = true; menu.bookmarks.listing = "points" if mode == "list_chapters" else "bookmarks"
		menu.refresh()
		if mode == "drag":
			menu._seek_preview = 200000; menu._refresh_progress()
			menu._status.text = menu._seek_status(); menu._status.visible = true
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join(mode + ".png"))
	menu.free(); viewport.free()
	print("Timeline point previews saved: ", output)
	quit()
