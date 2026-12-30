extends SceneTree
## Renders the scene menu with the viewer's 3D scenes beside their panoramas to
## build/output/scene-import/menu for review, and checks that presses turn into the right commands.
const Menu := preload("res://scripts/scenery_menu.gd")
const Library := preload("res://scripts/background_library.gd")
const I18n := preload("res://scripts/i18n.gd")
var commands: Array = []
var sent := 0
var failures: Array[String] = []

class Pictures extends Node:
	## Stands in for the controller: one scene already has its picture.
	func thumbnail(id: String) -> Texture2D:
		if id != "a1": return null
		var image := Image.create(96, 54, false, Image.FORMAT_RGB8)
		for y in 54:
			for x in 96: image.set_pixel(x, y, Color(0.15 + x / 160.0, 0.2, 0.55 - y / 120.0))
		return ImageTexture.create_from_image(image)

func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func save_frame(viewport: SubViewport, camera: Camera3D, menu: Node3D, path: String, below := .06) -> void:
	await create_timer(.15).timeout
	await RenderingServer.frame_post_draw
	var a := camera.unproject_position(menu.to_global(Vector3(-.80, menu._top + .055, 0)))
	var b := camera.unproject_position(menu.to_global(Vector3(.80, menu._bottom - below, 0)))
	var rectangle := Rect2i(Vector2i(a.floor()), Vector2i((b - a).ceil())).intersection(Rect2i(Vector2i.ZERO, viewport.size))
	viewport.get_texture().get_image().get_region(rectangle).save_png(path)

