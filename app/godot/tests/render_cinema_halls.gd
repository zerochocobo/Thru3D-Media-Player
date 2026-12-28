extends "res://tests/render_cinema_player.gd"
## Exercise the production picker, saved state and film surface in one session.
const Acoustics := preload("res://scripts/environments/cinema_acoustics.gd")
const Halls := preload("res://scripts/environments/cinema_halls.gd")
const Map := preload("res://scripts/environments/cinema_seat_map.gd")
const Walk := preload("res://scripts/environments/cinema_locomotion.gd")

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/cinema-halls")
	if not await _start_player(): await _finish(); return
	await _prepare_cinema_capture()
	_close_menus()
	main.scene_decor.library.directory = output.path_join("decor-" + str(Time.get_ticks_usec()))
	main.scene_decor.library.load_catalog()
	viewport.msaa_3d = Viewport.MSAA_4X
	check(not main._switch_cinema_hall(Halls.VHS, "A01"), "Cannot use the secret before all visits")
	check(not main._switch_cinema_hall(Halls.SCOPE, "N12"), "Invalid seat leaves the old hall alone")
	check(Halls.restore(main.settings) == Halls.GRAND, "First selection is grand")
	main.room_scene_locked = true
	check(not main._switch_cinema_hall(Halls.SCOPE, "E08"), "Guests cannot change shared seating geometry")
	main.room_scene_locked = false
	if not await _enter(1, "E08"): await _finish(); return
	await _views("scope", Vector3(7.8,7.3,20), Vector3(-1,3.6,5.5))
	check(not Halls.unlocked(main.settings), "Two actual visits still hide the secret")
	if _open_picker():
		main.scenery_menu._activate(Map.AREA+4)
		main.scenery_menu._activate(Map.SEAT+8+3)
		main.scenery_menu._activate(Map.CONFIRM)
	check(main.cinema_environment.snapshot().seat == "F08", "Take F08 from the scope seating chart")
	main._on_playback_adjustment("cinema_picture_size", 80.0)
	main._set_cinema_curve(6.0)
	if not await _enter(2, "C04"): await _finish(); return
	check(is_equal_approx(main._cinema_picture_size(),1.0) and is_zero_approx(main._cinema_curve()), "Studio has independent settings")
	await _views("studio", Vector3(4.6,4.4,11), Vector3(-1,2.5,2))
	check(Halls.unlocked(main.settings) and not main.settings.get_value("appearance", Halls.REVEALED, false), "All three visits reveal only a question mark")
	if not await _enter(3, "A01"): await _finish(); return
	check(main.scene_decor.available() and main.scene_decor.place == Halls.VHS, "Private props stored in VHS coordinates")
	var triangles: int = main.scene_decor.drawn().scene
	check(triangles > 0 and triangles < 100000, "Include the base room in decoration cost", triangles)
	check(is_zero_approx(main._cinema_curve_max()), "CRT remains flat")
	check(not main._menu_state().screen_scene_curve, "Hide the curvature slider for the TV")
	await _views("vhs", Vector3(1.23,1.60,2.52), Vector3(-.20,.96,.64))
	await _check_table_lamp()
	await _check_vhs_controls()
	if _open_picker():
		check(main.scenery_menu.seat_map._can_decorate(main.scenery_menu), "Offer the player's own decorations from the VHS page")
		for index in [0,1,2]:
			main.scenery_menu._activate(Map.DECOR + index)
			var art: MeshInstance3D = main.cinema_environment._model.find_child("ArtLeft",true,false)
			check(art != null and art.visible == (index != 0) and Halls.art(main.settings) == index, "VHS prints %d" % index)
		main.scenery_menu.dismiss()
	await _shot("vhs-sci-fi")
	await _test_hanging()
	var cfg := ConfigFile.new()
	check(cfg.load(main.settings_path) == OK and Halls.restore(cfg) == Halls.VHS and Halls.art(cfg) == 2, "One click reveals and remembers room and prints")
	if not await _enter(1, "F08"): await _finish(); return
	check(is_equal_approx(main._cinema_picture_size(),.8) and is_equal_approx(main._cinema_curve(),6.0), "Scope remembers its picture and seat")
	check(not main.scene_decor.available(), "Props unavailable in public rooms")
	if not await _enter(3, "A01"): await _finish(); return
	await _check_picture_restore()
	if not await _enter(0, "I12"): await _finish(); return
	check(Halls.seat(main.settings, Halls.GRAND) == "I12" and Halls.seat(main.settings,Halls.SCOPE) == "F08", "Original seat key and per-hall keys coexist")
	await _finish()

