extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const Home := preload("res://scripts/web_video_home.gd")
const Sites := preload("res://scripts/web_video_sites.gd")
const I18n := preload("res://scripts/i18n.gd")
const Netflix := preload("res://scripts/featured_netflix.gd")

class Platform extends Fixture.Platform:
	var available := true
	var launch := true
	var checks := 0
	var launches := 0
	func quest_netflix_available() -> bool:
		checks += 1
		return available
	func open_quest_netflix(_failure: String) -> bool:
		launches += 1
		return launch

class Display extends RefCounted:
	signal status_changed
class Video extends RefCounted:
	var local_uri := "file:///example.mp4"
	var playing := true
	var hidden := false
	func pause_playback() -> void: playing = false
	func set_browser_screen_owned(value: bool) -> void: hidden = value
class Host extends Node:
	var recent_menu := Menu.new()
	var video := Video.new()
	var display := Display.new()
	var video_menu: Node
	var photo_menu: Node
	var music_menu: Node
	var menu_composition: Node
	var background_audio: Node
	var _menu_touched_ms := 0
	var focused := true
	func _input_focused() -> bool: return focused
	func _sync_cinema_screen() -> void:
		video.set_browser_screen_owned(recent_menu.web_browser.netflix.active)
	func focus(value: bool) -> void:
		focused = value
		display.status_changed.emit()

