extends RefCounted
const UiTheme := preload("res://scripts/ui_theme.gd")

const I18n := preload("res://scripts/i18n.gd")
const Sites := preload("res://scripts/web_video_sites.gd")
const BASE := 985000
const PASTE := BASE + 8
## Opens the browser with its settings popup shown.
const SETTINGS := BASE + 9
## Opens the browser on a private window.
const PRIVATE := BASE + 10
const SITE_BASE := BASE + 100
const COLUMNS := 3
const ROWS := 5
const PAGE_SIZE := COLUMNS * ROWS
const NATIVE_TIP := "Some videos can play in the built-in player.\nOpen a video, then choose Play with player."
var owner_ref: WeakRef
var panel: RefCounted:
	get: return owner_ref.get_ref()
var expanded := true # Featured sites are the main entry; most people never open a folded list.
var site_page := 0
var site_language := ""
var site_channel := ""

func visible_sites() -> Array[int]:
	var channel := Sites.Channel.current()
	if site_language != I18n.language or site_channel != channel:
		site_page = 0; site_language = I18n.language; site_channel = channel
	var order := Sites.ordered_indexes(I18n.language)
	site_page = clampi(site_page, 0, maxi(0, ceili(order.size() / float(PAGE_SIZE)) - 1))
	return order.slice(site_page * PAGE_SIZE, (site_page + 1) * PAGE_SIZE)

func _init(owner: RefCounted) -> void: owner_ref = weakref(owner)
func active() -> bool:
	return panel.active() and panel.menu.web_browser.supported() and not panel.menu.web_browser.opened and panel.menu.web_browser.list_mode.is_empty()

func _caption(text: String, point: Vector2, size: int, color: Color, parent: Node = null) -> Label3D:
	var menu: Node = panel.menu
	var label: Label3D = menu._label(text, Vector3(point.x, point.y, 0.009), size, parent if parent else menu)
	label.modulate = color
	return label

func backdrop() -> Array:
	return [Vector2(1.46, 1.12 if expanded else 0.64), Vector2(0.13, 0.0 if expanded else 0.24)]
## Shared footer row (music, collapse) just below this home's own panel.
func footer_y() -> float:
	var frame := backdrop()
	# Same relation as the default footer: 0.025 below the device-status anchor (bottom - 0.085).
	return frame[1].y - frame[0].y * 0.5 - 0.11

