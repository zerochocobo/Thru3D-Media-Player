extends RefCounted
signal effects_changed
## The footer's hand lock was clicked; hand_locked mirrors viewing_hand_lock.gd for the windows.
signal hand_lock_requested
var hand_locked := false
var _effects_active := false

func person_passthrough_active() -> bool:
	return active() and windows.values().any(func(window): return window.visible and window.depth.matte and not window.selecting and not start_page.active(window.window_id))

## Opening the scene picker hides the windows but keeps their tabs and mattes.
func style_cutout() -> bool:
	if not scene_suspended: return person_passthrough_active()
	for id in live_window_ids():
		var window: Node = windows.get(id)
		if window and window.page_input_blocked() and not window_state(id).get("start_page", false): return true
	return false

func sync_effects() -> void:
	var current := person_passthrough_active()
	if current != _effects_active:
		_effects_active = current
		effects_changed.emit()
const UiTheme := preload("res://scripts/ui_theme.gd")
const Sites := preload("res://scripts/web_video_sites.gd")
const ChineseInput := preload("res://scripts/chinese_input.gd")
const LocalMediaLibrary := preload("res://scripts/local_media_library.gd")
var _chinese_mode := -1
var _keyboard_seen := 0
var _keyboard_target := {}

func keyboard_visible(id: int) -> bool:
	if id != focused_window: return false
	if ChineseInput.browser_enabled():
		return ChineseInput.active() and ChineseInput.popup.owner_id == "browser" and int(_keyboard_target.get("window", 0)) == id
	return bool(window_state(id).get("keyboard_visible", false))

func toggle_keyboard(id: int) -> void:
	focus_window(id)
	if not Methods.supports(menu.platform, "web_browser_input"): return
	_sync_chinese_mode()
	var shown := keyboard_visible(id)
	if shown:
		ChineseInput.close("browser", true); _keyboard_target.clear()
	var current := window_state(id)
	menu.platform.web_browser_input("close" if shown else "show", JSON.stringify({"window":id,
		"tab":int(current.get("tab_id",0)),"navigation":int(current.get("navigation",0))}))

func _sync_chinese_mode() -> void:
	var mode := int(ChineseInput.browser_enabled())
	if mode == _chinese_mode or not is_instance_valid(menu.platform) or not Methods.supports(menu.platform, "web_browser_command"): return
	_chinese_mode = mode
	menu.platform.web_browser_command(JSON.stringify({"action": "keyboard_mode", "enabled": bool(mode)}))
	if not mode: ChineseInput.close("browser"); _keyboard_seen = 0; _keyboard_target.clear()

func _sync_chinese_keyboard() -> void:
	var epoch := int(data.get("keyboard_epoch", 0))
	if menu.system_text_input.active():
		ChineseInput.close("browser"); _keyboard_seen = epoch; _keyboard_target.clear(); return
	if not ChineseInput.browser_enabled() or not data.get("custom_keyboard", false) or epoch <= 0:
		ChineseInput.close("browser"); _keyboard_seen = 0; _keyboard_target.clear(); return
	if epoch == _keyboard_seen: return
	_keyboard_seen = epoch
	_keyboard_target = {"window": focused_window, "tab": int(data.get("tab_id", 0)), "navigation": int(data.get("navigation", 0)), "epoch": epoch}
	var target := _keyboard_target.duplicate()
	ChineseInput.open(menu, "browser", func(operation, value):
		if not active() or menu.system_text_input.active() or target != _keyboard_target: return false
		var request := target.merged({"command": operation, "text": value}, true)
		menu.platform.web_browser_input("custom", JSON.stringify(request))
		return true,
		func(): return active() and not menu.system_text_input.active() and ChineseInput.browser_enabled() and target == _keyboard_target,
		Callable(), bool(data.get("keyboard_latin", false)) or I18n.language != "zh")

