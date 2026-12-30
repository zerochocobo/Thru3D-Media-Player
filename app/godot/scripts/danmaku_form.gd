extends RefCounted
## Settings > Video > Danmaku > Danmaku API: the service's address in one field, whole, the way the
## service hands it out. Nothing typed here is saved until its test has passed.
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const Api := preload("res://scripts/danmaku_api.gd")
const Names := preload("res://scripts/danmaku_names.gd")
const TextInput := preload("res://scripts/system_text_input.gd")
const Keyboard := preload("res://scripts/ray_keyboard_layout.gd")
const PAGE := "danmaku_service"
const BASE := 28700
const SUBMIT := BASE + 6
const REMOVE := BASE + 7
const SYSTEM := BASE + 8
const FIELD := BASE + 20
const KEY := BASE + 40
const LIMIT := 700
const TAG := "danmaku_form_address"
const EXAMPLE := "https://api.example.com/123456"
const USUAL_PORT := "9321" # what the service listens on unless told otherwise
const WHOLE := "Paste or type the whole address you were given"
## An address needs these two more often than the letters' usual neighbours.
const SWAPPED := {"_": ":", "@": "/"}

var menu: Node3D
## The danmaku of the player (bilibili_danmaku.gd), which holds the service.
var player: Node
var address := ""
var shift := false
var symbols := false
var system_keyboard := false
## One line under the title: why the test failed, or what is being waited for.
var status := ""
var _open := false

func _init(library: Node3D) -> void: menu = library

func shown() -> bool:
	return is_instance_valid(player) and menu.visible and menu.section == menu.Section.SETTINGS and menu.settings_page == PAGE and not menu.archives.browsing

func open() -> void:
	address = player.api.address
	status = ""; shift = false; symbols = false; _open = true
	if not player.api.tested.is_connected(_tested): player.api.tested.connect(_tested)
	_begin_input()

func shut() -> void:
	_end_input()
	if is_instance_valid(player):
		player.api.end_test()
		if player.api.tested.is_connected(_tested): player.api.tested.disconnect(_tested)
	address = ""; system_keyboard = false; _open = false

func _busy() -> bool: return player.api.testing()

## What was typed as an address, or nothing. A server at home listens on its usual port unless one is given.
static func complete(typed: String) -> String:
	var url := Api.normalize(typed)
	if url.is_empty() or "://" in Names.plain(typed): return url
	var host := Api.host_of(url)
	if not Api.at_home(host) or RegEx.create_from_string(":\\d+$").search(host): return url
	return url.replace("://" + host, "://" + host + ":" + USUAL_PORT)

# --- Typing ---------------------------------------------------------------------------

func _context() -> String:
	return TAG if shown() and (system_keyboard or TextInput.uses_custom(TAG)) else ""

func _begin_input() -> void:
	_end_input()
	if _context().is_empty() or _busy(): return
	menu.system_text_input.begin(TAG, address, LIMIT,
		func(value): address = value; menu.refresh.call_deferred(),
		func(_value): menu.refresh(), Callable(), func(): return shown() and not _busy(), system_keyboard, false)

## commit: a composition the system keyboard still holds belongs to the field before it is left.
func _end_input(commit := false) -> void:
	var input: RefCounted = menu.system_text_input
	if input.context != TAG: return
	if commit: address = input.finish(TAG, address)
	else: input.cancel()

func _use_system_keyboard() -> void:
	system_keyboard = true
	# Reuse an active editor so its draft, caret and selection survive the switch.
	if not menu.system_text_input.active(TAG) or not menu.system_text_input.use_system_keyboard(): _begin_input()

func _paste() -> void:
	var pasted := TextInput.half_width(menu.translation_settings.form._clipboard().strip_edges()).get_slice("\n", 0).strip_edges().left(LIMIT)
	if pasted.is_empty():
		status = I18n.t("Nothing to paste")
		return
	# The clipboard replaces what the system keyboard is editing; its editor goes first.
	_end_input()
	address = pasted; status = ""
	_begin_input()

## The key as this form shows it.
func _key(row: int, column: int) -> String:
	var value: String = (menu.SYMBOLS if symbols else menu.KEYS)[row][column]
	return value if symbols else SWAPPED.get(value, value)

# --- Test and save ----------------------------------------------------------------------

func submit() -> void:
	_end_input(true)
	var url := complete(address)
	status = ""
	if url.is_empty(): status = I18n.t(WHOLE if address.strip_edges().is_empty() else "Invalid address")
	else:
		address = url
		player.api.test(url)
	if not _busy(): _begin_input()

