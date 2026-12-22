extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const Capture := preload("res://scripts/menu_composition.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()
func run() -> void:
	var world := Node3D.new(); root.add_child(world)
	var camera := Camera3D.new(); camera.position.y = 1.6; world.add_child(camera)
	var menu := Menu.new(); world.add_child(menu)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB); menu.set_process(false)
	var capture := Capture.new(); world.add_child(capture)
	capture.configure(world, camera, null, [menu], false, true); capture.set_process(false)
	var browser: RefCounted = menu.web_browser
	browser.window_created = capture.register_companion
	browser.open("https://example.com/page"); browser.tick()
	var floating: Node3D = browser.windows[1]
	floating._process(0); capture.update()
	# The same floating bar can stay in place as the background changes.
	for hall in [true, false]:
		browser.cinema_provider = func(): return {"position":[0,3,-12],"width":10.0,"height":5.625} if hall else {}
		floating._process(0); capture.update()
		var chrome: Array = capture.slots.filter(func(slot): return slot.used and not slot.empty)
		var expected := Capture.OVERLAY_HOLE_SHADER if hall else Capture.HOLE_SHADER
		check(not chrome.is_empty() and chrome.all(func(slot): return slot.hole.material_override.shader == expected),
			"Stationary HD browser controls follow the hall's depth policy on entry and exit")
	browser.cinema_provider = Callable()
	for count in [1, 2, 3, 4]:
		if count > 1:
			platform.browser.tab_list = []; platform.browser.windows = []
			for id in range(1, count + 1):
				platform.browser.tab_list.append({"id": id, "window": id, "url": "https://example.com/" + str(id)})
				platform.browser.windows.append({"id": id, "tab_id": id, "url": "https://example.com/" + str(id)})
			browser.next_poll = 0; browser.tick()
			browser.windows[2].page_size = Vector2(2.4, 0.65); browser.windows[2].refresh()
		capture.update()
		check(capture.layer_reservation() == 5 + count, "Chrome providers plus one page layer per window")
		for window in browser.windows.values():
			check(capture.menus.has(window), "Independent window registers for HD capture")
			var address: Node = window._buttons.filter(func(button): return button.target == browser.BASE + 3)[0].node
			check(capture.slots.any(func(slot): return slot.used and slot.nodes.has(address)), "Address bar captured into HD texture")
			var page: Node = window._buttons.filter(func(button): return button.target == browser.WEB)[0].node
			check(not capture.slots.any(func(slot): return slot.nodes.has(page)), "Native page hit tile excluded from chrome texture")
			check(not window._backdrop.visible, "Floating chrome has a transparent page centre")
		if OS.get_cmdline_user_args().has("--render"):
			for frame in 3: await process_frame; await RenderingServer.frame_post_draw; capture.update()
			var folder := ProjectSettings.globalize_path("res://../../build/output/browser-interaction-fixes/capture-%d" % count)
			DirAccess.make_dir_recursive_absolute(folder)
			for slot in capture.slots:
				if not slot.used or slot.empty: continue
				var pixels: Image = slot.raw.get_texture().get_image()
				check(pixels.save_png(folder.path_join("plane-%d.png" % slot.index)) == OK, "Chrome texture saved")
				var clear := 0; var ink := 0
				for y in range(0, pixels.get_height(), 4):
					for x in range(0, pixels.get_width(), 4):
						var color := pixels.get_pixel(x, y)
						if color.a < 0.01: clear += 1
						if color.a > 0.5 and color.r > 0.6 and color.g > 0.7: ink += 1
				for window in browser.windows.values():
					var address: Node = window._buttons.filter(func(button): return button.target == browser.BASE + 3)[0].node
					if not slot.nodes.has(address): continue
					# A tight header capture can end above the page centre altogether.
					var bounds := Rect2(Vector2.ZERO, Vector2(pixels.get_size()))
					check(bounds.has_point(slot.camera.unproject_position(address.global_position)), "HD texture covers the address bar")
					var centre: Vector2 = slot.camera.unproject_position(window.page_layout().pose.origin)
					check(not bounds.has_point(centre) or pixels.get_pixelv(Vector2i(centre)).a < 0.01,
						"HD controls leave the native page centre clear")
				check(clear > 100 and ink > 10, "Rendered texture %d/%d contains transparency=%d and glyphs=%d" % [count, slot.index, clear, ink])
	var portrait: Node3D = browser.windows[1]
	var minimum_chrome_density := INF
	for height in [0.9, 1.8, 2.56, 3.2, 3.6]:
		portrait.page_size = Vector2(1.44, height); portrait.refresh(); capture.update()
		var address: Node = portrait._buttons.filter(func(button): return button.target == browser.BASE + 3)[0].node
		var chrome: Dictionary = capture.slots.filter(func(slot): return slot.used and slot.nodes.has(address))[0]
		var chrome_density: float = float(chrome.raw.size.x) / chrome.layer.quad_size.x
		minimum_chrome_density = minf(minimum_chrome_density, chrome_density)
		check(chrome_density >= 900.0, "Portrait %.2f m keeps title and button capture above 900 px/m: %.1f" % [height, chrome_density])
		check(chrome.layer.quad_size.y < 0.9, "Portrait %.2f m chrome capture covers only its header: %.2f" % [height, chrome.layer.quad_size.y])
	browser.close(); menu.visible = false; capture.update()
	check(capture.slots.all(func(slot): return not slot.used), "Leaving retires chrome captures")
	world.free(); platform.free(); await process_frame
	print("Browser composition: %d checks, %d failures; portrait chrome minimum %.1f px/m" % [checks, failures.size(), minimum_chrome_density])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
