extends SceneTree
## The modern main menu's corners (modern_ui/corner_zoom.gd): a ray near one shows its line, a press on
## it pulls the whole menu larger and smaller about its middle, and the size is kept. Never the classic
## menu, a menu over a playing film, or one that is locked; and a pull repaints no captured layer.
const Zoom := preload("res://scripts/modern_ui/corner_zoom.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const Capture := preload("res://scripts/menu_composition.gd")
const Display := preload("res://scripts/xr_display.gd")
const EYE := Vector3(0, 1.6, 0)
var checks := 0
var failures: Array[String] = []

class App extends "res://scripts/main.gd":
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	var aims := {}
	var focused := true
	func _input_focused() -> bool: return focused
	func _head_tracked() -> bool: return true
	func _head_pose() -> Variant: return head
	func _ray(hand: String) -> Variant: return aims.get(hand)
	func _controller_allowed(_hand: String) -> bool: return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message); printerr("FAIL: ", message)

func _initialize() -> void: run.call_deferred()
func toward(point: Vector3) -> Array: return [EYE, (point - EYE).normalized()]
func off(point: Vector3, degrees: float) -> Array: return [EYE, (point - EYE).normalized().rotated(Vector3.UP, deg_to_rad(degrees))]

func size_of(menu: Node3D) -> float: return menu.global_basis.get_scale().x
func corner(app: App, index: int) -> Vector3: return app.recent_menu.to_global(Zoom.point(app.recent_menu, index))
func middle(app: App) -> Vector3: return app.recent_menu.to_global(app.recent_menu.panel_centre())
## A ray at the place that is `times` as far out from the middle as the corner is now.
func pulled(app: App, index: int, times: float) -> Array: return toward(middle(app) + (corner(app, index) - middle(app)) * times)

func tick(app: App, delta := 1.0) -> void:
	app._update_interface_move(); app._update_corner_zoom(delta)

func fresh(path: String, layout: String) -> App:
	var app := App.new(); app.settings_path = path
	var saved := ConfigFile.new(); saved.load(path)
	saved.set_value("ui", "layout", layout); saved.save(path)
	root.add_child(app); app.set_process(false)
	if app.input_visuals: app.input_visuals.free(); app.input_visuals = null
	app.photo_menu.dismiss(); app.video_menu.dismiss()
	app.xr_camera.global_transform = Transform3D(Basis.IDENTITY, EYE)
	app._show_recent_menu(); app._place_menu(app.recent_menu, true)
	app.recent_menu.set_process(false)
	return app

