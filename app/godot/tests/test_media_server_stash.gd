extends SceneTree
## Stash on the pages it shares with Emby: several files of one scene (issue 39), what was watched on other
## devices, its groups, and its starred performers. Both layouts, through the rows and buttons themselves.
const Modern := preload("res://scripts/modern_ui/library.gd")
const Classic := preload("res://scripts/library_menu.gd")
const Recent := preload("res://scripts/recent_files.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const CAPABILITIES := {"facets": ["tags", "performers", "studios"], "navigation": ["tags", "performers", "studios"], "filters": ["watched", "min_duration", "min_rating", "resolution"],
	"exclude_facets": ["tags"], "sorts": ["created_at", "title", "date", "duration", "rating100", "random"], "search": true, "favorite_scope": "local", "favorite_people": true,
	"home_layout": "libraries", "artwork": true, "cover_shape": "wide"}
const SCENE := "medialib://nas/scene/"
var checks := 0
var failures: Array[String] = []
var platform: Object
var menu: Node
var b: RefCounted
var layout := ""
var opened: Array = []

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(layout + ": " + label)
func latest(action_name: String) -> int:
	var found := -1
	for id in platform.requests:
		if platform.requests[id].action == action_name: found = maxi(found, int(id))
	return found
func asked(action_name: String) -> Dictionary: return platform.requests.get(latest(action_name), {})
func answer(action_name: String, data: Dictionary) -> void: platform.answer(latest(action_name), data)
func button(target: int) -> Dictionary:
	for item in menu._buttons:
		if int(item.target) == target and is_instance_valid(item.node): return item
	return {}
func shows(text: String) -> bool: return menu.find_children("*", "Label3D", true, false).any(func(label): return label.text.contains(text) and not label.is_queued_for_deletion())
func film(id: String, more := {}) -> Dictionary:
	return {"id": id, "uri": SCENE + id, "title": "Film " + id, "kind": "video", "basename": id + ".mp4", "duration_ms": 600000, "position_ms": 0, "watched": false, "has_cover": false}.merged(more, true)
func file(id: String, source: String, name: String, more := {}) -> Dictionary:
	return {"id": id, "source_id": source, "uri": SCENE + id + ("?source=" + source if source != "11" else ""), "title": "Trip", "basename": name, "duration_ms": 600000, "kind": "video", "markers": []}.merged(more, true)
