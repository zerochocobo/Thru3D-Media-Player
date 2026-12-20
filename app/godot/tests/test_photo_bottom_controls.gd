extends SceneTree
const Controls := preload("res://scripts/photo_magazine_controls.gd")
const RayMenu := preload("res://scripts/ray_menu.gd")
const Gaze := preload("res://scripts/gaze_pinch.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
var folder := "user://photo-bottom-controls"
var entries: Array[Dictionary] = []
var app: Node3D
var controls: Node3D

class Harness extends "res://scripts/main.gd":
	var rays := {}
	func _ray(hand: String) -> Variant: return rays.get(hand)
	func _input_focused() -> bool: return true
	func _head_tracked() -> bool: return true
	func _controller_allowed(_hand: String) -> bool: return true

func _initialize() -> void: run.call_deferred()
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func settle() -> void:
	var deadline := Time.get_ticks_msec() + 5000
	while app.photo.snapshot().loading and Time.get_ticks_msec() < deadline: await create_timer(0.01).timeout
	# Like test_puzzle_mode, this fixture supplies active tracked input. Another
	# desktop test window taking focus must not simulate a suspended headset.
	app._background_app_paused = false
	app.photo.finish_transition()
	check(not app.photo.snapshot().loading and app.photo.error.is_empty(), "Photo completes production presentation")

func open_photo(layout: int) -> void:
	app.rays.clear(); app._grab.clear(); app.interface_move.cancel(); app.photo_hands.cancel()
	app._controller_consumed.clear(); app.controller_bindings.restore_all()
	app.photo.close_image(); app.photo.auto_depth = false; app.photo.spatial_preferred = false
	app.photo.set_layout_mode(0)
	app.photo.open_image(entries[0].uri, entries[0].title, entries); await settle()
	app.photo.set_projection(0); app.photo.set_stereo_layout(0); app.photo.set_screen_curve(0)
	app.photo.set_flat_world_pose(app.xr_camera.global_transform * Transform3D(Basis.IDENTITY, Vector3(0, 0, -3)))
	app.photo.set_layout_mode(layout); await settle()
	app.photo.gallery._process(0.01)
	if layout in [2, 3]:
		app.photo.gallery.activate(0); await settle(); app.photo.gallery._process(1.0)
	app.recent_menu.dismiss(); app.photo_menu.dismiss(); app.music_menu.dismiss()
	controls.sync()

func aim(point: Vector3, hand: String = "right_hand") -> Array:
	var origin: Vector3 = app.xr_camera.global_position
	var ray := [origin, (point - origin).normalized()]
	app.rays[hand] = ray
	return ray

func reveal() -> void:
	controls.dismiss(); controls._entered_ms = -1; controls._last_near_ms = -1
	var now := Time.get_ticks_msec()
	controls.sync(now - Controls.ENTER_MS)
	check(not controls.visible, "Wake dwell prevents flashes")
	controls.sync(now)
	check(controls.visible, "Pointing at the photo or control region reveals controls")

func button(target: int) -> Dictionary:
	for item in controls._buttons:
		if item.target == target: return item
	return {}

func tap(target: int, hand: String = "right_hand") -> void:
	controls.sync()
	var item := button(target)
	check(not item.is_empty() and item.enabled, "Action enabled: %d" % target)
	if item.is_empty(): return
	aim(item.node.global_position, hand); reveal()
	app._on_controller_button("trigger_click", hand)
	app._on_controller_release("trigger_click", hand)

func visibility_checks() -> void:
	for layout in [0, 1, 2, 3, 4]:
		await open_photo(layout)
		check(not controls.visible, "No rays keeps layout %d hidden" % layout)
		aim(app.photo.panel.global_position); reveal()
		check(app._active_menu() == null, "Photo wake does not reserve menu input")
		check(not button(Controls.RETURN_TO_WALL).is_empty() == (layout in [2, 3]), "Return follows wall origin")
		check(controls._buttons.size() == (6 if layout == 4 else (4 if layout in [2, 3] else 3)), "Correct operations for layout %d" % layout)
		var now := Time.get_ticks_msec()
		controls.sync(now); app.rays.clear(); controls.sync(now + Controls.LEAVE_MS - 1)
		check(controls.visible, "Leaving briefly retains the row")
		controls.sync(now + Controls.LEAVE_MS)
		check(not controls.visible, "Both rays absent hides the row")
		var target: Vector3 = button(Controls.ROTATE_IMAGE).node.global_position
		var ray := aim(target)
		check(not controls.press_pointer("right_hand", ray[0], ray[1], true), "Hidden target cannot be clicked")
		reveal()
		aim(app.photo.panel.global_position, "left_hand"); app.rays.erase("right_hand")
		controls.sync(now + 1000)
		check(controls.visible, "Either hand keeps the controls awake")
		for panel in [app.photo_menu, app.recent_menu, app.music_menu]:
			panel.visible = true; controls.sync()
			check(not controls.visible, "An open panel suppresses attached controls")
			panel.dismiss(); reveal()
		app.photo.toggle_inspect(); controls.sync()
		check(not controls.visible, "Magnifier owns photo input")
		app.photo.close_inspect()
		if layout in [2, 3]:
			app.photo.gallery.return_focus(); app.photo.gallery._process(1.0); controls.sync()
			check(not controls.visible, "Wall overview has no full-photo controls")

func gaze_checks() -> void:
	await open_photo(0)
	aim(app.photo.panel.global_position); reveal()
	for distance in [1.5, 3.0, 6.0]:
		for zoom in [1.0, 1.7]:
			app.photo.set_hand_scale(zoom)
			app.photo.set_flat_world_pose(app.xr_camera.global_transform * Transform3D(Basis.IDENTITY, Vector3(0, 0, -distance)))
			controls.sync()
			var centre: Node3D = button(Controls.ROTATE_IMAGE).node
			var eye: Vector3 = app.xr_camera.global_position
			var edge := Vector3.RIGHT * Controls.DIAMETER * 0.5
			var span := rad_to_deg((centre.to_global(edge) - eye).angle_to(centre.to_global(-edge) - eye))
			check(absf(span - Controls.ANGLE_DEGREES) < 0.06, "Same angular button diameter at %s m, zoom %s: %s" % [distance, zoom, span])
			edge = Vector3.UP * Controls.DIAMETER * 0.5
			var height := rad_to_deg((centre.to_global(edge) - eye).angle_to(centre.to_global(-edge) - eye))
			check(absf(height - span) < 0.04, "Buttons stay round at %s m, zoom %s" % [distance, zoom])
			var next: Node3D = button(Controls.NEXT_IMAGE).node
			var ray := aim(next.to_global(Vector3.DOWN * 0.085))
			check(not controls.owns_ray(ray[0], ray[1]), "Controller still aims exactly")
			RayMenu.eye_rays["right_hand"] = ray
			var hit: Dictionary = controls.ray_hit(ray[0], ray[1])
			check(hit.get("snapped", false) and hit.target == Controls.NEXT_IMAGE and controls.input_menu() == controls, "Gaze near the edge selects next")
			controls.update_pointer("right_hand", ray[0], ray[1], true)
			check(controls._hover.get("right_hand") == Controls.NEXT_IMAGE, "Snapped gaze highlights the selected button")
			check(button(Controls.NEXT_IMAGE).hover_marks[0].visible, "Selected button has a visible rim")
			ray = aim(next.to_global(Vector3.DOWN * 0.11))
			RayMenu.eye_rays["right_hand"] = ray
			check(controls.owns_ray(ray[0], ray[1]), "Gaze retains a selected button through slight drift")
			ray = aim(centre.global_position)
			RayMenu.eye_rays["right_hand"] = ray
			check(controls.ray_hit(ray[0], ray[1]).get("target") == Controls.ROTATE_IMAGE, "A direct hit wins immediately")
			ray = aim(centre.to_global(Vector3.UP * 0.135))
			RayMenu.eye_rays["right_hand"] = ray
			check(not controls.owns_ray(ray[0], ray[1]), "Picture edge remains available to swipe")
			RayMenu.eye_rays.clear()
	var target: Node3D = button(Controls.NEXT_IMAGE).node
	app._grab = {"hand": "right_hand"}; controls.sync()
	app._grab.clear(); controls.sync()
	check(is_instance_valid(target) and target == button(Controls.NEXT_IMAGE).node, "Dragging reuses the controls")
	var press := aim(target.to_global(Vector3.DOWN * 0.085))
	RayMenu.eye_rays["right_hand"] = press
	check(controls.press_pointer("right_hand", press[0], press[1], true), "Near-edge gaze pinch activates the button")
	RayMenu.eye_rays.clear()
	await settle()
	check(app.photo.index == 1, "Near-edge gaze selects exactly one photo")
	app.photo.set_hand_scale(1.0)

func move_dot_checks() -> void:
	var dot: Node3D = app.eye_move_handle
	for layout in [0, 1, 2, 3, 4]:
		await open_photo(layout)
		var hand := "right_hand" if layout % 2 == 0 else "left_hand"
		aim(app.photo.panel.global_position, hand); reveal()
		app._update_eye_move_handle()
		check(not dot.visible, "Controllers keep grip movement without a dot")
		app.gaze_pinch._driving[hand] = true
		app._update_eye_move_handle()
		check(dot.visible and dot.menu == controls, "Gaze offers the full-photo dot in layout %d" % layout)
		if not dot.visible: return
		var low: float = -Controls.ROW_GAP if layout == 4 else 0.0
		check(dot.local.y < low - Controls.DIAMETER and dot.local.y > controls.to_local(controls.puzzle_pose().origin).y + 0.08, "Dot clears the buttons and puzzle entry")
		var rotate := aim(button(Controls.ROTATE_IMAGE).node.global_position, hand)
		RayMenu.eye_rays[hand] = rotate
		app._update_eye_move_handle()
		check(not dot.hovered(hand) and not app._eye_handle_press(hand), "A pinch on Rotate still belongs to the button")
		var ray := aim(dot.global_position, hand)
		RayMenu.eye_rays[hand] = ray
		app._update_eye_move_handle()
		check(dot.hovered(hand) and app._active_menu() == null and app._gaze_lands(hand, ray), "Dot takes a pinch outside the menu without button snap")
		var edge := aim(controls.to_global(dot.local + Vector3.DOWN * 0.04), hand)
		check(controls._near_photo_or_controls(edge[0], edge[1]), "Looking just below the dot keeps it visible")
		app.rays[hand] = ray
		var start: Vector3 = app.photo.panel.global_position
		var point: Vector3 = ray[0] + Vector3.FORWARD * 0.4
		var pointer: RefCounted = app.hand_pointers[hand]
		pointer.down = true; pointer.ray = ray
		var input := {"source":"hand", "pressed":true, "down":true, "tracked":true, "position":point}
		app._dispatch_hand_input({hand: input})
		check(app.interface_move.capture.get("photo_dot", false) and app.photo_hands.owners.is_empty() and not app.photo.gallery.has_capture(), "Only the picture move takes the pinch")
		input.pressed = false
		var lock := {"origin":ray[0], "direction":ray[1], "point":point}
		for step in [0.05, 0.10]:
			input.position = point + (Vector3.FORWARD if layout == 1 else Vector3.RIGHT) * step
			pointer.ray = Gaze.drag_ray(lock, input.position, 1.0)
			app.rays[hand] = pointer.ray
			app._dispatch_hand_input({hand: input})
			app._update_interface_move(); app._update_eye_move_handle()
		var moved: Vector3 = app.photo.panel.global_position
		check(moved.z < start.z - 0.05 if layout == 1 else moved.x > start.x + 0.05, "Hand moves the picture in layout %d" % layout)
		check(dot.held and dot.global_position.is_equal_approx(controls.to_global(dot.local)), "The dot follows the photo")
		pointer.down = false
		app._update_eye_move_handle()
		check(app.interface_move.capture.is_empty() and app.photo.index == 0 and not app.photo_menu.visible and not app.photo.gallery.returning, "Release neither changes pictures nor opens a menu")
		app.rays.clear(); RayMenu.eye_rays.clear()
		controls.sync(Time.get_ticks_msec() + Controls.LEAVE_MS + 1)
		app._update_eye_move_handle()
		check(not controls.visible and not dot.visible, "Dot hides with the photo controls")
		app.gaze_pinch._driving.clear()
		app.pinch_reach.cancel()

func aspect_checks() -> void:
	for layout in [0, 1, 2, 3]:
		for curve in [0.0, 90.0]:
			await open_photo(layout)
			app.photo.set_screen_scale(0.85)
			app.photo.set_screen_curve(curve)
			controls.sync()
			var row: Transform3D = controls.global_transform
			var next: Vector3 = button(Controls.NEXT_IMAGE).node.global_position
			for index in [1, 2]:
				tap(Controls.NEXT_IMAGE); await settle()
				app.photo.gallery._process(1.0); controls.sync()
				check(app.photo.index == index and is_equal_approx(app.photo._flat.size.aspect(), 0.5625 if index == 1 else 2.4),
					"Switching keeps the natural aspect of a portrait or wide photo")
				check(controls.global_transform.is_equal_approx(row), "Aspect cannot move, tilt or rescale the row in layout %d, curve %s" % [layout, curve])
				var ray := aim(next)
				# A gallery reload can hide the panel and restart the wake dwell.
				controls.sync(Time.get_ticks_msec() + Controls.ENTER_MS)
				check(controls.ray_hit(ray[0], ray[1]).get("target", -1) == Controls.NEXT_IMAGE, "Same Next ray after loading %d in layout %d, curve %s" % [index, layout, curve])
	app.photo.set_screen_scale(1.0)

func rotation_checks() -> void:
	for layout in [0, 1, 2, 3, 4]:
		await open_photo(layout)
		for curve in [0.0, 0.7]:
			app.photo.set_screen_curve(curve)
			var center: Vector3 = app.photo.panel.global_position
			var placement: Transform3D = app.photo.flat_pose
			var texture: Texture2D = app.photo._texture
			for turn in 4:
				tap(Controls.ROTATE_IMAGE, "left_hand" if turn % 2 else "right_hand")
				check(is_equal_approx(app.photo.screen_rotation, float((turn + 1) % 4) * 90), "Quarter turn %d in layout %d" % [turn, layout])
				check(app.photo.panel.global_position.is_equal_approx(center) and app.photo.flat_pose.is_equal_approx(placement), "Rotation preserves exact centre and placement")
				check(app.photo._texture == texture, "Rotation preserves decoded pixels")
				check(controls.global_basis.x.normalized().is_equal_approx((app.photo.global_transform * placement).basis.x.normalized()), "Row stays level during photo rotation")
				for corner in 4:
					var point: Vector3 = controls.to_local(app.photo.panel.to_global(app.photo.screen_corner(corner)))
					check(point.y >= 0.129, "Controls stay below the rotated image bounds")
				check(not app.photo.gallery.returning and not app.photo.gallery.has_capture(), "Button press cannot also close or drag a wall photo")
		# A selected photo retains its own session roll, never the next photo's roll.
		tap(Controls.ROTATE_IMAGE); tap(Controls.NEXT_IMAGE); await settle()
		app.photo.gallery._process(1.0)
		check(app.photo.index == (2 if layout == 4 else 1) and app.photo.screen_rotation == 0, "Navigation respects pair size and isolates rotations")
		tap(Controls.PREVIOUS_IMAGE); await settle(); app.photo.gallery._process(1.0)
		check(app.photo.index == 0 and app.photo.screen_rotation == 90, "Returning restores this photo's session rotation")

func rotation_shortcut_checks() -> void:
	await open_photo(0)
	var keys: RefCounted = app.controller_bindings
	var hand := "right_hand"
	check(keys.bindings("photo_rotate_left").is_empty() and keys.bindings("photo_rotate_right").is_empty(), "Photo rotation starts unassigned")
	check(keys.place("photo_rotate_left", keys.bind(hand, "by_button", keys.MODIFIERS), "photo").ok, "Bind a button without taking ordinary Back")
	check(keys.place("photo_rotate_right", keys.bind(hand, "stick_right", keys.MODIFIERS), "photo").ok, "Bind a stick without taking Next")
	aim(app.photo.panel.global_position)
	for modifier in keys.MODIFIERS: app._on_controller_button(modifier, hand)
	app._on_controller_button("by_button", hand); app._on_controller_button("by_button", hand)
	app._on_controller_release("by_button", hand)
	check(app.photo.screen_rotation == 270 and app.photo_active and app._active_menu() == null, "One counterclockwise turn per press without closing the photo")
	app._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	for tick in 3: app._process_sticks(Vector2.ZERO, Vector2.RIGHT, 0.1)
	check(app.photo.screen_rotation == 0 and app.photo.index == 0 and not app.photo.loading, "Held stick turns once without flipping pages")
	app._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	app._process_sticks(Vector2.ZERO, Vector2.RIGHT, 0.1)
	for modifier in keys.MODIFIERS: app._on_controller_release(modifier, hand)
	app._process_sticks(Vector2.ZERO, Vector2.ZERO, 0.1)
	check(app.photo.screen_rotation == 90, "A second push turns again")
	app._process_sticks(Vector2.ZERO, Vector2.RIGHT, 0.1); await settle()
	check(app.photo.index == 1 and app.photo.screen_rotation == 0, "The ordinary stick still advances to an upright page")
	app.photo.navigate(-1); await settle()
	check(app.photo.screen_rotation == 90, "Returning restores the shortcut's per-image turn")
	app.photo.set_projection(Geometry.Geometry.EQUIRECT_360)
	app._execute_shortcut("photo_rotate_right")
	check(not app._shortcut_allowed("photo_rotate_right") and app.photo.screen_rotation == 0, "Panoramas reject flat rotation on both button and stick paths")

func interaction_checks() -> void:
	await open_photo(2)
	aim(app.photo.panel.global_position); reveal()
	var ray: Array = app.rays.right_hand
	app._on_controller_button("trigger_click", "right_hand")
	check(app.photo.gallery.has_capture(), "Visible buttons do not intercept a photo press")
	controls.sync()
	check(controls.input_menu() == null, "Photo drag capture keeps priority")
	app._on_controller_release("trigger_click", "right_hand")
	check(app.photo.gallery.returning, "Existing photo click-to-close still works")
	for layout in [2, 3]:
		await open_photo(layout)
		var anchor: Transform3D = app.photo.gallery.anchor
		tap(Controls.RETURN_TO_WALL); app.photo.gallery._process(1.0)
		check(app.photo.gallery.focus < 0 and app.photo.gallery.mode == layout and app.photo.gallery.anchor.is_equal_approx(anchor), "Return restores the same wall placement")
	await open_photo(0)
	aim(app.photo.panel.global_position); reveal()
	app._grab = {"hand": "left_hand"}; controls.sync()
	check(controls._buttons.all(func(b): return not b.enabled) and controls.input_menu() == null, "Moving a photo disables actions")
	app._grab.clear()
	app.photo.queue_complete = false; controls.sync()
	check(not button(Controls.PREVIOUS_IMAGE).enabled, "Incomplete queues cannot wrap before the first image")
	app.photo.queue_complete = true; controls.sync()
	check(button(Controls.PREVIOUS_IMAGE).enabled, "Complete photo queues preserve wrap navigation")
	tap(Controls.ROTATE_IMAGE)
	app.photo.loading = true; controls.sync()
	check(controls._buttons.all(func(b): return not b.enabled), "In-flight decode disables image actions")
	app.photo.loading = false
	for projection in [Geometry.Geometry.HALF_EQUIRECT, Geometry.Geometry.FISHEYE, Geometry.Geometry.EQUIRECT_360]:
		app.photo.set_projection(projection)
		check(app.photo.screen_rotation == 0, "Planar rotation does not tilt an immersive photo")
		var forward := aim(app.xr_camera.global_position + Vector3.FORWARD)
		var old_button := aim(button(Controls.NEXT_IMAGE).node.global_position, "left_hand")
		var now := Time.get_ticks_msec()
		controls.sync(now); controls.sync(now + Controls.ENTER_MS + Controls.LEAVE_MS)
		check(not controls.visible and controls.input_menu() == null, "Projection %d keeps the row hidden while pointing" % projection)
		check(not controls.press_pointer("right_hand", forward[0], forward[1], true)
			and not controls.press_pointer("left_hand", old_button[0], old_button[1], true), "Immersive photos release bottom-row input")
	app.photo.set_projection(0)
	check(app.photo.screen_rotation == 90, "Returning to flat presentation restores its rotation")
	app.rays.clear(); aim(app.photo.panel.global_position)
	var flat_since := Time.get_ticks_msec()
	controls.sync(flat_since)
	check(not controls.visible, "Returning to flat presentation starts a fresh wake dwell")
	controls.sync(flat_since + Controls.ENTER_MS)
	check(controls.visible, "Flat photo controls can wake again")
	await open_photo(0)
	for stereo in [1, 2]:
		app.photo.set_stereo_layout(stereo)
		var center: Vector3 = app.photo.panel.global_position
		var texture: Texture2D = app.photo._texture
		tap(Controls.ROTATE_IMAGE)
		check(app.photo.stereo_sbs and app.photo.top_bottom == (stereo == 2) and app.photo._texture == texture, "Rotation preserves SBS/TB eye packing")
		check(app.photo.panel.global_position.is_equal_approx(center), "Stereo photo rotates around its centre")
	await open_photo(2)
	# A completed portrait presentation uses the same full-photo controls and wall origin.
	app.photo.portrait_requested = true; app.photo.portrait_enabled = true
	app.photo.gallery.visible = false; app.photo.panel.visible = true
	tap(Controls.RETURN_TO_WALL); app.photo.gallery._process(1.0)
	check(not app.photo.portrait_requested and app.photo.gallery.focus < 0, "Return exits portrait and closes the wall photo in one operation")
	await open_photo(2)
	aim(app.photo.panel.global_position); reveal()
	var back := aim(button(Controls.RETURN_TO_WALL).node.global_position)
	app.photo.set_projection(Geometry.Geometry.EQUIRECT_360); controls.sync()
	check(not controls.visible and not controls.press_pointer("right_hand", back[0], back[1], true), "Expanded panorama hides and disables the attached wall return")
	app._on_controller_button("menu_button", "left_hand")
	var menu: Node3D = app.photo_menu
	check(menu.visible, "The controller can still open the photo menu in a panorama")
	for target in [menu.PHOTO_PREVIOUS, menu.PHOTO_NEXT, menu.PHOTO_RETURN]:
		check(menu._buttons.any(func(item): return item.target == target and item.enabled), "The photo menu still offers action %d" % target)
	var menu_back: Array = menu._buttons.filter(func(item): return item.target == menu.PHOTO_RETURN)
	if not menu_back.is_empty():
		aim(menu_back[0].node.global_position)
		app._on_controller_button("trigger_click", "right_hand")
		app._on_controller_release("trigger_click", "right_hand")
		app.photo.gallery._process(1.0)
	check(app.photo.gallery.focus < 0 and app.photo.gallery.overview(), "The photo menu returns an expanded panorama to its wall")

func magazine_checks() -> void:
	await open_photo(4)
	aim(app.photo.panel.global_position); reveal()
	for item in controls._buttons:
		for other in controls._buttons:
			if item.target == other.target: continue
			check(not item.rect.intersects(other.rect), "Magazine and transport hit rectangles never overlap")
	tap(1); await settle()
	check(app.photo.index == 1, "Pair correction still moves one source image")
	tap(Controls.NEXT_IMAGE); await settle()
	check(app.photo.index == 3, "Normal magazine navigation still moves a spread")
	app.photo.magazine.right_to_left = true
	tap(Controls.PREVIOUS_IMAGE); await settle()
	check(app.photo.index == 1, "RTL navigation preserves source sequence")
	tap(2); await settle(); tap(Controls.NEXT_IMAGE); await settle()
	check(app.photo.index == 2, "A single magazine page advances by one")
	app.photo.select_image(5); await settle()
	aim(app.photo.panel.global_position); reveal()
	check(not button(Controls.NEXT_IMAGE).enabled and not button(1).enabled, "Last magazine page disables both forward operations")
	for language in ["en", "zh", "zh_Hant", "ja"]:
		I18n.use(language); controls.sync(); aim(app.photo.panel.global_position); reveal()
		for item in controls._buttons:
			var origin: Vector3 = item.node.to_global(Vector3(0, 0, 1))
			controls.update_pointer("right_hand", origin, -controls.global_basis.z, true)
			check(controls._tooltip.visible and controls._tooltip.position.y + controls._tooltip.mesh.size.y * 0.5 < -Controls.ROW_GAP - 0.06, "Tooltip stays below both rows")
			check(controls.move_dot_point().y + 0.023 < controls._tooltip.position.y - controls._tooltip.mesh.size.y * 0.5, "Tooltip clears the photo move dot")
			var puzzle: Vector3 = controls.to_local(controls.puzzle_pose().origin)
			check(puzzle.y + 0.04 < controls._tooltip.position.y - controls._tooltip.mesh.size.y * 0.5, "Puzzle entry stays below tooltip")
	I18n.use("en")

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	for index in 6:
		var size := Vector2i(135, 240) if index == 1 else (Vector2i(240, 100) if index == 2 else Vector2i(240, 160))
		var pixels := Image.create(size.x, size.y, false, Image.FORMAT_RGBA8)
		pixels.fill(Color(0.1, 0.3 + index * 0.07, 0.65))
		pixels.fill_rect(Rect2i(0, 0, 100, 60), Color(0.9, 0.3, 0.15))
		var path := ProjectSettings.globalize_path(folder.path_join("%d.png" % index)); pixels.save_png(path)
		entries.append({"uri": "file://" + path, "title": "%d.png" % index, "kind": "image"})
	# Compare rays in a fixed world frame. An asynchronously loaded cinema
	# moves both eye and photo to the seat while the original ray stays put.
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "wireframe")
	if OS.get_cmdline_user_args().has("modern"): config.set_value("ui", "layout", "modern")
	app = Harness.new()
	app.settings_path = folder.path_join("settings.cfg")
	check(config.save(app.settings_path) == OK, "Isolate the stationary photo scene")
	root.add_child(app)
	app.set_process(false); app.photo.gallery.set_process(false); app.photo.history_enabled = false
	app.display.preview = false; app.photo_active = true; app.player_menu = app.photo_menu
	controls = app.photo_magazine_controls; controls.set_process(false)
	await visibility_checks(); await gaze_checks(); await aspect_checks(); await rotation_checks(); await rotation_shortcut_checks()
	await interaction_checks(); await magazine_checks()
	await move_dot_checks()
	app.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Photo bottom controls: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
