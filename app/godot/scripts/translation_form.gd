extends RefCounted
## Toolbox > Subtitle translation > Translation service, laid out as the media server pages are:
## the services as cards, then one service's form with its fields, the keyboard and
## "Test and save". Nothing typed here reaches the settings until its test has passed.
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const Service := preload("res://scripts/translation_service.gd")
const Protocol := preload("res://scripts/translation_llm_protocol.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const TextInput := preload("res://scripts/system_text_input.gd")
const Keyboard := preload("res://scripts/ray_keyboard_layout.gd")
const BASE := 28400
const SUBMIT := BASE + 6
const PHONE := BASE + 7
const SYSTEM := BASE + 8
const LIST := BASE + 9
const REVEAL := BASE + 10
const HTTP := BASE + 11
const HTTPS := BASE + 12
const FIELD := BASE + 20
const KEY := BASE + 40
const CARD := BASE + 100
const IMPORT := BASE + 110
const OPTIONS := BASE + 111
const LOG := BASE + 112
## The pencil on a saved service's card: its form, where the card itself switches to it.
const EDIT := BASE + 120
const FIELDS := ["host", "port", "model", "key"]
const LIMITS := {"host": 300, "port": 5, "model": 120, "key": 512}
const TAG := "translation_form_"
const ICONS := {"microsoft": "translate", "ollama": "desktop", "custom": "edit"}
const CAPTIONS := {"microsoft": "Built in · No key needed", "ollama": "Models on your computer", "custom": "OpenAI-compatible"}
const RESULTS := {"timeout": "Timed out", "limit": "Rate limited", "key": "Key rejected", "network": "No connection", "other": "Service error"}
## Live captions hand a batch on after this long (live_interpretation.gd).
const LIVE_WAIT_MS := 4000
## A model at home may have to be loaded before its first answer.
const TEST_WAIT := 45.0

var menu: Node3D
var _owner: WeakRef
var provider := ""
var draft := {}
## What was typed for each service, kept while the tool stays open. Never written anywhere.
var drafts := {}
var field := "host"
var shift := false
var symbols := false
var system_keyboard := false
var revealed := false
## One line under the title: why the test failed, or what is being waited for.
var status := ""
## The line the cards show after a save.
var result := ""
var busy := ""
var models: Array = []
## Tests stand in for the network: called with the kind and the address asked.
var transport := Callable()
var _resume := false
var _plain := false
## The model answered with thinking only: the test is asked again with room for it.
var _thinks := false
var _request: HTTPRequest
var _started := 0
var _candidate := {}
var _phone := {}
var _next_poll := 0

func _init(host: Node3D, settings: RefCounted) -> void:
	menu = host; _owner = weakref(settings)

func _page() -> String:
	var settings: RefCounted = _owner.get_ref()
	return str(settings.page) if settings != null and settings.opened else ""

static func services() -> Array:
	var first: String = Service.default_provider()
	var list := ["microsoft", first]
	for id: String in Protocol.PROVIDERS:
		if id != first: list.append(id)
	return list

static func label(id: String) -> String:
	if id == "microsoft": return "Microsoft"
	return I18n.t("Custom") if id == "custom" else str(Protocol.PRESETS[id].label)

## A service with an address of its own does not ask for one.
func address_shown() -> bool:
	var base := str(Protocol.PRESETS[provider].base)
	return base.is_empty() or str(draft.get("imported", Service.profile(provider)).base_url) != base

func key_shown() -> bool: return provider != "ollama"

# What the same fields say in another form (listening_form.gd).
func _default_port(parts: Dictionary) -> int: return Protocol.default_port(parts, provider)
func _lists_models() -> bool: return true
func _idle_line() -> String: return ""
func _phone_label() -> String: return I18n.t("Type on a phone or computer")
func _phone_title() -> String: return label(provider)
func _steps() -> Array: return []

func _hint(key: String) -> String:
	match key:
		"host": return I18n.t("IP of the computer running Ollama, e.g. 192.168.1.5") if provider == "ollama" else "api.example.com/v1"
		"model": return I18n.t("Choose from the list") if provider == "ollama" else ""
	if not _saved_key().is_empty(): return Service.key_hint(provider) + " · " + I18n.t("Saved")
	return "" if bool(Protocol.PRESETS[provider].key) else I18n.t("Optional")

func _default_path() -> String: return str(Protocol.PRESETS[provider].get("address", {}).get("path", ""))

## The host as its field shows it: with the path, where that is not the service's usual one.
func _host_text(parts: Dictionary) -> String:
	return str(parts.host) + (str(parts.path) if str(parts.path) != _default_path() else "")

func open(id: String, imported: Dictionary = {}, imported_key: String = "") -> void:
	provider = id
	if not drafts.has(id) or not imported.is_empty() or not imported_key.is_empty():
		# Each service opens as it was saved; one never set up, as its preset starts.
		var saved: Dictionary = Service.profile(id) if imported.is_empty() else imported
		var parts := Protocol.split_base(str(saved.base_url), id)
		drafts[id] = {"https": parts.https, "host": _host_text(parts), "port": str(parts.port), "path": str(parts.path), "scheme_set": not str(parts.host).is_empty(),
			"model": str(saved.model), "key": imported_key}
		if not imported.is_empty(): drafts[id].imported = imported
	draft = drafts[id]
	status = ""; revealed = false; shift = false; symbols = false; busy = ""; _resume = false
	# The first thing still to fill in takes the keyboard.
	field = "host" if address_shown() and str(draft.host).is_empty() else ("key" if key_shown() and bool(Protocol.PRESETS[id].key) and str(draft.key).is_empty() and _saved_key().is_empty() else ("host" if address_shown() else "model"))
	_begin_input()

## Leaving the form: what was typed stays in `drafts`.
func shut() -> void:
	_end_input(true); _stop_phone(); _cancel()

func close() -> void:
	shut(); drafts.clear(); draft = {}; result = ""; system_keyboard = false

func _cancel() -> void:
	if is_instance_valid(_request): _request.cancel_request()
	busy = ""; _candidate = {}

## The key already saved goes only to the service and the host it was saved for.
func _saved_key() -> String:
	var kept := str(Service.keys.get(provider, ""))
	if kept.is_empty(): return ""
	if not address_shown(): return kept if str(Service.profile(provider).base_url) == str(Protocol.PRESETS[provider].base) else ""
	var typed := Protocol.split_base(Protocol.normalize_base(str(draft.host), provider, _chosen()), provider)
	return kept if str(typed.host) == str(Protocol.split_base(str(Service.profile(provider).base_url), provider).host) else ""

func _chosen() -> Dictionary:
	return {"https": draft.https if draft.scheme_set else null, "port": str(draft.port), "path": ""}

# --- Typing ---------------------------------------------------------------------------

func _context() -> String:
	var tag := TAG + field
	return tag if _page() == "form" and (system_keyboard or menu.SystemTextInput.uses_custom(tag)) else ""

func _begin_input() -> void:
	_end_input()
	var tag := _context()
	if tag.is_empty() or not busy.is_empty(): return
	var key := field
	var valid := func(): return menu.visible and _page() == "form" and field == key and busy.is_empty()
	var settings: RefCounted = _owner.get_ref()
	menu.system_text_input.begin(tag, str(draft[key]), int(LIMITS[key]),
		func(value):
			if valid.call(): draft[key] = value; settings._text_changed(value),
		func(_value): menu.refresh(), Callable(), valid, system_keyboard, key == "key")

## commit: a composition the system keyboard still holds belongs to the field before it is left.
func _end_input(commit: bool = false) -> void:
	var input: RefCounted = menu.system_text_input
	if not input.context.begins_with(TAG): return
	var key: String = input.context.trim_prefix(TAG)
	if commit and draft.has(key): draft[key] = input.finish(input.context, str(draft[key]))
	else: input.cancel()

func _use_system_keyboard() -> void:
	if not busy.is_empty(): return
	system_keyboard = true
	# Reuse an active editor so its draft, caret and selection survive the switch.
	if not menu.system_text_input.active(_context()) or not menu.system_text_input.use_system_keyboard(): _begin_input()
	menu.refresh()

func _focus(key: String) -> void:
	_end_input(true)
	if field == "host" and key != "host": _tidy()
	field = key; _begin_input(); menu.refresh()

func _clipboard() -> String:
	return str(menu.platform.media_clipboard_text()) if Methods.supports(menu.platform, "media_clipboard_text") else DisplayServer.clipboard_get()

func _type(what: String, text: String = "") -> void:
	if not busy.is_empty(): return
	if not _context().is_empty():
		# The clipboard may replace a field the system keyboard is editing; its editor goes first.
		if what != "paste": return
		_end_input()
	var value := str(draft[field])
	match what:
		"append":
			if text != " " and value.length() < int(LIMITS[field]) and (field != "port" or text.is_valid_int()): value += text
		"backspace": value = value.left(-1)
		"paste":
			var pasted := _clipboard().strip_edges()
			if field == "key": pasted = Protocol.clean_key(pasted)
			elif field == "port": pasted = pasted if pasted.is_valid_int() else ""
			else: pasted = TextInput.half_width(pasted).get_slice("\n", 0).left(int(LIMITS[field]))
			if pasted.is_empty():
				_say("Nothing to paste"); menu.refresh(); return
			value = pasted
	draft[field] = value; status = ""
	if field == "host": draft.scheme_set = bool(draft.scheme_set) and not value.is_empty()
	if what == "paste": _begin_input()
	menu.refresh()

func _say(text: String) -> void: status = I18n.t(text)

## Whatever was typed for the host becomes an address: a bare IP gets its scheme and port, a
## whole URL fills the scheme, the port and the path. False when it is no address.
func _tidy() -> bool:
	if not address_shown(): return true
	var typed := TextInput.half_width(str(draft.host).strip_edges())
	if typed.is_empty(): return false
	var port := str(draft.port)
	if not port.is_empty() and (not port.is_valid_int() or int(port) < 1 or int(port) > 65535): return false
	var fixed := Protocol.normalize_base(typed, provider, _chosen())
	if fixed.is_empty(): return false
	var parts := Protocol.split_base(fixed, provider)
	draft.https = parts.https; draft.scheme_set = true; draft.path = str(parts.path)
	draft.host = _host_text(parts)
	# A port that is the scheme's own stays blank, shown dimmed.
	draft.port = "" if int(str(parts.port)) == _default_port(parts) or str(parts.port).is_empty() else str(parts.port)
	return true

func _base() -> String:
	if not address_shown(): return str(Protocol.PRESETS[provider].base)
	return Protocol.normalize_base(str(draft.host), provider, _chosen())

# --- Test and save ----------------------------------------------------------------------

func submit() -> void:
	if not busy.is_empty(): return
	_end_input(true); _stop_phone()
	status = ""
	if address_shown() and not _tidy():
		_say("Enter the domain or IP first" if str(draft.host).strip_edges().is_empty() else ("The port is a number from 1 to 65535" if not str(draft.port).is_empty() and not str(draft.port).is_valid_int() else "Invalid address"))
		field = "host"; _begin_input(); menu.refresh(); return
	draft.model = str(draft.model).strip_edges()
	var key := Protocol.clean_key(str(draft.key))
	if key.is_empty() and not str(draft.key).strip_edges().is_empty():
		_say("The key has spaces or characters a key cannot have"); field = "key"; _begin_input(); menu.refresh(); return
	if key.is_empty(): key = _saved_key()
	if bool(Protocol.PRESETS[provider].key) and key.is_empty():
		_say("Enter the API key first"); field = "key"; _begin_input(); menu.refresh(); return
	if str(draft.model).is_empty() and _lists_models():
		# Its own list of models is the quickest way to a name, and proves the address.
		_resume = true; _send("models", key); menu.refresh(); return
	_plain = false; _thinks = false
	_send("test", key); menu.refresh()

func _send(kind: String, key: String) -> void:
	var incoming := {"mode": "llm", "provider": provider, "base_url": _base(), "model": str(draft.model)}
	# Imported options stay in the draft until this exact model and credential pass.
	incoming.merge(draft.get("imported", {}))
	var start: Dictionary = Service.config.duplicate()
	start.provider = provider; start.merge(Service.profile(provider), true)
	var config := Protocol.merge_config(start, incoming)
	var url := Protocol.models_endpoint(str(config.base_url)) if kind == "models" else Protocol.endpoint(str(config.base_url))
	if url.is_empty():
		_say("Invalid address"); return
	_candidate = {"incoming": incoming, "config": config, "key": key}
	busy = kind; _started = Time.get_ticks_msec()
	if transport.is_valid():
		transport.call(kind, url); return
	if not is_instance_valid(_request):
		_request = HTTPRequest.new()
		menu.add_child(_request)
		_request.request_completed.connect(reply)
	_request.timeout = (Protocol.THINKING_WAIT if _thinks else TEST_WAIT) if kind == "test" else 15.0
	var proxy := Service.proxy_for(url, str(config.proxy)).rsplit(":", true, 1)
	if proxy.size() == 2 and proxy[1].is_valid_int():
		_request.set_http_proxy(proxy[0], int(proxy[1])); _request.set_https_proxy(proxy[0], int(proxy[1]))
	else:
		_request.set_http_proxy("", -1); _request.set_https_proxy("", -1)
	var target: String = {"zh": "zh-Hans", "en": "ja"}.get(I18n.language, I18n.language.replace("_", "-"))
	var error := _request.request(url, Protocol.headers(key), HTTPClient.METHOD_GET) if kind == "models" else \
		_request.request(url, Protocol.headers(key), HTTPClient.METHOD_POST, Protocol.request_body(config, [{"text": "Good morning.", "source": "en", "target": target}], [], _plain, {}, _thinks))
	if error != OK:
		busy = ""; _say(_unreachable())

## Why a server at home does not answer is nearly always one of two things.
func _unreachable() -> String:
	var base := str(_candidate.get("config", {}).get("base_url", ""))
	if Protocol.loopback(base): return "localhost is this headset. Enter the computer's IP"
	if not Protocol.home_network(base): return "No connection"
	return "No answer. Check the IP; Ollama must listen on the network (OLLAMA_HOST=0.0.0.0)" if provider == "ollama" \
		else "No answer. Check the IP and port; the server must accept connections from the network"

func reply(outcome: int, code: int, _headers: PackedStringArray, body: PackedByteArray) -> void:
	var kind := busy
	busy = ""
	if kind.is_empty(): return
	var text := body.get_string_from_utf8()
	var key := str(_candidate.key)
	if kind == "test" and outcome == HTTPRequest.RESULT_SUCCESS and code == 400 and not _plain:
		# The model does not take this preset's extra fields: try the bare request, and keep to it.
		_plain = true; _send("test", key)
		if not busy.is_empty(): return
	var took := Time.get_ticks_msec() - _started
	if outcome != HTTPRequest.RESULT_SUCCESS or code < 200 or code > 299:
		var reason := Service.reason_for(outcome, code)
		_say(_unreachable() if reason == "network" else RESULTS[reason])
		if code > 0 and reason == "other":
			# A model that is not installed, a wrong path: the service says which.
			var said := Protocol.error_text(text, key)
			status = "HTTP %d" % code + (" · " + said if not said.is_empty() else "")
		if reason == "key":
			if kind == "test": Service.reject_key(_candidate.config, key)
			field = "key" if key_shown() else "host"
	elif kind == "models":
		models = Protocol.parse_models(text)
		if models.is_empty():
			_say("No models are installed in Ollama yet" if provider == "ollama" else "This service did not list its models. Type the model name.")
			field = "model"; _resume = false
		elif models.size() == 1 and _resume:
			draft.model = str(models[0]); _resume = false; _plain = false; _thinks = false; _send("test", key)
			if not busy.is_empty(): return
		else:
			var settings: RefCounted = _owner.get_ref()
			if settings != null and settings.page == "form": settings.page = "models"; menu.scroll = 0.0
	else:
		var answer := Protocol.parse_reply(text, [{"text": "Good morning.", "source": "en", "target": ""}], true)
		if str(answer.reason).is_empty(): _save(took)
		else:
			# What came back and why it is no translation: thinking, a refusal, a reply of another kind.
			var problem := Protocol.answer_problem(text, key)
			if bool(problem.get("thinking", false)) and not _thinks:
				# A model that thinks is allowed: ask again with room and time for it.
				_thinks = true; _send("test", key)
				if not busy.is_empty():
					if _page() == "form" and is_instance_valid(menu): menu.refresh()
					return
			_say(str(problem.reason))
			if not str(problem.said).is_empty(): status += ": " + str(problem.said)
	if _page() == "form": _begin_input()
	if not _page().is_empty() and is_instance_valid(menu): menu.refresh()

## The test passed: only now do the service, its address, its model and its key become the settings.
func _save(took: int) -> void:
	var stored := Service.accept_test(_candidate.incoming, str(_candidate.key))
	var settings: RefCounted = _owner.get_ref()
	if not stored:
		_say("Could not save the key"); return
	Service.plain = _plain; Service.thinks = _thinks
	result = "%s · %s · %.1f s" % [label(provider), I18n.t("Working"), took / 1000.0]
	if _thinks: result += " · " + I18n.t("Thinks: suited to whole films")
	elif took > LIVE_WAIT_MS: result += " · " + I18n.t("live captions wait only 4 s")
	var imported := draft.has("imported")
	var file_key := imported and not str(draft.key).is_empty()
	drafts.erase(provider); draft = {}; _candidate = {}
	if settings != null:
		settings._changed()
		if imported:
			settings.page = "file"
			settings.notice = "The file holds your key as plain text: delete it now" if file_key else "Settings imported"
		elif settings.page == "form": settings.page = "settings"

func pick(id: String) -> void:
	draft.model = id
	var settings: RefCounted = _owner.get_ref()
	if settings != null: settings.page = "form"
	menu.scroll = 0.0
	if _resume: submit()
	else: field = "model"; _begin_input()

func model_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	for id: String in models:
		rows.append({"title": id, "icon": "check" if id == draft.get("model", "") else "next", "translation_model": id, "selected": id == draft.get("model", "")})
	return rows

# --- A page on the headset, typed into from a phone or a computer ---------------------------

func waiting() -> bool: return not _phone.is_empty()

func _toggle_phone() -> void:
	if waiting():
		_stop_phone(); return
	_end_input(true)
	var fields := []
	if address_shown(): fields.append({"id": "base_url", "label": I18n.t("Domain or IP"), "value": str(draft.host), "max": LIMITS.host, "hint": "192.168.1.5"})
	if key_shown(): fields.append({"id": "api_key", "label": I18n.t("API key"), "type": "password", "max": LIMITS.key})
	fields.append({"id": "model", "label": I18n.t("Model"), "value": str(draft.model), "max": LIMITS.model})
	var spec := {"title": "Thru3D · " + _phone_title(), "steps": _steps(), "submit": I18n.t("Save"), "done": I18n.t("Saved. You can close this page."),
		"note": I18n.t("Sent straight to the headset over your Wi-Fi. An empty key keeps the one already saved."), "fields": fields}
	var answer: Variant = JSON.parse_string(str(menu.platform.phone_form_start(JSON.stringify(spec))))
	if answer is Dictionary and answer.has("address"):
		_phone = answer; status = ""; _next_poll = 0
	else: _say("Connect the headset to Wi-Fi first" if answer is Dictionary and answer.get("error") == "wifi" else "Could not open the page")

func _stop_phone() -> void:
	if _phone.is_empty(): return
	_phone = {}
	if Methods.supports(menu.platform, "phone_form_stop"): menu.platform.phone_form_stop()

func tick() -> void:
	if _phone.is_empty() or _page() != "form": return
	var now := Time.get_ticks_msec()
	if now < _next_poll: return
	_next_poll = now + 500
	var state: Variant = JSON.parse_string(str(menu.platform.phone_form_poll()))
	if not state is Dictionary or state.get("state") == "waiting": return
	_phone = {}
	var values: Variant = state.get("values")
	if values is Dictionary:
		if address_shown() and values.get("base_url") is String and not str(values.base_url).strip_edges().is_empty():
			draft.host = str(values.base_url).strip_edges(); draft.port = ""; draft.scheme_set = false
		if values.get("model") is String: draft.model = str(values.model).strip_edges()
		if values.get("api_key") is String and not str(values.api_key).strip_edges().is_empty(): draft.key = str(values.api_key)
		submit()
	else:
		_say("The page has closed")
		if not menu.has_pointer_capture() and not menu.system_text_input.active(): menu.refresh()

# --- Drawing ----------------------------------------------------------------------------

func draw() -> bool:
	match _page():
		"settings": _draw_services()
		"form": _draw_form()
		_: return false
	return true

func _line(text: String, tone: Color) -> void:
	if text.is_empty(): return
	var line: Label3D = menu._label(menu._fit_title(text, "", 1.24, 17), Vector3(0.17, 0.362, 0.006), 17)
	line.modulate = tone

func _draw_services() -> void:
	var config: Dictionary = Service.config
	var active := Service.choice()
	var own := Service.ready()
	if active.is_empty(): _line(I18n.t("Select Microsoft or test and save a service"), UiTheme.color("warning"))
	else: _line(result, menu.ACCENT)
	var ids := services()
	for k in ids.size():
		var id: String = ids[k]
		var used: bool = id == active
		var ready: bool = id != "microsoft" and not used and Service.saved(id)
		menu._button(CARD + k, label(id), Vector2(-0.155 + (k % 2) * 0.65, 0.255 - (k / 2) * 0.157), Vector2(0.62, 0.144))
		menu._lit(used)
		var card: Dictionary = menu._buttons.back()
		var node: MeshInstance3D = card.node
		var name: Label3D = node.get_child(0)
		name.position = Vector3(-0.2, 0.016, 0.004); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		menu._icon(str(ICONS.get(id, "cloud")), Vector3(-0.255, 0, 0.004), 0.05, card.foreground, node)
		var caption := I18n.t(str(CAPTIONS.get(id, "Requires your API key")))
		var tone: Color = menu.MUTED
		if used:
			caption = I18n.t("In use") + " · " + (str(config.model) if own else I18n.t("Built in · No key needed"))
			tone = menu.ACCENT
			menu._icon("check", Vector3(0.265, 0, 0.004), 0.036, tone, node)
		elif ready:
			# Saved: one press uses it; the pencil opens its form.
			var profile: Dictionary = Service.profile(id)
			caption = I18n.t("Saved") + " · " + str(profile.model)
			menu._button(EDIT + k, "", Vector2(0.255, 0), Vector2(0.075, 0.075), true, "edit", false, node)
			menu._tips[EDIT + k] = I18n.t("Edit")
		elif id != "microsoft" and Service.profiles.has(id):
			if Service.key_invalid and id == config.provider:
				caption = I18n.t("Key rejected"); tone = UiTheme.color("warning")
			elif Service.keys.has(id) or (not Protocol.PRESETS[id].key and not str(Service.profile(id).base_url).is_empty()):
				caption = I18n.t("Test required"); tone = UiTheme.color("warning")
		if caption.is_empty(): name.position.y = 0
		else:
			var note: Label3D = menu._label(menu._fit_title(caption, "", 0.38 if ready else 0.43, menu.TEXT_AUX), Vector3(-0.2, -0.022, 0.004), menu.TEXT_AUX, node)
			note.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; note.modulate = tone
	var tools := [[IMPORT, "Import settings file", "folder"], [LOG, "Log and totals", "list"]]
	# The style, the whole-film model and the connection are the viewer's own model's: Microsoft takes none of them.
	if own: tools.insert(1, [OPTIONS, I18n.t("Options") + " · " + I18n.t(str(_owner.get_ref().STYLE_LABELS[config.style])), "adjust"])
	var width := (1.27 - 0.03 * (tools.size() - 1)) / tools.size()
	for k in tools.size():
		var spec: Array = tools[k]
		menu._button(spec[0], menu._fit_title(I18n.t(str(spec[1])), "", width - 0.1, menu.TEXT_BODY), Vector2(-0.465 + (width + 0.03) * k + width / 2, -0.405), Vector2(width, 0.07))
		var node: MeshInstance3D = menu._buttons.back().node
		node.get_child(0).position.x = 0.02
		menu._icon(str(spec[2]), Vector3(0.035 - width / 2, 0, 0.004), 0.034, menu._buttons.back().foreground, node)

func _box(key: String, title: String, shown: String, hint: String, start: float, width: float, y: float, enabled: bool) -> void:
	var focused := key == field
	menu._button(FIELD + FIELDS.find(key), "", Vector2(start + width * 0.5, y), Vector2(width, 0.077), enabled, "", focused)
	var node: MeshInstance3D = menu._buttons.back().node
	var name: Label3D = node.get_child(0)
	var left := 0.03 - width / 2
	name.text = I18n.t(title); menu.set_label_size(name, 16); name.position = Vector3(left, 0.012, 0.004); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var detail: Label3D = menu._label("", Vector3(left, -0.018, 0.004), 19, node)
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var ink: Color = UiTheme.color("account_editor_ink") if focused else UiTheme.color("label")
	detail.modulate = ink
	var input: RefCounted = menu.system_text_input
	var typing: bool = input.active(TAG + key)
	if shown.is_empty() and not typing and not hint.is_empty():
		# Dimmed: what goes here, not a value.
		detail.text = menu._fit_title(hint, "", width - 0.08, 19); detail.modulate = Color(ink, 0.5) if focused else menu.MUTED
	elif focused and enabled: input.mirror.draw(menu, menu._buttons.back(), detail, shown, width - 0.08, 19, input.editor if typing else null)
	elif key == "key": detail.text = input.mirror.tail(menu, shown, width - 0.08, 19)
	else: detail.text = menu._fit_title(shown, "", width - 0.08, 19)

func _draw_form() -> void:
	var enabled := busy.is_empty()
	var typing := not _context().is_empty()
	if busy == "test": _line(I18n.t("The model is thinking. Waiting longer…") if _thinks else I18n.t("Testing…"), UiTheme.color("label"))
	elif busy == "models": _line(I18n.t("Loading…"), UiTheme.color("label"))
	elif waiting(): _line(I18n.t("Same Wi-Fi · open in a browser:") + " " + str(_phone.get("address", "")), menu.ACCENT)
	elif status.is_empty(): _line(_idle_line(), menu.MUTED)
	else: _line(status, UiTheme.color("danger"))
	var y := 0.275
	if address_shown():
		menu._button(HTTP, "http", Vector2(-0.365, y), Vector2(0.13, 0.077), enabled, "", not draft.https)
		menu._button(HTTPS, "https", Vector2(-0.215, y), Vector2(0.15, 0.077), enabled, "", draft.https)
		_box("host", "Domain or IP", str(draft.host), _hint("host"), -0.13, 0.66, y, enabled)
		var parts := {"https": draft.https}
		_box("port", "Port", str(draft.port), str(_default_port(parts)), 0.55, 0.22, y, enabled)
		y -= 0.087
	_box("model", "Model", str(draft.model), _hint("model"), -0.43, 1.09 if _lists_models() else 1.20, y, enabled)
	if _lists_models():
		menu._button(LIST, "", Vector2(0.722, y), Vector2(0.096, 0.077), enabled, "list")
		menu._tips[LIST] = I18n.t("Get model list")
	y -= 0.087
	if key_shown():
		var typed := str(draft.key)
		_box("key", "API key", typed if revealed else "•".repeat(typed.length()), _hint("key"), -0.43, 1.09, y, enabled)
		menu.password_button(REVEAL, Vector2(0.722, y), 0.077, revealed, enabled and not typed.is_empty())
		y -= 0.087
	if not typing: Keyboard.draw(menu, BASE, KEY, enabled, shift, symbols, Vector2.ZERO)
	var actions := y - 0.02 if typing else -0.51
	if not typing and not menu.SystemTextInput.system_keyboard_hidden():
		menu._button(SYSTEM, I18n.t("System input method"), Vector2(-0.245, actions), Vector2(0.39, 0.07), enabled)
	menu._button(PHONE, menu._fit_title(_phone_label(), "", 0.38, menu.TEXT_BODY), Vector2(0.175, actions), Vector2(0.41, 0.07), enabled and Methods.supports(menu.platform, "phone_form_start"), "", waiting())
	menu._button(SUBMIT, I18n.t("Test and save"), Vector2(0.585, actions), Vector2(0.37, 0.07), enabled, "", not waiting())

func action(target: int) -> bool:
	var page := _page()
	if page.is_empty() or target < BASE or target >= BASE + 200: return false
	if page == "settings": return _choose(target)
	if page != "form": return false
	if not busy.is_empty(): return true
	if target >= KEY and target < KEY + 40:
		if not _context().is_empty(): return true
		var layer: Array = menu.SYMBOLS if symbols else menu.KEYS
		var value: String = layer[(target - KEY) / 10][(target - KEY) % 10]
		var upper := shift
		shift = false
		_type("append", value.to_upper() if upper else value)
		return true
	if target >= FIELD and target < FIELD + FIELDS.size():
		_focus(FIELDS[target - FIELD]); return true
	match target - BASE:
		1: shift = not shift
		2: symbols = not symbols
		3: return true
		4: _type("backspace"); return true
		5: _type("paste"); return true
		6: submit(); return true
		7: _toggle_phone()
		8: _use_system_keyboard(); return true
		9:
			_end_input(true); _resume = false; status = ""
			if address_shown() and not _tidy(): _say("Enter the domain or IP first" if str(draft.host).strip_edges().is_empty() else "Invalid address")
			else:
				var key := Protocol.clean_key(str(draft.key))
				_send("models", key if not key.is_empty() else _saved_key())
		10: revealed = not revealed
		11, 12:
			draft.https = target == HTTPS; draft.scheme_set = true; status = ""
		_: return false
	menu.refresh()
	return true

func _choose(target: int) -> bool:
	var settings: RefCounted = _owner.get_ref()
	var ids := services()
	if target >= CARD and target < CARD + ids.size():
		var id: String = ids[target - CARD]
		result = ""
		if Service.choose(id):
			settings._changed()
			if id != "microsoft": result = label(id) + " · " + I18n.t("In use") + " · " + str(Service.config.model)
		elif id != "microsoft":
			settings.page = "form"; open(id)
	elif target >= EDIT and target < EDIT + ids.size() and ids[target - EDIT] != "microsoft":
		result = ""; settings.page = "form"; open(ids[target - EDIT])
	elif target == IMPORT: settings.page = "file"; settings.notice = ""; result = ""
	elif target == OPTIONS: settings.page = "options"; settings.notice = ""; result = ""
	elif target == LOG: settings.page = "log"; settings._expanded = -1; result = ""
	else: return false
	menu.scroll = 0.0; menu.choices.reset(); menu.refresh()
	return true
