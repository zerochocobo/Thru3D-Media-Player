extends SceneTree
## A file-type switch redraws only the files in folders, recent files and cloud listings; the page
## must match a full redraw.
const Library := preload("res://scripts/modern_ui/library.gd")
const Favorites := preload("res://scripts/favorite_store.gd")
const Recent := preload("res://scripts/recent_files.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const Capture := preload("res://scripts/menu_composition.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	signal media_list(id: int, payload: String)
	func media_smb_browse(_server: String, _path: String) -> int: return 1

class Cloud extends Object:
	signal media_list(id: int, payload: String)
	var calls: Array[Dictionary] = []
	func media_cloud_page_options(path: String, offset: int, _force: bool, order: String, _folder: String, size: int, _subtitles: bool) -> int:
		calls.append({"path": path, "offset": offset, "order": order, "page_size": size}); return calls.size()
	func media_cloud_cancel(_id: int) -> void: pass
	func respond(entries: Array, next_offset: int = -1) -> void:
		var call: Dictionary = calls.back()
		media_list.emit(calls.size(), JSON.stringify({"state": "ready", "path": call.path, "offset": call.offset, "order": call.order,
			"page_size": call.page_size, "raw_count": entries.size(), "raw_ids": entries.map(func(entry): return entry.cloud_id),
			"entries": entries, "total": entries.size() if next_offset < 0 else -1, "next_offset": next_offset}))

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); print("FAILED: " + message)

func _initialize() -> void: run.call_deferred()

## Every visible control and caption with its place, state and colours.
func page(menu: Node3D) -> Array:
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)
	menu._update_highlights()
	var items: Array = []
	for button in menu._buttons:
		var node: Node3D = button.node
		if not is_instance_valid(node) or not node.is_visible_in_tree(): continue
		var texts := PackedStringArray()
		for label in node.find_children("*", "Label3D", true, false): texts.append(label.text + str(label.modulate))
		items.append(str([button.target, button.enabled, button.base_color, button.foreground,
			node.material_override.get_shader_parameter("surface_color") if node is GeometryInstance3D and node.material_override is ShaderMaterial else null, (menu.global_transform.affine_inverse() * node.global_position).snappedf(0.0001), texts]))
	var labels: Array = menu._labels.duplicate()
	if is_instance_valid(menu._list): labels.append_array(menu._list.get_children().filter(func(node): return node is Label3D))
	for label: Label3D in labels:
		if is_instance_valid(label) and label.is_visible_in_tree():
			items.append(str([label.text, label.modulate, (menu.global_transform.affine_inverse() * label.global_position).snappedf(0.0001)]))
	items.append(str(["clear tip", menu._tips.get(menu.CLEAR_HISTORY, "")]))
	items.sort()
	return items

## Tooltips and owed card actions of the drawn rows, by target and slot.
func row_state(menu: Node3D) -> Array:
	var keys := {}
	for button in menu._buttons:
		if not menu._row_target(button.target): continue
		var slot: int = button.target - Library.ROW_BASE
		for base in [Library.ROW_BASE] + menu.collections.CARD_ACTIONS: keys[base + slot] = true
	for button in menu._buttons:
		if button.target >= Library.ROW_BASE: keys[button.target] = true
	var items: Array = []
	for key in keys: items.append(str([key, menu._tips.get(key, "")]))
	for row_id in menu.collections._pending_actions:
		var pending: Dictionary = menu.collections._pending_actions[row_id]
		items.append(str(["owed", row_id, pending.args[0], pending.args[1].get("uri", ""), pending.args[2].snappedf(0.0001), pending.parent == menu._list]))
	items.sort()
	return items

var carried := 0
func row_nodes(menu: Node3D) -> Dictionary:
	var nodes := {}
	for index in menu._row_records:
		for button in menu._row_records[index].buttons:
			if menu._row_target(button.target): nodes[str(menu.rows[index].get("uri", index))] = button.node
	return nodes

func make_library() -> Node3D:
	var menu := Library.new()
	if OS.get_cmdline_user_args().has("modern"):
		menu.ui_prefs.layout = "modern"
		menu.ui_prefs.apply_theme(ConfigFile.new())
	return menu

func side_column(menu: Node3D) -> Node:
	if menu.ui_prefs.modern():
		for button in menu._buttons:
			if button.target == Library.NAV_BASE: return button.node
	return menu._side.get_child(0) if menu._side.get_child_count() > 0 else null

