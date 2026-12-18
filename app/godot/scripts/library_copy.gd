extends RefCounted
## A separate destination stack leaves the source selection and playback directory untouched.
const OPEN := 9170
const BACK := 9171
const PREVIOUS := 9172
const NEXT := 9173
const HERE := 9174
const STOP := 9175
const ITEM := 9176
const PAGE_SIZE := 5
const NEW_FOLDER := 9181
const NAME_FIELD := 9182
const CREATE := 9183
var folder_name := ""
var menu: Node3D
var files: Array[Dictionary] = []
var stack: Array[Dictionary] = []
var request_id := 0
var phase := ""
var error := ""
var done := 0
var percent := 0
var stopping := false
var progress_label: Label3D
var bar: MeshInstance3D

func _init(owner: Node3D) -> void:
	menu = owner

func supported(row: Dictionary) -> bool:
	return menu.section == menu.Section.LOCAL and not menu.archives.browsing and not row.get("folder", false) and not row.get("container", false) \
		and row.get("icon") != "disc" and not menu.DiscTitles.folder_index(str(row.get("title", ""))) and str(row.get("uri", "")).begins_with("file:///") \
		and int(row.get("size", 0)) > 0 and int(row.get("modified", 0)) > 0 and not menu._local_volume().get("removable", false) \
		and menu.PlatformMethods.supports(menu.platform, "media_file_copy") and menu.PlatformMethods.supports(menu.platform, "media_file_copy_cancel")

func open() -> void:
	if phase != "copy":
		if not menu.file_actions.idle(): return
		var rows: Array[Dictionary] = menu.file_actions.selected_rows()
		if rows.is_empty() or not rows.all(supported): return
		files.clear()
		for row in rows:
			files.append({"uri": row.uri, "title": row.title, "size": row.size, "modified": row.modified})
		stack = [{"entries": [], "page": 0, "next": -1}]
		done = 0; percent = 0; stopping = false
		request("targets")
	menu.file_actions.modal = "copy"
	menu.refresh_file_selection()

func request(operation: String, offset: int = 0) -> void:
	var current: Dictionary = stack.back()
	var data := {"op": operation}
	if operation != "targets":
		data.merge({"target": stack[1].target, "path": current.get("path", "/"), "folder": current.get("folder", ""), "offset": offset})
	if operation == "copy": data.files = files
	if operation == "mkdir": data.name = folder_name
	phase = operation; error = ""
	request_id = int(menu.platform.media_file_copy(JSON.stringify(data)))
	if request_id <= 0:
		request_id = 0
		phase = "input" if operation == "mkdir" else "error"
		error = "Could not create folder. Check destination" if operation == "mkdir" else "Copy failed"
	elif phase == "copy":
		menu.file_actions.pending = request_id

func _edit_folder() -> void:
	var editor: RefCounted = menu.system_text_input
	folder_name = editor.finish("copy_folder", folder_name)
	var update := func(value):
		folder_name = value; error = ""
		menu.refresh_file_selection()
	editor.begin("copy_folder", folder_name, 160, update,
		func(value): folder_name = value; action(CREATE), update,
		func(): return menu.visible and menu.file_actions.modal == "copy" and phase == "input")
	if editor.custom: editor.editor.select_all()

func _create() -> void:
	folder_name = menu.system_text_input.finish("copy_folder", folder_name)
	if folder_name.strip_edges() != folder_name or folder_name.is_empty() or folder_name.begins_with(".") or folder_name.to_utf8_buffer().size() > 255 or "/" in folder_name or "\\" in folder_name:
		error = "Invalid folder name"
		return
	request("mkdir")

func dismiss() -> void:
	menu.system_text_input.cancel("copy_folder")
	folder_name = ""
	if phase == "copy" and stack.size() > 1 and stack[1].get("provider") == "115_client":
		# The native job already owns the destination. Reopening progress
		# after a relock must not restore a private folder name or path.
		stack.resize(1)
	if phase != "copy":
		if request_id > 0: menu.platform.media_file_copy_cancel(request_id)
		request_id = 0; phase = ""; files.clear(); stack.clear()

func action(id: int) -> void:
	if phase == "input":
		if id == menu.file_actions.CANCEL:
			menu.system_text_input.cancel("copy_folder")
			phase = "pick"; error = ""
		elif id == NAME_FIELD: _edit_folder()
		elif id == CREATE and menu.file_actions.idle(): _create()
		menu.refresh_file_selection()
		return
	if id == menu.file_actions.CANCEL:
		dismiss()
		menu.file_actions.modal = ""
	elif phase == "copy":
		if id != STOP or stopping: return
		stopping = true
		menu.platform.media_file_copy_cancel(request_id)
	elif phase in ["finished", "mkdir"]: return
	elif id == BACK and stack.size() > 1:
		if request_id > 0: menu.platform.media_file_copy_cancel(request_id)
		request_id = 0; stack.pop_back(); error = ""; phase = "pick"
	elif request_id == 0 and phase == "pick":
		var current: Dictionary = stack.back()
		var index := int(current.page) * PAGE_SIZE + id - ITEM
		if id >= ITEM and id < ITEM + PAGE_SIZE and index < current.entries.size():
			var entry: Dictionary = current.entries[index].duplicate()
			entry.merge({"page": 0, "entries": [], "next": -1})
			stack.append(entry)
			request("folders")
		elif id == NEW_FOLDER and current.get("can_copy", false) and menu.file_actions.idle():
			phase = "input"; folder_name = ""
			_edit_folder()
		elif id == HERE and current.get("can_copy", false) and menu.file_actions.idle():
			request("copy")
		elif id == PREVIOUS and current.page > 0: current.page -= 1
		elif id == NEXT:
			if (current.page + 1) * PAGE_SIZE < current.entries.size(): current.page += 1
			elif current.next >= 0: request("folders", int(current.next))
	menu.refresh_file_selection()

