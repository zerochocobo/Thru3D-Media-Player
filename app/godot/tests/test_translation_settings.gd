extends SceneTree
## Toolbox > Translation service: the page in the library menu, the phone form,
## clipboard and file import, and the log page. The key never reaches a row.
const Menu := preload("res://scripts/library_menu.gd")
const Service := preload("res://scripts/translation_service.gd")
const Listening := preload("res://scripts/live_interpretation.gd")
const Protocol := preload("res://scripts/translation_llm_protocol.gd")
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
var checks := 0
var failures: Array[String] = []

class Platform extends "res://tests/account_platform_fixture.gd":
	var stored := ""
	var clipboard := ""
	var form := {}
	var answer := {"state": "waiting"}
	var stops := 0
	func translation_key_load() -> String: return stored
	func translation_key_save(value: String) -> bool: stored = value; return true
	func translation_proxy_for(_scope: String, _url: String) -> String: return ""
	func media_clipboard_text() -> String: return clipboard
	func phone_form_start(json: String) -> String:
		form = JSON.parse_string(json); return JSON.stringify({"url": "http://192.168.1.5:8791/ab2c", "address": "192.168.1.5:8791/ab2c", "minutes": 20})
	func phone_form_poll() -> String: return JSON.stringify(answer)
	func phone_form_stop() -> void: stops += 1
	func subtitle_tasks_request(_json: String) -> bool: return true
	func media_local_browse(_path: String) -> int: return 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label); push_error(label)

func _initialize() -> void: call_deferred("_run")

func button(menu: Menu, target: int) -> Dictionary:
	for item: Dictionary in menu._buttons:
		if item.target == target: return item
	return {}

