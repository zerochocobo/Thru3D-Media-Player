extends SceneTree
## Desktop preview of Toolbox > Translation service and its log page.
const Menu := preload("res://scripts/modern_ui/library.gd")
const I18n := preload("res://scripts/i18n.gd")
const Service := preload("res://scripts/translation_service.gd")
const Form := preload("res://scripts/translation_form.gd")

class Platform extends "res://tests/test_dlna_menu.gd".Platform:
	func dlna_receiver_enable(_value: bool) -> bool: return true
	func phone_form_start(_json: String) -> String: return '{"address":"192.168.1.5:8791/ab2c"}'
	func phone_form_poll() -> String: return '{"state":"waiting"}'
	func phone_form_stop() -> void: pass
	func subtitle_tasks_request(_json: String) -> bool: return true
	func media_local_browse(_path: String) -> int: return 0

func _initialize() -> void: call_deferred("_render")

func _render() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/translation-settings")
	var modern := "modern" in OS.get_cmdline_user_args()
	if modern: output = output.path_join("modern")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1600, 1100); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 65
	viewport.add_child(camera)
	var platform := Platform.new()
	var menu := Menu.new()
	if modern: menu.ui_prefs.layout = "modern"
	camera.add_child(menu); menu.attach_platform(platform); menu.toggle()
	Service.stats_path = "user://render_translation_stats.json"
	Service.config = Service.defaults(); Service.platform = platform; Service.keep_text = true
	Service.accept_test({"style": "variety"}, "sk-preview-key-4821")
	Service.stats = {"since": 1, "engines": {}}; Service.log.clear()
	for i in 12: Service.count(Service.label(), 8, 700 + i * 40, "", 400, 120, true)
	Service.count(Service.label(), 0, 0, "refused"); Service.count("Bing", 8, 420, "")
	# A model that only ever thought: no time, its tokens all the same.
	for i in 4: Service.count("Ollama · qwen3.5:4b", 0, 0, "thinking", 660, 1180, true)
	Service.record({"use": "live", "service": Service.label(), "chain": Service.label(), "lines": 8, "ms": 812, "context": 6, "pairs": [{"source": "おはようございます", "text": "早上好"}, {"source": "今日はいい天気ですね", "text": "今天天气真好"}]})
	Service.record({"use": "film", "service": "Bing", "chain": Service.label(), "lines": 8, "ms": 1320, "result": "thinking", "pairs": [{"source": "原文", "text": "译文"}]})
	# A small local model on whole-film batches: one answered in part, one not in JSON at all.
	Service.record({"use": "film", "service": "Ollama · qwen3.5:4b", "chain": "Ollama · qwen3.5:4b", "lines": 21, "ms": 3870, "result": "partial", "problem": "missing", "missing": 3, "context": 12,
		"reply": "{\"lines\":[{\"id\":1,\"text\":\"你来了\"}]}", "pairs": [{"source": "来たのか", "text": "你来了"}]})
	Service.record({"use": "film", "service": "", "chain": "Ollama · qwen3.5:4b", "lines": 12, "ms": 4120, "result": "format", "problem": "not_json", "context": 12,
		"reply": "好的，以下是翻译：\n{\"lines\":[{\"id\":1,\"text\":\"他说\"走吧\"\"},\n{\"id\":2,\"text\":\"嗯", "pairs": [{"source": "行こうって言った", "text": ""}, {"source": "うん", "text": ""}]})
	menu._activate(Menu.NAV_BASE + Menu.Section.TOOLBOX)
	var errors := 0
	var state := {"subtitle_task_mode": "translated", "listening_target": "zh-Hans", "listening_source": "ja",
		"listening_model_available": true, "listening_model": "sensevoice", "listening_model_installed": true, "listening_model_files": true, "listening_model_offered": true, "listening_model_action": "",
		"subtitle_tasks": {"jobs": [
		{"id": "a", "title": "深夜食堂 第一集.mkv", "state": "listening", "progress": 62, "speed": 8.5, "uri": "smb://nas/a.mkv", "language": "ja", "target": "zh-Hans"},
		{"id": "b", "title": "旅行纪录片 京都的秋天 4K HDR.mp4", "state": "complete", "savable": true, "saved": "旅行纪录片.ja.srt", "uri": "file:///sdcard/b.mp4", "language": "ja", "target": "zh-Hans"},
		{"id": "c", "title": "综艺 第 12 期.mp4", "state": "error", "reason": "source_unavailable", "progress": 18, "uri": "cloud://x/c.mp4", "language": "ja", "target": ""},
		{"id": "d", "title": "Documentary.mkv", "state": "translating", "translated": 320, "total": 900, "uri": "smb://nas/d.mkv", "language": "en", "target": "zh-Hans"},
		{"id": "e", "title": "Queued film.mkv", "state": "queued", "progress": 0, "uri": "smb://nas/e.mkv", "language": "ja", "target": "zh-Hans"},
		{"id": "f", "title": "网盘里的电影.mkv", "state": "complete", "savable": true, "save_error": "export_check", "uri": "cloud://x/f.mkv", "language": "ja", "target": "zh-Hans"}]}}
	var filled: Dictionary = state.subtitle_tasks
	menu.settings_provider = func(): return {"subtitle_defaults": state}
	for language in ["zh", "zh_Hant", "en", "ja"]:
		I18n.use(language)
		menu.translation_settings.open()
		var form: RefCounted = menu.translation_settings.form
		form.transport = func(_kind, _url): pass
		for shot in ["home", "empty", "model", "confirm", "target", "settings", "default", "untested", "form", "ollama", "refused", "thinking", "phone", "saved", "options", "log", "logreply", "file"]:
			if shot == "home": state.subtitle_tasks = filled
			if shot == "empty": state.subtitle_tasks = {"jobs": [], "adding": 0}
			if shot == "model": menu._activate(menu.translation_settings.home.MODEL)
			if shot == "confirm": state.merge({"listening_model": "moonshine", "listening_model_installed": false, "listening_model_files": false, "listening_model_action": "confirm"}, true)
			if shot == "target":
				state.merge({"listening_model": "sensevoice", "listening_model_installed": true, "listening_model_files": true, "listening_model_action": ""}, true)
				menu.navigate_back(); menu._activate(menu.translation_settings.home.TARGET)
			if shot == "settings": menu.navigate_back(); menu._activate(menu.translation_settings.home.SERVICE)
			if shot == "default":
				Service.config = Service.defaults(); Service.profiles = {}; Service.keys = {}; Service.key = ""
			if shot == "untested":
				Service.config.mode = "llm"; Service.key = "sk-preview-key-4821"
				Service.keys[Service.config.provider] = Service.key
				Service.profiles[Service.config.provider] = Service.profile(Service.config.provider)
			if shot == "form":
				Service.accept_test({"style": "variety"}, Service.key); menu.refresh()
				menu._activate(Form.CARD + Form.services().find(Service.config.provider))
			if shot == "ollama": menu.navigate_back(); menu._activate(Form.CARD + Form.services().find("ollama"))
			if shot == "refused":
				for character in "192.168.1.5": form._type("append", character)
				form.submit(); form.reply(HTTPRequest.RESULT_CANT_CONNECT, 0, PackedStringArray(), PackedByteArray())
			if shot == "thinking":
				form.draft.model = "qwen3:8b"; form.submit()
				form.reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"choices": [{"finish_reason": "length", "message": {"content": "", "reasoning": "Okay, the user wants"}}]}).to_utf8_buffer())
				form.draft.model = ""
			if shot == "phone": menu._activate(Form.PHONE)
			if shot == "saved":
				menu._activate(Form.PHONE); form.submit()
				form.reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"data": [{"id": "qwen3:8b"}]}).to_utf8_buffer())
				form._started -= 2300
				form.reply(HTTPRequest.RESULT_SUCCESS, 200, PackedStringArray(), JSON.stringify({"choices": [{"message": {"content": "おはようございます。"}}]}).to_utf8_buffer())
			if shot == "options": menu._activate(Form.OPTIONS)
			if shot == "log":
				menu.navigate_back(); menu._activate(Form.LOG)
				menu._choose(menu.rows.filter(func(r): return r.get("translation_log") == 0)[0])
			if shot == "logreply": menu.scroll = 6.0
			if shot == "file": menu.navigate_back(); menu._activate(Form.IMPORT)
			menu.refresh()
			for frame in 3: await RenderingServer.frame_post_draw
			if viewport.get_texture().get_image().save_png(output.path_join("%s-%s.png" % [shot, language])) != OK: errors += 1
		# Choosing films: the picker "Add films" opens.
		menu.navigate_back(); menu.navigate_back()
		menu._activate(menu.translation_settings.home.ADD)
		menu._local_stack = [{"id": "/storage/emulated/0/Movies", "title": "Movies"}]
		menu._local_entries = [{"title": "深夜食堂 第一集.mkv", "uri": "file:///storage/emulated/0/Movies/a.mkv", "size": 1048576000, "modified": 100},
			{"id": "/storage/emulated/0/Movies/series", "title": "Series", "container": true},
			{"title": "旅行纪录片.mp4", "uri": "file:///storage/emulated/0/Movies/b.mp4", "size": 30000000, "modified": 200},
			{"title": "photo.jpg", "uri": "file:///storage/emulated/0/Movies/p.jpg", "size": 3000000, "modified": 300}]
		menu._rebuild_rows(); menu.refresh()
		menu._choose(menu.rows.filter(func(r): return str(r.get("uri", "")).ends_with("a.mkv"))[0])
		for frame in 3: await RenderingServer.frame_post_draw
		if viewport.get_texture().get_image().save_png(output.path_join("pick-%s.png" % language)) != OK: errors += 1
		menu._activate(Menu.CLOSE)
		menu.translation_settings.leave()
	Service.config = Service.defaults(); Service.key = ""; Service.platform = null; Service.log.clear(); Service.stats = {"since": 0, "engines": {}}
	menu.free(); platform.free(); viewport.queue_free()
	await process_frame
	print("Translation settings previews, errors=", errors)
	quit(1 if errors else 0)