func run() -> void:
	var path := "user://corner_zoom_%d.cfg" % Time.get_ticks_usec()
	var app := fresh(path, "modern")
	await process_frame
	var library: Node3D = app.recent_menu
	var zoom: Node3D = app.corner_zoom
	library.refresh()
	check(app.ui_prefs.modern() and app._corner_zoom_menu() == library, "The modern main menu has corners to pull")
	check(is_equal_approx(size_of(library), 1.0), "and stands at its own size (%s)" % size_of(library))
	check(is_equal_approx(library._backdrop.mesh.size.x, 2.12), "on the wide board (%s)" % library._backdrop.mesh.size)

	check(Zoom.SHADER.get_shader_uniform_list().size() == 6, "The line's shader compiles")
	# Shown by a ray near it, for a controller as for a hand.
	for index in 4:
		app.aims = {"right_hand": toward(corner(app, index))}
		app._update_corner_zoom(1.0); app._update_corner_zoom(1.0)
		check(zoom.hover == {"right_hand": index} and is_equal_approx(zoom.lit(index), 1.0), "A ray on corner %d lights it" % index)
		var others := [0, 1, 2, 3].filter(func(i): return i != index)
		check(others.all(func(i): return zoom.lit(i) == 0.0 and zoom.shown(i) < 0.01), "and only it")
		app.aims.right_hand = off(corner(app, index), 5.0 * (1 if index % 2 == 0 else -1))
		app._update_corner_zoom(1.0); app._update_corner_zoom(1.0)
		check(zoom.hover.is_empty() and is_equal_approx(zoom.shown(index), 1.0) and zoom.lit(index) == 0.0, "5 degrees off it is there, unlit")
		check(not app._corner_zoom_press("right_hand"), "and does not take a press")
	app.aims = {"right_hand": toward(corner(app, 1))}; app._update_corner_zoom(1.0)
	app.aims.right_hand = off(corner(app, 1), -2.3); app._update_corner_zoom(1.0)
	check(zoom.hover.has("right_hand"), "2.3 degrees off keeps a corner already taken")
	app.aims.right_hand = off(corner(app, 1), -3.2); app._update_corner_zoom(1.0)
	check(zoom.hover.is_empty(), "3.2 degrees lets go")
	app.aims.right_hand = toward(middle(app)); app._update_corner_zoom(1.0); app._update_corner_zoom(1.0)
	check(not zoom.visible, "A ray on the page shows none")

	# Nothing of the page or the rail is under a corner's reach.
	for section in library.NAV.size():
		if section == library.Section.MEDIA_SERVER: continue
		library.section = section; library.refresh()
		for index in 4:
			for turn in 8:
				var aim: Array = toward(corner(app, index))
				var side: Vector3 = (aim[1] as Vector3).cross(Vector3.UP).normalized().rotated(aim[1], TAU * turn / 8)
				aim[1] = (aim[1] as Vector3).rotated(side, deg_to_rad(Zoom.HOVER_DEGREES))
				if app._on_menu_button(library, aim): check(false, "Page %d has a control under corner %d" % [section, index])
	checks += 1
	library.section = library.Section.RECENT; library.refresh()

	# A controller's own press and release.
	for index in 4:
		var centre := middle(app)
		app.aims = {"right_hand": toward(corner(app, index)), "left_hand": toward(centre)}
		var before := size_of(library)
		app._on_controller_button("trigger_click", "right_hand")
		check(app.interface_move.capture.has("zoom") and zoom.held == index, "The trigger takes corner %d" % index)
		tick(app)
		check(is_equal_approx(size_of(library), before), "Taking it changes nothing")
		app.aims.right_hand = pulled(app, index, 1.2)
		tick(app)
		check(is_equal_approx(size_of(library), before * 1.2), "Pulled a fifth further out, a fifth larger (%s)" % size_of(library))
		check(middle(app).distance_to(centre) < 0.0005, "about its own middle")
		check(corner(app, index).distance_to(app.interface_move.capture.anchor) < 0.0005, "with the ray's mark on the corner")
		check(zoom.figure() == "120%", "and says so (%s)" % zoom.figure())
		var stick := Vector2(0, 1)
		var depth := middle(app).distance_to(EYE)
		app._process_sticks(Vector2.ZERO, stick, 0.1); tick(app)
		check(is_equal_approx(middle(app).distance_to(EYE), depth), "The stick does not push it away meanwhile")
		app._on_controller_button("trigger_click", "left_hand")
		check(app.interface_move.capture.has("zoom"), "The other hand's trigger does not end it")
		app._on_controller_release("trigger_click", "left_hand")
		app.aims.right_hand = pulled(app, index, 1.012 / 1.2); tick(app)
		check(is_equal_approx(size_of(library), 1.0) and zoom.figure() == "100%", "Near its own size it lands on it")
		app._on_controller_release("trigger_click", "right_hand")
		check(app.interface_move.capture.is_empty() and zoom.held < 0, "Letting go ends it")
		app.aims.right_hand = pulled(app, index, 1.4); tick(app)
		check(is_equal_approx(size_of(library), 1.0), "and the ray no longer pulls")
	# The figure keeps step with the hand a dozen times a second: each one paints its layer again.
	app.aims = {"right_hand": toward(corner(app, 1))}
	app._on_controller_button("trigger_click", "right_hand")
	app.aims.right_hand = pulled(app, 1, 1.1)
	tick(app, 0.01)
	check(is_equal_approx(size_of(library), 1.1) and zoom.figure() == "100%", "The menu follows at once, the figure not on every frame")
	tick(app, 0.1)
	check(zoom.figure() == "110%", "but right after (%s)" % zoom.figure())
	library.set_scene_overlay(true); tick(app)
	check(zoom.scene_overlay, "Drawn over scenery as its menu is")
	library.set_scene_overlay(false); tick(app)
	check(not zoom.scene_overlay, "and not when it is not")
	library.global_position += Vector3(0.1, 0, 0); zoom._process(0.0)
	check(zoom.global_transform.is_equal_approx(library.global_transform), "It goes where the menu goes in the same frame")
	library.global_position -= Vector3(0.1, 0, 0)
	app.aims.right_hand = pulled(app, 1, 1.0 / 1.1); tick(app)
	app._on_controller_release("trigger_click", "right_hand"); tick(app)
	check(zoom.figure().is_empty() and is_equal_approx(size_of(library), 1.0), "Let go, the figure is gone")
	# The ends.
	app.aims = {"right_hand": toward(corner(app, 3))}
	app._on_controller_button("trigger_click", "right_hand")
	app.aims.right_hand = pulled(app, 3, 3.0); tick(app)
	check(is_equal_approx(size_of(library), Prefs.ZOOM_LIMITS.y), "It stops at the largest")
	app.aims.right_hand = pulled(app, 3, 0.05); tick(app)
	check(is_equal_approx(size_of(library), Prefs.ZOOM_LIMITS.x), "and at the smallest")
	app.aims.right_hand = [EYE, Vector3.BACK]; tick(app)
	check(is_equal_approx(size_of(library), Prefs.ZOOM_LIMITS.x), "A ray turned away changes nothing")
	app.aims.right_hand = toward(middle(app) + (corner(app, 3) - middle(app)) * (1.15 / Prefs.ZOOM_LIMITS.x)); tick(app)
	check(is_equal_approx(size_of(library), 1.15), "and it comes back under the ray (%s)" % size_of(library))
	app._on_controller_release("trigger_click", "right_hand")
	check(is_equal_approx(app.settings.get_value("ui", Prefs.ZOOM_KEY), 1.15), "The size is saved")

	# Kept by recentring, by a page change and by a grip's move; nearer and further is the grip's.
	app._place_menu(library, true)
	check(is_equal_approx(size_of(library), 1.15) and is_equal_approx(middle(app).distance_to(EYE), app._library_distance()), "Recentred, the same size at the same distance (%s at %s)" % [size_of(library), middle(app).distance_to(EYE)])
	library._activate(library.NAV_BASE + library.Section.SETTINGS); app._place_menu(library)
	check(is_equal_approx(size_of(library), 1.15), "Another page, the same size")
	var key: String = app._menu_key(library)
	app.interface_move.placements[key] = app.InterfaceMove.menu_head(app.head, false).affine_inverse() * library.global_transform.translated(Vector3(0.3, 0, 0))
	app._place_menu(library)
	check(is_equal_approx(size_of(library), 1.15) and middle(app).x > 0.2, "Moved aside, the same size")
	app.aims = {"right_hand": toward(corner(app, 0))}
	app._on_controller_button("trigger_click", "right_hand"); app.aims.right_hand = pulled(app, 0, 0.9 / 1.15); tick(app)
	app._on_controller_release("trigger_click", "right_hand")
	app._place_menu(library)
	check(is_equal_approx(size_of(library), 0.9) and middle(app).x > 0.2, "Pulled there, it opens there again in the new size (%s)" % size_of(library))
	app.interface_move.reset(); app._place_menu(library, true)

	# A bare hand and the eyes: the pinch takes it, its opening lets go.
	app.hand_pointers["right_hand"].source = "hand"
	app.aims = {"right_hand": toward(corner(app, 1))}
	app.hand_pointers["right_hand"].down = true; app.hand_pointers["right_hand"].ray = app.aims.right_hand
	check(app._gaze_lands("right_hand", app.aims.right_hand), "A look at the corner counts as on something")
	app._dispatch_hand_input({"right_hand": {"pressed": true, "down": true, "source": "hand", "tracked": true}})
	check(app.interface_move.capture.has("zoom") and app.interface_move.capture.eye_source == "hand", "A pinch takes the corner")
	app.aims.right_hand = pulled(app, 1, 1.2 / 0.9); tick(app)
	check(is_equal_approx(size_of(library), 1.2), "and pulls it (%s)" % size_of(library))
	app.hand_pointers["right_hand"].down = false; app._update_corner_zoom(1.0)
	check(app.interface_move.capture.is_empty() and is_equal_approx(app.settings.get_value("ui", Prefs.ZOOM_KEY), 1.2), "to the pinch's end")
	app.hand_pointers["right_hand"].source = "none"

	# Taken away in the middle: what it had stays, and nothing is left holding.
	for ending in ["focus", "ray", "cancel", "closed"]:
		app.focused = true; library.visible = true
		app.aims = {"right_hand": toward(corner(app, 2))}
		app._on_controller_button("trigger_click", "right_hand")
		check(app.interface_move.capture.has("zoom"), "Taken before %s" % ending)
		app.aims.right_hand = pulled(app, 2, 1.05); tick(app)
		var had := size_of(library)
		match ending:
			"focus": app.focused = false
			"ray": app.aims.clear()
			"cancel": app.interface_move.cancel()
			"closed": library.visible = false
		tick(app)
		check(app.interface_move.capture.is_empty() and zoom.held < 0 and is_equal_approx(app.settings.get_value("ui", Prefs.ZOOM_KEY), had), "%s ends it at %s" % [ending, had])
		app.focused = true; library.visible = true
		app._on_controller_release("trigger_click", "right_hand")
	check(library.space_locked() == false, "Not locked")
	library.set_meta("space_locked", true); library.set_meta("space_pose", library.global_transform)
	check(app._corner_zoom_menu() == null, "A menu locked in place has none")
	library.remove_meta("space_locked"); library.remove_meta("space_pose")
	check(app._corner_zoom_menu() == library, "and has them back unlocked")

	# The size belongs to the modern menu alone.
	var kept: float = app.ui_prefs.library_zoom
	app.settings.set_value("ui", "layout", "classic"); await app._refresh_ui_layout(true)
	check(is_equal_approx(size_of(library), 1.0) and app._corner_zoom_menu() == null, "The classic menu is its own size, without corners (%s)" % size_of(library))
	app.settings.set_value("ui", "layout", "modern"); await app._refresh_ui_layout(true)
	check(is_equal_approx(size_of(library), kept), "and the modern one comes back as it was")
	app.settings.save(path)
	app.free()
	app = fresh(path, "modern")
	await process_frame
	check(is_equal_approx(app.ui_prefs.library_zoom, kept) and is_equal_approx(size_of(app.recent_menu), kept), "The next start opens it that size")
	app.free()
	for bad in ["big", NAN, 0.0, -3.0, 99.0, null]:
		var value := Prefs.zoom_of(bad)
		check(value >= Prefs.ZOOM_LIMITS.x and value <= Prefs.ZOOM_LIMITS.y, "A bad saved size is put right: %s" % [bad])

	await layers()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	print("Corner zoom: %d checks, %d failures" % [checks, failures.size()])
	quit(mini(failures.size(), 1))

