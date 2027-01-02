extends SceneTree
## Other 115 folders stay readable while a deletion is under way (user report, 2027-01-02).
const Menu := preload("res://scripts/modern_ui/library.gd")
const Actions := preload("res://scripts/library_file_actions.gd")
const Press := preload("res://tests/hold_press.gd")
var checks := 0
var failures: Array[String] = []
var menu: Node3D
var platform: Platform

class Platform extends Object:
	signal media_list(id: int, payload: String)
	var pages := {} # Request ID -> what was asked.
	var deletes := {} # Request ID -> uri.
	var last := 0
	func media_cloud_page_options(path: String, offset: int, force: bool, order: String, folder: String, size: int, _subtitles: bool) -> int:
		last += 1; pages[last] = {"path": path, "offset": offset, "force": force, "order": order, "folder": folder, "page_size": size}
		return last
	func media_cloud_cancel(id: int) -> void: pages.erase(id)
	func media_file_management_enabled(_value: bool) -> void: pass
	func media_file_delete(json: String) -> int:
		last += 1; deletes[last] = JSON.parse_string(json).uri
		return last
	func media_file_delete_prepare(json: String) -> int: return media_file_delete(json)
	func media_file_delete_status(json: String) -> int: return media_file_delete(json)
	func account_list(_kind: String) -> String: return "[]"
	func deleted(more: Dictionary = {}) -> void:
		var id: int = deletes.keys().back(); var uri: String = deletes[id]; deletes.erase(id)
		media_list.emit(id, JSON.stringify({"state": "ready", "deleted": true, "uri": uri}.merged(more, true)))
	func listed(entries: Array, more: Dictionary = {}) -> void:
		var id: int = pages.keys().back(); var asked: Dictionary = pages[id]; pages.erase(id)
		media_list.emit(id, JSON.stringify({"state": "ready", "path": asked.path, "offset": asked.offset, "order": asked.order, "page_size": asked.page_size,
			"raw_count": entries.size(), "raw_ids": entries.map(func(entry): return entry.cloud_id), "entries": entries, "total": entries.size(), "next_offset": -1}.merged(more, true)))

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("_run")

func films(folder: String, count: int) -> Array:
	var result := []
	for i in count:
		result.append({"id": "/account/%s/%03d.mp4" % [folder, i], "title": "%s %03d.mp4" % [folder, i], "uri": "cloud://account/%s/%03d.mp4" % [folder, i],
			"cloud_id": "%d%04d" % [folder.hash() % 1000 + 1, i], "kind": "video", "size": 1000, "modified": 100, "can_delete": true, "delete_effect": "recycle"})
	return result

func open(folder: String) -> void:
	menu._cloud_stack.resize(1); menu._cloud_stack.append({"id": "/account/" + folder, "title": folder, "cloud_id": str(folder.hash() % 1000 + 1)})
	menu.scroll = 0.0; menu._load_cloud(); menu.refresh()

func settle() -> void:
	for i in 200:
		menu.cloud_pagination.tick()
		if menu.cloud_pagination.batch.is_empty(): return

func titles() -> Array: return menu.rows.map(func(row): return row.title)

func begin(count: int) -> void:
	menu.file_actions.pending = 0; menu.file_actions.batch_running = false; menu.file_actions.reset(); menu.file_actions.set_enabled(true)
	platform.pages.clear(); platform.deletes.clear()
	open("A"); platform.listed(films("A", count)); settle()
	menu.file_actions.toggle(menu.rows[0])
	if count > 1: Press.on(menu, Actions.SELECT_ALL, 0.0)
	Press.on(menu, Actions.DELETE_FILE, 0.0); Press.on(menu, Actions.CONFIRM)
	check(platform.deletes.size() == 1 and menu.file_actions.batch_running, "The deletion of %d files is under way" % count)
	menu.file_actions.modal = ""; menu.refresh()

