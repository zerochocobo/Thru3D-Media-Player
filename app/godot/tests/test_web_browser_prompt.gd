extends SceneTree
## A page's <select> list, alert() and confirm() open as a dialog over the page and answer Gecko by prompt id.
const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://scripts/web_browser_panel.gd")
const Prompts := preload("res://scripts/web_browser_prompt_panel.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")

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
func show(platform: Fixture.Platform, browser: RefCounted, value: Dictionary) -> void:
	platform.browser.windows[0].prompt = value
	browser.next_poll = 0; browser.tick(); browser.refresh_windows()

func _initialize() -> void: run.call_deferred()
func run() -> void:
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	platform.browser.merge({"focused_window": 1, "tab_id": 11, "navigation": 2, "windows": [
		{"id": 1, "tab_id": 11, "navigation": 2, "url": "https://video.example.test/list", "active": true}]}, true)
	menu.web_video.address = "https://video.example.test/list"; menu._activate(preload("res://scripts/web_video_home.gd").BASE + 1)
	browser.next_poll = 0; browser.tick()
	var host: Node3D = browser.windows[1]; host.set_process(false)
	var items := []
	for index in 9: items.append({"id": str(index), "label": "Option %d" % index, "selected": index == 7, "disabled": index == 2, "group": false, "depth": 0})
	show(platform, browser, {"id": 5, "kind": "single", "title": "", "message": "", "items": items})
	check(browser.dialog_open(1) and not browser.overlay_open(1), "An open select list shows over the page")
	check(not find(host, Browser.WEB).is_empty(), "The page stays shown behind the list")
	var panel: Dictionary = find(host, Prompts.ROW)
	check(panel.node.position.z > find(host, Browser.WEB).node.position.z, "The list sits in front of the page")
	check(not find(host, Prompts.ROW + 1).is_empty() and find(host, Prompts.ROW + 3).is_empty(), "Opens on the page with the current choice (7 of 9, 6 per page)")
	check(find(host, Prompts.ROW + 1).get("base_color") == host.ACCENT, "Current choice is highlighted")
	click(host, Prompts.PREVIOUS)
	check(not find(host, Prompts.ROW + 2).enabled, "Disabled options cannot be chosen")
	platform.browser_commands.clear()
	click(host, Prompts.ROW + 4)
	var sent: Array = platform.browser_commands.filter(func(item): return item.action == "prompt")
	check(sent.size() == 1 and sent[0].response == "confirm" and sent[0].ids == ["4"] and int(sent[0].prompt) == 5 and int(sent[0].tab) == 11, "Choosing answers the prompt with that option")
	check(not browser.dialog_open(1), "The list closes at once")
	# The frame hidden: the list still shows and cancels.
	host.set_toolbar_shown(false)
	show(platform, browser, {"id": 6, "kind": "multiple", "title": "Tags", "message": "", "items": items})
	check(browser.dialog_open(1) and not find(host, Prompts.DONE).is_empty(), "A multiple list shows with the frame hidden, with Done")
	platform.browser_commands.clear()
	click(host, Prompts.PREVIOUS); click(host, Prompts.ROW + 0); click(host, Prompts.ROW + 1)
	check(platform.browser_commands.filter(func(item): return item.action == "prompt").is_empty(), "Ticking does not answer yet")
	click(host, Prompts.DONE)
	sent = platform.browser_commands.filter(func(item): return item.action == "prompt")
	var ids: Array = sent[0].ids if sent.size() == 1 else []
	ids.sort()
	check(ids == ["0", "1", "7"], "Done sends every ticked option, keeping the page's own choice")
	host.set_toolbar_shown(true)
	show(platform, browser, {"id": 7, "kind": "confirm", "title": "", "message": "Leave this page?"})
	platform.browser_commands.clear()
	click(host, Prompts.CANCEL)
	sent = platform.browser_commands.filter(func(item): return item.action == "prompt")
	check(sent.size() == 1 and sent[0].response == "dismiss", "Confirm's Cancel answers no")
	show(platform, browser, {"id": 8, "kind": "alert", "title": "", "message": "Saved"})
	check(find(host, Prompts.CANCEL).is_empty() and not find(host, Prompts.DONE).is_empty(), "An alert has one button")
	platform.browser.windows[0].erase("prompt"); browser.next_poll = 0; browser.tick()
	check(not browser.dialog_open(1), "The page closing its dialog removes the panel")
	# Clicking the page beside the dialog closes it; the page itself gets no touch.
	show(platform, browser, {"id": 9, "kind": "single", "title": "", "message": "", "items": items})
	var page: Dictionary = find(host, Browser.WEB)
	var size: Vector2 = page.node.mesh.size
	var origin: Vector3 = page.node.to_global(Vector3(size.x * 0.45, size.y * 0.45, .5))
	var direction: Vector3 = -page.node.global_basis.z
	platform.browser_commands.clear(); platform.pointers.clear()
	browser.press("right_hand", origin, direction, true); browser.release("right_hand", origin, direction, true)
	sent = platform.browser_commands.filter(func(item): return item.action == "prompt")
	check(sent.size() == 1 and int(sent[0].prompt) == 9 and sent[0].response == "dismiss" and platform.pointers.is_empty(), "A click beside the list dismisses it: " + str(platform.pointers))
	menu.free(); platform.free(); await process_frame
	for failure in failures: push_error(failure)
	print("Web browser prompt: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