func receive(id: int, payload: String) -> bool:
	if request_id <= 0 or id != request_id: return false
	var result: Variant = JSON.parse_string(payload)
	if not result is Dictionary or result.get("source") != "file_copy": result = {}
	var state := str(result.get("state", "error"))
	if phase == "mkdir":
		request_id = 0
		var entry: Dictionary = result.get("entry", {})
		var parent: Dictionary = stack.back()
		var child_path := str(parent.get("path", "/")).trim_suffix("/") + "/" + folder_name
		if state == "ready" and entry.get("title") == folder_name and entry.get("path") == child_path and (stack[1].provider == "smb" or not str(entry.get("folder", "")).is_empty()):
			if not parent.has("created"): parent.created = {}
			parent.created[child_path] = true
			parent.entries.push_front(entry.duplicate())
			parent.page = 0
			entry.merge({"page": 0, "entries": [], "next": -1})
			stack.append(entry)
			request("folders")
		else:
			phase = "input"
			error = str(result.get("error", "Could not create folder. Check destination"))
		menu.refresh_file_selection()
		return true
	if phase == "copy":
		var before := done
		done = clampi(int(result.get("done", done)), 0, files.size())
		percent = clampi(int(result.get("percent", 0)), 0, 100)
		if state == "copying":
			if menu.file_actions.modal == "copy" and menu.visible:
				if before != done: menu.refresh_file_selection()
				else: _update_progress(true)
			return true
		menu.file_actions.pending = 0
		phase = "finished"
		error = "" if state == "ready" and done == files.size() else str(result.get("error", "Copy failed"))
		menu.status = error if not error.is_empty() else "Copy complete"
		for i in done: menu.file_actions.selection.erase(menu.file_actions.row_key(files[i]))
	elif state == "ready":
		var current: Dictionary = stack.back()
		var old_size: int = current.entries.size()
		for entry in result.get("entries", []):
			if not current.has("created") or not current.created.has(entry.path): current.entries.append(entry)
		current.next = int(result.get("next", -1))
		current.can_copy = result.get("can_copy", false)
		if old_size > 0 and current.entries.size() > old_size: current.page = old_size / PAGE_SIZE
		phase = "pick"
	else:
		error = str(result.get("error", "Could not open destination")); phase = "error"
	request_id = 0
	if menu.visible: menu.refresh_file_selection()
	if menu.file_actions.modal != "copy": dismiss()
	return true

func _title(row: Dictionary) -> String:
	if not row.has("provider"): return str(row.title)
	var provider: String = "SMB" if row.provider == "smb" else menu.account_panel.provider_name(row.provider)
	return provider if provider == row.title else provider + "  ·  " + str(row.title)

