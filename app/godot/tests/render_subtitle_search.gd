extends SceneTree
const Menu := preload("res://scripts/player_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
func _initialize() -> void: run.call_deferred()

func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/subtitle-search")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 1080); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 54; camera.position.y = 0.08; viewport.add_child(camera)
	var menu := Menu.new(); viewport.add_child(menu); menu.set_process(false)
	var data := {"session":1,"revision":1,"language":"zh,en","busy":"","completed":"list","error":"","ready":true,
		"hint":{"query":"The Martian"},"files":[],"items":[]}
	for code in ["zh-CN","zh-TW","zh","en","en"]:
		var ref := str(data.items.size())
		data.items.append({"language":code,"format":"ass" if ref == "1" else "srt","machine":false,"hi":ref=="4",
			"release":"The.Martian.2015." + ("1080p.WEB-DL" if ref=="2" else "BluRay.2160p"),"work":"movie/1","ref":ref,"local":false})
	var file: Dictionary = data.items[0].duplicate()
	file.uri = "substore://local/" + "a".repeat(64) + ".srt"
	data.files.append(file)
	var state := {"has_video":true,"source_uri":"file:///film.mkv","title":"The Martian","duration_ms":120000,
		"subtitle_options":[{"id":1,"title":"English","codec":"subrip"}],"subtitle_track":1,
		"subtitle_browse_available":true,"subtitle_search":data,"narration_configurable":true,"narration_available":true,
		"listening_available":true,"listening_enabled":false,"dual_subtitles_available":true}
	menu.state_provider = func(): return state
	menu.toggle(); menu.position = Vector3(0, -0.40, -1.67); menu._activate(110)
	menu._set_subtitle_detail("search")
	menu.search_panel.choice = {"title":"The Martian","type":"movie","year":2015}
	for locale in ["zh","zh_Hant","en","ja"]:
		I18n.use(locale)
		data.revision += 1; data.completed = "search"
		menu.refresh()
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		if viewport.get_texture().get_image().save_png(output.path_join("preview-" + locale + ".png")) != OK:
			quit(1); return
	menu.free(); viewport.queue_free(); await process_frame
	quit(0)
