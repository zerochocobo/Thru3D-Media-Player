extends "res://scripts/puzzle/puzzle_library_menu.gd"
## Preserve the library and every provider it owns across layout changes.
const LayoutPrefs := preload("res://scripts/modern_ui/preferences.gd")
const Chrome := preload("res://scripts/modern_ui/library_chrome.gd")
const BarEditor := preload("res://scripts/modern_ui/toolbar_editor.gd")
const SourceRail := preload("res://scripts/modern_ui/source_rail.gd")
var ui_prefs := LayoutPrefs.new()
var toolbar_editor := BarEditor.new()
var rail := SourceRail.new()
var _banner := {}

func _modern_finish() -> bool:
	return ui_prefs.modern()

## Any page of the full library, on either board.
func _modern_page() -> bool: return ui_prefs.modern() and not compact

func _storage_stop_icon() -> String:
	return "eject" if ui_prefs.modern() else super._storage_stop_icon()

func _video_output_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries := super._video_output_rows(settings)
	for item in entries: ui_prefs.order_choices(item)
	return entries

func _append_layout_settings() -> void:
	rows.append(ui_prefs.row())
	if ui_prefs.modern():
		rows.append({"title": I18n.t("Edit playback bar"), "button_label": "Edit",
			"setting": [LayoutPrefs.EditKey, true]})
		rows.append({"title": I18n.t("Edit image bar"), "button_label": "Edit",
			"setting": [LayoutPrefs.PhotoEditKey, true]})

func _on_choice_changed(key: String, value: Variant) -> void:
	if key in [LayoutPrefs.EditKey, LayoutPrefs.PhotoEditKey]:
		if not ui_prefs.modern(): return
		_drag.clear()
		_fling = 0
		toolbar_editor.open(ui_prefs, key == LayoutPrefs.PhotoEditKey)
		return
	super._on_choice_changed(key, value)

## Every page on the ordinary board: sources, folders, file pickers, archives and forms.
func _normal_library() -> bool:
	return ui_prefs.modern() and not compact and not _media_page()

## Signing in again from a media page is a form like any other.
func _media_page() -> bool:
	return super() and (not ui_prefs.modern() or (not account_panel.active() and _editor.is_empty()))

func _sources_shown() -> bool: return ui_prefs.modern() or super()
## The sources stay above a media page too, so it has no key for them and starts at its left edge.
func _sources_key() -> bool: return not _modern_page()
func _media_back_x() -> float: return MEDIA_LEFT + 0.045 - Chrome.WIDE if _modern_page() else super()
func _media_reach() -> float: return Chrome.WIDE if _modern_page() and not playback_expanded else super()
func _media_span() -> Vector2: return Vector2(MEDIA_LEFT - Chrome.WIDE, MEDIA_RIGHT - MEDIA_LEFT + Chrome.WIDE * 2.0) if _modern_page() else super()
const MEDIA_LEFT := -0.50
const MEDIA_RIGHT := 0.86

func _picking() -> bool: return not _file_browsing_plain()

func _feature_page() -> bool:
	return not playback_expanded and section == Section.RECENT and _recent_page == 0 and view_mode == "grid" and _normal_library() and collections.home_tab == 0 \
		and not _picking() and not archives.browsing and not account_panel.active() and _editor.is_empty() \
		and not collections.active() and not collections.has_selection() and not file_actions.editing \
		and not subtitle_filter.active() and not cloud_search.active and not web_browser.active()

func _resume_row() -> Dictionary:
	const Policy := preload("res://scripts/media_privacy.gd")
	if not _feature_page() or rows.is_empty() or not catalog or not catalog.has_method("resume_position"): return {}
	var row: Dictionary = rows[0]
	var uri := str(row.get("uri", ""))
	if uri.is_empty() or row.get("kind") != "video" or not row.get("enabled", true) or row.get("pending_removal", false): return {}
	if not Policy.record_allowed(uri) or (Policy.vault and Policy.vault.has_record(uri)): return {}
	return row if catalog.resume_position(uri) > 0 else {}

