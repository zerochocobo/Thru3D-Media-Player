extends SceneTree
## The local media library: its entry in Local files after the experience content, the flat list
## read like a folder, its folders page, the folder picker with ticks and a bottom Add button, the
## media-server view and back, localized titles and seek-bar stills for file:// videos.
const Menu := preload("res://scripts/modern_ui/library.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Local := preload("res://scripts/local_media_library.gd")
const I18n := preload("res://scripts/i18n.gd")
const Pages := preload("res://scripts/local_library_pages.gd")
const Pictures := preload("res://scripts/timeline_point_pictures.gd")
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func _initialize() -> void: call_deferred("_run")

## Local storage reads are recorded and answered by the test.
class LocalPlatform extends Fixture.Platform:
	signal archive_ready(id: int, payload: String)
	var volumes := []
	func archive_open(uri: String, title: String, _password: String, _persist: bool) -> int:
		volumes.append([uri, title])
		return 42
	func archive_close(_id: String) -> void: pass
	var browses := {}
	var lost := [] # files internal storage no longer holds
	func media_local_library_gone(uri: String) -> bool: return uri in lost
	func media_local_browse(path: String) -> int:
		next += 1; browses[next] = path; return next
	func reply(id: int, data: Dictionary) -> void:
		media_list.emit(id, JSON.stringify(data.merged({"source": "medialib", "server_id": "local", "state": "ready"})))
	func progress(scan: Dictionary) -> void:
		media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_scan", "scan": scan}))
	func finish(outcome: String, files := 2, unavailable := 0) -> void:
		media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_scan_end",
			"outcome": outcome, "files": files, "unavailable": unavailable}))
	func listing(id: int, entries: Array, library: Dictionary, all_files := true) -> void:
		media_list.emit(id, JSON.stringify({"source": "local", "state": "ready", "path": browses[id], "entries": entries,
			"all_files": all_files, "volumes": [], "library": library}))

func last_browse(platform: LocalPlatform) -> int:
	var found := -1
	for id in platform.browses: found = maxi(found, int(id))
	return found

func request_id(platform: LocalPlatform, action_name: String) -> int:
	var found := -1
	for id in platform.requests:
		if platform.requests[id].get("action") == action_name: found = maxi(found, int(id))
	return found

func row(menu: Node, key: String) -> Dictionary:
	for item in menu.rows:
		if item.has(key): return item
	return {}

func has_button(menu: Node, target: int) -> bool:
	return menu._buttons.any(func(button): return button.target == target)

func button(menu: Node, target: int) -> Dictionary:
	for item in menu._buttons:
		if item.target == target: return item
	return {}

func click_refresh(menu: Node) -> void:
	var item := button(menu, Menu.REFRESH)
	check(not item.is_empty(), "Refresh is in the header")
	if item.is_empty(): return
	var node: Node3D = item.node
	var origin := node.to_global(Vector3(0, 0, 0.4))
	var direction := -node.global_basis.z.normalized()
	var hit: Dictionary = menu.ray_hit(origin, direction)
	check(hit.get("target") == Menu.REFRESH and hit.get("enabled", false), "Refresh is reachable with a ray")
	menu.press_pointer("right_hand", origin, direction, true)
	menu.release_pointer("right_hand", origin, direction, true)

