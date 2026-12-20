extends SceneTree
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")

class InputMain extends Main:
	var rays := {}
	var simulate_grip := false
	func _ray(hand: String) -> Variant: return rays.get(hand)
	func _head_pose() -> Variant: return Transform3D.IDENTITY if simulate_grip else super()
	func _move_pose(hand: String) -> Variant: return Transform3D.IDENTITY if simulate_grip else super(hand)
	func _controller_allowed(_hand: String) -> bool: return true
	func _input_focused() -> bool: return true
	func _vr_passthrough_active() -> bool: return false

var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: run.call_deferred()
static func trigger(main: Node3D, hand: String) -> void:
	main._on_controller_button("trigger_click", hand)
	main._on_controller_release("trigger_click", hand)

static func page_ray(host: Node3D, uv: Vector2, depth: float = 0.4) -> Array:
	var layout: Dictionary = host.page_layout()
	var offset := Vector3((uv.x - 0.5) * layout.size.x, (0.5 - uv.y) * layout.size.y, depth)
	return [layout.pose * offset, -layout.pose.basis.z]

func check_touch(events: Array, commands: Array, endpoint: Vector2, message: String) -> void:
	check(events.map(func(event): return event[0]) == commands, message + " sends the expected touch sequence")
	check(not events.is_empty() and Vector2(events.back()[1], events.back()[2]).is_equal_approx(endpoint),
		message + " ends at the expected source coordinates")

func touch_slop(main: InputMain, host: Node3D, platform: Fixture.Platform, mode: String, button: String) -> void:
	const HAND := "right_hand"
	const CENTRE := Vector2(0.5, 0.5)
	# One millimetre of ray travel across the page.
	var mm := Vector2(0.001 / float(host.page_layout().size.x), 0)
	var edge := Vector2(mm.x * 2, 0.5)
	var first := platform.pointers.size()
	main.rays[HAND] = page_ray(host, CENTRE)
	main._on_controller_button(button, HAND)
	for drift in [2, -6, 10, -14]:
		main.rays[HAND] = page_ray(host, CENTRE + drift * mm)
		main._update_menu_pointer(HAND)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "up"], CENTRE, mode + ": jitter within the tap tolerance")

	first = platform.pointers.size()
	main.rays[HAND] = page_ray(host, edge)
	main._on_controller_button(button, HAND)
	main.rays[HAND] = page_ray(host, edge - 4 * mm)
	main._update_menu_pointer(HAND)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "up"], edge, mode + ": tap jitters across the webpage edge")

	first = platform.pointers.size()
	main.rays[HAND] = page_ray(host, CENTRE)
	main._on_controller_button(button, HAND)
	main.rays[HAND] = page_ray(host, CENTRE + 40 * mm)
	main._update_menu_pointer(HAND)
	main.rays[HAND] = page_ray(host, CENTRE + 2 * mm)
	main._update_menu_pointer(HAND)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "move", "move", "up"], CENTRE + 2 * mm, mode + ": drag stays active after returning near the start")

	first = platform.pointers.size()
	main.rays[HAND] = page_ray(host, CENTRE)
	main._on_controller_button(button, HAND)
	main.rays[HAND] = page_ray(host, CENTRE + 40 * mm)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "move", "up"], CENTRE + 40 * mm, mode + ": fast drag first moves on release")

	first = platform.pointers.size()
	main.rays[HAND] = page_ray(host, edge)
	main._on_controller_button(button, HAND)
	main.rays[HAND] = page_ray(host, edge - 40 * mm)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "cancel"], edge, mode + ": large drag released outside the webpage")

	first = platform.pointers.size()
	main.rays[HAND] = page_ray(host, CENTRE, 10.0)
	main._on_controller_button(button, HAND)
	main.rays[HAND] = page_ray(host, CENTRE + 40 * mm, 10.0)
	main._update_menu_pointer(HAND)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "up"], CENTRE, mode + ": a distant page widens the tap tolerance")

	first = platform.pointers.size()
	main.rays[HAND] = page_ray(host, CENTRE)
	main._on_controller_button(button, HAND)
	main.rays.erase(HAND)
	main._update_menu_pointer(HAND)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "cancel"], CENTRE, mode + ": tracking loss during a tap")

	var browser: RefCounted = host.browser
	browser.focus_regions[host.focus_tab()] = Rect2(0.3, 0.3, 0.05, 0.05)
	var destination := CENTRE + Vector2(0.02, 0)
	first = platform.pointers.size()
	main.rays[HAND] = page_ray(host, CENTRE)
	main._on_controller_button(button, HAND)
	main.rays[HAND] = page_ray(host, destination)
	main._update_menu_pointer(HAND)
	main._on_controller_release(button, HAND)
	check_touch(platform.pointers.slice(first), ["down", "move", "up"], host.source_point(destination), mode + ": focused page starts dragging promptly")
	browser.focus_regions.erase(host.focus_tab())

