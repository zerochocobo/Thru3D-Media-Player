extends RefCounted
const UiTheme := preload("res://scripts/ui_theme.gd")
## Account forms and web login share the existing VR library ray menu.
const I18n := preload("res://scripts/i18n.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const Focus := preload("res://scripts/web_browser_focus.gd")
const PointerFilter := preload("res://scripts/web_pointer_filter.gd")
# Keep the private picker in sync with PlayerHidden's anonymous playback formats.
const PRIVATE_VIDEO := ["iso", "mkv", "mp4", "m4v", "m2ts", "mov", "ts", "avi", "webm", "wmv", "mpg", "mpeg", "flv", "vob", "mk3d", "insv", "lrv", "osv"]
const BASE := 2000
const REVEAL := BASE + 32
## The media-server address is three parts (user, 2026-12-17): this http/https switch, domain or IP, port.
const SCHEME_HTTP := BASE + 33
const SCHEME_HTTPS := BASE + 34
var revealed := false
const FIELD := 2100
const KEY := 2200
const CAPTCHA := 2300
const WEB := 2400
const WEB_SCROLL := 2401
const QUARK_SPEED_NOTICE := "Quark may limit non-SVIP speeds in third-party players, causing buffering. We recommend SVIP."
# Public add and page-size menus. BitQiu and Mobile 139 stay out until headset sign-in works.
const CLOUD_PROVIDERS := [
	"115_open", "baidu", "aliyun_open",
	"quark_open", "123_open", "onedrive",
	"thunder", "guangya", "pikpak",
	"webdav",
]
var menu: Node
var view := ""
var kind := ""
var provider := ""
var session := 0
var data := {}
var items: Array = []
var fields: Array[String] = []
var field := ""
var shift := false
var symbols := false
## The form's fields take the system keyboard once its button was pressed (as the SMB editor).
var system_keyboard := false
## The open field's text as the session last received it.
var _field_sent := ""
var selected: Array[int] = []
var prompt: Texture2D
var choices: Texture2D
var web_texture: ImageTexture
var web_node: MeshInstance3D
var web_hand := ""
var web_recall_pending := false
var web_drag_scroll := false
var web_point := Vector2.ZERO
var web_time := 0.0
var poll_time := 0.0
var revision := -1
## The last media-server sign-in attempt already written to the diagnostic log.
var _connect_recorded := 0
var challenge_revision := -1
var paused := false
var license_lines: Array[String] = []
var title := ""
var web_focus := Focus.FULL
var web_selecting := false
var web_selection := Rect2()
var web_selection_start := Vector2.ZERO
var web_surface: Node3D
var web_filters := {}
var web_outline: Array[MeshInstance3D] = []
var _web_navigation := ""
var _web_surface_status := ""

func _init(owner: Node) -> void: menu = owner
func active() -> bool: return not view.is_empty()
func supported() -> bool: return Methods.supports(menu.platform, "account_open")

func close() -> void:
	revealed = false
	_field_sent = ""
	_end_field_input()
	if session > 0:
		var attempt: Dictionary = data.get("connect", {})
		if str(attempt.get("outcome", "")) == "running": _record_connect(attempt, "closed_while_connecting")
		preload("res://scripts/diagnostic_log.gd").record("account_session_closed", {"provider": provider, "view": view,
			"paused": paused, "busy": bool(data.get("busy", false)),
			"source": get_stack().slice(0, 5).map(func(frame): return str(frame.get("function", "")))})
	if active(): menu.scroll = 0.0
	if view.begins_with("hidden"):
		menu.rows.clear(); title = ""; _clear_private_labels()
	web_cancel()
	if session > 0 and menu.platform: menu.platform.account_cancel(session)
	session = 0; view = ""; data = {}; items = []; fields.clear(); field = ""
	shift = false; symbols = false
	prompt = null; choices = null; web_texture = null; web_node = null; selected.clear()
	license_lines.clear(); revision = -1; challenge_revision = -1; paused = false; _defaults = {}
	web_focus = Focus.FULL; web_selecting = false; web_selection = Rect2(); web_filters.clear(); _web_navigation = ""
	_web_surface_status = ""; web_recall_pending = false

func _clear_private_labels() -> void:
	menu._title_cache.clear()
	menu._hide_tooltip()

func open(source: String, manage: bool = false) -> void:
	close()
	kind = source
	menu.server_browser.cancel(); menu._cancel_cloud()
	if not supported():
		menu.status = "Account settings unavailable"; menu.refresh(); return
	view = "accounts" if manage else "choose"
	title = "Cloud accounts" if source == "cloud" else "Media servers"
	if manage: load_accounts()
	menu.status = ""; menu._reset_navigation(); menu.refresh()

func load_accounts() -> void:
	var parsed: Variant = JSON.parse_string(menu.platform.account_list(kind))
	items = parsed if parsed is Array else []
	if not parsed is Array: menu.status = "Account settings unavailable"

func start(type: String, selected_provider: String = "", id: String = "", defaults: Dictionary = {}) -> void:
	shift = false; symbols = false; system_keyboard = false
	menu.system_text_input.cancel()
	if session > 0: menu.platform.account_cancel(session)
	web_cancel(); web_texture = null; prompt = null; choices = null; selected.clear()
	provider = selected_provider
	if type == "server" and provider == "fnos" and not defaults.has("name"):
		defaults = defaults.merged({"name": provider_name(provider)})
	session = menu.platform.account_open(type, provider, id, JSON.stringify(defaults))
	view = "discover" if type == "discover" else ("dav" if type == "dav" else "form")
	if type == "server": fields.assign(["name", "host", "port", "username", "password"])
	elif type == "cloud" and provider == "webdav": fields.assign(["name", "base", "username", "password"])
	else: fields.assign(["name", "username", "password"])
	if type == "server" and provider == "stash": fields.erase("username")
	if type == "server" and provider == "plex": fields.assign(["name", "host", "port"])
	if type == "server" and provider in ["emby", "jellyfin", "fnos"]: fields.insert(1, "client")
	if type == "cloud" and provider not in ["115", "webdav", "thunder"]: fields.assign(["name"])
	revealed = fields.has("password") and menu.show_typed_passwords()
	_field_sent = ""
	field = "host" if type == "server" else ("base" if provider == "webdav" else "username")
	if not field in fields: field = "name"
	_defaults = {}
	data = {}; revision = -1; challenge_revision = -1; title = "WebDAV" if type == "dav" else ("Search local network" if type == "discover" else provider_name(provider))
	if provider == "115_client" and session > 0 and not id.is_empty() and defaults.has("hidden_path"):
		menu.platform.account_action(session, "hidden_key", JSON.stringify({"path": defaults.hidden_path}))
	menu.scroll = 0.0; poll(); menu.refresh()
	_begin_field_input()
	if not _field_context().is_empty(): menu.refresh()

func sign_in_psn() -> void:
	close()
	menu.system_text_input.cancel()
	kind = "ps5"
	provider = "psn"
	session = menu.platform.account_open(kind, provider, "", "{}")
	view = "web"
	poll()
	menu.refresh()

func provider_name(value: String) -> String:
	if value == "psn": return "PlayStation Network"
	return I18n.t(menu.Icons.Providers.display_name_key(value))

func poll() -> void:
	if session <= 0 or not menu.platform: return
	var parsed: Variant = JSON.parse_string(menu.platform.account_snapshot(session))
	if not parsed is Dictionary or parsed.is_empty():
		if view.begins_with("hidden"):
			close(); menu._load_section(); menu.refresh()
		return
	var previous_wait := int(data.get("sms_wait", 0))
	var previous_pairing_expired := bool(data.get("pairing_expired", false))
	data = parsed
	var attempt: Dictionary = data.get("connect", {})
	if not attempt.is_empty() and str(attempt.get("outcome", "")) != "running": _record_connect(attempt)
	var state := str(data.get("state", "form"))
	if kind == "ps5" and state == "done":
		var id := str(data.get("result", {}).get("ps5_id", ""))
		close()
		if menu.pc_setup and menu.pc_setup.ps5 and menu.pc_setup.state == "manual" and id.length() == 12:
			menu.pc_setup.ps_fields[1] = id
			menu.pc_setup.ps_focus = 2
		menu.refresh()
		return
	if state == "hidden_closed":
		close(); menu._load_section(); menu.refresh(); return
	if state == "hidden_play":
		var video: Dictionary = data.get("result", {})
		var uri := str(video.get("uri", ""))
		var anonymous := uri.begins_with("cloud://hidden115-")
		var video_title := I18n.t("Private video") if anonymous else str(video.get("title", ""))
		var root := "" if menu._cloud_stack.is_empty() else str(menu._cloud_stack[0].get("id", ""))
		close()
		if anonymous or (not root.is_empty() and uri.begins_with("cloud:/" + root + "/") and not video_title.is_empty()):
			# Native selection has checked the file and all enclosing folders.
			# Keep only the public video URI, never the unlocked list.
			menu.collections.selected_entry = {} if anonymous else {"uri":uri, "title":video_title, "kind":"video"}
			menu.collections.selected_location = {} if anonymous else preload("res://scripts/media_location.gd").infer(uri)
			menu.remember_playback_context("" if anonymous else uri)
			menu.dismiss()
			menu.chosen.emit(uri, video_title)
		else: menu.refresh()
		return
	if state in ["hidden_key", "hidden115", "hidden_lock"]:
		if view == "hidden115" and view != state: _clear_private_labels()
		if view != state: menu.scroll = 0.0
		view = state
		title = I18n.t("115 hidden mode")
		field = "password"
		items = data.get("result", {}).get("items", [])
	if state == "done":
		var source := kind
		close()
		if source == "cloud": menu.cloud_accounts.changed()
		else: menu.server_browser.load_servers(); menu.refresh()
		return
	if state in ["captcha", "sms", "web", "dav", "discover", "plex_link", "plex_servers"]: view = state
	if state == "captcha" and int(data.get("challenge_revision", 0)) != challenge_revision:
		prompt = decode(str(data.get("prompt", ""))); choices = decode(str(data.get("choices", ""))); selected.clear()
		challenge_revision = int(data.get("challenge_revision", 0))
	if view == "sms": fields.assign(["sms"]); field = "sms"
	if view != "form" or data.get("busy", false): _end_field_input()
	if view == "discover": items = data.get("result", {}).get("servers", [])
	if view == "plex_servers": items = data.get("result", {}).get("servers", [])
	var changed := int(data.get("revision", 0)) != revision or previous_wait != int(data.get("sms_wait", 0)) or previous_pairing_expired != bool(data.get("pairing_expired", false))
	if view == "web": changed = changed or str(data.get("web", {})) != _web_status
	if web_gecko():
		var context := str([data.web.get("surface_id", ""), data.web.get("navigation", 0), data.web.get("desktop", false)])
		if context != _web_navigation:
			web_cancel(); web_focus = Focus.FULL; web_selecting = false; web_filters.clear(); _web_navigation = context
	_web_status = str(data.get("web", {}))
	revision = int(data.get("revision", 0))
	if changed: menu.refresh()

var _web_status := ""
func tick(delta: float) -> void:
	if not active() or paused: return
	if web_gecko():
		var next_status := str(web_surface.status) if is_instance_valid(web_surface) else ""
		if next_status != _web_surface_status:
			_web_surface_status = next_status; menu.refresh()
	poll_time += delta; web_time += delta
	if poll_time >= 0.2: poll_time = 0.0; poll()
	if view == "web" and not web_gecko() and web_time >= 0.2 and menu.visible:
		web_time = 0.0
		var bytes: PackedByteArray = menu.platform.account_web_frame(session)
		if not bytes.is_empty():
			var image := Image.new()
			if image.load_jpg_from_buffer(bytes) == OK:
				if web_texture == null: web_texture = ImageTexture.create_from_image(image)
				elif web_texture.get_size() != Vector2(image.get_size()): web_texture.set_image(image)
				else: web_texture.update(image)
				if is_instance_valid(web_node): web_node.material_override.albedo_texture = web_texture
				menu.composition_changed.emit()

## The plugin reports the address only by its shape (scheme, port, path prefix, kind of host); see MediaServerConnectTrace.kt.
func _record_connect(attempt: Dictionary, outcome: String = "") -> void:
	var serial := int(attempt.get("serial", 0))
	if serial <= 0 or serial == _connect_recorded: return
	_connect_recorded = serial
	var details := attempt.duplicate(true)
	if not outcome.is_empty(): details.outcome = outcome
	preload("res://scripts/diagnostic_log.gd").record("media_server_connect", details)

func lifecycle(state: String) -> void:
	if state == "pause" and view == "hidden_key":
		close(); menu._load_section(); menu.refresh()
		return
	if state == "pause": revealed = false
	paused = state == "pause"
	if view == "web" and state in ["pause", "resume"]: web_recall_pending = true
	if paused: _end_field_input(); web_cancel()
	else: poll()
	if session > 0 and view == "web": preload("res://scripts/diagnostic_log.gd").record("account_session_lifecycle", {"provider": provider, "event": state, "view": view})

func decode(value: String) -> Texture2D:
	if value.length() > 1500000: return null
	var bytes := Marshalls.base64_to_raw(value)
	var image := Image.new()
	var error := image.load_png_from_buffer(bytes)
	if error != OK: error = image.load_jpg_from_buffer(bytes)
	if error != OK or image.get_width() > 2048 or image.get_height() > 2048: return null
	return ImageTexture.create_from_image(image)

func command(action: String, extra: Dictionary = {}) -> void:
	revealed = false
	_end_field_input(true)
	_field_sent = ""
	if session > 0: menu.platform.account_action(session, action, JSON.stringify(extra)); poll()
	if view in ["form", "sms"]: menu.refresh()

func _input_draft(key: String) -> String:
	if key not in ["password", "sms"]: return str(data.get("fields", {}).get(key, ""))
	if int(data.get(key + "_length", 0)) == 0: return ""
	if Methods.supports(menu.platform, "account_input_draft"):
		return str(menu.platform.account_input_draft(session, key))
	return ""

func _field_context() -> String:
	var tag := "account_" + field
	return tag if view == "form" and (system_keyboard or menu.SystemTextInput.uses_custom(tag)) else ""

## commit: a composition the system keyboard still holds belongs to the field before it is left or sent.
func _end_field_input(commit: bool = false) -> void:
	var text_input: RefCounted = menu.system_text_input
	if not text_input.context.begins_with("account_"): return
	if commit and session > 0 and view == "form":
		var key: String = text_input.context.trim_prefix("account_")
		var value: String = text_input.finish(text_input.context, _field_sent)
		if value != _field_sent: menu.platform.account_input(session, key, "replace", value); poll()
		_field_sent = ""
		return
	text_input.cancel()
	_field_sent = ""

func _begin_field_input() -> void:
	_end_field_input()
	var tag := _field_context()
	if tag.is_empty() or session <= 0 or paused or data.get("busy", false): return
	var id := session
	var key := field
	var valid := func(): return menu.visible and session == id and field == key and view == "form" and not paused and not data.get("busy", false)
	_field_sent = _input_draft(key)
	menu.system_text_input.begin(tag, _field_sent, 80 if key == "name" else (2048 if key == "password" else (5 if key == "port" else (40 if key == "client" else 256))),
		func(value):
			if valid.call(): _field_sent = value; menu.platform.account_input(id, key, "replace", value); poll(),
		func(_value): menu.refresh(), Callable(), valid, system_keyboard, key == "password")
	if key != "password": menu.system_text_input.editor.select_all()

func _use_system_keyboard() -> void:
	if view != "form" or session <= 0 or paused or data.get("busy", false): return
	system_keyboard = true
	# Reuse an active editor so its draft, caret and selection survive the switch.
	if not menu.system_text_input.active(_field_context()) or not menu.system_text_input.use_system_keyboard():
		_begin_field_input()
	menu.refresh()

func rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if view == "choose":
		if kind == "cloud":
			for p in CLOUD_PROVIDERS:
				var row := {"title": provider_name(p), "icon": menu.Icons.provider(p), "account_provider": p}
				if p == "thunder": row.tip = "Beta. Unofficial integration; may be unstable."
				elif p == "pikpak": row.tip = "Beta. Free accounts can play about 5 GB per day in other apps."
				elif p == "quark_open": row.tip = QUARK_SPEED_NOTICE
				result.append(row)
		else:
			result.append({"title": I18n.t("Search local network"), "icon": "refresh", "account_discover": true})
			for p in ["emby", "jellyfin", "plex", "stash", "xbvr", "fnos", "komga"]: result.append({"title": provider_name(p), "icon": menu.Icons.provider(p, "server"), "account_provider": p})
	elif view == "hidden115":
		var info: Dictionary = data.get("result", {})
		if int(info.get("offset", 0)) > 0: result.append({"title": I18n.t("Previous 48 items"), "icon": "up", "hidden_action": "hidden_prev"})
		for item in items:
			if not item.folder and str(item.name).get_extension().to_lower() not in PRIVATE_VIDEO: continue
			result.append({"title": str(item.name), "icon": "folder" if item.folder else "play", "hidden_action": "hidden_pick",
				"hidden_id": str(item.id), "hidden_item": bool(item.get("hidden", false))})
		if int(info.get("offset", 0)) + items.size() < int(info.get("total", 0)):
			result.append({"title": I18n.t("Next 48 items"), "icon": "next", "hidden_action": "hidden_next"})
	elif view == "accounts":
		for item in items:
			var source := str(item.provider)
			var row := {"title": str(item.name), "detail": provider_name(source), "icon": menu.Icons.provider(source, "server" if kind == "server" else "cloud"), "account_edit": item}
			if kind == "cloud": menu.cloud_accounts.describe_login(row, source)
			result.append(row)
	elif view == "discover":
		for item in items: result.append({"title": str(item.name) if not str(item.name).is_empty() else I18n.t("Server"), "detail": str(item.base), "icon": menu.Icons.provider(str(item.get("provider", "")), "server"), "account_found": item})
	elif view == "plex_servers":
		for item in items: result.append({"title": str(item.name), "icon": menu.Icons.provider("plex", "server"), "plex_server": str(item.id)})
	elif view == "license":
		for i in range(0, license_lines.size(), 2):
			result.append({"title": license_lines[i], "detail": license_lines[i + 1] if i + 1 < license_lines.size() else "", "icon": "info", "about_info": true})
	return result

func choose(row: Dictionary) -> bool:
	if not active(): return false
	if row.has("hidden_action") and view == "hidden115":
		if not data.get("busy", false):
			menu.scroll = 0.0
			command(str(row.hidden_action), {"id": str(row.get("hidden_id", ""))})
		return true
	if row.has("account_provider"): start(kind, str(row.account_provider), "", _defaults)
	elif row.has("plex_server"): command("plex_select", {"server_id": str(row.plex_server)})
	elif row.has("account_edit"): start(kind, str(row.account_edit.provider), str(row.account_edit.id))
	elif row.has("account_dav"): start("dav")
	elif row.has("account_discover"): start("discover")
	elif row.has("account_found"):
		var found: Dictionary = row.account_found
		if str(found.provider).is_empty():
			_defaults = found; view = "choose"; menu.refresh()
		else: start("server", str(found.provider), "", found)
	return true

var _defaults := {}
func action(target: int) -> bool:
	if not active() or target < BASE: return false
	if paused: return true
	if view in ["hidden115", "hidden_lock"] and target in [BASE, menu.CloudAccountActions.HIDDEN_MODE]:
		if data.get("busy", false): return true
		if target == BASE and view == "hidden115":
			if data.get("result", {}).get("parent", false):
				menu.scroll = 0.0
				command("hidden_parent")
			else:
				# Leaving the drive does not toggle the user's hidden-mode switch.
				close(); menu._cloud_stack.clear(); menu._cloud_entries.clear()
				menu._load_section(); menu.refresh()
		else:
			command("hidden_close")
		return true
	if view == "hidden_key" and target != BASE:
		if data.get("busy", false): return true
		if target >= BASE + 40 and target <= BASE + 49: input("append", str(target - BASE - 40))
		elif target == BASE + 50: input("backspace", "")
		elif target == BASE + 51 and int(data.get("password_length", 0)) == 6: command("hidden_unlock")
		return true
	if target == REVEAL:
		if view == "form" and fields.has("password") and not data.get("busy", false):
			revealed = not revealed
			menu.refresh()
		return true
	if target == BASE:
		var psn := kind == "ps5"
		close()
		if not psn: menu._load_section()
		menu.refresh()
		return true
	if target >= FIELD and target < FIELD + fields.size():
		if data.get("busy", false): return true
		_end_field_input(true); field = fields[target - FIELD]; _begin_field_input(); menu.refresh(); return true
	if target >= CAPTCHA and target < CAPTCHA + 10:
		if not data.get("busy", false) and selected.size() < 4: selected.append(target - CAPTCHA); menu.refresh()
		return true
	if target >= KEY and target < KEY + 40:
		if not _field_context().is_empty(): return true
		if data.get("busy", false): return true
		var layer: Array = menu.SYMBOLS if symbols else menu.KEYS
		var value: String = layer[(target - KEY) / 10][(target - KEY) % 10]
		var uppercase := shift
		shift = false # poll() can redraw synchronously; publish the next state first.
		input("append", value.to_upper() if uppercase else value)
		if uppercase: menu.refresh() # Web input need not change the account snapshot.
		return true
	match target - BASE:
		1: shift = not shift; menu.refresh()
		2: symbols = not symbols; menu.refresh()
		3: input("append", " ")
		4: input("backspace", "")
		5: input("paste", "")
		6: command("save_server" if kind == "server" else ("save_webdav" if provider == "webdav" else "password"))
		7: command("web")
		8: command("rename")
		9: command("send_sms")
		10: command("verify_sms")
		11: selected.clear(); menu.refresh()
		12:
			var code := ""
			for i in selected: code += str(i)
			command("answer", {"code": code})
		13: choices = null; prompt = null; selected.clear(); command("captcha")
		14: command("dav_enable", {"enabled": not data.get("result", {}).get("enabled", false)})
		15: command("dav_reset")
		16: command("dav_show")
		17: web_action("back")
		18: web_action("reload")
		19: web_action("enter")
		20: web_action("keyboard_close")
		21: web_action("finish")
		22:
			_end_field_input()
			if session > 0: menu.platform.account_cancel(session); session = 0
			view = "choose"; menu.scroll = 0.0; menu.refresh()
		23: web_action("zoom_in")
		24: web_action("zoom_out")
		25: web_action("scroll", Vector2(0, -1))
		26: web_action("scroll", Vector2(0, 1))
		27: command("plex_authorize")
		28: command("plex_confirm")
		29:
			if not web_hand.is_empty(): return true
			if web_selecting: web_selecting = false
			elif web_focus != Focus.FULL: web_focus = Focus.FULL
			else: web_selecting = true; web_selection = Rect2()
			web_filters.clear(); menu.refresh()
		30:
			if data.get("web", {}).get("desktop_only", false) or provider in ["guangya", "pikpak"]: return true
			if not web_hand.is_empty(): return true
			web_selecting = false; web_focus = Focus.FULL; web_filters.clear()
			web_action("mobile" if data.get("web", {}).get("desktop", false) else "desktop")
		31: _use_system_keyboard()
		35, 36:
			var to_client := target == BASE + 35
			if provider == ("115_open" if to_client else "115_client") and not _editing_id() and not data.get("busy", false):
				_end_field_input(true)
				var name := str(data.get("fields", {}).get("name", ""))
				var custom := {} if name in ["115", "115 Client", ""] else {"name": name}
				start("cloud", "115_client" if to_client else "115_open", "", custom)
		37:
			if provider == "115_client": command("web_sms")
		33, 34:
			if view == "form" and kind == "server" and not data.get("busy", false):
				command("scheme", {"https": target == SCHEME_HTTPS})
	return true

func input(action_name: String, text: String) -> void:
	if data.get("busy", false): return
	if not _field_context().is_empty():
		# The native clipboard can replace a field; revoke its old editor first.
		if action_name != "paste": return
		_end_field_input()
	if view == "web": web_action("text" if action_name == "append" else action_name, Vector2.ZERO, text)
	else: menu.platform.account_input(session, field, action_name, text); poll()

func _draw_server_choices() -> void:
	menu._list = Node3D.new(); menu.add_child(menu._list); menu._decorations.append(menu._list); menu._bar_thumb = null
	for i in range(1, menu.rows.size()):
		var k := i - 1; var row: Dictionary = menu.rows[i]
		menu._button(menu.ROW_BASE + i, str(row.title), Vector2(-0.17 + (k % 2) * 0.65, 0.265 - (k / 2) * 0.157), Vector2(0.60, 0.144), true, "", false, menu._list)
		var card: MeshInstance3D = menu._buttons.back().node
		card.get_child(0).position.y = -0.048
		menu._icon(str(row.icon), Vector3(0, 0.028, 0.004), 0.078, UiTheme.color("provider_ink"), card)
	if not menu.rows.is_empty():
		menu._button(menu.ROW_BASE, str(menu.rows[0].title), Vector2(0.155, -0.36), Vector2(1.25, 0.095), true, "", false, menu._list)

## Cloud providers as a 3-column icon grid, so the whole list fits on one page.
func _draw_cloud_choices() -> void:
	menu._list = Node3D.new(); menu.add_child(menu._list); menu._decorations.append(menu._list); menu._bar_thumb = null
	var card_size := Vector2(0.40, 0.19)
	for i in menu.rows.size():
		var row: Dictionary = menu.rows[i]
		var title := str(row.title)
		menu._button(menu.ROW_BASE + i, title, Vector2(-0.275 + (i % 3) * 0.43, 0.24 - (i / 3) * 0.22), card_size, true, "", false, menu._list)
		var card: MeshInstance3D = menu._buttons.back().node
		var label: Label3D = card.get_child(0)
		label.position.y = -0.058
		var size: int = menu.TEXT_BODY
		while size > menu.TEXT_AUX - 2 and menu.text_width(title, size) > card_size.x - 0.03: size -= 1
		menu.set_label_size(label, size)
		if menu.text_width(title, size) > card_size.x - 0.03:
			label.text = menu._fit_title(title, "", card_size.x - 0.03, size)
		menu._icon(str(row.icon), Vector3(0, 0.025, 0.004), 0.085, UiTheme.color("provider_ink"), card)
		if row.has("tip"): menu._tips[menu.ROW_BASE + i] = I18n.t(str(row.tip))

func draw_compact_hidden() -> void:
	var enabled := not bool(data.get("busy", false))
	menu._button(menu.CLOSE, "", Vector2(0.51, 0.36), Vector2(0.075, 0.065), true, "close")
	menu._button(menu.EXPAND_LIBRARY, "", Vector2(0.49, -0.365), Vector2(0.085, 0.065), true, "expand")
	var error := str(data.get("error", ""))
	if view == "hidden_lock":
		menu._button(menu.CloudAccountActions.HIDDEN_MODE, I18n.t("Retry"), Vector2.ZERO, Vector2(0.45, 0.085), enabled)
	else:
		menu._button(BASE, "", Vector2(-0.51, 0.36), Vector2(0.075, 0.065), enabled, "up")
		menu.cloud_accounts.draw_hidden_switch(Vector2(0.28, 0.36), false, enabled)
		menu._draw_rows()
	var heading := str(data.get("result", {}).get("folder_name", ""))
	if heading.is_empty(): heading = "115"
	if not error.is_empty(): heading = I18n.t(error)
	var label: Label3D = menu._label(menu._fit_title(heading, "", 0.55, 19), Vector3(-0.445, 0.36, 0.004), 19)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT

func draw() -> void:
	if view == "web":
		draw_web(); return
	var compact := not _field_context().is_empty()
	var header := 0.62 if compact else 0.46
	var actions := 0.10 if compact else -0.51
	var login_y := 0.10 if compact else 0.012
	if compact: menu._set_backdrop(Vector2(1.46, 0.68), Vector2(0.13, 0.38))
	var enabled := not bool(data.get("busy", false))
	if view != "hidden_lock":
		menu._button(BASE, "", Vector2(menu._back_x(), header), Vector2(0.09, 0.07), view != "hidden115" or enabled, "up")
		menu._style_action(menu._buttons.back())
	if view == "hidden115":
		var current := str(data.get("result", {}).get("folder_name", ""))
		if current.is_empty(): current = "115"
		if enabled and str(data.get("error", "")).is_empty():
			var heading: Label3D = menu._label(menu._fit_title(current, "", 0.59, 21), Vector3(menu._back_x() + 0.08, header, 0.004), 21)
			heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if menu._modern_finish(): heading.font = menu.ui_bold_font()
		menu.draw_view_modes()
		menu.cloud_accounts.draw_hidden_switch(Vector2(0.471, 0.445), false, enabled)
	else: menu._form_title(I18n.t(title), header)
	if view == "hidden_lock":
		if enabled: menu._button(menu.CloudAccountActions.HIDDEN_MODE, I18n.t("Retry"), Vector2(0.15, 0.1), Vector2(0.50, 0.09), true, "", true)
	elif view == "hidden_key":
		var length := int(data.get("password_length", 0))
		menu._label(I18n.t("115 security key"), Vector3(0.15, 0.28, 0.006), 21)
		menu._label("● ".repeat(length) + "○ ".repeat(6 - length), Vector3(0.15, 0.19, 0.006), 25)
		for i in 9:
			menu._button(BASE + 41 + i, str(i + 1), Vector2(0.15 + (i % 3 - 1) * 0.18, 0.075 - (i / 3) * 0.11), Vector2(0.16, 0.093), enabled and length < 6)
		menu._button(BASE + 40, "0", Vector2(0.15, -0.255), Vector2(0.16, 0.093), enabled and length < 6)
		menu._button(BASE + 50, "⌫", Vector2(0.33, -0.255), Vector2(0.16, 0.093), enabled and length > 0)
		menu._button(BASE + 51, I18n.t("View hidden files"), Vector2(0.15, -0.40), Vector2(0.60, 0.09), enabled and length == 6, "", true)
	elif view in ["choose", "accounts", "discover", "license", "plex_servers", "hidden115"]:
		if view == "choose" and kind == "server": _draw_server_choices()
		elif view == "choose": _draw_cloud_choices()
		else: menu._draw_rows()
		if view == "accounts": menu._button(BASE + 22, "", menu._title_action(0.8), Vector2(0.09, 0.07), true, "plus")
		if view == "discover": menu._button(BASE + 22, I18n.t("Add manually"), Vector2(0.15, -0.51), Vector2(0.38, 0.07))
	elif view == "form" or view == "sms":
		draw_fields(enabled); draw_keyboard(enabled)
		if view == "sms":
			var wait := int(data.get("sms_wait", 0))
			menu._button(BASE + 9, str(wait) + "s" if wait > 0 else I18n.t("Send SMS code"), Vector2(-0.14, 0.15), Vector2(0.42, 0.07), enabled and wait == 0)
			menu._button(BASE + 10, I18n.t("Verify and sign in"), Vector2(0.4, 0.15), Vector2(0.48, 0.07), enabled and bool(data.get("sms_sent", false)))
		else:
			# QIYU shows no system IME in VR (system_text_input.gd); the in-app keyboard carries its own switch.
			if not compact and not menu.SystemTextInput.system_keyboard_hidden():
				menu._button(BASE + 31, I18n.t("System input method"), Vector2(-0.25, actions), Vector2(0.57, 0.07), enabled)
			if kind == "server" and provider == "plex":
				menu._button(BASE + 27, I18n.t("Authorize"), Vector2(-0.10 if compact and _editing_id() else 0.17, login_y), Vector2(0.7, 0.077), enabled, "", true)
				if _editing_id(): menu._button(BASE + 6, I18n.t("Test and save"), Vector2(0.55 if compact else 0.3, actions), Vector2(0.4, 0.07), enabled)
			elif kind == "server" or provider == "webdav": menu._button(BASE + 6, I18n.t("Test and save"), Vector2(0.3, actions), Vector2(0.4, 0.07), enabled, "", true)
			else:
				if provider == "quark_open":
					var speed_note: Label3D = menu._label(I18n.t(QUARK_SPEED_NOTICE), Vector3(0.17, 0.29 if compact else 0.155, 0.004), menu.TEXT_BODY)
					speed_note.modulate = UiTheme.color("warning")
					speed_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					speed_note.width = 1.14 / speed_note.pixel_size
				if provider == "115_open" and not _editing_id():
					menu._button(BASE + 7, I18n.t("Authorize (recommended)"), Vector2(-0.12, login_y + 0.135), Vector2(0.54, 0.13), enabled, "", true)
					menu._button(BASE + 35, I18n.t("Client login"), Vector2(0.46, login_y + 0.135), Vector2(0.54, 0.13), enabled)
					var client: MeshInstance3D = menu._buttons.back().node
					client.get_child(0).position.y = 0.023
					var hint: Label3D = menu._label(I18n.t("Supports hidden mode"), Vector3(0, -0.024, 0.004), 16, client)
					hint.modulate = menu.ACCENT if enabled else menu.MUTED
				elif provider == "115_client":
					menu._button(BASE + 37, I18n.t("SMS login"), Vector2(-0.12, login_y + 0.185), Vector2(0.53, 0.077), enabled, "", true)
					menu._button(BASE + 7, I18n.t("Sign in on website"), Vector2(0.46, login_y + 0.185), Vector2(0.53, 0.077), enabled)
					if not _editing_id(): menu._button(BASE + 36, I18n.t("Use authorization instead"), Vector2(0.17, login_y + 0.074), Vector2(0.81, 0.077), enabled)
				elif provider == "thunder":
					var note: Label3D = menu._label(I18n.t("Your username and password are used only for this sign-in and are not saved."), Vector3(0.17, 0.22 if compact else 0.069, 0.004), 16)
					note.modulate = menu.MUTED
					menu._button(BASE + 6, I18n.t("Sign in"), Vector2(0.17, login_y), Vector2(0.7, 0.077), enabled and not str(data.get("fields", {}).get("username", "")).is_empty() and int(data.get("password_length", 0)) > 0, "", true)
				elif provider == "115":
					menu._button(BASE + 7, I18n.t("Sign in on website"), Vector2(-0.15, login_y), Vector2(0.54, 0.077), enabled)
					menu._button(BASE + 6, I18n.t("Sign in"), Vector2(0.46, login_y), Vector2(0.54, 0.077), enabled and not str(data.get("fields", {}).get("username", "")).is_empty() and int(data.get("password_length", 0)) > 0, "", true)
				else: menu._button(BASE + 7, I18n.t("Authorize" if provider in ["115_open", "baidu", "aliyun_open", "quark_open", "123_open", "onedrive", "guangya", "pikpak"] else "Sign in on website"), Vector2(0.17, login_y), Vector2(0.7, 0.077), enabled, "", true)
				if _editing_id():
					menu._button(BASE + 8, "", Vector2(0.73, header if compact else -0.51), Vector2(0.1, 0.07), enabled and not str(data.get("fields", {}).get("name", "")).strip_edges().is_empty(), "check")
					menu._tips[BASE + 8] = I18n.t("Save name")
	elif view == "plex_link":
		menu._label("plex.tv/link", Vector3(0.15, 0.22, 0.008), 30)
		menu._label(str(data.get("result", {}).get("code", "")), Vector3(0.15, 0.05, 0.008), 56)
		menu._label(I18n.t("Pair on phone or computer"), Vector3(0.15, -0.065, 0.008), 17)
		menu._button(BASE + 28, I18n.t("Confirm pairing" if enabled else "Checking…"), Vector2(0.15, -0.21), Vector2(0.72, 0.09), enabled and data.get("result", {}).has("code") and not bool(data.get("pairing_expired", false)) and str(data.get("error", "")) != "Pairing code expired", "", true)
		menu._button(BASE + 27, "", Vector2(0.15, -0.34), Vector2(0.12, 0.08), enabled, "refresh")
	elif view == "captcha": draw_captcha(enabled)
	elif view == "dav":
		var result: Dictionary = data.get("result", {})
		var on: bool = result.get("enabled", false)
		menu._button(BASE + 14, I18n.t("Turn off" if on else "Turn on"), Vector2(0.1, 0.29), Vector2(0.43, 0.09), enabled)
		var y := 0.15
		for address in result.get("addresses", []): menu._label(str(address), Vector3(0.1, y, 0.004), 20); y -= 0.06
		if on:
			menu._label(I18n.t("Username: quest"), Vector3(0.1, y - 0.06, 0.004), 21)
			menu._label(str(result.get("password", "••••••••••••")), Vector3(0.1, y - 0.13, 0.004), 20)
			menu._button(BASE + 16, I18n.t("Show password"), Vector2(-0.15, -0.3), Vector2(0.4, 0.08), enabled)
			menu._button(BASE + 15, I18n.t("Reset password"), Vector2(0.4, -0.3), Vector2(0.4, 0.08), enabled)
	elif view == "web": draw_web()
	var error := str(data.get("error", ""))
	var error_code := str(data.get("error_code", ""))
	var server_said := str(data.get("error_detail", ""))
	if error.begins_with("Sign-in declined ("):
		error = I18n.t("Sign-in declined (%s).").replace("%s", error.trim_prefix("Sign-in declined (").trim_suffix(")."))
	elif not server_said.is_empty(): error = I18n.t("Server refused access: %s").replace("%s", server_said)
	else: error = I18n.t(error)
	if bool(data.get("busy", false)) and view != "plex_link": error = I18n.t("Connecting…")
	if not error.is_empty():
		var label: Label3D = menu._label(error + (" (" + error_code + ")" if not error_code.is_empty() else ""),
			Vector3(-0.13 if view == "hidden115" else 0.15, 0.56 if compact else (0.46 if view == "hidden115" else 0.375), 0.006), 17)
		if not error_code.is_empty(): label.modulate = UiTheme.color("danger")
		if not server_said.is_empty() and not bool(data.get("busy", false)):
			# The server's own sentence can be long: two lines over the form's width.
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			label.width = 1.2 / label.pixel_size

func _editing_id() -> bool: return bool(data.get("editing_account", false))
func draw_fields(enabled: bool) -> void:
	var names := {"name": "Name", "base": "Server address", "host": "Domain or IP", "port": "Port", "client": "Client name", "username": "Username", "password": "Password", "sms": "SMS code"}
	if provider == "115": names.username = "115 account / phone number"
	if provider == "komga": names.username = "Email (optional for API key)"; names.password = "Password or API key"
	if provider == "stash": names.password = "API Key"
	if provider == "plex": names.host = "Domain or IP (optional)"
	var row := 0
	for i in fields.size():
		var key: String = fields[i]
		var secret := key == "password"
		var editing := enabled and key == field
		var value := ""
		if secret and not revealed: value = "•".repeat(int(data.get("password_length", 0)))
		else: value = _input_draft(key)
		if not editing and secret and value.is_empty() and data.get("has_password", false): value = I18n.t("Keep saved login")
		if key == "port" or key == "client": row -= 1 # beside the host / the name, on its row
		var y := (0.48 if not _field_context().is_empty() else 0.30) - row * 0.087
		row += 1
		if secret: menu.password_button(REVEAL, Vector2(0.722, y), 0.077, revealed, enabled)
		var width := 1.09 if secret else 1.2
		var start := -0.43
		if key == "host":
			_draw_scheme(y, enabled)
			start = -0.13; width = 0.66
		elif key == "port":
			start = 0.55; width = 0.22
		elif key == "name" and fields.has("client"):
			width = 0.64
		elif key == "client":
			start = 0.23; width = 0.54
		menu._button(FIELD + i, "", Vector2(start + width * 0.5, y), Vector2(width, 0.077), enabled, "", key == field)
		if key == "client": menu._tips[FIELD + i] = I18n.t("Blank is Thru3D. Change it only if the server admits only certain clients; using another app's name may break the server owner's rules and get the account banned.")
		var node: MeshInstance3D = menu._buttons.back().node
		var label: Label3D = node.get_child(0)
		var left := 0.03 - width / 2
		label.text = I18n.t(names[key]); menu.set_label_size(label, 16); label.position = Vector3(left, 0.012, 0.004); label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		var detail: Label3D = menu._label("", Vector3(left, -0.018, 0.004), 19, node)
		detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		detail.modulate = UiTheme.color("account_editor_ink") if key == field else UiTheme.color("label")
		var input: RefCounted = menu.system_text_input
		if key == "port" and value.is_empty() and not (editing and input.active("account_port")):
			# Blank is the scheme's own port; shown dimmed as a hint, not a value.
			detail.text = str(data.get("port_default", "80")); detail.modulate = menu.MUTED
		elif key == "client" and value.is_empty() and not (editing and input.active("account_client")):
			detail.text = "Thru3D"; detail.modulate = menu.MUTED
		elif editing:
			input.mirror.draw(menu, menu._buttons.back(), detail, value, width - 0.08, 19, input.editor if input.active("account_" + key) else null)
		elif secret or key == "sms": detail.text = input.mirror.tail(menu, value, width - 0.08, 19)
		else: detail.text = menu._fit_title(value, "", width - 0.08, 19)

## http | https before the host field; the lit one is the address's scheme.
func _draw_scheme(y: float, enabled: bool) -> void:
	var https := bool(data.get("https", false))
	menu._button(SCHEME_HTTP, "http", Vector2(-0.365, y), Vector2(0.13, 0.077), enabled, "", not https)
	menu._button(SCHEME_HTTPS, "https", Vector2(-0.215, y), Vector2(0.15, 0.077), enabled, "", https)

func draw_keyboard(enabled: bool, offset: Vector2 = Vector2.ZERO) -> void:
	if not _field_context().is_empty(): return
	preload("res://scripts/ray_keyboard_layout.gd").draw(menu, BASE, KEY, enabled, shift, symbols, offset)

func texture_node(texture: Texture2D, centre: Vector2, size: Vector2) -> MeshInstance3D:
	var node := MeshInstance3D.new(); var mesh := QuadMesh.new(); mesh.size = size; node.mesh = mesh
	node.position = Vector3(centre.x, centre.y, 0.007)
	var material: StandardMaterial3D = menu._material(Color.WHITE, 13); material.albedo_texture = texture
	node.material_override = material; menu.add_child(node); menu._decorations.append(node)
	return node

func draw_captcha(enabled: bool) -> void:
	if prompt: texture_node(prompt, Vector2(0.12, 0.26), Vector2(0.85, 0.13))
	for i in 10:
		var centre := Vector2(-0.34 + (i % 5) * 0.23, 0.02 - (i / 5) * 0.18)
		menu._button(CAPTCHA + i, "", centre, Vector2(0.19, 0.15), enabled and selected.size() < 4)
		if choices:
			var tile := AtlasTexture.new(); tile.atlas = choices
			tile.region = Rect2((i % 5) * choices.get_width() / 5.0, (i / 5) * choices.get_height() / 2.0, choices.get_width() / 5.0, choices.get_height() / 2.0)
			texture_node(tile, centre, Vector2(0.14, 0.12))
	menu._label("%d / 4" % selected.size(), Vector3(0.1, -0.29, 0.008), 22)
	for i in selected.size():
		menu._label(str(i + 1), Vector3(-0.34 + (selected[i] % 5) * 0.23, 0.085 - (selected[i] / 5) * 0.18, 0.01), 25)
	menu._button(BASE + 11, I18n.t("Clear selection"), Vector2(-0.24, -0.43), Vector2(0.32, 0.08), enabled)
	menu._button(BASE + 13, "", Vector2(0.13, -0.43), Vector2(0.12, 0.08), enabled, "refresh")
	menu._button(BASE + 12, I18n.t("Continue"), Vector2(0.49, -0.43), Vector2(0.34, 0.08), enabled and selected.size() == 4, "", true)

func web_gecko() -> bool: return view == "web" and data.get("web", {}).get("renderer", "") == "gecko"
func web_frame_rect() -> Rect2:
	# Physical size only. Gecko keeps the same CSS viewport and pixel density.
	var info: Dictionary = data.get("web", {})
	var size := Vector2(1.35, 0.81) if info.get("desktop", false) else Vector2(0.90, 0.90 * float(info.get("height", 600)) / maxf(1.0, float(info.get("width", 440))))
	return Rect2(-size * 0.5, size)
func web_rect() -> Rect2:
	if kind == "ps5" and not web_gecko():
		# Preserve the phone bitmap's aspect ratio and keep the hit plane fixed while typing.
		var info: Dictionary = data.get("web", {})
		var height := 0.81
		var width := height * float(info.get("width",420)) / maxf(1.0,float(info.get("height",560)))
		return Rect2(-width * 0.5,-height * 0.5,width,height)
	if not web_gecko(): return Rect2(-0.68, -0.38, 1.29, 0.774)
	var frame := web_frame_rect()
	var info: Dictionary = data.get("web", {})
	var size := Focus.fitted(frame.size, Vector2(info.get("width", 440), info.get("height", 600)), web_focus)
	return Rect2(frame.get_center() - size * 0.5, size)
func web_scroll_track() -> Rect2:
	var page := web_rect()
	return Rect2(page.end.x + 0.04, page.position.y + 0.075, 0.045, page.size.y - 0.15)

func draw_web() -> void:
	if web_gecko(): draw_gecko(); return
	var editing: bool = data.get("web", {}).get("editing", false)
	menu._set_backdrop(Vector2(1.48, 1.60 if editing else 1.12), Vector2(0, -0.24 if editing else 0))
	menu._button(BASE, "", Vector2(-0.62, 0.48), Vector2(0.1, 0.08), true, "up")
	menu._button(BASE + 17, "", Vector2(-0.49, 0.48), Vector2(0.1, 0.08), true, "back")
	menu._button(BASE + 18, "", Vector2(-0.36, 0.48), Vector2(0.1, 0.08), true, "refresh")
	menu._label(provider_name(provider), Vector3(0.00, 0.48, 0.009), 24)
	menu._button(BASE + 24, "", Vector2(0.36, 0.48), Vector2(0.1, 0.08), true, "minus")
	menu._button(BASE + 23, "", Vector2(0.49, 0.48), Vector2(0.1, 0.08), true, "plus")
	menu._button(menu.CLOSE, "", Vector2(0.62, 0.48), Vector2(0.1, 0.08), true, "close")
	var rect := web_rect()
	menu._button(WEB, "", rect.get_center(), rect.size)
	if kind == "ps5":
		menu._buttons.back().node.position.z = 0.007
	web_node = texture_node(web_texture, rect.get_center(), rect.size)
	var info: Dictionary = data.get("web", {})
	var range_px := maxf(1.0, float(info.get("scroll_range", 720)))
	var page_px := float(info.get("height", 720))
	var can_scroll := range_px > page_px + 1
	var track := web_scroll_track()
	var x := track.get_center().x
	menu._button(WEB_SCROLL, "", track.get_center(), track.size, can_scroll)
	var thumb := clampf(page_px / range_px, 0.08, 1.0) * track.size.y
	var fraction := clampf(float(info.get("scroll_y", 0)) / maxf(1.0, range_px - page_px), 0, 1)
	menu._decoration(Vector2(0.025, thumb), Vector2(x, track.end.y - thumb * 0.5 - fraction * (track.size.y - thumb)), menu.ACCENT if can_scroll else UiTheme.color("inactive_scroll"))
	menu._button(BASE + 25, "", Vector2(x, track.end.y + 0.04), Vector2(0.06, 0.06), can_scroll, "arrow_up")
	menu._button(BASE + 26, "", Vector2(x, track.position.y - 0.04), Vector2(0.06, 0.06), can_scroll, "arrow_down")
	if kind != "ps5": menu._button(BASE + 21, I18n.t("Finish sign-in"), Vector2(0, -0.48), Vector2(0.45, 0.08), true, "", true)
	if editing:
		draw_keyboard(true, Vector2(-0.17, -0.53))
		menu._button(BASE + 20, "", Vector2(-0.42, -0.48), Vector2(0.12, 0.08), true, "keyboard_hide")
		menu._button(BASE + 19, "", Vector2(0.42, -0.48), Vector2(0.12, 0.08), true, "check")
	menu._place_device_status(Vector2(0, -1.17 if editing else -0.66))
	var status: String = data.get("web", {}).get("status", "")
	var error := str(data.get("error", ""))
	if data.get("busy", false): status = "Connecting…"
	elif not error.is_empty(): status = error
	if not status.is_empty():
		var code := str(data.get("error_code", "")) if not data.get("busy", false) else ""
		var label: Label3D = menu._label(I18n.t(status) + (" (" + code + ")" if not code.is_empty() else ""),
			Vector3(0, -0.56, 0.009), 24 if kind == "ps5" else 17)
		if kind == "ps5" and (not error.is_empty() or status == "Page unavailable. Try reloading."):
			label.position = Vector3(0,0.007,0.018)
			label.width = 0.53 / label.pixel_size
			label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			if is_instance_valid(web_node): web_node.hide()
		if not code.is_empty(): label.modulate = UiTheme.color("danger")

func web_action(action_name: String, point: Vector2 = Vector2.ZERO, text: String = "") -> void:
	if web_gecko() and action_name in ["back", "reload", "desktop", "mobile", "legacy"]:
		if not web_hand.is_empty(): return
		web_selecting = false; web_focus = Focus.FULL; web_filters.clear()
	if session > 0 and menu.platform: menu.platform.account_web_action(session, action_name, point.x, point.y, text)

func draw_gecko() -> void:
	var info: Dictionary = data.get("web", {})
	var frame := web_frame_rect()
	var rect := web_rect()
	var top := frame.end.y
	var chrome_width := 1.50 if info.get("desktop", false) else 1.26
	var pitch := 0.22 if info.get("desktop", false) else 0.19
	menu._set_backdrop(Vector2(chrome_width, frame.size.y + 0.65), Vector2(0, 0.06))
	# The account chrome is captured by MenuComposition, whose centre must stay transparent.
	menu._backdrop.material_override.set_shader_parameter("surface_color", Color(0, 0, 0, 0))
	for bounds in [Rect2(-chrome_width * 0.5, top + 0.02, chrome_width, 0.32), Rect2(-chrome_width * 0.5, frame.position.y - 0.27, chrome_width, 0.25)]:
		var centre: Vector2 = bounds.get_center()
		var background: MeshInstance3D = menu._quad(bounds.size, Vector3(centre.x, centre.y, 0), menu.PANEL, 10)
		menu.add_child(background); menu._decorations.append(background); menu._pointer_panels.append(background)
	menu._label(provider_name(provider), Vector3(0, top + 0.27, 0.009), 24)
	var actions := [
		[BASE, "up", "Back"], [BASE + 17, "back", "Back"], [BASE + 18, "refresh", "Reload"],
		[BASE + 29, "close" if web_selecting else "expand" if web_focus != Focus.FULL else "region_focus", "Cancel selection" if web_selecting else "Exit focus" if web_focus != Focus.FULL else "Focus free region"]]
	# GuangYaPan's and PikPak's sign-in pages have a single layout, so it offers no desktop/mobile switch.
	if not info.get("desktop_only", false) and not provider in ["guangya", "pikpak"]: actions.append([BASE + 30, "phone" if info.get("desktop", false) else "desktop", "Mobile site" if info.get("desktop", false) else "Desktop site"])
	actions.append([menu.CLOSE, "close", "Close"])
	for i in actions.size():
		var item: Array = actions[i]
		var focused: bool = item[0] == BASE + 29 and (web_selecting or web_focus != Focus.FULL)
		menu._button(item[0], "", Vector2((i - (actions.size() - 1) * 0.5) * pitch, top + 0.115), Vector2(0.15, 0.15), web_hand.is_empty(), item[1], focused)
		menu._tips[item[0]] = I18n.t(item[2])
	menu._button(WEB, "", rect.get_center(), rect.size, not bool(info.get("failed", false)) and str(data.get("error_code", "")).is_empty())
	menu._buttons.back().node.set_meta("menu_eye_buffer", true)
	menu._buttons.back().node.position.z = 0.007
	if info.get("editing", false):
		menu._button(BASE + 20, "", Vector2(chrome_width * 0.5 - 0.19, frame.position.y - 0.12), Vector2(0.15, 0.15), true, "keyboard_hide")
	var message := str(info.get("status", ""))
	var error_code := str(info.get("error_code", ""))
	if data.get("busy", false): message = "Connecting…"; error_code = ""
	elif not str(data.get("error", "")).is_empty():
		message = str(data.error)
		error_code = str(data.get("error_code", ""))
	elif info.get("failed", false) and message.is_empty(): message = "Page unavailable. Try reloading."
	elif not _web_surface_status.is_empty(): message = "Web sign-in is unavailable on this device."
	if not message.is_empty():
		var label: Label3D = menu._label(I18n.t(message), Vector3(0, frame.position.y - 0.12, 0.009), 18)
		if not error_code.is_empty():
			label.modulate = UiTheme.color("danger")
			menu._label(error_code, Vector3(0, frame.position.y - 0.19, 0.009), 16).modulate = label.modulate
	if info.get("loading", false):
		var length := frame.size.x * clampf(float(info.get("progress", 0)) / 100, 0.02, 1.0)
		menu._decoration(Vector2(length, 0.007), Vector2(frame.position.x + length * 0.5, frame.position.y - 0.012), menu.ACCENT)
	menu._place_device_status(Vector2(0, frame.position.y - 0.36))
	web_outline.clear()
	for i in 4:
		var line := MeshInstance3D.new(); line.mesh = QuadMesh.new()
		line.material_override = menu._material(menu.ACCENT, 28); line.set_meta("menu_eye_buffer", true)
		menu.add_child(line); menu._decorations.append(line); web_outline.append(line)
	update_web_outline()
	if not is_instance_valid(web_surface) and menu.is_inside_tree():
		web_surface = preload("res://scripts/account_login_surface.gd").new(); web_surface.configure(menu)
		menu.get_tree().root.add_child(web_surface)

func update_web_outline() -> void:
	var frame := web_rect()
	var selection := Rect2(frame.position + Vector2(web_selection.position.x, 1.0 - web_selection.end.y) * frame.size, web_selection.size * frame.size)
	for i in web_outline.size():
		var node: MeshInstance3D = web_outline[i]
		if not is_instance_valid(node): continue
		node.visible = web_selecting and not web_hand.is_empty() and web_selection.has_area()
		var horizontal := i < 2
		node.mesh.size = Vector2(selection.size.x, 0.005) if horizontal else Vector2(0.005, selection.size.y)
		var point := Vector2(selection.get_center().x, selection.position.y if i == 0 else selection.end.y) if horizontal else Vector2(selection.position.x if i == 2 else selection.end.x, selection.get_center().y)
		node.position = Vector3(point.x, point.y, 0.025)

func web_ray(hand: String, origin: Vector3, direction: Vector3, tracked: bool) -> Array:
	if not web_gecko() and kind != "ps5": return [origin, direction]
	if not tracked:
		web_filters.erase(hand); return [origin, direction]
	var hit: Dictionary = menu.ray_hit(origin, direction)
	if web_hand != hand and int(hit.get("target", -1)) != WEB:
		web_filters.erase(hand); return [origin, direction]
	# The menu's optional mono projection already defines the shared angular reticle.
	if not menu._mono_pointer_projection().is_empty(): return [origin, direction]
	var point: Variant = web_project(origin, direction)
	if point == null: web_filters.erase(hand); return [origin, direction]
	if not web_filters.has(hand): web_filters[hand] = PointerFilter.new()
	var stable: Vector2 = web_filters[hand].sample(Vector2(point.x, point.y), Time.get_ticks_usec())
	if web_hand == hand: stable = stable.clamp(web_rect().position, web_rect().end)
	var endpoint: Vector3 = menu.to_global(Vector3(stable.x, stable.y, point.z))
	return [origin, (endpoint - origin).normalized()]

func web_project(origin: Vector3, direction: Vector3) -> Variant:
	if not web_gecko() and kind != "ps5": return menu._plane_point(origin, direction)
	var plane := Transform3D(Basis.IDENTITY, Vector3(0, 0, 0.007))
	var point: Variant = menu.project_pointer(origin, direction, plane)
	return plane * Vector3(point) if point != null else null
func web_uv(point: Vector3) -> Vector2:
	var rect := web_rect()
	var uv := Vector2((point.x - rect.position.x) / rect.size.x, 1.0 - (point.y - rect.position.y) / rect.size.y)
	return Focus.map_point(uv.clamp(Vector2.ZERO, Vector2.ONE), web_focus) if web_gecko() else uv
func web_press(hand: String, point: Vector3, scrolling: bool = false) -> void:
	if not web_hand.is_empty(): return
	web_hand = hand; web_drag_scroll = scrolling
	if web_gecko() and web_selecting:
		web_selection_start = web_uv(point); web_selection = Rect2(web_selection_start, Vector2.ZERO); return
	if scrolling: web_scroll_to(point)
	else: web_point = web_uv(point); web_action("down", web_point)
func web_move(hand: String, point: Vector3) -> void:
	if web_hand != hand: return
	if web_gecko() and web_selecting:
		web_selection = Focus.selection(web_selection_start, web_uv(point)); update_web_outline(); return
	if web_drag_scroll: web_scroll_to(point)
	else: web_point = web_uv(point); web_action("move", web_point)
func web_release(hand: String, point: Variant) -> void:
	if web_hand != hand: return
	if web_gecko() and web_selecting:
		if point != null:
			web_selection = Focus.selection(web_selection_start, web_uv(point))
			if Focus.valid(web_selection): web_focus = web_selection
			else: web_focus = Rect2((web_selection_start - Vector2(0.25, 0.25)).clamp(Vector2.ZERO, Vector2(0.5, 0.5)), Vector2(0.5, 0.5))
		web_hand = ""; web_selecting = false; web_filters.clear(); menu.refresh(); return
	if web_drag_scroll:
		if point != null: web_scroll_to(point)
	elif point == null: web_action("cancel", web_point)
	else: web_action("up", web_uv(point))
	web_hand = ""; web_drag_scroll = false
func web_cancel() -> void:
	if not web_hand.is_empty() and not web_drag_scroll and not web_selecting: web_action("cancel", web_point)
	web_hand = ""; web_drag_scroll = false
	web_filters.clear()
	update_web_outline()

func web_scroll_to(point: Vector3) -> void:
	var track := web_scroll_track()
	web_action("scroll_to", Vector2(0, clampf((track.end.y - point.y) / track.size.y, 0, 1)))

func show_license(name: String, text: String) -> void:
	close(); view = "license"; title = name
	for original in text.split("\n"):
		var line := ""
		for c in original:
			if menu.text_width(line + c, 19) > 1.12:
				license_lines.append(line); line = ""
			line += c
		license_lines.append(line)
	menu._reset_navigation(); menu.refresh()
