extends SceneTree
## A list draws one line more than it shows. Whatever belongs to a line that is out of view stays out
## of view with it: nothing of a hidden row may stand over the filters and keys below the list.
const Library := preload("res://scripts/modern_ui/library.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const Fake := preload("res://tests/test_library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Shelf := preload("res://tests/test_komga_shelf.gd")
const Store := preload("res://scripts/favorite_store.gd")
const COUNT := 40
var checks := 0
var failures := 0
var starred := 0

class Many extends Demo.Catalog:
	func list_recent() -> Array[Dictionary]:
		var rows: Array[Dictionary] = []
		for i in COUNT:
			var source: String = ["smb://nas/media/%d.mp4", "file:///sdcard/Movies/%d.mp4", "cloud://quark/%d.mp4", "dlna://box/%d.mp4"][i % 4] % i
			rows.append({"uri": source, "title": "片子 %d" % i, "kind": "video", "position_ms": 60000, "duration_ms": 7200000})
		return rows

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	if failures < 20: print("FAIL: ", label)

func rows_of() -> Array:
	return range(COUNT).map(func(i): return {"id": "/sdcard/Movies/%d" % i, "uri": "file:///sdcard/Movies/%d.mp4" % i, "title": "片子 %d.mp4" % i,
		"kind": "folder" if i % 7 == 0 else "image" if i % 3 == 0 else "video", "size": 1000 + i, "modified": i})

## The parts of the list in view that lie outside every row in view, by height.
func strays(menu: Node3D) -> Array:
	var shown: Array = []
	for button in menu._buttons:
		if menu._row_target(int(button.target)) and menu._list.is_ancestor_of(button.node) and button.node.is_visible_in_tree():
			shown.append(Vector2(button.rect.position.y, button.rect.end.y) + Vector2.ONE * menu._list.position.y)
	var found: Array = []
	for node in menu._list.find_children("*", "VisualInstance3D", true, false):
		if not node.is_visible_in_tree() or node.has_meta("list_plane_probe"): continue
		var y: float = menu.to_local(node.global_position).y
		if not shown.any(func(span): return y >= span.x - 0.001 and y <= span.y + 0.001): found.append("%s %.3f" % [node.get_class(), y])
	return found

func sweep(menu: Node3D, tag: String) -> void:
	check(menu._list.get_child_count() > 4, tag + " has rows")
	var top: float = menu._max_scroll()
	# The classic home shows its whole page at once.
	check(top > 0.0 or tag == "classic recent grid", tag + " is longer than its page")
	for step in [0.0, 0.2, 0.5, 0.8, 1.0, 1.4, 2.0, 1.0, 0.0, top - 0.3, top]:
		menu._set_scroll(clampf(step, 0.0, top))
		var found := strays(menu)
		check(found.is_empty(), "%s at %.1f: %d left over, %s" % [tag, step, found.size(), found.slice(0, 3)])

## Book covers carry their star beside them, in the list itself.
func shelf(layout: String) -> void:
	var platform := Shelf.Platform.new()
	var menu := Library.new()
	root.add_child(menu)
	menu.attach_platform(platform)
	menu.collections.store = Store.new("user://list-edges-%s-%d" % [layout, Time.get_ticks_usec()])
	menu.ui_prefs.layout = layout
	menu.toggle()
	menu.set_process(false)
	menu.section = Library.Section.MEDIA_SERVER
	var browser: RefCounted = menu.server_browser
	browser.display_preferences_path = "user://list-edges-%s-%d.cfg" % [layout, Time.get_ticks_usec()]
	browser.load_display_preferences()
	browser.server = {"id": "srv", "provider": "komga", "name": "Books"}
	browser.capabilities = {"home_layout": "libraries", "artwork": true, "bookshelf": true, "sorts": ["title"], "navigation": ["series"]}
	browser.view = "scenes"
	browser.entries = range(COUNT).map(func(i): return {"id": "b-%d" % i, "title": "Book %d" % i, "kind": "book",
		"uri": "medialib://srv/book/%d.epub" % i, "format": "EPUB", "ready": true, "has_cover": true})
	browser.total = COUNT
	for view in ["grid", "list"]:
		browser.set_display(view)
		menu.refresh()
		var stars: int = menu._buttons.filter(func(button): return button.target >= browser.shelf.stars.STAR_ROW and button.target < browser.shelf.stars.STAR_ROW + 100).size()
		if stars: starred += 1
		sweep(menu, "%s shelf %s, %d stars" % [layout, view, stars])
	menu.free()

func run() -> void:
	I18n.use("zh")
	for layout in ["classic", "modern"]:
		var menu := Library.new()
		menu.experience._catalog.clear()
		menu.catalog = Many.new()
		root.add_child(menu)
		menu.attach_platform(Fake.FakePlatform.new())
		menu.ui_prefs.layout = layout
		menu.visible = true
		menu.set_process(false)
		for view in ["grid", "list"]:
			menu.section = Library.Section.RECENT
			menu.load_view_mode(view)
			menu.collections.switch_tab(0)
			menu.refresh()
			sweep(menu, "%s recent %s" % [layout, view])
			menu.section = Library.Section.LOCAL
			menu._local_stack = [{"id": "/sdcard/Movies", "title": "Movies"}]
			menu._local_entries.assign(rows_of())
			menu.refresh()
			sweep(menu, "%s folder %s" % [layout, view])
			menu.file_actions.editing = true
			menu.refresh()
			sweep(menu, "%s folder, choosing files %s" % [layout, view])
			menu.file_actions.editing = false
			menu._local_stack = []
		menu.free()
		shelf(layout)
	check(starred >= 2, "book covers have their stars")
	print("List edges: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
