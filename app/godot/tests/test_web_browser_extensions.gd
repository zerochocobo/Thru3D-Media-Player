extends SceneTree
## Firefox extensions: the toolbar's puzzle button opens the list, rows run, switch and remove them,
## and an install waits for the user's answer over the page.
const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://scripts/web_browser_panel.gd")
const History := preload("res://scripts/web_browser_history_panel.gd")
const Prompts := preload("res://scripts/web_browser_prompt_panel.gd")
const Extensions := preload("res://scripts/web_browser_extensions_panel.gd")
const Distribution := preload("res://scripts/distribution_channel.gd")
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
func caption(host: Node3D) -> String:
	for child in find(host, Browser.BASE + 3).node.get_children():
		if child is Label3D: return child.text
	return ""
func sent(platform: Fixture.Platform, action: String) -> Array:
	return platform.browser_commands.filter(func(item): return item.action == action)
func poll(browser: RefCounted) -> void:
	browser.next_poll = 0; browser.tick()
## Buttons of one overlay may touch but never cover each other.
func overlaps(host: Node3D) -> String:
	for a in host._buttons.size():
		for b in range(a + 1, host._buttons.size()):
			var shared: Rect2 = host._buttons[a].rect.grow(-0.001).intersection(host._buttons[b].rect.grow(-0.001))
			if shared.has_area(): return "%d/%d" % [host._buttons[a].target, host._buttons[b].target]
	return ""
static func extension(id: String, values: Dictionary = {}) -> Dictionary:
	return {"id": id, "name": id.capitalize(), "version": "1.2", "description": "What it does", "enabled": true,
		"blocked": "", "options": true, "action": true, "icon": ""}.merged(values, true)