## The classic strip above the board is where the navigation rail sits here.
func _notice_y(height: float) -> float:
	if not _modern_page(): return super._notice_y(height)
	return SourceRail.top(self) + 0.007 + height * 0.5

func _process(delta: float) -> void:
	super(delta)
	rail.tick(self, delta)

## The ordinary page's board: room above the header for the rail to come down, and under the last row.
func _set_backdrop(size: Vector2, centre: Vector2 = Vector2.ZERO) -> void:
	if _modern_page() and _media_page() and is_equal_approx(size.x, 1.68):
		# Same left margin as the ordinary board; the wider right one holds the page's scroll bar.
		super(Vector2(1.57 + Chrome.WIDE * 2.0, size.y), Vector2(0.185, centre.y))
		return
	if _normal_library() and size.y < 0.7 and (account_panel.active() or not _editor.is_empty()):
		# Over the system keyboard a form is cut off close under its last keys.
		size.y += FORM_FOOT; centre.y -= FORM_FOOT * 0.5
	if not _normal_library() or not is_equal_approx(size.x, 1.46) or not is_equal_approx(centre.y + size.y * 0.5, 0.56):
		super(size, centre)
		rail.follow(self)
		return
	var bottom := centre.y - size.y * 0.5
	# The picker's taller classic board only made room for its Close key, which is in the footer here.
	if bottom < -0.555: bottom = Chrome.BOARD_BOTTOM
	super(Vector2(_right() - _left() + Chrome.MARGINS, Chrome.BOARD_TOP - bottom), Vector2(centre.x, (Chrome.BOARD_TOP + bottom) * 0.5))
	# Shared footer row: the status card 0.025 above the music key's line, as on every other page.
	if bottom == Chrome.BOARD_BOTTOM: _place_device_status(Vector2(centre.x, Chrome.FOOTER_Y + 0.025))

const FORM_FOOT := 0.025

## A form over the system keyboard brings the shared footer up under itself: the music key comes along.
func _place_device_status(centre: Vector2) -> void:
	super(centre)
	if not _normal_library() or not music_quick or not music_quick.active or music_quick.expanded: return
	var y := centre.y - 0.025
	if y < music_quick.anchor.y + 0.05: return
	music_quick.anchor.y = y
	for button in _buttons:
		if button.target != MUSIC_OPEN: continue
		button.node.position.y = y
		button.rect.position.y = y - button.rect.size.y * 0.5

func _footer_row_y(y: float) -> float:
	return Chrome.FOOTER_Y if _normal_library() and y > -0.70 and y < -0.60 else super(y)

## What is filled in stands on the ordinary board, everything else on the wide one. Over a playing
## film it stays the ordinary one: it is a list beside the picture, not the page being looked at.
func _wide() -> bool:
	return _normal_library() and not playback_expanded and (archives.browsing or not (account_panel.active() or not _editor.is_empty() \
		or (section == Section.TOOLBOX and translation_settings.opened) or danmaku_form.shown() or name_page.form_shown()))
## The wide board is captured at the density of the classic page's two (menu_composition.gd).
func wants_wide_layer() -> bool: return ui_prefs.modern()
func _spread() -> float: return Chrome.WIDE if _wide() else 0.0
func _left() -> float: return Chrome.LEFT - _spread()
func _right() -> float: return Chrome.RIGHT + _spread()
## Settings keep their tabs in a column down the left end, and everything of a tab right of it.
func _settings_aside() -> bool: return _wide() and section == Section.SETTINGS and not archives.browsing
func _content_left() -> float: return Chrome.LEFT if _settings_aside() else _left()

func _grid_columns() -> int: return 6 if _wide() else super()
func _grid_left() -> float: return _left() + TILE_SIZE.x * 0.5 if _wide() else super()
## One size for the pages of recent files, whichever board shows them.
func _recent_page_size() -> int: return 6 * GRID_LINES if ui_prefs.modern() else super()

