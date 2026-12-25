extends RefCounted
## Reuse the saved browser history without leaving or navigating the live document.
## Its second tab lists the page's downloads (saved to Download/Thru3D by the native browser),
## its third the browser's extensions (web_browser_extensions_panel.gd). Website data
## (web_browser_sites_panel.gd) shows in the same place under its own heading.
const I18n := preload("res://scripts/i18n.gd")
const BASE := 986500
const PAGE_SIZE := 5
## History tab: the trash can beside each entry, and clearing them all.
const HISTORY_REMOVE := BASE + 15
const HISTORY_CLEAR := BASE + 44
## The question before clearing the whole history or every site's data.
const CONFIRM := BASE + 45
const CANCEL := BASE + 46
## Downloads tab: row (opens a finished media file), its side button (cancel or open), tabs, clear.
const DOWNLOAD_ROW := BASE + 20
const DOWNLOAD_SIDE := BASE + 30
const TAB_HISTORY := BASE + 40
const TAB_DOWNLOADS := BASE + 41
const CLEAR := BASE + 42
const TAB_EXTENSIONS := BASE + 43
const TABS := {TAB_HISTORY: "history", TAB_DOWNLOADS: "downloads", TAB_EXTENSIONS: "extensions"}
const LAST := BASE + 50
const OPENABLE := ["video/", "audio/", "image/"]
var owner: WeakRef
var opened := false
var mode := "history"
var page := 0
var links := {}
## "history" or "sites" while the panel asks whether to clear all of it.
var confirming := ""
var scroll_step := 0.0

func _init(browser: RefCounted) -> void: owner = weakref(browser)
func active(id: int) -> bool:
	var browser: RefCounted = owner.get_ref()
	return opened and browser.active() and browser.focused_window == id
func reset() -> void:
	if opened and mode == "sites": owner.get_ref().sites.show(false)
	opened = false; mode = "history"; page = 0; links.clear(); scroll_step = 0.0; confirming = ""
	owner.get_ref().extensions.removing = ""
func open_tab(name: String) -> void:
	opened = true; mode = name; page = 0; scroll_step = 0.0; confirming = ""
	if name == "sites": owner.get_ref().sites.show(true)
func entries() -> Array:
	var browser: RefCounted = owner.get_ref()
	if mode == "extensions": return browser.extensions.items()
	if mode == "sites": return browser.sites.items()
	return browser.downloads() if mode == "downloads" else browser.saved.get("history", [])
func page_count() -> int:
	return maxi(1, ceili(entries().size() / float(PAGE_SIZE)))
func turn(amount: int) -> void:
	if not confirming.is_empty(): return
	page = clampi(page + amount, 0, page_count() - 1)
	owner.get_ref().extensions.removing = ""; owner.get_ref().sites.clearing = ""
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
	if not confirming.is_empty(): _draw_question(host); return
	var downloads: Array = browser.downloads()
	var tabs := [[TAB_HISTORY, "Browsing history", "history"], [TAB_DOWNLOADS, "Downloads", "downloads"]]
	if browser.extensions.available() and not browser.is_private(host.window_id): tabs.append([TAB_EXTENSIONS, "Extensions", "extensions"])
	# Three tabs share the rows' width up to the close button.
	var pitch := 0.46 if tabs.size() == 2 else 0.39
	var first := -0.36 if tabs.size() == 2 else -0.325
	for index in 0 if mode == "sites" else tabs.size():
		var spec: Array = tabs[index]
		var caption := I18n.t(spec[1])
		if spec[2] == "downloads" and not downloads.is_empty(): caption += " " + str(downloads.size())
		host._button(spec[0], host._fit_title(caption, "", pitch - 0.06, 22), Vector2(first + index * pitch, 0.48), Vector2(pitch - 0.02, 0.10), true, "", mode == spec[2])
	host._button(browser.HISTORY, "", Vector2(0.73, 0.48), host.TOOL_SIZE, true, "close")
	host._tips[browser.HISTORY] = I18n.t("Back")
	if list.is_empty() and mode not in ["extensions", "sites"]:
		host._label(I18n.t("No items"), Vector3(0.13, 0.03, 0.008), 24).modulate = host.MUTED
	if mode == "extensions": browser.extensions.draw(host, list, page, PAGE_SIZE)
	elif mode == "sites": browser.sites.draw(host, list, page, PAGE_SIZE)
	elif mode == "downloads": _draw_downloads(host, list)
	else: _draw_history(host, list)
	if page_count() > 1:
		host._button(BASE, "", Vector2(-0.10, -0.45), host.TOOL_SIZE, page > 0, "previous")
		host._button(BASE + 1, "", Vector2(0.36, -0.45), host.TOOL_SIZE, page + 1 < page_count(), "next")
		host._label("%d/%d" % [page + 1, page_count()], Vector3(0.13, -0.45, 0.008), 20)
	if mode == "downloads" and list.any(func(item): return str(item.get("state", "")) != "running"):
		host._button(CLEAR, I18n.t("Clear finished"), Vector2(0.62, -0.45), Vector2(0.32, 0.10))
		host._tips[CLEAR] = I18n.t("Files stay in Download/Thru3D")
	if mode == "history":
		if browser.sites.available():
			host._button(browser.sites.OPEN, host._fit_title(I18n.t("Website data"), "", 0.33, 22), Vector2(-0.38, -0.45), Vector2(0.36, 0.10))
			host._tips[browser.sites.OPEN] = I18n.t("Cookies, sign-ins and stored files of each website")
		if not list.is_empty() and browser.library.supported():
			host._button(HISTORY_CLEAR, host._fit_title(I18n.t("Clear history"), "", 0.29, 22), Vector2(0.62, -0.45), Vector2(0.32, 0.10))

