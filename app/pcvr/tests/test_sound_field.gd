extends "res://pcvr_tests/test_player.gd"
## Surround sound around the listener and from the scene's loudspeakers: what reaches either ear, how it changes while
## a film plays, what the menus offer and what is remembered. Every channel of a clip carries its own tone.
const Surround := preload("res://pcvr/surround.gd")
const Field := preload("res://scripts/sound_field.gd")
const Sides := preload("res://pcvr_tests/test_sound_sides.gd")
const GRAND := "grand_cinema"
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

## Every tone in both ears. The decoder works ahead, so what was asked for is heard up to a second and a half later.
func ears(tones: Array) -> Array:
	await create_timer(1.8).timeout
	tap.clear_buffer()
	await until(func(): return tap.get_frames_available()>=int(rate*0.7),6)
	var heard := tap.get_buffer(mini(tap.get_frames_available(),int(rate*0.7)))
	var found := [{},{}]
	for tone in tones:
		for ear in 2: found[ear][tone] = snappedf(Sides._loud(heard,ear,tone,rate),0.0001)
	return found

func state() -> int: return int(video._desktop_texture.get_meta("pcvr_surround_state",0))

func film(name: String) -> void:
	var path := samples.path_join("pcvr-sides-%s.%s"%[name,"mp4" if name=="declared" else "mkv"])
	check(FileAccess.file_exists(path),"Clip "+name)
	check(video.open_local(video.sources.video_uri(path),path.get_file(),0,true),"Open "+name)
	check(await until(func(): return video._frame_ready and video.local_uri.ends_with(path.get_file()) and video.media.state=="playing",15),"Playing "+name)
	video.loop_enabled = true

func rows(settings: Dictionary) -> Array:
	return app.recent_menu._track_language_rows(settings).filter(func(row): return str(row.get("key",(row.get("setting",[""]) as Array)[0] if row.get("setting") is Array else ""))==Field.KEY)

