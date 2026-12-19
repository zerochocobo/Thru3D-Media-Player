extends SceneTree
## Real menu routing and scene preference isolation. Provide an idle PC surface
## on desktop where the Android decoder and its input plugin are unavailable.
class Main extends "res://scripts/main.gd":
	var aim: Variant
	func _ray(hand: String) -> Variant: return aim if aim != null else super(hand)
class RoomDisplay extends "res://scripts/xr_display.gd":
	func supports_passthrough() -> bool: return true
const Page := preload("res://scripts/web_browser_page.gd")
const Style := preload("res://scripts/screen_style.gd")
var sent := []
func pc_input(_id: int, kind: int, _x: int, _y: int, _text: String) -> void: sent.append(kind)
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
	config.set_value("video","ambient_light",true)
	assert(config.save(main.settings_path)==OK)
	root.add_child(main)
	await process_frame
	main.recent_menu._activate(main.recent_menu.NAV_BASE + main.recent_menu.Section.TOOLBOX)
	main._open_toolbox("pc")
	var pc: Node = main.pc_desktop
	pc.platform = self
	var screen: Node = pc.screen
	screen.pixels = Vector2i(1920,1080)
	screen.desktop = Page.new()
	screen.ready_for_input = true
	screen.reset_pose(Transform3D.IDENTITY)
	screen.show()
	pc._live(true)
	_check_external_mouse(main,pc)
	assert(pc.active and not main.recent_menu.visible and not main.recent_menu.pc_setup)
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
	pc._activate(60)
	assert(screen.shape.is_empty())
	pc._back()
	await process_frame
	assert(screen.curve==75 and screen.screen_feather_active())
	main.set_process(false)
	_check_move_handle(main,pc,screen)
	pc._stop("exit")
	main.queue_free()
	await process_frame
	await process_frame
	print("PC scene menu integration passed")
	quit(0)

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
		assert(dot.menu==pc and dot.visible and dot.local.y < -pc._backdrop.mesh.size.y*.5)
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
