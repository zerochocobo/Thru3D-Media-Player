extends SceneTree
const Menu := preload("res://scripts/modern_ui/player.gd")
const I18n := preload("res://scripts/i18n.gd")
const CastCapabilities := preload("res://scripts/cast_capabilities.gd")
const Service := preload("res://scripts/translation_service.gd")
const Listening := preload("res://scripts/live_interpretation.gd")
var failures := []
var checks := 0
## Languages and versions as live_interpretation.gd reports them.
static func speech(language: String, sense: String, builtin: String, percent := 56) -> Dictionary:
	var cards := []
	for row in [["sensevoice", sense, 239549735], ["tinyasr", builtin, 34399322]]:
		if not str(row[1]).is_empty(): cards.append({"id": row[0], "state": row[1], "bytes": row[2], "percent": percent, "recommended": row[0] == "sensevoice" and language in ["ja", "zh"],
			"removable": row[1] == "ready", "problem": "Download failed" if row[1] == "failed" else ""})
	return {"language": language, "versions": cards, "needed": sense == "missing", "busy": sense == "loading",
		"languages": Listening.offered().map(func(value): return {"value": value, "ready": sense == "current" and value in Listening.SENSE_LANGUAGES})}
## Screen mirroring: its own languages and one card, which is the language itself.
static func mirror(shown: String, used: bool) -> Dictionary:
	return {"language": shown, "needed": not used, "busy": false, "cast": true, "languages": Listening.offered().map(func(value): return {"value": value, "ready": value in ["en", "ru", "uk"]}),
		"versions": [{"id": "tinyasr", "state": "current" if used else "missing", "bytes": 34399322 if used else 42455776, "percent": 0, "recommended": false, "removable": used, "problem": ""}]}
