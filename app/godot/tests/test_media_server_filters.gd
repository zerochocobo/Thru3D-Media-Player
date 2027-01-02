extends SceneTree
## The funnel of a media server: what is ticked in a list of tags, types, people or studios can be applied
## there, and survives the way back to the filters page. Both layouts, pressed with the ray.

const Menu := preload("res://scripts/modern_ui/library.gd")
const Browser := preload("res://scripts/media_server_browser.gd")
const Fixture := preload("res://tests/test_media_servers.gd")
const CAPS := {"navigation": ["genres", "tags", "folders"], "facets": ["genres", "tags", "performers", "studios"], "filters": ["watched", "min_rating"],
	"sorts": ["created_at", "title"], "favorite_scope": "server", "search": true, "unclassified": ["genres", "tags"], "exclude_facets": ["tags"],
	"tag_match_all": true, "home_layout": "libraries", "artwork": true}
const FUNNEL := Browser.ACTION + 3
const INCLUDE := Browser.ACTION + 7
const MATCH := Browser.ACTION + 8
const APPLY := Browser.ACTION + 11
const TAGS := [{"id": "Sea", "name": "Sea"}, {"id": "Night", "name": "Night"}]
const LISTS := {"genres": [{"id": "Drama", "name": "Drama"}], "tags": TAGS, "performers": [{"id": "p1", "name": "Ann"}], "studios": [{"id": "s1", "name": "Blue"}]}
var checks := 0
var failures: Array[String] = []
var layout := ""
var menu: Node3D
var platform: Object
var b: RefCounted

func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures.append(layout + ": " + label)

func _initialize() -> void: call_deferred("_run")

func films(count: int) -> Array:
	return range(1, count + 1).map(func(i): return {"id": str(i), "title": "Film %d" % i, "uri": "medialib://p/scene/%d" % i, "duration_ms": 60000, "has_cover": false})

func waiting(action: String) -> int:
	for id in b.pending:
		if b.pending[id].action == action: return int(id)
	return -1

func answer(action: String, data: Dictionary) -> Dictionary:
	var id := waiting(action)
	if id < 0: check(false, "a request is waiting: " + action); return {}
	var asked: Dictionary = platform.requests[id]
	platform.answer(id, data)
	return asked

func button(target: int) -> Dictionary:
	for item in menu._buttons:
		if item.target == target and item.enabled and item.node.is_visible_in_tree(): return item
	return {}

func box(item: Dictionary) -> Rect2:
	var at: Vector3 = menu.to_local(item.node.global_position)
	return Rect2(Vector2(at.x, at.y) - item.rect.size / 2.0, item.rect.size)

func press(target: int) -> void:
	var item := button(target)
	if item.is_empty(): check(false, "a button to press: %d" % target); return
	var direction: Vector3 = item.node.global_position.normalized()
	check(menu.press_pointer("right_hand", Vector3.ZERO, direction, true), "the ray reaches button %d" % target)
	menu.release_pointer("right_hand", Vector3.ZERO, direction, true)

func press_row(matches: Callable) -> void:
	for i in menu.rows.size():
		if matches.call(menu.rows[i]): press(Menu.ROW_BASE + i); return
	check(false, "a row to press")

func open_list(category: String) -> void:
	press_row(func(row): return row.get("category", "") == category)
	check(b.view == "candidates" and b.kind == category, "the list opens: " + category)
	answer("candidates", {"entries": LISTS[category], "total": LISTS[category].size()})

func tick(id: String) -> void: press_row(func(row): return row.get("candidate", {}).get("id", "") == id)

func ticked(id: String) -> String:
	for row in menu.rows:
		if row.get("candidate", {}).get("id", "") == id: return row.icon
	return ""

func counted(category: String) -> String:
	for row in menu.rows:
		if row.get("category", "") == category: return row.detail
	return ""

