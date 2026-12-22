extends "res://scripts/puzzle/puzzle_library_menu.gd"
## Preserve the library and every provider it owns across layout changes.
const LayoutPrefs := preload("res://scripts/modern_ui/preferences.gd")
const Chrome := preload("res://scripts/modern_ui/library_chrome.gd")
const BarEditor := preload("res://scripts/modern_ui/toolbar_editor.gd")
var ui_prefs := LayoutPrefs.new()
var toolbar_editor := BarEditor.new()
var _banner := {}

func _modern_finish() -> bool:
	return ui_prefs.modern()

func _storage_stop_icon() -> String:
	return "eject" if ui_prefs.modern() else super._storage_stop_icon()

func _video_output_rows(settings: Dictionary) -> Array[Dictionary]:
	var entries := super._video_output_rows(settings)
	for item in entries: ui_prefs.order_choices(item)
	return entries

func _append_layout_settings() -> void:
	if not LayoutPrefs.can_switch(): return
	rows.append(ui_prefs.row())
	if ui_prefs.modern():
		rows.append({"title": I18n.t("Edit playback bar"), "button_label": "Edit",
			"setting": [LayoutPrefs.EditKey, true]})

func _on_choice_changed(key: String, value: Variant) -> void:
	if key == LayoutPrefs.EditKey:
		if not ui_prefs.modern(): return
		_drag.clear()
		_fling = 0
		toolbar_editor.open(ui_prefs)
		return
	super._on_choice_changed(key, value)

func _normal_library() -> bool:
	return ui_prefs.modern() and not compact and _file_browsing_plain() \
		and not archives.browsing and not account_panel.active() and _editor.is_empty() \
		and not (section == Section.MEDIA_SERVER and server_browser.focused())

func _feature_page() -> bool:
	return not playback_expanded and section == Section.RECENT and _recent_page == 0 and view_mode == "grid" and _normal_library() and collections.home_tab == 0 \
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
	if not _normal_library(): return super._notice_y(height)
	return Chrome.header_y(self) + (Chrome.RAIL_HEIGHT + height) * 0.5 + 0.015

## Pairing codes and cast requests take the whole board, above an open editor too.
func _cast_waiting() -> bool:
	return not str(cast_state.get("airplay_pin", "")).is_empty() or not cast_state.get("pending", {}).is_empty() \
		or cast_state.get("return_available", false)

func _draw_top_navigation() -> bool:
	if not _normal_library(): return false
	_side.visible = false
	set_meta("ui_rendered", LayoutPrefs.MODERN)
	set_meta("menu_capture_region", "modern-library")
	# Keep the full host backdrop. The shared path controls reach its top inset.
	var items: Array = _navigation_items()
	if not Distribution.web_browser_enabled(): items = items.filter(func(item): return item != Section.WEB)
	Chrome.navigation(self, items, _reminder_version(), PlatformMethods.supports(platform, "dlna_receiver_enable"))
	if _feature_page(): _banner = Chrome.feature(self, _resume_row())
	return true

func _draw() -> void:
	_banner.clear()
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
	return 2 if _feature_page() else super._lines()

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

func _file_grid_top() -> float:
	return GRID_TOP - GRID_PITCH.y if _feature_page() else GRID_TOP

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
