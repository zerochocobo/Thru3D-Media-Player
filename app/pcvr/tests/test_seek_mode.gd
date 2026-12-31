extends SceneTree
## Speed and precise jumps: where each lands, that sound and clock go on from there, and what stays exact.
class Player extends "res://pcvr/video.gd":
	func _record_history(_force: bool = false) -> void: pass
	func _read_captions(_path: String, _discover: bool) -> bool: return false

var checks := 0
var failed := false
var video: Node

func check(ok: bool,label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func _initialize() -> void:
	run.call_deferred()

func until(done: Callable,seconds := 8.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not done.call() and Time.get_ticks_msec()<end: await process_frame
	return done.call()

func jump(target: int,mode: String,ahead := false) -> int:
	var begin := Time.get_ticks_msec()
	check(video.seek_absolute(target,mode,false,ahead),"Jump accepted")
	check(await until(func(): return video.control.in_flight==0),"Jump finished %d %s"%[target,mode])
	var at: int = video.control.observed_position_ms
	print("PCVR_JUMP ",target," ",mode," ahead=",ahead," at=",at," ms=",Time.get_ticks_msec()-begin)
	return at

func near(at: int,wanted: int,label: String) -> void:
	check(absi(at-wanted)<=70,"%s: at %d, wanted %d"%[label,at,wanted])

## The end of a loop moved by hand: the picture stands on it, and the film goes on from there by itself.
func tuned(kind: String) -> void:
	var loop: RefCounted = video.bookmark_loop
	var there := func(at: int) -> bool: return video.control.in_flight==0 and absi(int(video._desktop_texture.get_meta("pcvr_pts_ms",0))-at)<=70
	video.requested_play = true
	video._sync_transport()
	check(loop.tune(12000,true),kind+" the first step is taken")
	for step in range(1,16): # held: later steps come while the seek before them still runs
		loop.tune(12000+step*100,true)
		await process_frame
	check(await until(func(): return there.call(13500)),kind+" the picture follows to the last step")
	await create_timer(0.8).timeout
	check(there.call(13500) and video._desktop_player.paused,kind+" and stands there while the trigger is down")
	loop.tune(13600,false)
	check(await until(func(): return there.call(13600)) and video._desktop_player.paused,kind+" and on the place it was let go at")
	check(await until(func(): return loop.tune_ms<0,4) and not video._desktop_player.paused,kind+" then the film goes on")
	var surface: Texture2D = video._desktop_texture
	check(await until(func(): return float(surface.get_meta("pcvr_pts_ms",0))>13900,3) and float(surface.get_meta("pcvr_pts_ms",0))<15500,kind+" from there")
	video.pause_playback()
	loop.tune(9000,true); loop.tune(9100,false)
	check(await until(func(): return there.call(9100)) and await until(func(): return loop.tune_ms<0,4),kind+" a paused film is shown the place too")
	await create_timer(0.4).timeout
	check(video._desktop_player.paused and there.call(9100),kind+" and stays paused")

func run() -> void:
	video = Player.new()
	root.add_child(video)
	root.add_child(Camera3D.new())
	video.audio_volume = 0.01
	var dir := OS.get_cmdline_user_args()[0].get_base_dir()
	for kind in ["mp4","mkv","ts","avi"]:
		check(video.open_local("file://"+dir.path_join("pcvr-keys."+kind).replace("\\","/").uri_encode(),"Keys",0,false) and await until(func(): return video.local_uri.ends_with("."+kind) and video._frame_ready and not video._opening and not video._candidate),"Open "+kind)
		print("PCVR_KIND ",kind," duration=",video.control.duration_ms)
		near(await jump(12000,"exact"),12000,kind+" precise")
		near(await jump(13000,"speed"),10000,kind+" speed goes to the key picture before")
		# The clock goes on from there, with sound beside it.
		var surface: Texture2D = video._desktop_texture
		await until(func(): return float(surface.get_meta("pcvr_pts_ms",0))>10900,4)
		var pts := float(surface.get_meta("pcvr_pts_ms",0))
		var sound := float(surface.get_meta("pcvr_mixed_ms",-1))
		check(pts>10900 and pts<12500 and absf(sound-pts)<400,"%s goes on at %.0f with sound at %.0f"%[kind,pts,sound])
		var from: int = video.control.observed_position_ms
		var at: int = await jump(from+3000,"speed",true)
		near(at,15000,kind+" a skip forward reaches the next one")
		near(await jump(1000,"speed"),0,kind+" the beginning")
		near(await jump(38000,"speed",true),35000,kind+" near the end the one before")
		# The setting decides when nothing is said, a repeated part never loses its place.
		video.seek_mode = "exact"
		near(await jump(22000,""),22000,kind+" setting precise")
		video.seek_mode = "speed"
		near(await jump(22000,""),20000,kind+" setting speed")
		video.pause_playback()
		near(await jump(27400,"speed"),25000,kind+" paused")
		near(await jump(27400,"exact"),27400,kind+" paused precise")
		video.requested_play = true
		video._sync_transport()
		# Several in a row: only the last counts, and it keeps its own kind.
		for target in [8000,31000,17000]: video.seek_absolute(target,"speed")
		near(await jump(18000,"exact"),18000,kind+" precise after quick ones")
		video.seek_absolute(18000,"exact")
		near(await jump(33000,"speed"),30000,kind+" quick after a precise one")
		await tuned(kind)
	video.close_video()
	await process_frame
	video.queue_free()
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
