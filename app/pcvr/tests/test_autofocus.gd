extends SceneTree
## Automatic stereo focus: what is measured of a picture whose two eyes are known, and what a film then does.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Focus := preload("res://scripts/stereo_autofocus.gd")
const Probe := preload("res://pcvr/autofocus.gd")
const IPD := 0.063
var failed := false
var checks := 0
var bumps := FastNoiseLite.new()

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failed = true
	push_error("PCVR_TEST "+label)

# Brightness by direction, in degrees: the left eye sees everything shift degrees further right.
func seen(longitude: float,latitude: float,shift: float,eye: int) -> Color:
	var v := 0.5+0.9*bumps.get_noise_2d(longitude+(-0.5 if eye==0 else 0.5)*shift,latitude)
	return Color(v,v,v)

func equirect(shift: float,stacked: bool,swap: bool) -> Texture2D:
	var one := Vector2i(540,270) if stacked else Vector2i(540,540)
	var image := Image.create(one.x if stacked else one.x*2,one.y*2 if stacked else one.y,false,Image.FORMAT_RGB8)
	for eye in 2:
		var at := Vector2i(0,eye*one.y) if stacked else Vector2i(eye*one.x,0)
		for y in range(one.y*2/5,one.y*3/5):
			for x in one.x:
				image.set_pixelv(at+Vector2i(x,y),seen((x+0.5)/one.x*180.0-90.0,90.0-(y+0.5)/one.y*180.0,shift,eye if not swap else 1-eye))
	return ImageTexture.create_from_image(image)

func fisheye(shift: float,fov: float) -> Texture2D:
	var one := 560
	var image := Image.create(one*2,one,false,Image.FORMAT_RGB8)
	for eye in 2:
		for y in range(one*2/5,one*3/5):
			for x in one:
				var p := (Vector2(x+0.5,y+0.5)/one-Vector2(0.5,0.5))*2.0
				if p.length()>=1.0: continue
				var turn := p.length()*deg_to_rad(fov*0.5)
				var axis := p.normalized()
				var d := Vector3(axis.x*sin(turn),-axis.y*sin(turn),-cos(turn))
				image.set_pixel(eye*one+x,y,seen(rad_to_deg(atan2(d.x,-d.z)),rad_to_deg(asin(d.y)),shift,eye))
	return ImageTexture.create_from_image(image)

func measured(probe: RefCounted,forward: Vector3,stacked := false,swap := false,lens := {}) -> RefCounted:
	var focus := Focus.new()
	var until := Time.get_ticks_msec()+2500
	while Time.get_ticks_msec()<until and focus._recent.size()<3:
		focus.tick(probe,1,Vector2i(probe.source.get_size()),forward,PI,stacked,swap,0.0,IPD,0.05,lens)
		await process_frame
	return focus

func near(focus: RefCounted,shift: float) -> bool:
	return focus.report.get("valid",false) and absf(focus.report.disparity_degrees-shift)<0.12

## A film whose right eye sits 6 of 1024 rows lower: only the switch moves it, by what was measured, and a hand takes over.
func levelled(app: Node,video: Node,film: String) -> void:
	check(video.open_library(video.sources.video_uri(film),film.get_file(),{},true),"Open the uneven clip")
	var until := Time.get_ticks_msec()+15000
	while Time.get_ticks_msec()<until and not video._frame_ready: await process_frame
	check(video.supports_auto_vertical() and not video.auto_vertical,"Offered, and off by default")
	await create_timer(1.0).timeout
	check(video._alignment_probe==null and video.shown_stereo_vertical()==0.0,"Nothing is measured while off")
	app._on_player_setting("auto_vertical",true)
	until = Time.get_ticks_msec()+9000
	while Time.get_ticks_msec()<until and (video._alignment_probe==null or not video._alignment_probe.done): await process_frame
	var found: float = video.shown_stereo_vertical()
	print("PCVR_LEVEL percent=",found," votes=",video._alignment_probe.votes if video._alignment_probe else [])
	check(absf(found-600.0/1024.0)<0.08,"Measured %s"%found)
	check(is_equal_approx(video.material.get_shader_parameter("stereo_offset").y,found*0.01) and video.stereo_vertical==0.0,"The picture moves, the hand's own value stays")
	video.toggle_eye_order()
	check(is_equal_approx(video.shown_stereo_vertical(),-found),"Exchanged eyes")
	video.toggle_eye_order()
	app._on_player_setting("auto_vertical",false)
	check(video.shown_stereo_vertical()==0.0 and video.material.get_shader_parameter("stereo_offset").y==0.0,"Off puts it back")
	app._on_player_setting("auto_vertical",true)
	video.close_video()
	check(not video.auto_vertical,"The switch is this film's own")
	check(video.open_library(video.sources.video_uri(film),film.get_file(),{},true),"Open it again")
	until = Time.get_ticks_msec()+15000
	while Time.get_ticks_msec()<until and not (video._frame_ready and video.shown_stereo_vertical()!=0.0): await process_frame
	check(video.auto_vertical and absf(video.shown_stereo_vertical()-found)<0.08,"Remembered with the film, measured anew")
	check(video.set_stereo_alignment("stereo_vertical",0.2) and not video.auto_vertical and is_equal_approx(video.shown_stereo_vertical(),0.2),"A hand on the slider takes over")
	video.close_video()

