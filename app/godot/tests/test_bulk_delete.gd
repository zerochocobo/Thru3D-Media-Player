extends SceneTree
## Select all, the held confirmation, stopping a batch and Deleted files (user, 2026-12-29).
const Menu := preload("res://scripts/modern_ui/library.gd")
const Actions := preload("res://scripts/library_file_actions.gd")
const Press := preload("res://tests/hold_press.gd")
const Platform := preload("res://tests/render_bulk_delete.gd").Platform
const DIR := "file:///storage/emulated/0/Movies/"
var checks := 0
var failures: Array[String] = []
var menu: Node3D
var actions: RefCounted
var platform: Platform
var closed: Array = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")

func has(id: int) -> bool: return menu._buttons.any(func(item): return item.target == id and item.node.visible)
func says(text: String) -> bool: return menu.text_snapshot().contains(text)
func item(title: String, more: Dictionary = {}) -> Dictionary:
	return {"title": title, "uri": DIR + title.uri_encode(), "size": 1000000000, "modified": 100, "kind": "video", "can_delete": true, "can_rename": true}.merged(more, true)

func fixture(entries: Array) -> void:
	actions.pending = 0; actions.mover.pending = 0; actions.batch_running = false; actions.uncertain = false
	actions.reset(); actions.set_enabled(true)
	menu.section = Menu.Section.LOCAL; menu.view_mode = "list"; menu.compact = false; menu.media_filter = 0; menu._cloud_busy = false
	menu._local_all_files = true; menu._local_volumes = []
	menu._local_stack = [{"id": "/storage/emulated/0/Movies", "title": "Movies"}]
	menu._local_entries = entries
	menu.visible = true; menu.status = ""; menu.scroll = 0; menu.refresh(); closed.clear()

func files(count: int, more: Dictionary = {}) -> Array:
	var result := []
	for i in count: result.append(item("%03d.mp4" % i, more))
	return result

func ask_all() -> void:
	actions.toggle(menu.rows.filter(func(row): return row.has("uri"))[0])
	Press.on(menu, Actions.SELECT_ALL, 0.0)
	Press.on(menu, Actions.DELETE_FILE, 0.0)

func moved() -> void: platform.respond({"state": "ready", "source": "file_move", "new_uri": "file:///bin/x", "new_title": "x", "modified": 1})
func deleted() -> void: platform.respond({"state": "ready", "deleted": true})

