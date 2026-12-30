extends SceneTree
## Damaged Blu-ray images that no disc reader opens: the film plays from its largest clip. Arguments are pairs of
## an image and "2d", "3d" or "no" (nothing in it can be played); "film" is an ordinary film named as an image, "junk"
## no image at all. An image is a path, or a name behind the
## address of tools/pcvr/disc_server.py: http://127.0.0.1:PORT/NAME/film.iso. Prints numbers only.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Views := preload("res://pcvr/two_views.gd")
const I18n := preload("res://scripts/i18n.gd")
const Failure := preload("res://pcvr/open_failure.gd")
var checks := 0
var failures := 0
var app: Node
var video: Node

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_DISC_RECOVERY "+label)

func until(done: Callable,ms := 60000) -> bool:
	var deadline := Time.get_ticks_msec()+ms
	while not done.call() and Time.get_ticks_msec()<deadline: await process_frame
	return done.call()

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://disc-recovery-%d.cfg"%Time.get_ticks_usec()
	root.add_child(app)
	current_scene = app
	video = app.video
	await until(func(): return is_instance_valid(app.recent_menu) and app.recent_menu.platform!=null,8000)
	var args := OS.get_cmdline_user_args()
	check(args.size()>1 and args.size()%2==0,"Has images")
	for i in range(0,args.size()-1,2): await film(args[i].replace("\\","/"),args[i+1])
	if not args[0].begins_with("http"):
		var folder := ProjectSettings.globalize_path("user://named-iso")
		DirAccess.make_dir_recursive_absolute(folder)
		DirAccess.copy_absolute(ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples/pcvr-speech.mp4").simplify_path(),folder.path_join("film.iso"))
		FileAccess.open(folder.path_join("junk.iso"),FileAccess.WRITE).store_buffer(Crypto.new().generate_random_bytes(300000))
		for kind in ["film","junk"]: await film(folder.path_join(kind+".iso"),kind)
		if failures==0: await leave(args[0].replace("\\","/"))
	video.close_video()
	app.queue_free()
	for i in 5: await process_frame
	print("PCVR_DISC_RECOVERY checks=",checks," failures=",failures)
	quit(1 if failures else 0)

## The viewer leaves while the image is still looked at.
func leave(path: String) -> void:
	video.open_local(app.recent_menu.platform.video_uri(path),"leave")
	var reader: RefCounted = video._next_dvd
	check(await until(func(): return reader._folder!=null or reader.failed),"Looks at the image")
	var from := Time.get_ticks_msec()
	video.close_video()
	var ms := Time.get_ticks_msec()-from
	print("PCVR_DISC_RECOVERY left ms=",ms)
	check(ms<1500 and reader._film.is_empty() and not video._next_dvd,"Leaves at once")

func heard() -> float:
	var sound := AudioEffectCapture.new()
	sound.buffer_length = 1.0
	AudioServer.add_bus_effect(0,sound,0)
	await create_timer(0.8).timeout
	var loudest := 0.0
	for sample in sound.get_buffer(sound.get_frames_available()): loudest = maxf(loudest,maxf(absf(sample.x),absf(sample.y)))
	AudioServer.remove_bus_effect(0,0)
	return loudest

func film(path: String,kind: String) -> void:
	var session: int = video._desktop_session
	var from := Time.get_ticks_msec()
	var label := path.get_file()
	if path.begins_with("http://"):
		var net: Node = video.sources
		var id: String = net._id()
		net._saved[id] = {"id":id,"kind":"cloud","provider":"webdav","name":"Drive","url":path.get_slice("/",0)+"//"+path.get_slice("/",2),
			"username":"viewer","password":"fixture-token"}
		check(video.open_library("cloud://"+id+"/"+path.get_slice("://",1).get_slice("/",1)+"/"+label,label),"Accepted "+label)
	else: check(video.open_local(app.recent_menu.platform.video_uri(path),label),"Accepted "+label)
	if kind in ["no","junk"]:
		check(await until(func(): return not video._opening and not video._next_dvd and not video._candidate),"Gives up "+label)
		print("PCVR_DISC_RECOVERY ",label," refused ms=",Time.get_ticks_msec()-from," error=",video.media.error," ",video.picker_error)
		var why := ["not_a_disc"] if kind=="junk" else ["network_disc","not_a_disc","media_blank"]
		check(video._dvd==null and video._desktop_session==session and why.any(func(reason): return I18n.t(Failure.message({"reason":reason})) in [video.media.error,video.picker_error]),"The message "+label+": "+video.media.error+video.picker_error)
		return
	if kind=="film":
		check(await until(func(): return video._desktop_session>session and video._drawn_pts>=0 and video.control.in_flight==0,20000) and video._dvd==null,"Plays as the film it is "+label+" "+str(video.media.error))
		print("PCVR_DISC_RECOVERY ",label," film open_ms=",Time.get_ticks_msec()-from," duration=",video.control.duration_ms)
		check(video.control.duration_ms>5000 and not video.stereo_sbs and video.seek_absolute(3000,"exact") and await until(func(): return video.control.in_flight==0,15000) and absi(video._drawn_pts-3000)<2500,"And jumps "+label)
		return
	if not await until(func(): return video._desktop_session>session and video._dvd!=null and video._drawn_pts>=0 and not video._waiting_audio,90000):
		check(false,"Plays "+label+" "+str(video.media.error)+str(video.picker_error))
		return
	var both := func() -> bool: return Views.found(video).get("kind","")=="mvc" and video.stereo_sbs and video._desktop_texture.get_width()==3840
	print("PCVR_DISC_RECOVERY ",label," open_ms=",Time.get_ticks_msec()-from," size=",video._desktop_texture.get_size()," duration=",video.control.duration_ms,
		" sound=",video._audio_tracks.size()," kind=",Views.found(video).get("kind","2d"))
	check(video._dvd.report.get("recovered",false) and video.disc.titles.is_empty() and not video.disc.menu_available(),"Without titles "+label)
	check(both.call()==(kind=="3d") and (kind=="3d" or Views.found(video).is_empty()),"Eyes "+label)
	check(video.control.duration_ms>10000 and not video._audio_tracks.is_empty(),"Its length and sound "+label)
	var loud := await heard()
	check(loud>0.005,"Heard "+label)
	for part: float in [0.5,0.05,0.8]:
		from = Time.get_ticks_msec()
		var target := int(video.control.duration_ms*part)
		check(video.seek_absolute(target) and await until(func(): return video.control.in_flight==0,30000) and absi(video._drawn_pts-target)<3000,"Jump to %d of %s"%[target,label])
		print("PCVR_DISC_RECOVERY jump to=",target," shown=",video._drawn_pts," ms=",Time.get_ticks_msec()-from)
	var pts: int = video._drawn_pts
	from = Time.get_ticks_msec()
	await create_timer(3.0).timeout
	var picture: Image = video._desktop_texture.get_image()
	var seen := {}
	for i in 400: seen[picture.get_pixel((i%20)*picture.get_width()/20,(i/20)*picture.get_height()/20).to_rgba32()] = true
	check(seen.size()>8,"Seen "+label)
	print("PCVR_DISC_RECOVERY played=",video._drawn_pts-pts," in=",Time.get_ticks_msec()-from," loudest=",loud," colors=",seen.size())
	check(video._drawn_pts-pts>1500,"Goes on "+label)
	if kind=="3d" and OS.get_environment("PCVR_FLAT_HOOK")=="1": await flat(label)
	var service: RefCounted = video._dvd._folder
	var pid := int(service.child.pid)
	service = null
	video.close_video()
	check(await until(func(): return not OS.is_process_running(pid),8000),"Its reader ends with the film "+label)

## Too slow for both eyes: the film goes on in 2D.
func flat(label: String) -> void:
	video.two_views._flat[video.local_uri] = true
	var session: int = video._desktop_session
	var pts: int = video._drawn_pts
	video._desktop_texture.set_meta("pcvr_stereo_failed","slow")
	check(await until(func(): return video._desktop_session>session and not video._waiting_audio and video._drawn_pts>=0),"Falls back "+label)
	print("PCVR_DISC_RECOVERY flat size=",video._desktop_texture.get_size()," shown=",video._drawn_pts," from=",pts)
	check(Views.found(video).is_empty() and not video.stereo_sbs and video._desktop_texture.get_width()==1920 and absi(video._drawn_pts-pts)<4000,"2D from the same place "+label)
	video.two_views._flat.clear()