func _run() -> void:
	I18n.use("zh")
	var output := ProjectSettings.globalize_path("res://../../build/output/scene-import/menu")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1500, 1500)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.current = true
	viewport.add_child(camera)
	var library := Library.new()
	library.directory = output.path_join("library-" + str(Time.get_ticks_usec()))
	viewport.add_child(library)
	var scenes := {"rows": [], "active": "", "pending": "", "busy": false, "adding": "", "progress": 0.0, "error": "", "bake": 1.0, "tier": "high", "baked": false, "screen_light": 0.7, "movement": "fixed", "floor_ready": true, "stage": "", "stage_progress": -1.0}
	var menu := Menu.new()
	menu.library = library
	menu.scene_import = Pictures.new()
	viewport.add_child(menu.scene_import)
	var drawn := {}
	menu.state_provider = func(_mode): return {"selected": "dark", "choice": "dark", "status": "", "busy": false, "scene_import": scenes.duplicate(true), "scene_decor": {"load": drawn.duplicate()}}
	menu.command.connect(func(operation, value): commands.append([operation, value]))
	viewport.add_child(menu)
	menu.position = Vector3(0, 0, -2.2)
	menu.open("global")
	await save_frame(viewport, camera, menu, output.path_join("scene-empty.png"))
	_check(not menu._buttons.any(func(b): return b.target == menu.EXIT_SCENE), "No exit without an imported scene")
	menu._activate(menu.ADD)
	_check(menu.modal == "add", "The add card asks what to add")
	await save_frame(viewport, camera, menu, output.path_join("add.png"))
	menu._activate(menu.ADD_SCENE)
	_check(commands.back() == ["scene_add", null] and menu.modal.is_empty(), "A 3D scene asks for a scene file")
	menu._activate(menu.ADD)
	menu._activate(menu.ADD_IMAGE)
	_check(commands.back() == ["add", null], "A panorama asks for images")

	scenes.rows = [
		{"id": "a1", "title": "Crystal Palace Cinema", "added": 1, "thumb": true, "summary": {"high": {"triangles": 423713, "culled": 0, "over_budget": []}}},
		{"id": "b2", "title": "天外星宫", "added": 2, "summary": {"high": {"triangles": 794474, "culled": 15, "over_budget": [], "source": "unity"}}},
		{"id": "c3", "title": "Sponza", "added": 3, "summary": {}},
		{"id": "d4", "title": "Simple Modern Living Room", "added": 4, "summary": {"high": {"triangles": 73502, "culled": 0, "over_budget": []}}},
	]
	scenes.active = "b2"
	scenes.baked = true
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("scene-list.png"))
	menu.session_controls_provider = func(): return {"scene_move":"sit", "cinema_tilt":35, "passthrough_visible":true}
	menu.refresh_session_controls()
	menu._activate_footer(menu.FREE_MOVEMENT)
	for language in I18n.ids():
		I18n.use(language)
		menu.refresh()
		_check(menu._tilt_fields.sliders.has(menu.VIEW_TILT), "Tilt beside imported scene postures: " + language)
		await save_frame(viewport, camera, menu, output.path_join("scene-tilt-%s.png" % language), .36)
	menu._activate_footer(menu.FREE_MOVEMENT)
	menu.session_controls_provider = Callable()
	I18n.use("zh")
	menu.refresh()
	_check(menu._buttons.any(func(b): return b.target == menu.EXIT_SCENE and b.enabled), "An imported scene has an exit in its header")
	menu._activate(menu.EXIT_SCENE)
	_check(commands.back() == ["scene_exit", null], "Exiting is a separate action from returning to the start")
	_check(menu._cards.filter(func(card): return card.get("scene", false)).size() == 3 and menu._chosen() == "b2", "The viewer's 3D scenes sit in their own section, the one in use chosen")
	_check(menu._cards.filter(func(card): return not card.get("builtin", false)).map(func(card): return card.id) == ["d4", "c3", "b2"], "The newest scene comes first")
	var first: int = menu._cards.find_custom(func(card): return card.get("id") == "d4")
	menu._activate(menu.CARD + first)
	_check(commands.back() == ["scene_select", "d4"], "Pressing a 3D scene asks to use it")
	menu._activate(menu.NEXT)
	_check(menu.page == 1, "A fourth entry goes to a second page")
	menu._activate(menu.PREVIOUS)
	menu.mode = "model"
	menu.refresh()
	_check(not menu._cards.any(func(card): return card.get("scene", false)), "3D scenes are not offered where they cannot be used")
	menu.mode = "global"
	menu.refresh()

	menu._activate(menu.ADJUST)
	_check(menu.view == "adjust", "A 3D scene in use can be adjusted")
	_check(menu._buttons.any(func(b): return b.target == menu.EXIT_SCENE and b.enabled), "Scene settings offer the same exit")
	await save_frame(viewport, camera, menu, output.path_join("adjust.png"))
	menu._choice_changed("scene_screen_light", 1.0)
	_check(commands.back() == ["adjust", {"mode": "global", "key": "scene_screen_light", "value": 1.0}], "Its screen light is a setting")
	menu._choice_changed("scene_screen_pin", true)
	_check(commands.back() == ["adjust", {"mode": "global", "key": "scene_screen_pin", "value": true}], "Pinning the screen in the scene is a switch there")
	menu._choice_changed("scene_size_coarse", 7)
	_check(commands.back() == ["adjust", {"mode": "global", "key": "scene_size_coarse", "value": 7}], "So is how large the scene is shown, in coarse stops")
	menu._choice_changed("scene_size_fine", 80.0)
	_check(commands.back() == ["adjust", {"mode": "global", "key": "scene_size_fine", "value": 80.0}], "and finely")
	scenes.size_stop = 8
	scenes.size_fine = 0.8
	scenes.size = 8.0
	menu.refresh()
	var shown: Array = []
	for slider in menu.choices.sliders.values(): shown.append(str(slider.label.text))
	_check(shown.has("×10") and shown.has("80% · ×8.0"), "The coarse stop reads as a factor and the fine share as the size it makes (%s)" % [shown])
	_check(menu._buttons.any(func(button): return button.target == menu.SIZE_RESET and button.enabled), "A resized scene can be put back to its own size")
	menu._activate(menu.SIZE_RESET)
	_check(commands.back() == ["adjust", {"mode": "global", "key": "scene_size", "value": 100.0}], "which sets it to 100%")
	scenes.size = 1.0
	scenes.size_stop = 5
	scenes.size_fine = 1.0
	menu.refresh()
	_check(menu._buttons.any(func(button): return button.target == menu.SIZE_RESET and not button.enabled), "At its own size there is nothing to put back")
	# The longest page in a room with automatic lighting.
	scenes.baked = false
	scenes.own_sky = false
	scenes.daylight = true
	scenes.lighting = "moon"
	scenes.light_percent = 75
	scenes.screen_pinned = true
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("adjust-full.png"))
	_check(menu.choices.sliders.values().all(func(slider): return slider.label.position.y <= 0.0), "A full lighting page keeps size readings inline")
	var keys := menu._scene_adjust_rows().map(func(row): return row[1].key)
	_check(keys.has("scene_lighting") and keys.has("scene_light_percent"), "A room with daylight offers light and brightness")
	var direction: Dictionary = menu._scene_adjust_rows().filter(func(row): return row[1].key == "scene_light_direction")[0][1]
	_check(direction.choices.map(func(option): return option.value) == ["auto","front","back","left","right"], "An automatic bearing and the four sides of the entry")
	menu._choice_changed("scene_light_direction", "right")
	_check(commands.back() == ["adjust", {"mode":"global","key":"scene_light_direction","value":"right"}], "The bearing is picked from the room controls")
	menu._choice_changed("scene_lighting", "warm")
	_check(commands.back() == ["adjust", {"mode": "global", "key": "scene_lighting", "value": "warm"}], "Lighting uses the normal choice command")
	menu._choice_changed("scene_light_percent", 125)
	_check(commands.back() == ["adjust", {"mode": "global", "key": "scene_light_percent", "value": 125}], "The light level is a percentage")
	scenes.lighting = "off"
	menu.refresh()
	_check(not menu._scene_adjust_rows().any(func(row): return row[1].key == "scene_light_percent"), "There is no brightness to adjust when off")
	scenes.lighting = "moon"
	# Whatever rows a scene has, none meets the buttons under them or the edge of the page.
	for combination in [[false, true], [true, true], [false, false], [true, false]]:
		scenes.baked = combination[0]
		scenes.own_sky = combination[1]
		scenes.daylight = not scenes.baked and not scenes.own_sky
		menu.refresh()
		_check(menu._scene_adjust_rows().any(func(row): return row[1].key == "scene_lighting") == scenes.daylight, "Only automatically lit scenes offer lighting")
		var lowest := INF
		for button in menu._buttons:
			if menu.choices.targets.has(button.target): lowest = minf(lowest, button.rect.position.y)
		var buttons_top := -INF
		for button in menu._buttons:
			if button.target in [menu.CURRENT, menu.SET_ENTRY]: buttons_top = maxf(buttons_top, button.rect.end.y)
		var count: int = menu._scene_adjust_rows().size()
		_check(lowest - buttons_top >= 0.03 and buttons_top < lowest, "%d rows stand clear of the buttons (%.3f)" % [count, lowest - buttons_top])
		# A slider's value sits above its rail: it must stay under the row above it.
		var controls: Array = menu._buttons.filter(func(button): return menu.choices.targets.has(button.target))
		for slider in menu.choices.sliders.values():
			var label: Label3D = slider.label
			if not label.visible or label.position.y <= 0.0: continue
			var top: float = (label.global_position.y - menu.global_position.y) + 0.018
			var own_y: float = slider.node.global_position.y - menu.global_position.y
			for button in controls:
				if button.rect.position.y > own_y + 0.01: _check(top <= button.rect.position.y + 0.002, "%d rows: a slider's value stays under the row above (%.3f > %.3f)" % [count, top, button.rect.position.y])
		await save_frame(viewport, camera, menu, output.path_join("adjust-rows-%d-%s.png" % [count, "baked" if combination[0] else "plain"]))
		# Asked for more than plays smoothly, the page says so above its rows and still clears its buttons.
		drawn.merge({"scene": 380000, "items": 960000, "total": 1340000, "smooth": 1000000, "over": 340000}, true)
		menu.refresh()
		lowest = INF
		for button in menu._buttons:
			if menu.choices.targets.has(button.target): lowest = minf(lowest, button.rect.position.y)
		buttons_top = -INF
		for button in menu._buttons:
			if button.target in [menu.CURRENT, menu.SET_ENTRY]: buttons_top = maxf(buttons_top, button.rect.end.y)
		_check(lowest - buttons_top >= 0.03, "%d rows under the warning stand clear of the buttons (%.3f)" % [count, lowest - buttons_top])
		await save_frame(viewport, camera, menu, output.path_join("adjust-over-%d-%s.png" % [count, "baked" if combination[0] else "plain"]))
		drawn.clear()

	menu._activate(menu.CURRENT)
	_check(commands.back() == ["scene_home", "global"], "Return to start goes back to where the scene put the viewer")
	menu.navigate_back()

	# A file was just picked while the viewer was on the second page: its card leads the first.
	menu._activate(menu.NEXT)
	var settled: Array = scenes.rows.duplicate()
	scenes.rows = settled + [{"id": "adding", "title": "heiligenkreuzerhof", "added": 9, "summary": {}, "thumb": false}]
	scenes.pending = "adding"
	scenes.busy = true
	scenes.stage = "Copying file"
	scenes.stage_progress = 0.42
	menu.show_added_scene()
	await save_frame(viewport, camera, menu, output.path_join("scene-copying.png"))
	var custom: Array = menu._cards.filter(func(card): return not card.get("builtin", false))
	_check(menu.page == 0 and custom[0].id == "adding" and menu._stage_text() == I18n.t("Copying file") + " 42%", "A picked file shows at once as the first card, with what is being done to it")
	sent = commands.size()
	menu._activate(menu.CARD + menu._cards.find(custom[0]))
	_check(commands.size() == sent, "Its card does nothing until the copy is in")
	scenes.rows = settled + [{"id": "e5", "title": "heiligenkreuzerhof", "added": 9, "summary": {}, "thumb": false}]
	scenes.pending = "e5"
	scenes.busy = false
	scenes.stage = "Compressing textures"
	scenes.stage_progress = 0.6
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("scene-importing.png"))
	_check(menu._chosen() == "e5" and menu._scene_status().contains(I18n.t("Compressing textures")), "The import stages follow on the same card")
	scenes.rows = settled
	scenes.pending = ""
	scenes.stage = ""
	scenes.stage_progress = -1.0
	scenes.error = "Scene file is larger than 768 MB"
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("scene-error.png"))
	scenes.error = ""

	# Two panoramas join them: every card says which kind it is.
	library.assets["p1"] = {"title": "海边日落", "created": 0, "geometry": 3}
	library.assets["p2"] = {"title": "Studio VR180", "created": 5, "geometry": 1}
	library.bindings["image"] = {"id": "p1"}
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("scene-mixed.png"))
	_check(menu._tips[menu.CARD + menu._cards.find_custom(func(card): return card.get("id") == "p2")].contains(I18n.t("Panorama image"))
		and menu._tips[menu.CARD + menu._cards.find_custom(func(card): return card.get("id") == "d4")].contains(I18n.t("3D scene")), "Each card says whether it is a panorama or a 3D scene")
	menu._activate(menu.MANAGE)
	await save_frame(viewport, camera, menu, output.path_join("manage.png"))
	_check(menu._cards.size() == 6, "Management lists everything the viewer added")
	menu._activate(menu.collection_view.MORE + 2)
	menu._activate(menu.RENAME)
	_check(menu.modal == "rename" and menu.rename_id == "c3", "A 3D scene can be renamed")
	menu.editor.cancel()
	menu.draft = "Atrium"
	menu._save_name()
	_check(commands.back() == ["scene_rename", {"id": "c3", "title": "Atrium"}] and menu.modal.is_empty(), "The new name goes to the scene library")
	menu._activate(menu.collection_view.MORE + 3)
	menu._activate(menu.REMOVE)
	_check(menu.modal == "delete" and menu.selected == ["b2"], "The trash button asks before removing")
	await save_frame(viewport, camera, menu, output.path_join("remove.png"))
	_check(menu.navigate_back() and menu.modal.is_empty() and menu.view == "manage", "Back leaves the confirmation, not the page")
	menu._activate(menu.collection_view.MORE + 3)
	menu._activate(menu.REMOVE)
	menu._activate(menu.CONFIRM)
	_check(commands.back() == ["scene_remove", ["b2"]], "Confirming removes that scene")
	_check(menu.navigate_back() and menu.view == "scene", "Back returns to the scene page")

	I18n.use("en")
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("scene-list-en.png"))
	library.assets.clear()
	library.bindings.clear()
	# A build without scene import still shows the option, announced and inert.
	I18n.use("zh")
	menu.scene_import.queue_free()
	menu.scene_import = null
	menu.state_provider = func(_mode): return {"selected": "dark", "choice": "dark", "status": "", "busy": false}
	menu.open("global")
	menu._activate(menu.ADD)
	await save_frame(viewport, camera, menu, output.path_join("add-no-scenes.png"))
	sent = commands.size()
	menu._activate(menu.ADD_SCENE)
	_check(menu.modal == "add" and commands.size() == sent and menu._buttons.any(func(button): return button.target == menu.ADD_SCENE and not button.enabled), "Without the scene importer its button does nothing")
	menu._activate(menu.ADD_IMAGE)
	_check(commands.back() == ["add", null], "Panoramas are still added from there")
	for failure in failures: push_error(failure)
	print("Scene import menu: %d failures; frames in %s" % [failures.size(), output])
	quit(0 if failures.is_empty() else 1)
