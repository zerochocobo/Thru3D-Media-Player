extends SceneTree
## Titles of a Blu-ray 3D disc. Argument: an image or a BDMV folder, then "2d" when its main title is not
## 3D. Prints numbers only.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Views := preload("res://pcvr/two_views.gd")
var failed := false
var checks := 0
var app: Node
var video: Node

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func until(done: Callable,ms := 25000) -> bool:
	var deadline := Time.get_ticks_msec()+ms
	while not done.call() and Time.get_ticks_msec()<deadline: await process_frame
	return done.call()

func settled(session: int) -> bool:
	return await until(func(): return video._desktop_session>session and not video._waiting_audio and video._dvd!=null and video._drawn_pts>=0)

func tell(label: String,from: int) -> void:
	print("PCVR_DISC ",label," sound=",video._desktop_texture.get_meta("pcvr_audio",0)," kind=",Views.found(video).get("kind","2d")," size=",video._desktop_texture.get_size()," sbs=",video.stereo_sbs,
		" open_ms=",Time.get_ticks_msec()-from," duration=",video.control.duration_ms," pts=",video._drawn_pts," audio=",video._audio_tracks.size(),
		" fps=",video._desktop_texture.get_meta("pcvr_fps",0))

func run() -> void:
	var path := OS.get_cmdline_user_args()[0].replace("\\","/")
	app = Harness.new()
	app.settings_path = "user://pcvr-disc-views.cfg"
	root.add_child(app)
	current_scene = app
	video = app.video
	video.audio_muted = true
	await until(func(): return is_instance_valid(app.recent_menu) and app.recent_menu.platform!=null,8000)
	var from := Time.get_ticks_msec()
	check(video.open_local(app.recent_menu.platform.video_uri(path),"disc"),"Accepted")
	check(await settled(-1),"Opens")
	if failed:
		quit(1)
		return
	tell("main",from)
	var both := func(): return Views.found(video).get("kind","")=="mvc" and video.stereo_sbs and not video.top_bottom and video._desktop_texture.get_width()==3840
	var solid := not OS.get_cmdline_user_args().has("2d")
	if solid: check(both.call(),"Main title in 3D")
	else: check(Views.found(video).is_empty() and video._views==(Views.DISC if video._dvd.report.stereo else Views.TITLE if int(video._dvd.report.clips)>1 else Views.AUTO),"Title of a plain disc")
	print("PCVR_DISC stereo=",video._dvd.report.stereo," titles=",video.disc.titles.size())
	for target: int in [int(video.control.duration_ms*0.5),int(video.control.duration_ms*0.1),int(video.control.duration_ms*0.93)]:
		from = Time.get_ticks_msec()
		check(video.seek_absolute(target,"exact") and await until(func(): return video.control.in_flight==0),"Jump")
		print("PCVR_DISC jump to=",target," shown=",video._drawn_pts," ms=",Time.get_ticks_msec()-from)
		check(absi(video._drawn_pts-target)<1500,"Lands near "+str(target))
	if not video.requested_play: video.toggle_play()
	var pts: int = video._drawn_pts
	from = Time.get_ticks_msec()
	await create_timer(4.0).timeout
	print("PCVR_DISC played=",video._drawn_pts-pts," in=",Time.get_ticks_msec()-from)
	check(video._drawn_pts-pts>2500,"Plays")
	# Another sound track keeps both eyes and the place.
	if video._audio_tracks.size()>1:
		var session: int = video._desktop_session
		var other: int = 0
		for track: Dictionary in video._audio_tracks:
			if int(track.id)!=int(video._desktop_texture.get_meta("pcvr_audio",0)): other = int(track.id)
		pts = video._drawn_pts
		from = Time.get_ticks_msec()
		check(video.select_audio_track(other) and await settled(session),"Other sound track")
		tell("sound",from)
		check(both.call()==solid and absi(video._drawn_pts-pts)<4000,"Sound track keeps 3D and place")
	if not solid:
		await finish()
		return
	# Too slow: this disc goes on in 2D from the same place, with the sound track the viewer chose. An
	# attempt that failed before does not keep it from trying again.
	video.audio_track_id = int(video._desktop_texture.get_meta("pcvr_audio",0))
	video.two_views._flat[video.local_uri] = true
	var session: int = video._desktop_session
	pts = video._drawn_pts
	from = Time.get_ticks_msec()
	video._desktop_texture.set_meta("pcvr_stereo_failed","slow")
	check(await settled(session),"Falls back")
	tell("fallback",from)
	check(not video.stereo_sbs and video._desktop_texture.get_width()==1920 and absi(video._drawn_pts-pts)<4000,"2D from the same place")
	check(video.audio_track_id>0 and video.audio_track_id==int(video._desktop_texture.get_meta("pcvr_audio",0)),"The same sound track")
	video.two_views._flat.clear()
	# A short title, 3D or not, opens too.
	for row: Dictionary in video.disc.titles:
		if int(row.playlist)==video.disc.playing or int(row.duration_ms)<20000: continue
		session = video._desktop_session
		from = Time.get_ticks_msec()
		check(video.select_disc_title(int(row.playlist)) and await settled(session),"Title "+str(row.playlist))
		tell("title "+str(row.playlist),from)
		break
	await finish()

func finish() -> void:
	video.close_video()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