func begin(capabilities: Dictionary = CAPS) -> void:
	platform = Fixture.Platform.new(); menu = Menu.new()
	root.add_child(menu); menu.ui_prefs.layout = layout
	menu.attach_platform(platform); menu.toggle()
	menu.position = Vector3(0, 0, -2)
	check(menu._modern_finish() == (layout == "modern"), "the layout asked for is the one drawn")
	menu._activate(Menu.NAV_BASE + Menu.Section.MEDIA_SERVER)
	b = menu.server_browser
	answer("servers", {"servers": [{"id": "p", "name": "NAS", "provider": "emby"}]})
	menu._choose(menu.rows[0])
	answer("home", {"capabilities": capabilities, "total": 3, "libraries": [{"id": "lib", "title": "Mixed", "collection_type": "mixed"}], "recent": [], "resume": []})
	b.choose({"library": {"id": "lib", "title": "Mixed", "collection_type": "mixed"}})
	answer("browse", {"entries": [{"id": "folder", "title": "Folder", "container": true, "has_cover": false}], "total": 1})
	b.choose({"container_node": {"id": "folder", "title": "Folder", "container": true, "has_cover": false}})
	answer("browse", {"entries": films(3), "total": 3})

func finish() -> void: menu.free(); platform.free()

func in_folder(asked: Dictionary, label: String) -> void:
	check(asked.get("parent_id", "") == "folder" and asked.get("mode", "") == "folders" and asked.get("library_id", "") == "lib" and int(asked.get("page", 0)) == 1, label + " keeps the open folder")

## Ticked in the list and applied there.
func apply_in_list() -> void:
	begin()
	var steps: int = b.history.size(); var before: Dictionary = b.query.duplicate(true)
	press(FUNNEL)
	var place := box(button(APPLY))
	open_list("tags")
	check(not button(APPLY).is_empty() and box(button(APPLY)).is_equal_approx(place), "Apply keeps its place in the list")
	var sent: int = platform.next
	tick("Sea")
	check(ticked("Sea") == "check" and platform.next == sent and b.view == "candidates", "ticking waits for Apply, so several can be ticked")
	press(APPLY)
	var asked := answer("browse", {"entries": films(1), "total": 1})
	check(asked.get("tags", []) == ["Sea"], "the ticked tag is asked for")
	in_folder(asked, "a tag applied in the list")
	check(b.view == "scenes" and b.entries.size() == 1 and b.chips.map(func(chip): return chip.label) == ["Sea"], "the filtered list shows its condition")
	check(b.history.size() == steps + 1, "the filter pages leave no steps behind")
	# Opened again, the funnel knows what is on.
	press(FUNNEL); check(counted("tags") == "1", "the filters page counts the applied tag")
	open_list("tags"); check(ticked("Sea") == "check" and ticked("Night") == "circle", "the applied tag is ticked")
	menu.navigate_back(); menu.navigate_back()
	check(b.view == "scenes" and b.query.tags == ["Sea"] and b.entries.size() == 1, "looking at the filters changes nothing")
	menu.navigate_back()
	check(b.view == "scenes" and b.query == before and b.entries.size() == 3 and b.folder_path.size() == 1, "Back leads to the folder as it was")
	finish()

## Ticked in several lists, then applied on the filters page.
func apply_after_back() -> void:
	begin()
	var steps: int = b.history.size()
	press(FUNNEL)
	open_list("tags"); tick("Sea"); press(INCLUDE); tick("Night"); press(MATCH)
	check(ticked("Night") == "minus", "a tag can be excluded")
	press(Browser.ACTION)
	check(b.view == "filters" and counted("tags") == "2", "both tags are still there on the filters page")
	for pick in [["genres", "Drama"], ["performers", "p1"], ["studios", "s1"]]:
		open_list(pick[0]); tick(pick[1]); menu.navigate_back()
		check(b.view == "filters" and counted(pick[0]) == "1", "the filters page keeps " + pick[0])
	b.choose({"toggle": "watched"})
	press(APPLY)
	var asked := answer("browse", {"entries": films(1), "total": 1})
	check(asked.get("tags") == ["Sea"] and asked.get("exclude_tags") == ["Night"] and asked.get("all_tags") == false, "included, excluded and any-match tags are asked for")
	check(asked.get("genres") == ["Drama"] and asked.get("performers") == ["p1"] and asked.get("studios") == ["s1"] and asked.get("watched") == true, "the other conditions are asked for with them")
	in_folder(asked, "several conditions")
	check(b.chips.any(func(chip): return chip.label == "Ann") and b.chips.any(func(chip): return chip.label == "− Night"), "conditions keep their names")
	check(b.history.size() == steps + 1, "one step back to the list before the filters")
	finish()

