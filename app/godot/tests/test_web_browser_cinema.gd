extends SceneTree
const Main := preload("res://scripts/main.gd")
const Menu := preload("res://scripts/library_menu.gd")
const Fixture := preload("res://tests/test_web_browser_windows.gd")
class InputMain extends Main:
	var hall := true
	var eye := Transform3D(Basis(Vector3.UP, 0.25), Vector3(0.4, 1.7, 0.2))
	func _cinema_scene_active() -> bool: return hall
	func _cinema_interaction_owns() -> bool: return false
	func _vr_passthrough_active() -> bool: return false # This fixture has no temporary-passthrough session.
	func _input_focused() -> bool: return true
	func _disc_menu_press(_hand: String) -> bool: return false
	func _capture_pointer_press(_hand: String) -> bool: return false
	func _head_pose() -> Variant: return eye
	func _move_pose(hand: String) -> Variant:
		var ray: Variant = _ray(hand)
		return null if ray == null else preload("res://scripts/web_browser_window.gd").ray_pose(ray[0], ray[1])
class Movie extends Node3D:
	var panel := Node3D.new()
	func _init() -> void:
		add_child(panel); panel.visible = false # This fixture has no editable video screen.
	var local_uri := "content://movie"
	var geometry := 0
	var requested_play := true
	func pause_playback() -> void: requested_play = false
