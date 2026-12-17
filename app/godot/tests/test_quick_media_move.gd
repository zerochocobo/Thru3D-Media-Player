extends SceneTree

const Menu := preload("res://scripts/library_menu.gd")
const Move := preload("res://scripts/library_move.gd")
const Quick := preload("res://scripts/quick_media_move.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
var checks := 0
var failures: Array[String] = []

class Platform extends RefCounted:
	signal media_list(id: int, payload: String)
	var calls := []
	func media_file_management_enabled(_enabled: bool) -> void: pass
	func media_file_delete(_json: String) -> int:
		assert(false, "Permanent delete must never be called")
		return -1
	func media_file_move(json: String) -> int:
		calls.append(JSON.parse_string(json))
		return calls.size()
	func media_local_browse(path: String) -> int:
		calls.append({"path":path})
		return calls.size()
	func media_smb_browse(server: String, path: String) -> int:
		calls.append({"server":server, "path":path})
		return calls.size()
	func reply(data: Dictionary) -> void:
		var req: Dictionary = calls.back()
		data.merge({"uri":req.get("uri",""),"source":"file_move","state":"ready","modified":77})
		media_list.emit(calls.size(), JSON.stringify(data))

class Viewer extends Node:
	var gallery := {"mode":0}
	var source_location := {}
	var queue: Array[Dictionary] = []
	var index := 0
	var pending_index := -1
	var _texture := ImageTexture.new()
	var _presentation_pending := false
	var _transition_active := false
	var archive_mode := false
	var loading := false
	var error := ""
	var _serial := 4
	var local_uri := ""
	var cast_token := 0
	var media := {"state":"playing","frame_counter":8,"session_id":2,"last_pair":{"pts_us":11400000}}
	var _waiting_first := false
	var _pending_revision := {}
	var captures := {"recording":{}}
	var disc := {"menu_session":false}
	var requested_play := false
	var start_ms := 0
	var recent_files := RefCounted.new()
	func close_image(_notify: bool) -> void: local_uri = ""; index = -1
	func select_image(at: int) -> void:
		index = at; _serial += 1; local_uri = queue[at].uri
	func close_video() -> void: media.state = "closed"
	func open_local(uri: String, _title: String, position: int, _a: bool, _b: bool, _s: String, _row: Dictionary) -> void:
		local_uri = uri; media.state = "playing"; start_ms = position

class Records extends RefCounted:
	func forget(_uri: String) -> void: pass
	func save() -> bool: return true

class Host extends Node:
	var controller_bindings := Bindings.new()
	var photo_active := true
	var video := Viewer.new()
	var photo := Viewer.new()
	var player_menu: Node
	var playback_status_overlay: Node
	var video_queue: Array[Dictionary] = []
	var returned := false
	func _has_open_media() -> bool: return true
	func _relocate_file_records(_a: String, _b: String, _c: String, _d: int) -> void: pass
	func _cancel_video_queue_wait() -> void: pass
	func _close_current_media(_restore: bool) -> void: returned = true
	func _open_queued_video(item: Dictionary, _start: bool) -> void:
		video.local_uri = item.uri; video.media.state = "playing"

func check(ok: bool, description: String) -> void:
	checks += 1
	if not ok: failures.append(description)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var keys := Bindings.new()
	for id in Bindings.FILE_CHORDS:
		var context := "photo" if id.ends_with("photo") else "video_immersive"
		check(keys.bindings(id).is_empty(), "unbound by default")
		check(not keys.place(id, Bindings.bind("right_hand", "ax_button"), context).ok, "no single key")
		check(not keys.place(id, Bindings.bind("right_hand", "stick_left", Bindings.MODIFIERS), context).ok, "no repeating axis")
		var button := "by_button" if id.begins_with("undo") else "ax_button"
		check(keys.place(id, Bindings.bind("right_hand", button, Bindings.MODIFIERS), context).ok, "independent chords")
		keys.press("right_hand", "trigger_click")
		check(keys.resolve("right_hand", button, context) != id, "partial chord denied")
		keys.press("right_hand", "grip_click")
		check(keys.resolve("right_hand", button, context) == id, "both modifiers held")
		check(keys.press("right_hand", button) and not keys.press("right_hand", button), "one press per release")
		for input in [button,"grip_click","trigger_click"]: keys.release("right_hand", input)
	var cfg := keys.snapshot()
	cfg.bindings.trash_photo = [Bindings.bind("right_hand", "ax_button")]
	keys.restore(cfg)
	check(keys.bindings("trash_photo").is_empty() and not keys.bindings("trash_video").is_empty(), "restore ignores illegal single binding")
	var platform := Platform.new()
	var menu := Menu.new()
	root.add_child(menu)
	menu.attach_platform(platform)
	menu.section = Menu.Section.LOCAL
	menu._local_stack = [{"id":"/test","title":"Test"}]
	menu.view_mode = "list"
	var host := Host.new()
	host.video.recent_files = Records.new()
	var quick := Quick.new()
	quick.connect_player(host, menu)
	for name in ["A.jpg","B.jpg","C.jpg","V.mp4","W.mp4"]:
		var image: bool = name.ends_with("jpg")
		var row := {"uri":"file:///test/"+name,"title":name,"size":23,"modified":77,"can_delete":true,"kind":"image" if image else "video"}
		menu._local_entries.append(row)
		if image: host.photo.queue.append(row)
		else: host.video_queue.append({"uri":row.uri,"title":name,"metadata":row})
	menu.refresh()
	host.photo.select_image(0)
	menu.visible = false
	quick.shortcut("trash_photo")
	check(platform.calls.is_empty(), "management required")
	menu.file_actions.set_enabled(true)
	host.controller_bindings.assign("undo_trash_photo", Bindings.bind("right_hand", "by_button", Bindings.MODIFIERS))
	host.photo.loading = true
	quick.shortcut("trash_photo")
	check(platform.calls.is_empty(), "loading never deletes a stale frame")
	host.photo.loading = false
	for name in ["A.jpg","B.jpg"]:
		quick.blocked_until = 0
		quick.shortcut("trash_photo")
		quick.shortcut("trash_photo")
		check(platform.calls.size() == quick.history.size()+1 and platform.calls.back().title == name, "only one in flight")
		platform.reply({"new_uri":"file:///test/.thru3d_deleted/"+name,"new_title":name})
		quick.shortcut("trash_photo")
		check(quick.current.is_empty(), "ignore bounce on next image")
	check(host.photo.local_uri.ends_with("/C.jpg") and host.photo.queue.size() == 1, "advance without skipping")
	check(quick.caption.ends_with("+ B"), "show actual undo chord")
	quick.blocked_until = 0
	quick.shortcut("undo_trash_photo")
	platform.reply({"state":"error","error":"A file with that name already exists"})
	check(host.photo.local_uri.ends_with("/C.jpg") and quick.history.size() == 2, "restore conflict retains the file and history")
	for name in ["B.jpg","A.jpg"]:
		quick.blocked_until = 0
		quick.shortcut("undo_trash_photo")
		check(platform.calls.back().operation == "restore" and platform.calls.back().uri.ends_with("/.thru3d_deleted/"+name), "LIFO restore")
		platform.reply({"new_uri":"file:///test/"+name,"new_title":name})
		check(host.photo.local_uri.ends_with("/"+name), "show restored photo")
	check(host.photo.queue.size() == 3 and quick.history.is_empty(), "round trip")
	host.photo_active = false
	host.video.local_uri = "file:///test/V.mp4"
	quick.blocked_until = 0
	quick.shortcut("trash_video")
	platform.reply({"state":"error","error":"Move failed. Check the folder"})
	check(host.video.local_uri.ends_with("V.mp4") and host.video_queue.size() == 2 and quick.history.is_empty(), "failed move keeps original")
	quick.blocked_until = 0
	quick.shortcut("trash_video")
	platform.reply({"new_uri":"file:///test/.thru3d_deleted/V.mp4","new_title":"V.mp4"})
	check(host.video.local_uri.ends_with("W.mp4") and host.video_queue.size() == 1, "advance to next film")
	quick.blocked_until = 0
	quick.shortcut("undo_trash_video")
	platform.reply({"new_uri":"file:///test/V.mp4","new_title":"V.mp4"})
	check(host.video.local_uri.ends_with("V.mp4") and host.video.start_ms == 11400, "return to playback position")
	host.video.local_uri = "file:///test/W.mp4"
	quick.blocked_until = 0
	quick.shortcut("trash_video")
	platform.reply({"new_uri":"file:///test/.thru3d_deleted/W.mp4","new_title":"W.mp4"})
	check(host.video.local_uri.ends_with("V.mp4") and host.video_queue.size() == 1, "last in queue goes to predecessor")
	quick.blocked_until = 0
	quick.shortcut("trash_video")
	platform.reply({"new_uri":"file:///test/.thru3d_deleted/V.mp4","new_title":"V.mp4"})
	check(host.returned and host.video_queue.is_empty(), "empty queue goes back to folder")
	menu.file_deleted.emit("file:///test/.thru3d_deleted/W.mp4")
	check(quick.history.size() == 1 and quick.history[0].row.title == "V.mp4", "permanent removal clears only that undo record")
	menu.set_compact(false)
	menu.visible = true
	menu.refresh()
	menu.file_actions.toggle(menu.rows[0])
	menu._activate(Move.OPEN)
	check(platform.calls.back().get("path") == "/test", "move starts at source folder")
	platform.reply({"path":"/test","entries":[{"container":true,"id":"/test/.hidden","title":".hidden"},{"container":true,"id":"/test/keep","title":"keep"}]})
	menu._activate(Move.BASE)
	check(platform.calls.back().get("path") == "/test/keep", "move destination skips hidden folders")
	platform.reply({"path":"/test/keep","entries":[]})
	menu._activate(Move.HERE)
	var move: Dictionary = platform.calls.back()
	check(move.get("operation") == "move" and move.get("destination") == "/test/keep", "manual move")
	platform.reply({"new_uri":"file:///test/keep/"+move.title,"new_title":move.title})
	check(menu.file_actions.modal.is_empty() and menu.file_actions.selection.is_empty(), "manual move finishes")
	check(menu._buttons.any(func(button): return button.target == Move.DELETED), "recovery entry with management enabled")
	menu._activate(Move.DELETED)
	check(platform.calls.back().path == "/test/.thru3d_deleted", "dedicated hidden folder")
	var deleted := {"uri":"file:///test/.thru3d_deleted/X.jpg","id":"/test/.thru3d_deleted/X.jpg","title":"X.jpg","size":23,"modified":77,"can_delete":true,"kind":"image"}
	platform.reply({"path":platform.calls.back().path,"entries":[deleted]})
	check(menu._local_path() == "/test/.thru3d_deleted" and menu.rows.size() == 1, "recover after restart from filesystem")
	menu.file_actions.toggle(menu.rows[0])
	menu._activate(Move.OPEN)
	check(platform.calls.back().get("operation") == "restore", "management restore")
	platform.reply({"new_uri":"file:///test/X.jpg","new_title":"X.jpg"})
	check(menu.rows.is_empty(), "restored file leaves bin")
	host.photo_active = true
	menu.visible = false
	host.returned = false
	quick.blocked_until = 0
	quick.shortcut("trash_photo")
	var count := platform.calls.size()
	platform.reply({"state":"error","error":"Move result unknown. Check both folders"})
	check(host.returned and platform.calls.size() == count and quick.history.size() == 1, "uncertain results neither retry nor advance")
	menu.section = Menu.Section.SMB
	menu._smb_server = "nas"
	menu._smb_path = "share/day"
	menu.visible = true
	menu.refresh()
	menu._activate(Move.DELETED)
	check(platform.calls.back() == {"server":"nas","path":"share/day/.thru3d_deleted"}, "SMB recovery stays in this share")
	var remote := deleted.duplicate()
	remote.uri = "smb://nas/share/day/.thru3d_deleted/X.jpg"
	remote.id = "share/day/.thru3d_deleted/X.jpg"
	check(not Move.supported(remote), "a stale SMB row without an account revision cannot move")
	remote.move_scope = "session"
	platform.reply({"server_id":"nas","path":platform.calls.back().path,"entries":[remote]})
	menu.file_actions.toggle(menu.rows[0])
	menu._activate(Move.OPEN)
	check(platform.calls.back().get("move_scope") == "session" and platform.calls.back().get("operation") == "restore", "account revision reaches the SMB restore request")
	platform.reply({"new_uri":"smb://nas/share/day/X.jpg","new_title":"X.jpg"})
	check(menu.rows.is_empty(), "SMB recovery updates the displayed folder")
	host.video.free(); host.photo.free(); host.free(); menu.free()
	for failure in failures: push_error(failure)
	print("Quick media move: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
