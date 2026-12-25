extends SceneTree
## For tools/pcvr/test_surround.py, which writes down what each of six or eight pretend loudspeakers gets.
const Ears := preload("res://pcvr/ears.gd")

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	var player := VideoStreamPlayer.new()
	root.add_child(player)
	var stream := ClassDB.instantiate("VideoStreamFFmpeg") as VideoStream
	stream.file = OS.get_cmdline_user_args()[0]
	player.stream = stream
	player.bus = Ears.bus()
	# As speech.gd does for the captions.
	AudioServer.add_bus()
	var index := AudioServer.bus_count-1
	AudioServer.set_bus_name(index,"Words")
	AudioServer.set_bus_send(index,player.bus)
	var recorder := Ears.recorder(3.0)
	AudioServer.add_bus_effect(index,recorder)
	player.bus = "Words"
	player.play()
	preload("res://pcvr/video.gd").bind_output(player.get_video_texture())
	for i in 90: await process_frame
	recorder.clear_buffer()
	for i in 60: await process_frame
	var heard: int = recorder.get_frames_available()
	var frames: PackedVector2Array = recorder.get_buffer(heard)
	var most := Vector2.ZERO
	for frame in frames: most = most.max(frame.abs())
	print("PCVR_SURROUND speakers=%d seconds=%.3f peak=%s" % [AudioServer.get_speaker_mode(),heard/AudioServer.get_mix_rate(),most])
	quit()
