extends SceneTree
## Pick mode: a page drag selects text with a held mouse button, a click asks for the element menu,
## the copy button reads the selection, and the menu's actions name the element they act on.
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
## A ray from 0.5 m in front of the page, at a point given in page units (-0.5..0.5).
func page_ray(host: Node3D, at: Vector2) -> Array:
	var page := find(host, Browser.WEB)
	var size: Vector2 = page.node.mesh.size
	var origin: Vector3 = page.node.to_global(Vector3(at.x * size.x, at.y * size.y, .5))
	return [origin, -page.node.global_basis.z]
func commands(platform: Fixture.Platform) -> Array:
	return platform.pointers.map(func(item): return item[0])
func caption(host: Node3D) -> String:
	var bar := find(host, Browser.BASE + 3)
	for child in bar.node.get_children():
		if child is Label3D: return child.text
	return ""

func _initialize() -> void: run.call_deferred()
func run() -> void:
	I18n.use("zh")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	platform.browser.merge({"focused_window": 1, "tab_id": 11, "navigation": 2, "windows": [
		{"id": 1, "tab_id": 11, "navigation": 2, "url": "https://shop.example.test/list", "active": true}]}, true)
	menu.web_video.address = "https://shop.example.test/list"; menu._activate(preload("res://scripts/web_video_home.gd").BASE + 1)
	browser.next_poll = 0; browser.tick()
	var host: Node3D = browser.windows[1]; host.set_process(false); host.refresh()
	check(not find(host, Browser.PICK).is_empty() and find(host, Browser.COPY).is_empty(), "Pick switch on the toolbar, copy only once picking")
	# Ordinary mode keeps touch input.
	var ray := page_ray(host, Vector2.ZERO)
	platform.pointers.clear()
	browser.press("right_hand", ray[0], ray[1], true); browser.release("right_hand", ray[0], ray[1], true)
	check(commands(platform) == ["down", "up"], "Without pick mode a click is a touch")
	platform.browser_commands.clear()
	click(host, Browser.PICK)
	check(platform.browser_commands.any(func(item): return item.action == "pick_mode" and item.on == true and int(item.window) == 1), "The page is told to stop following links")
	check(host.picking and find(host, Browser.PICK).get("base_color") == host.ACCENT and not find(host, Browser.COPY).is_empty(), "Pick mode is on and shows copy")
	platform.pointers.clear()
	browser.press("right_hand", ray[0], ray[1], true)
	check(platform.pointers.is_empty(), "A pick press waits before touching the page")
	browser.release("right_hand", ray[0], ray[1], true)
	check(commands(platform) == ["context"], "A pick click asks for the element under it")
	platform.pointers.clear()
	browser.press("right_hand", ray[0], ray[1], true)
	for step in [0.05, 0.12, 0.2]:
		var moved := page_ray(host, Vector2(step, 0)); browser.move("right_hand", moved[0], moved[1], true)
	var end := page_ray(host, Vector2(0.2, 0)); browser.release("right_hand", end[0], end[1], true)
	var sent := commands(platform)
	check(sent.front() == "select_down" and sent.back() == "select_up" and sent.has("select_move") and not sent.has("down"), "A pick drag selects with the mouse: " + str(sent))
	check(is_equal_approx(platform.pointers[0][1], 0.5), "Selection starts at the press point")
	platform.browser_commands.clear()
	click(host, Browser.COPY)
	check(platform.browser_commands.any(func(item): return item.action == "copy_selection" and int(item.window) == 1), "Copy asks the page for its selection")
	platform.browser.page_notice = {"serial": 3, "kind": "copied", "count": 12}
	browser.next_poll = 0; browser.tick()
	check(caption(host) == "已复制 12 个字", "The address bar confirms the copy: " + caption(host))
	platform.browser.page_notice = {"serial": 4, "kind": "pick_nothing", "count": 0}
	browser.next_poll = 0; browser.tick()
	check(caption(host) == I18n.t("Nothing to save here"), "A click on plain text says there is nothing to save")
	# The element menu.
	platform.browser.windows[0].element = {"id": 9, "type": "image", "title": "cover.jpg", "address": "https://cdn.example.test/cover.jpg",
		"actions": ["save_image", "open_link", "save_link", "copy_link", "copy_source"]}
	# The status poll alone must draw it: nothing else redraws the window when the menu arrives.
	browser.next_poll = 0; browser.tick()
	check(browser.dialog_open(1) and not browser.overlay_open(1) and not find(host, Prompts.ROW + 4).is_empty() and find(host, Prompts.ROW + 5).is_empty(), "The element menu lists its five actions")
	check(host._tips.get(Prompts.ROW) == "https://cdn.example.test/cover.jpg", "Each action shows the address it uses")
	platform.browser_commands.clear()
	click(host, Prompts.ROW)
	var chosen: Array = platform.browser_commands.filter(func(item): return item.action == "element_action")
	check(chosen.size() == 1 and chosen[0].choice == "save_image" and int(chosen[0].element) == 9 and int(chosen[0].tab) == 11, "Saving names the element and the action")
	check(not browser.dialog_open(1), "The menu closes at once")
	platform.browser.windows[0].element = {"id": 10, "type": "none", "title": "Item", "address": "https://shop.example.test/item", "actions": ["open_link"]}
	browser.next_poll = 0; browser.tick(); browser.refresh_windows()
	platform.browser_commands.clear()
	click(host, Prompts.CLOSE)
	chosen = platform.browser_commands.filter(func(item): return item.action == "element_action")
	check(chosen.size() == 1 and int(chosen[0].element) == 10 and chosen[0].choice == "dismiss", "Closing the menu tells the browser")
	click(host, Browser.PICK)
	check(not host.picking and find(host, Browser.COPY).is_empty(), "Pick mode switches off")
	menu.free(); platform.free(); await process_frame
	for failure in failures: push_error(failure)
	print("Web browser pick: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
