extends SceneTree
## godot_console --headless --xr-mode off --path app/godot --script <absolute path to this file>
## Requires imported Ogg files. Uses a private capture bus and the Dummy audio driver.
const Audio := preload("res://environments/magic_cottage/ambience/room_audio.gd")
const CLOSE := Vector3(-.56, .75, 1.53)
const FAR := Vector3(-29, 7, -46)
var room := Audio.new()
var capture := AudioEffectCapture.new()
var failures := 0
var files := {}


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	if ok: return
	failures += 1
	push_error(room._id + " " + message)


func playing() -> int:
	var n := 0
	for source in room._voices:
		if source.playing: n += 1
	return n


func _run() -> void:
	var listener := Camera3D.new()
	listener.position = Audio.SEAT
	root.add_child(listener)
	listener.current = true
	root.add_child(room)
	await process_frame
	for id: String in Audio.ROOMS:
		room.setup(id)
		var voices := room._voices
		check(voices.size() <= 8 and room.get_child_count() == voices.size(), "voice budget")
		for key: String in room._clips:
			var stream: AudioStreamOggVorbis = room._clips[key]
			files[key] = true
			check(stream.get_length() > .5, "empty " + key)
			check(stream.loop == (key in ["record","rain"] or key == Audio.ROOMS[id][0][0] or key == Audio.ROOMS[id][1][0]), "loop " + key)
		room.tick(1., false, .1, 0., FAR, 0.)
		check(playing() == 0, "muted on entry")
		room.volume = .6
		room.tick(1., true, .1, 0., FAR, 0.)
		await physics_frame
		await physics_frame
		check(playing() == 2 and voices[0].playing and voices[1].playing, "continuous layers")
		var initial := voices[0].volume_db
		room.volume = .3
		room.tick(1., true, .1, 0., FAR, 0.)
		check(absf(voices[0].volume_db - initial + 6.0206) < .01, "volume")
		room.tick(.05, true, 1., .7, FAR, 0.)
		check(absf(voices[0].volume_db - initial + 6.0206) > .1, "weather")
		room._detail_in = .01
		room.tick(.05, true, 1., 0., FAR, 0.)
		await physics_frame
		check(voices[Audio.DETAIL].playing, "occasional details")
		if room._rain: check(voices[Audio.HAND_3].playing, "rain at the window")
		if Audio.IMPACT.has(id): check(voices[Audio.DETAIL].stream==room._clips[Audio.IMPACT[id]],"local rain")
		room.event()
		room.tick(.01, true, .1, 0., FAR, .5)
		await physics_frame
		check(voices[Audio.PASS].playing and voices[Audio.PASS].position == FAR, "event onset")
		if room._rain: check(not voices[Audio.HAND_3].playing, "no rain in clear skies")
		room.tick(.01, true, .1, 0., -FAR, 1.)
		check(voices[Audio.PASS].position == -FAR, "moving emitter")
		for key: String in Audio.ROOMS[id][3]:
			var slot := Audio.DISC if key == "record" else room._hand
			room.action(key, CLOSE)
			room.tick(.1, true, 0., 0., FAR, .3)
			await physics_frame
			check(voices[slot].playing and voices[slot].stream == room._clips[key], "action " + key)
			if key == "ink":
				room.action("ink", CLOSE)
				await physics_frame
				check(voices[slot].pitch_scale == 1. and voices[slot].stream.get_length() >= 1.94,
					"brush spans the four timed contacts")
				check(voices[slot].playing and not voices[Audio.HAND_2].playing, "one brush on a repeated tap")
			if key != "log": check(voices[slot].position == CLOSE, "position " + key)
			if key == "log":
				room.tick(.8, true, 0., 0., FAR, .3)
				check(voices[slot].position.is_equal_approx(Audio.HEARTH), "throw")
			if key in Audio.TAKES:
				var previous := voices[slot].stream
				for repeat in 4:
					var next := room._hand
					room.action(key,CLOSE)
					check(voices[next].stream!=previous,"alternate "+key)
					previous = voices[next].stream
			if key == "harp" or key == "crystal":
				var pitches := {}
				var count := 7 if key == "harp" else 3
				for i in count:
					var x := .031*(i-3) if key == "harp" else .138*(i-1)
					slot = room._hand
					room.action(key, Audio.TRAY * Vector3(x, .12, 0))
					pitches[voices[slot].pitch_scale] = true
				check(pitches.size() == count, "distinct pitches")
		room.tick(.2, false, .1, .2, FAR, 1.)
		room.event()
		room.action(Audio.ROOMS[id][3][0], CLOSE)
		room.tick(.2, false, .1, .2, FAR, 1.)
		await physics_frame
		check(playing() == 0, "movie / audio focus")
		room.tick(.5, true, .1, .2, FAR, .3)
		await physics_frame
		check(playing() == (3 if id == "city_loft" else 2), "resume without stale events")
		room.volume = 0.
		room.tick(.2, true, .1, .2, FAR, 1.)
		check(playing() == 0, "zero volume")
		room.quiet()
	room.setup("")
	check(room.get_child_count() == 0, "base attic unchanged")
	check(files.size() == 66, "all 66 clips")
	await _verify_record()
	room.quiet()
	check(playing() == 0, "quiet")
	room.free()
	listener.free()
	# Let the mixer release the final two loop playbacks before quitting.
	await create_timer(.2).timeout
	print("ROOM_AUDIO rooms=%d clips=%d failures=%d" % [Audio.ROOMS.size(), files.size(), failures])
	quit(1 if failures else 0)


# Capture the engine's actual 3D mix as in tools/beach/preview_fireworks.gd.
func _energy() -> Vector2:
	capture.clear_buffer()
	await create_timer(.27).timeout
	var pcm := capture.get_buffer(capture.get_frames_available())
	check(pcm.size() > AudioServer.get_mix_rate() * .16, "mixer not running")
	var energy := Vector2.ZERO
	for frame in pcm:
		energy += frame * frame
	energy /= maxf(1., pcm.size())
	return Vector2(sqrt(energy.x), sqrt(energy.y))


func _verify_record() -> void:
	room.setup("city_loft")
	room.volume = .6
	var disc := room._voices[Audio.DISC]
	var bus := AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(bus, "RoomTest")
	capture.buffer_length = 2.
	AudioServer.add_bus_effect(bus, capture)
	disc.bus = "RoomTest"
	room.action("record", CLOSE)
	room.tick(.6, true, .1, 0., FAR, 0.)
	await physics_frame
	await physics_frame
	disc.seek(disc.stream.get_length() - .15)
	await create_timer(.35).timeout
	var progress := disc.get_playback_position()
	check(disc.playing and progress > 0. and progress < 2., "actual Ogg end-to-start loop")
	var left := await _energy()
	disc.position.x = -disc.position.x
	await create_timer(.08).timeout
	var right := await _energy()
	check(left.x > left.y and right.y > right.x and minf(left.x, right.y) > .001, "listener-relative panning")
	room.action("stop_record", CLOSE)
	room.tick(.25, true, .1, 0., FAR, 0.)
	await create_timer(.1).timeout
	var muted := await _energy()
	check(not disc.playing and muted.length() < .0001, "turntable stop")
	print("ROOM_AUDIO loop=%.3fs RMS left=%s right=%s stop=%s" % [progress, left, right, muted])
	AudioServer.remove_bus(bus)