func draw() -> bool:
	if not active(): return false
	var menu: Node = panel.menu
	var frame := backdrop()
	menu._set_backdrop(frame[0], frame[1])
	_caption(I18n.t("Browser"), Vector2(-0.49, 0.435), 29, UiTheme.color("web_title")).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	menu._icon("globe", Vector3(0.73, 0.435, 0.009), 0.054, UiTheme.color("web_icon"))
	menu._button(BASE, "", Vector2(-0.015, 0.27), Vector2(0.99, 0.115))
	var field: Dictionary = menu._buttons.back()
	field.base_color = UiTheme.color("web_input")
	field.node.material_override.set_shader_parameter("surface_color", field.base_color)
	menu._icon("search", Vector3(-0.435, 0, 0.006), 0.04, UiTheme.color("web_search"), field.node)
	var text: String = panel.address if not panel.address.is_empty() else I18n.t("Website or video link")
	var input := _caption(menu._fit_title(text, "", 0.82, 21), Vector2(-0.39, 0), 21, UiTheme.color("web_input_ink") if not panel.address.is_empty() else UiTheme.color("web_hint"), field.node)
	input.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	if menu.system_text_input.active("web_home"):
		input.modulate = UiTheme.color("web_input_ink")
		menu.system_text_input.mirror.draw(menu, field, input, panel.address, 0.82, 21, menu.system_text_input.editor)
	menu._button(PASTE, "", Vector2(0.565, 0.27), Vector2(0.12, 0.115), true, "paste")
	menu._tips[PASTE] = I18n.t("Paste")
	menu._button(BASE + 1, "", Vector2(0.725, 0.27), Vector2(0.12, 0.115), not panel.address.strip_edges().is_empty(), "next", true)
	menu._tips[BASE + 1] = I18n.t("Open")
	var destination: Dictionary = menu.web_browser.data
	var url: String = str(destination.get("url", "about:blank"))
	var title: String = str(destination.get("title", "")).strip_edges()
	# One compact row: resume on the left, bookmarks/history/settings as icons aligned with Open.
	var secret: bool = menu.web_browser.private_windows()
	var room := 0.72 if secret else 0.86
	menu._button(BASE + 2, "", Vector2(-0.51 + room / 2, 0.135), Vector2(room, 0.10))
	var resume: Node3D = menu._buttons.back().node
	menu._icon("globe", Vector3(0.045 - room / 2, 0, 0.006), 0.036, menu.MUTED, resume)
	# A private page left open goes by the name of its window alone.
	var hidden: bool = destination.get("private", false)
	var page_name: String = I18n.t("Private window") if hidden else title if not title.is_empty() else (I18n.t("New tab") if url in ["", "about:blank"] else menu.web_browser.library.display_address(url))
	_caption(menu._fit_title(I18n.t("Continue browsing") + " · " + page_name, "", room - 0.14, 19), Vector2(0.09 - room / 2, 0), 19, UiTheme.color("web_resume"), resume).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	menu._tips[BASE + 2] = I18n.t("Private window") if hidden else url if not url.is_empty() else I18n.t("New tab")
	if secret:
		menu._button(PRIVATE, "", Vector2(0.305, 0.135), Vector2(0.12, 0.10), true, "private")
		menu._tips[PRIVATE] = I18n.t("Private window") + "\n" + I18n.t(menu.web_browser.PRIVATE_TIP)
	menu._button(BASE + 3, "", Vector2(0.445, 0.135), Vector2(0.12, 0.10), true, "bookmark")
	menu._tips[BASE + 3] = I18n.t("Bookmarks")
	menu._button(BASE + 4, "", Vector2(0.585, 0.135), Vector2(0.12, 0.10), true, "history")
	menu._tips[BASE + 4] = I18n.t("Browsing history")
	menu._button(SETTINGS, "", Vector2(0.725, 0.135), Vector2(0.12, 0.10), true, "settings")
	menu._tips[SETTINGS] = I18n.t("Settings")
	var order := visible_sites()
	var pages := ceili(Sites.ordered_indexes(I18n.language).size() / float(PAGE_SIZE))
	var paged := expanded and pages > 1
	menu._text_button(BASE + 5, "", Vector2(-0.10 if paged else 0.13, 0.0), Vector2(0.83 if paged else 1.29, 0.095))
	var fold: Node3D = menu._buttons.back().node
	var fold_caption := _caption(I18n.t("Featured sites"), Vector2(-0.38 if paged else -0.61, 0), 21, UiTheme.color("web_heading"), fold)
	fold_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	menu._buttons.back().hover_labels.append(fold_caption)
	menu._buttons.back().select_arrow = menu._icon("chevron_up" if expanded else "chevron_down", Vector3(0.36 if paged else 0.60, 0, 0.009), 0.032, UiTheme.color("web_arrow"), fold)
	if paged:
		menu._button(BASE + 6, "", Vector2(0.43, 0.0), Vector2(0.075, 0.07), site_page > 0, "previous")
		_caption("%d / %d" % [site_page + 1, pages], Vector2(0.585, 0.0), 16, UiTheme.color("web_hint"))
		menu._button(BASE + 7, "", Vector2(0.74, 0.0), Vector2(0.075, 0.07), site_page + 1 < pages, "next")
	if expanded:
		for slot in order.size():
			var index: int = order[slot]
			var site: Dictionary = Sites.FEATURED[index]
			var center := Vector2(-0.30 + (slot % COLUMNS) * 0.435, -0.11 - floori(slot / float(COLUMNS)) * 0.09)
			menu._button(SITE_BASE + index, "", center, Vector2(0.40, 0.076))
			var card: Dictionary = menu._buttons.back()
			card.base_color = UiTheme.color("web_card"); card.hover_color = UiTheme.color("web_card_hover")
			card.node.material_override.set_shader_parameter("surface_color", card.base_color)
			card.node.material_override.set_shader_parameter("corner_radius", 0.014)
			var site_ink: Color = UiTheme.site_icon_color(str(site.icon), site.color)
			menu._icon(str(site.icon), Vector3(-0.158, 0, 0.009), 0.044, site_ink, card.node)
			var native_playback := Sites.supports_native(site)
			var beta_playback := Sites.supports_beta(site)
			var netflix: bool = menu.web_browser.netflix.matches(site.url)
			var has_badge := netflix or native_playback or beta_playback
			var name := I18n.t(site.name)
			var label := _caption(menu._fit_title(name, "", 0.244 if has_badge else 0.292, 18), Vector2(-0.116, 0), 18, UiTheme.color("web_caption"), card.node)
			label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			if netflix:
				menu._tips[SITE_BASE + index] = menu.web_browser.netflix.badge(menu, card, 0.166)
				continue
			if native_playback or beta_playback:
				var badge: Node = menu._icon(Sites.BETA_ICON if beta_playback else "player_supported", Vector3(0.166, 0, 0.009), 0.03, UiTheme.color("web_supported"), card.node)
				badge.name = "PlayBetaBadge" if beta_playback else "NativePlaybackBadge"
			menu._tips[SITE_BASE + index] = name + "\n" + (I18n.t("Play in player (Beta)") if beta_playback else I18n.t(NATIVE_TIP) if native_playback else str(site.url))
	menu._update_highlights()
	return true

