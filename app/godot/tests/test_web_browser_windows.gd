extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
class Platform extends Fixture.Platform:
	var commands: Array = []
	func web_browser_command(value: String) -> void: commands.append(JSON.parse_string(value))
	func web_browser_window_pointer(id: int, action: String, x: float, y: float, scroll: float) -> void: pointers.append([action, x, y, scroll, id])
var failures: Array[String] = []
var checks := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("run")
func run() -> void:
	var platform := Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	browser.open("https://example.com/a"); browser.tick()
	var primary: Node3D = browser.windows[1]
	for low in [false, true]:
		browser.configure_quality(low)
		check(browser.clarity == ("low" if low else "high") and not browser.clarity_pending(), "Low-end GPUs default to low browser clarity")
		var surface := preload("res://scripts/web_browser_surface.gd").new()
		surface.configure(primary, platform, 1)
		check(surface.pixels == (Vector2i(1440, 900) if low else surface.PIXELS), "Window starts with the runtime-selected raster quality")
		surface.free()
	# Gecko app units per device pixel: 60 / density, exact at every clarity.
	var app_units := {"low": 60, "medium": 45, "high": 36}
	for clarity in app_units:
		browser.configure_quality(true, clarity)
		var surface := preload("res://scripts/web_browser_surface.gd").new()
		surface.configure(primary, platform, 1)
		check(browser.pixel_units == browser.CLARITY_UNITS[clarity] and browser.low_end, "A saved clarity overrides the GPU default only for the raster")
		check(surface.pixels * app_units[clarity] == Vector2i(1440, 900) * 60, "Every clarity starts with the same 1440x900 CSS layout")
		surface.free()
	check(browser.vendor_clarity(true, false) == "high" and browser.vendor_clarity(false, true) == "medium" and browser.vendor_clarity(false, false) == "", "QIYU A091 defaults to high, the VR700 runtime to medium, others to the GPU default")
	browser.configure_quality(true, browser.vendor_clarity(false, true))
	check(browser.clarity == "medium" and browser.low_end, "A VR700 low-end GPU still starts browser pages at medium")
	browser.configure_quality(false, "bogus")
	check(browser.clarity == "high", "An unknown saved clarity falls back to the GPU default")
	# Gecko keeps its first density; a new choice waits for the next start.
	browser.clarity = "low"
	check(browser.clarity_pending(), "A changed clarity is pending until restart")
	var saved_settings: Array = []
	var record_setting := func(key: String, value: Variant) -> void: saved_settings.append([key, value])
	menu.setting_changed.connect(record_setting)
	primary.depth_settings = true; primary._depth_changed("web_clarity", "medium")
	check(saved_settings == [["web_clarity", "medium"]], "The browser settings choice is saved as an app setting")
	menu.setting_changed.disconnect(record_setting); primary.depth_settings = false
	browser.configure_quality(false)
	check(primary.get_parent() == root, "Window is outside the library transform tree")
	var pose: Transform3D = primary.global_transform
	menu.position += Vector3(3, 1, 2)
	check(primary.global_transform == pose, "Moving library does not move browser")
	check(not menu._backdrop.visible and not menu._side.visible, "Browser replaces library chrome")
	menu.session_controls_provider = func(): return {"cinema_visible": true, "passthrough_visible": true}
	menu.refresh_session_controls(true); menu.refresh_music_quick_controls()
	check(menu._buttons.is_empty() and not menu.device_status.visible, "Periodic library refresh cannot recreate controls behind browser")
	var old_point: Vector3 = primary.page_layout().pose.origin
	primary.adjust_distance(0.5)
	check(primary.page_layout().pose.origin.distance_to(old_point) > 0.49, "Distance changes independent window pose")
	primary.adjust_size(100)
	check(is_equal_approx(primary.global_basis.get_scale().x, primary.maximum_scale()), "Size stops at the floating window envelope")
	var largest_window: Vector2 = primary.page_size * primary.global_basis.get_scale().x
	check(is_equal_approx(largest_window.x, 6.75) or is_equal_approx(largest_window.y, 6.75), "The floating window maximum is 6.75 m")
	primary.adjust_size(-100)
	verify_size_slider(primary)
	primary.adjust_size(-100)
	check(is_equal_approx(primary.global_basis.get_scale().x, primary.minimum_scale()), "Size has a usable lower bound")
	verify_grip_zoom(primary)
	primary.recenter(); primary._process(0)
	verify_orientation_switch(primary)
	for corner in [primary.RESIZE_RIGHT, primary.RESIZE_BOTTOM, primary.RESIZE]:
		var button: Dictionary = primary._buttons.filter(func(item): return item.target == corner)[0]
		var old_pose: Transform3D = primary.global_transform
		var old_size: Vector2 = primary.page_size
		check(not button.rect.intersects(primary.page_rect()), "Resize target is wholly outside webpage")
		var local := Vector3(button.rect.get_center().x, button.rect.get_center().y, 0)
		var ray_start: Vector3 = old_pose * (local + Vector3(0, 0, 0.3))
		check(primary.press_pointer("left", ray_start, -old_pose.basis.z, true), "Lower corner starts resize " + str(corner))
		var enlarged: Vector3 = local + Vector3(0.4, -0.3, 0)
		primary.update_pointer("left", old_pose * (enlarged + Vector3(0, 0, 0.3)), -old_pose.basis.z, true)
		var expected := old_size + Vector2(0.0 if corner == primary.RESIZE_BOTTOM else 0.4, 0.0 if corner == primary.RESIZE_RIGHT else 0.3)
		if corner == primary.RESIZE_BOTTOM: expected.y = minf(expected.y, expected.x / primary.Surface.MIN_RATIO)
		check(primary.page_size.is_equal_approx(expected), "Right/bottom/corner independently resize width/height through ray input")
		var anchor := Vector3(primary.RECT.position.x, primary.RECT.end.y, 0)
		check(primary.to_global(anchor).distance_to(old_pose * anchor) < 0.0001, "Resize keeps the top-left page anchor fixed")
		check(primary.global_transform.is_equal_approx(old_pose), "Ordinary shape changes preserve toolbar scale")
		var resized: Dictionary = primary.page_layout()
		var bottom_right: Vector3 = resized.pose * Vector3(resized.size.x * 0.49, -resized.size.y * 0.49, 0.3)
		check(primary.local_hit(bottom_right, -resized.pose.basis.z).get("target") == browser.WEB, "Website fullscreen corner remains clickable after resize")
		check(primary.page_point(bottom_right, -resized.pose.basis.z).distance_to(Vector2(0.99, 0.99)) < 0.001, "Resized ray coordinates match webpage pixels")
		primary.release_pointer("left", ray_start, -old_pose.basis.z, true)
		check(primary.drag.is_empty(), "Release ends corner capture")
		primary.page_size = primary.RECT.size; primary.recenter(); primary.refresh(); primary._process(0)
	verify_resize_limits(primary)
	verify_resize_continuity(primary)
	verify_edge_reshape(primary)
	verify_portrait_reshape(primary)
	check(not primary._buttons.any(func(button): return button.target >= browser.BASE + 9 and button.target <= browser.BASE + 13), "No redundant bottom controls return")
	for target in [browser.BASE + 2, browser.BASE + 4]:
		check(primary._buttons.any(func(button): return button.target == target), "Refresh, bookmark and cinema are exposed without a menu")
	check(not primary._buttons.any(func(button): return button.target == browser.BASE + 8), "Cinema action is absent outside cinema")
	browser.action(browser.BASE + 8)
	check(primary.mode == "floating", "Hidden cinema action cannot switch presentation")
	for dimensions in [Vector2(2.88, 0.45), Vector2(1.44, 1.8), Vector2(2.0, 0.7)]:
		dimensions = primary.clamp_page_size(dimensions)
		for low in [false, true]:
			var pixels := preload("res://scripts/web_browser_surface.gd").pixels_for(dimensions, low)
			check(absf(float(pixels.x) / pixels.y - dimensions.x / dimensions.y) < 0.01, "Wide/tall viewport preserves its aspect ratio")
			check(pixels.x * pixels.y <= (1920 * 1200 if low else 2560 * 1600) + 4096, "Viewport stays within the device pixel budget")
	var close: Dictionary = primary._buttons.filter(func(button): return button.target == browser.BASE + 5)[0]
	var address: Dictionary = primary._buttons.filter(func(button): return button.target == browser.BASE + 3)[0]
	check(close.rect.position.y > address.rect.end.y and address.rect.size.x >= 0.54, "Window close stays above the address row with room for paste and history")
	verify_title_drag(primary, primary)
	var layout: Dictionary = primary.page_layout()
	var start: Vector3 = layout.pose * Vector3(-layout.size.x * 0.49, layout.size.y * 0.49, 0.2)
	var uv: Vector2 = primary.page_point(start, -layout.pose.basis.z)
	check(not primary.grab_hit(start, -layout.pose.basis.z).is_empty(), "Grip can grab the webpage body")
	var move := preload("res://scripts/interface_move.gd").new()
	var controller_pose := Transform3D(Basis.IDENTITY, primary.head().origin)
	move.begin("left", "grip", controller_pose, [{"node": primary, "kind": "detail", "key": "browser", "pose": primary.global_transform, "upright_facing": true, "face_center": primary.CENTRE}], start, primary.head())
	controller_pose.basis = Basis(Vector3.UP, 0.2) * Basis(Vector3.RIGHT, 0.15)
	move.update(controller_pose, primary.head(), null)
	var facing: Vector3 = primary.head().origin - primary.to_global(primary.CENTRE)
	check(primary.global_basis.z.normalized().dot(facing.normalized()) > 0.9999 and absf(primary.global_basis.x.y) < 0.001, "Off-centre grip faces whole window towards viewer without roll")
	move.cancel(); primary.recenter(); primary._process(0)
	check(uv.distance_to(Vector2(0.01, 0.01)) < 0.001, "Transformed corner maps to correct page pixel")
	var pose_before_cinema: Transform3D = primary.global_transform
	browser.cinema_provider = func(): return {"position": [0, 3, -12], "width": 10.0, "height": 5.625, "yaw": 0.0}
	browser.refresh_windows()
	check(primary._buttons.any(func(button): return button.target == browser.BASE + 8), "Cinema action appears in the cinema scene")
	browser.action(browser.BASE + 8)
	check(primary.on_screen(), "Cinema mode uses existing screen anchor")
	check(primary._backdrop.material_override.render_priority > 25 and primary._buttons.filter(func(button): return button.target != browser.WEB).all(func(button): return button.node.material_override.render_priority > 25), "Near cinema controls render after the distant page alpha hole")
	layout = primary.page_layout()
	check(is_equal_approx(layout.size.x / layout.size.y, 1.6), "Cinema fit preserves webpage aspect")
	check(layout.size.x <= 10 and layout.size.y <= 5.625, "Page stays inside cinema screen")
	check(layout.pose.origin.z < -11, "Page is on distant screen")
	var tools: Vector3 = primary.to_global(Vector3(0.13, 0.505, 0))
	var eye: Vector3 = primary.head().origin
	check(tools.distance_to(eye) < 2.0 and tools.y < eye.y and absf(tools.x - eye.x) < 0.001,
		"Cinema tools float near and below the viewer like the cinema playback bar, not on the far screen")
	check(primary._buttons.filter(func(button): return button.target != browser.WEB).all(func(button): return button.node.material_override.render_priority < 30) and primary._backdrop.material_override.render_priority < 30,
		"Cinema controls stay below the popup priority so they keep their sharp bar capture")
	var moved_bar: Transform3D = primary.global_transform.translated(Vector3(0.3, 0.2, 0))
	primary.global_transform = moved_bar; primary._process(0)
	check(primary.global_transform.is_equal_approx(moved_bar), "A dragged cinema bar stays where it was put")
	var far: Dictionary = primary.page_layout()
	check(primary._local_grab_hit(far.pose.origin + far.pose.basis.z * 2.0, -far.pose.basis.z).is_empty(), "Gripping the far page does not move the cinema controls")
	start = layout.pose * Vector3(layout.size.x * 0.25, 0, 0.2)
	uv = primary.page_point(start, -layout.pose.basis.z)
	check(uv.distance_to(Vector2(0.75, 0.5)) < 0.001, "Cinema ray shares compositor geometry")
	check(not platform.actions.has("reload"), "Changing display mode does not reload page")
	browser.action(browser.BASE + 8)
	check(primary.global_transform.is_equal_approx(pose_before_cinema), "Leaving cinema restores the floating pose")
	platform.browser.windows = [{"id": 1, "tab_id": 1, "url": "https://example.com/a", "title": "First"}, {"id": 2, "tab_id": 3, "url": "https://example.com/b", "title": "Second"}]
	platform.browser.tab_list = [{"id": 1, "window": 1, "url": "https://example.com/a", "title": "First"}, {"id": 7, "window": 1, "url": "https://example.com/c", "title": "Dormant", "sleeping": true}, {"id": 3, "window": 2, "url": "https://example.com/b", "title": "Second"}]
	platform.browser.focused_window = 1; platform.browser.tab_id = 1
	var retained_pose: Transform3D = primary.global_transform
	browser.next_poll = 0; browser.tick()
	check(browser.windows.size() == 2 and browser.windows[2].visible, "Detached tabs show a second window")
	var secondary: Node3D = browser.windows[2]
	var first_centre := primary.to_global(Vector3(0.13, 0, 0))
	var second_centre := secondary.to_global(Vector3(0.13, 0, 0))
	check(primary.global_transform.is_equal_approx(retained_pose), "Opening a peer preserves the existing window placement")
	check(first_centre.distance_to(second_centre) > 1.5, "New peer is placed away from the existing window")
	primary.adjust_distance(0.3)
	var adjusted: Transform3D = primary.global_transform
	browser.next_poll = 0; browser.tick()
	check(primary.global_transform.is_equal_approx(adjusted), "Status polling preserves manually adjusted pair placement")
	secondary.global_transform = Transform3D(Basis.IDENTITY, Vector3(3, 1.6, -2)); secondary._process(0)
	layout = secondary.page_layout(); start = layout.pose * Vector3(0, 0, 0.2)
	check(primary.press_pointer("left", start, -layout.pose.basis.z, true), "Input router can target second window")
	check(browser.focused_window == 2 and platform.commands.back().action == "focus" and int(platform.commands.back().window) == 2, "Cross-window click switches focus")
	check(platform.pointers.back()[4] == 2, "Pointer is tagged with owning window")
	primary.release_pointer("left", start, -layout.pose.basis.z, true)
	check(platform.pointers.back()[0] == "up" and browser.hand.is_empty(), "Release reaches captured second page")
	secondary.page_size = Vector2(2.2, 1.5); secondary.refresh()
	verify_title_drag(primary, secondary)
	verify_window_occlusion(primary, secondary)
	browser.focus_window(1); browser.refresh_windows()
	var title_target: Dictionary = primary._buttons.filter(func(button): return button.target == browser.BASE + 201)[0]
	var tab_close: Dictionary = primary._buttons.filter(func(button): return button.target == browser.BASE + 221)[0]
	check(title_target.rect.get_center().y > 0.52 and is_equal_approx(tab_close.rect.get_center().y, title_target.rect.get_center().y), "Tab titles and close buttons occupy the top row")
	var close_origin: Vector3 = tab_close.node.global_position + primary.global_basis.z.normalized() * 0.2
	primary.press_pointer("right", close_origin, -primary.global_basis.z, true)
	check(platform.commands.back().action == "close" and platform.commands.back().tab == 7 and browser.opened, "Tab close targets only its ID and leaves the window open")
	var select_origin: Vector3 = title_target.node.global_position + primary.global_basis.z.normalized() * 0.2
	primary.press_pointer("right", select_origin, -primary.global_basis.z, true)
	check(platform.commands.back().action == "select" and platform.commands.back().tab == 7, "Exposed title selects the tab directly")
	var tab_list: Array = browser.data.tab_list.duplicate(true)
	browser.data.tab_list = []
	for id in [1, 7, 8, 9]:
		browser.data.tab_list.append({"id": id, "window": 1, "title": "Long title ".repeat(10), "url": "https://example.com/" + str(id)})
	browser.refresh_windows()
	check(primary._buttons.filter(func(button): return button.target >= browser.BASE + 200 and button.target <= browser.BASE + 203).size() == 4, "Four tab titles remain visible")
	var add_tab: Dictionary = primary._buttons.filter(func(button): return button.target == browser.BASE + 14)[0]
	check(not add_tab.enabled, "New tab respects the global four-tab limit")
	check(primary._buttons.filter(func(button): return button.target == browser.BASE + 203)[0].rect.end.x < add_tab.rect.position.x, "Last tab does not overlap window controls")
	var active_tab: Dictionary = primary._buttons.filter(func(button): return button.target == browser.BASE + 200)[0]
	check(active_tab.base_color != primary._buttons.filter(func(button): return button.target == browser.BASE + 201)[0].base_color, "Current tab stays highlighted")
	verify_title_drag(primary, primary)
	browser.data.tab_list = tab_list
	browser.tabs_open = true; browser.refresh_windows()
	check(primary._buttons.any(func(button): return button.target == browser.BASE + 201), "Dormant tab remains selectable")
	var tab_button: Dictionary = primary._buttons.filter(func(button): return button.target == browser.BASE + 201)[0]
	var captions: Array = tab_button.node.get_children().filter(func(node): return node is Label3D and not node.text.is_empty())
	check(captions.size() == 1 and captions[0].font_size == 26 * Menu.TEXT_RASTER_SCALE and is_zero_approx(captions[0].position.y), "Tab title uses larger centered single-row text")
	browser.action(browser.BASE + 201)
	check(platform.commands.back().action == "select" and int(platform.commands.back().window) == 1 and int(platform.commands.back().tab) == 7, "Selection sends stable ID")
	browser.action(browser.BASE + 210)
	check(browser.window_action.get("command") == "move_tab", "Moving a tab opens a destination picker")
	browser.action(browser.WINDOW_TARGET)
	check(platform.commands.back().action == "move_tab" and platform.commands.back().destination == 0, "Tab can move into a new separate window")
	browser.focus_window(2); browser.action(browser.BASE + 210)
	browser.action(browser.WINDOW_TARGET + 1)
	check(platform.commands.back().action == "move_tab" and platform.commands.back().tab == 3 and platform.commands.back().destination == 1, "Detached tab can move to a selected peer")
	browser.focus_window(1); browser.action(browser.BASE + 6)
	platform.browser.tab_id = 7; browser.next_poll = 0; browser.tick()
	check(not browser.handoff, "Tab change cancels source-bound extraction")
	for owner in [menu, secondary]:
		for pointer in owner._pointers.values(): pointer.line.visible = true; pointer.dot.visible = true
	primary.update_pointer("left", start, -layout.pose.basis.z, false)
	check([menu, secondary].all(func(owner): return owner._pointers.values().all(func(pointer): return not pointer.line.visible and not pointer.dot.visible)), "Switching pointer owner clears stale rays on library and peer")
	verify_view_placement(primary)
	browser.close(); menu.refresh()
	check(platform.actions.back() == "hibernate", "Leaving requests session unloading, not just media pause")
	check(not primary.visible and not secondary.visible, "Closing browser hides both windows")
	check(menu._side.visible, "Closing browser restores library navigation")
	menu.refresh_session_controls(true)
	check(menu._buttons.any(func(button): return button.target == Menu.SCENERY), "Shared scene entry returns after closing browser")
	menu.free(); platform.free(); await process_frame
	print("Browser windows: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func verify_view_placement(window: Node3D) -> void:
	for offset in [Vector3(0, -0.05, -1.8), Vector3(1.55, -0.05, -2.2), Vector3(0, -1.25, -2.2), Vector3(-1.21, -0.12, -1.26)]:
		check(window.offset_in_view(offset), "Default and side-by-side placements remain valid: " + str(offset))
	for offset in [Vector3(1.13, -0.03, 0.21), Vector3(0, 0, 2), Vector3(2.5, 0, -0.5), Vector3(0, 3, -1), Vector3(0, 0, -0.3), Vector3(INF, 0, -2)]:
		check(not window.offset_in_view(offset), "Behind, beside or degenerate placements are rejected: " + str(offset))
	var pose: Transform3D = window.global_transform
	window.dismiss()
	# A page hidden during playback keeps its world pose while the viewer turns away.
	window.global_transform = Transform3D(Basis(Vector3.UP, PI), Vector3(0, 1.6, 0)) * window.global_transform.translated(Vector3(0, -1.6, 0))
	check(not window.offset_in_view(window.view_offset()), "Fixture moves the hidden page behind the viewer")
	window.show_window()
	check(window.visible and window.offset_in_view(window.view_offset()), "Reopening brings an unseen page back in front of the viewer")
	window.global_transform = pose
	window.dismiss(); window.show_window()
	check(window.global_transform.is_equal_approx(pose), "A visible placement is kept when reopening")

func verify_size_slider(window: Node3D) -> void:
	window.adjust_size(1.0 - window.global_basis.get_scale().x)
	var centre: Vector3 = window.to_global(window.CENTRE)
	window.depth_settings = true; window.refresh()
	var target := -1
	for t in window.depth_choices.sliders:
		if window.depth_choices.targets[t].key == window.WINDOW_SIZE: target = t
	check(target >= 0, "Settings hold the window size slider")
	var item: Dictionary = window.depth_choices.targets[target]
	check(item.span.x == ceilf(window.minimum_scale() * 100.0) and item.span.y == floorf(window.maximum_scale() * 100.0), "The slider shows the window scale between its limits")
	window._depth_preview(window.WINDOW_SIZE, 300.0)
	check(is_equal_approx(window.global_basis.get_scale().x, 3.0) and window.to_global(window.CENTRE).distance_to(centre) < 0.001, "Dragging scales the window about its centre")
	window._depth_changed(window.WINDOW_SIZE, 9999.0)
	check(is_equal_approx(window.global_basis.get_scale().x, window.maximum_scale()), "The slider stops at the floating maximum")
	check(window.DEPTH_HOLD_KEYS.has(window.WINDOW_SIZE), "Holding the size slider clears the popup off the page")
	# The slider scales its own popup: a drag keeps reading the ray against the pose at the press.
	window._depth_changed(window.WINDOW_SIZE, 100.0); window.refresh()
	var slider: Dictionary = window.depth_choices.sliders[target]
	var plane: Transform3D = window.control_plane(target)
	var eye: Vector3 = window.to_global(window.CENTRE) + window.global_basis.z.normalized() * 1.5
	var at := func(x: float) -> Vector3: return window.global_transform * plane * Vector3(x, 0, 0)
	var left: float = slider.left; var width: float = slider.width
	window.depth_choices.capture = {"hand": "left", "target": target, "scope": window.depth_choices.scope, "item": item.duplicate(true),
		"point": Vector3(left + width * 0.5, 0, 0), "plane": plane, "offset": 0, "moved": false, "left": left, "width": width}
	var point_a: Vector3 = at.call(left + width * 0.75)
	window.depth_choices.update("left", eye, point_a - eye, true)
	var first: float = window.global_basis.get_scale().x
	window.depth_choices.update("left", eye, point_a - eye, true)
	check(first > 1.0 and is_equal_approx(window.global_basis.get_scale().x, first), "A held ray keeps the size steady while the window grows under it")
	window.depth_choices.release("left", eye, point_a - eye, true)
	window.depth_settings = false; window.refresh()

func verify_grip_zoom(window: Node3D) -> void:
	window.recenter()
	var target: Dictionary = window.move_target("browser")
	var centre: Vector3 = window.to_global(window.CENTRE)
	var layout: Vector2 = window.page_size
	check(not window.grip_zoom(0.15, 0.1, target), "A resting stick does not zoom the gripped browser")
	check(window.grip_zoom(1.0, 0.1, target) and is_equal_approx(window.global_basis.get_scale().x, exp(0.05)), "Grip + stick right enlarges proportionally")
	check(window.to_global(window.CENTRE).distance_to(centre) < 0.0001 and window.page_size == layout, "Grip zoom keeps the centre and webpage layout")
	check(is_equal_approx(target.pose.basis.get_scale().x, window.global_basis.get_scale().x) and (target.pose * window.CENTRE).distance_to(centre) < 0.0001, "The captured move pose follows the zoom")
	for step in 200: window.grip_zoom(1.0, 0.1, target)
	check(is_equal_approx(window.global_basis.get_scale().x, window.maximum_scale()) and not window.grip_zoom(1.0, 0.1, target), "Grip zoom stops at the floating maximum")
	for step in 200: window.grip_zoom(-1.0, 0.1, target)
	check(is_equal_approx(window.global_basis.get_scale().x, window.minimum_scale()), "Grip zoom stops at the usable minimum")
	window.recenter()
func verify_resize_limits(window: Node3D) -> void:
	for low in [false, true]:
		window.browser.configure_quality(low)
		for edge in [window.RESIZE]:
			window.page_size = window.RECT.size
			window.recenter(); window.refresh(); window._process(0)
			var button: Dictionary = window._buttons.filter(func(item): return item.target == edge)[0]
			var pose: Transform3D = window.global_transform
			var anchor := Vector3(window.RECT.position.x, window.RECT.end.y, 0)
			check(not button.rect.intersects(window.page_rect()), "Enlarged handle stays outside website controls")
			for handle in window._buttons.filter(func(item): return item.target in [window.RESIZE, window.RESIZE_RIGHT, window.RESIZE_BOTTOM]):
				check(not handle.rect.intersects(window.page_rect()), "All corner extensions leave website controls uncovered")
				for mark in handle.node.get_children():
					if mark is MeshInstance3D:
						var origin: Vector3 = mark.global_position + pose.basis.z.normalized() * 0.3
						check(window.local_hit(origin, -pose.basis.z).get("target") == handle.target, "Every visible grip belongs to its enlarged hit area")
			check(button.rect.size.x >= 0.10 and button.rect.size.y >= 0.10, "Resize targets stay easy to aim at (at least 0.10 m)")
			# Probe near all four edges, including well outside the old 5 cm target.
			for offset in [Vector2(-0.38, 0), Vector2(0.38, 0), Vector2(0, -0.38), Vector2(0, 0.38)]:
				var point: Vector2 = button.rect.get_center() + button.rect.size * offset
				var origin: Vector3 = pose * Vector3(point.x, point.y, 0.3)
				check(window.local_hit(origin, -pose.basis.z).get("target") == edge, "Outer resize target accepts the ray")
				check(window.press_pointer("left", origin, -pose.basis.z, true) and window.drag.get("kind") == edge, "Outer resize target starts capture")
				window.release_pointer("left", origin, -pose.basis.z, true)
			var start := Vector3(button.rect.get_center().x, button.rect.get_center().y, 0.3)
			var movement := Vector3(2 if edge != window.RESIZE_BOTTOM else 0, -1.5 if edge != window.RESIZE_RIGHT else 0, 0)
			window.press_pointer("left", pose * start, -pose.basis.z, true)
			window.update_pointer("left", pose * (start + movement), -pose.basis.z, true)
			var bounded: Vector2 = window.page_size
			var logical: Vector2i = window.Surface.logical_for(bounded)
			var pixels: Vector2i = window.Surface.pixels_for(bounded, low)
			check(logical.x >= 720 and logical.y >= 720 and pixels * (45 if low else 36) == logical * 60, "Both tiers retain shared viewport geometry after crossing a boundary")
			check(pixels.x * pixels.y <= (1920 * 1200 if low else 2560 * 1600), "Large physical windows retain the existing raster budget")
			var previous_size: Vector2 = window.page_layout().size
			window.update_pointer("left", pose * (start + movement * 1.2), -pose.basis.z, true)
			check(window.page_layout().size.x > previous_size.x and window.page_layout().size.y > previous_size.y, "Continuing beyond the boundary enlarges both axes")
			check(window.page_size.is_equal_approx(bounded) and window.Surface.pixels_for(window.page_size, low) == pixels, "Uniform enlargement freezes layout and exact Surface pixels")
			check(window.to_global(anchor).distance_to(pose * anchor) < 0.0001, "Crossing the upper threshold preserves the anchor")
			window.release_pointer("left", pose * start, -pose.basis.z, true)
			# A new capture must preserve the frozen viewport and support reversing.
			button = window._buttons.filter(func(item): return item.target == edge)[0]
			pose = window.global_transform
			start = Vector3(button.rect.get_center().x, button.rect.get_center().y, 0.3)
			window.press_pointer("left", pose * start, -pose.basis.z, true)
			previous_size = window.page_layout().size
			window.update_pointer("left", pose * (start - movement * 0.01), -pose.basis.z, true)
			check(window.page_size.is_equal_approx(bounded) and window.page_layout().size.x < previous_size.x, "Regrabbing and shrinking keeps the frozen viewport")
			window.update_pointer("left", pose * (start + movement * 100), -pose.basis.z, true)
			var largest: Vector2 = window.page_layout().size
			check(largest.x <= window.MAX_DISPLAY.x + 0.0001 and largest.y <= window.MAX_DISPLAY.y + 0.0001, "Maximum page fits the floating window limit")
			check(is_equal_approx(largest.x, window.MAX_DISPLAY.x) or is_equal_approx(largest.y, window.MAX_DISPLAY.y), "Maximum is the largest proportional fit in the floating window limit")
			window.update_pointer("left", pose * (start + movement * 200), -pose.basis.z, true)
			check(window.page_layout().size.is_equal_approx(largest), "Further dragging stops at the floating size limit")
			window.release_pointer("left", pose * start, -pose.basis.z, true)
			window.page_size = window.RECT.size; window.recenter(); window.refresh(); window._process(0)
			button = window._buttons.filter(func(item): return item.target == edge)[0]
			pose = window.global_transform
			start = Vector3(button.rect.get_center().x, button.rect.get_center().y, 0.3)
			window.press_pointer("left", pose * start, -pose.basis.z, true)
			window.update_pointer("left", pose * (start - movement * 0.15), -pose.basis.z, true)
			bounded = window.page_size; pixels = window.Surface.pixels_for(bounded, low)
			check(window.global_basis.get_scale().x < 1.0, "Crossing the lower layout threshold starts uniform shrinking")
			window.update_pointer("left", pose * (start - movement * 100), -pose.basis.z, true)
			var smallest: Vector2 = window.page_layout().size
			check(smallest.x >= window.MIN_DISPLAY.x - 0.0001 and smallest.y >= window.MIN_DISPLAY.y - 0.0001 and window.global_basis.get_scale().x >= 0.59999, "Minimum keeps both page dimensions and chrome usable")
			check(window.page_size.is_equal_approx(bounded) and window.Surface.pixels_for(window.page_size, low) == pixels, "Uniform shrinking keeps exact layout and Surface pixels")
			window.update_pointer("left", pose * (start - movement * 200), -pose.basis.z, true)
			check(window.page_layout().size.is_equal_approx(smallest), "Further dragging stops at the minimum")
			check(window.to_global(anchor).distance_to(pose * anchor) < 0.0001, "Lower threshold and minimum preserve the anchor")
			var layout: Dictionary = window.page_layout()
			var point: Vector3 = layout.pose * Vector3(layout.size.x * 0.49, -layout.size.y * 0.49, 0.3)
			check(window.local_hit(point, -layout.pose.basis.z).get("target") == window.WEB and window.page_point(point, -layout.pose.basis.z).distance_to(Vector2(0.99, 0.99)) < 0.001, "Minimum-size fullscreen corner still belongs to the webpage")
			# Reverse immediately at the hard stop, without an invisible overshoot zone.
			window.update_pointer("left", pose * (start - movement * 200 + movement * 0.01), -pose.basis.z, true)
			check(window.page_layout().size.x > smallest.x, "Reversing at the minimum responds immediately")
			window.update_pointer("left", pose * (start - movement * 200 + movement * 0.5), -pose.basis.z, true)
			check(not window.page_size.is_equal_approx(bounded), "Crossing back through normal scale resumes layout resizing")
			window.release_pointer("left", pose * start, -pose.basis.z, true)
			check(window.drag.is_empty(), "Release ends resize capture")
	window.browser.configure_quality(false)
	window.page_size = window.RECT.size; window.recenter(); window.refresh(); window._process(0)

func verify_resize_continuity(window: Node3D) -> void:
	for edge in [window.RESIZE]:
		for outward in [true, false]:
			var change := Vector2(2, 1.5) if outward else Vector2(-0.2, -0.34)
			if edge == window.RESIZE_RIGHT: change.y = 0
			elif edge == window.RESIZE_BOTTOM: change.x = 0
			window.page_size = window.RECT.size; window.recenter()
			var initial_pose: Transform3D = window.global_transform
			window.resize_by(change, edge)
			var final_pose: Transform3D = window.global_transform
			var final_size: Vector2 = window.page_size
			window.page_size = window.RECT.size; window.global_transform = initial_pose
			for step in 80: window.resize_by(change / 80.0, edge)
			check(window.page_size.is_equal_approx(final_size) and window.global_transform.is_equal_approx(final_pose), "Crossing either threshold is independent of pointer update frequency")
			for step in 80: window.resize_by(-change / 80.0, edge)
			check(window.page_size.is_equal_approx(window.RECT.size) and window.global_transform.is_equal_approx(initial_pose), "Reversing through a threshold returns without a size or position jump")
	window.page_size = window.RECT.size; window.recenter(); window.refresh(); window._process(0)

func verify_edge_reshape(window: Node3D) -> void:
	for low in [false, true]:
		window.browser.configure_quality(low)
		for scale_factor in [0.6, 1.0, 1.4]:
			for edge in [window.RESIZE_RIGHT, window.RESIZE_BOTTOM]:
				window.page_size = Vector2(2.88, 1.8) if scale_factor > 1.0 else window.RECT.size
				window.recenter(); window._scale_about_centre(scale_factor, window.global_transform)
				window.refresh(); window._process(0)
				var pose: Transform3D = window.global_transform
				var original: Vector2 = window.page_layout().size
				var pixels: Vector2i = window.Surface.pixels_for(window.page_size, low)
				var button: Dictionary = window._buttons.filter(func(item): return item.target == edge)[0]
				var start := Vector3(button.rect.get_center().x, button.rect.get_center().y, 0.3)
				var movement := Vector3(window.page_size.x * 0.08, 0, 0) if edge == window.RESIZE_RIGHT else Vector3(0, -window.page_size.y * 0.08, 0)
				check(window.press_pointer("left", pose * start, -pose.basis.z, true), "Edge captures an already uniformly scaled window")
				window.update_pointer("left", pose * (start + movement), -pose.basis.z, true)
				var resized: Vector2 = window.page_layout().size
				var expected := original * (Vector2(1.08, 1) if edge == window.RESIZE_RIGHT else Vector2(1, 1.08))
				check(resized.is_equal_approx(expected), "Edge changes only the requested physical dimension, at small/normal/large scales and old layout caps")
				check(window.Surface.pixels_for(window.page_size, low) != pixels, "An intentional aspect change updates the viewport instead of locking it")
				var logical: Vector2i = window.Surface.logical_for(window.page_size)
				pixels = window.Surface.pixels_for(window.page_size, low)
				check(logical.x >= 720 and logical.y >= 720 and pixels.x * pixels.y <= (1920 * 1200 if low else 2560 * 1600), "Reshaping retains short-edge minimums and raster budget")
				var anchor := Vector3(window.RECT.position.x, window.RECT.end.y, 0)
				check(window.to_global(anchor).distance_to(pose * anchor) < 0.0001, "Edge reshaping keeps the page's top-left anchor")
				var final_pose: Transform3D = window.global_transform
				var final_size: Vector2 = window.page_size
				window.update_pointer("left", pose * start, -pose.basis.z, true)
				check(window.page_layout().size.is_equal_approx(original) and window.global_transform.is_equal_approx(pose), "Reversing an edge drag restores physical size and chrome scale without drift")
				for step in range(1, 81): window.update_pointer("left", pose * (start + movement * (step / 80.0)), -pose.basis.z, true)
				check(window.page_size.is_equal_approx(final_size) and window.global_transform.is_equal_approx(final_pose), "Edge geometry and chrome scale are independent of pointer update frequency")
				for step in range(79, -1, -1): window.update_pointer("left", pose * (start + movement * (step / 80.0)), -pose.basis.z, true)
				check(window.page_layout().size.is_equal_approx(original) and window.global_transform.is_equal_approx(pose), "Repeated edge updates reverse without accumulating scale")
				window.release_pointer("left", pose * start, -pose.basis.z, true)
				window.resize_by(Vector2(1000, 0) if edge == window.RESIZE_RIGHT else Vector2(0, 1000), edge)
				resized = window.page_layout().size
				check((is_equal_approx(resized.y, original.y) if edge == window.RESIZE_RIGHT else is_equal_approx(resized.x, original.x)) and resized.x <= window.MAX_DISPLAY.x + 0.0001 and resized.y <= window.MAX_DISPLAY.y + 0.0001, "Growing an edge stops at physical/aspect limits without scaling the other axis")
				window.resize_by(Vector2(-2000, 0) if edge == window.RESIZE_RIGHT else Vector2(0, -2000), edge)
				resized = window.page_layout().size
				check((is_equal_approx(resized.y, original.y) if edge == window.RESIZE_RIGHT else is_equal_approx(resized.x, original.x)) and resized.x >= window.MIN_DISPLAY.x - 0.0001 and resized.y >= window.MIN_DISPLAY.y - 0.0001, "Shrinking an edge stops at physical/aspect limits without scaling the other axis")
				window.page_size = Vector2(2.88, 1.8) if scale_factor > 1.0 else window.RECT.size
				window.global_transform = pose
				# Grabbing a different handle must not inherit the previous proportional mode.
				var other: int = window.RESIZE_BOTTOM if edge == window.RESIZE_RIGHT else window.RESIZE_RIGHT
				window.resize_by(Vector2(0, original.y * 0.04) if other == window.RESIZE_BOTTOM else Vector2(original.x * 0.04, 0), other)
				resized = window.page_layout().size
				check(is_equal_approx(resized.x, original.x) if other == window.RESIZE_BOTTOM else is_equal_approx(resized.y, original.y), "Switching edges leaves the opposite dimension unchanged")
	window.browser.configure_quality(false)
	window.page_size = window.RECT.size; window.recenter(); window.refresh(); window._process(0)

func verify_orientation_switch(window: Node3D) -> void:
	var browser: RefCounted = window.browser
	var target: int = browser.SWITCH_ORIENTATION
	var initial: Transform3D = window.global_transform
	var centre := window.to_global(window.CENTRE)
	var button: Dictionary = window._buttons.filter(func(item): return item.target == target)[0]
	var ray: Vector3 = button.node.global_position + initial.basis.z * 0.2
	window.press_pointer("right", ray, -initial.basis.z, true)
	window.release_pointer("right", ray, -initial.basis.z, true)
	window._process(0)
	check(window.Surface.logical_for(window.render_size()) == Vector2i(900, 1440), "Toolbar click reflows the default webpage in portrait")
	check(window.page_layout().size.is_equal_approx(Vector2(0.9, 1.44)) and window.to_global(window.CENTRE).is_equal_approx(centre), "Switch swaps visible dimensions around the centre")
	check(window.global_basis.orthonormalized().is_equal_approx(initial.basis.orthonormalized()), "Text remains upright")
	var point: Vector3 = window.page_layout().pose * Vector3(0.36, -0.576, 0.2)
	check(window.page_point(point, -initial.basis.z).distance_to(Vector2(0.9, 0.9)) < 0.001, "Pointer still reaches the correct page location")
	window.resize_by(Vector2(0, 0.25), window.RESIZE_BOTTOM)
	var portrait: Vector3 = window._current_layout()
	var config := ConfigFile.new()
	window._store_page_layout(config, portrait.z)
	window._activate(target)
	check(window.page_size.is_equal_approx(window.RECT.size) and is_equal_approx(window.global_basis.get_scale().x, 1.0), "Edited portrait preserves the original landscape layout")
	window.resize_by(Vector2(0.3, 0), window.RESIZE_RIGHT)
	var landscape: Vector3 = window._current_layout()
	var edited_centre := window.to_global(window.CENTRE)
	for step in 4:
		window._activate(target)
		check(window._current_layout().is_equal_approx(portrait if step % 2 == 0 else landscape) and window.to_global(window.CENTRE).is_equal_approx(edited_centre), "Both custom sizes return without drift")
	var restored := ConfigFile.new()
	check(restored.parse(config.encode_to_text()) == OK, "Two orientations serialize in the window settings")
	var factor: float = window._load_page_layout(restored, window.layout_section())
	window._scale_about_centre(factor, initial)
	check(window._current_layout().is_equal_approx(portrait), "Reopening retains the active portrait layout")
	window._activate(target)
	check(window.page_size.is_equal_approx(window.RECT.size), "Reopening restores the saved alternate layout too")
	for state in ["web_fullscreen", "selecting"]:
		window.set(state, true)
		check(target not in browser.toolbar_tools(window, {}) and not window.can_switch_orientation(), "No reflow while " + state)
		window.set(state, false)
	browser.focus_regions[window.focus_tab()] = Rect2(.1, .1, .5, .5)
	check(target not in browser.toolbar_tools(window, {}), "Focus crop is left intact")
	browser.focus_regions.erase(window.focus_tab())
	var alternate: Vector3 = window._alternate_layout
	var page_centre: Vector3 = window.page_layout().pose.origin
	for step in 4:
		window.turn_page(1)
		var frame: Dictionary = window.page_frame()
		var page: Dictionary = window.page_layout()
		check(page.pose.origin.is_equal_approx(page_centre) and page.size.is_equal_approx(window.RECT.size), "Quarter turns preserve the source plane and centre")
		check(frame.pose.basis.is_equal_approx(initial.basis.orthonormalized()) and window._alternate_layout == alternate, "Quarter turns leave the window upright and the second size intact")
		var tool: Node3D = window._buttons.filter(func(item): return item.target == target)[0].node
		check(tool.position.y > window.display_rect().end.y and tool.global_basis.orthonormalized().is_equal_approx(frame.pose.basis), "The toolbar stays above the turned page")
		var uv := Vector2(0.24, 0.75)
		var world: Vector3 = window.page_world_point(uv)
		check(window.page_point(world + frame.pose.basis.z, -frame.pose.basis.z).distance_to(uv) < 0.001, "Ray and page agree at every turn")
	check(window.quarter_turns() == 0, "Four turns restore the original page")
	window.turn_page(-1)
	var before: Rect2 = window.display_rect()
	var top_left := window.to_global(Vector3(before.position.x, before.end.y, 0))
	window.resize_by(Vector2(0.15, 0), window.RESIZE_RIGHT)
	window.resize_by(Vector2(0, 0.1), window.RESIZE_BOTTOM)
	var after: Rect2 = window.display_rect()
	check((after.size * window.global_basis.get_scale().x).is_equal_approx(before.size + Vector2(0.15, 0.1))
		and window.to_global(Vector3(after.position.x, after.end.y, 0)).is_equal_approx(top_left), "Turned page handles follow the visible edges")
	window.turn_page(1); window.page_size = window.RECT.size
	window._alternate_layout = Vector3.ZERO
	window.global_transform = initial; window.refresh(); window._process(0)

func verify_portrait_reshape(window: Node3D) -> void:
	for low in [false, true]:
		window.browser.configure_quality(low)
		for scale_factor in [1.0, 1.25]:
			for edge in [window.RESIZE_BOTTOM, window.RESIZE]:
				if edge == window.RESIZE and scale_factor != 1.0: continue
				window.page_size = window.RECT.size; window.recenter()
				window._scale_about_centre(scale_factor, window.global_transform)
				window.refresh(); window._process(0)
				var pose: Transform3D = window.global_transform
				var button: Dictionary = window._buttons.filter(func(item): return item.target == edge)[0]
				var start := Vector3(button.rect.get_center().x, button.rect.get_center().y, 0.3)
				window.press_pointer("left", pose * start, -pose.basis.z, true)
				for height in [1.44, 1.80, 2.56, 3.20]:
					window.update_pointer("left", pose * (start + Vector3(0, -(height - 0.90), 0)), -pose.basis.z, true)
					window._process(0)
					var physical: Vector2 = window.full_page_layout().size
					check(physical.is_equal_approx(Vector2(1.44, height) * scale_factor), "Real bottom/corner drag passes square into portrait while width stays fixed: " + str(height))
					var logical: Vector2i = window.Surface.logical_for(window.page_size)
					check(absf(float(logical.x) / logical.y - 1.44 / height) < 0.005, "Portrait CSS aspect matches the requested physical shape")
					check(window.clamp_page_size(window.page_size).is_equal_approx(window.page_size), "Saved portrait geometry is accepted unchanged")
					var layout: Dictionary = window.page_layout()
					var corner: Vector3 = layout.pose * Vector3(layout.size.x * 0.49, -layout.size.y * 0.49, 0.3)
					check(window.local_hit(corner, -layout.pose.basis.z).get("target") == window.WEB and window.page_point(corner, -layout.pose.basis.z).distance_to(Vector2(0.99, 0.99)) < 0.001, "Portrait bottom-right input still reaches the page")
				window.update_pointer("left", pose * (start + Vector3(0, -(3.6 - 0.9), 0)), -pose.basis.z, true)
				var portrait_size: Vector2 = window.page_size
				var portrait_pixels: Vector2i = window.Surface.pixels_for(portrait_size, low)
				window.update_pointer("left", pose * (start + Vector3(0, -(4.5 - 0.9), 0)), -pose.basis.z, true)
				if edge == window.RESIZE:
					check(window.page_size.is_equal_approx(portrait_size) and window.Surface.pixels_for(window.page_size, low) == portrait_pixels, "Corner enlargement beyond the portrait threshold freezes the real portrait viewport")
					check(window.full_page_layout().size.y > 3.6 and is_equal_approx(window.full_page_layout().size.x / window.full_page_layout().size.y, 0.4), "Corner threshold is reached only after a tall 1:2.5 portrait exists")
				else:
					check(window.full_page_layout().size.is_equal_approx(Vector2(1.44, 3.6) * scale_factor), "Bottom edge stops at the tall aspect boundary without widening the page")
				window.release_pointer("left", pose * start, -pose.basis.z, true)
				window.switch_orientation()
				check(window.page_size.is_equal_approx(window.RECT.size) and is_equal_approx(window.global_basis.get_scale().x, scale_factor), "An edge drag into portrait retains the landscape size from before the drag")
	window.browser.configure_quality(false)
	window.page_size = window.RECT.size; window.recenter(); window.refresh(); window._process(0)

func verify_window_occlusion(router: Node3D, secondary: Node3D) -> void:
	var browser: RefCounted = router.browser
	var poses := [router.global_transform, secondary.global_transform]
	var sizes := [router.page_size, secondary.page_size]
	var eye: Vector3 = router.head().origin
	# Exercise either window in front, including the secondary's empty chrome.
	for front in [router, secondary]:
		var rear: Node3D = secondary if front == router else router
		for scale_factor in [0.6, 1.0, 2.5]:
			front.page_size = Vector2(2.2, 1.5)
			var basis := (Basis(Vector3.UP, 0.12) * Basis(Vector3.RIGHT, -0.08)).scaled(Vector3.ONE * scale_factor)
			front.global_transform = Transform3D(basis, eye + Vector3(0, -0.3, -2.5))
			rear.page_size = rear.MAX_PAGE
			rear.global_transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 2.5), eye + Vector3(0, 1.5, -7))
			browser.focus_window(rear.window_id); browser.refresh_windows()
			for window in [front, rear]: window._process(0)
			# These are blank parts of the header, outside the small dotted handle.
			for local in [Vector3(0.13 + (front.page_size.x - front.RECT.size.x) / 2, 0.698, 0), Vector3(front.page_rect().end.x - 0.05, 0.698, 0)]:
				var point: Vector3 = front.to_global(local)
				var direction := (point - eye).normalized()
				var hit: Dictionary = router.ray_hit(eye, direction)
				check(int(hit.get("window", 0)) == front.window_id and int(hit.get("target", -1)) == front.MOVE, "Blank header belongs to the nearer window and can drag")
				router.update_pointer("left", eye, direction, true)
				var dot: Node3D = router._pointers.left.dot
				check(dot.visible and dot.global_position.distance_to(point) < 0.025, "Ray stops on the front header, including the secondary window")
				var grab: Dictionary = router.grab_hit(eye, direction)
				check(int(grab.get("window", 0)) == front.window_id, "Grip and trigger agree on the visible front window")
				var before: Transform3D = front.global_transform
				var rear_before: Transform3D = rear.global_transform
				var pointers: int = browser.menu.platform.pointers.size()
				check(router.press_pointer("left", eye, direction, true) and front.drag.get("kind") == front.MOVE, "Blank header starts a trigger drag")
				var moved := Basis(Vector3.UP, 0.08) * direction
				router.update_pointer("left", eye, moved, true)
				check(not front.global_transform.is_equal_approx(before) and rear.global_transform.is_equal_approx(rear_before), "Dragging the header moves only its owning window")
				check(browser.menu.platform.pointers.size() == pointers, "Header drag never sends webpage input behind it")
				router.release_pointer("left", eye, moved, true)
				check(front.drag.is_empty(), "Release ends blank-header capture")
				front.global_transform = before; front._process(0)
			# Disabled controls must remain inert instead of becoming drag handles.
			browser.focus_window(rear.window_id)
			var disabled: Dictionary = front._buttons.filter(func(button): return button.target == browser.BASE + 1)[0]
			var direction: Vector3 = (disabled.node.global_position - eye).normalized()
			var hit: Dictionary = router.ray_hit(eye, direction)
			check(int(hit.get("window", 0)) == front.window_id and not hit.get("enabled", true), "Disabled chrome blocks the rear window")
			var commands: int = browser.menu.platform.commands.size()
			var actions: int = browser.menu.platform.actions.size()
			check(router.press_pointer("left", eye, direction, true) and front.drag.is_empty(), "Disabled chrome consumes a press without starting a drag")
			router._activate_hit(hit)
			check(browser.menu.platform.commands.size() == commands and browser.menu.platform.actions.size() == actions, "Disabled chrome performs no action or focus change")
			var reload: Dictionary = front._buttons.filter(func(button): return button.target == browser.BASE + 2)[0]
			direction = (reload.node.global_position - eye).normalized()
			hit = router.ray_hit(eye, direction)
			check(int(hit.get("window", 0)) == front.window_id and int(hit.get("target", -1)) == browser.BASE + 2, "Enabled controls stay in front of the header drag surface")
			router.press_pointer("left", eye, direction, true)
			check(browser.focused_window == front.window_id and browser.menu.platform.actions.back() == "reload" and front.drag.is_empty(), "Front window reload still activates without dragging")
			# Side borders block clicks but remain grabbable; the page stays clickable.
			# Aim at the outer edge: the page is slightly raised and can visually
			# cover the inner border when the panel is large and viewed obliquely.
			var edge := Vector3(front.page_rect().position.x - 0.009, -0.1, 0)
			direction = (front.to_global(edge) - eye).normalized()
			hit = router.ray_hit(eye, direction)
			check(int(hit.get("window", 0)) == front.window_id and int(hit.get("target", 0)) == front.NONE, "Window border occludes the rear webpage")
			var pointers: int = browser.menu.platform.pointers.size()
			router.press_pointer("left", eye, direction, true)
			check(browser.menu.platform.pointers.size() == pointers and browser.hand.is_empty(), "Border press cannot click through to a webpage")
			router.release_pointer("left", eye, direction, true)
			var page: Dictionary = front.page_layout()
			direction = (page.pose.origin - eye).normalized()
			hit = router.ray_hit(eye, direction)
			check(int(hit.get("window", 0)) == front.window_id and int(hit.get("target", -1)) == front.WEB, "Visible webpage still owns page input")
			# The tabs overlay has empty background too, but it is not a title bar.
			browser.focus_window(front.window_id); browser.tabs_open = true; browser.refresh_windows()
			direction = (front.to_global(Vector3(-0.50, -0.20, 0)) - eye).normalized()
			hit = router.ray_hit(eye, direction)
			check(int(hit.get("window", 0)) == front.window_id and int(hit.get("target", 0)) == front.NONE, "Tabs background blocks rear content without becoming a drag handle")
			browser.tabs_open = false; browser.refresh_windows()
	for i in 2:
		var window: Node3D = [router, secondary][i]
		window.global_transform = poses[i]; window.page_size = sizes[i]
	browser.refresh_windows()
	for window in [router, secondary]: window._process(0)

