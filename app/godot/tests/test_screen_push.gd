extends SceneTree
## Pushing a screen away: as fast to look at far off as nearby, resizing likewise, and the choice to
## let the screen grow as it goes. Real grip and trigger routes, synthetic tracking.
const InputMain := preload("res://tests/test_controller_bindings.gd").InputMain
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Move := preload("res://scripts/interface_move.gd")
const Growth := preload("res://scripts/screen_growth.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const PipWindow := preload("res://scripts/video_pip_window.gd")
const HAND := "right_hand"
var checks := 0
var failures: Array[String] = []
var main: Node
var video: Node3D

func _initialize() -> void: run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func near(a: float, b: float, share := 0.001) -> bool: return absf(a - b) <= absf(b) * share

func place(distance: float, scale := 1.0, upright := false) -> void:
	video.cinema.enabled = false; video.cinema.bottom = null
	video.set_screen_scale(scale); video.screen_distance = distance
	video.set_flat_world_pose(Transform3D(Basis.IDENTITY, main.head_pose.origin + Vector3(0, 0, -distance)))
	if upright: video.cinema.configure(video, true, main.head_pose)
	video._apply_geometry(); video.panel.visible = true

func stick(value: Vector2) -> void:
	main._update_flat_grab_stick(Vector2.ZERO, value, 0.1)
	main._process_sticks(Vector2.ZERO, value, 0.1)
	main._update_interface_move()

func hold(way: String) -> void:
	var point: Vector3 = video.panel.to_global(Vector3(0.1, -0.05, 0) * video.screen_scale)
	var origin: Vector3 = main.head_pose.origin + Vector3(0.2, -0.3, -0.05)
	main.pose = Move.ray_pose(origin, point - origin)
	main.rays = {HAND: [origin, (point - origin).normalized()]}
	if way == "grip": main._on_controller_button("grip_click", HAND)
	else: main._begin_grab(HAND)
	check(not main.interface_move.capture.is_empty() if way == "grip" else not main._grab.is_empty() and not main._grab.has("resize"), "%s holds the screen, not a corner of it, at %.1f m" % [way, away()])
	stick(Vector2.ZERO)

func let_go(way: String) -> void:
	stick(Vector2.ZERO)
	if way == "grip": main._on_controller_release("grip_click", HAND)
	else: main._grab = {}

func away() -> float: return main._surface_distance(video)
func width() -> float: return video._flat.size.x
func look() -> float: return width() / away()

func speed_rules() -> void:
	for distance in [0.1, 0.7, 1.5]: check(near(Move.pushed(distance, 0.15), distance + 0.15), "Within 2 m a push is what it was")
	check(near(Move.pushed(10.0, 0.0015), 10.0 + 0.0075, 0.0001), "At 10 m it goes five times as fast")
	for distance in [0.5, 1.9, 6.0, 40.0]: check(near(Move.pushed(Move.pushed(distance, 1.3), -1.3), distance), "The way back ends where it began")
	check(near(Move.far_size_gain(1.0), 1.0) and near(Move.far_size_gain(2.0), 1.0) and near(Move.far_size_gain(8.0), 2.0) and near(Move.far_size_gain(50.0), 3.0), "Resizing speeds up with distance, to three times")
	for distance in [0.1, 1.0, 5.0]: check(near(Growth.size_at(distance), distance), "Up to 5 m it only keeps its look")
	var before := 1.0
	for distance in range(5, 50):
		var wider := Growth.size_at(distance + 1.0) / (distance + 1.0)
		check(wider > before, "Beyond 5 m it widens all the way: %d" % distance); before = wider

func routes() -> void:
	for upright in [false, true]:
		for way in ["grip", "trigger"]:
			for grows in [false, true]:
				var where := "%s, upright %s, grows %s" % [way, upright, grows]
				main._set_screen_push_grows(grows)
				place(2.0, 1.0, upright)
				var start: Transform3D = video.flat_pose
				var bottom: float = video.cinema.content_bottom(video).origin.y if upright else 0.0
				hold(way)
				var seen := look(); var steps := 0
				while away() < 4.5: stick(Vector2(0, 1)); steps += 1
				check(near(look(), seen) if grows else near(width(), video._screen_base.x), "Nearby it keeps its look, or its size: " + where)
				while away() < 18.0 and steps < 100: stick(Vector2(0, 1)); steps += 1
				check(away() < 21.0 and steps < 40, "18 m takes under three seconds (%d): %s" % [steps, where])
				if grows: check(width() > 20.0 and width() < 27.0, "There it is a giant screen (%.1f m): %s" % [width(), where])
				while away() < 49.99 and steps < 100: stick(Vector2(0, 1)); steps += 1
				check(near(away(), 50.0) and steps < 50, "The far limit is 50 m, in under five seconds (%d): %s" % [steps, where])
				check(look() > seen * 1.7 if grows else near(width(), video._screen_base.x), "At the limit: " + where)
				if upright: check(absf(video.cinema.content_bottom(video).origin.y - bottom) < 0.01, "An upright screen keeps its bottom edge: " + where)
				let_go(way)
				hold(way)
				check(near(away(), 50.0), "It can be taken hold of again out there: " + where)
				while away() > 2.0 and steps < 200: stick(Vector2(0, -1)); steps += 1
				let_go(way)
				main._push_screen(2.0 - away())
				check(near(video.screen_scale, 1.0, 0.002) and video.flat_pose.origin.distance_to(start.origin) < 0.02, "Pulled back it is the screen it was (%.4f): %s" % [video.screen_scale, where])

func other_ways() -> void:
	main._set_screen_push_grows(true)
	place(2.0)
	main._on_playback_adjustment("screen_distance", 24.0)
	check(near(away(), 24.0) and width() > 29.0 and width() < 35.0, "The distance slider grows it too (%.1f m)" % width())
	main._on_playback_adjustment("screen_distance", 2.0)
	check(near(video.screen_scale, 1.0), "And its reset brings the size back")
	# The largest size is reached on the way: the cut must not stay after the way back.
	place(2.0, 4.0)
	main._on_playback_adjustment("screen_distance", 50.0)
	check(near(video.screen_scale, Growth.SCALE_LIMIT), "A large screen stops at the largest size")
	main._on_playback_adjustment("screen_distance", 2.0)
	check(near(video.screen_scale, 4.0), "And still returns to its own (%.3f)" % video.screen_scale)
	main._on_playback_adjustment("screen_distance", 50.0)
	main._save_screen()
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	check(saved.get_value("screen", "push_grows", false) == true and near(saved.get_value("screen", "scale", 0.0), Growth.SCALE_LIMIT), "Choice and size are saved")
	var size: float = video.screen_scale
	video.scale_limit = video.SCALE_LIMITS.y
	main._restore_flat_video_settings()
	check(near(video.screen_scale, size) and near(video.screen_distance, 50.0), "A restart keeps such a size")
	place(20.0, 20.0)
	main._reset_picture()
	check(near(video.screen_scale, 1.0) and near(away(), 2.0), "The reset still ends at 100% and 2 m")
	place(3.0)
	main.portrait_screen.active = true
	check(not main._screen_grows(), "A cut-out person keeps their size")
	main.portrait_screen.active = false
	main._cinema_screen_saved = {"source": "hall"}
	check(not main._screen_grows(), "A hall's own screen keeps the hall's rules")
	main._cinema_screen_saved = {}
	check(main._screen_grows(), "A free one grows")
	main._set_screen_push_grows(false)
	check(video.scale_limit == video.SCALE_LIMITS.y and not main._screen_grows(), "Switched off, the old limit is back")

func resizing() -> void:
	for way in ["grip", "trigger"]:
		for case in [[2.0, 1.0], [8.0, 2.0], [32.0, 3.0]]:
			place(case[0]); hold(way)
			stick(Vector2(1, 0))
			check(near(video.screen_scale, exp(0.06 * case[1])), "%s, %d m: right enlarges %d times as fast (%.3f)" % [way, case[0], case[1], video.screen_scale])
			check(near(away(), case[0]), "And moves nothing")
			stick(Vector2(-1, 0))
			check(near(video.screen_scale, 1.0), "%s: left takes it back" % way)
			let_go(way)
	# A locked screen is not even taken hold of, so nothing may resize it.
	place(3.0); hold("trigger")
	main.settings.set_value("screen", "edit_locked", true)
	stick(Vector2(1, 0)); stick(Vector2(0, 1))
	check(near(video.screen_scale, 1.0) and near(away(), 3.0), "A locked screen stays as it is")
	main.settings.set_value("screen", "edit_locked", false)
	let_go("trigger")

func corners() -> void:
	for distance in [2.0, 20.0, 50.0]:
		place(distance)
		for index in 4:
			var corner: Vector3 = video.panel.to_global(video.screen_corner(index)) - main.head_pose.origin
			check(video.corner_at(main.head_pose.origin, corner) == index, "Corner %d can be pointed at from %d m" % [index, distance])
		check(video.corner_at(main.head_pose.origin, Vector3.FORWARD) < 0, "The middle is no corner at %d m" % distance)

## A single picture takes the same pushes, the same resizing and the same choice to grow.
func photos() -> void:
	var photo: Node3D = preload("res://scripts/photo_display.gd").new(); photo.auto_depth = false; photo.history_enabled = false
	root.add_child(photo); photo.set_process(false); photo.gallery.set_process(false)
	var fixture := Image.create(64, 48, false, Image.FORMAT_RGB8); fixture.fill(Color.CORNFLOWER_BLUE)
	photo._texture = ImageTexture.create_from_image(fixture)
	fixture.save_png("user://screen-push.png"); photo.local_uri = ProjectSettings.globalize_path("user://screen-push.png")
	photo.queue.assign(range(3).map(func(number): return {"uri": photo.local_uri, "title": "Push fixture %d" % number})); photo.index = 1
	photo.view_camera = video.view_camera
	main.photo = photo; main.photo_active = true
	for way in ["grip", "trigger"]:
		for case in [[2.0, 1.0], [8.0, 2.0], [32.0, 3.0]]:
			place_photo(case[0]); hold_photo(way); stick(Vector2(1, 0))
			check(near(photo.screen_scale, exp(0.12 * case[1])) and near(main._surface_distance(photo), case[0]), "Picture, %s, %d m: right enlarges %d times as fast (%.3f)" % [way, case[0], case[1], photo.screen_scale])
			let_go_photo(way)
		for grows in [false, true]:
			main._set_screen_push_grows(grows)
			var where := "%s, grows %s" % [way, grows]
			place_photo(2.0); hold_photo(way)
			var steps := 0
			while main._surface_distance(photo) < 4.0: stick(Vector2(0, 1)); steps += 1
			var far: float = main._surface_distance(photo)
			check(near(photo.screen_scale, far / 2.0 if grows else 1.0), "Picture: nearby it keeps its look, or its size (%.2f at %.1f m): %s" % [photo.screen_scale, far, where])
			while main._surface_distance(photo) < 49.99 and steps < 100: stick(Vector2(0, 1)); steps += 1
			check(steps < 50 and near(photo.screen_scale, Growth.size_at(50.0) / 2.0 if grows else 1.0), "Picture: 50 m in under five seconds (%d), %.1f times its size: %s" % [steps, photo.screen_scale, where])
			let_go_photo(way); hold_photo(way)
			while main._surface_distance(photo) > 2.01 and steps < 200: stick(Vector2(0, -1)); steps += 1
			check(steps < 100, "Picture: taken hold of again out there and pulled back (%d): %s" % [steps, where])
			let_go_photo(way)
			main._push_screen(2.0 - main._surface_distance(photo))
			check(near(photo.screen_scale, 1.0, 0.002), "Picture: back where it was it is the size it was (%.4f): %s" % [photo.screen_scale, where])
			check(photo.index == 1, "Neither direction turns the page while it is held")
	check(near(video.screen_scale, 1.0), "The film's screen stays as it was")
	photo_sizes(photo)
	# The wall of pictures keeps to its own size, whatever the choice.
	photo.gallery.mode = photo.gallery.Layout.WALL
	check(not main._screen_grows(), "A wall does not grow")
	if photo.gallery.overview():
		for case in [[2.0, 1.0], [8.0, 2.0]]:
			photo.gallery.set_view_distance(case[0]); photo.gallery.set_view_scale(1.0)
			check(near(main._held_distance(), case[0]), "The wall's own distance sets how fast it is resized")
			var size: float = photo.gallery.view_scale
			main._zoom_photo(0.06 * Move.far_size_gain(main._held_distance()), HAND)
			check(photo.gallery.view_scale > size, "The wall is resized (%.3f)" % photo.gallery.view_scale)
	else: check(false, "The wall is up")
	main.photo = null; main.photo_active = false; main._set_screen_push_grows(false); photo.free()

## Everything else that changes how far away a picture stands, and what is kept of its size.
func photo_sizes(photo: Node3D) -> void:
	main._set_screen_push_grows(true)
	place_photo(3.0)
	main._on_photo_adjustment("screen_distance", 24.0)
	var giant: float = Growth.size_at(24.0) / 3.0
	check(near(photo.screen_scale, giant), "The distance slider grows a picture too (%.1f)" % photo.screen_scale)
	main._save_photo_adjustments()
	var saved := ConfigFile.new(); saved.load(main.settings_path)
	main.settings.save(main.settings_path); saved.load(main.settings_path)
	photo.scale_limit = photo.PHOTO_SCALE_LIMITS.y; photo.push_grows = false; photo.screen_scale = 1.0
	photo.restore_view_settings(saved)
	check(photo.push_grows and photo.scale_limit == Growth.SCALE_LIMIT and near(photo.screen_scale, giant) and near(photo.screen_distance, 24.0), "A restart keeps the choice and the size")
	main._on_photo_adjustment("screen_distance", 3.0)
	check(near(photo.screen_scale, 1.0), "And its reset brings the size back (%.3f)" % photo.screen_scale)
	# Opened from a wall where a picture was last left nearer: it must not fill the room there.
	var gallery: Node3D = photo.gallery
	gallery.mode = gallery.Layout.WALL; gallery.focus = 1
	var head: Transform3D = gallery._view_head()
	gallery.remember_focus_pose(head * Transform3D(Basis.IDENTITY, Vector3(0, 0, -3.0))); gallery.focus = -1
	photo.set_screen_scale(giant); photo.set_screen_distance(24.0)
	gallery.focus = 1; gallery._place_focus(); gallery._size_for_focus()
	check(near(photo.screen_scale, 1.0) and near(photo.screen_distance, 3.0), "A picture opened from the wall at 3 m has its size for 3 m (%.3f)" % photo.screen_scale)
	gallery.set_focus_distance(12.0)
	check(near(photo.screen_scale, Growth.size_at(12.0) / 3.0), "Opened from the wall it grows by the slider as well (%.2f)" % photo.screen_scale)
	gallery.set_focus_distance(3.0)
	main._set_screen_push_grows(false)
	gallery.set_focus_distance(12.0)
	check(near(photo.screen_scale, 1.0), "Switched off it keeps its size")
	gallery.focus = -1; gallery.mode = gallery.Layout.SINGLE; gallery._viewing_offsets.clear()
	photo.inspect = true; main._set_screen_push_grows(true)
	check(not main._screen_grows(), "The magnifier moves only its own window")
	photo.inspect = false
	check(main._screen_grows(), "A single picture grows")

func let_go_photo(way: String) -> void:
	stick(Vector2.ZERO)
	main._on_controller_release("grip_click" if way == "grip" else "trigger_click", HAND)

func place_photo(distance: float) -> void:
	var photo: Node3D = main.photo
	photo.set_screen_scale(1.0); photo.set_screen_distance(distance)
	photo.set_flat_world_pose(Transform3D(Basis.IDENTITY, main.head_pose.origin + Vector3(0, 0, -distance)))
	photo._apply_geometry(); photo.panel.visible = true

func hold_photo(way: String) -> void:
	var origin: Vector3 = main.head_pose.origin + Vector3(0.2, -0.3, -0.05)
	var along: Vector3 = main.photo.panel.global_position - origin
	main.pose = Move.ray_pose(origin, along); main.rays = {HAND: [origin, along.normalized()]}
	main._on_controller_button("grip_click" if way == "grip" else "trigger_click", HAND)
	check(not main.interface_move.capture.is_empty() if way == "grip" else not main._grab.is_empty() and not main._grab.has("resize") and not main._grab.get("tap_only", false), "%s holds the picture at %.1f m" % [way, main._surface_distance(main.photo)])
	stick(Vector2.ZERO)

## The choice as it is clicked, in both layouts.
func choosing(menu: Node3D) -> void:
	var layout := Prefs.new()
	var before: RefCounted = Menu.layout_prefs
	Menu.layout_prefs = layout
	menu.adjustment_requested.connect(main._on_playback_adjustment)
	for look_name in ["classic", "modern"]:
		layout.layout = look_name
		main._set_screen_push_grows(false); place(2.0)
		menu.visible = true; menu.section = 1; menu._adjustment = "screen"; menu._expanded_screen_group = Menu.SCREEN_PLACEMENT_GROUP; menu.refresh()
		check(menu._modern_finish() == (look_name == "modern"), "The %s layout is up" % look_name)
		for on in [true, false]:
			var target: int = Menu.SCREEN_PUSH + (1 if on else 0)
			check(menu._buttons.any(func(button): return button.target == target and button.enabled), "%s: the choice is there" % look_name)
			menu._activate(target)
			check(main.settings.get_value("screen", "push_grows", null) == on, "%s: clicking it sets %s" % [look_name, on])
			menu.refresh()
			check(is_equal_approx(menu._adjust_rows[451].span.y, log(9000.0)) == on or is_equal_approx(menu._adjust_rows[451].span.y, 9000.0) == on, "%s: the size slider reaches as far as the size" % look_name)
	menu.adjustment_requested.disconnect(main._on_playback_adjustment)
	menu.visible = false
	photo_choice(layout)
	Menu.layout_prefs = before

## The same choice on a picture's own page. The wall and an immersive picture have no such row.
func photo_choice(layout: RefCounted) -> void:
	for look_name in ["classic", "modern"]:
		layout.layout = look_name
		var menu: Node3D = preload("res://scripts/modern_ui/photo.gd").new() if look_name == "modern" else preload("res://scripts/photo_menu.gd").new()
		if "ui_prefs" in menu: menu.ui_prefs = layout
		root.add_child(menu); menu.set_process(false)
		var state := {"has_image": true, "count": 3, "geometry": 0, "layout": 0, "screen_distance": 3.0, "screen_scale": 1.0}
		menu.state_provider = func() -> Dictionary:
			var on: bool = main.settings.get_value("screen", "push_grows", false)
			return state.merged({"screen_push_grows": on, "screen_scale_limit": Growth.SCALE_LIMIT if on else 30.0}, true)
		menu.setting_requested.connect(main._on_photo_adjustment)
		main._set_screen_push_grows(false)
		menu.visible = true; menu._adjustment = "photo_view"; menu.refresh()
		check(menu._modern_finish() == (look_name == "modern"), "Picture page, %s layout" % look_name)
		for on in [true, false]:
			var target: int = Menu.SCREEN_PUSH + (1 if on else 0)
			check(menu._buttons.any(func(button): return button.target == target and button.enabled), "%s: a picture's page has the choice" % look_name)
			menu._activate(target)
			check(main.settings.get_value("screen", "push_grows", null) == on and menu._adjustment == "photo_view", "%s: clicking it there sets %s, for films as well, and the page stays" % [look_name, on])
			check(near(menu._adjust_rows[451].span.y, Growth.SCALE_LIMIT if on else 30.0), "%s: a picture's size slider reaches as far" % look_name)
		for other in [{"layout": 2, "gallery_focus": -1}, {"geometry": 2}]:
			var kept := state.duplicate(); state.merge(other, true); menu.refresh()
			check(not menu._buttons.any(func(button): return button.target in [Menu.SCREEN_PUSH, Menu.SCREEN_PUSH + 1]), "%s: no such row for %s" % [look_name, other])
			state.clear(); state.merge(kept)
		menu.free()

func small_window() -> void:
	var window := PipWindow.new(); root.add_child(window)
	window.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, -7.5)); window.visible = true
	check(window.plane_point(Vector3(0, 1.6, 0), Vector3.FORWARD) != null, "A small window at its far limit is still within the ray")
	window.free()

