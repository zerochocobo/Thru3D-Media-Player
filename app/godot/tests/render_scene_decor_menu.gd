extends SceneTree
## Renders the decorating page, its add and delete sheets and the model-file question to
## build/output/scene-decor/menu for review, and checks that presses turn into the right commands.
const Menu := preload("res://scripts/scenery_menu.gd")
const Library := preload("res://scripts/background_library.gd")
const DecorView := preload("res://scripts/scene_import/scene_decor_view.gd")
const GAUSSIAN_SCENES := preload("res://scripts/scene_import/scene_import_library.gd").GAUSSIAN_SCENES
const I18n := preload("res://scripts/i18n.gd")
const Palette := preload("res://scripts/ui_theme.gd")
var commands: Array = []
var failures: Array[String] = []
var checks := 0

class Pictures extends Node:
	## Stands in for the decorating controller and the scene importer: card pictures only.
	var picture: Texture2D
	func thumbnail(id: String) -> Texture2D: return picture if id == "p1" else null
	func gallery_preview(_slug: String) -> Texture2D: return null

func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func save_frame(viewport: SubViewport, camera: Camera3D, menu: Node3D, path: String) -> void:
	if DisplayServer.get_name() == "headless": return
	await create_timer(.15).timeout
	await RenderingServer.frame_post_draw
	var a := camera.unproject_position(menu.to_global(Vector3(-.80, menu._top + .055, 0)))
	var b := camera.unproject_position(menu.to_global(Vector3(.80, menu._bottom - .06, 0)))
	var rectangle := Rect2i(Vector2i(a.floor()), Vector2i((b - a).ceil())).intersection(Rect2i(Vector2i.ZERO, viewport.size))
	viewport.get_texture().get_image().get_region(rectangle).save_png(path)

func _has(menu: Node, target: int) -> bool:
	return menu._buttons.any(func(button): return button.target == target)

func _enabled(menu: Node, target: int) -> bool:
	return menu._buttons.any(func(button): return button.target == target and button.enabled)

func _action(menu: Node3D, target: int) -> Dictionary:
	for button in menu._buttons:
		if button.target == target: return button
	return {}

func _model_layout(menu: Node3D, variant: String) -> void:
	var view: Rect2 = _action(menu, DecorView.AS_VIEW).get("rect", Rect2())
	var place: Rect2 = _action(menu, DecorView.AS_PROP).get("rect", Rect2())
	var enter: Rect2 = _action(menu, DecorView.AS_SCENE).get("rect", Rect2())
	_check(view.get_area() > 1.8 * maxf(place.get_area(), enter.get_area()) and view.size.x > maxf(place.size.x, enter.size.x),
		variant + ": the viewer has the largest, full-width card")
	_check(view.position.y >= maxf(place.end.y, enter.end.y) and place.get_center().x < 0.0
		and enter.get_center().x > 0.0 and place.end.x <= enter.position.x,
		variant + ": place and enter sit below the viewer, left and right")
	# The camera is at the origin looking straight ahead. Test the actual ray targets,
	# including the two sides of the large card, not just the captions or rectangles.
	for fraction in [0.15, 0.5, 0.85]:
		var direction := menu.to_global(Vector3(lerpf(view.position.x, view.end.x, fraction), 0, 0)).normalized()
		_check(menu.ray_hit(Vector3.ZERO, direction).get("target") == DecorView.AS_VIEW,
			variant + ": looking across the main card reaches the viewer")
	_check(menu.ray_hit(Vector3.ZERO, Vector3.FORWARD).get("target") == DecorView.AS_VIEW,
		variant + ": a centre press cannot switch scenes")

func _press_model(menu: Node3D, target: int, operation: String) -> void:
	var action := _action(menu, target)
	_check(not action.is_empty(), "The file action is visible: %d" % target)
	if action.is_empty(): return
	var direction := Vector3.FORWARD if target == DecorView.AS_VIEW else (action.node as Node3D).global_position.normalized()
	var file: Dictionary = menu.model_file.duplicate()
	var before := commands.size()
	menu.press_pointer("right_hand", Vector3.ZERO, direction, true)
	menu.release_pointer("right_hand", Vector3.ZERO, direction, true)
	menu.update_pointer("right_hand", Vector3.ZERO, direction, false)
	if operation.is_empty():
		_check(commands.size() == before and menu.modal == "model_file", "Disabled action does nothing: %d" % target)
	else:
		_check(commands.size() == before + 1 and commands.back() == [operation, file] and menu.modal.is_empty(),
			operation + " receives the original URI, title and size exactly once")

