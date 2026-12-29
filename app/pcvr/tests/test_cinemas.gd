extends "res://pcvr_tests/test_concert.gd"
## The four cinema halls on this PC: each opens, sits the viewer before a lit room, shows a film, keeps the chairs beside
## the viewer, and tells the film's sound where it is.
const Halls := preload("res://scripts/environments/cinema_halls.gd")

func ready_in(id: String) -> bool:
	var host: Node3D = app.grand_cinema_environment
	return host!=null and host.hall_id==id and host.is_ready and not host.loading and not app._switching_hall

## How much there is to see, and how light it is.
func look(image: Image) -> Vector2:
	var colours := {}
	var light := 0.0
	var count := 0
	for y in range(0,image.get_height(),12):
		for x in range(0,image.get_width(),12):
			var c := image.get_pixel(x,y)
			colours[Vector3i(c.r8>>3,c.g8>>3,c.b8>>3)] = true
			light += c.get_luminance()
			count += 1
	return Vector2(colours.size(),light/count)

## The lights take more than a second to come up or to go down.
func settled(hall: Node3D) -> bool: return is_equal_approx(hall._light_mix,hall._light_target)

func run() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://pcvr-cinemas.cfg"))
	app = Harness.new()
	app.settings_path = "user://pcvr-cinemas.cfg"
	root.add_child(app)
	current_scene = app
	for i in 5: await process_frame
	var video: Node3D = app.video
	var film: String = samples.path_join("synthetic-audio.mp4")
	app.scenery.select("global","cinema")
	for id: String in [Halls.GRAND,Halls.SCOPE,Halls.STUDIO,Halls.VHS]:
		var began := Time.get_ticks_msec()
		if not ready_in(id) and id!=Halls.GRAND:
			var going := false
			for i in 600:
				going = app._switch_cinema_hall(id,"")
				if going: break
				await process_frame
			check(going,"May go to "+id)
		if not await until(ready_in.bind(id),90.0):
			check(false,"Opens "+id)
			break
		check(await until(func(): return not app.shader_warmup.busy(),60.0),"Shaders of "+id)
		await create_timer(1.0).timeout
		print("PCVR_CINEMA ",id," ready in ",Time.get_ticks_msec()-began," ms")
		app.recent_menu.visible = false
		app.video_menu.visible = false
		var ahead: Basis = app.xr_camera.basis
		await until(func(): return settled(app.grand_cinema_environment),5.0)
		var idle := look(await shot(id+"-idle"))
		app.xr_camera.rotate_object_local(Vector3.UP,deg_to_rad(38))
		app.xr_camera.rotate_object_local(Vector3.RIGHT,deg_to_rad(-34))
		var chair := look(await shot(id+"-chair"))
		app.xr_camera.basis = ahead
		video.film_sound.choice = "scene"
		check(video.film_sound.scene==id,"The sound knows the hall: "+video.film_sound.scene)
		check(video.open_local(video.sources.video_uri(film),"synthetic-audio.mp4",0,false),"Open a film in "+id)
		check(await until(func(): return video._frame_ready and video.media.state=="playing",20.0),"Plays in "+id)
		app._on_player_setting("sound_field","scene")
		check(await until(func(): return int(video._desktop_texture.get_meta("pcvr_surround_state",0))&2!=0,6.0),"Heard from the loudspeakers of "+id)
		await create_timer(0.6).timeout
		app.video_menu.visible = false
		await until(func(): return settled(app.grand_cinema_environment),5.0)
		var playing := look(await shot(id+"-film"))
		print("PCVR_CINEMA ",id," idle=",idle," chair=",chair," film=",playing)
		check(idle.x>60 and idle.y>0.01,"A lit hall: "+id)
		check(chair.x>25 and chair.y>0.003,"The chairs beside: "+id)
		check(playing.x>120,"A film on the screen: "+id)
		video.close_video()
		await create_timer(0.3).timeout
	print("PCVR_TEST checks=%d failures=%d"%[checks,failures])
	if failures==0: print("PCVR_CINEMAS_OK")
	quit(1 if failures else 0)