func _check_table_lamp() -> void:
	var room: Node3D = main.cinema_environment
	var camera: Camera3D = main.xr_camera
	var orientation := camera.global_basis
	camera.global_basis = Basis.IDENTITY
	var shade := Vector2i(camera.unproject_position(Vector3(1.254, 1.16, -.11)))
	var wash := Vector2i(camera.unproject_position(Vector3(1.84, 1.65, -.35)))
	room.set_film_light([Color.BLACK, Color.BLACK, Color.BLACK])
	var previous := -1.
	for level in ["low", "dim", "soft", "on", "off"]:
		var auto: bool = level in ["low", "dim", "soft"]
		if auto: main._on_setting_changed("cinema_viewing_brightness", level)
		main._on_setting_changed("cinema_lights", "auto" if auto else level)
		room._process(2.)
		var frame := await _shot("vhs-lamp-" + level)
		var intensity := frame.get_pixelv(shade).r
		if level in ["low", "off"]:
			check(intensity <= .01 and frame.get_pixelv(wash).v <= .01, "Lamp and wall bounce extinguish " + level)
		if level != "off":
			check(intensity > previous, "Shade follows the cinema dimmer " + level, intensity)
			previous = intensity
		if level == "on":
			check(intensity > .4 and frame.get_pixelv(wash).r > .2, "Lamp and reflected wash come back with the house lights")
	main._on_setting_changed("cinema_viewing_brightness", "low")
	main._on_setting_changed("cinema_lights", "on")
	room._process(1.)
	camera.global_basis = orientation

func _check_vhs_controls() -> void:
	I18n.use("zh")
	_close_menus()
	main._show_player_menu()
	var menu: Node3D = main.player_menu
	main._place_menu(menu, true)
	main.rays.clear()
	main._update_controller_feedback(.01)
	await _shot("vhs-controls")
	check(menu.visible and menu.scene_overlay, "Playback bar is drawn over the VHS room")
	# The overlay already wins the depth test. Check the real furniture too,
	# so the eyes are not asked to focus through an object to reach a button.
	var eye: Vector3 = main.xr_camera.global_position
	var faces := PackedVector3Array()
	for node in main.cinema_environment._model.find_children("*", "MeshInstance3D", true, false):
		if node.is_visible_in_tree(): faces.append_array(node.global_transform * node.mesh.get_faces())
	for target in [102, menu.SEEK, menu.CINEMA_SEATS, menu.CINEMA_LIGHTS, menu.FREE_MOVEMENT]:
		var buttons: Array = menu._buttons.filter(func(b): return b.target == target)
		check(not buttons.is_empty(), "VHS control present %d" % target)
		if buttons.is_empty(): continue
		var point: Vector3 = buttons.front().node.global_position
		var hit: Dictionary = menu.ray_hit(eye, eye.direction_to(point))
		check(hit.get("target") == target and main.xr_camera.is_position_in_frustum(point), "VHS control reachable %d" % target, hit)
		var clear := true
		for i in range(0,faces.size(),3):
			if Geometry3D.segment_intersects_triangle(eye,point,faces[i],faces[i+1],faces[i+2]) != null:
				clear = false
				break
		check(clear, "Furniture clears the sightline to control %d" % target, point)
	check(_tap(menu, menu.CINEMA_SEATS) and main.scenery_menu.view == "seats", "Open hall selection from the VHS footer")
	if main.scenery_menu.visible: main.scenery_menu.dismiss()
	main.rays.clear()
	_close_menus()
	I18n.use("en")

func _test_hanging() -> void:
	var decor: Node = main.scene_decor
	var file := output.path_join("test-picture.png")
	_original_video_texture(Vector2i(160,90)).get_image().save_png(file)
	decor.add_files([{"title":"test-picture.png", "uri":"file://"+file}])
	var deadline := Time.get_ticks_msec() + 7000
	while decor.props.items.is_empty() and Time.get_ticks_msec() < deadline: await process_frame
	check(not decor.props.items.is_empty(), "Import a personal picture", decor.error)
	if decor.props.items.is_empty(): return
	var picture: Node3D = decor.props.items[0].node
	picture.position = Vector3(-1.75,1.52,1.35)
	decor.props.arranged.emit()
	check(picture.basis.z.normalized().is_equal_approx(Vector3.RIGHT) and is_equal_approx(picture.position.x,-1.82), "Hang on left wall")
	picture.position = Vector3(.71,1.60,2.99)
	decor.props.arranged.emit()
	check(picture.basis.z.normalized().is_equal_approx(Vector3.FORWARD), "Hang on rear wall")
	var room: Node3D = main.cinema_environment
	var frame: MeshInstance3D = room._model.find_child("ArtLeft",true,false)
	var bounds: AABB = frame.global_transform * frame.get_aabb()
	picture.global_position = bounds.get_center() + Vector3.BACK * .12
	decor.props.arranged.emit()
	check(not frame.visible and picture.global_position.distance_to(bounds.get_center()) < .02 and
		absf(picture.basis.get_scale().x - bounds.size.x) < .002, "Fit a wide picture inside the actual frame without cropping it")
	room.set_wall_art(0)
	room.set_wall_art(2)
	check(not frame.visible, "Switching the poster set leaves the viewer's image in front")
	decor.set_decorating(false)
	await process_frame
	check(decor.library.placed(Halls.VHS).size()==1, "Layout saved for VHS only")

