extends RefCounted
## Toolbox > Subtitle translation and the pages under it. Translation service is drawn by
## translation_form.gd (the services as cards, one service's form); this holds the pages that
## are lists: options, the model list, the settings file, and what recent batches did.
const I18n := preload("res://scripts/i18n.gd")
const Service := preload("res://scripts/translation_service.gd")
const Protocol := preload("res://scripts/translation_llm_protocol.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const TextInput := preload("res://scripts/system_text_input.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const TITLE := "Translation service"
const HOME := "Subtitle translation"
const Home := preload("res://scripts/subtitle_tool_page.gd")
const Form := preload("res://scripts/translation_form.gd")
const Computer := preload("res://scripts/listening_form.gd")
const TaskRows := preload("res://scripts/subtitle_task_rows.gd")
const FILE_NAME := "thru3d-translation.json"
const FILE_ERRORS := {
	"json": "The file is not valid JSON: check the quotes, commas and braces",
	"field": "Unknown line in the file: %s",
	"text": "Put the value of %s in double quotes",
	"missing": "The file needs a %s line",
	"provider": "Unknown service: %s",
	"address": "Invalid address",
	"proxy": "Unknown connection: %s",
	"placeholder": "Replace PASTE-YOUR-KEY-HERE with your own key",
	"key": "The key has spaces or characters a key cannot have"}
const STYLE_LABELS := {"general": "General use", "daily": "Everyday", "variety": "Variety show", "anime": "Anime", "intimate": "Late night", "custom": "Custom"}
const USE_LABELS := {"live": "Live captions", "film": "Whole film", "comic": "Comics"}
const RESULT_LABELS := {"ok": "OK", "failed": "Failed", "timeout": "Timed out", "limit": "Rate limited", "refused": "Refused", "thinking": "Thinking only",
	"format": "Unexpected reply", "partial": "Missed lines asked again", "key": "Key rejected", "network": "No connection", "other": "Service error"}
## What was wrong with a reply in the wrong format; parse_reply()'s codes.
const PROBLEM_LABELS := {"not_json": "Not JSON", "no_lines": "No list of lines", "missing": "%d lines missing", "extra": "%d lines too many", "ids": "Wrong line numbers", "cut": "Reply cut off"}
const REPLY_ROWS := 30
const LIMITS := {"film_model": 120, "style_custom": Protocol.STYLE_LIMIT}

var menu: Node3D
var home: RefCounted
var form: RefCounted
var computer: RefCounted
var opened := false
var page := "home"
var _next_refresh := 0
var _shown := ""
var notice := ""
var _expanded := -1
var _reset_armed := false
var _refresh_queued := false
var file_folders: Array = ["/sdcard/Download", "/sdcard/Documents", "/sdcard"]

func _init(owner: Node3D) -> void:
	menu = owner; home = Home.new(owner, self); form = Form.new(owner, self); computer = Computer.new(owner, self)

func show_page(name: String) -> void:
	page = name; notice = ""; _shown = ""; menu.scroll = 0.0; menu.choices.reset(); menu.refresh()

## Where the viewer's own computer is, for recognizing speech on it.
func open_computer() -> void:
	opened = true; page = Computer.PAGE; notice = ""
	menu.scroll = 0.0; menu.choices.reset(); computer.open_service(); menu.refresh()

func open() -> void:
	opened = true; page = "home"; notice = ""; _expanded = -1; _reset_armed = false
	menu.scroll = 0.0; menu.choices.reset(); menu.refresh()

## Steps back one page; false when there is nothing of ours left to close.
func back() -> bool:
	if not opened: return false
	finish_edit()
	_reset_armed = false
	if page != "home":
		var imported: bool = page == "form" and form.draft.has("imported")
		if page == "source": home.leave_speech()
		if page == "form": form.shut()
		if page == Computer.PAGE: computer.shut()
		if imported:
			form.drafts.erase(form.provider); form.draft = {}
		if page == "settings": form.result = ""
		page = "file" if imported else _parent(); notice = ""; menu.scroll = 0.0; menu.choices.reset()
		if page == "form": form.open(form.provider)
		menu.refresh(); return true
	leave(); menu.scroll = 0.0; menu.refresh()
	return true

## Where the back button leads from the page shown.
func _parent() -> String:
	match page:
		"settings", "source", "target": return "home"
		Computer.PAGE: return "source"
		"models": return "form"
	return "settings"

func leave() -> void:
	if not opened: return
	if page == "source": home.leave_speech()
	finish_edit(); form.close(); computer.close()
	opened = false; notice = ""

func title() -> String:
	if page == "form": return Form.label(form.provider)
	return I18n.t({"home": HOME, "log": "Log and totals", "models": "Model", "file": "Settings file", "options": "Options", "source": "Speech language", "target": "Translation", Computer.PAGE: "My computer"}.get(page, TITLE))

func _changed(stored: bool = true) -> void:
	if not stored: notice = "Could not save the key"
	menu.translation_service_changed.emit()

func rows() -> Array[Dictionary]:
	if page == "home": return [] # Drawn as cards by the tool page.
	if page == "source": return [{"title": "", "speech": true, "enabled": false}] # Drawn by library_menu._draw_speech.
	if page == "target": return home.choice_rows()
	if page == "log": return _log_rows()
	if page == "models": return form.model_rows()
	if page == "file": return _file_rows()
	if page != "options": return [] # The services and a service's form are drawn by translation_form.gd.
	var config: Dictionary = Service.config
	var styles := []
	for id: String in Protocol.STYLE_IDS: styles.append({"value": id, "label": STYLE_LABELS[id]})
	var style: Dictionary = menu._choice_row("Style", "translation_style", config.style, styles)
	style.dropdown = true
	style.info = "A short note added to the instructions, to suit what you watch."
	var result: Array[Dictionary] = [style]
	if config.style == "custom": result.append(_field("style_custom", "Style note", I18n.t("Up to 500 characters")))
	var film := _field("film_model", "Model for whole films", I18n.t("Same as for live captions"))
	film.info = "Whole-film subtitles are in no hurry: a stronger model of the same service can translate them. It costs more and takes longer."
	result.append(film)
	var proxy: Dictionary = menu._choice_row("Connection", "translation_proxy", config.proxy,
		[{"value": "direct", "label": "Direct"}, {"value": "browser", "label": "Browser proxy"}, {"value": "playback", "label": "Playback proxy"}])
	proxy.info = "The proxies are set in Settings > Network."
	result.append(proxy)
	return result

func _field(key: String, label: String, empty: String) -> Dictionary:
	var editing: bool = menu.system_text_input.active("translation_" + key)
	var text := str(Service.config[key])
	if editing: text = menu.system_text_input.editor.text
	elif text.is_empty(): text = empty
	return {"title": I18n.t(label), "detail": text, "icon": "edit",
		"translation_field": key, "proxy_field": key, "proxy_editing": editing}

static func _clock(at: float) -> String:
	var time := Time.get_datetime_dict_from_unix_time(int(at) + int(Time.get_time_zone_from_system().bias) * 60)
	return "%02d:%02d:%02d" % [time.hour, time.minute, time.second]

func _log_rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var engines: Dictionary = Service.stats.engines
	for name: String in engines:
		var row: Dictionary = engines[name]
		var failed := int(row.requests) - int(row.ok)
		# Times are of answers that worked: with none, there is no time to show (not 0 ms).
		var timed: bool = int(row.ok) > 0 and not (row.ms as Array).is_empty()
		var median := "%d ms" % Service.percentile(row.ms, 0.5) if timed else "—"
		var slowest := "%d ms" % Service.percentile(row.ms, 0.9) if timed else "—"
		var detail: String = I18n.t("%d requests · %d lines · median %s · slowest tenth %s") % [int(row.requests), int(row.lines), median, slowest]
		if failed > 0:
			var reasons := []
			for reason: String in row.fallback: reasons.append("%s %d" % [I18n.t(RESULT_LABELS.get(reason, "Service error")), int(row.fallback[reason])])
			detail += " · " + ", ".join(reasons)
		if int(row.tokens_in) + int(row.tokens_out) > 0: detail += " · " + I18n.t("Input %d · output %d tokens") % [int(row.tokens_in), int(row.tokens_out)]
		result.append({"title": name, "detail": detail, "icon": "info", "proxy_field": "total", "translation_action": "none"})
	if engines.is_empty(): result.append({"title": I18n.t("No requests yet"), "icon": "info", "enabled": false})
	else: result.append({"title": I18n.t("Select again to reset" if _reset_armed else "Reset totals"), "icon": "trash", "translation_action": "reset", "selected": _reset_armed})
	var text: Dictionary = menu._choice_row("Keep what was said", "translation_log_text", "on" if Service.text_kept() else "off", [{"value": "off", "label": "Off"}, {"value": "on", "label": "On"}])
	text.info = "Keeps the original lines and translations of recent batches so you can compare them. They stay in memory only, go when the app closes, and are never kept while play history is off."
	text.enabled = Privacy.mode != Privacy.NONE
	result.append(text)
	if Service.holds_text(): result.append({"title": I18n.t("Delete the kept lines"), "icon": "trash", "translation_action": "forget"})
	for index in Service.log.size():
		var entry: Dictionary = Service.log[index]
		var pairs: Array = entry.pairs
		var reply := str(entry.get("reply", ""))
		var service := str(entry.service); var chain := str(entry.chain)
		# A batch no service translated still names the one that was asked.
		if service.is_empty(): service = chain
		var head := "%s · %s · %s" % [_clock(float(entry.at)), I18n.t(USE_LABELS.get(entry.use, "Live captions")), service]
		var detail: String = I18n.t("%d lines · %d ms") % [int(entry.lines), int(entry.ms)]
		if str(entry.result) != "ok" or chain != service:
			detail += " · " + (chain + " → " if not chain.is_empty() and chain != service else "") + I18n.t(RESULT_LABELS.get(entry.result, "Service error"))
		var problem := _problem(entry)
		if not problem.is_empty(): detail += " · " + problem
		if int(entry.context) > 0: detail += " · " + I18n.t("%d lines of context") % int(entry.context)
		# No arrow on a batch with nothing kept to open (history off).
		var openable := not pairs.is_empty() or not reply.is_empty()
		result.append({"title": head, "detail": detail, "icon": "info" if not openable else "chevron_up" if index == _expanded else "chevron_down", "proxy_field": "log",
			"translation_log": index, "enabled": openable, "selected": index == _expanded})
		if index == _expanded:
			for pair: Variant in pairs:
				if not pair is Dictionary: continue
				var translated := str(pair.get("text", ""))
				result.append({"title": translated if not translated.is_empty() else I18n.t("Not translated"), "detail": str(pair.get("source", "")),
					"icon": "subtitle", "proxy_field": "pair", "translation_action": "none"})
			# What the model actually wrote, when its answer did not fit: one row a line of it.
			if not reply.is_empty() and (str(entry.result) != "ok"):
				var lines := _reply_lines(reply)
				for i in lines.size():
					result.append({"title": lines[i], "detail": I18n.t("Model's reply") if i == 0 else "", "icon": "info", "proxy_field": "reply", "translation_action": "none"})
	return result

static func _problem(entry: Dictionary) -> String:
	var code := str(entry.get("problem", ""))
	if not PROBLEM_LABELS.has(code): return ""
	var label := I18n.t(PROBLEM_LABELS[code])
	return label % int(entry.get("missing", 0)) if "%d" in label else label

## A reply laid out to be read on a menu: each answer of a JSON list on its own row,
## anything else by its lines, long ones wrapped; at most REPLY_ROWS rows.
static func _reply_lines(reply: String) -> Array:
	var source := []
	var json := JSON.new()
	if json.parse(reply) == OK and json.data is Dictionary and json.data.get("lines") is Array:
		for row: Variant in json.data.lines: source.append(JSON.stringify(row))
	elif json.parse(reply) == OK and json.data is Array:
		for row: Variant in json.data: source.append(JSON.stringify(row))
	else: source = Array(reply.split("\n", false))
	var result := []
	for line: Variant in source:
		var text := str(line).strip_edges()
		while not text.is_empty():
			if result.size() >= REPLY_ROWS: result[-1] = str(result[-1]) + " …"; return result
			result.append(text.left(80)); text = text.substr(80)
	return result

func choose(key: String, value: Variant) -> bool:
	if not opened or not key.begins_with("translation_"): return false
	finish_edit()
	var field := key.trim_prefix("translation_")
	if field == "log_text":
		Service.set_keep_text(str(value) == "on"); _expanded = -1
		_changed(); menu.refresh()
		return true
	if field not in ["style", "proxy"]: return false
	notice = ""
	Service.apply({field: str(value)})
	_changed(); menu.refresh()
	return true

func activate(row: Dictionary) -> bool:
	if not opened: return false
	var armed := _reset_armed
	finish_edit(); _reset_armed = false
	if row.has("subtitle_pick"):
		home.pick(str(row.subtitle_pick)); page = "home"; menu.scroll = 0.0
	elif row.has("translation_model"):
		form.pick(str(row.translation_model))
	elif row.has("translation_log"):
		_expanded = -1 if _expanded == int(row.translation_log) else int(row.translation_log)
	elif row.has("translation_field"): _edit(str(row.translation_field))
	else:
		match str(row.get("translation_action", "")):
			"file": _import_file()
			"file_sample": _write_sample()
			"file_delete":
				var path := _file_path()
				if not path.is_empty() and DirAccess.remove_absolute(path) == OK: notice = "File deleted"
			"service": page = "settings"; notice = ""; menu.scroll = 0.0; menu.choices.reset()
			"log": page = "log"; _expanded = -1; menu.scroll = 0.0
			"reset":
				if armed: Service.reset_stats()
				else: _reset_armed = true
			"forget": Service.forget_text(); _expanded = -1
			"none": pass
			_: return false
	menu.refresh()
	return true

## A whole settings file, or a bare key.
func import_text(text: String) -> void:
	var file := Protocol.parse_file(text)
	if file.has("error"):
		var message: String = I18n.t(FILE_ERRORS[file.error])
		notice = message % str(file.detail) if "%s" in message else message
		return
	if not file.is_empty():
		page = "form"; notice = ""; menu.scroll = 0.0; menu.choices.reset()
		form.open(str(file.config.provider), file.config, str(file.key))
		return
	var key := Protocol.clean_key(text)
	if key.is_empty() or key.length() < 8 or " " in text.strip_edges():
		notice = "No key or settings found"; return
	page = "form"; notice = ""; menu.scroll = 0.0; menu.choices.reset()
	form.open(str(Service.config.provider), {}, key)

func _file_path() -> String:
	for folder: String in file_folders:
		if FileAccess.file_exists(str(folder).path_join(FILE_NAME)): return str(folder).path_join(FILE_NAME)
	return ""

func _import_file() -> void:
	var path := _file_path()
	var file := FileAccess.open(path, FileAccess.READ) if not path.is_empty() else null
	if file == null:
		notice = "File not found. If it is in Download, allow file access under Local files first"; return
	var text := file.get_as_text() if file.get_length() <= 16384 else ""
	# A file by this name is meant as settings: whatever else it holds is a mistake to explain, not a key.
	if Protocol.parse_file(text).is_empty(): notice = FILE_ERRORS.json
	else: import_text(text)

## Nobody should have to type JSON: the headset writes the file, a computer only fills in the key.
func _write_sample() -> void:
	if not _file_path().is_empty():
		notice = "The file is already there"; return
	var file := FileAccess.open(str(file_folders[0]).path_join(FILE_NAME), FileAccess.WRITE)
	if file == null:
		notice = "Could not write to Download. Allow file access under Local files first"; return
	file.store_string(Protocol.file_template(Service.config)); file.close()
	notice = "Saved to Download. Fill in the key on a computer, then import"

func _file_rows() -> Array[Dictionary]:
	var config: Dictionary = Service.config
	var found := _file_path()
	var step := func(text: String, detail: String = "") -> Dictionary:
		return {"title": I18n.t(text), "detail": I18n.t(detail) if not detail.is_empty() else "", "icon": "info", "proxy_field": "step", "translation_action": "none"}
	var line := func(text: String, detail: String) -> Dictionary:
		return {"title": text, "detail": I18n.t(detail), "icon": "edit", "proxy_field": "line", "translation_action": "none"}
	var result: Array[Dictionary] = [
		step.call("1. On a computer, make a text file named thru3d-translation.json", "Or save a sample here and only fill in the key"),
		{"title": I18n.t("Save a sample to Download"), "icon": "folder", "translation_action": "file_sample", "enabled": found.is_empty()},
		step.call("2. Its lines go inside { }, separated by commas"),
		line.call('"provider": "%s"' % config.provider, "gemini · openai · deepseek · openrouter · ollama · custom"),
		line.call('"base_url": "https://…/v1"', "Only for ollama, custom, or an address of your own"),
		line.call('"model": "%s"' % (config.model if not str(config.model).is_empty() else "…"), "Leave the line out for the service's usual model"),
		line.call('"api_key": "…"', "Leave the line out to keep the key already saved"),
		line.call('"style": "general"', "general · daily · variety · anime, or a note in your own words"),
		step.call("3. Copy the file into the headset's Download folder, then import"),
		{"title": I18n.t("Import"), "icon": "check", "translation_action": "file", "detail": found if not found.is_empty() else I18n.t("File not found")}]
	if not found.is_empty(): result.append({"title": I18n.t("Delete the file"), "icon": "trash", "translation_action": "file_delete", "detail": I18n.t("It holds your key as plain text")})
	if not notice.is_empty(): result.append({"title": I18n.t(notice), "icon": "info", "enabled": false})
	return result

func _edit(key: String) -> void:
	notice = ""
	var commit := func(value: String):
		_commit(key, value)
		menu.refresh()
	menu.system_text_input.begin("translation_" + key, str(Service.config[key]), int(LIMITS[key]),
		_text_changed, commit, func(_value: String): menu.refresh())

func _text_changed(_text: String) -> void:
	if _refresh_queued: return
	_refresh_queued = true
	_refresh_editor.call_deferred()

func _refresh_editor() -> void:
	_refresh_queued = false
	if is_instance_valid(menu) and menu.system_text_input.context.begins_with("translation_"): menu.refresh()

func _commit(key: String, value: String) -> void:
	Service.apply({key: value.strip_edges()})
	_changed()

func finish_edit() -> void:
	var tag: String = menu.system_text_input.context
	if not tag.begins_with("translation_") or tag.begins_with(Form.TAG): return
	var key := tag.trim_prefix("translation_")
	_commit(key, menu.system_text_input.finish(tag, str(Service.config[key])))

func tick() -> void:
	if not opened: return
	if page == "home":
		# Task progress moves on its own; repaint only when what the page shows has changed.
		if Time.get_ticks_msec() > _next_refresh and not menu.has_pointer_capture() and menu.choices.opened.is_empty():
			_next_refresh = Time.get_ticks_msec() + 800
			if home.update(): menu.refresh()
		return
	if page == "source":
		# A model being fetched shows its progress on its card.
		if Time.get_ticks_msec() > _next_refresh and not menu.has_pointer_capture():
			_next_refresh = Time.get_ticks_msec() + 800
			var shown := str(home.defaults().get("listening_speech", {}))
			if shown != _shown: _shown = shown; menu.refresh()
		return
	if page == Computer.PAGE: computer.tick()
	else: form.tick()
