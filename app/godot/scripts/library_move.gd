extends RefCounted
## Single-flight, same-volume moves. The two playback commands never enter the delete dispatcher.
signal completed(row: Dictionary, result: Dictionary, operation: String)
const BIN := ".thru3d_deleted"
const FAILED := "Move failed. Check the folder"
const UNKNOWN := "Move result unknown. Check both folders"
const OPEN := 9130
const DELETED := 9131
const UP := 9132
const HERE := 9133
const PREV := 9134
const NEXT := 9135
const BASE := 9136
const PER_PAGE := 5
var menu: Node3D
var pending := 0
var listing := 0
var operation := ""
var target := {}
var batch: Array[Dictionary] = []
var destination := ""
var origin := ""
var root := ""
var server := ""
var directories: Array = []
var page := 0
var message := ""
var progress := 0
var opening_bin := false

func _init(owner: Node3D) -> void: menu = owner

func folder() -> String:
	return str(menu._smb_path) if menu.section == menu.Section.SMB else str(menu._local_path())

func available() -> bool:
	if not menu.file_actions.enabled or not menu.file_actions.folder() or menu.cloud_search.active: return false
	if not menu.PlatformMethods.supports(menu.platform, "media_file_move"): return false
	if menu.section == menu.Section.SMB: return not menu._smb_path.is_empty()
	return menu.section == menu.Section.LOCAL and folder().begins_with("/") and not menu._local_volume().get("removable", false)

static func supported(item: Dictionary) -> bool:
	var uri := str(item.get("uri", ""))
	return not item.get("folder", false) and not item.get("container", false) and not item.get("move_blocked", false) and (uri.begins_with("file:///") or \
		(uri.begins_with("smb://") and not str(item.get("move_scope", "")).is_empty())) and item.get("can_delete", false) \
		and int(item.get("size", -1)) > 0 and int(item.get("modified", -1)) > 0 \
		and str(item.get("title", "")).get_extension().to_lower() not in ["ifo", "bdmv", "iso", "img", "strm"]

func start(row: Dictionary, op: String, dest: String = "", original: String = "") -> bool:
	# A batch checked this when it began, and goes on whatever page is open by now.
	if pending or not (menu.file_actions.idle() or menu.file_actions.discarding) or not supported(row) or not menu.PlatformMethods.supports(menu.platform, "media_file_move"): return false
	var request := {"operation":op, "destination":dest}
	for key in ["uri","title","size","modified","move_scope","move_key"]:
		if row.has(key): request[key] = row[key]
	if not original.is_empty(): request.original_name = original
	pending = maxi(0, int(menu.platform.media_file_move(JSON.stringify(request))))
	if pending == 0: return false
	operation = op
	target = row.duplicate(true)
	return true

func dismiss() -> void:
	listing = 0
	opening_bin = false
	batch.clear()
	directories.clear()

func choose(deleted: bool = false) -> void:
	if not available() or not menu.file_actions.idle(): return
	dismiss()
	origin = folder()
	server = str(menu._smb_server) if menu.section == menu.Section.SMB else ""
	root = str(menu._local_stack[0].id) if server.is_empty() else origin.get_slice("/", 0)
	progress = 0
	message = ""
	opening_bin = deleted
	if not deleted:
		batch.assign(menu.file_actions.selected_rows())
		if batch.is_empty() or not batch.all(supported): return
	menu.file_actions.modal = "move"
	if deleted:
		_list(origin.path_join(BIN))
	elif origin.get_file() == BIN:
		destination = origin.get_base_dir()
		_send_next()
	else: _list(origin)
	menu.refresh_file_selection()

func _list(path: String) -> void:
	page = 0
	directories.clear()
	message = ""
	destination = path
	if path != root and not path.begins_with(root.trim_suffix("/") + "/"):
		message = "Move failed. Check the folder"
		return
	listing = int(menu.platform.media_local_browse(path) if server.is_empty() else menu.platform.media_smb_browse(server, path))
	if listing <= 0:
		listing = 0
		message = "Move failed. Check the folder"

func _send_next() -> void:
	if batch.is_empty() or pending: return
	var row := batch[0]
	menu.file_delete_preparing.emit(str(row.uri))
	if not start(row, "restore" if origin.get_file() == BIN else "move", destination):
		message = "Move failed. Check the folder"