## Switches through [values]; each switch must draw what a full redraw draws. [settle] finishes
## work a switch leaves for later frames. Returns how many switches kept the navigation column.
func sweep(menu: Node3D, tag: String, values: Array, settle: Callable = Callable()) -> int:
	var kept := 0
	for value in values:
		if not menu._buttons.any(func(button): return button.target == Library.FILTER_BASE + value): continue
		var side := side_column(menu)
		var before := row_nodes(menu)
		click(menu, Library.FILTER_BASE + value)
		if settle.is_valid(): settle.call()
		var after := row_nodes(menu)
		for uri in after: if before.has(uri) and is_instance_valid(before[uri]) and before[uri] == after[uri]: carried += 1
		check(menu.media_filter == value, "%s/filter %d switches the file type" % [tag, value])
		if is_instance_valid(side) and side_column(menu) == side: kept += 1
		var fast := page(menu)
		var fast_state := row_state(menu)
		menu.refresh()
		var full := page(menu)
		var full_state := row_state(menu)
		check(fast_state == full_state, "%s/filter %d keeps the tooltips and owed actions a full redraw makes: %s vs %s" % [tag, value,
			fast_state.filter(func(item): return not full_state.has(item)).slice(0, 3), full_state.filter(func(item): return not fast_state.has(item)).slice(0, 3)])
		check(fast == full, "%s/filter %d draws what a full redraw draws: %s vs %s" % [tag, value,
			fast.filter(func(item): return not full.has(item)).slice(0, 3), full.filter(func(item): return not fast.has(item)).slice(0, 3)])
	return kept

func click(menu: Node3D, target: int) -> void:
	var node: Node3D = menu._buttons.filter(func(button): return button.target == target)[0].node
	var origin := node.to_global(Vector3(0, 0, 1)); var direction := -node.global_basis.z
	menu.press_pointer("right_hand", origin, direction, true); menu.release_pointer("right_hand", origin, direction, true)

