extends RefCounted
## Settings > Network. The Android plugin owns the saved settings and the process's active routes.
## Keep incomplete addresses here, out of the player's general settings and diagnostics.
const I18n := preload("res://scripts/i18n.gd")
const Stats := preload("res://scripts/network_stats.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const TextInput := preload("res://scripts/system_text_input.gd")
const BROWSER_INFO := "Used by Play Beta and supported web sign-ins."
const PLAYBACK_INFO := "For media servers and direct HTTP or HTTPS links. Cloud drive downloads use their own connection."
const HOST_INFO := "Use an HTTP proxy that needs no login. Enter only its hostname or IP address."
const TEST_INFO := "Ask this proxy to connect to example.com on port 443."
const BYPASS_INFO := "Separate domains, IPs or networks (100.64.0.0/10) with commas. Domains include subdomains."
const RESTART_NOTICE := "Proxy changed. Restart the app to apply."
const LAN_INFO := "Connect directly to local addresses. This device always connects to itself directly."
const ERRORS := {"port": "Invalid port", "host": "Invalid address", "bypass": "Invalid bypass list",
	"invalid": "Invalid proxy settings", "auth": "Proxy requires a login", "timeout": "Connection timed out",
	"refused": "Connection refused", "failed": "Proxy unavailable", "save": "Could not save. Try again."}
const FIELDS := ["browser_mode", "browser_host", "browser_port", "playback_mode", "playback_host", "playback_port", "bypass_lan", "bypass_hosts"]

var menu: Node3D
var _saved := {}
var _draft := {}
var _errors := {}
var restart_required := false
var _link := {}
var _next_link := 0
var _test_id := 0
var _testing := ""
var _results := {}
var _next_poll := 0
var _refresh_queued := false

func _init(owner: Node3D) -> void: menu = owner

static func _parse(value: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(value) == OK and json.data is Dictionary: return json.data
	return {}

func _read_settings(data: Dictionary) -> bool:
	if not str(data.get("error", "")).is_empty() or not data.has_all(FIELDS): return false
	for key in FIELDS:
		_saved[key] = str(int(data[key])) if key.ends_with("_port") else data[key]
	restart_required = bool(data.get("restart_required", false))
	return true

func _read_link() -> void:
	_link = Stats.read_link(menu.platform)
	_next_link = Time.get_ticks_msec() + Stats.LINK_MS

func rows() -> Array[Dictionary]:
	if _next_link == 0: _read_link()
	var connection := Stats.link_text(_link)
	var wifi: bool = _link.get("transport") == "wifi"
	if connection.is_empty() and not wifi:
		connection = I18n.t({"none": "Offline", "other": "Connected"}.get(_link.get("transport", ""), "Unavailable"))
	var result: Array[Dictionary] = [{"title": "Wi-Fi" if wifi else I18n.t("Network status"), "detail": connection,
		"icon": "refresh", "tip": "Refresh", "network_link": true}]
	if menu.web_browser.supported():
		result.append({"title": I18n.t("Test internet speed"), "icon": "globe", "speed_test": true, "tip": menu.SPEED_TEST_TIP})
	if not Methods.supports(menu.platform, "network_proxy_settings"):
		result.append({"title": I18n.t("Headset only"), "icon": "info", "enabled": false})
		return result
	if _saved.is_empty():
		if not _read_settings(_parse(menu.platform.network_proxy_settings())):
			result.append({"title": I18n.t("Proxy unavailable"), "icon": "info", "enabled": false})
			return result
		_draft = _saved.duplicate()
	# Beside the fields that were changed, and back again whenever this page reopens before the restart.
	if restart_required: result.append({"title": I18n.t(RESTART_NOTICE), "icon": "refresh", "restart_notice": true, "enabled": false})
	_add_proxy(result, "browser")
	_add_proxy(result, "playback")
	result.append(menu._general_settings_group("proxy", "Advanced settings"))
	if menu._general_settings_expanded.has("proxy"):
		var lan: Dictionary = menu._choice_row("Bypass LAN", "proxy_bypass_lan", _draft.bypass_lan,
			[{"value": true, "label": "On"}, {"value": false, "label": "Off"}], false, _errors.get("bypass_lan", ""))
		lan.info = LAN_INFO
		result.append(lan)
		result.append(_field("bypass_hosts", "Bypass list", BYPASS_INFO))
	return result

func _add_proxy(result: Array[Dictionary], scope: String) -> void:
	var browser := scope == "browser"
	var options := [{"value": "default", "label": "Default"}]
	if not browser: options.append({"value": "browser", "label": "Same as browser"})
	options.append({"value": "manual", "label": "Manual"})
	var mode: String = _draft[scope + "_mode"]
	var row: Dictionary = menu._choice_row("Browser proxy" if browser else "Playback proxy", "proxy_" + scope + "_mode", mode, options, true, _errors.get(scope, ""))
	row.info = BROWSER_INFO if browser else PLAYBACK_INFO
	result.append(row)
	if mode != "manual": return
	result.append(_field(scope + "_host", "HTTP proxy address", HOST_INFO))
	result.append(_field(scope + "_port", "Port"))
	var pending := _testing == scope
	var reply: String = _results.get(scope, "")
	result.append({"title": I18n.t("Test connection"), "detail": I18n.t("Testing…" if pending else reply),
		"icon": "check" if reply == "Connected" else "globe", "proxy_test": scope, "tip": TEST_INFO,
		"enabled": _testing.is_empty() and not str(_draft[scope + "_host"]).is_empty() and not str(_draft[scope + "_port"]).is_empty()})

func _field(key: String, title: String, tip: String = "") -> Dictionary:
	var editing: bool = menu.system_text_input.active("proxy_" + key)
	var text: String = menu.system_text_input.editor.text if editing else _draft[key]
	if not editing and text.is_empty():
		if key.ends_with("_host"): text = I18n.t("IP address or hostname")
		elif key.ends_with("_port"): text = "1–65535"
		else: text = "—"
	if not editing and _errors.has(key): title = I18n.t(title) + " · " + I18n.t(_errors[key])
	return {"title": I18n.t(title), "detail": text, "tip": tip, "icon": "edit", "proxy_field": key, "proxy_editing": editing}

## Save one complete route at a time. An unfinished browser edit must not prevent a playback change.
func _save(scope: String) -> void:
	var request := _saved.duplicate()
	var keys := [scope]
	if scope in ["browser", "playback"]:
		if _testing == scope: _testing = ""
		_results.erase(scope)
		keys = [scope + "_mode"]
		if _draft[scope + "_mode"] == "manual":
			if _draft[scope + "_host"].is_empty():
				_errors[scope] = "Enter a proxy address"
				return
			keys.append_array([scope + "_host", scope + "_port"])
		else:
			for suffix in ["_host", "_port"]: _draft[scope + suffix] = _saved[scope + suffix]
	for key in keys: request[key] = _draft[key]
	_errors.erase(scope)
	if request == _saved: return
	var reply := _parse(menu.platform.network_proxy_save(JSON.stringify(request)))
	if not _read_settings(reply):
		_errors[scope] = ERRORS.get(reply.get("error", ""), ERRORS.save)
		# Keep rejected text editable, but never show a failed switch as saved.
		if scope == "bypass_lan": _draft[scope] = _saved[scope]
		elif scope in ["browser", "playback"] and _draft[scope + "_mode"] != "manual":
			_draft[scope + "_mode"] = _saved[scope + "_mode"]
		return
	for key in keys: _draft[key] = _saved[key]

func choose(key: String, value: Variant) -> bool:
	if key not in ["proxy_browser_mode", "proxy_playback_mode", "proxy_bypass_lan"]: return false
	finish_edit()
	var field := key.trim_prefix("proxy_")
	_draft[field] = value
	_save(field.trim_suffix("_mode"))
	if value is String and value == "manual":
		# Bring this route's host, port and test into view together.
		menu.scroll = float(maxi(0, menu.rows.find_custom(func(row): return row.get("key") == key)))
	return true

func activate(row: Dictionary) -> bool:
	finish_edit()
	if row.has("network_link"): _read_link()
	elif row.has("proxy_field"): _edit(row.proxy_field)
	elif row.has("proxy_test"):
		var scope: String = row.proxy_test
		var request := {"host": _draft[scope + "_host"], "port": _draft[scope + "_port"]}
		var id: int = menu.platform.network_proxy_test(JSON.stringify(request))
		_results.erase(scope)
		if id > 0:
			_testing = scope
			_test_id = id
		else: _results[scope] = ERRORS.failed
	else: return false
	menu.refresh()
	return true

func _edit(key: String) -> void:
	# Keep one extra character so an overlong paste is rejected instead of silently changing its destination.
	var limit := 1025 if key == "bypass_hosts" else 6 if key.ends_with("_port") else 254
	var commit := func(value: String):
		_commit(key, value)
		menu.refresh()
	menu.system_text_input.begin("proxy_" + key, _draft[key], limit, _text_changed, commit, commit)
	if key != "bypass_hosts": menu.system_text_input.editor.select_all()

func _text_changed(_text: String) -> void:
	if _refresh_queued: return
	_refresh_queued = true
	_refresh_editor.call_deferred()

func _refresh_editor() -> void:
	_refresh_queued = false
	if is_instance_valid(menu) and menu.system_text_input.context.begins_with("proxy_"): menu.refresh()

func _commit(key: String, value: String) -> void:
	_draft[key] = TextInput.half_width(value.strip_edges())
	_save(key.trim_suffix("_host").trim_suffix("_port"))

func finish_edit() -> void:
	var tag: String = menu.system_text_input.context
	if not tag.begins_with("proxy_"): return
	var key := tag.trim_prefix("proxy_")
	_commit(key, menu.system_text_input.finish(tag, _draft[key]))

## The plugin compares the saved routes with the ones this process started with, so this survives
## leaving the page: every Settings tab keeps its restart button lit until the app restarts.
func pending() -> bool:
	if not _saved.is_empty(): return restart_required
	if not Methods.supports(menu.platform, "network_proxy_settings"): return false
	return bool(_parse(menu.platform.network_proxy_settings()).get("restart_required", false))

func leave() -> void:
	if _next_link == 0: return
	finish_edit()
	_saved.clear()
	_draft.clear()
	_errors.clear()
	restart_required = false
	_testing = ""
	_results.clear()
	_next_link = 0

func tick() -> void:
	var now := Time.get_ticks_msec()
	if now < _next_link and (_testing.is_empty() or now < _next_poll): return
	if menu.has_pointer_capture() or menu.system_text_input.active() or menu.app_actions.expanded or not menu.app_actions.armed.is_empty(): return
	var redraw := false
	if now >= _next_link:
		var old := _link
		_read_link()
		redraw = old != _link
	if not _testing.is_empty() and now >= _next_poll:
		_next_poll = now + 200
		var result := _parse(menu.platform.network_proxy_test_result(_test_id))
		if result.get("state") != "pending":
			_results[_testing] = "Connected" if result.get("state") == "ok" else ERRORS.get(result.get("error", ""), ERRORS.failed)
			_testing = ""
			redraw = true
	if redraw: menu.refresh()
