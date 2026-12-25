extends SceneTree
## Toolbox > Translation service: the page in the library menu, the phone form,
## clipboard and file import, and the log page. The key never reaches a row.
const Menu := preload("res://scripts/modern_ui/library.gd")
const Form := preload("res://scripts/translation_form.gd")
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
	func media_cloud_browse(_path: String, _force: bool) -> int: return 0

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label); push_error(label)

func _initialize() -> void: call_deferred("_run")

func button(menu: Menu, target: int) -> Dictionary:
	for item: Dictionary in menu._buttons:
		if item.target == target: return item
	return {}

## Whether any label on the menu, at any depth, carries the text.
func written(node: Node, text: String) -> bool:
	if node is Label3D and node.is_visible_in_tree() and text in node.text: return true
	for child in node.get_children():
		if written(child, text): return true
	return false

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
	if "modern" in OS.get_cmdline_user_args(): menu.ui_prefs.layout = "modern"
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	var saves := [0]
	menu.translation_service_changed.connect(func(): saves[0] += 1; Service.save(settings))
	menu._activate(Menu.NAV_BASE + Menu.Section.TOOLBOX)
	var page: RefCounted = menu.translation_settings
	var card: int = Menu.ToolCards.BASE + Menu.ToolCards.ITEMS.find_custom(func(item): return item.kind == "translation")
	check(card == Menu.ToolCards.BASE + 1 and menu.rows.is_empty(), "subtitle translation follows Connect to PC")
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
	menu.status = "Loading…"
	menu._activate(Menu.CLOSE)
	check(picked.is_empty() and not menu.film_picker_mode and menu.section == Menu.Section.TOOLBOX and page.opened and page.page == "home", "cancel comes back with nothing")
	check(menu.status.is_empty(), "and the picker's listing status does not follow it back")
	# A drive lists a moved folder by its ID all the same: after such a miss the picker starts at the drive.
	var place := [menu.section, menu._cloud_stack.duplicate(true)]
	menu.section = Menu.Section.CLOUD
	menu._cloud_stack.assign([{"id": "/account", "title": "115", "provider": "115_open"}, {"id": "/account/Downloads", "title": "Downloads", "cloud_id": "7"}, {"id": "/account/Downloads/Show", "title": "Show", "cloud_id": "8"}])
	menu._remember_picker_location(Menu.FILM_PICKER_SCOPE)
	menu.section = place[0]; menu._cloud_stack.assign(place[1])
	for miss in [["", 3], ["source_unavailable", 3], ["source_missing", 1]]:
		tasks_state.subtitle_tasks = {"jobs": [], "add_error": miss[0]}
		menu._activate(home.ADD)
		check(menu.film_picker_mode and menu.section == Menu.Section.CLOUD and menu._cloud_stack.size() == miss[1], "the picker returns to its last folder unless the film was gone from it (%s)" % miss[0])
		menu._activate(Menu.CLOSE)
	tasks_state.subtitle_tasks = {"jobs": []}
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
		for language in I18n.ids():
			I18n.use(language)
			kept.save_error = code
			check(menu.text_width(home.detail(kept), menu.TEXT_AUX) <= home.BAR_WIDTH, "%s fits the card in %s" % [code, language])
	# Every other state is read whole too, at most one size down.
	var states := [{"state": "queued", "progress": 100}, {"state": "translating", "translated": 9999, "total": 9999}, {"state": "paused"}, {"state": "cancelled"}, {"state": "error"},
		{"state": "queued", "reason": "playback_priority", "progress": 100}, {"state": "queued", "reason": "resources", "progress": 100}]
	for phase in ["", "models", "model_load", "audio_open"]: states.append({"state": "listening", "progress": 100, "speed": 12.3, "phase": phase})
	for reason in ["source_unavailable", "source_incomplete", "source_changed", "model_missing", "model_changed", "cache_write_error", "cache_full", "translation_error"]:
		states.append({"state": "error", "reason": reason})
	for row: Dictionary in home.Live.BASE_LANGS + home.Live.PACK_LANGS + home.Live.EXTRA_LANGS:
		for target: Dictionary in home.target_choices():
			states.append({"state": "complete", "language": row.value, "target": target.value, "saved": "a.srt"})
	for language in I18n.ids():
		I18n.use(language)
		var cut := states.filter(func(job): return menu.text_width(home.detail(job), home.line_size(home.detail(job))) > home.BAR_WIDTH)
		check(cut.is_empty(), "no state line is cut off in %s: %s" % [language, cut.map(func(job): return home.detail(job))])
	I18n.use("en")
	var long_line := {"state": "error", "reason": "model_changed"}
	check(home.line_size(home.detail(long_line)) == menu.TEXT_AUX - 1 and home.line_size(home.detail({"state": "paused"})) == menu.TEXT_AUX, "a line that is too long goes one size down, others stay")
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
	var form: RefCounted = page.form
	var sent := []
	form.transport = func(kind, url): sent.append([kind, url])
	var ids: Array = Form.services()
	var ok := JSON.stringify({"choices": [{"message": {"content": "おはようございます。"}}]}).to_utf8_buffer()
	var none := PackedStringArray()
	var shows := func(text: String) -> bool: return written(menu, text)
	# The services are cards, as the media servers are; the one translating is lit.
	check(page.page == "settings" and menu.rows.is_empty() and ids[0] == "microsoft" and ids.size() == 7 and button(menu, Form.CARD + 7).is_empty(), "the services are cards, Microsoft first")
	check(Service.config.mode == "microsoft" and button(menu, Form.CARD).base_color == menu.SELECTED and button(menu, Form.CARD + 1).base_color != menu.SELECTED, "Microsoft is lit while it translates")
	for id in ["deepseek", "openai", "gemini", "openrouter"]:
		check(written(button(menu, Form.CARD + ids.find(id)).node, "Requires your API key") and not Service.choose(id), id + " requires a user-supplied key")
	check(Service.choices().size() == 1 and shows.call("Built in"), "only Microsoft is available without configuration")
	# A service with an address of its own asks for a model and a key, and nothing else.
	menu._activate(Form.CARD + ids.find("deepseek"))
	check(page.page == "form" and page.title() == "DeepSeek" and button(menu, Form.HTTP).is_empty() and button(menu, Form.FIELD).is_empty() and not button(menu, Form.FIELD + 2).is_empty() and not button(menu, Form.FIELD + 3).is_empty(), "DeepSeek asks for a model and a key")
	check(form.field == "key" and button(menu, Form.SUBMIT).enabled and not button(menu, Form.KEY).is_empty(), "the key takes the keyboard, and Test and save is on the page")
	menu._activate(Form.SUBMIT)
	check(sent.is_empty() and form.status == "Enter the API key first" and shows.call("Enter the API key first") and Service.config.mode == "microsoft", "no test without a key, and the page says what is missing")
	menu._activate(Form.KEY + 21); menu._activate(Form.BASE + 1); menu._activate(Form.KEY + 27); menu._activate(Form.KEY + 27)
	check(form.draft.key == "sKk" and not form.shift, "the keyboard types into the field, shift for one letter")
	menu._activate(Form.BASE + 4); menu._activate(Form.BASE + 3)
	check(form.draft.key == "sK", "backspace deletes, and a key has no spaces")
	platform.clipboard = "  sk-clipboard-key-0001\n"
	menu._activate(Form.BASE + 5)
	check(form.draft.key == "sk-clipboard-key-0001" and not shows.call("clipboard-key") and shows.call("•••••"), "a pasted key replaces the field and shows as dots")
	menu._activate(Form.REVEAL)
	check(shows.call("sk-clipboard-key-0001"), "the eye shows what was typed")
	menu._activate(Form.REVEAL)
	menu._activate(Form.SUBMIT)
	check(sent == [["test", "https://api.deepseek.com/chat/completions"]] and form.busy == "test" and not button(menu, Form.SUBMIT).enabled and shows.call("Testing…"), "Test and save asks the service")
	check(Service.config.mode == "microsoft" and platform.stored.is_empty(), "nothing is saved before the test has passed")
	form.reply(HTTPRequest.RESULT_SUCCESS, 401, none, PackedByteArray())
	check(form.status == "Key rejected" and form.field == "key" and Service.config.mode == "microsoft" and platform.stored.is_empty() and page.page == "form", "a rejected key is named and nothing is saved")
	menu._activate(Form.SUBMIT); form._started -= 1500
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, ok)
	check(Service.config.mode == "llm" and Service.config.provider == "deepseek" and Service.config.model == "deepseek-flash" and platform.stored == "sk-clipboard-key-0001" and Service.ready(), "a test that passes saves the service and its key")
	check(page.page == "settings" and "DeepSeek" in form.result and "1.5 s" in form.result and shows.call(form.result) and saves[0] >= 1 and settings.get_value("translation_service", "mode") == "llm", "the cards come back with the result")
	check(button(menu, Form.CARD + ids.find("deepseek")).base_color == menu.SELECTED and button(menu, Form.CARD).base_color != menu.SELECTED and shows.call("In use · deepseek-flash"), "the card in use is lit and names its model")
	check(not settings.encode_to_text().contains("clipboard-key") and not shows.call("clipboard-key"), "the key is in no label and not in settings")
	# The saved key is used again, shown only by its last four characters.
	menu._activate(Form.CARD + ids.find("deepseek"))
	check(form.field == "model" and form.draft.key.is_empty() and shows.call("••••0001 · Saved"), "only the last four characters of a saved key show")
	menu._activate(Form.SUBMIT)
	check(form._candidate.key == "sk-clipboard-key-0001" and sent.size() == 3, "an untouched key field keeps the saved key")
	# A model that rejects the preset's extra fields is asked again without them.
	form.reply(HTTPRequest.RESULT_SUCCESS, 400, none, PackedByteArray())
	check(form._plain and form.busy == "test" and sent.size() == 4, "HTTP 400 retries the test with the bare request")
	form.reply(HTTPRequest.RESULT_SUCCESS, 400, none, PackedByteArray())
	check(form.status == "HTTP 400" and form.busy.is_empty(), "a second 400 is reported")
	menu._activate(Form.SUBMIT)
	form.reply(HTTPRequest.RESULT_SUCCESS, 404, none, JSON.stringify({"error": {"message": "model \"x\" not found\nsk-clipboard-key-0001"}}).to_utf8_buffer())
	check(form.status == "HTTP 404 · model \"x\" not found …", "other failures show the status and the service's own words, never the key")
	menu._activate(Form.SUBMIT); form.reply(HTTPRequest.RESULT_TIMEOUT, 0, none, PackedByteArray())
	check(form.status == "Timed out", "a service that does not answer in time is named")
	# A model that thinks is allowed: the test is asked again with room and time for the thinking.
	var thinking := JSON.stringify({"choices": [{"finish_reason": "length", "message": {"content": "", "reasoning": "Let me think about how to translate this greeting carefully"}}]}).to_utf8_buffer()
	menu._activate(Form.SUBMIT); form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, thinking)
	check(form.busy == "test" and form._thinks and form._request == null and shows.call("The model is thinking. Waiting longer…"), "an answer that is only thinking is asked again, saying so")
	check("\"max_tokens\":%d" % (Protocol.MAX_OUTPUT_TOKENS + Protocol.THINKING_TOKENS) in Protocol.request_body(form._candidate.config, [{"text": "a", "source": "en", "target": "ja"}], [], false, {}, true), "with room for the thinking, even on a paid service")
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, thinking)
	check(form.status == "The model kept thinking and gave no translation" and form.busy.is_empty(), "only a second answer of thinking alone is reported")
	menu._activate(Form.SUBMIT); form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"choices": [{"message": {"content": "<think>hm</think>"}}]}).to_utf8_buffer())
	check(form.busy == "test" and form._thinks, "thinking left in the answer counts too")
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"choices": [{"message": {"content": "Okay, so greeting. </think>

おはようございます。"}}]}).to_utf8_buffer())
	check(Service.thinks and Service.config.mode == "llm" and "Thinks: suited to whole films" in form.result and page.page == "settings", "a model that thinks is saved, marked as best for whole films")
	menu._activate(Form.CARD + ids.find("deepseek"))
	menu._activate(Form.SUBMIT); form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"choices": [{"message": {"content": "I'm sorry, but as an AI language model I cannot help with that request because it may violate the policy sk-clipboard-key-0001 and other things"}}]}).to_utf8_buffer())
	check(form.status.begins_with("The model did not answer with a translation: I'm sorry, but as an AI") and not form.status.contains("clipboard-key"), "an answer that is no translation is quoted, never the key")
	menu._activate(Form.SUBMIT); form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"choices": [{"finish_reason": "content_filter", "message": {"content": ""}}]}).to_utf8_buffer())
	check(form.status == "The model refused to translate", "a refusal is named")
	menu._activate(Form.SUBMIT); form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, "<html>login</html>".to_utf8_buffer())
	check(form.status == "The answer is not a chat reply. Check the address", "a page that is no chat reply points at the address")
	# The list button brings the service's models; picking one fills the field.
	menu._activate(Form.LIST)
	check(sent.back() == ["models", "https://api.deepseek.com/models"] and shows.call("Loading…"), "the list button asks for the models")
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"data": [{"id": "b-model"}, {"id": "a-model"}]}).to_utf8_buffer())
	check(page.page == "models" and menu.rows.size() == 2 and menu.rows[0].title == "a-model", "models are listed in order")
	var asked := sent.size()
	menu._choose(menu.rows[0])
	check(page.page == "form" and form.draft.model == "a-model" and form.field == "model" and sent.size() == asked and Service.config.model == "deepseek-flash", "picking one returns to the form and saves nothing yet")
	check(menu.navigate_back() and page.page == "settings", "back leaves the form")
	menu._activate(Form.CARD + ids.find("deepseek"))
	check(form.draft.model == "a-model", "what was typed is still there on coming back")
	# Ollama: the computer's IP is all that has to be typed.
	menu.navigate_back(); menu._activate(Form.CARD + ids.find("ollama"))
	check(page.title() == "Ollama" and not button(menu, Form.HTTP).is_empty() and button(menu, Form.HTTP).base_color != button(menu, Form.HTTPS).base_color and button(menu, Form.FIELD + 3).is_empty() and form.field == "host", "Ollama asks for an address and a model, no key")
	check(shows.call("11434") and form.draft.host.is_empty() and form.draft.port.is_empty(), "no made-up address; the usual port shows dimmed")
	asked = sent.size()
	menu._activate(Form.SUBMIT)
	check(sent.size() == asked and form.status == "Enter the domain or IP first", "an empty address is asked for")
	for character in "192.168.1.9": form._type("append", character)
	menu._activate(Form.SUBMIT)
	check(sent.back() == ["models", "http://192.168.1.9:11434/v1/models"] and form.draft.host == "192.168.1.9" and not form.draft.https, "a bare IP is enough: http, Ollama's port and /v1 are filled in")
	form.reply(HTTPRequest.RESULT_CANT_CONNECT, 0, none, PackedByteArray())
	check(form.status.begins_with("No answer. Check the IP; Ollama must listen") and Service.config.provider == "deepseek", "a computer that does not answer says what to check")
	menu._activate(Form.SUBMIT)
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"data": []}).to_utf8_buffer())
	check(form.status == "No models are installed in Ollama yet" and form.field == "model", "an Ollama without models says so")
	menu._activate(Form.SUBMIT)
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"data": [{"id": "qwen3:8b"}, {"id": "gemma3:4b"}]}).to_utf8_buffer())
	check(page.page == "models" and menu.rows[0].title == "gemma3:4b", "its models are offered when none is chosen")
	menu._choose(menu.rows[1])
	check(page.page == "form" and sent.back() == ["test", "http://192.168.1.9:11434/v1/chat/completions"] and form.draft.model == "qwen3:8b", "picking one goes straight on to the test")
	check("\"reasoning_effort\":\"none\"" in Protocol.request_body(form._candidate.config, [{"text": "a", "source": "en", "target": "ja"}], []) and "\"max_tokens\":%d" % Protocol.MAX_OUTPUT_TOKENS in Protocol.request_body(form._candidate.config, [{"text": "a", "source": "en", "target": "ja"}], []), "a model at home is asked not to think and is not held to a few tokens")
	form._started -= 6000
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, ok)
	check(Service.config.provider == "ollama" and Service.config.base_url == "http://192.168.1.9:11434/v1" and Service.config.model == "qwen3:8b" and Service.ready(), "Ollama is saved once it answers")
	check(Service.key.is_empty() and not platform.stored.contains("\"ollama\"") and Service.keys.get("deepseek") == "sk-clipboard-key-0001", "the key of another service is not carried over to this one, and stays its own")
	check("live captions wait only 4 s" in form.result, "a slow answer warns about live captions")
	# Each service keeps what it was saved with: one press switches back, the pencil edits.
	check(not button(menu, Form.EDIT + ids.find("deepseek")).is_empty() and shows.call("Saved · deepseek-flash") and button(menu, Form.EDIT + ids.find("ollama")).is_empty(), "a saved service shows its model and a pencil")
	asked = sent.size()
	menu._activate(Form.CARD + ids.find("deepseek"))
	check(page.page == "settings" and sent.size() == asked and Service.config.provider == "deepseek" and Service.config.model == "deepseek-flash" and Service.key == "sk-clipboard-key-0001" and Service.ready(), "one press brings a saved service back, key and all")
	check(Service.profiles.ollama.base_url == "http://192.168.1.9:11434/v1" and Service.profiles.ollama.model == "qwen3:8b" and settings.get_value("translation_service", "profiles").ollama.model == "qwen3:8b" and not settings.encode_to_text().contains("clipboard-key"), "the other service is kept in settings, never its key")
	menu._activate(Form.CARD + ids.find("ollama"))
	check(Service.config.provider == "ollama" and Service.config.base_url == "http://192.168.1.9:11434/v1" and Service.config.model == "qwen3:8b" and Service.key.is_empty() and Service.ready(), "and so does Ollama, with its own address")
	var reloaded := ConfigFile.new(); Service.save(reloaded)
	Service.load_settings(reloaded, platform)
	check(Service.config.provider == "ollama" and Service.profiles.deepseek.model == "deepseek-flash" and Service.keys.get("deepseek") == "sk-clipboard-key-0001", "both come back after a restart")
	check(Service.read_keys("sk-old-single-key", "openai") == {"openai": "sk-old-single-key"} and Service.read_keys("{\"keys\": {\"gemini\": \" g-key-123 \", \"nope\": \"x\", \"openai\": 5}}", "openai") == {"gemini": "g-key-123"}, "one key from before belongs to the service in use; a map is read by service")
	menu._activate(Form.CARD + ids.find("ollama"))
	form.draft.model = ""; menu._activate(Form.SUBMIT)
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, JSON.stringify({"data": [{"id": "qwen3:8b"}]}).to_utf8_buffer())
	check(form.busy == "test" and form.draft.model == "qwen3:8b" and page.page == "form", "a single model is taken without asking")
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, ok)
	# What gets typed for an address is put right.
	menu._activate(Form.CARD + ids.find("ollama"))
	form.draft.host = "localhost"; form.draft.scheme_set = false; menu._activate(Form.SUBMIT)
	form.reply(HTTPRequest.RESULT_CANT_CONNECT, 0, none, PackedByteArray())
	check(form.status == "localhost is this headset. Enter the computer's IP", "localhost on a headset is the headset")
	form.draft.host = "https://my.example.com:8443/ollama/v1"; form.draft.port = ""; form.draft.scheme_set = false
	menu._activate(Form.FIELD + 2)
	check(form.draft.https and form.draft.host == "my.example.com/ollama/v1" and form.draft.port == "8443" and form.field == "model", "a whole address typed for the host is split into its parts")
	form.draft.host = "192.168.1.9：11434/api/chat"; form.draft.port = ""; form.draft.scheme_set = false
	check(form._tidy() and not form.draft.https and form.draft.host == "192.168.1.9" and form.draft.port.is_empty() and form._base() == "http://192.168.1.9:11434/v1", "a full-width colon and Ollama's own path are put right")
	menu._activate(Form.HTTPS)
	check(form.draft.https and form._base() == "https://192.168.1.9/v1" and shows.call("443"), "http | https is a choice, and the blank port follows it")
	form.draft.host = "ftp://x"; menu._activate(Form.SUBMIT)
	check(form.status == "Invalid address" and form.field == "host", "what is no address is refused, not dropped in silence")
	check(Protocol.merge_config({}, {"provider": "ollama", "base_url": "192.168.1.7"}).base_url == "http://192.168.1.7:11434/v1" and Protocol.merge_config({}, {"provider": "custom", "base_url": "192.168.1.7:1234"}).base_url == "http://192.168.1.7:1234/v1", "a file or a stored setting with a bare IP is completed the same way")
	# Phone page: this service's fields, never the stored key.
	menu.navigate_back(); menu._activate(Form.EDIT + ids.find("deepseek"))
	check(page.page == "form" and page.title() == "DeepSeek", "the pencil opens a saved service's form")
	form.draft.key = "sk-clipboard-key-0001"; form.draft.model = "deepseek-flash"
	menu._activate(Form.SUBMIT); form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, ok)
	menu._activate(Form.CARD + ids.find("deepseek"))
	menu._activate(Form.PHONE)
	check(form.waiting() and shows.call("192.168.1.5:8791/ab2c") and button(menu, Form.PHONE).base_color == menu.ACCENT, "the address to type is on the page")
	var fields: Array = platform.form.fields
	check(fields.any(func(f): return f.id == "api_key" and f.type == "password" and not f.has("value")) and not fields.any(func(f): return f.id == "base_url"), "the form never carries the stored key")
	check(not JSON.stringify(platform.form).contains("clipboard-key"), "nor anywhere else in it")
	platform.answer = {"state": "received", "values": {"model": "deepseek-pro", "api_key": "sk-from-phone-9999"}}
	form._next_poll = 0; page.tick()
	check(not form.waiting() and form.busy == "test" and form.draft.model == "deepseek-pro", "what was typed on the phone goes straight to the test")
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, ok)
	check(platform.stored == "sk-from-phone-9999" and Service.config.model == "deepseek-pro" and page.page == "settings", "and is saved once it passes")
	menu._activate(Form.CARD + ids.find("deepseek")); menu._activate(Form.PHONE)
	platform.answer = {"state": "stopped"}
	form._next_poll = 0; page.tick()
	check(form.status == "The page has closed", "an expired page says so")
	platform.answer = {"state": "waiting"}
	menu.navigate_back()
	# Microsoft is one press; the viewer's own service stays set up.
	menu._activate(Form.CARD)
	check(Service.config.mode == "microsoft" and Service.config.provider == "deepseek" and platform.stored == "sk-from-phone-9999" and button(menu, Form.CARD).base_color == menu.SELECTED, "Microsoft takes over with one press")
	check(button(menu, Form.OPTIONS).is_empty() and not button(menu, Form.IMPORT).is_empty() and not button(menu, Form.LOG).is_empty() and not shows.call("Variety") and not shows.call("General use"), "Microsoft takes no style: no options, and no style named, while it translates")
	asked = sent.size()
	menu._activate(Form.CARD + ids.find("deepseek"))
	check(Service.config.mode == "llm" and Service.config.model == "deepseek-pro" and sent.size() == asked and page.page == "settings", "and the saved service comes back with one press")
	# An incomplete active configuration never gets a selected card or an options button.
	Service.config.model = ""; menu.refresh()
	check(shows.call("Select Microsoft or test and save a service") and Service.missing() == "model" and not Service.ready(), "an unfinished service cannot be chosen")
	check(button(menu, Form.CARD + ids.find("deepseek")).base_color != menu.SELECTED and button(menu, Form.OPTIONS).is_empty() and Service.choice().is_empty(), "an unfinished model has no checkmark or options")
	menu.navigate_back()
	check("Not finished" in button(menu, page.home.SERVICE).node.get_child(0).text, "and on the tool's own page")
	Service.config.model = "deepseek-pro"
	menu._activate(home.SERVICE)
	# Options: what applies to any service.
	check(not button(menu, Form.OPTIONS).is_empty() and shows.call("Options · General use"), "the viewer's own model has its options, named by the style")
	menu._activate(Form.OPTIONS)
	check(page.page == "options" and menu.rows[0].key == "translation_style" and not row(menu, "translation_field", "film_model").is_empty(), "options hold the style, the whole-film model and the connection")
	menu._on_choice_changed("translation_proxy", "playback")
	menu._on_choice_changed("translation_style", "custom")
	check(Service.config.proxy == "playback" and not row(menu, "translation_field", "style_custom").is_empty(), "custom style opens its note")
	check(not menu.translation_settings.choose("depth_backend", "cpu"), "other settings are not ours")
	check(menu.navigate_back() and page.page == "settings", "back leaves the options")
	# Settings file: steps, a sample written by the headset, mistakes named.
	var folder := OS.get_user_data_dir().path_join("translation_file_test")
	DirAccess.make_dir_recursive_absolute(folder)
	var file_path := folder.path_join("thru3d-translation.json")
	DirAccess.remove_absolute(file_path)
	page.file_folders = [folder]
	menu._activate(Form.IMPORT)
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
	out = FileAccess.open(file_path, FileAccess.WRITE); out.store_string('{"provider":"openai"}'); out.close()
	asked = sent.size()
	menu._choose(row(menu, "translation_action", "file")); menu._activate(Form.SUBMIT)
	check(page.page == "form" and form.status == "Enter the API key first" and sent.size() == asked and Service.choice() == "deepseek", "a keyless import never borrows another service's key or changes the selection")
	check(menu.navigate_back() and page.page == "file" and not form.drafts.has("openai"), "cancelling an import discards its draft and returns to the file")
	out = FileAccess.open(file_path, FileAccess.WRITE); out.store_string(sample_text.replace("PASTE-YOUR-KEY-HERE", "sk-file-key-7777")); out.close()
	menu._choose(row(menu, "translation_action", "file"))
	check(page.page == "form" and form.draft.key == "sk-file-key-7777" and platform.stored == stored_before and not shows.call("sk-file-key") and Service.config.style == "custom", "import only fills the form and masks the new key")
	menu._activate(Form.SUBMIT)
	form.reply(HTTPRequest.RESULT_SUCCESS, 401, none, PackedByteArray())
	check(Service.ready() and Service.key == stored_before and page.page == "form", "a rejected imported replacement does not displace the working service")
	menu._activate(Form.SUBMIT)
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, ok)
	check(page.page == "file" and Service.ready() and platform.stored == "sk-file-key-7777" and Service.config.style == "general" and page.notice.contains("delete it"), "only a verified import is activated and offers file deletion")
	menu._choose(row(menu, "translation_action", "file_delete"))
	check(not FileAccess.file_exists(file_path) and row(menu, "translation_action", "file_delete").is_empty(), "the file can be deleted from the page")
	check(menu.navigate_back() and page.page == "settings", "back leaves the file page")
	# Log and totals. What was said is kept only when asked for.
	check(Service.keep_text, "the log keeps lines unless told not to")
	Service.count("OpenAI · a-model", 3, 800, "", 120, 30, true)
	Service.count("OpenAI · a-model", 0, 0, "refused")
	Service.count("OpenAI · a-model", 0, 0, "thinking", 700, 8000, true)
	Service.count("Ollama · thinker", 0, 0, "thinking", 600, 1200, true)
	Service.record({"use": "film", "service": "Bing", "chain": "OpenAI · a-model", "lines": 2, "ms": 900, "result": "refused", "context": 4, "pairs": [{"source": "原文一", "text": "译文一"}, {"source": "原文二", "text": "译文二"}]})
	menu._activate(Form.LOG)
	check(page.page == "log" and menu.rows[0].title == "OpenAI · a-model" and menu.rows[0].detail.contains("3 requests") and menu.rows[0].detail.contains("median 800 ms") and menu.rows[0].detail.contains("Refused 1") and menu.rows[0].detail.contains("Thinking only 1") and menu.rows[0].detail.contains("Input 820 · output 8030 tokens"), "totals by service")
	check(menu.rows[1].title == "Ollama · thinker" and menu.rows[1].detail.contains("median — · slowest tenth —") and not menu.rows[1].detail.contains("0 ms"), "no answer worked: no time, not 0 ms")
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
	# A reply in the wrong shape: the batch names who was asked, what was wrong, and what the model wrote.
	Service.record({"use": "film", "service": "Ollama · qwen", "chain": "Ollama · qwen", "lines": 21, "result": "partial", "problem": "missing", "missing": 3,
		"reply": "{\"lines\":[{\"id\":1,\"text\":\"a\"}]}", "pairs": [{"source": "x", "text": "y"}]})
	Service.record({"use": "film", "service": "", "chain": "Ollama · qwen", "lines": 12, "result": "format", "problem": "not_json",
		"reply": "{\"lines\": oops\n" + "z".repeat(100), "pairs": [{"source": "x", "text": ""}]})
	menu.refresh()
	var shapeless := row(menu, "translation_log", 0)
	check(shapeless.title.ends_with("Ollama · qwen") and shapeless.detail.contains("Unexpected reply · Not JSON") and not shapeless.detail.contains("→"), "a batch nobody translated names the service asked and what was wrong")
	check(row(menu, "translation_log", 1).detail.contains("Missed lines asked again · 3 lines missing"), "a batch answered in part says how many lines were asked again")
	menu._choose(shapeless)
	var said := menu.rows.filter(func(r): return r.get("proxy_field", "") == "reply")
	check(said.size() == 3 and said[0].title == "{\"lines\": oops" and said[0].detail == "Model's reply" and said[1].title == "z".repeat(80) and said[2].title == "z".repeat(20), "the model's own words open under the batch, wrapped")
	Service.forget_text()
	check(Service.log[0].reply == "" and not Service.holds_text(), "deleting the kept lines deletes the reply too")
	Service.log.remove_at(0); Service.log.remove_at(0); page._expanded = -1
	menu.refresh()
	menu._choose(row(menu, "translation_action", "reset"))
	check(not Service.stats.engines.is_empty() and row(menu, "translation_action", "reset").selected, "the first press only arms the reset")
	menu._choose(row(menu, "translation_action", "reset"))
	check(Service.stats.engines.is_empty() and Service.log.size() == 1, "the second clears totals, not the log")
	# Back: log → settings → cards; leaving the section closes the form.
	check(menu.navigate_back() and page.page == "settings" and page.opened, "back leaves the log first")
	menu._activate(Form.CARD + ids.find(Service.config.provider)); menu._activate(Form.PHONE)
	var stops := platform.stops
	check(menu.navigate_back() and page.page == "settings" and platform.stops == stops + 1 and not form.waiting(), "leaving the form closes the phone page")
	check(menu.navigate_back() and page.opened and page.page == "home" and Form.label(Service.config.provider) in button(menu, page.home.SERVICE).node.get_child(0).text, "back returns home, which names the service in use")
	check(menu.navigate_back() and not page.opened and menu.rows.is_empty() and form.drafts.is_empty(), "back closes the page and forgets what was typed")
	menu._activate(card); menu._activate(Menu.NAV_BASE + Menu.Section.RECENT)
	check(not page.opened, "another section closes it too")
	# The listening panel offers the style only while the viewer's model is in use.
	var state := {"listening_available": true, "listening_enabled": true, "listening_target": "zh-Hans", "listening_source": "ja"}
	var style := Listening.rows(state).filter(func(r): return r.get("field", {}).get("key") == "translation_style")
	check(style.size() == 1 and style[0].field.value == Service.config.style, "the listening panel has the style row")
	var engine := func() -> Dictionary:
		var found := Listening.rows(state).filter(func(r): return r.get("field", {}).get("key") == "translation_engine")
		return found[0].field if found.size() == 1 else {}
	var used := str(Service.config.provider)
	check(engine.call().value == used and engine.call().choices[0].value == "microsoft" and engine.call().choices.any(func(c): return c.value == used and str(c.label).contains(str(Service.config.model))), "the listening panel names the service and model that translate")
	check(engine.call().choices.any(func(c): return c.value == "ollama" and c.label == "Ollama · qwen3:8b"), "and offers the other saved services")
	check(Service.choose("microsoft") and engine.call().value == "microsoft" and Listening.rows(state).filter(func(r): return r.get("field", {}).get("key") == "translation_style").is_empty(), "with Microsoft it says so, and there is no style")
	check(Service.choose("ollama") and Service.config.provider == "ollama" and Service.ready() and not Listening.rows(state).filter(func(r): return r.get("field", {}).get("key") == "translation_style").is_empty(), "switching there to a saved model brings the style back")
	check(not Service.choose("openai") and Service.config.provider == "ollama", "a service never set up is not switched to")
	state.listening_target = ""
	check(engine.call().is_empty(), "without translation there is no service row")
	state.listening_target = "zh-Hans"
	Service.apply({"mode": "microsoft"})
	check(Listening.rows(state).filter(func(r): return r.get("field", {}).get("key") == "translation_style").is_empty(), "not with Microsoft")
	check(not JSON.stringify(Service.diagnostics()).contains("from-phone") and not JSON.stringify(Service.diagnostics()).contains("file-key"), "diagnostics carry no key")
	# Existing credentials and local endpoints survive an upgrade, but neither proves a test.
	var legacy := ConfigFile.new()
	legacy.set_value(Service.SECTION, "mode", "llm")
	legacy.set_value(Service.SECTION, "provider", "openai")
	legacy.set_value(Service.SECTION, "profiles", {"ollama": {"base_url": "http://localhost:11434/v1", "model": "local"}})
	platform.stored = "sk-legacy-1234"
	Service.load_settings(legacy, platform, func(): Service.save(legacy))
	check(Service.complete() and not Service.ready() and not Service.choose("openai") and not Service.choose("ollama"), "neither a complete legacy API profile nor an untested local server can be selected")
	check(engine.call().value == "" and engine.call().choices.size() == 1, "unverified services are absent from the player picker")
	menu._activate(Menu.NAV_BASE + Menu.Section.TOOLBOX); menu._activate(card); menu._activate(home.SERVICE)
	check(written(button(menu, Form.CARD + ids.find("openai")).node, "Test required") and button(menu, Form.CARD + ids.find("openai")).base_color != menu.SELECTED, "old key requires a test, not a new key")
	menu._activate(Form.CARD + ids.find("openai")); menu._activate(Form.SUBMIT)
	check(form._candidate.key == platform.stored and not Service.ready(), "retest reuses the protected key without activating it")
	form.reply(HTTPRequest.RESULT_SUCCESS, 200, none, ok)
	Service.save(legacy); Service.load_settings(legacy, platform, func(): Service.save(legacy))
	check(Service.choice() == "openai" and Service.ready(), "the successful test survives restart")
	Service.reject_key(Service.config, Service.key)
	Service.load_settings(legacy, platform)
	check(not Service.ready() and not Service.saved("openai") and Service.choose("microsoft") and not Service.choose("openai"), "key rejection survives restart and switching services")
	menu.navigate_back(); menu.navigate_back()
	# The address Ollama used to start from was an example: it is not kept as the viewer's own.
	var example := ConfigFile.new()
	for field in ["mode", "provider", "base_url", "model"]: example.set_value(Service.SECTION, field, {"mode": "llm", "provider": "ollama", "base_url": "http://192.168.1.2:11434/v1", "model": ""}[field])
	Service.load_settings(example, platform)
	check(Service.config.provider == "ollama" and Service.config.base_url.is_empty() and Service.missing() == "address", "the old example address is cleared")
	state.listening_llm_only = true
	check(engine.call().value == "" and engine.call().display_value == "Test required" and engine.call().choices.size() == 1, "Automatic captions do not promise Microsoft fallback on an unavailable model")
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
	check(Service.config.provider == "deepseek" and Service.config.model == Protocol.PRESETS.deepseek.model and Service.choice().is_empty() and not Service.choose("deepseek"), "a keyless Gemini preset moves over without selecting DeepSeek")
	platform.stored = "sk-mine"
	Service.load_settings(old, platform)
	check(Service.config.provider == "gemini" and Service.config.model == Protocol.PRESETS.gemini.model, "a Gemini that has a key is the viewer's own")
	platform.stored = ""; I18n.use("en")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Service.stats_path))
	Service.config = Service.defaults(); Service.key = ""; Service.platform = null; Service.log.clear()
	menu.free(); platform.free()
	print("translation settings checks=%d failures=%d" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)
