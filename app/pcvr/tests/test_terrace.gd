extends "res://pcvr_tests/test_cinemas.gd"
## The terrace in Santorini on this PC: it opens and is lit, a film plays over the bay and shows on the pool, goes where
## it is carried, evening turns to night, and nothing is left behind.
const TERRACE := "aegean_terrace"
const Host := preload("res://scripts/environments/aegean_terrace.gd")

func run() -> void:
	DirAccess.remove_absolute(ProjectSettings.globalize_path("user://pcvr-terrace.cfg"))
	app = Harness.new()
	app.settings_path = "user://pcvr-terrace.cfg"
	root.add_child(app)
	current_scene = app
	for i in 5: await process_frame
	var video: Node3D = app.video
	var film: String = samples.path_join("synthetic-audio.mp4")
	var began := Time.get_ticks_msec()
	check(app.background.supported(TERRACE) if app.background.has_method("supported") else ResourceLoader.exists("res://environments/aegean_terrace/assets.tres"),"The scene is in the player")
	app.scenery.select("global",TERRACE)
	check(await until(func(): return app._terrace_active() and app.terrace_environment.is_ready,90.0),"Opens")
	check(await until(func(): return not app.shader_warmup.busy(),60.0),"Shaders")
	await create_timer(1.5).timeout
	print("PCVR_TERRACE ready in ",Time.get_ticks_msec()-began," ms")
	var host: Node3D = app.terrace_environment
	check(app.xr_camera.global_position.distance_to(Host.EYE)<0.05,"Seated: %s"%app.xr_camera.global_position)
	app.recent_menu.visible = false
	app.video_menu.visible = false
	var dusk := look(await shot("terrace-dusk"))
	var ahead: Basis = app.xr_camera.basis
	app.xr_camera.rotate_object_local(Vector3.RIGHT,deg_to_rad(-25))
	var near := look(await shot("terrace-near"))
	app.xr_camera.basis = ahead
	check(video.open_local(video.sources.video_uri(film),"synthetic-audio.mp4",0,false),"Open a film")
	check(await until(func(): return video._frame_ready and video.media.state=="playing",20.0),"Plays")
	await create_timer(1.0).timeout
	app.video_menu.visible = false
	var playing := look(await shot("terrace-film"))
	check(app._free_picture_active() and absf(video._flat.size.x-Host.SIZE.x*Host.USUAL_SIZE)<0.05,"At its usual size: %.2f m"%video._flat.size.x)
	app._on_player_setting("sound_field","scene")
	check(await until(func(): return int(video._desktop_texture.get_meta("pcvr_surround_state",0))&4==0,3.0),"No fault in its sound: %s"%video.film_sound.scene)
	var place: Transform3D = video.global_transform*video.flat_pose
	app._change_free_picture(Vector3(-6,2.6,-5),app._free_screen.factor)
	for i in 5: await process_frame
	var moved: Transform3D = video.global_transform*video.flat_pose
	check(moved.origin.distance_to(place.origin)>2 and moved.basis.y.normalized().is_equal_approx(Vector3.UP),"Carried to the side, upright")
	check(moved.basis.z.normalized().dot((Host.EYE-moved.origin).normalized()*Vector3(1,0,1))>0.9,"And facing the seat")
	app.xr_camera.look_at(moved.origin,Vector3.UP)
	var aside := look(await shot("terrace-aside"))
	app.xr_camera.basis = ahead
	app._on_setting_changed("terrace_time","night")
	check(await until(func(): return is_equal_approx(host._model._left,host._model.FILM_EVENING),30.0),"Night has fallen")
	for i in 5: await process_frame
	var night := look(await shot("terrace-night"))
	print("PCVR_TERRACE dusk=",dusk," near=",near," film=",playing," aside=",aside," night=",night)
	check(dusk.x>150 and dusk.y>0.02,"The evening is lit")
	check(near.x>80,"The terrace itself")
	check(playing.x>150 and aside.x>120,"The film is seen in both places")
	check(night.y<dusk.y*0.75,"Night is darker")
	video.close_video()
	app.scenery.select("global","cinema")
	check(await until(func(): return not host.active and host._model==null,30.0),"Given back")
	print("PCVR_TEST checks=%d failures=%d"%[checks,failures])
	if failures==0: print("PCVR_TERRACE_OK")
	quit(1 if failures else 0)