func _run() -> void:
	platform = Platform.new(); menu = Menu.new()
	menu.ui_prefs.layout = "modern" if OS.get_cmdline_user_args().has("modern") else "classic"
	menu.I18n.use("en"); root.add_child(menu); menu.attach_platform(platform); menu.set_process(false)
	menu.cloud_pagination.preferences.path = "user://test-cloud-delete-%d.cfg" % Time.get_ticks_usec()
	menu.section = Menu.Section.CLOUD; menu.view_mode = "list"; menu.visible = true
	menu._cloud_stack = [{"id": "/account", "title": "115", "provider": "115_client"}]
	for size in [5, 64, 65, 200]: browsing(size)
	returning(); waiting(); all_rows()
	menu.queue_free(); await process_frame; platform.free()
	print("Browsing during a cloud deletion: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

## A file of folder A goes at every point of opening folder B.
func browsing(size: int) -> void:
	var expected: Array = films("B", size).map(func(entry): return entry.title)
	begin(6); open("B"); platform.deleted(); platform.listed(films("B", size)); settle()
	check(titles() == expected, "%d files: one deleted while the folder is read (%d shown)" % [size, menu.rows.size()])
	platform.deleted(); menu.refresh()
	check(titles() == expected, "%d files: one deleted while it is shown (%d shown)" % [size, menu.rows.size()])
	open("C"); platform.listed(films("C", size)); menu.cloud_pagination.tick(); platform.deleted(); settle(); menu.refresh()
	check(titles() == films("C", size).map(func(entry): return entry.title), "%d files: one deleted while its rows are made (%d shown)" % [size, menu.rows.size()])

## Back in the folder the files go from, while its rows are made.
func returning() -> void:
	begin(200); open("B"); platform.listed(films("B", 3)); settle()
	open("A"); platform.listed(films("A", 200)); menu.cloud_pagination.tick(); platform.deleted(); settle(); menu.refresh()
	check(titles() == films("A", 200).slice(1).map(func(entry): return entry.title), "Only the deleted file is missing (%d shown)" % menu.rows.size())

## The list says why it has nothing yet. Measured on a real account: about five seconds for every folder.
func waiting() -> void:
	const WAIT := "Still deleting the files you selected. This folder opens in a few seconds."
	var notes := func() -> Array: return (menu._labels if menu.compact else menu._list.get_children()).filter(func(node): return node is Label3D and node.text == menu.I18n.t(WAIT))
	var says := func() -> bool: return notes.call().size() == 1
	begin(6); open("B")
	check(says.call(), "A folder waiting for a deletion says so")
	for language in menu.I18n.ids():
		menu.I18n.use(language); menu.refresh()
		check(says.call(), "The whole sentence fits in %s" % language)
		if says.call(): check(notes.call()[0].get_aabb().size.x < 1.2, "It stays within the board in %s (%.2f)" % [language, notes.call()[0].get_aabb().size.x])
	menu.I18n.use("en"); menu.refresh()
	platform.deleted(); check(says.call() and menu._cloud_busy and platform.pages.size() == 1, "It stays while the next file goes, and the folder is asked for once")
	platform.listed(films("B", 3)); settle(); menu.refresh()
	check(not says.call() and menu.rows.size() == 3, "The files take its place")
	open("C"); platform.listed([]); settle(); menu.refresh()
	check(not says.call() and menu.status.is_empty() and not menu.cloud_error.shows_notice(), "A folder that is empty is shown as empty")
	menu._cloud_stack = [{"id": "/other", "title": "115", "provider": "115_open"}, {"id": "/other/B", "title": "B", "cloud_id": "7"}]
	menu._load_cloud(); menu.refresh()
	check(menu._cloud_busy and not says.call(), "Another account does not wait for it")
	menu._cloud_stack = [{"id": "/account", "title": "115", "provider": "115_client"}]
	begin(1); open("B"); menu.compact = true; menu.refresh()
	check(says.call(), "The list beside the player says it too")
	menu.compact = false; menu.refresh(); platform.deleted(); menu.refresh()
	check(menu._cloud_busy and not says.call(), "With the last file gone it is an ordinary wait")
	platform.listed(films("B", 3)); settle()
	open("C"); check(menu._cloud_busy and not says.call(), "Without a deletion opening looks as before")
	platform.listed(films("C", 3)); settle()

## "Load all" keeps every batch while files go elsewhere and in it.
func all_rows() -> void:
	begin(6); open("B"); platform.listed(films("B", 3)); settle()
	menu.cloud_pagination.start_all()
	var all := films("B", 400)
	platform.listed(all.slice(0, 200), {"total": 400, "next_offset": 200}); menu.cloud_pagination.tick(); platform.deleted(); settle()
	menu.cloud_pagination.queue_at = 0; menu.cloud_pagination.tick()
	platform.listed(all.slice(200), {"total": 400}); menu.cloud_pagination.tick(); platform.deleted(); settle(); menu.refresh()
	check(titles() == all.map(func(entry): return entry.title) and menu.cloud_pagination.mode == "all", "All 400 are listed (%d shown, %s)" % [menu.rows.size(), menu.cloud_pagination.mode])