func _tested(ok: bool) -> void:
	if not shown(): return
	var api: Node = player.api
	address = api.test_address
	if ok:
		# Whoever adds a service wants it used; the switch for it is on the page this returns to.
		menu.setting_changed.emit("danmaku_api", {"url": api.test_address, "on": api.automatic or api.address.is_empty()})
		if api.address == api.test_address:
			menu.close_settings_page()
			return
		status = I18n.t("Save failed")
	else:
		var host := Api.host_of(api.test_address)
		if api.test_status == "Connection failed" and Api.at_home(host):
			status = I18n.t("localhost is this headset. Enter the computer's IP" if OS.has_feature("android") and host.get_slice(":", 0) in ["localhost", "127.0.0.1"]
				else "No answer. Check the IP and port; the server must accept connections from the network")
		else: status = I18n.t(api.test_status)
	_begin_input()
	menu.refresh()

func action(target: int) -> bool:
	if target < BASE or target >= BASE + 100 or not shown(): return false
	if _busy(): return true
	if target >= KEY and target < KEY + 40:
		if _context().is_empty() and address.length() < LIMIT:
			var value := _key((target - KEY) / 10, (target - KEY) % 10)
			address += value.to_upper() if shift else value
			shift = false; status = ""
	else:
		match target:
			FIELD: _begin_input()
			BASE + 1: shift = not shift
			BASE + 2: symbols = not symbols
			BASE + 4:
				if _context().is_empty(): address = address.left(-1); status = ""
			BASE + 5: _paste()
			SUBMIT: submit()
			REMOVE:
				menu.setting_changed.emit("danmaku_api", {"url": "", "on": false})
				menu.close_settings_page()
				return true
			SYSTEM: _use_system_keyboard()
	menu.refresh()
	return true

# --- Drawing ----------------------------------------------------------------------------

func _line(text: String, y: float, tone: Color) -> void:
	if text.is_empty(): return
	var line: Label3D = menu._label(menu._fit_title(text, "", 1.24, 17), Vector3(0.17, y, 0.006), 17)
	line.modulate = tone

func _box(y: float, enabled: bool) -> void:
	var width := 1.2
	menu._button(FIELD, "", Vector2(0.17, y), Vector2(width, 0.09), enabled, "", true)
	var node: MeshInstance3D = menu._buttons.back().node
	var name: Label3D = node.get_child(0)
	var left := 0.03 - width / 2
	name.text = I18n.t("API address"); menu.set_label_size(name, 16); name.position = Vector3(left, 0.017, 0.004); name.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var detail: Label3D = menu._label("", Vector3(left, -0.017, 0.004), 21, node)
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	var ink := UiTheme.color("account_editor_ink")
	detail.modulate = ink
	var input: RefCounted = menu.system_text_input
	var typing: bool = input.active(TAG)
	if address.is_empty() and not typing:
		# Dimmed: what goes here, not a value.
		detail.text = I18n.t("For example %s") % EXAMPLE; detail.modulate = Color(ink, 0.5)
	elif enabled: input.mirror.draw(menu, menu._buttons.back(), detail, address, width - 0.08, 21, input.editor if typing else null)
	else: detail.text = menu._fit_title(address, "", width - 0.08, 21)

func draw() -> void:
	if not _open: open()
	var enabled := not _busy()
	var typing := not _context().is_empty()
	if _busy(): _line(I18n.t("Testing…"), 0.362, UiTheme.color("label"))
	else: _line(status, 0.362, UiTheme.color("danger"))
	var y := 0.27
	_box(y, enabled)
	y -= 0.082
	_line(I18n.t(WHOLE), y, UiTheme.color("label"))
	y -= 0.038
	_line(I18n.t("Supports LogVar danmaku API servers") + " · " + I18n.t("The API receives the title and episode."), y, menu.MUTED)
	y -= 0.038
	if Api.exposed(complete(address)): _line(I18n.t("http works but is not encrypted: others on the way can read the address and the titles"), y, UiTheme.color("warning"))
	if not typing: Keyboard.draw(menu, BASE, KEY, enabled, shift, symbols, Vector2.ZERO, {} if symbols else SWAPPED)
	var actions := y - 0.09 if typing else -0.51
	if not typing and not TextInput.system_keyboard_hidden():
		menu._button(SYSTEM, I18n.t("System input method"), Vector2(-0.245, actions), Vector2(0.39, 0.07), enabled)
	if not str(player.api.address).is_empty(): menu._button(REMOVE, I18n.t("Remove address"), Vector2(0.175, actions), Vector2(0.41, 0.07), enabled)
	menu._button(SUBMIT, I18n.t("Test and save"), Vector2(0.585, actions), Vector2(0.37, 0.07), enabled, "", true)
