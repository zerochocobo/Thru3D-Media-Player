extends SceneTree
## Skipping the opening and the ending with real films in one folder.
const OPENING := 4000
const ENDING := 5000
class Player extends "res://pcvr/video.gd":
	func _record_history(_force: bool = false) -> void: pass
	func _read_captions(_path: String, _discover: bool) -> bool: return false

var checks := 0
var failed := false
var video: Node
var ends := 0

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

func at() -> int: return video.control.observed_position_ms

func settled() -> bool: return await until(func(): return video.control.in_flight==0 and not video.control.pending)

func film(path: String,start := 0) -> void:
	check(video.open_local(path,"Film",start) and await until(func(): return video.local_uri==path and video._frame_ready and not video._opening and not video._candidate,30),"Open")
	check(await settled(),"Settled")
	await create_timer(0.3).timeout

func run() -> void:
	var dir := OS.get_cmdline_user_args()[0].get_base_dir()
	# Two episodes of forty seconds beside a clip of a few.
	var folder := OS.get_user_data_dir().path_join("pcvr-skip-"+str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(folder)
	for pair in [["pcvr-keys.mp4","one"],["pcvr-keys.mp4","two"],["pcvr-range.mp4","trailer"]]:
		check(DirAccess.copy_absolute(dir.path_join(pair[0]),folder.path_join(pair[1]+".mp4"))==OK,"Copy "+pair[1])
	var files := ["one","two","trailer"].map(func(name): return "file://"+folder.path_join(name+".mp4").uri_encode())
	var one: String = files[0]; var two: String = files[1]; var trailer: String = files[2]
	video = Player.new()
	root.add_child(video)
	root.add_child(Camera3D.new())
	video.audio_volume = 0.01
	video.playback_completed.connect(func(): ends += 1)
	var skip: RefCounted = video.skip_range
	skip.memory = preload("res://scripts/skip_range_memory.gd").new(folder)
	skip.memory.remember(one,{"enabled":true,"intro_ms":OPENING,"outro_ms":ENDING})
	await film(one)
	var length: int = video.control.duration_ms
	check(skip.active() and at()>=OPENING-100 and at()<OPENING+2500,"Starts after the opening: "+str(at()))
	check(skip.end_ms()==length-ENDING,"Ends before the ending")
	# Playing into the ending is the end of the film.
	video.seek_absolute(length-ENDING-1500,"exact")
	check(await settled() and ends==0,"Before the ending")
	check(await until(func(): return ends>0,5) and ends==1 and video.playback_end_ready(),"The ending counts as the end")
	skip.hold()
	await create_timer(0.4).timeout
	var stopped := at()
	check(not video.requested_play and absi(stopped-(length-ENDING))<700,"Stops where the ending starts: "+str(stopped))
	video.toggle_play()
	check(await until(func(): return at()>stopped+1200,5) and ends==1,"Play goes on into the ending")
	video.seek_absolute(1000,"exact")
	await settled()
	await create_timer(0.8).timeout
	check(at()>=950 and at()<OPENING,"A jump into the opening shows it")
	# The next one in the folder, one kept half seen, and one too short to be an episode.
	await film(two)
	check(skip.active() and at()>=OPENING-100 and at()<OPENING+2500,"The next episode too: "+str(at()))
	video.loop_enabled = true
	video.seek_absolute(length-ENDING-900,"exact")
	await settled()
	check(await until(func(): return at()<OPENING+3000,5) and at()>=OPENING-100 and ends==1,"Repeating goes back to the end of the opening: "+str(at()))
	video.loop_enabled = false
	await film(one,20000)
	check(at()>=19900 and at()<22500,"A film kept half seen goes on there: "+str(at()))
	await film(trailer)
	check(not skip.active() and at()<2500,"A trailer plays whole: "+str(at()))
	video.close_video()
	await process_frame
	video.queue_free()
	await process_frame
	for name in DirAccess.get_files_at(folder): DirAccess.remove_absolute(folder.path_join(name))
	DirAccess.remove_absolute(folder)
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
