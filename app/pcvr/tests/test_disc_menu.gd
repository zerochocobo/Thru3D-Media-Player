extends SceneTree
## A disc's own menu: PATH [PLAYLIST X Y]: the button at X,Y (0..1 of the picture) starts PLAYLIST.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

## An image as a cloud drive serves it: byte ranges over HTTP.
const Share := preload("res://scripts/co_watch/media_share.gd")
class Served extends Share.Client:
	var file: FileAccess
	var bytes := 0
	func read(_stream: int, offset: int, length: int, on_data: Callable, on_end: Callable) -> int:
		file.seek(offset)
		var data := file.get_buffer(length)
		bytes += data.size()
		on_data.call(offset,data)
		on_end.call(true)
		return 1
	func cancel(_id: int) -> void: pass
var served: Served
var proxy: Share.Proxy

func serve(path: String) -> String:
	served = Served.new()
	served.file = FileAccess.open(path,FileAccess.READ)
	proxy = Share.Proxy.new(served)
	proxy.sizes[7] = served.file.get_length()
	process_frame.connect(proxy.poll)
	app.recent_menu.platform._saved["dav"] = {"id":"dav","kind":"cloud","name":"Drive","provider":"webdav","url":"http://127.0.0.1:%d/7"%proxy.port,"username":"demo","password":"demo"}
	return "cloud://dav/disc.iso"

var failed := false
var checks := 0
var app: Node
var video: Node
func _initialize() -> void: run.call_deferred()
func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func until(seconds: float,done: Callable) -> bool:
	var deadline := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<deadline:
		if done.call(): return true
		await process_frame
	return done.call()

func menu() -> bool:
	if OS.has_environment("PCVR_FLAT_MENU"): video.disc.stereo = false
	return video.open_disc_menu()

func shot(name: String) -> void:
	if not OS.has_environment("PCVR_SHOTS"): return
	var image: Image = video._desktop_texture.get_image()
	var row: Dictionary = video.disc_menu.bitmap
	if image and not row.is_empty():
		image.convert(Image.FORMAT_RGBA8)
		var plane := Image.create_from_data(row.width,row.height,false,Image.FORMAT_RGBA8,video.disc_menu.pixels)
		var scale := Vector2(image.get_size())/Vector2(row.canvas_width,row.canvas_height)
		plane.resize(roundi(row.width*scale.x),roundi(row.height*scale.y))
		image.blend_rect(plane,Rect2i(Vector2i.ZERO,plane.get_size()),Vector2i(Vector2(row.x,row.y)*scale))
	if image: image.save_png(OS.get_environment("PCVR_SHOTS").path_join(name+".png"))