func a_button_scope(main: InputMain, host: Node3D, platform: Fixture.Platform, mode: String) -> void:
	const RIGHT := "right_hand"
	const LEFT := "left_hand"
	const A := "ax_button"
	const TRIGGER := "trigger_click"
	const CENTRE := Vector2(0.5, 0.5)
	var browser: RefCounted = host.browser
	var centre_ray := page_ray(host, CENTRE)
	main.rays[LEFT] = centre_ray
	var first := platform.pointers.size()
	main._on_controller_button(A, LEFT)
	main._on_controller_release(A, LEFT)
	check(platform.pointers.size() == first, mode + ": left X sends no page touch")

	main.rays[RIGHT] = page_ray(host, Vector2(2.0, 0.5))
	main._on_controller_button(A, RIGHT)
	main.rays[RIGHT] = centre_ray
	main._on_controller_release(A, RIGHT)
	check(platform.pointers.size() == first, mode + ": A pressed outside the page does not click on release inside it")

	for buttons in [[A, TRIGGER], [TRIGGER, A]]:
		first = platform.pointers.size()
		main._on_controller_button(buttons[0], RIGHT)
		main._on_controller_button(buttons[1], RIGHT)
		main._on_controller_release(buttons[1], RIGHT)
		check(browser.owns_pointer(RIGHT, buttons[0]) and platform.pointers.size() == first + 1,
			mode + ": a second button cannot release the first button's page touch")
		main._on_controller_release(buttons[0], RIGHT)
		check_touch(platform.pointers.slice(first), ["down", "up"], CENTRE, mode + ": overlapping A and trigger presses")

	first = platform.pointers.size()
	main._on_controller_button(A, RIGHT)
	main._on_controller_button(A, RIGHT)
	main._on_controller_release(A, RIGHT)
	check_touch(platform.pointers.slice(first), ["down", "up"], CENTRE, mode + ": duplicate A signal")
	check(not main._controller_consumed.has(RIGHT + "/" + A), mode + ": A release clears controller consumption")

	first = platform.pointers.size()
	host.selecting = true; host.refresh()
	main._on_controller_button(A, RIGHT)
	main._on_controller_release(A, RIGHT)
	check(platform.pointers.size() == first and host.drag.is_empty(), mode + ": A does not operate the focus selection overlay")
	host.selecting = false; host.toolbar_shown = true; host.refresh()
	var reload_button: Dictionary = host._buttons.filter(func(item): return item.target == browser.BASE + 2)[0]
	var node: Node3D = reload_button.node
	main.rays[RIGHT] = [node.global_position + node.global_basis.z * 0.4, -node.global_basis.z]
	check(int(host.ray_hit(main.rays[RIGHT][0], main.rays[RIGHT][1]).get("target", -1)) == reload_button.target,
		mode + ": the A scope probe actually targets the browser toolbar")
	var actions := platform.actions.duplicate()
	main._on_controller_button(A, RIGHT)
	main._on_controller_release(A, RIGHT)
	check(platform.actions == actions and platform.pointers.size() == first, mode + ": A sends no browser toolbar action")

