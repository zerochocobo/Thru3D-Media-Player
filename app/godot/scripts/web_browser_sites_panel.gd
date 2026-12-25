extends RefCounted
## Website data: the sites that keep cookies or files in the browser, cleared one by one or all at once.
## A page of the history panel (web_browser_history_panel.gd), opened from the page settings or its footer.
## The native browser reads the list only while this page shows ("site_data" in its status).
const I18n := preload("res://scripts/i18n.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const BASE := 986960
const OPEN := BASE
const ALL := BASE + 1
const TRASH := BASE + 10
const CLEAR := BASE + 20
const ROW := BASE + 30
const LAST := BASE + 40
var owner: WeakRef
## The site whose Clear is waiting for its second press.
var clearing := ""

func _init(browser: RefCounted) -> void: owner = weakref(browser)
func state() -> Dictionary:
	var value: Variant = owner.get_ref().data.get("site_data", {})
	return value if value is Dictionary else {}
## The PC version's browser reports no website data at all.
func available() -> bool: return owner.get_ref().data.has("site_data")
func items() -> Array: return state().get("sites", [])
func busy() -> bool: return str(state().get("state", "loading")) != "ready"
func show(on: bool) -> void:
	clearing = ""
	if available(): _send({"action": "site_data", "open": on})

static func detail(item: Dictionary) -> String:
	var parts: Array[String] = []
	if int(item.get("cookies", 0)) > 0: parts.append(I18n.t("%d cookies") % int(item.cookies))
	if float(item.get("bytes", 0)) > 0: parts.append(preload("res://scripts/web_browser_history_panel.gd").size_text(float(item.bytes)))
	return " · ".join(parts)

func draw(host: Node, list: Array, page: int, page_size: int) -> void:
	var stage := str(state().get("state", "loading"))
	var total := maxi(int(state().get("total", 0)), list.size())
	var heading := I18n.t("Website data") + ("" if total == 0 else " · %d" % total)
	var title: Label3D = host._label(host._fit_title(heading, "", 1.0, 26), Vector3(-0.54, 0.48, 0.008), 26)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if list.is_empty():
		var note: String = {"ready": "No items", "failed": "Unable to read website data", "clearing": "Clearing…"}.get(stage, "Loading…")
		host._label(I18n.t(note), Vector3(0.13, 0.03, 0.008), 24).modulate = host.MUTED
		return
	for index in mini(page_size, list.size() - page * page_size):
		var item: Dictionary = list[page * page_size + index]
		var y := 0.28 - index * 0.15
		var site := str(item.get("site", ""))
		var asked: bool = clearing == site and not busy()
		var width := 0.93 if asked else 1.14
		host._button(ROW + index, "", Vector2(-0.51 + width / 2, y), Vector2(width, 0.12), false)
		var row: Dictionary = host._buttons.back()
		host._icon("globe", Vector3(0.05 - width / 2, 0, 0.006), 0.045, host.ACCENT, row.node)
		for line in [[site, 0.022, 22, UiTheme.color("text")], [detail(item), -0.028, 17, host.MUTED]]:
			var label: Label3D = host._label(host._fit_title(line[0], "", width - 0.13, line[2]), Vector3(0.10 - width / 2, line[1], 0.006), line[2], row.node)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.modulate = line[3]
		if asked:
			# Cancel takes the trash can's place, so pressing twice there clears nothing.
			host._button(CLEAR + index, host._fit_title(I18n.t("Clear"), "", 0.22, 22), Vector2(0.538, y), Vector2(0.228, 0.12), true, "", true)
			host._button(TRASH + index, "", Vector2(0.73, y), host.TOOL_SIZE, true, "close")
			host._tips[TRASH + index] = I18n.t("Cancel")
		else:
			host._button(TRASH + index, "", Vector2(0.73, y), host.TOOL_SIZE, not busy(), "trash")
			host._tips[TRASH + index] = I18n.t("Sign out and clear this website's data")
	if stage == "ready":
		host._button(ALL, host._fit_title(I18n.t("Clear all"), "", 0.29, 22), Vector2(0.62, -0.45), Vector2(0.32, 0.10))
	else:
		var note: String = {"failed": "Unable to read website data", "clearing": "Clearing…"}.get(stage, "Loading…")
		host._label(host._fit_title(I18n.t(note), "", 0.34, 20), Vector3(0.62, -0.45, 0.008), 20).modulate = host.MUTED

func action(target: int) -> bool:
	if target < BASE or target >= LAST: return false
	var browser: RefCounted = owner.get_ref()
	if not browser.active() or not available(): return true
	var panel: RefCounted = browser.history
	if target == OPEN:
		var host: Node = browser.windows.get(browser.focused_window)
		if host: host.close_popups()
		panel.reset(); browser.toggle_overlay("sites")
		return true
	if not panel.active(browser.focused_window) or panel.mode != "sites" or busy(): return true
	if target == ALL:
		panel.confirming = "sites"; clearing = ""
		browser.refresh_windows(); return true
	var list := items()
	var index: int = panel.page * panel.PAGE_SIZE + (target - TRASH) % 10
	if target < TRASH or target >= ROW or index >= list.size(): return true
	var site := str(list[index].get("site", ""))
	if target < CLEAR: clearing = "" if clearing == site else site
	elif clearing == site:
		clearing = ""
		clear(site)
	browser.refresh_windows()
	return true

## One site, or every site when [param site] is empty. The next status poll brings the list read again.
func clear(site: String = "") -> void:
	_send({"action": "clear_sites"} if site.is_empty() else {"action": "clear_site", "site": site})
	state().state = "clearing"
	owner.get_ref()._status_raw = "" # A list that comes back unchanged still ends this.

func _send(request: Dictionary) -> void:
	var browser: RefCounted = owner.get_ref()
	browser.menu.platform.web_browser_command(JSON.stringify(request.merged({"window": browser.focused_window})))
	browser.next_poll = 0