func run() -> void:
	main = InputMain.new(); main.settings_path = "user://screen-push.cfg"
	video = Video.new(); video.history_enabled = false
	root.add_child(video); video.set_process(false); main.video = video
	video.local_uri = "file:///push.mp4"; video.media.begin(1); video.media.format = {"width": 1920, "height": 1080}
	video.platform = preload("res://tests/test_player_menu.gd").Host.new()
	var camera := Camera3D.new(); root.add_child(camera); camera.global_transform = main.head_pose; video.view_camera = camera
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false); main.player_menu = menu
	main.recent_menu = preload("res://scripts/library_menu.gd").new(); main.recent_menu.visible = false
	menu.state_provider = main._menu_state; menu.visible = false
	main.screen_rotation_control = main.ScreenRotationControl.new(); root.add_child(main.screen_rotation_control)
	main.screen_edit_lock.control = main.ScreenEditLock.CornerControl.new(); root.add_child(main.screen_edit_lock.control)
	speed_rules(); routes(); other_ways(); resizing(); corners(); choosing(menu); photos(); small_window()
	main.screen_rotation_control.free(); main.screen_edit_lock.control.free()
	main.recent_menu.free(); menu.free(); camera.free(); video.free(); main.free()
	for failure in failures: push_error(failure)
	print("Screen push: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
