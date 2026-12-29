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
	if "large" in OS.get_cmdline_user_args(): viewport.size *= 2 # Only Chinese, to look at closely.
	if "light" in OS.get_cmdline_user_args(): load("res://scripts/ui_theme.gd").use("pearl")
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
		library.settings_provider = func(): return {SoundField.KEY: SoundField.SCENE, "sound_stays": true, "sound_ears": "standard", "subtitle_auto_load": true}
		camera.add_child(library); library.ui_prefs.layout = "modern" if modern else "classic"
		library.position = Vector3(0, 0, -2.1 if modern else -1.7); library.toggle()
		for language in ["zh"] if "large" in OS.get_cmdline_user_args() else I18n.ids():
			I18n.use(language); library.section = library.Section.SETTINGS; library.tab = library.VIDEO_TAB
			library.settings_page = "subtitles"; library.refresh(); cut(library)
			await shot("settings-%s-%s" % ["modern" if modern else "classic", language])
			await ears(library, "%s-%s" % ["modern" if modern else "classic", language])
		library.free()

## The page for choosing ears, in every state.
func ears(library: Node3D, name: String) -> void:
	var page: RefCounted = library.ears_page; var chosen := ["standard"]
	var before: Callable = library.settings_provider
	library.settings_provider = func(): var known: Dictionary = before.call(); known["sound_ears"] = chosen[0]; return known
	var take := func(key: String, value: Variant) -> void: if key == "sound_ears": chosen[0] = value
	library.setting_changed.connect(take)
	library.platform = Host.new(); library.set_process(false); library.settings_page = page.PAGE; library.refresh(); page.tick(0.01); page._settle = 0.0
	await picture(library, "ears-%s-1-home" % name)
	library.settings_provider = func(): var known: Dictionary = before.call(); known["sound_ears"] = chosen[0]; known["sound_field"] = "stereo"; return known
	library.refresh(); await picture(library, "ears-%s-1-stereo" % name)
	library.settings_provider = func(): var known: Dictionary = before.call(); known["sound_ears"] = chosen[0]; return known
	for each in page.SoundEars.EARS: page._sounds[each] = [] # As if ready.
	page.choose(page.KEY, "h12"); page._knock = 9; library.refresh(); await picture(library, "ears-%s-2-listen" % name)
	page.playing = false; library.refresh(); await picture(library, "ears-%s-3-listened" % name)
	chosen[0] = "standard"; page.choose(page.KEY, page.FIND)
	for at in 6: page.test.answer("front" if at % 2 else "behind")
	page._go(page.ASK); page._since = 0.0; library.refresh(); await picture(library, "ears-%s-4-ask" % name)
	page._said = "front"; library.refresh(); await picture(library, "ears-%s-5-answered" % name)
	page._said = ""; page._silent = true; page._since = 9.0; library.refresh(); await picture(library, "ears-%s-6-silent" % name)
	page.choose(page.KEY, page.STOP); library.refresh(); await picture(library, "ears-%s-7-continue" % name)
	for outcome in ["better", "ahead", "same", "lost", "kept", "back"]:
		page.test = load("res://scripts/sound_ears_test.gd").new(); page._before = "h13" if outcome == "kept" else "h12" if outcome == "back" else "standard"; page.test.favoured = page._before; page.test.start(4); page._by_test = "h12" if outcome == "back" else ""
		var given := {}
		while page.test.running():
			var now: Dictionary = page.test.question; given[now.ears] = given.get(now.ears, 0) + 1
			var good: int = {"better": 7 if now.ears == "h12" else 4 if now.ears == "standard" else 2, "ahead": 6 if now.ears == "h12" else 5 if now.ears == "standard" else 2}.get(outcome, 2 if now.ears == "h13" else 5)
			var half: String = page.test.half(now.step)
			page.test.answer("unsure" if outcome == "lost" else half if given[now.ears] <= good else "unsure" if page.test.asked >= 12 else "behind" if half == "front" else "front")
		if outcome == "back": # A second go.
			page.test.start(5)
			while page.test.running(): var half: String = page.test.half(page.test.question.step); page.test.answer("unsure" if page.test.asked >= 12 and page.test.asked % 2 else half if page.test.question.ears != "h12" or page.test.asked % 4 == 0 else "behind" if half == "front" else "front")
		chosen[0] = page._before; page._finish()
		library.refresh(); await picture(library, "ears-%s-8-%s" % [name, outcome])
	page.test = load("res://scripts/sound_ears_test.gd").new(); library.setting_changed.disconnect(take); library.settings_provider = before
	library.settings_page = "subtitles"; page.tick(0.01); library.set_process(true)

## Says where a text did not get the room it needs.
func picture(library: Node3D, name: String) -> void:
	cut(library)
	for label in library.find_children("*", "Label3D", true, false):
		if label.has_meta("tall") and label.get_meta("tall") > label.get_meta("room") + 0.0005: print("TALL %s: %s" % [name, label.text])
		if label.has_meta("tall") and label.font_size <= 24: print("SMALL %s: %s" % [name, label.text])
	await shot(name)

class Host extends RefCounted:
	func set_music_surround(_place: String) -> void: pass
	func prepare_sound_ears(_whose: int) -> void: pass
	func take_sound_ears(_whose: int) -> PackedByteArray: return PackedByteArray()