func _initialize() -> void: run.call_deferred()
func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/live-interpretation/ui")
	var modern := "modern" in OS.get_cmdline_user_args()
	if modern: output += "-modern"
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new(); viewport.size = Vector2i(1280, 1280); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 70; camera.position.y = .3; viewport.add_child(camera)
	var state := {"has_video": true, "title": "Video", "duration_ms": 240000, "position_ms": 10000,
		"source_uri": "file:///fixture.mp4", "subtitle_options": [], "subtitle_track": 0,
		"listening_available": true, "listening_enabled": true, "listening_source": "ja", "listening_target": "zh-Hans",
		"listening_lead": 12, "listening_state": "preparing", "subtitle_files_state": "ready"}
	var baseline := state.duplicate(true)
	var menu := Menu.new(); menu.ui_prefs.layout = "modern" if modern else "classic"; menu.state_provider = func(): return state
	camera.add_child(menu); menu.position.y = -.35; menu.toggle(); menu.set_process(false)
	for locale in I18n.ids():
		I18n.use(locale)
		for mode in ["sense", "download", "progress", "bilingual", "original", "off", "appearance", "embedded-off", "embedded-on", "pgs", "sidecars", "sidecars-open", "cast-on", "cast-off", "cast-failure", "cast-pgs", "cast-unseekable", "cast-waiting", "engine", "speech-new", "speech-loading", "speech-ready", "speech-failed", "speech-remove", "speech-one", "speech-mirror", "speech-mirror-used", "speech-computer", "speech-page0", "speech-page1", "speech-page2", "speech-page3"]:
			# "only:speech-mirror" draws the states whose name begins so.
			if not Array(OS.get_cmdline_user_args()).all(func(word): return not word.begins_with("only:") or mode.begins_with(word.trim_prefix("only:"))): continue
			state.clear(); state.merge(baseline.duplicate(true))
			var cast: bool = str(mode).begins_with("cast-")
			var unavailable: bool = mode in ["cast-unseekable", "cast-waiting"]
			state.listening_enabled = mode not in ["off", "embedded-off", "cast-off", "cast-failure", "cast-unseekable", "cast-waiting"]; state.listening_target = "" if mode == "original" else "zh-Hans"
			state.listening_visible = true; state.listening_available = not unavailable
			state.listening_unavailable_hint = ("Audio track unavailable" if mode == "cast-waiting" else "Available for seekable videos") if unavailable else ""
			state.cast = {"seek": mode != "cast-unseekable", "audio": mode != "cast-waiting"} if cast else {}
			state.source_uri = "http://192.0.2.1/film.mp4" if cast else "file:///fixture.mp4"
			state.listening_notice = I18n.t("Unable to open the audio track") if mode == "cast-failure" else ""
			state.listening_state = "audio_error" if mode == "cast-failure" else "preparing"
			state.subtitle_task_supported = not cast
			state.listening_model_available = not cast
			state.listening_model = "sensevoice" if mode == "sense" else "tinyasr"
			state.listening_speech = {"speech-new": speech("ja", "missing", "missing"), "speech-loading": speech("ja", "loading", "missing"), "speech-ready": speech("ja", "current", "ready"),
				"speech-failed": speech("ja", "failed", "missing"), "speech-remove": speech("ja", "current", "remove"), "speech-one": speech("de", "", "missing"),
				"speech-mirror": mirror("ja", false), "speech-mirror-used": mirror("en", true), "speech-computer": speech("ja", "ready", "current"),
				"speech-page0": mirror("ja", false), "speech-page1": mirror("sv", false), "speech-page2": mirror("ja", true), "speech-page3": mirror("ja", true),
				"download": speech("ja", "missing", "missing"), "progress": speech("ja", "loading", "missing")}.get(mode, speech("ko" if mode == "sense" else "ja", "current", ""))
			if mode == "bilingual": state.listening_translation_only = false
			if mode == "sense":
				state.listening_auto_start = "missing"
				state.listening_source = "ko"
				state.listening_detail_caption = I18n.t("Audio processed · %d s ahead") % 12 + "\n" + I18n.t("Upcoming · %d original / %d translated") % [15, 12]
				state.subtitle_task = {"state":"listening", "progress":42, "id":"1"}
			state.subtitle_options = [{"id": 1, "title": "English", "codec": "hdmv_pgs_subtitle" if mode in ["pgs", "cast-pgs"] else "subrip"}] if mode in ["embedded-off", "embedded-on", "pgs", "cast-failure", "cast-pgs"] else []
			state.subtitle_track = 0 if state.subtitle_options.is_empty() else 1
			state.subtitle_files_available = mode in ["sidecars", "sidecars-open"]
			state.subtitle_files = ["movie.en.srt", "movie.ja.ass"] if state.subtitle_files_available else []
			if cast: CastCapabilities.apply(state, state.cast)
			# The viewer's own model translates; another one is saved to switch to.
			Service.config = Service.defaults(); Service.keys = {}; Service.key = ""; Service.profiles = {}; Service.platform = null
			if mode == "engine":
				Service.accept_test({"provider": "gemini"}, "g-preview-0002")
				Service.accept_test({"provider": "deepseek", "style": "variety"}, "sk-preview-0001")
			menu.refresh() # A source change closes popups before the user opens this one.
			menu._subtitle_files_open = mode == "sidecars-open"
			menu._subtitle_open = true; menu._set_subtitle_detail("appearance" if mode == "appearance" else "listening")
			if mode == "speech-computer": state.listening_speech.versions.append({"id": "remote", "state": "ready", "bytes": 0, "percent": 0, "caption": "192.0.2.10:8000", "problem": "", "recommended": false, "mark": "", "editable": true, "removable": true, "hint": ""})
			if str(mode).begins_with("speech-"): menu._activate(menu.SPEECH_OPEN)
			if str(mode).begins_with("speech-page"): menu.choices.page = int(str(mode).right(1))
			menu.refresh()
			await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
			if viewport.get_texture().get_image().save_png(output.path_join(locale + "-" + mode + ".png")) != OK: failures.append("save")
			for button in menu._buttons:
				if not menu.choices.targets.has(button.target): continue
				checks += 1
				if str(mode).begins_with("speech-") and not menu._subtitle_panel_bounds.grow(0.001).encloses(button.rect): failures.append("Outside the panel " + locale + " " + mode + " " + str(button.rect))
				if menu.choices.targets[button.target].get("kind", "") == "page" and button.base_color.get_luminance() > .5: failures.append("Page arrow does not stand out " + locale + " " + mode)
				var label: Label3D = button.node.get_child(0)
				var width: float = menu.FONT.get_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, label.font_size).x * label.pixel_size
				checks += 1
				if width > button.rect.size.x: failures.append("Overflow " + locale + " " + label.text)
			checks += 1
			if menu.allows_playback_sticks(): failures.append("Popup allowed playback shortcut " + locale + " " + mode)
			if cast:
				checks += 1
				if menu._buttons.any(func(button): return button.target in [menu.SUBTITLE_GENERATE, menu.SUBTITLE_TASK_CANCEL]): failures.append("Cast offered whole-film task")
			if mode == "cast-failure":
				checks += 1
				if not is_instance_valid(menu._subtitle_status_label) or menu._subtitle_status_label.text != state.listening_notice: failures.append("Failure notice missing " + locale)
			if unavailable:
				checks += 2
				if not menu._buttons.any(func(button): return button.target == menu.SUBTITLE_LISTENING and button.enabled): failures.append("Configuration entry missing " + locale)
				if not is_instance_valid(menu._subtitle_status_label) or menu._subtitle_status_label.text.is_empty(): failures.append("Unavailable reason missing " + locale)
	menu.free(); viewport.free()
	print("Listening render: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
