extends SceneTree
## Renders the video mode popup with ChromaKey off and on (side panel) for visual review.
## QUEST_PLAYER_MENU_PREVIEW_DIR: output folder. Languages: en, zh, zh_Hant, ja.

const Menu := preload("res://scripts/player_menu.gd")
const I18n := preload("res://scripts/i18n.gd")

var state := {"has_video": true, "geometry": 1, "stereo": true, "title": "GreenScreen_Sample.mp4", "reuse_last_mode": false,
	"packed_mask_available": true, "packed_mask": false, "chroma_available": true, "chroma_requested": false, "chroma_preset": "green",
	"chroma_similarity": 55.0, "chroma_smoothness": 10.0, "chroma_despill": 55.0}

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var output := OS.get_environment("QUEST_PLAYER_MENU_PREVIEW_DIR")
	if output.is_empty():
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 900)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 62
	viewport.add_child(camera)
	var menu := Menu.new()
	menu.state_provider = func(): return state
	camera.add_child(menu)
	menu.set_process(false)
	menu.visible = true
	menu.position.x = -0.3
	menu.position.y = -0.45
	var cases := [
		["flat_off", 0, false, "green"], ["vr180_off", 1, false, "green"],
		["vr180_on", 1, true, "green"], ["flat_on_blue", 0, true, "blue"], ["flat_on_black", 0, true, "black"], ["flat_on_picked", 0, true, "picked"]]
	for lang in I18n.ids():
		I18n.use(lang)
		for item in cases:
			if lang != "zh" and item[0] != "vr180_on": continue
			state.geometry = item[1]
			state.stereo = item[1] != 0
			state.chroma_requested = item[2]
			state.chroma_preset = item[3]
			state.chroma_active = item[2]
			state.chroma_picked = Color(0.09, 0.27, 0.13) if item[3] == "picked" else null
			menu._mode_open = true
			menu.refresh()
			menu._hover = {}
			menu._update_tooltip()
			await process_frame
			await RenderingServer.frame_post_draw
			await RenderingServer.frame_post_draw
			viewport.get_texture().get_image().save_png(output.path_join("%s_%s.png" % [item[0], lang]))
	I18n.use("en")
	print("chroma menu previews: ", output)
	quit(0)