func _title_x() -> float: return _content_left() if _normal_library() else super()
func _home_tabs_x() -> float: return _left() + 0.11 if _normal_library() else super()
func _back_x() -> float: return _content_left() + 0.045 if _normal_library() else super()
func _tools_right() -> float: return (_right() if _normal_library() else MEDIA_RIGHT + Chrome.WIDE) - Chrome.TRAY_PAD if _modern_page() else super()
func _tools_y() -> float: return 0.435 if _normal_library() else super()
func _filter_right() -> float: return _right() - Chrome.TRAY_PAD if _normal_library() else super()
func _row_x() -> float: return (_content_left() + _right()) * 0.5 if _normal_library() else super()
func _row_reach() -> float: return _spread()
func _row_lead() -> float: return 0.07 if _normal_library() else super()
func _row_width() -> float: return _right() - _content_left() if _normal_library() else super()
func _card_color() -> Color: return super() if UiTheme.light() or not _normal_library() else _card_tone()
func _settings_row_height() -> float: return SETTINGS_PITCH - Chrome.ROW_SEAM if _normal_library() else super()
func _shape_settings_row(button: Dictionary, index: int) -> void:
	if not _normal_library(): return
	var top: bool = index == 0 or rows[index - 1].get("section", false)
	var bottom: bool = index == rows.size() - 1 or rows[index + 1].get("section", false)
	Chrome.card_row(button, top, bottom)
func _footer_left() -> float: return _left() if _normal_library() else super()
func _select_all_place() -> Rect2:
	return Rect2(_left(), -0.5475, 0.26 if _wide() else 0.21, 0.065) if _normal_library() else super()
func _pager_slots() -> Vector3:
	return Vector3(_left() + 0.045, _left() + 0.15, _left() + 0.255) if _normal_library() else super()
func _pager_needed(pages: int) -> bool: return pages > 1 if _normal_library() else super(pages)
func _folder_header_inset() -> float: return super() + (_left() + 0.565 if _normal_library() else 0.0)
func _title_action(x: float) -> Vector2: return super(x) - Vector2(0.845 - _right() if _normal_library() else 0.0, 0)
func _cover_span() -> Vector2: return Vector2(_left(), _right() - _left()) if _normal_library() else super()

func _controls_aside() -> float: return Chrome.WIDE * 0.5 if _settings_aside() else super()
func _draw_controls() -> void:
	var aside := _controls_aside()
	var first := _buttons.size()
	var before := get_children()
	super()
	if aside == 0.0: return
	for node in get_children():
		if node is Node3D and node not in before: node.position.x += aside
	for button in _buttons.slice(first): button.rect.position.x += aside

## The tabs stand beside the rows, so the line above the rows names the tab.
const SETTING_ICONS := {GENERAL_TAB: "settings", DISPLAY_TAB: "desktop", VIDEO_TAB: "video", CONTROLS_TAB: "gamepad", NETWORK_TAB: "globe", ABOUT_TAB: "info"}
func _draw_settings_tabs() -> void:
	var first := _buttons.size()
	super()
	if not _settings_aside(): return
	for button in _buttons.slice(first):
		var caption: Label3D = button.node.get_child(0)
		caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		caption.position.x = -button.rect.size.x * 0.5 + 0.086
		_icon(SETTING_ICONS[button.target - TAB_BASE], Vector3(-button.rect.size.x * 0.5 + 0.048, 0, 0.004), 0.036, button.foreground, button.node)
	if settings_page.is_empty() and not subtitle_queue_open: Chrome.title(self, I18n.t(SETTING_TABS[tab]), _content_left())

func _draw_header_rule() -> void:
	if not _normal_library(): super()

