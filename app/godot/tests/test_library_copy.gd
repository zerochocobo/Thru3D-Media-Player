extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Actions := Menu.FileActions
const Copy := Actions.Copy

class Platform extends Object:
	signal media_list(id: int, payload: String)
	var calls: Array = []
	var stopped := 0
	func media_file_management_enabled(_value: bool) -> void: pass
	func media_file_rename_prepare(_json: String) -> int: return -1
	func media_file_rename(_json: String) -> int: return -1
	func media_file_delete(_json: String) -> int: return -1
	func media_file_copy(json: String) -> int:
		calls.append(JSON.parse_string(json))
		return calls.size()
	func media_file_copy_cancel(id: int) -> void: stopped = id
	func reply(fields: Dictionary, id := 0) -> void:
		fields.merge({"source": "file_copy", "state": "ready"})
		media_list.emit(calls.size() if id == 0 else id, JSON.stringify(fields))

var menu: Node3D
var platform := Platform.new()
var failures := 0
var checks := 0
func check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		printerr(detail)
		failures += 1

func button(id: int) -> Dictionary:
	for b in menu._buttons:
		if b.target == id: return b
	return {}

func progress_parts() -> int:
	var count := 0
	for node in menu.get_children():
		if node is MeshInstance3D and node.mesh is QuadMesh and node.mesh.size.is_equal_approx(Vector2(1.02, 0.017)):
			count += 1
	return count

