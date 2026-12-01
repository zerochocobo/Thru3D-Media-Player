extends RefCounted
## Reuse the saved browser history without leaving or navigating the live document.
## Its second tab lists the page's downloads (saved to Download/Thru3D by the native browser).
const I18n := preload("res://scripts/i18n.gd")
const BASE := 986500
const PAGE_SIZE := 5
## Downloads tab: row (opens a finished media file), its side button (cancel or open), tabs, clear.
const DOWNLOAD_ROW := BASE + 20
const DOWNLOAD_SIDE := BASE + 30
const TAB_HISTORY := BASE + 40
const TAB_DOWNLOADS := BASE + 41
const CLEAR := BASE + 42
const LAST := BASE + 50
const OPENABLE := ["video/", "audio/", "image/"]
var owner: WeakRef
var opened := false
var mode := "history"
var page := 0
var links := {}
var scroll_step := 0.0

func _init(browser: RefCounted) -> void: owner = weakref(browser)
func active(id: int) -> bool:
	var browser: RefCounted = owner.get_ref()
	return opened and browser.active() and browser.focused_window == id
func reset() -> void:
	opened = false; mode = "history"; page = 0; links.clear(); scroll_step = 0.0
func open_downloads() -> void:
	opened = true; mode = "downloads"; page = 0; scroll_step = 0.0
func entries() -> Array:
	var browser: RefCounted = owner.get_ref()
	return browser.data.get("downloads", []) if mode == "downloads" else browser.saved.get("history", [])
func page_count() -> int:
	return maxi(1, ceili(entries().size() / float(PAGE_SIZE)))
func turn(amount: int) -> void:
	page = clampi(page + amount, 0, page_count() - 1)
	owner.get_ref().refresh_windows()
func scroll(amount: float, delta: float) -> void:
	if not is_finite(amount) or not is_finite(delta) or absf(amount) <= 0.2:
		scroll_step = 0.0; return
	if scroll_step * amount > 0: scroll_step = 0.0
	scroll_step -= amount * delta * 4.0
	if absf(scroll_step) >= 1.0:
		turn(1 if scroll_step > 0 else -1); scroll_step = 0.0
static func openable(item: Dictionary) -> bool:
	if str(item.get("state", "")) != "done" or str(item.get("path", "")).is_empty(): return false
	var mime := str(item.get("mime", ""))
	return OPENABLE.any(func(prefix): return mime.begins_with(prefix))
static func size_text(bytes: float) -> String:
	if bytes >= 1024.0 * 1024 * 1024: return "%.2f GB" % (bytes / (1024.0 * 1024 * 1024))
	if bytes >= 1024.0 * 1024: return "%.1f MB" % (bytes / (1024.0 * 1024))
	return "%d KB" % ceili(bytes / 1024.0)
static func detail(item: Dictionary) -> String:
	var received := float(item.get("received", 0))
	var total := float(item.get("total", -1))
	match str(item.get("state", "")):
		"running":
			if total > 0: return "%d%% · %s / %s" % [int(100.0 * received / total), size_text(received), size_text(total)]
			return size_text(received)
		"done": return size_text(received) + " · Download/Thru3D"
		"cancelled": return I18n.t("Cancelled")
		_: return I18n.t("Unable to save the file" if str(item.get("error", "")) == "storage" else "Download failed")

func draw(host: Node) -> void:
	var browser: RefCounted = owner.get_ref()
	var list := entries()
	page = clampi(page, 0, page_count() - 1); links.clear()
	host._set_backdrop(Vector2(1.46, 1.12), Vector2(0.13, 0.04))
	var downloads: Array = browser.data.get("downloads", [])
	var tabs := [[TAB_HISTORY, "Browsing history", "history"], [TAB_DOWNLOADS, "Downloads", "downloads"]]
	for index in tabs.size():
		var spec: Array = tabs[index]
		var caption := I18n.t(spec[1])
		if spec[2] == "downloads" and not downloads.is_empty(): caption += " " + str(downloads.size())
		host._button(spec[0], host._fit_title(caption, "", 0.40, 22), Vector2(-0.36 + index * 0.46, 0.48), Vector2(0.44, 0.10), true, "", mode == spec[2])
	host._button(browser.HISTORY, "", Vector2(0.73, 0.48), host.TOOL_SIZE, true, "close")
	host._tips[browser.HISTORY] = I18n.t("Back")
	if list.is_empty():
		host._label(I18n.t("No items"), Vector3(0.13, 0.03, 0.008), 24).modulate = host.MUTED
	if mode == "downloads": _draw_downloads(host, list)
	else: _draw_history(host, list)
	if page_count() > 1:
		host._button(BASE, "", Vector2(-0.10, -0.45), host.TOOL_SIZE, page > 0, "previous")
		host._button(BASE + 1, "", Vector2(0.36, -0.45), host.TOOL_SIZE, page + 1 < page_count(), "next")
		host._label("%d/%d" % [page + 1, page_count()], Vector3(0.13, -0.45, 0.008), 20)
	if mode == "downloads" and list.any(func(item): return str(item.get("state", "")) != "running"):
		host._button(CLEAR, I18n.t("Clear finished"), Vector2(0.62, -0.45), Vector2(0.32, 0.10))
		host._tips[CLEAR] = I18n.t("Files stay in Download/Thru3D")