func _settings_tab(position: int, count: int) -> Rect2:
	if not _normal_library(): return super(position, count)
	if _settings_aside():
		return Rect2(_left(), 0.46 - position * 0.092 - 0.038, Chrome.LEFT - 0.045 - _left(), 0.076)
	# The USB stop key keeps the end of this line while a drive is connected.
	var pitch := (Chrome.RIGHT - Chrome.LEFT - (0.0 if _external_volumes().is_empty() else 0.09)) / count
	return Rect2(Chrome.LEFT + position * pitch + 0.004, 0.427, pitch - 0.008, 0.066)

func _session_action(slot: int) -> Rect2:
	if not _normal_library(): return super(slot)
	return Rect2(_right() - (0.65 if slot == 0 else 0.315), _foot_y() - 0.033, 0.315, 0.066)

func _sub_title(text: String) -> void:
	if not _normal_library(): super(text); return
	Chrome.title(self, text, _content_left() + 0.11)

func _draw_page_title(text: String) -> bool:
	if not _normal_library(): return super(text)
	Chrome.title(self, text, _content_left())
	return true

func _form_title(text: String, y: float) -> void:
	if not _normal_library(): super(text, y); return
	Chrome.title(self, text, _left() + (0.11 if account_panel.active() else 0.0), y)

func _style_action(button: Dictionary, captions: Array = []) -> void:
	if _modern_page(): Chrome.action(self, button, captions)

func _style_tabs(tabs: Array, framed: bool = false) -> void:
	if _modern_page(): Chrome.tabs(self, tabs, framed)

func _draw_editor() -> void:
	var first := _buttons.size(); var words := _labels.size()
	super()
	if not _normal_library(): return
	var drawn := _buttons.slice(first)
	Chrome.form(drawn, _labels.slice(words).filter(func(label): return label.get_parent() == self), EDITOR_SYSTEM_KEYBOARD)
	for button in drawn:
		if button.target in [EDITOR_SYSTEM_KEYBOARD, SAVE, CANCEL, DELETE]: _style_action(button)

func _draw_account_form() -> void:
	var first := _buttons.size(); var words := _labels.size()
	super()
	var page: String = account_panel.view
	var base: int = account_panel.BASE
	if not _normal_library(): return
	var drawn := _buttons.slice(first).filter(func(button): return button.target != base)
	if page == "hidden115":
		var tools: Array[Dictionary] = []
		for button in drawn:
			if button.target not in [cloud_accounts.HIDDEN_MODE, VIEW_LIST, VIEW_GRID]: continue
			Chrome.move(button, Vector2(button.rect.get_center().x, 0.46))
			tools.append(button)
		_style_tools(tools)
		return
	# A picture puzzle and a keypad keep the places of their tiles.
	if page in ["captcha", "hidden_key", "accounts", "license", "plex_servers"]: return
	if page == "discover": drawn = drawn.filter(func(button): return button.target > base and button.target < base + 60)
	Chrome.form(drawn, _labels.slice(words).filter(func(label): return label.get_parent() == self), base + 31, page == "choose")
	for button in drawn:
		if button.target > base + 5 and button.target < base + 40 and button.target not in [account_panel.REVEAL, account_panel.SCHEME_HTTP, account_panel.SCHEME_HTTPS]:
			_style_action(button)

## The end of a picker sits where other pages have their file types: leave, then the one main action.
func _finish_picking(leave: Array, done: Array) -> void:
	var right := _right()
	if not done.is_empty():
		var wide := text_width(done[1], TEXT_BODY) + 0.10
		_button(done[0], done[1], Vector2(right - wide * 0.5, _foot_y()), Vector2(wide, 0.066), not audio_selection.is_empty(), "", true)
		_style_action(_buttons.back())
		right -= wide + 0.02
	_button(leave[0], leave[1], Vector2(right - 0.13, _foot_y()), Vector2(0.26, 0.066))
	_style_action(_buttons.back())

func _draw_picker_actions() -> void:
	if not _normal_library(): super(); return
	var done := []
	if background_picker_mode: done = [BACKGROUND_PICKER_DONE, I18n.t("Add panorama") + " (%d)" % audio_selection.size()]
	elif film_picker_mode: done = [FILM_PICKER_DONE, I18n.t("Generate subtitles") + " (%d)" % audio_selection.size()]
	_finish_picking([CLOSE, I18n.t("Cancel" if voice_picker_mode else "Close")], done)
	_place_device_status(Vector2(0.13, Chrome.FOOTER_Y + 0.025))

