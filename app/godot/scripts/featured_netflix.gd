extends RefCounted
## Only the two Featured grids dispatch here. Bookmarks, typed links, redirects
## and restored tabs always belong to the in-app browser, even for the same URL.
const Methods := preload("res://scripts/platform_methods.gd")
const I18n := preload("res://scripts/i18n.gd")
const Channel := preload("res://scripts/distribution_channel.gd")
const URL := "https://www.netflix.com/"
const TIP := "Opens in Meta Quest Browser. 2D to 3D is unavailable."
const DRM_TIP := "DRM restrictions prevent Netflix playback in Thru3D."
const TIMEOUT_MS := 8000

var app: Node
var enabled := false
var locked := false
var active := false
var _lost_focus := false
var _deadline := 0
var _panels: Array[Node] = []
var _from_tab := false

func configure(host: Node, quest_build: bool, pico_build: bool = OS.has_feature("pico")) -> void:
	app = host
	enabled = false
	# The mainland store catalogue omits Netflix entirely, regardless of UI language.
	locked = pico_build and Channel.current() != "pico_cn_store"
	if pico_build or not quest_build: return
	var platform: Object = host.recent_menu.platform
	enabled = Methods.supports(platform, "quest_netflix_available") \
		and Methods.supports(platform, "open_quest_netflix") and platform.quest_netflix_available()

func matches(url: String) -> bool:
	return (enabled or locked) and url == URL

func badge(host: Node, button: Dictionary, x: float) -> String:
	if locked:
		button.fixed_ink = true
		button.hover_disabled = true
		host._set_button_enabled(button, false)
	host._icon("lock" if locked else "external_link", Vector3(x, 0, 0.009), 0.028, host.MUTED, button.node)
	return I18n.t(DRM_TIP if locked else TIP)

func open() -> void:
	if not enabled or active or not app._input_focused(): return
	var menu: Node = app.recent_menu
	# Only change the player's state once Android accepts the explicit shell intent.
	if not menu.platform.open_quest_netflix(I18n.t("Could not open Meta Quest Browser")): return
	active = true
	_lost_focus = false
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	app.display.status_changed.connect(_track_focus)
	_track_focus()
	_from_tab = menu.web_browser.active()
	if _from_tab:
		menu.web_browser.set_scene_suspended(true)
		menu.platform.web_browser_action("pause")
	menu.system_text_input.cancel()
	if app.video and not app.video.local_uri.is_empty():
		app.video.pause_playback()
		app.video.set_browser_screen_owned(true)
	if app.background_audio and not app.background_audio.paused and not app.background_audio.current.is_empty():
		app.background_audio.toggle_pause()
	# As in SceneryController, hide without dismissing or rebuilding the library.
	for panel in [menu, app.video_menu, app.photo_menu, app.music_menu]:
		if is_instance_valid(panel) and panel.visible:
			_panels.append(panel)
			panel.clear_pointer_visuals()
			panel.visible = false
	if app.menu_composition: app.menu_composition.invalidate()

func _track_focus() -> void:
	if not app._input_focused(): _lost_focus = true

func tick(now: int) -> void:
	# VISIBLE may last for the entire film. The timeout covers only a launch
	# that was accepted but never took focus. A return does not imply tab closure.
	if not active or not app._input_focused() or (not _lost_focus and now < _deadline): return
	app.display.status_changed.disconnect(_track_focus)
	active = false
	for panel in _panels:
		if is_instance_valid(panel): panel.visible = true
	_panels.clear()
	var menu: Node = app.recent_menu
	if _from_tab and menu.web_browser.scene_suspended:
		menu.platform.web_browser_action("resume")
		menu.web_browser.set_scene_suspended(false)
	_from_tab = false
	app._sync_cinema_screen()
	app._menu_touched_ms = now
	if app.menu_composition: app.menu_composition.invalidate()