func action(target: int) -> bool:
	if not active(): return false
	var menu: Node = panel.menu
	if target >= SITE_BASE and target < SITE_BASE + Sites.FEATURED.size():
		if expanded and visible_sites().has(target - SITE_BASE):
			var url: String = Sites.FEATURED[target - SITE_BASE].url
			if menu.web_browser.netflix.matches(url): menu.web_browser.netflix.open()
			else: menu.web_browser.open(url)
		return true
	if target == PASTE:
		var text: String = menu.web_browser.clipboard_address()
		if not text.is_empty():
			if menu.system_text_input.active("web_home"): menu.system_text_input.set_text("web_home", text)
			else: _edited(text)
		return true
	if target == PRIVATE:
		menu.web_browser.open_private(); return true
	if target == SETTINGS:
		# The settings live on the browser window: open it with the popup up.
		var browser: RefCounted = menu.web_browser
		browser.open()
		var window: Node = browser.windows.get(browser.focused_window, browser.windows.get(1))
		if window:
			window.depth_settings = true; window.picture_settings = false; window.settings_tab = window.GENERAL_TAB
			window.depth_choices.reset(); window.refresh()
		return true
	if target < BASE or target > BASE + 7: return false
	match target - BASE:
		0:
			menu.system_text_input.begin("web_home", panel.address, 4096, _edited, _open)
			menu.refresh()
		1: _open(panel.address)
		2: menu.web_browser.open()
		3: menu.web_browser.choose({"web_browser": "bookmarks"})
		4: menu.web_browser.choose({"web_browser": "history"})
		5: expanded = not expanded; menu.scroll = 0.0; menu.refresh()
		6, 7:
			if expanded:
				site_page += -1 if target == BASE + 6 else 1
				visible_sites(); menu.refresh()
	return true

func _edited(value: String) -> void:
	panel.address = value; panel.menu.refresh()
func _open(value: String) -> void:
	panel.address = panel.menu.system_text_input.finish("web_home", value).strip_edges()
	if not panel.address.is_empty(): panel.menu.web_browser.open(panel.address)
