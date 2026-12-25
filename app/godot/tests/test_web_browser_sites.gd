extends SceneTree
## Browsing history and website data of the browser's own panel: one entry or all of the history goes,
## one site or every site is cleared, and nothing is cleared by a single stray press.
const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://scripts/web_browser_panel.gd")
const History := preload("res://scripts/web_browser_history_panel.gd")
const Sites := preload("res://scripts/web_browser_sites_panel.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const I18n := preload("res://scripts/i18n.gd")

var failures: Array[String] = []
var checks := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func find(host: Node3D, target: int) -> Dictionary:
	var matches: Array = host._buttons.filter(func(item): return item.target == target)
	return matches[0] if matches.size() == 1 else {}
func click(host: Node3D, target: int) -> void:
	var item := find(host, target)
	check(not item.is_empty(), "Target is drawn: " + str(target))
	if item.is_empty(): return
	var origin: Vector3 = item.node.to_global(Vector3(0, 0, .5))
	var direction: Vector3 = -item.node.global_basis.z
	host.press_pointer("right_hand", origin, direction, true)
	host.release_pointer("right_hand", origin, direction, true)
func labels(node: Node) -> String:
	var text := ""
	for child in node.get_children():
		if child is Label3D: text += child.text + "|"
		text += labels(child)
	return text
func sent(platform: Fixture.Platform, action: String) -> Array:
	return platform.browser_commands.filter(func(item): return item.action == action)
func poll(browser: RefCounted) -> void:
	browser.next_poll = 0; browser.saved_poll = 0; browser._saved_raw = ""; browser.tick()
## Buttons of one overlay may touch but never cover each other, and stay on its panel.
func crowded(host: Node3D) -> String:
	for a in host._buttons.size():
		var area: Rect2 = host._buttons[a].rect
		if area.position.x < -0.601 or area.end.x > 0.861: return "%d leaves the panel" % host._buttons[a].target
		for b in range(a + 1, host._buttons.size()):
			var shared: Rect2 = area.grow(-0.001).intersection(host._buttons[b].rect.grow(-0.001))
			if shared.has_area(): return "%d/%d" % [host._buttons[a].target, host._buttons[b].target]
	return ""

func _initialize() -> void: run.call_deferred()
func run() -> void:
	I18n.use("zh")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	platform.browser.merge({"focused_window": 1, "tab_id": 11, "navigation": 2, "windows": [
		{"id": 1, "tab_id": 11, "navigation": 2, "url": "https://video.example.test/", "title": "Page", "active": true}]}, true)
	platform.library.history = range(7).map(func(i): return {"url": "https://h%d.test/" % i, "title": "Visit %d" % i})
	menu.web_video.address = "https://video.example.test/"; menu._activate(preload("res://scripts/web_video_home.gd").BASE + 1)
	poll(browser)
	var host: Node3D = browser.windows[1]; host.set_process(false)

	# A browser that reports no website data (the PC version) keeps the history part only.
	click(host, Browser.HISTORY)
	check(find(host, Sites.OPEN).is_empty(), "No website data page without the native part")
	check(find(host, Browser.BASE + 24).is_empty() and not find(host, History.HISTORY_REMOVE).is_empty(), "Entries still go one by one")
	check(crowded(host).is_empty(), "History rows, trash cans and footer keep apart: " + crowded(host))

	# One entry: gone at once, only that address.
	click(host, History.HISTORY_REMOVE + 1)
	check(platform.library_commands == [{"action": "remove", "collection": "history", "urls": ["https://h1.test/"]}], "The trash can removes its own entry: " + str(platform.library_commands))
	check(not labels(host).contains("Visit 1|") and labels(host).contains("Visit 2|"), "It leaves the list at once")
	check(platform.browser.url == "https://video.example.test/", "Deleting opens nothing")
	click(host, History.BASE + 1)
	click(host, History.HISTORY_REMOVE)
	check(platform.library_commands.back().urls == ["https://h6.test/"], "On the second page too: " + str(platform.library_commands.back()))
	check(browser.history.page == 0 and labels(host).contains("Visit 0|"), "An emptied last page falls back to the one before")

	# All of it: asked first.
	click(host, History.HISTORY_CLEAR)
	check(labels(host).contains("清空浏览历史？") and labels(host).contains("保留网站登录状态"), "It asks before clearing, and says logins stay")
	check(find(host, History.TAB_DOWNLOADS).is_empty() and find(host, History.HISTORY_REMOVE).is_empty() and host._buttons.size() == 2, "The question stands alone")
	click(host, History.CANCEL)
	check(platform.library_commands.size() == 2 and not find(host, History.TAB_HISTORY).is_empty(), "Cancel goes back to the list")
	click(host, History.HISTORY_CLEAR); click(host, History.CONFIRM)
	check(platform.library_commands.back() == {"action": "clear_history"} and labels(host).contains("暂无内容"), "Confirming clears it: " + labels(host))
	check(find(host, History.HISTORY_CLEAR).is_empty(), "Nothing left to clear")

	# Website data: from the history tab.
	platform.browser.site_data = {}
	poll(browser); browser.refresh_windows()
	platform.browser_commands.clear()
	click(host, Sites.OPEN)
	check(browser.history.opened and browser.history.mode == "sites", "It opens in the same panel")
	check(sent(platform, "site_data") == [{"action": "site_data", "open": true, "window": 1.0}], "The native side reads it now: " + str(platform.browser_commands))
	check(labels(host).contains("网站数据|") and labels(host).contains("加载中…"), "It says it is reading: " + labels(host))
	check(find(host, Sites.ALL).is_empty() and find(host, History.TAB_HISTORY).is_empty(), "Nothing to clear yet, and no tabs")
	var list := range(6).map(func(i): return {"site": "s%d.test" % i, "cookies": i, "bytes": 2048 * i})
	platform.browser.site_data = {"state": "ready", "total": 412, "sites": list}
	poll(browser)
	var text := labels(host)
	check(text.contains("网站数据 · 412") and text.contains("s0.test") and text.contains("2 个 Cookie · 4 KB"), "Names, cookies and size: " + text)
	check(crowded(host).is_empty(), "Rows and buttons keep apart: " + crowded(host))
	check(not find(host, Sites.ROW).get("enabled", true), "A row itself does nothing")

	# One site: the trash can asks, its place then cancels.
	platform.browser_commands.clear()
	click(host, Sites.TRASH + 1)
	check(sent(platform, "clear_site").is_empty() and not find(host, Sites.CLEAR + 1).is_empty() and crowded(host).is_empty(), "The first press only asks " + crowded(host))
	click(host, Sites.TRASH + 1)
	check(sent(platform, "clear_site").is_empty() and find(host, Sites.CLEAR + 1).is_empty(), "Pressing the same place again takes it back")
	click(host, Sites.TRASH + 1); click(host, Sites.TRASH + 2)
	check(find(host, Sites.CLEAR + 1).is_empty() and not find(host, Sites.CLEAR + 2).is_empty(), "One question at a time")
	click(host, Sites.CLEAR + 2)
	check(sent(platform, "clear_site") == [{"action": "clear_site", "site": "s2.test", "window": 1.0}], "Clear clears that site: " + str(sent(platform, "clear_site")))
	check(labels(host).contains("正在清除…") and not find(host, Sites.TRASH).get("enabled", true) and find(host, Sites.ALL).is_empty(), "Nothing else starts meanwhile")
	platform.browser.site_data = {"state": "ready", "total": 1, "sites": [list[3]]}
	poll(browser)
	check(labels(host).contains("s3.test") and not find(host, Sites.ALL).is_empty(), "The list is read again")

	# All sites: asked first, with what stays.
	platform.browser_commands.clear()
	click(host, Sites.ALL)
	text = labels(host)
	check(text.contains("清除所有网站的数据？") and text.contains("书签、已保存的密码和已添加的网盘不受影响"), "It says what stays: " + text)
	check(sent(platform, "clear_sites").is_empty(), "Asking clears nothing")
	click(host, History.CANCEL)
	check(sent(platform, "clear_sites").is_empty() and labels(host).contains("s3.test"), "Cancel goes back to the sites")
	click(host, Sites.ALL); click(host, History.CONFIRM)
	check(sent(platform, "clear_sites").size() == 1, "Confirming clears every site")
	platform.browser.site_data = {"state": "failed", "total": 0, "sites": []}
	poll(browser)
	check(labels(host).contains("无法读取网站数据"), "A failed read says so")

	# Closing the page ends the native reading.
	platform.browser_commands.clear()
	click(host, Browser.HISTORY)
	check(not browser.history.opened and sent(platform, "site_data") == [{"action": "site_data", "open": false, "window": 1.0}], "Closing stops the list: " + str(platform.browser_commands))

	# From the page settings; the popup makes way.
	platform.browser.site_data = {}
	poll(browser)
	host.depth_settings = true; host.settings_tab = host.GENERAL_TAB; host.refresh()
	check(not find(host, Sites.OPEN).is_empty() and host._tips[Sites.OPEN] == "各网站的 Cookie、登录状态和存储的文件", "The page settings lead there")
	click(host, Sites.OPEN)
	check(browser.history.mode == "sites" and browser.history.opened and not host.depth_settings, "It replaces the settings")
	check(menu.navigate_back() and not browser.history.opened, "Back closes it")
	platform.browser.page_notice = {"serial": 5, "kind": "site_data_failed", "count": 0}
	poll(browser)
	check(str(browser.download_notice.get("text", "")) == "无法清除网站数据", "A failed clear says so in the address bar")

	# Every language fits its buttons and lines.
	for language in I18n.ids():
		I18n.use(language)
		platform.browser.site_data = {"state": "ready", "total": 412, "sites": list}
		platform.library.history = [{"url": "https://h.test/", "title": "V"}]
		poll(browser)
		browser.toggle_overlay("history")
		if not browser.history.opened: browser.toggle_overlay("history")
		poll(browser); browser.refresh_windows()
		for target in [Sites.OPEN, History.HISTORY_CLEAR]:
			check(not _cut(host, target), language + " footer text is whole: " + _text(host, target))
		click(host, History.HISTORY_CLEAR)
		check(_inside(host), language + " history question fits: " + labels(host))
		click(host, History.CANCEL)
		click(host, Sites.OPEN); browser.refresh_windows()
		check(not _cut(host, Sites.ALL), language + " “Clear all” is whole: " + _text(host, Sites.ALL))
		click(host, Sites.TRASH + 1)
		check(not _cut(host, Sites.CLEAR + 1), language + " “Clear” is whole")
		click(host, Sites.ALL)
		check(_inside(host), language + " sites question fits: " + labels(host))
		click(host, History.CONFIRM); click(host, Browser.HISTORY)
	I18n.use("zh")

	print("Browser history and website data: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	menu.queue_free(); await process_frame
	quit(0 if failures.is_empty() else 1)

func _text(host: Node3D, target: int) -> String:
	for child in find(host, target).node.get_children():
		if child is Label3D: return child.text
	return ""
func _cut(host: Node3D, target: int) -> bool: return find(host, target).is_empty() or _text(host, target).contains("…") or _text(host, target).is_empty()
## The question's two texts stay on the panel, above its buttons.
func _inside(host: Node3D) -> bool:
	for child in host.get_children():
		if not child is Label3D or child.text.is_empty(): continue
		var box: AABB = child.get_aabb()
		if child.position.x + box.position.x < -0.60 or child.position.x + box.end.x > 0.86: return false
		if child.position.y + box.position.y < -0.17: return false
	return true
