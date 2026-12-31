extends RefCounted
## Local collections, source navigation and a ray-operated password dialog.
const Location := preload("res://scripts/media_location.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const HOME_TAB := 12000
const GUIDE := 2
const HOME_TITLES := ["Recent", "Favorites", "Getting started"]
const MORE := 12100
const OPEN_LOCATION := 12200
const REMOVE := 12300
const CANCEL := 12301
const UNLOCK := 12302
const SUBMIT := 12303
const ERASE := 12304
const SHIFT := 12305
const SYMBOLS := 12306
const SPACE := 12307
const LOCK := 12308
const FAVORITE_FOLDER := 12309
const RETURN_HOME := 12310
const UNDO := 12311
const RESET := 12312
const REVEAL := 12313
var revealed := false
const KEY := 12400
const DIRECTORY_ROW := 12600
const REMOVE_ROW := 12700
const SELECT_ROW := 12800
const BATCH_REMOVE := 12900
const CLEAR_SELECTION := 12901
const CONFIRM_BATCH := 12902
var menu: Node
var store: RefCounted:
	set(value):
		if store and store.lock_changed.is_connected(_store_lock_changed): store.lock_changed.disconnect(_store_lock_changed)
		store = value
		if store: store.lock_changed.connect(_store_lock_changed)
var home_tab := 0
var home_positions := [{"page": 0, "scroll": 0.0}, {"page": 0, "scroll": 0.0}, {"page": 0, "scroll": 0.0}]
var choosing_source := false
var home_return := {}
var selected_location := {}
var selected_entry := {}
var modal := ""
var target := {}
var text := ""
var first := ""
var operation := ""
var stage := ""
var message := ""
var shift := false
var symbols := false
var after_unlock: Callable
var task := -1
var result := {}
var reveal_uri := ""
var reveal_pending := false
var selection := {}
var selection_scope := ""
var batch := []
var history_undo := {}
var pending_favorites := {}
var source_accounts := {}
var task_started := 0

func reveal(rows: Array) -> void:
	if not reveal_pending: return
	for i in rows.size():
		if str(rows[i].get("uri", "")) == reveal_uri:
			menu.scroll = float(i / menu._cols()); menu.focus_index = i; reveal_pending = false; return

func _init(owner: Node) -> void: menu = owner
func _store_lock_changed() -> void:
	if not store or not store.locked: return
	pending_favorites.clear()
	if menu.quick_access.tab == 1:
		menu.quick_access.rows.clear()
		menu.quick_access.pages[1] = 0
	if selected_entry.get("from_favorites", false):
		selected_entry.clear(); selected_location.clear()
	if home_return.get("tab", 0) == 1:
		reveal_pending = false; reveal_uri = ""
	if home_tab != 1: return
	selection.clear(); batch.clear(); target.clear()
	if menu.section != menu.Section.RECENT: menu._recent_all_rows.clear()
	if modal in ["item", "batch_remove"]: modal = ""; menu.refresh()
func active() -> bool: return not modal.is_empty()
func row_target(id: int) -> bool:
	for base in [MORE, DIRECTORY_ROW, REMOVE_ROW, SELECT_ROW]:
		if id >= base and id < base + 64: return true
	return false
func row_index(id: int) -> int:
	if menu._row_target(id): return menu._row_index(id - menu.ROW_BASE)
	for base in [MORE, DIRECTORY_ROW, REMOVE_ROW, SELECT_ROW]:
		if id >= base and id < base + 64: return menu._row_index(id - base)
	return -1

func home() -> bool: return menu.section == menu.Section.RECENT and not active()
func has_selection() -> bool: return home() and not selection.is_empty()
func managed(row: Dictionary) -> bool: return menu.section == menu.Section.RECENT and row.has("uri")
func location_for(row: Dictionary) -> Dictionary:
	var location := Location.clean(row.get("location", {}))
	return location if not location.is_empty() else Location.clean(Location.infer(str(row.get("uri", ""))))

func reconcile() -> void:
	if menu.section != menu.Section.RECENT or home_tab != 1 or menu.view_mode != "grid": pending_favorites.clear()
	if not history_undo.is_empty() and (not menu.catalog or not menu.catalog.can_undo() or menu.catalog.undo != history_undo.marker): history_undo.clear()
	var scope := str([menu.section, home_tab, menu.media_filter, menu._recent_page, menu.view_mode])
	if scope != selection_scope: selection.clear(); selection_scope = scope
	var present := {}
	for row in menu.rows: present[str(row.get("uri", ""))] = true
	for uri in selection.keys():
		if not present.has(uri) or (home_tab == 1 and store and store.locked): selection.erase(uri)

func draw_list_row(slot: int, row: Dictionary, centre: Vector2, parent: Node3D) -> void:
	var compact: bool = menu.compact
	var width: float = 0.71 if compact else 0.90 + menu._row_reach() * 2.0
	var body := Vector2(-0.05 if compact else 0.10, centre.y)
	width += menu._row_lead(); body.x -= menu._row_lead() * 0.5
	if row.get("kind") == "folder" or (row.get("kind") in ["archive", "pdf"] and not row.has("reading")):
		var extra := 0.10 if compact else 0.12
		width += extra; body.x += extra * 0.5
	menu._button(menu.ROW_BASE + slot, "", body, Vector2(width, 0.098), true, "", false, parent)
	menu._lit(selection.has(str(row.uri)) or str(row.uri) == reveal_uri)
	var node: MeshInstance3D = menu._buttons.back().node
	var info: Dictionary = menu.Presentation.info(row, menu.catalog, true)
	var preview_width := 0.128 if row.has("model_id") else 0.080
	var left := -width * 0.5 + preview_width + 0.005
	var text_width := width - preview_width - 0.02
	var title: Label3D = node.get_child(0)
	title.text = menu._fit_title(str(row.title), "", text_width, 20)
	title.position = Vector3(left, 0.021, 0.004); title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	menu.set_label_size(title, 20)
	var glyph: MeshInstance3D = menu._icon(str(row.get("icon", "video")), Vector3(-width * 0.5 + 0.038, 0, 0.005), 0.038, menu.MUTED, node)
	if row.has("reading_card") or row.has("model_id"):
		var area: MeshInstance3D = menu._thumbnail_frame(Vector2(preview_width, preview_width * 9.0 / 16.0),
			Vector3(-width * 0.5 + preview_width * 0.5 + 0.002, 0, 0.003))
		glyph.position.x = area.position.x
		node.add_child(area)
		var button: Dictionary = menu._buttons.back()
		button.thumbnail_row = row; button.thumbnail_area = area; button.thumbnail_placeholder = glyph
		var shown: Texture2D = menu._picture(row)
		menu._set_thumbnail(area,shown); glyph.visible = shown == null
	var source: String = menu.Presentation.badge_icon(row)
	var inset := 0.034 if not source.is_empty() else 0.0
	if not source.is_empty(): menu._icon(source, Vector3(left + 0.013, -0.025, 0.005), 0.028, menu.UiTheme.color("label"), node)
	var detail: Label3D = menu._label(menu._fit_title(str(info.subtitle), "", text_width - inset, 15), Vector3(left + inset, -0.025, 0.004), 15, node)
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT; detail.modulate = menu.MUTED
	if title.text != str(row.title): menu._tips[menu.ROW_BASE + slot] = str(row.title)
	menu._progress_on(node, float(info.ratio), Vector2(0, -0.043), width - 0.03)

## A grid card's hover actions are made the first time it is pointed at (2026-11-28): three
## buttons on every card were most of the cost of redrawing a page of recent files.
var _pending_actions := {}
const CARD_ACTIONS := [DIRECTORY_ROW, REMOVE_ROW]
## They keep to the picture's upper-right corner, so a click anywhere else on the card opens it.
const CARD_ACTION_SIZE := 0.052
const CARD_ACTION_AT := Vector2(0.109, 0.0915)
const CARD_ACTION_STEP := 0.058

func forget_pending_actions() -> void:
	_pending_actions.clear()

## A card carried to another slot by a file-type switch (library_menu._reflow_rows): what it
## has not made yet is made at its new slot and place. Its tooltips, set ahead under CARD_ACTIONS,
## are moved by the menu.
func take_pending_actions(row_id: int) -> Dictionary:
	var pending: Dictionary = _pending_actions.get(row_id, {})
	_pending_actions.erase(row_id)
	return pending

func move_pending_actions(pending: Dictionary, slot: int, offset: Vector2, parent: Node3D) -> void:
	if pending.is_empty(): return
	pending.args[0] = slot; pending.args[2] = pending.args[2] + offset
	pending.parent = parent; pending.args[5] = parent
	_pending_actions[menu.ROW_BASE + slot] = pending

func _card_actions(slot: int, row: Dictionary, centre: Vector2, folder: bool, location: Dictionary, parent: Node3D) -> void:
	var corner := centre + CARD_ACTION_AT
	if not folder: _row_button(DIRECTORY_ROW, slot, corner - Vector2(CARD_ACTION_STEP, 0), "folder", "Open location", not location.is_empty(), parent, true)
	_row_button(REMOVE_ROW, slot, corner, ("star" if row.get("pending_unfavorite", false) else "star_filled") if home_tab == 1 else "trash", _remove_tip(row), true, parent, true)

func _remove_tip(row: Dictionary) -> String:
	return ("Restore favorite" if row.get("pending_unfavorite", false) else "Remove favorite") if home_tab == 1 else "Remove from recent"

## A hidden mark where the actions float keeps their capture plane in place, so actions made later
## join it instead of regrouping the whole menu.
func _hover_plane(parent: Node3D, centre: Vector2) -> void:
	# Drawn with a row, it leaves with that row when the list recycles it; the next row draws another.
	if parent.has_meta("collection_hover_plane") and is_instance_valid(parent.get_meta("collection_hover_plane")): return
	var mark: MeshInstance3D = menu._quad(Vector2.ONE * CARD_ACTION_SIZE, Vector3(centre.x + CARD_ACTION_AT.x, centre.y + CARD_ACTION_AT.y, 0.026), menu.TILE, 14)
	mark.visible = false
	parent.add_child(mark); parent.set_meta("collection_hover_plane", mark)

## Makes the actions of card [row_id] if they are still owed.
func make_actions(row_id: int) -> void:
	var pending: Dictionary = _pending_actions.get(row_id, {})
	_pending_actions.erase(row_id)
	if pending.is_empty() or not is_instance_valid(pending.tile) or not is_instance_valid(pending.parent): return
	var buttons: int = menu._buttons.size()
	var children: int = pending.parent.get_child_count()
	menu.set_meta("composition_adopting", true)
	_card_actions.callv(pending.args)
	menu.set_meta("composition_adopting", false)
	menu.adopt_row_nodes(row_id - menu.ROW_BASE, menu._buttons.slice(buttons), pending.parent.get_children().slice(children), pending.tile)

## Row targets of the cards lit under a ray, by the card or one of its actions.
func _hovered_rows() -> Dictionary:
	var hovered := {}
	for value in menu.highlighted_targets(true):
		var id := int(value)
		if menu._row_target(id): hovered[id] = true
		for base in CARD_ACTIONS:
			if id >= base and id < base + 64: hovered[menu.ROW_BASE + id - base] = true
	return hovered

func update_hover() -> void:
	if not home(): return
	var hovered := _hovered_rows()
	for row_id in hovered:
		if _pending_actions.has(row_id): make_actions(row_id)
	for button in menu._buttons:
		if not button.has("collection_hover"): continue
		var row_id: int = button.collection_hover
		var line: float = float(menu._row_index(row_id - menu.ROW_BASE) / menu._cols()) - menu.scroll
		button.node.visible = hovered.has(row_id) and line > -0.35 and line < menu._lines() - 0.65

func _row_button(id: int, slot: int, point: Vector2, icon: String, tip: String, enabled: bool, parent: Node3D, hover_only: bool = false) -> void:
	menu._button(id + slot, "", point, Vector2.ONE * (CARD_ACTION_SIZE if hover_only else 0.075), enabled, icon, false, parent)
	var button: Dictionary = menu._buttons.back()
	button.list_row = menu.ROW_BASE + slot
	button.hover_disabled = not enabled
	button.node.position.z = 0.026
	button.node.material_override.render_priority = 14
	for child in button.node.get_children():
		if child is MeshInstance3D: child.material_override.render_priority = 15
	if hover_only: button.collection_hover = menu.ROW_BASE + slot; button.node.visible = false
	menu._tips[id + slot] = menu.I18n.t(tip if enabled else "Location unavailable")

func draw_footer() -> void:
	if not has_selection(): return
	var compact: bool = menu.compact
	var y := -0.285 if compact else -0.515
	var count: Label3D = menu._label(menu.I18n.t("%d selected") % selection.size(), Vector3(-0.49 if compact else 0.10, y, 0.004), 16)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	menu._button(BATCH_REMOVE, menu.I18n.t("Remove favorite" if home_tab == 1 else "Remove from recent"), Vector2(0.17 if compact else 0.49, y), Vector2(0.40, 0.065), true, "", false)
	menu.set_label_size(menu._buttons.back().node.get_child(0), 17)
	menu._button(CLEAR_SELECTION, "", Vector2(0.46 if compact else 0.77, y), Vector2(0.075, 0.065), true, "close")
	menu._tips[CLEAR_SELECTION] = menu.I18n.t("Cancel selection")

func choose(row: Dictionary) -> bool:
	if row.get("unlock_favorites", false): open_password("unlock"); return true
	if row.has("privacy_action"):
		var action_name: String = row.privacy_action
		if action_name == "lock": store.lock()
		elif action_name == "reset": modal = "reset"; menu.refresh()
		else: open_password(action_name)
		return true
	if row.get("kind", "") == "folder" and row.has("location"):
		open_location(row); return true
	return false

func _load_source_accounts(kind: String) -> Dictionary:
	var by_id := {}
	if not menu.PlatformMethods.supports(menu.platform, "account_list"): return by_id
	var accounts: Variant = JSON.parse_string(menu.platform.account_list(kind))
	if not accounts is Array: return by_id
	for account in accounts:
		if account is Dictionary and account.get("provider") is String and account.get("id") is String:
			var name := str(account.get("name", "")).replace("\n", " ").replace("\r", " ").strip_edges()
			by_id[account.id] = {"provider": account.provider, "name": name}
	source_accounts[kind] = by_id
	return by_id

## Resolve old URI-only records and folder favorites against the same local account list.
func _set_account_source(row: Dictionary, accounts: Dictionary) -> void:
	var uri := str(row.get("uri", ""))
	var location: Dictionary = row.location if row.get("location") is Dictionary else {}
	if location.get("type") == "archive":
		uri = str(location.get("source_uri", ""))
		location = location.parent if location.get("parent") is Dictionary else {}
	var kind := str(location.get("type", ""))
	var id := ""
	if uri.begins_with("cloud://") or uri.begins_with("medialib://"):
		kind = "cloud" if uri.begins_with("cloud://") else "server"
		id = uri.get_slice("://", 1).get_slice("/", 0)
	elif kind == "cloud":
		id = str(location.get("path", "")).trim_prefix("/").get_slice("/", 0)
	elif kind == "server":
		id = str(location.get("server_id", ""))
	if id.is_empty(): return
	if not accounts.has(kind): accounts[kind] = _load_source_accounts(kind)
	var profile: Dictionary = accounts[kind].get(id, {})
	if profile.is_empty() or str(profile.provider).is_empty(): return
	var key: String = menu.Icons.Providers.display_name_key(profile.provider)
	var brand: String = menu.I18n.t(key)
	row.source_provider = profile.provider
	row.source_label = brand
	# Native account setup also uses the Simplified Chinese brand as a default account name.
	if profile.name not in ["", brand, key, menu.I18n.texts("zh").get(key, key)]:
		row.source_label += " · " + str(profile.name)

func home_rows() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if home_tab != 1 or menu.view_mode != "grid": pending_favorites.clear()
	_expire_pending(Time.get_ticks_msec())
	if home_tab == GUIDE: return rows
	if home_tab == 1 and store and store.locked:
		rows.append({"title": menu.I18n.t("Unlock favorites"), "icon": "lock", "unlock_favorites": true}); return rows
	var entries: Array = store.list_favorites() if home_tab == 1 and store else (menu.catalog.list_recent() if menu.catalog else [])
	if home_tab == 1 and not pending_favorites.is_empty():
		for pending in pending_favorites.values():
			var entry: Dictionary = pending.entry.duplicate(true); entry.pending_unfavorite = true; entries.append(entry)
		entries.sort_custom(func(a, b):return float(a.added) > float(b.added) if a.added != b.added else str(a.uri) < str(b.uri))
	# A temporarily unavailable account store is retried on the next rebuild, once per kind.
	var accounts := source_accounts.duplicate()
	for entry in entries:
		var row: Dictionary = entry.duplicate(true)
		# Playback queues and the quick list need the media, never the encrypted fields.
		row.erase("private")
		row.erase("resume")
		if home_tab == 1: row.from_favorites = true
		_set_account_source(row, accounts)
		row.kind = str(entry.get("kind", "image" if menu.ImageInfo.is_image(str(entry.get("uri", "")), str(entry.get("title", ""))) else "video"))
		if row.kind == "folder": row.title = Location.folder_title(location_for(row), str(entry.get("title", "")))
		elif row.kind in ["archive", "pdf"] and location_for(row).get("type") == "archive": row.title = Location.folder_title(location_for(row), str(entry.get("title", "")))
		row.icon = "folder" if row.kind in ["folder", "archive", "pdf"] else {"image": "image", "book": "book", "audio": "music", "scene": "cube"}.get(row.kind, "video")
		if row.kind in ["archive","pdf","book"]:
			row.reading_card = true; row.icon = "book"
			if home_tab == 1 and menu.catalog:
				var last: Dictionary = menu.catalog.lookup(str(row.uri))
				if last.get("reading") is Dictionary: row.reading = last.reading.duplicate()
			if row.has("reading"): row.title = str(entry.title)
		row.detail = ""; row.position_ms = int(entry.get("position_ms", 0)); row.duration_ms = int(entry.get("duration_ms", -1))
		if home_tab == 1 and menu.catalog:
			var recent: Dictionary = menu.catalog.lookup(str(row.uri))
			if recent.is_empty() and row.kind == "video" and menu.catalog.has_method("favorite_progress"):
				recent = menu.catalog.favorite_progress(str(row.uri), store)
			row.position_ms = int(recent.get("position_ms", 0)); row.duration_ms = int(recent.get("duration_ms", -1))
		rows.append(row)
	return rows

func switch_tab(value: int) -> void:
	if value == GUIDE and not guide_available(): return
	choosing_source = false
	selection.clear(); history_undo.clear(); pending_favorites.clear()
	home_positions[home_tab] = {"page": menu._recent_page, "scroll": menu.scroll}
	home_tab = clampi(value, 0, GUIDE)
	menu._recent_page = int(home_positions[home_tab].page); menu.scroll = float(home_positions[home_tab].scroll); menu.media_filter = menu.media_browse_intent
	menu._confirm = ""; menu.refresh()

func guide_available() -> bool:
	return menu.section == menu.Section.RECENT and not menu.compact and not menu.playback_expanded \
		and menu._file_browsing_plain() and not menu.archives.browsing

func draw_header() -> void:
	if menu.section == menu.Section.RECENT:
		for i in (HOME_TITLES.size() if guide_available() else 2):
			menu._button(HOME_TAB + i, menu.I18n.t(HOME_TITLES[i]), Vector2(menu._home_tabs_x() + i * 0.24, menu._header_y()), Vector2(0.226, 0.07))
			menu._lit(home_tab == i)
			menu._tab_face(home_tab == i)
		if store and store.protected and not store.locked:
			menu._button(LOCK, "", menu._action_position(0.58), Vector2(0.08, 0.065), true, "lock")
			menu._tips[LOCK] = menu.I18n.t("Lock favorites")
		if home_tab == GUIDE: return
		var catalog: RefCounted = store if home_tab == 1 else menu.catalog
		var undo_available: bool = catalog != null and catalog.has_method("can_undo") and catalog.can_undo()
		if undo_available:
			menu._button(UNDO, "", menu._action_position(0.47), Vector2(0.08, 0.065), true, "undo")
			menu._tips[UNDO] = menu.I18n.t("Undo")
	else:
		draw_folder_header(false)

func draw_folder_header(compact: bool) -> void:
	var location: Dictionary = menu.archives.favorite_location() if menu.archives.browsing else Location.capture(menu, {})
	var toolbar := Vector2(-0.40, menu._tools_y())
	if not location.is_empty() and not menu._crumbs().is_empty() and not menu.local_library.inside():
		var selected: bool = store != null and store.contains(Location.folder_uri(location))
		var locked: bool = store != null and store.locked
		# Full size joins the folder tools, which the menu then aligns right.
		menu._button(FAVORITE_FOLDER, "", Vector2(0.39, 0.36) if compact else toolbar, Vector2(0.075 if compact else 0.09, 0.065), store != null and not store.busy, "lock" if locked else "star_filled" if selected else "star")
		menu._tips[FAVORITE_FOLDER] = menu.I18n.t("Unlock favorites" if locked else "Remove favorite" if selected else "Favorite this location")
	if not home_return.is_empty():
		menu._button(RETURN_HOME, "", Vector2(0.12, -0.365) if compact else Vector2(menu._back_x(), menu._header_y()), Vector2(0.075, 0.065), true, "history")
		menu._tips[RETURN_HOME] = menu.I18n.t("Back to recent and favorites")

func decorate_row(slot: int, row: Dictionary, centre: Vector2, grid: bool, parent: Node3D) -> void:
	if not managed(row): return
	var location := location_for(row)
	var folder: bool = row.get("kind") == "folder" or (row.get("kind") in ["archive", "pdf"] and not row.has("reading"))
	if grid:
		var tile: Array = menu._buttons.filter(func(button): return button.target == menu.ROW_BASE + slot)
		# A grid draws one line more than it shows. The source badge belongs to its tile and hides with
		# it, or it stands over the filters and keys below the list.
		if not tile.is_empty(): _source_chip(row, Vector2.ZERO, tile.back().node)
		if row.has("source_label"): menu._tips[menu.ROW_BASE + slot] = str(row.title) + "\n" + str(row.source_label)
		# A card under the ray as it is redrawn keeps its actions at once.
		if _hovered_rows().has(menu.ROW_BASE + slot):
			_card_actions(slot, row, centre, folder, location, parent); return
		_hover_plane(parent, centre)
		# Their tooltips are known now; the buttons come with the first hover.
		if not folder: menu._tips[DIRECTORY_ROW + slot] = menu.I18n.t("Open location" if not location.is_empty() else "Location unavailable")
		menu._tips[REMOVE_ROW + slot] = menu.I18n.t(_remove_tip(row))
		_pending_actions[menu.ROW_BASE + slot] = {"tile": tile.back().node if not tile.is_empty() else null,
			"parent": parent, "args": [slot, row, centre, folder, location, parent]}
	else:
		_row_button(SELECT_ROW, slot, Vector2(-0.48 if menu.compact else -0.405 - menu._row_reach() - menu._row_lead(), centre.y), "check" if selection.has(str(row.uri)) else "checkbox", "Select", true, parent)
		if not folder: _row_button(DIRECTORY_ROW, slot, Vector2(0.37 if menu.compact else 0.65 + menu._row_reach(), centre.y), "folder", "Open location", not location.is_empty(), parent)
		_row_button(REMOVE_ROW, slot, Vector2(0.46 if menu.compact else 0.745 + menu._row_reach(), centre.y), "star_filled" if home_tab == 1 else "trash", "Remove favorite" if home_tab == 1 else "Remove from recent", true, parent)

## Keep the provider name readable over both bright and dark thumbnails.
func _source_chip(row: Dictionary, centre: Vector2, parent: Node3D) -> void:
	var source: String = menu.Presentation.badge_icon(row)
	if source.is_empty(): return
	var corner := Vector3(centre.x - menu.TILE_SIZE.x * 0.5 + 0.040, centre.y + 0.095, 0.012)
	var caption: String = menu._fit_title(str(row.get("source_label", "")), "", menu.TILE_SIZE.x - 0.080, 14)
	var extra: float = menu.text_width(caption, 14) + 0.005 if not caption.is_empty() else 0.0
	# Thumbnails need a dark plate under the glyph; a folder card's plain face does not.
	var picture: bool = str(row.get("icon", "video")) in ["video", "image"] or row.has("reading_card")
	if picture:
		var plate: MeshInstance3D = menu._quad(Vector2(0.052 + extra, 0.044), corner + Vector3(extra * 0.5, 0, 0), Color(0, 0, 0, 0.72), 13)
		plate.material_override.set_shader_parameter("corner_radius", 0.022 if menu._modern_finish() else 0.008)
		parent.add_child(plate)
	var glyph: MeshInstance3D = menu._icon(source, corner + Vector3(0, 0, 0.001), 0.034, Color(1, 1, 1, 0.95) if picture else menu.MUTED, parent)
	glyph.material_override.render_priority = 14
	if not caption.is_empty():
		var label: Label3D = menu._label(caption, corner + Vector3(0.024, 0, 0.001), 14, parent)
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		label.render_priority = 14
		if picture: label.modulate = Color.WHITE

func open_password(value: String, callback: Callable = Callable()) -> void:
	if not store: return
	revealed = not store.busy and menu.show_typed_passwords()
	if store.busy: modal = "password"; menu.refresh(); return
	menu.choices.reset(); menu._drag.clear(); menu._fling = 0.0; menu._hover.clear()
	modal = "password"; operation = value; stage = "new" if value == "enable" else "verify"
	text = ""; first = ""; message = ""; after_unlock = callback
	menu.refresh()

func close() -> void:
	revealed = false
	modal = ""; text = ""; first = ""; batch.clear(); after_unlock = Callable(); menu.refresh()

func poll() -> void:
	var pending_count := pending_favorites.size()
	_expire_pending(Time.get_ticks_msec())
	if pending_count != pending_favorites.size() and home() and menu.visible: menu.refresh()
	if task < 0: return
	result = store.password_result(task)
	if result.get("pending", false):
		if Time.get_ticks_msec() - task_started > 15000 and message != "Still processing. You can return.":
			message = "Still processing. You can return."
			if active(): menu.refresh()
		return
	task = -1
	var was_open := modal == "password"
	var success: bool = store.finish_password(operation, result)
	result.clear()
	if not success:
		if operation in ["enable", "change"]: stage = "new"; first = ""
		message = store.last_error
		if not was_open: menu.status = message
		menu.refresh(); return
	if operation == "disable":
		if not store.disable_password(): message = store.last_error; menu.refresh(); return
	elif operation == "change_verify":
		if was_open: operation = "change"; stage = "new"; text = ""; message = ""; menu.refresh(); return
	var callback := after_unlock
	modal = ""; first = ""; text = ""; after_unlock = Callable()
	store.tick(Time.get_ticks_msec())
	if callback.is_valid() and not store.locked: callback.call()
	menu.refresh()

func _submit() -> void:
	if store.busy: return
	if stage == "new":
		if text.length() != 4: message = "Use a 4-digit PIN"; menu.refresh(); return
		first = text; text = ""; stage = "confirm"; menu.refresh(); return
	revealed = false
	if stage == "confirm" and first != text:
		message = "Passwords do not match"; text = ""; first = ""; stage = "new"; menu.refresh(); return
	var password := text; text = ""; first = ""; message = ""
	task = store.begin_password(operation, password); task_started = Time.get_ticks_msec()
	if task < 0:
		message = store.last_error
		if operation in ["enable", "change"]: stage = "new"
	menu.refresh()

func action(id: int) -> bool:
	if not active() and home():
		for base in [DIRECTORY_ROW, REMOVE_ROW, SELECT_ROW]:
			if id < base or id >= base + 64: continue
			var index: int = menu._row_index(id - base)
			if index >= menu.rows.size(): return true
			var row: Dictionary = menu.rows[index].duplicate(true)
			if base == DIRECTORY_ROW: open_location(row)
			elif base == REMOVE_ROW:
				if home_tab == 1 and menu.view_mode == "grid": _toggle_card_favorite(row)
				else: _remove_rows([row])
			else: _toggle_selection(row)
			return true
		if id == BATCH_REMOVE:
			if home_tab == 0: _remove_rows(selection.values().duplicate(true))
			else: batch = selection.values().duplicate(true); message = ""; modal = "batch_remove"; menu.refresh()
			return true
		if id == CLEAR_SELECTION: selection.clear(); menu.refresh(); return true
	if id >= HOME_TAB and id < HOME_TAB + HOME_TITLES.size(): switch_tab(id - HOME_TAB); return true
	if id == LOCK: store.lock(); return true
	if id == RETURN_HOME:
		if home_return.is_empty(): return true
		if menu.archives.browsing: menu.archives.close()
		reveal_uri = ""; reveal_pending = false
		menu.section = menu.Section.RECENT; home_tab = int(home_return.tab); menu._recent_page = int(home_return.page); menu.scroll = float(home_return.scroll)
		home_return.clear(); menu.refresh(); return true
	if id == UNDO:
		var catalog: RefCounted = store if home_tab == 1 else menu.catalog
		if catalog:
			if home_tab == 0 and not history_undo.is_empty() and catalog.can_undo() and catalog.undo == history_undo.marker:
				if catalog.restore(history_undo.entries): history_undo.clear()
			else: catalog.restore()
		menu.refresh(); return true
	if id == FAVORITE_FOLDER:
		var location: Dictionary = menu.archives.favorite_location() if menu.archives.browsing else Location.capture(menu, {})
		if location.is_empty(): menu.status = "Location unavailable"; menu.refresh(); return true
		var uri := Location.folder_uri(location)
		var title := Location.folder_title(location, menu._header_title())
		var callback := func():
			if not store.toggle(uri, title, "folder", location): menu.status = store.last_error
			menu.refresh()
		if store.locked: open_password("unlock", callback)
		else: callback.call()
		return true
	if id >= MORE and id < MORE + 64 and not active():
		var index: int = menu._row_index(id - MORE)
		if index < menu.rows.size(): target = menu.rows[index].duplicate(true); modal = "item"; menu.refresh()
		return true
	if not active(): return false
	if id == CANCEL: close(); return true
	if modal == "batch_remove":
		if id == CONFIRM_BATCH: _remove_rows(batch.duplicate(true))
		return true
	if modal == "reset":
		if id == RESET and store.reset_locked(): close()
		return true
	if modal == "item":
		if id == OPEN_LOCATION: var item := target.duplicate(true); modal = ""; open_location(item)
		elif id == REMOVE:
			_remove_rows([target])
		return true
	if modal == "password":
		if store.busy: return true
		if id == SUBMIT: _submit()
		elif id == REVEAL: revealed = not revealed; menu.refresh()
		elif id == ERASE: text = text.left(-1); menu.refresh()
		elif id == SHIFT: shift = not shift; menu.refresh()
		elif id == SYMBOLS: symbols = not symbols; menu.refresh()
		elif id == SPACE: text += " "; menu.refresh()
		elif id >= KEY and id < KEY + 10:
			var character := str(id - KEY)
			if text.length() < 4: text += character
			menu.refresh()
		return true
	return true

func _toggle_selection(row: Dictionary) -> void:
	var uri := str(row.get("uri", ""))
	if uri.is_empty(): return
	if selection.has(uri): selection.erase(uri)
	else: selection[uri] = row.duplicate(true)
	menu.refresh()

func _expire_pending(now: int) -> void:
	for uri in pending_favorites.keys():
		if not store or store.locked or store.contains(str(uri)) or now >= int(pending_favorites[uri].until): pending_favorites.erase(uri)

func _toggle_card_favorite(row: Dictionary) -> void:
	var uri := str(row.uri)
	var success := false
	if store.contains(uri):
		var entry := {}
		for field in ["uri", "title", "kind", "location", "added"]:
			if row.has(field): entry[field] = row[field]
		pending_favorites[uri] = {"entry":entry, "until":Time.get_ticks_msec() + 8000}
		success = store.remove(uri)
		if not success: pending_favorites.erase(uri)
	elif pending_favorites.has(uri):
		success = store.restore_favorite(pending_favorites[uri].entry)
		if success: pending_favorites.erase(uri)
	if not success: menu.status = "Favorites save failed"
	menu.refresh()

func _remove_rows(items: Array, clear_all: bool = false) -> void:
	if home_tab == 0 and store and not store.locked:
		# Rows may have been built before the last playback checkpoint.
		var saved := []
		for row in items:
			if store.contains(str(row.uri)): saved.append(menu.catalog.lookup(str(row.uri)))
		if not store.remember_video_progress(saved):
			menu.status = "Favorites save failed"; menu.refresh(); return
	if clear_all and home_tab == 0 and not menu.clear_browse_history(false):
		menu.status = "Privacy cleanup failed"; menu.refresh(); return
	var success := false
	if home_tab == 1:
		success = store.remove_many(items.map(func(row):return str(row.uri)))
	else:
		var removed := []
		for row in items:
			var entry: Dictionary = menu.catalog.lookup(str(row.uri))
			if menu.catalog.forget(str(row.uri)): removed.append(entry)
		if clear_all:
			var undo: Dictionary = menu.catalog.undo.duplicate(true)
			menu.catalog.clear_all(); menu.catalog.undo = undo
		var persisted: bool = menu.catalog.purge_keys([]) if not removed.is_empty() else false
		if persisted:
			menu._cancel_covers()
			if clear_all:
				var known_local: Array[String] = []
				menu.Thumbnails.clear_in_background(false, known_local, "history_clear")
			else:
				for entry in removed: menu.Thumbnails.forget(str(entry.uri))
		success = removed.size() == items.size() and persisted
		if not removed.is_empty(): history_undo = {"entries":removed, "until":Time.get_ticks_msec() + 8000, "marker":menu.catalog.undo.duplicate(true)}
	if success: selection.clear(); batch.clear(); modal = ""
	else:
		menu.status = "Unable to remove items"; message = "Unable to remove items"
		if home_tab == 0: batch = items.filter(func(row):return not menu.catalog.lookup(str(row.uri)).is_empty())
	menu.refresh()

func draw() -> void:
	menu._set_backdrop(Vector2(1.55, 1.14))
	if modal == "batch_remove":
		menu._label(menu.I18n.t("Remove %d favorites?" if home_tab == 1 else "Remove %d recent items?") % batch.size(), Vector3(0, 0.18, 0.004), 24)
		if not message.is_empty(): menu._label(menu.I18n.t(message), Vector3(0, 0.02, 0.004), 17)
		menu._button(CANCEL, menu.I18n.t("Cancel"), Vector2(-0.24, -0.18), Vector2(0.35, 0.09))
		menu._button(CONFIRM_BATCH, menu.I18n.t("Confirm"), Vector2(0.24, -0.18), Vector2(0.35, 0.09)); return
	if modal == "reset":
		menu._label(menu.I18n.t("Reset favorites?"), Vector3(0, 0.22, 0.004), 24)
		menu._label(menu.I18n.t("Encrypted favorites will be deleted. Media files are kept."), Vector3(0, 0.04, 0.004), 18)
		menu._button(CANCEL, menu.I18n.t("Cancel"), Vector2(-0.24, -0.20), Vector2(0.35, 0.09))
		menu._button(RESET, menu.I18n.t("Confirm"), Vector2(0.24, -0.20), Vector2(0.35, 0.09)); return
	if modal == "item":
		menu._label(menu._fit_title(str(target.get("title", "")), "", 1.3, 23), Vector3(0, 0.34, 0.004), 23)
		var location: Dictionary = location_for(target)
		menu._button(OPEN_LOCATION, menu.I18n.t("Open location"), Vector2(0, 0.12), Vector2(1.1, 0.1), not location.is_empty(), "folder")
		menu._button(REMOVE, menu.I18n.t("Remove favorite" if home_tab == 1 else "Remove from recent"), Vector2(0, -0.03), Vector2(1.1, 0.1), true, "star" if home_tab == 1 else "trash")
		menu._button(CANCEL, menu.I18n.t("Close"), Vector2(0, -0.30), Vector2(0.35, 0.08)); return
	var title := "Enter PIN again" if stage == "confirm" else ("Set favorites password" if stage == "new" else "Unlock favorites")
	var title_text: String = menu.I18n.t(title)
	if stage in ["new", "confirm"]: title_text += " · " + ("2/2" if stage == "confirm" else "1/2")
	menu._label(title_text, Vector3(0, 0.46, 0.004), 26)
	var dots := PackedStringArray()
	for i in 4: dots.append((text[i] if revealed else "●") if i < text.length() else "○")
	menu._label(" ".join(dots), Vector3(0, 0.34, 0.004), 24)
	menu.password_button(REVEAL, Vector2(0.19, 0.34), 0.08, revealed, not store.busy)
	for digit in range(1, 10):
		menu._button(KEY + digit, str(digit), Vector2(-0.17 + ((digit - 1) % 3) * 0.17, 0.18 - ((digit - 1) / 3) * 0.12), Vector2(0.14, 0.10), not store.busy and text.length() < 4)
	menu._button(KEY, "0", Vector2(0, -0.18), Vector2(0.14, 0.10), not store.busy and text.length() < 4)
	menu._button(ERASE, "", Vector2(0.17, -0.18), Vector2(0.14, 0.10), not store.busy, "backspace")
	menu._button(CANCEL, menu.I18n.t("Return" if store.busy else "Cancel"), Vector2(-0.2, -0.39), Vector2(0.30, 0.08), true)
	var submit_text := "Next step" if stage == "new" else ("Save password" if stage == "confirm" else "Confirm")
	menu._button(SUBMIT, menu.I18n.t("Loading…" if store.busy else submit_text), Vector2(0.2, -0.39), Vector2(0.30, 0.08), not store.busy and text.length() == 4)
	if not message.is_empty(): menu._label(menu.I18n.t(message), Vector3(0, -0.49, 0.004), 16)

func open_location(row: Dictionary) -> void:
	menu._save_folder_position(); menu._browse_activity(); menu._browse_return_restore = false
	var location: Dictionary = location_for(row)
	if location.is_empty(): menu.status = "Location unavailable"; menu.refresh(); return
	if location.get("type") == "archive":
		if menu.section == menu.Section.RECENT: home_return = {"tab":home_tab, "page":menu._recent_page, "scroll":menu.scroll}
		menu.archives.open({"uri":location.source_uri, "title":location.source_title, "location":location}); return
	reveal_uri = str(row.get("uri", "")); reveal_pending = true
	if menu.section == menu.Section.RECENT: home_return = {"tab": home_tab, "page": menu._recent_page, "scroll": menu.scroll}
	menu.file_actions.reset(); menu.cloud_search.close(); menu._cancel_cloud(); menu.scroll = 0; menu.media_filter = 0
	match location.type:
		"local":
			menu.section = menu.Section.LOCAL; menu._local_stack = location.get("stack", [{"id": location.get("path", ""), "title": location.get("title", "")}]).duplicate(true)
			menu._local_entries = []; menu._load_section()
		"smb":
			menu.section = menu.Section.SMB; menu._smb_server = str(location.server_id); menu._smb_path = str(location.path); menu._smb_entries = []
			if menu.platform: menu._request("smb_browse", menu.platform.media_smb_browse(menu._smb_server, menu._smb_path))
		"cloud":
			menu.section = menu.Section.CLOUD; menu._cloud_stack = location.get("stack", []).duplicate(true); menu._cloud_entries = []; menu._load_cloud()
		"dlna":
			menu.section = menu.Section.DLNA; menu._dlna_server = str(location.server_id); menu._dlna_stack = location.get("stack", []).duplicate(true); menu._dlna_entries = []
			if menu.platform and menu.PlatformMethods.supports(menu.platform, "media_dlna_discover"): menu._request("dlna_discover", menu.platform.media_dlna_discover())
			if menu.platform: menu._request("dlna_browse", menu.platform.media_dlna_browse(menu._dlna_server, str(menu._dlna_stack.back().id) if not menu._dlna_stack.is_empty() else "0"))
		"server":
			menu.section = menu.Section.MEDIA_SERVER
			menu.server_browser.open_location(location)
	menu._position_to_restore = {"key": str(row.get("uri", "")), "index": 0, "fraction": 0.0}
	menu.refresh()
