extends SceneTree
## Pictures of the vertical strip and the wrap-around layout: the pages around the reader, the layouts to choose
## from and the page that adjusts them, in both designs. [-- menus|pages] [language ...]
const Host := preload("res://scripts/modern_ui/photo.gd")
const Wrap := preload("res://scripts/comic_wrap.gd")
const I18n := preload("res://scripts/i18n.gd")
const Info := preload("res://scripts/image_info.gd")
var output := ProjectSettings.globalize_path("res://../../build/second_ui/comic-wrap")
var view := SubViewport.new()
var camera := Camera3D.new()

class Harness extends "res://scripts/main.gd":
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true

func _initialize() -> void: run.call_deferred()

func grab(target: Viewport, file: String) -> void:
	for index in 3: await process_frame; await RenderingServer.frame_post_draw
	target.get_texture().get_image().save_png(output.path_join(file + ".png"))
	print("Saved ", file)

static func state(layout: int, long := false, paged := false) -> Dictionary:
	var usual: Dictionary = Wrap.DEFAULTS[layout] if Wrap.DEFAULTS.has(layout) else {}
	var wrap := {} if usual.is_empty() else {"kind": Wrap.MODES[layout], "span": usual.to - usual.from, "before": -usual.from, "after": usual.to, "turn": 12.0,
		"size": usual.size, "distance": usual.distance, "gap": usual.gap, "fit": usual.fit, "long": long, "speed": usual.get("speed", 1.0), "paged": paged}
	return {"has_image": true, "title": "第 12 话 · 雨后温室.cbz", "source_uri": "comic://x/4", "layout": layout, "index": 4, "count": 36, "can_previous": true, "can_next": true,
		"comic_supported": true, "portrait_available": true, "depth_available": true, "wrap": wrap, "archive_mode": layout != 0}

func menus(languages: Array) -> void:
	view.size = Vector2i(1500, 1000); view.own_world_3d = true; view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view); view.add_child(camera); camera.fov = 46
	var menu := Host.new(); camera.add_child(menu); menu.set_process(false)
	menu.favorite_provider = func(): return {"enabled": true}
	var shown := [state(0)]
	menu.state_provider = func(): return shown[0]
	menu.toggle(); menu.device_status.clock_provider = func(): return {"hour": 20, "minute": 18}
	for language in languages:
		I18n.use(language)
		for design in ["classic", "modern"]:
			menu.ui_prefs.layout = design; menu.scale = Vector3.ONE * menu.ui_prefs.size_factor(false); menu.ui_prefs.apply_theme(ConfigFile.new())
			menu.position = Vector3(0, -0.265, -1.5)
			for one in [["layouts", state(0)], ["ring", state(6, true)], ["strip", state(5)]]:
				shown[0] = one[1]; menu._reset_navigation(); menu.refresh()
				menu._activate(menu.PHOTO_LAYOUT)
				if one[0] != "layouts": menu._wrap_open = true; menu.refresh()
				await grab(view, "%s-%s-%s" % [one[0], design, language])
			menu.position.y = -0.06
			for one in [["adjust-ring", state(6)], ["adjust-strip", state(5)], ["adjust-strip-paged", state(5, false, true)]]:
				shown[0] = one[1]; menu._reset_navigation(); menu._adjustment = "comic_wrap"; menu.refresh()
				await grab(view, "%s-%s-%s" % [one[0], design, language])
			menu._adjustment = ""
	menu.free(); view.queue_free()

func sheet(name: String, size: Vector2i, page: int) -> Dictionary:
	var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	image.fill(Color(0.97, 0.96, 0.93))
	for row in ceili(size.y / 260.0):
		for column in 2:
			var frame := Rect2i(20 + column * (size.x / 2 - 5), 20 + row * 260, size.x / 2 - 35, 225)
			image.fill_rect(frame, Color(0.08, 0.08, 0.1))
			image.fill_rect(frame.grow(-4), Color.from_hsv(fmod(page * 0.13 + row * 0.05 + column * 0.02, 1.0), 0.35, 0.85))
			for line in 5: image.fill_rect(Rect2i(frame.position + Vector2i(24, 30 + line * 16), Vector2i(frame.size.x / 2, 3)), Color(0.1, 0.1, 0.12))
	var path := output.path_join(name); image.save_png(path)
	return {"uri": "file://" + path, "title": name, "kind": "image"}

func pages() -> void:
	var sheets: Array[Dictionary] = []; var strips: Array[Dictionary] = []
	for index in 8: sheets.append(sheet("source-p%d.png" % index, Vector2i(1500 if index == 5 else 760, 1080), index))
	for index in 4: strips.append(sheet("source-s%d.png" % index, Vector2i(800, 4200), index))
	var config := ConfigFile.new(); config.set_value("appearance", "background", "wireframe"); config.set_value("ui", "layout", "modern")
	var app := Harness.new(); app.settings_path = "user://render-comic-wrap.cfg"; config.save(app.settings_path)
	root.size = Vector2i(1500, 1000); root.add_child(app)
	app.set_process(false); app.photo.set_process(false); app.display.preview = false; app.photo_active = true; app.player_menu = app.photo_menu
	app.photo.history_enabled = false; app.photo_magazine_controls.set_process(false)
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 0)); app.xr_camera.current = true; app.xr_camera.fov = 88
	for one in [["ring", sheets, 6], ["strip", strips, 5]]:
		app.photo.open_image(one[1][2].uri, one[1][2].title, one[1]); app.photo.set_layout_mode(one[2])
		await settle(app)
		for turn in ([0, -100] if one[0] == "ring" else [0, 40, -50]):
			app.xr_camera.rotation = Vector3(0, deg_to_rad(turn), 0) if one[0] == "ring" else Vector3(deg_to_rad(turn), 0, 0)
			await grab(root, "pages-%s-%d" % [one[0], turn])
		app.xr_camera.rotation = Vector3.ZERO
		app._show_player_menu(); await settle(app, 4); await grab(root, "pages-%s-bar" % one[0])
		app.photo_menu._activate(app.photo_menu.PHOTO_ADJUST); await settle(app, 10); await grab(root, "pages-%s-adjust" % one[0])
		app.photo_menu.dismiss(); await settle(app, 2)
		app.photo.close_image()
	app.queue_free()

func settle(app: Node3D, count := 600) -> void:
	for index in count:
		app._sync_wrap(); app.photo._process(1.0 / 72.0)
		if index % 4 == 0: await process_frame
		if index > 30 and not app.photo.wrap.pages.busy() and not app.photo.loading: break

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var arguments := Array(OS.get_cmdline_user_args())
	var languages: Array = arguments.filter(func(item): return item not in ["menus", "pages"])
	if "pages" not in arguments or "menus" in arguments: await menus(languages if not languages.is_empty() else ["zh", "de"])
	if "menus" not in arguments or "pages" in arguments: await pages()
	quit()
