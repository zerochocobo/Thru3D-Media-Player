extends SceneTree
## A voice of the user's own, through the shared panels and the real models: sample, audition, clone, save,
## read with it, rename, restart, delete. Then what may go wrong: bad files, missing models, giving up, leaving.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Helper := preload("res://pcvr/voice_helper.gd")
const ENCODER := "moss_audio_tokenizer_encode.onnx"
var failed := false
var checks := 0
var app: Node
var folder := ""
var speech := ""
var seen := {}

func _initialize() -> void: run.call_deferred()

func check(ok: bool, what: String) -> bool:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+what+" "+JSON.stringify(brief()))
	return ok

func wait_for(predicate: Callable,seconds := 60) -> bool:
	var expiry := Time.get_ticks_msec()+seconds*1000
	while not predicate.call() and Time.get_ticks_msec()<expiry:
		seen[desk().get("state","")] = true
		await process_frame
	return predicate.call()

func panel() -> RefCounted: return app.recent_menu.voice_manager
func desk() -> Dictionary: return app.video.voice_lab.library.state if app and app.video else {}
func brief() -> Dictionary:
	var state := desk()
	return {"state":state.get("state"),"operation":state.get("operation"),"code":state.get("error_code"),"detail":state.get("error_detail"),"rows":state.get("candidates",[]).size()}
func settled() -> bool: return desk().state in ["ready","error","saved"]
func ask(value: Dictionary) -> void:
	seen.clear()
	app.video.narration.global_voice_command(value) # Where the panel's own requests end up.

## What the panel shows now, without waiting for its next look at the state.
func look() -> void:
	app.video.narration._global_voice_poll_at = 0
	app.video.narration.voice_manager_snapshot()
	app.recent_menu.refresh()

func start() -> void:
	app = Harness.new()
	app.settings_path = folder.path_join("settings.cfg")
	root.add_child(app)
	current_scene = app
	for i in 5: await process_frame

func leave() -> void:
	app.queue_free()
	await process_frame
	await process_frame
	app = null

func alive(name: String) -> int:
	var said := []
	OS.execute("tasklist.exe",["/FI","IMAGENAME eq "+name,"/NH","/FO","CSV"],said)
	return said[0].count(name)

func choose(path: String) -> bool:
	app._on_player_setting("narration_add_voice",true)
	await process_frame
	check(app.recent_menu.voice_picker_mode,"File picker for a sample")
	app.recent_menu.finish_voice_picker(app.video.sources.video_uri(path),path.get_file())
	await wait_for(settled)
	if OS.get_cmdline_user_args().size()>3: panel().sample.language = OS.get_cmdline_user_args()[3]
	return desk().get("source_ready",false) and desk().state=="ready"

func search() -> Array:
	look()
	panel().sample.action({"operation":"sample_run"})
	seen.clear()
	await process_frame
	await wait_for(settled)
	return desk().get("candidates",[])