func row(menu: Menu, key: String, value: Variant = null) -> Dictionary:
	for item: Dictionary in menu.rows:
		if item.has(key) and (value == null or item[key] == value): return item
	return {}

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	Service.stats_path = "user://test_translation_settings_stats.json"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Service.stats_path))
	var settings := ConfigFile.new()
	var platform := Platform.new()
	Service.load_settings(settings, platform)
	var menu := Menu.new()
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	var saves := [0]
	menu.translation_service_changed.connect(func(): saves[0] += 1; Service.save(settings))
	menu._activate(Menu.NAV_BASE + Menu.Section.TOOLBOX)
	var page: RefCounted = menu.translation_settings
	var card: int = Menu.ToolCards.BASE + Menu.ToolCards.ITEMS.size() - 1
	check(Menu.ToolCards.ITEMS.back().kind == "translation" and menu.rows.is_empty(), "the card is the last tool")
	menu._activate(card)
	# Home is a tool of its own: add films, one card per task, the translator beneath.
	check(page.opened and page.page == "home" and page.title() == "Subtitle translation", "the card opens the subtitle home")
	var home: RefCounted = page.home
	var tasks_state := {"subtitle_tasks": {"jobs": []}, "subtitle_task_mode": "original", "listening_target": "zh-Hans", "listening_source": "ja"}
	menu.settings_provider = func(): return {"subtitle_defaults": tasks_state}
	menu.refresh()
	check(menu.rows.is_empty() and button(menu, home.ADD).enabled and not button(menu, home.TARGET).is_empty() and button(menu, home.PAUSE).is_empty(), "home draws the add bar and no rows")
	check(home.target_of(tasks_state) == "" and home.target_of({"subtitle_task_mode": "translated", "listening_target": "en"}) == "en", "only the original is made unless a language is chosen")
	var picked := []
	menu.setting_changed.connect(func(key, value): picked.append([key, value]))
	var opened_films := []
	menu.chosen.connect(func(uri, _title): opened_films.append(uri))
	menu._activate(home.TARGET)
	check(page.page == "target" and menu.rows[0].selected and menu.rows[0].title == "No translation" and page.title() == "Translation", "the target opens as a list with the current choice marked")
	menu._choose(menu.rows.filter(func(r): return r.subtitle_pick[1] == "en")[0])
	check(picked == [["listening_target", "en"], ["subtitle_task_mode", "translated"]] and page.page == "home", "a language turns translation on and returns home")
	picked.clear(); menu._activate(home.TARGET); menu._choose(menu.rows[0])
	check(picked == [["subtitle_task_mode", "original"]], "no translation leaves the live caption language alone")
	picked.clear(); menu._activate(home.SOURCE)
	check(page.page == "source" and menu.rows.any(func(r): return r.selected and r.subtitle_pick[1] == "ja"), "the original language is a list too")
	check(menu.navigate_back() and page.page == "home", "back from a list returns home")
	menu._activate(home.POLICY)
	check(picked == [["subtitle_task_policy", "idle"]], "the background rule flips in place")
	# Who listens has a button of its own, and the newer recognizer is put first, once.
	check(button(menu, home.MODEL).is_empty(), "no recognizer button where there is nothing to choose")
	tasks_state.merge({"listening_model_available": true, "listening_model": "moonshine", "listening_model_installed": false, "listening_model_files": false,
		"listening_model_offered": false, "listening_model_action": ""}, true)
	menu.refresh()
	check(not button(menu, home.MODEL).is_empty() and home.model_label(tasks_state) == "SenseVoice ↓", "the newer recognizer stands on the button before it is fetched")
	menu._activate(home.MODEL)
	check(menu.rows[1].selected and not menu.rows[0].selected and menu.navigate_back() and home.prefers_new(tasks_state), "and is the marked one in the list until the viewer answers")
	# What the player does with the setting.
	var player := func(key, value):
		if key != "listening_model": return
		match value:
			"sensevoice":
				tasks_state.listening_model_offered = true
				if tasks_state.listening_model_installed: tasks_state.listening_model = "sensevoice"
				else: tasks_state.listening_model_action = "confirm"
			"moonshine": tasks_state.listening_model = "moonshine"; tasks_state.listening_model_offered = true
			"install": tasks_state.listening_model_action = "loading"
			"remove": tasks_state.listening_model_action = "remove"
			_: tasks_state.listening_model_action = ""
	menu.setting_changed.connect(player)
	picked.clear(); menu._activate(home.ADD)
	check(picked == [["listening_model", "sensevoice"]] and page.page == "model" and page.title() == "Download SenseVoice?" and not menu.film_picker_mode, "the first add asks for the newer recognizer")
	check(menu.rows.size() == 2 and str(menu.rows[1].title).begins_with("Moonshine"), "declining it reads as the built-in one")
	picked.clear(); menu._choose(menu.rows[1])
	check(picked == [["listening_model", "dismiss"]] and menu.film_picker_mode and not page.opened and home.model_label(tasks_state) == "Moonshine", "declined, the films come next on the built-in one")
	# Films are chosen in a picker of their own: several ticks, then back on the tool.
	check(menu._header_title() == "Choose films" and menu.section == Menu.Section.LOCAL and menu._picker_sections() == [Menu.Section.LOCAL, Menu.Section.SMB, Menu.Section.CLOUD], "the picker browses films only where they can be read")
	menu._local_stack = [{"id": "/storage/emulated/0/Movies", "title": "Movies"}]
	menu._local_entries.assign([{"id": "/storage/emulated/0/Movies/series", "title": "Series", "container": true},
		{"uri": "file:///storage/emulated/0/Movies/a.mkv", "title": "a.mkv", "kind": "video"},
		{"uri": "file:///storage/emulated/0/Movies/b.mp4", "title": "b.mp4", "kind": "video"},
		{"uri": "file:///storage/emulated/0/Movies/disc.iso", "title": "disc.iso", "kind": "video"},
		{"uri": "file:///storage/emulated/0/Movies/song.mp3", "title": "song.mp3", "kind": "audio"},
		{"uri": "file:///storage/emulated/0/Movies/p.jpg", "title": "p.jpg", "kind": "image"}])
	menu._rebuild_rows(); menu.refresh()
	check(menu.rows.size() == 3 and menu.rows.all(func(r): return r.get("folder", false) or r.get("container", false) or str(r.get("uri", "")).get_extension() in ["mkv", "mp4"]), "folders and films, nothing else")
	check(not button(menu, Menu.FILM_PICKER_DONE).enabled, "nothing to make before a film is ticked")
	picked.clear()
	for name in ["a.mkv", "b.mp4", "b.mp4", "b.mp4"]: menu._choose(menu.rows.filter(func(r): return r.get("title") == name)[0])
	check(menu.audio_selection.size() == 2 and button(menu, Menu.FILM_PICKER_DONE).enabled and picked.is_empty() and opened_films.is_empty(), "a film is ticked, not played")
	menu._activate(Menu.FILM_PICKER_DONE)
	check(picked == [["subtitle_task_files", [{"uri": "file:///storage/emulated/0/Movies/a.mkv", "title": "a.mkv"}, {"uri": "file:///storage/emulated/0/Movies/b.mp4", "title": "b.mp4"}]]]
		and not menu.film_picker_mode and menu.section == Menu.Section.TOOLBOX and page.opened and page.page == "home", "the ticked films go to the queue and the tool is back")
	picked.clear(); menu._activate(home.ADD)
	check(picked.is_empty() and menu.film_picker_mode, "asked once: the next add goes straight to the films")
	menu._activate(Menu.CLOSE)
	check(picked.is_empty() and not menu.film_picker_mode and menu.section == Menu.Section.TOOLBOX and page.opened and page.page == "home", "cancel comes back with nothing")
	menu._activate(home.ADD); menu.dismiss()
	check(not menu.film_picker_mode and menu.section == Menu.Section.TOOLBOX, "a closing menu ends the picker")
	if not menu.visible: menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.TOOLBOX); menu._activate(card)
	# The recognizer page: the two models, the download question, its progress.
	picked.clear(); menu._activate(home.MODEL)
	check(page.page == "model" and page.title() == "Speech recognition model" and menu.rows.size() == 2 and menu.rows[0].selected and menu.rows[1].get("detail") == "240 MB", "the recognizers are a list")
	menu._choose(menu.rows[1])
	check(picked == [["listening_model", "sensevoice"]] and page.page == "model" and str(menu.rows[1].title) == "Cancel", "the download is confirmed first")
	check(menu.navigate_back() and page.page == "home" and picked.back() == ["listening_model", "dismiss"], "leaving the question withdraws it")
	menu._activate(home.MODEL); menu._choose(menu.rows[1]); menu._choose(menu.rows[0])
	check(picked.back() == ["listening_model", "install"] and page.page == "model" and menu.rows.size() == 1 and home.model_label(tasks_state) == "SenseVoice ↓", "the page stays while it downloads")
	page._next_refresh = 0; page.tick()
	tasks_state.merge({"listening_model_action": "", "listening_model_installed": true, "listening_model_files": true, "listening_model": "sensevoice"}, true)
	page._next_refresh = 0; page.tick()
	check(page.page == "home" and home.model_label(tasks_state) == "SenseVoice", "a finished download returns to the tool on the new recognizer")
	menu._activate(home.MODEL); menu._choose(menu.rows[0])
	check(picked.back() == ["listening_model", "moonshine"] and page.page == "home", "choosing the built-in one returns home")
	menu._activate(home.MODEL)
	check(menu.rows.size() == 3 and menu.rows[2].icon == "trash", "the downloaded model can be removed while the built-in one is in use")
	tasks_state.sense_in_use = true; menu.refresh()
	check(menu.rows.size() == 2, "not while a task still needs it")
	tasks_state.sense_in_use = false; tasks_state.listening_model_action = "choose"; page._next_refresh = 0; page.tick()
	check(page.page == "source", "a recognizer without the remembered language asks for one")
	tasks_state.listening_model_action = ""; menu.navigate_back()
	# Cards: what each offers follows its tasks_state.
	tasks_state.subtitle_tasks = {"jobs": [
		{"id": "a", "title": "Film A.mkv", "state": "listening", "progress": 40, "uri": "smb://nas/a.mkv", "language": "ja", "target": ""},
		{"id": "b", "title": "Film B.mp4", "state": "complete", "savable": true, "uri": "file:///sdcard/b.mp4", "language": "ja", "target": "zh-Hans"},
		{"id": "c", "title": "Film C.mp4", "state": "error", "reason": "source_unavailable", "uri": "cloud://x/c.mp4"}]}
	page._next_refresh = 0; page.tick()
	check(not button(menu, home.PAUSE).is_empty() and home._live.size() == 3, "tasks appear as cards")
	check(home.actions(tasks_state.subtitle_tasks.jobs[0]).map(func(a): return a.operation) == ["pause", "first", "cancel"] and home.actions(tasks_state.subtitle_tasks.jobs[1]).map(func(a): return a.operation) == ["play", "save", "retranslate", "remove"] and home.actions(tasks_state.subtitle_tasks.jobs[2])[0].operation == "retry", "each card offers what its state allows")
	check("简体中文" in home.detail(tasks_state.subtitle_tasks.jobs[1]), "a finished card names its languages")
	# What saving did: a failure alone on the line, the file names under the save button.
	var kept: Dictionary = tasks_state.subtitle_tasks.jobs[1]
	var ask: String = menu._tips[home.CARD + 4 + 1]
	kept.save_error = "export_changed"
	page._next_refresh = 0; page.tick()
	check(home.detail(kept) == "The video is no longer where it was" and home._tone(kept) == UiTheme.color("danger") and menu.text_width(home.detail(kept), menu.TEXT_AUX) <= home.BAR_WIDTH, "a failed save is said whole, in the card's width")
	check(menu._tips[home.CARD + 4 + 1] == ask + "\n" + home.detail(kept), "and again under the button that was pressed")
	for code: String in home.TaskRows.SAVE_ERRORS:
		for language in ["zh", "zh_Hant", "ja", "en"]:
			I18n.use(language)
			kept.save_error = code
			check(menu.text_width(home.detail(kept), menu.TEXT_AUX) <= home.BAR_WIDTH, "%s fits the card in %s" % [code, language])
	I18n.use("en")
	kept.save_error = ""; kept.saved = "Film B.ja.srt, Film B.zh-Hans.srt"
	page._next_refresh = 0; page.tick()
	check(home.detail(kept).begins_with("Saved · ") and "简体中文" in home.detail(kept) and menu._tips[home.CARD + 4 + 1] == ask + "\nSaved\nFilm B.ja.srt\nFilm B.zh-Hans.srt", "a save names its files under the button")
	kept.saved = ""; page._next_refresh = 0; page.tick()
	picked.clear(); menu._activate(home.CARD + 4 + 1)
	check(picked == [["subtitle_task_command", {"operation": "save", "id": "b"}]], "save beside the video goes to the queue")
	picked.clear(); menu._activate(home.CARD + 4 + 2)
	check(picked == [["subtitle_task_command", {"operation": "retranslate", "id": "b"}]] and home.actions({"state": "complete", "target": ""}).all(func(a): return a.operation != "retranslate"), "a translated film can be translated again; one without a translation cannot")
	var opened := []
	menu.chosen.connect(func(uri, title): opened.append([uri, title]))
	menu._activate(home.CARD + 4)
	check(opened == [["file:///sdcard/b.mp4", "Film B.mp4"]], "a finished film opens from its card")
	# Progress moves where it stands; the page is rebuilt only when its make-up changes.
	var drawn: Node = menu._buttons.back().node
	var width: float = home._live.a.fill.mesh.size.x
	tasks_state.subtitle_tasks.jobs[0].progress = 55
	for i in 3: page._next_refresh = 0; page.tick()
	check(is_instance_valid(drawn) and menu._buttons.back().node == drawn and home._live.a.fill.mesh.size.x > width and "55" in home._live.a.line.text, "progress does not repaint the menu")
	tasks_state.subtitle_tasks.jobs[0].state = "paused"
	page._next_refresh = 0; page.tick(); await process_frame
	check(not is_instance_valid(drawn) or menu._buttons.back().node != drawn, "a change of state redraws the cards")
	tasks_state.subtitle_tasks = {"jobs": [], "adding": 2}
	menu.refresh()
	check(menu._labels.any(func(l): return is_instance_valid(l) and l.text == home.I18n.t("Reading %d films…") % 2), "films being read hold a card")
	tasks_state.subtitle_tasks = {"jobs": []}
	menu._activate(home.SERVICE)
	check(page.page == "settings" and menu.rows.size() == 2 and menu.rows[0].key == "translation_mode", "Microsoft shows only the switch and the log")
	menu._on_choice_changed("translation_mode", "llm")
	check(Service.config.mode == "llm" and saves[0] == 1 and settings.get_value("translation_service", "mode") == "llm", "the choice is saved")
	check(not row(menu, "translation_field", "api_key").is_empty() and row(menu, "translation_field", "api_key").detail == "Not set", "an empty key says so")
	check(not Service.ready() and not row(menu, "translation_action", "test").enabled, "no test without a key")
	# Clipboard: a bare key, then junk.
	platform.clipboard = "  sk-clipboard-key-0001\n"
	menu._choose(row(menu, "translation_action", "paste"))
	check(platform.stored == "sk-clipboard-key-0001" and Service.ready(), "a pasted key is stored by the platform")
	check(row(menu, "translation_field", "api_key").detail == "••••0001", "only the last four characters show")
	check(not JSON.stringify(menu.rows).contains("clipboard-key") and not settings.encode_to_text().contains("clipboard-key"), "the key is in no row and not in settings")
	platform.clipboard = "two words"
	menu._choose(row(menu, "translation_action", "paste"))
	check(platform.stored == "sk-clipboard-key-0001" and page.notice == "No key or settings found", "junk does not replace the key")
	platform.clipboard = JSON.stringify({"provider": "ollama", "base_url": "http://192.168.1.9:11434/v1", "model": "qwen3:8b", "style": "anime"})
	menu._choose(row(menu, "translation_action", "paste"))
	check(Service.config.provider == "ollama" and Service.config.model == "qwen3:8b" and Service.config.style == "anime" and platform.stored == "sk-clipboard-key-0001", "a settings file without a key keeps the key")
	# Choices.
	menu._on_choice_changed("translation_proxy", "playback")
	menu._on_choice_changed("translation_style", "custom")
	check(Service.config.proxy == "playback" and not row(menu, "translation_field", "style_custom").is_empty(), "custom style opens its note")
	menu._on_choice_changed("translation_provider", "deepseek")
	check(Service.config.base_url == "https://api.deepseek.com" and Service.config.model == "deepseek-flash", "a preset brings its address and model")
	check(not menu.translation_settings.choose("depth_backend", "cpu"), "other settings are not ours")
	# Phone form.
	menu._choose(row(menu, "translation_action", "phone"))
	var phone := row(menu, "translation_action", "phone")
	check(phone.detail.contains("192.168.1.5:8791/ab2c") and phone.selected, "the address to type is on the row")
	var fields: Array = platform.form.fields
	check(fields.any(func(f): return f.id == "api_key" and f.type == "password" and not f.has("value")), "the form never carries the stored key")
	check(not JSON.stringify(platform.form).contains("clipboard-key"), "nor anywhere else in it")
	platform.answer = {"state": "received", "values": {"provider": "openai", "base_url": "https://api.deepseek.com", "model": "deepseek-flash", "api_key": "sk-from-phone-9999", "style_custom": "Keep names."}}
	page._next_poll = 0; page.tick()
	check(Service.config.provider == "openai" and Service.config.base_url == "https://api.openai.com/v1" and Service.config.model == "gpt-6-luna", "a new service with untouched fields takes its own address and model")
	check(platform.stored == "sk-from-phone-9999" and Service.config.style_custom == "Keep names." and page.notice == "Saved from the phone", "phone values are applied once")
	check(row(menu, "translation_action", "phone").selected == false, "the form row is idle again")
	menu._choose(row(menu, "translation_action", "phone"))
	platform.answer = {"state": "stopped"}
	page._next_poll = 0; page.tick()
	check(page.notice == "The page has closed", "an expired page says so")
	# Model list and test replies.
	page._pending = "models"
	page._reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"data": [{"id": "b-model"}, {"id": "a-model"}]}).to_utf8_buffer())
	check(page.page == "models" and menu.rows.size() == 2 and menu.rows[0].title == "a-model", "models are listed in order")
	menu._choose(menu.rows[0])
	check(page.page == "settings" and Service.config.model == "a-model", "picking one returns to the page")
	page._pending = "test"
	page._reply(HTTPRequest.RESULT_SUCCESS, 401, PackedStringArray(), PackedByteArray())
	check(page.notice == "Key rejected", "a rejected key is named")
	page._pending = "test"
	page._reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"choices": [{"message": {"content": "おはようございます。"}}]}).to_utf8_buffer())
	check(page.notice == "Working", "a translated line passes the test")
	page._pending = "test"
	page._reply(HTTPRequest.RESULT_SUCCESS, 500, PackedStringArray(), PackedByteArray())
	check(page.notice == "HTTP 500", "other failures show the status")
	# A model that rejects the preset's extra fields is asked again without them.
	Service.plain = false; page._pending = "test"
	page._reply(HTTPRequest.RESULT_SUCCESS, 400, PackedStringArray(), PackedByteArray())
	check(Service.plain and page._pending == "test", "HTTP 400 retries the test with the bare request")
	page._reply(HTTPRequest.RESULT_SUCCESS, 400, PackedStringArray(), PackedByteArray())
	check(page.notice == "HTTP 400" and page._pending.is_empty(), "a second 400 is reported")
	menu._on_choice_changed("translation_provider", "deepseek")
	menu._on_choice_changed("translation_provider", "openai")
	check(not Service.plain, "another service starts with its tuned request again")
	# Settings file: steps, a sample written by the headset, mistakes named.
	var folder := OS.get_user_data_dir().path_join("translation_file_test")
	DirAccess.make_dir_recursive_absolute(folder)
	var file_path := folder.path_join("thru3d-translation.json")
	DirAccess.remove_absolute(file_path)
	page.file_folders = [folder]
	menu._choose(row(menu, "translation_action", "file_page"))
	check(page.page == "file" and row(menu, "translation_action", "file").detail == "File not found" and row(menu, "translation_action", "file_delete").is_empty(), "the file page opens with nothing found")
	menu._choose(row(menu, "translation_action", "file"))
	check(page.notice.begins_with("File not found"), "importing nothing says where to put the file")
	menu._choose(row(menu, "translation_action", "file_sample"))
	check(FileAccess.file_exists(file_path) and not row(menu, "translation_action", "file_sample").enabled, "the headset writes a sample once")
	var stored_before: String = platform.stored
	menu._choose(row(menu, "translation_action", "file"))
	check(page.notice.contains("PASTE-YOUR-KEY-HERE") and platform.stored == stored_before, "the untouched sample is refused")
	var sample_text := FileAccess.get_file_as_string(file_path)
	var out := FileAccess.open(file_path, FileAccess.WRITE); out.store_string(sample_text.replace("\"model\"", "\"modle\"")); out.close()
	menu._choose(row(menu, "translation_action", "file"))
	check(page.notice.contains("modle") and platform.stored == stored_before, "a misspelt line is named and nothing is applied")
	out = FileAccess.open(file_path, FileAccess.WRITE); out.store_string(sample_text.replace("PASTE-YOUR-KEY-HERE", "sk-file-key-7777")); out.close()
	menu._choose(row(menu, "translation_action", "file"))
	check(platform.stored == "sk-file-key-7777" and page.notice.contains("delete it"), "a filled-in file imports and asks to be deleted")
	menu._choose(row(menu, "translation_action", "file_delete"))
	check(not FileAccess.file_exists(file_path) and row(menu, "translation_action", "file_delete").is_empty(), "the file can be deleted from the page")
	check(menu.navigate_back() and page.page == "settings", "back leaves the file page")
	# Log and totals. What was said is kept only when asked for.
	check(Service.keep_text, "the log keeps lines unless told not to")
	Service.count("OpenAI · a-model", 3, 800, "", 120, 30, true)
	Service.count("OpenAI · a-model", 0, 0, "refused")
	Service.record({"use": "film", "service": "Bing", "chain": "OpenAI · a-model", "lines": 2, "ms": 900, "result": "refused", "context": 4, "pairs": [{"source": "原文一", "text": "译文一"}, {"source": "原文二", "text": "译文二"}]})
	menu._choose(row(menu, "translation_action", "log"))
	check(page.page == "log" and menu.rows[0].title == "OpenAI · a-model" and menu.rows[0].detail.contains("2 requests") and menu.rows[0].detail.contains("Refused 1") and menu.rows[0].detail.contains("120 + 30"), "totals by service")
	var entry := row(menu, "translation_log", 0)
	check(entry.title.contains("Whole film") and entry.detail.contains("OpenAI · a-model → Refused") and entry.detail.contains("4 lines of context"), "a handed-on batch shows who refused")
	var before := menu.rows.size()
	menu._choose(entry)
	var at := menu.rows.find(row(menu, "translation_log", 0))
	check(menu.rows.size() == before + 2 and menu.rows[at + 2].title == "译文二" and menu.rows[at + 2].detail == "原文二", "a batch opens to its lines")
	check(not row(menu, "translation_action", "forget").is_empty(), "kept lines can be deleted")
	menu._choose(row(menu, "translation_action", "forget"))
	check(Service.log.size() == 1 and Service.log[0].pairs.is_empty() and not row(menu, "translation_log", 0).enabled and row(menu, "translation_action", "forget").is_empty(), "one press deletes the lines and keeps the numbers")
	Service.record({"use": "live", "service": "Bing", "lines": 1, "pairs": [{"source": "秘密", "text": "secret"}]})
	menu._on_choice_changed("translation_log_text", "off")
	check(Service.log.all(func(r): return r.pairs.is_empty()) and settings.get_value("translation_service", "log_text", true) == false, "turning it off forgets the lines already held and is saved")
	Service.record({"use": "live", "service": "Bing", "lines": 1, "pairs": [{"source": "秘密", "text": "secret"}]})
	check(Service.log[0].pairs.is_empty(), "nothing is kept while it is off")
	Service.log.remove_at(0); Service.log.remove_at(0)
	menu._on_choice_changed("translation_log_text", "on")
	menu._choose(row(menu, "translation_action", "reset"))
	check(not Service.stats.engines.is_empty() and row(menu, "translation_action", "reset").selected, "the first press only arms the reset")
	menu._choose(row(menu, "translation_action", "reset"))
	check(Service.stats.engines.is_empty() and Service.log.size() == 1, "the second clears totals, not the log")
	# Back: log → settings → cards; leaving the section closes the form.
	check(menu.navigate_back() and page.page == "settings" and page.opened, "back leaves the log first")
	menu._choose(row(menu, "translation_action", "phone"))
	var stops := platform.stops
	check(menu.navigate_back() and page.opened and page.page == "home" and "OpenAI" in button(menu, page.home.SERVICE).node.get_child(0).text, "back returns home, which names the service in use")
	check(menu.navigate_back() and not page.opened and platform.stops == stops + 1 and menu.rows.is_empty(), "back closes the page and the phone form")
	menu._activate(card); menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	check(not page.opened, "another section closes it too")
	# The listening panel offers the style only while the viewer's model is in use.
	var state := {"listening_available": true, "listening_enabled": true, "listening_target": "zh-Hans", "listening_source": "ja"}
	var style := Listening.rows(state).filter(func(r): return r.get("field", {}).get("key") == "translation_style")
	check(style.size() == 1 and style[0].field.value == Service.config.style, "the listening panel has the style row")
	Service.apply({"mode": "microsoft"})
	check(Listening.rows(state).filter(func(r): return r.get("field", {}).get("key") == "translation_style").is_empty(), "not with Microsoft")
	check(not JSON.stringify(Service.diagnostics()).contains("from-phone"), "diagnostics carry no key")
	# Chinese viewers start on DeepSeek; a Gemini preset that never had a key was not a choice.
	var untouched := ConfigFile.new()
	var old := ConfigFile.new()
	for field in ["provider", "base_url", "model"]: old.set_value(Service.SECTION, field, {"provider": "gemini", "base_url": Protocol.PRESETS.gemini.base, "model": Protocol.PRESETS.gemini.model}[field])
	old.set_value(Service.SECTION, "mode", "llm")
	platform.stored = ""; Service.key = ""
	check(Service.defaults().provider == "gemini", "Gemini first outside Chinese")
	Service.load_settings(old, platform)
	check(Service.config.provider == "gemini", "and a stored Gemini stays")
	for language in ["zh", "zh_Hant"]:
		I18n.use(language)
		Service.load_settings(untouched, platform)
		check(Service.config.provider == "deepseek" and Service.config.base_url == Protocol.PRESETS.deepseek.base and Service.config.model == Protocol.PRESETS.deepseek.model, "DeepSeek first in " + language)
	Service.load_settings(old, platform)
	check(Service.config.provider == "deepseek" and Service.config.model == Protocol.PRESETS.deepseek.model and Service.config.mode == "llm", "a keyless Gemini preset moves over")
	platform.stored = "sk-mine"
	Service.load_settings(old, platform)
	check(Service.config.provider == "gemini" and Service.config.model == Protocol.PRESETS.gemini.model, "a Gemini that has a key is the viewer's own")
	platform.stored = ""; I18n.use("en")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Service.stats_path))
	Service.config = Service.defaults(); Service.key = ""; Service.platform = null; Service.log.clear()
	menu.free(); platform.free()
	print("translation settings checks=%d failures=%d" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)