## Asked over the list it clears; Cancel goes back to it.
func _draw_question(host: Node) -> void:
	var all := confirming == "sites"
	host._label(host._fit_title(I18n.t("Clear the data of all websites?" if all else "Clear browsing history?"), "", 1.34, 28), Vector3(0.13, 0.22, 0.008), 28)
	var note: Label3D = host._label(I18n.t("You will be signed out everywhere. Bookmarks, saved passwords and added drives are kept." if all else "Website logins are kept"),
		Vector3(0.13, 0.04, 0.008), 22)
	note.modulate = host.MUTED
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; note.width = 1.20 / note.pixel_size
	host._button(CANCEL, I18n.t("Cancel"), Vector2(-0.10, -0.22), Vector2(0.42, 0.10))
	host._button(CONFIRM, I18n.t("Clear"), Vector2(0.36, -0.22), Vector2(0.42, 0.10), true, "", true)

func _draw_history(host: Node, list: Array) -> void:
	var browser: RefCounted = owner.get_ref()
	for index in mini(PAGE_SIZE, list.size() - page * PAGE_SIZE):
		var entry: Dictionary = list[page * PAGE_SIZE + index]
		var url := str(entry.url)
		var title := str(entry.get("title", ""))
		if title.is_empty(): title = browser.library.display_address(url)
		var target := BASE + 10 + index
		var y := 0.28 - index * 0.15
		host._button(target, "", Vector2(0.06, y), Vector2(1.14, 0.12))
		var row: Node3D = host._buttons.back().node
		host._icon("history", Vector3(-0.52, 0, 0.006), 0.045, host.ACCENT, row)
		for line in [[title, 0.022, 22], [browser.library.display_address(url), -0.028, 17]]:
			var label: Label3D = host._label(host._fit_title(line[0], "", 1.00, line[2]), Vector3(-0.47, line[1], 0.006), line[2], row)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if line[2] == 17: label.modulate = host.MUTED
		host._tips[target] = url; links[target] = url
		host._button(HISTORY_REMOVE + index, "", Vector2(0.73, y), host.TOOL_SIZE, browser.library.supported(), "trash")
		host._tips[HISTORY_REMOVE + index] = I18n.t("Delete")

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
	if not confirming.is_empty():
		if target == CONFIRM:
			if confirming == "sites": browser.sites.clear()
			else: _edit({"action": "clear_history"}); browser.saved.erase("history")
			page = 0
		if target in [CONFIRM, CANCEL]: confirming = ""; browser.refresh_windows()
		return true
	if target in [BASE, BASE + 1]: turn(-1 if target == BASE else 1)
	elif target == HISTORY_CLEAR:
		if mode == "history" and not entries().is_empty(): confirming = "history"; browser.refresh_windows()
	elif target >= HISTORY_REMOVE and target < HISTORY_REMOVE + PAGE_SIZE:
		var url := str(links.get(target - 5, ""))
		if mode != "history" or url.is_empty(): return true
		_edit({"action": "remove", "collection": "history", "urls": [url]})
		browser.saved.history = entries().filter(func(item): return str(item.url) != url)
		browser.refresh_windows()
	elif TABS.has(target):
		mode = TABS[target]; page = 0; scroll_step = 0.0
		browser.extensions.removing = ""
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

## The page takes the change at once; the next library poll is what the native side kept.
func _edit(command: Dictionary) -> void:
	var browser: RefCounted = owner.get_ref()
	browser.menu.platform.web_browser_library_edit(JSON.stringify(command))
	browser._saved_raw = ""; browser.saved_poll = Time.get_ticks_msec() + 300