func _check_picture_restore() -> void:
	var props: Node3D = main.scene_decor.props
	var deadline := Time.get_ticks_msec() + 7000
	while props.items.is_empty() and Time.get_ticks_msec() < deadline: await process_frame
	var frame: MeshInstance3D = main.cinema_environment._model.find_child("ArtLeft",true,false)
	check(props.items.size()==1 and not frame.visible, "The viewer's picture still occupies the frame after a round trip")
	if props.items.is_empty(): return
	props.remove(props.items.front())
	check(frame.visible, "The underlying poster returns when the viewer takes the picture down")

func _open_picker() -> bool:
	main._on_session_control("cinema_seats")
	var opened: bool = main.scenery_menu.visible and main.scenery_menu.view == "seats" and main.scenery_menu.seat_map != null
	check(opened,"Open the player seat picker",main.scenery_menu.view)
	return opened

func _enter(index: int, seat: String) -> bool:
	var room: Node3D = main.cinema_environment
	var id: String = Map.HALL_IDS[index]
	var old: WeakRef = weakref(room._model)
	var before: String = room.hall_id
	if not _open_picker(): return false
	var menu: Node3D = main.scenery_menu
	check(menu.seat_map.halls.has(Halls.VHS) == Halls.unlocked(main.settings), "Conditional entrance before " + id)
	if before == Halls.GRAND and not Halls.unlocked(main.settings):
		menu._activate(Map.HALL+2)
		check(not Halls.STUDIO in main.settings.get_value("appearance",Halls.VISITED,[]), "Previews never count")
	menu._activate(Map.HALL+index)
	if id != Halls.VHS:
		check(room.hall_id == before and room.active and not room.loading, "Preview leaves the room in place")
		menu._activate(Map.CONFIRM)
	check(room.loading and main._switching_hall and not menu.visible, "Loading starts on confirmation " + id)
	check(old.get_ref() == null, "Release earlier room before loading " + id)
	return await _wait_for_hall(id, seat)

func _wait_for_hall(id: String, seat: String) -> bool:
	var room: Node3D = main.cinema_environment
	main._update_background()
	check(not main._cinema_screen_saved.is_empty() and not main.recent_menu.web_browser.cinema_provider.call().is_empty(),
		"Keep video and web screen ownership throughout the transition")
	var deadline := Time.get_ticks_msec()+30000
	while room.loading and Time.get_ticks_msec()<deadline: await process_frame
	main._update_background()
	main._sync_cinema_screen()
	while main.shader_warmup.busy() and Time.get_ticks_msec()<deadline: await process_frame
	var ok: bool = room.active and room.hall_id == id and not main._switching_hall and not main.shader_warmup.busy()
	check(ok, "Active, unveiled room " + id, room.snapshot())
	if not ok: return false
	_close_menus()
	check(Halls.restore(main.settings) == id and room.snapshot().seat == seat, "Restore " + seat, room.snapshot().seat)
	check(main.video.requested_play and main.video.media.state == "playing" and main.video.control.observed_position_ms == 125000, "Uninterrupted film in " + id)
	check((room._projector != null) == (id != Halls.VHS), "Projection booth only in public rooms")
	return true

