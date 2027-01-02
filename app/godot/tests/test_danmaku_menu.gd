extends SceneTree
## Danmaku from an API as the viewer meets it, in both layouts: the first row of the player's panel,
## the page where a source is picked, and Settings > Video > Danmaku with the service's address.
const Player := preload("res://scripts/modern_ui/player.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Host := preload("res://scripts/bilibili_danmaku.gd")
const Api := preload("res://scripts/danmaku_api.gd")
const Source := preload("res://scripts/danmaku_panel.gd")
const Form := preload("res://scripts/danmaku_form.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const I18n := preload("res://scripts/i18n.gd")
const PORT := 18939

class Platform extends "res://tests/test_dlna_menu.gd".Platform:
	func media_local_browse(_path: String) -> int: return 0

var service = preload("res://tests/test_danmaku_api.gd").Service.new()
var errors := 0
var host: Node
var api: Node
var config := ConfigFile.new()
var at := ""

func check(ok: bool, message: String) -> void:
	if ok: return
	push_error(at + message)
	errors += 1

func _initialize() -> void: run.call_deferred()

func settle() -> void:
	var until := Time.get_ticks_msec() + 6000
	await process_frame
	while Time.get_ticks_msec() < until and (api.busy() or api.testing()):
		service.serve()
		await process_frame

func button(menu: Node3D, target: int) -> Dictionary:
	for item: Dictionary in menu._buttons:
		if item.target == target: return item
	return {}

func written(node: Node, text: String) -> bool:
	if node is Label3D and node.is_visible_in_tree() and text in node.text: return true
	return node.get_children().any(func(child): return written(child, text))

func numbered(count: int, pattern: String) -> Array: return range(1, count + 1).map(func(index): return pattern % index)

func run() -> void:
	I18n.use("zh")
	check(service.start(PORT), "The test service listens")
	service.animes = [{"animeTitle": "庆余年 第二季(2024)【电视剧】from tencent", "titles": numbered(36, "【qq】 第%d集")}, {"animeTitle": "庆余年 第二季(2024)【电视剧】from iqiyi", "titles": numbered(36, "【qiyi】 %02d")},
		{"animeTitle": "庆余年(2019)【电视剧】from tencent", "titles": numbered(120, "【qq】 第%d集")}, {"animeTitle": "庆余年特辑(2021)【综艺】from youku", "titles": numbered(12, "【youku】 第%d期上：幕后")},
		{"animeTitle": "庆余年大电影(2025)【电影】from imgo", "titles": ["【imgo】 正片"]}]
	host = Host.new()
	api = host.api
	api.store = "user://test_danmaku_menu.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(api.store))
	root.add_child(host)
	for layout in ["classic", "modern"]:
		at = layout + ": "
		await service_page(layout)
		await panel(layout)
	host.free()
	print("Danmaku menus: %d failures" % errors)
	quit(int(errors != 0))

func open_film(name: String) -> void:
	host.eligible = true
	service.asked.clear()
	api.begin({"name": name}, "smb://nas/tv/" + name.uri_encode())
	host.enabled = false

## Settings, with no film open.
func service_page(layout: String) -> void:
	var platform := Platform.new()
	var menu := Library.new()
	menu.ui_prefs.layout = layout
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.danmaku_form.player = host
	menu.settings_provider = func(): return host.preferences()
	menu.setting_changed.connect(func(key, value): host.setting(key, value, config); menu.refresh())
	host.eligible = false
	api.configure("", false)
	api.reset()
	menu._activate(Library.NAV_BASE + Library.Section.SETTINGS)
	menu._activate_settings_tab(Library.VIDEO_TAB) if menu.has_method("_activate_settings_tab") else menu.open_settings_page("danmaku")
	menu.open_settings_page("danmaku")
	var rows: Array = menu._danmaku_rows(host.preferences())
	check(menu.settings_page == "danmaku" and rows.size() >= 8 and written(menu, "LogVar") and written(menu, "未填写"), "The page is there without a film")
	host.setting("danmaku_density", 2, config); host.setting("danmaku_transparency", 40.0, config)
	check(host.density == 2 and host.transparency == 40.0 and config.get_value("danmaku", "density") == 2, "Its choices work without a film")
	menu.open_settings_page(Form.PAGE)
	var form: RefCounted = menu.danmaku_form
	check(form.shown() and written(menu, "整段地址") and written(menu, Form.EXAMPLE) and written(menu, "支持 LogVar"), "One field for the whole address")
	check(button(menu, Form.REMOVE).is_empty() and not button(menu, Form.SUBMIT).is_empty(), "Nothing to remove yet")
	menu._activate(Form.SUBMIT)
	check(not form.status.is_empty() and not api.testing(), "An empty address is not tested")
	# What people type or paste, down to one key at a time.
	for case in [["https://api.example.org/123456", "https://api.example.org/123456"], ["api.example.org/123456", "https://api.example.org/123456"], ["192.168.1.5", "http://192.168.1.5:9321"],
			["192.168.1.5/tok", "http://192.168.1.5:9321/tok"], ["192.168.1.5:8080/tok", "http://192.168.1.5:8080/tok"], ["http://nas/tok", "http://nas/tok"], ["nas", "http://nas:9321"],
			["http://1.2.3.4:9321/tok/", "http://1.2.3.4:9321/tok"], ["https://dm.example.org/tok/api/v2/match", "https://dm.example.org/tok"], ["a b", ""], ["", ""]]:
		check(Form.complete(case[0]) == case[1], "%s became %s" % [case[0], Form.complete(case[0])])
	form.address = ""; form.system_keyboard = false
	menu.refresh()
	if not button(menu, Form.KEY).is_empty():
		for spec in [[1, 5], [3, 7], [3, 8], [3, 9], [0, 0]]: menu._activate(Form.KEY + spec[0] * 10 + spec[1])
		check(form.address == "y-:/1" and written(menu, "y-:/1"), "The keys hold what an address needs: " + form.address)
	for case in [["http://1.2.3.4/tok", true], ["192.168.1.5", false], ["https://1.2.3.4", false]]:
		form.address = case[0]
		menu.refresh()
		check(written(menu, "http 可以用，但没有加密") == case[1], "http outside the home says it is not encrypted: " + str(case))
	# Only an address that answers is kept.
	form.address = "127.0.0.1:%d/tok" % PORT
	# Building the menu is one long frame, which a request started in it would count as waiting.
	for frame in 2: await process_frame
	service.replies = {"search": [[401, ""]]}
	menu._activate(Form.SUBMIT)
	check(api.testing() and written(menu, "测试中"), "The test is under way")
	await settle()
	check(api.address.is_empty() and form.shown() and form.address.ends_with("/tok") and "地址是否完整" in form.status, "A refused address is not saved: " + form.status)
	menu._activate(Form.SUBMIT)
	await settle()
	check(api.address == "http://127.0.0.1:%d/tok" % PORT and api.automatic and host.enabled and menu.settings_page == "danmaku", "A working one is saved, switched on, and the page returns")
	check(written(menu, "127.0.0.1") and not written(menu, "/tok"), "The page names the server without what follows it")
	host.setting("danmaku_api_auto", false, config)
	check(not api.automatic and api.address != "", "Automatic loading is its own switch")
	menu.open_settings_page(Form.PAGE)
	check(form.address == api.address and form.address.ends_with("/tok"), "The saved address is filled in")
	menu._activate(Form.SUBMIT)
	await settle()
	check(not api.automatic, "Saving again leaves the switch alone")
	menu.open_settings_page(Form.PAGE)
	menu._activate(Form.REMOVE)
	check(api.address.is_empty() and menu.settings_page == "danmaku", "Remove")
	host.setting("danmaku_api", {"url": "http://127.0.0.1:%d" % PORT, "on": false}, config)
	menu.close_settings_page()
	check(menu.settings_page.is_empty(), "Back to the tab")
	menu.free(); platform.free()

func panel(layout: String) -> void:
	var asked := []
	api.forget(false)
	open_film("庆余年.S02E03.mkv")
	var menu := Player.new()
	menu.ui_prefs.layout = layout
	root.add_child(menu)
	var state := Demo.video_state()
	menu.state_provider = func(): return state.merged({"danmaku": host.snapshot(), "danmaku_transparency": 0.0}, true)
	menu.danmaku_panel.player = host
	menu.setting_requested.connect(func(key, value): asked.append([key, value]); host.setting(key, value, config))
	menu.show(); menu.refresh()
	menu._danmaku_open = true; menu.refresh()
	var page: RefCounted = menu.danmaku_panel
	check(written(menu, "还没有加载弹幕") and not button(menu, Source.ACT).is_empty() and not button(menu, Source.CHANGE).is_empty(), "A film with nothing loaded")
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": service.first + 2, "animeTitle": "庆余年 第二季(2024)【电视剧】from tencent", "episodeTitle": "【qq】 第3集"}]}
	menu._activate(Source.ACT)
	await settle(); menu.refresh()
	check(host.enabled and api.phase() == "loaded" and written(menu, "庆余年 第二季") and button(menu, Source.ACT).is_empty(), "Matching shows what is loaded, on the same panel")
	# Another source: searched by itself, a show, then the episode.
	menu._activate(Source.CHANGE)
	await settle(); menu.refresh()
	check(page.opened and page.query == "庆余年" and service.asked.back()[0] == "search" and api.shows.size() == 5, "The page has already searched")
	check(not button(menu, Source.FIRST + 3).is_empty() and button(menu, Source.FIRST + 4).is_empty() and button(menu, Source.FIRST).base_color == menu.SELECTED, "Four shows, the loaded one marked")
	menu._activate(Source.FIRST + 1)
	check(page.show == 1 and button(menu, Source.FIRST + 2).base_color == menu.SELECTED and not button(menu, Source.FIRST + 35).is_empty(), "All its episodes, this film's marked")
	check(menu.navigate_back() and page.opened and page.show < 0, "Back to the shows")
	menu._activate(Source.FIRST + 2)
	check(page.show == 2 and page.page == 0 and not button(menu, Source.NEXT).is_empty(), "A long show has pages")
	menu._activate(Source.NEXT)
	check(page.page == 1 and button(menu, Source.FIRST).node.get_child(0).text == "51", "The next page goes on counting")
	menu._activate(Source.BACK)
	menu._activate(Source.FIRST + 1)
	menu._activate(Source.FIRST + 2)
	await settle(); menu.refresh()
	check(not page.opened and menu._danmaku_open and api.source.from == "iqiyi" and api.source.episode == 3, "Picking returns to the panel with it loaded")
	# The next episode needs nothing.
	open_film("庆余年.S02E04.mkv"); host.enabled = true; api.automatic = true
	api.match_video()
	await settle(); menu.refresh()
	check(api.source.get("from", "") == "iqiyi" and api.source.episode == 4 and written(menu, "爱奇艺"), "The next episode follows")
	menu._activate(Source.CHANGE)
	await settle(); menu.refresh()
	menu._activate(Source.LATER); menu._activate(Source.LATER)
	check(api.offset == 2 and page.opened, "The delay")
	menu._activate(Source.RESET)
	check(api.offset == 0, "And back")
	menu._activate(Source.RESTORE)
	await settle(); menu.refresh()
	check(not page.opened and not api.has_selection(), "Matching again forgets the choice")
	# A film of one entry loads with one press; a film change closes the page.
	menu._activate(Source.CHANGE)
	await settle()
	page.page = 1; menu.refresh()
	menu._activate(Source.FIRST)
	await settle(); menu.refresh()
	check(api.source.get("name") == "庆余年大电影" and not page.opened, "A single entry is loaded at once")
	menu._activate(Source.CHANGE)
	open_film("Other.mkv"); menu.refresh()
	check(not page.opened, "Another film closes the page")
	# A film nobody named: what was searched before, one press from being searched again, and each can be dropped.
	menu._reset_navigation(); menu._danmaku_open = true
	api.forget_searches(false)
	for text in ["一", "二", "三", "四", "庆余年", "长安"]: api._note_search(text)
	open_film("")
	menu.refresh(); menu._activate(Source.CHANGE)
	await settle(); menu.refresh()
	check(page.opened and page.query == "长安" and not page.recent and not button(menu, Source.RECENT).is_empty(), "The last search is there, the others behind a button")
	menu._activate(Source.RECENT)
	check(page.recent and written(menu, "庆余年") and not button(menu, Source.FIRST + 3).is_empty() and button(menu, Source.FIRST + 4).is_empty() and not button(menu, Source.NEXT).is_empty(), "The earlier searches, in pages")
	check(menu._tips.get(Source.RECENT, "") == "最近搜索" and menu._tips.get(Source.DROP, "") == "移除记录", "Both icons say what they are")
	menu._activate(Source.NEXT)
	menu._activate(Source.DROP + 1)
	check(api.searches.size() == 5 and not api.searches.any(func(row): return row.text == "一") and page.recent, "The one pressed is dropped")
	menu._activate(Source.PREV)
	menu._activate(Source.FIRST + 1)
	await settle(); menu.refresh()
	check(page.query == "庆余年" and not page.recent and api.shows.size() >= 5 and api.searches[0].text == "庆余年" and api.searches.size() == 5, "Pressing one searches it")
	menu._activate(Source.RECENT)
	check(menu.navigate_back() and page.opened and not page.recent, "Back to what was found")
	menu._activate(Source.RECENT)
	while not api.searches.is_empty(): menu._activate(Source.DROP)
	check(not page.recent and page.opened and button(menu, Source.RECENT).is_empty(), "Without any the button goes")
	# An offer, a failure and a hidden film.
	menu._reset_navigation(); menu._danmaku_open = true
	service.matched = {"success": true, "isMatched": true, "matches": [{"episodeId": service.first + 2, "animeTitle": "庆余年 第二季(2024)【电视剧】from tencent", "episodeTitle": "【qq】 第3集"}]}
	open_film("Joy.of.Life.S02E03.mkv")
	api.match_video()
	await settle(); menu.refresh()
	check(api.phase() == "suggest" and written(menu, "是这部吗"), "An offer is a question on the panel")
	menu._activate(Source.ACT)
	await settle(); menu.refresh()
	check(api.phase() == "loaded", "Taking it loads it")
	service.matched = {}
	if layout == "classic": service.animes.append({"animeTitle": "奔跑吧 第9季(2025)【综艺】from 360", "titles": ["【qq】 第3期上：甲", "【qq】 第3期下：乙"]})
	open_film("奔跑吧 第九季 第3期.mp4")
	api.match_video()
	await settle(); menu.refresh()
	check(api.phase() == "missed" and written(menu, "找到几个相近的") and written(menu, "选一个"), "Several that are close are the viewer's to pick")
	menu._activate(Source.CHANGE)
	check(page.opened and page.query == "奔跑吧" and api.shows.size() == 1 and not button(menu, Source.FIRST).is_empty(), "They are already listed")
	menu._reset_navigation(); menu._danmaku_open = true
	service.replies = {"match": [[401, ""]]}
	open_film("Failing.S02E03.mkv")
	api.match_video()
	await settle(); menu.refresh()
	check(api.phase() == "failed" and not button(menu, Source.ACT).is_empty(), "A failure can be tried again from the panel")
	service.matched = {}
	api.begin({"name": "庆余年.S02E05.mkv"}, "cloud://hidden115-1/a.mkv")
	service.asked.clear()
	menu._activate(Source.CHANGE)
	await settle(); menu.refresh()
	check(page.opened and service.asked.is_empty() and page.query == "庆余年", "A hidden film is not searched until asked")
	menu._activate(Source.FIND)
	await settle()
	check(service.asked.size() == 1, "Asked")
	menu._reset_navigation(); menu._danmaku_open = true; menu.refresh()
	asked.clear()
	menu._activate(Source.SWITCH)
	check(asked == [["danmaku_api_auto", not api.automatic]] or asked == [["danmaku_api_auto", api.automatic]], "The API switch: " + str(asked))
	menu._activate(Source.ENTRY)
	check(asked.back() == ["danmaku_settings", "danmaku"], "The API row opens its settings")
	api.configure("", false); menu.refresh()
	check(written(menu, "还没有设置弹幕服务"), "Without a service the row says so")
	menu._activate(Source.ACT)
	check(asked.back() == ["danmaku_settings", "danmaku_service"], "And leads to the address")
	menu.free()
	api.reset()