## What the copies will take is one more line of the same board, under the choice itself.
func _draw_audio_import_actions() -> void:
	if not _normal_library(): super(); return
	_set_backdrop(Vector2(_right() - _left() + Chrome.MARGINS, Chrome.BOARD_TOP - Chrome.BOARD_BOTTOM + 0.055), Vector2(0.13, (Chrome.BOARD_TOP + Chrome.BOARD_BOTTOM - 0.055) * 0.5))
	set_meta("menu_capture_region", "modern-import")
	_finish_picking([AUDIO_IMPORT_CANCEL, I18n.t("Cancel")], [AUDIO_IMPORT_DONE, I18n.t("Add audio") + " (%d)" % audio_selection.size()])
	_audio_storage_labels = AudioStorageView.draw(self, background_audio_provider.call() if background_audio_provider.is_valid() else {},
		Vector2((Chrome.LEFT + Chrome.RIGHT) * 0.5, -0.603), _row_width(), true, true, TEXT_AUX)
	_place_device_status(Vector2(0.13, Chrome.FOOTER_Y - 0.03))

func _loading_place() -> Vector2:
	if not _normal_library() or browser_content() or cloud_accounts.has_hidden_switch(): return super()
	return Vector2((Chrome.LEFT + Chrome.RIGHT) * 0.5, 0.46)

## Side by side as bare icons, the sources need a glyph each.
func source_icon(source: int) -> String:
	if not ui_prefs.modern(): return super(source)
	return "home" if source == Section.RECENT else "nearby" if source == Section.DLNA else super(source)

func _tool_card_place() -> Vector3:
	var pitch := (_row_width() + 0.024) / 3.0
	return Vector3(_row_x(), pitch, pitch - 0.024) if _normal_library() else super()

func _scrollbar_x() -> float: return _right() + 0.042 if _normal_library() else super()
func _foot_y() -> float: return -0.527 if _normal_library() else super()

## Only the thumb shows; the strip around it still takes the ray.
func _style_scrollbar(button: Dictionary) -> void:
	if _modern_page(): _quiet_face(button)

func _draw_empty() -> Label3D:
	return Chrome.empty(self) if _normal_library() else super()

func _draw_deletion_wait() -> Label3D:
	return Chrome.empty(self, CLOUD_DELETION_WAIT, "hourglass", ACCENT) if _normal_library() else super()

## Folder tools share one tray; clearing the history stands apart from the views beside it.
func _pack_tools(tools: Array[Dictionary], gap: float) -> void:
	if not _modern_page() or tools.is_empty(): super(tools, gap); return
	super(tools, 0.0)
	Chrome.tray(self, tools)

## The guide has no folder tools for the USB stop key to join: it ends the line of tabs alone.
func _draw_storage_stop(centre: Vector2) -> void:
	super(Vector2(_right() - 0.0375, centre.y) if _normal_library() and _start_page() else centre)

func _align_folder_tools() -> void:
	super()
	if not _normal_library() or (browser_content() and section != Section.RECENT): return
	# The other pages have their tools on the title's own line.
	var order: Array = [EJECT_STORAGE, collections.UNDO, collections.LOCK, VIEW_LIST, VIEW_GRID] if section == Section.RECENT \
		else [cloud_accounts.EDIT, cloud_accounts.REMOVE, CLOUD_ACCOUNTS, ADD] + _folder_tool_order()
	var tools: Array[Dictionary] = []
	for target in order:
		for button in _buttons:
			if button.target == target and button.rect.position.x > 0.0: tools.append(button)
	if tools.is_empty(): return
	_pack_tools(tools, 0.0)
	for button in _buttons:
		if button.target != CLEAR_HISTORY: continue
		Chrome.move(button, Vector2(tools[0].rect.position.x - Chrome.TRAY_PAD - 0.057, button.rect.get_center().y))
		button.node.material_override.set_shader_parameter("corner_radius", button.rect.size.y * 0.5)

