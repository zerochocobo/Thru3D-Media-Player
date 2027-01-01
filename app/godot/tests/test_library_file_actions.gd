extends SceneTree
const Menu := preload("res://scripts/modern_ui/library.gd")
const Actions := preload("res://scripts/library_file_actions.gd")
const Press := preload("res://tests/hold_press.gd")
var checks := 0
var failures: Array[String] = []
class Platform extends Object:
	signal media_list(id: int, payload: String)
	var calls: Array[Dictionary] = []
	var management: Array[bool] = []
	func media_file_management_enabled(value: bool) -> void: management.append(value)
	func media_file_delete(json: String) -> int:
		calls.append({"operation": "delete", "target": JSON.parse_string(json)}); return calls.size()
	func media_file_delete_status(json: String) -> int:
		calls.append({"operation": "check", "target": JSON.parse_string(json)}); return calls.size()
	func media_file_delete_prepare(json: String) -> int:
		calls.append({"operation": "prepare", "target": JSON.parse_string(json)}); return calls.size()
	func media_file_rename_prepare(json: String) -> int:
		calls.append({"operation": "rename_prepare", "target": JSON.parse_string(json)}); return calls.size()
	func media_file_rename(json: String) -> int:
		calls.append({"operation": "rename", "target": JSON.parse_string(json)}); return calls.size()
	func media_cloud_sorted_page(path: String, offset: int, force: bool, order: String) -> int:
		calls.append({"operation": "sort", "path": path, "offset": offset, "force": force, "order": order}); return calls.size()
	func media_cloud_cancel(_id: int) -> void: pass
	var picked: Array = []
	func media_cloud_choose(uri: String, object_id: String) -> void: picked.append([uri, object_id])
	func respond(id: int, state: String, values: Dictionary = {}) -> void:
		var request: Dictionary = calls[id - 1]
		var result := {"state": state, "uri": request.get("target", {}).get("uri", ""), "error": "File deletion permission denied"}
		result.merge(values, true); media_list.emit(id, JSON.stringify(result))

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := Platform.new()
	var menu := Menu.new()
	if OS.get_cmdline_user_args().has("modern"): menu.ui_prefs.layout = "modern"
	root.add_child(menu); menu.attach_platform(platform)
	menu.section = Menu.Section.LOCAL
	menu._local_stack = [{"id": "/storage/test", "title": "Local"}]
	menu._local_entries = [{"title": "10.mp4", "uri": "file:///storage/test/10.mp4", "size": 10, "modified": 20, "can_delete": true},
		{"title": "2.mp4", "uri": "file:///storage/test/2.mp4", "size": 20, "modified": 10, "can_delete": true},
		{"title": "Folder", "id": "/storage/test/folder", "container": true},
		{"title": "ReadOnly.mp4", "uri": "file:///storage/test/ReadOnly.mp4", "size": 1, "modified": -1, "can_delete": false}]
	menu.visible = true; menu.refresh()
	check(not menu.file_actions.enabled and menu._buttons.any(func(button): return button.target == Actions.EDIT_MODE), "Editing defaults off and its locked discovery entry remains visible")
	check(platform.management == [false], "Plugin mutation gate starts disabled when attached")
	menu._activate(Actions.EDIT_MODE)
	check(not menu.file_actions.editing and not menu.file_actions.enabled and menu.section == Menu.Section.SETTINGS, "Locked entry opens settings without enabling editing")
	menu._activate(Menu.BACK)
	menu.file_actions.set_enabled(true); menu.refresh()
	check(platform.management.back(), "Explicit opt-in enables the platform mutation gate")
	check(menu.rows[0].title == "Folder" and menu.rows[1].title == "2.mp4", "Folders first; numeric names natural")
	menu.file_actions.choose_order("name_desc")
	check(menu.rows[0].title == "Folder" and menu.rows.back().title == "2.mp4", "Folder priority survives descending")
	menu.file_actions.choose_order("modified_asc")
	check(menu.rows[1].title == "2.mp4" and menu.rows.back().title == "ReadOnly.mp4", "Unknown modification time stays last")
	menu.file_actions.choose_order("name_asc")
	var played: Array = []; var preparing: Array = []; var deleted: Array = []
	menu.chosen.connect(func(uri, _title): played.append(uri))
	menu.file_delete_preparing.connect(func(uri): preparing.append(uri))
	menu.file_deleted.connect(func(uri): deleted.append(uri))
	menu._activate(Actions.EDIT_MODE)
	menu._choose(menu.rows[0]); check(menu._local_stack.size() == 1, "Edit mode cannot enter folders")
	menu._choose(menu.rows[1]); check(played.is_empty() and menu.file_actions.selected.ends_with("2.mp4"), "Trigger selects without playback")
	menu._activate(Actions.DELETE_FILE)
	check(platform.calls.is_empty() and preparing.is_empty(), "Opening confirmation neither deletes nor stops playback")
	menu._activate(Menu.NAV_BASE + Menu.Section.SMB)
	check(menu.section == Menu.Section.LOCAL, "Modal blocks underlying navigation")
	menu._activate(Actions.CANCEL)
	check(menu._local_entries.size() == 4, "Cancel preserves file")
	menu._activate(Actions.DELETE_FILE); Press.on(menu, Actions.CONFIRM); Press.on(menu, Actions.CONFIRM)
	check(platform.calls.size() == 1 and preparing.size() == 1, "One confirmed delete; duplicate trigger ignored")
	check(menu._local_entries.size() == 4, "Pending delete retains row")
	platform.respond(1, "error")
	check(menu._local_entries.size() == 4 and deleted.is_empty(), "Permission failure retains row")
	Press.on(menu, Actions.CONFIRM)
	platform.respond(2, "uncertain")
	Press.on(menu, Actions.CONFIRM)
	check(platform.calls.size() == 2 and menu.file_actions.uncertain, "Ambiguous result cannot reissue delete")
	menu._activate(Actions.CHECK_STATUS)
	check(platform.calls.back().operation == "check", "Checking status only reads state")
	platform.respond(3, "ready", {"exists": false})
	check(menu._local_entries.size() == 3 and deleted.size() == 1, "Verified absence removes file and emits cleanup")
	menu._choose(menu.rows.back())
	menu._activate(Actions.DELETE_FILE)
	check(menu.file_actions.modal.is_empty() and platform.calls.size() == 3, "Read-only selection cannot delete")
	menu.file_actions.reset(); menu.section = Menu.Section.CLOUD
	menu._cloud_stack = [{"id": "/account", "title": "Cloud"}]
	menu._cloud_entries = [{"title": "Old.mp4", "uri": "cloud://account/Old.mp4", "size": 1}]
	menu._cloud_page = 2; menu._cloud_offsets.assign([0,48,96]); menu.refresh()
	menu.file_actions.choose_order("size_desc")
	check(platform.calls.back().offset == 0 and platform.calls.back().order == "size_desc", "Cloud sort resets to page one using directory sort endpoint")
	platform.respond(4, "error", {"path": "/account", "offset": 0, "order": "size_desc"})
	check(menu._cloud_page == 2 and menu._cloud_offsets == [0,48,96] and menu.rows[0].title == "Old.mp4", "Sort failure restores old pagination and content")
	menu.file_actions.choose_order("size_desc")
	platform.respond(5, "ready", {"path": "/account", "offset": 0, "order": "size_desc", "entries": [{"title": "New.mp4", "uri": "cloud://account/New.mp4"}], "next_offset": -1})
	check(menu._cloud_page == 0 and menu.rows[0].title == "New.mp4" and menu.file_actions.order() == "size_desc", "Successful sort commits preference and first page")
	menu.file_actions.reset(); menu.section = Menu.Section.LOCAL
	menu._local_entries = [{"id": "/storage/test/folder", "title": "folder", "container": true, "delete_uri": "file:///storage/test/folder", "can_delete": true}]
	menu.refresh(); menu._activate(Actions.EDIT_MODE); menu._choose(menu.rows[0]); menu._activate(Actions.DELETE_FILE)
	check(platform.calls.back().operation == "prepare" and preparing.size() == 2, "Folder confirmation first reads complete tree; does not stop playback")
	Press.on(menu, Actions.CONFIRM)
	check(platform.calls.size() == 6, "Cannot confirm folder before content plan arrives")
	platform.respond(6, "ready", {"preview": true, "plan": "tree-hash", "files": 3, "folders": 1})
	check(menu.file_actions.plan_ready and menu.text_snapshot().contains("3 files · 1 folders"), "Folder confirmation includes all content counts")
	Press.on(menu, Actions.CONFIRM)
	check(platform.calls.size() == 7 and platform.calls.back().target.plan == "tree-hash", "Confirmed folder uses inspected tree plan")
	platform.respond(7, "uncertain", {"partial": true, "error": "Some contents were deleted; check the folder"})
	check(menu._local_entries.size() == 1 and menu.status.contains("Some contents"), "Partial folder deletion retains folder and precise result")
	menu.file_actions.set_enabled(false); menu.refresh()
	check(not menu.file_actions.editing and menu.file_actions.modal.is_empty() and menu._buttons.any(func(button): return button.target == Actions.EDIT_MODE), "Turning off editing restores the locked entry and exits mode")
	check(not platform.management.back(), "Turning off management also closes the platform mutation gate")
	menu.file_actions.uncertain = false; menu.file_actions.set_enabled(true)
	menu._local_entries = [{"title":"old.mp4","uri":"file:///storage/test/old.mp4","size":10,"modified":1,"can_delete":true}]
	menu.refresh(); menu._activate(Actions.EDIT_MODE); menu._choose(menu.rows[0]); menu._activate(Actions.Rename.OPEN)
	menu.system_text_input.set_text("file_rename", "new"); menu._activate(Actions.Rename.PREVIEW)
	check(platform.calls.back().operation == "rename_prepare" and preparing.size() == 3, "Rename preview does not mutate or stop playback")
	platform.respond(8, "ready", {"preview": true,"plan":"rename-hash","moves":[{"from":"old.mp4","to":"new.mp4"},{"from":"old.srt","to":"new.srt"}]})
	check(menu.file_actions.rename.phase == "preview" and menu.text_snapshot().contains("old.srt"), "Companion rename preview is visible before applying")
	var renamed: Array = []
	menu.file_renamed.connect(func(old, new, title): renamed.append([old,new,title]))
	menu._activate(Actions.Rename.APPLY); menu._activate(Actions.Rename.APPLY)
	check(platform.calls.size() == 9 and platform.calls.back().operation == "rename" and preparing.size() == 5, "Rename confirms exactly once and releases primary and companion readers")
	platform.respond(9,"ready",{"renamed":true,"new_uri":"file:///storage/test/new.mp4","new_title":"new.mp4"})
	check(renamed.size() == 1 and menu.rows[0].uri.ends_with("new.mp4"), "Rename success updates browsing identity and emits migration")
	menu._activate(Menu.NAV_BASE + Menu.Section.SETTINGS)
	menu.open_settings_page("files")
	check(menu.rows.any(func(row): return row.get("key", "") == "file_editing" and row.title == "Allow file management"), "Global setting uses the requested file management label")
	menu.section = Menu.Section.CLOUD; menu._cloud_stack = [{"id":"/account","title":"Cloud"}]; menu.refresh()
	menu.file_actions.choose_order("source")
	check(platform.calls.back().operation == "sort" and platform.calls.back().order == "source", "Cloud source order is available without a sorted metadata snapshot")
	platform.respond(10,"ready",{"path":"/account","offset":0,"order":"source","entries":[],"next_offset":48,"total":20001})
	check(menu.file_actions.order() == "source" and menu._cloud_next == 48, "Source order keeps large directories browsable and commits its preference")

	menu.file_actions.reset(); menu._cloud_busy = false; menu._cloud_offsets.assign([0]); menu._cloud_page = 0
	menu._cloud_entries = [{"id":"/account/folder","title":"旅行","container":true,"delete_uri":"cloud://account/folder","cloud_id":"9007199254740993","delete_effect":"recycle","can_delete":true},
		{"title":"Cloud.mp4","uri":"cloud://account/Cloud.mp4","kind":"video","size":12,"modified":10,"cloud_id":"2","delete_effect":"recycle","can_delete":true}]
	# two films of one name have one address; the plugin hears which row was pressed, before the film opens.
	var listed: Array = menu._cloud_entries.duplicate(true); var heard: Array = []
	menu._cloud_entries.append({"title":"Cloud.mp4","uri":"cloud://account/Cloud.mp4","kind":"video","size":13,"modified":11,"cloud_id":"3"})
	var listening := func(uri, _title): heard.append([uri, platform.picked.duplicate()])
	menu.chosen.connect(listening)
	for id in ["3", "2"]:
		menu.visible = true; menu.refresh()
		menu._choose(menu.rows.filter(func(row): return row.get("cloud_id", "") == id)[0])
		check(platform.picked.back() == ["cloud://account/Cloud.mp4", id] and heard.back() == ["cloud://account/Cloud.mp4", platform.picked], "The pressed one of two files with one name is the one that is named: " + str(platform.picked))
	menu.chosen.disconnect(listening); played.clear()
	menu._cloud_entries = listed; menu.visible = true; menu.section = Menu.Section.CLOUD
	menu.file_actions.set_enabled(false); menu.refresh(); menu._activate(Actions.EDIT_MODE)
	check(not menu.file_actions.editing and not menu.file_actions.enabled and menu.section == Menu.Section.SETTINGS, "Cloud locked entry also opens settings without enabling management")
	menu._activate(Menu.BACK)
	menu.file_actions.set_enabled(true); menu.refresh(); menu._activate(Actions.EDIT_MODE)
	menu._choose(menu.rows[1])
	check(not menu.file_actions.rename.can_rename(menu.file_actions.selected_row()), "Cloud deletion capability cannot accidentally enable cloud rename")
	menu._choose(menu.rows[0]); menu._activate(Actions.DELETE_FILE)
	check(platform.calls.back().operation == "prepare" and platform.calls.back().target.cloud_id == "9007199254740993", "Cloud folder keeps stable provider ID through selection and preview")
	platform.respond(11,"ready",{"preview":true,"plan":"cloud-target","counts_known":false})
	check(menu.text_snapshot().contains("cloud recycle bin") and not menu.text_snapshot().contains("Permanently"), "Cloud confirmation explains recycle-bin deletion")
	check(menu.file_actions.plan_ready and not menu.text_snapshot().contains("0 files") and not menu.text_snapshot().contains("3 files"), "Cloud directory confirmation is ready without recursive or invented counts")
	Press.on(menu, Actions.CONFIRM)
	check(platform.calls.back().target.plan == "cloud-target" and platform.calls.back().target.delete_effect == "recycle", "Cloud folder confirms the selected identity and provider effect")
	platform.respond(12,"uncertain")
	Press.on(menu, Actions.CONFIRM)
	check(platform.calls.size() == 12, "Ambiguous cloud delete does not replay")
	menu._activate(Actions.CHECK_STATUS)
	platform.respond(13,"ready",{"exists":true,"changed":true})
	check(menu._cloud_entries.size() == 2 and not menu.file_actions.uncertain and menu.file_actions.target.is_empty(), "Replacement at deleted path clears stale confirmation and preserves replacement")
	menu.file_actions.reset(); menu.section = Menu.Section.SMB
	menu._smb_server = "saved"; menu._smb_path = "Share/目录#%2F"
	var prefix := "smb://saved/" + menu._smb_path + "/"
	var original := "原#片%2F.mp4"
	var neighbor := "原#片%252F.mp4"
	var replacement := "新#片%2F.mp4"
	menu._smb_entries = [
		{"title":original,"uri":prefix + original,"kind":"video","size":10,"modified":1,"can_delete":true,"can_rename":true},
		{"title":neighbor,"uri":prefix + neighbor,"kind":"video","size":10,"modified":1,"can_delete":true,"can_rename":true}]
	menu.refresh(); menu._activate(Actions.EDIT_MODE)
	menu._choose(menu.rows.filter(func(row): return row.uri == prefix + original)[0])
	menu._activate(Actions.Rename.OPEN)
	menu.system_text_input.set_text("file_rename", replacement.get_basename()); menu._activate(Actions.Rename.PREVIEW)
	check(platform.calls.back().target.uri == prefix + original and platform.calls.back().target.new_name == replacement.get_basename(), "SMB rename preview keeps the literal path and new name")
	platform.respond(platform.calls.size(), "ready", {"preview":true,"plan":"smb-literal","moves":[{"from":original,"to":replacement,"old_uri":prefix + original,"new_uri":prefix + replacement}]})
	menu._activate(Actions.Rename.APPLY)
	check(platform.calls.back().target.uri == prefix + original and platform.calls.back().target.plan == "smb-literal", "SMB rename confirmation keeps the same literal path")
	platform.respond(platform.calls.size(), "ready", {"renamed":true,"new_uri":prefix + replacement,"new_title":replacement})
	menu._choose(menu.rows.filter(func(row): return row.uri == prefix + replacement)[0])
	menu._activate(Actions.DELETE_FILE); Press.on(menu, Actions.CONFIRM)
	check(platform.calls.back().operation == "delete" and platform.calls.back().target.uri == prefix + replacement, "SMB delete targets the renamed literal path")
	platform.respond(platform.calls.size(), "uncertain"); menu._activate(Actions.CHECK_STATUS)
	check(platform.calls.back().operation == "check" and platform.calls.back().target.uri == prefix + replacement, "SMB delete read-back keeps the same literal path")
	platform.respond(platform.calls.size(), "ready", {"exists":false})
	check(menu._smb_entries.size() == 1 and menu._smb_entries[0].uri == prefix + neighbor, "SMB delete preserves the similarly named neighbor")
	# A film on a drive opened by the system's folder grant: its files are told apart by the escaped path.
	const DRIVE := "content://com.android.externalstorage.documents/tree/1234-ABCD%3A/document/1234-ABCD%3A"
	menu.file_actions.reset(); menu.section = Menu.Section.LOCAL; menu.subtitle_filter.enabled = false
	menu._local_volumes = [{"id":"/storage/1234-ABCD","uuid":"1234-ABCD","removable":true}]
	menu._local_stack = [{"id":DRIVE + "Movies","title":"Movies"}]; menu._local_entries = []
	for title in ["片 1.mkv", "片 1.nfo.mp4", "other.mkv", "Trip"]:
		var at: String = DRIVE + "Movies%2F" + title.uri_encode(); var is_folder: bool = title == "Trip"
		var made := {"id":at,"title":title,"delete_uri":at,"container":is_folder,"size":10,"modified":1,"can_delete":true,"can_rename":not is_folder,"move_blocked":true}
		if not is_folder: made.merge({"uri":at,"kind":"video"})
		menu._local_entries.append(made)
	menu.refresh()
	var row_of := func(title: String): return menu.rows.filter(func(row): return row.title == title)[0]
	check(menu.file_actions.entry_state() == "available" and not Actions.Move.supported(row_of.call("other.mkv")), "A drive can be edited; moving stays with the headset's own storage")
	menu.file_actions.selection.clear(); menu.file_actions.toggle(row_of.call("片 1.mkv"))
	menu._activate(Actions.Rename.OPEN)
	menu.system_text_input.set_text("file_rename", "新 名"); menu._activate(Actions.Rename.PREVIEW)
	var film: String = DRIVE + "Movies%2F" + "片 1.mkv".uri_encode(); var film_now: String = DRIVE + "Movies%2F" + "新 名.mkv".uri_encode()
	check(platform.calls.back().operation == "rename_prepare" and platform.calls.back().target.uri == film, "A drive's film is renamed by its own address")
	platform.respond(platform.calls.size(), "ready", {"preview":true,"plan":"drive","moves":[{"from":"片 1.mkv","to":"新 名.mkv","old_uri":film,"new_uri":film_now}]})
	menu._activate(Actions.Rename.APPLY)
	check(platform.calls.back().target.related_uris == [film], "Readers are closed by the same address")
	platform.respond(platform.calls.size(), "ready", {"renamed":true,"new_uri":film_now,"new_title":"新 名.mkv"})
	check(menu._local_entries[0].uri == film_now and menu._local_entries[2].uri.ends_with("other.mkv"), "Only the renamed row changes")
	menu.file_actions.selection.clear(); menu.file_actions.toggle(row_of.call("Trip"))
	menu.current_file_provider = func(): return DRIVE + "Movies%2FTrip%2Fday%201.mp4"
	menu._activate(Actions.DELETE_FILE)
	check(platform.calls.back().operation == "prepare" and platform.calls.back().target.uri == DRIVE + "Movies%2FTrip", "A drive's folder is counted before it is deleted")
	platform.respond(platform.calls.size(), "ready", {"preview":true,"plan":"p","files":2,"folders":0})
	check(menu.text_snapshot().contains("Playback will stop before deletion"), "A film playing from inside the folder is known")
	check(menu.text_snapshot().contains("Movies/Trip") and not menu.text_snapshot().contains("content://"), "The question shows the path on the drive")
	Press.on(menu, Actions.CONFIRM); platform.respond(platform.calls.size(), "ready", {"deleted":true})
	check(menu._local_entries.size() == 3, "The deleted folder leaves the list")
	var Uri := preload("res://scripts/media_uri.gd")
	check(Uri.inside("smb://n/a/b.mp4", "smb://n/a") and not Uri.inside("smb://n/ab.mp4", "smb://n/a") and Uri.inside("file:///a/b", "file:///a/") and not Uri.inside(DRIVE + "Movies2%2Fa", DRIVE + "Movies"), "A folder holds what is below it only")
	# Ticked films can be sent to whole-film subtitles without playing them; folders and discs cannot.
	var actions: RefCounted = menu.file_actions
	check(actions.subtitle_film({"kind": "video", "uri": "smb://nas/a.mkv"}) and not actions.subtitle_film({"kind": "video", "uri": "smb://nas/a.ISO"}) and not actions.subtitle_film({"kind": "video", "uri": "usb://d/a.mkv"}) and not actions.subtitle_film({"kind": "image", "uri": "smb://nas/a.jpg"}) and not actions.subtitle_film({"kind": "video", "uri": "smb://nas/d", "container": true}), "only playable films from sources that can be read unattended")
	menu.queue_free(); await process_frame; platform.free()
	print("library file actions checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
