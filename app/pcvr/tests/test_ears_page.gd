extends "res://pcvr_tests/test_player.gd"
## Choosing ears by ear, on this computer: every set makes its own sounds round the head, a card is heard at once and is
## used for the film afterwards, and while the page is open the film and the songs keep quiet. How the page is used in
## every detail is for the shared test_sound_ears.gd. THRU3D_SHOTS=<folder> keeps pictures of it.
const Page := preload("res://scripts/sound_ears_page.gd")
const Ears := preload("res://scripts/sound_ears.gd")
const STEPS := 24
const KNOCK := 8192*4
var app: Node
var menu: Node
var tap: AudioEffectCapture

func until(condition: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not condition.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

## How loud one knock is in either ear.
func level(sound: PackedByteArray, step: int) -> Vector2:
	var sum := Vector2.ZERO
	for at in range(step*KNOCK,(step+1)*KNOCK,4):
		var frame := Vector2(sound.decode_s16(at),sound.decode_s16(at+2))/32768.0
		sum += frame*frame
	return Vector2(sqrt(sum.x),sqrt(sum.y))

func sounds() -> void:
	var platform: Object = app.video.platform
	check(Ears.supported(platform),"Offered on this PC")
	var began := Time.get_ticks_msec()
	for index in Ears.EARS.size(): Ears.prepare(platform,index)
	check(Time.get_ticks_msec()-began<30,"The picture does not wait for them: %d ms"%(Time.get_ticks_msec()-began))
	var made := {}
	check(await until(func():
		for index in Ears.EARS.size():
			if made.has(index): continue
			var sound: PackedByteArray = Ears.take(platform,index)
			if not sound.is_empty(): made[index] = sound
		return made.size()==Ears.EARS.size(),20),"Every set has its sounds: %d"%made.size())
	print("PCVR_EARS ready_ms=",Time.get_ticks_msec()-began)
	for index in made:
		check(made[index].size()==STEPS*KNOCK,"A knock for every place: %d"%made[index].size())
		var ahead := level(made[index],0)
		var right := level(made[index],6)
		var left := level(made[index],18)
		print("PCVR_EARS ",Ears.EARS[index]," ahead=",ahead," right=",right," left=",left)
		check(ahead.length()>0.01 and absf(linear_to_db(ahead.x/ahead.y))<3.0,"%s: ahead is in the middle"%Ears.EARS[index])
		check(right.y>right.x*1.3 and left.x>left.y*1.3,"%s: either side is on its own side"%Ears.EARS[index])
		check(index==0 or made[index]!=made[0],"%s sounds different"%Ears.EARS[index])

## How loud either ear is on the way out of the player, from now on.
func heard(seconds: float) -> Vector2:
	tap.clear_buffer()
	await create_timer(seconds).timeout
	var sum := Vector2.ZERO
	for frame in tap.get_buffer(tap.get_frames_available()): sum += frame*frame
	return Vector2(sqrt(sum.x),sqrt(sum.y))

func press(value: String) -> void:
	await create_timer(Page.SETTLE_SECONDS+0.1).timeout
	menu.ears_page.choose(Page.KEY,value)
	menu.refresh()

func picture(name: String) -> void:
	if not OS.has_environment("THRU3D_SHOTS"): return
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.fov = 58
	camera.global_transform = menu.global_transform*Transform3D(Basis.IDENTITY,Vector3(0,0,1.6))
	camera.make_current()
	for i in 8: await process_frame
	root.get_texture().get_image().save_png(OS.get_environment("THRU3D_SHOTS").path_join("ears-%s.png"%name))
	camera.queue_free()
	app.xr_camera.make_current()

func page() -> void:
	var page: RefCounted = menu.ears_page
	await create_timer(0.6).timeout # for the end of what played before
	check(page.mode==Page.HOME and (await heard(1.0)).length()<0.001,"It opens in silence")
	check(await until(func(): return page._ready(),20),"Its sounds are ready")
	await picture("home")
	await press("h13")
	check(page.mode==Page.LISTEN and app.sound_ears.ears=="h13","A card is used at once")
	# In front, on the right, behind, on the left, a second each, slower on a busy computer.
	check(await until(func(): return page._knock>=4,20),"It knocks on the right")
	var right := await heard(0.45)
	await picture("listen")
	check(await until(func(): return page._knock>=10,20),"And on the left")
	var left := await heard(0.45)
	print("PCVR_EARS heard right=",right," left=",left)
	check(right.y>right.x*1.3 and left.x>left.y*1.3,"Each from its own side: %s %s"%[right,left])
	await press(Page.FIND)
	check(page.mode==Page.ASK and (await heard(1.0)).length()>0.01,"A question is heard")
	await picture("ask")
	for i in 28:
		if page.mode!=Page.ASK: break
		check(await until(func(): return page._heard and page._said.is_empty(),6),"Question %d is asked"%(i+1))
		page.choose(Page.KEY,page.EarsTest.FRONT if page.test.question.step in [0,1,2,3,21,22,23] else page.EarsTest.BEHIND)
		await until(func(): return page._said.is_empty(),3)
	check(await until(func(): return page.mode==Page.RESULT,4),"The outcome is told: "+page.mode)
	await create_timer(0.3).timeout
	await picture("result")
	check(app.sound_ears.ears in Ears.EARS,"Someone's ears are in use")
	await press(Ears.STANDARD)
	check(app.sound_ears.ears==Ears.STANDARD,"And another choice stays open")

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://pcvr-ears-page.cfg"
	root.add_child(app)
	current_scene = app
	menu = app.recent_menu
	tap = AudioEffectCapture.new()
	tap.buffer_length = 3.0
	AudioServer.add_bus_effect(0,tap)
	var video: Node = app.video
	await sounds()
	var path := samples.path_join("pcvr-sides-51.mkv")
	check(video.open_local(video.sources.video_uri(path),path.get_file(),0,true),"Open")
	check(await until(func(): return video._frame_ready and video.media.state=="playing",15),"Playing")
	video.loop_enabled = true
	menu.visible = true
	menu.section = menu.Section.SETTINGS
	menu.open_settings_page(Page.PAGE)
	check(await until(func(): return not video.requested_play and app.background_audio._hushed,3),"The film and the songs keep quiet")
	await page()
	check(not video.requested_play,"And stay so")
	menu.visible = false
	check(await until(func(): return video.requested_play and video.media.state=="playing" and not app.background_audio._hushed,4),"Leaving goes on with them")
	# A film that was paused before stays so.
	video.pause_playback()
	menu.visible = true
	check(await until(func(): return app.background_audio._hushed,3),"Open again")
	menu.visible = false
	check(await until(func(): return not app.background_audio._hushed,3) and not video.requested_play,"A paused film stays paused")
	video.close_video()
	for i in 5: await process_frame
	print("PCVR_EARS checks=",checks," failed=",failed)
	quit(1 if failed else 0)