var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: _run.call_deferred()
func _run() -> void:
	var main := InputMain.new()
	var movie := Movie.new(); main.video = movie
	var platform := Fixture.Platform.new()
	var menu := Menu.new(); root.add_child(menu); menu.attach_platform(platform); menu.toggle()
	main.recent_menu = menu
	menu.layout_head_provider = func(): return main.eye
	menu.browser_opened.connect(main._on_web_browser_opened)
	menu._activate(Menu.NAV_BASE + Menu.Section.WEB)
	var browser: RefCounted = menu.web_browser
	browser.cinema_provider = func(): return {"position": [0, 3, -12], "width": 10.0, "height": 5.625, "yaw": 0.0}
	browser.cinema_video_provider = main._browser_keeps_cinema_video
	browser.open("http://192.168.31.185:8096/web/index.html#!/home"); browser.tick()
	var host: Node3D = browser.windows[1]
	check(movie.requested_play and not host.on_screen(), "Opening floating web beside a cinema movie preserves playback")
	# A missed trigger must not hide an independent window that tick() then reopens.
	for hand in ["left_hand", "right_hand"]:
		main.hand_pointers[hand] = preload("res://scripts/hand_pointer.gd").new()
		main.hand_pointers[hand].source = "hand"
		main.hand_pointers[hand].ray = [main.eye.origin, main.eye.basis.x]
		var generation: int = host._buttons_generation
		main._on_video_trigger(hand)
		check(host.visible, "Physical trigger outside browser leaves it visible")
		browser.next_poll = 0; browser.tick()
		check(host._buttons_generation == generation, "Outside trigger never rebuilds the browser chrome")
		main._controller_consumed.clear()
		generation = host._buttons_generation
		main._dispatch_hand_input({hand: {"source":"hand", "tracked":true, "down":true, "pressed":true}})
		check(host.visible, "Hand pinch outside browser also leaves it visible")
		browser.next_poll = 0; browser.tick()
		check(host._buttons_generation == generation, "Outside pinch never hides and reopens browser")
		main._dispatch_hand_input({hand: {"source":"hand", "tracked":true, "released":true}})
	host.set_mode("cinema"); browser.open()
	check(not host.on_screen() and movie.requested_play, "Reopening an old cinema web layout keeps the movie screen")
	browser.cinema_screen_default = true; browser.open(); browser.next_poll = 0; browser.tick()
	check(host.on_screen(), "With the big screen preferred, opening in the cinema puts the page on the screen")
	browser.cinema_screen_default = false; host.set_mode("floating")
	browser.playback_return = {"native_uri": "webvideo://1", "cinema_window": 1}; browser.restore_playback(false)
	browser.next_poll = 0; browser.tick()
	check(host.on_screen(), "A page on the screen before the player goes back there although the film's address is still set")
	browser.playback_return = {"native_uri": "webvideo://1", "cinema_window": 0}; host.set_mode("floating"); browser.restore_playback(false)
	browser.next_poll = 0; browser.tick()
	check(not host.on_screen(), "A floating page stays floating after the player")
	movie.requested_play = true
	main.hall = false; browser.open()
	check(not movie.requested_play, "Opening web outside the cinema retains the previous pause behavior")
	main.hall = true; movie.requested_play = true
	platform.browser.merge({"tab_id": 1, "navigation": 1, "fullscreen_video": true, "fullscreen_request": 1}, true)
	browser.next_poll = 0; browser.tick()
	check(not browser.handoff and movie.requested_play, "Web fullscreen beside a cinema movie does not automatically replace it")
	# Manual native playback remains an explicit replacement action.
	browser.action(browser.BASE + 6)
	check(browser.handoff, "Play in player still explicitly requests native handoff")
	browser._cancel_handoff(); platform.browser.fullscreen_video = false
	movie.local_uri = ""; host.set_mode("cinema"); browser.refresh_windows(); host._process(0)
	var page: Dictionary = host.page_layout()
	# Exercise the production hand dispatch, both hands, and the physical grip path.
	main.controller_bindings.pinch_hand = "right_hand"
	for hand in ["left_hand", "right_hand"]:
		main.hand_pointers[hand] = preload("res://scripts/hand_pointer.gd").new()
		main.hand_pointers[hand].source = "hand"
		for local in [Vector3(0.79, host.PLAY_Y, 0.002), Vector3(0.13, 0.698, 0)]:
			var before: Transform3D = host.global_transform
			var origin: Vector3 = main.eye.origin + main.eye.basis * Vector3(-0.18 if hand == "left_hand" else 0.18, -0.25, -0.25)
			var direction := (host.to_global(local) - origin).normalized()
			main.hand_pointers[hand].ray = [origin, direction]
			main._dispatch_hand_input({hand: {"source": "hand", "tracked": true, "down": true, "pressed": true}})
			check(host.drag.get("hand") == hand, "Either hand can pinch the cinema handle or empty bar")
			main.hand_pointers[hand].ray[1] = Basis(Vector3.UP, 0.12) * Basis(Vector3.RIGHT, 0.10) * direction
			main._update_menu_pointer(hand); host._process(0)
			check(not host.global_transform.is_equal_approx(before), "Pinch drag moves the near controls")
			check_facing(host, main.eye.origin)
			check(host.page_layout().pose.is_equal_approx(page.pose), "Dragging controls leaves the distant webpage fixed")
			main._dispatch_hand_input({hand: {"source": "hand", "tracked": true, "released": true}})
			check(host.drag.is_empty() and host.title_move.capture.is_empty(), "Releasing the pinch ends the drag")
			var settled: Transform3D = host.global_transform
			main.eye.basis = main.eye.basis * Basis(Vector3.UP, 0.1); host._process(0)
			check(host.global_transform.is_equal_approx(settled), "Released bar stays placed when the head turns")
		main.hand_pointers[hand].ray = [main.eye.origin, (host.to_global(Vector3(0.79, host.PLAY_Y, 0.002)) - main.eye.origin).normalized()]
		main._begin_interface_move(hand, "grip_click")
		check(not main.interface_move.capture.is_empty(), "Grip captures the near cinema bar through Main")
		main.hand_pointers[hand].ray[1] = Basis(Vector3.UP, -0.15) * main.hand_pointers[hand].ray[1]
		main._update_interface_move(); host._process(0); check_facing(host, main.eye.origin)
		main.interface_move.cancel()
	# Tracking loss cancels pinch ownership without moving the page.
	var origin: Vector3 = main.eye.origin
	var direction := (host.to_global(Vector3(0.79, host.PLAY_Y, 0.002)) - origin).normalized()
	host.press_pointer("right_hand", origin, direction, true)
	host.update_pointer("right_hand", origin, direction, false)
	check(host.drag.is_empty(), "Tracking loss cancels near-bar capture")
	# The bar pulled aside comes back there the next time a page goes onto the screen.
	var Move := preload("res://scripts/interface_move.gd")
	var moved_rel: Transform3D = host.cinema_frame().affine_inverse() * host.global_transform
	check(host.scene_overlay and host._buttons.all(func(button): return not is_instance_valid(button.node) or not button.node is Label3D or button.node.no_depth_test), "Near controls draw over the hall's seats")
	var default_rel: Transform3D = Move.menu_head(main.eye).affine_inverse() * host.CinemaMenuLayout.near_transport_pose(main.eye)
	check(not moved_rel.origin.is_equal_approx(default_rel.origin), "The fixture moved the bar away from its default place")
	host.set_mode("floating"); browser.refresh_windows(); host._process(0)
	check(not host.on_screen(), "The page leaves the screen")
	check(not host.scene_overlay, "Off the screen the window keeps its own depth again")
	main.eye = Transform3D(Basis(Vector3.UP, -0.6), Vector3(-0.3, 1.6, 0.5))
	host.set_mode("cinema"); browser.refresh_windows(); host._process(0)
	var back_rel: Transform3D = host.cinema_frame().affine_inverse() * host.global_transform
	check(host.on_screen() and back_rel.is_equal_approx(moved_rel), "Back on the screen, the bar returns to the same place towards the screen, whatever the gaze")
	var world_offset: Vector3 = host.global_transform.origin - main.eye.origin
	main.eye.basis = Basis(Vector3.UP, 0.9)
	host.set_mode("floating"); browser.refresh_windows(); host._process(0)
	host.set_mode("cinema"); browser.refresh_windows(); host._process(0)
	check((host.global_transform.origin - main.eye.origin).is_equal_approx(world_offset), "Looking elsewhere does not move where the bar comes back")
	host.recenter(); host._process(0)
	var centred_rel: Transform3D = Move.menu_head(main.eye).affine_inverse() * host.global_transform
	check(centred_rel.is_equal_approx(Move.menu_head(main.eye).affine_inverse() * Transform3D(host.CinemaMenuLayout.near_transport_pose(main.eye).basis, host.CinemaMenuLayout.near_transport_pose(main.eye).origin - host.CinemaMenuLayout.near_transport_pose(main.eye).basis * host.move_centre())), "Recentering brings the bar back in front")
	host.set_mode("floating"); browser.refresh_windows(); host._process(0)
	host.set_mode("cinema"); browser.refresh_windows(); host._process(0)
	check((host.cinema_frame().affine_inverse() * host.global_transform).is_equal_approx(moved_rel), "Recentering once does not forget the remembered place")
	check(not browser.cinema_bar_usable(Transform3D(Basis.IDENTITY, Vector3(0, 0, 3))) and not browser.cinema_bar_usable(Transform3D(Basis.IDENTITY, Vector3(0, 0, -9))), "A remembered place behind or far away is ignored")
	# A second selected window can coexist with the first window on the far screen.
	platform.browser.windows = [{"id": 1, "tab_id": 1, "url": platform.browser.url}, {"id": 2, "tab_id": 2, "url": "https://example.com"}]
	platform.browser.tab_list = [{"id": 1, "window": 1}, {"id": 2, "window": 2}]
	platform.browser.focused_window = 1
	browser.next_poll = 0; browser.tick()
	var second: Node3D = browser.windows[2]
	check(host.visible and host.on_screen() and second.visible and not second.on_screen(), "Splitting preserves the cinema webpage plus a separate floating window")
	check(host._buttons.any(func(button): return button.target == host.MOVE and button.enabled), "Cinema window retains its visible draggable narrow bar")
	for id in [1, 2, 1]:
		browser.focus_window(id)
		check(host.on_screen() and not second.on_screen(), "Changing input focus preserves both presentations")
	platform.browser.merge({"tab_id": 2, "fullscreen_video": true, "fullscreen_request": 2, "active": true}, true)
	browser.next_poll = 0; browser.tick()
	check(not browser.handoff, "Second webpage playback cannot automatically replace the first cinema webpage")
	# Bookmark feedback follows the stored URL, even while editing another URL.
	browser.saved = {"bookmarks": [{"url": "http://192.168.31.185:8096/web/index.html"}]}
	browser.data.windows[0].bookmark_url = "http://192.168.31.185:8096/web/index.html"
	browser.draft = "https://unfinished.example"; browser.refresh_windows()
	check(star_texture(host) == host.Icons.texture("star_filled"), "Emby hash route uses the filled bookmark star despite an unfinished address draft")
	check(star_texture(second) == second.Icons.texture("star"), "Other window keeps its own independent bookmark state")
	browser.saved.bookmarks = []; browser.refresh_windows()
	check(star_texture(host) == host.Icons.texture("star"), "Confirmed bookmark removal clears the star")
	browser.close(); menu.free(); platform.free(); movie.free(); main.free(); await process_frame
	print("Browser cinema: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
func check_facing(host: Node3D, eye: Vector3) -> void:
	var facing := (eye - host.to_global(host.move_centre())).normalized()
	check(host.global_basis.z.normalized().dot(facing) > 0.9999 and absf(host.global_basis.x.y) < 0.001, "Near bar normal faces the headset from its own centre without roll")
func star_texture(host: Node3D) -> Texture2D:
	var button: Dictionary = host._buttons.filter(func(item): return item.target == host.browser.BASE + 4)[0]
	for child in button.node.get_children():
		if child is MeshInstance3D: return child.material_override.albedo_texture
	return null
