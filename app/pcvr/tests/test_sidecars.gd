extends SceneTree
## Subtitles, comments and other sound tracks beside a film of this PC. test_network.gd plays films with them from servers.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Sidecars := preload("res://pcvr/sidecars.gd")
var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_SIDECARS "+label)

func until(rule: Callable,limit := 15000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func write(path: String,text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	FileAccess.open(path,FileAccess.WRITE).store_string(text)

## Which pitch the player gives out, in Hz.
func pitch() -> float:
	var heard := AudioEffectCapture.new()
	heard.buffer_length = 0.5
	AudioServer.add_bus_effect(0,heard,0)
	await create_timer(0.5).timeout
	var samples := heard.get_buffer(heard.get_frames_available())
	AudioServer.remove_bus_effect(0,0)
	if Array(samples).all(func(v): return absf(v.x)<0.01): return 0.0
	var turns := 0
	var first := -1
	var last := -1
	for i in range(1,samples.size()):
		if samples[i-1].x<=0 and samples[i].x>0:
			if first<0: first = i
			else: turns += 1
			last = i
	return turns*AudioServer.get_mix_rate()/(last-first) if turns>5 else 0.0

func near(expected: float) -> bool:
	for attempt in 6:
		if absf(await pitch()-expected)<expected*0.08: return true
	return false

## The film's own tone is 440 Hz, that of the file beside it 1000 Hz.
func _sound(video: Node,samples: String,folder: String) -> void:
	var film := folder.path_join("Dubbed.mp4")
	DirAccess.copy_absolute(samples.path_join("web-stream/both.mp4"),film)
	DirAccess.copy_absolute(samples.path_join("web-stream/audio.m4a"),folder.path_join("Dubbed.b.m4a"))
	DirAccess.copy_absolute(samples.path_join("web-stream/other.m4a"),folder.path_join("Dubbed.si.mix.m4a"))
	DirAccess.copy_absolute(samples.path_join("web-stream/other.m4a"),folder.path_join("Dubbed2.si.mix.m4a"))
	video.loop_enabled = true
	video.set_audio_options(-1,100,false)
	check(video.open_library(video.sources.video_uri(film),"Dubbed.mp4",{},true),"Dubbed opens")
	check(await until(func(): return video._has_desktop_video() and video._audio_tracks.size()==3),"Sound beside it listed "+str(video._audio_tracks))
	if video._audio_tracks.size()!=3: return
	video.audio_muted = false
	video.audio_volume = 100
	video._apply_desktop_audio()
	check(video._audio_tracks.slice(1).map(func(t): return t.title)==["Dubbed.si.mix.m4a","Dubbed.b.m4a"],"Mix first")
	var own := int(video.media.playback.details.audio_track_id)
	check(own==video._audio_tracks[0].id and await near(440),"Its own sound first")
	var other: int = video._audio_tracks[1].id
	check(video.select_audio_track(other),"Accepts the other one")
	var shown := func() -> bool: return not video._waiting_audio and int(video.media.playback.details.audio_track_id)==other
	check(await until(shown),"Changes over")
	check(video._audio_tracks.size()==3 and await near(1000),"The file beside it is heard")
	check(video.seek_absolute(5000,"exact"),"Seeks")
	check(await until(func(): return video.control.in_flight==0 and video.control.observed_position_ms>=4800) and await near(1000),"Still heard after a jump")
	# The choice comes back with the film.
	video.close_video()
	for i in 4: await process_frame
	check(video.open_library(video.sources.video_uri(film),"Dubbed.mp4",{},true),"Opens again")
	check(await until(shown) and await near(1000),"Remembered")
	check(await until(func(): return not video._waiting_audio) and video.select_audio_track(video._audio_tracks[0].id),"Back to its own")
	check(await until(func(): return not video._waiting_audio and int(video.media.playback.details.audio_track_id)==own) and await near(440),"Its own again")
	DirAccess.remove_absolute(folder.path_join("Dubbed.si.mix.m4a"))
	video.select_audio_track(other)
	check(await until(func(): return not video._waiting_audio) and video._has_desktop_video() and int(video.media.playback.details.audio_track_id)==own,"A file that is gone leaves the film as it is")

class Drive extends "res://pcvr/cloud.gd":
	var asked := []
	var names := []
	static func rows(of: Array) -> Array: return of.map(func(n): return {"name":n,"id":"id "+n,"folder":false,"size":9,"modified":5,"created":0})
	func send(id: int,op: String,_account: Dictionary,_args: Dictionary) -> void:
		asked.append(op)
		response.emit.call_deferred(id,{"items":rows(names)} if not names.is_empty() else {})

## A film of a drive: its folder is asked for only when it was not on show as a whole.
func _drive() -> void:
	var net := preload("res://pcvr/network.gd").new()
	var drive := Drive.new()
	net._cloud = drive
	net.catalog = "user://sidecar-%d.bin"%Time.get_ticks_usec()
	root.add_child(net)
	var id: String = net._id()
	net._saved[id] = {"id":id,"kind":"cloud","provider":"115_client","name":"Drive","mount":"/m"}
	var film := "cloud://"+id+"/My%20films/A%20film.mkv"
	var ask := func() -> Dictionary:
		var got := []
		check(net.find_captions(film,func(found): got.append(found))>0 and await until(func(): return not got.is_empty()),"The drive answers")
		return got[0] if not got.is_empty() else {}
	drive.names = ["A film.mkv","A film.zh.srt","A film.m4a","A film.xml","Another.srt"]
	var found: Dictionary = await ask.call()
	check(drive.asked==["beside"] and found.tracks.map(func(t): return t.title)==["A film.zh.srt"] and found.sounds==["A film.m4a"]
		and found.comments=="cloud://"+id+"/My%20films/A%20film.xml","Opened from the history: "+str(found))
	check(drive.known("cloud://"+id+"/My%20films/A%20film.zh.srt").get("object_id")=="id A film.zh.srt","Read later by its own ID")
	drive.names = []
	found = await ask.call()
	check(found.tracks.size()==1,"A drive that does not answer leaves what is known: "+str(found))
	drive._hints.clear()
	var page := func(names: Array,next: int) -> void:
		drive.page({"path":"/"+id+"/My films","subtitle":false,"folder_id":"","order":"source","orders":["source"],"fallback":false},
			{"items":Drive.rows(names),"total":names.size(),"offset":0,"page_size":48,"next_offset":next})
	drive.asked.clear()
	drive.names = ["A film.zh.srt"]
	page.call(["A film.mkv"],48)
	found = await ask.call()
	check(drive.asked==["beside"] and found.tracks.size()==1,"On the first of several pages: "+str(drive.asked))
	drive.asked.clear()
	page.call(["A film.mkv","A film.en.srt"],-1)
	found = await ask.call()
	check(drive.asked.is_empty() and found.tracks.size()==2,"A whole folder is not asked for again: "+str(found))
	net.queue_free()

## The film's clock starts at 100 s, that of the file beside it at 0. Its tone sets in at the fourth second.
func _clock(video: Node,samples: String,folder: String) -> void:
	var film := folder.path_join("Clock.ts")
	DirAccess.copy_absolute(samples.path_join("web-stream/clock.ts"),film)
	DirAccess.copy_absolute(samples.path_join("web-stream/late.m4a"),folder.path_join("Clock.de.m4a"))
	video.loop_enabled = false
	check(video.open_library(video.sources.video_uri(film),"Clock.ts",{},true),"Recording opens")
	check(await until(func(): return video._has_desktop_video() and video._audio_tracks.size()==2),"Its sound is listed")
	if video._audio_tracks.size()!=2: return
	check(video.set_audio_options(video._audio_tracks[1].id,100,false) and await until(func(): return not video._waiting_audio),"Its sound is on")
	for step in [[1500,false],[5200,true],[2200,false]]:
		check(video.seek_absolute(step[0],"exact") and await until(func(): return video.control.in_flight==0),"Jump")
		await create_timer(0.4).timeout
		var loud := await pitch()>0
		var at: float = video._desktop_texture.get_meta("pcvr_pts_ms",-1.0)
		check(loud==step[1] and absf(at-step[0]-900)<700,"Sound at %d ms: %s, picture at %d"%[step[0],loud,at])

## What a file of each kind says, as [start, end, words] in milliseconds.
func _text(folder: String) -> void:
	var said := func(name: String,text: String) -> Array:
		write(folder.path_join(name),text)
		var found: Dictionary = preload("res://pcvr/captions.gd").new().read_files(folder.path_join(name),false,true)
		return found.rows.map(func(row): return [row[0],row[1],row[2]])
	var ttml := """<?xml version="1.0" encoding="UTF-8"?><tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttp="http://www.w3.org/ns/ttml#parameter" ttp:frameRate="25"><body><div>
		<p begin="00:00:05.000" end="00:00:09.000">One   <span>line</span><br/>and another</p>
		<p begin="250f" dur="10.5s">5 &lt; 6 &amp; "<b>字</b>" --&gt; here</p></div></body></tt>"""
	check(said.call("words.ttml",ttml)==[[5000,9000,"One line\nand another"],[10000,20500,"5 < 6 & \"\" --> here"]],"TTML "+str(said.call("words.ttml",ttml)))
	check(said.call("empty.ttml","<tt xmlns='http://www.w3.org/ns/ttml'><body/></tt>")==[] and said.call("broken.ttml","<tt><p>")==[],"Nothing in it")
	var sbv := "\ufeff0:00:01.000,0:00:04.500\n[Music]\n\n0:01:02.250,0:01:03.000\nTwo[br]lines & more\n"
	check(said.call("words.sbv",sbv)==[[1000,4500,"[Music]"],[62250,63000,"Two\nlines & more"]],"SBV "+str(said.call("words.sbv",sbv)))
	check(said.call("words.vtt","WEBVTT\n\n00:01.000 --> 00:02.000\n<i>a</i> &lt;b&gt; &amp;lt; c\n")==[[1000,2000,"a <b> &lt; c"]],"Signs in WebVTT")
	check(said.call("words.srt","1\n00:00:01,000 --> 00:00:02,000\na &amp; b\n")==[[1000,2000,"a &amp; b"]],"but not in SRT")

## One IDX with English from 1s and Chinese from 3s. Each is a track, and the one chosen comes back the next time.
func _languages(video: Node,samples: String,folder: String) -> void:
	var film := folder.path_join("Reel.mp4")
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),film)
	for kind in [".idx",".sub"]: DirAccess.copy_absolute(samples.path_join("synthetic-two"+kind),folder.path_join("Reel"+kind))
	var beside := func() -> Array: return video._captions.tracks.filter(func(t): return t.get("external",false))
	var shown := func(id: int) -> Array: return [2000,4000,6000].map(func(ms): return not video._captions.bitmap(id,ms,0xffffff,100).is_empty())
	check(video.open_library(video.sources.video_uri(film),"Reel.mp4",{},true) and await until(func(): return video.subtitles.requested_track>0),"One language goes on by itself")
	check(beside.call().map(func(t): return [t.title,t.get("language")])==[["Reel.idx","en"],["Reel.idx","zh"]],"Both are listed, the empty one is not "+str(beside.call()))
	if beside.call().size()!=2: return
	var wanted: Dictionary = beside.call()[1 if video.I18n.language.begins_with("zh") else 0]
	check(video.subtitles.requested_track==wanted.id and video._captions.loaded(wanted.id),"The one the interface speaks")
	var other: Dictionary = beside.call().filter(func(t): return t.id!=wanted.id)[0]
	check(video.set_subtitle_track(other.id) and await until(func(): return video.subtitles.requested_track==other.id and video._captions.loaded(other.id)),"The other one can be chosen")
	check(shown.call(other.id)==([false,true,true] if other.language=="zh" else [true,true,false]),"with its own pictures "+str(shown.call(other.id)))
	video.close_video()
	check(video.open_library(video.sources.video_uri(film),"Reel.mp4",{},true) and await until(func(): return video.subtitles.requested_track>0),"Again")
	var back: Array = beside.call().filter(func(t): return t.id==video.subtitles.requested_track)
	check(back.size()==1 and back[0].language==other.language and shown.call(back[0].id)==([false,true,true] if other.language=="zh" else [true,true,false]),"The chosen language came back "+str(back))
	check(not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://picture-subtitles")),"Nothing was copied")

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	check(Sidecars.ranked("film.mkv",["film.idx","film.sbv","film.ttml","film.en.IDX","film.en.SUB"])==["film.sbv","film.ttml","film.en.IDX"],"An IDX needs its SUB "+str(Sidecars.ranked("film.mkv",["film.idx","film.sbv","film.ttml","film.en.IDX","film.en.SUB"])))
	var names := ["film.fr.ass","Film.zh.srt","film2.srt","film.srt","other.srt","film.zh.vtt","film.sup","film.nfo","film.danmaku.xml","film.b.m4a","FILM.si.mix.M4A","film2.m4a","film.m4a"]
	check(Sidecars.ranked("film.mkv",names)==["film.srt","film.sup","Film.zh.srt","film.fr.ass","film.zh.vtt"],"Order "+str(Sidecars.ranked("film.mkv",names)))
	check(Sidecars.sounds("film.mkv",names)==["FILM.si.mix.M4A","film.b.m4a","film.m4a"],"Sounds "+str(Sidecars.sounds("film.mkv",names)))
	check(Sidecars.comments("film.mkv",names)=="film.danmaku.xml" and Sidecars.comments("fil.mkv",names).is_empty(),"Comments")
	check(Sidecars.ranked("film.mkv",range(20).map(func(i): return "film.%d.srt"%i)).size()==8,"Eight at most")
	var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	var folder := ProjectSettings.globalize_path("user://sidecars")
	var film := folder.path_join("The film.mp4")
	var line := "1\n00:00:00,000 --> 00:01:00,000\n%s\n"
	write(folder.path_join("The film.zh.srt"),line%"Beside")
	write(folder.path_join("The film 2.srt"),line%"Of another film")
	write(folder.path_join("subs/The Film/2_English.srt"),line%"Inside")
	write(folder.path_join("subs/The Film/readme.txt"),"no")
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),film)
	var app := Harness.new()
	app.settings_path = "user://sidecars.cfg"
	root.add_child(app)
	current_scene = app
	var video: Node = app.video
	video.audio_muted = true
	check(video.open_library(video.sources.video_uri(film),"The film.mp4",{},true),"Opens")
	check(await until(func(): return video.subtitles.requested_track>0),"One goes on by itself")
	var beside: Array = video._captions.tracks.filter(func(t): return t.get("external",false))
	check(beside.map(func(t): return t.title)==["The film.zh.srt","2_English.srt"],"Listed "+str(beside.map(func(t): return t.title)))
	if beside.size()==2:
		check(video.subtitles.requested_track==beside[0].id and video._captions.loaded(beside[0].id),"The one beside the film")
		check(video.set_subtitle_track(beside[1].id) and await until(func(): return video.subtitles.requested_track==beside[1].id and video._captions.loaded(beside[1].id)),"The other one can be chosen")
	video.close_video()
	await _sound(video,samples,folder)
	video.close_video()
	await _clock(video,samples,folder)
	video.close_video()
	_text(folder)
	await _languages(video,samples,folder)
	video.close_video()
	await _drive()
	video.close_video()
	app.queue_free()
	for i in 4: await process_frame
	print("PCVR_SIDECARS checks=",checks," failures=",failures)
	quit(1 if failures else 0)
