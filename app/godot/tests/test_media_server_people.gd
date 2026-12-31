extends SceneTree
## Starred performers of a media server: the second tab of the favorites and the heart on a performer's page.
## Both layouts, through the buttons themselves.
const Modern := preload("res://scripts/modern_ui/library.gd")
const Classic := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const CAPABILITIES := {"sorts": ["created_at", "title"], "search": true, "favorite_scope": "server", "artwork": true, "home_layout": "libraries",
	"facets": ["genres", "performers"], "navigation": [], "favorite_people": true}
var checks := 0
var failures: Array[String] = []
var platform: Object
var menu: Node
var b: RefCounted
var layout := ""

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(layout + ": " + label)

func latest(action_name: String) -> int:
	var found := -1
	for id in platform.requests:
		if platform.requests[id].action == action_name: found = maxi(found, int(id))
	return found

func asked(action_name: String) -> Dictionary: return platform.requests.get(latest(action_name), {})
func films(count: int) -> Array: return range(count).map(func(i): return {"id": "f%d" % i, "title": "Film %d" % i, "kind": "video", "has_cover": false})
func actors(from: int, count: int) -> Array:
	return range(from, from + count).map(func(i): return {"id": "p%d" % i, "name": "Actor %02d" % i, "title": "Actor %02d" % i, "kind": "person", "favorite": true, "has_cover": false})
func button(target: int) -> Dictionary:
	for item in menu._buttons:
		if int(item.target) == target and is_instance_valid(item.node): return item
	return {}
func _lit(target: int) -> bool: return button(target).base_color == menu.SELECTED
func shows(text: String) -> bool: return menu._labels.any(func(label): return is_instance_valid(label) and label.text == text)
func answer(action_name: String, data: Dictionary) -> void: platform.answer(latest(action_name), data)
func person(id: String) -> void: menu._choose(menu.rows.filter(func(row): return row.get("person", {}).get("id", "") == id)[0])

