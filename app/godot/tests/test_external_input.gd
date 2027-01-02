extends SceneTree
## External keyboard/gamepad mapping onto the standard controllers: the model, Main's routing
## without any tracked controller, and binding capture in Settings > Controls.
const External := preload("res://scripts/external_input.gd")
const Library := preload("res://scripts/library_menu.gd")
const Controls := preload("res://scripts/controls_page.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
var output := ProjectSettings.globalize_path("res://../../build/output/external-input-mapping")

class InputMain extends "res://scripts/main.gd":
	var focused := true
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	func _input_focused() -> bool: return focused
	func _head_tracked() -> bool: return true
	func _head_pose() -> Variant: return head

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: _run.call_deferred()

static func key(code: Key, pressed: bool = true, echo: bool = false) -> InputEventKey:
	var event := InputEventKey.new(); event.keycode = code; event.pressed = pressed; event.echo = echo
	return event

static func pad(index: JoyButton, pressed: bool = true) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new(); event.button_index = index; event.pressed = pressed
	return event

static func axis(index: JoyAxis, value: float) -> InputEventJoypadMotion:
	var event := InputEventJoypadMotion.new(); event.axis = index; event.axis_value = value
	return event

class KeyboardField extends RefCounted:
	var text := "name"
	var revision := 1
	func system_keyboard_draft() -> String:
		return JSON.stringify({"ready": true, "revision": revision, "text": text, "caret": text.length(), "anchor": text.length()})

## The system keyboard repeats the whole text as keys: they stop at main, before the key log, the bindings and the editor.
func _check_keyboard_replay(main: Node) -> void:
	var input: RefCounted = load("res://scripts/system_text_input.gd").new(main)
	var field := KeyboardField.new()
	input.draft_source = field
	input.begin("file_rename", "name", 100, func(_value): pass, func(_value): pass, Callable(), Callable(), true)
	input.editor.grab_focus()
	var back := key(KEY_BACKSPACE)
	check(not main._keyboard_replay(back), "Before the field has a text of its own a key is a key")
	field.text = "name2"; field.revision = 2
	var seen: int = main.controller_diagnostics.recent.size()
	check(main._keyboard_replay(back) and main._keyboard_replay(key(KEY_BACKSPACE, false)), "Then the replay stops at main")
	main.controller_diagnostics.replayed_key(back); main.controller_diagnostics.replayed_key(key(KEY_BACKSPACE, false))
	check(main.controller_diagnostics.external_seen.get("keyboard/replay/Backspace") == 1 and main.controller_diagnostics.recent.size() == seen, "and is counted, not logged")
	check(not main._keyboard_replay(key(KEY_ENTER)), "Enter is the viewer's own")
	main.external_input.held["key:1"] = "right_hand/by_button"
	check(not main._keyboard_replay(key(KEY_BACKSPACE, false)), "A release goes on while an external key holds a button")
	main.external_input.held.clear()
	input.cancel()
	check(not main._keyboard_replay(back), "Without a field open nothing is taken")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	model()
	await integration()
	await capture()
	print("External input: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: ", failure)
	quit(0 if failures.is_empty() else 1)

func model() -> void:
	var map := External.new()
	var slots := External.slots()
	check(slots.size() == 21 and "left_hand/menu_button" in slots and "right_hand/menu_button" not in slots, "Every standard input has one slot; only the left controller has a menu button")
	for slot in External.defaults():
		check(slot in slots, "Default names a real slot: " + slot)
		for source in External.defaults()[slot]: check(External.accepts(slot, source), "Default fits its slot: %s %s" % [slot, source])
	var all_defaults: Array = []
	for list in External.defaults().values(): all_defaults.append_array(list)
	check(all_defaults.size() == Array(all_defaults).reduce(func(seen, source): return seen if source in seen else seen + [source], []).size(), "No default source drives two slots")
	check(map.feed(key(KEY_SPACE)) == [{"slot": "right_hand/ax_button", "pressed": true}], "Space presses A")
	check(map.feed(key(KEY_SPACE, true, true)).is_empty(), "Key repeat is not another press")
	check(map.feed(key(KEY_SPACE, false)) == [{"slot": "right_hand/ax_button", "pressed": false}], "Releasing Space releases A")
	check(map.feed(key(KEY_K)).is_empty() and map.feed(key(KEY_K, false)).is_empty(), "An unmapped key stays with its normal handlers")
	check(map.feed(key(KEY_VOLUMEUP)).is_empty(), "Volume keys keep their system meaning")
	# Two sources on one slot: the slot is held until both let go.
	map.feed(pad(JOY_BUTTON_A)); map.feed(key(KEY_SPACE))
	check(map.held.values().count("right_hand/ax_button") == 2, "Gamepad A and Space both hold A")
	map.feed(pad(JOY_BUTTON_A, false))
	check(map.slot_held("right_hand/ax_button"), "Releasing one of two sources keeps A held")
	map.feed(key(KEY_SPACE, false))
	check(not map.slot_held("right_hand/ax_button"), "Releasing the second source releases A")
	# Trigger axis with hysteresis.
	var trigger: Array = []
	for value in [0.2, 0.7, 0.5, 0.45, 0.3, 0.9]: trigger.append_array(map.feed(axis(JOY_AXIS_TRIGGER_RIGHT, value)))
	check(trigger.map(func(change): return change.pressed) == [true, false, true], "RT presses at 0.6 and releases below 0.4: %s" % [trigger])
	map.feed(axis(JOY_AXIS_TRIGGER_RIGHT, 0.0))
	# Analog stick with Godot's down-positive Y turned into controller up-positive.
	map.feed(axis(JOY_AXIS_LEFT_X, 0.5)); map.feed(axis(JOY_AXIS_LEFT_Y, -0.8))
	check(map.stick("left_hand").is_equal_approx(Vector2(0.5, 0.8).limit_length(1.0)), "Left gamepad stick drives the left controller stick upward: %s" % map.stick("left_hand"))
	map.feed(axis(JOY_AXIS_LEFT_X, 0.05)); map.feed(axis(JOY_AXIS_LEFT_Y, -0.05))
	check(map.stick("left_hand") == Vector2.ZERO, "A resting stick inside the dead zone is centred")
	map.feed(key(KEY_RIGHT))
	check(map.stick("right_hand") == Vector2.RIGHT, "Right arrow holds the right stick to the right")
	map.feed(key(KEY_RIGHT, false))
	check(map.stick("right_hand") == Vector2.ZERO, "Releasing the arrow centres the stick")
	check(map.feed_android(85, true) == [{"slot": "right_hand/ax_button", "pressed": true}] and map.feed_android(85, false).size() == 1, "Android media play/pause presses A")
	check(map.feed_android(1001, true) == [{"slot": "right_hand/trigger_click", "pressed": true}], "PICO head control key presses the right trigger")
	map.feed_android(1001, false)
	check(map.feed_android(24, true).is_empty(), "Android keys Godot can name are not doubled")
	# Assigning moves a source; restore filters invalid data.
	check(map.assign("left_hand/ax_button", "key:%d" % KEY_SPACE), "Space can move to X")
	check(map.slot_for("key:%d" % KEY_SPACE) == "left_hand/ax_button" and "key:%d" % KEY_SPACE not in map.sources("right_hand/ax_button"), "A source drives only its new slot")
	check(not map.assign("left_hand/stick", "key:%d" % KEY_Q) and not map.assign("left_hand/ax_button", "stick:right"), "Sticks bind only to stick slots")
	map.clear("right_hand/by_button")
	check(map.sources("right_hand/by_button").is_empty() and map.feed(key(KEY_ESCAPE)).is_empty(), "A cleared slot ignores its former keys")
	var restored := External.new(); restored.restore(map.snapshot())
	check(restored.snapshot() == map.snapshot(), "Mappings survive a settings reload")
	restored.restore({"left_hand/ax_button": ["key:1", 3, "stick:left", "key:1"], "bogus": ["key:2"], "right_hand/stick": "x"})
	check(restored.snapshot() == {"left_hand/ax_button": ["key:1"]}, "Corrupt saved mappings are filtered: %s" % [restored.snapshot()])
	map.restore_all()
	check(map.snapshot().is_empty() and map.slot_for("key:%d" % KEY_SPACE) == "right_hand/ax_button", "Restore defaults")
	check(map.capture_source(key(KEY_VOLUMEDOWN)).is_empty() and map.capture_source(key(KEY_F5)) == "key:%d" % KEY_F5, "Capture names usable keys only")
	check(map.capture_source(axis(JOY_AXIS_RIGHT_Y, 0.8)) == "stick:right" and map.capture_source(axis(JOY_AXIS_TRIGGER_LEFT, 0.9)) == "axis:%d+" % JOY_AXIS_TRIGGER_LEFT, "Capture names sticks and trigger axes")
	# Connected devices, as the Android probe reports them on the Quest 2 (11-18 keyboard run).
	var devices := External.new()
	check(not devices.note_device({"kind": "device", "event": "present", "device": 5, "source": ["joystick", "mouse", "rotary"], "external": false, "virtual": false, "keyboard": "non_alphabetic"}), "The headset's own controllers are not an external device")
	check(not devices.note_device({"kind": "device", "event": "present", "device": -1, "source": ["keyboard", "dpad"], "external": false, "virtual": true, "keyboard": "alphabetic"}), "adb's virtual keyboard does not count")
	check(not devices.connected("keyboard") and not devices.connected("gamepad"), "Nothing connected at first")
	check(devices.note_device({"kind": "device", "event": "added", "device": 7, "source": ["keyboard", "stylus"], "external": true, "virtual": false, "keyboard": "alphabetic"}) and devices.connected("keyboard") and not devices.connected("gamepad"), "A Bluetooth keyboard lights the keyboard state")
	check(not devices.note_device({"kind": "device", "event": "changed", "device": 7, "source": ["keyboard", "stylus"], "external": true, "virtual": false, "keyboard": "alphabetic"}), "A changed record keeps the state")
	check(devices.note_device({"kind": "device", "event": "added", "device": 9, "source": ["keyboard", "gamepad", "joystick"], "external": true, "virtual": false, "keyboard": "non_alphabetic"}) and devices.connected("gamepad"), "A gamepad lights the gamepad state without counting as a keyboard")
	check(devices.note_device({"kind": "device", "event": "removed", "device": 7}) and not devices.connected("keyboard") and devices.connected("gamepad"), "Removing the keyboard dims only the keyboard")
	check(External.source_name("joy:%d" % JOY_BUTTON_DPAD_UP).ends_with("▲") and External.source_name("key:%d" % KEY_SPACE) == "Space", "Readable source names")
	# Mice, as the Quest 3 probe reported a Bluetooth mouse on 12-04 (device 8).
	check(not devices.connected("mouse"), "The controllers' own mouse source is not an external mouse")
	check(devices.note_device({"kind": "device", "event": "added", "device": 8, "source": ["mouse"], "external": true, "virtual": false, "keyboard": "none"}) and devices.connected("mouse"), "A Bluetooth mouse lights the mouse state")
	check(not devices.note_device({"kind": "device", "event": "changed", "device": 8, "source": ["keyboard", "mouse", "stylus"], "external": true, "virtual": false, "keyboard": "non_alphabetic"}) and not devices.connected("keyboard"), "Its extra key source does not make it a keyboard")
	check(devices.note_device({"kind": "device", "event": "removed", "device": 8}) and not devices.connected("mouse"), "Removing the mouse dims the mouse state")
	var mouse := External.new()
	check(mouse.feed_mouse(8, 1) == [{"slot": "right_hand/trigger_click", "pressed": true}], "The left mouse button presses the right trigger")
	check(mouse.feed_mouse(8, 1).is_empty(), "A repeated button mask is not another press")
	var pressed: Array = []
	check(mouse.feed_mouse(8, 3, pressed) == [{"slot": "right_hand/grip_click", "pressed": true}] and pressed == ["mouse:2"], "Right click adds the default grip")
	check(mouse.feed_mouse(8, 0).map(func(change): return change.pressed) == [false, false], "Both mouse buttons release")
	mouse.restore({"left_hand/menu_button": ["mouse:2"]})
	check(mouse.slot_for("mouse:2") == "left_hand/menu_button" and "mouse:2" not in mouse.sources("right_hand/grip_click"), "Previously reassigned right click wins over the new default")
	mouse.restore({"right_hand/grip_click": []})
	check(mouse.slot_for("mouse:2").is_empty(), "Explicitly clearing grip still works")
	mouse.restore_all()
	check(mouse.assign("right_hand/grip_click", "mouse:2") and mouse.feed_mouse(8, 2).size() == 1, "An explicit right click binding still works")
	mouse.feed_mouse(8, 0)
	check(mouse.feed_mouse(8, 4).is_empty() and mouse.feed_mouse(8, 0).is_empty(), "The middle button is unbound by default")
	check(mouse.assign("left_hand/ax_button", "mouse:4") and mouse.feed_mouse(8, 4) == [{"slot": "left_hand/ax_button", "pressed": true}], "A mouse button can be bound like a key")
	check(not mouse.assign("left_hand/stick", "mouse:1"), "Mouse buttons do not bind to sticks")
	# The wheel: each notch holds the right stick up or down briefly, like a flick.
	var wheel := External.new()
	wheel.restore({"right_hand/stick_right": ["wheel:up"], "left_hand/ax_button": ["wheel:down"]}, true)
	check(wheel.slot_for("wheel:up") == "right_hand/stick_right" and wheel.slot_for("wheel:down") == "left_hand/ax_button", "Saved wheel bindings win even when the default slot comes first")
	check(wheel.sources("right_hand/stick_up") == ["joy:%d" % JOY_BUTTON_DPAD_UP] and wheel.sources("right_hand/stick_down") == ["joy:%d" % JOY_BUTTON_DPAD_DOWN], "Moving the wheel preserves both D-pad directions")
	wheel.restore({"right_hand/stick_up": []}, true)
	check(wheel.feed_wheel(1, 0, 0).is_empty() and wheel.slot_for("wheel:down") == "right_hand/stick_down", "An explicitly cleared direction stays cleared independently")
	var old_row := {"right_hand/stick_up": ["joy:%d" % JOY_BUTTON_DPAD_UP, "key:%d" % KEY_UP]}
	wheel.restore(old_row, true)
	check(wheel.sources("right_hand/stick_up") == old_row["right_hand/stick_up"] + ["wheel:up"], "A keyboard added before wheel defaults does not hide the wheel")
	wheel.restore(old_row.merged({"left_hand/ax_button": ["wheel:up"]}), true)
	check(wheel.sources("right_hand/stick_up") == old_row["right_hand/stick_up"], "A keyboard row does not take a previously assigned wheel")
	wheel.restore(old_row)
	check(wheel.slot_for("wheel:up").is_empty(), "Removing the wheel after the upgrade sticks across reload")
	wheel.restore_all()
	var turned: Array = []
	check(wheel.feed_wheel(1.0, 0.0, 1000, turned) == [{"slot": "right_hand/stick_up", "pressed": true}] and turned == ["wheel:up"] and wheel.stick("right_hand") == Vector2(0, 1), "A wheel notch away from the user holds the right stick up")
	check(wheel.expire_wheels(1100).is_empty() and wheel.stick("right_hand") == Vector2(0, 1), "The hold lasts past the frame")
	wheel.feed_wheel(1.0, 0.0, 1100)
	check(wheel.expire_wheels(1200).is_empty() and wheel.stick("right_hand") == Vector2(0, 1), "Quick notches keep the stick held")
	check(wheel.expire_wheels(1250) == [{"slot": "right_hand/stick_up", "pressed": false}] and wheel.stick("right_hand") == Vector2.ZERO, "Then it returns to centre")
	wheel.feed_wheel(-1.0, 0.0, 2000)
	check(wheel.stick("right_hand") == Vector2(0, -1), "A notch towards the user holds the stick down")
	wheel.feed_wheel(1.0, 0.0, 2040)
	check(wheel.stick("right_hand") == Vector2(0, 1) and wheel.expire_wheels(2150).is_empty(), "Reversing quickly changes direction immediately and cancels the old expiry")
	wheel.expire_wheels(3000)
	check(wheel.assign("right_hand/trigger_click", "wheel:down") and wheel.feed_wheel(-1.0, 0.0, 4000) == [{"slot": "right_hand/trigger_click", "pressed": true}] and wheel.expire_wheels(4200).size() == 1, "A wheel direction can bind to a button as a click")
	check(wheel.feed_wheel(0.0, 1.0, 5000).is_empty() and "wheel:down" not in wheel.sources("right_hand/stick_down"), "Tilting sideways is unbound by default; the moved source left its old slot")
	check(External.source_name("wheel:up").ends_with(I18n.t("Scroll up")), "Readable wheel names")
	check(External.source_name("mouse:1") == I18n.t("Mouse") + " " + I18n.t("Left button") and External.source_name("mouse:16").ends_with(I18n.t("Forward button")), "Readable mouse button names")

func integration() -> void:
	var config := ConfigFile.new()
	config.set_value("ui", "language", "en"); config.set_value("appearance", "background", "dark")
	config.set_value("input", "external_bindings", {"left_hand/stick_up": [], "left_hand/stick_down": [],
		"right_hand/stick_up": ["joy:%d" % JOY_BUTTON_DPAD_UP, "key:%d" % KEY_UP],
		"right_hand/stick_down": ["joy:%d" % JOY_BUTTON_DPAD_DOWN, "key:%d" % KEY_DOWN]})
	config.save(output.path_join("settings.cfg"))
	var viewport := SubViewport.new(); viewport.own_world_3d = true; root.add_child(viewport)
	var main := InputMain.new(); main.settings_path = output.path_join("settings.cfg")
	viewport.add_child(main)
	main.set_process(false); main.video.set_process(false); main.photo.set_process(false); main.report_timer.stop()
	await process_frame
	# No XR controller is tracked at all: external keys still reach the controller routing.
	main.controller_diagnostics.clear()
	main._apply_external(main.external_input.feed(key(KEY_SPACE)))
	var press: Dictionary = main.controller_diagnostics.recent.back() if not main.controller_diagnostics.recent.is_empty() else {}
	check(press.get("input") == "ax_button" and press.get("hand") == "right_hand" and press.get("pressed") == true, "Space reaches the right A routing")
	# Past the controller gates; with no video playing, play itself reports no_active_video.
	check(str(press.get("route", "")) not in ["blocked.not_focused", "blocked.hand_tracking_owns_input", "blocked.hand_lock", "ignored.invalid_hand", ""], "No tracked controller is required: %s" % press.get("route"))
	check(not main._external_press, "The external flag never outlives its call")
	main._apply_external(main.external_input.feed(key(KEY_SPACE, false)))
	check(main.controller_diagnostics.recent.back().get("pressed") == false, "Space release reaches the A release routing")
	main.focused = false
	main._apply_external(main.external_input.feed(key(KEY_SPACE)))
	check(str(main.controller_diagnostics.recent.back().get("route")).begins_with("blocked.not_focused"), "An unfocused app ignores external keys like controllers")
	main._release_external()
	check(main.external_input.held.is_empty() and main.controller_diagnostics.recent.back().get("pressed") == false, "Pause releases every held external input")
	main.focused = true
	_check_keyboard_replay(main)
	main.external_input.feed(key(KEY_UP))
	check(main._stick(main.right_controller) == Vector2(0, 1) and main.external_input.slot_for("wheel:up") == "right_hand/stick_up"
		and main.external_input.slot_for("wheel:down") == "right_hand/stick_down", "Existing right-hand arrow keys and both wheel directions work together at startup")
	main.external_input.restore_all()
	main.external_input.feed(key(KEY_UP))
	check(main._stick(main.left_controller) == Vector2(0, 1), "Up arrow drives the left stick without a tracked controller")
	main.external_input.feed(key(KEY_UP, false))
	main.focused = false
	main.external_input.feed(key(KEY_UP))
	check(main._stick(main.left_controller) == Vector2.ZERO, "An unfocused app ignores external sticks")
	main.external_input.release_all()
	main.focused = true
	# The system IME types into a focused engine editor as key events; mapping must leave them alone.
	check(not main._text_editor_focused(), "No text editor is focused before a system input session")
	main.recent_menu.system_text_input.begin("web_home", "https://example.com", 4096, func(_v): pass, func(_v): pass, Callable(), Callable(), true)
	await process_frame; await process_frame
	check(main._text_editor_focused(), "A system input session focuses its engine editor, so typed keys skip the mapping")
	main.recent_menu.system_text_input.cancel("web_home")
	await process_frame
	check(not main._text_editor_focused(), "Ending the session returns keys to the mapping")
	await head_pointer(main)
	mouse_cursor(main)
	xr_mouse_cursor(main)
	await mouse_panels(main)
	wheel_routing(main)
	main._on_setting_changed("external_bindings", {"left_hand/ax_button": ["key:%d" % KEY_SPACE]})
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	check(saved.get_value("input", "wheel_defaults", false), "Saved mappings no longer need legacy wheel defaults")
	check(saved.get_value("input", "external_bindings", {}) == {"left_hand/ax_button": ["key:%d" % KEY_SPACE]}, "Mappings persist in the player settings")
	check(main.external_input.slot_for("key:%d" % KEY_SPACE) == "left_hand/ax_button", "Saved mappings drive input immediately")
	viewport.queue_free()
	await process_frame

func head_pointer(main: Node) -> void:
	main.display.preview = false
	main._external_used_ms = -main.HEAD_POINTER_IDLE_MS
	check(main._ray("right_hand") == null and not main._head_rays.get("right_hand", true), "No head pointer before any external input")
	main._external_used_ms = Time.get_ticks_msec()
	var ray: Variant = main._ray("right_hand")
	check(ray is Array and ray[0] == Vector3(0, 1.6, 0) and ray[1].is_equal_approx(Vector3.FORWARD) and main._head_rays.right_hand, "Recent external input aims the right hand from the view centre")
	check(main._ray("left_hand") == null and not main._head_rays.left_hand, "Only one head pointer is drawn")
	# The trigger that transfers the pad may still be held when Android takes over.
	var pc: Node = main.pc_desktop
	var ext: RefCounted = main.external_input
	ext.feed(axis(JOY_AXIS_TRIGGER_RIGHT,.9))
	ext.feed(axis(JOY_AXIS_RIGHT_Y,.8))
	ext.feed(pad(JOY_BUTTON_A))
	ext.feed(key(KEY_SPACE))
	pc.active = true
	pc.state = "live"
	pc._pad_status(pc.Pad.WAITING,100)
	check(ext.held.size()==1 and ext.slot_held("right_hand/ax_button") and ext.stick("right_hand")==Vector2.ZERO,
		"Handoff clears pad axes and buttons but preserves a keyboard binding on the same slot")
	check(pc.consumes_gamepad(pad(JOY_BUTTON_A)) and pc.consumes_gamepad(axis(JOY_AXIS_RIGHT_X,.9))
		and not pc.consumes_gamepad(key(KEY_SPACE)), "No second gamepad route through Godot while switching")
	pc._pad_status(pc.Pad.REMOTE,110)
	check(not main._head_pointer_active() and main._ray("right_hand")==null, "No head mouse while the PC owns the pad")
	pc._pad_status(pc.Pad.LOCAL,120)
	check(main._head_pointer_active() and not pc.consumes_gamepad(pad(JOY_BUTTON_A)), "Controller return restores local aiming")
	check(not ext.feed(axis(JOY_AXIS_TRIGGER_RIGHT,.9)).is_empty(),"First trigger after handoff is not stuck")
	ext.release_all()
	pc.dismiss()
	pc.active = false
	pc.state = ""
	main._external_used_ms = Time.get_ticks_msec() - main.HEAD_POINTER_IDLE_MS - 1
	check(main._ray("right_hand") == null, "The head pointer ends after the external input has been idle")
	main._external_used_ms = Time.get_ticks_msec()
	main.focused = false
	check(main._ray("right_hand") == null, "An unfocused app has no head pointer")
	main.focused = true
	# Either trigger clicks where the head pointer aims; its release follows the press.
	main.controller_diagnostics.clear()
	main._apply_external(main.external_input.feed(axis(JOY_AXIS_TRIGGER_LEFT, 0.9)))
	var press: Dictionary = main.controller_diagnostics.recent.back()
	check(press.input == "trigger_click" and press.hand == "right_hand" and press.pressed, "LT clicks with the head pointer")
	main._external_used_ms = -main.HEAD_POINTER_IDLE_MS
	main._apply_external(main.external_input.feed(axis(JOY_AXIS_TRIGGER_LEFT, 0.0)))
	var release: Dictionary = main.controller_diagnostics.recent.back()
	check(release.input == "trigger_click" and release.hand == "right_hand" and not release.pressed, "The LT release reaches the hand that saw the press")
	main._external_used_ms = Time.get_ticks_msec()
	main._on_controller_button("ax_button", "left_hand")
	check(not main._head_pointer_active(), "A real controller click hands aiming back to the controllers")
	main._on_controller_release("ax_button", "left_hand")
	# Menus draw the head pointer as a reticle: no beam, a dot at the menu's depth on a miss.
	var library := Library.new(); root.add_child(library); library.set_process(false)
	library.visible = true; library.global_position = Vector3(0, 1.6, -2)
	library.head_pointers["right_hand"] = true
	library.update_pointer("right_hand", Vector3(0, 1.6, 0), Vector3(1, 0, 0), true)
	var pointer: Dictionary = library._pointer("right_hand")
	check(not pointer.line.visible and pointer.dot.visible, "A head pointer shows a dot, not a beam")
	check(is_equal_approx(pointer.dot.global_position.distance_to(Vector3(0, 1.6, 0)), 2.0), "A missed head pointer stays at the menu's depth: %s" % pointer.dot.global_position)
	library.head_pointers["right_hand"] = false
	library.update_pointer("right_hand", Vector3(0, 1.6, 0), Vector3(1, 0, 0), true)
	check(pointer.line.visible and not pointer.dot.visible, "A controller ray keeps its beam and shows no dot on a miss")
	library.queue_free()
	await head_fading()
	main.display.preview = true
	await process_frame

func mouse_message(main: Node, data: Dictionary) -> void:
	data["layer"] = "android"; data["device"] = 8
	main._on_external_input(JSON.stringify(data))

func wheel_routing(main: Node) -> void:
	var library: Node = main.recent_menu
	main.player_menu.dismiss()
	main.video.local_uri = "file:///wheel.mp4"
	main.video.geometry = main.Geometry.Geometry.FLAT
	library.visible = true
	library.section = Library.Section.LOCAL
	library._local_stack = [{"id": "internal", "title": "Internal", "path": "/sdcard"}]
	var entries := []
	for i in 64: entries.append({"title": "Video_%02d.mp4" % i, "uri": "file:///sdcard/Video_%02d.mp4" % i, "size": 1000 + i})
	library._local_entries = entries
	var before: float = main.video.screen_scale
	for mode in ["list", "grid"]:
		library.view_mode = mode; library.scroll = 0.0; library.refresh()
		mouse_message(main, {"kind": "mouse_scroll", "vertical": -1.0})
		main._process_sticks(Vector2.ZERO, main._stick(main.right_controller), 0.05)
		check(library.scroll > 0.0 and main.video.screen_scale == before, "Wheel down scrolls the file %s without zooming the video" % mode)
		mouse_message(main, {"kind": "mouse_scroll", "vertical": 1.0})
		main._process_sticks(Vector2.ZERO, main._stick(main.right_controller), 0.05)
		check(is_zero_approx(library.scroll) and main.video.screen_scale == before, "Reversing the wheel scrolls the file %s back up without zooming" % mode)
	library.dismiss()
	main.external_input.expire_wheels(Time.get_ticks_msec() + 1000)
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.05)
	mouse_message(main, {"kind": "mouse_scroll", "vertical": 1.0})
	main._process_sticks(Vector2.ZERO, main._stick(main.right_controller), 0.05)
	check(main.video.screen_scale > before, "Wheel up zooms a flat video like the right stick")
	mouse_message(main, {"kind": "mouse_scroll", "vertical": -1.0})
	main._process_sticks(Vector2.ZERO, main._stick(main.right_controller), 0.05)
	check(is_equal_approx(main.video.screen_scale, before), "Wheel down reverses the zoom")
	main.external_input.release_all()
	main.video.local_uri = ""

