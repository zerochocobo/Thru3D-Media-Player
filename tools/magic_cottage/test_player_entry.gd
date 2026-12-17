extends "res://tests/test_cinema_player_integration.gd"
## Exercise the scenery picker's actual select/commit and the player's trigger ownership.
func _run() -> void:
	output = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(output)
	var config:=ConfigFile.new()
	config.set_value("appearance","background","dark")
	config.set_value("screen","curve_degrees",27.)
	config.set_value("screen","curve_mode","spherical")
	config.set_value("christmas_cabin","curve_degrees",120.)
	config.save(output.path_join("settings.cfg"))
	viewport=SubViewport.new()
	viewport.own_world_3d=true
	root.add_child(viewport)
	main=InputMain.new()
	main.settings_path=output.path_join("settings.cfg")
	main.display=SupportedDisplay.new()
	viewport.add_child(main)
	main.set_process(false)
	main.report_timer.stop()
	main.video.set_process(false)
	main.photo.set_process(false)
	main.video.history_enabled=false
	main.video.platform=HostTest.Host.new()
	main.video.local_uri="file:///cottage-test.mp4"
	main.video.media.begin(7)
	main.video.media.state="playing"
	main.video.media.format.width=1920
	main.video.media.format.height=1080
	main.video.requested_play=true
	main.video._waiting_first=false
	main.video.screen_rotation=12.
	main.video._apply_geometry()
	main.video.panel.visible=true
	_close_menus()
	main.scenery.select("global","magic_cottage")
	for frame in 600:
		if main.cottage: break
		if not main._cottage_pending.is_empty(): main._sync_cottage(main._cottage_pending[0],main._cottage_pending[1])
		await process_frame
	for frame in 5: await process_frame
	check(main.background.choice=="magic_cottage" and main.cottage!=null,"Picker commits built-in cottage")
	if main.cottage==null:
		await _finish()
		return
	await _wait_for_room()
	main._tick_cottage(.02)
	main._sync_cinema_screen()
	var w: Node3D=main.cottage
	check(w.visible and w.aligned,"Seated placement from tracked eye")
	check(is_equal_approx(main.video._flat.size.x,4.5) and w.movie,"Player surface fits portal")
	check(not main._cinema_video_locked() and main._screen_rotation_allowed(),"Flat film accepts normal rotation control")
	_check_room_curve("magic_cottage", 90.)
	_check_wand_arc(w)
	_check_ball_clearance(w)
	var base: BaseMaterial3D=w.room_materials.keys()[0]
	main._tick_cottage(1.)
	check(is_equal_approx(w.light_fraction,.25) and is_equal_approx(w.skies[1].get_shader_parameter("brightness"),.25) and w.room_materials[base].albedo_color.r < base.albedo_color.r,"Playback dims room materials and windows")
	main.video.media.state="buffering"
	main._tick_cottage(1.)
	check(is_equal_approx(w.light_fraction,.25),"A seek's buffering keeps the room dim")
	main.video.media.state="paused"
	main._tick_cottage(1.)
	check(is_equal_approx(w.light_fraction,.25),"A brief pause does not raise the room lights")
	main._cinema_lights_idle_since=Time.get_ticks_msec()-main.CINEMA_LIGHTS_UP_DELAY_MS-1
	main._tick_cottage(1.)
	check(is_equal_approx(w.light_fraction,1.),"Paused film restores room lights")
	main.video.media.state="playing"
	main.scenery._command("adjust",{"mode":"global","key":"cottage_play_dim","value":1.})
	main._tick_cottage(1.)
	check(is_equal_approx(w.light_fraction,1.),"Scene setting disables automatic dimming")
	main.scenery_menu.mode="global"
	main.scenery_menu.view="adjust"
	main.scenery_menu.refresh()
	main.scenery_menu._activate(main.scenery_menu.COTTAGE_SCREEN)
	check(main.scenery_menu.view=="cottage_screen" and main.scenery_menu.choices.sliders.size()>=4,"Scenery card opens the four placement limits")
	main.scenery_menu._choice_changed("cottage_near",2.)
	main.scenery_menu._choice_changed("cottage_far",5.)
	main.scenery_menu._choice_changed("cottage_minimum",45.)
	main.scenery_menu._choice_changed("cottage_maximum",115.)
	main._push_screen(-20.)
	main._sync_cinema_screen()
	check(is_equal_approx(main._cottage_screen.SEAT.z-w.film_pose.origin.z,2.),"Near limit acts on the normal distance gesture",w.film_pose.origin)
	main._push_screen(25.)
	main._sync_cinema_screen()
	check(is_equal_approx(main._cottage_screen.SEAT.z-w.film_pose.origin.z,5.),"Far limit acts on the normal distance gesture")
	main._zoom_video(4.)
	main._sync_cinema_screen()
	check(is_equal_approx(w.film_size.x,4.5*1.15),"Maximum size acts on the normal zoom gesture")
	main._zoom_video(-4.)
	main._sync_cinema_screen()
	check(is_equal_approx(w.film_size.x,4.5*.45),"Minimum size acts on the normal zoom gesture")
	main._turn_picture(-.28,.08)
	main._on_playback_adjustment("screen_rotation",90.)
	main._save_screen()
	_check_wand_arc(w)
	var custom: Transform3D=w.film_pose
	check(custom.origin.x>.5 and is_equal_approx(main.video.screen_rotation,90.),"Drag and rotation survive the next placement update")
	var aimed:=Vector3(w.SEAT)
	check(w.film_in_ray([aimed,(custom.origin-aimed).normalized()]),"Ray follows moved and rotated picture")
	var underneath:=custom*Vector3(0.,w.film_size.y*.5+.2,0.)
	check(not w.film_in_ray([aimed,(underneath-aimed).normalized()]),"Points outside the rotated film remain interactive")
	var stored:=ConfigFile.new()
	stored.load(main.settings_path)
	check(stored.has_section_key("magic_cottage","pose") and is_equal_approx(stored.get_value("magic_cottage","rotation"),90.),"Gesture saved to cottage preferences")
	for posture in ["recline", "lie", "sit"]:
		main._on_session_control("seat_"+posture)
		check(w.film_pose.is_equal_approx(custom) and main.video.panel.global_transform.is_equal_approx(w.room.global_transform * custom), "Seat changes preserve the moved and rotated film: "+posture)
	main.settings.set_value("screen","default_view",Vector2(2.1,.8))
	main._recenter()
	check(w.film_pose.is_equal_approx(custom),"Recentering follows the room without applying ordinary screen defaults")
	main.settings.erase_section_key("screen","default_view")
	# A drag that runs into the floor or walls tips the screen; the attic stands it back up facing the seat.
	main.video.set_flat_world_pose(w.room.global_transform*Transform3D(Basis(Vector3.RIGHT,deg_to_rad(-80.)),Vector3(.14,.38,-2.8)))
	main._sync_cinema_screen()
	var stood: Transform3D=main._cottage_screen.local_pose
	check(stood.basis.y.is_equal_approx(Vector3.UP) and absf(w.film_pose.basis.z.y)<.001 and stood.basis.z.dot(w.SEAT-stood.origin)>0.,"Tipped screen stands upright facing the seat",stood)
	main.video.set_flat_world_pose(w.room.global_transform*custom)
	main._sync_cinema_screen()
	main._on_playback_adjustment("screen_scale",75.)
	main._on_playback_adjustment("screen_distance",3.)
	main._on_playback_adjustment("screen_rotation",28.)
	main._sync_cinema_screen()
	var shown: Dictionary=main._menu_state()
	check(is_equal_approx(shown.screen_scale,75.) and is_equal_approx(shown.screen_distance,3.) and is_equal_approx(shown.screen_rotation,28.),"Playback sliders report arch-relative size, depth and exact angle")
	var watched: Transform3D=w.film_pose
	var jug: Vector3=w.targets.Jug[0]
	var in_front := Transform3D(Basis.IDENTITY,w.SEAT.lerp(jug,.4))
	main.video.set_flat_world_pose(w.room.global_transform*in_front)
	main._sync_cinema_screen()
	var prop_ray: Array=[w.room.to_global(w.SEAT),w.room.global_basis*(jug-w.SEAT).normalized()]
	check(w.target(prop_ray)=="" and not w.press("right_hand",prop_ray),"Moving the film in front of the jug gives the film the trigger")
	main.video.set_flat_world_pose(w.room.global_transform*watched*Transform3D(Basis(Vector3.FORWARD,-deg_to_rad(28.)),Vector3.ZERO))
	main._save_screen()
	main.video.media.state="ended"
	main.video.requested_play=false
	main._sync_cinema_screen()
	main._tick_cottage(1.)
	check(not w.movie and not main._cottage_screen.attached and is_equal_approx(main.video.screen_rotation,12.),"End of film releases screen and restores star mirror")
	var head: Vector3=main.xr_camera.global_position
	main.rays.right_hand=[head,(w.room.to_global(w.ARCH)-head).normalized()]
	main._route_controller_button("trigger_click","right_hand")
	main._route_controller_release("trigger_click","right_hand")
	check(main.recent_menu.visible,"Clicking the idle star mirror opens the player's file library")
	_close_menus()
	main.video.media.begin(8)
	main.video.media.state="playing"
	main.video.requested_play=true
	main._sync_cinema_screen()
	main._tick_cottage(.02)
	check(w.film_pose.is_equal_approx(watched) and is_equal_approx(main._cottage_screen.factor,.75),"New presentation reloads saved room placement")
	check(main.video.screen_curve == 90. and main.settings.get_value("christmas_cabin","curve_degrees") == 120., "Film reopens with the attic arc only")
	main.screen_edit_lock.set_locked(true)
	main._on_playback_adjustment("screen_rotation",0.)
	main._zoom_video(.5)
	main._sync_cinema_screen()
	check(w.film_pose.is_equal_approx(watched) and is_equal_approx(main._cottage_screen.factor,.75),"Screen lock guards rotation and resize inside cottage")
	main.screen_edit_lock.set_locked(false)
	await _test_arch_reset_and_corners()
	for hand in ["left_hand","right_hand"]:
		var p: Vector3=w.room.to_global(w.targets.Jug[0])
		var origin: Vector3=main.xr_camera.global_position
		main.rays[hand]=[origin,(p-origin).normalized()]
		var accepted: String=main._route_controller_button("trigger_click",hand)
		check(accepted=="handled.cottage" and w.held.has(hand),"Real trigger press "+hand,accepted)
		p=w.room.to_global(w.targets.Plant[0])
		main.rays[hand]=[origin,(p-origin).normalized()]
		for i in 50: main._tick_cottage(.02)
		check(w.archive.wet,"Actual held ray waters the plant")
		var released: String=main._route_controller_release("trigger_click",hand)
		check(released=="handled.cottage_release" and w.held.is_empty(),"Trigger release "+hand,released)
	for id in [0,2,5]: w.deposit(id)
	for hand in ["left_hand","right_hand"]:
		var origin: Vector3=main.xr_camera.global_position
		var pillar: Vector3=w.room.to_global(Vector3(2.73,2.64,-4.90))
		main.rays[hand]=[origin,(pillar-origin).normalized()]
		main._tick_cottage(.33)
		var before: int=w.magic.marks.size()
		check(main._route_controller_button("trigger_click",hand)=="handled.cottage" and w.magic.marks.size()==before+1,"Actual wand trigger launches one fireball "+hand)
		check(main._route_controller_release("trigger_click",hand)=="handled.cottage_release","Magic releases through player input "+hand)
	main.temporary_passthrough=true
	main._update_background()
	check(not w.visible and main.cottage==w,"Temporary camera suspends the same specimen")
	main.temporary_passthrough=false
	main._update_background()
	check(w.visible and w.archive.wet,"Return keeps the watered specimen")
	main.scenery.select("global","dark")
	for i in 4: await process_frame
	check(main.cottage==null and main._cinema_screen_saved.is_empty(),"Leaving releases room and screen mount")
	check(is_equal_approx(main.video.screen_rotation,12.) and is_equal_approx(main.video.screen_scale,1.),"Ordinary screen rotation and scale restored")
	check(main.video.screen_curve == 27. and main.video.effective_curve_mode() == "spherical", "Ordinary arc and mode restored")
	main.scenery.select("global","magic_cottage")
	for frame in 600:
		if main.cottage: break
		if not main._cottage_pending.is_empty(): main._sync_cottage(main._cottage_pending[0],main._cottage_pending[1])
		await process_frame
	for i in 4: await process_frame
	check(main.cottage!=null and not main.cottage.archive.wet and main.cottage.archive.stage==0,"Selecting afresh starts a sprout")
	main.scenery.select("global","dark")
	for i in 4: await process_frame
	await _finish()

