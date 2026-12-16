extends RefCounted
## Toolbox > Translation service: the viewer's own OpenAI-compatible model, how its key
## gets into the headset, and what recent batches did. The key is shown as dots only.
const I18n := preload("res://scripts/i18n.gd")
const Service := preload("res://scripts/translation_service.gd")
const Protocol := preload("res://scripts/translation_llm_protocol.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const TextInput := preload("res://scripts/system_text_input.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const TITLE := "Translation service"
const HOME := "Subtitle translation"
const Home := preload("res://scripts/subtitle_tool_page.gd")
const TaskRows := preload("res://scripts/subtitle_task_rows.gd")
const FILE_NAME := "thru3d-translation.json"
const FILE_ERRORS := {
	"json": "The file is not valid JSON: check the quotes, commas and braces",
	"field": "Unknown line in the file: %s",
	"text": "Put the value of %s in double quotes",
	"missing": "The file needs a %s line",
	"provider": "Unknown service: %s",
	"address": "The API address must start with http:// or https://",
	"proxy": "Unknown connection: %s",
	"placeholder": "Replace PASTE-YOUR-KEY-HERE with your own key",
	"key": "The key has spaces or characters a key cannot have"}
const STYLE_LABELS := {"general": "General use", "daily": "Everyday", "variety": "Variety show", "anime": "Anime", "intimate": "Late night", "custom": "Custom"}
const USE_LABELS := {"live": "Live captions", "film": "Whole film", "comic": "Comics"}
const RESULT_LABELS := {"ok": "OK", "failed": "Failed", "timeout": "Timed out", "limit": "Rate limited", "refused": "Refused",
	"format": "Unexpected reply", "key": "Key rejected", "network": "No connection", "other": "Service error"}
const LIMITS := {"base_url": 300, "model": 120, "film_model": 120, "style_custom": Protocol.STYLE_LIMIT, "api_key": 512}

var menu: Node3D
var home: RefCounted
var opened := false
var page := "home"
var _next_refresh := 0
var _shown := ""
var _model_action := ""
var notice := ""
var _models: Array = []
var _expanded := -1
var _reset_armed := false
var _request: HTTPRequest
var _pending := ""
var _started := 0
var _phone := {}
var _next_poll := 0
var _refresh_queued := false
var file_folders: Array = ["/sdcard/Download", "/sdcard/Documents", "/sdcard"]

func _init(owner: Node3D) -> void:
	menu = owner; home = Home.new(owner, self)

func show_page(name: String) -> void:
	page = name; notice = ""; _shown = ""; _model_action = ""; menu.scroll = 0.0; menu.choices.reset(); menu.refresh()

func open() -> void:
	opened = true; page = "home"; notice = ""; _expanded = -1; _reset_armed = false
	menu.scroll = 0.0; menu.choices.reset(); menu.refresh()

## Steps back one page; false when there is nothing of ours left to close.
func back() -> bool:
	if not opened: return false
	finish_edit()
	_reset_armed = false
	if page != "home":
		if page == "model": home.leave_model()
		page = "home" if page in ["settings", "source", "target", "model"] else "settings"; notice = ""; menu.scroll = 0.0; menu.choices.reset(); menu.refresh(); return true
	leave(); menu.scroll = 0.0; menu.refresh()
	return true

func leave() -> void:
	if not opened: return
	if page == "model": home.leave_model()
	finish_edit(); _stop_phone(); _cancel_request()
	opened = false; notice = ""

func title() -> String:
	if page == "model": return I18n.t(Home.Live.model_title(home.defaults()))
	return I18n.t({"home": HOME, "log": "Log and totals", "models": "Model", "file": "Settings file", "source": "Original language", "target": "Translation"}.get(page, TITLE))

func _changed(stored: bool = true) -> void:
	if not stored: notice = "Could not save the key"
	menu.translation_service_changed.emit()

func rows() -> Array[Dictionary]:
	if page == "home": return [] # Drawn as cards by the tool page.
	if page in ["source", "target", "model"]: return home.choice_rows(page)
	if page == "log": return _log_rows()
	if page == "models": return _model_rows()
	if page == "file": return _file_rows()
	var config: Dictionary = Service.config
	var result: Array[Dictionary] = [menu._choice_row("Translate with", "translation_mode", config.mode,
		[{"value": "microsoft", "label": "Microsoft"}, {"value": "llm", "label": "My own model"}])]
	result[0].info = "Subtitles go to Microsoft Translator, or to an OpenAI-compatible service you set up here. If your service fails or is slow, that batch goes to Microsoft."
	if config.mode == "llm":
		var providers := []
		for id: String in Protocol.PROVIDERS: providers.append({"value": id, "label": I18n.t("Custom") if id == "custom" else Protocol.PRESETS[id].label})
		var service: Dictionary = menu._choice_row("Service", "translation_provider", config.provider, providers)
		service.dropdown = true
		result.append(service)
		result.append(_field("base_url", "API address", "https://…/v1"))
		result.append(_field("model", "Model", "—"))
		var film := _field("film_model", "Model for whole films", I18n.t("Same as above"))
		film.info = "Whole-film subtitles are in no hurry: a stronger model of the same service can translate them. It costs more and takes longer."
		result.append(film)
		result.append({"title": I18n.t("Get model list"), "icon": "list", "translation_action": "models",
			"detail": I18n.t("Loading…") if _pending == "models" else "", "enabled": _pending.is_empty() and not Protocol.models_endpoint(str(config.base_url)).is_empty()})
		var key_row := _field("api_key", "API key", I18n.t("Not set") if Service.needs_key() else I18n.t("Not needed"))
		if Service.key_invalid: key_row.title += " · " + I18n.t("Key rejected")
		result.append(key_row)
		var waiting: bool = not _phone.is_empty()
		result.append({"title": I18n.t("Type on a phone or computer"), "icon": "phone", "translation_action": "phone", "proxy_field": "phone",
			"detail": (I18n.t("Same Wi-Fi · open in a browser:") + " " + str(_phone.get("address", ""))) if waiting else I18n.t("Opens a page on this headset for 20 minutes"),
			"selected": waiting, "enabled": Methods.supports(menu.platform, "phone_form_start")})
		result.append({"title": I18n.t("Paste key from clipboard"), "icon": "paste", "translation_action": "paste"})
		result.append({"title": I18n.t("Import settings file"), "icon": "folder", "translation_action": "file_page", "detail": FILE_NAME})
		var styles := []
		for id: String in Protocol.STYLE_IDS: styles.append({"value": id, "label": STYLE_LABELS[id]})
		var style: Dictionary = menu._choice_row("Style", "translation_style", config.style, styles)
		style.dropdown = true
		style.info = "A short note added to the instructions, to suit what you watch."
		result.append(style)
		if config.style == "custom": result.append(_field("style_custom", "Style note", I18n.t("Up to 500 characters")))
		var proxy: Dictionary = menu._choice_row("Connection", "translation_proxy", config.proxy,
			[{"value": "direct", "label": "Direct"}, {"value": "browser", "label": "Browser proxy"}, {"value": "playback", "label": "Playback proxy"}])
		proxy.info = "The proxies are set in Settings > Network."
		result.append(proxy)
		result.append({"title": I18n.t("Test"), "icon": "check" if notice == "Working" else "globe", "translation_action": "test",
			"detail": I18n.t("Testing…") if _pending == "test" else "", "enabled": _pending.is_empty() and Service.complete()})
	result.append({"title": I18n.t("Log and totals"), "icon": "list", "translation_action": "log"})
	if not notice.is_empty(): result.append({"title": I18n.t(notice), "icon": "info", "enabled": false})
	return result

## One place for whole-film subtitles: the queue, what it produces, and who translates.
## Tasks are still added from the player, where the film's audio is open.
func _field(key: String, label: String, empty: String) -> Dictionary:
	var editing: bool = menu.system_text_input.active("translation_" + key)
	var text: String = Service.key_hint() if key == "api_key" else str(Service.config[key])
	if editing: text = menu.system_text_input.editor.text
	elif text.is_empty(): text = empty
	return {"title": I18n.t(label), "detail": text, "icon": "lock" if key == "api_key" else "edit",
		"translation_field": key, "proxy_field": key, "proxy_editing": editing}

func _model_rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for id: String in _models:
		result.append({"title": id, "icon": "check" if id == Service.config.model else "next", "translation_model": id, "selected": id == Service.config.model})
	return result

static func _clock(at: float) -> String:
	var time := Time.get_datetime_dict_from_unix_time(int(at) + int(Time.get_time_zone_from_system().bias) * 60)
	return "%02d:%02d:%02d" % [time.hour, time.minute, time.second]

func _log_rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var engines: Dictionary = Service.stats.engines
	for name: String in engines:
		var row: Dictionary = engines[name]
		var failed := int(row.requests) - int(row.ok)
		var detail: String = I18n.t("%d requests · %d lines · median %d ms · slowest tenth %d ms") % [int(row.requests), int(row.lines), Service.percentile(row.ms, 0.5), Service.percentile(row.ms, 0.9)]
		if failed > 0:
			var reasons := []
			for reason: String in row.fallback: reasons.append("%s %d" % [I18n.t(RESULT_LABELS.get(reason, "Service error")), int(row.fallback[reason])])
			detail += " · " + ", ".join(reasons)
		if int(row.tokens_in) + int(row.tokens_out) > 0: detail += " · " + I18n.t("%d + %d tokens") % [int(row.tokens_in), int(row.tokens_out)]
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
		var head := "%s · %s · %s" % [_clock(float(entry.at)), I18n.t(USE_LABELS.get(entry.use, "Live captions")), entry.service]
		var detail: String = I18n.t("%d lines · %d ms") % [int(entry.lines), int(entry.ms)]
		if str(entry.result) != "ok" or not str(entry.chain).is_empty() and str(entry.chain) != str(entry.service):
			detail += " · " + (str(entry.chain) + " → " if not str(entry.chain).is_empty() and str(entry.chain) != str(entry.service) else "") + I18n.t(RESULT_LABELS.get(entry.result, "Service error"))
		if int(entry.context) > 0: detail += " · " + I18n.t("%d lines of context") % int(entry.context)
		# No arrow on a batch whose lines were not kept (history off): there is nothing to open.
		result.append({"title": head, "detail": detail, "icon": "info" if pairs.is_empty() else "chevron_down" if index == _expanded else "next", "proxy_field": "log",
			"translation_log": index, "enabled": not pairs.is_empty(), "selected": index == _expanded})
		if index == _expanded:
			for pair: Variant in pairs:
				if not pair is Dictionary: continue
				var translated := str(pair.get("text", ""))
				result.append({"title": translated if not translated.is_empty() else I18n.t("No translation"), "detail": str(pair.get("source", "")),
					"icon": "subtitle", "proxy_field": "pair", "translation_action": "none"})
	return result

func choose(key: String, value: Variant) -> bool:
	if not opened or not key.begins_with("translation_"): return false
	finish_edit()
	var field := key.trim_prefix("translation_")
	if field == "log_text":
		Service.set_keep_text(str(value) == "on"); _expanded = -1
		_changed(); menu.refresh()
		return true
	if field not in ["mode", "provider", "style", "proxy"]: return false
	notice = ""
	Service.apply({field: str(value)})
	_changed(); menu.refresh()
	return true

func activate(row: Dictionary) -> bool:
	if not opened: return false
	var armed := _reset_armed
	finish_edit(); _reset_armed = false
	if row.has("subtitle_pick"):
		if not home.pick(row.subtitle_pick): page = "home"; menu.scroll = 0.0
	elif row.has("translation_model"):
		Service.apply({"model": str(row.translation_model)}); _changed(); page = "settings"; menu.scroll = 0.0
	elif row.has("translation_log"):
		_expanded = -1 if _expanded == int(row.translation_log) else int(row.translation_log)
	elif row.has("translation_field"): _edit(str(row.translation_field))
	else:
		match str(row.get("translation_action", "")):
			"models": _send("models")
			"test": _send("test")
			"phone": _toggle_phone()
			"paste":
				var text: String = menu.platform.media_clipboard_text() if Methods.supports(menu.platform, "media_clipboard_text") else DisplayServer.clipboard_get()
				import_text(text)
			"file_page": page = "file"; notice = ""; menu.scroll = 0.0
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
		file.config.mode = "llm"
		var stored := Service.apply(file.config, file.key if file.has_key else null)
		notice = ("The file holds your key as plain text: delete it now" if file.has_key and page == "file" else "Settings imported") if stored else ""
		_changed(stored); return
	var key := Protocol.clean_key(text)
	if key.is_empty() or key.length() < 8 or " " in text.strip_edges():
		notice = "No key or settings found"; return
	notice = "Key saved"
	_changed(Service.apply({}, key))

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
	# The stored key is never put back into the field: typing replaces it.
	menu.system_text_input.begin("translation_" + key, "" if key == "api_key" else str(Service.config[key]), int(LIMITS[key]),
		_text_changed, commit, func(_value: String): menu.refresh(), Callable(), false, key == "api_key")

func _text_changed(_text: String) -> void:
	if _refresh_queued: return
	_refresh_queued = true
	_refresh_editor.call_deferred()

func _refresh_editor() -> void:
	_refresh_queued = false
	if is_instance_valid(menu) and menu.system_text_input.context.begins_with("translation_"): menu.refresh()

func _commit(key: String, value: String) -> void:
	if key == "api_key":
		# Leaving the field empty keeps the stored key.
		if not value.strip_edges().is_empty(): _changed(Service.apply({}, value))
		return
	Service.apply({key: TextInput.half_width(value.strip_edges()) if key == "base_url" else value.strip_edges()})
	_changed()

func finish_edit() -> void:
	var tag: String = menu.system_text_input.context
	if not tag.begins_with("translation_"): return
	var key := tag.trim_prefix("translation_")
	_commit(key, menu.system_text_input.finish(tag, "" if key == "api_key" else str(Service.config[key])))

func _toggle_phone() -> void:
	if not _phone.is_empty():
		_stop_phone(); return
	var providers := []
	for id: String in Protocol.PROVIDERS: providers.append({"value": id, "label": I18n.t("Custom") if id == "custom" else Protocol.PRESETS[id].label})
	var config: Dictionary = Service.config
	var spec := {"title": "Thru3D · " + I18n.t(TITLE), "submit": I18n.t("Save"), "done": I18n.t("Saved. You can close this page."),
		"note": I18n.t("Sent straight to the headset over your Wi-Fi. An empty key keeps the one already saved."),
		"fields": [
			{"id": "provider", "label": I18n.t("Service"), "type": "select", "value": config.provider, "options": providers},
			{"id": "base_url", "label": I18n.t("API address"), "value": config.base_url, "max": LIMITS.base_url, "hint": "https://…/v1"},
			{"id": "api_key", "label": I18n.t("API key"), "type": "password", "max": LIMITS.api_key},
			{"id": "model", "label": I18n.t("Model"), "value": config.model, "max": LIMITS.model},
			{"id": "style_custom", "label": I18n.t("Style note"), "type": "textarea", "value": config.style_custom, "max": LIMITS.style_custom}]}
	var reply: Variant = JSON.parse_string(str(menu.platform.phone_form_start(JSON.stringify(spec))))
	if reply is Dictionary and reply.has("address"):
		_phone = reply; notice = ""; _next_poll = 0
	else:
		notice = "Connect the headset to Wi-Fi first" if reply is Dictionary and reply.get("error") == "wifi" else "Could not open the page"

func _stop_phone() -> void:
	if _phone.is_empty(): return
	_phone = {}
	if Methods.supports(menu.platform, "phone_form_stop"): menu.platform.phone_form_stop()

func _phone_values(values: Dictionary) -> void:
	var incoming := {"mode": "llm"}
	var old: Dictionary = Service.config
	for field in ["provider", "base_url", "model", "style_custom"]:
		if values.get(field) is String: incoming[field] = values[field]
	# A new service with the old address and model untouched means "use that service's own".
	if incoming.get("provider", old.provider) != old.provider:
		for field in ["base_url", "model"]:
			if incoming.get(field) == old[field]: incoming.erase(field)
	if incoming.get("style_custom") == old.style_custom: incoming.erase("style_custom")
	var stored := Service.apply(incoming, values.api_key if values.get("api_key") is String else null)
	notice = "Saved from the phone" if stored else ""
	_changed(stored)

func _cancel_request() -> void:
	if is_instance_valid(_request): _request.cancel_request()
	_pending = ""

func _send(kind: String) -> void:
	var config: Dictionary = Service.config
	var url: String = Protocol.models_endpoint(str(config.base_url)) if kind == "models" else Protocol.endpoint(str(config.base_url))
	if url.is_empty() or not _pending.is_empty(): return
	if not is_instance_valid(_request):
		_request = HTTPRequest.new(); _request.timeout = 15.0
		menu.add_child(_request)
		_request.request_completed.connect(_reply)
	var proxy := Service.proxy_for(url).rsplit(":", true, 1)
	if proxy.size() == 2 and proxy[1].is_valid_int():
		_request.set_http_proxy(proxy[0], int(proxy[1])); _request.set_https_proxy(proxy[0], int(proxy[1]))
	else:
		_request.set_http_proxy("", -1); _request.set_https_proxy("", -1)
	var target: String = {"zh": "zh-Hans", "zh_Hant": "zh-Hant", "ja": "ja"}.get(I18n.language, "ja")
	var error := _request.request(url, Protocol.headers(Service.key), HTTPClient.METHOD_GET) if kind == "models" else \
		_request.request(url, Protocol.headers(Service.key), HTTPClient.METHOD_POST, Protocol.request_body(config, [{"text": "Good morning.", "source": "en", "target": target}], [], Service.plain))
	if error != OK:
		notice = "No connection"; return
	_pending = kind; notice = ""; _started = Time.get_ticks_msec()

func _reply(result: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var kind := _pending
	_pending = ""
	if kind.is_empty(): return
	var text := body.get_string_from_utf8()
	if kind == "test" and result == HTTPRequest.RESULT_SUCCESS and code == 400 and not Service.plain:
		# The model does not take this preset's extra fields: try the bare request, and keep to it.
		Service.plain = true; _send("test")
		if not _pending.is_empty(): return
	if result != HTTPRequest.RESULT_SUCCESS or code < 200 or code > 299:
		notice = RESULT_LABELS[Service.reason_for(result, code)]
		if code > 0 and Service.reason_for(result, code) == "other": notice = "HTTP %d" % code
	elif kind == "models":
		_models = Protocol.parse_models(text)
		if _models.is_empty(): notice = "This service did not list its models. Type the model name."
		else:
			page = "models"; menu.scroll = 0.0
	else:
		var reply := Protocol.parse_reply(text, [{"text": "Good morning.", "source": "en", "target": ""}], true)
		if str(reply.reason).is_empty():
			notice = "Working"
			Service.key_invalid = false
		else: notice = RESULT_LABELS[reply.reason]
	if opened and is_instance_valid(menu): menu.refresh()

func tick() -> void:
	if not opened: return
	if page == "home":
		# Task progress moves on its own; repaint only when what the page shows has changed.
		if Time.get_ticks_msec() > _next_refresh and not menu.has_pointer_capture() and menu.choices.opened.is_empty():
			_next_refresh = Time.get_ticks_msec() + 800
			if home.update(): menu.refresh()
		return
	if page in ["source", "model"]:
		# A language pack or a model being fetched reports its progress in the choices.
		if Time.get_ticks_msec() > _next_refresh and not menu.has_pointer_capture():
			_next_refresh = Time.get_ticks_msec() + 800
			var action := str(home.defaults().get("listening_model_action", ""))
			# A finished download hands over: to the languages when one must be chosen, else to the tool.
			if page == "model" and action in ["choose", "choose_moonshine"]: page = "source"; menu.scroll = 0.0
			elif page == "model" and _model_action == "loading" and action.is_empty(): page = "home"; menu.scroll = 0.0
			_model_action = action
			var shown := page + str(home.choice_rows(page)) if page != "home" else ""
			if shown != _shown: _shown = shown; menu.refresh()
		return
	if _phone.is_empty(): return
	var now := Time.get_ticks_msec()
	if now < _next_poll: return
	_next_poll = now + 500
	var state: Variant = JSON.parse_string(str(menu.platform.phone_form_poll()))
	if not state is Dictionary or state.get("state") == "waiting": return
	_phone = {}
	if state.get("values") is Dictionary: _phone_values(state.values)
	else: notice = "The page has closed"
	if not menu.has_pointer_capture() and not menu.system_text_input.active(): menu.refresh()
