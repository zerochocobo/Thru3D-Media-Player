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

func run() -> void:
	video = Player.new()
	root.add_child(video)
	root.add_child(Camera3D.new())
	video.audio_volume = 0.01
	var dir := OS.get_cmdline_user_args()[0].get_base_dir()
	for kind in ["mp4","mkv","ts","avi"]:
		check(video.open_local(dir.path_join("pcvr-keys."+kind),"Keys",0,false) and await until(func(): return video.local_uri.ends_with("."+kind) and video._frame_ready and not video._opening and not video._candidate),"Open "+kind)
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
	video.close_video()
	await process_frame
	video.queue_free()
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
