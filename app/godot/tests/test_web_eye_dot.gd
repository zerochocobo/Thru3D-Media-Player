extends SceneTree
## The eyes' dot stays off a focused web region (web_browser_window.gd eye_dot_rests): it shows on
## the full page, for other pointers, while a pinch is held, and on the buttons around the page.
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_windows.gd")
var checks := 0
var failures: Array[String] = []
var held := false
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()
func run() -> void:
	var platform := Fixture.Platform.new()
	platform.browser.merge({"tab_id": 1, "loading": false, "start_page": false}, true)
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	browser.open(); browser.tick()
	var host: Node3D = browser.windows[1]
	host._process(0)
	host.pointer_held = func(_hand: String) -> bool: return held
	var hand := "right_hand"
	var aim := func() -> Array:
		var page: Dictionary = host.page_layout()
		var origin: Vector3 = page.pose * Vector3(0, 0, 0.8)
		return [origin, page.pose.origin - origin]
	var dot := func() -> bool:
		var ray: Array = aim.call()
		host.update_pointer(hand, ray[0], ray[1], true)
		return host._pointer(hand).dot.visible
	host.head_pointers[hand] = true; host.eye_pointers[hand] = true
	check(int(host.ray_hit(aim.call()[0], aim.call()[1]).get("target", -1)) == host.WEB, "The ray lands on the page")
	check(dot.call(), "On the full page the eyes' dot shows")
	# The viewer's choice of no eye dot (head_dot.gd) is for menus: a page lights nothing up by itself.
	var HeadDot: GDScript = load("res://scripts/head_dot.gd")
	HeadDot.unseen[hand] = true
	check(dot.call(), "With the eye dot off the page still shows where a pinch would land")
	var toolbar: Dictionary = {}
	for button in host._buttons:
		if int(button.target) != host.WEB and int(button.target) >= 0 and button.enabled and button.node.is_visible_in_tree(): toolbar = button; break
	if not toolbar.is_empty():
		var from: Vector3 = toolbar.node.global_position + toolbar.node.global_basis.z.normalized() * 0.5
		host.update_pointer(hand, from, -toolbar.node.global_basis.z.normalized(), true)
		check(int(host._hover.get(hand, -1)) != host.WEB and not host._pointer(hand).dot.visible, "and the buttons around it show none")
	HeadDot.unseen.clear()
	# The dot that moves the window: under the page and the bar below it, there with the toolbar hidden.
	var Handle: GDScript = load("res://scripts/eye_move_handle.gd")
	var rest: Variant = Handle.rest_point(host)
	check(rest != null and rest.y < host.page_rect().position.y - 0.05, "The window's dot rests under its page (%s)" % [rest])
	var lowest := INF
	for item in host.effect_controls._buttons:
		if item.node.is_visible_in_tree(): lowest = minf(lowest, host.to_local(item.node.global_position).y - item.rect.size.y / 2)
	check(rest != null and (not is_finite(lowest) or rest.y < lowest - 0.05), "and under the bar below it (%s under %s)" % [rest, lowest])
	host.set_toolbar_shown(false); host.refresh(); host._process(0)
	rest = Handle.rest_point(host)
	check(host.chrome_hidden() and rest != null, "With the toolbar hidden the dot is still there")
	var grip: Vector3 = host.to_global(rest)
	var eye: Vector3 = host.head().origin
	var to_dot: Vector3 = (grip - eye).normalized()
	var placed: Vector3 = host.global_position
	check(host.begin_dot_move(hand, eye, to_dot, grip) and host.drag.get("dot", false) and host.drag.kind == host.MOVE, "A pinch on it moves the window as its title bar does")
	var swung: Vector3 = to_dot.rotated(Vector3.UP, deg_to_rad(-12)).normalized()
	host.update_pointer(hand, eye, swung, true)
	check(host.global_position.distance_to(placed) > 0.1, "The window follows the ray (%s -> %s)" % [placed, host.global_position])
	var far: float = host.global_position.distance_to(eye)
	var where: Vector3 = host.to_global(rest)
	host.drag["depth"] = true
	check(host.title_move.push(-0.4), "The hand toward the head")
	host.update_pointer(hand, eye, swung.rotated(Vector3.UP, deg_to_rad(-20)).normalized(), true)
	check(host.global_position.distance_to(eye) < far - 0.2, "brings the window nearer (%s -> %s)" % [far, host.global_position.distance_to(eye)])
	check(rad_to_deg((where - eye).angle_to(host.to_global(rest) - eye)) < 1.0, "along the line of sight to the dot, no longer swinging")
	host.release_pointer(hand, eye, swung, true)
	check(host.drag.is_empty(), "Opening the pinch ends the move")
	host.set_toolbar_shown(true); host.refresh(); host._process(0)
	browser.focus_regions[host.focus_tab()] = Rect2(0.2, 0.2, 0.6, 0.6); host.refresh(); host._process(0)
	check(host.is_focused(), "The fixture is focused")
	check(int(host.ray_hit(aim.call()[0], aim.call()[1]).get("target", -1)) == host.WEB, "The ray lands on the focused region")
	check(not dot.call(), "On a focused region the eyes' dot is hidden")
	check(int(host._hover.get(hand, -1)) == host.WEB, "The page is still what the eyes hover")
	held = true
	check(dot.call(), "A held pinch shows where it landed")
	held = false
	check(not dot.call(), "and it hides again on release")
	host.eye_pointers[hand] = false
	check(dot.call(), "A mouse or head pointer keeps its dot on the focused region")
	host.head_pointers[hand] = false
	check(dot.call(), "A controller keeps its dot on the focused region")
	# The buttons around the page: the eyes' dot shows on what they hover.
	host.head_pointers[hand] = true; host.eye_pointers[hand] = true
	var shown := false
	for button in host._buttons:
		if not button.get("enabled", true) or not button.node.is_visible_in_tree(): continue
		var world: Vector3 = button.node.global_position
		var origin: Vector3 = world + button.node.global_basis.z.normalized() * 0.5
		var hit: Dictionary = host.ray_hit(origin, world - origin)
		if int(hit.get("target", host.WEB)) == host.WEB: continue
		host.update_pointer(hand, origin, world - origin, true)
		check(int(host._hover.get(hand, -1)) != host.WEB and not host.eye_dot_rests(hand, origin, world - origin),
			"The eyes' dot is not held back on a button beside the page")
		shown = true
		break
	check(shown, "The fixture has a button beside the focused page")
	# Watching a focused page with the eyes does not call the footer up; looking where it sits does.
	var footer: Node3D = host.effect_controls
	var woken := func(ray: Array, start: int) -> bool:
		footer.near_hands.clear(); footer._hide_controls(); footer.entered = -1; footer.last_near = -1
		for step in 3: footer.observe_ray(hand, ray[0], ray[1], true, start + step * 100)
		return footer.visible
	check(not woken.call(aim.call(), 10000), "The eyes on a focused page leave the footer hidden")
	var place: Vector3 = footer.to_global(Vector3(footer.reveal_bounds().get_center().x, footer.reveal_bounds().get_center().y, 0))
	var below: Array = [place + footer.global_basis.z.normalized() * 0.5, -footer.global_basis.z.normalized() * 0.5]
	check(woken.call(below, 20000), "The eyes on the footer's place bring it up")
	host.eye_pointers[hand] = false
	check(woken.call(aim.call(), 30000), "A mouse or head pointer on the focused page brings the footer up")
	host.head_pointers[hand] = false
	check(woken.call(aim.call(), 40000), "A controller on the focused page brings the footer up")
	host.head_pointers[hand] = true; host.eye_pointers[hand] = true
	browser.focus_regions.erase(host.focus_tab()); host.refresh(); host._process(0)
	check(dot.call(), "Leaving focus brings the dot back")
	check(woken.call(aim.call(), 50000), "The eyes on the full page bring the footer up as before")
	# Drawing the focus box: a held gaze pinch's ray stays at the first corner, the eyes go to the other.
	var towards := func(uv: Vector2) -> Array:
		var origin: Vector3 = host.page_layout().pose * Vector3(0, 0, 0.8)
		return [origin, host.page_world_point(uv) - origin]
	var first: Array = towards.call(Vector2(0.3, 0.3))
	var second: Array = towards.call(Vector2(0.7, 0.75))
	host.toggle_focus()
	check(host.selecting, "The fixture waits for a focus box")
	host.eye_aims[hand] = first
	host.press_pointer(hand, first[0], first[1], true); held = true
	host.eye_aims[hand] = second
	host.update_pointer(hand, first[0], first[1], true)
	check(host.selection.has_area() and host.selection.end.x > 0.65, "The box grows to where the eyes look while the pinch's own ray stays")
	check(host._pointer(hand).dot.visible and host._pointer(hand).dot.global_position.distance_to(host.page_world_point(Vector2(0.7, 0.75))) < 0.02, "The dot goes with the eyes to the corner being drawn")
	host.release_pointer(hand, first[0], first[1], true); held = false
	check(host.is_focused() and not host.selecting, "Releasing with the eyes on the far corner focuses the region")
	check(not dot.call(), "and the dot rests on it")
	browser.focus_regions.erase(host.focus_tab()); host.refresh(); host._process(0)
	# A pinch with the eyes held still draws nothing, and the page goes on waiting for its box.
	host.toggle_focus(); host.eye_aims[hand] = first
	host.press_pointer(hand, first[0], first[1], true); host.update_pointer(hand, first[0], first[1], true)
	host.release_pointer(hand, first[0], first[1], true)
	check(host.selecting and not host.is_focused(), "A pinch without a look elsewhere draws no box")
	# A controller draws with its own ray, whatever was last known of the eyes.
	host.head_pointers[hand] = false; host.eye_pointers[hand] = false; host.eye_aims[hand] = first
	host.press_pointer(hand, first[0], first[1], true)
	host.update_pointer(hand, second[0], second[1], true)
	host.release_pointer(hand, second[0], second[1], true)
	check(host.is_focused() and host.browser.focus_regions[host.focus_tab()].end.x > 0.65, "A controller draws the box with its own ray")
	browser.focus_regions.erase(host.focus_tab()); host.refresh(); host._process(0)
	menu.free(); platform.free()
	if failures.is_empty(): print("PASS web eye dot: %d checks" % checks)
	else:
		for failure in failures: push_error("FAIL: " + failure)
		print("FAILED web eye dot: %d of %d" % [failures.size(), checks])
	quit(0 if failures.is_empty() else 1)
