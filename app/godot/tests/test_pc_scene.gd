extends SceneTree
## Real menu routing and scene preference isolation. Provide an idle PC surface
## on desktop where the Android decoder and its input plugin are unavailable.
class Main extends "res://scripts/main.gd":
	var aim: Variant
	var focused := true
	func _head_tracked() -> bool: return true
	func _input_focused() -> bool: return focused and super()
	func _ray(hand: String) -> Variant: return aim if aim != null else super(hand)
class RoomDisplay extends "res://scripts/xr_display.gd":
	func supports_passthrough() -> bool: return true
const Page := preload("res://scripts/web_browser_page.gd")
const Style := preload("res://scripts/screen_style.gd")
const Chinese := preload("res://scripts/chinese_input.gd")
var sent := []
var sent_text := []
func pc_input(_id: int, kind: int, _x: int, _y: int, text: String) -> void:
	sent.append(kind)
	if kind == 4: sent_text.append(text)
func _initialize() -> void: run.call_deferred()

func _check_external_mouse(main: Node, pc: Node) -> void:
	var android := func(data: Dictionary):
		data.merge({"layer":"android","device":42})
		main._on_external_input(JSON.stringify(data))
	android.call({"kind":"device","event":"added","external":true,"source":["mouse"]})
	sent.clear()
	android.call({"kind":"mouse_motion","dx":4,"dy":-6})
	android.call({"kind":"mouse","buttons":1,"action":"down"})
	android.call({"kind":"mouse_scroll","vertical":1})
	android.call({"kind":"mouse","buttons":0,"action":"up"})
	assert(sent==[10,11,12,11] and main.external_input.held.is_empty() and not main.mouse_pointer.owning)
	android.call({"kind":"device","event":"removed"})
	sent.clear()
	android.call({"kind":"mouse_motion","pc_touchpad":true,"dx":4,"dy":3})
	android.call({"kind":"mouse","pc_touchpad":true,"buttons":2})
	android.call({"kind":"mouse","pc_touchpad":true,"buttons":0})
	assert(sent==[10,11,11] and main.external_input.held.is_empty())
	pc.mouse_disconnected(42)
	# The PICO OpenXR-only path must send relative motion without stealing the VR pointer.
	var tracker := XRControllerTracker.new()
	tracker.set_tracker_profile(main.XRMouse.PROFILE)
	var poll := func(yaw: float):
		var pose := Transform3D(Basis(Vector3.UP,yaw),Vector3.ZERO)
		tracker.set_pose("mouse_ray",pose,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		main.xr_mouse.poll(tracker,Basis.IDENTITY,Transform3D.IDENTITY,main.mouse_pointer,main._on_external_mouse,true)
	sent.clear()
	poll.call(0)
	poll.call(-.1)
	poll.call(-.1)
	tracker.set_input("mouse_right",true)
	poll.call(-.1)
	tracker.set_input("mouse_right",false)
	poll.call(-.1)
	assert(sent==[10,11,11] and not main.mouse_pointer.owning and main.external_input.held.is_empty())
	main.xr_mouse.reset()
	pc.mouse_disconnected(main.XRMouse.DEVICE)

func run() -> void:
	var main := Main.new()
	main.display = RoomDisplay.new()
	main.settings_path = ProjectSettings.globalize_path("res://../../build/pc-stream/test-scene-%d.cfg" % Time.get_ticks_usec())
	var config := ConfigFile.new()
	config.set_value("ui", "layout", "modern" if OS.get_cmdline_user_args().has("modern") else "classic")
	config.set_value("appearance","background","wireframe")
	config.set_value("video","ambient_light",true)
	assert(config.save(main.settings_path)==OK)
	root.add_child(main)
	await process_frame
	main.recent_menu._activate(main.recent_menu.NAV_BASE + main.recent_menu.Section.TOOLBOX)
	main._open_toolbox("pc")
	var pc: Node = main.pc_desktop
	main._sync_background_audio()
	assert(not pc.active and main._ambient_audio_free() and main.background_audio.allows_scene_music())
	pc.platform = self
	var screen: Node = pc.screen
	assert(main.menu_composition.menus.has(screen.menu_shortcut) and screen.menu_shortcut.get_meta("menu_companion",false))
	screen.pixels = Vector2i(1920,1080)
	screen.desktop = Page.new()
	screen.ready_for_input = true
	screen.reset_pose(Transform3D.IDENTITY)
	screen.show()
	pc._live(true)
	_check_external_mouse(main,pc)
	assert(pc.active and not main.recent_menu.visible and not main.recent_menu.pc_setup)
	await process_frame
	assert(not main._ambient_audio_free() and not main.background_audio.allows_scene_music())
	# A PC picture drawn in the eye buffers keeps the scene at full resolution; its own layer does not need that.
	main._sync_display_policy()
	assert(screen.eye_buffer_shown() and not main.display.scale_allowed)
	var drawn: RefCounted = screen.desktop
	screen.desktop = screen.Layer.new()
	main._sync_display_policy()
	assert(screen.native_layer_shown() and main.display.scale_allowed)
	screen.desktop = drawn
	main._sync_display_policy()
	assert(not main.display.scale_allowed)
	# Exercise the real main-menu background signal before any inference or frame.
	assert(not main.display.applied_passthrough)
	screen.matte = true
	screen.preparing_until = Time.get_ticks_msec() + 18000
	pc._sync_room()
	assert(main.display.applied_passthrough and not main.display.keep_scenery and not screen.switched)
	pc._controls()
	pc._activate(75)
	pc._activate(91)
	var full: bool = not pc._full_size()
	_choose(main,pc,"depth_full_size",full)
	assert(main._library_settings().depth_full_size==full and main._menu_state().depth_full_size==full)
	assert(config.load(main.settings_path)==OK and config.get_value("video","depth_full_size")==full)
	main._on_setting_changed("depth_full_size",not full)
	assert(pc._full_size()!=full)
	pc._activate(92)
	_choose(main,pc,"alpha_keep_background",true)
	assert(not main.display.applied_passthrough and main._person_passthrough())
	assert(main.recent_menu.web_browser.keep_background and main._menu_state().alpha_keep_background)
	assert(config.load(main.settings_path)==OK and config.get_value("alpha","keep_background",false))
	_choose(main,pc,"alpha_keep_background",false)
	assert(main.display.applied_passthrough and not main.recent_menu.web_browser.keep_background)
	main.aim = null
	screen.matte = false
	screen.preparing_until = 0
	pc._sync_room()
	assert(not main.display.applied_passthrough)
	pc._scene_key = "window_" + main.pc_window_scene().sha256_text()
	pc._controls()
	await _check_footer(main,pc)
	await _check_keyboard(main,pc)
	# Exercise the same style, lighting and curved screen with a PS5 session.
	pc.ps5 = "--ps5" in OS.get_cmdline_user_args()
	pc._activate(76)
	var scene: Node = main.scenery_menu
	assert(main._active_menu()==scene and scene.visible and scene.view=="mood")
	assert(scene.styles.scope=="pc")
	scene._activate(scene.styles.CARD+2)
	await process_frame
	assert(main.screen_style.pc.frame=="feather" and screen.screen_feather_active())
	assert(main.screen_style.video.frame=="plain" and main.screen_style.web.frame=="plain")
	var again := Style.new()
	assert(config.load(main.settings_path)==OK)
	again.restore(config)
	assert(again.pc.frame=="feather" and again.web.frame=="plain")
	assert(not main.screen_style.lit("pc"))
	scene._activate(scene.styles.TAB+2)
	scene._activate(scene.styles.CARD+3)
	main._update_passthrough_relight(.016)
	assert(main.passthrough_relight.enabled and main.passthrough_relight._radial)
	assert(main.screen_style.lit("pc") and not main.screen_style.lit("web"))
	scene._activate(scene.styles.CARD)
	main._update_passthrough_relight(.016)
	assert(not main.passthrough_relight.enabled and main.screen_style.lit("video"))
	pc._back()
	await process_frame
	assert(pc.visible and pc.state=="controls" and main._active_menu()==pc)
	pc._activate(75)
	pc._activate(91)
	_choose(main,pc,"depth_backend","gpu")
	_choose(main,pc,"depth_backend","cpu")
	pc._activate(92)
	_choose(main,pc,"matte_backend","cpu")
	_choose(main,pc,"matte_model","fast")
	main.aim = null
	pc._activate(98)
	pc._setting("curve",75)
	await process_frame
	assert(screen.curve==75 and screen.shape.mode=="horizontal")
	pc._activate(1)
	assert(screen.curve==75 and screen.screen_feather_active())
	if pc.ps5:
		assert(pc._buttons.all(func(b): return b.target != 70))
	else:
		_press(main,pc,70)
		await process_frame
		assert(pc.state=="quit_stream" and screen.curve==75 and screen.screen_feather_active())
		_press(main,pc,1)
		assert(pc.state=="controls")
	pc._activate(60)
	assert(screen.shape.is_empty())
	pc._back()
	await process_frame
	assert(screen.curve==75 and screen.screen_feather_active())
	main.set_process(false)
	_check_hand_lock(main,pc)
	_check_move_handle(main,pc,screen)
	pc.ps5 = false
	var controller := XRControllerTracker.new()
	controller.name = "right_hand"
	controller.set_tracker_profile("/interaction_profiles/bytedance/pico4_controller")
	controller.set_pose("aim",Transform3D.IDENTITY,Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(controller)
	pc._controls()
	_press(main,pc,pc.HAND_LOCK)
	assert(main.hand_lock.effective())
	XRServer.remove_tracker(controller)
	pc._stop("exit")
	main.hand_lock.sync_context()
	assert(not main.hand_lock.locks.has("pc"))
	main._sync_display_policy()
	assert(main.display.scale_allowed)
	main._sync_background_audio()
	assert(not pc.active and main._ambient_audio_free() and main.background_audio.allows_scene_music())
	main.queue_free()
	await process_frame
	await process_frame
	print("PC scene menu integration passed")
	quit(0)

func _press(main: Main, panel, target: int) -> void:
	assert(panel == main._active_menu())
	for button in panel._buttons:
		if button.target != target: continue
		assert(button.enabled)
		var normal: Vector3 = button.node.global_basis.z.normalized()
		main.aim = [button.node.global_position + normal * .5, -normal]
		assert(panel.ray_hit(main.aim[0], main.aim[1]).get("target") == target)
		main.pc_desktop.press_action("right_hand","trigger_click")
		main.pc_desktop.release_action("right_hand","trigger_click")
		main.aim = null
		return
	assert(false,"Missing menu button %d" % target)

func _check_footer(main: Main, pc) -> void:
	assert(pc.device_status.is_visible_in_tree())
	assert(not pc._buttons.any(func(b): return b.target == pc.EYE_SWITCH))
	main.gaze_pinch.space_pro = true
	main.gaze_pinch.state = main.GazePinch.ON
	main._refresh_session_controls()
	for enabled in [false,true]:
		_press(main,pc,pc.EYE_SWITCH)
		assert(main.gaze_pinch.active() == enabled and pc._footer_state.eye_pointing == enabled)
		assert(main.gaze_pinch.startup_on and pc.state == "controls")
	main.gaze_pinch.space_pro = false
	main.gaze_pinch.state = main.GazePinch.OFF
	main._refresh_session_controls()
	_press(main,pc,pc.app_actions.STATUS)
	assert(pc.app_actions.expanded)
	_press(main,pc,pc.app_actions.STATUS)
	assert(not pc.app_actions.expanded)
	_press(main,pc,pc.FOLLOW)
	assert(main.view_follow.enabled and pc._footer_state.follow)
	_press(main,pc,pc.FOLLOW)
	assert(not main.view_follow.enabled)
	_press(main,pc,pc.TEMP_PASSTHROUGH)
	assert(main.temporary_passthrough and main.display.applied_passthrough)
	_press(main,pc,pc.TEMP_PASSTHROUGH)
	assert(not main.temporary_passthrough)
	main._on_session_control("passthrough_mode_window")
	_press(main,pc,pc.TEMP_PASSTHROUGH)
	assert(main.passthrough_window.drawing())
	pc.press_action("right_hand","by_button")
	assert(not main.passthrough_window.on() and pc.state == "controls")
	_press(main,pc,pc.TEMP_PASSTHROUGH)
	main.aim = [main._head_pose().origin,Vector3.FORWARD]
	pc.press_action("right_hand","trigger_click")
	pc.release_action("right_hand","trigger_click")
	main.aim = null
	assert(main.passthrough_window.shown() and pc.state == "controls")
	_press(main,pc,pc.TEMP_PASSTHROUGH)
	main._on_session_control("passthrough_mode_full")
	var scene: Node = main.scenery_menu
	var old_key: String = pc._scene_key
	assert(not main._ambient_audio_free() and not main.background_audio.allows_scene_music())
	var new_key := "window_" + "dark".sha256_text()
	main.settings.set_value("pc",new_key,{"width":2.8})
	_press(main,pc,pc.SCENERY)
	assert(pc.active and not pc.visible and scene.view == "scene" and pc.screen.visible)
	var index: int = scene._cards.find_custom(func(card): return card.id == "dark")
	assert(index >= 0)
	scene.builtin_page = index / scene.SCENE_COLUMNS
	scene.refresh()
	_press(main,scene,scene.CARD + index)
	for frame in 8:
		await process_frame
		if main.background.choice == "dark": break
	assert(old_key != new_key and pc._scene_key == new_key and is_equal_approx(pc.screen.width,2.8))
	pc.press_action("right_hand","by_button")
	await process_frame
	assert(main._active_menu() == pc and pc.state == "controls" and pc.screen.visible)
	_press(main,pc,75)
	_press(main,pc,pc.SCENERY)
	_press(main,scene,scene.CLOSE)
	await process_frame
	assert(main._active_menu() == pc and pc.state == "settings")
	pc._back()
	assert(pc.state == "controls")

func _ime_key(code: Key, character := 0) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.unicode = character
	event.pressed = true
	root.push_input(event)
	event = event.duplicate()
	event.pressed = false
	root.push_input(event)

func _check_keyboard_beam(main: Main, screen: Node3D, popup: Node3D) -> void:
	var pose := screen.global_transform
	var curve: float = screen.curve
	var keyboard_pose := popup.global_transform
	var origin := Vector3(.12,.05,-.1)
	popup.global_position = Vector3(0,-2,-1)
	for degrees in [0.0,75.0]:
		screen.curve = degrees
		screen.resize()
		for distance in [1.8,8.0]:
			screen.global_transform = Transform3D(Basis(Vector3.UP,.1),Vector3(0,0,-distance))
			for hand in ["right_hand","left_hand"]:
				var uv := Vector2(.84 if hand == "right_hand" else .16,.32)
				var target := screen.to_global(screen.position_at(uv))
				main.aim = [origin,(target-origin).normalized()]
				main._update_menu_pointer(hand)
				var pointer: Dictionary = popup._pointers[hand]
				var line: MeshInstance3D = pointer.line
				var end := line.to_global(line.material_override.get_shader_parameter("ray_end"))
				assert(line.visible and pointer.dot.visible and popup._hover[hand]==popup.NONE)
				assert(end.distance_to(target)<.01 and pointer.dot.global_position.distance_to(target)<.01,
					"Keyboard beam ends at %s instead of streamed screen %s" % [end,target])
	# A foreground key wins, and leaving both surfaces restores the usual idle ray.
	popup.global_position = Vector3(0,0,-1)
	var key: Node3D = popup._buttons.filter(func(b): return b.target == popup.KEY+22).front().node
	main.aim = [origin,(key.global_position-origin).normalized()]
	main._update_menu_pointer("right_hand")
	assert(popup._hover.right_hand==popup.KEY+22 and popup._pointers.right_hand.dot.global_position.distance_to(key.global_position)<.02)
	main.aim = [origin,Vector3.UP]
	main._update_menu_pointer("right_hand")
	assert(absf(popup._pointers.right_hand.dot.global_position.distance_to(origin)-popup.MAX_RAY_METRES)<.01)
	main.aim = null
	popup.global_transform = keyboard_pose
	screen.global_transform = pose
	screen.curve = curve
	screen.resize()

func _check_keyboard(main: Main, pc) -> void:
	var old_language: String = pc.I18n.language
	var old_quest := Chinese.quest
	var old_selected := Chinese.selected
	var old_report := main.android_report
	pc.I18n.use("zh")
	Chinese.quest = true
	Chinese.configure(false)
	main.android_report = {"model":"Quest 3"}
	var pose: Transform3D = pc.screen.global_transform
	_press(main,pc,66)
	var popup := Chinese.popup
	assert(popup.visible and not popup.key_layout.pinyin and not pc.entry.active())
	_check_keyboard_beam(main,pc.screen,popup)
	sent.clear()
	_press(main,popup,popup.key_layout.MAC)
	assert(popup.key_layout.mac and sent.is_empty())
	_press(main,popup,popup.key_layout.COMMAND+4) # Command
	_press(main,popup,popup.KEY+32) # C
	assert(sent == [3,3,3,3])
	_press(main,popup,popup.key_layout.WINDOWS)
	assert(not popup.key_layout.mac and popup.key_layout.selected.is_empty())
	_press(main,popup,popup.key_layout.COMMAND) # Esc
	assert(sent.slice(-2) == [3,3])
	_press(main,popup,popup.key_layout.COMBINATIONS)
	_press(main,popup,popup.key_layout.COMMAND+2) # Ctrl
	sent.clear()
	for i in 2: _press(main,popup,popup.KEY+32) # C
	assert(sent == [3,3,3,3,3,3,3,3])
	assert(not popup.key_layout.selected.is_empty())
	main.focused = false
	pc.tick(.016)
	main.focused = true
	assert(popup.key_layout.selected.is_empty())
	main.hand_pointers["right_hand"].source = "hand"
	pc.tick(.016)
	assert(main.eye_move_handle.menu == popup and main.eye_move_handle.visible)
	_press(main,popup,popup.SYSTEM_KEYBOARD)
	assert(not popup.visible and not main.eye_move_handle.visible)
	main.hand_pointers["right_hand"].source = "none"
	await process_frame
	assert(pc.state == "keyboard" and not pc.visible and not pc.screen.shade.visible)
	assert(pc.entry.editor.has_focus() and pc.entry.editor.virtual_keyboard_enabled)
	assert(main.recent_menu.system_keyboard_editing() and not Chinese.active())
	sent.clear()
	pc.entry.editor.text = "draft"
	main.recent_menu.dismiss_system_keyboard()
	await process_frame
	assert(pc.state == "live" and not sent.has(4))
	# The shell can also hide its keyboard without a submit/cancel notification.
	pc._controls()
	_press(main,pc,66)
	_press(main,popup,popup.SYSTEM_KEYBOARD)
	await process_frame
	main.focused = false
	pc.tick(.016)
	main.focused = true
	pc.tick(.016)
	assert(pc.entry.active("pc"))
	pc.tick(.3)
	assert(pc.state == "live" and not sent.has(4) and not pc.entry.active())
	# Quest hands XR focus to the IME. Enter can arrive before or just after focus returns.
	sent_text.clear()
	for letter in ["甲", "乙"]:
		pc._controls()
		_press(main,pc,66)
		_press(main,popup,popup.SYSTEM_KEYBOARD)
		await process_frame
		var field: LineEdit = pc.entry.editor
		pc.tick(.3) # The last session's return timer must not close this one.
		assert(field.has_focus() and field.is_editing() and field.virtual_keyboard_enabled)
		assert(field.text.is_empty())
		main.focused = false
		pc.tick(.016)
		_ime_key(KEY_NONE, letter.unicode_at(0))
		await process_frame
		assert(field.text == letter)
		if letter == "乙":
			main.focused = true
			pc.tick(.016)
		_ime_key(KEY_ENTER)
		main.focused = true
		await process_frame
		assert(pc.state == "live" and not pc.entry.active())
		assert(not field.has_focus() and not field.is_editing())
	assert(sent_text == ["甲", "乙"])
	sent.clear()
	Chinese.configure(true)
	for name in ["Quest 3","Oculus Quest3","Meta Quest 3"]: assert(pc.use_chinese_keyboard(name))
	for name in ["Quest 2","Quest 3S","PICO 4",""]: assert(not pc.use_chinese_keyboard(name))
	pc._controls()
	_press(main,pc,66)
	await process_frame
	assert(main._active_menu() == popup and popup.key_layout.pinyin and not pc.visible and not pc.screen.shade.visible)
	assert(not popup.key_layout.combinations and popup.key_layout.selected.is_empty())
	var handle: Dictionary = popup._buttons.filter(func(b): return b.target == popup.MOVE).front()
	var eye: Vector3 = main._head_pose().origin
	var start := popup.global_position
	main.aim = [eye,(handle.node.global_position-eye).normalized()]
	pc.press_action("left_hand","trigger_click")
	assert(popup.has_pointer_capture())
	main.aim[1] = main.aim[1].rotated(Vector3.UP,.2)
	pc.tick(.016)
	pc.release_action("left_hand","trigger_click")
	main.aim = null
	assert(not popup.has_pointer_capture() and popup.global_position.distance_to(start)>.1)
	# Grip over a key moves just the keyboard. A stray trigger release must not drop it or type.
	start = popup.global_position
	var key: Dictionary = popup._buttons.filter(func(b): return b.target == popup.KEY).front()
	main.aim = [eye,(key.node.global_position-eye).normalized()]
	pc.press_action("left_hand","grip_click")
	pc.release_action("left_hand","trigger_click")
	assert(popup.has_pointer_capture())
	main.aim[1] = main.aim[1].rotated(Vector3.UP,-.2)
	pc.tick(.016)
	pc.release_action("left_hand","grip_click")
	assert(not popup.has_pointer_capture() and popup.global_position.distance_to(start)>.1)
	assert(pc.entry.editor.text.is_empty() and not main.eye_move_handle.visible)
	var dot: Node3D = main.eye_move_handle
	main.hand_pointers["right_hand"].source = "hand"
	pc.tick(.016)
	assert(dot.visible and dot.menu == popup and dot.local.y < -.51)
	main.aim = [eye,(dot.global_position-eye).normalized()]
	pc.tick(.016)
	assert(dot.hovered("right_hand"))
	start = popup.global_position
	var down := {"source":"hand","pressed":true,"down":true,"position":eye+Vector3.FORWARD*.3}
	main._dispatch_hand_input({"right_hand":down})
	main.aim[1] = main.aim[1].rotated(Vector3.UP,.2)
	pc.tick(.016)
	assert(dot.held and popup.global_position.distance_to(start)>.1 and pc._grip.capture.is_empty())
	assert(dot.global_position.is_equal_approx(popup.to_global(dot.local)))
	main._dispatch_hand_input({"right_hand":{"released":true}})
	pc.tick(.016)
	assert(not popup.has_pointer_capture() and not dot.held)
	main.aim = [eye,(dot.global_position-eye).normalized()]
	main._dispatch_hand_input({"right_hand":down})
	assert(popup.has_pointer_capture())
	var distance := popup.global_position.distance_to(eye)
	for reach in [.4,.45]:
		main._dispatch_hand_input({"right_hand":{"source":"hand","down":true,"position":eye+Vector3.FORWARD*reach}})
		pc.tick(.016)
	assert(popup.global_position.distance_to(eye) > distance+.1)
	main._dispatch_hand_input({"right_hand":{"cancelled":true}})
	pc.tick(.016)
	assert(not popup.has_pointer_capture() and not dot.held and not sent.has(1))
	main.aim = null
	assert(pc.screen.global_transform == pose)
	var moved := popup.global_transform
	_press(main,popup,popup.key_layout.PINYIN)
	await process_frame
	assert(pc.entry.custom and popup.key_layout == null and popup.global_transform.is_equal_approx(moved))
	_press(main,popup,1)
	_press(main,popup,popup.KEY+10)
	assert(pc.entry.editor.text == "q")
	_press(main,popup,popup.SYSTEM_KEYBOARD)
	assert(not dot.visible)
	main.hand_pointers["right_hand"].source = "none"
	await process_frame
	assert(not Chinese.active() and not pc.visible and not pc.screen.shade.visible)
	assert(pc.entry.editor.has_focus() and pc.entry.editor.text == "q" and not pc.entry.custom)
	pc.entry.editor.text_submitted.emit("q")
	assert(pc.state == "live" and sent.count(4) == 1)
	pc._controls()
	_press(main,pc,66)
	await process_frame
	_press(main,popup,9)
	await process_frame
	assert(not Chinese.active() and pc.state == "live" and sent.count(4) == 1)
	pc._controls()
	_press(main,pc,66)
	_press(main,popup,popup.key_layout.PINYIN)
	await process_frame
	_press(main,popup,popup.KEY+35) # n
	_press(main,popup,popup.KEY+17) # i
	_press(main,popup,popup.CANDIDATE)
	assert(not pc.entry.editor.text.is_empty() and sent.count(4) == 1)
	_press(main,popup,6)
	assert(pc.state == "live" and not Chinese.active() and sent.count(4) == 2)
	main.android_report = old_report
	Chinese.quest = old_quest
	pc.I18n.use(old_language)
	Chinese.configure(old_selected)
	pc._controls()

func _choose(main: Main, pc, key: String, value: Variant) -> void:
	for id in pc.fields.targets:
		var row: Dictionary = pc.fields.targets[id]
		if row.get("key") != key or row.get("kind") != "choose" or row.get("value") != value: continue
		for button in pc._buttons:
			if button.target != id: continue
			var normal: Vector3 = button.node.global_basis.z
			var point: Vector3 = button.node.global_position + normal * .5
			main.aim = [point,-normal]
			assert(pc.press_pointer("left_hand",point,-normal,true))
			pc.release_action("left_hand","trigger_click")
			if key == "alpha_keep_background": assert(main._alpha_keep_background() == value)
			elif key == "depth_full_size": assert(pc._full_size()==value)
			else: assert(pc._model_setting(key) == value, key)
			return
	assert(false,"Missing choice for " + key)

func _check_hand_lock(main: Main, pc) -> void:
	pc._controls()
	var lock := main.hand_lock
	assert(lock.scope() == "pc" and not lock.effective())
	_press(main,pc,pc.HAND_LOCK)
	assert(lock.effective() and pc.visible and pc._tips[pc.HAND_LOCK] == pc.I18n.t("Unlock hand gestures"))
	_press(main,pc,pc.HAND_LOCK)
	assert(not lock.effective() and pc.visible)
	var eye := main.xr_camera.global_position
	var optical := XRHandTracker.new()
	for joint in XRHandTracker.HAND_JOINT_MAX: optical.set_hand_joint_flags(joint,0)
	optical.name = "/user/hand_tracker/right"
	optical.has_tracking_data = true
	optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	XRServer.add_tracker(optical)
	var aim := XRControllerTracker.new()
	aim.name = "/user/fbhandaim/right"
	XRServer.add_tracker(aim)
	var pinch := func(point: Vector3, target: Vector3, down: bool, frames: int):
		aim.set_pose("default",Transform3D(Basis.looking_at(target-point),point),
			Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		aim.set_input("index_pinch",down)
		for i in frames: main._update_hand_input(.02)
	var button: Vector3 = pc._buttons.filter(func(b): return b.target == pc.HAND_LOCK)[0].node.global_position
	var hand := eye + Vector3(.2,.04,-.35)
	pinch.call(hand,button,false,5)
	pinch.call(hand,button,true,25)
	assert(not lock.effective() and pc._hand_lock_ring.visible)
	pinch.call(hand,button,false,4)
	assert(not lock.effective() and not pc._hand_lock_ring.visible)
	pinch.call(hand,button,true,60)
	assert(lock.effective() and pc.state == "live" and not pc.visible)
	main.focused = false
	lock.sync_context()
	main.focused = true
	lock.sync_context()
	assert(lock.effective() and not pc._mouse_paused)
	sent.clear()
	var low := eye + Vector3(.1,-.48,-.3)
	for target in [pc.screen.global_position,eye + Vector3.RIGHT]:
		for down in [false,true,false]:
			pinch.call(low,target,down,5)
			pc._point(.02)
	pc._update_move_handle()
	assert(sent.is_empty() and not main.eye_move_handle.visible and pc.state == "live")
	assert(main._ray("right_hand") == null and lock.effective())
	_check_external_mouse(main,pc)
	sent.clear()
	pinch.call(hand,eye + Vector3(.16,.03,-.58),false,30)
	assert(lock.recovery.shown and lock.recovery.armed)
	var mark: Vector3 = lock.recovery.target.origin
	pinch.call(hand,mark,true,55)
	assert(lock.effective() and lock.recovery.complete)
	pinch.call(hand,mark,false,3)
	assert(not lock.effective() and sent.is_empty() and pc.state == "live")
	XRServer.remove_tracker(aim)
	XRServer.remove_tracker(optical)
	for i in 10: main._update_hand_input(.02)
	_check_eye_lock(main,pc)

func _check_eye_lock(main: Main, pc) -> void:
	# Space Pro can report a pinch with no joints when the hand rests in the lap.
	var eyes := XRPositionalTracker.new()
	eyes.name = main.GazePinch.TRACKER
	eyes.type = XRServer.TRACKER_HEAD
	XRServer.add_tracker(eyes)
	var click := XRControllerTracker.new()
	click.name = "right_hand"
	click.set_tracker_profile("/interaction_profiles/ext/hand_interaction_ext")
	click.set_pose("aim",Transform3D(Basis.IDENTITY,Vector3(.1,.8,-.2)),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(click)
	var previous := main.gaze_pinch
	main.gaze_pinch = main.GazePinch.new()
	main.gaze_pinch.space_pro = true
	main.gaze_pinch.state = main.GazePinch.ON
	main.gaze_pinch.system_pinch = true
	main.gaze_pinch._minute = main.GazePinch._fresh_minute()
	var look := func(target: Vector3, down: bool, frames: int):
		var eye := main.xr_camera.global_position
		eyes.set_pose("default",Transform3D(Basis.looking_at(target-eye),eye),
			Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		click.set_input("trigger_click",down)
		for i in frames: main._update_hand_input(.02)
	pc._pad_status(pc.Pad.LOCAL,Time.get_ticks_msec())
	pc._controls()
	var button: Vector3 = pc._buttons.filter(func(b): return b.target == pc.HAND_LOCK)[0].node.global_position
	look.call(button,false,10)
	look.call(button,true,60)
	assert(main.hand_lock.effective() and main.hand_lock.gaze_recovery.shown and pc.state == "live")
	pc._pad_status(pc.Pad.REMOTE,Time.get_ticks_msec())
	assert(main.hand_lock.effective() and pc.consumes_gamepad(InputEventJoypadButton.new()))
	sent.clear()
	look.call(pc.screen.global_position,false,230)
	assert(not main.hand_lock.gaze_recovery.shown)
	for down in [true,false,true,false]: look.call(pc.screen.global_position,down,8)
	assert(main.hand_lock.gaze_recovery.shown and main.hand_lock.effective())
	var mark: Vector3 = main.hand_lock.gaze_recovery.target.origin
	look.call(mark,false,22)
	look.call(mark,true,60)
	assert(not main.hand_lock.effective() and not main.hand_lock.indicator.visible)
	look.call(pc.screen.global_position,true,10)
	look.call(pc.screen.global_position,false,5)
	assert(sent.is_empty() and pc.state == "live")
	assert(pc.consumes_gamepad(InputEventJoypadMotion.new()))
	pc._pad_status(pc.Pad.ABSENT,Time.get_ticks_msec())
	XRServer.remove_tracker(click)
	XRServer.remove_tracker(eyes)
	main.gaze_pinch = previous
	for i in 10: main._update_hand_input(.02)

func _check_move_handle(main: Main, pc, screen) -> void:
	var dot: Node3D = main.eye_move_handle
	var head: Transform3D = main._head_pose()
	var eye := head.origin
	pc._live()
	screen.reset_pose(head)
	screen.window_curve = 75
	screen.resize()
	pc._update_move_handle()
	assert(not dot.visible)
	pc.epoch = 5
	for hand in ["left_hand","right_hand"]:
		main.hand_pointers[hand].source = "hand"
		if hand == "right_hand":
			main.gaze_pinch.state = main.GazePinch.ON
			main.gaze_pinch._gaze_reported = true
			main.gaze_pinch._driving = {hand:true}
			main.gaze_pinch._minute = main.GazePinch._fresh_minute()
		assert(main.pc_input_mode(hand) == ("eye" if hand=="right_hand" else "hand"))
		pc._live()
		screen.legend("first use",pc.ui_font())
		main.aim = [eye,Vector3.RIGHT]
		pc._update_move_handle()
		assert(dot.visible and dot.menu==screen and dot.local.y < screen._legend_back.position.y - screen._legend_back.mesh.size.y*.5)
		screen.legend("",pc.ui_font())
		pc._update_move_handle()
		assert(is_equal_approx(dot.local.y,-screen.size.y*.5-.08))
		var start: Transform3D = screen.global_transform
		sent.clear()
		main.aim = [eye,(dot.global_position-eye).normalized()]
		pc._update_move_handle()
		assert(dot.hovered(hand))
		var down := {"source":"hand","pressed":true,"down":true,"position":eye+Vector3.FORWARD*.3}
		main._dispatch_hand_input({hand:down})
		main.aim[1] = main.aim[1].rotated(Vector3.UP,.15)
		assert(pc._update_move_handle() and dot.held and pc.state=="live")
		assert(screen.global_position.distance_to(start.origin)>.1)
		main._dispatch_hand_input({hand:{"released":true}})
		assert(pc._grip.capture.is_empty() and sent.is_empty())
		# A forward pinch moves the window in depth without sending a mouse drag.
		pc._update_move_handle()
		main.aim = [eye,(dot.global_position-eye).normalized()]
		main._dispatch_hand_input({hand:down})
		var before: float = screen.window_distance(head)
		for reach in [.4,.45]:
			main._dispatch_hand_input({hand:{"source":"hand","down":true,"position":eye+Vector3.FORWARD*reach}})
			assert(pc._update_move_handle())
		assert(screen.window_distance(head)>before+.1)
		main._dispatch_hand_input({hand:{"cancelled":true}})
		assert(pc._grip.capture.is_empty() and not dot.visible and not sent.has(1))
		pc._controls()
		pc._update_move_handle()
		assert(dot.menu==pc and dot.visible and dot.local.y < pc._footer_centre.y - pc.device_status.HEIGHT*.5)
		start = screen.global_transform
		var menu_start: Vector3 = pc.global_position
		main.aim = [eye,(dot.global_position-eye).normalized()]
		main._dispatch_hand_input({hand:down})
		main.aim[1] = main.aim[1].rotated(Vector3.UP,-.15)
		assert(pc._update_move_handle() and pc.global_position.distance_to(menu_start)>.1)
		assert(screen.global_transform==start and pc.state=="controls")
		main._dispatch_hand_input({hand:{"released":true}})
		pc._activate(75)
		pc._update_move_handle()
		assert(dot.visible and dot.menu==pc and dot.local.y < -pc._backdrop.mesh.size.y*.5)
		pc._back()
		pc._activate(76)
		pc._update_move_handle()
		assert(dot.visible and dot.menu == main.scenery_menu)
		pc._back()
		pc._controls()
		pc._activate(60)
		pc._update_move_handle()
		assert(dot.visible and dot.menu == pc and pc.state == "select")
		pc._back()
		pc._live()
		pc._update_move_handle()
		main.aim = [eye,(dot.global_position-eye).normalized()]
		pc._update_move_handle()
		# Clicking the actual desktop after hovering the handle takes priority.
		main.aim = [eye,(screen.to_global(screen.position_at(Vector2(.5,.998)))-eye).normalized()]
		assert(not pc._take_move_handle(hand))
		main.aim = [eye,Vector3.RIGHT]
		main._dispatch_hand_input({hand:down})
		assert(pc.state == "controls" and pc._grip.capture.is_empty())
		pc._live()
		screen.cinema = {"width":4.0}
		pc._update_move_handle()
		assert(not dot.visible)
		screen.cinema.clear()
		main.hand_pointers[hand].source = "none"
	pc.epoch = -1