func run() -> void:
	bumps.frequency = 0.11
	var probe := Probe.new(root)
	check(probe.available(),"Measuring is available")
	for shift in [-1.5,0.0,2.0,9.0]:
		probe.source = equirect(shift,false,false)
		var found: RefCounted = await measured(probe,Vector3.FORWARD)
		check(near(found,shift),"Half sphere %s: %s"%[shift,found.report])
		if shift>1.0: check(absf(1.0/found.distance-deg_to_rad(shift)/IPD)<0.1/IPD*deg_to_rad(shift)+0.02,"Distance of %s degrees is %s"%[shift,found.distance])
	probe.source = equirect(3.0,true,false)
	check(near(await measured(probe,Vector3.FORWARD.rotated(Vector3.UP,0.5),true),3.0),"One eye above the other, looking aside")
	probe.source = equirect(3.0,false,true)
	check(near(await measured(probe,Vector3.FORWARD,false,true),3.0),"Exchanged eyes")
	var plain := Image.create(1080,540,false,Image.FORMAT_RGB8)
	plain.fill(Color(0.4,0.4,0.4))
	probe.source = ImageTexture.create_from_image(plain)
	var nothing: RefCounted = await measured(probe,Vector3.FORWARD)
	check(nothing.distance==0.0 and not nothing.report.get("valid",false),"Nothing to match on a plain wall")
	for shift in [0.0,4.0]:
		probe.source = fisheye(shift,190.0)
		var lens := {"texture":0,"external":false,"fov":190.0,"half":false,"size":Vector2(1120,560),"scale":Vector2.ONE}
		for aside in [0.0,-0.4]:
			var found: RefCounted = await measured(probe,Vector3.FORWARD.rotated(Vector3.UP,aside),false,false,lens)
			check(near(found,shift),"Lens %s looking %s aside: %s"%[shift,aside,found.report])
	probe.close()

	var app := Harness.new()
	app.settings_path = "user://pcvr-focus-tests.cfg"
	root.add_child(app)
	current_scene = app
	var video: Node = app.video
	var film := OS.get_cmdline_user_args()[0].get_base_dir().path_join("pcvr-focus_180_LR.mp4")
	check(video.open_library(video.sources.video_uri(film),film.get_file(),{},true),"Open the stereo clip")
	var until := Time.get_ticks_msec()+15000
	while Time.get_ticks_msec()<until and not video._frame_ready: await process_frame
	check(video._frame_ready and video.stereo_sbs and video.geometry==1,"A half sphere for each eye")
	check(video.stereo_focus_shape()==Vector2.ZERO and video.autofocus.distance==0.0,"Off by default")
	app._on_setting_changed("stereo_focus_mode",1)
	var worst := 0
	until = Time.get_ticks_msec()+4000
	while Time.get_ticks_msec()<until and video.autofocus.distance==0.0:
		await process_frame
		var before := Time.get_ticks_usec()
		video.pc_focus.mpv_stereo_focus_result()
		worst = maxi(worst,Time.get_ticks_usec()-before)
	await create_timer(1.5).timeout
	print("PCVR_FOCUS distance=",video.autofocus.distance," report=",video.autofocus.report," collect_us=",worst," shape=",video.stereo_focus_shape())
	check(absf(video.autofocus.report.get("disparity_degrees",0.0)-2.8125)<0.15 and video.autofocus.distance>0.0,"The film's own distance is measured")
	check(is_equal_approx(video.stereo_focus_shape().x,video.autofocus.distance) and float(video.material.get_shader_parameter("focus_scale"))<0.99,"The picture moves there")
	check(video.autofocus_measures,"Captions can follow it")
	check(worst<3000,"The main thread does not wait")
	app._on_setting_changed("stereo_focus_mode",0)
	await create_timer(0.2).timeout
	check(video.autofocus.distance==0.0 and video.stereo_focus_shape()==Vector2.ZERO,"Off again")
	video.close_video()
	await levelled(app,video,film.get_base_dir().path_join("pcvr-tilt_180_LR.mp4"))
	app.queue_free()
	for i in 3: await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
