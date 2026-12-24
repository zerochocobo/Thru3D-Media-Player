extends "res://tests/test_cinema_background_menu.gd"
## Shares the real scene menu and ray helpers with the single-room tests.
const Map := preload("res://scripts/environments/cinema_seat_map.gd")
const Blueprint := preload("res://scripts/environments/cinema_blueprint.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/cinema-hall-menu")
var viewport: SubViewport
var commands := []

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1440, 1260)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_4X
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.54
	camera.position.z = 1.0
	viewport.add_child(camera)
	camera.current = true
	var library := Catalog.new()
	library.directory = output.path_join("fixture")
	viewport.add_child(library)
	var menu := Menu.new()
	menu.library = library
	var decor := {"available":false, "place":"", "rows":[]}
	menu.scene_decor = Node.new()
	viewport.add_child(menu.scene_decor)
	menu.state_provider = func(_mode): return {"choice":"cinema", "selected":"cinema", "cinema_seats":true, "scene_decor":decor}
	menu.command.connect(func(op, value):
		if op in ["switch_cinema_hall", "take_cinema_seat", "cinema_decor", "decor_add"]: commands.append([op, value]))
	viewport.add_child(menu)
	I18n.use("zh")
	menu.open("global")
	var halls := {}
	for id in Map.Halls.PUBLIC:
		var plan := Blueprint.manifest(id)
		halls[id] = {"screen":plan.screen, "seats":plan.seats, "default":plan.default_seat,
			"last":plan.default_seat, "current":"I12" if id == "grand_cinema" else ""}
	halls.scope_cinema.last = "G10"
	menu.show_seats({"hall":"grand_cinema", "halls":halls})
	check(button(menu,Map.HALL+3).is_empty(), "The hidden tab is absent before discovery")
	check(menu.seat_map._art._covers.size() == 3 and not menu.seat_map._art._covers.has(Map.VHS),
		"Only the three public halls load photographs")
	check(button(menu,Menu.DECOR).is_empty(), "No decorating shortcut in public halls")
	menu._activate(Map.HALL+3)
	check(commands.is_empty(), "A stale button cannot reveal the locked room")
	await _shot("grand")
	tap(menu,Map.HALL+1)
	var map = menu.seat_map
	check(map.hall == "scope_cinema" and map.selected == "G10" and commands.is_empty(), "Scope previews its own last seat")
	await _shot("scope")
	var found := {}
	for zone in 6:
		tap(menu,Map.AREA+zone)
		_check_targets(menu, found)
		tap(menu,Map.ALL)
	check(found.size() == 120, "All 120 scope seats are reachable")
	tap(menu,Map.AREA+4)
	tap(menu,Map.SEAT+8+3)
	check(map.selected == "F08", "Scope rear centre section includes F08")
	tap(menu,Map.SEAT+3)
	check(map.selected == "E08", "Scope rear centre section includes E08")
	tap(menu,Map.HALL+2)
	found.clear()
	_check_targets(menu, found)
	check(found.size() == 28 and button(menu,Map.ALL).is_empty() and map.selected == "C04",
		"Studio shows 28 seats directly and starts at C04")
	tap(menu,Map.SEAT+3*8+6)
	check(map.selected == "D07", "Last studio chair")
	tap(menu,Map.SEAT+3*8+3)
	check(map.selected == "D04" and commands.is_empty(), "Selecting another chair does not confirm it")
	await _shot("studio")
	tap(menu,Map.HALL+1)
	check(map.selected == "E08" and commands.is_empty(), "Unconfirmed choices survive tab changes without loading a room")
	tap(menu,Map.CONFIRM)
	check(commands == [["switch_cinema_hall", {"hall":"scope_cinema", "seat":"E08"}]], "Only confirmation requests a public hall")
	menu.navigate_back()
	halls[Map.VHS] = {"current":"", "default":"A01", "last":"A01", "screen":{"position":[0,1.12,0]},
		"seats":[{"id":"A01", "row":1, "column":1, "eye_position":[0,1.12,1.95]}]}
	menu.show_seats({"hall":"grand_cinema", "halls":halls})
	check(button(menu,Map.HALL+3).node.get_child(0).text == "?", "The first visit is a mystery")
	check(not menu.seat_map._art._covers.has(Map.VHS), "The question mark never requests the hidden photograph")
	await _shot("discovered")
	tap(menu,Map.HALL+3)
	check(commands.size() == 2 and commands.back() == ["switch_cinema_hall", {"hall":Map.VHS, "seat":"A01"}],
		"One tap enters the single-sofa room")
	menu.navigate_back()
	halls[Map.VHS].current = "A01"
	menu.show_seats({"hall":Map.VHS, "halls":halls, "revealed":true, "decor":1})
	check(button(menu,Map.HALL+3).node.get_child(0).text == I18n.t("VHS room"), "The room keeps its name after discovery")
	check(menu.seat_map._art._covers.has(Map.VHS), "The room shows its own photograph after discovery")
	check(button(menu,Map.CONFIRM).is_empty() and button(menu,Map.SEAT).is_empty(), "No seat grid in the single-sofa room")
	check(button(menu,Menu.DECOR).is_empty(), "No shortcut before the room is available")
	menu._activate(Menu.DECOR)
	check(menu.view == "seats", "Stale decorating commands are ignored")
	decor.available = true
	decor.place = "dark"
	menu.refresh()
	check(button(menu,Menu.DECOR).is_empty(), "The shortcut never edits another place")
	decor.place = Map.VHS
	menu.refresh()
	check(not button(menu,Menu.DECOR).is_empty(), "Decorating is available directly below the posters")
	await _shot("vhs")
	for option in [2, 0, 1]:
		tap(menu,Map.DECOR+option)
		check(commands.back() == ["cinema_decor", option] and menu.seat_map.decor == option, "Select posters %d" % option)
	for language in preload("res://scripts/i18n.gd").ids():
		I18n.use(language)
		menu.refresh()
		_check_fit(menu)
		check(button(menu,Map.DECOR+1).node.get_child(0).text == I18n.t("Drama")
			and button(menu,Map.DECOR+2).node.get_child(0).text == I18n.t("Sci-fi"), "Poster choices " + language)
		if language == "en": await _shot("vhs-en")
		tap(menu,Map.HALL)
		check(button(menu,Menu.DECOR).is_empty(), "Public seating charts hide the private room shortcut")
		tap(menu,Map.AREA+4)
		_check_fit(menu)
		if language == "ja": await _shot("grand-detail-ja")
		tap(menu,Map.HALL+3)
	check(commands.size() == 5, "Returning to the active room tab does not reload its model")
	tap(menu,Map.HALL+2)
	tap(menu,Map.CONFIRM)
	check(commands.back() == ["switch_cinema_hall", {"hall":"studio_cinema", "seat":"C04"}],
		"Users can return to a public theatre from the VHS room")
	menu.navigate_back()
	halls[Map.VHS].current = ""
	menu.show_seats({"hall":Map.VHS, "halls":halls, "revealed":true, "decor":0})
	check(not button(menu,Menu.DECOR).rect.intersects(button(menu,Map.CONFIRM).rect), "Decorate and sit are separate targets")
	tap(menu,Map.CONFIRM)
	check(commands.back() == ["take_cinema_seat", "A01"], "A viewer who walked away can return to the sofa")
	tap(menu,Menu.DECOR)
	check(menu.view == "decor" and menu.seat_map == null, "The shortcut opens the usual decorating page")
	tap(menu,Menu.DecorView.ADD)
	tap(menu,Menu.DecorView.ADD_IMAGE)
	check(commands.back() == ["decor_add", "image"], "Adding a personal picture uses the existing file picker")
	viewport.queue_free()
	await process_frame
	print("CINEMA_HALL_MENU checks=%d failures=%d" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

func _check_targets(menu, found: Dictionary) -> void:
	var map = menu.seat_map
	var area: Rect2i = map._area(map.zone)
	for b in menu._buttons:
		if b.target < Map.SEAT or b.target >= Map.SEAT + 40: continue
		var index: int = b.target - Map.SEAT
		var id: String = map._id(area.position.y + index/8, area.position.x + index%8)
		var hit: Dictionary = menu.ray_hit(origin(menu, b.target), -menu.global_basis.z)
		check(b.enabled and hit.get("target") == b.target and not found.has(id) and map.seats.has(id),
			"Unique accessible chair " + id)
		found[id] = true

func _check_fit(menu) -> void:
	for b in menu._buttons:
		if b.target < Map.AREA or b.target > Map.DECOR+2: continue
		var label: Label3D = b.node.get_child(0)
		check(menu.text_width(label.text, int(label.font_size/menu.TEXT_RASTER_SCALE)) <= b.rect.size.x-.015,
			"Caption fits " + I18n.language + " " + label.text)

func _shot(id: String) -> void:
	if DisplayServer.get_name() == "headless": return
	await process_frame
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	check(image.get_pixel(720, 630).get_luminance() > 0.01, "Menu is visible in " + id)
	check(image.save_png(output.path_join(id + ".png")) == OK, "Captured " + id)
