extends RefCounted
## The media library inside Local files. Its entry sits after the experience content; it opens a
## flat list of everything in the chosen folders ([constant ALL], listed by native code like a
## folder, so filters, sorting, selection, delete, rename and opening are Local files' own). Two
## pages of its own: the chosen folders ([constant SETTINGS]) and a folder picker ([constant PICK])
## whose rows are ticked on their right and added with the button at the bottom.
## Local files itself, its volumes and the USB flow are untouched (user, 2026-12-04).
## The entry opens the view used last: this flat list or the media-server view; each has a button
## at the left of its tools to switch to the other (user, 2026-12-04).
const I18n := preload("res://scripts/i18n.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const ALL := "library://all"
const SETTINGS := "library://settings"
const PICK := "library://pick"
const SERVER := "local"
const SETTINGS_BUTTON := 5600
const SERVER_MODE := 5601
const PICK_CANCEL := 5602
const PICK_ADD := 5603
const TICK := 5610 # + row index on the page

var menu: Node
var pending := {} # request id -> action
var status := {} # the last folders page answer
var scanning := {}
var _update_label: Label3D
var _update_result := ""
var _result_until := 0
var _paused := false
var covers := {} # the background covers: state, done, total, generated
var _cover_label: Label3D
var state := {} # what the last flat listing said about the library
var picker_folders: Array = []
var picker_loaded := ""
var ticked := {} # folder path -> name, while picking
var confirm := ""
var _ticks := {} # TICK target -> row
var mode_path := "user://settings/local_library.cfg"
## Said once the list without a file that was gone has arrived.
var notice := ""
## The folders page was opened from the media-server view, so Back returns there.
var return_to_server := false

func _init(owner: Node) -> void: menu = owner

func _path() -> String: return menu._local_path() if menu.section == menu.Section.LOCAL else ""
## The flat list of everything.
func listing() -> bool: return _path() == ALL
## Both presentations of the same index, including their compact playback menus.
func update_view() -> bool:
	return not menu.archives.browsing and (listing() or (menu.section == menu.Section.MEDIA_SERVER and menu.server_browser.local.active()))

func showing_update() -> bool:
	return not scanning.is_empty() or not _update_result.is_empty()

## The folders page or the picker: list rows of their own instead of files.
func page() -> bool: return _path() == SETTINGS or _path().begins_with(PICK)
func picking() -> bool: return _path().begins_with(PICK)
func inside() -> bool: return _path().begins_with("library://")

## The Local files root row, after the experience content.
func entry_row() -> Dictionary:
	return {"title": I18n.t("Local media library"), "detail": "", "icon": "library", "folder": true, "local_library_open": true,
		"hover_tip": "Scan chosen local folders for all your media"}

## The view used last, "files" or "server"; the media-server view needs native support.
func saved_mode() -> String:
	var config := ConfigFile.new()
	var mode := str(config.get_value("view", "mode", "files")) if config.load(mode_path) == OK else "files"
	return "server" if mode == "server" and Methods.supports(menu.platform, "media_server_request") else "files"

func save_mode(mode: String) -> void:
	var config := ConfigFile.new()
	config.load(mode_path)
	config.set_value("view", "mode", mode)
	DirAccess.make_dir_recursive_absolute(mode_path.get_base_dir())
	config.save(mode_path)

## From the entry in Local files: the view used last.
func enter() -> void:
	if saved_mode() == "server": open_server()
	else: open()

## The media-server view stands for the library itself: Local files steps back to where the
## library's entry is, so going there from the side list shows that list and not the other view.
func open_server() -> void:
	save_mode("server"); return_to_server = false
	leave_library()
	menu._activate(menu.NAV_BASE + menu.Section.MEDIA_SERVER)
	menu.server_browser.local.open(); menu.refresh()

## Takes the library's own pages off Local files' path.
func leave_library() -> void:
	var stack: Array = menu._local_stack
	if stack.is_empty() or not str(stack.back().id).begins_with("library://"): return
	while not stack.is_empty() and str(stack.back().id).begins_with("library://"): stack.pop_back()
	menu._local_entries = []; menu.scroll = 0.0

func open() -> void:
	return_to_server = false
	menu._local_stack.clear(); menu._local_entries = []; menu.scroll = 0.0
	menu._local_stack.append({"id": ALL, "title": I18n.t("Local media library"), "container": true})
	menu._load_section(); menu.refresh()

func _push(id: String, title: String) -> void:
	menu._local_stack.append({"id": id, "title": title, "container": true}); menu._local_entries = []; menu.scroll = 0.0
	confirm = ""
	menu._load_section(); menu.refresh()

func open_settings(from_server := false) -> void:
	open(); return_to_server = from_server; _push(SETTINGS, I18n.t("Library folders"))

## Back from the folders page goes to the view it was opened from.
func back() -> bool:
	if _path() != SETTINGS or not return_to_server: return false
	confirm = ""; open_server(); return true

func _pop_to(id: String) -> void:
	while not menu._local_stack.is_empty() and str(menu._local_stack.back().id) != id: menu._local_stack.pop_back()
	menu._local_entries = []; menu.scroll = 0.0; confirm = ""
	menu._load_section(); menu.refresh()

## Instead of a folder read, for the two pages.
func load() -> void:
	if _path() == SETTINGS: request("local_status")
	elif picking():
		var folder := _path().trim_prefix(PICK)
		if picker_loaded != folder: picker_folders = []
		request("local_folders", {"path": folder})

func request(action_name: String, extra: Dictionary = {}) -> int:
	var platform: Object = menu.platform
	if not Methods.supports(platform, "media_server_request"): menu.status = "Headset only"; return -1
	var id: int = platform.media_server_request(JSON.stringify({"action": action_name, "server_id": SERVER}.merged(extra, true)))
	if id > 0: pending[id] = action_name
	return id

func start_update() -> void:
	if not scanning.is_empty(): return
	if request("local_scan") > 0:
		scanning = {"starting": true}
		_update_result = ""
	else:
		_result("Library update failed")
	if menu.visible and (update_view() or _path() == SETTINGS): menu.refresh()

func receive(id: int, payload: String) -> bool:
	if not pending.has(id): return false
	var action_name: String = pending[id]; pending.erase(id)
	var data: Variant = JSON.parse_string(payload)
	if action_name == "local_scan":
		# The reply is a snapshot. Progress events can already be ahead of it.
		if not data is Dictionary or data.get("state") != "ready":
			scanning = {}
			var error := str(data.get("error", "Library update failed")) if data is Dictionary else "Library update failed"
			if menu.visible and update_view() and error in ["Choose a folder", "Media access needed"]:
				if listing(): open_settings()
				else: menu.server_browser.local.open_settings()
			elif update_view() or _path() == SETTINGS:
				_result(error)
				if menu.visible: menu.refresh()
		elif scanning.has("starting") and data.get("scan") is Dictionary:
			scanning = data.scan
			_update_progress()
		return true
	if not data is Dictionary: return true
	if data.get("state") != "ready":
		menu.status = str(data.get("error", "Unavailable"))
		if menu.visible: menu.refresh()
		return true
	match action_name:
		"local_forget":
			if menu.server_browser.local.active(): menu.server_browser.local.forgotten(str(data.get("uri", "")))
			elif listing(): menu._load_section()
		"local_folders":
			var folder := str(data.get("path", ""))
			if picking() and folder == _path().trim_prefix(PICK):
				picker_folders = data.get("folders", []); picker_loaded = folder
				menu.status = "" if data.get("all_files", true) else "Media access needed"
		"local_locations":
			# Added or removed folders take effect at once: the update starts by itself.
			_take(data)
			if scanning.is_empty() and not status.get("chosen", []).is_empty(): start_update(); return true
		_:
			_take(data)
			if action_name == "local_status" and scanning.is_empty() and data.get("scan") is Dictionary: scanning = data.scan
			if _path() == SETTINGS: menu.status = progress_text()
	if menu.visible: menu.refresh()
	return true

func _take(data: Dictionary) -> void:
	if data.has("chosen"): status = data
	if data.get("covers") is Dictionary: covers = data.covers

## What native code said about the library along with the flat list.
func listed(result: Dictionary) -> void:
	state = result.get("library", {}) if result.get("library") is Dictionary else {}
	if scanning.is_empty() and state.get("scan") is Dictionary: scanning = state.scan
	menu.status = listing_status() if notice.is_empty() else notice
	notice = ""

## A file pressed in either view that is no longer where it was: says so and takes it off the
## library, instead of opening the player on nothing.
func gone(uri: String) -> bool:
	if not uri.begins_with("file://") or not Methods.supports(menu.platform, "media_local_library_gone") \
		or not menu.platform.media_local_library_gone(uri): return false
	menu.status = "The file is no longer where it was"
	if listing(): notice = menu.status
	request("local_forget", {"uri": uri})
	menu.refresh()
	return true

func listing_status() -> String:
	if not scanning.is_empty(): return ""
	if not menu._local_all_files: return "Media access needed"
	if int(state.get("locations", 0)) == 0: return "Choose a folder"
	if menu._local_entries.is_empty() and int(state.get("built", 0)) > 0: return "No media found"
	return ""

func progress_text() -> String:
	if scanning.is_empty(): return ""
	if menu.server_browser.local.paused(): return I18n.t("Paused while playing")
	if str(scanning.get("phase", "")) == "organize" and int(scanning.get("total", 0)) > 0:
		return I18n.t("Organizing… %d/%d") % [int(scanning.get("organized", 0)), int(scanning.get("total", 0))]
	return I18n.t("Updating… %d found") % int(scanning.get("found", 0))

## The path row in Files and the gap above the server tabs leave room next to Refresh.
func draw_update(centre: Vector2, size: Vector2) -> void:
	menu._button(menu.REFRESH, "", centre, size, scanning.is_empty() and Methods.supports(menu.platform, "media_server_request"), "refresh")
	menu._tips[menu.REFRESH] = I18n.t("Update library")
	if not showing_update(): return
	var at := Vector3(centre.x, menu._header_y() if listing() else centre.y - 0.065, 0.004)
	if menu.compact: at = Vector3(0, 0.278, 0.004)
	_update_label = menu._label(progress_text() if not scanning.is_empty() else _update_result, at, menu.TEXT_BODY)
	_update_label.modulate = menu.ACCENT
	_paused = menu.server_browser.local.paused()

func _result(message: String) -> void:
	if update_view():
		_update_result = I18n.t(message)
		_result_until = Time.get_ticks_msec() + 4000
	elif _path() == SETTINGS: menu.status = message

func _finished_text(data: Dictionary) -> String:
	match data.get("outcome"):
		"done":
			var skipped := int(data.get("unavailable", 0))
			if skipped == 1: return I18n.t("Folder unavailable")
			if skipped > 1: return I18n.t("%d folders unavailable") % skipped
			var result := I18n.t("Library updated")
			if data.has("files"):
				var count := int(data.files)
				result += " · " + (I18n.t("1 file") if count == 1 else I18n.t("%d files") % count)
			return result
		"cancelled": return I18n.t("Stopped")
	return I18n.t("Library update failed")

func tick() -> void:
	if not _update_result.is_empty() and Time.get_ticks_msec() >= _result_until:
		_update_result = ""
		if menu.compact: menu.refresh()
		else: _update_progress()
	elif not scanning.is_empty() and _paused != menu.server_browser.local.paused():
		_update_progress()

func _update_progress() -> void:
	_paused = menu.server_browser.local.paused()
	if not menu.visible: return
	if _path() == SETTINGS:
		menu.status = progress_text()
		menu.refresh()
	elif is_instance_valid(_update_label):
		var text := progress_text() if not scanning.is_empty() else _update_result
		if _update_label.text != text:
			_update_label.text = text
			menu._repainted([_update_label])

## Progress and completion of an update, and of the background covers, sent unasked by native code.
func event(data: Dictionary) -> void:
	match str(data.get("state", "")):
		"local_covers":
			if data.get("covers") is Dictionary: covers = data.covers
			if not menu.visible: return
			if update_view(): menu.server_browser.local_covers_updated(data.get("added"))
			elif _path() == SETTINGS: _update_cover_row()
			return
		"local_scan":
			var started := scanning.is_empty()
			scanning = data.get("scan", {})
			_update_result = ""
			if started and update_view() and menu.visible: menu.refresh()
			else: _update_progress()
		"local_scan_end":
			var quiet := bool(data.get("quiet", false))
			if quiet and not scanning.is_empty(): return
			if not quiet:
				scanning = {}
				# A small scan can finish before a start, stop or status snapshot arrives.
				for id in pending.keys():
					if pending[id] in ["local_scan", "local_cancel", "local_status"]: pending.erase(id)
			if not update_view() and _path() != SETTINGS: return
			if data.get("outcome") == "done":
				if listing(): menu._load_section()
				elif menu.section == menu.Section.MEDIA_SERVER: menu.server_browser.local.updated(quiet)
			if quiet: return
			if _path() == SETTINGS: self.load()
			_result(_finished_text(data))
			if menu.visible: menu.refresh()

func _location_detail(item: Dictionary) -> String:
	match str(item.get("state", "pending")):
		"ok": return I18n.t("%d files") % int(item.get("files", item.get("videos", 0)))
		"missing": return I18n.t("Folder missing")
		"denied": return I18n.t("Access denied")
		"failed": return I18n.t("Unavailable")
	return I18n.t("Not scanned")

func rows() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if _path() == SETTINGS:
		if not status.is_empty() and not status.get("all_files", true):
			result.append({"title": I18n.t("Media access needed"), "icon": "lock", "library_grant": true})
		for item in status.get("chosen", []):
			var path := str(item.get("path", ""))
			if confirm == path:
				result.append({"title": I18n.t("Remove") + ": " + str(item.get("name", "")), "icon": "trash", "tip": path, "library_remove": path})
				result.append({"title": I18n.t("Cancel"), "icon": "up", "library_confirm_cancel": true})
			else:
				result.append({"title": str(item.get("name", "")), "detail": _location_detail(item), "tip": path, "icon": "folder", "library_confirm": path})
		result.append({"title": I18n.t("Add folder"), "icon": "plus", "library_add": true})
		if not scanning.is_empty():
			result.append({"title": I18n.t("Stop updating"), "detail": progress_text(), "icon": "minus", "library_cancel": true})
		elif not status.get("chosen", []).is_empty():
			result.append({"title": I18n.t("Update library"), "icon": "refresh", "library_scan": true})
		var cover_row := covers_row()
		if not cover_row.is_empty():
			cover_row.cover_status = true
			result.append(cover_row)
		if int(status.get("local", {}).get("built", 0)) > 0:
			if confirm == "clear":
				result.append({"title": I18n.t("Clear library") + "?", "icon": "trash", "library_clear": true})
				result.append({"title": I18n.t("Cancel"), "icon": "up", "library_confirm_cancel": true})
			else:
				result.append({"title": I18n.t("Clear library"), "icon": "trash", "library_confirm": "clear"})
	elif picking():
		for item in picker_folders:
			result.append({"title": str(item.get("name", "")), "icon": "folder", "tip": str(item.get("path", "")), "library_folder": str(item.get("path", ""))})
	return result

## A tick changes the count in place. Only a new action or a row appearing/disappearing
## needs the folders page to rebuild its buttons.
func _update_cover_row() -> void:
	var next := covers_row()
	for row in menu.rows:
		if not row.has("cover_status"): continue
		if row.title != next.get("title"): break
		row.detail = next.detail
		if is_instance_valid(_cover_label):
			_cover_label.text = menu._fit_title(row.detail, "", 1.04, menu.TEXT_AUX)
			menu._repainted([_cover_label])
		return
	menu.refresh()

## The background covers: how many are made, and stopping or continuing them.
func covers_row() -> Dictionary:
	var total := int(covers.get("total", 0))
	if total <= 0: return {}
	var count := I18n.t("Processed %d/%d") % [int(covers.get("done", 0)), total]
	if covers.has("generated"): count += " · " + I18n.t("%d covers generated") % int(covers.generated)
	match str(covers.get("state", "")):
		"done": return {"title": I18n.t("Cover processing complete"), "detail": count, "icon": "check"}
		"stopped": return {"title": I18n.t("Continue making covers"), "detail": I18n.t("Stopped") + " · " + count, "icon": "play", "library_covers": true}
		"paused": return {"title": I18n.t("Stop making covers"), "detail": I18n.t("Paused while playing") + " · " + count, "icon": "pause", "library_covers": false}
	return {"title": I18n.t("Stop making covers"), "detail": count, "icon": "pause", "library_covers": false}

func _chosen() -> Array:
	return status.get("chosen", []).map(func(item): return str(item.path))

## A folder already in the library, or inside one, counts as ticked and cannot be unticked here.
func _covered(path: String) -> bool:
	return _chosen().any(func(chosen): return path == chosen or path.begins_with(chosen + "/"))

func choose(row: Dictionary) -> bool:
	if row.get("local_library_open", false): enter(); return true
	if row.has("library_confirm"): confirm = str(row.library_confirm); menu.refresh(); return true
	if row.has("library_confirm_cancel"): confirm = ""; menu.refresh(); return true
	if row.has("library_remove"):
		confirm = ""
		request("local_locations", {"paths": _chosen().filter(func(path): return path != str(row.library_remove))}); return true
	if row.has("library_add"):
		ticked.clear(); _push(PICK, I18n.t("Add folder")); return true
	if row.has("library_folder"):
		_push(PICK + str(row.library_folder), str(row.title)); return true
	if row.has("library_scan"): start_update(); return true
	if row.has("library_cancel"): request("local_cancel"); return true
	if row.has("library_covers"):
		# Shown at once; native code confirms with the page's next answer.
		covers.state = "waiting" if row.library_covers else "stopped"
		request("local_covers", {"run": bool(row.library_covers)}); menu.refresh(); return true
	if row.has("library_clear"): confirm = ""; request("local_clear"); return true
	if row.has("library_grant"):
		if Methods.supports(menu.platform, "media_local_grant_all_files"): menu.platform.media_local_grant_all_files()
		return true
	return false

## The tick on a picker row's right; the rest of the row opens the folder.
func decorate_row(row: Dictionary, button: Dictionary) -> void:
	if row.has("cover_status"): _cover_label = button.get("row_detail")
	if not picking() or not row.has("library_folder"): return
	var path := str(row.library_folder)
	var covered := _covered(path)
	var on := covered or ticked.has(path)
	var target: int = TICK + int(button.target) - int(menu.ROW_BASE)
	_ticks[target] = row
	menu._round(target, "check" if on else "circle", Vector2.ZERO, 0.07, not covered, false, I18n.t("Already in the library") if covered else I18n.t("Select"))
	var tick: MeshInstance3D = menu._buttons.back().node
	# A folder ticked now is the bright one; one already in the library stays grey.
	if on and not covered:
		menu._buttons.back().foreground = menu.ACCENT
		for child in tick.get_children():
			if child is MeshInstance3D: child.material_override.albedo_color = menu.ACCENT
	tick.reparent(button.node, false); tick.position = Vector3(0.50, 0, 0.012)

## The flat list's own header buttons; the folder tools row packs them, the view switch first.
func draw_header() -> void:
	if not listing(): return
	menu._button(SETTINGS_BUTTON, "", menu._action_position(0.36), Vector2(0.09, 0.065), true, "folder_settings")
	menu._tips[SETTINGS_BUTTON] = I18n.t("Library folders")
	menu._button(SERVER_MODE, "", menu._action_position(0.25), Vector2(0.09, 0.065), Methods.supports(menu.platform, "media_server_request"), "media_library")
	menu._tips[SERVER_MODE] = I18n.t("Media server view")

## The picker's bottom bar, where the file type filters stand elsewhere.
func draw_footer() -> void:
	if not picking(): return
	var count := ticked.size()
	var label: Label3D = menu._label(I18n.t("%d folders selected") % count, Vector3(-0.45, -0.515, 0.004), 18)
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.modulate = menu.MUTED
	menu._button(PICK_CANCEL, I18n.t("Cancel"), Vector2(0.30, -0.515), Vector2(0.24, 0.065))
	menu._button(PICK_ADD, I18n.t("Add"), Vector2(0.63, -0.515), Vector2(0.36, 0.065), count > 0, "", count > 0)

func action(target: int) -> bool:
	if target == SETTINGS_BUTTON and listing(): _push(SETTINGS, I18n.t("Library folders")); return true
	if target == SERVER_MODE and listing(): open_server(); return true
	if target == PICK_CANCEL and picking(): ticked.clear(); _pop_to(SETTINGS); return true
	if target == PICK_ADD and picking():
		var paths := _chosen()
		for path in ticked: if not path in paths: paths.append(path)
		ticked.clear()
		_pop_to(SETTINGS)
		request("local_locations", {"paths": paths}); return true
	if target >= TICK and target < TICK + 1000 and picking():
		var row: Dictionary = _ticks.get(target, {})
		if row.is_empty(): return true
		var path := str(row.library_folder)
		if _covered(path): return true
		if ticked.has(path): ticked.erase(path)
		else: ticked[path] = str(row.title)
		menu.refresh(); return true
	return false

func begin_draw() -> void:
	_ticks.clear()
	_update_label = null
	_cover_label = null
	if not update_view(): _update_result = ""