func run() -> void:
	app = Harness.new()
	app.settings_path = "user://pcvr-sound-field-tests.cfg"
	root.add_child(app)
	current_scene = app
	video = app.video
	check(video.film_sound.supported(null),"Offered on this PC")
	check(app._library_settings().get(Field.KEY)==Field.SURROUND,"On from the start, as on the headset")
	video.film_sound.scene = ""
	video.film_sound.memory.purge_scope(false) # What an earlier run chose for these clips.
	await film("51")
	tap = AudioEffectCapture.new()
	tap.buffer_length = 3.0
	AudioServer.add_bus_effect(AudioServer.get_bus_index(preload("res://pcvr/ears.gd").BUS),tap)
	rate = AudioServer.get_mix_rate()
	# 500 front left, 700 front right, 900 middle, 1300 rear left, 1500 rear right.
	const TONES := [500,700,900,1300,1500]
	check(await until(func(): return state()==3,5),"Six channels around the listener: %d"%state())
	var ring := await ears(TONES)
	print("PCVR_FIELD ring ",ring)
	check(absf(ring[0][900]-ring[1][900])<0.15*ring[0][900] and ring[0][900]>0.02,"Voices ahead")
	check(ring[0][1300]>ring[1][1300]*1.3 and ring[1][1300]>ring[0][1300]*0.02,"Rear left is louder on the left, and not only there")
	check(ring[1][1500]>ring[0][1500]*1.3 and ring[0][1500]>ring[1][1500]*0.02,"Rear right is louder on the right, and not only there")
	check(video.media.playback.details.get("audio_track_id",0)>0 and video.film_sound.available and video.film_sound.active and video.film_sound.error=="","The menu knows")
	# The low bass: straight to both ears, 6 dB above a voice.
	var deep := await ears([60,900])
	print("PCVR_FIELD bass ",deep)
	check(absf(deep[0][60]-deep[1][60])<0.1*deep[0][60] and absf(linear_to_db(deep[0][60]/deep[0][900])-6.0)<4.0,"The low bass channel is heard: %.1f dB"%linear_to_db(deep[0][60]/deep[0][900]))
	# Someone looks 60 degrees to the left: the voices stay at the screen, which is now to the right.
	check(app._library_settings().get("sound_stays")==true and app._library_settings().get("sound_ears")=="standard","Both switches are offered")
	app.xr_camera.rotation.y += PI/3
	var turned := await ears(TONES)
	print("PCVR_FIELD turned ",turned)
	check(turned[1][900]>turned[0][900]*1.4,"Voices keep coming from the screen")
	app._on_setting_changed("sound_stays",false)
	turned = await ears(TONES)
	check(absf(turned[0][900]-turned[1][900])<0.15*turned[0][900],"Or turn along, when that is chosen")
	app._on_setting_changed("sound_stays",true)
	app.xr_camera.rotation.y -= PI/3
	# Someone else's ears, at once.
	app._on_setting_changed("sound_ears","h12")
	var other := await ears(TONES)
	print("PCVR_FIELD ears ",other)
	check(TONES.any(func(tone): return absf(linear_to_db(other[0][tone]/ring[0][tone]))>0.5) and absf(linear_to_db(other[0][900]/ring[0][900]))<6.0,"Another person's ears sound different")
	app._on_setting_changed("sound_ears","standard")
	app._on_player_setting(Field.KEY,Field.STEREO)
	check(await until(func(): return state()==1,5),"Plain stereo when asked")
	var plain := await ears(TONES)
	print("PCVR_FIELD plain ",plain)
	check(plain[1][500]<plain[0][500]*0.05 and plain[0][700]<plain[1][700]*0.05,"The ordinary mix as before")
	check(absf(linear_to_db(ring[0][900]/plain[0][900]))<4.0,"About as loud: %.1f dB"%linear_to_db(ring[0][900]/plain[0][900]))
	check(video.film_sound.memory.choice(video.local_uri,Field.SURROUND)==Field.STEREO,"Remembered for this film")
	app._on_player_setting(Field.KEY,Field.SCENE)
	video.film_sound.scene = GRAND
	check(await until(func(): return state()==3,5),"The cinema's loudspeakers")
	var hall := await ears(TONES)
	print("PCVR_FIELD hall ",hall)
	check(hall[0][1300]>hall[1][1300] and hall[1][1500]>hall[0][1500] and hall[0][500]>hall[1][500] and hall[1][700]>hall[0][700],"From their own sides")
	# A jump starts anew and goes on in the same way.
	video.seek_absolute(1000,video.SeekPolicy.EXACT)
	check(await until(func(): return not video.control.in_flight and state()==3,8),"After a jump")
	var again := await ears(TONES)
	check(absf(linear_to_db(again[0][900]/hall[0][900]))<2.0,"As loud after a jump")

	await film("stereo")
	check(video.film_sound.choice==Field.SURROUND and await until(func(): return state()==0,5),"A stereo film keeps its ordinary mix: %d"%state())
	var pair := await ears([500,700])
	check(pair[1][500]<pair[0][500]*0.05 and pair[0][700]<pair[1][700]*0.05,"Untouched")
	app.video_menu._state = app._menu_state()
	check(app.video_menu._surround_offered() and app.video_menu._state.surround_available==false,"The row says there is nothing around")
	app._on_player_setting(Field.KEY,Field.SCENE)
	check(await until(func(): return state()==2,5),"A scene places stereo too: %d"%state())
	var placed := await ears([500,700])
	print("PCVR_FIELD stereo in the hall ",placed)
	check(placed[0][500]>placed[1][500]*1.1 and placed[1][500]>placed[0][500]*0.05,"The left loudspeaker reaches both ears")

	# Sound around the camera, by its codec and by the file's header alone.
	for name in ["around","declared"]:
		await film(name)
		check(video.film_sound.choice==Field.SURROUND and await until(func(): return state()==3,5),"%s: around the listener: %d"%[name,state()])
		var field := await ears([500,700])
		print("PCVR_FIELD ",name," ",field)
		check(field[0][500]>field[1][500]*1.3 and field[1][700]>field[0][700]*1.3 and field[1][500]>field[0][500]*0.05,"%s: from its own side, and not only there"%name)
	await film("441")
	check(await until(func(): return state()==3,5),"Another rate around the listener")
	var brought := await ears(TONES)
	check(TONES.all(func(tone): return absf(linear_to_db(brought[0][tone]/ring[0][tone]))<1.5),"As at the usual rate: %s"%[brought])

	# Back to the first film: its own choice is there before the first sound.
	await film("51")
	check(video.film_sound.choice==Field.SCENE and state()==3,"Kept with the film: %s %d"%[video.film_sound.choice,state()])
	app._on_setting_changed(Field.KEY,Field.STEREO)
	check(app._library_settings().get(Field.KEY)==Field.STEREO and video.film_sound.choice==Field.SCENE,"The setting for all films leaves it alone")
	app._on_setting_changed(Field.KEY,Field.SURROUND)
	check(rows(app._library_settings()).size()==1,"One row in the settings")

	# Songs reach their bus as two channels.
	var songs: Node = app.background_audio
	check(songs.sound_field_supported(),"Offered for songs")
	var bus := AudioServer.get_bus_index(Surround.SONGS)
	check(bus>0,"The songs' bus")
	songs.set_sound_field(Field.SCENE)
	songs.set_scene(GRAND)
	var room: AudioEffect
	for i in AudioServer.get_bus_effect_count(bus):
		if AudioServer.get_bus_effect(bus,i).is_class("PcvrRoom"): room = AudioServer.get_bus_effect(bus,i)
	check(room!=null and AudioServer.get_bus_effect(bus,0)==room,"Placed before the limiter")
	var tone := AudioStreamWAV.new()
	var bytes := PackedByteArray()
	for i in 48000:
		var value := int(9000*sin(TAU*500*i/48000.0))
		bytes.append(value&255); bytes.append((value>>8)&255); bytes.append(0); bytes.append(0)
	tone.data = bytes; tone.format = AudioStreamWAV.FORMAT_16_BITS; tone.stereo = true; tone.mix_rate = 48000
	tone.loop_mode = AudioStreamWAV.LOOP_FORWARD; tone.loop_end = 48000
	var player := AudioStreamPlayer.new()
	player.stream = tone
	player.bus = Surround.SONGS
	root.add_child(player)
	var film_tap := tap
	tap = AudioEffectCapture.new()
	tap.buffer_length = 3.0
	AudioServer.add_bus_effect(bus,tap)
	player.play()
	for i in 40: await process_frame
	var song := await ears([500])
	print("PCVR_FIELD song ",song)
	check(song[0][500]>0.05 and song[1][500]>song[0][500]*0.05,"A song in the hall reaches both ears")
	Surround.turn(true,Quaternion(Vector3.UP,-PI/3))
	var aside := await ears([500])
	check(absf(linear_to_db(aside[0][500]/song[0][500]))>1.0 or absf(linear_to_db(aside[1][500]/song[1][500]))>1.0,"It stays in the hall too: %s"%[aside])
	Surround.turn(true,Quaternion.IDENTITY)
	Surround.ears(0)
	for whose in [0,3]:
		Surround.prepare_ears(whose)
		var trial := [PackedByteArray()]
		check(await until(func(): trial[0] = Surround.take_ears(whose); return not trial[0].is_empty(),4) and trial[0].size()==24*8192*4,"Knocks to try ears on: %d"%trial[0].size())
		check(Surround.take_ears(whose).is_empty(),"Only once")
	songs.set_sound_field(Field.SURROUND)
	for i in 40: await process_frame
	song = await ears([500])
	check(song[0][500]>0.05 and song[1][500]<song[0][500]*0.01,"And is itself again")
	# Only what is placed around the listener is heard with someone's ears.
	songs.player.stream = tone
	songs.player.play()
	songs.paused = false
	check(not songs.placed(),"A plain song leaves room for the sound to try ears on")
	songs.set_sound_field(Field.SCENE)
	check(songs.placed(),"One in a scene does not")
	songs.paused = true
	songs.player.stop()
	songs.set_sound_field(Field.SURROUND)
	player.stop()
	tap = film_tap
	video.close_video()
	for i in 5: await process_frame
	print("PCVR_SOUND_FIELD checks=",checks," failed=",failed)
	if not failed: print("PCVR_SOUND_FIELD_OK")
	quit(1 if failed else 0)
