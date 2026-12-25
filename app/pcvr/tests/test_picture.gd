extends "res://pcvr_tests/test_player.gd"
## Frame interpolation and Anime4K in the player: the headset's shaders on this GPU, driven by a
## 24 fps film. Needs a GPU context; without one both must say so and leave the film alone.
func until(condition: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not condition.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

func shown(video: Node) -> Texture2D: return video.material.get_shader_parameter("color_texture")

func same(a: Image, b: Image) -> float:
	a.resize(160,90); b.resize(160,90)
	var total := 0.0
	for y in 90:
		for x in 160:
			var p := a.get_pixel(x,y); var q := b.get_pixel(x,y)
			total += absf(p.r-q.r)+absf(p.g-q.g)+absf(p.b-q.b)
	return total/43200.0

func run() -> void:
	timeline_rules()
	var app := Harness.new()
	app.settings_path = "user://pcvr-picture-tests.cfg"
	root.add_child(app)
	current_scene = app
	var video: Node3D = app.video
	video.audio_muted = true
	var film := samples.path_join("pcvr-range.mp4")
	check(video.open_local(video.sources.video_uri(film),"film.mp4",0,false),"Open")
	check(await until(func(): return video._frame_ready and video.media.state=="playing",15),"Playing")
	video.set_picture_quality(true)
	video.picture_sharpness = 0.0
	if not video.pc_picture.supported():
		check(video.picture_interpolation_blocker()=="windows" and video.picture_anime4k_blocker()=="windows","Says it is unavailable")
		finish(video)
		return
	check(video.picture_interpolation_blocker()=="" and video.picture_anime4k_blocker()=="","Both offered")
	await interpolation(app,video)
	await networks(app,video)
	await pair(video)
	video.set_picture_quality(false)
	await process_frame
	await process_frame
	check(shown(video)==video._desktop_texture and not video.pc_picture.between and not video.pc_picture.enhanced,"Everything released")
	finish(video)

func finish(video: Node) -> void:
	video.close_video()
	await process_frame
	print("PCVR_PICTURE checks=",checks," failed=",failed)
	if not failed: print("PCVR_PICTURE_OK")
	quit(1 if failed else 0)

func interpolation(app: Node, video: Node) -> void:
	video.preview_picture("picture_interpolation",true)
	check(video.picture_interpolating(),"Interpolating")
	check(await until(func(): return video.pc_picture.between and video.pc_picture.between.made>10,6),"Pictures in between")
	var between: RefCounted = video.pc_picture.between
	if not between: return
	check(shown(video)==between.output,"Shown in place of the film's frame")
	check(video.pc_picture.delay_ms()>40.0 and is_equal_approx(video._desktop_texture.get_meta("pcvr_delay_ms"),video.pc_picture.delay_ms()),"Sound waits as long")
	video.set_audio_delay(0.2)
	check(absf(video._desktop_texture.get_meta("pcvr_delay_ms")-200.0-video.pc_picture.delay_ms())<0.01,"Added to the chosen delay")
	video.set_audio_delay(0.0)
	# The source moment each refresh shows only moves on, by about as much as the display's time.
	var last := -1.0
	var backwards := 0
	var steps := []
	var start: int = between.total
	var made: int = between.made
	var end := Time.get_ticks_msec()+3000
	while Time.get_ticks_msec()<end:
		await process_frame
		if between._shown.is_empty(): continue
		var moment: float = between._shown[0]+between._shown[2]
		if last>=0.0:
			if moment<last-0.001: backwards += 1
			steps.append(moment-last)
		last = moment
	check(backwards==0,"Never goes back")
	var share := float(between.made-made)/maxi(1,between.total-start)
	print("PCVR_PICTURE share in between %.2f gpu ms %s" % [share,video.pc_picture.native.gpu_ms()])
	check(share>0.4,"Most refreshes fall between two frames")
	check(steps.max()<1.6,"No whole frame skipped "+str(steps.max()))
	check(app.interpolation_feedback.caption().contains("24"),"Feedback names both rates: "+app.interpolation_feedback.caption())
	# Its picture is the film's, a frame later.
	video.pause_playback()
	await until(func(): return false,0.4)
	check(same(shown(video).get_image(),video._desktop_texture.get_image())<0.01,"Paused on the film's own frame")
	video.seek_absolute(4000,"exact")
	check(await until(func(): return video.control.in_flight==0,8),"Jumped")
	await until(func(): return false,0.4)
	check(same(shown(video).get_image(),video._desktop_texture.get_image())<0.01,"Shows where it jumped to")
	video.seek_absolute(500,"exact")
	await until(func(): return video.control.in_flight==0,8)
	video.toggle_play()
	made = between.made
	check(await until(func(): return between.made>made+10,5),"Goes on after a jump")
	video.set_playback_speed(2.5)
	await process_frame
	check(not video.picture_interpolating() and video.interpolation_sample(0).get("state")=="speed","Steps aside at a speed that fills the refreshes")
	video.set_playback_speed(1.0)
	between = video.pc_picture.between
	video.pc_picture.stop_between("slow")
	check(video.picture_interpolation_blocker()=="load","Stopped for the load")
	await process_frame
	check(shown(video)==video._desktop_texture and video._desktop_texture.get_meta("pcvr_delay_ms")==0.0,"Film's own frames and sound again")
	video.retry_interpolation()
	check(video.picture_interpolation_blocker()=="","Tries again")
	video.preview_picture("picture_interpolation",false)
	await process_frame
	await process_frame

func networks(_app: Node, video: Node) -> void:
	video.seek_absolute(1000,"exact")
	await until(func(): return video.control.in_flight==0,8)
	video.preview_picture("picture_anime4k",true)
	check(video.pc_anime4k_mode()==Vector3i(1,1,1),"Mode A, level M, once")
	video.preview_picture("picture_interpolation",true)
	check(video.picture_interpolation_blocker()=="anime4k","One at a time")
	video.preview_picture("picture_interpolation",false)
	check(await until(func(): return video.pc_picture.enhanced_state=="ready",20),"Networks linked")
	await process_frame
	check(shown(video)==video.pc_picture.enhanced and Vector2i(shown(video).get_size())==Vector2i(2560,1440),"Twice as large")
	check(video.shown_picture().size==[2560,1440] and video.shown_picture().upscaled,"Info names the size")
	video.pause_playback()
	await until(func(): return false,0.4)
	check(same(shown(video).get_image(),video._desktop_texture.get_image())<0.03,"Still the film's picture")
	for mode in [2,3]:
		video.preview_picture("picture_anime4k_mode",mode)
		check(await until(func(): return video.pc_picture.enhanced_state=="ready" and video.pc_picture.enhanced_mode[2].x==mode,20),"Mode "+str(mode))
		await process_frame
		check(same(shown(video).get_image(),video._desktop_texture.get_image())<0.03,"Mode %d keeps the picture" % mode)
	video.preview_picture("picture_sharpness",0.8)
	await process_frame
	await process_frame
	check(video.pc_picture.passes.size()==1 and Vector2i(shown(video).get_size())==Vector2i(2560,1440),"Sharpened after it")
	video.toggle_play()
	for i in 5: video._pc_check_anime4k(100_000_000+i*1500,90.0,40.0)
	check(video.picture_anime4k_blocker()=="load","Stopped for the load")
	video.preview_picture("picture_anime4k_tier",0)
	check(video.picture_anime4k_blocker()=="","A lighter level tries again")
	video.preview_picture("picture_anime4k",false)

## 2D to 3D's two pictures, side by side in one texture, each with its own motion.
func pair(video: Node) -> void:
	video.preview_picture("picture_sharpness",0.0)
	video.seek_absolute(300,"exact")
	await until(func(): return video.control.in_flight==0,8)
	if not video.requested_play: video.toggle_play()
	video.vision.fill = true
	video.preview_picture("picture_interpolation",true)
	check(video.set_depth(true),"2D to 3D on")
	if not await until(func(): return video._binding.warped,20):
		check(false,"A stereo pair")
		return
	check(video.picture_anime4k_blocker()=="mode" and video.picture_interpolating(),"Interpolation takes the pair")
	check(await until(func(): return video.pc_picture.between and video.pc_picture.between.made>10,6),"Pictures in between the pairs")
	var size := Vector2i(video.vision.pair.output.get_size())
	check(shown(video)==video.pc_picture.between.output and Vector2i(shown(video).get_size())==size and video.pc_picture.between._eyes==2,"Two eyes at the pair's size")
	video.pause_playback()
	await until(func(): return false,0.6)
	check(same(shown(video).get_image(),video.vision.pair.output.get_image())<0.01,"Paused on the pair")
	video.vision.fill = false
	video.vision.pair.revision += 1
	await until(func(): return not video._binding.warped,3)
	check(video.picture_interpolation_blocker()=="mode","The shader's parallax keeps the film's frames")
	await process_frame
	await process_frame
	check(shown(video)==video._desktop_texture,"And shows them")
	video.set_depth(false)
	video.preview_picture("picture_interpolation",false)

## The clock the pictures are placed by: even steps from uneven frames, and a missed refresh counted.
func timeline_rules() -> void:
	var between := preload("res://pcvr/between.gd").new()
	var period := 1e9/90.0
	var last := between.advance(1_000_000_000,90.0)
	var worst := 0.0
	for i in range(1,400):
		var jitter := (1.5e6 if i%3==0 else -1.0e6)
		var at := between.advance(int(1e9+i*period+jitter),90.0)
		worst = maxf(worst,absf(at-last-period))
		last = at
	check(worst<0.2e6,"Even steps: worst %.2f ms" % (worst/1e6))
	var late := between.advance(int(1e9+401*period),90.0)
	check(absf(late-last-2*period)<0.3e6,"A missed refresh is two steps")
