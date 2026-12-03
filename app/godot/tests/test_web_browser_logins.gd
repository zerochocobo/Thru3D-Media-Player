extends SceneTree
## Saved passwords: Gecko's "save password?" opens as a dialog with Never/Not now/Save, several
## saved accounts open as a list, and the settings popup turns offering off and deletes saved logins.
const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://scripts/web_browser_panel.gd")
const Prompts := preload("res://scripts/web_browser_prompt_panel.gd")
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
	browser.next_poll = 0; browser.tick()

func _initialize() -> void: run.call_deferred()
func run() -> void:
	I18n.use("zh")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	platform.browser.merge({"focused_window": 1, "tab_id": 11, "navigation": 2, "login_offer": true, "logins": [], "windows": [
		{"id": 1, "tab_id": 11, "navigation": 2, "url": "https://shop.example.test/login", "active": true}]}, true)
	menu.web_video.address = "https://shop.example.test/login"; menu._activate(preload("res://scripts/web_video_home.gd").BASE + 1)
	poll(browser)
	var host: Node3D = browser.windows[1]; host.set_process(false)
	# Save password? The sent login stays on the tab through the page's redirect.
	platform.browser.windows[0].login_offer = {"id": 7, "update": false, "site": "shop.example.test", "username": "ann"}
	poll(browser)
	check(browser.dialog_open(1), "The save question shows over the page")
	var text := labels(host)
	check(text.contains("保存 shop.example.test 的密码？") and text.contains("用户名：ann"), "It names the site and the user, never the password: " + text)
	check(not find(host, Prompts.NEVER).is_empty() and not find(host, Prompts.CANCEL).is_empty() and find(host, Prompts.DONE).get("base_color") == host.ACCENT, "Never, Not now and Save, Save highlighted")
	for target in [Prompts.NEVER, Prompts.CANCEL, Prompts.DONE]:
		check(find(host, target).rect.size.x >= 0.2, "Each answer is wide enough to aim at")
	check(not find(host, Browser.LOGIN_OFFER).is_empty(), "A lock waits on the toolbar while the login is held")
	platform.browser_commands.clear()
	click(host, Prompts.CANCEL)
	check(not browser.dialog_open(1) and sent(platform, "login_offer").is_empty(), "Not now only closes the dialog")
	platform.browser.windows[0].url = "https://shop.example.test/account"; poll(browser)
	check(not browser.dialog_open(1) and not find(host, Browser.LOGIN_OFFER).is_empty(), "After the redirect the lock is still there, the dialog stays closed")
	click(host, Browser.LOGIN_OFFER)
	check(browser.dialog_open(1), "The lock opens the dialog again")
	click(host, Prompts.DONE)
	var answer := sent(platform, "login_offer")
	check(answer.size() == 1 and answer[0].response == "save" and int(answer[0].offer) == 7 and int(answer[0].tab) == 11, "Save stores the held login")
	check(not browser.dialog_open(1) and find(host, Browser.LOGIN_OFFER).is_empty(), "Saving clears the dialog and the lock")
	platform.browser.windows[0].login_offer = {"id": 8, "update": true, "site": "shop.example.test", "username": "ann"}
	poll(browser)
	check(labels(host).contains("更新 shop.example.test 的密码？"), "A changed password asks to update")
	platform.browser_commands.clear()
	click(host, Prompts.NEVER)
	answer = sent(platform, "login_offer")
	check(answer.size() == 1 and answer[0].response == "never" and int(answer[0].offer) == 8, "Never tells the browser to stop asking on this site")
	platform.browser.windows[0].login_offer = {}
	# Several saved accounts: a list of user names.
	platform.browser.windows[0].prompt = {"id": 9, "kind": "login_select", "title": "shop.example.test", "message": "", "items": [
		{"id": "0", "label": "ann", "selected": false, "disabled": false, "group": false, "depth": 0, "icon": "lock"},
		{"id": "1", "label": "bob", "selected": false, "disabled": false, "group": false, "depth": 0, "icon": "lock"}]}
	poll(browser)
	check(labels(host).contains("选择账号") and not find(host, Prompts.ROW + 1).is_empty(), "Accounts list under a heading")
	platform.browser_commands.clear()
	click(host, Prompts.ROW + 1)
	answer = sent(platform, "prompt")
	check(answer.size() == 1 and answer[0].ids == ["1"], "Choosing an account answers with its index")
	platform.browser.windows[0].prompt = {}
	# Settings: the offer switch and the saved list.
	platform.browser.logins = [{"guid": "g1", "site": "shop.example.test", "username": "ann"}, {"guid": "g2", "site": "mail.example.test", "username": "bob"}]
	poll(browser)
	click(host, Browser.BASE + 17)
	check(host.depth_settings and labels(host).contains("提示保存密码") and labels(host).contains("已保存 · 2"), "Settings show the offer switch and how many are saved")
	click(host, Prompts.MANAGE)
	check(not host.depth_settings and browser.dialog_open(1), "The saved list replaces the settings popup")
	check(labels(host).contains("shop.example.test · ann") and not find(host, Prompts.DONE).enabled, "Saved logins list by site and user; Delete waits for a tick")
	platform.browser_commands.clear()
	click(host, Prompts.ROW + 1); click(host, Prompts.DONE)
	var removed := sent(platform, "logins_remove")
	check(removed.size() == 1 and removed[0].guids == ["g2"], "Delete removes the ticked login by its id")
	check(browser.dialog_open(1) and find(host, Prompts.ROW + 1).is_empty(), "The list stays open with what is left")
	click(host, Prompts.CLOSE)
	check(not browser.dialog_open(1), "Closing the list leaves the page")
	platform.browser.logins = []
	poll(browser)
	browser.prompts.logins_window = 1; browser.refresh_windows()
	check(labels(host).contains("没有保存的密码") and not find(host, Prompts.CANCEL).is_empty(), "An empty list says so and closes")
	click(host, Prompts.CANCEL)
	check(not browser.dialog_open(1), "Its close button closes it")
	menu.free(); platform.free(); await process_frame
	for failure in failures: push_error(failure)
	print("Web browser logins: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
