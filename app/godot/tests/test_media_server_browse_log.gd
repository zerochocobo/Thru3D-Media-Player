extends SceneTree
## Each media-server folder or library page reaches the diagnostic log once: what was asked and what came
## back, by count and kind only — never titles, ids, paths or the search text.
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const LOG_PATH := "user://tests/media_server_browse_events.jsonl"
const ROTATED := "user://tests/media_server_browse_events.1.jsonl"
var checks := 0
var failures: Array[String] = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func events() -> Array:
	var result := []
	if not FileAccess.file_exists(LOG_PATH): return result
	for line in FileAccess.get_file_as_string(LOG_PATH).split("\n", false):
		var entry: Variant = JSON.parse_string(line)
		if entry is Dictionary and entry.get("event", "") == "media_server_browse": result.append(entry.details)
	return result

func request_id(platform: Object, action_name: String) -> int:
	var found := -1
	for id in platform.requests:
		if platform.requests[id].action == action_name: found = maxi(found, int(id))
	return found

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	Log.path = LOG_PATH; Log.rotated_path = ROTATED
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOG_PATH.get_base_dir()))
	if FileAccess.file_exists(LOG_PATH): DirAccess.remove_absolute(ProjectSettings.globalize_path(LOG_PATH))
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	var b: RefCounted = menu.server_browser
	platform.answer(request_id(platform, "servers"), {"servers": [{"id": "nas", "name": "Private NAS", "provider": "fnos"}]})
	menu._choose(menu.rows[0])
	platform.answer(request_id(platform, "home"), {"capabilities": {"sorts": ["created_at", "title"], "home_layout": "libraries"}, "total": 1,
		"library_id": "", "libraries": [{"id": "lib-secret", "title": "Secret Movies", "collection_type": "movies"}]})
	check(events().is_empty(), "Home is not a browse record")

	b.library_id = "lib-secret"; b.query = {"page": 1, "q": "private words"}; b.browse()
	var first := request_id(platform, "browse")
	platform.answer(first, {"entries": [
		{"id": "a", "title": "Secret Film", "kind": "video"}, {"id": "b", "title": "Folder", "kind": "container"},
		{"id": "c", "title": "Picture", "kind": "image"}, {"id": "d", "title": "Odd", "kind": "audio"}], "total": 4, "page": 1})
	var logged := events()
	check(logged.size() == 1, "A browse page is logged once")
	if logged.size() == 1:
		var e: Dictionary = logged[0]
		check(e.provider == "fnos" and e.mode == "library" and e.collection_type == "movies" and int(e.page) == 1, "Provider, mode and library type are kept")
		check(e.state == "ready" and int(e.returned) == 4 and int(e.total) == 4, "Count and total are kept")
		check(int(e.kinds.video) == 1 and int(e.kinds.container) == 1 and int(e.kinds.image) == 1 and int(e.kinds.other) == 1, "Entries are tallied by kind")
		check(e.searched == true and e.has("elapsed_ms") and not e.has("http_status"), "A search is flagged and timed")
		var text := JSON.stringify(e)
		for secret in ["Secret", "private words", "lib-secret", "Private NAS", "Folder", "Picture"]:
			check(not text.contains(secret), "The record leaves out " + secret)

	b.query = {"page": 1, "q": "", "mode": "folders", "parent_id": "folder-7"}; b.browse()
	platform.answer(request_id(platform, "browse"), {"state": "error", "error": "Server unavailable", "http_status": 500})
	logged = events()
	check(logged.size() == 2, "A refused page is logged too")
	if logged.size() == 2:
		var e: Dictionary = logged[1]
		check(e.state == "error" and e.error == "Server unavailable" and int(e.http_status) == 500, "The error and status number are kept")
		check(e.mode == "folders" and e.in_folder == true and int(e.returned) == 0, "A folder request is marked as such")

	b.browse(); var dropped := request_id(platform, "browse"); b.cancel()
	platform.answer(dropped, {"entries": [], "total": 0, "page": 1})
	check(events().size() == 2, "A cancelled page leaves no record")

	# every row of a page was unreadable; the record says which part of the ids, as counts only.
	b.browse()
	platform.answer(request_id(platform, "browse"), {"state": "error", "error": "Invalid server response",
		"id_check": {"rows": 12, "missing": 0, "long": 0, "chars": 12, "longest": 90, "sample": "Secret id"}})
	logged = events()
	check(logged.size() == 3 and logged[2].get("id_check") is Dictionary and int(logged[2].id_check.chars) == 12
		and int(logged[2].id_check.longest) == 90 and not "Secret" in JSON.stringify(logged[2]), "An unreadable page says why, without an id")

	# A folder that timed out and was listed again by name only says so; an ordinary page has no such field.
	b.browse()
	platform.answer(request_id(platform, "browse"), {"entries": [], "total": 0, "page": 1, "lean": true})
	b.browse()
	platform.answer(request_id(platform, "browse"), {"entries": [], "total": 0, "page": 1})
	logged = events()
	check(logged.size() == 5 and logged[3].get("lean") == true and not logged[4].has("lean"), "A lean folder listing is marked")

	# fnOS folders open by name until the user picks an order; its film library keeps the newest first.
	check(logged[0].sort == "created_at" and logged[0].direction == "DESC" and logged[1].sort == "title" and logged[1].direction == "ASC", "The order asked for is kept")
	b.query = {"page": 1, "q": "", "mode": "library", "collection_type": "movies"}; b.browse()
	check(b.query.sort == "created_at", "A film library opens with the newest first")
	b.choose({"container_node": {"id": "folder-8", "title": "Parts", "kind": "container", "type": "Folder"}})
	var opened: Dictionary = platform.requests[request_id(platform, "browse")]
	check(opened.parent_id == "folder-8" and opened.sort == "title" and opened.direction == "ASC", "A folder opened from it goes by name")
	b.display_preferences["nas"] = {"sort": "created_at", "direction": "ASC"}
	b.query = {"page": 1, "q": "", "mode": "library", "collection_type": "homevideos"}; b.browse()
	check(b.query.sort == "created_at" and b.query.direction == "ASC", "An order the user picked is used everywhere")
	b.choose({"container_node": {"id": "folder-9", "title": "Parts", "kind": "container", "type": "Folder"}})
	check(b.query.sort == "created_at" and b.query.direction == "ASC", "Also in folders")
	b.display_preferences.erase("nas")
	b.query = {"page": 1, "q": "", "mode": "library", "collection_type": "homevideos"}; b.browse()
	check(b.query.sort == "title" and b.query.direction == "ASC", "A library of plain folders goes by name too")
	b.server = {"id": "emby", "provider": "emby"}
	b.query = {"page": 1, "q": "", "mode": "folders", "parent_id": "folder-7"}; b.browse()
	check(b.query.sort == "created_at", "Other servers are unchanged")

	# An Emby id the app had to rewrite is longer than 64 characters; a saved place keeps it whole.
	var long_id := "id64-" + "aB3_".repeat(300)
	var place: Dictionary = preload("res://scripts/media_location.gd").clean({"type": "server", "server_id": "nas",
		"folder_path": [{"id": long_id, "title": "S", "type": "Season", "series_id": long_id}]})
	check(place.folder_path[0].id == long_id and place.folder_path[0].series_id == long_id, "A saved place keeps long ids whole")
	menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("media server browse log checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
