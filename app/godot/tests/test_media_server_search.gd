extends SceneTree
## A search is read to its end although the server gives no size for it, and what it finds opens whole.
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const PAGE := 48
var checks := 0
var failures: Array[String] = []
var platform: Object
var menu: Node
var b: RefCounted

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(label)

func request_id(action_name: String) -> int:
	var found := -1
	for id in platform.requests:
		if platform.requests[id].action == action_name: found = maxi(found, int(id))
	return found

func films(from: int, count: int) -> Array:
	return range(from, from + count).map(func(i): return {"id": "f%d" % i, "title": "Film %d" % i, "kind": "video", "has_cover": false})

func shows(text: String) -> bool:
	return menu._labels.any(func(label): return is_instance_valid(label) and label.text == text)

func open_show() -> void:
	b.choose(b.rows().filter(func(row): return row.get("container_node", {}).get("id", "") == "show")[0])

func search(words: String) -> void:
	b.action(b.ACTION + 2)
	menu.system_text_input.set_text("media_server_search", words)
	b.action(b.ACTION + 26)

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	platform = Fixture.Platform.new(); menu = Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	b = menu.server_browser
	var server := {"id": "nas", "name": "NAS", "provider": "emby"}
	platform.answer(request_id("servers"), {"servers": [server]}); b.choose({"server_account": server})
	platform.answer(request_id("home"), {"capabilities": {"sorts": ["created_at", "title"], "search": true, "favorite_scope": "server"}, "total": 1, "library_id": "",
		"libraries": [{"id": "lib", "title": "Films", "collection_type": "movies"}]})
	b.query = {"page": 1, "q": "ab"}; b.browse()
	var series := {"id": "show", "title": "ab show", "type": "Series", "kind": "container", "container": true, "child_count": 2, "has_cover": false}
	# One of the 48 was the film's own folder, left out by the client and counted as read.
	platform.answer(request_id("browse"), {"entries": [series] + films(0, PAGE - 2), "filtered_out": 1, "total": PAGE + 1, "total_open": true, "page": 1})
	check(b.entries.size() == 47 and not b.end_reached, "A full page without a size is not the end")
	check(shows("47+") and not shows("47 / 48"), "The unknown size is shown as more, not as a number")
	b.more(); var second := request_id("browse")
	check(int(platform.requests[second].page) == 2 and int(platform.requests[second].start_index) == PAGE, "The next page starts after everything read")
	platform.answer(second, {"entries": films(100, 15), "total": PAGE + 15, "page": 2})
	check(b.entries.size() == 62 and b.end_reached and b.total == 62, "The last page settles the size")
	check(shows("62 / 62"), "The settled size is shown")

	open_show()
	var opened: Dictionary = platform.requests[request_id("browse")]
	check(opened.parent_id == "show" and opened.mode == "folders" and str(opened.q).is_empty(), "A series found by a search opens whole")
	platform.answer(request_id("browse"), {"entries": films(200, 2), "total": 2, "page": 1})
	b.back()
	check(b.query.q == "ab" and b.entries.size() == 62 and b.end_reached, "Back returns to the search")

	# Exactly one full page: the empty next page ends it.
	b.query = {"page": 1, "q": "cd"}; b.browse()
	platform.answer(request_id("browse"), {"entries": films(0, PAGE), "total": PAGE + 1, "total_open": true, "page": 1})
	b._remember()
	b.back()
	check(b.total_open and not b.end_reached and shows("48+"), "Leaving and returning keeps the unknown size")
	b.more(); platform.answer(request_id("browse"), {"entries": [], "total": PAGE, "page": 2})
	check(b.end_reached and b.entries.size() == PAGE and shows("48 / 48"), "An empty page ends a search of exactly one page")

	# The heart pressed inside the film library lists the stars of the whole server.
	b.query = {"page": 1, "q": "", "mode": "library", "collection_type": "movies"}; b.library_id = "lib"; b.browse()
	platform.answer(request_id("browse"), {"entries": films(0, 3), "total": 3, "page": 1})
	b.action(b.ACTION + 17)
	var stars: Dictionary = platform.requests[request_id("browse")]
	check(stars.favorites and str(stars.library_id).is_empty() and not stars.has("collection_type"), "Favorites are not limited to the library they were opened from")
	platform.answer(request_id("browse"), {"entries": [series] + films(0, 1), "total": 2, "page": 1})
	open_show()
	opened = platform.requests[request_id("browse")]
	check(opened.parent_id == "show" and opened.mode == "folders" and not opened.has("favorites"), "A starred series opens whole: its seasons carry no star")
	var season := {"id": "season", "title": "Season 1", "type": "Season", "kind": "container", "container": true, "child_count": 2, "has_cover": false}
	platform.answer(request_id("browse"), {"entries": [season], "total": 1, "page": 1})
	b.choose(b.rows().filter(func(row): return row.get("container_node", {}).get("id", "") == "season")[0])
	platform.answer(request_id("browse"), {"entries": films(300, 2), "total": 2, "page": 1})
	b.choose(b.rows().filter(func(row): return row.get("scene", {}).get("id", "") == "f300")[0])
	check(platform.requests[request_id("detail")].scene_id == "f300", "An episode of a starred series opens to play")
	b.back(); b.back(); b.back()
	check(b.query.get("favorites", false) and b.entries.size() == 2, "Back returns to the favorites")

	# An actor's page spans every library; the series opened from it does not.
	b.open_actor({"id": "p1", "name": "Actor"})
	platform.answer(request_id("browse"), {"entries": [series], "total": 1, "page": 1})
	open_show()
	opened = platform.requests[request_id("browse")]
	check(opened.parent_id == "show" and not opened.has("performers") and not opened.has("all_libraries"), "A series found by its actor opens whole")
	b.query = {"page": 1, "q": "", "mode": "library", "collection_type": "tvshows", "genres": ["Drama"], "min_rating": 60, "watched": false}; b.browse()
	platform.answer(request_id("browse"), {"entries": [series], "total": 1, "page": 1})
	open_show()
	opened = platform.requests[request_id("browse")]
	check(not opened.has("genres") and not opened.has("min_rating") and opened.watched == false, "Genre and rating stay with the series, unwatched still applies inside")

	# A search typed inside the film library looks through the whole server.
	b.open_home()
	platform.answer(request_id("home"), {"capabilities": {"sorts": ["created_at", "title"], "search": true, "favorite_scope": "server", "home_layout": "libraries"}, "total": 1, "library_id": "",
		"libraries": [{"id": "lib", "title": "Films", "collection_type": "movies"}]})
	b.choose({"library": {"id": "lib", "title": "Films", "collection_type": "movies"}})
	platform.answer(request_id("browse"), {"entries": films(0, 3), "total": 3, "page": 1})
	search("show")
	opened = platform.requests[request_id("browse")]
	check(opened.q == "show" and str(opened.library_id).is_empty() and not opened.has("collection_type") and not opened.has("mode"), "A search inside a library covers the whole server")
	platform.answer(request_id("browse"), {"entries": [series], "total": 1, "page": 1})
	open_show()
	check(platform.requests[request_id("browse")].parent_id == "show", "A series of another library opens from the search")
	platform.answer(request_id("browse"), {"entries": [season], "total": 1, "page": 1})
	b.back(); b.back()
	check(b.library_id == "lib" and b.query.mode == "library" and b.entries.size() == 3, "Back from the search returns to the library")
	search("  ")
	opened = platform.requests[request_id("browse")]
	check(opened.library_id == "lib" and opened.collection_type == "movies", "Without words the list stays in its library")
	platform.answer(request_id("browse"), {"entries": films(0, 3), "total": 3, "page": 1})
	b.server.provider = "plex"; b.library_id = "lib"; search("show")
	check(platform.requests[request_id("browse")].library_id == "lib", "Other servers keep the library")
	menu.free(); platform.free()
	for failure in failures: push_error(failure)
	print("media server search checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