func _initialize() -> void: run.call_deferred()
func run() -> void:
	I18n.use("zh")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	platform.browser.merge({"focused_window": 1, "tab_id": 11, "navigation": 2, "windows": [
		{"id": 1, "tab_id": 11, "navigation": 2, "url": "https://video.example.test/", "title": "Page", "active": true}]}, true)
	menu.web_video.address = "https://video.example.test/"; menu._activate(preload("res://scripts/web_video_home.gd").BASE + 1)
	poll(browser)
	var host: Node3D = browser.windows[1]; host.set_process(false)
	host.refresh()
	check(find(host, Extensions.TOOL).is_empty(), "A browser that reports no extensions (the PC version) has no button for them")

	# Nothing added yet: the button leads to the store.
	platform.browser.extensions = {"ready": true, "items": [], "ask": {}}
	poll(browser)
	check(not find(host, Extensions.TOOL).is_empty() and host._tips[Extensions.TOOL] == "扩展", "The toolbar has a named extensions button")
	click(host, Browser.PICK)
	check(find(host, Extensions.TOOL).is_empty() and not find(host, Browser.COPY).is_empty(), "While picking, copy takes its place")
	click(host, Browser.PICK)
	click(host, Extensions.TOOL)
	check(browser.history.opened and browser.history.mode == "extensions", "It opens the list on the extensions tab")
	check(not find(host, History.TAB_EXTENSIONS).is_empty() and not find(host, History.TAB_HISTORY).is_empty(), "History and downloads stay one tab away")
	check(overlaps(host).is_empty(), "Tabs and buttons keep apart: " + overlaps(host))
	platform.browser_commands.clear()
	click(host, Extensions.STORE)
	check(sent(platform, "extensions_store").size() == 1 and not browser.history.opened, "Get extensions opens the store page and closes the list")

	# A list with every kind of row.
	platform.browser.extensions.items = [extension("blocker"), extension("speed", {"action": false}), extension("quiet", {"action": false, "options": false}),
		extension("off", {"enabled": false, "action": false, "options": false}), extension("bad", {"enabled": false, "blocked": "blocked"}), extension("sixth")]
	poll(browser)
	click(host, Extensions.TOOL)
	check(labels(host).contains("Blocker") and labels(host).contains("1/2"), "Six extensions take two pages")
	check(overlaps(host).is_empty(), "Row buttons keep apart: " + overlaps(host))
	check(find(host, Extensions.RUN).enabled and find(host, Extensions.RUN + 1).enabled, "A row with a toolbar button or a settings page opens")
	check(not find(host, Extensions.RUN + 2).enabled and not find(host, Extensions.RUN + 3).enabled, "One without either, or switched off, does not")
	check(not find(host, Extensions.OPTIONS + 2).enabled and find(host, Extensions.OPTIONS + 1).enabled, "Settings only where the extension has some")
	check(not find(host, Extensions.SWITCH + 4).enabled and labels(host).contains("已被 Mozilla 屏蔽"), "A blocked one says so and cannot be switched on")
	check(find(host, Extensions.TRASH + 4).enabled, "It can still be removed")
	platform.browser_commands.clear()
	click(host, Extensions.SWITCH)
	var switched := sent(platform, "extension_enable")
	check(switched.size() == 1 and switched[0].id == "blocker" and switched[0].on == false, "The switch turns that extension off")
	check(browser.history.opened and not find(host, Extensions.RUN).enabled, "The row follows at once and the list stays")
	platform.browser.extensions.items[0].enabled = true; browser._status_raw = ""; poll(browser)

	# Removing takes two different presses.
	platform.browser_commands.clear()
	click(host, Extensions.TRASH + 1)
	check(sent(platform, "extension_remove").is_empty() and not find(host, Extensions.REMOVE + 1).is_empty(), "The trash can asks first")
	check(overlaps(host).is_empty(), "Remove and cancel keep apart: " + overlaps(host))
	click(host, Extensions.TRASH + 1)
	check(sent(platform, "extension_remove").is_empty() and find(host, Extensions.REMOVE + 1).is_empty(), "Pressing the same place again cancels")
	click(host, Extensions.TRASH + 1); click(host, History.BASE + 1)
	check(browser.extensions.removing.is_empty(), "Turning the page forgets the question")
	check(labels(host).contains("Sixth"), "The second page shows the rest")
	platform.browser_commands.clear()
	click(host, Extensions.RUN)
	check(sent(platform, "extension_run").size() == 1 and sent(platform, "extension_run")[0].id == "sixth", "A row on the second page runs its own extension")
	check(not browser.history.opened, "Running one shows its popup, not the list")
	click(host, Extensions.TOOL); click(host, Extensions.TRASH + 1); click(host, Extensions.REMOVE + 1)
	check(sent(platform, "extension_remove").size() == 1 and sent(platform, "extension_remove")[0].id == "speed", "Remove names the extension")
	click(host, Extensions.OPTIONS)
	check(sent(platform, "extension_options").size() == 1 and sent(platform, "extension_options")[0].id == "blocker", "Settings opens its own page")

	# Its page goes by its name.
	platform.browser.url = "moz-extension://1b2c/options.html"
	platform.browser.windows[0].merge({"url": "moz-extension://1b2c/options.html", "extension_page": "Blocker"}, true)
	poll(browser); browser.refresh_windows()
	check(caption(host) == "Blocker", "The address bar names the extension: " + caption(host))
	check(not find(host, Browser.BASE + 4).enabled, "An extension's page is not bookmarked")
	platform.browser.windows[0].erase("extension_page")

	# The install question.
	platform.browser.extensions.ask = {"id": 3, "kind": "install", "name": "Blocker", "permissions": ["tabs", "storage", "webRequest", "nativeMessaging"],
		"origins": ["<all_urls>"], "data": ["none"]}
	poll(browser)
	check(browser.dialog_open(1), "An install asks over the page")
	var text := labels(host)
	check(text.contains("添加“Blocker”？") and text.contains("读取和修改所有网站上的数据") and text.contains("查看标签页和浏览活动"), "It names the extension and what it may do: " + text)
	check(text.contains("其他：nativeMessaging") and not text.contains("storage") and not text.contains("向开发者"), "Harmless permissions stay out: " + text)
	platform.browser_commands.clear()
	click(host, Prompts.DONE)
	var answers := sent(platform, "extension_answer")
	check(answers.size() == 1 and int(answers[0].ask) == 3 and answers[0].allow == true, "Add allows it")
	check(not browser.dialog_open(1), "The dialog goes at once")
	for close in [Prompts.CANCEL, Prompts.CLOSE]:
		platform.browser.extensions.ask = {"id": 4 + close, "kind": "optional", "name": "Blocker", "permissions": [], "origins": ["*://*.example.com/*"], "data": []}
		browser._status_raw = ""; poll(browser)
		check(labels(host).contains("读取和修改 example.com 上的数据") and labels(host).contains("拒绝|"), "A later request names its site and can be denied")
		platform.browser_commands.clear()
		click(host, close)
		check(sent(platform, "extension_answer").size() == 1 and sent(platform, "extension_answer")[0].allow == false, "Cancel and close refuse")

	# The words.
	check(Extensions.host_of("*://*/*").is_empty() and Extensions.host_of("https://*/*").is_empty() and Extensions.host_of("*://*.a.test/x/*") == "a.test", "Match patterns read as sites")
	var many := Extensions.lines({"origins": ["*://a.test/*", "*://*.a.test/*", "*://b.test/*", "*://c.test/*", "*://d.test/*"], "permissions": [], "data": ["searchTerms"]})
	check(many == ["读取和修改 a.test, b.test, c.test +1 上的数据", "向开发者发送数据"], "Long site lists are counted: " + str(many))
	check(Extensions.lines({}) == ["不需要特殊权限"], "Nothing to worry about is said too")
	# The icon arrives as raw pixels: header, then one half-transparent and one solid pixel.
	var icon := ProjectSettings.globalize_path("user://extension_icon.t3di")
	var raw := FileAccess.open(icon, FileAccess.WRITE)
	raw.store_buffer("T3DI".to_ascii_buffer())
	for number: int in [2, 1, 2]: raw.store_32(number)
	raw.store_buffer(PackedByteArray([0x11, 0x22, 0x33, 0x80, 0xFE, 0xDC, 0xBA, 0xFF])); raw.close()
	var drawn: Texture2D = browser.library.preview({"preview_path": icon})
	check(drawn != null and drawn.get_size() == Vector2(2, 1), "An extension's icon loads")
	if drawn: check(drawn.get_image().get_pixel(0, 0).to_html() == "11223380" and drawn.get_image().get_pixel(1, 0).to_html() == "fedcbaff", "Its colours and transparency stay as they were")
	DirAccess.remove_absolute(icon)
	check(browser.library.preview({"preview_path": icon + ".missing.t3di"}) == null, "No file, no icon")

	# Every language fits: the panel's own words are never cut short.
	var every := {"id": 90, "kind": "install", "name": "Blocker", "origins": ["<all_urls>"], "data": ["searchTerms"], "permissions": []}
	for group in Extensions.GROUPS: every.permissions.append(group[0][0])
	for language in I18n.ids():
		I18n.use(language)
		platform.browser.extensions.ask = {}
		platform.browser.extensions.items = [extension("blocker"), extension("bad", {"enabled": false, "blocked": "blocked"}),
			extension("old", {"enabled": false, "blocked": "incompatible"})]
		browser._status_raw = ""; poll(browser)
		if not browser.history.opened: browser.toggle_overlay("extensions")
		browser.extensions.removing = "blocker"; browser.refresh_windows()
		var cut := Array(labels(host).split("|")).filter(func(line): return line.contains("…"))
		check(cut.is_empty(), language + " fits the list: " + str(cut))
		browser.history.reset()
		for kind in ["install", "update", "optional"]:
			every.kind = kind; every.id += 1
			platform.browser.extensions.ask = every.duplicate(true)
			browser._status_raw = ""; poll(browser)
			var dialog := labels(host)
			# The page's own address may be cut; the dialog follows it.
			dialog = dialog.substr(dialog.find(Extensions.heading(kind).get_slice("%s", 0) if not Extensions.heading(kind).begins_with("%s") else "Blocker"))
			cut = Array(dialog.split("|")).filter(func(line): return line.contains("…"))
			check(cut.is_empty() and dialog.contains(I18n.t("Send data to its developer")), language + " fits the " + kind + " question: " + str(cut))
	I18n.use("zh")

	# One-off results in the address bar.
	platform.browser.extensions.ask = {}
	platform.browser.page_notice = {"serial": 9, "kind": "extension_added", "count": 0}
	poll(browser); browser.refresh_windows()
	check(caption(host) == "扩展已添加", "A finished install is announced: " + caption(host))
	for kind in ["extension_network", "extension_damaged", "extension_blocked", "extension_incompatible", "extension_failed"]:
		check(Browser.PAGE_NOTICES.has(kind), "Every reason has words: " + kind)

	# PICO's mainland store has the same entry, with and without anything installed.
	ProjectSettings.set_setting(Distribution.KEY, "pico_cn_store")
	platform.browser.extensions.items = []; poll(browser); browser.refresh_windows()
	click(host, Extensions.TOOL)
	check(not find(host, Extensions.STORE).is_empty(), "The mainland store package offers Mozilla's store too")
	var opened := sent(platform, "extensions_store").size()
	click(host, Extensions.STORE)
	check(sent(platform, "extensions_store").size() == opened + 1, "It opens there as well")
	platform.browser.extensions.items = [extension("kept")]; poll(browser); browser.refresh_windows()
	click(host, Extensions.TOOL)
	check(not find(host, Extensions.TRASH).is_empty() and not find(host, Extensions.STORE).is_empty(), "Its extensions are managed like any other package's")
	ProjectSettings.set_setting(Distribution.KEY, "standard")
	menu.free(); platform.free(); await process_frame
	for failure in failures: push_error(failure)
	print("Web browser extensions: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