func draw() -> void:
	var current: Dictionary = stack.back()
	var copying := phase in ["copy", "finished"]
	var naming := phase in ["input", "mkdir"]
	menu._set_backdrop(Vector2(1.24, 0.72 if copying or naming else 1.08), Vector2(0.13, 0))
	var heading := "New folder" if naming else "Copy to"
	if phase == "copy": heading = "Copying file"
	elif phase == "finished":
		match error:
			"": heading = "Copy complete"
			"Copy result uncertain. Check destination": heading = "Copy unconfirmed"
			"Copy stopped. Check destination": heading = "Stopped"
			_: heading = "Copy failed"
	var y := 0.275 if copying or naming else 0.46
	menu._label(menu.I18n.t(heading), Vector3(0.13, y, 0.004), 24)
	var location: String = str(files[0].title) if files.size() == 1 else menu.I18n.t("%d selected") % files.size()
	if stack.size() > 1:
		var path := str(current.get("path", "/"))
		var account: String = menu._fit_title(_title(stack[1]), "", 0.49, 17)
		location = account + "  " + (path if menu.text_width(path, 17) < 0.56 else "…/" + path.get_file())
	var private_path := stack.any(func(entry): return entry.get("hidden", false))
	if private_path: menu._icon("hidden_item", Vector3(-0.415, y - 0.082, 0.006), 0.054, menu.ACCENT)
	menu._label(menu._fit_title(location, "", 1.0 if private_path else 1.12, 17), Vector3(0.13, y - 0.082, 0.004), 17).modulate = menu.MUTED
	if naming:
		var editing := phase == "input"
		var shown: String = folder_name if not folder_name.is_empty() else menu.I18n.t("Folder name")
		while not shown.is_empty() and menu.text_width("…" + shown, 21) > 1.02: shown = shown.substr(1)
		if not folder_name.is_empty() and shown != folder_name: shown = "…" + shown
		menu._button(NAME_FIELD, shown, Vector2(0.13, 0.052), Vector2(1.08, 0.105), editing)
		if not error.is_empty(): menu._label(menu.I18n.t(error), Vector3(0.13, -0.087, 0.004), 17)
		menu._button(menu.file_actions.CANCEL, menu.I18n.t("Cancel"), Vector2(-0.11, -0.248), Vector2(0.39, 0.09))
		menu._button(CREATE, menu.I18n.t("Create" if editing else "Loading…"), Vector2(0.37, -0.248), Vector2(0.39, 0.09), editing and not folder_name.is_empty())
		return
	if copying:
		_draw_transfer()
		return
	var count: int = current.entries.size()
	if request_id > 0 or not error.is_empty() or count == 0:
		var notice := "Loading…" if request_id > 0 else error if not error.is_empty() else "No copy destinations" if stack.size() == 1 else "No folders on this page"
		menu._label(menu.I18n.t(notice), Vector3(0.13, 0.035, 0.004), 18)
	else:
		for i in mini(PAGE_SIZE, count - current.page * PAGE_SIZE):
			var entry: Dictionary = current.entries[current.page * PAGE_SIZE + i]
			var title := _title(entry)
			var marked := bool(entry.get("hidden", false))
			menu._button(ITEM + i, menu._fit_title(title, "", 0.86 if marked else 1.0, 21), Vector2(0.13, 0.265 - i * 0.109), Vector2(1.08, 0.092))
			if marked: menu._icon("hidden_item", Vector3(0.477, 0, 0.007), 0.056, menu.ACCENT, menu._buttons.back().node)
			menu._tips[ITEM + i] = title
	if phase == "pick" and (count > PAGE_SIZE or current.next >= 0):
		menu._button(PREVIOUS, "‹", Vector2(-0.07, -0.302), Vector2(0.14, 0.08), current.page > 0)
		menu._label(str(current.page + 1), Vector3(0.13, -0.302, 0.004), 18)
		menu._button(NEXT, "›", Vector2(0.33, -0.302), Vector2(0.14, 0.08), (current.page + 1) * PAGE_SIZE < count or current.next >= 0)
	menu._button(menu.file_actions.CANCEL, menu.I18n.t("Cancel"), Vector2(-0.257, -0.442), Vector2(0.34, 0.09))
	if stack.size() > 1:
		menu._button(BACK, menu.I18n.t("Back"), Vector2(0.11, -0.442), Vector2(0.32, 0.09))
		var allowed: bool = phase == "pick" and current.get("can_copy", false)
		if allowed: menu._button(NEW_FOLDER, menu.I18n.t("New folder"), Vector2(0.538, 0.46), Vector2(0.355, 0.073))
		menu._button(HERE, menu.I18n.t("Copy here"), Vector2(0.505, -0.442), Vector2(0.37, 0.09), allowed, "", allowed)

func _draw_transfer() -> void:
	var name := str(files[mini(done, files.size() - 1)].title)
	menu._label(menu._fit_title(name, "", 1.06, 20), Vector3(0.13, 0.091, 0.004), 20)
	if phase == "finished":
		menu._label("%d / %d" % [done, files.size()], Vector3(0.13, 0, 0.004), 20)
		menu._label(menu.I18n.t(error) if not error.is_empty() else "", Vector3(0.13, -0.105, 0.004), 17)
		menu._button(menu.file_actions.CANCEL, menu.I18n.t("Close"), Vector2(0.13, -0.248), Vector2(0.36, 0.09))
		return
	progress_label = menu._label("", Vector3(0.13, -0.006, 0.004), 19)
	# Both meshes belong to this layout, including redraws between files.
	var track: MeshInstance3D = menu._decoration(Vector2(1.02, 0.017), Vector2(0.13, -0.1), menu.TILE)
	track.material_override.render_priority = 11
	bar = menu._decoration(Vector2(1.02, 0.017), Vector2(0.13, -0.1), menu.ACCENT)
	bar.position.z = 0.005
	_update_progress()
	menu._button(STOP, menu.I18n.t("Stop"), Vector2(-0.11, -0.248), Vector2(0.39, 0.09), not stopping)
	menu._button(menu.file_actions.CANCEL, menu.I18n.t("Hide"), Vector2(0.37, -0.248), Vector2(0.39, 0.09))

func _update_progress(repaint := false) -> void:
	if not is_instance_valid(progress_label) or not is_instance_valid(bar): return
	progress_label.text = "%d / %d    %d%%" % [done + 1, files.size(), percent]
	bar.scale.x = maxf(0.001, percent * 0.01)
	bar.position.x = 0.13 - 0.51 * (1.0 - bar.scale.x)
	if repaint: menu._repainted([progress_label, bar])
