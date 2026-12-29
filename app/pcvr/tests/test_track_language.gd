extends SceneTree
## The sound and the subtitles a film starts with. Arguments: the folder of tools/pcvr/disc_media.py and, to play the
## same films from a WebDAV server too, the address of disc_server.py with that folder as "media".
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const TrackLanguage := preload("res://scripts/track_language.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const I18n := preload("res://scripts/i18n.gd")
const TONES := {"rus":300,"eng":500,"jpn":700,"fra":900,"zho":1100} # disc_media.py
var checks := 0
var failures := 0
var app: Node
var video: Node
var folder := ""
var sessions := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_LANGUAGE "+label)

func until(rule: Callable,limit := 20000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

## Which pitch the player gives out, in Hz.
func pitch() -> float:
	var heard := AudioEffectCapture.new()
	heard.buffer_length = 0.5
	AudioServer.add_bus_effect(0,heard,0)
	await create_timer(0.4).timeout
	var samples := heard.get_buffer(heard.get_frames_available())
	AudioServer.remove_bus_effect(0,0)
	var turns := 0
	var first := -1
	var last := -1
	for i in range(1,samples.size()):
		if samples[i-1].x<=0 and samples[i].x>0.0001:
			if first<0: first = i
			else: turns += 1
			last = i
	return turns*AudioServer.get_mix_rate()/(last-first) if turns>5 else 0.0

func hears(tone: String) -> bool:
	for attempt in 6:
		if absf(await pitch()-TONES[tone])<TONES[tone]*0.08: return true
	return false

func prefer(audio: String,subtitle: String,second := "",subtitle_second := "") -> void:
	for row in [[TrackLanguage.AUDIO,audio],[TrackLanguage.AUDIO_SECOND,second],[TrackLanguage.SUBTITLE,subtitle],[TrackLanguage.SUBTITLE_SECOND,subtitle_second]]:
		app.settings.set_value("video",row[0],row[1])
	app._apply_track_languages()

func sound() -> String:
	var id := int(video._desktop_texture.get_meta("pcvr_audio",0))
	for track in video._audio_tracks: if track.id==id: return str(track.get("language",""))
	return "none"

func caption() -> String:
	for track in video._captions.tracks:
		if track.id==video.subtitles.requested_track: return track.path.get_file() if track.has("path") else str(track.get("language",""))
	return ""

## [start] opens a film: it plays at once with [tone], after one opening, and [words] come on.
func starts(label: String,start: Callable,language: String,tone: String,words: String) -> bool:
	sessions = video._desktop_session
	if not start.call() or not await until(func(): return video._desktop_session>sessions and video._has_desktop_video() and video._drawn_pts>=0 and not video._waiting_audio,40000):
		check(false,label+": plays "+str(video.media.error)+str(video.picker_error))
		return false
	var first := sound()
	await until(func(): return caption()==words,3000)
	await create_timer(0.3).timeout
	check(first==language and sound()==language,"%s: sound %s then %s, not %s"%[label,first,sound(),language])
	check(await hears(tone),label+": heard "+tone)
	check(video._desktop_session==sessions+1 and not video._waiting_audio,label+": opened once")
	check(caption()==words,"%s: subtitles '%s', not '%s'"%[label,caption(),words])
	return true

func kept() -> Dictionary: return video.track_memory.lookup(video.local_uri)

func chosen(language: String) -> int:
	for track in video._audio_tracks: if track.get("language","")==language: return track.id
	return 0

func local(path: String) -> Callable:
	return func() -> bool: return video.open_library(app.recent_menu.platform.video_uri(folder.path_join(path)),path.get_file(),{},true)

func title(number: int) -> Callable: return func() -> bool: return video.select_disc_title(number)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	folder = args[0].replace("\\","/")
	app = Harness.new()
	app.settings_path = "user://track-language-%d.cfg"%Time.get_ticks_usec()
	var saved := ConfigFile.new()
	saved.set_value("video",TrackLanguage.AUDIO,"ja")
	saved.set_value("video",TrackLanguage.SUBTITLE,"zh")
	saved.save(app.settings_path)
	root.add_child(app)
	current_scene = app
	video = app.video
	video.loop_enabled = true
	video.track_memory = video.TrackMemory.new("user://track-language-%d"%Time.get_ticks_usec())
	await until(func(): return is_instance_valid(app.recent_menu) and app.recent_menu.platform!=null,8000)
	I18n.use("en")
	check(video.track_preferences.audio_language=="ja" and video.track_preferences.subtitle_language=="zh","The settings arrive")
	await films()
	await beside()
	await disc("bd/BDMV")
	await dvd("dvd/VIDEO_TS/VIDEO_TS.IFO")
	if args.size()>1: await remote(args[1])
	video.close_video()
	app.queue_free()
	for i in 5: await process_frame
	print("PCVR_LANGUAGE checks=",checks," failures=",failures)
	quit(1 if failures else 0)

func films() -> void:
	var film := local("films/Film.mkv")
	if not await starts("Preferred",film,"jpn","jpn","chi"): return
	check(video.audio_track_id==chosen("jpn"),"The menu shows it")
	video.set_audio_options(video.audio_track_id,60,false)
	check(kept().is_empty(),"Neither the languages nor the volume are choices for this film: "+str(kept()))
	prefer("auto","auto")
	await starts("Automatic leaves a film's sound alone",film,"rus","rus","eng")
	check(video.audio_track_id==-1,"Its own sound")
	prefer("fr","ko","en","zh")
	await starts("Second languages",film,"eng","eng","chi")
	prefer("ko","ko")
	await starts("None of them",film,"rus","rus","eng")
	prefer("original","ja")
	await starts("Original sound, subtitles beside it",film,"eng","eng","Film.ja.srt")
	check(kept().is_empty(),"Still nothing kept: "+str(kept()))
	Privacy.configure_file_settings("none")
	prefer("ja","zh")
	await starts("Without a memory of films",film,"jpn","jpn","chi")
	Privacy.configure_file_settings("all")
	# Chosen by hand.
	await starts("Before a choice",film,"jpn","jpn","chi")
	check(video.select_audio_track(chosen("rus")) and await until(func(): return not video._waiting_audio and sound()=="rus"),"Another sound by hand")
	check(video.set_subtitle_track(0),"No subtitles by hand")
	check(kept().get("audio",{}).get("language","")=="rus" and kept().get("subtitle",{}).get("id",-5)==0,"Both kept: "+str(kept()))
	await starts("A choice for the film comes first",film,"rus","rus","")
	check(video.select_audio_track(chosen("jpn")) and await until(func(): return not video._waiting_audio and sound()=="jpn"),"By hand again")
	check(video.select_audio_track(-1) and await until(func(): return not video._waiting_audio and sound()=="rus"),"The film's own by hand")
	await starts("Which stays",film,"rus","rus","")
	video.track_memory.remember(video.local_uri,{"audio":{"id":-1}})
	await starts("An old entry from changing the volume does not count",film,"jpn","jpn","chi")
	# Subtitles do not come on by themselves.
	video.set_subtitle_auto_load(false)
	video.track_memory.remember(video.local_uri,{"audio":{"id":-1}})
	await starts("Without automatic subtitles",film,"jpn","jpn","")
	video.set_subtitle_auto_load(true)
	check(caption()=="chi" and not kept().has("subtitle"),"Turned on while it plays: "+caption())

func beside() -> void:
	var film := local("films/Bare.mkv")
	prefer("auto","ja")
	await starts("A file beside the film",film,"eng","eng","Bare.ja.srt")
	prefer("ja","zh")
	await starts("Another",film,"jpn","jpn","Bare.zh.srt")
	prefer("auto","ko")
	await starts("The first one, as before",film,"eng","eng","Bare.en.srt")
	check(kept().is_empty(),"Not kept: "+str(kept()))
	video.set_subtitle_auto_load(false)
	prefer("auto","ja")
	await starts("None by itself",film,"eng","eng","")
	video.set_subtitle_auto_load(true)
	check(await until(func(): return caption()=="Bare.ja.srt",4000) and kept().is_empty(),"Turned on while it plays, a file: "+caption())

func disc(path: String,from := Callable()) -> void:
	var film := from if from.is_valid() else local(path)
	prefer("auto","zh")
	if not await starts("Blu-ray, automatic: English instead of a dub",film,"eng","eng","zho"): return
	check(video.audio_track_id==chosen("eng"),"The menu shows it")
	# The disc reader renames what lies before the film's first picture to 0x1fff, which can look like one more track.
	check(video._audio_tracks.filter(func(t): return t.source_id!=0x1fff).map(func(t): return t.language)==["rus","eng","jpn"],"Languages of its tracks: "+str(video._audio_tracks))
	await starts("Another title: the app's language",title(2),"fra","fra","")
	I18n.use("zh")
	await starts("Back",title(1),"eng","eng","zho")
	await starts("Now with a Chinese app",title(2),"zho","zho","")
	I18n.use("en")
	prefer("ja","en")
	await starts("A preferred language",title(1),"jpn","jpn","eng")
	prefer("","zh")
	await starts("Video default",title(2),"fra","fra","")
	await starts("Video default again",title(1),"rus","rus","zho")
	check(kept().is_empty(),"A disc keeps nothing by itself: "+str(kept()))
	# What its menu chose, once.
	prefer("ja","zh")
	var menu := func() -> bool:
		video._open_disc_title(1,0,{"audio_index":1,"subtitle_index":-2})
		return true
	await starts("Chosen in its menu",menu,"eng","eng","")
	check(video.audio_track_id==chosen("eng") and kept().is_empty(),"For this once: "+str(kept()))
	menu = func() -> bool:
		video._open_disc_title(1,0,{"audio_index":-1,"subtitle_index":0})
		return true
	await starts("Only the subtitles there",menu,"jpn","jpn","rus")
	await starts("By language again",film,"jpn","jpn","zho")
	check(video.select_audio_track(chosen("rus")) and await until(func(): return not video._waiting_audio and sound()=="rus"),"By hand")
	await starts("By hand first",film,"rus","rus","zho")
	video.track_memory.remember(video.local_uri,{"audio":{"id":-1}})
	# Kept before the tracks of a disc had names: only their order told them apart.
	var bare: Array = video._audio_tracks.map(func(t): return t.merged({"language":""},true))
	video.track_memory.remember(video.local_uri,{"audio":video.TrackMemory.describe(chosen("rus"),bare)})
	await starts("An older choice",film,"rus","rus","zho")
	video.track_memory.remember(video.local_uri,{"audio":{"id":-1}})

func dvd(path: String) -> void:
	var film := local(path)
	prefer("auto","zh")
	if not await starts("DVD, automatic: not the commentary",film,"en","eng","zh"): return
	check(video._audio_tracks.map(func(t): return [t.language,t.get("commentary",false)])==[["en",true],["ru",false],["en",false]],
		"Each name with its own track: "+str(video._audio_tracks.map(func(t): return [t.source_id,t.language])))
	prefer("ru","en")
	await starts("DVD, a preferred language",film,"ru","rus","en")
	check(kept().is_empty(),"A DVD keeps nothing by itself: "+str(kept()))

func remote(address: String) -> void:
	var net: Node = video.sources
	var id: String = net._id()
	net._saved[id] = {"id":id,"kind":"cloud","provider":"webdav","name":"Drive","url":address,"username":"viewer","password":"fixture-token"}
	var at := func(path: String) -> Callable: return func() -> bool: return video.open_library("cloud://"+id+"/media/"+path,path.get_file(),{},true)
	prefer("ja","zh")
	if not await starts("From a server",at.call("films/Film.mkv"),"jpn","jpn","chi"): return
	prefer("auto","ja")
	await starts("A file beside it there",at.call("films/Bare.mkv"),"eng","eng","Bare.ja.srt")
	prefer("ja","ko")
	await starts("The first file there",at.call("films/Bare.mkv"),"jpn","jpn","Bare.en.srt")
	check(kept().is_empty(),"Not kept there: "+str(kept()))
	prefer("auto","zh")
	await starts("A disc's folder there",at.call("bd/BDMV"),"eng","eng","zho")
	await starts("Its other title",title(2),"fra","fra","")