func action(id: int) -> void:
	if id == menu.file_actions.CANCEL:
		dismiss()
		menu.file_actions.modal = ""
	elif not listing and not pending and not opening_bin and message.is_empty():
		if id == HERE and destination != origin: _send_next()
		elif id == UP and destination != root: _list(destination.get_base_dir())
		elif id == PREV and page > 0: page -= 1
		elif id == NEXT and (page + 1) * PER_PAGE < directories.size(): page += 1
		elif id >= BASE and id < BASE + PER_PAGE:
			var index := page * PER_PAGE + id - BASE
			if index < directories.size(): _list(str(directories[index].id))
	menu.refresh_file_selection()

func receive(id: int, payload: String) -> bool:
	if id <= 0 or (id != listing and id != pending): return false
	var parsed: Variant = JSON.parse_string(payload)
	var result: Dictionary = parsed if parsed is Dictionary else {}
	if id == listing:
		listing = 0
		if menu.file_actions.modal != "move": return true
		if result.get("state") != "ready" or result.get("path") != destination or not result.get("entries") is Array \
			or (not server.is_empty() and result.get("server_id") != server):
			message = "Deleted files folder not found or unavailable" if opening_bin else "Move failed. Check the folder"
		elif opening_bin:
			if server.is_empty():
				menu._local_stack.append({"id":destination, "title":menu.I18n.t("Deleted files"), "container":true})
				menu._local_entries = result.entries
			else:
				menu._smb_path = destination
				menu._smb_entries = result.entries
			menu.scroll = 0
			menu.file_actions.reset()
			menu.refresh()
			return true
		else:
			for item in result.entries:
				if item.get("container", false) and not str(item.title).begins_with("."): directories.append(item)
		menu.refresh_file_selection()
		return true
	pending = 0
	var row := target
	target = {}
	if result.get("uri") != row.uri or result.get("source") != "file_move" or (result.get("state") == "ready" and str(result.get("new_uri", "")).is_empty()):
		result = {"state":"error", "error":"Move result unknown. Check both folders"}
	var ok: bool = result.get("state") == "ready"
	if ok:
		menu.file_actions.selection.erase(menu.file_actions.row_key(row))
		menu.remove_file_rows(row)
	completed.emit(row, result, operation)
	if menu.file_actions.discarding: menu.file_actions.discarded(result)
	elif menu.file_actions.modal == "move" and not batch.is_empty():
		if ok:
			progress += 1
			batch.pop_front()
			if batch.is_empty():
				menu.file_actions.modal = ""
				menu.status = "Moved"
			elif menu.file_actions.enabled: _send_next()
		else:
			message = str(result.get("error", "Move failed. Check the folder"))
		if menu.visible: menu.refresh_file_selection()
	elif menu.visible and menu.file_actions.modal.is_empty():
		# The browser may have been reopened while an operation was in flight.
		menu.refresh_file_selection()
	return true

func draw() -> void:
	menu._set_backdrop(Vector2(1.24, 1.04), Vector2(0.13, 0))
	var title := "Deleted files" if opening_bin else ("Restore files" if origin.get_file() == BIN else "Move to")
	menu._label(menu.I18n.t(title), Vector3(0.13, 0.435, 0.004), 24)
	var text := destination if not opening_bin else origin
	menu._label(menu._fit_title(text, "", 1.14, 17), Vector3(0.13, 0.35, 0.004), 17).modulate = menu.MUTED
	if listing or pending or not message.is_empty():
		var status := "Loading…" if listing else message
		var caption: String = menu.I18n.t("Moving %d of %d") % [progress + 1, progress + batch.size()] if pending else menu.I18n.t(status)
		menu._label(caption, Vector3(0.13, 0, 0.004), 18)
	else:
		for i in mini(PER_PAGE, directories.size() - page * PER_PAGE):
			var name: String = menu._fit_title(str(directories[page * PER_PAGE + i].title), "", 0.9, 17)
			menu._button(BASE + i, name, Vector2(0.13, 0.25 - 0.105 * i), Vector2(1.03, 0.09), true, "folder")
		menu._button(UP, "", Vector2(-0.32, -0.282), Vector2(0.12, 0.075), destination != root, "up")
		menu._button(PREV, "", Vector2(0.03, -0.282), Vector2(0.12, 0.075), page > 0, "previous")
		menu._button(NEXT, "", Vector2(0.23, -0.282), Vector2(0.12, 0.075), (page + 1) * PER_PAGE < directories.size(), "next")
		menu._button(HERE, menu.I18n.t("Move here"), Vector2(0.39, -0.418), Vector2(0.45, 0.082), destination != origin)
	menu._button(menu.file_actions.CANCEL, menu.I18n.t("Stop" if pending else "Cancel"), Vector2(-0.13, -0.418), Vector2(0.45, 0.082))