func run() -> void:
	var menu := make_library(); menu.platform = Host.new()
	menu.collections.store = Favorites.new("user://library-filter-redraw")
	root.add_child(menu); menu.set_process(false); menu.visible = true
	var files: Array = []
	for i in 4: files.append({"id": "share/f%d" % i, "title": "Folder %d" % i, "container": true})
	for i in 14: files.append({"uri": "smb://s/share/v%d.mp4" % i, "title": "Video %d.mp4" % i, "kind": "video"})
	for i in 9: files.append({"uri": "smb://s/share/p%d.jpg" % i, "title": "Photo %d.jpg" % i, "kind": "image"})
	for i in 3: files.append({"uri": "smb://s/share/b%d.epub" % i, "title": "Book %d.epub" % i, "kind": "book"})
	for i in 2: files.append({"uri": "smb://s/share/m%d.mp3" % i, "title": "Song %d.mp3" % i, "kind": "audio"})
	var no_books := files.filter(func(entry): return entry.get("kind", "") != "book")
	for listing in [files, no_books]:
		for view in ["grid", "list"]:
			menu.section = Library.Section.SMB; menu._smb_server = "s"; menu._smb_path = "share"
			menu._smb_entries = listing; menu.view_mode = view; menu.media_filter = 0; menu.refresh()
			var previous := 0
			for value in [1, 2, Library.BOOK_FILTER, Library.MUSIC_FILTER, 0, 2, 1, Library.BOOK_FILTER, 0]:
				var tag := "%s/%d entries/filter %d" % [view, listing.size(), value]
				var side := side_column(menu)
				click(menu, Library.FILTER_BASE + value)
				check(menu.media_filter == value, tag + " switches the file type")
				var fast := page(menu)
				var kept: bool = side != null and is_instance_valid(side) and side_column(menu) == side
				menu.refresh()
				var full := page(menu)
				check(fast == full, tag + " draws what a full redraw draws: " + str(fast.filter(func(item): return not full.has(item)).slice(0, 3)) + " vs " + str(full.filter(func(item): return not fast.has(item)).slice(0, 3)))
				# Song selection comes and goes with music, so that switch redraws the page; images
				# and an empty book shelf only change the files.
				if value != Library.MUSIC_FILTER and previous != Library.MUSIC_FILTER: check(kept, tag + " keeps the navigation column")
				if menu.rows.is_empty(): check(menu.text_snapshot().contains("—") or menu._list.get_children().any(func(node): return node is Label3D and node.text == "—"), tag + " marks the empty type")
				previous = value
				if value == Library.MUSIC_FILTER: check(menu.text_snapshot().contains(menu.I18n.t("Select music")), tag + " offers song selection")
	# Reused rows follow a listing patched in place and the folder they belong to.
	menu.media_filter = 0; menu.view_mode = "list"; menu._smb_entries = files; menu.refresh()
	files[5].title = "Renamed.mp4"; menu.refresh()
	check(menu.rows.any(func(row): return row.title == "Renamed.mp4"), "A renamed file shows its new name")
	menu.rows[0].title = "Scribbled"; menu.refresh()
	check(not menu.rows.any(func(row): return row.title == "Scribbled"), "Drawn rows never write into the reused ones")
	var before: String = str(menu.rows[6].location)
	menu._smb_path = "share/other"; menu.refresh()
	check(str(menu.rows[6].location) != before, "Rows of the same listing in another folder carry that folder")
	recent_and_cloud()
	for failure in failures: push_error(failure)
	print("Library filter redraw: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func recent_and_cloud() -> void:
	preload("res://scripts/i18n.gd").use("en")
	Privacy.vault = null; Privacy.configure("all")
	var recent := Recent.new("user://library-filter-redraw-recent/%d" % Time.get_ticks_usec())
	for i in 9: recent.opened("file:///Clips/video%d.mp4" % i, "Video %d" % i, false)
	recent.progress("file:///Clips/video8.mp4", 85000, 500000)
	for i in 5: recent.opened("smb://nas/Photos/photo%d.jpg" % i, "Photo %d" % i, false, "image")
	for view in ["grid", "list"]:
		var menu := make_library(); menu.collections.store = Favorites.new("user://library-filter-redraw-favorites")
		root.add_child(menu); menu.set_process(false); menu.visible = true
		menu.catalog = recent; menu.section = Library.Section.RECENT; menu.view_mode = view; menu.refresh()
		carried = 0
		var kept := sweep(menu, "recent/" + view, [1, 2, 0, 2, 1, 0])
		check(carried >= 8, "recent/%s switches carry the rows that stay: %d" % [view, carried])
		check(kept == 6, "recent/%s switches keep the navigation column: %d of 6" % [view, kept])
		check(str(menu._tips.get(menu.CLEAR_HISTORY, "")) == "Clear history", "recent/%s clear tip follows the type" % view)
		click(menu, Library.FILTER_BASE + 2)
		check(str(menu._tips.get(menu.CLEAR_HISTORY, "")) == "Clear image history", "recent/%s clear tip names images" % view)
		menu.free()
	card_actions(recent)
	for view in ["list", "grid"]: reflow_planes(recent, view)
	# What a headset's history holds: progress bars, books, PDFs and archives beside the clips.
	var mixed := Recent.new("user://library-filter-redraw-mixed/%d" % Time.get_ticks_usec())
	for i in 7:
		mixed.opened("file:///Clips/clip%d.mp4" % i, "Clip %d" % i, false)
		if i % 2 == 0: mixed.progress("file:///Clips/clip%d.mp4" % i, 60000 * (i + 1), 600000)
	for i in 3: mixed.opened("smb://nas/Photos/shot%d.jpg" % i, "Shot %d" % i, false, "image")
	for i in 3: mixed.opened("file:///Books/book%d.epub" % i, "Book %d" % i, false, "book")
	mixed.opened("file:///Books/manual.pdf", "Manual", false, "pdf")
	mixed.opened("file:///Comics/set.zip", "Set", false, "archive")
	for view in ["list", "grid"]: reflow_planes(mixed, view)
	var cloud := Cloud.new()
	var menu := make_library(); menu.collections.store = Favorites.new("user://library-filter-redraw-favorites")
	root.add_child(menu); menu.set_process(false); menu.attach_platform(cloud); menu.visible = true
	menu.section = Library.Section.CLOUD; menu.view_mode = "grid"
	var paging: RefCounted = menu.cloud_pagination
	paging.preferences.path = "user://library-filter-redraw-paging-%d.cfg" % Time.get_ticks_usec()
	menu._cloud_stack = [{"id": "/account", "title": "115", "provider": "115_open"}]
	var entries: Array = []
	for i in 60:
		var image := i % 3 == 0
		entries.append({"title": "%d.%s" % [i, "jpg" if image else "mp4"], "uri": "cloud://account/%d.%s" % [i, "jpg" if image else "mp4"],
			"cloud_id": str(i), "kind": "image" if image else "video"})
	# Paged: a type switch asks the provider again; the page still matches a full redraw.
	menu._load_cloud(); cloud.respond(entries.slice(0, 30), 30)
	var requests := cloud.calls.size()
	var side := side_column(menu)
	click(menu, Library.FILTER_BASE + 1)
	check(cloud.calls.size() == requests + 1, "cloud paged switch reloads the page")
	check(side_column(menu) == side, "cloud paged switch keeps the navigation column while loading")
	check(menu._labels.any(func(label): return label.text == menu.I18n.t("Loading…") and label.visible), "cloud paged loading shows Loading in the header")
	check(menu._buttons.filter(func(button): return button.target in [Library.CLOUD_NEXT, menu.CloudSearch.OPEN, menu.FileActions.SORT]).all(func(button): return not button.enabled),
		"cloud paged loading disables paging, search and sort")
	var loading := page(menu)
	menu.refresh()
	var loading_full := page(menu)
	check(loading == loading_full, "cloud paged loading draws what a full redraw draws: %s vs %s" % [loading.filter(func(item): return not loading_full.has(item)).slice(0, 3), loading_full.filter(func(item): return not loading.has(item)).slice(0, 3)])
	side = side_column(menu)
	cloud.respond(entries.slice(0, 30).filter(func(entry): return entry.kind == "video"), 30)
	check(side_column(menu) == side, "cloud paged page arriving keeps the navigation column")
	check(not menu._labels.any(func(label): return label.text == menu.I18n.t("Loading…") and label.visible), "cloud paged arrival hides Loading")
	var arrived := page(menu)
	menu.refresh()
	var arrived_full := page(menu)
	check(arrived == arrived_full, "cloud paged arrival draws what a full redraw draws: %s vs %s" % [arrived.filter(func(item): return not arrived_full.has(item)).slice(0, 3), arrived_full.filter(func(item): return not arrived.has(item)).slice(0, 3)])
	var kept_paged := sweep(menu, "cloud paged", [0, 1], func(): cloud.respond(entries.slice(0, 30).filter(func(entry): return menu.media_filter == 0 or entry.kind == "video"), 30))
	check(kept_paged == 2, "cloud paged switches keep the navigation column: %d of 2" % kept_paged)
	# Everything loaded: the type is filtered here, over frames, and only the list redraws.
	menu.media_filter = 0; menu.refresh()
	paging.start_all(); cloud.respond(entries)
	while not paging.batch.is_empty(): paging.tick()
	check(paging.mode == "all" and menu.rows.size() == 60, "cloud all loads every row")
	requests = cloud.calls.size()
	var settle := func():
		while not paging.batch.is_empty(): paging.tick()
	var kept := sweep(menu, "cloud all", [1, 2, 0, 1, 0], settle)
	check(kept == 5, "cloud all switches keep the navigation column: %d of 5" % kept)
	check(cloud.calls.size() == requests, "cloud all switches need no provider calls")
	check(menu.rows.size() == 60, "cloud all shows every row again")
	menu.free(); cloud.free()

## Recent cards make their hover actions when first pointed at, into the capture they belong to.
func card_actions(recent: RefCounted) -> void:
	var world := Node3D.new(); root.add_child(world)
	var camera := Camera3D.new(); world.add_child(camera)
	var menu := make_library(); menu.collections.store = Favorites.new("user://library-filter-redraw-favorites")
	world.add_child(menu); menu.set_process(false); menu.visible = true; menu.position.z = -1.4
	menu.catalog = recent; menu.section = Library.Section.RECENT; menu.view_mode = "grid"; menu.refresh()
	var capture := Capture.new(); world.add_child(capture)
	capture.configure(world, camera, null, [menu], false, true); capture.set_process(false)
	capture.update()
	var actions := func(slot: int) -> Array: return menu._buttons.filter(func(button): return button.get("collection_hover", -1) == Library.ROW_BASE + slot)
	check(menu._buttons.all(func(button): return not button.has("collection_hover")), "Recent cards draw without their hover actions")
	check(str(menu._tips.get(menu.collections.REMOVE_ROW, "")) == "Remove from recent", "Hover action tooltips are ready before the actions")
	# The first hover also makes the tooltip; settle that before watching the second card.
	var first: Node3D = menu._buttons.filter(func(button): return button.target == Library.ROW_BASE)[0].node
	menu.update_pointer("right_hand", first.to_global(Vector3(0, -0.08, 0.6)), -first.global_basis.z, true)
	capture.update()
	var tile: Node3D = menu._buttons.filter(func(button): return button.target == Library.ROW_BASE + 1)[0].node
	menu.update_pointer("right_hand", tile.to_global(Vector3(0, -0.08, 0.6)), -tile.global_basis.z, true)
	var made: Array = actions.call(1)
	check(made.size() == 2 and made.all(func(button): return button.node.visible), "Pointing at a card makes and shows its two actions")
	check(actions.call(2).is_empty(), "Other cards still owe theirs")
	check(not capture.geometry_dirty and made.all(func(button): return button.node.layers & capture.eye_camera.cull_mask == 0),
		"New actions join the list's capture without regrouping the menu")
	menu.update_pointer("right_hand", tile.to_global(Vector3(0, -0.08, 0.6)), -tile.global_basis.z, true)
	check(actions.call(1).size() == 2, "Pointing again makes nothing twice")
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)
	check(actions.call(1).all(func(button): return not button.node.visible), "Leaving the card hides its actions")
	# Scrolling the card away frees its actions with it.
	menu._set_scroll(menu._max_scroll())
	if menu._recycled() and menu._first_line() > 0:
		check(actions.call(1).is_empty() or not menu._row_records.has(1), "A recycled card takes its actions along")
	# A card a type switch carries to another slot makes its actions there, as a fresh card would.
	menu._set_scroll(0.0); menu.media_filter = 0; menu.refresh()
	var photos: Array = menu.rows.filter(func(row): return str(row.get("uri", "")).ends_with(".jpg"))
	var first_photo: int = menu.rows.find(photos[1])
	var moved: Node3D = menu._buttons.filter(func(button): return button.target == Library.ROW_BASE + first_photo)[0].node
	click(menu, Library.FILTER_BASE + 2)
	var carried_tile: Array = menu._buttons.filter(func(button): return button.node == moved)
	check(first_photo > 0 and carried_tile.size() == 1 and carried_tile[0].target == Library.ROW_BASE + 1, "The second photo card is carried from slot %d to slot 1" % first_photo)
	var placed := func() -> Array:
		var tile0: Node3D = menu._buttons.filter(func(button): return button.target == Library.ROW_BASE + 1)[0].node
		menu.update_pointer("right_hand", tile0.to_global(Vector3(0, -0.08, 0.6)), -tile0.global_basis.z, true)
		var result: Array = actions.call(1).map(func(button): return str([button.target, button.enabled, menu._tips.get(button.target, ""),
			(tile0.global_transform.affine_inverse() * button.node.global_position).snappedf(0.0001), button.rect.size]))
		menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)
		result.sort()
		return result
	var carried_actions: Array = placed.call()
	menu.refresh()
	var fresh_actions: Array = placed.call()
	check(carried_actions.size() == 2 and carried_actions == fresh_actions, "A carried card's actions match a fresh card's: %s vs %s" % [carried_actions, fresh_actions])
	capture.shutdown("test_complete"); capture.queue_free(); world.queue_free()