func feedback(menu: Node) -> String:
	var label: Label3D = menu.local_library._update_label
	return label.text if is_instance_valid(label) and label.is_visible_in_tree() else ""

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := LocalPlatform.new()
	var menu := Menu.new()
	if OS.get_cmdline_user_args().has("modern"): menu.ui_prefs.layout = "modern"
	root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu.local_library.mode_path = "user://tests/local_library_mode.cfg"
	DirAccess.remove_absolute(ProjectSettings.globalize_path(menu.local_library.mode_path))
	menu._activate(Menu.NAV_BASE + Menu.Section.LOCAL)
	var root_browse := last_browse(platform)
	platform.listing(root_browse, [{"id": "/storage/emulated/0", "title": "Internal", "volume": true, "container": true}], {})
	var titles: Array = menu.rows.map(func(item): return str(item.title))
	var entry := row(menu, "local_library_open")
	check(not entry.is_empty() and titles.find("Local media library") == 1, "The library sits right after the experience content")
	check(titles.has("Internal"), "The storage volumes stay listed as before")
	check(menu._tips.values().has(I18n.t("Scan chosen local folders for all your media")), "Pointing at the entry says what it does")
	check(menu._tips.get(Menu.REFRESH) == "Refresh", "Ordinary storage keeps the ordinary refresh")
	click_refresh(menu)
	check(last_browse(platform) > root_browse and request_id(platform, "local_scan") < 0, "Refreshing storage does not scan the library")

	# The flat list is read like a folder, through the same storage read.
	menu._choose(entry)
	var list := last_browse(platform)
	check(menu.section == Menu.Section.LOCAL and platform.browses[list] == Pages.ALL, "Opening it reads the flat list in Local files")
	var comic := {"id": "/s/Vol 2.CBZ", "title": "Vol 2.CBZ", "uri": "file:///s/Vol%202.CBZ", "kind": "book", "size": 9, "modified": 50}
	platform.listing(list, [
		comic,
		{"id": "/s/a.mp4", "title": "a.mp4", "uri": "file:///s/a.mp4", "kind": "video", "size": 10, "modified": 100, "can_delete": true},
		{"id": "/s/b.jpg", "title": "b.jpg", "uri": "file:///s/b.jpg", "kind": "image", "size": 5, "modified": 300, "can_delete": true},
		{"id": "/s/c.flac", "title": "c.flac", "uri": "file:///s/c.flac", "kind": "audio", "size": 7, "modified": 200, "can_delete": true}],
		{"built": 1, "locations": 2, "scan": {"phase": "discover", "found": 4}})
	check(menu.rows.size() == 4 and str(menu.rows[0].title) == "b.jpg", "Files are listed newest first")
	check(feedback(menu) == "Updating… 4 found" and not button(menu, Menu.REFRESH).enabled, "The header shows an existing update")
	check(has_button(menu, Pages.SETTINGS_BUTTON) and has_button(menu, Pages.SERVER_MODE), "The list has its folders and media-server buttons")
	var tools: Array = menu._buttons.filter(func(item): return is_equal_approx(item.rect.get_center().y, menu._tools_y()))
	var lefts: Array = tools.map(func(item): return item.rect.position.x)
	check(not tools.is_empty() and button(menu, Pages.SERVER_MODE).rect.position.x == lefts.min(), "The view switch is the first of the tools on the right")
	check(menu.file_actions.folder() and menu.browser_content(), "Selection, delete and sorting work as in any folder")
	menu.media_filter = Menu.BOOK_FILTER
	menu.refresh()
	check(menu.rows.size() == 1 and menu.rows[0].kind == "book", "Flat Books includes a comic volume")
	if not menu.rows.is_empty(): menu._choose(menu.rows[0])
	check(platform.volumes == [[comic.uri, comic.title]], "Flat Books sends the original comic to the archive reader")
	menu.archives.accept_result(42, JSON.stringify({"state":"ready", "session":"issue", "entries":[{"path":"1.jpg","kind":"image","uri":"comic://issue/1"}]}))
	menu.archives.tick()
	check(menu.archives.browsing and menu.rows.size() == 1 and menu.rows[0].kind == "image", "The Books filter does not hide pages inside a comic")
	menu.archives.close()
	check(menu.media_filter == Menu.BOOK_FILTER, "Back restores the Books filter")
	menu.media_filter = 0
	menu.refresh()
	platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_scan_end", "outcome": "done"}))
	check(last_browse(platform) > list and feedback(menu) == "Library updated", "A finished update reads the list again")
	# An update the library started by itself on entering only brings the new list.
	var before_quiet := last_browse(platform)
	platform.listing(before_quiet, [{"id": "/s/a.mp4", "title": "a.mp4", "uri": "file:///s/a.mp4", "kind": "video", "size": 10, "modified": 100},
		{"id": "/s/b.jpg", "title": "b.jpg", "uri": "file:///s/b.jpg", "kind": "image", "size": 5, "modified": 300}], {"built": 1, "locations": 2})
	platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_scan_end", "outcome": "done", "quiet": true}))
	check(last_browse(platform) > before_quiet and menu.status != "Library updated", "A quiet update reads the list again")
	platform.listing(last_browse(platform), [{"id": "/s/a.mp4", "title": "a.mp4", "uri": "file:///s/a.mp4", "kind": "video", "size": 10, "modified": 100},
		{"id": "/s/b.jpg", "title": "b.jpg", "uri": "file:///s/b.jpg", "kind": "image", "size": 5, "modified": 300}], {"built": 1, "locations": 2})
	check(menu.status.is_empty() and menu.rows.size() == 2, "The new list arrives without a word")
	var old_list := last_browse(platform)
	check(menu._tips.get(Menu.REFRESH) == "Update library", "Refresh names the scan on the flat list")
	click_refresh(menu)
	var scan := request_id(platform, "local_scan")
	check(scan > old_list and last_browse(platform) == old_list and platform.requests[scan].server_id == "local", "Refresh asks for a real scan before reading the list")
	check(not button(menu, Menu.REFRESH).enabled and feedback(menu) == "Updating… 0 found", "Feedback is immediate")
	menu._activate(Menu.REFRESH)
	check(request_id(platform, "local_scan") == scan, "Repeated presses before acknowledgement do not submit again")
	var label: Label3D = menu.local_library._update_label
	platform.progress({"phase": "discover", "found": 27})
	platform.reply(scan, {"scan": {"phase": "discover", "found": 0}})
	check(feedback(menu) == "Updating… 27 found", "A delayed acknowledgement cannot roll progress back")
	platform.progress({"phase": "organize", "organized": 6, "total": 23})
	check(feedback(menu) == "Organizing… 6/23" and label == menu.local_library._update_label, "Live counts change without rebuilding the page")
	Local.set_playing(platform, true); menu.local_library.tick()
	check(feedback(menu) == "Paused while playing", "Waiting for playback is explicit")
	Local.set_playing(platform, false); menu.local_library.tick()
	check(feedback(menu) == "Organizing… 6/23", "Progress comes back after playback")
	platform.finish("done")
	check(last_browse(platform) > scan and button(menu, Menu.REFRESH).enabled, "The scan unlocks and reloads the list")
	platform.listing(last_browse(platform), menu._local_entries, {"built": 2, "locations": 2})
	check(feedback(menu) == "Library updated · 2 files", "The result survives the listing reply")
	menu.local_library._result_until = 0; menu.local_library.tick()
	check(feedback(menu).is_empty(), "The result clears without another request")
	menu.set_compact(true)
	click_refresh(menu)
	scan = request_id(platform, "local_scan")
	platform.finish("failed")
	platform.reply(scan, {"scan": {"found": 2}})
	check(feedback(menu) == "Library update failed" and button(menu, Menu.REFRESH).enabled, "A late reply cannot revive a failed scan in compact mode")
	menu.set_compact(false)
	# A file deleted outside the app: pressing it says so, opens nothing and takes it off the list.
	var started := []; menu.chosen.connect(func(uri, _title): started.append(uri))
	platform.lost = ["file:///s/a.mp4"]
	var listed := last_browse(platform)
	menu._choose(menu.rows.filter(func(item): return str(item.title) == "a.mp4")[0])
	var forget := request_id(platform, "local_forget")
	check(started.is_empty() and menu.visible and menu.status == "The file is no longer where it was", "A file that is gone is not opened")
	check(forget > 0 and platform.requests[forget].uri == "file:///s/a.mp4", "It is taken off the library")
	platform.reply(forget, {"uri": "file:///s/a.mp4", "removed": true})
	check(last_browse(platform) > listed, "The list is read again without it")
	platform.listing(last_browse(platform), [{"id": "/s/b.jpg", "title": "b.jpg", "uri": "file:///s/b.jpg", "kind": "image", "size": 5, "modified": 300}], {"built": 1, "locations": 2})
	check(menu.rows.size() == 1 and menu.status == "The file is no longer where it was", "The reason stays once the list has arrived")
	platform.lost = []

	# The folders page.
	menu._activate(Pages.SETTINGS_BUTTON)
	var status := request_id(platform, "local_status")
	check(menu.local_library.page() and status > 0 and not menu._grid(), "The folders page is a list of its own")
	platform.reply(status, {"all_files": true, "chosen": [{"path": "/storage/emulated/0/Movies", "name": "Movies", "state": "ok", "files": 12}], "local": {"built": 1}})
	check(str(row(menu, "library_confirm").detail) == "12 files" and not row(menu, "library_add").is_empty(), "Chosen folders show their counts; Add folder below")
	check(not menu.browser_content() and not menu.file_actions.folder(), "No file tools on the folders page")
	check(row(menu, "library_covers").is_empty(), "No covers row before native code reports them")
	menu._choose(row(menu, "library_scan"))
	check(not row(menu, "library_cancel").is_empty(), "The folders page can still stop the update")
	menu._choose(row(menu, "library_cancel"))
	var cancel := request_id(platform, "local_cancel")
	platform.finish("cancelled")
	platform.reply(cancel, {"scan": {"found": 2}})
	check(not row(menu, "library_scan").is_empty(), "A late stop reply cannot put the library back in the running state")

	# The background covers: progress, stop and continue, the pause during playback.
	var covers_event := func(state: String, done: int, total: int) -> void:
		platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_covers", "covers": {"state": state, "done": done, "total": total, "generated": maxi(0, done - 7)}}))
	covers_event.call("running", 40, 120)
	var covers_row := row(menu, "library_covers")
	check(not covers_row.is_empty() and covers_row.library_covers == false and "40/120" in str(covers_row.detail), "A running pass shows its progress and stops when chosen")
	check("33 covers generated" in str(covers_row.detail), "Processing a file and generating a cover are different counts")
	var cover_label: Label3D = menu.local_library._cover_label
	covers_event.call("paused", 41, 120)
	check(I18n.t("Paused while playing") in str(row(menu, "library_covers").detail), "Playback shows as paused")
	check(is_instance_valid(cover_label) and cover_label == menu.local_library._cover_label and "34 covers generated" in cover_label.text, "Live counts update in place without replacing the folders page")
	menu._choose(row(menu, "library_covers"))
	var stop := request_id(platform, "local_covers")
	check(stop > 0 and platform.requests[stop].run == false and row(menu, "library_covers").library_covers == true, "Stopping asks native code and turns the row into Continue at once")
	platform.reply(stop, {"all_files": true, "chosen": [{"path": "/storage/emulated/0/Movies", "name": "Movies", "state": "ok", "files": 12}], "local": {"built": 1},
		"covers": {"state": "stopped", "done": 41, "total": 120}})
	menu._choose(row(menu, "library_covers"))
	var resume := request_id(platform, "local_covers")
	check(resume > stop and platform.requests[resume].run == true, "Continue asks native code to go on")
	covers_event.call("done", 120, 120)
	covers_row = row(menu, "library_covers")
	check(covers_row.is_empty() and row(menu, "cover_status").get("title") == I18n.t("Cover processing complete"), "Finished covers show a plain row")
	check(row(menu, "cover_status").get("detail") == "Processed 120/120 · 113 covers generated", "The last seven misses aren't claimed as pictures")
	covers_event.call("done", 0, 0)
	check(row(menu, "cover_status").is_empty(), "A library with nothing to cover has no covers row")

	# The picker: rows open folders, ticks on the right choose them, Add at the bottom.
	menu._choose(row(menu, "library_add"))
	var folders := request_id(platform, "local_folders")
	check(menu.local_library.picking() and platform.requests[folders].path == "", "Add folder starts at the storage roots")
	platform.reply(folders, {"path": "", "folders": [{"path": "/storage/emulated/0", "name": "Internal"}], "all_files": true})
	menu._choose(row(menu, "library_folder"))
	folders = request_id(platform, "local_folders")
	check(platform.requests[folders].path == "/storage/emulated/0", "A row opens its folder")
	platform.reply(folders, {"path": "/storage/emulated/0", "folders": [{"path": "/storage/emulated/0/Movies", "name": "Movies"}, {"path": "/storage/emulated/0/Music", "name": "Music"}], "all_files": true})
	menu.refresh()
	var ticks: Array = menu._buttons.filter(func(button): return button.target >= Pages.TICK and button.target < Pages.TICK + 1000)
	check(ticks.size() == 2 and not ticks[0].enabled and ticks[1].enabled, "Each folder has a tick; one already chosen cannot be unticked")
	var add: Array = menu._buttons.filter(func(button): return button.target == Pages.PICK_ADD)
	check(add.size() == 1 and not add[0].enabled and has_button(menu, Pages.PICK_CANCEL), "Add stays off until something is ticked")
	menu._activate(ticks[1].target)
	add = menu._buttons.filter(func(button): return button.target == Pages.PICK_ADD)
	check(menu.local_library.ticked.has("/storage/emulated/0/Music") and add[0].enabled, "Ticking a folder enables Add")
	menu._activate(Pages.PICK_ADD)
	var save := request_id(platform, "local_locations")
	check(platform.requests[save].paths == ["/storage/emulated/0/Movies", "/storage/emulated/0/Music"] and menu._local_path() == Pages.SETTINGS, "Add saves the folders and returns to the folders page")
	platform.reply(save, {"all_files": true, "chosen": [{"path": "/storage/emulated/0/Movies", "name": "Movies", "state": "ok"}, {"path": "/storage/emulated/0/Music", "name": "Music"}], "local": {"built": 1}})
	check(request_id(platform, "local_scan") > save, "Adding a folder starts an update")
	platform.finish("done")

	# Removing a folder asks first.
	menu._choose(row(menu, "library_confirm"))
	check(not row(menu, "library_remove").is_empty(), "Removing a folder needs a second press")

	# Back walks out to the flat list, then to the storage root.
	menu._activate(Menu.BACK)
	check(menu._local_path() == Pages.ALL, "Back from the folders page returns to the list")

	# The media-server view and back.
	menu._activate(Pages.SERVER_MODE)
	var b: RefCounted = menu.server_browser
	check(menu.section == Menu.Section.MEDIA_SERVER and str(b.server.id) == "local", "The media-server view opens from the list")
	var home := request_id(platform, "home")
	check(home > 0 and platform.requests[home].has("recent"), "The home request carries recently opened files")
	platform.answer(home, {"capabilities": Local.server_entry().capabilities, "total": 1, "library_id": "", "local": {"built": 1},
		"libraries": [{"id": "lib-movies", "title": "Movies", "local_library": "movies", "container": true}], "recent_opened": []})
	platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_scan_end", "outcome": "done", "quiet": true}))
	var refreshed := request_id(platform, "home")
	check(refreshed > home and b.view == "home", "A quiet update brings the home page again")
	platform.answer(refreshed, {"capabilities": Local.server_entry().capabilities, "total": 2, "library_id": "", "local": {"built": 2},
		"libraries": [{"id": "lib-movies", "title": "Movies", "local_library": "movies", "container": true}],
		"recent_opened": [{"id": "v-9", "kind": "video", "title": "Gone", "uri": "file:///s/gone.mp4", "container": false}]})
	check(menu.status != "Library updated" and not b.busy, "Nothing is said about it")
	# The page scrolled to its newest rows stays there while it is read again.
	var newest := range(5).map(func(i): return {"library": {"id": "lib-%d" % i, "title": "L%d" % i, "container": true},
		"items": range(8).map(func(k): return {"id": "n-%d-%d" % [i, k], "kind": "video", "title": "N", "uri": "file:///s/n%d-%d.mp4" % [i, k], "container": false})})
	platform.answer(request_id(platform, "home_latest"), {"latest": newest})
	var page: RefCounted = b.gallery.home_page
	page.scroll_to(page.max_scroll()); page.settle()
	var scrolled: float = page.scroll_target
	platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_scan_end", "outcome": "done", "quiet": true}))
	var latest_before := request_id(platform, "home_latest")
	platform.answer(request_id(platform, "home"), {"capabilities": Local.server_entry().capabilities, "total": 2, "library_id": "", "local": {"built": 3},
		"libraries": [{"id": "lib-movies", "title": "Movies", "local_library": "movies", "container": true}],
		"recent_opened": [{"id": "v-9", "kind": "video", "title": "Gone", "uri": "file:///s/gone.mp4", "container": false}]})
	check(scrolled > 0.1 and is_equal_approx(page.scroll_target, scrolled), "A quiet update keeps the home page where it was")
	check(request_id(platform, "home_latest") > latest_before, "The newest rows are read again too")
	newest[0]["items"].pop_back()
	platform.answer(request_id(platform, "home_latest"), {"latest": newest})
	check(b.home_data.latest[0]["items"].size() == 7 and is_equal_approx(page.scroll_target, scrolled), "The new rows replace them in place")
	# A film that is gone: pressing Play on its page goes back and takes it off every row.
	platform.lost = ["file:///s/gone.mp4"]
	b.home_data["latest"] = [{"library": {"id": "lib-movies", "title": "Movies"}, "items": [{"id": "v-9", "kind": "video", "uri": "file:///s/gone.mp4"}]}]
	b._remember(); b.view = "detail"; b.detail = {"id": "v-9", "title": "Gone", "uri": "file:///s/gone.mp4"}
	b._play({"id": "v-9", "kind": "video", "title": "Gone", "uri": "file:///s/gone.mp4"}, -1, false)
	check(started.is_empty() and menu.status == "The file is no longer where it was", "A film that is gone is not opened")
	platform.reply(request_id(platform, "local_forget"), {"uri": "file:///s/gone.mp4", "removed": true})
	check(b.view == "home" and b.home_data.recent_opened.is_empty() and b.home_data.latest[0]["items"].is_empty(), "It leaves the pages")
	check(menu.status == "The file is no longer where it was", "The reason stays")
	platform.lost = []
	b.view = "options"
	var options: Array = b.rows()
	check(options.any(func(item): return item.has("local_settings")), "Options offer the library folders")
	# Pictures, songs and books open straight away: a song in the music player with the menu kept,
	# a book by its file name in the reading mode, a picture paging through its "Latest" row.
	b.view = "home"
	var songs := []; menu.directory_song_requested.connect(func(uri, title): songs.append([uri, title]))
	var opened := []; menu.chosen.connect(func(uri, title): opened.append([uri, title]))
	var song := {"id": "i-1", "kind": "audio", "title": "01 Intro", "basename": "01 Intro.mp3", "uri": "file:///m/01%20Intro.mp3", "container": false}
	b.choose(b._node_row(song))
	check(songs == [["file:///m/01%20Intro.mp3", "01 Intro"]] and menu.visible and b.view == "home", "A song plays in the music player and the page stays")
	var picture := {"id": "i-2", "kind": "image", "title": "hill.jpg", "basename": "hill.jpg", "uri": "file:///p/hill.jpg", "container": false}
	b.home_data["latest"] = [{"library": {"id": "lib-photos", "title": "Photos"}, "items": [picture, picture.merged({"id": "i-3", "uri": "file:///p/beach.jpg"}, true)]}]
	b.entries = [{"kind": "image", "uri": "file:///elsewhere.jpg"}]
	check(b.image_entries().map(func(item): return item.uri) == ["file:///p/hill.jpg", "file:///p/beach.jpg"], "A picture on the home page pages through its row")
	menu.toggle(); b.view = "home"
	var volume := {"id": "i-5", "kind": "book", "title": "Vol.10", "basename": "Vol.10.cbr", "uri": "file:///b/Vol.10.cbr", "container": false}
	menu._choose(b._node_row(volume))
	check(platform.volumes.back() == [volume.uri, volume.basename], "Clicking a server comic passes its full filename to the archive bridge")
	menu.archives.close()
	b.choose(b._node_row(volume))
	check(opened.back() == [volume.uri, volume.basename] and menu.archives.named(volume.uri, volume.basename), "Server Books preserves the comic extension for the archive reader")
	# One deleted since it was listed says so and nothing opens (2026-12-30).
	menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER; b.view = "home"
	var tried := platform.volumes.size()
	for lost in [volume, volume.merged({"id": "i-6", "kind": "pdf", "basename": "Gone.pdf", "uri": "file:///b/Gone.pdf"}, true)]:
		platform.lost = [lost.uri]; menu.status = ""
		menu._choose(b._node_row(lost))
		check(menu.status == "The file is no longer where it was" and platform.volumes.size() == tried and not menu.archives.browsing and menu.visible,
			"A deleted book says so in the server view: " + lost.basename)
	platform.lost = []
	b.view = "home"
	var novel := {"id": "i-4", "kind": "pdf", "title": "Vol.2", "basename": "Vol.2.pdf", "uri": "file:///b/Vol.2.pdf", "container": false}
	b.choose(b._node_row(novel))
	check(opened.back() == ["file:///b/Vol.2.pdf", "Vol.2.pdf"] and menu.collections.selected_entry.kind == "book" and not menu.visible, "A PDF from the books opens as a book by its file name")
	menu.toggle(); menu.section = Menu.Section.MEDIA_SERVER; b.view = "home"; b.home_data.erase("latest"); b.entries = []
	check(menu.local_library.saved_mode() == "server", "The media-server view is remembered")
	b.view = "home"; b.back()
	check(menu.section == Menu.Section.LOCAL and not menu.local_library.inside(), "Back from the media-server home returns to Local files, where the entry is")
	# Media servers from the side list then shows the server list, not a library page without its
	# server, where every press went nowhere (2026-12-04).
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	check(b.server.is_empty() and b.view == "servers" and request_id(platform, "servers") > 0, "Media servers shows its servers after the library")
	menu._activate(Menu.NAV_BASE + Menu.Section.LOCAL)
	platform.listing(last_browse(platform), [{"id": "/storage/emulated/0", "title": "Internal", "volume": true, "container": true}], {})

	# The entry opens the view used last.
	menu._choose(row(menu, "local_library_open"))
	check(menu.section == Menu.Section.MEDIA_SERVER and str(b.server.get("id", "")) == "local" and b.view == "home", "The entry opens the media-server view used last")
	var home_again := request_id(platform, "home")
	platform.answer(home_again, {"capabilities": Local.server_entry().capabilities, "total": 1, "library_id": "", "local": {"built": 1},
		"libraries": [{"id": "lib-movies", "title": "Movies", "local_library": "movies", "container": true}], "recent_opened": []})
	menu.refresh()
	check(has_button(menu, Local.FILES) and has_button(menu, Local.FOLDERS), "The media-server view has the list switch and the folders button")
	check(button(menu, Local.FILES).rect.position.x < button(menu, Local.FOLDERS).rect.position.x and button(menu, Local.FOLDERS).rect.position.x < button(menu, b.ACTION + 2).rect.position.x,
		"Both stand left of the search button, the switch first")
	# Adjacent tools in the modern tray share an edge.
	var gap: float = button(menu, Menu.REFRESH).rect.position.x - button(menu, Local.FOLDERS).rect.end.x
	check(menu._tips.get(Menu.REFRESH) == "Update library" and (gap > 0 or (menu._modern_page() and is_zero_approx(gap))), "The local server has the same update tool after Folders")
	click_refresh(menu)
	scan = request_id(platform, "local_scan")
	check(scan > home_again and request_id(platform, "home") == home_again, "The local server scans instead of reopening Home")
	platform.progress({"phase": "discover", "found": 11})
	check(feedback(menu) == "Updating… 11 found" and not button(menu, Menu.REFRESH).enabled, "Server progress is visible")
	platform.finish("done", 11)
	var updated := request_id(platform, "home")
	check(updated > scan and platform.requests[updated].keep_latest, "The home page reloads in place")
	platform.answer(updated, {"local": {"built": 2}, "libraries": [], "recent_opened": []})
	check(request_id(platform, "home_latest") > updated and feedback(menu) == "Library updated · 11 files", "The newest rows and the result are visible together")
	b._remember(); b.query.q = "movie"; b.browse()
	platform.answer(request_id(platform, "browse"), {"entries": [], "total": 0})
	click_refresh(menu)
	platform.finish("done", 4, 2)
	var refreshed_query := request_id(platform, "browse")
	check(refreshed_query > request_id(platform, "local_scan") and platform.requests[refreshed_query].q == "movie", "Refreshing a search keeps its query")
	platform.answer(refreshed_query, {"entries": [], "total": 0})
	check(feedback(menu) == "2 folders unavailable", "Skipped folders are not presented as full success")
	b.back()
	check(request_id(platform, "home") > refreshed_query, "Back reloads a saved page after an update")
	platform.answer(request_id(platform, "home"), {"local": {"built": 3}, "libraries": [], "recent_opened": []})
	menu._activate(b.ACTION + 15)
	menu._choose(row(menu, "refresh_server"))
	check(b.view == "home" and not menu.local_library.scanning.is_empty(), "Options uses the same update action")
	menu._activate(Local.FILES)
	platform.listing(last_browse(platform), [], {"built": 3, "locations": 2})
	platform.progress({"phase": "discover", "found": 28})
	check(feedback(menu) == "Updating… 28 found" and not button(menu, Menu.REFRESH).enabled, "Switching views keeps the scan")
	menu._activate(Pages.SERVER_MODE)
	platform.answer(request_id(platform, "home"), {"local": {"built": 3}, "libraries": [], "recent_opened": []})
	platform.finish("cancelled")
	check(feedback(menu) == "Stopped" and button(menu, Menu.REFRESH).enabled, "Cancelling unlocks both views")
	menu._activate(Menu.REFRESH)
	platform.reply(request_id(platform, "local_scan"), {"state":"error", "error":"Choose a folder"})
	check(menu._local_path() == Pages.SETTINGS and menu.section == Menu.Section.LOCAL, "No folders chosen opens the folder manager")
	menu._activate(Menu.BACK)
	platform.answer(request_id(platform, "home"), {"local": {"built": 3}, "libraries": [], "recent_opened": []})
	# The folders page from here comes back here.
	menu._activate(Local.FOLDERS)
	check(menu.section == Menu.Section.LOCAL and menu._local_path() == Pages.SETTINGS, "The folders button opens the folders page")
	menu._activate(Menu.BACK)
	check(menu.section == Menu.Section.MEDIA_SERVER and str(b.server.get("id", "")) == "local", "Back from the folders page returns to the media-server view")
	platform.answer(request_id(platform, "home"), {"capabilities": Local.server_entry().capabilities, "total": 1, "library_id": "", "local": {"built": 1}, "libraries": [], "recent_opened": []})
	local_server_order(menu, platform)
	# The switch to the list, remembered too.
	menu._activate(Local.FILES)
	check(menu.section == Menu.Section.LOCAL and menu._local_path() == Pages.ALL and menu.local_library.saved_mode() == "files", "The switch opens the list and remembers it")
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	check(b.server.is_empty() and b.view == "servers", "The library is not kept in Media servers")
	# An empty library sends the view to its folders page, and Back from there does not bounce back.
	menu._activate(Menu.NAV_BASE + Menu.Section.LOCAL)
	platform.listing(last_browse(platform), [], {"built": 1})
	menu._activate(Pages.SERVER_MODE)
	platform.answer(request_id(platform, "home"), {"capabilities": Local.server_entry().capabilities, "total": 0, "library_id": "", "local": {"built": 0}, "libraries": [], "recent_opened": []})
	check(menu.section == Menu.Section.LOCAL and menu._local_path() == Pages.SETTINGS, "An empty library opens its folders page")
	menu._activate(Menu.BACK)
	check(menu.section == Menu.Section.LOCAL and menu._local_path() == Pages.ALL, "Back from there goes to the list, not round again")
	menu.local_library.save_mode("files")

	# A picture still being made is asked for again instead of given up.
	b.server = Local.server_entry()
	b.pending[900] = {"action": "cover", "server_id": "local", "generation": b.generation, "scene_id": "v-1", "image_type": "Primary", "image_index": 0, "image_tag": "frame-1-2", "max_width": 512}
	var key: String = b._request_image_key(b.pending[900])
	b._redraw_keys[key] = true
	b.receive(900, JSON.stringify({"source": "medialib", "server_id": "local", "generation": b.generation, "state": "error", "error": "Cover pending"}))
	check(not b.failed_covers.has(key) and b._cover_retry.has(key), "A pending picture waits for another try")
	menu.section = Menu.Section.MEDIA_SERVER
	platform.media_list.emit(0, JSON.stringify({"source":"medialib", "server_id":"local", "state":"local_covers", "added":["v-1"]}))
	check(b._cover_retry[key].at == 0, "The matching progress event wakes a pending server card")
	menu.section = Menu.Section.LOCAL
	b.server = {}

	# Seasons and parts written in English by native code read in the interface language.
	preload("res://scripts/i18n.gd").use("zh")
	check(b.local.localize({"type": "Season", "title": "Season 2", "index_number": 2}).title == "第 2 季", "Season titles are translated")
	check(b.local.localize({"title": "Film · Part 2", "part_number": 2, "part_label": "Part 2"}).title == "Film · 第 2 部分", "Part labels are translated")
	check(b.local.localize({"type": "Season", "title": "The Lost Season", "index_number": 3}).title == "The Lost Season", "A season named in its NFO keeps its name")
	preload("res://scripts/i18n.gd").use("en")

	# A file:// video asks the local library for stills saved beside it.
	var item: Dictionary = Pictures._item("file:///storage/emulated/0/Heat.mp4")
	check(item.server_id == "local" and item.uri == "file:///storage/emulated/0/Heat.mp4", "Seek-bar stills for local files go to the local library")
	check(Pictures._item("smb://nas/x.mkv").is_empty(), "Other addresses are unchanged")

	# Playback pauses a running update; the same state is sent once.
	var before: int = platform.next
	Local.set_playing(platform, true); Local.set_playing(platform, true)
	check(platform.next == before + 1 and platform.requests[platform.next].action == "local_playing" and platform.requests[platform.next].playing, "Playing is reported once")
	Local.set_playing(platform, false)
	check(platform.next == before + 2 and not platform.requests[platform.next].playing, "Stopping is reported")
	# A web video or a mirrored screen counts too; native code hears once while any of them runs.
	Local.set_busy(platform, "web", true); Local.set_playing(platform, true)
	check(platform.next == before + 3 and platform.requests[platform.next].playing, "The first busy reason is reported, the second is not")
	Local.set_busy(platform, "web", false)
	check(platform.next == before + 3, "Still busy while the video plays")
	Local.set_playing(platform, false)
	check(platform.next == before + 4 and not platform.requests[platform.next].playing, "Idle once nothing plays")

	await file_covers(menu, platform)
	menu.free(); platform.free()
	print("Local media library checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: print("FAIL: ", failure)
	quit(1 if not failures.is_empty() else 0)

func local_server_order(menu: Node, platform: LocalPlatform) -> void:
	var b: RefCounted = menu.server_browser
	b.display_preferences_path = "user://tests/local_album_views.cfg"
	b.display_preferences.erase("local")
	b.choose({"library": {"id": "lib-photos", "collection_type": "photos"}})
	var album := {"id": "pa-trip", "type": "PhotoAlbum", "title": "Trip", "container": true}
	platform.answer(request_id(platform, "browse"), {"entries": [album], "total": 1})
	menu._choose(row(menu, "container_node"))
	check(platform.requests[request_id(platform, "browse")].get("local_default_order", false) and b.sort_caption() == I18n.t("Default"), "Before a choice the library preserves its own order")
	platform.answer(request_id(platform, "browse"), {"entries": [], "total": 0})
	var photo := preload("res://scripts/photo_display.gd").new()
	photo.history_enabled = false; photo.platform = platform
	root.add_child(photo); photo.set_layout_mode(photo.Gallery.Layout.WALL)
	var pictures := range(1, 54).map(func(n): return {"id": "i-%d" % n, "kind": "image", "title": "%d.jpg" % n, "uri": "file:///p/%d.jpg" % n})
	for direction in ["ASC", "DESC"]:
		for action in [4, 171, 175 if direction == "ASC" else 176, 11]: menu._activate(b.ACTION + action)
		var id := request_id(platform, "browse")
		var request: Dictionary = platform.requests[id]
		check(request.get("sort") == "title" and request.get("direction") == direction and request.get("parent_id") == album.id and not request.has("local_default_order"), "Apply title order inside the album: " + direction)
		if direction == "DESC": pictures.reverse()
		platform.answer(id, {"entries": pictures.slice(0, 48), "total": pictures.size()})
		check(menu.image_queue() == pictures.slice(0, 48), "Opening a photo uses the visible album order")
		menu._choose(menu.rows[2])
		var selected: Dictionary = menu.collections.selected_entry
		photo.open_image(selected.uri, selected.title, menu.image_queue())
		photo.start_directory(menu._playback_context.photo_directory)
		photo.gallery.synchronize()
		check(photo.index == 2 and photo.local_uri == pictures[2].uri, "The wall opens on the selected picture")
		for page in [1, 2]:
			id = request_id(platform, "browse")
			request = platform.requests[id]
			check(request.get("page") == page and request.get("parent_id") == album.id and request.get("sort") == "title" and request.get("direction") == direction, "Viewer requests the same album order on page %d" % page)
			platform.answer(id, {"entries": pictures.slice((page - 1) * 48, page * 48), "total": pictures.size(), "page": page})
		photo._replace_directory()
		photo.gallery.synchronize()
		check(photo.queue_complete and photo.queue.map(func(item): return item.uri) == pictures.map(func(item): return item.uri), "The completed photo queue preserves the whole album order: " + direction)
		check(photo.index == 2 and photo.local_uri == pictures[2].uri and photo.navigate(1) and photo.local_uri == pictures[3].uri, "Completing the wall keeps the current and next picture")
		menu.toggle()
	photo.free()
	b.back()
	menu._choose(row(menu, "container_node"))
	var reopened: Dictionary = platform.requests[request_id(platform, "browse")]
	check(reopened.get("sort") == "title" and reopened.get("direction") == "DESC", "Reopening the album keeps the last applied order, even when its parent still shows the previous order")
	b.back(); b.back()
	for kind in ["MusicAlbum", "Series", "Season", "Folder"]:
		b.choose({"container_node": {"id": kind, "type": kind, "title": kind, "container": true}})
		var child: Dictionary = platform.requests[request_id(platform, "browse")]
		check(child.get("parent_id") == kind and child.get("sort") == "title" and child.get("direction") == "DESC" and not child.has("local_default_order"), "Respect the saved order when opening " + kind)
		b.back()
	b.open_latest({"id": "lib-movies", "collection_type": "movies"})
	var all_movies: Dictionary = platform.requests[request_id(platform, "browse")]
	check(all_movies.get("sort") == "title" and all_movies.get("direction") == "DESC", "All from Latest opens the local library in the chosen order")
	b.back()

func cover_slot(menu: Node, id: String) -> Dictionary:
	for item in menu._buttons:
		if item.get("thumbnail_row", {}).get("library_cover", {}).get("id") == id: return item
	return {}

func cover_request(platform: LocalPlatform, id: String) -> int:
	var found := -1
	for key in platform.requests:
		var req: Dictionary = platform.requests[key]
		if req.action == "cover" and req.get("scene_id") == id: found = maxi(found, key)
	return found

func file_covers(menu: Node, platform: LocalPlatform) -> void:
	var b: RefCounted = menu.server_browser
	b.cancel()
	b.server = {"id": "unrelated"}
	menu.view_mode = "grid"
	menu.local_library.open()
	var files := []
	for pair in [["video", "a.mp4"], ["image", "b.jpg"], ["audio", "c.flac"], ["book", "d.epub"]]:
		var id := "probe-" + str(pair[0])
		var path := "/storage/emulated/0/Movies/" + str(pair[1])
		files.append({"id": path, "uri": "file://" + path, "title": pair[1], "kind": pair[0], "modified": 100, "size": 10,
			"library_cover": {"id": id, "image_tag": ("frame-" if pair[0] == "video" else "art-") + "100-10"}})
	platform.listing(last_browse(platform), files, {"built": 1, "locations": 1})
	var video := cover_slot(menu, "probe-video")
	var photo := cover_slot(menu, "probe-image")
	var first := cover_request(platform, "probe-video")
	var second := cover_request(platform, "probe-image")
	check(first > 0 and second > 0 and not video.is_empty() and not photo.is_empty(), "Visible files request existing covers without being opened")
	if first < 0 or second < 0 or video.is_empty() or photo.is_empty(): return
	var req: Dictionary = platform.requests[first]
	check(req.server_id == "local" and req.get("existing_only") and req.image_tag == "frame-100-10" and b.server.id == "unrelated", "File rows read the local cache without changing servers or extracting frames")
	var path := ProjectSettings.globalize_path("res://../../build/local-library-covers").simplify_path()
	DirAccess.make_dir_recursive_absolute(path)
	var jpg := path.path_join("test-" + str(menu.ui_prefs.layout) + ".jpg")
	var image := Image.create(320, 180, false, Image.FORMAT_RGB8)
	image.fill(Color.SEA_GREEN)
	check(image.save_jpg(jpg) == OK, "Write the simulated native JPEG")
	var pos: float = menu.scroll
	platform.answer(first, {"path": jpg})
	platform.answer(second, {"waiting": true})
	for kind in ["audio", "book"]:
		var request := cover_request(platform, "probe-" + kind)
		check(request > 0 and not cover_slot(menu, "probe-" + kind).is_empty(), kind + " also has a cover slot")
		if request > 0: platform.answer(request, {"waiting": true})
	await wait_for_cover(b)
	check(is_instance_valid(video.thumbnail_area) and not video.thumbnail_placeholder.visible and video.thumbnail_area.material_override.get_shader_parameter("has_picture"), "An already generated cover fills the same grid tile")
	check(is_instance_valid(photo.thumbnail_area) and photo.thumbnail_placeholder.visible and cover_request(platform, "probe-image") == second, "No busy polling for an unfinished picture")
	var next: int = platform.next
	platform.media_list.emit(0, JSON.stringify({"source":"medialib", "server_id":"local", "state":"local_covers", "added":["probe-image"], "covers":{"state":"running","done":2,"total":4,"generated":2}}))
	var retry := cover_request(platform, "probe-image")
	check(retry > second and platform.next == next + 1, "Only the newly generated picture is requested")
	if retry <= second: return
	platform.answer(retry, {"path": jpg})
	await wait_for_cover(b)
	check(is_instance_valid(photo.thumbnail_area) and not photo.thumbnail_placeholder.visible and menu.scroll == pos, "Live arrival keeps the page and scroll position")
	# A player capture arriving later must not displace the library's own picture.
	var cache := preload("res://scripts/thumbnail_cache.gd")
	var privacy := preload("res://scripts/media_privacy.gd")
	var previous: String = privacy.mode
	privacy.configure(privacy.NONE)
	var primary: Texture2D = menu._picture(video.thumbnail_row)
	image.fill(Color.GOLD)
	check(cache.store(files[0].uri, image) and cache.store(files[2].uri, image), "Simulate playback without writing to the user's cache")
	menu._update_thumbnail_buttons()
	check(primary != null and menu._picture(video.thumbnail_row) == primary and menu._picture(cover_slot(menu, "probe-audio").thumbnail_row) == cache.texture(files[2].uri), "The library's picture wins, but a playback thumbnail can fill a gap")
	privacy.configure(previous)
	b.server = Local.server_entry()
	check(b.image_texture({"cover_image": files[0].library_cover}) != null, "Server view can reuse the very same texture")
	menu.view_mode = "list"; menu.refresh()
	video = cover_slot(menu, "probe-video")
	check(not video.is_empty() and video.thumbnail_area.visible and not video.thumbnail_placeholder.visible, "List uses the cover before playback")
	var audio := cover_slot(menu, "probe-audio")
	var audio_request := cover_request(platform, "probe-audio")
	# The last event can overtake the reply to a cover lookup already in flight.
	platform.media_list.emit(0, JSON.stringify({"source":"medialib","server_id":"local","state":"local_covers","covers":{"state":"done","done":4,"total":4,"generated":3}}))
	platform.answer(audio_request, {"waiting": true})
	var last := cover_request(platform, "probe-audio")
	check(last > audio_request, "Completion racing an earlier miss still retries the final batch")
	if last <= audio_request: return
	platform.answer(last, {"path":jpg})
	await wait_for_cover(b)
	check(not audio.is_empty() and is_instance_valid(audio.thumbnail_area) and audio.thumbnail_area.visible and not audio.thumbnail_placeholder.visible, "List fills a late cover in place")
	var book_request := cover_request(platform, "probe-book")
	var many := []
	for i in 40:
		var name := "file:///storage/emulated/0/Movies/%03d.mp4" % i
		many.append({"id":name, "uri":name, "title":name.get_file(), "kind":"video", "modified":200-i, "size":10,
			"library_cover":{"id":"v-%d" % i, "image_tag":"frame-%d-10" % (200-i)}})
	menu.local_library.open()
	platform.listing(last_browse(platform), many, {"built":2,"locations":1})
	var leaving := cover_slot(menu, "v-0")
	var old_request := cover_request(platform, "v-0")
	check(not leaving.is_empty() and old_request > 0 and cover_request(platform, "v-39") < 0, "An offscreen file is not fetched")
	menu.scroll = menu._max_scroll()
	menu._recycle_rows()
	var replacement := cover_slot(menu, "v-39")
	platform.answer(book_request, {"path":jpg})
	if old_request > 0: platform.answer(old_request, {"path":jpg})
	await wait_for_cover(b)
	check(not replacement.is_empty() and replacement.thumbnail_placeholder.visible and not is_instance_valid(leaving.get("thumbnail_area")) and menu.scroll == menu._max_scroll(), "A late reply cannot overwrite a recycled row or move the list")
	menu.local_library.open()
	platform.listing(last_browse(platform), [files[0]], {"built":2,"locations":1})
	menu.set_compact(true); menu.refresh()
	video = cover_slot(menu, "probe-video")
	check(not video.is_empty() and video.thumbnail_area.visible and not video.thumbnail_placeholder.visible, "Compact list shares the cover")

func wait_for_cover(browser: RefCounted) -> void:
	for step in 90:
		await process_frame
		browser.poll()
		if browser._decoding.is_empty(): return