func _check_wand_arc(w: Node3D) -> void:
	var eye: Vector3 = w.SEAT
	var point: Vector3 = w.film_pose * main.video.surface_point(Vector3(w.film_size.x * .41, w.film_size.y * .31, 0.))
	var distance: float = w.film_distance([eye, (point - eye).normalized()])
	check(absf(distance - eye.distance_to(point)) < .001, "Wand and movie meet at the curved surface at %s degrees rotation" % main.video.screen_rotation)

func _check_ball_clearance(w: Node3D) -> void:
	var film = main._cottage_screen
	var pose: Transform3D = film.HOME
	# Put the curved right edge through the crystal's stand. The centre plane
	# is still well behind the crystal, so a flat collision test would miss it.
	var x := 1.98
	pose.origin.x = w.BALL.x - x
	pose.origin.z = w.BALL.z - (w.film_radius - sqrt(w.film_radius * w.film_radius - x * x))
	main.video.set_flat_world_pose(w.room.global_transform * pose)
	main._sync_cinema_screen()
	check(not w.ball.visible and not w.targets.has("Ball"), "Curved screen hides the intersecting crystal and its hit target")
	main._on_player_setting("screen_curve", 0.)
	check(w.ball.visible and w.targets.has("Ball"), "Flattening clears the crystal and restores interaction")
	main._on_setting_changed("cottage_reset", true)
	main._on_player_setting("screen_curve", 90.)