func _draw_history(host: Node, list: Array) -> void:
	var browser: RefCounted = owner.get_ref()
	for index in mini(PAGE_SIZE, list.size() - page * PAGE_SIZE):
		var entry: Dictionary = list[page * PAGE_SIZE + index]
		var url := str(entry.url)
		var title := str(entry.get("title", ""))
		if title.is_empty(): title = browser.library.display_address(url)
		var target := BASE + 10 + index
		host._button(target, "", Vector2(0.13, 0.28 - index * 0.15), Vector2(1.28, 0.12))
		var row: Node3D = host._buttons.back().node
		host._icon("history", Vector3(-0.59, 0, 0.006), 0.045, host.ACCENT, row)
		for line in [[title, 0.022, 22], [browser.library.display_address(url), -0.028, 17]]:
			var label: Label3D = host._label(host._fit_title(line[0], "", 1.10, line[2]), Vector3(-0.54, line[1], 0.006), line[2], row)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if line[2] == 17: label.modulate = host.MUTED
		host._tips[target] = url; links[target] = url

func _draw_downloads(host: Node, list: Array) -> void:
	for index in mini(PAGE_SIZE, list.size() - page * PAGE_SIZE):
		var item: Dictionary = list[page * PAGE_SIZE + index]
		var state := str(item.get("state", ""))
		var y := 0.28 - index * 0.15
		var target := DOWNLOAD_ROW + index
		host._button(target, "", Vector2(0.06, y), Vector2(1.14, 0.12), openable(item))
		var row: Dictionary = host._buttons.back()
		var mime := str(item.get("mime", ""))
		var icon := "video" if mime.begins_with("video/") else "image" if mime.begins_with("image/") else "music" if mime.begins_with("audio/") else "download"
		var tint: Color = host.ACCENT if state in ["running", "done"] else host.MUTED
		host._icon(icon, Vector3(-0.47, 0, 0.006), 0.045, tint, row.node)
		var name_label: Label3D = host._label(host._fit_title(str(item.get("name", "")), "", 0.96, 22), Vector3(-0.42, 0.022, 0.006), 22, row.node)
		name_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; name_label.modulate = row.foreground
		var line: Label3D = host._label(host._fit_title(detail(item), "", 0.96, 17), Vector3(-0.42, -0.028, 0.006), 17, row.node)
		line.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		line.modulate = UiTheme().color("browser_error") if state == "failed" else host.MUTED
		if state == "running" and float(item.get("total", -1)) > 0:
			# A thin bar along the row's foot.
			var fraction := clampf(float(item.get("received", 0)) / float(item.total), 0.0, 1.0)
			var bar: MeshInstance3D = host._quad(Vector2(maxf(0.002, 1.10 * fraction), 0.006), Vector3(-0.55 + 0.55 * fraction, -0.054, 0.006), host.ACCENT, 13)
			row.node.add_child(bar)
		host._tips[target] = str(item.get("name", "")) + "\n" + str(item.get("host", ""))
		if state == "running":
			host._button(DOWNLOAD_SIDE + index, "", Vector2(0.73, y), host.TOOL_SIZE, true, "close")
			host._tips[DOWNLOAD_SIDE + index] = I18n.t("Cancel download")
		elif openable(item):
			host._button(DOWNLOAD_SIDE + index, "", Vector2(0.73, y), host.TOOL_SIZE, true, "play")
			host._tips[DOWNLOAD_SIDE + index] = I18n.t("Play")
static func UiTheme() -> GDScript: return preload("res://scripts/ui_theme.gd")

func action(target: int) -> bool:
	if target < BASE or target >= LAST: return false
	var browser: RefCounted = owner.get_ref()
	if not active(browser.focused_window): return true
	if target in [BASE, BASE + 1]: turn(-1 if target == BASE else 1)
	elif target in [TAB_HISTORY, TAB_DOWNLOADS]:
		mode = "history" if target == TAB_HISTORY else "downloads"; page = 0; scroll_step = 0.0
		browser.saved_poll = 0; browser.refresh_windows()
	elif target == CLEAR:
		browser.menu.platform.web_browser_command(JSON.stringify({"action": "download_clear", "window": browser.focused_window}))
		page = 0; browser.next_poll = 0
	elif target >= DOWNLOAD_ROW and target < DOWNLOAD_SIDE + PAGE_SIZE:
		var index := page * PAGE_SIZE + (target - DOWNLOAD_ROW) % 10
		var list := entries()
		if mode != "downloads" or index >= list.size(): return true
		var item: Dictionary = list[index]
		if str(item.get("state", "")) == "running":
			if target >= DOWNLOAD_SIDE:
				browser.menu.platform.web_browser_command(JSON.stringify({"action": "download_cancel", "window": browser.focused_window, "download": int(item.id)}))
				browser.next_poll = 0
		elif openable(item):
			reset(); browser.play_download(item)
	elif links.has(target):
		var url: String = links[target]
		reset(); browser._navigate(url)
	return true