const Distribution := preload("res://scripts/distribution_channel.gd")
const I18n := preload("res://scripts/i18n.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const DiagnosticLog := preload("res://scripts/diagnostic_log.gd")
const WebVr := preload("res://scripts/web_vr.gd")
const BASE := 986000
const PASTE := BASE + 27
## Opens a private window; the mark each private window carries before its tabs.
const PRIVATE_WINDOW := BASE + 9
const PRIVATE_MARK := BASE + 10
const PRIVATE_TIP := "History is not kept. Cookies and sign-ins are cleared when it closes."
const HISTORY := BASE + 28
## Sends the log of the Beta failure the address bar shows (library_menu.request_quick_diagnostic).
## BASE + 30..33 are the window's move/resize handles (web_browser_window.gd), which take the press first.
const FAILURE_LOG := BASE + 29
## Pick mode's toolbar switch and its copy button (BASE + 30..35 belong to the window and footer).
const PICK := BASE + 36
const COPY := BASE + 37
## A sent login waiting to be saved: reopens the save-password dialog.
const LOGIN_OFFER := BASE + 38
const SWITCH_ORIENTATION := BASE + 39
const WEB := BASE + 20
const KEY := BASE + 100
const KEY_CONTROL := BASE + 40
const WINDOW_TARGET := BASE + 300
const RECT := Rect2(-0.59, -0.48, 1.44, 0.90)
# Resting-hand jitter and per-frame rays make desktop pages run mousemove/hover
# handlers (and hover video previews) every frame.
const HOVER_DEADZONE_CSS := 2.0
const HOVER_INTERVAL_MS := 33
const SCROLL_HOVER_HOLD_MS := 250
# Ray travel on the page before a press becomes a drag, matching the library
# list. Farther pages (the cinema screen) widen it with distance so the same
# hand jitter still taps.
const TAP_SLOP_METRES := 0.015
var menu: Node
var opened := false
var scene_suspended := false
var _screen_window := -1
var _screen_position_ms := 0
var data := {}:
	set(snapshot):
		data = snapshot
		_screen_window = -1
var draft := ""
var hand := ""
var point := Vector2(0.5, 0.5)
var _pointer_button := ""
var _page_dragging := false
## The current press began in pick mode: nothing reaches the page until it becomes a drag or a click.
var _picking_press := false
var _notice_serial := 0
var _hover_sent_ms := -HOVER_INTERVAL_MS
var _scroll_hover_until := 0
var windows := {}
var low_end := false
# Page raster per CSS pixel, in thirds: 1440x900, 1920x1200 or 2400x1500 at the default size.
# Picture quality mode leaves it alone: a denser raster needs a restart and costs scrolling frames.
const CLARITY_UNITS := {"low": 3, "medium": 4, "high": 5}
const Video := preload("res://scripts/mpv_video_display.gd")
const ColorGrade := preload("res://scripts/color_grade.gd")
var clarity := "high"
var pixel_units := 5
## Picture quality mode for what a window shows (its focused region, else the page), with the player's own
## sharpness, denoise and colour (picture_provider: its picture defaults).
var picture_quality := false
var picture_provider: Callable
## A sharpness being dragged in the browser's picture menu, shown before it is saved.
var picture_preview := {}
var _picture_source: Variant = null
var _picture_look := PackedFloat32Array()
var window_created: Callable
var paired_layout := false
var focused_window := 1
var footer_window_id := 0 # Stable owner; pointer focus never moves the global controls.
var pointer_window := 1
var tabs_open := false
var window_action := {}
var opening := false
## The browser's first window must show up in this time; it holds the rays while it opens.
const OPENING_MS := 10000
var _opening_since := 0
var _opening_shown := false # A window has been there since open(): losing it ends the browser.
var force_floating_on_open := false
## Window to put on the cinema screen once it shows (0 none, -1 the focused one): the page goes back on the
## screen after the player, and with [member cinema_screen_default] every opening starts there.
var cinema_claim := 0
## Where the near cinema controls were last put, relative to the level head; every
## window that goes onto the far screen opens its controls there, like the player bar.
var _cinema_bar: Variant = null
var _cinema_bar_loaded := false

func cinema_bar() -> Variant:
	if not _cinema_bar_loaded:
		_cinema_bar_loaded = true
		if OS.get_name() == "Android":
			var config := ConfigFile.new()
			if config.load("user://browser_windows.cfg") == OK: _cinema_bar = config.get_value("cinema", "bar", null)
		if not cinema_bar_usable(_cinema_bar): _cinema_bar = null
	return _cinema_bar
static func cinema_bar_usable(pose: Variant) -> bool:
	if not pose is Transform3D or not pose.is_finite(): return false
	var distance: float = pose.origin.length()
	return distance >= 0.3 and distance <= 5.0 and pose.origin.z < 0.0
func remember_cinema_bar(pose: Transform3D) -> void:
	if not cinema_bar_usable(pose): return
	_cinema_bar_loaded = true; _cinema_bar = pose
func save_cinema_bar() -> void:
	if _cinema_bar == null or OS.get_name() != "Android": return
	var config := ConfigFile.new(); config.load("user://browser_windows.cfg")
	config.set_value("cinema", "bar", _cinema_bar)
	config.save("user://browser_windows.cfg")
var handoff_tab := 0
var handoff_navigation := 0
var cinema_provider: Callable
var cinema_video_provider: Callable
var next_poll := 0
var _next_media_diagnostic := 0
var handoff := false
var handoff_uri := ""
var pause_started := 0
var last_pause_token := 0
var handoff_start_ms := 0
var handoff_beta := false
## The legacy button pauses the page before it resolves, instead of once the player is ready.
var pause_on_handoff := false
## In the cinema and on the beach, open pages on the big screen instead of a floating window.
var cinema_screen_default := false
## WebXR pages (web/webxr); the browser running now may still have the other choice (web_vr.gd).
var web_vr := false
## Mirror the player's alpha preference for all windows, including newly opened tabs.
var keep_background := false
func set_keep_background(value: bool) -> void:
	keep_background = value
	for item in windows.values():
		if item.depth_settings: item.refresh()

## Where the depth model runs (depth_backend.gd), one setting with the player's. A page converting when it
## changes restarts its effect (web_browser_surface.gd compares the layer's own).
var depth_backend := "gpu"
func set_depth_backend(value: String) -> void:
	depth_backend = value
	for item in windows.values(): item.refresh()
	effects_changed.emit()
## Which depth model (depth_model.gd), the same way.
var depth_model := "thru3d"
func set_depth_model(value: String) -> void:
	depth_model = value
	for item in windows.values(): item.refresh()
	effects_changed.emit()
## Depth interpolation (depth_motion.gd), one setting with the player's; the native side reads it per frame.
var depth_motion := "blend"
func set_depth_motion(value: String) -> void:
	depth_motion = value
	for item in windows.values(): item.refresh()
## A page's 2D to 3D that starts now compiles its model first: never built on this install (the first-use note).
func depth_cold() -> bool:
	return depth_backend != "cpu" and is_instance_valid(menu.platform) and Methods.supports(menu.platform, "depth_ready") and not bool(menu.platform.depth_ready())
## Floating pages bend left/right towards the viewer by this arc in degrees (0 flat).
var curve := 0.0
var beta_button_seen := {}
var spatial_auto_page := {}
var handoff_waiting_pause := false
var handoff_started_ms := 0
var handoff_context := {}
var handoff_error := {}
## Tells one shown failure from the next, so each sends its own log once.
var _failure_count := 0
var playback_return := {}
var _signature := ""
var list_mode := ""
var saved := {}
var saved_poll := 0
var _saved_raw := ""
var _status_raw := ""
var library := preload("res://scripts/web_browser_library_panel.gd").new(self)
var start_page := preload("res://scripts/web_browser_start_page.gd").new(self)
var netflix := preload("res://scripts/featured_netflix.gd").new()
var history := preload("res://scripts/web_browser_history_panel.gd").new(self)
var extensions := preload("res://scripts/web_browser_extensions_panel.gd").new(self)
var sites := preload("res://scripts/web_browser_sites_panel.gd").new(self)
var prompts := preload("res://scripts/web_browser_prompt_panel.gd").new(self)
## A few seconds in the address bar when a download starts or ends ({text, until}).
var download_notice := {}
var _download_seen := {}
var _download_raw := ""
const DOWNLOAD_NOTICE_MS := 4000

## The list a window shows: what private windows saved stays among them.
func downloads() -> Array:
	return data.get("downloads", []).filter(func(item): return bool(item.get("private", false)) == is_private(focused_window))
func downloads_running() -> int:
	return downloads().filter(func(item): return str(item.get("state", "")) == "running").size()
func _download_states() -> Array:
	return data.get("downloads", []).map(func(item): return [item.get("id"), item.get("state")])
## Notices for downloads that began or finished since the last poll; the open list follows progress.
func _track_downloads() -> void:
	var list: Array = data.get("downloads", [])
	var raw := str(list)
	if raw == _download_raw: return
	_download_raw = raw
	var notice := ""
	for item in list:
		var id := int(item.get("id", 0))
		var state := str(item.get("state", ""))
		var seen: String = _download_seen.get(id, "")
		if seen == state: continue
		var name := str(item.get("name", ""))
		if seen.is_empty() and state == "running": notice = I18n.t("Downloading: %s") % name
		elif state == "done" and seen in ["", "running"]: notice = I18n.t("Downloaded: %s") % name
		elif state == "failed": notice = I18n.t("Download failed") + " · " + name
		_download_seen[id] = state
	if not notice.is_empty():
		download_notice = {"text": notice, "until": Time.get_ticks_msec() + DOWNLOAD_NOTICE_MS}
		refresh_windows()
	elif history.opened and history.mode == "downloads": refresh_windows()
const PAGE_NOTICES := {"invalid_address": "Invalid address", "copy_empty": "No text selected", "pick_nothing": "Nothing to save here",
	"save_failed": "Unable to save the file", "download_busy": "Too many downloads at once",
	"extension_added": "Extension added", "extension_network": "Unable to download the extension", "extension_damaged": "The extension file is damaged",
	"extension_blocked": "Mozilla has blocked this extension", "extension_incompatible": "This extension does not work in this browser",
	"extension_failed": "Unable to add or change the extension", "site_data_failed": "Unable to clear website data"}
## The native browser's one-off results (copied, nothing selected, cannot save) as an address-bar notice.
func _track_page_notice() -> void:
	var value: Variant = data.get("page_notice", {})
	if not value is Dictionary: return
	var serial := int(value.get("serial", 0))
	if serial <= _notice_serial: return
	var first := _notice_serial == 0 and serial > 0 and not opened
	_notice_serial = serial
	if first: return
	var kind := str(value.get("kind", ""))
	if kind == "invalid_address": start_page.departing.clear() # It went nowhere: the start page stays.
	var text := I18n.t("Copied %d characters") % int(value.get("count", 0)) if kind == "copied" else I18n.t(PAGE_NOTICES.get(kind, ""))
	if text.is_empty(): return
	download_notice = {"text": text, "until": Time.get_ticks_msec() + DOWNLOAD_NOTICE_MS}
	refresh_windows()
## Plays a finished download in the player, as choosing it in the library would.
func play_download(item: Dictionary) -> void:
	var path := str(item.get("path", ""))
	if path.is_empty(): return
	var uri := "file://" + path.uri_encode().replace("%2F", "/")
	menu.remember_playback_context(uri)
	menu.dismiss()
	menu.chosen.emit(uri, str(item.get("name", "")))
var focus_regions := {} # Session-local, follows a tab when moved to another window.
var page_turns := {} # Clockwise quarter turns by tab. Never change Gecko's layout or the saved window sizes.
var video_regions := {} # The focus region a tab got from "focus video", while it is still the one shown.
var video_locate_request := 0

func _init(owner: Node) -> void:
	menu = owner
	menu.tree_exited.connect(_owner_left_tree)

func _owner_left_tree() -> void:
	# Reparenting the resource library under the playback controls briefly exits
	# the tree too. Independent browser windows outlive that layout operation.
	_release_orphan_windows.call_deferred()

func _release_orphan_windows() -> void:
	if is_instance_valid(menu) and menu.is_inside_tree(): return
	for item in windows.values():
		if is_instance_valid(item): item.queue_free()
	windows.clear()
static func default_clarity(low: bool) -> String: return "low" if low else "high"
## Headset-specific default before a saved choice: QIYU A091 "high"; the community VR700
## runtime (Dream Pro, A7-B) "medium", since it composites at 80% of the panel and "low" blurs pages
## (2026-12-01). "" falls back to default_clarity().
static func vendor_clarity(qiyu_runtime: bool, vr700: bool) -> String:
	return "high" if qiyu_runtime else ("medium" if vr700 else "")

## low_end is the GPU tier (window count, 3D budget); clarity picks the page raster.
func configure_quality(value: bool, choice: String = "") -> void:
	low_end = value
	clarity = choice if CLARITY_UNITS.has(choice) else default_clarity(value)
	pixel_units = CLARITY_UNITS[clarity]
	if OS.get_name() != "Android": return
	preload("res://scripts/web_browser_layer.gd").initialize()
	# Gecko's process-wide density must be selected before navigation or extraction
	# starts it. Reuse the selected tier after an Activity/runtime recreation.
	var bridge := JavaClassWrapper.wrap("org.vrpassthroughplayer.plugin.WebBrowserSurfaceBridge")
	if bridge and not JavaClassWrapper.get_exception():
		var applied: int = bridge.configureViewport(value, pixel_units)
		if not JavaClassWrapper.get_exception() and applied in CLARITY_UNITS.values(): pixel_units = applied
## A changed choice waits for the next app start; Gecko keeps its first density.
func clarity_pending() -> bool: return CLARITY_UNITS[clarity] != pixel_units
func web_vr_pending() -> bool: return web_vr != WebVr.running

## The player's look as WebBrowserPicture's first 15 values (no region); empty when it does nothing.
func picture_look() -> PackedFloat32Array:
	var defaults: Variant = picture_provider.call() if picture_provider.is_valid() else null
	if defaults is Dictionary and not picture_preview.is_empty(): defaults = defaults.merged(picture_preview, true)
	if defaults != _picture_source:
		_picture_source = defaults.duplicate(true) if defaults is Dictionary else null
		_picture_look = look_for(defaults) if defaults is Dictionary else PackedFloat32Array()
	return _picture_look

static func look_for(picture: Dictionary) -> PackedFloat32Array:
	var grade := ColorGrade.new()
	grade.restore(picture.get("color_grade", {}))
	var p := grade.values()
	var gain := grade.gain()
	var graded := grade.preset != "Original"
	var denoise: Vector2 = Video.DENOISE[clampi(int(picture.get("picture_denoise", 0)), 0, Video.DENOISE.size() - 1)]
	var sharpen := Video.sharpen_strength(float(picture.get("picture_sharpness", Video.SHARPNESS_DEFAULT)))
	if sharpen <= 0.0 and not graded and denoise.y <= 0.0: return PackedFloat32Array()
	return PackedFloat32Array([sharpen, 1.0 if graded else 0.0, gain.x, gain.y, gain.z,
		p.red_gamma * p.gamma, p.green_gamma * p.gamma, p.blue_gamma * p.gamma,
		p.red_offset, p.green_offset, p.blue_offset, p.contrast, p.saturation, denoise.x, denoise.y])
func supported() -> bool: return Distribution.web_browser_enabled() and Methods.supports(menu.platform, "web_browser_navigate")
func active() -> bool: return opened and not scene_suspended and menu.visible and menu.section == menu.Section.WEB
func cinema_video_active() -> bool:
	return cinema_video_provider.is_valid() and bool(cinema_video_provider.call())

func open(url: String = "", retained: Dictionary = {}) -> void:
	if not supported(): return
	_sync_chinese_mode()
	menu.browser_opened.emit()
	if menu.compact: menu.layout_requested.emit()
	opened = true
	opening = true; _opening_since = Time.get_ticks_msec(); _opening_shown = false
	cinema_claim = -1 if cinema_screen_default else 0
	force_floating_on_open = cinema_video_active() and cinema_claim == 0
	menu.clear_pointer_visuals()
	# Keep a hidden input router while waiting for the native session snapshot.
	if windows.is_empty(): ensure_window(1, false)
	# An existing cinema movie keeps its screen, including when saved web layouts used it.
	if cinema_video_active() and cinema_claim == 0:
		for item in windows.values(): item.set_mode("floating")
	if not url.is_empty():
		draft = url; menu.platform.web_browser_navigate(url)
	elif not retained.is_empty(): _video_command("resume_retained_page", retained)
	else: menu.platform.web_browser_action("resume")
	next_poll = 0; menu.refresh()

## Private windows need the headset's browser (Gecko); the PC's reports none.
func private_windows() -> bool:
	return data.get("private_windows", false) and Methods.supports(menu.platform, "web_browser_command")
func is_private(id: int) -> bool: return bool(window_state(id).get("private", false))
## The other open windows a tab of window [id] may join: private and ordinary ones never mix.
func peers(id: int) -> Array:
	return live_window_ids().filter(func(other): return other != id and is_private(other) == is_private(id))
## The browser on a private window: the one there is, or a new one beside the ordinary ones.
func open_private() -> void:
	if not supported() or not private_windows(): return
	var there := live_window_ids().filter(is_private)
	if there.is_empty(): menu.platform.web_browser_command(JSON.stringify({"action": "new_private_window"}))
	open()
	if not there.is_empty(): menu.platform.web_browser_command(JSON.stringify({"action": "focus", "window": there[0]}))
## An address a private page was handed over by leaves the browser home with the last private window.
var _private_address := ""
func _forget_private_address() -> void:
	if _private_address.is_empty() or data.get("tab_list", []).any(func(item): return item.get("private", false)): return
	if menu.web_video.address == _private_address: menu.web_video.address = ""
	_private_address = ""

func close(force_release: bool = false) -> void:
	# Scene selection (including its image picker) temporarily owns the library.
	# Ordinary menu polling/dismissal must not close or hibernate the original page.
	if scene_suspended and not force_release: return
	scene_suspended = false
	var retaining: bool = playback_return.get("retained", false) and playback_return.get("opening", false)
	ChineseInput.close("browser"); _keyboard_seen = 0; _keyboard_target.clear()
	cancel()
	if handoff: _cancel_handoff()
	library.reset()
	history.reset()
	menu.system_text_input.cancel("web_browser")
	if (opened or force_release) and supported() and not retaining: menu.platform.web_browser_action("hibernate")
	opened = false; handoff = false; handoff_waiting_pause = false; pause_started = 0
	LocalMediaLibrary.set_busy(menu.platform, "web", false)
	opening = false; window_action.clear()
	handoff_context.clear()
	# Hidden windows hold a stale world pose relative to the current head.
	for item in windows.values():
		if item.visible: item.save_layout()
		item.dismiss()
	tabs_open = false

func set_scene_suspended(value: bool) -> void:
	if scene_suspended == value: return
	scene_suspended = value and opened
	if scene_suspended:
		if handoff: _cancel_handoff()
		cancel(); menu.system_text_input.cancel("web_browser"); ChineseInput.close("browser")
		for item in windows.values():
			item.effect_controls.finish_drag(); item.effect_controls._hide_controls(); item.dismiss()
	elif active():
		next_poll = 0; tick(); menu.refresh()

func tick() -> void:
	if netflix.active: netflix.tick(Time.get_ticks_msec())
	sync_effects()
	_sync_chinese_mode()
	if menu.visible and menu.section == menu.Section.WEB and supported() and Time.get_ticks_msec() >= saved_poll:
		saved_poll = Time.get_ticks_msec() + 1000
		# Up to 1000 bookmarks: skip parsing and deep comparison when nothing changed.
		var raw := str(menu.platform.web_browser_library())
		var library: Variant = null if raw == _saved_raw else JSON.parse_string(raw)
		_saved_raw = raw
		if library is Dictionary:
			var changed: bool = library != saved
			saved = library
			self.library.accept(saved)
			if not opened:
				var snapshot: Variant = JSON.parse_string(str(menu.platform.web_browser_status()))
				if snapshot is Dictionary and snapshot != data: data = snapshot; changed = true
			if changed and (not opened or hand.is_empty()): menu.refresh()
	if not active():
		if opened and not scene_suspended: close()
		# The page keeps playing behind the scene picker. Follow playback changes
		# without restoring its windows or starting a handoff.
		if not scene_suspended or not supported(): return
	if Time.get_ticks_msec() < next_poll: return
	next_poll = Time.get_ticks_msec() + 250
	var raw := str(menu.platform.web_browser_status())
	if raw != _status_raw:
		var parsed: Variant = JSON.parse_string(raw)
		if not parsed is Dictionary: return
		_status_raw = raw; data = parsed
		_forget_private_address()
	if scene_suspended: return
	_record_webpage_playback()
	LocalMediaLibrary.set_busy(menu.platform, "web", data.get("videos", []).any(func(item): return item is Dictionary and item.get("playing", false)))
	_track_downloads()
	_track_page_notice()
	if not download_notice.is_empty() and Time.get_ticks_msec() >= int(download_notice.until):
		download_notice.clear(); refresh_windows()
	var next_focus := int(data.get("focused_window", 1))
	if focused_window != next_focus:
		cancel(); menu.system_text_input.cancel("web_browser")
		history.reset()
		tabs_open = false; window_action.clear(); _signature = ""
	focused_window = next_focus
	_sync_chinese_keyboard()
	if window_action.get("command") == "move_tab" and not data.get("tab_list", []).any(func(item): return int(item.id) == int(window_action.get("tab", 0)) and int(item.window) == focused_window):
		window_action.clear()
	var ids := live_window_ids()
	var tabs: Array = data.get("tab_list", [])
	if not tabs.is_empty():
		for id in spatial_auto_page.keys():
			if not tabs.any(func(item): return int(item.id) == id): spatial_auto_page.erase(id)
		for id in focus_regions.keys():
			if not tabs.any(func(item): return int(item.id) == id): focus_regions.erase(id); video_regions.erase(id)
		for id in page_turns.keys():
			if not tabs.any(func(item): return int(item.id) == id): page_turns.erase(id)
	if opening and not ids.is_empty():
		_opening_shown = true
		if data.get("active", false): opening = false
	# Waiting on would leave a hidden browser owning every ray press, with no menu to leave it by.
	if opening and ids.is_empty() and (_opening_shown or Time.get_ticks_msec() - _opening_since > OPENING_MS): opening = false
	if not opening and ids.is_empty():
		close(); list_mode = ""; menu.refresh(); return
	paired_layout = ids.size() > 1
	_sync_footer_window(ids)
	for item in windows.values():
		if item.visible and item.window_id not in ids:
			cancel(); item.save_layout(); item.dismiss(); item.placed = false
	for id in ids:
		var created: bool = not windows.has(id) or not windows[id].placed
		ensure_window(id)
		windows[id].sync_page_state()
		if (created and windows.values().any(func(item): return item.window_id != id and item.visible and item.on_screen())) or force_floating_on_open:
			windows[id].set_mode("floating")
	if not opening: force_floating_on_open = false
	_apply_cinema_claim(ids)
	for id in ids:
		windows[id].sync_fullscreen(window_state(id))
		windows[id].sync_page_beta_visibility()
	sync_effects()
	if handoff and (str(data.get("handoff_url", data.get("url", ""))) != handoff_uri or int(data.get("tab_id", 0)) != handoff_tab or int(data.get("navigation", 0)) != handoff_navigation):
		if handoff_context.get("bilibili", false):
			DiagnosticLog.trail("web_beta.cancelled", "code=browser_page_changed")
		_cancel_handoff()
	if handoff and not str(handoff_context.get("selection", "")).is_empty() and (direct_target(data, str(handoff_context.selection)).is_empty() if handoff_context.get("direct", false) else selected_beta_target(data, str(handoff_context.selection)).is_empty()):
		menu.web_video.result = {"error_code": "browser_page_changed"}; _handoff_failed()
	if not menu.system_text_input.active("web_browser"):
		draft = "" if data.get("url", "") == "about:blank" else str(data.get("url", ""))
	_poll_beta_button()
	if handoff and handoff_context.has("prepare_token"):
		var selection := str(data.get("direct_selection", ""))
		if direct_target(data, selection).get("spatial_file", false):
			handoff_context.erase("prepare_token")
			handoff_context.direct = true
			handoff_context.selection = selection
			spatial_auto_page[handoff_tab] = [handoff_navigation, str(data.url).get_slice("?", 0).get_slice("#", 0)]
			_begin_beta_pause()
		elif Time.get_ticks_msec() - handoff_started_ms > 20000:
			menu.web_video.result = {"error_code": "browser_playback_required"}
			_handoff_failed()
		elif data.get("videos", []).any(func(item): return str(item.get("id", "")).begins_with("spatial-")):
			_video_command("prepare_spatial", handoff_context)
	if not handoff and playback_return.is_empty() and data.get("active", false):
		var selection := str(data.get("direct_selection", ""))
		if not selection.is_empty() and direct_target(data, selection).get("spatial_playing", false):
			var tab := int(data.tab_id)
			var page := [data.navigation, str(data.url).get_slice("?", 0).get_slice("#", 0)]
			if spatial_auto_page.get(tab) != page:
				_begin_handoff(false, selection)
				if handoff: spatial_auto_page[tab] = page
	if handoff and Time.get_ticks_msec() - handoff_started_ms > (30000 if handoff_beta else 90000):
		menu.web_video.result = {"error_code": "timeout"}
		_handoff_failed()
	if handoff and handoff_waiting_pause:
		if _pause_confirmed():
			if handoff_context.get("bilibili", false):
				DiagnosticLog.trail("web_beta.pause_confirmed")
			handoff_waiting_pause = false
			handoff_start_ms = _playhead(true)
			handoff_context.position_ms = _playhead()
			if handoff_context.get("direct", false): menu.web_video.open_captured(str(handoff_context.selection))
			else: menu.web_video.resolve(handoff_beta, str(handoff_context.get("selection", "")))
			if menu.web_video.pending == 0: _handoff_failed()
		elif Time.get_ticks_msec() - pause_started > 5000:
			menu.web_video.result = {"error_code": "browser_pause_timeout"}
			_handoff_failed()
	if handoff and not handoff_context.has("prepare_token") and not handoff_waiting_pause and menu.web_video.pending == 0:
		if menu.web_video.result.get("state", "") == "ready":
			if pause_started == 0:
				handoff_start_ms = _playhead(true)
				pause_started = Time.get_ticks_msec()
				handoff_context.pause_token = _next_pause_token()
				_video_command("pause_tab", handoff_context)
			elif _pause_confirmed():
				_discard_playback_return()
				playback_return = handoff_context.duplicate(true)
				playback_return.native_uri = str(menu.web_video.result.get("uri", ""))
				playback_return.retained = true
				var screen: Array = windows.values().filter(func(item): return item.visible and item.on_screen())
				playback_return.cinema_window = screen[0].window_id if not screen.is_empty() else 0
				var keep_browser := live_window_ids().size() > 1
				# Every browser handoff keeps its acknowledged pause and live document,
				# including explicit legacy media-server buttons.
				# Arm before choose(): menu dismissal and the main player both close.
				playback_return.opening = true
				_video_command("retain_page", playback_return.merged({"hide": not keep_browser}, true))
				if handoff_context.get("bilibili", false):
					DiagnosticLog.trail("web_beta.open_native", "id=%d" % int(menu.web_video.result.get("id", 0)))
				handoff = false; pause_started = 0
				menu.web_video.choose({"web_video": "play", "start_ms": handoff_start_ms, "keep_browser": keep_browser}); return
			elif Time.get_ticks_msec() - pause_started > 5000:
				menu.web_video.result = {"error_code": "browser_pause_timeout"}
				_handoff_failed()
		else: _handoff_failed()
	# Only fields the chrome draws. Window states also carry each video's advancing time;
	# comparing those rebuilt every browser window four times a second during playback.
	var chrome: Array = data.get("windows", []).map(func(item): return [item.get("id"), item.get("tab_id"), item.get("url"),
		item.get("title"), item.get("back"), item.get("forward"), item.get("error"), item.get("error_reason"), item.get("http_status"), item.get("editing"), item.get("loading"), item.get("start_page"), item.get("network_capture_available"), item.get("network_capture_enabled"), beta_site_available(item), beta_media_ready(item), item.get("prompt", {}).get("id", 0), item.get("element", {}).get("id", 0), item.get("login_offer", {}).get("id", 0)])
	var signature := str([draft, data.get("back"), data.get("forward"), data.get("error"), handoff_error, menu.diagnostic_quick,
		chrome, not (cinema_provider.call() if cinema_provider.is_valid() else {}).is_empty(), data.get("tab_list", []), data.get("operation_error", ""), data.get("loading"), data.get("start_page"), data.get("videos", []).size(), data.get("direct_selection", ""), data.get("native_supported", false), _download_states(), data.get("extensions", {}), data.get("site_data", {}), data.get("logins", []).size(), data.get("login_offer", true), prompts.logins_window, handoff, handoff_beta, data.get("editing", false), data.get("network_capture_available"), data.get("network_capture_enabled"), beta_site_available(data), beta_media_ready(data), menu.web_video.result.get("state", "")])
	if signature != _signature and hand.is_empty():
		# Do not consume changes while the page owns the pointer: release must redraw
		# even if media readiness and the rest of the native snapshot stay unchanged.
		_signature = signature
		menu.refresh()

func _poll_beta_button() -> void:
	var serial := int(data.get("beta_request", data.get("weibo_request", 0)))
	var tab := int(data.get("tab_id", 0))
	if serial <= int(beta_button_seen.get(tab, 0)) or not data.get("active", false): return
	beta_button_seen[tab] = serial
	var selection := str(data.get("beta_selection", data.get("weibo_selection", "")))
	if not selected_beta_target(data, selection).is_empty():
		_begin_handoff(true, selection)
	elif data.get("bilibili_beta_available", false):
		DiagnosticLog.trail("web_beta.click", "entry=page valid_target=false")

func sports_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("sports_kind", "") in ["hls", "vod"] and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or item.selection == selection))
	return candidates[0] if candidates.size() == 1 else {}