func mouse_panels(main: Node) -> void:
	main.display.preview = false
	main.recent_menu.dismiss()
	main.player_menu.dismiss()
	main._grab.clear()
	main.video.local_uri = ""
	main.mouse_pointer.aim(Vector3.FORWARD, main.head)
	main._update_controller_feedback(6.0)
	var nodes: Dictionary = main.controller_feedback.hands.right_hand.nodes
	check(not nodes.is_empty() and nodes.dot.visible and not nodes.line.visible, "The room has a mouse dot even after the idle deadline")
	main.video.local_uri = "file:///mouse-test.mp4"
	main.video.media.begin(7)
	main.video.media.state = "playing"
	main._update_controller_feedback(0.016)
	check(not nodes.is_empty() and not nodes.dot.visible, "Watching uninterrupted video hides the mouse")
	main.video.media.state = "paused"
	main._update_controller_feedback(0.016)
	check(not nodes.is_empty() and nodes.dot.visible, "Pausing brings it back immediately")
	main.video.media.state = "playing"
	main._show_player_menu()
	var bar: Node3D = main.player_menu
	var cursor: Dictionary = bar._pointer("right_hand")
	check(cursor.dot.visible and not cursor.line.visible, "The first frame of the playing bar already shows a dot without a beam")
	main.hand_pointers.left_hand.source = "hand"
	main.hand_pointers.left_hand.ray = [main.head.origin, Vector3.FORWARD]
	main._update_menu_pointer("left_hand")
	check(not bar._pointer("left_hand").line.visible and main._ray("left_hand") == null, "No left beam beside the mouse")
	main.hand_pointers.left_hand.source = "none"
	main.hand_pointers.left_hand.ray = null
	for panel in [bar, main.recent_menu]:
		panel.visible = true
		panel.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
		if panel == main.recent_menu: panel.refresh()
		await process_frame
		main._update_eye_move_handle()
		var dot: Node3D = main.eye_move_handle
		check(dot.visible and dot.menu == panel, "Mouse gets a bottom handle on " + panel.name)
		var start: Vector3 = panel.global_position
		var direction := (dot.global_position - Vector3(0, 1.6, 0)).normalized()
		main.mouse_pointer.aim(direction, main.head)
		main._update_eye_move_handle()
		mouse_message(main, {"kind": "mouse", "action": "down", "buttons": 1})
		check(main.interface_move.capture.get("eye_source") == "mouse" and panel.visible, "Left click grabs the bottom handle without dismissing " + panel.name)
		for i in 8:
			main.mouse_pointer.aim(direction.rotated(Vector3.UP, -0.03 * (i + 1)), main.head)
			main._update_interface_move()
			main._update_eye_move_handle()
		check(panel.global_position.x > start.x + 0.2 and dot.held, "Dragging moves " + panel.name)
		var before_wheel: float = panel.global_position.distance_to(main.head.origin)
		mouse_message(main, {"kind": "mouse_scroll", "vertical": -1.0})
		check(panel.global_position.distance_to(main.head.origin) < before_wheel - 0.06, "Wheel pulls a held white handle closer")
		check(main._stick(main.right_controller) == Vector2.ZERO, "Handle depth consumes the notch without also driving the stick")
		mouse_message(main, {"kind": "mouse", "action": "up", "buttons": 0})
		main._update_eye_move_handle()
		check(main.interface_move.capture.is_empty() and panel.visible and not dot.held, "Release leaves the panel open")
		panel.dismiss()
	mouse_capture(main)
	await mapped_mouse_grip(main)
	main.video.local_uri = ""
	main.video.media.state = "closed"
	main.mouse_pointer.reset()
	await head_and_hand_panels(main)
	main.display.preview = true

