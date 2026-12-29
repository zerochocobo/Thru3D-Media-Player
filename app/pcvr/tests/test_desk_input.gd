extends SceneTree
## The PC's own mouse and keyboard, through the window's real event path: taking and giving back the
## mouse, what the buttons, wheel and keys do, typing, and the mapping page. DESK_SHOTS=<folder> also
## saves the mapping page of both layouts in every language.
const Keys := preload("res://pcvr/desk_keys.gd")
const Desk := preload("res://pcvr/desk_input.gd")
const I18n := preload("res://scripts/i18n.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const CONFIG := "user://pcvr-desk-test.cfg"

class Host extends "res://pcvr/main.gd":
	var focused := true
	var present := true
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return focused
	func _head_pose() -> Variant: return Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	func _head_tracked() -> bool: return true
	func _pc_present() -> bool: return present

## The test's window stays behind, and the pointer of whoever sits here stays theirs.
class Bench extends "res://pcvr/desk_input.gd":
	var front := true
	var taken := false
	var down := false
	func in_front() -> bool: return front
	func pressing() -> bool: return down
	func capture(on: bool) -> void: taken = on

var passed := 0
var failures := 0
var app: Host
var desk: Bench

func check(value: bool, label: String) -> void:
	if value: passed += 1
	else:
		failures += 1
		push_error("PCVR_TEST " + label)

func _initialize() -> void: run.call_deferred()

func key(code: Key, down: bool = true, point: int = 0, alt: bool = false, ctrl: bool = false) -> void:
	var event := InputEventKey.new()
	event.keycode = code; event.pressed = down; event.unicode = point; event.alt_pressed = alt; event.ctrl_pressed = ctrl
	root.push_input(event)

func button(index: MouseButton, down: bool, factor: float = 1.0) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = index; event.pressed = down; event.factor = factor; event.position = Vector2(40, 40)
	root.push_input(event)

func motion(x: float, y: float) -> void:
	var event := InputEventMouseMotion.new()
	event.relative = Vector2(x, y); event.screen_relative = Vector2(x, y)
	root.push_input(event)

func last() -> Dictionary:
	return app.controller_diagnostics.recent.back() if not app.controller_diagnostics.recent.is_empty() else {}

func presses(input: String) -> int:
	return app.controller_diagnostics.recent.filter(func(row): return row.get("input") == input and row.get("pressed", false)).size()

func build(values: Dictionary = {}) -> void:
	var config := ConfigFile.new()
	config.set_value("ui", "language", "en"); config.set_value("appearance", "background", "dark")
	for id in values: config.set_value("pcvr", id, values[id])
	config.save(CONFIG)
	app = Host.new(); app.settings_path = CONFIG
	root.add_child(app); current_scene = app
	await process_frame
	# The same node with a stand-in for the window.
	app.desk.free()
	desk = Bench.new(app)
	app.desk = desk; app.recent_menu.controls_page.desk = desk
	app.add_child(desk)
	app.display.preview = false

func run() -> void:
	model()
	await build()
	await taking()
	keyboard()
	await typing()
	await page()
	await choices()
	if not OS.get_environment("DESK_SHOTS").is_empty(): await shots(OS.get_environment("DESK_SHOTS"))
	app.queue_free(); await process_frame
	await from_the_start()
	print("PCVR_DESK_INPUT passed=", passed, " failed=", failures)
	app.queue_free()
	await process_frame
	quit(1 if failures else 0)

func model() -> void:
	var map := Keys.new()
	var kinds := {}
	for slot in Keys.slots():
		for source in map.sources(slot): kinds[source.get_slice(":", 0)] = true
	check(kinds.keys().all(func(kind): return kind in ["key", "mouse", "wheel"]), "Only this PC's keys, mouse and wheel stand in: " + str(kinds.keys()))
	check(map.slot_for("key:%d" % KEY_MEDIAPLAY) == map.slot_for("key:%d" % KEY_SPACE), "The media key plays and pauses")
	check(map.connected("keyboard") and map.connected("mouse") and not map.connected("gamepad"), "A keyboard and a mouse are here, a gamepad is not looked for")
	# A mapping brought along from a headset keeps its pad entries without acting on them.
	map.restore({"right_hand/ax_button": ["joy:0", "key:%d" % KEY_K]}, true)
	check(map.sources("right_hand/ax_button") == ["key:%d" % KEY_K], "A pad in a saved mapping stays out")

func taking() -> void:
	var pointer: RefCounted = app.mouse_pointer
	check(desk.speed == 100.0 and not desk.at_start and not desk.held, "The mouse is left alone until it is asked for")
	motion(100, 0); button(MOUSE_BUTTON_RIGHT, true); button(MOUSE_BUTTON_RIGHT, false); button(MOUSE_BUTTON_WHEEL_UP, true)
	for i in 3: await process_frame
	check(not desk.taken and not pointer.owning and app.external_input.held.is_empty(), "Moving over the window, a right click and the wheel do nothing yet")
	desk.front = false
	button(MOUSE_BUTTON_LEFT, true); button(MOUSE_BUTTON_LEFT, false)
	check(not desk.held, "A window behind others takes nothing")
	desk.front = true
	app.controller_diagnostics.clear()
	button(MOUSE_BUTTON_LEFT, true)
	check(desk.held and desk.taken and pointer.owning, "A click on the window takes the mouse and shows its dot")
	button(MOUSE_BUTTON_LEFT, false)
	check(presses("trigger_click") == 0 and app.external_input.held.is_empty(), "That click presses nothing in the player")
	var before: float = pointer._yaw
	motion(100, 0)
	check(is_equal_approx(rad_to_deg(before - pointer._yaw), 5.0), "A hundred counts to the right turn the ray five degrees")
	app._on_setting_changed(Desk.SPEED, 50)
	before = pointer._yaw
	motion(-100, 0)
	check(is_equal_approx(rad_to_deg(pointer._yaw - before), 2.5), "Half the speed turns it half as far")
	var ray: Variant = app._ray("right_hand")
	check(ray is Array and ray[1].is_equal_approx(pointer.direction()), "The right hand aims with the mouse")
	button(MOUSE_BUTTON_LEFT, true)
	check(last().get("input") == "trigger_click" and last().get("hand") == "right_hand" and last().get("pressed"), "The left button pulls the trigger")
	button(MOUSE_BUTTON_LEFT, false)
	check(last().get("input") == "trigger_click" and not last().get("pressed"), "and lets it go")
	button(MOUSE_BUTTON_RIGHT, true)
	check(last().get("input") == "grip_click" and last().get("pressed"), "The right button grips")
	button(MOUSE_BUTTON_RIGHT, false)
	button(MOUSE_BUTTON_WHEEL_UP, true, 0.0); button(MOUSE_BUTTON_WHEEL_UP, false, 0.0)
	check(app.external_input.stick("right_hand") == Vector2(0, 1), "The wheel holds the right stick up")
	button(MOUSE_BUTTON_WHEEL_DOWN, true)
	check(app.external_input.stick("right_hand") == Vector2(0, -1), "and down")
	app.external_input.expire_wheels(Time.get_ticks_msec() + 1000)
	app._on_setting_changed("external_bindings", {"right_hand/primary_click": ["mouse:4"]})
	button(MOUSE_BUTTON_MIDDLE, true); button(MOUSE_BUTTON_MIDDLE, false)
	check(presses("primary_click") == 1, "The middle button does what it is given")
	app._on_setting_changed("external_bindings", {})
	# A real controller's button takes over; the next move brings the mouse back.
	app._on_controller_button("ax_button", "left_hand"); app._on_controller_release("ax_button", "left_hand")
	check(not pointer.owning and desk.held, "A controller's button hands aiming back to it")
	motion(4, 0)
	check(pointer.owning, "The mouse takes over again when it moves")
	# Alt+Tab with the button down.
	button(MOUSE_BUTTON_LEFT, true)
	desk.front = false
	await process_frame
	check(not desk.held and not desk.taken and not desk.wanted and not pointer.owning, "Leaving the window gives the mouse back")
	check(app.external_input.held.is_empty() and last().get("input") == "trigger_click" and not last().get("pressed"), "and lets go of what was held")
	desk.front = true
	for i in 3: await process_frame
	button(MOUSE_BUTTON_LEFT, false)
	check(not desk.held, "Coming back alone does not take it again")
	# The headset is put down or SteamVR's own panel opens.
	button(MOUSE_BUTTON_LEFT, true); button(MOUSE_BUTTON_LEFT, false)
	app.present = false
	await process_frame
	check(not desk.taken and desk.wanted, "Without the headset on, the desktop has its pointer")
	app.present = true
	await process_frame
	check(desk.taken, "and the mouse returns with it")
	app.focused = false
	button(MOUSE_BUTTON_LEFT, true)
	await process_frame
	check(not desk.taken and app.external_input.held.is_empty(), "The same while another VR program has the input")
	app.focused = true
	desk.front = false
	await process_frame
	desk.front = true
	await process_frame

func keyboard() -> void:
	app.controller_diagnostics.clear()
	key(KEY_SPACE)
	check(last().get("input") == "ax_button" and last().get("pressed") and last().get("route") not in ["blocked.not_focused", "blocked.hand_tracking_owns_input", "blocked.hand_lock", ""], "Space presses A without a click on the window: " + str(last().get("route")))
	key(KEY_SPACE, false)
	key(KEY_ENTER); key(KEY_ENTER, false)
	check(presses("trigger_click") == 1, "Enter pulls the trigger")
	key(KEY_ESCAPE); key(KEY_ESCAPE, false)
	check(presses("by_button") == 1, "Escape goes back")
	key(KEY_UP)
	check(app._stick(app.left_controller) == Vector2(0, 1), "The arrows hold a stick")
	key(KEY_UP, false)
	check(app._stick(app.left_controller) == Vector2.ZERO, "until they are let go")
	app.controller_diagnostics.clear()
	key(KEY_TAB, true, 0, true); key(KEY_TAB, false, 0, true)
	key(KEY_SPACE, true, 32, false, true); key(KEY_SPACE, false, 32, false, true)
	check(presses("menu_button") == 0 and presses("ax_button") == 0 and app.external_input.held.is_empty(), "Alt+Tab and Ctrl+Space belong to Windows")
	app.present = false
	key(KEY_SPACE); key(KEY_SPACE, false)
	check(presses("ax_button") == 0, "With the headset off, keys do nothing")
	app.present = true
	# A gamepad, which streaming software may make out of the headset's controllers.
	var pad := InputEventJoypadButton.new(); pad.button_index = JOY_BUTTON_A; pad.pressed = true
	root.push_input(pad)
	var axis := InputEventJoypadMotion.new(); axis.axis = JOY_AXIS_TRIGGER_RIGHT; axis.axis_value = 1.0
	root.push_input(axis)
	check(presses("ax_button") == 0 and presses("trigger_click") == 0 and app.external_input.held.is_empty(), "A gamepad does nothing")

func typing() -> void:
	# A form's field: letters, Space and Backspace belong to the text.
	var text: RefCounted = app.recent_menu.system_text_input
	var live := []
	text.begin("smb_host", "", 64, func(value): live.append(value), func(_value): pass, Callable(), Callable())
	await process_frame
	check(text.custom and preload("res://scripts/chinese_input.gd").active(), "A field opens the keyboard inside the headset")
	app.controller_diagnostics.clear()
	for point in [97, 32, 98]: key(point - 32 if point > 32 else KEY_SPACE, true, point); key(point - 32 if point > 32 else KEY_SPACE, false, point)
	key(KEY_BACKSPACE); key(KEY_BACKSPACE, false)
	await process_frame
	check(not live.is_empty() and live.back().begins_with("a"), "Typing reaches the field: " + str(live))
	check(presses("ax_button") == 0 and presses("by_button") == 0 and text.active(), "and presses nothing in the player")
	text.cancel()
	await process_frame
	key(KEY_SPACE); key(KEY_SPACE, false)
	check(presses("ax_button") == 1, "Afterwards the keys work again")
	# A page's text box, with the browser as a page leaves it.
	var files: Variant = app.video.sources
	check(is_instance_valid(files) and "pc_windows" in files, "The page service is here")
	if not is_instance_valid(files) or not "pc_windows" in files: return
	var library: Node = app.recent_menu
	var web: RefCounted = files.pc_windows.current()
	var kept := [web.state, web.focused, web.active, web.menu_ref, library.section, library.visible]
	library.visible = true; library.section = library.Section.WEB; library.web_browser.opened = true
	web.menu_ref = weakref(library); web.focused = true; web.active = true
	web.state = web.state.merged({"keyboard_visible": false}, true)
	check(web.accepts_input() and not desk._typing(), "A page in front without a text box leaves the keys")
	app.controller_diagnostics.clear()
	key(KEY_SPACE, true, 32); key(KEY_SPACE, false, 32)
	check(presses("ax_button") == 1, "They are the player's there")
	web.state = web.state.merged({"keyboard_visible": true, "navigation": 1, "keyboard_epoch": 1}, true)
	app.controller_diagnostics.clear()
	for code in [KEY_SPACE, KEY_BACKSPACE, KEY_ENTER, KEY_TAB, KEY_UP]:
		key(code, true, 32 if code == KEY_SPACE else 0); key(code, false)
	check(presses("ax_button") + presses("by_button") + presses("trigger_click") + presses("menu_button") == 0 and app.external_input.held.is_empty(), "A page's text box keeps its keys")
	key(KEY_ESCAPE); key(KEY_ESCAPE, false)
	check(presses("by_button") == 1, "Escape still goes back")
	library.web_browser.opened = false
	web.state = kept[0]; web.focused = kept[1]; web.active = kept[2]; web.menu_ref = kept[3]
	library.section = kept[4]; library.visible = kept[5]

func open_page() -> RefCounted:
	var library: Node = app.recent_menu
	var page: RefCounted = library.controls_page
	library.visible = true
	library.section = library.Section.SETTINGS; library.settings_page = ""; library.tab = library.CONTROLS_TAB
	page.mode = page.MAPPING; library.scroll = 0.0
	library.refresh()
	return page

func shown(node: Node) -> String:
	var text := ""
	for part in node.find_children("*", "Label3D", true, false):
		if part.is_visible_in_tree(): text += part.text + "\n"
	return text

func page() -> void:
	var library: Node = app.recent_menu
	var page := open_page()
	await process_frame
	check(page.tabs() == [0, page.MAPPING] and library.rows.size() == 19, "The page lists the keys of this PC: %d" % library.rows.size())
	var text := shown(library)
	check(text.contains("Mouse speed") and text.contains("Use the mouse right after starting"), "The mouse's own settings stand above them")
	check(not text.contains("Gamepad") and not text.contains("D-pad"), "No gamepad is mentioned")
	var seen := {}
	while true:
		for button in library._buttons:
			if library._row_target(button.target) and button.node.visible: seen[library._first_line() + button.target - library.ROW_BASE] = true
		if library.scroll >= library._max_scroll(): break
		library.scroll = minf(library.scroll + 1.0, library._max_scroll()); library.refresh()
	check(seen.size() == 19, "Every row can be scrolled to: %d" % seen.size())
	library.scroll = 0.0; library.refresh()
	# Rebinding by key, then by the middle button.
	var row: int = -1
	for index in library.rows.size():
		if library.rows[index].slot == "right_hand/primary_click": row = index
	library.scroll = minf(row, library._max_scroll()); library.refresh()
	library._activate(library.ROW_BASE + row - library._first_line())
	check(page.capturing(), "A row waits for its key")
	key(KEY_F5); key(KEY_F5, false)
	check("key:%d" % KEY_F5 in app.external_input.sources("right_hand/primary_click"), "The key is taken: " + str(app.external_input.sources("right_hand/primary_click")))
	button(MOUSE_BUTTON_LEFT, true); button(MOUSE_BUTTON_LEFT, false)
	if page.capturing(): page.capture("key:%d" % KEY_F6)
	library._activate(library.ROW_BASE + row - library._first_line())
	button(MOUSE_BUTTON_MIDDLE, true); button(MOUSE_BUTTON_MIDDLE, false)
	check("mouse:4" in app.external_input.sources("right_hand/primary_click"), "So is the middle button: " + str(app.external_input.sources("right_hand/primary_click")))
	app._on_setting_changed("external_bindings", {})

func choices() -> void:
	var library: Node = app.recent_menu
	open_page()
	library.setting_changed.emit(Desk.SPEED, 200.0)
	library.setting_changed.emit(Desk.AT_START, true)
	var saved := ConfigFile.new(); saved.load(CONFIG)
	check(saved.get_value("pcvr", Desk.SPEED) == 200.0 and saved.get_value("pcvr", Desk.AT_START) == true, "Both choices are kept")
	check(desk.speed == 200.0 and desk.at_start, "and hold at once")
	library.setting_changed.emit(Desk.AT_START, false)
	library.setting_changed.emit(Desk.SPEED, 100.0)
	for value in [NAN, INF, "x", null, -5, 9999]: check(Desk.clean(value) >= 10.0 and Desk.clean(value) <= 300.0, "A broken value is not used: " + str(value))
	# The switch and the slider answer the ray like any other setting.
	library.refresh()
	var switch: Array = library._buttons.filter(func(button): return library.choices.targets.get(button.target, {}).get("key") == Desk.AT_START)
	check(not switch.is_empty(), "The switch is a control of its own")
	if not switch.is_empty():
		var centre: Vector3 = switch[0].node.global_position
		var origin: Vector3 = centre + switch[0].node.global_basis.z.normalized()
		library.press_pointer("right_hand", origin, (centre - origin).normalized(), true)
		library.release_pointer("right_hand", origin, (centre - origin).normalized(), true)
		check(desk.at_start, "Pressing it turns it on")
	app._on_setting_changed(Desk.AT_START, false)
	await process_frame

func from_the_start() -> void:
	await build({Desk.AT_START: true, Desk.SPEED: 150})
	check(desk.at_start and desk.speed == 150.0, "The choices are read at the next start")
	check(not desk.held, "Not in the first moment")
	await create_timer(0.6).timeout
	check(desk.held and desk.taken, "Then the mouse is here without a click")
	desk.front = false
	for i in 2: await process_frame
	check(not desk.taken, "Alt+Tab still gives it back")
	desk.front = true; desk.down = true
	await create_timer(0.6).timeout
	check(not desk.taken, "Coming back by its frame leaves the window to be moved")
	desk.down = false
	await create_timer(0.6).timeout
	check(desk.taken, "and then takes it")
	app.present = false
	for i in 2: await process_frame
	check(not desk.taken, "Never without the headset on")

func shots(folder: String) -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	root.size = Vector2i(1600, 1050)
	var camera := Camera3D.new(); camera.fov = 60; camera.cull_mask = 0xFFFFF
	app.add_child(camera)
	for layout in [Prefs.CLASSIC, Prefs.MODERN]:
		app._on_setting_changed(Prefs.LayoutKey, layout)
		for i in 3: await process_frame
		for language in I18n.ids():
			I18n.use(language)
			open_page()
			var library: Node3D = app.recent_menu
			camera.global_transform = library.global_transform.translated_local(Vector3(0, 0, 1.55))
			camera.make_current()
			for i in 6: await process_frame
			var picture := root.get_texture().get_image()
			picture.save_png(folder.path_join("%s-%s.png" % [layout, language]))
	I18n.use("en")
	camera.queue_free()