func _views(label: String, location: Vector3, target: Vector3) -> void:
	var room: Node3D = main.cinema_environment
	var walk := Walk.new()
	walk.configure(room._manifest)
	for seat in room._manifest.seats:
		check(walk.select_seat(seat.id) and walk.set_moving(true) and walk.set_moving(false), label + " stand at " + seat.id)
	if label == "vhs":
		check(walk.select_seat("A01") and walk.set_moving(true) and walk.eye_position.x < -.8, "Stand beside the chair with a clear route past the coffee table")
		for point in [Vector3(-1.1,0,.78), Vector3(0,0,2.90), Vector3(1.15,0,.78)]:
			check(walk.teleport_floor(point), "Reach the aisle around the chair", point)
		for point in [Vector3(0,0,.1), Vector3(0,0,1.1), Vector3(0,0,1.95)]:
			check(not walk.teleport_floor(point), "Reject TV cabinet, coffee table and chair", point)
	var camera: Camera3D = main.xr_camera
	var dimensions: Dictionary = room._manifest.screen
	var extent := Vector2(dimensions.width, dimensions.height)
	check(absf(camera.global_position.x) < .001, "Seated on axis in " + label)
	var eye := camera.global_transform
	room.set_lighting("on",true)
	room._process(1.)
	_look_at_screen()
	for size in [Vector2i(640,360),Vector2i(640,480),Vector2i(956,400)]:
		_set_video_source(size)
		var fit := Vector2(size) * minf(extent.x/size.x,extent.y/size.y)
		var actual: Vector2 = main.video.panel.mesh.size
		check(actual.is_equal_approx(fit), "%s picture %s" % [label,size],actual)
		var frame := await _shot("%s-%dx%d" % [label,size.x,size.y])
		# The reference stripe starts at 50/640. Sample inside it, clear of
		# the bilinear transition at the two ends, including the centre.
		for column in range(-4,5):
			var near_bottom: Vector3 = main.video.panel.global_position + Vector3(column*.10*fit.x,-.48*fit.y,0)
			var at := Vector2i(camera.unproject_position(near_bottom))
			var sample := frame.get_pixelv(at)
			check(sample.r > .75 and sample.b < .3, "%s lower picture edge remains visible" % label, sample)
		var centre := Vector3(dimensions.position[0],dimensions.position[1],dimensions.position[2])
		var middle: Vector3 = main.video.panel.global_position.lerp(centre,.5)
		for axis in [0,1]:
			if fit[axis] > extent[axis] - .01: continue
			for direction in [-1,1]:
				var point := middle
				point[axis] += direction * (fit[axis]+extent[axis])*.25
				var p := Vector2i(camera.unproject_position(point))
				var pixel := frame.get_pixelv(p) if Rect2i(Vector2i.ZERO,frame.get_size()).has_point(p) else Color.MAGENTA
				# The cloth, or the set's glass, stays faintly there around a picture. In the lit lounge the
				# glass is grey, but the ceiling lamp must not shine out of the bar above the film.
				check(pixel.v <= (.15 if label == "vhs" else .10), "%s matte %s at %s" % [label,size,p],pixel)
	_set_video_source(Vector2i(640,480) if label=="vhs" else Vector2i(640,360))
	room.set_lighting("on",true)
	room._process(1.)
	camera.global_position = location
	camera.look_at(target)
	await _shot(label+"-overview")
	if label in ["scope", "studio"]:
		# Side arrays, second left enclosure. Keep the eye just off axis so
		# the rim, grille, cabinet depth and wall finish are all visible.
		var centre: Vector3 = Acoustics.GRILLES[Halls.SCOPE if label == "scope" else Halls.STUDIO][1][1]
		camera.global_position = centre + Vector3(1.30,-.28,.52)
		camera.look_at(centre)
		camera.fov = 48
		await _shot(label+"-speaker")
		camera.fov = 75
	if label == "vhs":
		camera.global_transform = eye
		camera.look_at(Vector3(0,.40,.98))
		camera.fov = 55
		await _shot("vhs-table")
		camera.fov = 75
		camera.global_position = Vector3(-1.51,1.50,2.72)
		camera.look_at(Vector3(.26,1.01,.52))
		await _shot("vhs-room")
		main.video.panel.visible = false
		await _shot("vhs-idle")
		camera.global_position = Vector3(-1.52,1.19,1.84)
		camera.look_at(Vector3(0,.59,1.27))
		camera.fov = 77
		await _shot("vhs-profile")
		camera.fov = 75
		main.video.panel.visible = true
	camera.global_transform = eye
	camera.look_at(Vector3(0,1.35,0) if label=="vhs" else main.video.panel.global_position)
	await _shot(label+"-front")
	room.set_lighting("off",true)
	room._process(1.)
	room.set_film_light([Color(.3,.4,.6),Color(.32,.38,.45),Color(.5,.36,.25)])
	await _shot(label+"-film")
	room.set_lighting("on",true)
	room._process(1.)
	camera.global_transform = eye