class CapturePlugin extends RefCounted:
	var calls := []
	func capture_mouse(enabled: bool) -> void: calls.append(enabled)

## GitHub issue 36: PICO hands an immersive window no mouse events unless it captures the pointer.
func mouse_capture(main: Node) -> void:
	var plugin := CapturePlugin.new()
	var before: Object = main.platform_plugin
	var focused: bool = main.focused
	main.platform_plugin = plugin
	main._sync_mouse_capture()
	check(plugin.calls.is_empty(), "Headsets that already deliver the mouse never capture it")
	main._captures_mouse = true
	for state in [true, false, true]:
		main.focused = state
		main._on_input_session_changed()
	check(plugin.calls == [true, false, true], "The system panel and keyboard get the mouse back while they hold focus")
	main._captures_mouse = false
	main.focused = focused
	main.platform_plugin = before

func mapped_mouse_grip(main: Node) -> void:
	const Mouse := preload("res://scripts/xr_mouse.gd")
	var tracker := XRControllerTracker.new()
	main._mouse_tracker = tracker
	tracker.set_tracker_profile(Mouse.PROFILE)
	check(main.external_input.slot_for("mouse:2") == "right_hand/grip_click", "The default mapping drives the whole XR drag")
	var frame := func(angle: float):
		tracker.set_pose("mouse_ray", Transform3D(Basis(Vector3.UP, angle), Vector3.ZERO), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		main._update_hand_input(1.0 / 72.0)
		main._update_interface_move()
	frame.call(0.01)
	for panel in [main.player_menu, main.recent_menu]:
		panel.visible = true
		panel.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
		panel.refresh()
		await process_frame
		frame.call(0.0)
		var start: Vector3 = panel.global_position
		tracker.set_input("mouse_right", true)
		frame.call(0.0)
		check(main.interface_move.capture.get("mouse_grip", false), "Mapped right button takes " + panel.name + " without a tracked controller")
		for step in 6: frame.call(-0.03 * (step + 1))
		check(panel.global_position.x > start.x + 0.2, "Mouse ray carries " + panel.name + " across frames")
		var before: float = panel.global_position.distance_to(main.head.origin)
		tracker.set_input("mouse_scroll", Vector2.UP)
		frame.call(-0.18)
		check(panel.global_position.distance_to(main.head.origin) < before - 0.07, "Wheel pulls the gripped panel closer")
		check(main._stick(main.right_controller) == Vector2.ZERO, "Gripping consumes the wheel without leaving a held stick")
		tracker.set_input("mouse_scroll", Vector2.ZERO)
		tracker.set_input("mouse_right", false)
		frame.call(-0.18)
		var released: Transform3D = panel.global_transform
		tracker.set_input("mouse_scroll", Vector2.DOWN)
		frame.call(0.02)
		tracker.set_input("mouse_scroll", Vector2.ZERO)
		check(panel.visible and main.interface_move.capture.is_empty() and released.is_equal_approx(panel.global_transform), "Mouse release ends both motion and depth")
		panel.dismiss()
	main.external_input.assign("right_hand/stick_up", "wheel:up")
	main.recent_menu.visible = true
	main.recent_menu.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
	frame.call(0.0)
	tracker.set_input("mouse_right", true)
	frame.call(0.0)
	tracker.set_input("mouse_scroll", Vector2.DOWN)
	frame.call(0.0)
	check(main.external_input.stick("right_hand").y == 1.0 and main.interface_move.capture.get("depth", -1.0) == 0.0, "Explicit wheel binding takes priority over mouse drag depth")
	tracker.set_input("mouse_right", false)
	tracker.set_input("mouse_scroll", Vector2.ZERO)
	frame.call(0.0)
	main.recent_menu.dismiss()
	main.external_input.release_all()
	main.external_input.overrides.clear()
	tracker.set_tracker_profile("")
	frame.call(0.0)
	main._mouse_tracker = null

func head_and_hand_panels(main: Node) -> void:
	var library: Node3D = main.recent_menu
	for mode in ["hand", "head_key", "head_right_pinch", "head_left_pinch"]:
		var hand := "left_hand" if mode == "head_left_pinch" else "right_hand"
		var pointer: RefCounted = main.hand_pointers[hand]
		main._external_used_ms = -main.HEAD_POINTER_IDLE_MS if mode == "hand" else Time.get_ticks_msec()
		main.head.basis = Basis.IDENTITY
		pointer.source = "none" if mode == "head_key" else "hand"
		pointer.ray = null if mode == "head_key" else [main.head.origin, Vector3.FORWARD]
		library.visible = true
		library.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -2))
		library.refresh()
		await process_frame
		main._update_eye_move_handle()
		var dot: Node3D = main.eye_move_handle
		check(dot.visible and dot.menu == library, mode + " offers the handle")
		var start := library.global_position
		var direction := (dot.global_position - Vector3(0, 1.6, 0)).normalized()
		if mode == "hand": pointer.ray = [main.head.origin, direction]
		else: main.head.basis = Basis.looking_at(direction)
		main._update_eye_move_handle()
		if mode == "head_key":
			main._on_external_input(JSON.stringify({"layer":"android", "kind":"key", "keycode":1001, "action":"down"}))
		else:
			pointer.down = true
			main._dispatch_hand_input({hand: {"pressed":true, "down":true, "source":"hand", "tracked":true}})
		check(main.interface_move.capture.get("eye_handle", false) and library.visible, mode + " takes the handle")
		for i in 8:
			var turned := direction.rotated(Vector3.UP, -0.03 * (i + 1))
			if mode == "hand": pointer.ray = [main.head.origin, turned]
			else: main.head.basis = Basis.looking_at(turned)
			main._update_interface_move()
			main._update_eye_move_handle()
		check(library.global_position.x > start.x + 0.2 and dot.held, mode + " moves panel")
		if mode == "head_key":
			main._on_external_input(JSON.stringify({"layer":"android", "kind":"key", "keycode":1001, "action":"up"}))
		else:
			pointer.down = false
			main._dispatch_hand_input({hand: {"released":true, "down":false, "source":"hand", "tracked":true}})
		main._update_eye_move_handle()
		check(main.interface_move.capture.is_empty() and library.visible and not dot.held, mode + " releases without dismissal")
		pointer.source = "none"
		pointer.ray = null
		library.dismiss()
		main._update_eye_move_handle()
	main.head.basis = Basis.IDENTITY
	main._external_used_ms = -main.HEAD_POINTER_IDLE_MS

