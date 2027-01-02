extends SceneTree
## A film whose sound lies behind all of its picture, read from servers of different tempers
## (tools/pcvr/test_apart.py serves them and counts what they are asked).
var failed := false
var checks := 0
var base := ""
var pending := 0

func _initialize() -> void: _run.call_deferred()

func check(value: bool,reason: String) -> void:
	checks += 1
	if not value:
		failed = true
		push_error("PCVR_APART " + reason)

func at(player: VideoStreamPlayer,key: String,other: Variant = 0) -> Variant:
	return player.get_video_texture().get_meta("pcvr_" + key,other)

func until(condition: Callable,seconds: float) -> bool:
	var end := Time.get_ticks_msec() + int(seconds * 1000)
	while not condition.call():
		if Time.get_ticks_msec() > end: return false
		await process_frame
	return true

func _run() -> void:
	base = OS.get_cmdline_user_args()[0]
	for source in ["normal","apart","refuses","closes"]: play(source)
	await until(func(): return pending == 0,55)
	check(pending == 0,"Everything finished")
	print("PCVR_APART checks=",checks," failed=",failed)
	if not failed: print("PCVR_APART_OK")
	quit(1 if failed else 0)

func play(source: String) -> void:
	pending += 1
	var stream: VideoStream = ClassDB.instantiate("VideoStreamFFmpeg")
	check(stream.prepare_source("",base + source,"",-1,false,""),"Opened " + source)
	var player := VideoStreamPlayer.new()
	root.add_child(player)
	player.stream = stream
	player.play()
	player.get_video_texture().set_meta("pcvr_gl",0)
	await until(func(): return player.stream_position > .5,10)
	await watch(player,source + " at first",2) # finding out what the film is like
	var heard := await watch(player,source,8)
	player.stream_position = 60.0
	check(await until(func(): return player.stream_position > 60.5 and int(at(player,"pts_ms")) > 60400,15),source + " went on after a jump")
	heard += await watch(player,source + " after the jump",8)
	# The one that allows a single request is found out while the film already plays.
	check(heard <= (1 if source == "refuses" else 0),source + " did not stop to wait")
	check(int(at(player,"read_error")) == 0,source + " had nothing to report")
	player.queue_free()
	pending -= 1

## How often it stopped to wait.
func watch(player: VideoStreamPlayer,title: String,seconds: float) -> int:
	var holds := 0
	var held := false
	var waited := 0
	var worst := 0.0
	var begun := Time.get_ticks_msec()
	var last := begun
	var from := player.stream_position
	while Time.get_ticks_msec() - begun < seconds * 1000:
		await process_frame
		var now := Time.get_ticks_msec()
		if bool(at(player,"holding",false)) != held:
			held = not held
			if held: holds += 1
		if held: waited += now - last
		last = now
		worst = maxf(worst,absf(player.stream_position * 1000.0 - float(at(player,"pts_ms"))))
	print("PCVR_APART ",title," played=",snappedf(player.stream_position - from,.01)," of ",seconds," holds=",holds," waited_ms=",waited," worst_ms=",int(worst))
	check(worst < 400,title + ": the clock stayed with the picture")
	return holds