func _initialize() -> void: call_deferred("_run")
func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	for kind in [Classic, Modern]:
		layout = "modern" if kind == Modern else "classic"
		_walk(kind)
	for failure in failures: push_error(failure)
	print("Media server people: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _open(kind: GDScript, capabilities: Dictionary) -> void:
	platform = Fixture.Platform.new(); menu = kind.new(); root.add_child(menu)
	if kind == Modern: menu.ui_prefs.layout = "modern"
	menu.attach_platform(platform); menu.toggle()
	check(menu._modern_finish() == (kind == Modern), "The layout under test is the one drawn")
	menu._activate(menu.NAV_BASE + menu.Section.MEDIA_SERVER)
	b = menu.server_browser
	b.display_preferences_path = "user://test-people-views.cfg"; b.display_preferences = {}
	var server := {"id": "nas", "name": "NAS", "provider": "emby"}
	answer("servers", {"servers": [server]}); b.choose({"server_account": server})
	answer("home", {"capabilities": capabilities, "total": 1, "library_id": "", "libraries": [{"id": "lib", "title": "Films", "collection_type": "movies"}]})

func _walk(kind: GDScript) -> void:
	_open(kind, CAPABILITIES)
	var people: RefCounted = b.people
	b.display_preferences = {"nas": {"mode": "list", "size": 2}}

	# The heart in the toolbar opens the films; the second tab lists the people, by name and with nothing to sort or filter.
	menu._activate(b.ACTION + 17)
	check(asked("browse").favorites and not asked("browse").has("mode"), "The favorites open on the films")
	answer("browse", {"entries": films(3), "total": 3, "page": 1})
	check(not button(people.FILMS).is_empty() and not button(people.PEOPLE).is_empty(), "The favorites have two tabs")
	check(_lit(b.ACTION + 17) and not _lit(b.ACTION + 100), "The heart is the page that is open, not All")
	check(not button(b.ACTION + 4).is_empty() and button(b.ACTION + 4).rect.position.x >= button(people.PEOPLE).rect.end.x, "The tabs end before the sort button")
	menu._activate(people.PEOPLE)
	check(asked("browse").favorites and asked("browse").mode == "people" and str(asked("browse").library_id).is_empty(), "The second tab asks for people")
	answer("browse", {"entries": [], "total": 0, "page": 1})
	check(shows("Tap the heart on a performer's page to add them here"), "An empty tab says where its people come from")
	menu._activate(people.FILMS)
	answer("browse", {"entries": films(3), "total": 3, "page": 1})
	check(b.scene_view() == "list" and not shows("Tap the heart on a performer's page to add them here"), "The films keep the view chosen for them")
	menu._activate(people.PEOPLE)
	var sent: int = platform.next
	answer("browse", {"entries": actors(0, 48), "total": 55, "page": 1})
	check(menu.rows.size() == 48 and menu.rows[0].title == "Actor 00" and b.grid(), "People are cards, whatever view the films have")
	check(platform.next == sent, "People without a portrait ask for none")
	check(button(b.ACTION + 3).is_empty() and button(b.ACTION + 4).is_empty() and button(b.ACTION + 160).is_empty(), "No sort, filter or view that would do nothing")
	menu._activate(people.PEOPLE)
	check(platform.next == sent, "The open tab is not read again")
	b.more()
	check(asked("browse").page == 2 and asked("browse").start_index == 48 and asked("browse").mode == "people", "The list reads on")
	answer("browse", {"entries": actors(48, 7), "total": 55, "page": 2})
	check(b.entries.size() == 55 and b.end_reached, "All of them are listed")

	# From the list the star is known; taking it off takes the card away on the way back.
	person("p1")
	check(asked("browse").performers == ["p1"] and asked("browse").all_libraries and not asked("browse").has("mode") and latest("person") < 0, "A card opens the performer's films, with the star already known")
	answer("browse", {"entries": films(2), "total": 2, "page": 1})
	check(shows("Actor 01") and button(people.STAR).enabled and menu._tips[people.STAR] == "Favorited", "The page names the performer and shows the star")
	menu._activate(people.STAR)
	check(asked("favorite").scene_id == "p1" and asked("favorite").favorite == false and not button(people.STAR).enabled, "The heart takes the star off, once")
	answer("favorite", {"scene_id": "p1", "favorite": false})
	check(menu._tips[people.STAR] == "Favorite", "The heart follows the server's answer")
	b.back()
	check(people.listed() and b.entries.size() == 54 and b.total == 54 and not menu.rows.any(func(row): return row.person.id == "p1"), "Back in the list the card is gone")
	b.action(b.ACTION + 2); menu.system_text_input.set_text("media_server_search", "actor"); b.action(b.ACTION + 26)
	check(asked("browse").q == "actor" and asked("browse").mode == "people" and asked("browse").favorites, "A search in the tab stays among the people")
	answer("browse", {"entries": actors(2, 1), "total": 1, "page": 1})

	# From a film the star has to be asked for; a failed answer leaves a usable heart.
	b.open_actor({"id": "a9", "name": "Someone"})
	check(asked("person").scene_id == "a9" and b.busy, "A film's performer is asked about")
	answer("browse", {"entries": films(2), "total": 2, "page": 1})
	check(menu._tips[people.STAR] == "Favorite", "Unknown is drawn as not starred")
	answer("person", {"person": {"id": "a9", "favorite": true}})
	check(menu._tips[people.STAR] == "Favorited" and menu.status.is_empty(), "The answer fills the heart")
	b.choose({"scene": films(1)[0]}); answer("detail", {"detail": films(1)[0].merged({"actors": [{"id": "a7", "name": "Other"}], "uri": "medialib://nas/scene/f0"})})
	b.open_actor({"id": "a7", "name": "Other"})
	answer("browse", {"entries": films(1), "total": 1, "page": 1})
	b.choose({"scene": films(1)[0]}) # leaves before the answer
	b.back()
	check(people.person.id == "a7" and asked("person").scene_id == "a7" and b.pending.values().any(func(req): return req.action == "person"), "Back on the page the star is asked for again")
	platform.answer(latest("person"), {"state": "error", "error": "Server unavailable"})
	check(menu.status.is_empty() and button(people.STAR).enabled, "A star that cannot be read is no error of the page")
	menu._activate(people.STAR)
	check(asked("favorite").scene_id == "a7" and asked("favorite").favorite, "The heart still adds the star")
	answer("favorite", {"scene_id": "a7", "favorite": true})
	b.back(); b.back()
	check(people.shown() and people.person == {"id": "a9", "name": "Someone", "favorite": true}, "Each page on the way back has its own performer")

	# A series opened from the page is not the performer's any more.
	b.choose({"container_node": {"id": "show", "title": "Show", "type": "Series", "container": true}})
	answer("browse", {"entries": films(1), "total": 1, "page": 1})
	check(not people.shown() and button(people.STAR).is_empty(), "No heart over a series' episodes")
	menu.free(); platform.free()

	# A server that keeps no such stars looks as before.
	_open(kind, CAPABILITIES.merged({"favorite_people": false}, true))
	menu._activate(b.ACTION + 17)
	answer("browse", {"entries": films(3), "total": 3, "page": 1})
	check(button(b.people.PEOPLE).is_empty() and shows("Favorites"), "Other servers have no tabs")
	b.open_actor({"id": "a9", "name": "Someone"})
	answer("browse", {"entries": films(2), "total": 2, "page": 1})
	check(latest("person") < 0 and button(b.people.STAR).is_empty() and shows("Someone"), "Other servers have no heart")
	menu.free(); platform.free()