func xr_mouse_cursor(main: Node) -> void:
	const Mouse := preload("res://scripts/xr_mouse.gd")
	var map := load("res://openxr_action_map.tres") as OpenXRActionMap
	var profiles := map.interaction_profiles.filter(func(p): return p.interaction_profile_path == Mouse.PROFILE)
	check(profiles.size() == 1, "Mouse has a separate OpenXR profile")
	var paths := {"mouse_ray": ["aim/pose", 3], "mouse_left": ["select/click", 0],
		"mouse_right": ["secondary_android/click", 0], "mouse_middle": ["tertiary_android/click", 0],
		"mouse_scroll": ["scroll_android/value", 2]}
	for profile in profiles:
		for binding in profile.bindings:
			var action: OpenXRAction = binding.action
			var expected: Array = paths.get(action.resource_name, [])
			check(not expected.is_empty() and binding.binding_path == Mouse.TRACKER + "/input/" + expected[0]
				and action.action_type == expected[1] and action.toplevel_paths == PackedStringArray([Mouse.TRACKER])
				and map.action_sets[0].actions.has(action), "Binding and type for " + action.resource_name)
			paths.erase(action.resource_name)
	check(paths.is_empty(), "Every mouse action bound")
	var tracker := XRControllerTracker.new()
	main._mouse_tracker = tracker
	var poll := func(): main._update_hand_input(1.0 / 72.0)
	mouse_message(main, {"kind": "device", "event": "added", "source": ["mouse"], "external": true})
	tracker.set_tracker_profile(Mouse.PROFILE)
	tracker.set_pose("mouse_ray", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	tracker.set_input("mouse_left", true)
	poll.call()
	tracker.set_input("mouse_left", false)
	poll.call()
	check(not main.mouse_pointer.owning and main.external_input.held.is_empty(), "Connection with button held does not replay clicks")
	var aim := Basis(Vector3.UP, -0.18)
	tracker.set_pose("mouse_ray", Transform3D(aim, Vector3.ZERO), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	poll.call()
	check(main.mouse_pointer.owning and main._ray("right_hand")[1].is_equal_approx(-aim.z), "Absolute mouse aim owns the right ray")
	mouse_message(main, {"kind": "mouse_motion", "dx": 120, "dy": 90})
	check(main._ray("right_hand")[1].is_equal_approx(-aim.z), "Window duplicate cannot move the XR ray")
	main.mouse_pointer.release()
	poll.call()
	check(not main.mouse_pointer.owning, "Static XR pose leaves a controller in charge")
	tracker.set_input("mouse_left", true)
	poll.call()
	check(main.external_input.held.get("mouse:1") == "right_hand/trigger_click" and main.mouse_pointer.owning, "OpenXR primary click uses existing binding")
	mouse_message(main, {"kind": "mouse", "action": "up", "buttons": 0})
	check(main.external_input.held.has("mouse:1"), "Window cannot release the OpenXR press")
	tracker.set_input("mouse_left", false)
	poll.call()
	check(main.external_input.held.is_empty(), "OpenXR release follows press")
	tracker.set_input("mouse_scroll", Vector2(0, 1))
	poll.call()
	check(main._stick(main.right_controller) == Vector2(0, 1), "OpenXR wheel up drives the right stick up by default")
	tracker.set_input("mouse_scroll", Vector2.ZERO)
	main.external_input.expire_wheels(Time.get_ticks_msec() + 1000)
	tracker.set_input("mouse_right", true)
	tracker.set_input("mouse_middle", true)
	poll.call()
	check(main.xr_mouse.buttons == 6 and main.external_input.held == {"mouse:2":"right_hand/grip_click"}, "Only the secondary button grips by default")
	tracker.set_tracker_profile("")
	poll.call()
	check(not main.mouse_pointer.owning and main.external_input.held.is_empty(), "Lost profile releases held inputs")
	mouse_message(main, {"kind": "mouse_motion", "dx": -10, "dy": 0})
	check(main.mouse_pointer.owning, "Window mouse remains available without an active profile")
	tracker.set_tracker_profile(Mouse.PROFILE)
	tracker.set_input("mouse_right", false)
	tracker.set_input("mouse_middle", false)
	poll.call()
	tracker.set_input("mouse_left", true)
	poll.call()
	check(main.external_input.held.has("mouse:1"), "Window movement does not block XR clicks")
	main.focused = false
	main._on_input_session_changed()
	check(not main.mouse_pointer.owning and main.external_input.held.is_empty(), "Losing focus releases a held drag")
	main.focused = true
	poll.call()
	check(not main.mouse_pointer.owning and main.external_input.held.is_empty(), "Resuming does not replay a held drag")
	mouse_message(main, {"kind": "device", "event": "removed"})
	main._mouse_tracker = null

## A mouse aims the right hand from the head; the cursor stays in the room until it would leave
## the view; a real controller button takes aiming back.
func mouse_cursor(main: Node) -> void:
	main.display.preview = false
	main._external_used_ms = -main.HEAD_POINTER_IDLE_MS
	main.head = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	mouse_message(main, {"kind": "device", "event": "added", "source": ["mouse"], "external": true, "virtual": false, "keyboard": "none"})
	check(main._ray("right_hand") == null, "A connected mouse does not aim before it is used")
	mouse_message(main, {"kind": "mouse_motion", "dx": 200.0, "dy": -100.0, "buttons": 0})
	var ray: Variant = main._ray("right_hand")
	check(ray is Array and ray[0] == Vector3(0, 1.6, 0) and main._head_rays.right_hand, "Moving the mouse aims the right hand from the head")
	check(ray is Array and ray[1].x > 0.15 and ray[1].y > 0.07 and is_equal_approx(rad_to_deg(ray[1].angle_to(Vector3.FORWARD)), rad_to_deg(Vector3(-sin(deg_to_rad(-10.0)) * cos(deg_to_rad(5.0)), sin(deg_to_rad(5.0)), -cos(deg_to_rad(10.0)) * cos(deg_to_rad(5.0))).angle_to(Vector3.FORWARD))), "Right and up move the cursor right and up: %s" % [ray])
	main.head = Transform3D(Basis(Vector3.UP, deg_to_rad(10.0)), Vector3(0, 1.6, 0))
	check(main._ray("right_hand")[1].is_equal_approx(ray[1]), "A small head turn leaves the cursor where it is in the room")
	main.head = Transform3D(Basis(Vector3.UP, deg_to_rad(120.0)), Vector3(0, 1.6, 0))
	var edge: Vector3 = main._ray("right_hand")[1]
	check(rad_to_deg(edge.angle_to(-main.head.basis.z)) <= 48.1, "Looking far away pulls the cursor to the edge of the view: %.1f°" % rad_to_deg(edge.angle_to(-main.head.basis.z)))
	main.head = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	main.controller_diagnostics.clear()
	mouse_message(main, {"kind": "mouse", "action": "down", "buttons": 1})
	var press: Dictionary = main.controller_diagnostics.recent.back()
	check(press.get("input") == "trigger_click" and press.get("hand") == "right_hand" and press.get("pressed") == true, "The left button clicks with the right trigger")
	mouse_message(main, {"kind": "mouse", "action": "up", "buttons": 0})
	check(main.controller_diagnostics.recent.back().get("pressed") == false and main.external_input.held.is_empty(), "Its release follows")
	var before: Vector3 = main._ray("right_hand")[1]
	main._on_controller_button("trigger_click", "right_hand")
	main._on_controller_release("trigger_click", "right_hand")
	check(not main.mouse_pointer.owning and not (main._ray("right_hand") is Array and main._ray("right_hand")[1].is_equal_approx(before)), "A real right controller click takes aiming back")
	mouse_message(main, {"kind": "mouse_motion", "dx": 0.0, "dy": 0.0, "buttons": 0})
	check(main._ray("right_hand")[1].is_equal_approx(before), "The next mouse move takes it again where the cursor was")
	mouse_message(main, {"kind": "mouse_scroll", "vertical": -1.0, "horizontal": 0.0})
	check(main._stick(main.right_controller) == Vector2(0, -1) and main._stick(main.left_controller) == Vector2.ZERO, "Android wheel down drives only the right stick down by default")
	main.external_input.expire_wheels(Time.get_ticks_msec() + 1000)
	check(main._stick(main.right_controller) == Vector2.ZERO, "The default wheel returns to centre")
	mouse_message(main, {"kind": "device", "event": "removed"})
	check(not main.mouse_pointer.owning and not main.external_input.connected("mouse"), "Unplugging the mouse ends its cursor")
	main.display.preview = true

## The world reticle from the head: no beam, and head turns keep it awake like controller motion.
func head_fading() -> void:
	var feedback := preload("res://scripts/controller_feedback.gd").new(); root.add_child(feedback)
	feedback.beamless["right_hand"] = true
	var aim := func(yaw: float) -> Transform3D: return Transform3D(Basis(Vector3.UP, yaw), Vector3(0, 1.6, 0))
	var step := func(pose: Transform3D, delta: float) -> float:
		return feedback.update_hand("right_hand", pose, [pose.origin, -pose.basis.z], null, false, false, delta, true,
			{"position": pose.origin, "direction": -pose.basis.z})
	feedback.wake("right_hand", "button")
	step.call(aim.call(0.0), 0.016)
	var nodes: Dictionary = feedback.hands.right_hand.nodes
	check(not nodes.line.visible and nodes.dot.visible, "The head's world pointer is a reticle without a beam")
	# Look around for eight seconds: each turn past the activity angle keeps the reticle.
	var yaw := 0.0
	for frame in 480:
		if frame % 30 == 0: yaw += 0.12
		step.call(aim.call(yaw), 1.0 / 60.0)
	check(nodes.dot.visible, "Turning the head keeps the reticle past the five-second idle fade")
	for frame in 420: step.call(aim.call(yaw), 1.0 / 60.0)
	check(not nodes.dot.visible, "A still head lets the reticle fade like a resting controller")
	feedback.queue_free()
	await process_frame

func capture() -> void:
	var library := Library.new(); root.add_child(library); library.set_process(false)
	var page: Controls = library.controls_page
	var emitted: Array = []
	library.setting_changed.connect(func(key, value): emitted.append([key, value]))
	library.section = library.Section.SETTINGS; library.tab = library.CONTROLS_TAB; library.visible = true
	check(page.action(Controls.MODE + Controls.MAPPING) and page.mode == Controls.MAPPING, "The fourth Controls tab opens key mapping")
	var rows := page.items()
	check(rows.size() == External.slots().size() and rows[0].slot == "left_hand/ax_button" and rows[0].scope == "Left hand", "One row per standard controller input")
	library.refresh()
	check(page.action(library.ROW_BASE) and page.capture_slot == "left_hand/ax_button" and page.capturing() and page.modal(), "Choosing a row waits for an external key")
	var texts := func(): return library.find_children("*", "Label3D", true, false).map(func(label): return label.text)
	check(I18n.t("No external device detected") in texts.call(), "Without a detected device the dialog says so")
	page.external.note_device({"kind": "device", "event": "added", "device": 7, "source": ["keyboard"], "external": true, "virtual": false, "keyboard": "alphabetic"})
	library.refresh()
	check(I18n.t("Press a key or button") in texts.call(), "With a keyboard the dialog asks for a key")
	check(not page.capture("stick:left") and page.capturing(), "A button slot keeps waiting through a stick move")
	check(page.capture("key:%d" % KEY_F5) and not page.capturing(), "The next key binds")
	page.action(library.ROW_BASE + 1)
	check(page.capture("mouse:4") and page.external.slot_for("mouse:4") == External.slots()[1], "A mouse button binds like a key")
	check(page.external.slot_for("key:%d" % KEY_F5) == "left_hand/ax_button" and emitted.back() == ["external_bindings", page.external.snapshot()], "The binding is saved as external_bindings")
	page.action(library.ROW_BASE)
	check(page.action(Controls.CLEAR_KEY) and page.external.sources("left_hand/ax_button").is_empty(), "Clear empties the slot")
	page.action(library.ROW_BASE)
	check(page.action(Controls.CANCEL) and not page.capturing(), "Cancel stops waiting")
	page.action(Controls.RESET_ALL); page.action(Controls.RESET_ALL)
	check(page.external.snapshot().is_empty() and emitted.back()[0] == "external_bindings", "Restore defaults resets only the key mapping on its tab")
	page.action(Controls.MODE)
	check(page.mode == 0 and not page.capturing(), "Leaving the tab ends any capture")
	library.queue_free()
	await process_frame