func press(id: int) -> void:
	var item := button(id)
	check(item.get("enabled", false), "missing button %d" % id)
	if not item.get("enabled", false): return
	var node: Node3D = item.node
	var origin := node.to_global(Vector3(0, 0, 0.3))
	var direction := -node.global_basis.z
	menu.update_pointer("right_hand", origin, direction, true)
	menu.press_pointer("right_hand", origin, direction, true)
	menu.release_pointer("right_hand", origin, direction, true)

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	Menu.I18n.use("en")
	menu = Menu.new(); root.add_child(menu); menu.attach_platform(platform)
	for compact in [false, true]:
		menu.section = Menu.Section.LOCAL; menu._local_all_files = true; menu.visible = true
		menu._local_stack = [{"id":"/disk","title":"Disk"}]
		menu._local_entries = []
		for name in ["a #%.mp4", "b.jpg"]:
			menu._local_entries.append({"title": name, "uri": "file:///disk/" + name.uri_encode(), "size": 5432109876, "modified": 123, "can_delete": true, "can_rename": true})
		menu.set_view_mode("list"); menu.set_compact(compact)
		menu.file_actions.set_enabled(true); menu.refresh()
		press(Actions.SELECT_BASE)
		check(not button(Copy.OPEN).rect.intersects(button(Actions.Rename.OPEN).rect), "No conflict with Rename")
		press(Actions.SELECT_BASE+1); press(Copy.OPEN)
		check(platform.calls.back().op == "targets", "opening does not write")
		platform.reply({"entries":[{"title":"Home","target":"share","provider":"smb"},{"title":"Disk","target":"cloud","provider":"115_open"},{"title":"Disk","target":"client","provider":"115_client"}]})
		press(Copy.ITEM)
		platform.reply({"entries":[{"title":"Film","path":"/Film"}],"can_copy":false})
		check(not button(Copy.HERE).enabled and button(Copy.NEW_FOLDER).is_empty(), "No writing into SMB server root")
		press(Copy.ITEM); press(Copy.BACK)
		platform.reply({"entries":[], "can_copy":true})
		check(not button(Copy.HERE).enabled, "Late destination response ignored")
		press(Copy.BACK); press(Copy.ITEM + 2)
		check(platform.calls.back().target == "client" and platform.calls.back().path == "/", "Bound 115 client picker")
		platform.reply({"entries":[{"title":"Albums","path":"/Albums","folder":"12","hidden":true},{"title":"Movies","path":"/Movies","folder":"13","hidden":false}], "can_copy":true})
		check(button(Copy.ITEM).node.get_child_count() == button(Copy.ITEM + 1).node.get_child_count()+1, "Only marked destinations show the closed eye")
		press(Copy.ITEM + 1)
		platform.reply({"entries":[], "can_copy":true})
		check(button(Copy.HERE).enabled and button(Copy.NEW_FOLDER).enabled, "An ordinary folder is writable while unlocked")
		press(Copy.BACK); press(Copy.ITEM)
		check(platform.calls.back().folder == "12" and not platform.calls.back().has("owner"), "Renderer sends selected folder ID without session credential")
		platform.reply({"entries":[], "can_copy":true})
		press(Copy.HERE)
		check(platform.calls.back().op == "copy" and platform.calls.back().target == "client" and platform.calls.back().path == "/Albums" and platform.calls.back().files.size() == 2, "Copy multiple local files to a hidden destination")
		press(Actions.CANCEL)
		press(Copy.OPEN)
		check(not menu.text_snapshot().contains("Albums") and not str(menu.file_actions.copier.stack).contains("Albums"), "Reopened progress has no private path")
		platform.reply({"state":"error", "done":0, "error":"Copy stopped. Check destination"})
		press(Actions.CANCEL); press(Copy.OPEN)
		platform.reply({"entries":[{"title":"Disk","target":"cloud","provider":"115_open"}]})
		press(Copy.ITEM)
		platform.reply({"entries":[], "next":48, "can_copy":true})
		press(Copy.NEXT)
		check(platform.calls.back().offset == 48, "Cloud page with no folders can advance")
		platform.reply({"entries":[{"title":"旅行","path":"/旅行","folder":"9007199254740993"}],"can_copy":true})
		press(Copy.ITEM)
		platform.reply({"entries":[], "can_copy":true})
		press(Copy.NEW_FOLDER)
		check(menu.system_text_input.active("copy_folder"), "Folder editor opens")
		press(Actions.CANCEL)
		check(not menu.system_text_input.active("copy_folder") and button(Copy.HERE).enabled, "Cancel folder input stays at destination")
		press(Copy.NEW_FOLDER)
		for name in ["../bad", "已有目录", "新目录"]:
			if not menu.system_text_input.active("copy_folder"): press(Copy.NAME_FIELD)
			menu.system_text_input.editor.text = name
			menu.system_text_input.editor.text_changed.emit(name)
			press(Copy.CREATE)
			if name == "../bad":
				check(platform.calls.back().op == "folders" and menu.file_actions.copier.error == "Invalid folder name", "No traversal")
				continue
			var op: Dictionary = platform.calls.back()
			check(op.op == "mkdir" and op.name == name and op.path == "/旅行" and op.folder == "9007199254740993" and not op.has("files"), "Only create in the selected parent")
			if name == "已有目录":
				platform.reply({"state":"error","error":"Name already in use"})
				check(menu.file_actions.copier.phase == "input", "Conflict stays in editor")
		platform.reply({"entry":{"title":"新目录","path":"/旅行/新目录","folder":"9007199254740995"}})
		check(platform.calls.back().op == "folders" and platform.calls.back().path == "/旅行/新目录", "New folder opens without uploading")
		platform.reply({"entries":[], "can_copy":true})
		press(Copy.HERE)
		var data: Dictionary = platform.calls.back()
		check(data.op == "copy" and data.target == "cloud" and data.path == "/旅行/新目录" and data.folder == "9007199254740995", "confirmed account, path and exact new directory ID")
		check(data.files.size() == 2 and data.files[0].size == 5432109876, "multi-select and 64-bit size")
		platform.reply({"state":"copying", "done":0, "percent":35})
		check(menu.file_actions.copier.progress_label.text.contains("35%"), "Live progress")
		check(progress_parts() == 2, "One progress track and one fill")
		menu.refresh_file_selection()
		check(progress_parts() == 2, "Redraw replaces the whole progress bar")
		press(Actions.CANCEL)
		check(progress_parts() == 0, "Hide removes both progress meshes")
		press(Copy.OPEN)
		check(menu.file_actions.modal == "copy", "Resume progress after hiding")
		platform.reply({"state":"copying", "done":1, "percent":0})
		check(progress_parts() == 2, "Next file has no old progress bar")
		press(Copy.STOP)
		check(platform.stopped == platform.calls.size(), "Stop active job")
		platform.reply({"state":"error", "done":1, "error":"Copy stopped. Check destination"})
		check(progress_parts() == 0, "No bar over stopped message")
		press(Actions.CANCEL)
		check(menu.file_actions.selected.ends_with("/b.jpg") and menu.rows.size() == 2, "Keep originals and retain unfinished selection")
		press(Copy.OPEN)
		platform.reply({"entries":[{"title":"Home","target":"share","provider":"smb"}]})
		press(Copy.ITEM); platform.reply({"entries":[], "can_copy":true})
		press(Copy.HERE)
		platform.reply({"state":"copying", "done":0, "percent":99})
		platform.reply({"state":"error", "done":0, "error":"Copy result uncertain. Check destination"})
		check(progress_parts() == 0, "No progress bar over unconfirmed message")
		check(menu._labels.any(func(label): return label.text == "Copy result uncertain. Check destination"), "Keep the exact result")
		check(not menu._labels.any(func(label): return label.text == "Copy failed"), "Unconfirmed is distinct from failure")
		press(Actions.CANCEL)
		check(progress_parts() == 0, "No progress bar on the library after closing")
		press(Copy.OPEN)
		platform.reply({"entries":[{"title":"Home","target":"share","provider":"smb"}]})
		press(Copy.ITEM); platform.reply({"entries":[], "can_copy":true})
		press(Copy.HERE); platform.reply({"done":1})
		check(progress_parts() == 0, "No progress bar over completed message")
		press(Actions.CANCEL)
		check(menu.file_actions.selection.is_empty() and menu.rows.size() == 2, "Success clears checks, not originals")
		check(not menu.file_actions.copier.supported({"folder":true,"uri":"file:///disk/dir","size":1,"modified":2}), "no directories")
		check(not menu.file_actions.copier.supported({"uri":"smb://remote/share/a.mp4","size":1,"modified":2}), "no remote sources")
		menu.set_view_mode("grid"); menu.refresh()
		press(Actions.EDIT_MODE); press(Menu.ROW_BASE); press(Copy.OPEN)
		var old_id := platform.calls.size()
		press(Actions.CANCEL)
		platform.reply({"entries":[]}, old_id)
		check(platform.stopped == old_id and menu.file_actions.modal.is_empty(), "Dismiss picker from grid, ignore stale results")
		menu.file_actions.reset()
	menu.free(); platform.free()
	print("Copy picker: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
