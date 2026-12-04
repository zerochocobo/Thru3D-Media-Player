extends SceneTree
## The local media library: its entry in Local files after the experience content, the flat list
## read like a folder, its folders page, the folder picker with ticks and a bottom Add button, the
## media-server view and back, localized titles and seek-bar stills for file:// videos.
const Menu := preload("res://scripts/library_menu.gd")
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
	var browses := {}
	func media_local_browse(path: String) -> int:
		next += 1; browses[next] = path; return next
	func reply(id: int, data: Dictionary) -> void:
		media_list.emit(id, JSON.stringify(data.merged({"source": "medialib", "server_id": "local", "state": "ready"})))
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

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var platform := LocalPlatform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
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

	# The flat list is read like a folder, through the same storage read.
	menu._choose(entry)
	var list := last_browse(platform)
	check(menu.section == Menu.Section.LOCAL and platform.browses[list] == Pages.ALL, "Opening it reads the flat list in Local files")
	platform.listing(list, [
		{"id": "/s/a.mp4", "title": "a.mp4", "uri": "file:///s/a.mp4", "kind": "video", "size": 10, "modified": 100, "can_delete": true},
		{"id": "/s/b.jpg", "title": "b.jpg", "uri": "file:///s/b.jpg", "kind": "image", "size": 5, "modified": 300, "can_delete": true},
		{"id": "/s/c.flac", "title": "c.flac", "uri": "file:///s/c.flac", "kind": "audio", "size": 7, "modified": 200, "can_delete": true}],
		{"built": 1, "locations": 2, "scan": {"phase": "discover", "found": 4}})
	check(menu.rows.size() == 3 and str(menu.rows[0].title) == "b.jpg", "Files are listed newest first")
	check(menu.status == "Updating… 4 found", "An update in progress shows in the status line")
	check(has_button(menu, Pages.SETTINGS_BUTTON) and has_button(menu, Pages.SERVER_MODE), "The list has its folders and media-server buttons")
	var tools: Array = menu._buttons.filter(func(item): return is_equal_approx(item.rect.get_center().y, 0.445))
	var lefts: Array = tools.map(func(item): return item.rect.position.x)
	check(not tools.is_empty() and button(menu, Pages.SERVER_MODE).rect.position.x == lefts.min(), "The view switch is the first of the tools on the right")
	check(menu.file_actions.folder() and menu.browser_content(), "Selection, delete and sorting work as in any folder")
	platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_scan_end", "outcome": "done"}))
	check(last_browse(platform) > list and menu.status == "Library updated", "A finished update reads the list again")

	# The folders page.
	menu._activate(Pages.SETTINGS_BUTTON)
	var status := request_id(platform, "local_status")
	check(menu.local_library.page() and status > 0 and not menu._grid(), "The folders page is a list of its own")
	platform.reply(status, {"all_files": true, "chosen": [{"path": "/storage/emulated/0/Movies", "name": "Movies", "state": "ok", "files": 12}], "local": {"built": 1}})
	check(str(row(menu, "library_confirm").detail) == "12 files" and not row(menu, "library_add").is_empty(), "Chosen folders show their counts; Add folder below")
	check(not menu.browser_content() and not menu.file_actions.folder(), "No file tools on the folders page")
	check(row(menu, "library_covers").is_empty(), "No covers row before native code reports them")

	# The background covers: progress, stop and continue, the pause during playback.
	var covers_event := func(state: String, done: int, total: int) -> void:
		platform.media_list.emit(0, JSON.stringify({"source": "medialib", "server_id": "local", "state": "local_covers", "covers": {"state": state, "done": done, "total": total}}))
	covers_event.call("running", 40, 120)
	var covers_row := row(menu, "library_covers")
	check(not covers_row.is_empty() and covers_row.library_covers == false and "40/120" in str(covers_row.detail), "A running pass shows its progress and stops when chosen")
	covers_event.call("paused", 41, 120)
	check(I18n.t("Paused while playing") in str(row(menu, "library_covers").detail), "Playback shows as paused")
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
	check(covers_row.is_empty() and menu.rows.any(func(item): return str(item.get("title", "")) == I18n.t("Covers ready") and not item.has("library_covers")), "Finished covers show a plain row")
	covers_event.call("done", 0, 0)
	check(not menu.rows.any(func(item): return str(item.get("title", "")) == I18n.t("Covers ready")), "A library with nothing to cover has no covers row")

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
	var check_id := request_id(platform, "local_check")
	check(check_id > 0 and not b.busy, "The change check runs quietly")
	platform.answer(check_id, {"total": 3, "added": 3})
	check(menu.status == "3 changes found", "Changes are pointed out on the home page")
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
	# The folders page from here comes back here.
	menu._activate(Local.FOLDERS)
	check(menu.section == Menu.Section.LOCAL and menu._local_path() == Pages.SETTINGS, "The folders button opens the folders page")
	menu._activate(Menu.BACK)
	check(menu.section == Menu.Section.MEDIA_SERVER and str(b.server.get("id", "")) == "local", "Back from the folders page returns to the media-server view")
	platform.answer(request_id(platform, "home"), {"capabilities": Local.server_entry().capabilities, "total": 1, "library_id": "", "local": {"built": 1}, "libraries": [], "recent_opened": []})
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

	menu.free(); platform.free()
	print("Local media library checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: print("FAIL: ", failure)
	quit(1 if not failures.is_empty() else 0)
