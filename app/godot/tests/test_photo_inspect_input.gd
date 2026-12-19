extends SceneTree
const Menu := preload("res://scripts/photo_menu.gd")
const Bindings := preload("res://scripts/controller_bindings.gd")
const OUTPUT := "res://../../build/output/photo-inspect-input"
var checks := 0
var failures: Array[String] = []

class InputMain extends "res://scripts/main.gd":
	var rays := {}
	var move_pose := Transform3D(Basis.IDENTITY, Vector3(0, 1.5, -0.5))
	func _move_pose(_hand: String) -> Variant: return move_pose
	func _ray(hand: String) -> Variant:
		return rays[hand] if rays.has(hand) else super._ray(hand)

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func hand_event(down: bool, pressed: bool = false, released: bool = false) -> Dictionary:
	return {"source":"hand", "tracked":true, "down":down, "pressed":pressed, "released":released, "position":Vector3(0,1.4,-0.4)}

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT))
	var main := InputMain.new()
	main.settings_path = OUTPUT.path_join("photo-inspect-input-%d.cfg" % Time.get_ticks_usec())
	root.add_child(main); main.set_process(false)
	main.photo.set_process(false); main.photo_menu.set_process(false)
	main.photo_active = true; main.player_menu = main.photo_menu
	main.recent_menu.dismiss(); main.video_menu.dismiss()
	var photo: Node3D = main.photo
	var menu: Node3D = main.photo_menu
	photo.history_enabled = false; photo.auto_depth = false
	photo.queue.assign([{"uri":"file://inspect-one.png", "title":"one.png"}, {"uri":"file://inspect-two.png", "title":"two.png"}])
	photo.index = 0; photo.local_uri = str(photo.queue[0].uri)
	var image := Image.create(256,128,false,Image.FORMAT_RGB8); image.fill(Color.WHITE)
	photo._texture = ImageTexture.create_from_image(image); photo._size = Vector2(256,128)
	photo.material.set_shader_parameter("photo_texture",photo._texture)
	photo._detail_material.set_shader_parameter("photo_texture",photo._texture)
	photo.set_screen_curve(0); photo._apply_geometry(); photo.panel.visible = true
	main._place_screen()
	menu.toggle()
	for hand in ["left_hand", "right_hand"]:
		main.rays[hand] = [menu.to_global(Vector3(0, 0, 1)), -menu.global_basis.z]
		var menu_pose: Transform3D = menu.global_transform
		var head: Vector3 = main._head_pose().origin
		var picture_pose: Transform3D = photo.panel.global_transform
		main._on_controller_button("grip_click", hand)
		check(main.interface_move.pending() and main.interface_move.capture.targets[0].node == menu, "Default grip arms the photo control menu: " + hand)
		main.move_pose.origin += Vector3(0.06, -0.02, 0.04); main._update_interface_move()
		main._on_controller_release("grip_click", hand)
		check(menu.global_position.distance_to(menu_pose.origin) > 0.02 and absf(menu.global_position.distance_to(head) - menu_pose.origin.distance_to(head)) < 0.0001 and photo.panel.global_transform == picture_pose and not photo.inspect, "Either grip moves only the aimed photo menu at its original distance")
	menu._activate(Menu.PHOTO_ADJUST)
	var y: float = menu._adjust_rows[452].knob.position.y
	menu.press_pointer("right_hand", menu.to_global(Vector3(0.03,y,1)), -menu.global_basis.z,true)
	menu.update_pointer("right_hand",menu.to_global(Vector3(0.63,y,1)),-menu.global_basis.z,true)
	check(photo.inspect_magnification == 8 and not photo.inspect and not photo._detail.visible and menu.visible,
		"Dragging default magnification never opens the window or dismisses settings")
	menu.release_pointer("right_hand",Vector3.ZERO,Vector3.ZERO,false)
	var stored := ConfigFile.new(); stored.load(main.settings_path)
	check(stored.get_value("photo_screen","magnification") == 8, "Default persists after slider release")
	menu._activate(Menu.PHOTO_ADJUST_BACK)
	var icon: Dictionary = menu._buttons.filter(func(b): return b.target == Menu.PHOTO_INSPECT)[0]
	main.rays["right_hand"] = [icon.node.global_position + menu.global_basis.z, -menu.global_basis.z]
	menu.update_pointer("right_hand",main.rays.right_hand[0],main.rays.right_hand[1],true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text.contains("8.0×"), "Actual hovered icon shows remembered default")
	check(not menu._buttons.any(func(b): return b.target in [Menu.PHOTO_PLUS, Menu.PHOTO_MINUS]), "Photo bar has no live magnifier zoom controls")
	main._on_pointer_button("trigger_click","right_hand")
	check(photo.inspect and photo.magnification == 8 and photo._detail.visible and not menu.visible, "Icon trigger opens fixed default and clears the menu")
	main._on_pointer_release("trigger_click","right_hand")
	check(photo.inspect, "Releasing the opening trigger does not close the window")
	var original_pose: Transform3D = photo.panel.global_transform
	var original_size: Vector2 = photo._flat.size
	main.controller_bindings.move_scope = "all"
	for hand in ["left_hand", "right_hand"]:
		var detail_pose: Transform3D = photo._detail.global_transform
		var head: Vector3 = main._head_pose().origin
		var centre: Vector2 = photo.crop_center
		var settings_before := FileAccess.get_file_as_string(main.settings_path)
		main._on_controller_button("grip_click", hand)
		check(photo.inspect and main.interface_move.pending() and main.interface_move.capture.hand == hand and main.interface_move.capture.targets.size() == 1 and main.interface_move.capture.targets[0].node == photo._detail,
			"Either grip arms only the magnifier window: " + hand)
		main.move_pose.origin += Vector3(0.005, 0, 0); main._update_interface_move()
		check(photo._detail.global_transform == detail_pose and main.interface_move.pending(), "Small grip jitter keeps the magnifier in place")
		main.move_pose.origin += Vector3(0.065, 0.04, -0.03); main._update_interface_move()
		main._update_photo_inspect()
		check(main.interface_move.capture.moved and photo._detail.global_position.distance_to(detail_pose.origin) > 0.03 and absf(photo._detail.global_position.distance_to(head) - detail_pose.origin.distance_to(head)) < 0.0001, "Grip moves the magnifier at a fixed head distance")
		_check_facing(photo, "Grip movement stays tangent to the head sphere")
		check(photo.inspect and photo.panel.global_transform == original_pose and photo._flat.size == original_size and photo.magnification == 8 and photo.inspect_magnification == 8 and photo.crop_center.is_equal_approx(centre),
			"Moving the magnifier keeps the source, sampling centre and zoom unchanged")
		var other := "right_hand" if hand == "left_hand" else "left_hand"
		main._on_controller_button("grip_click", other)
		main._on_controller_release("grip_click", other)
		check(main.interface_move.capture.hand == hand, "Other grip cannot steal the magnifier movement")
		main._on_controller_button("trigger_click", other); main._on_controller_release("trigger_click", other)
		check(photo.inspect, "Trigger cannot close the window during committed movement")
		main._on_controller_release("grip_click", hand)
		var moved: Transform3D = photo._detail.global_transform
		main.move_pose.origin += Vector3(0.1, 0, 0); main._update_interface_move()
		check(photo.inspect and main.interface_move.capture.is_empty() and photo._detail.global_transform == moved and FileAccess.get_file_as_string(main.settings_path) == settings_before,
			"Grip release leaves the moved window open without changing picture settings")
	var remembered: Transform3D = main._head_pose().affine_inverse() * photo._detail.global_transform
	main._close_photo_inspect(false)
	main.xr_camera.position += Vector3(0.15, 0.05, 0.1); main.xr_camera.rotate_y(0.2)
	main._toggle_photo_inspect("right_hand")
	check(photo._detail.global_transform.is_equal_approx(main._head_pose() * remembered), "Reopening the magnifier restores its session-only head-relative placement")
	_check_facing(photo, "The restored position faces the new eye centre")
	for u in [0.2,0.8]:
		var target: Vector3 = photo.panel.to_global(Vector3((u-0.5)*photo._flat.size.x,0,0))
		main.rays["right_hand"] = [main._eye()+Vector3(0.1,-0.1,0), (target-main._eye()-Vector3(0.1,-0.1,0)).normalized()]
		main.rays["left_hand"] = [main._eye(),Vector3.RIGHT]
		main._update_photo_inspect()
		check(is_equal_approx(photo.crop_center.x,u) and photo._inspect_line.visible and photo._inspect_dot.visible,
			"Moving the owning ray samples the actual source and shows a target")
		check(photo._inspect_dot.global_position.is_equal_approx(target), "Reticle sits at the selected image point")
		check(photo.panel.global_transform == original_pose and photo._flat.size == original_size, "Live inspection preserves the original image")
	main._process_sticks(Vector2(0,1),Vector2(0,1),1)
	main._apply_stick_actions([{"operation":"zoom","amount":1.0}],1)
	photo.set_hand_scale(6); photo.zoom_view(100)
	var wheel := InputEventMouseButton.new(); wheel.button_index = MOUSE_BUTTON_WHEEL_UP; wheel.pressed = true
	main._unhandled_input(wheel)
	check(photo.magnification == 8 and photo.inspect_magnification == 8 and photo.screen_scale == 1,
		"Sticks, wheel and hand scaling cannot change the visible window or saved default")
	photo.set_inspect_magnification(3)
	check(photo.magnification == 8 and photo.inspect_magnification == 3, "A parameter update affects only the next opening")
	main._on_pointer_button("trigger_click","right_hand")
	check(not photo.inspect and not photo._detail.visible and not photo._inspect_line.visible and menu.visible,
		"Next trigger closes window and aiming ray, returning to controls")
	main._on_pointer_button("trigger_click","right_hand")
	check(not photo.inspect, "A held/repeated close press cannot reopen the icon")
	main._on_pointer_release("trigger_click","right_hand")
	check(main._inspect_blocked.is_empty() and not photo.inspect, "Close release is consumed without activating a menu item")
	main._toggle_photo_inspect("right_hand")
	check(photo.magnification == 3, "Reopening uses the new default")
	main._on_pointer_button("by_button","right_hand")
	check(not photo.inspect and photo.inspect_magnification == 3, "Cancel button closes without changing the default")
	main._toggle_photo_inspect("right_hand")
	var escape := InputEventKey.new(); escape.keycode = KEY_ESCAPE; escape.pressed = true
	main._unhandled_key_input(escape)
	check(not photo.inspect, "Desktop cancel also closes the window")
	# Simultaneous closing pinches are consumed until both hands release.
	main._toggle_photo_inspect("right_hand")
	main._dispatch_hand_input({"right_hand":hand_event(true,true), "left_hand":hand_event(true,true)})
	check(not photo.inspect and main.photo_hands.mode.is_empty() and main._inspect_blocked.size() == 2,
		"Pinch closes immediately and captures both held hands")
	menu.dismiss()
	for sample in [hand_event(true),hand_event(false,false,true)]:
		main._dispatch_hand_input({"right_hand":sample,"left_hand":sample})
	check(photo.index == 0 and photo.pending_index == -1 and photo.screen_scale == 1 and not menu.visible and main._inspect_blocked.is_empty(),
		"Closing pinch movement/release cannot turn into scale, navigation or a menu tap")
	main._unhandled_input(wheel)
	check(photo.inspect and photo.magnification == 3 and main._inspect_desktop_ray != null,
		"Desktop wheel opens the configured default through the same inspection state")
	main._close_photo_inspect(); menu.dismiss()
	photo.set_projection(3); main._toggle_photo_inspect("right_hand")
	var panorama_pose: Transform3D = photo.panel.global_transform
	var panorama_detail: Transform3D = photo._detail.global_transform
	var panorama_head: Vector3 = main._head_pose().origin
	main._on_controller_button("grip_click", "right_hand")
	main.move_pose.origin += Vector3(-0.1, 0.03, 0.04); main._update_interface_move()
	main._on_controller_release("grip_click", "right_hand")
	check(photo.inspect and photo._detail.global_position.distance_to(panorama_detail.origin) > 0.03 and absf(photo._detail.global_position.distance_to(panorama_head) - panorama_detail.origin.distance_to(panorama_head)) < 0.0001 and photo.panel.global_transform == panorama_pose, "Panorama grip moves only its magnifier at the original distance")
	main._close_photo_inspect(); menu.dismiss(); photo.set_projection(0)
	# Use the actual Meta hand aim/select pipeline without joint positions.
	main.rays.clear()
	main.input_visuals.free(); main.input_visuals = null # This fixture validates aim/select without a hand skeleton.
	var optical := XRHandTracker.new(); optical.name = "/user/hand_tracker/right"
	optical.has_tracking_data = true; optical.hand_tracking_source = XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
	var aim := XRControllerTracker.new(); aim.name = "/user/fbhandaim/right"
	aim.set_pose("default",Transform3D(Basis.IDENTITY,Vector3(0.1,1.4,-0.4)),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	aim.set_input("index_pinch",false)
	var head := XRPositionalTracker.new(); head.name = "head"
	head.set_pose("default",Transform3D(Basis.IDENTITY,Vector3(0,1.6,0)),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for tracker in [optical,aim,head]: XRServer.add_tracker(tracker)
	for geometry in [0,3]:
		photo.set_projection(geometry)
		main._update_hand_input(0.014)
		main._toggle_photo_inspect("right_hand")
		main._update_photo_inspect()
		check(photo.inspect and main.hand_pointers.right_hand.provider == "meta_aim" and photo._inspect_line.visible and photo._inspect_dot.visible,
			"Native hand aim visibly targets the magnifier in projection %d" % geometry)
		var crop: Vector2 = photo.crop_center
		main._update_controller_feedback(0.014)
		check(photo.crop_center == crop and photo._inspect_line.visible and photo._inspect_dot.visible \
			and main._input_feedback_visible() and main.hand_pointers.right_hand.source == "hand",
			"Photo presentation preserves the magnifier ray without requiring a control panel")
		var before: Transform3D = photo.panel.global_transform
		if geometry == 0:
			aim.set_pose("default",Transform3D(Basis.IDENTITY,Vector3(0.1,1.4,-0.4)),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_NONE)
			main._update_hand_input(0.014); main._update_photo_inspect()
			check(photo.inspect and not photo._inspect_line.visible and not photo._inspect_dot.visible, "Lost native tracking clears the stale pointing ray")
			aim.set_pose("default",Transform3D(Basis.IDENTITY,Vector3(0.1,1.4,-0.4)),Vector3.ZERO,Vector3.ZERO,XRPose.XR_TRACKING_CONFIDENCE_HIGH)
			main._update_hand_input(0.014)
		aim.set_input("index_pinch",true); main._update_hand_input(0.014)
		check(not photo.inspect and photo.panel.global_transform.is_equal_approx(before) and photo.inspect_magnification == 3,
			"Native pinch closes flat/panorama without moving its image or changing default")
		aim.set_input("index_pinch",false); main._update_hand_input(0.014)
		check(main._inspect_blocked.is_empty() and not photo.inspect, "Native release cannot reopen the magnifier")
		menu.dismiss()
	for tracker in [optical,aim,head]: XRServer.remove_tracker(tracker)
	main.queue_free(); await process_frame
	await _test_turns()
	for failure in failures: push_error(failure)
	print("Photo inspect input: %d checks, %d failures" % [checks,failures.size()])
	quit(0 if failures.is_empty() else 1)

func _settle(photo: Node3D, index: int) -> void:
	var until := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < until and (photo.loading or photo._presentation_pending or photo._transition_active \
			or photo.slideshow.busy() or photo.placeholder_visible() or photo._inspect_turn_pending):
		await process_frame
	check(photo.index == index and not photo.loading and not photo._inspect_turn_pending and photo.error.is_empty(),
		"Page %d settles, actual %d, error %s" % [index, photo.index, photo.error])

func _check_facing(photo: Node3D, message: String) -> void:
	var to_eye: Vector3 = photo.view_camera.global_position - photo._detail.global_position
	check(photo._detail.global_basis.z.dot(to_eye.normalized()) > 0.99999, message)

func _check_margin(photo: Node3D) -> void:
	_check_facing(photo, "The automatic lens faces the viewer, layout %d" % photo.gallery.mode)
	check(is_equal_approx(photo._detail.global_position.distance_to(photo.view_camera.global_position), photo.DETAIL_RADIUS),
		"The same sphere is used for a single page and a spread")
	for offset in [-0.032, 0.032]:
		var eye: Transform3D = photo.view_camera.global_transform.translated_local(Vector3.RIGHT * offset)
		var view := eye.affine_inverse()
		var right := -PI
		for i in 4:
			var corner: Vector3 = view * photo.panel.to_global(photo.screen_corner(i))
			right = maxf(right, atan2(corner.x, -corner.z))
		var edge: Vector3 = view * photo._detail.to_global(Vector3.LEFT * photo._detail_border.size.x * 0.5)
		check(atan2(edge.x, -edge.z) > right, "The frame clears the actual picture for both eyes, layout %d" % photo.gallery.mode)

func _stick(main: InputMain, direction: Vector2) -> void:
	main._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.016)
	main._process_sticks(Vector2.ZERO, direction, 0.016)
	main._process_sticks(Vector2.ZERO, direction, 0.016)

func _test_turns() -> void:
	var main := InputMain.new()
	main.settings_path = OUTPUT.path_join("turns-%d.cfg" % Time.get_ticks_usec())
	root.add_child(main); main.set_process(false)
	main.recent_menu.dismiss(); main.video_menu.dismiss(); main.photo_menu.dismiss()
	main.photo_active = true; main.player_menu = main.photo_menu
	var photo: Node3D = main.photo
	photo.history_enabled = false; photo.auto_depth = false
	var entries := []
	for i in 5:
		var title := "page-%d.png" % i
		var path := ProjectSettings.globalize_path(OUTPUT.path_join(title)).simplify_path()
		var page := Image.create(140, 200, false, Image.FORMAT_RGB8)
		page.fill(Color(.15 * i, .4, .3)); page.save_png(path)
		entries.append({"uri":"file://" + path, "title":title, "kind":"image"})
	photo.open_image(entries[0].uri, entries[0].title, entries)
	await _settle(photo, 0)
	main._place_screen(true)
	for mode in [1, 2, 3]:
		photo.gallery.mode = mode
		photo.toggle_inspect()
		_stick(main, Vector2.RIGHT)
		var local: Transform3D = main._head_pose().affine_inverse() * photo._detail.global_transform
		check(photo.inspect and photo.pending_index == -1 and local.origin.is_equal_approx(Vector3(.42, .22, -1.4)),
			"Neighbour previews and wall layouts retain the original modal window")
		photo.close_inspect()
	photo.gallery.mode = 0
	photo.set_ground_vertical(true)
	var upright: Transform3D = photo.panel.global_transform
	var raised := upright.translated(Vector3.UP * 0.65)
	photo.set_flat_world_pose(raised)
	main._toggle_photo_inspect()
	_check_facing(photo, "A raised, vertical picture still tilts the magnifier toward the viewer")
	check(absf(photo._detail.global_basis.z.y) > 0.1 and photo.panel.global_transform.is_equal_approx(raised),
		"Vertical lock applies only to the picture")
	main.xr_camera.position += Vector3(.1, -.08, 0)
	await process_frame
	await process_frame
	_check_facing(photo, "A lean updates the facing direction")
	main.xr_camera.position -= Vector3(.1, -.08, 0)
	main._close_photo_inspect(false)
	photo.set_flat_world_pose(upright)
	photo.set_inspect_magnification(4)
	main._toggle_photo_inspect("right_hand")
	_check_margin(photo)
	var first: Transform3D = photo._detail.global_transform
	var texture: Texture2D = photo._texture
	photo.set_inspect_magnification(3)
	_stick(main, Vector2.RIGHT)
	check(photo.inspect and photo.pending_index == 1 and not photo._detail.visible, "One deflection turns once and hides stale content")
	main.rays.right_hand = [main._eye(), (photo.panel.global_position - main._eye()).normalized()]
	main._update_photo_inspect()
	check(not photo._detail.visible and not photo._inspect_dot.visible, "A ray cannot show the outgoing page during a turn")
	main.xr_camera.rotate_y(-0.3)
	await _settle(photo, 1)
	check(photo.inspect and photo._detail.visible and photo.magnification == 4 and photo._detail.global_transform.is_equal_approx(first),
		"Looking toward the window does not move it or reapply the saved zoom on the next page")
	_check_facing(photo, "Looking sideways across a turn preserves the facing direction")
	check(photo._texture != texture and photo._detail_material.get_shader_parameter("photo_texture") == photo._texture,
		"New page replaces the magnifier texture")
	main.xr_camera.rotate_y(0.3)
	main._update_photo_inspect()
	check(photo._inspect_dot.visible, "Aiming resumes on the new page")
	main._on_controller_button("grip_click", "right_hand")
	main.move_pose.origin += Vector3(-.18, .12, 0); main._update_interface_move()
	main._on_controller_release("grip_click", "right_hand")
	var moved: Transform3D = photo._detail.global_transform
	check(not moved.is_equal_approx(first), "Grip moved the window before paging")
	photo.autoplay.set_effect("fade")
	main._dispatch_hand_input({"right_hand":hand_event(true, true)})
	check(photo.inspect, "A tracked pinch waits for a tap or swipe")
	var swipe := hand_event(false, false, true)
	swipe.position.x -= 0.12
	main._dispatch_hand_input({"right_hand":swipe})
	await _settle(photo, 2)
	check(photo.inspect and photo._detail.visible and photo._detail.global_transform.is_equal_approx(moved) and not main.photo_menu.visible,
		"Pinch swipe retains the dragged lens across a fade")
	_check_facing(photo, "Manual placement stays face-on after the fade")
	main._dispatch_hand_input({"right_hand":hand_event(true, true)})
	main._dispatch_hand_input({"right_hand":hand_event(false, false, true)})
	check(not photo.inspect and main.photo_menu.visible and photo.pending_index == -1, "A short pinch closes without paging")
	main.photo_menu.dismiss()
	photo.detail_placement = null
	photo.autoplay.set_effect("slide")
	photo.magazine.right_to_left = true
	photo.set_layout_mode(4)
	await _settle(photo, 2)
	main._toggle_photo_inspect("right_hand")
	_check_margin(photo)
	var spread_x: float = photo._detail.global_position.x
	_stick(main, Vector2.LEFT)
	await _settle(photo, 4)
	check(photo.inspect and photo._detail.visible and photo._detail.global_position.x < spread_x, "RTL advances by a spread and refits the single last page")
	_check_margin(photo)
	_stick(main, Vector2.RIGHT)
	await _settle(photo, 2)
	check(photo.inspect and is_equal_approx(photo._detail.global_position.x, spread_x), "Paging back clears the wider spread")
	check(main.controller_bindings.assign("photo_next", Bindings.bind("right_hand","primary_click"),false,true).ok, "Map a next-page button")
	_stick(main, Vector2.UP)
	check(photo.screen_scale == 1 and photo.magnification == 3, "Mapped zoom stays suppressed during inspection")
	main._on_controller_button("primary_click", "right_hand")
	main._on_controller_release("primary_click", "right_hand")
	await _settle(photo, 4)
	check(photo.inspect and photo._detail.visible, "A custom page button keeps the window open")
	_stick(main, Vector2.LEFT)
	main._close_photo_inspect(false)
	await _settle(photo, 2)
	check(not photo.inspect and not photo._detail.visible, "Explicit close during loading wins over page completion")
	main.xr_camera.rotate_y(0.25)
	main._toggle_photo_inspect()
	main.xr_camera.rotate_y(-0.25)
	_check_margin(photo)
	photo.close_image()
	check(not photo.inspect and not photo._detail.visible, "Closing the book ends inspection")
	photo.set_layout_mode(0)
	entries[3]["retained_source"] = {"projection":"sphere"}
	photo.open_image(entries[0].uri, entries[0].title, entries)
	await _settle(photo, 0)
	main._toggle_photo_inspect()
	var key := InputEventKey.new(); key.pressed = true; key.keycode = KEY_RIGHT
	main._unhandled_key_input(key); main._unhandled_key_input(key)
	await _settle(photo, 2)
	check(photo.inspect and photo._detail.visible, "Quick consecutive turns keep inspection on the latest image")
	main._unhandled_key_input(key)
	await _settle(photo, 3)
	check(photo.geometry == 3 and not photo.inspect and not photo._detail.visible, "A panorama does not inherit flat inspection")
	main._toggle_photo_inspect()
	main._unhandled_key_input(key)
	check(photo.inspect and photo.pending_index == -1, "A panorama's magnifier still owns navigation")
	photo.close_image()
	main.queue_free(); await process_frame