func verify_title_drag(router: Node3D, window: Node3D) -> void:
	var pose: Transform3D = window.global_transform
	var title: Dictionary = window._buttons.filter(func(button): return button.target == window.MOVE)[0]
	var origin: Vector3 = window.head().origin
	var point: Vector3 = title.node.global_position
	var direction := (point - origin).normalized()
	check(router.press_pointer("left", origin, direction, true) and window.drag.get("kind") == window.MOVE, "Title trigger starts movement on window %d" % window.window_id)
	var moved_direction := Basis(Vector3.UP, 0.12) * Basis(Vector3.RIGHT, 0.08) * direction
	router.update_pointer("left", origin, moved_direction, true)
	check(not window.global_transform.is_equal_approx(pose), "Title drag moves the window")
	var facing: Vector3 = origin - window.to_global(window.CENTRE)
	check(window.global_basis.z.normalized().dot(facing.normalized()) > 0.9999 and absf(window.global_basis.x.y) < 0.001, "Title drag keeps panel centred towards viewer without roll")
	check(window.global_basis.get_scale().is_equal_approx(pose.basis.get_scale()), "Title drag preserves size")
	router.release_pointer("left", origin, moved_direction, true)
	check(window.drag.is_empty() and window.title_move.capture.is_empty(), "Trigger release ends movement")
	window.global_transform = pose; window._process(0)
	router.press_pointer("left", origin, direction, true)
	router.update_pointer("left", origin, direction, false)
	check(window.drag.is_empty() and window.title_move.capture.is_empty(), "Tracking loss cancels title movement")