func save(name: String,bytes: PackedByteArray) -> void:
	var file := FileAccess.open(folder.path_join(name),FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()

func sound(pcm: PackedByteArray) -> PackedByteArray:
	var stream := AudioStreamWAV.new()
	stream.mix_rate = 48000
	stream.stereo = true
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.data = pcm
	stream.save_to_wav(folder.path_join("made.wav"))
	return FileAccess.get_file_as_bytes(folder.path_join("made.wav"))

func run() -> void:
	folder = ProjectSettings.globalize_path("user://voice-test-"+Crypto.new().generate_random_bytes(8).hex_encode())
	DirAccess.make_dir_recursive_absolute(folder)
	var args := OS.get_cmdline_user_args()
	var samples := args[0].get_base_dir()
	speech = args[1] if args.size()>1 else ""
	var running := alive("Thru3D-Voice.exe")
	await start()
	var lab: Node = app.video.voice_lab
	if not check(lab!=null and app.video.narration.voice_manager_snapshot().narration_clone_supported,"Voices offered"):
		await done()
		return
	await wait_for(func(): return desk().voices_ready and settled())
	for voice: Dictionary in lab.voices.duplicate(): # A run that was cut short leaves its own.
		ask({"operation":"delete","id":voice.id})
		await wait_for(settled)
	if speech.is_empty(): speech = await synthetic()
	var id := await make(lab,args)
	if not id.is_empty():
		await read(id,samples)
		id = await keep(id)
	await refuse(samples)
	await give_up(running)
	await done()

func done() -> void:
	if app: await leave()
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

## One of the narrator's own voices reads the sample. Another recording can be given on the command line.
func synthetic() -> String:
	var reader := preload("res://pcvr/read_aloud.gd").new()
	reader.speak("The old lighthouse keeper climbed the narrow winding stairs every single evening to light the great lamp for the ships far out at sea.","Ava","en")
	var pcm := PackedByteArray()
	while reader.plan.thread or reader.engine.busy() or not reader.pending.is_empty():
		reader._advance(0)
		while not reader.prepared.is_empty(): pcm.append_array(reader.prepared.pop_front().stream.data)
		await process_frame
	reader.reset(true)
	save("sample.wav",sound(pcm))
	return folder.path_join("sample.wav")

func make(lab: Node,args: PackedStringArray) -> String:
	var began := Time.get_ticks_msec()
	if not check(await choose(speech),"Recording opened"): return ""
	check(desk().duration>3 and desk().audio_options.size()==1,"Its length and track")
	var rows := await search()
	print("PCVR_VOICES clips=",rows.map(func(row): return [row.start,row.end])," searched=",Time.get_ticks_msec()-began)
	if not check(not rows.is_empty() and desk().eof and desk().state=="ready","Speech found"): return ""
	var key: String = rows[0].key
	check(rows.all(func(row): return row.end-row.start>=2.999 and row.end-row.start<=10.001),"Clips of 3 to 10 seconds")
	if rows[0].end-rows[0].start>3.6:
		look()
		panel().sample.crop(key,Vector2(rows[0].start,rows[0].end-0.5))
		await wait_for(func(): return desk().operation=="trim" and settled())
		check(is_equal_approx(desk().candidates[0].end,rows[0].end-0.5),"Clip shortened")
	ask({"operation":"original","key":key})
	check(await wait_for(func(): return desk().state in ["playing_original","error"]) and lab._original.playing,"Original heard")
	ask({"operation":"original","key":key})
	check(desk().state=="ready" and not lab._original.playing,"A second press stops it")
	ask({"operation":"save","key":key,"name":"Too early"})
	await wait_for(settled)
	check(desk().state=="error","Nothing saved before the clone was heard")
	began = Time.get_ticks_msec()
	ask({"operation":"clone","key":key})
	check(await wait_for(func(): return desk().state in ["playing_clone","error"],120) and desk().state=="playing_clone","Clone heard")
	print("PCVR_VOICES clone_ms=",Time.get_ticks_msec()-began," states=",seen.keys())
	var clip: Dictionary = lab.library.clip
	save("reference.wav",clip.wav)
	save("codes.bin",clip.codes)
	var pcm: PackedByteArray = lab._speaker.audio.stream.data.duplicate()
	check(pcm.size()>48000*4 and Array(pcm.slice(0,480000).to_int32_array()).max()!=0,"Clone is sound")
	save("clone.wav",sound(pcm))
	if args.size()>2: for name in ["reference.wav","codes.bin","clone.wav"]: DirAccess.copy_absolute(folder.path_join(name),args[2].path_join(name))
	check(await wait_for(settled) and desk().get("ready_key","")==key,"Clone may be saved")
	ask({"operation":"save","key":key,"name":"我的声音","apply":true})
	check(await wait_for(settled) and desk().state=="saved","Voice saved")
	look()
	var saved: Array = app.video.narration._personal_voices
	if not check(saved.size()==1 and saved[0].name=="我的声音" and app.video.narration._defaults.custom_voice==saved[0].id,"Chosen for new films"): return ""
	check(DirAccess.dir_exists_absolute(Helper.folder()),"Kept beside the other data")
	panel().close()
	return saved[0].id

## Subtitles and a book, spoken with it.
func read(id: String,samples: String) -> void:
	var video: Node = app.video
	check(video.open_library(app.video.sources.video_uri(samples.path_join("pcvr-multi.mkv")),"Multi",{},true),"Open film")
	if not check(await wait_for(func(): return not video.bookmark_snapshot().is_empty(),30),"Film decoded"): return
	video.pause_playback()
	check(video.set_subtitle_track(4),"Subtitles")
	for item in [["language","en"],["custom_voice",id],["enabled",true]]: app._on_player_setting("narration_"+item[0],item[1])
	check(video.narration.selected_voice()==id,"Voice for this film")
	await wait_for(func(): return not video.read_aloud.prepared.is_empty() or video.read_aloud.state=="error",90)
	check(not video.read_aloud.prepared.is_empty() and video.read_aloud.prepared[0].voice==id and video.read_aloud.prepared[0].stream.get_length()>0.2,"Subtitle spoken with it")
	# The film's own desk: a sample from its subtitles, and an audition of the saved voice.
	check(video.narration.clone_command({"operation":"preview","id":id,"language":"en"}),"Audition from the film")
	check(await wait_for(func(): return video.voice_lab.film.state.state in ["playing_clone","error"],90) and video.voice_lab.film.state.state=="playing_clone","Audition heard")
	video.toggle_play()
	check(await wait_for(func(): return video.voice_lab.film.state.state=="ready",5) and not video.read_aloud.lent,"Watching on ends it")
	video.pause_playback()
	var film: RefCounted = video.voice_lab.film
	var beside: Array = video._captions.tracks.filter(func(track): return track.get("external",false))
	check(not beside.is_empty(),"Subtitle file beside the film")
	for track in [4]+beside.map(func(row): return int(row.id)):
		check(video.set_subtitle_track(track),"Subtitles "+str(track))
		await wait_for(func(): return not video._captions._events.get(track,[]).is_empty(),3)
		check(video.narration.clone_command({"operation":"open"}),"Samples from subtitles")
		check(await wait_for(func(): return film.state.state in ["ready","error"],30) and film.rows.size()==1 and film.rows[0].text=="Synthetic caption","Line of subtitles "+str(track))
		if film.rows.is_empty(): continue
		video.narration.clone_command({"operation":"original","key":film.rows[0].key})
		await wait_for(func(): return film.state.state in ["playing_original","error"],30)
		check(film.state.error_code=="reference_too_quiet","The sound of this film is a faint tone")
		video.narration.clone_command({"operation":"close"})
	app._on_player_setting("narration_enabled",false)
	video.close_video()
	var path := folder.path_join("book.txt")
	save("book.txt","Hello there.\nA second paragraph for the voice.\n".to_utf8_buffer())
	app._open_book(video.sources.video_uri(path),"Book.txt")
	var book: Node = app.book
	if check(await wait_for(func(): return book.count>0 and not book._textures.is_empty(),30),"Open book"):
		book.narration.set_voice(id)
		check(book.narration.voice()==id and book.narration.start(),"Voice for the book")
		var audio: RefCounted = video.sources._book_audio
		check(await wait_for(func(): return audio.state in ["speaking","error"],90) and audio.state=="speaking","Book read with it")
		book.narration.stop()
	app._close_book_quietly()

## Renamed, still there after a restart, then deleted.
func keep(id: String) -> String:
	ask({"operation":"rename","id":id,"name":"Second name"})
	check(await wait_for(settled) and desk().state=="ready","Renamed")
	await leave()
	await start()
	app.video.narration.voice_manager_snapshot()
	await wait_for(func(): return desk().voices_ready and settled())
	look()
	var voices: Array = app.video.narration._personal_voices
	check(voices.size()==1 and voices[0].id==id and voices[0].name=="Second name" and app.video.narration._defaults.custom_voice==id,"There after a restart")
	ask({"operation":"preview","id":id})
	check(await wait_for(func(): return desk().state in ["playing_clone","error"],90) and desk().state=="playing_clone","Speaks after a restart")
	ask({"operation":"stop"})
	ask({"operation":"delete","id":id})
	check(await wait_for(settled) and desk().get("deleted","")==id,"Deleted")
	look()
	check(app.video.narration._personal_voices.is_empty() and app.video.narration._defaults.voice_kind=="preset","Back to a preset")
	check(Array(DirAccess.get_directories_at(Helper.folder())).is_empty(),"Nothing left on disk")
	return ""

func refuse(samples: String) -> void:
	save("broken.mp4",FileAccess.get_file_as_bytes(samples.path_join("synthetic-audio.mp4")).slice(0,3000))
	save("silent.wav",sound(PackedByteArray()+zeros(48000*4*8)))
	save("short.wav",sound(zeros(48000*4)))
	for row in [["broken.mp4",false],["gone.mp4",false],["book.txt",false]]:
		check(await choose(folder.path_join(row[0]))==row[1] and desk().state=="error" and not str(desk().error).is_empty(),"Refused "+row[0])
		print("PCVR_VOICES ",row[0]," ",desk().error_code)
	check(await choose(folder.path_join("silent.wav")),"Silence opens")
	check((await search()).is_empty() and desk().state=="ready" and not str(desk().notice).is_empty(),"Nothing to hear in silence")
	# Without the encoder, or with a damaged one, cloning says so at once. Sampling needs neither.
	var model := Helper.program().get_base_dir().path_join(ENCODER)
	DirAccess.rename_absolute(model,model+".kept")
	for damaged in [false,true]:
		if damaged:
			var file := FileAccess.open(model,FileAccess.WRITE)
			file.store_string("not a model")
			file.close()
		check(await choose(speech),"Recording opened again")
		var rows := await search()
		if check(not rows.is_empty(),"Found without the encoder"):
			ask({"operation":"clone","key":rows[0].key})
			await wait_for(settled,30)
			check(desk().state=="error" and desk().error==("Unable to load narration model" if damaged else "Narration model not installed"),"Model damaged" if damaged else "Model missing")
			print("PCVR_VOICES model ",desk().error_code," ",desk().error)
	DirAccess.remove_absolute(model)
	DirAccess.rename_absolute(model+".kept",model)

func zeros(count: int) -> PackedByteArray:
	var data := PackedByteArray()
	data.resize(count)
	return data

## Each step given up, and the player closed in the middle of one.
func give_up(before: int) -> void:
	var lab: Node = app.video.voice_lab
	if not check(await choose(speech),"Recording opened for the last time"): return
	var rows := await search()
	if not check(not rows.is_empty(),"Found again"): return
	for state in ["extracting","encoding","generating"]:
		lab.library.clip = {}
		ask({"operation":"clone","key":rows[0].key})
		check(await wait_for(func(): return desk().state in [state,"playing_clone","error"],90) and desk().state==state,"Reached "+state)
		var began := Time.get_ticks_msec()
		ask({"operation":"stop"})
		check(desk().state=="ready" and Time.get_ticks_msec()-began<500,"Stopped while "+state)
		await wait_for(func(): return lab._leaving.is_empty(),5)
		check(lab._leaving.is_empty() and alive("Thru3D-Voice.exe")<=before and desk().state=="ready","No helper after "+state)
	lab.library.clip = {}
	ask({"operation":"clone","key":rows[0].key})
	check(await wait_for(func(): return desk().state in ["encoding","error"]) and desk().state=="encoding","Working while the player closes")
	var began := Time.get_ticks_msec()
	await leave()
	print("PCVR_VOICES closing_ms=",Time.get_ticks_msec()-began)
	check(Time.get_ticks_msec()-began<5000 and alive("Thru3D-Voice.exe")<=before,"No helper after closing")
