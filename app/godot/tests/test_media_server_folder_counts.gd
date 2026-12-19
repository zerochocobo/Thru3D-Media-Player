extends SceneTree
## A server's folder sizes against what the folders list, and how a refused picture reaches the log.
const Menu := preload("res://scripts/library_menu.gd")
const Presentation := preload("res://scripts/library_presentation.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const LOG_PATH := "user://tests/media_server_folder_counts_events.jsonl"
const ROTATED := "user://tests/media_server_folder_counts_events.1.jsonl"
var checks := 0
var failures: Array[String] = []
var platform: Object
var menu: Node
var b: RefCounted

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func events(event: String) -> Array:
	var result := []
	if not FileAccess.file_exists(LOG_PATH): return result
	for line in FileAccess.get_file_as_string(LOG_PATH).split("\n", false):
		var entry: Variant = JSON.parse_string(line)
		if entry is Dictionary and entry.get("event", "") == event: result.append(entry.details)
	return result

func request_id(action_name: String) -> int:
	var found := -1
	for id in platform.requests:
		if platform.requests[id].action == action_name: found = maxi(found, int(id))
	return found

func folder(id: String, count: int, type := "Folder") -> Dictionary:
	return {"id": id, "title": "Secret " + id, "type": type, "kind": "container", "container": true, "child_count": count, "has_cover": false}

func films(count: int) -> Array:
	return range(count).map(func(i): return {"id": "f%d" % i, "title": "Film", "kind": "video", "has_cover": false})

func row_of(id: String) -> Dictionary:
	for row in b.rows():
		if row.get("container_node", {}).get("id", "") == id: return row
	return {}

func shown(id: String) -> String:
	var row := row_of(id)
	var caption := str(Presentation.info(row).subtitle) if not row.is_empty() else "gone"
	return str(row.get("detail", "")) + "/" + caption

func open(id: String, entries: Array, total: int) -> void:
	b.choose(row_of(id))
	platform.answer(request_id("browse"), {"entries": entries, "total": total, "page": 1})

func start(provider: String) -> void:
	b.load_servers()
	platform.answer(request_id("servers"), {"servers": [{"id": provider, "name": "NAS", "provider": provider}]})
	b.choose({"server_account": {"id": provider, "name": "NAS", "provider": provider}})
	platform.answer(request_id("home"), {"capabilities": {"sorts": ["created_at", "title"]}, "total": 1, "library_id": "",
		"libraries": [{"id": "lib", "title": "Clips", "collection_type": "homevideos"}]})
	b.library_id = "lib"; b.query = {"page": 1, "q": "", "mode": "library", "collection_type": "homevideos"}; b.browse()
	platform.answer(request_id("browse"), {"entries": [folder("a", 9), folder("b", 3), folder("c", 70), folder("d", 5), folder("s", 4, "Series")], "total": 5, "page": 1})

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	Log.path = LOG_PATH; Log.rotated_path = ROTATED
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(LOG_PATH.get_base_dir()))
	for path in [LOG_PATH, ROTATED]:
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	platform = Fixture.Platform.new(); menu = Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	b = menu.server_browser

	start("emby")
	check(shown("a") == "9/9 items" and shown("d") == "5/5 items", "A folder starts with the server's size")
	# A search or filter inside a folder says nothing about its size.
	b.choose(row_of("a")); b.query.q = "x"; b.browse()
	platform.answer(request_id("browse"), {"entries": [], "total": 0, "page": 1}); b.back(); if row_of("a").is_empty(): b.back()
	check(shown("a") == "9/9 items", "A search leaves the folder's size alone")
	open("a", films(4), 4); b.back()
	check(shown("a") == "4/4 items" and shown("d") == "5/5 items", "An opened folder shows what it listed; one difference leaves the others")
	open("s", films(2), 2); b.back()
	check(shown("s") == "2/2 items" and shown("d") == "5/5 items", "A series corrects itself without counting against the server")
	open("b", films(3), 3); b.back()
	check(shown("b") == "3/3 items" and shown("d") == "5/5 items", "A correct size stays")
	open("a", films(6), 6); b.back()
	check(shown("a") == "6/6 items" and shown("d") == "5/5 items", "Opening the same folder again updates it and is not a second difference")
	open("c", films(48), 60); b.back()
	check(shown("c") == "60/60 items", "A folder longer than one page shows its whole size")
	check(not shown("d").contains("5") and shown("b") == "3/3 items", "After two differences the server's unopened sizes are not shown")
	open("d", films(5), 5); b.back()
	check(shown("d") == "5/5 items", "Opening it brings the size back")
	var announced := events("media_server_browse").filter(func(e): return e.has("announced"))
	check(announced.any(func(e): return int(e.announced) == 70 and int(e.total) == 60), "The log keeps the announced size beside the listed one")

	start("jellyfin")
	open("a", films(4), 4); b.back(); open("b", films(1), 1); b.back()
	check(shown("a") == "9/9 items" and shown("d") == "5/5 items", "Other servers keep their own sizes")

	for i in 12:
		b._record_refused_cover({"image_type": "Primary", "max_width": 512, "scene_id": "secret-id", "image_tag": "secret-tag"}, {"error": "Cover unavailable", "cover_refusal": "http_404 http_404"})
	b._record_refused_cover({"image_type": "Backdrop", "max_width": 512}, {"error": "Cover unavailable", "cover_refusal": "redirect_public"})
	var refused := events("media_server_cover_failed")
	check(refused.map(func(e): return [e.image_type, e.refusal, int(e.count)]) == [["Primary", "http_404 http_404", 1], ["Primary", "http_404 http_404", 10], ["Backdrop", "redirect_public", 1]], "Refused pictures are logged sparsely with their reason")
	check(not "secret" in JSON.stringify(refused), "The record names no item")
	menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("media server folder counts checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
