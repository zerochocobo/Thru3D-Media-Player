extends RefCounted
## Opt-in list checkboxes and serial confirmed mutations. Requests outlive dismissal.
const Order := preload("res://scripts/library_order.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const SORT := 9100
const EDIT_MODE := 9101
const DELETE_FILE := 9102
const CANCEL := 9103
const CONFIRM := 9104
const CHECK_STATUS := 9105
const FOLDERS_FIRST := 9106
const SUBTITLES := 9107
const FOLLOW_DEFAULT := 9108
const SELECT_ALL := 9109
const TRASH := 9110
const SELECT_BASE := 9200
const ORDER_BASE := 9120
var menu: Node3D
var editing := false
var enabled := false
var settings_return := {}
var selection := {}
var _row_indices := {} # Identity -> row indices, rebuilt with directory data, not on each tick/click.
var _rows_moved := false # A batch left the indices behind the rows; whoever needs them next rebuilds them.
var _movable := 0
var selected: String:
	get: return str(selection.values()[0].get("uri", "")) if selection.size() == 1 else ""
	set(value):
		selection.clear()
		if value.is_empty(): return
		_index_rows()
		for row in menu.rows:
			if not value.is_empty() and row_uri(row) == value:
				var copy: Dictionary = row.duplicate(true); copy.uri = value
				selection[row_key(row)] = copy
var selection_scope := ""
var deletions: Array[Dictionary] = []
var delete_index := 0
var prepare_index := 0
var batch_running := false
var batch_done := 0
var batch_total := 0
var _counting_discards := false
var discarding := false # The running batch moves its files into Deleted files.
var stopping := false # Nothing more is sent once the item under way has answered.
var problem := "" # The item a batch could not deal with.
var deleted_count := 0
var modal := ""
var target: Dictionary = {}
var pending := 0
var checking := false
var uncertain := false
var failed := false
var preparing := false
var plan_ready := false
var orders := {}
var cloud_requested_order := ""
var cloud_committed_order := ""
var cloud_rollback := {}
const Rename := preload("res://scripts/library_rename.gd")
var rename: RefCounted
const Copy := preload("res://scripts/library_copy.gd")
const Move := preload("res://scripts/library_move.gd")
var mover: RefCounted
var copier: RefCounted

func _init(owner: Node3D) -> void:
	mover = Move.new(owner)
	menu = owner; rename = Rename.new(owner); copier = Copy.new(owner)

func scope() -> String:
	if menu.archives.browsing: return JSON.stringify(["archive", menu.archives.target.get("uri", ""), menu.archives.directory]).sha256_text()
	var location: Array = [menu.section]
	match menu.section:
		menu.Section.LOCAL: location.append(menu._local_path())
		menu.Section.SMB: location.append_array([menu._smb_server, menu._smb_path])
		menu.Section.DLNA: location.append_array([menu._dlna_server, str(menu._dlna_stack.back().id) if not menu._dlna_stack.is_empty() else "0"])
		menu.Section.CLOUD: location.append(menu._cloud_path())
	return JSON.stringify(location).sha256_text()

func defaults() -> Dictionary:
	var saved: Variant = orders.get("default", {})
	return {"order": Order.normalize(saved.get("order", "name_asc")), "folders_first": bool(saved.get("folders_first", true))} if saved is Dictionary else {"order": "name_asc", "folders_first": true}

func inherited_preferences() -> Dictionary:
	var fallback := defaults()
	# Preserve old source preferences on migration, until a global default is chosen.
	if not orders.has("default"): fallback.order = Order.normalize(orders.get(str(menu.section), fallback.order))
	# The media library's flat list starts with the newest files.
	if not orders.has("default") and menu.local_library.listing(): fallback.order = "modified_desc"
	return fallback

func preferences() -> Dictionary:
	var saved: Variant = orders.get("directories", {}).get(scope())
	if saved is Dictionary and not saved.is_empty(): return saved
	return inherited_preferences()

func folders_first() -> bool:
	return bool(preferences().get("folders_first", true))

func grouping_supported() -> bool:
	if menu.archives.browsing: return true
	# Other cloud APIs do not expose a verified directory-wide grouping switch.
	# Do not manufacture it by reordering just one API page or crawling all pages.
	return menu.section != menu.Section.CLOUD or menu.cloud_pagination.provider() in ["", "115_open", "115_client", "webdav"]

func save_preferences(value: Dictionary) -> void:
	if not orders.get("directories") is Dictionary: orders["directories"] = {}
	var key := scope()
	if value.is_empty():
		if not orders.directories.erase(key): return
	else:
		if orders.directories.get(key, {}) == value: return
		orders.directories[key] = value.duplicate(true)
	orders["manual_only"] = true
	menu.setting_changed.emit("library_orders", orders.duplicate(true))

func set_default(key: String, value: Variant) -> void:
	var saved := defaults()
	if key == "library_default_order": saved.order = Order.normalize(value)
	else: saved.folders_first = bool(value)
	orders["default"] = saved
	menu.setting_changed.emit("library_orders", orders.duplicate(true))

func settings_rows() -> Array:
	var options: Array = []
	for i in Order.DEFAULT_ORDERS.size(): options.append({"value": Order.ORDERS[i], "label": Order.LABELS[i]})
	var sort_row: Dictionary = menu._choice_row("Default sort order", "library_default_order", defaults().order, options)
	sort_row.dropdown = true
	return [sort_row,
		menu._choice_row("Folders first by default", "library_default_folders_first", defaults().folders_first,
		[{"value": false, "label": "Off"}, {"value": true, "label": "On"}])]

func folder() -> bool:
	if menu.archives.browsing or menu.experience_open(): return false
	return (menu.section == menu.Section.LOCAL and not menu._local_stack.is_empty() and not menu.local_library.page()) or \
		(menu.section == menu.Section.SMB and not menu._smb_server.is_empty() and not menu._smb_path.is_empty()) or \
		(menu.section == menu.Section.CLOUD and not menu._cloud_stack.is_empty() and menu.cloud_accounts.mode.is_empty())

## Read existing listing metadata only. Local write flags also depend on the opt-in setting.
func entry_state() -> String:
	if not folder() or menu.audio_import_mode or menu.subtitle_picker_mode or menu.image_picker_mode or menu.cloud_search.active: return ""
	if menu.section == menu.Section.LOCAL:
		var volume: Dictionary = menu._local_volume()
		if menu._local_path().begins_with("usb://") or volume.get("read_only", false): return "read_only"
	var entries: Array = {menu.Section.LOCAL: menu._local_entries, menu.Section.SMB: menu._smb_entries, menu.Section.CLOUD: menu._cloud_entries}.get(menu.section, [])
	# A cloud page reloading has no entries yet; its folder keeps the state it had, so the edit
	# button stays where it is (disabled while loading) instead of leaving and coming back.
	if menu.section == menu.Section.CLOUD:
		if menu._cloud_busy and entries.is_empty() and _cloud_state.get("path") == menu._cloud_path(): return str(_cloud_state.state)
		var state := _entry_state(entries)
		if not menu._cloud_busy: _cloud_state = {"path": menu._cloud_path(), "state": state}
		return state
	return _entry_state(entries)

var _cloud_state := {}
func _entry_state(entries: Array) -> String:
	if menu.section == menu.Section.LOCAL and menu.PlatformMethods.supports(menu.platform, "media_file_copy") and entries.any(copier.supported):
		return "available"
	var supported: bool = menu.PlatformMethods.supports(menu.platform, "media_file_delete") or \
		(menu.PlatformMethods.supports(menu.platform, "media_file_rename_prepare") and menu.PlatformMethods.supports(menu.platform, "media_file_rename"))
	if not supported: return ""
	# A drive opened with a grant for reading only: the folder has to be chosen once more. The opt-in comes first.
	if entries.any(func(row): return row.get("write_grant_needed", false)): return "grant" if enabled else "available"
	if not entries.is_empty() and entries.all(func(row): return row.get("read_only", false)): return "read_only"
	if entries.any(func(row): return row.get("management_available", false) or row.get("can_delete", false) or row.get("can_rename", false)): return "available"
	return "unavailable" if menu.section == menu.Section.LOCAL and not entries.is_empty() else ""

func open_settings() -> void:
	var context := {"section": menu.section, "tab": menu.tab, "compact": menu.compact,
		"view_mode": menu.view_mode, "anchor": menu.capture_position(), "status": menu.status}
	if menu.section == menu.Section.CLOUD: context.cloud_order = cloud_order()
	menu.compact = false
	menu._activate(menu.NAV_BASE + menu.Section.SETTINGS)
	settings_return = context
	menu.reveal_file_management_setting()

func return_from_settings(redraw: bool = true) -> bool:
	if settings_return.is_empty() or menu.section != menu.Section.SETTINGS: return false
	var context := settings_return.duplicate(true)
	settings_return.clear(); menu.choices.reset(); menu._leave_settings_page()
	menu.section = context.section; menu.tab = context.tab; menu.compact = context.compact
	menu.view_mode = context.view_mode; menu.status = context.status
	menu._position_to_restore = context.anchor
	if context.has("cloud_order") and context.cloud_order != cloud_order():
		menu._position_to_restore = {}
		menu.scroll = 0.0
		menu._load_cloud(true, true)
	if redraw: menu.refresh()
	else: menu._rebuild_rows() # Dismissal must capture the restored files, not the Settings rows.
	# Local capability flags must be read again after changing the global write gate.
	if menu.section == menu.Section.LOCAL and menu.PlatformMethods.supports(menu.platform, "media_local_browse"): menu._load_section()
	return true

func order() -> String:
	return _supported_order(preferences())

func _supported_order(prefs: Dictionary) -> String:
	var value := Order.normalize(prefs.get("order", "name_asc"))
	if supports_order(value): return value
	if not supports_order("name_asc") and supports_order("source"): return "source"
	return "name_asc"

func sortable() -> bool:
	if menu.archives.browsing: return true
	return folder() or (menu.section == menu.Section.DLNA and not menu._dlna_server.is_empty())

func supports_order(value: String) -> bool:
	if value.begins_with("created_") and (menu.archives.browsing or menu.section != menu.Section.CLOUD or menu.cloud_pagination.provider() != "115_client"): return false
	if menu.archives.browsing: return value in Order.DEFAULT_ORDERS and value != "source"
	if menu.section == menu.Section.DLNA: return value in ["name_asc", "name_desc"]
	if menu.section == menu.Section.CLOUD and not menu._cloud_stack.is_empty():
		var supported: Variant = menu._cloud_stack[0].get("sort_orders", Order.ORDERS)
		if supported is Array and value not in supported: return false
	return value in Order.ORDERS and (value != "source" or menu.section == menu.Section.CLOUD)

func load(value: Dictionary) -> void:
	orders = value.duplicate(true)
	if orders.get("manual_only", false): return
	# Older builds copied the current default on every visit. Only a different
	# choice is distinguishable from such a copy. Never prune new explicit pins.
	var previous := defaults()
	var directories: Dictionary = orders.get("directories", {})
	for key in directories.keys():
		if directories[key] == previous: directories.erase(key)
	orders["manual_only"] = true

func reset() -> void:
	mover.dismiss()
	copier.dismiss()
	menu.system_text_input.cancel("file_rename")
	editing = false; selection.clear(); modal = ""
	_row_indices.clear()
	cloud_requested_order = ""; cloud_rollback = {}
	if not background():
		target = {}; deletions.clear(); batch_running = false; discarding = false

func selected_row() -> Dictionary:
	var rows := selected_rows()
	return rows[0] if rows.size() == 1 else {}

func row_key(row: Dictionary) -> String:
	return JSON.stringify([row_uri(row), str(row.get("cloud_id", ""))])

## [copies] is off where the rows are only looked at: a long folder ticked whole is drawn with this.
func selected_rows(copies: bool = true) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if selection.is_empty(): return result
	var indices: Array[int] = []
	for key in selection:
		for index: int in _indices().get(key, []):
			if index < menu.rows.size() and row_key(menu.rows[index]) == key: indices.append(index)
	indices.sort()
	for index in indices:
		var row: Dictionary = menu.rows[index]
		if copies or row.get("folder", false): row = row.duplicate(true); row.uri = row_uri(row)
		result.append(row)
	return result

func list_management() -> bool:
	return enabled and menu.view_mode == "list" and folder() and not menu.cloud_search.active and not menu.directory_music.selecting

func has_selection() -> bool:
	# Compact row sizing must inspect selected identities, never scan the whole directory.
	for key in selection:
		if _current_index(key) >= 0: return true
	return false

func _current_index(key: String) -> int:
	for index: int in _indices().get(key, []):
		if index < menu.rows.size() and row_key(menu.rows[index]) == key: return index
	return -1

func _indices() -> Dictionary:
	if _rows_moved: _index_rows()
	return _row_indices

func _index_rows() -> void:
	_rows_moved = false
	_row_indices.clear()
	for index in menu.rows.size():
		var key := row_key(menu.rows[index])
		if not _row_indices.has(key): _row_indices[key] = []
		_row_indices[key].append(index)

func needs_footer() -> bool:
	return has_selection() or background()

## Deleting goes on after its dialog or the whole menu was closed.
func background() -> bool:
	return pending > 0 or uncertain or batch_running

## Whether files of this cloud path's account are being deleted now.
func deletes_from(path: String) -> bool:
	if discarding or not (batch_running or pending > 0) or not str(target.get("uri", "")).begins_with("cloud://"): return false
	return str(target.uri).trim_prefix("cloud://").get_slice("/", 0) == path.trim_prefix("/").get_slice("/", 0)

func is_selected(row: Dictionary) -> bool:
	return selection.has(row_key(row))

func reconcile() -> void:
	var context := str([menu.section, menu._local_path(), menu._smb_server, menu._smb_path, menu._cloud_path(), menu._cloud_page, menu.media_filter, menu.cloud_search.active])
	if selection_scope != context:
		selection.clear(); selection_scope = context
	# A batch takes each file off the selection itself. Going through a long folder after every
	# one of them would hold up the picture.
	if batch_running or not mover.batch.is_empty():
		_rows_moved = true
		return
	if enabled or not selection.is_empty(): _index_rows()
	else: _row_indices.clear()
	for key in selection.keys():
		if not _row_indices.has(key): selection.erase(key)

func selection_target(id: int) -> bool:
	return id >= SELECT_BASE and id < SELECT_BASE + menu._drawn_slots()

func idle() -> bool:
	return enabled and pending == 0 and mover.pending == 0 and not uncertain and not (menu.section == menu.Section.CLOUD and menu._cloud_busy)

func selectable(row: Dictionary) -> bool:
	return not row_uri(row).is_empty() and (delete_supported(row) or rename.supported(row) or copier.supported(row))

func delete_supported(row: Dictionary) -> bool:
	return row.get("can_delete", false) and menu.PlatformMethods.supports(menu.platform, "media_file_delete")

func can_delete_selection() -> bool:
	var rows := selected_rows(false)
	return idle() and not rows.is_empty() and rows.all(delete_supported)

## What Select all ticks: the files of this folder as listed, never a folder or a disc made of one.
## Files that can only be renamed or copied would take Delete away from all the others.
func whole_folder() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not enabled or not folder() or menu.local_library.listing() or menu.cloud_search.active: return result
	var files: Array = menu.rows.filter(func(row): return not row.get("folder", false) and not row.get("container", false) \
		and row.get("icon") != "disc" and not menu.DiscTitles.folder_index(str(row.get("title", ""))))
	var kept: Array = files.filter(delete_supported)
	result.assign(kept if not kept.is_empty() else files.filter(selectable))
	return result

func _all_selected(rows: Array) -> bool:
	return rows.size() <= selection.size() and rows.all(is_selected)

func _select_all() -> void:
	if not idle(): return
	var rows := whole_folder()
	if rows.is_empty(): return
	if _all_selected(rows): selection.clear()
	else:
		for row in rows:
			var copy: Dictionary = row.duplicate(true); copy.uri = row_uri(copy)
			selection[row_key(row)] = copy
	menu.status = ""; menu.refresh_file_selection()

func _select_all_name(all: bool) -> String:
	if all: return "Deselect all"
	if menu.section != menu.Section.CLOUD: return "Select all"
	# Only what the list holds can be ticked, so a long cloud folder says so.
	if menu.cloud_pagination.mode == "partial": return "Select loaded"
	return "Select this page" if menu.cloud_pagination.mode == "paged" and (menu._cloud_page > 0 or menu._cloud_next >= 0) else "Select all"

## A file that can be put aside and brought back: on the headset itself or a share, not in the bin yet.
func trashable(row: Dictionary) -> bool:
	return Move.supported(row) and not str(row.get("uri", "")).contains("/.") and menu.PlatformMethods.supports(menu.platform, "media_file_move")

func draw_checkbox(row_target: int, row: Dictionary, centre: Vector2) -> void:
	if not list_management(): return
	var available := selectable(row)
	if not row.get("enabled", true) and not available: return
	menu._button(SELECT_BASE + row_target - menu.ROW_BASE, "", centre, Vector2(0.075, 0.086), available and idle(), "check" if is_selected(row) else "checkbox", is_selected(row), menu._list)
	menu._buttons.back()["list_row"] = row_target
	menu._buttons.back()["hover_disabled"] = not available
	menu._tips[SELECT_BASE + row_target - menu.ROW_BASE] = menu.I18n.t("Select" if available else "File management unavailable for this item")

func row_uri(row: Dictionary) -> String:
	return str(row.get("delete_uri", "")) if row.get("folder", false) else str(row.get("uri", ""))

func set_enabled(value: bool) -> void:
	enabled = value
	sync_platform()
	if not enabled: reset()

func sync_platform() -> void:
	if menu.PlatformMethods.supports(menu.platform, "media_file_management_enabled"):
		menu.platform.media_file_management_enabled(enabled)

func can_delete(row: Dictionary) -> bool:
	return idle() and delete_supported(row)

func select(row: Dictionary) -> bool:
	if not enabled or not editing or list_management(): return false
	toggle(row)
	return true

func toggle(row: Dictionary) -> void:
	if not idle(): return
	if _row_indices.is_empty(): _rows_moved = true
	var key := row_key(row)
	var index := _current_index(key)
	if index < 0 or not selectable(menu.rows[index]): return
	if selection.has(key): selection.erase(key)
	else:
		var copy: Dictionary = menu.rows[index].duplicate(true); copy.uri = row_uri(copy)
		selection[key] = copy
	menu.status = ""; menu.refresh_file_selection()

func sort_rows() -> void:
	if not sortable(): return
	if menu.section == menu.Section.CLOUD and not menu.archives.browsing: return
	var selected_order := order()
	var grouped := folders_first()
	menu.rows.sort_custom(func(a, b): return Order.before(a, b, selected_order, grouped))

func _provider_grouping(value: String) -> bool:
	return value == "source" and menu.cloud_pagination.provider() in ["115_open", "115_client"]

func _cloud_request(value: String, priority: bool) -> String:
	return value if priority or not grouping_supported() or _provider_grouping(value) else "mixed_" + value

func follow_default() -> void:
	var prefs := inherited_preferences()
	_choose_order(_supported_order(prefs), prefs.folders_first, true)

func choose_order(value: String, grouped: Variant = null) -> void:
	if grouped != null and (not grouping_supported() or (menu.section == menu.Section.CLOUD and not menu.archives.browsing and _provider_grouping(value))): return
	_choose_order(value, folders_first() if grouped == null else bool(grouped), false)

func _choose_order(value: String, priority: bool, inherit: bool) -> void:
	if not sortable() or not supports_order(value): return
	if menu.section == menu.Section.CLOUD and not menu.archives.browsing:
		if menu._cloud_busy: return
		if not menu.PlatformMethods.supports(menu.platform, "media_cloud_sorted_page") and not menu.PlatformMethods.supports(menu.platform, "media_cloud_directory_page") and not menu.cloud_pagination.supported(): return
		cloud_requested_order = _cloud_request(value, priority)
		cloud_rollback = {"offsets": menu._cloud_offsets.duplicate(), "page": menu._cloud_page, "inherit": inherit, "priority": priority}
		menu._cloud_offsets.assign([0])
		menu._load_cloud(false, true, 0)
	else:
		save_preferences({} if inherit else {"order": value, "folders_first": priority})
		menu.scroll = 0.0
	modal = ""; selected = ""
	menu.refresh()
	if menu.section != menu.Section.CLOUD or menu.archives.browsing: menu.directory_order_changed.emit()

func commit_cloud(value: String) -> void:
	var changed := not cloud_requested_order.is_empty()
	cloud_committed_order = value; cloud_requested_order = ""
	if changed and not value.is_empty():
		menu._cloud_positions.erase(menu._cloud_position_key())
		var prefs := {"order": Order.normalize(value.trim_prefix("mixed_")), "folders_first": bool(cloud_rollback.priority)}
		save_preferences({} if cloud_rollback.inherit else prefs)
	cloud_rollback = {}

func cloud_order() -> String:
	if not cloud_requested_order.is_empty(): return cloud_requested_order
	return _cloud_request(order(), folders_first())

func cloud_failed() -> void:
	if not cloud_rollback.is_empty():
		menu._cloud_offsets.assign(cloud_rollback.offsets)
		menu._cloud_requested_page = int(cloud_rollback.page)
	cloud_requested_order = ""; cloud_rollback = {}

func action(id: int) -> bool:
	if not modal.is_empty():
		if modal == "move": mover.action(id); return true
		if modal == "copy": copier.action(id); return true
		if modal == "rename": rename.action(id); return true
		if id == CANCEL:
			# Between two items a batch can be stopped; the one already sent cannot be called back.
			if modal == "delete" and batch_running and not stopping and delete_index + 1 < deletions.size(): stopping = true
			else: modal = ""
			menu.refresh_file_selection()
		elif modal == "sort" and id == FOLLOW_DEFAULT: follow_default()
		elif modal == "sort" and id == FOLDERS_FIRST: choose_order(order(), not folders_first())
		elif modal == "sort" and id >= ORDER_BASE and id < ORDER_BASE + Order.ORDERS.size(): choose_order(Order.ORDERS[id - ORDER_BASE])
		elif modal == "delete" and id in [CONFIRM, TRASH] and not several(): _begin(id == TRASH)
		elif id == CHECK_STATUS and uncertain and pending == 0: dispatch(true)
		return true
	if id in [Move.OPEN, Move.DELETED]:
		mover.choose(id == Move.DELETED)
		return true
	if selection_target(id):
		var index: int = menu._row_index(id - SELECT_BASE)
		if list_management() and index < menu.rows.size(): toggle(menu.rows[index])
		return true
	if id == SORT and sortable() and not editing and pending == 0:
		modal = "sort"; menu.refresh_file_selection(); return true
	if id == EDIT_MODE and entry_state() == "grant":
		if grantable(): menu._grant_local_access()
		return true
	if id == EDIT_MODE:
		if (entry_state() == "available" or (enabled and editing and folder())) and pending == 0 and not uncertain and not (menu.section == menu.Section.CLOUD and menu._cloud_busy):
			if not enabled: open_settings()
			elif not list_management(): editing = not editing; selection.clear(); menu.refresh_file_selection()
		return true
	if id == DELETE_FILE:
		if can_delete_selection():
			deletions = selected_rows(); delete_index = 0; prepare_index = 0
			deleted_count = 0; batch_running = false; failed = false; plan_ready = false; modal = "delete"
			discarding = false; stopping = false; problem = ""
			prepare_folder()
			menu.refresh_file_selection()
		return true
	if id == SELECT_ALL:
		_select_all(); return true
	if id == Copy.OPEN:
		copier.open()
		return true
	if id == SUBTITLES:
		# Whole-film subtitles for the ticked films, without playing them.
		var films := []
		for row: Dictionary in selected_rows():
			if subtitle_film(row): films.append({"uri": str(row.uri), "title": str(row.get("title", ""))})
		if not films.is_empty(): selection.clear(); menu.setting_changed.emit("subtitle_task_files", films)
		return true
	if id == Rename.OPEN:
		var row := selected_row()
		if rename.can_rename(row): rename.open(row)
		return true
	if id == CHECK_STATUS and (uncertain or batch_running):
		modal = "delete"; menu.refresh_file_selection(); return true
	return false

func prepare_folder() -> void:
	while prepare_index < deletions.size():
		if deletions[prepare_index].get("folder", false):
			if not menu.PlatformMethods.supports(menu.platform, "media_file_delete_prepare"):
				failed = true; menu.status = "File deletion unavailable for this source"; return
			target = deletions[prepare_index]
			preparing = true
			pending = int(menu.platform.media_file_delete_prepare(JSON.stringify(target)))
			if pending <= 0: pending = 0; preparing = false; failed = true
			return
		prepare_index += 1
	preparing = false; plan_ready = true
	if delete_index < deletions.size(): target = deletions[delete_index]

## More than one file goes: the button then has to be held.
func several() -> bool:
	var files := 0
	for item in deletions.slice(delete_index):
		if not item.get("folder", false): files += 1
		elif item.get("counts_known", true): files += int(item.get("files", 0))
		else: return true
	return files > 1 or deletions.size() - delete_index > 1

func _begin(discard: bool) -> void:
	if modal != "delete" or not idle() or not plan_ready or delete_index >= deletions.size(): return
	if discard:
		# What cannot be put aside stays ticked for a decision of its own.
		var movable: Array[Dictionary] = []
		movable.assign(deletions.slice(delete_index).filter(trashable))
		if movable.is_empty(): return
		deletions = movable; delete_index = 0
	if discard != _counting_discards: deleted_count = 0
	_counting_discards = discard
	discarding = discard; batch_running = true; stopping = false; problem = ""; failed = false
	target = deletions[delete_index]
	batch_done = 0; batch_total = deletions.size() - delete_index
	dispatch(false)

func _next() -> void:
	delete_index += 1; deleted_count += 1; batch_done += 1; checking = false
	if batch_running and enabled and not stopping and delete_index < deletions.size():
		target = deletions[delete_index]; dispatch(false); return
	var words: String = "Moved to Deleted files" if discarding else "File deleted"
	if deleted_count > 1: words = menu.I18n.t("%d items moved to Deleted files" if discarding else "%d items deleted") % deleted_count
	if stopping and delete_index < deletions.size(): words = menu.I18n.t("Stopped") + " · " + menu.I18n.t(words)
	menu.status = words
	batch_running = false; discarding = false; stopping = false; target = {}; deletions.clear(); delete_index = 0
	if modal == "delete": modal = ""
	# Refresh cloud pages after the entire batch; do not disturb snapshots mid-batch.
	if menu.section == menu.Section.CLOUD and enabled:
		menu.refresh_cloud_mutation()

## One bad file must not stand in front of all the others: it stays in the folder and ticked, and the
## next press goes on with the rest. A lone one can be tried again unless its outcome is unknown.
func _stopped(message: String, again: bool = true) -> void:
	failed = true; batch_running = false; discarding = false; stopping = false
	menu.status = message
	if again and deletions.size() - delete_index <= 1: return
	problem = str(target.get("title", ""))
	if delete_index < deletions.size(): deletions.remove_at(delete_index)
	if delete_index < deletions.size(): target = deletions[delete_index]
	else:
		target = {}; deletions.clear(); delete_index = 0
		if modal == "delete": modal = ""

## library_move.gd has the answer for a file of this batch; its row is gone from the list already.
func discarded(result: Dictionary) -> void:
	if result.get("state") == "ready": _next()
	else: _stopped(str(result.get("error", Move.FAILED)), result.get("error") != Move.UNKNOWN)
	# Sending the next one has drawn the dialog already.
	if menu.visible and mover.pending == 0: menu.refresh_file_selection()

func dispatch(inspect: bool) -> void:
	if target.is_empty() or pending > 0 or (not inspect and not enabled): return
	checking = inspect
	if discarding and not inspect:
		menu.file_delete_preparing.emit(str(target.uri))
		if not mover.start(target, "trash"): _stopped(Move.FAILED)
		menu.refresh_file_selection()
		return
	var method := "media_file_delete_status" if inspect else "media_file_delete"
	if not menu.PlatformMethods.supports(menu.platform, method): return
	# Close readers only for the item about to be written, after final confirmation.
	if not inspect: menu.file_delete_preparing.emit(str(target.uri))
	pending = int(menu.platform.call(method, JSON.stringify(target)))
	if pending <= 0:
		pending = 0; failed = true; batch_running = false; menu.status = "File deletion failed"
	menu.refresh_file_selection()

func receive(id: int, payload: String) -> bool:
	if mover.receive(id, payload): return true
	if copier.receive(id, payload) or rename.receive(id, payload): return true
	if pending <= 0 or id != pending: return false
	pending = 0
	var result: Variant = JSON.parse_string(payload)
	if not result is Dictionary or str(result.get("uri", "")) != str(target.get("uri", "")):
		uncertain = not preparing; failed = true; batch_running = false; stopping = false; preparing = false
		menu.status = "Delete result needs checking"
	elif preparing:
		preparing = false
		if result.get("state") == "ready" and result.get("preview", false):
			for key in ["plan", "files", "folders", "recycled"]: target[key] = result.get(key, 0)
			target["bytes"] = result.get("bytes", -1)
			target["counts_known"] = result.get("counts_known", true)
			prepare_index += 1; prepare_folder()
		else:
			failed = true; menu.status = str(result.get("error", "File deletion failed"))
	elif result.get("state") == "ready" and (result.get("deleted", false) or (checking and not result.get("exists", true))):
		var uri := str(target.uri)
		uncertain = false; failed = false; selection.erase(row_key(target))
		menu.remove_file_rows(target)
		menu.file_deleted.emit(uri)
		_next()
		if pending > 0: return true
	elif checking and result.get("state") == "ready" and result.get("changed", false):
		uncertain = false; failed = true; batch_running = false; modal = ""; selection.clear(); target = {}; deletions.clear()
		menu.status = "Cloud file changed. Refresh the folder"
	elif checking and result.get("state") == "ready":
		uncertain = false; failed = true; batch_running = false; menu.status = "File still exists"
		if target.get("folder", false):
			plan_ready = false; prepare_index = delete_index; prepare_folder()
	elif checking or result.get("state") == "uncertain":
		uncertain = true; failed = true; batch_running = false; stopping = false
		menu.status = str(result.get("error", "Delete result needs checking"))
	else: _stopped(str(result.get("error", "File deletion failed")))
	checking = false
	if menu.visible: menu.refresh_file_selection()
	return true

func draw_header() -> void:
	if not sortable(): return
	if mover.available() and mover.folder().get_file() != Move.BIN and menu._experience_browse_mode() and not menu.film_picker_mode and not menu.directory_music.selecting:
		menu._button(Move.DELETED, "", menu._action_position(0.14), Vector2(0.09, 0.065), idle(), "history")
		menu._tips[Move.DELETED] = menu.I18n.t("Deleted files")
	menu._button(SORT, "", menu._action_position(0.25), Vector2(0.09, 0.065), sort_enabled(), "sort")
	menu._tips[SORT] = menu.I18n.t("Sort")
	draw_entry(menu._action_position(0.36))

func sort_enabled() -> bool:
	return not editing and pending == 0 and not menu._cloud_busy

func edit_enabled(available: bool) -> bool:
	return available and pending == 0 and not uncertain and not (menu.section == menu.Section.CLOUD and menu._cloud_busy)

func grantable() -> bool:
	return pending == 0 and not uncertain and not menu._local_grant_pending

func entry_enabled(state: String) -> bool:
	return grantable() if state == "grant" else edit_enabled(state == "available")

func draw_entry(position: Vector2) -> void:
	if menu.directory_music.selecting: return
	var state := entry_state()
	if state == "grant":
		menu._button(EDIT_MODE, "", position, Vector2(0.09, 0.065), entry_enabled(state), "unlock")
		menu._buttons.back().hover_disabled = true
		menu._tips[EDIT_MODE] = menu.I18n.t("Choose this drive again to delete and rename files on it")
		return
	if enabled and editing and folder(): state = "available"
	if state.is_empty() or list_management(): return
	var available := state == "available"
	menu._button(EDIT_MODE, "", position, Vector2(0.09, 0.065), edit_enabled(available), "check" if editing else "select", editing)
	var button: Dictionary = menu._buttons.back()
	button.hover_disabled = true
	if not enabled or not available:
		button.fixed_ink = true
		# This button opens Settings; the badge describes locked editing, not a dead hit target.
		for child in button.node.get_children():
			if child is MeshInstance3D and child.material_override is BaseMaterial3D: child.material_override.albedo_color = menu.MUTED
		var badge: MeshInstance3D = menu._quad(Vector2(0.027, 0.027), Vector3(0.027, -0.018, 0.007), menu.TILE, 15)
		button.node.add_child(badge)
		var lock: MeshInstance3D = menu._icon("lock", Vector3(0, 0, 0.002), 0.023, menu.MUTED, badge)
		lock.material_override.render_priority = 16
		if available:
			menu._tips[EDIT_MODE] = menu.I18n.t("File management is off") + "\n" + menu.I18n.t("Settings") + " → " + menu.I18n.t("General") + " → " + menu.I18n.t(menu.SETTING_PAGES.files[1]) + " → " + menu.I18n.t("Allow file management")
		else:
			menu._tips[EDIT_MODE] = menu.I18n.t("Read-only" if state == "read_only" else "File management unavailable for this folder")
	else:
		menu._tips[EDIT_MODE] = menu.I18n.t("Done" if editing else "Edit files")

func draw_footer() -> void:
	var rows := selected_rows(false)
	var compact: bool = menu.compact
	if not compact and copier.phase == "copy": return
	if compact and copier.phase == "copy":
		menu._button(Copy.OPEN, menu.I18n.t("Copying file"), Vector2(0.27, -0.285), Vector2(0.46, 0.065))
		return
	if compact and background():
		if batch_running:
			menu._button(CHECK_STATUS, menu.I18n.t(pending_text()), Vector2(0.32, -0.285), Vector2(0.36, 0.065), true, "trash")
			return
		var status_label: Label3D = menu._label(menu.I18n.t(pending_text()), Vector3(-0.49, -0.285, 0.004), 16)
		status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		if uncertain: menu._button(CHECK_STATUS, menu.I18n.t("Check status"), Vector2(0.32, -0.285), Vector2(0.36, 0.065), pending == 0, "refresh")
		return
	if rows.is_empty(): return
	var y := -0.285 if compact else -0.515
	var left := -0.49 if compact else -0.43
	var whole := whole_folder()
	if not whole.is_empty():
		var all := _all_selected(whole)
		var name: String = menu.I18n.t(_select_all_name(all))
		var place: Rect2 = menu._select_all_place()
		menu._button(SELECT_ALL, "" if compact else name, place.get_center(), place.size, idle(), ("check" if all else "checkbox") if compact else "", compact and all)
		if compact: menu._tips[SELECT_ALL] = name
		left = place.end.x + 0.02
	var label: Label3D = menu._label(menu.I18n.t("%d items selected") % rows.size(), Vector3(left, y, 0.004), 16 if compact else 18)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	menu._fit_label(label, (-0.33 if compact else -0.175) - left)
	var row: Dictionary = rows[0] if rows.size() == 1 else {}
	if not compact and rows.all(subtitle_film) and menu.PlatformMethods.supports(menu.platform, "subtitle_tasks_request"):
		menu._button(SUBTITLES, "", Vector2(-0.12, y), Vector2(0.09, 0.065), idle(), "subtitle")
		menu._tips[SUBTITLES] = menu.I18n.t("Generate subtitles")
	var movable: bool = mover.available() and _offered(rows, Move.supported)
	if movable:
		var restore: bool = mover.folder().get_file() == Move.BIN
		menu._button(Move.OPEN, menu.I18n.t("Restore files" if restore else "Move to"), Vector2(-0.245 if compact else 0.045, y), Vector2(0.155, 0.065), idle())
		_name_misfits(rows, Move.supported, "Cannot be moved: %s")
	if _offered(rows, copier.supported):
		var x := (-0.075 if compact else 0.215) if movable else (-0.175 if compact else 0.106)
		menu._button(Copy.OPEN, menu.I18n.t("Copy to"), Vector2(x, y), Vector2(0.155 if movable else 0.23, 0.065), idle())
		_name_misfits(rows, copier.supported, "Cannot be copied: %s")
	if rename.supported(row) and rows.size() == 1:
		menu._button(Rename.OPEN, menu.I18n.t("Rename"), Vector2(0.125 if compact else 0.415, y), Vector2(0.21, 0.065), rename.can_rename(row), "edit")
	if rows.all(delete_supported):
		menu._button(DELETE_FILE, menu.I18n.t("Delete"), Vector2(0.37 if compact else 0.68, y), Vector2(0.24 if compact else 0.28, 0.065), idle(), "trash")

## Among the files of a whole folder one may not go along, a disc image say. Its button stays then,
## greyed, and names it; with folders ticked the button is not there at all, as before.
func _offered(rows: Array, fits: Callable) -> bool:
	return rows.all(fits) or (rows.any(fits) and not rows.any(func(row): return row.get("folder", false) or row.get("container", false)))

func _name_misfits(rows: Array, fits: Callable, reason: String) -> void:
	var names := []
	for row in rows:
		if not fits.call(row): names.append(str(row.get("title", "")))
	if names.is_empty(): return
	var button: Dictionary = menu._buttons.back()
	menu._set_button_enabled(button, false)
	button["hover_disabled"] = true
	menu._tips[button.target] = menu.I18n.t(reason) % (" · ".join(names.slice(0, 3)) + (" …" if names.size() > 3 else ""))

## The system's name for a file on a drive says nothing to a person; the path in it does.
func _shown_location(uri: String) -> String:
	return MediaUri.decode_path(uri.get_slice("/document/", 1)).get_slice(":", 1) if uri.begins_with("content://") else uri

func subtitle_film(row: Dictionary) -> bool:
	var uri := row_uri(row)
	return row.get("kind", "") == "video" and not row.get("folder", false) and not row.get("container", false) 		and uri.get_slice("://", 0) in ["file", "smb", "cloud", "medialib", "dlna"] and not uri.get_slice("?", 0).to_lower().ends_with(".iso")

func pending_text() -> String:
	if uncertain: return "Check status"
	if rename.request_id > 0: return "Checking…" if rename.phase == "input" else "Renaming…"
	if stopping: return "Stopping…"
	return "Reading folder contents…" if preparing else "Checking…" if checking else "Moving…" if discarding else "Deleting…"

func _draw_sort() -> void:
	var cloud: bool = menu.section == menu.Section.CLOUD and not menu.archives.browsing
	var ready: bool = not cloud or (not menu._cloud_busy and (menu.cloud_pagination.supported() or menu.PlatformMethods.supports(menu.platform, "media_cloud_sorted_page") or menu.PlatformMethods.supports(menu.platform, "media_cloud_directory_page")))
	var pairs: Array[int] = []
	for field in ["name_asc", "modified_desc", "created_desc", "size_desc"]:
		if supports_order(field): pairs.append(Order.ORDERS.find(field))
	var source := supports_order("source")
	var selected_order := order()
	var inherit: bool = not orders.get("directories", {}).has(scope())
	var y := 0.065 * (pairs.size() + 2)
	menu._set_backdrop(Vector2(1.12, y * 2 + 0.17), Vector2(0.13, 0))
	menu._label(menu.I18n.t("Sort"), Vector3(0.13, y, 0.004), 25)
	y -= 0.13
	menu._button(FOLLOW_DEFAULT, menu.I18n.t("Follow default"), Vector2(-0.12 if source else 0.13, y), Vector2(0.46 if source else 0.96, 0.095), ready, "check" if inherit else "", inherit)
	if source:
		menu._button(ORDER_BASE + Order.ORDERS.find("source"), menu.I18n.t("Source order"), Vector2(0.38, y), Vector2(0.46, 0.095), ready, "", selected_order == "source")
	for first in pairs:
		y -= 0.13
		var field: String = Order.ORDERS[first].get_slice("_", 0)
		var available: bool = field in ["name", "created"] or menu.rows.any(func(row): return (field == "modified" or row.has("uri")) and int(row.get(field, -1)) >= 0)
		for column in 2:
			var i := first + column
			if supports_order(Order.ORDERS[i]):
				menu._button(ORDER_BASE + i, menu.I18n.t(Order.LABELS[i]), Vector2(-0.12 + column * 0.50, y), Vector2(0.46, 0.095), ready and available, "", selected_order == Order.ORDERS[i])
	y -= 0.13
	var grouping := grouping_supported() and not (cloud and _provider_grouping(selected_order))
	var checked := grouping and folders_first()
	menu._button(FOLDERS_FIRST, menu.I18n.t("Folders first"), Vector2(-0.055, y), Vector2(0.59, 0.09), grouping and ready, "check" if checked else "checkbox", checked)
	if not grouping:
		menu._buttons.back()["hover_disabled"] = true
		menu._tips[FOLDERS_FIRST] = menu.I18n.t("Folder grouping is controlled by this source")
	menu._button(CANCEL, menu.I18n.t("Close"), Vector2(0.44, y), Vector2(0.34, 0.09))

func draw_modal() -> void:
	if modal == "move": mover.draw(); return
	if modal == "copy": copier.draw(); return
	if modal == "rename": rename.draw(); return
	if modal == "sort": _draw_sort(); return
	_draw_delete()

func _draw_delete() -> void:
	var items: Array = deletions.slice(delete_index) if not deletions.is_empty() else [target]
	var remaining := items.size()
	var many := remaining > 1
	var running := batch_running or pending > 0
	var names := []
	for item in items.slice(0, 12): names.append(str(item.get("title", "")))
	# Drawn again for every file of a batch: then only the one under way is looked at.
	var counting := batch_running and batch_total > 1
	if counting: items = [target]
	else: _movable = items.filter(trashable).size()
	var movable := _movable
	# Putting aside comes first and is the wide button; both stand clear of the footer that opened this.
	var aside := movable > 0
	menu._set_backdrop(Vector2(1.12, 1.07 if aside else 0.94), Vector2(0.13, -0.065 if aside else 0.0))
	var folders := 0; var files := 0; var bytes := 0; var recycled := 0; var current_affected := false
	var current := str(menu.current_file_provider.call()) if menu.current_file_provider.is_valid() else ""
	for item in items:
		var is_folder: bool = item.get("folder", false)
		var size := int(item.get("bytes" if is_folder else "size", -1)) if not is_folder or item.get("counts_known", true) else -1
		bytes = -1 if bytes < 0 or size < 0 else bytes + size
		folders += int(item.get("folders", 0)) + (1 if many else 0) if is_folder else 0
		files += int(item.get("files", 0)) if is_folder else 1
		recycled += int(item.get("recycled", 0))
		var uri := str(item.get("uri", ""))
		current_affected = current_affected or (not current.is_empty() and (current == uri or (is_folder and MediaUri.inside(current, uri))))
	var has_folders := items.any(func(item): return item.get("folder", false))
	var counted := plan_ready and items.all(func(item): return item.get("counts_known", true))
	var amount: String = menu.I18n.t("%d files · %d folders") % [files, folders] if has_folders else menu.I18n.t("%d files") % files
	if bytes > 0: amount += " · " + menu.Presentation.size(bytes)
	var heading: String = menu.I18n.t("Delete %d items?") % remaining if many else menu.I18n.t("Delete folder" if target.get("folder", false) else "Delete file")
	# Once it runs there is nothing left to ask.
	if counting: heading = _progress()
	menu._label(heading, Vector3(0.13, 0.34, 0.004), 25)
	# How much goes, until it starts going; then which file it is at.
	var subject := amount if many and counted and not running and not uncertain else str(target.get("title", ""))
	var title: Label3D = menu._label(menu._fit_title(subject, "", 0.96, 22), Vector3(0.13, 0.21, 0.004), 22)
	title.modulate = menu.ACCENT
	menu._label(menu._fit_title(" · ".join(names) if many else _shown_location(str(target.get("uri", ""))), "", 0.96, 16), Vector3(0.13, 0.11, 0.004), 16).modulate = menu.MUTED
	var recycle: bool = target.get("delete_effect", "") == "recycle"
	var effect := "Moves the folder and all contents to the cloud recycle bin" if has_folders else "Moves the original file to the cloud recycle bin"
	if not recycle: effect = "Permanently deletes the folder and all contents" if has_folders else "Permanently deletes the original file"
	if many: effect = "Moves selected items to the cloud recycle bin" if recycle else "Permanently deletes selected items"
	if aside: effect = "Anything in Deleted files can be restored but still takes up space"
	menu._label(menu.I18n.t(effect), Vector3(0.13, -0.01, 0.004), 18)
	var line := _DialogLines.new(menu, -0.075)
	if current_affected: line.add(menu.I18n.t("Playback will stop before deletion"), 17, menu.ACCENT)
	if has_folders and counted and not many: line.add(amount, 17)
	if recycled and not failed and not running and not uncertain:
		line.add(menu.I18n.t("Includes %d files in Deleted files") % recycled, 17, menu.ACCENT)
	if aside and movable < remaining and not running:
		line.add(menu.I18n.t("%d items cannot be moved there and stay selected") % (remaining - movable), 17)
	if (running and not counting) or uncertain: line.add(_progress(), 16)
	elif failed: line.add((problem + " · " if not problem.is_empty() else "") + menu.I18n.t(menu.status), 16)
	var held := several() and not uncertain
	if held and not running and plan_ready: line.add(menu.I18n.t("Hold for 2 seconds to confirm"), 16, menu.ACCENT)
	var ready := pending == 0 and not batch_running and enabled and plan_ready
	var low := -0.515 if aside else -0.38
	var left := "Cancel"
	if running: left = "Stop" if batch_running and not stopping and delete_index + 1 < deletions.size() else "Hide"
	var size := Vector2(0.36 if aside else 0.40, 0.08)
	menu._button(CANCEL, menu.I18n.t(left), Vector2(-0.095 if aside else -0.12, low), size)
	if uncertain:
		menu._button(CHECK_STATUS, menu.I18n.t("Check status"), Vector2(0.355 if aside else 0.38, low), size, pending == 0, "refresh")
		return
	# Confirmation is separate from either footer opener and requires a fresh press.
	menu._button(CONFIRM, menu.I18n.t("Delete permanently" if aside else "Delete"), Vector2(0.355 if aside else 0.38, low), size, ready, "trash")
	if held: menu._hold_button(_begin.bind(false))
	if aside:
		menu._button(TRASH, menu.I18n.t("Move to Deleted files"), Vector2(0.13, -0.405), Vector2(0.81, 0.085), ready, "history", true)
		if held: menu._hold_button(_begin.bind(true))

func _progress() -> String:
	if stopping: return menu.I18n.t("Stopping…")
	if batch_running and batch_total > 1:
		return menu.I18n.t("Moving %d of %d" if discarding else "Deleting %d of %d") % [mini(batch_done + 1, batch_total), batch_total]
	return menu.I18n.t(pending_text() if pending > 0 or batch_running else menu.status)

## Lines of a dialog that are only there sometimes, one under the other.
class _DialogLines:
	var menu: Node3D
	var y: float
	func _init(owner: Node3D, top: float) -> void: menu = owner; y = top
	func add(text: String, size: int, color: Variant = null) -> void:
		var label: Label3D = menu._label(text, Vector3(0.13, y, 0.004), size)
		menu._fit_label(label, 1.02)
		if color != null: label.modulate = color
		y -= 0.062
