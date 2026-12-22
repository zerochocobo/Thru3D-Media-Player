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
	func corner_at(_origin: Vector3, _direction: Vector3) -> int: return -1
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
	browser.cinema_provider = func(): return {"position": [0, 3, -12], "width": 10.0, "height": 5.625, "yaw": 0.0} if main.hall else {}
	browser.cinema_video_provider = main._browser_keeps_cinema_video
	browser.open("http://192.168.31.185:8096/web/index.html#!/home"); browser.tick()
	var host: Node3D = browser.windows[1]
	check(movie.requested_play and not host.on_screen(), "Opening floating web beside a cinema movie preserves playback")
	check(host.scene_overlay and host.effect_controls.scene_overlay, "The floating page and its footer start above the hall")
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
	main.hall = false; browser.open(); host._process(0)
	check(not movie.requested_play, "Opening web outside the cinema retains the previous pause behavior")
	check(not host.scene_overlay and not host.effect_controls.scene_overlay, "The floating controls recover normal depth outside the hall")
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
			host._cinema_hide_at = 0; host._process(0)
			check(host.toolbar_shown, "A held title drag keeps the toolbar visible")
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
		host._cinema_hide_at = 0; host._process(0)
		check(host.toolbar_shown, "A stationary grip protects the toolbar even before moving")
		main.hand_pointers[hand].ray[1] = Basis(Vector3.UP, -0.15) * main.hand_pointers[hand].ray[1]
		main._update_interface_move(); host._process(0); check_facing(host, main.eye.origin)
		main.interface_move.cancel()
		check(host.grip_capture.is_empty(), "Grip cancellation releases the idle timer")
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
	host.effect_controls.refresh()
	check(host.scene_overlay and host.effect_controls.scene_overlay and
		"depth_test_disabled" in host.effect_controls._buttons[0].node.material_override.shader.code,
		"Returning to floating in the same hall keeps even redrawn controls above the seats")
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
	check_projection_resize(main, host, platform)
	check_cinema_toolbar(host, platform, main.eye.origin, main)
	# A second selected window can coexist with the first window on the far screen.
	platform.browser.windows = [{"id": 1, "tab_id": 1, "url": platform.browser.url}, {"id": 2, "tab_id": 2, "url": "https://example.com"}]
	platform.browser.tab_list = [{"id": 1, "window": 1, "url": platform.browser.url}, {"id": 2, "window": 2, "url": "https://example.com"}]
	platform.browser.focused_window = 1
	browser.next_poll = 0; browser.tick()
	var second: Node3D = browser.windows[2]
	check(host.visible and host.on_screen() and second.visible and not second.on_screen(), "Splitting preserves the cinema webpage plus a separate floating window")
	check(host.scene_overlay and second.scene_overlay, "Both windows stay above the same hall")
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
	browser.focus_window(2); browser.tabs_open = true; browser.refresh_windows()
	host._cinema_hide_at = 0; host._process(0)
	check(host.chrome_hidden() and browser.overlay_open(2) and second.toolbar_shown, "Idle cinema window cannot close a different window's tabs")
	browser.tabs_open = false; browser.focus_window(1)
	# Android reports playback across all tabs at the top level, even with no video in focus.
	platform.browser.videos = []
	platform.browser.playing = true
	platform.browser.windows[0].playing = false
	platform.browser.windows[1].playing = true
	browser.next_poll = 0; browser.tick()
	check(not main._ambient_audio_free(), "Playback in the other window silences the room")
	check(main._cinema_screen_page() == host and not main._cinema_projecting(host),
		"Playing a floating page does not light the projector behind an idle screen page")
	platform.browser.windows[0].playing = true
	browser.next_poll = 0; browser.tick()
	check(main._cinema_projecting(main._cinema_screen_page()), "Playback on the large screen lights the projector")
	platform.browser.windows[0].playing = false
	browser.next_poll = 0; browser.tick()
	browser.focus_window(2); browser.focus_window(1)
	check(not main._ambient_audio_free(), "Focusing the idle window does not let room audio in between polls")
	browser.set_scene_suspended(true)
	check(main._cinema_screen_page() == null, "A suspended page releases the projection screen")
	check(not main._ambient_audio_free(), "Picking a scene keeps the playing page's audio priority")
	platform.browser.playing = false
	platform.browser.windows[1].playing = false
	browser.next_poll = 0; browser.tick()
	check(main._ambient_audio_free() and not host.visible, "The last page can finish while picking a scene")
	browser.set_scene_suspended(false)
	check(main._ambient_audio_free(), "Pausing the last playing page releases the room")
	browser.close(); menu.free(); platform.free(); movie.free(); main.free(); await process_frame
	print("Browser cinema: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)

func check_projection_resize(main: InputMain, host: Node3D, platform: Object) -> void:
	var eye := main.eye.origin
	var bar: Node3D = host.effect_controls
	host._cinema_hide_at = 0
	host._process(0)
	bar.near_hands.clear()
	bar._hide_controls()
	var chrome := host.global_transform
	var layout: Vector2 = host.page_size
	var initial: Dictionary = host.page_frame()
	for corner in 4:
		var hand := "right_hand" if corner % 2 else "left_hand"
		var other := "left_hand" if corner % 2 else "right_hand"
		var side := Vector2(1 if corner % 2 else -1, 1 if corner >= 2 else -1)
		host.projection_scale = 1.0
		host._process(0)
		var inside: Vector3 = (host.page_world_point(Vector2(.5,.5) + side * .4999) - eye).normalized()
		var outside: Vector3 = (host.page_world_point(Vector2(.5,.5) + side * .51) - eye).normalized()
		var count: int = platform.pointers.size()
		host.press_pointer(hand, eye, inside, true)
		host.update_pointer(hand, eye, outside, true)
		host.release_pointer(hand, eye, outside, true)
		check(platform.pointers.size() >= count+2 and platform.pointers[count][0] == "down" and platform.pointers.back()[0] == "up", "Drag from inside corner %d stays with Gecko" % corner)
		check(host.projection_scale == 1.0 and host.drag.is_empty(), "Page drag never becomes a resize")
		host.update_pointer(hand, eye, outside, true)
		host.update_pointer(other, eye, outside, false)
		check(host._corner_hand == hand and host._corners.bracket.visible, "Only the pointed corner shows a bracket")
		count = platform.pointers.size()
		host.press_pointer(hand, eye, outside, true)
		host.update_pointer(hand, eye, outside, true)
		check(host.drag.get("kind") == host.PROJECTION_RESIZE and host.projection_scale == 1.0, "Press holds the initial size")
		host.press_pointer(other, eye, inside, true)
		host.release_pointer(other, eye, inside, true)
		var toward: Vector3 = (host.page_world_point(Vector2(.5,.5) + side * .36) - eye).normalized()
		host.update_pointer(hand, eye, toward, true)
		host._process(0)
		host.release_pointer(hand, eye, toward, true)
		check(host.drag.is_empty() and platform.pointers.size() == count and host.projection_scale < .8, "Corner %d resizes without any page input" % corner)
		check(host.page_frame().size.is_equal_approx(initial.size * host.projection_scale) and host.page_frame().pose.is_equal_approx(initial.pose), "Page scales around its own centre")
		check(not host.toolbar_shown and not bar.visible and not host._corners.bracket.visible, "Dragging does not wake either toolbar")
		var uv := Vector2(.82,.14)
		var body: Vector3 = (host.page_world_point(uv) - eye).normalized()
		host.press_pointer(hand, eye, body, true)
		check(host.browser.hand == hand and host.browser.point.is_equal_approx(uv), "The same pixel is clickable on the smaller page")
		host.release_pointer(hand, eye, body, true)
		var small: float = host.projection_scale
		main.hand_pointers[hand].ray = [eye, body]
		check(main._begin_interface_move(hand, "grip_click") == "handled.browser_projection", "Grip on the projected page owns only its size")
		main.interface_move.adjust_distance(Vector2.ZERO, .1)
		main.hand_pointers[hand].ray = [eye, outside]
		main._update_interface_move()
		check(main._resize_gripped_browser(Vector2.LEFT, .1) and host.projection_scale < small, "Grip left shrinks the page even after leaving it")
		check(main._resize_gripped_browser(Vector2.RIGHT, .1) and is_equal_approx(host.projection_scale, small), "Grip right restores the page")
		main._finish_interface_move()
		check(host.grip_capture.is_empty() and host.global_transform.is_equal_approx(chrome) and host.page_size == layout, "Grip leaves the near bar and CSS viewport unchanged")
	var config := ConfigFile.new()
	host._store_page_layout(config, 1.0)
	var saved: float = host.projection_scale
	host.projection_scale = 1.0
	host._load_page_layout(config, host.layout_section())
	check(host.projection_scale == saved, "Projection size is independent of floating scale")
	var edge: Vector3 = (host.page_world_point(Vector2(.99,1.01)) - eye).normalized()
	var now := Time.get_ticks_msec()
	bar.observe_ray("right_hand", eye, edge, true, now)
	bar.observe_ray("right_hand", eye, edge, true, now+500)
	check(not bar.visible, "Dwelling by the lower corner does not open the footer")
	host.press_pointer("right_hand", eye, edge, true)
	host.update_pointer("right_hand", eye, edge, false)
	check(host.drag.is_empty() and not host._corners.bracket.visible, "Loss of tracking cancels the drag")
	host.press_pointer("right_hand", eye, edge, true)
	var centre: Vector3 = (initial.pose.origin - eye).normalized()
	host.update_pointer("right_hand", eye, centre, true)
	check(host.projection_scale == .1, "Projection stops at the desktop minimum")
	var wide: Vector3 = (initial.pose * Vector3(initial.size.x, -initial.size.y, 0) - eye).normalized()
	host.update_pointer("right_hand", eye, wide, true)
	check(host.projection_scale == 1., "Dragging out restores the full screen without overshoot")
	host.release_pointer("right_hand", eye, wide, true)
	host._open_cinema_toolbar()
	host.refresh()
	host._process(0)

func check_cinema_toolbar(host: Node3D, platform: Object, eye: Vector3, main: Node) -> void:
	var browser: RefCounted = host.browser
	var bar: Node3D = host.effect_controls
	host.depth.auto_3d_hidden = true; host.depth.enabled = false
	# Put the near controls across the film to exercise real hit priority and occlusion.
	var centre: Vector3 = eye.lerp(host.page_world_point(Vector2(.5, .22)), .1)
	host.global_transform = Transform3D(Basis.IDENTITY, centre - host.move_centre())
	host._process(0); bar.sync()
	var pose := host.global_transform
	var direction := (centre - eye).normalized()
	var hand := "right_hand"
	host.eye_pointers[hand] = true
	host.touch_cinema_toolbar(10000)
	host._sync_cinema_toolbar(12999)
	check(host.toolbar_shown and host._backdrop.visible, "The three rows start open for three seconds")
	bar.observe_ray(hand, eye, direction, true, 12999)
	host._sync_cinema_toolbar(13000)
	check(host.toolbar_shown and host._cinema_hide_at == 15999, "Aiming at a toolbar control renews the timeout")
	host._sync_cinema_toolbar(15999); host.refresh(); bar.sync()
	check(not host.toolbar_shown and not host._backdrop.visible and not host.depth.enabled, "Idle collapse removes the panel without starting auto 3D")
	check(host._buttons.size() == 1 and host._buttons[0].target == host.WEB and host._ray_blockers.is_empty(), "Only the far page remains interactive")
	bar.near_hands.clear(); bar._hide_controls()
	var bottom: Vector3 = (bar.global_position - eye).normalized()
	var behind: Vector2 = host.page_point(eye, bottom)
	check(Rect2(0, 0, 1, 1).has_point(behind), "The hidden footer also overlaps the film in this fixture")
	var now := Time.get_ticks_msec()
	for gaze in [true, false]:
		host.eye_pointers[hand] = gaze
		for ray in [direction, bottom]:
			bar.observe_ray(hand, eye, ray, true, now)
			bar.observe_ray(hand, eye, ray, true, now + 500)
			check(not bar.visible and host.ray_hit(eye, ray).get("target") == host.WEB, "Looking through either hidden row reaches the film without revealing anything")
			now += 600
	var count: int = platform.pointers.size()
	host.press_pointer(hand, eye, direction, true); host.release_pointer(hand, eye, direction, true)
	check(platform.pointers.size() >= count + 2 and platform.pointers[count][0] == "down" and not host.toolbar_shown, "A tap through the former toolbar reaches Gecko")
	host.eye_pointers[hand] = true
	var below: Vector3 = (host.page_world_point(Vector2(.5, 1.08)) - eye).normalized()
	bar.observe_ray(hand, eye, below, true, now)
	check(not bar.visible, "Sweeping past the lower edge does not flash the footer")
	bar.observe_ray(hand, eye, below, true, now + bar.ENTER_MS)
	check(bar.visible and host.chrome_hidden(), "Dwelling just below the screen reveals the footer alone")
	bar.observe_ray(hand, eye, direction, true, now + 1000)
	check(bar.visible, "There is time to reach a footer placed to the side")
	var icon: Dictionary = bar._buttons.filter(func(b): return b.target == bar.CHROME)[0]
	var toggle: Vector3 = (icon.node.global_position - eye).normalized()
	host.press_pointer(hand, eye, toggle, true); host.release_pointer(hand, eye, toggle, true)
	check(host.toolbar_shown and host.global_transform.is_equal_approx(pose), "The footer restores the toolbar exactly where it was moved")
	host.eye_pointers.erase(hand)
	# The trigger beside the page, B with nothing to go back to and the menu button bring it back.
	var away := Vector3.UP
	check(host.ray_hit(eye, away).is_empty(), "This ray meets nothing of the browser")
	host.toolbar_shown = false; host.refresh()
	host.press_pointer(hand, eye, away, false)
	check(not host.toolbar_shown, "A press without a tracked ray does nothing")
	check(host.press_pointer(hand, eye, away, true) and host.toolbar_shown, "A trigger press beside the page brings the hidden rows back")
	check(host.global_transform.is_equal_approx(pose) and not host.has_pointer_capture(), "where they were, holding nothing")
	var generation: int = host._buttons_generation
	host.press_pointer(hand, eye, away, true)
	check(host._buttons_generation == generation, "With the rows up it changes nothing")
	host.toolbar_shown = false; host.refresh()
	var acted: int = platform.actions.size()
	platform.browser.back = true
	browser.next_poll = 0; browser.tick()
	browser.menu.navigate_back()
	check(not host.toolbar_shown and platform.actions.size() == acted + 1, "B still goes back a page while there is one")
	platform.browser.back = false
	browser.next_poll = 0; browser.tick()
	browser.menu.navigate_back()
	check(host.toolbar_shown and platform.actions.size() == acted + 1, "B without a page to go back to brings the rows back")
	host.toolbar_shown = false; host.refresh()
	main._toggle_player_menu()
	check(host.toolbar_shown and host.visible, "The menu button brings the rows back first")
	host.sync_fullscreen({"fullscreen": true})
	check(host.chrome_hidden() and not host.depth.enabled, "Automatic fullscreen collapse also leaves 3D off")
	host.sync_fullscreen({"fullscreen": false})
	# A wide page leaves a gap above the lower edge of the actual screen.
	host.page_size = Vector2(2.88, .9); host.refresh()
	var wide: Dictionary = host.page_layout()
	var edge: Vector3 = wide.pose * Vector3(0, -float(host.cinema().height) * .58, 0)
	var edge_ray := (edge - eye).normalized()
	check(host.page_point(eye, edge_ray).y > 1.16, "Letterboxed page ends well before the screen's reveal strip")
	bar.near_hands.clear(); bar.entered = -1; bar._hide_controls()
	bar.observe_ray(hand, eye, edge_ray, true, now + 2000)
	bar.observe_ray(hand, eye, edge_ray, true, now + 2200)
	check(bar.visible and host.chrome_hidden(), "A hand at the physical screen edge reveals the footer below a letterboxed page")
	host.page_size = host.RECT.size
	host.set_mode("floating"); host.refresh()
	check(host.toolbar_shown, "The projected collapse does not transfer to the floating page")
	host.set_toolbar_shown(false)
	check(host.depth.enabled, "Floating manual hide still honors auto 3D")
	host.depth.enabled = false; host.depth.auto_3d_hidden = false
	host.set_mode("cinema"); host.refresh()
	for state in ["tabs", "history", "settings", "address", "home"]:
		match state:
			"tabs": browser.tabs_open = true
			"history": browser.history.opened = true
			"settings": host.depth_settings = true
			"address": browser.action(browser.BASE + 3)
			"home": browser.data.url = "about:blank"
		host.refresh(); host._cinema_hide_at = 0; host._process(0)
		check(host.toolbar_shown and host._cinema_hide_at > 0, "No idle collapse during " + state)
		browser.tabs_open = false; browser.history.reset(); host.depth_settings = false
		browser.menu.system_text_input.cancel("web_browser"); browser.data.url = platform.browser.url
	host.set_mode("floating"); host.refresh()
	check(host.chrome_hidden(), "The floating page remembers a previous manual hide")
	host.set_toolbar_shown(true); host.set_mode("cinema"); host.refresh()

func check_facing(host: Node3D, eye: Vector3) -> void:
	var facing := (eye - host.to_global(host.move_centre())).normalized()
	check(host.global_basis.z.normalized().dot(facing) > 0.9999 and absf(host.global_basis.x.y) < 0.001, "Near bar normal faces the headset from its own centre without roll")
func star_texture(host: Node3D) -> Texture2D:
	var button: Dictionary = host._buttons.filter(func(item): return item.target == host.browser.BASE + 4)[0]
	for child in button.node.get_children():
		if child is MeshInstance3D: return child.material_override.albedo_texture
	return null