func _viewer_hover(viewport: SubViewport, camera: Camera3D, menu: Node3D, path: String) -> void:
	var view := _action(menu, DecorView.AS_VIEW)
	if view.is_empty(): return
	var surface: ShaderMaterial = view.node.material_override
	var idle: Color = surface.get_shader_parameter("surface_color")
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, true)
	_check(menu._hover.get("right_hand") == DecorView.AS_VIEW and surface.get_shader_parameter("surface_color") != idle,
		"Hovering the viewer visibly highlights its card")
	await save_frame(viewport, camera, menu, path)
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.FORWARD, false)
	_check(surface.get_shader_parameter("surface_color") == idle, "Leaving the viewer card restores its normal colour")

func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/scene-decor/menu")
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
	var pictures := Pictures.new()
	var drawn := Image.create(96, 144, false, Image.FORMAT_RGB8)
	drawn.fill(Color(0.85, 0.5, 0.2))
	pictures.picture = ImageTexture.create_from_image(drawn)
	viewport.add_child(pictures)
	var scenes := {"rows": [], "active": "", "pending": "", "busy": false, "error": "", "tier": "high", "baked": false, "screen_light": 0.7,
		"movement": "fixed", "floor_ready": true, "stage": "", "stage_progress": -1.0, "own_sky": false, "backdrop": "", "play_dim": 1.0, "gallery": {"rows": [], "anchor": ""}}
	var decor := {"rows": [], "place": "dark", "available": true, "decorating": false, "out": 0, "models": 0, "images": 0, "model_limit": 8, "image_limit": 12,
		"triangle_limit": 200000, "waiting": 0, "unread": 0, "busy": false, "adding": "", "progress": 0.0, "error": "", "selected": "", "selected_id": "", "shots": 0, "entering": false, "scenes": true, "viewer": true}
	var menu := Menu.new()
	menu.library = library
	menu.scene_import = pictures
	menu.scene_decor = pictures
	menu.state_provider = func(mode):
		var chosen := "wireframe" if mode == "model" else "dark"
		var state := {"selected": chosen, "choice": chosen, "status": "", "busy": false, "scene_import": scenes.duplicate(true)}
		if mode == "global": state["scene_decor"] = decor.duplicate(true)
		return state
	menu.command.connect(func(operation, value): commands.append([operation, value]))
	viewport.add_child(menu)
	menu.position = Vector3(0, 0, -2.2)
	for language in ["zh", "en", "ja"]:
		I18n.use(language)
		menu.open("global")
		await save_frame(viewport, camera, menu, output.path_join("scene-page-%s.png" % language))
	# The model viewer's scene page: its line-drawn space and the panoramas, no 3D scenes, no tabs, no decorating.
	for language in ["zh", "en", "ja"]:
		I18n.use(language)
		menu.open("model")
		await save_frame(viewport, camera, menu, output.path_join("scene-model-%s.png" % language))
	_check(menu._cards.any(func(card): return str(card.id) == "wireframe") and not menu._cards.any(func(card): return str(card.id) in ["cinema", "magic_cottage"]), "The viewer's scene page has its space and no 3D scenes")
	_check(not _has(menu, menu.DECOR) and not menu.text_snapshot().contains(I18n.t("Global")), "No decorating and no tabs there")
	menu.open("global")
	_check(not menu._cards.any(func(card): return str(card.id) == "wireframe"), "The line-drawn space is not offered elsewhere")
	I18n.use("zh")
	menu.open("global")
	_check(_has(menu, menu.DECOR), "The scene page leads to decorating")
	menu._activate(menu.DECOR)
	_check(menu.view == "decor" and _has(menu, DecorView.ADD) and not _enabled(menu, DecorView.TAKE) and not _enabled(menu, DecorView.TAKE_ALL), "An empty page offers only adding")
	await save_frame(viewport, camera, menu, output.path_join("decor-empty.png"))
	menu._activate(DecorView.ADD)
	_check(menu.modal == "decor_add", "Adding asks which kind of thing")
	await save_frame(viewport, camera, menu, output.path_join("decor-add.png"))
	for language in ["en", "ja"]:
		I18n.use(language)
		menu.refresh()
		await save_frame(viewport, camera, menu, output.path_join("decor-add-%s.png" % language))
	I18n.use("zh")
	menu._activate(DecorView.ADD_IMAGE)
	_check(commands.back() == ["decor_add", "image"] and menu.modal.is_empty(), "A picture opens the picture picker")
	menu._activate(DecorView.ADD)
	menu._activate(DecorView.ADD_MODEL)
	_check(commands.back() == ["decor_add", "model"], "A model opens the model picker")

	decor.rows = [{"id": "m1", "title": "青铜雕像", "kind": "model", "thumb": false, "placed": 2}, {"id": "p1", "title": "海报", "kind": "image", "thumb": true, "placed": 0},
		{"id": "m2", "title": "A model with a very long file name indeed", "kind": "model", "thumb": false, "placed": 0},
		{"id": "g1", "title": "小兔", "kind": "gaussian", "splats": 125000, "thumb": false, "placed": 1}]
	for index in 6: decor.rows.append({"id": "x%d" % index, "title": "物品 %d" % index, "kind": "image", "thumb": false, "placed": 0})
	decor["load"] = {"scene": 0, "items": 0, "total": 0, "splats": 125000, "smooth": 1000000, "over": 0}
	decor.out = 2
	decor.selected = "青铜雕像"
	decor.decorating = true
	menu.refresh()
	_check(menu._cards.size() == DecorView.PER_PAGE and _enabled(menu, DecorView.TAKE) and _enabled(menu, DecorView.TAKE_ALL), "Seven things a page beside the add card; putting away is offered once something is out")
	for language in ["zh", "en", "ja"]:
		I18n.use(language)
		menu.refresh()
		await save_frame(viewport, camera, menu, output.path_join("decor-%s.png" % language))
	_check(_has(menu, DecorView.VIEWS + 0) and not _has(menu, DecorView.VIEWS + 1), "A model's card opens it in the viewer; a picture's does not")
	_check(_has(menu, DecorView.VIEWS + 3) and _has(menu, DecorView.ENTERS + 3) == GAUSSIAN_SCENES, "The Gaussian card offers supported actions")
	if not GAUSSIAN_SCENES:
		var before := commands.size()
		menu._activate(DecorView.ENTERS + 3)
		_check(commands.size() == before, "A stale scene action on a Gaussian card has no effect")
	menu._activate(menu.CARD + 3)
	_check(commands.back() == ["decor_put", "g1"], "Pressing a Gaussian places a copy")
	menu._activate(DecorView.VIEWS + 0)
	_check(commands.back() == ["decor_view", "m1"], "and asks for that model")
	# How heavy each model is, what the place adds up to, and by how much it passes what plays smoothly.
	decor.rows[0]["triangles"] = 960000
	decor.rows[2]["triangles"] = 136000
	decor["load"] = {"scene": 380000, "items": 960000, "total": 1340000, "smooth": 1000000, "over": 340000}
	var plain_height: float = menu._top
	for language in ["zh", "en", "ja"]:
		I18n.use(language)
		menu.refresh()
		await save_frame(viewport, camera, menu, output.path_join("decor-over-%s.png" % language))
	_check(menu._top > plain_height and _enabled(menu, DecorView.TAKE), "Past what plays smoothly the page grows a line to say so, and nothing is locked")
	decor.load = {"scene": 0, "items": 136000, "total": 136000, "smooth": 1000000, "over": 0}
	I18n.use("zh")
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("decor-within.png"))
	_check(is_equal_approx(menu._top, plain_height), "Within it the page is as it was")
	I18n.use("zh")
	menu.refresh()
	menu._activate(menu.CARD + 1)
	_check(commands.back() == ["decor_put", "p1"], "Pressing a card puts that thing out")
	_check(_has(menu, DecorView.ENTERS) and not _has(menu, DecorView.ENTERS + 1), "Only a model can be opened as a scene")
	menu._activate(DecorView.ENTERS)
	_check(commands.back() == ["decor_enter", "m1"], "and that is asked for by its own button")
	menu._activate(DecorView.TAKE)
	_check(commands.back() == ["decor_take_back", "selected"], "The thing held last can be put away")
	menu._activate(DecorView.TAKE_ALL)
	_check(commands.back() == ["decor_take_back", "all"], "So can everything in the place")
	menu._activate(DecorView.REMOVES + 1)
	_check(menu.modal == "decor_delete" and menu.selected == ["p1"], "Removing a thing asks first")
	await save_frame(viewport, camera, menu, output.path_join("decor-delete.png"))
	var sent := commands.size()
	menu.navigate_back()
	_check(menu.modal.is_empty() and commands.size() == sent and menu.view == "decor", "Backing out removes nothing")
	menu._activate(DecorView.REMOVES + 1)
	menu._activate(menu.CONFIRM)
	_check(commands.back() == ["decor_remove", ["p1"]] and menu.modal.is_empty(), "Confirming removes it")
	menu._activate(menu.NEXT)
	_check(menu.page == 1 and menu._cards.size() == 3, "The rest are on the next page")
	menu.choices.changed.emit("decor_mode", false)
	_check(commands.back()[0] == "adjust" and commands.back()[1].key == "decor_mode" and commands.back()[1].value == false, "The switch turns decorating off")

	# Somewhere that cannot be decorated.
	decor.available = false
	decor.decorating = false
	decor["why"] = "Built-in 3D scenes cannot be decorated, to keep video playback smooth"
	decor.error = decor.why
	menu.page = 0
	menu.refresh()
	_check(not _enabled(menu, menu.CARD) and _enabled(menu, DecorView.REMOVES), "In a built-in scene nothing can be put out, but the library can still be tidied")
	await save_frame(viewport, camera, menu, output.path_join("decor-unavailable.png"))
	decor.error = ""
	decor.busy = true
	decor.adding = "dragon.glb"
	decor.progress = 0.42
	menu.refresh()
	_check(DecorView.status(menu).contains("dragon") and DecorView.status(menu).contains("42%") and not _enabled(menu, DecorView.ADD), "A file being copied in shows its progress, and adding waits for it")
	decor.busy = false
	decor.available = true

	# Something that could not be placed is put in front of the viewer, whatever the menu was showing.
	menu.show_decor()
	decor["notice"] = {"title": "gloria", "text": "This model has %s triangles. This headset can place models of up to %s.", "args": [1960000, 1000000], "removed": true}
	menu.refresh()
	_check(menu.modal == "decor_notice" and menu.view == "decor", "A model turned away is said in a sheet of its own")
	for language in ["zh", "en"]:
		I18n.use(language)
		menu.refresh()
		await save_frame(viewport, camera, menu, output.path_join("notice-%s.png" % language))
	decor.notice = {"title": "girl_with_cat", "text": "The models out here add up to %s triangles; with this one they would pass the limit of %s. Put some away first.", "args": [960000, 1000000], "removed": false}
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("notice-room-en.png"))
	I18n.use("zh")
	menu.refresh()
	await save_frame(viewport, camera, menu, output.path_join("notice-room-zh.png"))
	menu.command.connect(func(operation, _value):
		if operation == "decor_notice_seen": decor.notice = {})
	menu._activate(menu.BACK)
	_check(commands.back() == ["decor_notice_seen", ""] and menu.modal.is_empty() and menu.view == "decor", "Reading it sends it away and leaves the page")
	decor.notice = {}
	menu.refresh()

	# A model file pressed in the file browser.
	var castle := {"uri": "file:///models/castle.glb", "title": "castle.glb", "bytes": 1200}
	menu.ask_model(castle)
	_check(menu.modal == "model_file" and _enabled(menu, DecorView.AS_SCENE) and _enabled(menu, DecorView.AS_PROP) and _enabled(menu, DecorView.AS_VIEW), "A model file can be viewed, be the scene or be a thing in it")
	for language in I18n.ids():
		I18n.use(language)
		menu.refresh()
		_model_layout(menu, language)
		await save_frame(viewport, camera, menu, output.path_join("model-file-%s.png" % language))
	I18n.use("zh")
	menu.refresh()
	await _viewer_hover(viewport, camera, menu, output.path_join("model-file-hover.png"))
	_press_model(menu, DecorView.AS_VIEW, "model_view")
	Palette.use("pearl")
	menu.ask_model(castle)
	_model_layout(menu, "Pearl")
	await save_frame(viewport, camera, menu, output.path_join("model-file-pearl.png"))
	_press_model(menu, DecorView.AS_PROP, "model_as_prop")
	Palette.use(Palette.DEFAULT)

	var long_name := "杭州西湖 · " + "断桥残雪 全景采集 2026-12-15 Reconstructed model ".repeat(4) + ".FBX"
	menu.ask_model({"uri": "smb://server/models/" + long_name.uri_encode(), "title": long_name, "bytes": 34015782})
	var shown := menu.text_snapshot()
	_check(shown.contains("杭州西湖") and not shown.contains(long_name), "A long filename is shortened for display")
	await save_frame(viewport, camera, menu, output.path_join("model-file-long.png"))
	_press_model(menu, DecorView.AS_SCENE, "model_as_scene")
	# Built-in examples have localized display titles, not filenames.
	menu.ask_model({"uri": "file:///models/snow%20bear.SPZ?version=2#original", "title": "白熊百货", "bytes": 512})
	_check(_enabled(menu, DecorView.AS_VIEW) and _enabled(menu, DecorView.AS_PROP), "A title without an extension uses the file URI")
	_press_model(menu, DecorView.AS_VIEW, "model_view")
	menu.ask_model({"uri": "file:///models/scan.splat", "title": "scan.splat", "bytes": 1280})
	_check(_enabled(menu, DecorView.AS_SCENE) == GAUSSIAN_SCENES and _enabled(menu, DecorView.AS_PROP) and _enabled(menu, DecorView.AS_VIEW), "Gaussian files support viewing and placement")
	for language in I18n.ids():
		I18n.use(language)
		menu.refresh()
		_model_layout(menu, "Gaussian " + language)
		var labels: String = menu.text_snapshot()
		for text: String in ["Rotate, zoom and measure without changing scenes", "Move and resize it as a decoration", "Replaces your current surroundings" if GAUSSIAN_SCENES else "In development"]:
			_check(labels.contains(I18n.t(text)), "Show the complete Gaussian file hint in " + language + " / " + text)
		await save_frame(viewport, camera, menu, output.path_join("gaussian-file-%s.png" % language))
	I18n.use("zh")
	menu.refresh()
	if not GAUSSIAN_SCENES: _press_model(menu, DecorView.AS_SCENE, "")
	_press_model(menu, DecorView.AS_PROP, "model_as_prop")
	if GAUSSIAN_SCENES:
		for extension: String in ["ply", "splat", "sog", "spz"]:
			var title := "scan." + extension.to_upper()
			menu.ask_model({"uri": "file:///models/" + title, "title": title, "bytes": 1280})
			_check(_enabled(menu, DecorView.AS_SCENE), title + " can be entered directly")
			_press_model(menu, DecorView.AS_SCENE, "model_as_scene")
	menu.ask_model({"uri": "file:///models/world.unity3d", "title": "world.unity3d", "bytes": 1200})
	_check(_enabled(menu, DecorView.AS_SCENE) and not _has(menu, DecorView.AS_PROP) and not _has(menu, DecorView.AS_VIEW), "A Unity bundle only shows the scene action")
	await save_frame(viewport, camera, menu, output.path_join("model-file-unity.png"))
	_press_model(menu, DecorView.AS_SCENE, "model_as_scene")
	scenes.pending = "loading"
	menu.ask_model(castle)
	_check(not _enabled(menu, DecorView.AS_SCENE) and _enabled(menu, DecorView.AS_VIEW), "Loading another scene does not prevent viewing")
	_press_model(menu, DecorView.AS_SCENE, "")
	await save_frame(viewport, camera, menu, output.path_join("model-file-busy.png"))
	scenes.pending = ""
	decor.available = false
	menu.ask_model(castle)
	_check(not _enabled(menu, DecorView.AS_PROP) and _enabled(menu, DecorView.AS_VIEW) and _enabled(menu, DecorView.AS_SCENE), "Where nothing can be put, a model can still be viewed or be the scene")
	_press_model(menu, DecorView.AS_PROP, "")
	await save_frame(viewport, camera, menu, output.path_join("model-file-builtin.png"))
	menu.visible = true
	sent = commands.size()
	menu.navigate_back()
	_check(not menu.visible and sent == commands.size(), "Backing out of the question closes it without opening anything")
	# Any menu opened while decorating has a way out of it at the end of its footer row.
	var asked: Array = []
	menu.session_control_requested.connect(func(operation): asked.append(operation))
	menu.open("global")
	menu.refresh_session_controls(true)
	_check(not _has(menu, menu.DECOR_EXIT), "Outside decorating the footer has no way out of it")
	menu.session_controls_provider = func(): return {"decorating": true}
	menu.refresh_session_controls(true)
	_check(_enabled(menu, menu.DECOR_EXIT), "While decorating it has")
	if DisplayServer.get_name() != "headless":
		await create_timer(.15).timeout
		await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join("footer-decorating.png"))
	menu._activate_footer(menu.DECOR_EXIT)
	_check(asked == ["decor_exit"], "and pressing it asks to stop")
	for failure in failures: push_error(failure)
	for failure in failures: print("FAILED: ", failure)
	print("Scene decor menu: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