func leave_without_apply() -> void:
	begin()
	var before: Dictionary = b.query.duplicate(true); var sent: int = platform.next
	press(FUNNEL); open_list("tags"); tick("Sea"); menu.navigate_back(); menu.navigate_back()
	check(b.view == "scenes" and b.query == before and b.entries.size() == 3 and platform.next == sent + 1, "leaving the filters without Apply drops what was ticked")
	press(FUNNEL); check(counted("tags") == "0", "nothing is left for the next time")
	# Unticked again on a second visit to the list.
	open_list("tags"); tick("Sea"); menu.navigate_back(); open_list("tags")
	check(ticked("Sea") == "check", "the list shows what was ticked before")
	tick("Sea"); menu.navigate_back()
	check(counted("tags") == "0", "unticking survives the way back too")
	finish()

func search_in_list() -> void:
	begin()
	press(FUNNEL); open_list("tags"); tick("Night")
	press(Browser.ACTION + 2); menu.system_text_input.set_text("media_server_search", "Se"); b.action(Browser.ACTION + 26)
	check(answer("candidates", {"entries": [TAGS[0]], "total": 1}).get("q", "") == "Se", "the list is searched")
	tick("Sea"); menu.navigate_back()
	check(b.view == "candidates" and ticked("Sea") == "check" and ticked("Night") == "check", "back in the whole list, both are ticked")
	menu.navigate_back()
	check(b.view == "filters" and counted("tags") == "2", "and both are on the filters page")
	open_list("tags")
	press(Browser.ACTION + 2); b.action(Browser.ACTION + 25)
	check(b.view == "candidates" and ticked("Sea") == "check", "a cancelled search keeps them")
	press(Browser.ACTION + 2); menu.system_text_input.set_text("media_server_search", "Se"); b.action(Browser.ACTION + 26)
	# Applied before the found tags have arrived.
	var late := waiting("candidates")
	press(APPLY)
	check(late in platform.cancelled, "a list still loading is given up")
	platform.answer(late, {"entries": [TAGS[0]], "total": 1})
	check(b.view == "scenes" and answer("browse", {"entries": films(1), "total": 1}).get("tags", []) == ["Night", "Sea"], "Apply works while the list is loading")
	menu.navigate_back()
	check(b.view == "scenes" and not b.query.has("tags") and b.entries.size() == 3, "Back skips the searched list as well")
	finish()

func uncategorized() -> void:
	begin()
	b._navigate("tags"); answer("candidates", {"entries": TAGS, "total": 2})
	menu._choose(menu.rows[0])
	check(answer("browse", {"entries": films(2), "total": 2}).get("unclassified", "") == "tags", "the films without tags")
	press(FUNNEL); open_list("genres"); tick("Drama")
	check(b.query.get("unclassified", "") == "tags", "a type goes together with having no tags")
	menu.navigate_back(); open_list("tags"); tick("Sea"); press(APPLY)
	var asked := answer("browse", {"entries": films(1), "total": 1})
	check(asked.get("tags", []) == ["Sea"] and not asked.has("unclassified"), "a tag takes the place of having none")
	finish()

func clear_of_the_rest() -> void:
	for artwork in [true, false]:
		begin(CAPS.merged({"artwork": artwork}, true))
		press(FUNNEL)
		press_row(func(row): return row.get("category", "") == "tags")
		answer("candidates", {"entries": range(48).map(func(i): return {"id": str(i), "name": "Tag %d" % i}), "total": 133})
		menu.status = "Connection failed"; menu.refresh()
		if button(APPLY).is_empty(): check(false, "Apply is there when the list fails"); finish(); continue
		var apply := box(button(APPLY))
		for other in menu._buttons:
			if other.target == APPLY or not other.node.is_visible_in_tree() or other.target == Menu.SCROLLBAR: continue
			check(not box(other).intersects(apply), "Apply is clear of button %d, large panel %s" % [other.target, artwork])
		finish()

func _run() -> void:
	preload("res://scripts/i18n.gd").use("en")
	var asked := OS.get_cmdline_user_args()
	for name in asked if not asked.is_empty() else PackedStringArray(["classic", "modern"]):
		layout = name
		apply_in_list(); apply_after_back(); leave_without_apply(); search_in_list(); uncategorized(); clear_of_the_rest()
	for failure in failures: push_error(failure)
	print("media server filters: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)
