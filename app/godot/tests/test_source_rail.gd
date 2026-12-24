extends SceneTree
## The modern library's source rail: icons at rest, names once a ray has rested on it.
## Every step is driven through real rays and a counted clock.
const Library := preload("res://scripts/modern_ui/library.gd")
const Rail := preload("res://scripts/modern_ui/source_rail.gd")
const Cast := preload("res://scripts/cast_panel.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const Navigation := preload("res://tests/test_library_navigation_memory.gd")
const Colors := preload("res://scripts/ui_theme.gd")
const I18n := preload("res://scripts/i18n.gd")
const Chrome := preload("res://scripts/modern_ui/library_chrome.gd")
const WIDE_BOARD := Chrome.RIGHT - Chrome.LEFT + Chrome.WIDE * 2.0 + Chrome.MARGINS
const STEP := 0.02
var checks := 0
var failures: Array[String] = []

class Receiver extends Navigation.Platform:
	func dlna_receiver_enable(_value: bool) -> bool: return true
	func media_smb_servers() -> String: return "[]"

class Menu extends Library:
	var news := ""
	func _reminder_version() -> String: return news
	## The board a form stands on.
	var narrow := false
	func _wide() -> bool: return not narrow and super()

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAIL: ", label)

func item(menu: Node3D, id: int) -> Dictionary:
	for entry in menu.rail._items:
		if entry.button.target == id: return entry
	return {}

## A ray at [point] of the menu's plane, held there for [seconds].
func rest(menu: Node3D, point: Vector2, seconds: float) -> void:
	for i in roundi(seconds / STEP):
		var origin: Vector3 = menu.to_global(Vector3(point.x, point.y, 0.5))
		menu.update_pointer("right_hand", origin, -menu.global_basis.z.normalized(), true)
		menu.rail.tick(menu, STEP)

func hit(menu: Node3D, point: Vector2) -> int:
	var origin: Vector3 = menu.to_global(Vector3(point.x, point.y, 0.5))
	return menu.ray_hit(origin, -menu.global_basis.z.normalized()).get("target", 0)

func box(menu: Node3D) -> Rect2:
	var plate: MeshInstance3D = menu.rail._plate
	return Rect2(Vector2(plate.position.x, plate.position.y) - plate.mesh.size * 0.5, plate.mesh.size)

func board(menu: Node3D) -> Rect2:
	var plate: MeshInstance3D = menu._backdrop
	return Rect2(Vector2(plate.position.x, plate.position.y) - plate.mesh.size * 0.5, plate.mesh.size)

func make(platform: Object) -> Menu:
	var menu := Menu.new()
	menu.experience._catalog.clear()
	menu.catalog = Demo.Catalog.new()
	root.add_child(menu)
	menu.attach_platform(platform)
	menu.visible = true
	menu.set_process(false)
	menu.ui_prefs.layout = "modern"
	menu.section = Library.Section.RECENT
	menu.refresh()
	return menu

func layouts(menu: Menu, tag: String) -> void:
	var span := box(menu)
	check(span.size.x <= Rail.MAX_WIDTH + 0.0001, tag + " fits the board's width")
	check(absf(span.get_center().x - menu._backdrop.position.x) < 0.0001, tag + " is centred over the board")
	check(is_equal_approx(span.size.y, Rail.REST) and span.position.y > board(menu).end.y, tag + " rests above the board")
	var right := -INF
	for entry in menu.rail._items:
		var area: Rect2 = entry.button.rect
		check(area.position.x >= right - 0.0001, tag + " columns keep apart")
		right = area.end.x
		check(not entry.caption.visible and entry.glyph.is_visible_in_tree(), tag + " shows icons only at rest")
		check(not entry.caption.text.ends_with("…"), tag + " has a whole name: " + entry.caption.text)
		var centre := area.get_center()
		check(hit(menu, centre) == entry.button.target, tag + " takes the ray at rest")
	check(right <= span.end.x + 0.0001, tag + " ends inside the capsule")
	# PICO's 56 dp for the eyes, of the 1280 dp its window is across.
	var least := WIDE_BOARD * 56.0 / 1280.0
	check(menu.rail._items.all(func(entry): return minf(entry.button.rect.size.x, entry.button.rect.size.y) >= least), tag + " has targets the eyes can hold")
	var pictures := {}
	for entry in menu.rail._items: pictures[entry.glyph.material_override.albedo_texture] = true
	check(pictures.size() == menu.rail._items.size(), tag + " tells every item apart by its icon alone")

func run() -> void:
	var platform := Receiver.new()
	var menu := make(platform)
	for language in I18n.ids():
		I18n.use(language)
		for news in ["", "0.20.8"]:
			menu.news = news
			menu.refresh()
			layouts(menu, "%s %s" % [language, news])
			check(not item(menu, Cast.TOGGLE).is_empty(), language + " keeps the cast switch")
			check(item(menu, Library.WHATS_NEW).is_empty() == news.is_empty(), language + " keeps the update notice")
			var places: Array = menu.rail._items.map(func(entry): return entry.button.node.global_position)
			menu.narrow = true
			menu.refresh()
			check(board(menu).size.x < WIDE_BOARD - 0.5 and board(menu).size.x >= box(menu).size.x, "%s %s stays within a form's board" % [language, news])
			check(places == menu.rail._items.map(func(entry): return entry.button.node.global_position), "%s %s keeps every icon where it was on a form's board" % [language, news])
			menu.narrow = false
			# The page's own name is bold, and in German the longest of them.
			menu.section = Library.Section.SETTINGS
			menu.refresh()
			for entry in menu.rail._items: check(not entry.caption.text.ends_with("…"), "%s %s names the page whole: %s" % [language, news, entry.caption.text])
			menu.section = Library.Section.RECENT
			menu.refresh()
	behaviour(menu)
	folder(menu)
	choosing(menu)
	palettes(menu)
	menu.free()
	var plain := make(Navigation.Platform.new())
	layouts(plain, "no receiver")
	plain.ui_prefs.layout = "classic"
	plain.refresh()
	check(not plain.rail.drawn() and plain._side.visible, "the classic column has no rail")
	plain.rail.tick(plain, 1.0)
	plain.free()
	I18n.use("en")
	print("Source rail: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if not failures.is_empty() else 0)

func behaviour(menu: Menu) -> void:
	I18n.use("en")
	menu.cast_state = {"enabled": true, "name": "Thru3D"}
	menu.refresh()
	menu.rail.rest(); menu.rail.pose(menu)
	var local := item(menu, Library.NAV_BASE + Library.Section.LOCAL)
	var smb := item(menu, Library.NAV_BASE + Library.Section.SMB)
	var closed := box(menu)
	var icon_y: float = local.glyph.global_position.y
	var at: Vector2 = local.button.rect.get_center()
	var name_at := Vector2(local.x, closed.end.y - Rail.NAME_DROP)
	check(hit(menu, name_at) != Library.NAV_BASE + Library.Section.LOCAL, "no invisible name takes the ray")
	rest(menu, at, 0.12)
	check(menu.rail.progress == 0.0, "a glance opens nothing")
	rest(menu, Vector2(0.13, 0.0), 0.1)
	rest(menu, at, 0.12)
	check(menu.rail.progress == 0.0, "two glances do not add up")
	var paints := [0]
	var count := func(_nodes): paints[0] += 1
	menu.composition_nodes_changed.connect(count)
	rest(menu, at, 0.14)
	check(menu.rail.progress > 0.0 and menu.rail.progress < 1.0, "it is on its way")
	rest(menu, at, Rail.MOVE + 0.04)
	menu.composition_nodes_changed.disconnect(count)
	check(menu.rail.progress == 1.0 and paints[0] > 2, "it opens and every step reaches the layer")
	var opened := box(menu)
	check(is_equal_approx(opened.end.y, closed.end.y) and is_equal_approx(opened.size.x, closed.size.x), "the top edge and the width stay")
	check(is_equal_approx(opened.size.y, Rail.TALL), "it grows downwards")
	var shade: MeshInstance3D = menu.rail._shade
	check(shade.visible and board(menu).grow(0.0001).encloses(Rect2(Vector2(shade.position.x, shade.position.y) - shade.mesh.size * 0.5, shade.mesh.size)), "open, its shadow falls on the panel and nowhere else")
	check(absf(local.glyph.global_position.y - icon_y) < 0.0001 and is_equal_approx(local.button.rect.get_center().x, at.x), "icons stay where they were")
	check(menu.rail._items.all(func(entry): return entry.caption.visible and entry.caption.modulate.a == 1.0), "every item is named")
	check(hit(menu, name_at) == Library.NAV_BASE + Library.Section.LOCAL, "the name takes the ray too")
	check(board(menu).merge(closed).encloses(opened), "the menu's bounds, and so its density, do not change")
	# Named sources need no second name; the others say what the name cannot.
	check(local.button.get("tip_muted", false) and menu._tips.has(local.button.target), "a named source has a silent tip")
	check(not (menu._tooltip and menu._tooltip.visible), "no tip beside the name")
	rest(menu, item(menu, Cast.TOGGLE).button.rect.get_center(), 0.1)
	check(menu._tooltip and menu._tooltip.visible, "the cast switch still tells its state")
	check(menu.rail.progress == 1.0, "going along the rail keeps it open")
	rest(menu, smb.button.rect.get_center(), 0.1)
	rest(menu, Vector2(0.13, 0.0), Rail.LEAVE - 0.1)
	check(menu.rail.progress == 1.0, "a short absence keeps it open")
	rest(menu, Vector2(0.13, 0.0), 0.14 + Rail.MOVE)
	check(menu.rail.progress == 0.0 and is_equal_approx(box(menu).size.y, Rail.REST), "it closes once left")
	check(not menu.rail._shade.visible, "at rest it throws none")
	check(hit(menu, name_at) != Library.NAV_BASE + Library.Section.LOCAL, "its names are gone for the ray as well")
	menu._drag = {"hand": "left_hand", "target": 0}
	rest(menu, at, 0.6)
	check(menu.rail.progress == 0.0, "a held drag crossing it opens nothing")
	menu._drag = {}
	menu.rail.wanted = true
	menu.rail.tick(menu, 1.0)
	menu.visible = false
	menu.rail.tick(menu, STEP)
	check(menu.rail.progress == 0.0 and not menu.rail.wanted, "a hidden menu comes back closed")
	menu.visible = true
	menu.cast_state = {}

## Opened, it covers nothing of the fullest header: a path and every folder tool.
func folder(menu: Menu) -> void:
	menu.section = Library.Section.LOCAL
	menu._local_stack = [{"id": "/disk", "title": "Disk"}]
	for view in ["grid", "list"]:
		menu.load_view_mode(view)
		menu._load_section()
		menu.refresh()
		menu.rail.wanted = true
		menu.rail.tick(menu, 1.0)
		var span := box(menu)
		var own: Array = menu.rail._items.map(func(entry): return entry.button.target)
		for button in menu._buttons:
			if own.has(button.target) or button.node.get_parent() != menu: continue
			check(not span.intersects(button.rect), "%s: the open rail is clear of %d" % [view, button.target])
			if button.enabled and board(menu).encloses(button.rect):
				check(hit(menu, button.rect.get_center()) == button.target, "%s: %d still takes the ray" % [view, button.target])
		menu.rail.rest()
	menu._local_stack = []

func choosing(menu: Menu) -> void:
	menu.section = Library.Section.RECENT
	menu.refresh()
	var id: int = Library.NAV_BASE + Library.Section.TOOLBOX
	var at: Vector2 = item(menu, id).button.rect.get_center()
	var plain: Texture2D = item(menu, id).glyph.material_override.albedo_texture
	var origin: Vector3 = menu.to_global(Vector3(at.x, at.y, 0.5))
	menu.press_pointer("right_hand", origin, -menu.global_basis.z.normalized(), true)
	menu.release_pointer("right_hand", origin, -menu.global_basis.z.normalized(), true)
	check(menu.section == Library.Section.TOOLBOX, "one press chooses a source")
	rest(menu, at, 0.18)
	check(menu.rail.progress == 1.0, "the choice names itself at once")
	menu.refresh()
	check(menu.rail.progress == 1.0 and is_equal_approx(box(menu).size.y, Rail.TALL), "a redraw keeps it open")
	var current := item(menu, id)
	check(current.glyph.material_override.albedo_texture != plain, "the current source has the solid icon")
	var filled: Array = menu.rail._items.filter(func(entry): return entry.button.base_color.a > 0.0)
	check(filled.size() == 1 and filled[0].button.target == id, "one filled capsule")

func palettes(menu: Menu) -> void:
	var before := Colors.current
	for option in Colors.OPTIONS:
		Colors.use(option.value)
		menu.refresh()
		for entry in menu.rail._items:
			var ink := luminance(entry.button.foreground)
			var under := luminance(entry.button.base_color if entry.button.base_color.a > 0.0 else menu.PANEL)
			var ratio := (maxf(ink, under) + 0.05) / (minf(ink, under) + 0.05)
			check(ratio >= 4.5, "%s contrast %.2f" % [option.value, ratio])
	Colors.use(before)

func luminance(color: Color) -> float:
	var linear := color.srgb_to_linear()
	return 0.2126 * linear.r + 0.7152 * linear.g + 0.0722 * linear.b