func selected_beta_target(current: Dictionary, selection: String) -> Dictionary:
	if not selection.is_empty():
		var sports := sports_target(current, selection)
		if not sports.is_empty(): return sports
	var candidates: Array = current.get("videos", []).filter(func(item): return (item.get("weibo_ready", false) or item.get("bilibili_ready", false) or item.get("douyin_ready", false) or item.get("tencent_ready", false) or item.get("mango_ready", false) or item.get("migu_ready", false) or item.get("cctv_ready", false) or item.get("youku_ready", false) or item.get("iqiyi_ready", false) or item.get("niconico_ready", false) or item.get("twitch_ready", false) or item.get("tiktok_ready", false) or item.get("instagram_ready", false) or item.get("odysee_ready", false) or item.get("archive_ready", false) or item.get("naver_ready", false) or item.get("reddit_ready", false) or item.get("streamable_ready", false) or item.get("redbull_ready", false) or item.get("ted_ready", false) or item.get("dailymotion_ready", false)) and not item.get("protected", false) and str(item.get("selection", "")) == selection)
	return candidates[0] if not selection.is_empty() and candidates.size() == 1 else {}

func weibo_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("weibo_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty())
	if not selection.is_empty():
		candidates = candidates.filter(func(item): return str(item.get("selection", "")) == selection)
	else:
		var selected: Array = candidates.filter(func(item): return item.get("weibo_selected", false))
		if not selected.is_empty(): candidates = selected
	return candidates[0] if candidates.size() == 1 else {}

func tencent_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("tencent_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func cctv_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item):
		var identity := str(item.get("selection", ""))
		return item.get("cctv_ready", false) and not item.get("protected", false) and not identity.is_empty() and (selection.is_empty() or identity == selection))
	return candidates[0] if candidates.size() == 1 else {}

func migu_target(current: Dictionary) -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("migu_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty())
	return candidates[0] if candidates.size() == 1 else {}

func mango_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("mango_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func youku_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("youku_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func niconico_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("niconico_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func twitch_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("twitch_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func tiktok_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("tiktok_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func instagram_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("instagram_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func ted_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("ted_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func redbull_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("redbull_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func streamable_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("streamable_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func reddit_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("reddit_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func naver_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("naver_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func archive_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("archive_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func odysee_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("odysee_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func dailymotion_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("dailymotion_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func iqiyi_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("iqiyi_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func douyin_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("douyin_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func _record_webpage_playback() -> void:
	if Time.get_ticks_msec() < _next_media_diagnostic: return
	var site := "bilibili" if data.get("bilibili_beta_available", false) else "douyin" if data.get("douyin_beta_available", false) else ""
	if site.is_empty() or data.get("private", false): return
	_next_media_diagnostic = Time.get_ticks_msec() + 30000
	# Playing elements first: a feed preloads several, and the one on show was past the first two.
	var videos: Array = data.get("videos", []).filter(func(item): return not item.get("playback", {}).is_empty())
	videos.sort_custom(func(a, b): return bool(a.get("playing", false)) and not bool(b.get("playing", false)))
	for index in mini(videos.size(), 4):
		var item: Dictionary = videos[index]
		var sample := {"index": index}
		for key in ["playing", "time", "width", "height", "bilibili_ready", "douyin_ready"]:
			sample[key] = item.get(key, 0)
		sample.merge(item.get("playback", {}))
		# The Beta ring holds 64 steps of about 180 bytes: two elements, their state ahead of the counters,
		# so clicks and hand-overs stay in it; the event log keeps every field of all four.
		if index < 2: DiagnosticLog.trail("web_beta.webpage", "site=%s %s" % [site, JSON.stringify(sample, "", false)])
		DiagnosticLog.record("web_beta_webpage", sample.merged({"site": site, "videos": videos.size()}))

func bilibili_target(current: Dictionary, selection: String = "") -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("bilibili_ready", false) and not item.get("protected", false) and not str(item.get("selection", "")).is_empty() and (selection.is_empty() or str(item.selection) == selection))
	return candidates[0] if candidates.size() == 1 else {}

func direct_target(current: Dictionary, selection: String) -> Dictionary:
	var candidates: Array = current.get("videos", []).filter(func(item): return item.get("direct_ready", false) and not item.get("protected", false) and str(item.get("selection", "")) == selection)
	return candidates[0] if not selection.is_empty() and candidates.size() == 1 else {}

func _begin_handoff(beta: bool = false, selection: String = "") -> void:
	var direct := false
	var spatial_auto := not beta and not selection.is_empty()
	if spatial_auto and not Methods.supports(menu.platform, "web_video_open_captured"): return
	if not beta and not str(data.get("direct_selection", "")).is_empty() and Methods.supports(menu.platform, "web_video_open_captured"):
		var fresh: Variant = JSON.parse_string(menu.platform.web_browser_status())
		if not fresh is Dictionary or int(fresh.get("focused_window", 1)) != focused_window: return
		for key in ["url", "tab_id", "navigation"]:
			if fresh.get(key) != data.get(key): return
		selection = str(fresh.get("direct_selection", ""))
		if selection != str(data.get("direct_selection", "")): return
		var target := direct_target(fresh, selection)
		if target.is_empty() or (spatial_auto and (not fresh.get("active", false) or not target.get("spatial_playing", false))): return
		direct = true
	if beta:
		# The button snapshot can be one poll behind a sidebar navigation or media change.
		# Revalidate before pausing or disturbing an existing resolver.
		var fresh: Variant = JSON.parse_string(menu.platform.web_browser_status())
		var available: bool = fresh is Dictionary and beta_site_available(fresh) and beta_media_ready(fresh, selection)
		if data.get("bilibili_beta_available", false):
			var entry := "toolbar" if selection.is_empty() else "page"
			DiagnosticLog.trail("web_beta.click", "entry=%s valid_target=%s" % [entry, available])
		if not available: return
		if int(fresh.get("focused_window", 1)) != focused_window: return
		for key in ["url", "tab_id", "navigation"]:
			if fresh.get(key) != data.get(key): return
		if not selection.is_empty() and selected_beta_target(fresh, selection).is_empty(): return
		var sports := sports_target(fresh, selection)
		var previous_sports := sports_target(data, selection)
		if not previous_sports.is_empty() or not sports.is_empty():
			if sports.is_empty() or sports.get("selection") != previous_sports.get("selection"): return
			selection = str(sports.selection)
		if fresh.get("bilibili_beta_available", false):
			var target := bilibili_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("weibo_beta_available", false):
			var target := weibo_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("tencent_beta_available", false):
			var target := tencent_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("cctv_beta_available", false):
			var target := cctv_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("migu_beta_available", false):
			var target := migu_target(fresh) if selection.is_empty() else selected_beta_target(fresh, selection)
			if not target.get("migu_ready", false): return
			selection = str(target.selection)
		if fresh.get("mango_beta_available", false):
			var target := mango_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("youku_beta_available", false):
			var target := youku_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("niconico_beta_available", false):
			var target := niconico_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("twitch_beta_available", false):
			var target := twitch_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("tiktok_beta_available", false):
			var target := tiktok_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("instagram_beta_available", false):
			var target := instagram_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("ted_beta_available", false):
			var target := ted_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("redbull_beta_available", false):
			var target := redbull_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("streamable_beta_available", false):
			var target := streamable_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("reddit_beta_available", false):
			var target := reddit_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("naver_beta_available", false):
			var target := naver_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("archive_beta_available", false):
			var target := archive_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("odysee_beta_available", false):
			var target := odysee_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("dailymotion_beta_available", false):
			var target := dailymotion_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("iqiyi_beta_available", false):
			var target := iqiyi_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		if fresh.get("douyin_beta_available", false):
			var target := douyin_target(fresh, selection)
			if target.is_empty(): return
			selection = str(target.selection)
		data = fresh; _status_raw = ""
	if handoff: _cancel_handoff()
	handoff_error.clear()
	handoff_beta = beta
	handoff_waiting_pause = false
	handoff_started_ms = Time.get_ticks_msec(); pause_started = 0
	handoff_uri = str(data.get("handoff_url", data.get("url", "")))
	handoff_tab = int(data.get("tab_id", 0)); handoff_navigation = int(data.get("navigation", 0))
	var sports_kind := str(sports_target(data, selection).get("sports_kind", "")) if beta else ""
	handoff_context = {"direct": direct, "sports_kind": sports_kind, "bilibili": beta and data.get("bilibili_beta_available", false), "tencent": sports_kind == "vod" or beta and data.get("tencent_beta_available", false), "tab": handoff_tab, "window": focused_window, "navigation": handoff_navigation,
		"douyin": data.get("douyin_beta_available", false), "iqiyi": data.get("iqiyi_beta_available", false), "youku": data.get("youku_beta_available", false), "niconico": data.get("niconico_beta_available", false), "twitch": data.get("twitch_beta_available", false), "tiktok": data.get("tiktok_beta_available", false), "instagram": data.get("instagram_beta_available", false), "ted": data.get("ted_beta_available", false), "redbull": data.get("redbull_beta_available", false), "naver": data.get("naver_beta_available", false), "reddit": data.get("reddit_beta_available", false), "streamable": data.get("streamable_beta_available", false), "archive": data.get("archive_beta_available", false), "odysee": data.get("odysee_beta_available", false), "dailymotion": data.get("dailymotion_beta_available", false), "mango": data.get("mango_beta_available", false), "migu": data.get("migu_beta_available", false), "cctv": data.get("cctv_beta_available", false), "origin": handoff_uri, "request": int(data.get("fullscreen_request", 0)), "selection": selection,
		"was_playing": data.get("videos", []).any(func(item): return (selection.is_empty() or str(item.get("selection", "")) == selection) and item.get("playing", false))}
	handoff_context.position_ms = _playhead()
	menu.web_video.address = str(data.get("url", ""))
	handoff_context.private = bool(data.get("private", false))
	if handoff_context.private: _private_address = menu.web_video.address
	if not beta and not direct and data.get("spatial_cover", false):
		if menu.web_video.pending > 0: menu.web_video.close()
		menu.web_video.result = {}
		handoff_context.prepare_token = _next_pause_token()
		handoff = true
		return
	if beta or direct or pause_on_handoff:
		# The selected button always uses its current, explicitly selected source.
		if menu.web_video.pending > 0: menu.web_video.close()
		menu.web_video.result = {}
		handoff = true
		_begin_beta_pause()
		return
	menu.web_video.resolve(); handoff = menu.web_video.pending > 0
	if not handoff: _handoff_failed()

func beta_media_ready(current: Dictionary, selection: String = "") -> bool:
	if not sports_target(current, selection).is_empty(): return true
	if current.get("cctv_beta_available", false):
		var programme := cctv_target(current, selection)
		return not programme.is_empty() and not programme.get("playback", {}).get("seeking", false)
	if not selection.is_empty(): return not selected_beta_target(current, selection).is_empty()
	return not douyin_target(current).is_empty() or not weibo_target(current).is_empty() or not tencent_target(current).is_empty() or not mango_target(current).is_empty() or not migu_target(current).is_empty() or not youku_target(current).is_empty() or not iqiyi_target(current).is_empty() or not niconico_target(current).is_empty() or not twitch_target(current).is_empty() or not tiktok_target(current).is_empty() or not instagram_target(current).is_empty() or not odysee_target(current).is_empty() or not archive_target(current).is_empty() or not naver_target(current).is_empty() or not reddit_target(current).is_empty() or not streamable_target(current).is_empty() or not redbull_target(current).is_empty() or not ted_target(current).is_empty() or not dailymotion_target(current).is_empty() or not bilibili_target(current).is_empty()

func beta_site_available(current: Dictionary) -> bool:
	if not sports_target(current).is_empty(): return true
	return current.get("bilibili_beta_available", false) or current.get("douyin_beta_available", false) or current.get("weibo_beta_available", false) or current.get("tencent_beta_available", false) or current.get("mango_beta_available", false) or current.get("migu_beta_available", false) or current.get("cctv_beta_available", false) or current.get("youku_beta_available", false) or current.get("iqiyi_beta_available", false) or current.get("niconico_beta_available", false) or current.get("twitch_beta_available", false) or current.get("tiktok_beta_available", false) or current.get("instagram_beta_available", false) or current.get("odysee_beta_available", false) or current.get("archive_beta_available", false) or current.get("naver_beta_available", false) or current.get("reddit_beta_available", false) or current.get("streamable_beta_available", false) or current.get("redbull_beta_available", false) or current.get("ted_beta_available", false) or current.get("dailymotion_beta_available", false)

func handoff_status() -> String:
	if handoff_waiting_pause: return I18n.t("Pausing web video…")
	if handoff_context.get("direct", false): return I18n.t("Loading…")
	return I18n.t("Finding video…")

func _begin_beta_pause() -> void:
	handoff_waiting_pause = true
	pause_started = maxi(1, Time.get_ticks_msec())
	handoff_context.pause_token = _next_pause_token()
	_video_command("pause_tab", handoff_context)

func _next_pause_token() -> int:
	last_pause_token = maxi(last_pause_token + 1, Time.get_ticks_msec() + 1)
	return last_pause_token

func _pause_confirmed() -> bool:
	var current := window_state(focused_window)
	if int(current.get("pause_token", 0)) != int(handoff_context.get("pause_token", -1)) or not bool(current.get("pause_confirmed", not current.get("playing", true))):
		return false
	if handoff_beta and handoff_context.get("cctv", false):
		# A pause acknowledgement can arrive before the current programme has finished seeking.
		return beta_media_ready(current, str(handoff_context.get("selection", "")))
	return true

func _cancel_handoff() -> void:
	menu.web_video.close()
	if pause_started > 0: _video_command("resume_tab", handoff_context.merged({"restore_paused": true}, true))
	handoff = false; handoff_waiting_pause = false; pause_started = 0; handoff_context = {}

## The handoff button reads Cancel while it works. Pressing it is the user's choice,
## not a failure: no failure panel and no send-log prompt.
func _user_cancel_handoff() -> void:
	if handoff_context.get("bilibili", false):
		DiagnosticLog.trail("web_beta.cancelled", "code=user waiting_pause=%s" % handoff_waiting_pause)
	_cancel_handoff()
	handoff_error.clear()
	menu.web_video.result = {}

func _handoff_failed() -> void:
	var code := str(menu.web_video.result.get("error_code", ""))
	if code.is_empty() or not code.is_valid_identifier(): code = "unknown"
	if handoff_context.get("bilibili", false):
		DiagnosticLog.trail("web_beta.handoff_failed", "waiting_pause=%s code=%s" % [handoff_waiting_pause, code])
	var report := {"stage": "handoff", "error_code": code, "waiting_pause": handoff_waiting_pause}
	if code == "browser_playback_required":
		report.entry = "captured_file" if handoff_context.get("direct", false) else "beta" if handoff_beta else "legacy"
		if menu.web_video.result.get("capture") is Dictionary:
			report.capture = menu.web_video.result.capture
	handoff_error = _failure(handoff_context, menu.web_video.error_hint(), report)
	_cancel_handoff()
	menu.web_video.result = {}

## The send-log button as its upload goes: send, busy, sent with the code, or saving once sending failed.
func failure_log_state() -> Dictionary:
	var upload: Dictionary = menu.diagnostic_quick if str(menu.diagnostic_quick.get("identity", "")) == str(handoff_error.get("failure_id", "-")) else {}
	if upload.has("busy"): return {"icon": "cloud", "enabled": false, "tip": I18n.t("Uploading…" if upload.busy == "upload" else "Saving…")}
	if upload.has("code"): return {"icon": "check", "tip": I18n.t("Uploaded · code %s") % str(upload.code) + "\n" + I18n.t("Quote this code when contacting %s") % DiagnosticLog.SUPPORT_EMAIL}
	if upload.has("path"): return {"icon": "check", "tip": I18n.t("Saved to %s") % str(upload.path).get_base_dir()}
	if upload.has("save_error"): return {"icon": "save", "action": "save", "tip": str(upload.save_error)}
	if upload.has("error"): return {"icon": "save", "action": "save", "tip": str(upload.error) + "\n" + I18n.t("Save log")}
	return {"icon": "cloud", "action": "upload", "tip": I18n.t("Send log") + "\n" + I18n.t(DiagnosticLog.UPLOAD_TIP)
		+ "\n" + I18n.t("Includes this page's address, without sign-in details or private servers")}

func _draw_failure_log(host: Node, at: Vector2) -> void:
	var entry := failure_log_state()
	host._button(FAILURE_LOG, "", at, host.TOOL_SIZE, entry.get("enabled", true), entry.icon)
	host._tips[FAILURE_LOG] = entry.tip
	if not entry.get("enabled", true): host._buttons.back()["hover_disabled"] = true

func owns_handoff(host: Node, context: Dictionary) -> bool:
	var current := window_state(host.window_id)
	return not context.is_empty() and int(context.get("window", 0)) == host.window_id and int(context.get("tab", 0)) == int(current.get("tab_id", 0)) and int(context.get("navigation", 0)) == int(current.get("navigation", 0)) and str(context.get("origin", "")) == str(current.get("handoff_url", current.get("url", "")))

## Same reasons as WebBrowserLoadError.kt; an HTTP error names its class and code.
const LOAD_ERRORS := {"dns": "Server not found", "offline": "No network connection", "timeout": "Connection timed out",
	"refused": "Connection refused", "interrupted": "Connection interrupted", "certificate": "Untrusted certificate",
	"secure": "Secure connection failed", "proxy": "Proxy unavailable", "redirect": "Too many redirects",
	"content": "Page content error", "address": "Unsupported address", "blocked": "Page blocked"}

## The page's load failure or the top document's HTTP error for the address bar, "" when it loaded.
static func load_status(state: Dictionary) -> String:
	var error := str(state.get("error", ""))
	if error == "page_load_failed": return I18n.t(LOAD_ERRORS.get(str(state.get("error_reason", "")), "Unable to load page"))
	if error in ["browser_crashed", "browser_stopped"]: return I18n.t("Page stopped")
	if not error.is_empty(): return I18n.t("Unable to load page")
	var code := int(state.get("http_status", 0))
	if code < 400 or code > 599: return ""
	var label: String = "Server error" if code >= 500 else {404: "Page not found", 410: "Page not found", 401: "Sign-in required",
		407: "Sign-in required", 403: "Access denied", 429: "Too many requests"}.get(code, "Request error")
	return "%s · HTTP %d" % [I18n.t(label), code]

## Put the claimed window on the cinema screen once the session lists it; the others float.
func _apply_cinema_claim(ids: Array) -> void:
	if cinema_claim == 0 or ids.is_empty(): return
	var id: int = cinema_claim if ids.has(cinema_claim) else focused_window if ids.has(focused_window) else int(ids[0])
	cinema_claim = 0
	var host: Node = windows.get(id)
	if host == null or host.cinema().is_empty() or host.on_screen(): return
	for other in windows.values():
		if other != host and other.on_screen(): other.set_mode("floating"); other.save_layout()
	host.set_mode("cinema"); host.save_layout()

func prepare_native_playback() -> void:
	# Explicit player takeover owns the cinema screen. Keep browser pages available
	# as floating windows; no second extraction or playback request is issued.
	for item in windows.values():
		if item.visible and item.on_screen(): item.set_mode("floating")
	refresh_windows()

func _video_command(action: String, context: Dictionary) -> void:
	if not Methods.supports(menu.platform, "web_browser_command"): return
	var command := context.duplicate(true); command.action = action
	menu.platform.web_browser_command(JSON.stringify(command))

func has_playback_return(uri: String) -> bool:
	return not playback_return.is_empty() and (playback_return.get("opening", false) or str(playback_return.get("native_uri", "")) == uri)

func playback_selected(uri: String, browser_handoff: bool = false) -> void:
	if not browser_handoff or str(playback_return.get("native_uri", "")) != uri: _discard_playback_return()

func _discard_playback_return() -> void:
	if playback_return.get("retained", false): _video_command("release_retained_page", playback_return)
	playback_return.clear()

## The failure the address bar shows, with what its log report says about the page (failure_page).
func _failure(context: Dictionary, message: String, report: Dictionary) -> Dictionary:
	_failure_count += 1
	return context.merged({"message": message, "failure_id": "web:%d" % _failure_count,
		"report": report.merged({"site": "private"} if context.get("private", false) else failure_page(str(context.get("origin", "")))).merged({"category": "web", "trigger": "web_beta"})})

## Query keys that name a public video (YouTube v/list, Bilibili p, ...); every other one is left out.
const FAILURE_PAGE_PARAMS := ["v", "list", "p", "id", "vid", "bvid", "aid", "ep_id", "season_id"]

## The page a failure happened on, as far as reproducing it needs: host and path plus the public
## video keys, never sign-in parts, fragments or other query values. A server of the user's own
## (an address, a port, a local name) is only "private". The log's own masking (DiagnosticLogs.redact)
## still runs over all of it.
static func failure_page(url: String) -> Dictionary:
	var rest := url.get_slice("://", 1) if url.contains("://") else url
	rest = rest.get_slice("#", 0)
	var authority := rest.get_slice("?", 0).get_slice("/", 0)
	var host := authority.substr(authority.rfind("@") + 1).to_lower()
	var name := host.get_slice(":", 0)
	if host.begins_with("[") or host.contains(":") or not name.contains(".") or name.replace(".", "").is_valid_int() \
			or name.get_extension() in ["local", "lan", "home", "internal", "localhost", "test", "arpa"]:
		return {"site": "private"}
	var scheme := url.get_slice("://", 0).to_lower() if url.contains("://") else "https"
	var page := {"site": name, "page": scheme + "://" + name + rest.get_slice("?", 0).trim_prefix(authority).left(200)}
	var params := {}
	var query := rest.get_slice("?", 1) if rest.contains("?") else ""
	for pair in query.split("&", false):
		var key := pair.get_slice("=", 0)
		var value := pair.get_slice("=", 1)
		if key in FAILURE_PAGE_PARAMS and pair.contains("=") and RegEx.create_from_string("^[A-Za-z0-9_.-]{1,64}$").search(value):
			params[key] = value
	if not params.is_empty(): page.page_params = params
	return page

## [failure] (failed only): the player's message, error and report, shown on the page it returns to.
func restore_playback(failed: bool, position_ms: int = -1, failure: Dictionary = {}) -> void:
	if playback_return.is_empty(): return
	var context := playback_return.duplicate(true); playback_return.clear()
	if failed:
		var message := str(failure.get("message", ""))
		handoff_error = _failure(context, message if not message.is_empty() else I18n.t("Playback failed"),
			{"stage": "native", "error": str(failure.get("error", "")), "source": str(failure.get("source", "")), "failure": failure.get("failure", {})})
	if position_ms >= 0: context.position_ms = position_ms
	context.play = failed and bool(context.get("was_playing", false))
	context.exit_fullscreen = not failed
	menu.section = menu.Section.WEB; list_mode = ""; tabs_open = false
	# Retained returns never wake a replacement session after a crash/navigation.
	open("", context if context.get("retained", false) else {})
	# The film closed with the player: a page that was on the screen goes back there.
	if int(context.get("cinema_window", 0)) > 0: cinema_claim = int(context.cinema_window)
	if cinema_claim != 0: force_floating_on_open = false
	if context.get("retained", false):
		_video_command("resume_tab", context.merged({"was_playing": false, "restore_paused": failed}, true))
	if context.get("fullscreen", false): _video_command("restore_video", context)
	else:
		# The button can hand off without a fullscreen video capture. Restore the
		# original tab/window without navigating again or addressing stale media.
		if not context.get("retained", false): _video_command("select", context)
		if context.get("direct", false): _video_command("restore_direct", context)
		elif context.get("sports_kind", "") != "hls" and not str(context.get("selection", "")).is_empty(): _video_command("restore_bilibili" if context.get("bilibili", false) else "restore_tencent" if context.get("tencent", false) else "restore_douyin" if context.get("douyin", false) else "restore_iqiyi" if context.get("iqiyi", false) else "restore_dailymotion" if context.get("dailymotion", false) else "restore_odysee" if context.get("odysee", false) else "restore_archive" if context.get("archive", false) else "restore_naver" if context.get("naver", false) else "restore_reddit" if context.get("reddit", false) else "restore_streamable" if context.get("streamable", false) else "restore_redbull" if context.get("redbull", false) else "restore_ted" if context.get("ted", false) else "restore_instagram" if context.get("instagram", false) else "restore_tiktok" if context.get("tiktok", false) else "restore_twitch" if context.get("twitch", false) else "restore_niconico" if context.get("niconico", false) else "restore_youku" if context.get("youku", false) else "restore_cctv" if context.get("cctv", false) else "restore_migu" if context.get("migu", false) else "restore_mango" if context.get("mango", false) else "restore_weibo", context)
	menu.web_video.result = {}; next_poll = 0

func live_window_ids() -> Array:
	if data.has("windows"):
		return data.windows.filter(func(item): return int(item.get("tab_id", 0)) > 0).map(func(item): return int(item.id))
	return [int(data.get("focused_window", 1))] if not data.get("url", "").is_empty() else []
func max_windows() -> int: return int(data.get("max_windows", 2 if low_end else 4))
func default_window_offset(id: int) -> Vector3:
	var peers: Array = windows.values().filter(func(item): return item.window_id != id and item.visible)
	if peers.is_empty(): return Vector3(0, -0.05, -1.8)
	var frame: Transform3D = preload("res://scripts/interface_move.gd").menu_head(peers[0].head(), peers[0].following_head())
	var candidates := [Vector3(1.55, -0.05, -2.2), Vector3(-1.55, -0.05, -2.2), Vector3(0, 1.15, -2.2), Vector3(0, -1.25, -2.2)]
	var best: Vector3 = candidates[0]; var clearance := -1.0
	for candidate in candidates:
		var gap := INF
		for peer in peers: gap = minf(gap, (frame * candidate).distance_to(peer.to_global(peer.move_centre())))
		if gap > clearance: best = candidate; clearance = gap
	return best
func ensure_window(id: int, show: bool = true) -> void:
	if not menu.is_inside_tree(): return
	if footer_window_id == 0: footer_window_id = id
	if not windows.has(id):
		var item := preload("res://scripts/web_browser_window.gd").new()
		item.configure(self, id); menu.get_tree().root.add_child(item); windows[id] = item
		if window_created.is_valid(): window_created.call(item)
	if show and not windows[id].visible: windows[id].show_window()

func _sync_footer_window(ids: Array) -> void:
	if ids.has(footer_window_id): return
	var ordered := ids.duplicate(); ordered.sort()
	footer_window_id = focused_window if ids.has(focused_window) else int(ordered[0]) if not ordered.is_empty() else 0
	for item in windows.values():
		item.effect_controls.set_global_footer(item.window_id == footer_window_id)

func refresh_windows() -> void:
	for item in windows.values():
		if item.visible: item.refresh()
func relocate_view(previous: Transform3D, current: Transform3D) -> void:
	if previous.is_equal_approx(current): return
	cancel()
	var delta := current * previous.affine_inverse()
	for item in windows.values():
		if item.placed: item.relocate_view(delta)
## A page on the cinema's screen hides its rows after three seconds, and only resting the ray on the strip
## below the screen brought them back. A press that has nothing else to do now brings them back too.
func recall_cinema_toolbar() -> bool:
	for window in windows.values():
		if window.visible and window.on_screen() and not window.toolbar_shown:
			window.set_toolbar_shown(true)
			return true
	return false

func window_state(id: int) -> Dictionary:
	for item in data.get("windows", []):
		if int(item.id) == id: return item
	return data if id == int(data.get("focused_window", 1)) else {}
func focus_window(id: int) -> void:
	if focused_window == id: return
	history.reset()
	window_action.clear()
	cancel(); menu.system_text_input.cancel("web_browser")
	if handoff: _cancel_handoff()
	focused_window = id
	if Methods.supports(menu.platform, "web_browser_command"):
		menu.platform.web_browser_command(JSON.stringify({"action": "focus", "window": id}))
	# The selected window's playing flag is local. Preserve the all-tab value until the next poll.
	var any_playing: bool = data.get("playing", false)
	data.merge(window_state(id), true)
	data.playing = any_playing
	_status_raw = ""; draft = str(data.get("url", "")); refresh_windows()
func tab_command(command: String, id: int = 0, destination: int = 0) -> void:
	history.reset()
	cancel(); menu.system_text_input.cancel("web_browser")
	for item in windows.values(): item.end_drag(); item.clear_pointer_visuals()
	if handoff: _cancel_handoff()
	if Methods.supports(menu.platform, "web_browser_command"):
		menu.platform.web_browser_command(JSON.stringify({"action": command, "window": focused_window, "tab": id, "destination": destination}))
	tabs_open = false; window_action.clear(); next_poll = 0
func draw() -> void: refresh_windows()
func overlay_open(id: int) -> bool:
	return (tabs_open and focused_window == id) or history.active(id)
## The page's own dialog or pick mode's element menu: drawn over the page, which stays shown.
func dialog_open(id: int) -> bool: return prompts.active(id)
func draw_window(host: Node) -> void:
	_draw_window_body(host)
	if prompts.active(host.window_id): prompts.draw(host)
func _draw_window_body(host: Node) -> void:
	var current := window_state(host.window_id)
	var address: String = draft if focused_window == host.window_id else str(current.get("url", ""))
	var on_screen: bool = host.on_screen()
	var bounds: Rect2 = host.page_rect()
	if host.chrome_hidden():
		host._backdrop.visible = false
		draw_page_content(host,bounds)
		# A frameless page keeps its resize targets; the grips appear on ray hover.
		if not on_screen and not host.page_input_blocked(): host.draw_resize_handles(true)
		return
	var header_height: float = host.HEADER.size.y if on_screen else host.toolbar_bounds().size.y
	host._set_backdrop(host.HEADER.size if on_screen else bounds.size + Vector2(0.02, header_height + 0.02), host.HEADER.get_center() if on_screen else Vector2(bounds.get_center().x, bounds.get_center().y + (header_height - 0.02) / 2))
	if history.active(host.window_id):
		host._backdrop.visible = true; history.draw(host); return
	if tabs_open and focused_window == host.window_id:
		host._backdrop.visible = true; draw_tabs(host); return
	var home: bool = start_page.active(host.window_id)
	if home and on_screen: host._set_backdrop(Vector2(1.46, 1.356), Vector2(0.13, 0.158))
	if is_private(host.window_id): host._backdrop.material_override.set_shader_parameter("surface_color", UiTheme.private_tint(host.PANEL))
	host._backdrop.visible = on_screen or home
	if not on_screen: host.draw_frame_panels()
	var layout := bar(host, current)
	var row: float = layout.nav_y
	for button in [[0, "previous", "Back"], [1, "next", "Forward"], [2, "refresh", "Reload"]]:
		host._button(BASE + int(button[0]), "", Vector2(layout.left + 0.06 + button[0] * 0.128, row), host.TOOL_SIZE, (button[0] == 2 or current.get("back" if button[0] == 0 else "forward", false)), button[1])
		host._tips[BASE + int(button[0])] = I18n.t(button[2])
	var title := str(current.get("title", ""))
	draw_tab_strip(host, current, layout)
	var issue := str(data.get("operation_error", "")) if host.window_id == focused_window else ""
	var status := handoff_status() if handoff and owns_handoff(host, handoff_context) else ""
	var failure_log := false
	if host.selecting: status = I18n.t("Drag to select")
	if not str(current.get("error", "")).is_empty(): status = load_status(current)
	elif owns_handoff(host, handoff_error):
		status = str(handoff_error.message)
		failure_log = handoff_error.has("report")
	elif not issue.is_empty():
		var messages := {"download_busy": "Too many downloads at once", "tab_limit": "Maximum 4 tabs", "window_limit": "Window limit reached",
			"tabs_busy": "Close a tab first", "tabs_memory": "Not enough memory",
			"invalid_address": "Invalid address", "bookmark_limit": "Bookmark limit reached", "storage_failed": "Unable to save changes"}
		status = I18n.t(messages.get(issue, "Unable to open page"))
	elif status.is_empty(): status = load_status(current)
	if status.is_empty() and host.window_id == focused_window and Time.get_ticks_msec() < int(download_notice.get("until", 0)):
		status = str(download_notice.text)
	# An extension's own page goes by its name: its address is only a random number.
	var extension := str(current.get("extension_page", ""))
	var caption: String = status if not status.is_empty() else extension if not extension.is_empty() else address if not address.is_empty() else I18n.t("Enter URL")
	# A shown Beta failure keeps a send-log button at the bar's end; the address narrows by one tool.
	var address_left: float = layout.left + 0.384
	var address_width: float = layout.address - (0.128 if failure_log else 0.0)
	host._button(BASE + 3, host._fit_title(caption, "", address_width - 0.04, 22), Vector2(address_left + address_width / 2, row), Vector2(address_width, host.TOOL_SIZE.y))
	if focused_window == host.window_id and menu.system_text_input.active("web_browser"):
		var button: Dictionary = host._buttons.back()
		menu.system_text_input.mirror.draw(host, button, button.node.get_child(0), address, address_width - 0.05, 22, menu.system_text_input.editor)
	else:
		host._tips[BASE + 3] = (status + "\n" if not status.is_empty() else "") + (title + "\n" if not title.is_empty() else "") + address
	if failure_log: _draw_failure_log(host, Vector2(address_left + address_width + 0.068, row))
	# Paste, history, bookmark and the tab list follow the address field.
	var after: float = address_left + layout.address + 0.068
	host._button(PASTE, "", Vector2(after, row), host.TOOL_SIZE, true, "paste")
	host._tips[PASTE] = I18n.t("Paste")
	var downloading := downloads_running()
	host._button(HISTORY, "", Vector2(after + 0.128, row), host.TOOL_SIZE, true, "download" if downloading > 0 else "history", downloading > 0)
	host._tips[HISTORY] = I18n.t("Downloads") + " · %d" % downloading if downloading > 0 else I18n.t("Browsing history")
	# Native canonicalisation matches storage (e.g. Emby's #!/home route), not the URL draft.
	var bookmark_url := str(current.get("bookmark_url", str(current.get("url", "")).split("#", true, 1)[0]))
	for spec in [[4, after + 0.256, "star_filled" if saved.get("bookmarks", []).any(func(entry): return str(entry.url) == bookmark_url) else "star", "Bookmark"],
		[7, after + 0.384, "chevron_down", "Tabs"]]:
		host._button(BASE + int(spec[0]), "", Vector2(spec[1], row), host.TOOL_SIZE, not home and extension.is_empty() if spec[0] == 4 else true, spec[2])
		host._tips[BASE + int(spec[0])] = I18n.t(spec[3])
	draw_play_button(host, layout)
	draw_toolbar_tools(host, current, layout)
	# One legible type size for toolbar captions; icon geometry already follows the larger tiles.
	for button in host._buttons:
		button.node.material_override.set_shader_parameter("corner_radius", 0.014)
		for label in button.node.get_children():
			if label is Label3D:
				host.set_label_size(label, 22)
				if not button.enabled: label.modulate = host.MUTED
	if not on_screen:
		# Centre the fixed-width controls over the toolbar, which follows a focused page.
		var bar_rect: Rect2 = host.toolbar_bounds()
		var offset := Vector2(bar_rect.get_center().x - RECT.get_center().x, bar_rect.position.y - host.HEADER.position.y)
		var shift := Vector3(offset.x, offset.y, 0)
		for button in host._buttons:
			button.node.position += shift; button.rect.position += offset
		for label in host._labels: label.position += shift
		for decoration in host._decorations:
			if not host._pointer_panels.has(decoration): decoration.position += shift
	draw_page_content(host,bounds)
	if not on_screen: host.draw_resize_handles()

func draw_page_content(host: Node, bounds: Rect2) -> void:
	if host.page_input_blocked(): return
	if start_page.active(host.window_id): start_page.draw(host)
	else:
		host._button(WEB, "", bounds.get_center(), bounds.size)
		host._buttons.back().node.set_meta("menu_eye_buffer", true)
		host._buttons.back().node.set_meta("browser_world_pointer", true)
		var page: Dictionary = host.page_layout()
		host._buttons.back().node.global_transform = page.pose
		host._buttons.back().node.mesh.size = page.size
		host._buttons.back().rect.size = page.size

## The native handoff is the browser's main action: an accent pill with icon and words,
## muted on pages the player cannot take over.
func beta_available(current: Dictionary) -> bool:
	if not Methods.supports(menu.platform, "web_video_resolve_beta"): return false
	if not sports_target(current).is_empty(): return true
	if current.get("cctv_beta_available", false):
		# CCTV VOD must use the bound programme. A verified direct file has its own action.
		return str(current.get("direct_selection", "")).is_empty() or not cctv_target(current).is_empty()
	# Foreign adapters remain available only through their actual webpage test
	# buttons. A sample passing does not advertise a site-wide toolbar action.
	var url := str(current.get("url", ""))
	return Sites.beta_replaces_legacy_url(url) and (beta_site_available(current) or Sites.supports_beta_url(url))

func toolbar_tools(host: Node, current: Dictionary) -> Array:
	var result: Array = []
	if not host.cinema().is_empty(): result.append(BASE + 8)
	if not start_page.active(host.window_id):
		result.append(PICK)
		if host.picking: result.append(COPY)
	# The copy button stands in for it while picking, so the bar never needs a slot more.
	if extensions.available() and not host.picking and not is_private(host.window_id): result.append(extensions.TOOL)
	if int(current.get("login_offer", {}).get("id", 0)) > 0: result.append(LOGIN_OFFER)
	if host.can_switch_orientation(): result.append(SWITCH_ORIENTATION)
	result.append(BASE + 17)
	if current.get("editing", false): result.append(KEY_CONTROL + 7)
	elif current.get("network_capture_available", false): result.append(BASE + 15)
	result.append(host.MOVE)
	return result

func draw_toolbar_tools(host: Node, current: Dictionary, layout: Dictionary = {}) -> void:
	if layout.is_empty(): layout = bar(host, current)
	var entries := toolbar_tools(host, current)
	var shown: Vector2 = host.display_rect().size
	var portrait := shown.x < shown.y
	var icons := {extensions.TOOL: "puzzle", PICK: "text_select", COPY: "copy", LOGIN_OFFER: "lock", BASE + 8: "floating_window" if host.on_screen() else "cinema_screen",
		SWITCH_ORIENTATION: "window_landscape" if portrait else "window_portrait",
		BASE + 19: "close" if host.selecting else "expand" if host.is_focused() else "region_focus",
		BASE + 16: "depth", BASE + 17: "settings",
		KEY_CONTROL + 7: "keyboard_hide", BASE + 15: "media_detect", host.MOVE: "move"}
	var tips := {extensions.TOOL: "Extensions", PICK: "Pick mode", COPY: "Copy selected text", LOGIN_OFFER: "Save password", BASE + 8: "Floating window" if host.on_screen() else "Cinema screen",
		SWITCH_ORIENTATION: "Switch to landscape" if portrait else "Switch to portrait",
		BASE + 19: "Cancel selection" if host.selecting else "Exit focus" if host.is_focused() else "Focus free region",
		BASE + 16: "2D to 3D effect", BASE + 17: "Settings",
		KEY_CONTROL + 7: "Close keyboard", BASE + 15: "Media detection on this site", host.MOVE: "Move window"}
	for i in entries.size():
		var target: int = entries[i]
		var selected: bool = true if target == LOGIN_OFFER else host.picking if target == PICK else host.depth.enabled if target == BASE + 16 else host.depth_settings if target == BASE + 17 else (host.is_focused() or host.selecting) if target == BASE + 19 else current.get("network_capture_enabled", false) if target == BASE + 15 else false
		host._button(target, "", Vector2(layout.right - 0.06 - (entries.size() - 1 - i) * 0.128, host.PLAY_Y), host.TOOL_SIZE, not start_page.active(host.window_id) if target == BASE + 19 else true, icons[target], selected)
		host._mark_on()
		host._tips[target] = I18n.t(tips[target])
		if target == BASE + 16:
			if not host.depth.error.is_empty(): host._tips[target] += "\n" + I18n.t(host.depth.error)
			elif host.depth.enabled: host._tips[target] += "\n" + I18n.t("3D on" if host.depth.state == "ready" else ("First use: preparing the model" if depth_cold() else "Preparing 3D"))
		if target == BASE + 15: host._tips[target] += " · " + I18n.t("On" if selected else "Off") + "\n" + I18n.t("Replay the video after enabling")
		if target == PICK: host._tips[target] += "\n" + I18n.t("Drag to select text; click a picture, video or link to save it")

## Which play buttons the bar shows: [Beta, the player's own].
func play_buttons(host: Node, current: Dictionary) -> Array:
	var own: bool = handoff and owns_handoff(host, handoff_context)
	var show_beta: bool = (beta_available(current) or (own and handoff_beta)) and not (own and not handoff_beta)
	var replaces_legacy: bool = not sports_target(current).is_empty() or current.get("cctv_beta_available", false) or Sites.beta_replaces_legacy_url(str(current.get("url", "")))
	return [show_beta, not show_beta or not replaces_legacy]

## Where the bar's controls go. The three-row bar keeps its fixed width; a page at least
## WIDE_BAR wide moves navigation beside playback and the tools, leaving the tabs above,
## unless the play buttons would be squeezed below a usable width.
const WIDE_BAR := 2.4
func bar(host: Node, current: Dictionary) -> Dictionary:
	var tools := toolbar_tools(host, current).size()
	var plays := play_buttons(host, current).count(true)
	var width: float = host.toolbar_width() - 0.02
	# Navigation, paste/history/bookmark/tabs and the tools take fixed slots; address and play share the rest.
	var free := width - 0.904 - tools * 0.128
	if not host.on_screen() and width >= WIDE_BAR and free >= 0.45 + plays * 0.24:
		var play := clampf(free - 0.6, plays * 0.24, plays * 0.6)
		var left := RECT.get_center().x - width / 2
		return {"wide": true, "left": left, "right": left + width, "nav_y": host.PLAY_Y, "tabs_y": host.NAV_Y,
			"address": free - play, "play_left": left + width - tools * 0.128 - play, "play": play}
	return {"wide": false, "left": RECT.position.x, "right": RECT.end.x, "nav_y": host.NAV_Y, "tabs_y": host.TABS_Y,
		"address": 0.544, "play_left": RECT.position.x, "play": RECT.size.x - tools * 0.128}

func draw_play_button(host: Node, layout: Dictionary = {}) -> void:
	var own: bool = handoff and owns_handoff(host, handoff_context)
	var current := window_state(host.window_id)
	if layout.is_empty(): layout = bar(host, current)
	var cancel_old: bool = own and not handoff_beta
	var ready: bool = cancel_old or (not handoff and data.get("native_supported", false) and focused_window == host.window_id)
	var label := I18n.t("Cancel" if cancel_old else "Play in player")
	var space: float = layout.play
	var start: float = layout.play_left
	var shown := play_buttons(host, current)
	var show_beta: bool = shown[0]
	var show_legacy: bool = shown[1]
	var width := (space - 0.016) / 2 if show_beta and show_legacy else space
	if show_beta:
		var cancel_beta: bool = own and handoff_beta
		var media_ready: bool = beta_site_available(current) and beta_media_ready(current)
		var beta_ready: bool = cancel_beta or (not handoff and focused_window == host.window_id and media_ready)
		var beta_label := I18n.t("Cancel" if cancel_beta else "Play (Beta)")
		var left := start + (width + 0.016 if show_legacy else 0.0)
		host._button(BASE + 18, "", Vector2(left + width / 2, host.PLAY_Y), Vector2(width, host.TOOL_SIZE.y), beta_ready, "", beta_ready)
		var button: Node3D = host._buttons.back().node
		button.material_override.set_shader_parameter("corner_radius", 0.035)
		var ink: Color = host._buttons.back().foreground if beta_ready else host.MUTED
		# A squeezed button keeps its icon, centred, and leaves the words to the tip.
		var compact := width < 0.3
		host._icon("stop" if cancel_beta else Sites.BETA_ICON, Vector3(0.0 if compact else -width / 2 + 0.045, 0, 0.004), 0.05, ink, button)
		if not compact:
			var text: Label3D = host._label(host._fit_title(beta_label, "", width - 0.10, 22), Vector3(0.025, 0, 0.004), 22, button)
			text.modulate = ink
		host._tips[BASE + 18] = I18n.t("Cancel" if cancel_beta else ("Play in player (Beta)" if media_ready else "Video not ready"))
		if not show_legacy: return
	host._button(BASE + 6, "", Vector2(start + width / 2, host.PLAY_Y), Vector2(width, host.TOOL_SIZE.y), ready, "", ready)
	var node: Node3D = host._buttons.back().node
	node.material_override.set_shader_parameter("corner_radius", 0.035)
	var color: Color = host._buttons.back().foreground if ready else host.MUTED
	var squeezed := width < 0.3
	host._icon("stop" if cancel_old else "play", Vector3(0.0 if squeezed else -width / 2 + 0.045, 0, 0.004), 0.05, color, node)
	if not squeezed:
		var caption: Label3D = host._label(host._fit_title(label, "", width - 0.10, 22), Vector3(0.025, 0, 0.004), 22, node)
		caption.modulate = color
	host._tips[BASE + 6] = label

func draw_tab_strip(host: Node, current: Dictionary, layout: Dictionary = {}) -> void:
	if layout.is_empty(): layout = bar(host, current)
	var row: float = layout.tabs_y
	var secret := is_private(host.window_id)
	# A private window wears its mask before the tabs.
	var start: float = layout.left + (0.108 if secret else 0.0)
	var strip: float = layout.right - start - 0.256
	if secret:
		host._button(PRIVATE_MARK, "", Vector2(layout.left + 0.05, row), Vector2(0.10, host.TOOL_SIZE.y), true, "private")
		var mark: Dictionary = host._buttons.back()
		mark.base_color = UiTheme.private_tint(UiTheme.color("browser_tab_selected"))
		mark.node.material_override.set_shader_parameter("surface_color", mark.base_color)
		host._tips[PRIVATE_MARK] = I18n.t("Private window") + "\n" + I18n.t(PRIVATE_TIP)
	var entries: Array = data.get("tab_list", []).filter(func(item): return int(item.window) == host.window_id)
	# An initial snapshot may arrive before Gecko's tab list. Keep its title visible.
	if entries.is_empty(): entries = [current]
	var width := (strip - (entries.size() - 1) * 0.008) / entries.size()
	for i in entries.size():
		var item: Dictionary = entries[i]
		var id := int(item.get("id", item.get("tab_id", 0)))
		var selected := id == int(current.get("tab_id", data.get("tab_id", 0)))
		var title := str(item.get("title", ""))
		if title.is_empty(): title = str(item.get("url", ""))
		if title.is_empty() or title == "about:blank": title = I18n.t("Private window" if secret else "New tab")
		var left: float = start + i * (width + 0.008)
		var title_width := width - 0.128
		host._button(BASE + 200 + i, "", Vector2(left + title_width / 2, row), Vector2(title_width, host.TOOL_SIZE.y), id > 0)
		var tab: Dictionary = host._buttons.back()
		tab.base_color = UiTheme.color("browser_tab_selected") if selected else UiTheme.color("browser_tab")
		if secret and selected: tab.base_color = UiTheme.private_tint(tab.base_color)
		tab.node.position.z = 0.004
		tab.node.material_override.set_shader_parameter("surface_color", tab.base_color)
		var label: Label3D = host._label(host._fit_title(title, "", title_width - 0.024, 22), Vector3(-title_width / 2 + 0.012, 0, 0.004), 22, tab.node)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.modulate = host.ACCENT if selected and not secret else tab.foreground
		host._tips[BASE + 200 + i] = title + "\n" + str(item.get("url", ""))
		host._button(BASE + 220 + i, "", Vector2(left + width - 0.06, row), host.TOOL_SIZE, id > 0, "close")
		var close: Dictionary = host._buttons.back()
		close.node.position.z = 0.006
		close.base_color = tab.base_color
		close.node.material_override.set_shader_parameter("surface_color", close.base_color)
		host._tips[BASE + 220 + i] = I18n.t("Close tab") + " · " + title
	for item in [[14, layout.right - 0.188, "plus", "New tab"], [5, layout.right - 0.06, "close", "Close window"]]:
		var enabled: bool = item[0] != 14 or data.get("tab_list", []).size() < 4
		host._button(BASE + int(item[0]), "", Vector2(item[1], row), host.TOOL_SIZE, enabled, item[2])
		host._tips[BASE + int(item[0])] = I18n.t(item[3])

func draw_tabs(host: Node) -> void:
	host._set_backdrop(Vector2(1.46, 1.12), Vector2(0.13, 0.04))
	host._label(I18n.t("Tabs" if window_action.is_empty() else "Merge into…" if window_action.command == "merge_window" else "Move tab to…"), Vector3(-0.32, 0.48, 0.006), 26)
	host._button(BASE + 7, I18n.t("Back"), Vector2(0.64, 0.48), Vector2(0.30, 0.07))
	if not window_action.is_empty():
		draw_window_targets(host); return
	var entries: Array = data.get("tab_list", []).filter(func(item): return int(item.window) == host.window_id)
	for i in entries.size():
		var item: Dictionary = entries[i]; var y := 0.31 - i * 0.15
		var title := str(item.get("title", "")) if not str(item.get("title", "")).is_empty() else str(item.url)
		host._button(BASE + 200 + i, "", Vector2(-0.05, y), Vector2(0.96, 0.12), true, "", int(item.id) == int(window_state(host.window_id).get("tab_id", 0)))
		var button: Dictionary = host._buttons.back()
		host._icon("pause" if item.get("sleeping", false) else "globe", Vector3(-0.41, 0, 0.004), 0.045, button.foreground, button.node)
		var label: Label3D = host._label(host._fit_title(title, "", 0.76, 26), Vector3(-0.35, 0, 0.004), 26, button.node)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; label.modulate = button.foreground
		host._button(BASE + 210 + i, "", Vector2(0.53, y), Vector2(0.10, 0.08), not peers(host.window_id).is_empty() or entries.size() > 1, "expand")
		host._tips[BASE + 210 + i] = I18n.t("Move tab to…")
		host._button(BASE + 220 + i, "", Vector2(0.73, y), Vector2(0.10, 0.08), true, "close")
		host._tips[BASE + 220 + i] = I18n.t("Close tab")
	var room: bool = data.get("tab_list", []).size() < 4
	var space: bool = room and live_window_ids().size() < max_windows()
	host._button(BASE + 14, I18n.t("New tab"), Vector2(-0.34, -0.32), Vector2(0.44, 0.08), room)
	host._button(BASE + 17, I18n.t("New window"), Vector2(0.13, -0.32), Vector2(0.44, 0.08), space)
	var merge := Vector2(0.60, -0.32)
	if private_windows():
		host._button(PRIVATE_WINDOW, host._fit_title(I18n.t("New private window"), "", 0.41, 22), merge, Vector2(0.44, 0.08), space)
		host._tips[PRIVATE_WINDOW] = I18n.t("New private window") + "\n" + I18n.t(PRIVATE_TIP)
		merge = Vector2(0.69, -0.445)
	if not peers(host.window_id).is_empty():
		host._button(BASE + 16, I18n.t("Merge into…"), merge, Vector2(0.44 if merge.x < 0.65 else 0.26, 0.08))
	var current := window_state(host.window_id)
	if current.get("network_capture_available", false):
		var enabled: bool = current.get("network_capture_enabled", false)
		host._button(BASE + 15, I18n.t("Media detection on this site") + " · " + I18n.t("On" if enabled else "Off"), Vector2(0.13 if not private_windows() else -0.01, -0.475 if not private_windows() else -0.445), Vector2(0.86 if not private_windows() else 1.10, 0.07), true, "", enabled)
		host._tips[BASE + 15] = I18n.t("Replay the video after enabling")

func draw_window_targets(host: Node) -> void:
	var targets := peers(focused_window)
	var entries: Array = data.get("tab_list", []).filter(func(item): return int(item.window) == focused_window)
	if window_action.command == "move_tab" and entries.size() > 1 and live_window_ids().size() < max_windows(): targets.push_front(0)
	for i in targets.size():
		var id: int = targets[i]
		var current := window_state(id) if id > 0 else {}
		var title := str(current.get("title", ""))
		if title.is_empty(): title = str(current.get("url", ""))
		if title.is_empty() or title == "about:blank": title = I18n.t(("New private window" if is_private(focused_window) else "New window") if id == 0 else "New tab")
		var count: int = data.get("tab_list", []).filter(func(item): return int(item.window) == id).size()
		host._button(WINDOW_TARGET + id, "", Vector2(0.13, 0.29 - i * 0.19), Vector2(1.18, 0.15), true)
		var node: Node3D = host._buttons.back().node
		host._icon("plus" if id == 0 else "cinema_screen" if windows.has(id) and windows[id].on_screen() else "floating_window", Vector3(-0.50, 0, 0.004), 0.045, host.ACCENT, node)
		var label: Label3D = host._label(host._fit_title(title, "", 0.86, 24), Vector3(-0.43, 0, 0.004), 24, node)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if count > 1: host._label(str(count), Vector3(0.51, 0, 0.004), 20, node)
		host._tips[WINDOW_TARGET + id] = str(current.get("url", title))

## Opens the history panel on one of its tabs, or closes it.
func toggle_overlay(tab: String) -> void:
	cancel(); menu.system_text_input.cancel("web_browser")
	ChineseInput.close("browser"); _keyboard_target.clear()
	menu.platform.web_browser_action("blur")
	if handoff: _cancel_handoff()
	var was_open: bool = history.opened
	history.reset()
	if not was_open: history.open_tab(tab)
	tabs_open = false; window_action.clear(); saved_poll = 0
	refresh_windows()

func action(target: int) -> bool:
	if not Distribution.web_browser_enabled(): return false
	if library.action(target): return true
	if prompts.action(target): return true
	if target == LOGIN_OFFER: prompts.reopen_offer(focused_window); return true
	if extensions.action(target): return true
	if sites.action(target): return true
	if history.action(target): return true
	if start_page.action(target): return true
	if active() and target == HISTORY:
		toggle_overlay("downloads" if downloads_running() > 0 else "history"); return true
	if active() and target == PICK:
		cancel()
		if windows.has(focused_window):
			windows[focused_window].picking = not windows[focused_window].picking
			# The page stops following links and running click handlers while picking.
			menu.platform.web_browser_command(JSON.stringify({"action": "pick_mode", "window": focused_window,
				"on": windows[focused_window].picking}))
		refresh_windows(); return true
	if active() and target == COPY:
		menu.platform.web_browser_command(JSON.stringify({"action": "copy_selection", "window": focused_window}))
		next_poll = 0; return true
	if active() and target == FAILURE_LOG:
		var entry := failure_log_state()
		if entry.has("action"): menu.request_quick_diagnostic(str(handoff_error.failure_id), str(entry.action), handoff_error.report)
		return true
	if active() and target == PASTE:
		var text := clipboard_address()
		if not text.is_empty():
			if menu.system_text_input.active("web_browser"): menu.system_text_input.set_text("web_browser", text)
			else: _edit_address(text)
		return true
	if active() and target >= WINDOW_TARGET and target <= WINDOW_TARGET + 4:
		if window_action.is_empty(): return true
		var destination := target - WINDOW_TARGET
		if destination == focused_window or (destination > 0 and destination not in peers(focused_window)): return true
		tab_command(str(window_action.command), int(window_action.get("tab", 0)), destination)
		refresh_windows(); return true
	if active() and target == KEY_CONTROL + 7:
		menu.platform.web_browser_input("close", ""); refresh_windows(); return true
	if active() and target >= BASE + 200 and target < BASE + 224:
		var entries: Array = data.get("tab_list", []).filter(func(item): return int(item.window) == focused_window)
		var index := (target - BASE - 200) % 10
		if index < entries.size():
			if target >= BASE + 210 and target < BASE + 220:
				window_action = {"command": "move_tab", "tab": int(entries[index].id)}; tabs_open = true; refresh_windows()
			else: tab_command("select" if target < BASE + 210 else "close", int(entries[index].id))
		return true
	if not active() or target < BASE or target > WEB: return false
	match target - BASE:
		19:
			if windows.has(focused_window) and not start_page.active(focused_window):
				cancel(); windows[focused_window].toggle_focus()
		0: menu.platform.web_browser_action("back"); refresh_windows()
		1: menu.platform.web_browser_action("forward"); refresh_windows()
		2: menu.platform.web_browser_action("reload"); refresh_windows()
		3:
			_edit_address(draft)
		4:
			var crop := Rect2(0, 0, 1, 1)
			if windows.has(focused_window): crop = windows[focused_window].focus_crop()
			menu.platform.web_browser_command(JSON.stringify({"action": "bookmark", "window": focused_window,
				"crop": [crop.position.x, crop.position.y, crop.size.x, crop.size.y]}))
			saved_poll = 0; refresh_windows()
		5: tab_command("close_window")
		7:
			history.reset()
			menu.system_text_input.cancel("web_browser")
			menu.platform.web_browser_action("blur")
			if not window_action.is_empty(): window_action.clear()
			else: tabs_open = not tabs_open
			refresh_windows()
		8:
			if windows.has(focused_window):
				var host: Node = windows[focused_window]
				if host.cinema().is_empty(): return true
				host.set_mode("floating" if host.on_screen() else "cinema")
				if host.mode == "cinema":
					for other in windows.values():
						if other != host: other.set_mode("floating"); other.save_layout()
				host.save_layout(); refresh_windows()
		14: tab_command("new")
		16:
			if not peers(focused_window).is_empty():
				window_action = {"command": "merge_window"}; tabs_open = true; refresh_windows()
		17:
			if live_window_ids().size() < max_windows() and data.get("tab_list", []).size() < 4: tab_command("new_window")
		9:
			if private_windows() and live_window_ids().size() < max_windows() and data.get("tab_list", []).size() < 4: tab_command("new_private_window")
		15:
			if not data.get("network_capture_available", false) or not Methods.supports(menu.platform, "web_browser_command"): return true
			_cancel_handoff()
			if menu.web_video.pending > 0: menu.web_video.close()
			menu.web_video.result = {}
			menu.platform.web_browser_command(JSON.stringify({"action": "network_capture", "window": focused_window, "enabled": not data.get("network_capture_enabled", false)}))
			next_poll = 0
		6:
			if handoff and handoff_beta: return true
			if handoff:
				_user_cancel_handoff(); menu.refresh()
			else:
				if data.get("cctv_beta_available", false) and beta_available(data): return true
				if not data.get("native_supported", false): return true
				_begin_handoff()
				menu.refresh()
		18:
			if handoff:
				# A page-only experiment still needs a working Cancel while pending.
				if not handoff_beta or int(handoff_context.get("window", 0)) != focused_window: return true
				_user_cancel_handoff(); menu.refresh()
			else:
				if not beta_available(window_state(focused_window)): return true
				_begin_handoff(true); menu.refresh()
	return true

func _playhead(native_start: bool = false) -> int:
	if handoff_context.get("sports_kind", "") == "hls": return 0
	return _video_position_ms(data.get("videos", []), str(handoff_context.get("selection", "")), handoff_beta, native_start)

## A window on the cinema screen can be different from the focused tab.
func window_position_ms(id: int) -> int:
	# Pick the video once per browser snapshot, even at 120 Hz.
	if id != _screen_window:
		_screen_window = id
		_screen_position_ms = _video_position_ms(window_state(id).get("videos", []))
	return _screen_position_ms

static func _video_position_ms(videos: Array, selection := "", beta := false, native_start := false) -> int:
	var best := {}; var score := -1.0
	for item in videos:
		if not selection.is_empty() and str(item.get("selection", "")) != selection: continue
		var area := float(item.get("width", 0)) * float(item.get("height", 0))
		var candidate := area + (1.0e12 if item.get("playing", false) else 0.0) + (1.0e15 if item.get("fullscreen", false) else 0.0) + (1.0e18 if beta and (item.get("bilibili_ready", false) or item.get("douyin_ready", false)) else 0.0)
		if candidate > score: score = candidate; best = item
	var seconds := float(best.get("beta_time", best.get("time", 0.0))) if native_start and beta else float(best.get("time", 0.0))
	return int(clampf(seconds, 0.0, 604800.0) * 1000.0) if is_finite(seconds) else 0

func clipboard_address() -> String:
	# Read only on the explicit paste action, including clipboard changes since the last draw.
	var text: String = menu.platform.media_clipboard_text() if Methods.supports(menu.platform, "media_clipboard_text") else DisplayServer.clipboard_get()
	return menu.SystemTextInput.clean(text, 4096).strip_edges()

func _edit_address(value: String) -> void:
	ChineseInput.close("browser"); _keyboard_target.clear()
	menu.platform.web_browser_action("blur")
	draft = value
	menu.system_text_input.begin("web_browser", draft, 4096, _edited, _navigate)
	refresh_windows()

func _edited(text: String) -> void: draft = text; menu.refresh()
func _navigate(text: String) -> void:
	if handoff: _cancel_handoff()
	draft = text.strip_edges()
	if not draft.is_empty():
		start_page.leave(focused_window)
		menu.platform.web_browser_navigate(draft)
	menu.refresh()

func choose(row: Dictionary) -> bool:
	if not row.has("web_browser"): return false
	match str(row.web_browser):
		"open": open()
		"visit": open(str(row.get("url", "")))
		"bookmarks", "history": library.reset(); list_mode = str(row.web_browser); saved_poll = 0; menu.scroll = 0; menu.refresh()
		"home": library.reset(); list_mode = ""; menu.scroll = 0; menu.refresh()
		"select": library.choose(str(row.get("url", "")))
	return true

func saved_rows() -> Array:
	return library.rows()
func uv(p: Vector3) -> Vector2:
	return Vector2((p.x - RECT.position.x) / RECT.size.x, 1.0 - (p.y - RECT.position.y) / RECT.size.y)
func input_host() -> Node:
	for item in windows.values():
		if item.visible: return item
	return windows.values()[0] if not windows.is_empty() else menu
func _pointer(command: String, location: Vector2, scroll: float = 0.0) -> void:
	if windows.has(pointer_window): location = windows[pointer_window].source_point(location)
	if Methods.supports(menu.platform, "web_browser_window_pointer"):
		menu.platform.web_browser_window_pointer(pointer_window, command, location.x, location.y, scroll)
	else: menu.platform.web_browser_pointer(command, location.x, location.y, scroll)
func press(owner: String, origin: Vector3, direction: Vector3, tracked: bool, button: String = "trigger_click") -> bool:
	if not active(): return false
	if button == "trigger_click" and not hand.is_empty(): return true
	var host := input_host()
	var hit: Dictionary = host.ray_hit(origin, direction) if tracked else {}
	if int(hit.get("target", -1)) != WEB: return false
	var id := int(hit.get("window", 1))
	var page: Node = windows.get(id)
	if page == null: return false
	# A dialog over the page is dismissed by clicking beside it, as any popup is; the page gets nothing.
	if prompts.active(id):
		if button == "trigger_click": prompts.dismiss(id)
		return true
	if button == "ax_button":
		# Leave browser chrome, including focus selection and choice popups, on the trigger.
		if not hit.get("enabled", true) or page.selecting or not page.depth_choices.opened.is_empty(): return false
		if host.has_pointer_capture(): return true
	pointer_window = id; focus_window(id)
	var location: Variant = page.page_point(origin, direction)
	if location == null: return false
	hand = owner; point = location
	_pointer_button = button
	_page_dragging = false
	page.show_press(point)
	# Pick mode waits: a drag becomes a text selection, a click a right click (the element menu).
	_picking_press = page.picking and button == "trigger_click"
	if not _picking_press: _pointer("down", point)
	return true
func _within_tap_slop(origin: Vector3, location: Vector2) -> bool:
	# Until a drag starts, point is the original touch-down position.
	var page: Node = windows[pointer_window]
	var start: Vector3 = page.page_world_point(point)
	return start.distance_to(page.page_world_point(location)) <= TAP_SLOP_METRES * maxf(1.0, origin.distance_to(start))
func move(owner: String, origin: Vector3, direction: Vector3, tracked: bool) -> void:
	if not active(): return
	if hand == owner:
		var projected: Variant = windows[pointer_window].page_point(origin, direction) if tracked else null
		if projected == null: cancel(); return
		if not _page_dragging and _within_tap_slop(origin, projected): return
		if projected.distance_squared_to(point) < 1.0e-8: return
		if _picking_press and not _page_dragging: _pointer("select_down", point)
		_page_dragging = true
		point = projected; _pointer("select_move" if _picking_press else "move", point)
	elif hand.is_empty() and tracked:
		var hit: Dictionary = input_host().ray_hit(origin, direction)
		if int(hit.get("target", -1)) == WEB:
			var id := int(hit.get("window", 1))
			if windows[id].selecting: return
			if id == focused_window:
				# A resting ray must not make Gecko hit-test the page every frame.
				var now := Time.get_ticks_msec()
				if now < _scroll_hover_until: return
				var hover: Variant = windows[id].page_point(origin, direction)
				if hover == null: return
				if id == pointer_window and (((hover - point) * windows[id].page_css_scale()).length() < HOVER_DEADZONE_CSS
						or now - _hover_sent_ms < HOVER_INTERVAL_MS): return
				pointer_window = id; point = hover; _hover_sent_ms = now; _pointer("move", point)
func owns_pointer(owner: String, button: String) -> bool:
	return hand == owner and _pointer_button == button
func release(owner: String, origin: Vector3, direction: Vector3, tracked: bool, button: String = "trigger_click") -> bool:
	if not owns_pointer(owner, button): return false
	var projected: Variant = windows[pointer_window].page_point(origin, direction) if tracked else null
	if projected == null:
		cancel(); return true
	if _picking_press:
		if _page_dragging: _pointer("select_up", projected.clamp(Vector2.ZERO, Vector2.ONE))
		elif _within_tap_slop(origin, projected): _pointer("context", point)
		hand = ""; _pointer_button = ""; _picking_press = false
		return true
	if not _page_dragging and _within_tap_slop(origin, projected):
		projected = point
	elif not Rect2(Vector2.ZERO, Vector2.ONE).has_point(projected):
		cancel(); return true
	elif not _page_dragging:
		# A fast drag can cross the threshold on the release frame itself.
		_pointer("move", projected)
	point = projected
	_pointer("up", point); hand = ""; _pointer_button = ""
	return true
func cancel() -> void:
	if not hand.is_empty() and supported():
		if not _picking_press: _pointer("cancel", point)
		elif _page_dragging: _pointer("select_up", point)
	hand = ""; _pointer_button = ""; _picking_press = false
func scroll(amount: float, delta: float) -> bool:
	if library.active() and not library.modal.is_empty(): return true
	if not active(): return false
	if prompts.active(focused_window): prompts.scroll(focused_window, amount, delta); return true
	if history.active(focused_window): history.scroll(amount, delta); return true
	if tabs_open: return true
	if windows.has(focused_window) and windows[focused_window].selecting: return true
	if hand.is_empty() and is_finite(amount) and absf(amount) > 0.2:
		pointer_window = focused_window; _pointer("scroll", point, amount * delta * 8.0)
		_scroll_hover_until = Time.get_ticks_msec() + SCROLL_HOVER_HOLD_MS
	return true
