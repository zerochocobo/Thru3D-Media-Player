extends SceneTree
## The downloads of the reading voice, the cloning model and the panorama model wherever they are met.
## Pictures go to build/output/model-downloads; pass "modern" for that layout.
const Player := preload("res://scripts/modern_ui/player.gd")
const Photo := preload("res://scripts/modern_ui/photo.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Fixtures := preload("res://tests/test_book_controls.gd")
const Models := preload("res://scripts/narration_models.gd")
const I18n := preload("res://scripts/i18n.gd")
var viewport := SubViewport.new()
var camera := Camera3D.new()
var folder := ""
var failures := 0

func card(code: String, state: String) -> Dictionary:
	return {"id": code, "state": state, "bytes": int(Models.catalog[code].bytes), "percent": 42, "title": I18n.t(Models.TITLES[code]), "hint": I18n.t(Models.HINTS[code]),
		"problem": "Download failed" if state == "failed" else "", "removable": state == "ready"}

func shot(menu: Node3D, name: String) -> void:
	menu.refresh()
	for label in menu._labels:
		if is_instance_valid(label) and label.text.contains("%s"): failures += 1; push_error("Unfilled text in " + name)
	for i in 4: await process_frame
	viewport.get_texture().get_image().save_png(folder.path_join("%s-%s.png" % [name, I18n.language]))

func _initialize() -> void: run.call_deferred()
func run() -> void:
	var layout := "modern" if "modern" in OS.get_cmdline_user_args() else "classic"
	folder = ProjectSettings.globalize_path("res://../../build/output/model-downloads/" + layout)
	DirAccess.make_dir_recursive_absolute(folder)
	viewport.size = Vector2i(1280, 960); viewport.own_world_3d = true; viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	camera.fov = 66; camera.position.y = .3; viewport.add_child(camera)
	var state := {"has_video": true, "title": "Video", "duration_ms": 240000, "position_ms": 10000, "source_uri": "file:///a.mkv", "subtitle_options": [{"id": 1, "title": "English", "codec": "subrip"}],
		"subtitle_track": 1, "narration_configurable": true, "narration_available": true, "narration_enabled": true, "narration_status": "model_missing", "narration_clone_supported": true, "narration_resolved_language": "en"}
	var player := Player.new(); player.ui_prefs.layout = layout; player.state_provider = func(): return state
	camera.add_child(player); player.position.y = -.35; player.toggle(); player.set_process(false)
	var picture := {"has_image": true, "has_photo": true, "loading": false, "source_size": "8192 × 4096"}
	var photo := Photo.new(); photo.ui_prefs.layout = layout; photo.state_provider = func(): return picture
	camera.add_child(photo); photo.position.y = -.2; photo.toggle(); photo.set_process(false)
	var manager := {"global_voice_manager": true, "source_uri": "global-voice-manager", "narration_clone_supported": true, "narration_clone_state": {"revision": 1}}
	var library := Library.new(); library.ui_prefs.layout = layout; library.settings_provider = func(): return {"voice_manager": manager}
	camera.add_child(library); library.toggle(); library.set_process(false)
	library._activate(Library.NAV_BASE + Library.Section.SETTINGS); library.tab = Library.VIDEO_TAB
	for language in ["zh", "de", "ja"]:
		I18n.use(language)
		for menu in [player, photo, library]: menu.visible = false
		player.visible = true; player._subtitle_open = true; player._set_subtitle_detail("narration")
		for step in ["missing", "loading", "failed"]:
			state.narration_models = {"narration": card("narration", step), "clone": card("clone", "missing")}
			await shot(player, "player-" + step)
		state.narration_models.narration = card("narration", "ready")
		player.clone_panel.open(); await shot(player, "clone"); player.clone_panel.close()
		player.visible = false; photo.visible = true
		picture.merge({"geometry": 0, "depth_panorama": false, "comic_supported": true, "comic_enabled": true, "narration_models": {"narration": card("narration", "missing")}}, true)
		photo._adjustment = "comic_voice"; photo.section = 11; await shot(photo, "comic")
		photo._adjustment = ""; photo.section = 0
		picture.merge({"geometry": 3, "depth_panorama": true, "depth_available": true, "comic_enabled": false, "panorama_model": {"state": "", "size": 30, "percent": 0}}, true)
		photo.refresh(); photo._activate(Photo.PHOTO_DEPTH); await shot(photo, "panorama-ask"); photo._confirm_detail = false
		picture.panorama_model = {"state": "loading", "size": 30, "percent": 42}; await shot(photo, "panorama-loading")
		photo.visible = false; library.visible = true
		manager.narration_models = {"narration": card("narration", "ready"), "clone": card("clone", "missing")}
		library.settings_page = "voices"; await shot(library, "settings")
		library.settings_page = ""
	library.visible = false
	var app: Node3D = load("res://scripts/main.gd").new(); app.settings_path = "user://render_downloads_%d.cfg" % Time.get_ticks_usec()
	root.add_child(app); app.set_process(false)
	var reader := Fixtures.Aloud.new(); app.book.platform = reader
	var voices := Fixtures.Voices.new(); root.add_child(voices); app.book.narration.models = voices
	var bar: Node3D = app.book.bar
	bar.get_parent().remove_child(bar); camera.add_child(bar); bar.visible = true; bar.position = Vector3(0, -.05, -1.3)
	bar.section = "read"; bar.mode = "settings"
	for language in ["zh", "de"]:
		I18n.use(language)
		for step in ["missing", "loading", "failed"]:
			voices.stage = step; await shot(bar, "book-" + step)
	app.book.platform = null; reader.free()
	print("Model downloads rendered: failures=%d" % failures)
	quit(1 if failures else 0)