func web_chords(main: InputMain, host: Node3D, platform: Fixture.Platform) -> void:
	const HAND := "right_hand"
	var keys: RefCounted = main.controller_bindings
	var browser: RefCounted = host.browser
	var page: RefCounted = main.recent_menu.controls_page
	page.scene = page.SCENES.find_custom(func(item): return item.context == "web")
	page.layer = page.layers()[0]
	check(page.layers() == ["chord"] and page.options(HAND, "ax_button").map(func(item): return item.value) == keys.WEB_CHORDS,
		"Web offers only three grip + trigger actions")
	var inputs := ["by_button", "ax_button", "stick_down"]
	for i in inputs.size():
		var id: String = keys.WEB_CHORDS[i]
		check(keys.bindings(id).is_empty() and keys.clean_binding(keys.bind(HAND, inputs[i]), id).is_empty(), "No default or plain binding for " + id)
		check(keys.place(id, keys.bind(HAND, inputs[i], keys.MODIFIERS), "web").ok, "Assign " + id)
	keys.restore(keys.snapshot())
	var original: Dictionary = host.page_layout()
	var size: Vector2 = host.render_size()
	var saved: Vector3 = host._current_layout()
	var first := platform.pointers.size()
	main.rays[HAND] = page_ray(host, Vector2(0.5, 0.5))
	for mod in keys.MODIFIERS: main._on_controller_button(mod, HAND)
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	for n in 2: main._process_sticks(Vector2.ZERO, Vector2.UP, 0.1)
	for mod in keys.MODIFIERS: main._on_controller_release(mod, HAND)
	main._process_sticks(Vector2.ZERO, Vector2.UP, 0.1)
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	var frame: Dictionary = host.page_frame()
	check(host.quarter_turns() == 1 and host.page_layout().pose.basis.x.is_equal_approx(-original.pose.basis.y),
		"One held stick deflection turns the page clockwise once")
	check(host.render_size() == size and host._current_layout() == saved and frame.pose.is_equal_approx(original.pose)
		and frame.size.is_equal_approx(Vector2(original.size.y, original.size.x)), "Turning keeps the viewport and centre, with upright chrome")
	check(platform.pointers.size() == first, "Grip-first chord never clicks or scrolls the page, even if released before the stick")
	main._process_sticks(Vector2.ZERO, Vector2.UP, 0.1)
	check(platform.pointers.size() == first + 1 and platform.pointers.back()[0] == "scroll", "Plain stick scrolling resumes after centring")
	first = platform.pointers.size()
	# Aim in the upright frame, independent of page_layout's rotation.
	main.rays[HAND] = [frame.pose * Vector3(frame.size.x * 0.25, frame.size.y * 0.3, 0.35), -frame.pose.basis.z]
	trigger(main, HAND)
	check_touch(platform.pointers.slice(first), ["down", "up"], Vector2(0.2, 0.25), "A turned page")
	var state: Dictionary = browser.window_state(host.window_id)
	var tab: int = host.focus_tab()
	state.tab_id = tab + 1
	check(host.quarter_turns() == 0, "Another tab in the same window stays upright")
	state.tab_id = tab
	first = platform.pointers.size()
	main._on_controller_button("trigger_click", HAND)
	main._on_controller_button("grip_click", HAND)
	for n in 2: main._on_controller_button("ax_button", HAND)
	main._on_controller_release("ax_button", HAND)
	check(host.quarter_turns() == 0 and host.page_layout().pose.is_equal_approx(original.pose), "A chord reverses the turn without duplicate activation")
	check_touch(platform.pointers.slice(first), ["down", "cancel"], Vector2(0.2, 0.25), "Trigger-first chord")
	main._external_press = true
	main._on_controller_button("by_button", HAND); main._on_controller_release("by_button", HAND)
	main._external_press = false
	check(host._current_layout() == saved, "An external button cannot trigger a web chord")
	main._on_controller_button("by_button", HAND); main._on_controller_release("by_button", HAND)
	for mod in keys.MODIFIERS: main._on_controller_release(mod, HAND)
	check(browser.active() and host.page_size.y > host.page_size.x and host.quarter_turns() == 0, "B chord changes the viewport without Back or rotation")
	var portrait: Vector3 = host._current_layout()
	host._activate(browser.SWITCH_ORIENTATION)
	check(host._current_layout().is_equal_approx(saved) and host._alternate_layout.is_equal_approx(portrait), "Toolbar and controller share both window sizes")
	host.set_mode("cinema"); host.turn_page(-1)
	frame = host.page_frame()
	check(is_equal_approx(frame.size.y, 5.625) and is_equal_approx(frame.size.x / frame.size.y, size.y / size.x)
		and not host.can_switch_orientation(), "The turned page fits the cinema screen without enabling window reflow")
	host.turn_page(1); host.set_mode("floating")
	keys.restore_all(); main.rays.clear()

func projection_input(main: InputMain, host: Node3D, platform: Fixture.Platform) -> void:
	main.simulate_grip = true
	host.set_mode("cinema")
	host.toolbar_shown = false
	host.refresh()
	for hand in Main.ControllerBindings.HANDS:
		var start := platform.pointers.size()
		main.rays[hand] = page_ray(host, Vector2(1.01, -.01), 12.)
		main._on_controller_button("trigger_click", hand)
		main.rays[hand] = page_ray(host, Vector2(.88,.12), 12.)
		main._update_menu_pointer(hand)
		main._on_controller_release("trigger_click", hand)
		check(host.projection_scale < .9 and host.drag.is_empty(), "Controller trigger resizes only from the outer corner")
		var before: float = host.projection_scale
		main.rays[hand] = page_ray(host, Vector2(.5,.5), 12.)
		main._on_controller_button("grip_click", hand)
		check(main.interface_move.capture.has("web_projection"), "Controller grip captures projected web")
		main._route_sticks(Vector2.ZERO, Vector2.ZERO, .1)
		var route := main._route_sticks(Vector2.LEFT if hand == "left_hand" else Vector2.ZERO, Vector2.LEFT if hand == "right_hand" else Vector2.ZERO, .1)
		main._on_controller_release("grip_click", hand)
		check(route == "routed.browser_grip_size" and host.projection_scale < before and host.grip_capture.is_empty(), "Held stick reaches the projection from " + hand)
		check(platform.pointers.size() == start and not host.toolbar_shown, "Neither gesture sends browser clicks or opens a bar")
		host.projection_scale = 1.0
		main.rays.clear()
	main.simulate_grip = false
	host.set_mode("floating")
	host.refresh()

