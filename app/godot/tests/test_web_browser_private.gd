extends SceneTree
## Private windows: how they are opened, told apart and kept apart from the ordinary ones.
const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://scripts/web_browser_panel.gd")
const History := preload("res://scripts/web_browser_history_panel.gd")
const Home := preload("res://scripts/web_video_home.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const I18n := preload("res://scripts/i18n.gd")

var failures: Array[String] = []
var checks := 0
var platform: Fixture.Platform
var browser: RefCounted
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
func sent(action: String) -> Array:
	return platform.browser_commands.filter(func(item): return item.action == action)
func poll() -> void:
	browser.next_poll = 0; browser.saved_poll = 0; browser._saved_raw = ""; browser.tick()
func surface(node: MeshInstance3D) -> Color: return node.material_override.get_shader_parameter("surface_color")
func overlaps(host: Node3D) -> String:
	for a in host._buttons.size():
		for b in range(a + 1, host._buttons.size()):
			var pair: Array = [host._buttons[a].target, host._buttons[b].target]
			# The page itself lies under its grips; the library's sidebar is not the home row's.
			if pair.has(Browser.WEB) or pair[0] == pair[1] or pair.any(func(target): return target < Home.BASE): continue
			var shared: Rect2 = host._buttons[a].rect.grow(-0.001).intersection(host._buttons[b].rect.grow(-0.001))
			if shared.has_area(): return "%d/%d" % [host._buttons[a].target, host._buttons[b].target]
	return ""
func window(id: int, tab: int, url: String, secret: bool) -> Dictionary:
	return {"id": id, "tab_id": tab, "navigation": 1, "url": url, "title": "", "active": true, "private": secret, "start_page": url == "about:blank"}
func tab(id: int, window_id: int, url: String, secret: bool) -> Dictionary:
	return {"id": id, "window": window_id, "url": url, "title": "", "private": secret}
func show_state(windows: Array, tabs: Array, focused: int) -> void:
	var front: Dictionary = windows.filter(func(item): return item.id == focused)[0]
	platform.browser.merge(front, true); platform.browser.erase("id")
	platform.browser.merge({"focused_window": focused, "windows": windows, "tab_list": tabs}, true)
	poll()
	for item in browser.windows.values(): item.set_process(false)

func _initialize() -> void: run.call_deferred()
func run() -> void:
	I18n.use("zh")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	platform = Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	browser = menu.web_browser
	check(find(menu, Home.PRIVATE).is_empty(), "A browser without private windows (the PC version) offers none")
	platform.browser.merge({"private_windows": true, "max_windows": 3}, true); poll(); menu.refresh()
	var mark := find(menu, Home.PRIVATE)
	check(not mark.is_empty() and menu._tips[Home.PRIVATE].begins_with("隐私窗口\n不保留浏览历史"), "The browser home offers one, and says what it does")
	check(overlaps(menu).is_empty(), "The home row keeps its buttons apart: " + overlaps(menu))

	# From the home row: a window of its own, then the browser as it was.
	platform.browser.erase("windows"); platform.browser.url = ""
	poll()
	click(menu, Home.PRIVATE)
	check(sent("new_private_window").size() == 1 and platform.actions == ["resume"], "A private window opens, beside the pages left open: " + str(platform.browser_commands) + str(platform.actions))
	var ordinary := "https://video.example.test/"
	var secret := "https://secret.example.test/"
	show_state([window(1, 11, ordinary, false), window(2, 21, "about:blank", true)], [tab(11, 1, ordinary, false), tab(21, 2, "about:blank", true)], 2)
	var open: Node3D = browser.windows[1]
	var host: Node3D = browser.windows[2]
	check(browser.is_private(2) and not browser.is_private(1), "Windows know their kind")

	# The mask, the tint, the name.
	check(find(open, Browser.PRIVATE_MARK).is_empty() and not find(host, Browser.PRIVATE_MARK).is_empty(), "Only the private one wears the mask")
	check(host._tips[Browser.PRIVATE_MARK].contains("清除 Cookie 和登录状态"), "The mask explains itself")
	check(labels(host).contains("隐私窗口|"), "Its empty tab is not just a new tab")
	check(surface(host._backdrop) == UiTheme.private_tint(host.PANEL), "Its start page is tinted")
	var frames := func(item: Node3D) -> Array: return item._pointer_panels.filter(func(panel): return is_instance_valid(panel) and panel.has_meta("browser_header")).map(surface)
	check(frames.call(host) == [UiTheme.private_tint(host.PANEL)] and frames.call(open) == [open.PANEL], "Its frame is tinted, the ordinary one is not")
	check(overlaps(host).is_empty(), "The bar keeps apart with the mask: " + overlaps(host))
	platform.browser_commands.clear()
	click(host, Browser.PRIVATE_MARK)
	check(platform.browser_commands.is_empty(), "The mask does nothing when pressed")

	# Extensions stay out of it.
	platform.browser.extensions = {"ready": true, "ask": {}, "items": []}
	poll(); browser.refresh_windows()
	check(not find(open, browser.extensions.TOOL).is_empty() and find(host, browser.extensions.TOOL).is_empty(), "No extensions button in a private window")
	click(host, Browser.HISTORY)
	check(find(host, History.TAB_EXTENSIONS).is_empty() and not find(host, History.TAB_HISTORY).is_empty(), "Nor their tab")
	# Its downloads are its own.
	platform.browser.downloads = [{"id": 1, "name": "secret.zip", "state": "done", "private": true}, {"id": 2, "name": "open.zip", "state": "running", "private": false}]
	poll()
	click(host, History.TAB_DOWNLOADS)
	check(labels(host).contains("secret.zip") and not labels(host).contains("open.zip"), "A private window lists its own downloads")
	click(host, Browser.HISTORY)

	# The tab page: another private window, and only windows of the same kind to join.
	click(host, Browser.BASE + 7)
	check(find(host, Browser.PRIVATE_WINDOW).get("enabled", false) and find(host, Browser.BASE + 17).get("enabled", false), "Both kinds of window can be opened")
	check(find(host, Browser.BASE + 16).is_empty(), "It cannot be merged into an ordinary window")
	check(not find(host, Browser.BASE + 210).get("enabled", true), "Nor can its only tab be moved")
	check(overlaps(host).is_empty(), "The tab page keeps apart: " + overlaps(host))
	platform.browser_commands.clear()
	click(host, Browser.PRIVATE_WINDOW)
	check(sent("new_private_window").size() == 1, "It opens another private window")
	show_state([window(1, 11, ordinary, false), window(2, 21, secret, true), window(3, 31, secret, true)],
		[tab(11, 1, ordinary, false), tab(21, 2, secret, true), tab(22, 2, secret, true), tab(31, 3, secret, true)], 2)
	check(browser.peers(2) == [3] and browser.peers(1) == [], "Private windows are each other's peers")
	click(host, Browser.BASE + 7)
	check(not find(host, Browser.BASE + 16).is_empty() and overlaps(host).is_empty(), "Two private windows can be merged " + overlaps(host))
	click(host, Browser.BASE + 210)
	check(not find(host, Browser.WINDOW_TARGET + 3).is_empty() and find(host, Browser.WINDOW_TARGET + 1).is_empty(), "The ordinary window is no place for a private tab")
	browser.action(Browser.WINDOW_TARGET + 1)
	check(sent("move_tab").is_empty(), "Not even when asked for")
	show_state([window(2, 21, secret, true)], [tab(21, 2, secret, true), tab(22, 2, secret, true)], 2)
	browser.window_action = {"command": "move_tab", "tab": 21}; browser.tabs_open = true; browser.refresh_windows()
	check(labels(host).contains("新建隐私窗口|"), "A tab taken out of it gets a private window: " + labels(host))
	browser.window_action = {}; browser.tabs_open = false

	# Leaving: the home row returns to it, without its page's name; the address goes with the window.
	platform.browser.title = "Secret title"; platform.browser.url = secret; platform.browser.native_supported = true
	poll()
	browser._begin_handoff()
	check(browser.handoff_context.get("private", false) and menu.web_video.address == secret, "The handoff knows it is private")
	var report: Dictionary = browser._failure({"private": true, "origin": secret}, "x", {}).report
	check(report.get("site") == "private" and not str(report).contains("secret"), "A failure report never names the site: " + str(report))
	check(str(browser._failure({"origin": ordinary}, "x", {}).report).contains("video.example.test") or browser._failure({"origin": "https://a.example.com/"}, "x", {}).report.site == "a.example.com", "An ordinary one does")
	browser._user_cancel_handoff()
	platform.browser.merge({"bilibili_beta_available": true, "videos": [{"playing": true, "playback": {"frames": 1}}]}, true)
	poll(); browser._next_media_diagnostic = 0; browser._record_webpage_playback()
	check(browser._next_media_diagnostic == 0, "Its playback is not recorded by site")
	platform.browser.erase("bilibili_beta_available"); platform.browser.videos = []; poll()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	browser.close(); menu.refresh()
	check(labels(menu).contains("隐私窗口") and not labels(menu).contains("Secret title") and menu._tips[Home.BASE + 2] == "隐私窗口", "The home row does not name the page: " + labels(menu))
	platform.browser_commands.clear()
	click(menu, Home.PRIVATE)
	check(sent("new_private_window").is_empty() and sent("focus") == [{"action": "focus", "window": 2.0}], "It returns to the window there is: " + str(platform.browser_commands))
	show_state([window(1, 11, ordinary, false)], [tab(11, 1, ordinary, false)], 1)
	check(menu.web_video.address.is_empty(), "With the last private window its address leaves the home field")

	# Every language fits.
	platform.browser.logins = []
	for language in I18n.ids():
		I18n.use(language)
		show_state([window(1, 11, ordinary, false), window(2, 21, secret, true), window(3, 31, secret, true)],
			[tab(11, 1, ordinary, false), tab(21, 2, secret, true), tab(31, 3, secret, true)], 2)
		platform.browser.network_capture_available = true; platform.browser.windows[1].network_capture_available = true
		poll(); browser.tabs_open = true; browser.refresh_windows()
		check(overlaps(host).is_empty(), language + " tab page keeps apart: " + overlaps(host))
		for item in [[Browser.PRIVATE_WINDOW, "New private window"], [Browser.BASE + 16, "Merge into…"], [Browser.BASE + 15, "Media detection on this site"]]:
			var text := ""
			for child in find(host, item[0]).node.get_children():
				if child is Label3D: text = child.text
			check(text.begins_with(I18n.t(item[1])), language + " text is whole: " + text)
		browser.tabs_open = false
	I18n.use("zh")

	print("Private browser windows: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	menu.queue_free(); await process_frame
	quit(0 if failures.is_empty() else 1)