## Pulling changes the layers' quads, not what they hold.
func layers() -> void:
	var view := SubViewport.new(); view.size = Vector2i(400, 300); view.own_world_3d = true; root.add_child(view)
	var world := WorldEnvironment.new(); world.environment = Environment.new(); view.add_child(world)
	var origin := XROrigin3D.new(); view.add_child(origin)
	var camera := Camera3D.new(); origin.add_child(camera); camera.current = true
	var menu: Node3D = preload("res://scripts/ray_menu.gd").new(); origin.add_child(menu)
	menu.position = Vector3(0, 0, -2)
	menu._button(1, "A", Vector2(-0.3, 0.2), Vector2(0.3, 0.1)); menu._button(2, "B", Vector2(0.4, -0.2), Vector2(0.3, 0.1))
	menu.visible = true; menu.set_meta("menu_capture_own_scale", true)
	var display := Display.new(); display.configure(view, world.environment, null, true)
	var capture := Capture.new(); view.add_child(capture)
	capture.configure(origin, camera, display, [menu], false, true); capture.set_process(false)
	for i in 6: await process_frame; capture.update()
	var used: Array = capture.slots.filter(func(slot): return slot.used and not slot.empty)
	check(not used.is_empty(), "The menu is captured")
	if used.is_empty(): view.free(); return
	var slot: Dictionary = used[0]
	var rect: Rect2 = slot.rect; var quad: Vector2 = slot.layer.quad_size; var painted: int = capture.repaints
	var pixels: Vector2i = slot.raw.size
	for size in [1.1, 1.3, 0.7, 0.93]:
		menu.global_transform = Prefs.resized(menu.global_transform, menu.panel_centre(), size / size_of(menu))
		await process_frame; capture.update()
		check(slot.layer.quad_size.is_equal_approx(quad * size) and slot.hole.mesh.size.is_equal_approx(quad * size), "At %s its quad is that much larger" % size)
		check(is_equal_approx(slot.camera.size, quad.y * size), "and the capture camera sees as much of the menu")
		check(slot.layer.global_basis.get_scale().is_equal_approx(Vector3.ONE), "The layer itself is not scaled: the runtime takes no scale")
		check(slot.rect == rect and slot.raw.size == pixels, "The captured part and its pixels are the same")
		check(slot.layer.global_position.distance_to(menu.to_global(slot.relative * Vector3(rect.get_center().x, rect.get_center().y, 0))) < 0.0005, "and it stays on the menu")
	var wide: Dictionary = capture.slots[Capture.WIDE_SLOT]
	check(capture.layer_reservation() == Capture.SLOT_METRES.size() and wide.raw.size == Vector2i(16, 16) and wide.layer.layer_viewport == null, "A menu that asks for no wide layer pays for none")
	check(capture.repaints == painted, "Nothing was painted again (%d, %d)" % [painted, capture.repaints])
	capture.invalidate(); await process_frame; capture.update()
	check(slot.rect == rect and slot.layer.quad_size.is_equal_approx(quad * size_of(menu)), "A repaint at another size finds the same part")
	view.free()
