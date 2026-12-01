extends SceneTree
## Page downloads: the history button turns into the download list while one runs, the address bar
## says when one starts or ends, and finished media plays in the player.
const Menu := preload("res://scripts/library_menu.gd")
const Browser := preload("res://scripts/web_browser_panel.gd")
const History := preload("res://scripts/web_browser_history_panel.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const I18n := preload("res://scripts/i18n.gd")

var failures: Array[String] = []
var checks := 0
var chosen: Array = []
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
func poll(platform: Fixture.Platform, browser: RefCounted, downloads: Array) -> void:
	platform.browser.downloads = downloads
	browser.next_poll = 0; browser.tick(); browser.refresh_windows()
func caption(host: Node3D) -> String:
	var bar := find(host, Browser.BASE + 3)
	for child in bar.node.get_children():
		if child is Label3D: return child.text
	return ""

func _initialize() -> void: run.call_deferred()
func run() -> void:
	I18n.use("zh")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	menu.chosen.connect(func(uri, title): chosen.append([uri, title]))
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	platform.browser.merge({"focused_window": 1, "tab_id": 11, "navigation": 2, "windows": [
		{"id": 1, "tab_id": 11, "navigation": 2, "url": "https://files.example.test/", "active": true}]}, true)
	menu.web_video.address = "https://files.example.test/"; menu._activate(preload("res://scripts/web_video_home.gd").BASE + 1)
	browser.next_poll = 0; browser.tick()
	var host: Node3D = browser.windows[1]; host.set_process(false)
	host.refresh()
	check(find(host, Browser.HISTORY).get("base_color") != host.ACCENT, "Without downloads the button is plain history")
	var running := {"id": 1, "name": "clip.mp4", "mime": "video/mp4", "total": 2000000, "received": 500000, "state": "running", "path": "", "error": "", "host": "files.example.test"}
	poll(platform, browser, [running])
	check(caption(host).contains("clip.mp4") and caption(host).begins_with("正在下载"), "The address bar says a download started")
	check(find(host, Browser.HISTORY).get("base_color") == host.ACCENT, "The history button marks a running download")
	click(host, Browser.HISTORY)
	check(browser.history.opened and browser.history.mode == "downloads", "While one runs, the button opens the download list")
	check(not find(host, History.DOWNLOAD_SIDE).is_empty() and not find(host, History.DOWNLOAD_ROW).enabled, "A running row offers cancel and cannot be opened")
	platform.browser_commands.clear()
	click(host, History.DOWNLOAD_SIDE)
	check(platform.browser_commands.any(func(item): return item.action == "download_cancel" and int(item.download) == 1), "Cancel names the download")
	var done := running.duplicate(); done.state = "done"; done.received = 2000000; done.path = "/storage/emulated/0/Download/Thru3D/clip 1.mp4"
	var failed := {"id": 2, "name": "setup.exe", "mime": "application/octet-stream", "total": -1, "received": 10, "state": "failed", "path": "", "error": "network", "host": "files.example.test"}
	poll(platform, browser, [failed, done])
	check(find(host, History.DOWNLOAD_ROW + 1).enabled and not find(host, History.DOWNLOAD_SIDE + 1).is_empty(), "A finished video can be played")
	check(find(host, History.DOWNLOAD_SIDE).is_empty(), "A failed file has no side action")
	check(not find(host, History.CLEAR).is_empty(), "Finished entries can be cleared")
	click(host, History.TAB_HISTORY)
	check(browser.history.mode == "history", "The tabs switch back to history")
	click(host, History.TAB_DOWNLOADS)
	platform.browser_commands.clear()
	click(host, History.CLEAR)
	check(platform.browser_commands.any(func(item): return item.action == "download_clear"), "Clear asks the browser to forget finished entries")
	click(host, History.DOWNLOAD_SIDE + 1)
	check(chosen.size() == 1 and chosen[0][0] == "file:///storage/emulated/0/Download/Thru3D/clip%201.mp4" and chosen[0][1] == "clip.mp4", "Play opens the saved file in the player")
	check(not browser.history.opened, "Playing closes the list")
	check(History.detail({"state": "running", "received": 1048576 * 3, "total": 1048576 * 12}) == "25% · 3.0 MB / 12.0 MB", "Progress reads percent and sizes")
	menu.free(); platform.free(); await process_frame
	for failure in failures: push_error(failure)
	print("Web browser downloads: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
