extends SceneTree
## The in-app keyboard over a web page (user, 2027-01-01): it takes only the hands that aim at it, so
## the page can still be clicked, and a press made before it opened still ends on the page.
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Chinese := preload("res://scripts/chinese_input.gd")
const Trigger := preload("res://tests/test_web_browser_trigger.gd")
const Fixture := preload("res://tests/test_web_browser_panel.gd")
const RIGHT := "right_hand"
const LEFT := "left_hand"
const TRIGGER := "trigger_click"
const CENTRE := Vector2(0.5, 0.5)

class InputMain extends Main:
	var rays := {}
	func _ray(hand: String) -> Variant: return rays.get(hand)
	func _head_pose() -> Variant: return Transform3D.IDENTITY
	func _controller_allowed(_hand: String) -> bool: return true
	func _input_focused() -> bool: return true
	func _vr_passthrough_active() -> bool: return false

class Platform extends Fixture.Platform:
	var scrolls: Array = []
	func web_browser_pointer(action: String, x: float, y: float, scroll: float) -> void:
		if action == "scroll": scrolls.append(scroll)
		else: super(action, x, y, scroll)

var checks := 0
var failures: Array[String] = []
var main: InputMain
var browser: RefCounted
var host: Node3D
var platform: Platform
var epoch := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: run.call_deferred()

func frame() -> void:
	for hand in Main.ControllerBindings.HANDS: main._update_menu_pointer(hand)

func poll() -> void:
	browser.next_poll = 0; browser.tick()

## The page reports a field for typing (or none), as WebBrowser.kt does.
func field(editing: bool) -> void:
	if editing: epoch += 1
	platform.browser.merge({"editing": editing, "custom_keyboard": editing, "keyboard_epoch": epoch if editing else 0}, true)
	poll()

func open_keyboard() -> void:
	field(true)
	check(Chinese.active() and Chinese.popup.owner_id == "browser", "A field on the page opens the keyboard")
	# Below the page and nearer than it, beside every point this test clicks.
	var page: Dictionary = host.page_layout()
	Chinese.popup.global_transform = page.pose * Transform3D(Basis.from_scale(Vector3.ONE * 0.5), Vector3(0, -page.size.y * 0.5 - 0.6, 0.2))

func close_keyboard() -> void:
	field(false)
	check(not Chinese.active(), "Leaving the field closes the keyboard")

func page_ray(uv: Vector2) -> Array: return Trigger.page_ray(host, uv)

func key_ray(target: int) -> Array:
	var keyboard: Node3D = Chinese.popup
	var button: Dictionary = keyboard._buttons.filter(func(item): return item.target == target)[0]
	return [button.node.global_position + keyboard.global_basis.z.normalized() * 0.3, -keyboard.global_basis.z.normalized()]

func dot(node: Node3D, hand: String) -> bool:
	return node._pointers.has(hand) and node._pointers[hand].dot.is_visible_in_tree()

func pointers(from: int) -> Array: return platform.pointers.slice(from).map(func(event): return event[0])

func custom(from: int) -> Array:
	return platform.inputs.slice(from).filter(func(item): return item[0] == "custom").map(func(item): return JSON.parse_string(item[1]).command)

func press(mode: String, hand: String) -> void:
	if mode == "pinch": main._dispatch_hand_input({hand: {"pressed": true}})
	else: main._on_controller_button(TRIGGER, hand)

func release(mode: String, hand: String) -> void:
	if mode == "pinch": main._dispatch_hand_input({hand: {"released": true}})
	else: main._on_controller_release(TRIGGER, hand)

