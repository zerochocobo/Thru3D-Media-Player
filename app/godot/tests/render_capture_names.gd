extends SceneTree
## Pictures of the page for naming saved files, in both layouts and every language: "-- large" for Chinese only, to look at
## closely, "-- light" for a light scheme.
const I18n := preload("res://scripts/i18n.gd")
const Host := preload("res://tests/capture_name_host.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/capture-names")
var viewport: SubViewport
var library: Node3D
var short := 0

func _initialize() -> void: call_deferred("run")

func shot(name: String) -> void:
	# A label shrunk below reading size, or cut, is named.
	for label in library.find_children("*", "Label3D", true, false):
		if not label.is_visible_in_tree() or label.text.is_empty() or label.modulate.a < 0.05: continue
		if label.text.ends_with("…"): short += 1; print("SHORT %s: %s" % [name, label.text])
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join(name + ".png"))

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var arguments := OS.get_cmdline_user_args()
	viewport = SubViewport.new(); viewport.size = Vector2i(1280, 900) * (2 if "large" in arguments else 1); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 60; viewport.add_child(camera)
	var look := "light" if "light" in arguments else "dark"
	if look == "light": load("res://scripts/ui_theme.gd").use("pearl")
	var video := Video.new(); video.platform = Host.new()
	for modern in [false, true]:
		library = load("res://scripts/modern_ui/library.gd").new(); library.name_page.captures = video.captures
		library.settings_provider = func(): return {"capture_view": "view", "capture_clip_view": "left", "capture_name": video.captures.name_rule}
		camera.add_child(library); library.ui_prefs.layout = "modern" if modern else "classic"
		library.position = Vector3(0, 0, -2.1 if modern else -1.7); library.toggle(); library.set_process(false)
		var page: RefCounted = library.name_page
		for language in ["zh"] if "large" in arguments else I18n.ids():
			I18n.use(language); library.section = library.Section.SETTINGS; library.tab = library.VIDEO_TAB
			var name := "%s-%s-%s-" % ["modern" if modern else "classic", look, language]
			library.settings_page = ""; library.refresh(); await shot(name + "0-video")
			video.captures.name_rule = {"parts": page.CaptureName.PARTS, "gap": "_", "text": "Trip"}; library.refresh(); await shot(name + "0-video-long")
			video.captures.name_rule = {}
			library.open_settings_page(page.PAGE); await shot(name + "1-usual")
			for part in page.CaptureName.PARTS:
				if part not in page.parts and part != "text": page.choose(page.KEY, part)
			page.text = {"zh": "旅行", "en": "Trip"}.get(language, "Trip 2026"); page.parts.append("text"); library.refresh(); await shot(name + "2-all")
			page.parts = []; library.refresh(); await shot(name + "3-none")
			page.choose(page.KEY, "edit"); await shot(name + "4-words"); page.back()
			library.close_settings_page()
		library.free()
	video.free()
	print("Capture name pictures saved, short=%d" % short)
	quit()