## A type switch reflows the list inside the planes it already has: no regathering of the menu,
## every list node on the plane of its render bit, inside the plane's captured rectangle.
func reflow_planes(recent: RefCounted, view: String) -> void:
	var world := Node3D.new(); root.add_child(world)
	var camera := Camera3D.new(); world.add_child(camera)
	var menu := make_library(); menu.collections.store = Favorites.new("user://library-filter-redraw-favorites")
	world.add_child(menu); menu.set_process(false); menu.visible = true; menu.position.z = -1.4
	menu.catalog = recent; menu.section = Library.Section.RECENT; menu.view_mode = view; menu.media_filter = 0; menu.refresh()
	var capture := Capture.new(); world.add_child(capture)
	capture.configure(world, camera, null, [menu], false, true); capture.set_process(false)
	# The pointer is drawn with the first press; let its regathering settle before watching.
	var filter_node: Node3D = menu._buttons.filter(func(button): return button.target == Library.FILTER_BASE)[0].node
	menu.update_pointer("right_hand", filter_node.to_global(Vector3(0, 0, 1)), -filter_node.global_basis.z, true)
	capture.update()
	var scrollbars := {}
	var repainted := []
	var offered: Array = menu._buttons.map(func(button): return button.target - Library.FILTER_BASE).filter(func(value): return value >= 0 and value <= Library.LAST_FILTER)
	var values: Array = []
	for value in offered: values.append_array([value, 0] if value else [])
	values.append_array(offered); values.reverse()
	for value in values:
		# As on the headset: the ray rests on the icon and its tooltip shows; holding the trigger
		# puts the tip away. Both regather before the release switches the file type.
		var icon: Node3D = menu._buttons.filter(func(button): return button.target == Library.FILTER_BASE + value)[0].node
		menu.pointer_held = Callable()
		menu.update_pointer("right_hand", icon.to_global(Vector3(0, 0, 1)), -icon.global_basis.z, true)
		capture.update()
		menu.pointer_held = func(_hand: String) -> bool: return true
		menu.update_pointer("right_hand", icon.to_global(Vector3(0, 0, 1)), -icon.global_basis.z, true)
		capture.update()
		var list: Node3D = menu._list
		var same: bool = menu.media_filter == value
		var held: Array = capture.slots.filter(func(slot): return slot.used and slot.nodes.any(func(node): return is_instance_valid(node) and list.is_ancestor_of(node))).map(func(slot): return slot.index)
		click(menu, Library.FILTER_BASE + value)
		if menu._feature_page():
			var row: Dictionary = menu._resume_row()
			var action := "Browse files" if row.is_empty() else "Continue watching"
			check(menu._banner.caption.text == menu.I18n.t(action), "Banner binding after filter %d" % value)
			check(menu._banner.elapsed.text.is_empty() == row.is_empty(), "Banner time follows filter %d" % value)
		check(same or held.all(func(index): return capture._partial.has(index)),
			"%s/filter %d repaints every plane its old rows were on: %s of %s" % [view, value, capture._partial, held])
		check(menu._list == list and not capture.geometry_dirty, "%s/filter %d reflows without regathering the menu" % [view, value])
		var used: int = capture.slots.filter(func(slot): return slot.used).size()
		# Modern navigation shares the list plane. Only classic has an untouched side slot.
		var untouched := 0 if menu.ui_prefs.modern() else 1
		check(not capture.dirty and (same or not capture._partial.is_empty()) and capture._partial.size() <= used - untouched,
			"%s/filter %d repaints only the planes it changed: %d of %d" % [view, value, capture._partial.size(), used])
		repainted.append(capture._partial.size())
		capture.update()
		var misplaced := []
		for node in menu._list.find_children("*", "VisualInstance3D", true, false):
			if node.has_meta("menu_eye_buffer") or not node.is_visible_in_tree(): continue
			var holders: Array = capture.slots.filter(func(slot): return slot.used and slot.nodes.has(node))
			if holders.size() != 1 or holders[0].camera.cull_mask != node.layers: misplaced.append(node.name); continue
			var slot: Dictionary = holders[0]
			var local: Vector3 = (slot.relative.affine_inverse() * (capture._root_pose().affine_inverse() * node.global_transform)).origin
			if not slot.rect.grow(0.001).has_point(Vector2(local.x, local.y)): misplaced.append(str(node.name) + " outside")
		check(misplaced.is_empty(), "%s/filter %d puts every list node on its plane: %s" % [view, value, misplaced.slice(0, 4)])
		var bar: Array = menu._buttons.filter(func(button): return button.target == Library.SCROLLBAR)
		var bar_nodes: Array = bar.map(func(button): return button.node) + ([menu._bar_thumb] if is_instance_valid(menu._bar_thumb) else [])
		scrollbars[bar.size()] = scrollbars.get(bar.size(), 0) + 1
		check(bar.size() == (1 if menu._max_scroll() > 0 else 0) and bar_nodes.size() == bar.size() * 2
			and bar_nodes.all(func(node): return capture.slots.filter(func(slot): return slot.used and slot.nodes.has(node) and slot.camera.cull_mask == node.layers).size() == 1),
			"%s/filter %d keeps a scrollbar exactly when the list scrolls, on its plane" % [view, value])
	print("%s repainted planes per switch: %s" % [view, repainted])
	if view == "list": check(scrollbars.size() == 2, "%s switches both add and drop the scrollbar: %s" % [view, scrollbars])
	capture.shutdown("test_complete"); capture.queue_free(); world.queue_free()
