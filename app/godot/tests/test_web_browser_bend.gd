extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_windows.gd")
const Bend := preload("res://scripts/web_browser_bend.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()

func geometry() -> void:
	var size := Vector2(1.44, 0.90)
	for mode in Bend.MODES:
		for degrees in [5.0, 30.0, 60.0, 120.0, 180.0]:
			var radius := Bend.radius(size, degrees, mode)
			check(Bend.bend(Vector2.ZERO, radius, mode).is_zero_approx(), "%s %d: the page keeps its centre" % [mode, degrees])
			var frame := Bend.frame(Vector2.ZERO, radius, mode)
			check(frame.basis.is_equal_approx(Basis.IDENTITY), "%s %d: the centre faces the viewer" % [mode, degrees])
			var corner := Bend.bend(size / 2, radius, mode)
			check(corner.z > 0.0, "%s %d: the page bends towards the viewer" % [mode, degrees])
			# Rays from in front, from inside and from beyond the cylinder or sphere's centre.
			for eye in [Vector3(0.1, -0.05, 0.4), Vector3(-0.3, 0.2, radius * 0.9), Vector3(0.2, 0.1, radius * 2.0 + 1.5)]:
				for uv in [Vector2(0.5, 0.5), Vector2(0.03, 0.04), Vector2(0.97, 0.5), Vector2(0.5, 0.98), Vector2(0.8, 0.15)]:
					var flat := Vector2((uv.x - 0.5) * size.x, (0.5 - uv.y) * size.y)
					var on_page := Bend.bend(flat, radius, mode)
					var found: Variant = Bend.hit(eye, on_page - eye, radius, mode)
					check(found != null and Vector2(found.x, found.y).distance_to(flat) < 0.0005 and absf(found.z - eye.distance_to(on_page)) < 0.0005,
						"%s %d: a ray at %s from %s finds that point" % [mode, degrees, uv, eye])
			# A tile placed with the surface's frame is tangent to it: a small step along either axis stays on the page.
			var at := Vector2(0.4, -0.3)
			var tangent := Bend.frame(at, radius, mode)
			check(tangent.basis.is_equal_approx(tangent.basis.orthonormalized()), "%s %d: the frame is orthonormal" % [mode, degrees])
			for step in [Vector2(0.001, 0), Vector2(0, 0.001)]:
				var moved := Bend.bend(at + step, radius, mode)
				check(absf((tangent.affine_inverse() * moved).z) < 0.00002, "%s %d: the frame is tangent" % [mode, degrees])
			var mesh := Bend.mesh(size, radius, mode, 8)
			var vertices: PackedVector3Array = mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
			check(vertices[0].is_equal_approx(Bend.bend(Vector2(-size.x / 2, size.y / 2), radius, mode))
				and vertices[vertices.size() - 1].is_equal_approx(Bend.bend(Vector2(size.x / 2, -size.y / 2), radius, mode)), "%s %d: the mesh spans the page" % [mode, degrees])
	# Left/right keeps heights, up/down keeps widths; widths and heights are kept along the surface.
	var radius := Bend.radius(size, 60.0, "horizontal")
	check(is_equal_approx(radius, size.x / deg_to_rad(60.0)) and is_equal_approx(Bend.bend(Vector2(0.3, 0.2), radius, "horizontal").y, 0.2), "Left/right arc is the page's width")
	check(is_equal_approx(Bend.radius(size, 60.0, "vertical"), size.y / deg_to_rad(60.0)) and is_equal_approx(Bend.bend(Vector2(0.3, 0.2), 1.0, "vertical").x, 0.3), "Up/down arc is the page's height")
	check(is_equal_approx(Bend.radius(size, 60.0, "spherical"), size.length() / deg_to_rad(60.0)), "A sphere's arc is the page's diagonal")
	check(Bend.hit(Vector3(0, 0, 0.5), Vector3(0, 1, 0), 1.0, "horizontal") == null, "A ray along the cylinder's axis misses")
	check(Bend.hit(Vector3(5, 0, 0.5), Vector3(1, 0, 0), 1.0, "spherical") == null, "A ray leaving the sphere misses")
	check(Bend.normalize_mode("bogus") == "horizontal" and Bend.normalize_degrees(400) == 180.0 and Bend.normalize_degrees(NAN) == 0.0, "Saved values are bounded")

func strips_of(host: Node3D) -> Array:
	return host._decorations.filter(func(node): return node.get_meta("menu_eye_buffer", false) and node.get_parent() == host and not node.has_meta("browser_header"))

func run() -> void:
	geometry()
	var Layer: GDScript = preload("res://scripts/web_browser_layer.gd")
	var Home: GDScript = preload("res://scripts/web_video_home.gd")
	var platform := Fixture.Platform.new()
	platform.browser.merge({"tab_id": 1, "loading": false, "start_page": false}, true)
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	# The browser home: bookmarks, history, then settings, which opens the browser with its settings up.
	var row: Array = menu._buttons.filter(func(button): return int(button.target) in [Home.BASE + 3, Home.BASE + 4, Home.SETTINGS])
	check(row.size() == 3, "The browser home shows bookmarks, history and settings")
	if row.size() == 3:
		row.sort_custom(func(a, b): return int(a.target) < int(b.target))
		check(row[0].rect.position.x < row[1].rect.position.x and row[1].rect.position.x < row[2].rect.position.x, "Settings follows bookmarks and history")
		var resume: Array = menu._buttons.filter(func(button): return int(button.target) == Home.BASE + 2)
		check(resume.size() == 1 and resume[0].rect.end.x < row[0].rect.position.x, "Continue browsing stops short of the icons")
	menu._activate(Home.SETTINGS)
	browser.tick()
	var host: Node3D = browser.windows[1]
	check(browser.opened and host.depth_settings, "The home's settings button opens the browser settings")
	host.depth_settings = false; host.refresh(); host._process(0)
	var eye: Vector3 = host.page_layout().pose * Vector3(0.1, 0.05, 1.6)
	check(strips_of(host).size() == 3, "A flat page has its side and bottom frame strips")
	check(host.page_shape(host.page_layout().size).is_empty(), "A page starts flat")
	var flat_point: Vector3 = host.page_world_point(Vector2(0.9, 0.5))
	browser.curve = 90.0
	Layer._shapes = {"cylinder": false}
	check(host.page_shape(host.page_layout().size).is_empty(), "Without a cylinder layer the page stays flat")
	Layer._shapes = {"cylinder": true}
	host.refresh(); host._process(0)
	var layout: Dictionary = host.page_layout()
	var shape: Dictionary = host.page_shape(layout.size)
	check(shape.get("mode", "") == "horizontal" and is_equal_approx(float(shape.get("radius", 0.0)), Bend.radius(layout.size, 90.0, "horizontal")), "The page bends left/right only")
	for uv in [Vector2(0.5, 0.5), Vector2(0.04, 0.5), Vector2(0.96, 0.08), Vector2(0.3, 0.95)]:
		var world: Vector3 = host.page_world_point(uv)
		var found: Variant = host.page_point(eye, world - eye)
		check(found != null and found.distance_to(uv) < 0.001, "The ray reads the page point it aims at (%s)" % uv)
		var hit: Dictionary = host.ray_hit(eye, world - eye)
		check(int(hit.get("target", -1)) == host.WEB and host.to_global(hit.point).distance_to(world) < 0.002
			and absf(float(hit.distance) - eye.distance_to(world)) < 0.002, "The page is hit on its bent surface (%s)" % uv)
	var beside: Vector3 = host.page_world_point(Vector2(1.02, 0.5))
	check(int(host.ray_hit(eye, beside - eye).get("target", -1)) != host.WEB, "A ray past the bent edge misses the page")
	check(host.page_world_point(Vector2(0.9, 0.5)).distance_to(flat_point) > 0.02, "The edge moved off the flat plane")
	var grips: Array = host._buttons.filter(func(button): return int(button.target) == host.RESIZE_RIGHT)
	check(grips.size() == 1, "The right grip is drawn")
	if grips.size() == 1:
		var grip: Node3D = grips[0].node
		var shown: Rect2 = host.display_rect()
		var local := Bend.frame(Vector2(shown.size.x / 2 + host.RESIZE_OFFSET.x, 0), Bend.radius(shown.size, 90.0, "horizontal"), "horizontal")
		var wanted: Vector3 = Vector3(shown.get_center().x, shown.get_center().y, 0) + local * Vector3(0, 0, 0.025)
		check(grip.position.distance_to(wanted) < 0.0001, "The grip sits on the bent page's edge")
		check(int(host.ray_hit(eye, grip.global_position - eye).get("target", -1)) == host.RESIZE_RIGHT, "The grip takes the ray where it is drawn")
	check(strips_of(host).is_empty(), "A bent page has no flat frame strips")
	host.switch_orientation(); host._process(0)
	var portrait: Dictionary = host.page_layout()
	check(portrait.size.y > portrait.size.x and host.page_shape(portrait.size).mode == "horizontal", "A portrait switch keeps the curve horizontal")
	var uv_sample := Vector2(0.83, 0.68)
	var direction: Vector3 = host.page_world_point(uv_sample) - eye
	check(host.page_point(eye, direction).distance_to(uv_sample) < 0.001, "A curved portrait page keeps its ray mapping")
	host.switch_orientation(); host._process(0)
	host.turn_page(1); host._process(0)
	check(host.page_shape(host.page_layout().size).is_empty(), "A quarter turn cannot bend the page over the toolbar")
	host.turn_page(-1); host._process(0)
	check(host.page_shape(host.page_layout().size).mode == "horizontal", "Turning back restores the user's curve")
	host.selecting = true
	check(host.page_shape(layout.size).is_empty(), "The page is flat while a region is drawn")
	host.selecting = false
	# The settings popup: one arc slider and no mode; it reaches the app's settings.
	var saved: Array = []
	menu.setting_changed.connect(func(key: String, value: Variant) -> void: saved.append([key, value]))
	browser.curve = 0.0
	host.depth_settings = true; host.refresh()
	var keys: Array = host.depth_choices.targets.values().map(func(item): return item.get("key", ""))
	check(keys.has("web_curve") and not keys.has("web_curve_mode"), "Settings hold the arc slider and no curve mode")
	host._depth_preview("web_curve", 45.0)
	check(browser.curve == 45.0 and saved.is_empty(), "Dragging the slider bends the page without saving")
	host._depth_changed("web_curve", 60.0)
	check(browser.curve == 60.0 and saved == [["web_curve", 60.0]], "Releasing saves the arc")
	check(host.DEPTH_HOLD_KEYS.has("web_curve"), "Holding the arc slider clears the popup off the page")
	browser.curve = 0.0
	host.depth_settings = false; host.refresh(); host._process(0)
	var world: Vector3 = host.page_world_point(Vector2(0.7, 0.3))
	check(int(host.ray_hit(eye, world - eye).get("target", -1)) == host.WEB and host.page_point(eye, world - eye).distance_to(Vector2(0.7, 0.3)) < 0.001, "Back at 0 the flat page takes the ray as before")
	Layer._shapes = {}
	menu.free(); platform.free(); await process_frame
	print("web browser bend: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(1 if not failures.is_empty() else 0)
