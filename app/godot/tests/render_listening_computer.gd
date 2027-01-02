extends SceneTree
## Pictures of speech recognition on the viewer's own computer: its card in the library and in the player's
## panel, and the form with its address. Once as it is, once with `modern`; further words choose languages.
const Library := preload("res://scripts/modern_ui/library.gd")
const Player := preload("res://scripts/modern_ui/player.gd")
const Captions := preload("res://tests/render_live_interpretation.gd")
const Live := preload("res://scripts/live_interpretation.gd")
const I18n := preload("res://scripts/i18n.gd")
const Home := preload("res://tests/test_listening_computer.gd").Home

func _initialize() -> void: call_deferred("_render")

static func card(state: String) -> Dictionary:
	var saved := state != "missing"
	return {"id": Live.REMOTE, "state": state, "bytes": 0, "percent": 0, "recommended": false, "mark": "" if saved else "next", "editable": saved, "removable": state in ["ready", "remove"],
		"problem": "", "caption": I18n.t("Set up") if not saved else I18n.t("Forget this computer?") if state == "remove" else (I18n.t("In use") + " · " if state == "current" else "") + "192.168.1.5:8080"}

static func speech(state: String) -> Dictionary:
	var result := Captions.speech("ja", "ready" if state == "current" else "current", "ready")
	result.versions.append(card(state))
	return result

func _render() -> void:
	var words := OS.get_cmdline_user_args()
	var modern := "modern" in words
	var output := ProjectSettings.globalize_path("res://../../build/listening-computer").path_join("modern" if modern else "classic")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 1100); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 65
	viewport.add_child(camera)
	var home := Home.new()
	var state := {"listening_source": "ja", "listening_model_available": true, "listening_model": "sensevoice", "listening_speech": speech("missing")}
	var menu := Library.new()
	menu.ui_prefs.layout = "modern" if modern else "classic"
	menu.settings_provider = func(): return {"subtitle_defaults": state}
	camera.add_child(menu); menu.attach_platform(home); menu.toggle()
	menu._activate(Library.NAV_BASE + Library.Section.TOOLBOX)
	var pages: RefCounted = menu.translation_settings
	var cut := 0
	for language in I18n.ids().filter(func(id): return words.is_empty() or words == PackedStringArray(["modern"]) or id in words):
		I18n.use(language)
		for shot in ["card", "card-used", "card-remove", "form", "form-phone", "form-error", "form-saved"]:
			home.kept = {"base": "http://192.168.1.5:8080/v1", "model": "", "key": "k-123456789012"} if shot == "form-saved" else {}
			if shot.begins_with("card"):
				state.listening_speech = speech({"card": "missing", "card-used": "current", "card-remove": "remove"}[shot])
				state.listening_model = Live.REMOTE if shot == "card-used" else "sensevoice"
				pages.open(); pages.page = "source"
				pages.notice = I18n.t("My computer") + " · " + I18n.t("Working") + " · 6.2 s · " + I18n.t("slow: lines may come late") if shot == "card-used" else ""
			else:
				pages.computer.close(); pages.open_computer()
				if shot == "form-phone": pages.computer._toggle_phone()
				if shot == "form-error": pages.computer.draft.host = "192.168.1.5"; pages.computer._say(pages.computer.REASONS.timeout)
			menu.refresh()
			await _shoot(viewport, output.path_join("%s-%s.png" % [language, shot]))
			if shot == "form-phone": pages.computer._stop_phone()
			for line in _labels(menu):
				if line.text.ends_with("…") and not line.text.ends_with("Testing…"): cut += 1; print("SHORT %s %s %s" % [language, shot, line.text])
	menu.visible = false
	var player := Player.new()
	player.ui_prefs.layout = "modern" if modern else "classic"
	player.state_provider = func(): return {"has_video": true, "title": "Film", "duration_ms": 240000, "subtitle_options": [], "subtitle_track": 0, "listening_available": true, "listening_visible": true}.merged(state)
	camera.add_child(player); player.position.y = -0.05; player.toggle(); player.set_process(false)
	player._subtitle_open = true; player.refresh(); player._activate(player.SUBTITLE_LISTENING); player._speech_open = true
	for language in I18n.ids().filter(func(id): return words.is_empty() or words == PackedStringArray(["modern"]) or id in words):
		I18n.use(language)
		for shot in ["missing", "current", "ready"]:
			state.listening_speech = speech(shot); state.listening_model = Live.REMOTE if shot == "current" else "sensevoice"
			player.refresh()
			await _shoot(viewport, output.path_join("%s-player-%s.png" % [language, shot]))
			for line in _labels(player):
				if line.text.ends_with("…"): cut += 1; print("SHORT %s player-%s %s" % [language, shot, line.text])
	print("Listening computer pictures: ", output, ", cut texts: ", cut)
	quit()

func _shoot(viewport: SubViewport, path: String) -> void:
	for i in 4: await process_frame
	viewport.get_texture().get_image().save_png(path)

func _labels(node: Node) -> Array:
	var found := []
	for child in node.get_children():
		if child is Label3D and child.is_visible_in_tree(): found.append(child)
		found.append_array(_labels(child))
	return found