func _run() -> void:
	platform = Platform.new(); menu = Menu.new(); actions = menu.file_actions
	menu.ui_prefs.layout = "modern" if OS.get_cmdline_user_args().has("modern") else "classic"
	menu.I18n.use("en"); root.add_child(menu); menu.attach_platform(platform); menu.set_process(false)
	menu.file_delete_preparing.connect(func(uri): closed.append(uri))
	selecting(); holding(); stopping(); putting_aside(); failing(); leaving(); elsewhere(); many()
	menu.queue_free(); await process_frame; platform.free()
	print("Bulk delete: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func selecting() -> void:
	var folder := {"id": "/storage/emulated/0/Movies/sub", "title": "sub", "container": true, "delete_uri": DIR + "sub", "can_delete": true}
	fixture([folder, item("a.mp4"), item("b.mp4"), item("c.jpg", {"kind": "image"}), item("d.jpg", {"kind": "image"}), item("locked.mp4", {"can_delete": false})])
	check(not has(Actions.SELECT_ALL), "Nothing offers Select all before something is ticked")
	actions.toggle(menu.rows[1])
	check(has(Actions.SELECT_ALL) and says("Select all") and says("1 items selected"), "A ticked file brings it up beside the count")
	Press.on(menu, Actions.SELECT_ALL, 0.0)
	check(actions.selected_rows().map(func(row): return row.title) == ["a.mp4", "b.mp4", "c.jpg", "d.jpg"], "It takes the files, not the folder nor what cannot be deleted")
	check(has(Actions.DELETE_FILE) and says("Deselect all") and platform.calls == 0, "Everything ticked can be deleted at once and nothing has happened yet")
	Press.on(menu, Actions.SELECT_ALL, 0.0)
	check(not actions.has_selection() and not has(Actions.SELECT_ALL), "Pressed again it clears the ticks")
	menu._activate(Menu.FILTER_BASE + 2)
	actions.toggle(menu.rows.filter(func(row): return row.has("uri"))[0])
	Press.on(menu, Actions.SELECT_ALL, 0.0)
	check(actions.selected_rows().map(func(row): return row.title) == ["c.jpg", "d.jpg"], "Under a filter only what it shows is ticked")
	fixture([item("only.mp4", {"can_delete": false})])
	actions.toggle(menu.rows[0]); check(has(Actions.SELECT_ALL), "Files that can only be renamed can be ticked together too")
	# The library's flat list spans every chosen folder.
	fixture(files(3)); menu._local_stack = [{"id": "library://all", "title": "Library"}]; menu.refresh()
	check(menu.local_library.listing() and actions.folder(), "The flat list is open and can be edited")
	actions.toggle(menu.rows[0]); check(actions.has_selection() and not has(Actions.SELECT_ALL), "It has no Select all")
	# Moving and copying say which file stands in the way.
	fixture([item("disc.iso"), item("a.mp4"), item("b.mp4")])
	actions.toggle(menu.rows[0]); Press.on(menu, Actions.SELECT_ALL, 0.0)
	var move: Dictionary = menu._buttons.filter(func(button): return button.target == Actions.Move.OPEN)[0]
	check(not move.enabled and menu._tips[Actions.Move.OPEN].contains("disc.iso"), "Move stays, greyed, and names the file that cannot go along")
	actions.toggle(menu.rows.filter(func(row): return row.title == "disc.iso")[0])
	move = menu._buttons.filter(func(button): return button.target == Actions.Move.OPEN)[0]
	check(move.enabled, "Without it the files can be moved")

func holding() -> void:
	fixture(files(4)); ask_all()
	check(says("Delete 4 items?") and says("4 files · 3.7 GB") and says("Hold for 2 seconds to confirm"), "The question gives the number, the size and how to answer")
	Press.on(menu, Actions.CONFIRM, 0.0); Press.on(menu, Actions.TRASH, 1.5)
	check(platform.calls == 0 and actions.modal == "delete" and not menu.holding(), "A click or a short hold does nothing")
	menu._activate(Actions.CONFIRM); menu._activate(Actions.TRASH)
	check(platform.calls == 0, "No other way past the hold")
	var button: Dictionary = menu._buttons.filter(func(each): return each.target == Actions.TRASH)[0]
	var at: Vector3 = button.node.to_global(Vector3(0, 0, 0.3)); var ahead: Vector3 = -button.node.global_basis.z
	menu.press_pointer("left_hand", at, ahead, true)
	for i in 15: menu._hold.tick(0.1)
	check(menu.holding() and button.hold_fill.visible and is_equal_approx(button.hold_fill.mesh.size.x, 0.81 * 0.75), "The face fills as the hold goes on")
	menu.press_pointer("right_hand", at, ahead, true); menu.release_pointer("right_hand", at, ahead, true)
	check(menu.holding() and menu._hold.hand == "left_hand", "The other hand neither ends nor takes over the hold")
	var away := at + Vector3(0, 0.5, 0)
	menu.update_pointer("left_hand", away, ahead, true); menu._hold.tick(0.1)
	menu.update_pointer("left_hand", at, ahead, true); menu._hold.tick(0.1)
	check(menu.holding() and is_equal_approx(menu._hold.elapsed, 1.6), "A slip off the button is forgiven and not counted")
	menu.refresh_file_selection(); menu.update_pointer("left_hand", at, ahead, true); menu._hold.tick(0.1)
	check(menu.holding(), "A redraw does not break it off")
	menu.update_pointer("left_hand", away, ahead, true)
	for i in 4: menu._hold.tick(0.1)
	check(not menu.holding() and platform.calls == 0, "Moving off does")
	menu.update_pointer("left_hand", at, ahead, true); menu.press_pointer("left_hand", at, ahead, true)
	menu._hold.tick(5.0); check(menu.holding() and platform.calls == 0, "A stutter does not pass for a hold")
	menu.cancel_pointer("left_hand"); check(not menu.holding(), "Losing the ray ends it")
	menu.press_held = func(_hand): return false
	menu.press_pointer("left_hand", at, ahead, true); menu._hold.tick(0.1)
	check(not menu.holding(), "A trigger that is up ends it, whoever missed the release"); menu.press_held = Callable()
	Press.on(menu, Actions.TRASH)
	check(platform.calls == 1 and platform.last.operation == "trash" and closed.size() == 1, "Held long enough it starts, once")
	fixture(files(1)); actions.toggle(menu.rows[0]); Press.on(menu, Actions.DELETE_FILE, 0.0)
	var before := platform.calls
	check(not says("Hold for"), "One file is not held")
	Press.on(menu, Actions.TRASH, 0.0); check(platform.calls == before + 1, "A click is enough for it")
	moved(); check(menu.rows.is_empty() and menu.status == "Moved to Deleted files" and actions.modal.is_empty(), "It is gone from the list")

func stopping() -> void:
	for discard in [true, false]:
		fixture(files(5)); ask_all()
		var before := platform.calls
		Press.on(menu, Actions.TRASH if discard else Actions.CONFIRM)
		var done := moved if discard else deleted
		done.call()
		check(platform.calls == before + 2 and says(("Moving" if discard else "Deleting") + " 2 of 5") and says("Stop"), "It goes file by file and says where it is")
		Press.on(menu, Actions.CANCEL, 0.0)
		check(actions.stopping and actions.modal == "delete" and says("Stopping…") and says("Hide"), "Stop waits for the file under way")
		done.call()
		check(platform.calls == before + 2 and actions.modal.is_empty() and actions.idle() and menu.rows.size() == 3, "Nothing is sent after it")
		check(actions.selected_rows().size() == 3 and menu.status.begins_with("Stopped · ") and menu.status.contains("2 items"), "The rest is still there and ticked: %s" % menu.status)
	fixture(files(3)); ask_all(); Press.on(menu, Actions.CONFIRM)
	menu.navigate_back(); check(actions.stopping and actions.modal == "delete", "The back button stops too")
	deleted(); check(menu.rows.size() == 2 and menu.status == "Stopped · File deleted", "And leaves the others")

func putting_aside() -> void:
	fixture([item("disc.iso"), item("a.mp4"), item("b.mp4"), item("empty.mp4", {"size": 0}), item("song.mp3", {"kind": "audio"})])
	ask_all()
	check(has(Actions.TRASH) and has(Actions.CONFIRM) and says("Delete permanently") and says("2 items cannot be moved there"), "Both ways are offered and what cannot be put aside is counted")
	var before := platform.calls
	Press.on(menu, Actions.TRASH); moved(); moved(); moved()
	check(platform.calls == before + 3 and actions.modal.is_empty(), "Only the others are moved, songs included")
	check(actions.selected_rows().map(func(row): return row.title) == ["disc.iso", "empty.mp4"] and menu.status == "3 items moved to Deleted files", "What stayed is still ticked")
	Press.on(menu, Actions.DELETE_FILE, 0.0)
	check(not has(Actions.TRASH) and has(Actions.CONFIRM), "For those there is only deleting")
	fixture([{"id": "/storage/emulated/0/Movies/sub", "title": "sub", "container": true, "delete_uri": DIR + "sub", "can_delete": true}])
	actions.toggle(menu.rows[0]); Press.on(menu, Actions.DELETE_FILE, 0.0)
	platform.respond({"state": "ready", "preview": true, "plan": "p", "files": 40, "folders": 2, "bytes": 5368709120})
	before = platform.calls
	check(says("40 files · 2 folders · 5.0 GB") and not has(Actions.TRASH) and says("Hold for"), "A folder tells what is in it and is held like many files")
	Press.on(menu, Actions.CONFIRM, 0.0); check(platform.calls == before, "A click does not delete it")
	Press.on(menu, Actions.CONFIRM); check(platform.calls == before + 1, "The hold does")

func failing() -> void:
	fixture(files(3)); ask_all(); Press.on(menu, Actions.CONFIRM)
	var before := platform.calls
	platform.respond({"state": "error", "error": "File is read-only"})
	check(platform.calls == before and actions.failed and says("000.mp4 · ") and says("Delete 2 items?"), "A file that refuses stops the batch, is named and steps out of the way")
	Press.on(menu, Actions.CONFIRM); check(platform.uris[platform.calls].ends_with("001.mp4"), "The next hold goes on with the others")
	deleted(); deleted()
	check(menu.rows.size() == 1 and actions.selected_rows().size() == 1 and menu.status == "2 items deleted", "It alone is left, ticked")
	fixture(files(2)); ask_all(); Press.on(menu, Actions.TRASH); before = platform.calls
	platform.respond({"state": "error", "source": "file_move", "error": Actions.Move.UNKNOWN})
	check(platform.calls == before and menu.status == Actions.Move.UNKNOWN and actions.deletions.size() == 1, "An unknown outcome stops too")
	Press.on(menu, Actions.TRASH, 0.0)
	check(platform.uris[platform.calls].ends_with("001.mp4"), "And that file is never sent again")
	platform.respond({"state": "error", "source": "file_move", "error": Actions.Move.UNKNOWN})
	check(actions.modal.is_empty() and actions.deletions.is_empty() and actions.selected_rows().size() == 2 and actions.idle(), "With none left the question closes")

func leaving() -> void:
	for discard in [true, false]:
		fixture(files(4)); ask_all(); Press.on(menu, Actions.TRASH if discard else Actions.CONFIRM)
		var before := platform.calls; var done := moved if discard else deleted
		menu.dismiss(); check(actions.modal.is_empty() and actions.background(), "Closing the library leaves the batch running")
		done.call(); check(platform.calls == before + 1, "It goes on by itself")
		menu.section = Menu.Section.LOCAL; menu._local_stack = [{"id": "/storage/emulated/0/Movies", "title": "Movies"}]
		menu.visible = true; menu.refresh()
		check(has(Actions.CHECK_STATUS), "The library shows it when opened again")
		Press.on(menu, Actions.CHECK_STATUS, 0.0); check(actions.modal == "delete" and says("Stop"), "From there it can be stopped")
		Press.on(menu, Actions.CANCEL, 0.0); done.call()
		check(platform.calls == before + 1 and not actions.background() and menu._local_entries.size() == 2, "And is")
	fixture(files(3)); ask_all(); Press.on(menu, Actions.TRASH)
	var sent := platform.calls
	actions.set_enabled(false); moved()
	check(platform.calls == sent and menu._local_entries.size() == 2 and not actions.background(), "Turning management off ends it")

func elsewhere() -> void:
	fixture(files(3, {"move_blocked": true})); ask_all()
	check(not has(Actions.TRASH) and says("Permanently deletes") and says("Hold for"), "On a drive there is only deleting for good")
	fixture([]); menu.section = Menu.Section.SMB; menu._smb_server = "nas"; menu._smb_path = "Share/Films"; menu._smb_entries = []
	for i in 3: menu._smb_entries.append(item("%d.mkv" % i, {"uri": "smb://nas/Share/Films/%d.mkv" % i, "move_scope": "s"}))
	menu.refresh(); ask_all(); var before := platform.calls
	check(has(Actions.TRASH), "A share can put files aside")
	Press.on(menu, Actions.TRASH); check(platform.calls == before + 1 and platform.last.move_scope == "s", "With what the share needs to know")
	moved(); moved(); moved(); check(menu._smb_entries.is_empty(), "All three went")
	menu._smb_path = "Share/Films/.thru3d_deleted"
	for i in 2: menu._smb_entries.append(item("%d.mkv" % i, {"uri": "smb://nas/Share/Films/.thru3d_deleted/%d.mkv" % i, "move_scope": "s"}))
	menu.refresh(); ask_all(); check(actions.deletions.size() == 2 and not has(Actions.TRASH) and has(Actions.CONFIRM), "What is in the bin can only be deleted")
	fixture([]); menu.section = Menu.Section.CLOUD; menu._cloud_stack = [{"id": "/account", "title": "115", "provider": "115_open"}]; menu._cloud_entries = []
	for i in 3: menu._cloud_entries.append(item("%d.mp4" % i, {"uri": "cloud://account/%d.mp4" % i, "cloud_id": str(i), "delete_effect": "recycle"}))
	menu._cloud_page = 0; menu._cloud_offsets.assign([0]); menu._cloud_next = 48; menu.cloud_pagination.mode = "paged"; menu.refresh()
	actions.toggle(menu.rows[0]); check(says("Select this page"), "A page of a cloud folder does not claim to be all of it")
	menu.cloud_pagination.mode = "partial"; menu._draw(); check(says("Select loaded"), "Nor does a list still being read")
	menu.cloud_pagination.mode = "paged"; menu._draw()
	Press.on(menu, Actions.SELECT_ALL, 0.0); Press.on(menu, Actions.DELETE_FILE, 0.0)
	check(actions.deletions.size() == 3 and not has(Actions.TRASH) and says("cloud recycle bin") and says("Hold for"), "The cloud's own bin is used, after the hold")

func many() -> void:
	fixture(files(1500)); var from := Time.get_ticks_usec()
	actions.toggle(menu.rows[0]); Press.on(menu, Actions.SELECT_ALL, 0.0)
	var ticking := Time.get_ticks_usec() - from
	check(actions.selected_rows().size() == 1500, "A long folder is ticked whole")
	Press.on(menu, Actions.DELETE_FILE, 0.0); Press.on(menu, Actions.TRASH)
	from = Time.get_ticks_usec()
	for i in 20: moved()
	var each := (Time.get_ticks_usec() - from) / 20000.0
	print("1500 files: ticked in %.0f ms, %.1f ms of menu work per file" % [ticking / 1000.0, each])
	check(actions._rows_moved, "The folder is not gone through again for every file")
	Press.on(menu, Actions.CANCEL, 0.0); moved()
	check(menu.rows.size() == 1479 and actions.selected_rows().size() == 1479, "What is left is still ticked, row for row")
