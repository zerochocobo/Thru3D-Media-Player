extends "res://pcvr_tests/test_player.gd"
## Films on the loudspeakers of this PC. Every channel of a clip carries its own tone; what each pair of loudspeakers
## would get is asked of the same effect that gives it to them, so a PC with two loudspeakers can tell as well.
const Surround := preload("res://pcvr/surround.gd")
const Field := preload("res://scripts/sound_field.gd")
const Ears := preload("res://pcvr/ears.gd")
const Sides := preload("res://pcvr_tests/test_sound_sides.gd")
const ALL := [500,700,900,1300,1500,1700,1900]
var video: Node3D
var app: Node
var tap: AudioEffectCapture
var rate := 0.0

func until(condition: Callable, seconds: float) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while not condition.call():
		if Time.get_ticks_msec()>end: return false
		await process_frame
	return true

func raw() -> PackedVector2Array:
	await create_timer(1.8).timeout # The decoder works ahead.
	tap.clear_buffer()
	await until(func(): return tap.get_frames_available()>=int(rate*0.6),6)
	return tap.get_buffer(mini(tap.get_frames_available(),int(rate*0.6)))

## Which tones each of the eight loudspeakers plays, in Windows' order.
func speakers(frames: PackedVector2Array) -> Array:
	var effect: AudioEffect = ClassDB.instantiate("PcvrEars")
	var found := []
	for pair in 4:
		var heard: PackedVector2Array = effect.what_reaches(pair,frames)
		for side in 2: found.append(ALL.filter(func(tone): return Sides._loud(heard,side,tone,rate)>0.01))
	return found

func film(name: String) -> void:
	var path := samples.path_join("pcvr-sides-%s.%s"%[name,"mp4" if name=="declared" else "mkv"])
	check(FileAccess.file_exists(path),"Clip "+name)
	check(video.open_local(video.sources.video_uri(path),path.get_file(),0,true),"Open "+name)
	check(await until(func(): return video._frame_ready and video.local_uri.ends_with(path.get_file()) and video.media.state=="playing",15),"Playing "+name)
	video.loop_enabled = true

func order(text: String) -> void: video._desktop_texture.set_meta(Surround.META,text)

func row() -> Dictionary:
	var found: Array = app.recent_menu._track_language_rows(app._library_settings()).filter(func(each): return each.get("key")==Surround.SPEAKERS)
	return found[0] if found.size()==1 else {}

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://pcvr-speakers-tests.cfg"
	DirAccess.remove_absolute(app.settings_path)
	root.add_child(app)
	current_scene = app
	video = app.video
	video.film_sound.scene = ""
	video.film_sound.memory.purge_scope(false)
	check(app._library_settings().get(Surround.SPEAKERS)==false and row().get("value")==false,"Off from the start")
	check(row().hint==(Surround.SPEAKERS_INFO if Surround.around() else Surround.SPEAKERS_MISSING),"It says what is missing")
	check(Surround.order(Field.SURROUND)==Field.SURROUND and Surround.order("")=="","Nothing changes while it is off")
	await film("71")
	var bus := AudioServer.get_bus_index(Ears.BUS)
	tap = AudioEffectCapture.new()
	tap.buffer_length = 3.0
	AudioServer.add_bus_effect(bus,tap,0) # before the effect: what the engine carries
	rate = AudioServer.get_mix_rate()
	check(await until(func(): return int(video._desktop_texture.get_meta("pcvr_surround_state",0))==3,5),"Around the listener as before")
	var before := await raw()
	# 500 front left, 700 front right, 900 middle, 1300 and 1500 behind, 1700 and 1900 beside the listener.
	app._on_setting_changed(Surround.SPEAKERS,true)
	check(bool(app._library_settings()[Surround.SPEAKERS]) and bool(ConfigFile_of(app.settings_path)),"Remembered")
	if not Surround.around():
		check(Surround.order(Field.SURROUND)==Field.SURROUND,"With two loudspeakers it plays as before")
		check(speakers(await raw()).slice(2).all(func(each): return each.is_empty()),"and only the front pair sounds")
	for wide in [8,6]:
		order("speakers:%d"%wide)
		var got := speakers(await raw())
		print("PCVR_SPEAKERS ",wide," ",got)
		check(got==([[500],[700],[900],[],[1300],[1500],[1700],[1900]] if wide==8 else [[500],[700],[900],[],[1300,1700],[1500,1900],[],[]]),"7.1 on %d loudspeakers"%wide)
	# The captions listen to the ordinary mix while the channels pass.
	var held: AudioEffect = Ears.recorder(2.0)
	AudioServer.add_bus_effect(bus,held,0)
	await create_timer(1.5).timeout
	var mixed: PackedVector2Array = held.get_buffer(held.get_frames_available())
	var ears := [0,1].map(func(side): return ALL.filter(func(tone): return Sides._loud(mixed,side,tone,rate)>0.01))
	check(ears==[[500,900,1300,1700],[700,900,1500,1900]],"What captions hear: %s"%[ears])
	AudioServer.remove_bus_effect(bus,0)
	# The volume (set on the frames here: on this PC it may be that of Windows), a pause and a jump stay the player's.
	var now := await raw()
	var loud := Sides._loud(ClassDB.instantiate("PcvrEars").what_reaches(0,now),0,500,rate)
	for i in now.size(): now[i] *= 0.5
	var half := Sides._loud(ClassDB.instantiate("PcvrEars").what_reaches(0,now),0,500,rate)
	check(absf(half/loud-0.5)<0.01,"Half the volume: %.3f"%(half/loud))
	video.toggle_play()
	check(speakers(await raw()).all(func(each): return each.is_empty()),"Silent while paused")
	video.toggle_play()
	video.seek_absolute(3000)
	check(speakers(await raw())[4]==[1300,1700],"After a jump")
	for other in [["51",[[500],[700],[900],[],[1300],[1500],[],[]]],["stereo",[[500],[700],[],[],[],[],[],[]]]]:
		await film(other[0])
		order("speakers:8")
		var heard := speakers(await raw())
		print("PCVR_SPEAKERS ",other[0]," ",heard)
		check(heard==other[1] or (other[0]=="51" and heard==[[500],[700],[900],[],[],[],[1300],[1500]]),"%s on eight loudspeakers"%other[0])
	# Off again: bit for bit what it was, apart from where in the clip it was taken.
	await film("71")
	app._on_setting_changed(Surround.SPEAKERS,false)
	order(Field.SURROUND)
	var after := await raw()
	check(ALL.all(func(tone): return absf(Sides._loud(before,0,tone,rate)-Sides._loud(after,0,tone,rate))<0.003),"Off is as before")
	DirAccess.remove_absolute(app.settings_path)
	video.close_video()
	for i in 5: await process_frame
	print("PCVR_SPEAKERS checks=%d failed=%s"%[checks,failed])
	quit(1 if failed else 0)

static func ConfigFile_of(path: String) -> bool:
	var file := ConfigFile.new()
	return file.load(path)==OK and bool(file.get_value("pcvr",Surround.SPEAKERS,false))