func watched(uri: String, ms: int) -> void: menu.catalog.opened(uri, "Film", true); menu.catalog.progress(uri, ms, 600000)

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	for kind in [Classic, Modern]:
		layout = "modern" if kind == Modern else "classic"
		_home_and_groups(kind); _people(kind); _files(kind); _progress(kind)
	for failure in failures: push_error(failure)
	print("Media server stash: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _open(kind: GDScript, home := {}) -> void:
	if is_instance_valid(menu): menu.free()
	platform = Fixture.Platform.new(); menu = kind.new(); root.add_child(menu); opened = []
	if kind == Modern: menu.ui_prefs.layout = "modern"
	menu.catalog = Recent.new("user://test-stash-%d" % Time.get_ticks_usec())
	menu.attach_platform(platform); menu.toggle()
	check(menu._modern_finish() == (kind == Modern), "The layout under test is the one drawn")
	menu.chosen.connect(func(uri, _title): opened.append(uri))
	menu._activate(menu.NAV_BASE + menu.Section.MEDIA_SERVER)
	b = menu.server_browser; b.favorites = {}; b.saved = []
	b.display_preferences_path = "user://test-stash-views.cfg"; b.display_preferences = {}
	var server := {"id": "nas", "name": "NAS", "provider": "stash"}
	answer("servers", {"servers": [server]}); b.choose({"server_account": server})
	answer("home", {"capabilities": CAPABILITIES, "total": 9, "library_id": "", "recent_opened": [],
		"libraries": [{"id": "groups", "title": "Collections", "collection_type": "boxsets"}],
		"latest": [{"library": {"id": "", "title": ""}, "items": [film("1"), film("2")]}]}.merged(home, true))

func _home_and_groups(kind: GDScript) -> void:
	_open(kind, {"recent_opened": [film("7", {"position_ms": 90000, "server_played_ms": 5000})]})
	check(shows("Collections") and shows("Latest") and shows("Recently opened"), "Home has the groups, the newest and what was watched elsewhere")
	menu._activate(b.gallery.LIBRARY)
	check(asked("browse").library_id == "groups" and asked("browse").mode == "library", "The tile opens the groups")
	answer("browse", {"entries": [{"id": "2", "kind": "container", "container": true, "type": "BoxSet", "title": "Whole film", "child_count": 3, "has_cover": false}], "total": 1, "page": 1})
	check(menu.rows.size() == 1 and menu.rows[0].has("container_node") and not button(b.ACTION + 4).is_empty(), "A group is a folder in a list that can be sorted")
	menu._activate(b.ACTION + 3)
	check(menu.rows.any(func(row): return row.get("toggle") == "min_rating") and not menu.rows.any(func(row): return row.get("toggle") in ["watched", "resolution"]), "Groups are filtered by what a group has")
	b.back()
	b.action(b.ACTION + 2); menu.system_text_input.set_text("media_server_search", "whole"); b.action(b.ACTION + 26)
	check(asked("browse").library_id == "groups" and asked("browse").q == "whole", "A search among the groups stays there")
	answer("browse", {"entries": [{"id": "2", "kind": "container", "container": true, "title": "Whole film", "child_count": 3, "has_cover": false}], "total": 1, "page": 1})
	b.query.tags = ["5"]; menu._choose(menu.rows[0])
	check(asked("browse").parent_id == "2" and str(asked("browse").q).is_empty() and not asked("browse").has("tags"), "A group opens whole")
	answer("browse", {"entries": [film("1"), film("2"), film("3")], "total": 3, "page": 1})
	check(b.available_sorts().is_empty() and button(b.ACTION + 4).is_empty(), "Its films keep the order of the group")
	b.play_card(b.entries[1])
	check(opened == [SCENE + "2"] and b.playback_entries().map(func(item): return item.uri) == [SCENE + "1", SCENE + "2", SCENE + "3"], "and play on in it")
	menu.toggle() if not menu.visible else null
	b.choose({"detail_filter": {"id": "5", "name": "VR"}, "category": "tags"})
	check(asked("browse").tags == ["5"] and str(asked("browse").library_id).is_empty() and not asked("browse").has("mode"), "A tag lists films, not groups")
	b._navigate("home"); answer("home", {"capabilities": CAPABILITIES, "libraries": [{"id": "groups", "title": "Collections"}], "library_id": ""})
	b.choose({"library": {"id": "groups", "title": "Collections"}}); b._navigate("all")
	check(str(asked("browse").library_id).is_empty() and not asked("browse").has("mode"), "All is every film")

func _people(kind: GDScript) -> void:
	_open(kind); var people: RefCounted = b.people
	b.favorites = {"nas": [film("4")]}
	menu._activate(b.ACTION + 17)
	check(b.entries.size() == 1 and not button(people.PEOPLE).is_empty(), "Starred films are this headset's, beside the server's performers")
	menu._activate(people.PEOPLE)
	check(asked("browse").mode == "people" and asked("browse").favorites, "The second tab asks the server")
	answer("browse", {"entries": [{"id": "5", "kind": "person", "name": "Ann", "title": "Ann", "favorite": true, "has_cover": false}], "total": 1, "page": 1})
	check(menu.rows.size() == 1 and menu.rows[0].has("person"), "A performer is a card")
	menu._choose(menu.rows[0]); answer("browse", {"entries": [film("1")], "total": 1, "page": 1})
	menu._activate(people.STAR)
	check(asked("favorite").scene_id == "5" and asked("favorite").favorite == false, "The heart on the page is the server's")
	answer("favorite", {"scene_id": "5", "favorite": false}); b.back()
	check(people.listed() and b.entries.is_empty() and b.favorites.nas.size() == 1, "Taken off there, the films of this headset untouched")
	menu._activate(people.FILMS)
	check(b.entries.size() == 1 and b.entries[0].id == "4", "The first tab still lists them")

func _files(kind: GDScript) -> void:
	var parts := [file("4", "13", "trip_1.mp4", {"part_label": "#1"}), file("4", "11", "trip_2.mp4", {"part_label": "#2", "position_ms": 90000}), file("4", "12", "trip_10.mp4", {"part_label": "#3"})]
	var scene := film("4", {"title": "Trip", "part_count": 3, "position_ms": 90000, "server_played_ms": 5000})
	var detail: Dictionary = scene.merged({"parts": parts, "part_index": 1, "description": ""}, true)
	_open(kind); b.choose({"scene": scene}); answer("detail", {"detail": detail})
	check(b.gallery.selected_part == 1 and b.gallery.playback_node().uri == SCENE + "4" and shows("#3  trip_10.mp4 · 10:00") and menu._tips[b.gallery.PART + 2] == "trip_10.mp4", "The scene opens on its own file and names the others")
	b.detail.parts = range(1, 4).map(func(i): return file("4", str(i), "Lake_Trip_2026_180_SBS_part%d.mp4" % i)); menu.refresh()
	check(shows("#2  …part2.mp4 · 10:00") and menu._tips[b.gallery.PART + 1] == "Lake_Trip_2026_180_SBS_part2.mp4", "Of long names with one beginning the rest is shown")
	b.detail.parts = parts; menu.refresh()
	check(int(b.gallery.playback_node().position_ms) == 90000, "where the server left it")
	menu._activate(b.gallery.PART + 2)
	menu._activate(b.ACTION + 30)
	check(opened == [SCENE + "4?source=12"], "The third file plays (issue 39)")
	check(b.playback_entries().map(func(item): return item.uri) == parts.map(func(part): return part.uri), "The files follow each other")

	# Played straight from a card: the scene's own file first, the others after it.
	_open(kind); b.choose({"library": {"id": "", "title": ""}}); answer("browse", {"entries": [scene, film("5")], "total": 2, "page": 1})
	b.play_card(b.entries[0]); check(asked("detail").scene_id == "4" and opened.is_empty(), "A card with several files asks for them")
	answer("detail", {"detail": detail})
	check(opened == [SCENE + "4"] and b.playback_entries().size() == 3, "and plays the scene's own")

	# A file watched on this headset is the one to go on with, whatever shares its scene.
	_open(kind); watched(SCENE + "4?source=12", 30000)
	b.choose({"scene": scene}); answer("detail", {"detail": detail})
	check(b.gallery.selected_part == 2 and int(b.gallery.playback_node().position_ms) == 30000 and int(b.detail.parts[0].get("position_ms", 0)) == 0, "The file begun here is chosen, at its own place")

	# Copies of one length are versions.
	_open(kind); b.choose({"scene": film("7")})
	answer("detail", {"detail": film("7", {"description": "", "versions": [file("7", "11", "8k.mp4", {"version_name": "8k.mp4", "default_version": true}), file("7", "22", "4k.mp4", {"version_name": "4k.mp4", "default_version": false})]})})
	check(shows("8k.mp4") and not button(b.ACTION + 59).is_empty(), "Copies of one film are versions")
	menu._activate(b.ACTION + 59); menu._choose(menu.rows[1]); menu._activate(b.ACTION + 30)
	check(opened == [SCENE + "7?source=22"], "and the other one plays")

func _progress(kind: GDScript) -> void:
	_open(kind, {"recent_opened": [film("7", {"position_ms": 90000, "server_played_ms": int(Time.get_unix_time_from_system() * 1000) + 60000}), film("8", {"position_ms": 40000, "server_played_ms": 1000}), film("9", {"position_ms": 20000})]})
	watched(SCENE + "7", 10000); watched(SCENE + "8", 70000)
	var rows: Array = b.home_recent_entries(); var places := {}
	for row in rows: places[row.id] = int(row.position_ms)
	check(places == {"7": 90000, "8": 70000, "9": 20000}, "The newer of server and headset counts %s" % [places])
	check(rows[0].id == "7" and rows.back().id == "9", "The latest watched comes first, one without a date last")
	b.choose({"scene": film("7"), "recent_opened": false}); answer("detail", {"detail": film("7", {"description": "", "position_ms": 90000, "server_played_ms": int(Time.get_unix_time_from_system() * 1000) + 60000})})
	check(int(b.gallery.playback_node().position_ms) == 90000, "So it does on the film's page")
	b.back(); var sent: int = platform.next; var node: Dictionary = b.home_recent_entries().filter(func(row): return row.id == "8")[0]
	b.play_card(node)
	check(opened == [SCENE + "8"] and platform.next == sent, "A film from history opens at once, without asking for episode numbers")