func _wait_for_room() -> void:
	for frame in 600:
		if not main.ShaderWarmup.covering(main.cottage): return
		await process_frame
	check(false, "Timed out warming the current room")

func _test_arch_reset_and_corners() -> void:
	var w: Node3D = main.cottage
	var film = main._cottage_screen
	var head: Vector3 = main._head_pose().origin
	main._show_full_library()
	main.recent_menu._activate_footer(main.recent_menu.SCENERY)
	var menu = main.scenery_menu
	menu.view = "cottage_screen"
	menu.refresh()
	var button = menu._buttons.filter(func(item): return item.target == menu.COTTAGE_RESET)[0]
	main.rays.right_hand = [head, (button.node.global_position - head).normalized()]
	main._update_menu_pointer("right_hand")
	main._on_controller_button("trigger_click", "right_hand")
	main._on_controller_release("trigger_click", "right_hand")
	check(w.film_pose.is_equal_approx(film.HOME) and is_equal_approx(w.film_size.x, 4.5) and is_zero_approx(main.video.screen_rotation),
		"One menu click restores the arch pose and fitted picture beyond the five-metre user limit",
		[w.film_pose, film.HOME, w.film_size, main.video.screen_rotation])
	_close_menus()
	film.detach(main.settings, main.settings_path)
	main.settings.load(main.settings_path)
	main._sync_cinema_screen()
	check(main.video.screen_curve == 90., "Reset and reattach keep the attic arc")
	check(w.film_pose.is_equal_approx(film.HOME) and is_equal_approx(film.factor, 1.) and is_equal_approx(film.limits.far, 5.),
		"Reopening keeps the screen at the arch and preserves personal limits")
	var layer := preload("res://scripts/video_layer.gd").new(null)
	for pair in [[1, 0.], [3, 0.], [1, 90.], [3, 90.]]:
		var corner: int = pair[0]
		var arc: float = pair[1]
		main._on_player_setting("screen_curve", arc)
		var maximum := 135. if corner == 1 else 115.
		main._on_setting_changed("cottage_maximum", maximum)
		main._reset_picture()
		main._show_player_menu()
		main.player_menu.global_position.x += 3.
		var start: Transform3D = main.video.panel.global_transform
		var local_corner: Vector3 = main.video.screen_corner(corner)
		main.rays.right_hand = [head, (start * local_corner - head).normalized()]
		main._on_controller_button("trigger_click", "right_hand")
		check(main._grab.has("resize"), "Controller captures attic corner %d" % corner)
		for target in [1.7, 1.1, .25]:
			main.rays.right_hand = [head, (start * (local_corner * target) - head).normalized()]
			var width := 4.5 * clampf(target, .45, maximum / 100.)
			var stable := true
			for tick in 4:
				main._sync_cinema_screen()
				main._update_grab()
				var quad := layer.layer_values(main.video, main.xr_origin)
				stable = stable and quad.size() >= layer.STRIDE and absf(quad[13] * (quad[14] if arc > 0. else 1.) - width) < .0001
				stable = stable and is_equal_approx(main.video._flat.size.x, width) and w.film_size.is_equal_approx(main.video._flat.size)
				stable = stable and (w.room.global_transform * w.film_pose).is_equal_approx(main.video.panel.global_transform)
			check(stable, "Corner %d at %.0f%%, %.0f degrees stops or reverses with matching mesh, layer and hit bounds" % [corner, target * 100., arc])
		main._on_controller_release("trigger_click", "right_hand")
		_close_menus()
		check(is_equal_approx(w.film_pose.origin.z, film.HOME.origin.z), "Resizing at the arch preserves its depth")
	main._on_playback_adjustment("screen_distance", 4.)
	main._push_screen(20.)
	main._sync_cinema_screen()
	check(is_equal_approx(film.SEAT.z - w.film_pose.origin.z, 5.), "Manual depth movement respects the original far limit after reset")
	# A push against the far limit is taken back in the same frame, as the frame's input pass does.
	main._push_screen(.4)
	main._sync_cottage_film()
	check(is_equal_approx(film.SEAT.z - (w.room.global_transform.affine_inverse() * main.video.panel.global_transform).origin.z, 5.), "A push held at the far limit never reaches the display")
	# The arch and the largest picture must keep their depth through every style.
	main._on_setting_changed("cottage_maximum", 160.)
	main._on_setting_changed("cottage_reset", true)
	main._sync_cinema_screen()
	var Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
	for id in Skins.SKINS:
		# Use the shipping menu, including the fade, threaded load and save.
		main.scenery_menu.view = "adjust"
		main.scenery_menu.refresh()
		main.scenery_menu._choice_changed("attic_style", id)
		for frame in 600:
			if w.swap.is_empty(): break
			main._tick_cottage(.02)
			await process_frame
		await _wait_for_room()
		var saved := ConfigFile.new()
		check(saved.load(main.settings_path)==OK and saved.get_value("magic_cottage","style","")==id
			and w.style==id and w.vista!=null and w.vista.id==id, "Menu loads and saves "+id)
		main._sync_cinema_screen()
		check(is_equal_approx(main.video.screen_curve, 90.) and w.film_radius > 0., "Room retains the attic curve in " + id)
		_check_wand_arc(w)
		var half := Vector3(w.film_size.x, w.film_size.y, 0.) * .5
		check(w.screen_front.size() == film.FRONT_COLS * film.FRONT_ROWS, "Skin %s knows its front wall" % id)
		check(is_equal_approx(film.opening, w.screen_opening), "The current opening belongs to " + id)
		if id == "scholar_studio":
			main.scenery_menu.view = "adjust"
			main.scenery_menu.refresh()
			for pair in [["attic_weather","storm"],["attic_time","dawn"],["attic_volume",35],["attic_screen_light",false]]:
				main.scenery_menu._choice_changed(pair[0],pair[1])
			var local := ConfigFile.new()
			local.load(main.settings_path)
			var opts := preload("res://environments/magic_cottage/vistas/conditions.gd").options(local,id)
			check(opts.time=="dawn" and opts.weather=="storm" and opts.volume==35. and not opts.screen_light and not w.vista.screen_enabled,"Room settings arrive on disk via picker")
			check(w.vista.weather_mode=="storm" and w.vista.mode=="dawn" and is_equal_approx(w.vista.audio.volume,.35),"Live changes reach the study")
			check(w.movie and not w.vista.keepsakes.visible and not w.vista.audio._enabled,"An active film keeps the new props and ambience asleep")
			check(film.opening > 3.806 and is_equal_approx(film.front_depth(film.HOME.origin, Vector3(3.806, 1.75, 0)), film.WALL_STOP),
				"The rolled scope film fits between both tables")
			check(film.front_depth(Vector3(1., 1., -4.7), Vector3(3.2, .8, 0)) > film.WALL_STOP,
				"Moving into the table still engages wall clearance")
		check(w.film_pose.is_equal_approx(film.HOME) and w.film_pose.origin.z >= film.front_depth(w.film_pose.origin, half) - .0001,
			"The screen at the arch stands clear of the wall in %s" % id, w.film_pose.origin.z)
		check(w.screen_over.size() == film.FRONT_COLS * film.OVER_ROWS and is_equal_approx(w.film_size.x, 4.5) and is_equal_approx(w.film_pose.origin.y, 1.75),
			"The usual picture fits under the roof of %s" % id, [w.film_size, w.film_pose.origin])
		main._on_playback_adjustment("screen_scale", 160.)
		main._sync_cinema_screen()
		var top: float = w.film_pose.origin.y + w.film_size.y * .5
		check(top <= film.headroom(w.film_pose.origin, Vector3.RIGHT, w.film_size.x * .5) - .039 and w.film_pose.origin.y - w.film_size.y * .5 >= .079
				and is_equal_approx(w.film_size.x, 7.2) and is_equal_approx(w.film_pose.origin.z, film.HOME.origin.z),
			"The largest picture stays under the roof of %s" % id, [w.film_size, w.film_pose.origin])
		main._on_playback_adjustment("screen_curve", 180.)
		main._on_playback_adjustment("screen_distance", 2.)
		main._sync_cinema_screen()
		var edge: Vector3 = w.film_pose * main.video.screen_corner(1)
		check(edge.z <= film.SEAT.z - .599 and is_equal_approx(film.SEAT.z - film.local_pose.origin.z, 2.),
			"Near arc stays in front of the seat without overwriting depth in " + id, edge)
		main._on_player_setting("screen_curve", 0.)
		check(is_equal_approx(film.SEAT.z - w.film_pose.origin.z, 2.), "Flattening restores the chosen distance in " + id)
		main._on_player_setting("screen_curve", 90.)
		main._on_setting_changed("cottage_reset", true)
		main._sync_cinema_screen()
		_check_web_ambience(w.vista.audio, id)
	w.set_style("")
	await _wait_for_room()
	main._sync_cinema_screen()
	check(film.opening > film.SKIN_CORNER and is_equal_approx(film.opening, w.models.get_meta("screen_opening")),
		"Returning from the study restores the observatory's own measured opening")
	check(w.film_pose.is_equal_approx(film.HOME) and film.at_arch_depth and is_equal_approx(w.film_size.x, 4.5), "Back in the attic the screen is at its arch again", w.film_pose.origin)
	main._reset_picture()

func _check_web_ambience(audio: Node, id: String) -> void:
	var uri: String = main.video.local_uri
	main.video.local_uri = ""
	var web: RefCounted = main.recent_menu.web_browser
	web.opened = true
	web.data = {"active": true, "playing": false}
	main._tick_cottage(.5)
	check(audio._enabled and audio._voices[0].playing, "An idle page allows ambience in " + id)
	web.data.playing = true
	main._tick_cottage(.5)
	check(not audio._enabled and not audio._voices.any(func(voice): return voice.playing), "Web playback silences " + id)
	web.close()
	main.video.local_uri = uri
	main._tick_cottage(.02)