func opening_mid_press(mode: String, hand: String) -> void:
	var tag := mode + "/" + hand + ": "
	var start := platform.pointers.size()
	main.rays[hand] = page_ray(CENTRE); frame()
	press(mode, hand)
	check(pointers(start) == ["down"] or pointers(start).back() == "down", tag + "the press reaches the page")
	start = platform.pointers.size() - 1
	open_keyboard(); frame()
	check(dot(host, hand), tag + "the dot stays on the page while the press is held")
	release(mode, hand)
	check(pointers(start) == ["down", "up"], tag + "a press the keyboard opened under still ends on the page %s" % [pointers(start)])
	check(browser.hand.is_empty(), tag + "the page lets the hand go")
	# The same page can be clicked again at once, with the keyboard still up.
	start = platform.pointers.size()
	main.rays[hand] = page_ray(Vector2(0.3, 0.3)); frame()
	press(mode, hand); release(mode, hand)
	var sent := pointers(start).filter(func(name): return name != "move")
	check(sent == ["down", "up"] and Vector2(platform.pointers.back()[1], platform.pointers.back()[2]).distance_to(Vector2(0.3, 0.3)) < 0.01,
		tag + "a click beside the keyboard lands on the page %s" % [sent])
	check(Chinese.active(), tag + "clicking the page does not by itself close the keyboard")
	# The ray's dot follows the ray: on the page, then on the keyboard, and never on both.
	check(dot(host, hand) and not dot(Chinese.popup, hand), tag + "the dot is on the page only")
	main.rays[hand] = key_ray(Chinese.Keyboard.KEY); frame()
	check(not dot(host, hand) and dot(Chinese.popup, hand), tag + "the dot moves to the keyboard and leaves none behind")
	# Typing still types, and nothing of it reaches the page as a touch.
	start = platform.pointers.size()
	var typed := platform.inputs.size()
	press(mode, hand); release(mode, hand)
	check(custom(typed).size() == 1 and platform.pointers.size() == start, tag + "a key types once and does not touch the page")
	# The page takes the press, moves focus off the field and the keyboard closes before the release.
	main.rays[hand] = page_ray(Vector2(0.7, 0.3)); frame()
	start = platform.pointers.size()
	press(mode, hand); close_keyboard(); frame(); release(mode, hand)
	sent = pointers(start).filter(func(name): return name != "move")
	check(sent == ["down", "up"] and browser.hand.is_empty(), tag + "the keyboard closing under a press keeps the click %s" % [sent])
	main.rays.clear(); frame()

func drags(mode: String) -> void:
	open_keyboard()
	# A drag on the page that crosses the keyboard stays the page's.
	var start := platform.pointers.size()
	main.rays[RIGHT] = page_ray(CENTRE); frame(); press(mode, RIGHT)
	main.rays[RIGHT] = page_ray(Vector2(0.5, 0.8)); frame()
	main.rays[RIGHT] = key_ray(Chinese.Keyboard.KEY); frame()
	check(not "cancel" in pointers(start) and browser.hand == RIGHT, mode + ": a page drag crossing the keyboard is not dropped")
	var typed := platform.inputs.size()
	main.rays[RIGHT] = page_ray(Vector2(0.5, 0.7)); frame(); release(mode, RIGHT)
	check(pointers(start).back() == "up" and platform.inputs.size() == typed, mode + ": the drag ends on the page and types nothing")
	# The keyboard's own drag stays the keyboard's, over the page too.
	start = platform.pointers.size()
	main.rays[RIGHT] = key_ray(Chinese.Keyboard.MOVE); frame(); press(mode, RIGHT)
	check(Chinese.popup.has_pointer_capture(), mode + ": the keyboard's bar starts its move")
	# Turned on the spot, as a wrist does: a ray whose start jumps is a tracking error and drops the move.
	var aimed: Vector3 = host.page_layout().pose * Vector3(0.3, -0.2, 0)
	main.rays[RIGHT] = [main.rays[RIGHT][0], (aimed - main.rays[RIGHT][0]).normalized()]; frame()
	check(Chinese.popup.has_pointer_capture() and platform.pointers.size() == start, mode + ": moving the keyboard over the page does not touch it")
	# The other hand clicks the page meanwhile.
	main.rays[LEFT] = page_ray(Vector2(0.2, 0.2)); frame(); press(mode, LEFT); release(mode, LEFT)
	check(Chinese.popup.has_pointer_capture() and pointers(start).filter(func(name): return name != "move") == ["down", "up"],
		mode + ": each hand has its own target")
	release(mode, RIGHT)
	check(not Chinese.popup.has_pointer_capture(), mode + ": the keyboard's move ends on its release")
	main.rays.clear(); frame(); close_keyboard()

