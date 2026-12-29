extends SceneTree
## Every channel of a clip carries its own tone. What reaches the left and the right ear is measured
## behind the player, so a channel that lands on the wrong side shows, whatever order it came in.
const LEFT := [500,1300,1700]
const RIGHT := [700,1500,1900]
const MIDDLE := 900
const TONES := {"stereo":[500,700],"51":[500,700,900,1300,1500],"71":[500,700,900,1300,1500,1700,1900],
	"ac3":[500,700,900,1300,1500],"40":[500,700,900,1300],"change":[500,700,900,1300,1500],"less":[500],"around":[500,700],"declared":[500,700],"441":[500,700,900,1300,1500]}
var failed := false
var checks := 0

func _initialize() -> void: _run.call_deferred()

func _check(value: bool, reason: String) -> void:
	checks += 1
	if value: return
	failed = true
	push_error(reason)

## How loud one tone is in one ear. The middle one of many short stretches, each of whole waves, so a
## gap where a busy PC came late with the sound spoils one stretch and not the answer.
static func _loud(frames: PackedVector2Array,ear: int,tone: float,rate: float) -> float:
	var length := int(rate/20.0)
	var found: Array[float] = []
	for start in range(0,frames.size()-length+1,length):
		var sum := Vector2.ZERO
		for i in length:
			var turn := TAU*tone*i/rate
			sum += Vector2(cos(turn),sin(turn))*frames[start+i][ear]
		found.append(2.0*sum.length()/length)
	found.sort()
	return found[found.size()/2]

func _run() -> void:
	var folder := OS.get_cmdline_user_args()[0].get_base_dir()
	var tap := AudioEffectCapture.new()
	tap.buffer_length = 2.0
	AudioServer.add_bus()
	AudioServer.set_bus_name(1,"Sides")
	AudioServer.add_bus_effect(1,tap)
	var rate := AudioServer.get_mix_rate()
	for name: String in TONES:
		var player := VideoStreamPlayer.new()
		player.bus = "Sides"
		root.add_child(player)
		var stream := ClassDB.instantiate("VideoStreamFFmpeg") as VideoStream
		stream.file = folder.path_join("pcvr-sides-%s.%s" % [name,"mp4" if name=="declared" else "mkv"])
		_check(FileAccess.file_exists(stream.file),"Missing clip "+name)
		player.stream = stream
		player.play()
		preload("res://pcvr/video.gd").bind_output(player.get_video_texture())
		var end := Time.get_ticks_msec()+7000
		while player.stream_position<(3.0 if name in ["change","less"] else 1.0) and Time.get_ticks_msec()<end: await process_frame
		tap.clear_buffer()
		while tap.get_frames_available()<int(rate) and Time.get_ticks_msec()<end: await process_frame
		var heard := tap.get_buffer(mini(tap.get_frames_available(),int(rate)))
		_check(heard.size()>=int(rate*0.9),"No sound from "+name)
		var ears := [{},{}]
		for tone: int in TONES[name]:
			for ear in 2: ears[ear][tone] = snappedf(_loud(heard,ear,tone,rate),0.001)
		print("PCVR_SIDES %s left=%s right=%s" % [name,ears[0],ears[1]])
		for tone: int in TONES[name]:
			var left: float = ears[0][tone]
			var right: float = ears[1][tone]
			if tone==MIDDLE or name=="less" or (name=="40" and tone==1300):
				_check(left>0.02 and absf(left-right)<0.01,"%s: %d belongs to both ears" % [name,tone])
			elif tone in LEFT: _check(left>0.02 and right<left*0.1,"%s: %d belongs to the left ear" % [name,tone])
			elif tone in RIGHT: _check(right>0.02 and left<right*0.1,"%s: %d belongs to the right ear" % [name,tone])
		player.stop()
		player.queue_free()
		await process_frame
	print("PCVR_TEST checks=%d failed=%s" % [checks,failed])
	quit(1 if failed else 0)