func draw_view_modes(y: float = 0.445, left: float = 0.69) -> void:
	if not _normal_library(): super(y, left); return
	for spec in [[VIEW_LIST, "list", "List view", 0.0], [VIEW_GRID, "grid", "Icon view", 0.11]]:
		_button(spec[0], "", Vector2(left + spec[3], y), Vector2(0.09, 0.065), true, spec[1])
		_tips[spec[0]] = I18n.t(spec[2])
		_lit(view_mode == spec[1])
		_tab_face(view_mode == spec[1])

## Behind a dialog the page it was opened from is still the current one.
func _surface_color(button: Dictionary, color: Color) -> Color:
	return button.base_color if button.has("current_source") and not button.enabled else super(button, color)

func _group_filters(filters: Array) -> void:
	if _modern_page(): Chrome.tray(self, filters)

func _align_end(buttons: Array[Dictionary]) -> void:
	if not _modern_page() or buttons.is_empty(): return
	var right := _right() if _normal_library() else MEDIA_RIGHT + Chrome.WIDE
	var end: float = buttons.reduce(func(edge, button): return maxf(edge, button.rect.end.x), -INF)
	for button in buttons: Chrome.move(button, button.rect.get_center() + Vector2(right - end, 0))

func _style_tools(tools: Array[Dictionary]) -> void:
	if not _modern_page() or tools.is_empty(): return
	tools.sort_custom(func(a, b): return a.rect.position.x < b.rect.position.x)
	_pack_tools(tools, 0.0)

func _paint_filter(button: Dictionary, lit: bool) -> void:
	super(button, lit)
	if not _normal_library(): return
	button.foreground = UiTheme.color("text")
	for child in button.node.get_children():
		if child is Label3D:
			child.modulate = button.foreground
			child.font = ui_bold_font() if lit else ui_font()
		elif child is MeshInstance3D and child.material_override is BaseMaterial3D: child.material_override.albedo_color = button.foreground
	if lit: _style_face(button.node, Finish.CURRENT_TAB)
	else: _quiet_face(button)

## Pairing codes and cast requests take the whole board, above an open editor too.
func _cast_waiting() -> bool:
	return not str(cast_state.get("airplay_pin", "")).is_empty() or not cast_state.get("pending", {}).is_empty() \
		or cast_state.get("return_available", false)

func _draw_top_navigation() -> bool:
	if not _modern_page(): return false
	_side.visible = false
	server_browser.sources_open = false # Left open in the other layout, there is nothing here to close.
	set_meta("ui_rendered", LayoutPrefs.MODERN)
	# A larger board has its own surface, so the ordinary pages keep their sharpness after it.
	set_meta("menu_capture_region", "modern-media" if _media_page() else "modern-library")
	# Keep the full host backdrop. The shared path controls reach its top inset.
	var items: Array = _picker_sections() if _picking() else _navigation_items()
	if not Distribution.web_browser_enabled(): items = items.filter(func(item): return item != Section.WEB)
	_backdrop.material_override.set_shader_parameter("corner_radius", 0.054)
	rail.draw(self, items, "" if _picking() else _reminder_version(), not _picking() and PlatformMethods.supports(platform, "dlna_receiver_enable"))
	if _feature_page(): _banner = Chrome.feature(self, _resume_row())
	return true

func _draw() -> void:
	_banner.clear()
	rail.forget()
	_backdrop.material_override.set_shader_parameter("corner_radius", 0.028)
	set_meta("ui_page", "library")
	set_meta("ui_rendered", LayoutPrefs.CLASSIC)
	if toolbar_editor.opened():
		if section == Section.SETTINGS and tab == DISPLAY_TAB and ui_prefs.modern():
			if _cast_waiting():
				super._draw() # The draft comes back once the request is answered.
				return
			_side.visible = false
			_drawn_chrome = []
			toolbar_editor.draw(self, 0.13)
			return
		toolbar_editor.cancel()
	super._draw()