func losses() -> void:
	open_keyboard()
	var start := platform.pointers.size()
	main.rays[RIGHT] = page_ray(CENTRE); frame(); press("controller", RIGHT)
	main._cancel_pointer(RIGHT)
	check(pointers(start).back() == "cancel" and browser.hand.is_empty(), "Tracking loss cancels the page's press")
	main._on_controller_release(TRIGGER, RIGHT)
	start = platform.pointers.size()
	main._dispatch_hand_input({RIGHT: {"pressed": true}})
	main._dispatch_hand_input({RIGHT: {"cancelled": true}})
	check(pointers(start).back() == "cancel" and browser.hand.is_empty(), "A lost pinch cancels the page's press")
	# A on the page clicks it, as without the keyboard.
	start = platform.pointers.size()
	main._on_controller_button("ax_button", RIGHT); frame(); main._on_controller_release("ax_button", RIGHT)
	check(pointers(start).filter(func(name): return name != "move") == ["down", "up"], "A clicks the page beside the keyboard")
	main.rays[RIGHT] = key_ray(Chinese.Keyboard.KEY); frame()
	start = platform.pointers.size()
	main._on_controller_button("ax_button", RIGHT); main._on_controller_release("ax_button", RIGHT)
	check(platform.pointers.size() == start and Chinese.active(), "A on the keyboard does nothing")
	# Either stick scrolls the page its hand aims at; over the keyboard it does nothing.
	platform.scrolls.clear()
	main._process_stick_input(Vector2.ZERO, Vector2(0, -1), 0.1)
	check(platform.scrolls.is_empty(), "A stick over the keyboard scrolls nothing")
	main.rays[RIGHT] = page_ray(CENTRE); frame()
	main._process_stick_input(Vector2.ZERO, Vector2(0, -1), 0.1)
	check(platform.scrolls.size() == 1, "A stick over the page scrolls it")
	check(main.stick_controls.right_latched, "The stick never reaches playback")
	# Back still closes the keyboard only, wherever the ray is.
	var actions := platform.actions.size()
	main._on_controller_button("by_button", RIGHT); main._on_controller_release("by_button", RIGHT)
	check(not Chinese.active() and browser.active() and platform.actions.size() == actions, "B closes the keyboard, not the page")
	# A field that takes over keeps the keyboard where it is instead of bringing it back to the head.
	field(false); open_keyboard()
	var place: Transform3D = Chinese.popup.global_transform
	field(true)
	check(Chinese.active() and Chinese.popup.global_transform.is_equal_approx(place), "Another field keeps the keyboard in place")
	main.rays.clear(); frame(); close_keyboard()
	# With no keyboard, a dot left on the page when one opens for something else goes away.
	main.rays[RIGHT] = page_ray(CENTRE); frame()
	check(dot(host, RIGHT), "The page shows its dot")
	main._on_chinese_keyboard_opened()
	check(not dot(host, RIGHT), "A keyboard opening over the browser leaves no dot on the page")
	main.rays.clear(); frame()

func run() -> void:
	Chinese.android = true; Chinese.quest = true; Chinese.pico = false
	Chinese.I18n.use("zh"); Chinese.configure(true); Chinese.Keyboard.Pinyin.load_lexicon()
	main = InputMain.new()
	var video := Main.Video.new(); root.add_child(video); video.set_process(false); main.video = video
	var photo := Main.PhotoDisplay.new(); root.add_child(photo); photo.set_process(false); main.photo = photo
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	platform = Platform.new(); menu.attach_platform(platform); menu.toggle()
	var modern := "modern" in OS.get_cmdline_user_args()
	Menu.layout_prefs = preload("res://scripts/modern_ui/preferences.gd").new() # as main.gd does
	Menu.layout_prefs.layout = "modern" if modern else "classic"
	main.recent_menu = menu; menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	browser = menu.web_browser
	browser.open("https://example.test/search"); browser.tick(); poll()
	host = browser.windows[1]; host.set_process(false)
	check(menu._modern_finish() == modern and host._modern_finish() == modern, "The layout asked for is the one under test")
	Chinese.on_open = main._on_chinese_keyboard_opened
	Chinese.ensure(root).set_process(false)
	for mode in ["controller", "pinch"]:
		for hand in [RIGHT, LEFT]: opening_mid_press(mode, hand)
		drags(mode)
	losses()
	Chinese.on_open = Callable(); Chinese.configure(false)
	browser.close(); menu.free(); platform.free(); video.free(); photo.free(); main.free(); Chinese.popup.free()
	await process_frame
	print("Web keyboard clicks %s: %d checks, %d failures" % ["modern" if modern else "classic", checks, failures.size()])
	for failure in failures: push_error("FAIL: " + failure)
	quit(0 if failures.is_empty() else 1)
