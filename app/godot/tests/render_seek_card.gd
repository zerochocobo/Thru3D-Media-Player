extends SceneTree
## Renders the seek-bar still card, to build/output/seek-card.
const Menu := preload("res://scripts/player_menu.gd")
const Points := preload("res://scripts/timeline_points.gd")

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	preload("res://scripts/i18n.gd").use("zh")
	var output := ProjectSettings.globalize_path("res://../../build/output/seek-card")
	var frames := ProjectSettings.globalize_path("res://../../build/output/emby-chapters/frames")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1280, 900); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 50; viewport.add_child(camera)
	var names := ["开场", "第二幕 · 客厅", "第三幕", "第四幕 · 阳台", "尾声"]
	var chapters: Array = []
	for i in names.size(): chapters.append({"title": names[i], "position_ms": i * 60000})
	var state := {"has_video": true, "title": "IPVR-031 章节测试", "duration_ms": 300000, "position_ms": 40000,
		"bookmark_scope": "render", "bookmarks": [], "timeline_points": Points.from_metadata({"markers": chapters}),
		"bookmark_ready": true, "bookmark_seekable": true, "bookmark_revision": 1}
	var menu := Menu.new(); menu.state_provider = func(): return state
	camera.add_child(menu); menu.toggle()
	# position, chapter still, whether the still is cropped to the left eye (a VR film) or kept whole (shown as a flat film)
	# name, pointed position, chapter still, left eye of a VR film (else shown as a flat film)
	for shot in [["vr", 200000, 3, true], ["flat", 130000, 2, false], ["left_edge", 5000, 0, false], ["right_edge", 290000, 4, false]]:
		menu.refresh()
		menu._seek_preview = shot[1]; menu._refresh_progress(); menu._refresh_status()
		var image := Image.load_from_file(frames.path_join("c%d.jpg" % shot[2]))
		if shot[3]: image = image.get_region(Rect2i(0, 0, image.get_width() / 2, image.get_height()))
		else: image = image.get_region(Rect2i(0, image.get_height() / 2 - image.get_width() * 9 / 64, image.get_width() / 2, image.get_width() * 9 / 32))
		menu._seek_card.show(menu, ImageTexture.create_from_image(image), shot[1], 300000)
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join(shot[0] + ".png"))
		menu._seek_preview = -1
	menu.free(); viewport.free()
	print("Seek card previews saved: ", output)
	quit()