var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	I18n.use("en")
	var app := Host.new()
	root.add_child(app)
	var menu := app.recent_menu
	app.add_child(menu)
	var platform := Platform.new()
	platform.library.bookmarks = [{"title":"Netflix", "url":Netflix.URL}]
	menu.attach_platform(platform)
	menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	var n: RefCounted = browser.netflix
	var home: RefCounted = menu.web_video.home
	var site := Sites.FEATURED.find_custom(func(s): return s.name == "Netflix")
	var target := Home.SITE_BASE + site
	var channel: Variant = ProjectSettings.get_setting(Sites.Channel.KEY)
	ProjectSettings.set_setting(Sites.Channel.KEY, "pico_cn_store")
	n.configure(app, false, true)
	for locale in ["zh", "zh_Hant", "en", "ja"]:
		check(not Sites.ordered_indexes(locale).has(site), "Mainland PICO omits Netflix in " + locale)
	ProjectSettings.set_setting(Sites.Channel.KEY, "standard")
	n.configure(app, false, true)
	menu.refresh()
	var tile: Dictionary = menu._buttons.filter(func(b): return b.target == target)[0]
	check(not tile.enabled and tile.hover_disabled and menu._tips[target] == Netflix.DRM_TIP, "PICO home keeps a disabled Netflix tile with a DRM tip")
	var origin: Vector3 = tile.node.to_global(Vector3(0, 0, 0.5))
	var direction: Vector3 = -tile.node.global_basis.z
	menu.press_pointer("right_hand", origin, direction, true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == Netflix.DRM_TIP, "The disabled tile still explains the restriction under the pointer")
	menu.cancel_pointer("right_hand")
	home.action(target)
	check(not browser.opened and menu.visible and app.video.playing and platform.launches == 0 and platform.checks == 0, "PICO cannot open Netflix from Featured even via direct dispatch")
	check(not n.matches("https://www.youtube.com/"), "Other PICO sites are unaffected")
	ProjectSettings.set_setting(Sites.Channel.KEY, channel)
	n.configure(app, false)
	menu.refresh()
	check(not n.matches(Netflix.URL) and platform.checks == 0, "Other builds never query Meta packages")
	platform.available = false
	n.configure(app, true)
	check(not n.matches(Netflix.URL), "Unsupported systems keep the embedded route")
	home.action(target)
	check(platform.browser.url == Netflix.URL and platform.launches == 0, "Legacy site opens normally")
	browser.close()
	platform.available = true
	n.configure(app, true)
	menu.refresh()
	check(n.matches(Netflix.URL) and not n.matches("https://www.youtube.com/"), "Only Netflix is eligible")
	check(menu._tips.get(target) == Netflix.TIP, "Home card discloses the external viewer")
	platform.launch = false
	home.action(target)
	check(not n.active and menu.visible and app.video.playing and not browser.opened, "Rejected launch preserves playback and menu")
	platform.launch = true
	home.action(target)
	n.open()
	check(platform.launches == 2 and n.active and not menu.visible and not browser.opened, "One system window, no Gecko tab")
	check(not app.video.playing and app.video.hidden, "Local movie paused and hidden")
	n.tick(Time.get_ticks_msec())
	check(n.active, "Initial focused frame does not close the handoff")
	app.focus(false)
	n.tick(Time.get_ticks_msec() + 600000)
	check(n.active and not menu.visible, "No timeout after focus is lost")
	app.focus(true)
	browser.tick()
	check(not n.active and menu.visible and not app.video.hidden and not app.video.playing, "Return restores menu and picture, leaves playback paused")
	home.action(target)
	n.tick(Time.get_ticks_msec() + 9000)
	check(not n.active and menu.visible, "A shell that never takes focus cannot strand the user")
	platform.browser.url = "about:blank"
	home._open(Netflix.URL)
	check(platform.browser.url == Netflix.URL and platform.launches == 3, "Typed Netflix URL stays in Gecko")
	browser.close()
	platform.browser.merge({"url":"about:blank","focused_window":1,"tab_id":1,
		"windows":[{"id":1,"tab_id":1,"url":"about:blank"}],"tab_list":[{"id":1,"window":1,"url":"about:blank"}]}, true)
	browser.open()
	browser.saved_poll = 0; browser.next_poll = 0; browser.tick()
	var start: RefCounted = browser.start_page
	var card: int = start.BASE + 10 + Sites.ordered_indexes("en").find(site)
	var bookmark: int = start.BASE + 16
	check(start.links[1].get(card) == Netflix.URL and start.links[1].get(bookmark) == Netflix.URL, "Same URL in Featured and bookmarks")
	check(browser.windows[1]._tips.get(card) == Netflix.TIP and browser.windows[1]._tips.get(bookmark) == Netflix.URL, "Badge hint limited to Featured")
	start.action(card)
	check(n.active and browser.scene_suspended and platform.actions.back()=="pause" and platform.browser.url=="about:blank", "New tab and peers suspended, not navigated")
	app.focus(false); app.focus(true); browser.tick()
	check(browser.active() and start.active(1) and platform.actions.back()=="resume", "Return to the same new tab")
	n.configure(app, false, true)
	browser.refresh_windows()
	var window: Node = browser.windows[1]
	var button: Dictionary = window._buttons.filter(func(b): return b.target == card)[0]
	check(not button.enabled and button.hover_disabled and window._tips[card] == Netflix.DRM_TIP, "PICO new tab also locks only the Featured tile")
	check(window._buttons.any(func(b): return b.target == bookmark and b.enabled) and window._tips[bookmark] == Netflix.URL, "PICO bookmark stays enabled")
	start.action(card)
	check(not n.active and start.active(1) and platform.browser.url == "about:blank" and platform.launches == 4, "PICO locked new-tab card cannot navigate")
	start.action(bookmark)
	check(platform.browser.url == Netflix.URL and platform.launches == 4, "Saved Netflix bookmark uses the embedded browser")
	n.configure(app, false)
	check(not n.matches(Netflix.URL), "Reconfiguration clears cached Quest eligibility")
	for locale in ["zh","zh_Hant","ja"]:
		I18n.use(locale)
		check(I18n.t(Netflix.TIP) != Netflix.TIP, "Translated external hint in "+locale)
		check(I18n.t(Netflix.DRM_TIP) != Netflix.DRM_TIP, "Translated PICO restriction in "+locale)
	app.free(); platform.free()
	print("Featured Netflix: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