func run() -> void:
	var main := InputMain.new()
	var video := Main.Video.new(); root.add_child(video); video.set_process(false); main.video = video
	var photo := Main.PhotoDisplay.new(); root.add_child(photo); photo.set_process(false); main.photo = photo
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	var platform := Fixture.Platform.new(); menu.attach_platform(platform); menu.toggle()
	main.recent_menu = menu; menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	browser.open("https://example.com/page"); browser.tick()
	browser.next_poll = 0; browser.tick() # Settle the initial chrome signature before measuring rebuilds.
	browser.cinema_provider = func(): return {"position":[0,3,-12],"width":10.0,"height":5.625}
	var host: Node3D = browser.windows[1]; host.set_process(false)
	var surface: Node3D = host.surface
	projection_input(main, host, platform)
	web_chords(main, host, platform)
	for photo_active in [false, true]:
		main.photo_active = photo_active
		for mode in ["floating", "cinema"]:
			host.set_mode(mode)
			for toolbar in [true, false]:
				host.toolbar_shown = toolbar; host.refresh()
				browser.next_poll = 0; browser.tick()
				for hand in Main.ControllerBindings.HANDS:
					var tag := "%s/%s/frame=%s/%s" % ["photo" if photo_active else "video", mode, toolbar, hand]
					var layout: Dictionary = host.page_layout()
					var generation: int = host._buttons_generation
					var actions := platform.actions.duplicate()
					var commands := platform.browser_commands.duplicate()
					var pointer_count: int = platform.pointers.size()
					# Move beyond both the webpage and its auto-hiding lower controls.
					main.rays[hand] = [layout.pose * Vector3(layout.size.x * 2, 0, 0.4), -layout.pose.basis.z]
					check(host.ray_hit(main.rays[hand][0], main.rays[hand][1]).is_empty(), tag + ": ray misses the entire browser")
					trigger(main, hand)
					check(host.visible and browser.active(), tag + ": outside trigger keeps the live webpage visible")
					check(main._video_control_tap.is_empty() and main._grab.is_empty(), tag + ": no deferred menu dismissal or picture grab")
					if mode == "cinema" and not toolbar:
						# A page on the cinema's screen with its rows away: the press brings them back.
						check(host.toolbar_shown and host.surface == surface and host.page_layout() == layout and platform.actions == actions
							and platform.pointers.size() == pointer_count, tag + ": a missed trigger only brings the hidden rows back")
						host.toolbar_shown = false; host.refresh(); browser.next_poll = 0; browser.tick()
						continue
					browser.next_poll = 0; browser.tick()
					check(host._buttons_generation == generation and host.surface == surface and host.page_layout() == layout,
						tag + ": native polling never has to reopen or rebuild the window")
					check(platform.actions == actions and platform.browser_commands == commands and platform.pointers.size() == pointer_count,
						tag + ": missed trigger sends no page or session commands")
					# Clicking the page must still reach the same source coordinates afterwards.
					var uv := Vector2(0.31, 0.28)
					main.rays[hand] = [layout.pose * Vector3((uv.x - 0.5) * layout.size.x, (0.5 - uv.y) * layout.size.y, 0.4), -layout.pose.basis.z]
					trigger(main, hand)
					check(platform.pointers.size() == pointer_count + 2 and platform.pointers.back()[0] == "up"
						and Vector2(platform.pointers.back()[1], platform.pointers.back()[2]).distance_to(uv) < 0.001,
						tag + ": the next webpage trigger still completes down/up at the selected point")
					check(browser.hand.is_empty(), tag + ": release clears webpage pointer ownership")
	main.photo_active = false
	for mode in ["floating", "cinema"]:
		host.set_mode(mode); host.refresh()
		browser.next_poll = 0; browser.tick()
		for button in ["trigger_click", "ax_button"]:
			touch_slop(main, host, platform, mode + "/" + button, button)
		a_button_scope(main, host, platform, mode)
	browser.close(); menu.free(); platform.free(); video.free(); photo.free(); main.free(); await process_frame
	print("Browser trigger routing: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