func _draw_compact() -> void:
	if ui_prefs.modern() and account_panel.view not in ["hidden115", "hidden_lock"]:
		set_meta("ui_rendered", LayoutPrefs.MODERN)
		set_meta("ui_page", "library_compact")
	super._draw_compact()

func _page_chrome() -> Array:
	return super._page_chrome() + [ui_prefs.layout, _feature_page()]

func _reflow_rows() -> bool:
	# The list has already changed. Keep the banner on the same captured
	# plane and update its existing action before painting the new rows.
	if not _banner.is_empty() and _feature_page():
		Chrome.update_feature(self, _banner, _resume_row())
		_repaint_batch.append(_banner.heading)
	return super._reflow_rows()

func _lines() -> int:
	return 2 if _feature_page() else SETTINGS_LINES if _settings_pitch() else super._lines()

## Settings rows stack into cards, so they stand closer than separate rows and one more fits.
const SETTINGS_PITCH := 0.098
const SETTINGS_LINES := 8
func _settings_pitch() -> bool: return _settings_list() and _normal_library() and not controls_page.active()
func _pitch() -> float: return SETTINGS_PITCH if _settings_pitch() else super._pitch()

func _tile(target: int, row: Dictionary, centre: Vector2) -> void:
	var index := _buttons.size()
	super._tile(target, row, centre)
	if get_meta("ui_rendered", "") == LayoutPrefs.MODERN and not row.has("login_provider"):
		Chrome.media_card(self, _buttons[index])

func _media_row_button(target: int, row: Dictionary, centre: Vector2) -> void:
	var index := _buttons.size()
	super._media_row_button(target, row, centre)
	if get_meta("ui_rendered", "") == LayoutPrefs.MODERN and index < _buttons.size() and _buttons[index].target == target:
		Chrome.media_line(_buttons[index])

func _draw_row(i: int) -> void:
	var index := _buttons.size()
	super._draw_row(i)
	if _grid() or not _normal_library(): return
	Chrome.fill_rows(_buttons.slice(index), _row_x(), _row_width())

func _file_grid_top() -> float:
	if _feature_page(): return GRID_TOP - GRID_PITCH.y + 0.006
	return GRID_TOP + 0.006 if _normal_library() and section != Section.MEDIA_SERVER else GRID_TOP

func _bar_width() -> float: return 0.007 if ui_prefs.modern() else super()
func _bar_color() -> Color: return Color(MUTED, 0.55) if ui_prefs.modern() else super()
func _bar_span() -> Vector2:
	if _feature_page(): return Vector2(_file_grid_top(), _lines() * _pitch() - 0.012)
	return super._bar_span()

func _activate(target: int) -> void:
	if toolbar_editor.opened() and CastPanel.action(target).is_empty():
		toolbar_editor.press(target, ui_prefs)
		refresh()
		return
	if target == Chrome.FEATURE:
		if not _feature_page(): return
		var featured := _resume_row()
		if not featured.is_empty(): _choose(featured)
		else: super._activate(NAV_BASE + Section.LOCAL)
		return
	if target >= NAV_BASE and target < NAV_BASE + NAV.size(): rail.confirm()
	super._activate(target)

func _in_list(point: Vector3) -> bool:
	return not toolbar_editor.opened() and super._in_list(point)

func stick_scroll(y: float, delta: float) -> void:
	if not toolbar_editor.opened(): super.stick_scroll(y, delta)

func navigate_back() -> bool:
	if not toolbar_editor.opened(): return super.navigate_back()
	toolbar_editor.cancel()
	refresh()
	return true

func dismiss() -> void:
	toolbar_editor.cancel()
	super.dismiss()

func refresh_session_controls(force: bool = false) -> void:
	if not toolbar_editor.opened(): super.refresh_session_controls(force)
