extends SceneTree
## A menu that shows one picture and waits: it appears without more data, stands, and goes on when more comes.
var failed := false
var checks := 0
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

func colour(texture: Texture2D) -> Color:
	var image := texture.get_image() if texture else null
	return image.get_pixel(image.get_width()/2,image.get_height()/2) if image and not image.is_empty() else Color()

func run() -> void:
	var folder: String = OS.get_cmdline_user_args()[0].get_base_dir().path_join("feed")
	check(ClassDB.class_exists("PcvrFeed"),"Feed is there")
	if failed: return quit(1)
	for gpu in [false,true]:
		var feed: RefCounted = ClassDB.instantiate("PcvrFeed")
		var stream: VideoStream = ClassDB.instantiate("VideoStreamFFmpeg")
		if gpu and not stream.supports_gpu(): continue
		var opened := [false,false]
		var began := Time.get_ticks_msec()
		var worker := Thread.new()
		worker.start(func():
			opened[1] = stream.prepare_source("",feed.address(),"",-1,gpu,"")
			opened[0] = true)
		await until(0.4,func(): return false)
		check(not opened[0],"Opening waits for the first bytes")
		feed.push(FileAccess.get_file_as_bytes(folder.path_join("red.vob")),0)
		feed.pause()
		check(await until(5,func(): return opened[0]) and opened[1],"One picture opens")
		worker.wait_to_finish()
		var player := VideoStreamPlayer.new()
		root.add_child(player)
		player.stream = stream
		var ended := [0]
		player.finished.connect(func(): ended[0] += 1)
		player.play()
		check(await until(5,func(): return colour(player.get_video_texture()).r>0.7),"The still appears by itself")
		print("PCVR_FEED gpu=",gpu," first_ms=",Time.get_ticks_msec()-began)
		var at := player.stream_position
		await until(2.5,func(): return false)
		check(player.is_playing() and ended[0]==0 and colour(player.get_video_texture()).r>0.7,"It stands")
		print("PCVR_FEED stood ",at," -> ",player.stream_position)
		began = Time.get_ticks_msec()
		feed.push(FileAccess.get_file_as_bytes(folder.path_join("blue.vob")),0)
		feed.pause()
		check(await until(4,func(): return colour(player.get_video_texture()).b>0.7),"The next picture follows")
		print("PCVR_FEED next_ms=",Time.get_ticks_msec()-began," at=",player.stream_position)
		began = Time.get_ticks_msec()
		if gpu:
			feed.finish()
			check(await until(5,func(): return ended[0]==1),"The end is an end")
		player.stop()
		player.stream = null
		stream = null
		player.queue_free()
		feed.close()
		await process_frame
		check(Time.get_ticks_msec()-began<5000,"Closed at once")
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