func run() -> void:
	var args := OS.get_cmdline_user_args()
	app = Harness.new()
	app.settings_path = "user://pcvr-disc-menu-tests.cfg"
	root.add_child(app)
	current_scene = app
	video = app.video
	video.audio_muted = true
	var place: String = args[0].replace("\\","/")
	var uri: String
	if place.begins_with("remote:"): uri = serve(place.trim_prefix("remote:"))
	elif place.begins_with("share:"): # share:HOST/SHARE:path below it
		app.recent_menu.platform._saved["nas"] = {"id":"nas","kind":"smb","name":"Share","host":place.get_slice(":",1),"user":"","password":""}
		uri = "smb://nas/"+place.get_slice(":",2)
	else: uri = app.recent_menu.platform.video_uri(place)
	var opening := Time.get_ticks_msec()
	check(video.open_library(uri,"disc.iso" if served else uri.get_file()),"Disc accepted")
	check(await until(60,func(): return video._has_desktop_video() and video._drawn_pts>=0),"Main title plays")
	var main: int = video.disc.main
	var kind: String = video.disc.menu_kind
	print("PCVR_MENU main_ms=",Time.get_ticks_msec()-opening," read=",served.bytes if served else 0," error=",video.media.error," ",video.picker_error)
	print("PCVR_MENU kind=",video.disc.menu_kind," stereo=",video.disc.stereo," main=",main," titles=",video.disc.titles.size())
	if OS.has_environment("PCVR_FLAT_MENU"): video.disc.stereo = false # the menu of a 3D disc, to have a Blu-ray one
	if video.disc.stereo: # A 3D disc plays both eyes from there too. Its menu is not offered.
		check(preload("res://pcvr/two_views.gd").found(video).get("kind","")=="mvc" and video._desktop_texture.get_width()==3840,"Both eyes")
		check(not video.disc.menu_available(),"No menu for 3D")
		video.seek_absolute(600000,"exact")
		check(await until(25,func(): return video.control.in_flight==0 and video._drawn_pts>=599000) and video.media.error.is_empty(),"Jump in 3D")
		await done()
		return
	check(video.disc.menu_available(),"Menu offered")
	if failed:
		await done()
		return
	video.seek_absolute(60000,"exact")
	await until(10,func(): return video.control.in_flight==0 and video._drawn_pts>=59000)
	var began := Time.get_ticks_msec()
	var left: int = video._drawn_pts
	var slack := 3000
	check(menu() and not menu(),"Menu asked for once")
	var marks := {}
	check(await until(25,func():
		if not marks.has("report") and video._next_dvd and not video._next_dvd.report.is_empty(): marks.report = Time.get_ticks_msec()-began
		if not marks.has("stream") and video._candidate: marks.stream = Time.get_ticks_msec()-began
		return video.disc.menu_session and video._drawn_pts>=0),"Menu plays")
	print("PCVR_MENU marks=",marks)
	print("PCVR_MENU open_ms=",Time.get_ticks_msec()-began," size=",video.media.format.get("width")," duration=",video.control.duration_ms)
	check(await until(25,func(): return not video.disc_menu.bitmap.is_empty() and video.disc_menu.state.get("menu",false)),"Buttons appear")
	print("PCVR_MENU buttons_ms=",Time.get_ticks_msec()-began," state=",video.disc_menu.state)
	await until(1.5,func(): return false)
	shot("menu-1")
	check(video.bitmap_subtitles.texture!=null and not video.caption.visible,"Buttons are drawn")
	check(not video.seek_absolute(5000,"exact") and not video.set_depth(true) and video.disc.titles.size()>0 and video.disc.main==main,"A menu has no timeline")
	check(not video.disc.titles.is_empty() and video.disc.extra(),"The film's place is kept")
	var pts: int = video._drawn_pts
	var ahead := 0
	var held := 0
	var last := Time.get_ticks_msec()
	await until(4,func():
		ahead = maxi(ahead,int(float(video._desktop_texture.get_meta("pcvr_ahead_ms",0))))
		held += Time.get_ticks_msec()-last if video.buffering.holding else 0
		last = Time.get_ticks_msec()
		return false)
	print("PCVR_MENU ran=",video._drawn_pts-pts," of 4000 ahead=",ahead," held=",held," clock=",roundi(video._desktop_player.stream_position*1000)," error=",video.media.error)
	check(video.disc.menu_session and video.media.error.is_empty(),"Menu goes on")
	video.pause_playback()
	await until(1,func(): return false)
	video.requested_play = true
	video._sync_transport()
	# The ray over the screen, as the controller casts it.
	var area: Dictionary = video.disc_menu.bitmap
	if not area.is_empty():
		var hit := 0
		for step in 81:
			var uv := Vector2(step%9+0.5,int(step/9)+0.5)/9.0
			var at: Vector3 = video.panel.to_global(Vector3((uv.x-0.5)*video._flat.size.x,(0.5-uv.y)*video._flat.size.y,0))
			var eye: Vector3 = video.panel.to_global(Vector3(0,0,2))
			var found = video.disc_menu_uv(eye,(at-eye).normalized())
			if found!=null and found.distance_to(uv)<0.02: hit += 1
		check(hit>0,"Rays reach the buttons")
	if args.size()>3:
		var uv := Vector2(float(args[2]),float(args[3]))
		video.disc_menu.point(null,uv,Time.get_ticks_msec())
		await until(0.3,func(): return false)
		video.disc_menu.point(null,uv,Time.get_ticks_msec())
		await until(0.6,func(): return false)
		shot("menu-2")
		began = Time.get_ticks_msec()
		check(video.disc_menu.activate(null,uv),"Button pressed")
		check(await until(20,func(): return not video.disc.menu_session and video._drawn_pts>=0),"The chosen title plays")
		print("PCVR_MENU title_ms=",Time.get_ticks_msec()-began," playing=",video.disc.playing," at=",video._drawn_pts," audio=",video._desktop_texture.get_meta("pcvr_audio",0)," error=",video.media.error)
		check(video.disc.playing==int(args[1]),"It is the right one")
		shot("menu-3")
		check(video.control.duration_ms>0,"A title again")
		left = video._drawn_pts
		began = Time.get_ticks_msec()
		check(menu() and await until(25,func(): return video.disc.menu_session and video._drawn_pts>=0),"Back to the menu")
		left += (Time.get_ticks_msec()-began)/2 # It went on while the menu was opened.
		slack += (Time.get_ticks_msec()-began)/2
	check(video.play_disc_main(false) and await until(20,func(): return not video.disc.menu_session and video._drawn_pts>=0),"Resume")
	print("PCVR_MENU left=",left," resume=",video._drawn_pts," playing=",video.disc.playing)
	check(video.disc.playing==main and absi(video._drawn_pts-left)<slack,"Where it was left")
	check(menu() and await until(25,func(): return video.disc.menu_session and video._drawn_pts>=0),"Menu once more")
	check(video.play_disc_main(true) and await until(20,func(): return not video.disc.menu_session and video._drawn_pts>=0),"From the start")
	check(video._drawn_pts<8000,"At the start")
	if video._dvd and video._dvd._shared: # The share drops while the film plays, and is there again.
		var lost: int = video._dvd.child.pid
		OS.kill(lost)
		video.seek_absolute(90000,"exact")
		check(await until(30,func(): return video._drawn_pts>89000 and video._dvd and video._dvd.child.pid!=lost) and video.media.error.is_empty(),"The film goes on after the share dropped: %d %s"%[video._drawn_pts,video.media.error])
	# The menu program dies: the film comes back and the menu is no longer offered.
	check(menu() and await until(25,func(): return video.disc.menu_session and video._drawn_pts>=0),"Menu before a fault")
	OS.kill(video._dvd.child.pid)
	check(await until(20,func(): return not video.disc.menu_session and video._drawn_pts>=0),"The film after a fault")
	check(video.disc.menu_unsupported() and not video.disc.menu_available() and video.media.error.is_empty(),"Fault told")
	# Closing while a menu opens leaves nothing behind.
	video.disc.menu_kind = kind
	check(menu(),"Menu opening")
	video.close_video()
	check(not video._dvd and not video._next_dvd and video._opening==0,"Closed while it opened")
	await until(2,func(): return false)
	check(not video._has_desktop_video() and not video._next_dvd,"Nothing opens afterwards")
	# The drive is pulled out while the menu is up: one try for the film, then the player says so.
	check(video.open_library(uri,"disc.iso" if served else uri.get_file()) and await until(60,func(): return video._has_desktop_video() and video._drawn_pts>=0),"Opened again")
	if OS.has_environment("PCVR_FLAT_MENU"): video.disc.stereo = false
	video.disc.menu_kind = kind
	check(menu() and await until(25,func(): return video.disc.menu_session and video._drawn_pts>=0),"Menu before the disc goes")
	video.local_uri = "file:///Q%3A/gone.iso"
	OS.kill(video._dvd.child.pid)
	check(await until(20,func(): return not video._dvd and not video.media.error.is_empty()),"The lost disc is told")
	await until(1,func(): return false)
	check(not video._next_dvd and video._opening==0,"And not asked for again")
	await done()

func done() -> void:
	var began := Time.get_ticks_msec()
	video.close_video()
	check(not video._dvd and not video._next_dvd and Time.get_ticks_msec()-began<1500,"Closed at once")
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
