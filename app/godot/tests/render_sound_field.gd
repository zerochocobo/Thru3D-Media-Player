extends SceneTree
## Pictures of the three places the surround choice is made, in both layouts and every language.
const SoundField := preload("res://scripts/sound_field.gd")
const I18n := preload("res://scripts/i18n.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/sound-field/visuals")
var viewport: SubViewport
var camera: Camera3D

func _initialize() -> void: call_deferred("run")

func shot(name: String) -> void:
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	viewport.get_texture().get_image().save_png(output.path_join(name + ".png"))

func cut(menu: Node3D) -> void: # Names a caption that had to be shortened.
	for label in menu.find_children("*", "Label3D", true, false):
		if label.is_visible_in_tree() and label.text.ends_with("…"): print("SHORT %s: %s" % [I18n.language, label.text])

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	viewport = SubViewport.new(); viewport.size = Vector2i(1280, 900); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	camera = Camera3D.new(); camera.fov = 60; viewport.add_child(camera)
	if "settings" in OS.get_cmdline_user_args(): await settings(); quit(); return
	var tracks := [{"value": -1, "label": "Auto"}, {"value": 1, "label": "English", "suffix": " · E-AC-3 · 5.1"}, {"value": 2, "label": "Commentary", "suffix": " · AAC · 2.0"}, {"value": 0, "label": "Off"}]
	var state := {"has_video": true, "source_uri": "file:///film.mkv", "title": "Film", "playing": true, "audio_available": true, "audio_track_id": 1, "audio_options": tracks,
		"position_ms": 32000, "duration_ms": 180000, "volume": 37, "surround_available": true, SoundField.KEY: SoundField.SCENE}
	for modern in [false, true]:
		var menu: Node3D = load("res://scripts/modern_ui/player.gd" if modern else "res://scripts/player_menu.gd").new()
		menu.state_provider = func(): return state
		if modern: menu.ui_prefs.layout = "modern"
		camera.add_child(menu); menu.position = Vector3(0, -0.30, -1.25); menu.toggle()
		for language in I18n.ids():
			I18n.use(language)
			for surround in [true, false]:
				if not surround and language != "zh": continue
				state.surround_available = surround
				menu._audio_source = state.source_uri; menu._audio_open = true; menu.refresh(); cut(menu)
				menu.position = Vector3(0, -0.30, -1.25)
				await shot("audio-%s-%s%s" % ["modern" if modern else "classic", language, "" if surround else "-stereo-track"])
		menu.free()
	var music: Node = load("res://scripts/background_audio.gd").new(); music.directory = output.path_join("music"); root.add_child(music)
	music.importer.platform = Host.new(); music.sound_field = SoundField.SCENE
	var panel: Node3D = load("res://scripts/music_menu.gd").new(); panel.audio = music; camera.add_child(panel); panel.open(false)
	for language in I18n.ids():
		I18n.use(language); panel.modal = "settings"; panel.refresh(); cut(panel); panel.position = Vector3(0, 0, -1.25)
		await shot("music-" + language)
	panel.layout_prefs = load("res://scripts/modern_ui/preferences.gd").new(); panel.layout_prefs.layout = "modern"
	for language in ["zh", "es"]:
		I18n.use(language); panel.refresh(); cut(panel); panel.position = Vector3(0, 0, -1.25)
		await shot("music-modern-" + language)
	panel.free(); music.free()
	await settings()
	print("Sound field pictures saved")
	quit()

func settings() -> void:
	for modern in [false, true]:
		var library: Node3D = load("res://scripts/modern_ui/library.gd").new()
		library.settings_provider = func(): return {SoundField.KEY: SoundField.SCENE, "subtitle_auto_load": true}
		camera.add_child(library); library.ui_prefs.layout = "modern" if modern else "classic"
		library.position = Vector3(0, 0, -2.1 if modern else -1.7); library.toggle()
		for language in I18n.ids():
			I18n.use(language); library.section = library.Section.SETTINGS; library.tab = library.VIDEO_TAB
			library.settings_page = "subtitles"; library.refresh(); cut(library)
			await shot("settings-%s-%s" % ["modern" if modern else "classic", language])
		library.free()

class Host extends RefCounted:
	func set_music_surround(_place: String) -> void: pass
