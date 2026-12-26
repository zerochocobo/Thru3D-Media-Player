extends SceneTree
class Harness extends "res://pcvr/main.gd":
	var focus := true
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return focus

var failed := false
var checks := 0
var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples")

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST " + what)

func wait_for(predicate: Callable,seconds := 35) -> bool:
	var expiry := Time.get_ticks_msec()+seconds*1000
	while not predicate.call() and Time.get_ticks_msec()<expiry: await process_frame
	return predicate.call()

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-voice-tests.cfg"
	root.add_child(app)
	current_scene = app
	var video: Node = app.video
	var host: Node = video.sources
	check(host.narration_supported(),"Speech engine installed")
	var local := samples.path_join("pcvr-multi.mkv")
	check(video.open_library(host.video_uri(local),"Multi",{},true),"Open speech fixture")
	if await wait_for(func(): return not video.bookmark_snapshot().is_empty()):
		video.pause_playback()
		var speech = video.read_aloud
		check(video.set_subtitle_track(4) and video.narration.available(),"Real selected text")
		var bar: Node = app.video_menu
		for layout in ["classic","modern"]:
			app.ui_prefs.layout = layout
			bar.refresh()
			if not bar._subtitle_open: bar._activate(110)
			bar._activate(bar.SUBTITLE_NARRATION)
			check(bar._subtitle_controls().any(func(row): return row.get("field",{}).get("key")=="narration_enabled"),layout+" voice entry")
			bar._activate(bar.SUBTITLE_CLOSE)
		for item in [["language","en"],["voice","Ava"],["enabled",true],["hide_subtitles",true]]:
			app._on_player_setting("narration_"+item[0],item[1])
		var ready := await wait_for(func(): return not speech.prepared.is_empty())
		print("PCVR_NARRATION prepared=",ready," state=",speech.state," input=",speech.scanned.size()," error=",speech.problem)
		check(ready and not video.caption.visible,"Prefetch on pause, hidden caption")
		if ready:
			var first: Dictionary = speech.prepared.front()
			check(first.text.contains("Synthetic caption") and first.voice=="Ava" and first.stream.get_length()>0.2 and Array(first.stream.data.slice(0,65536).to_int32_array()).max()!=0,"Authored line becomes nonzero PCM")
			video.toggle_play()
			check(await wait_for(func(): return speech.state=="speaking",3) and speech.audio.playing and speech.duck<1.0,"Speak and duck on resume")
			video.pause_playback()
			check(not speech.audio.playing and speech.duck==1.0,"No speech on pause")
		app._on_player_setting("narration_line",2)
		check(await wait_for(func(): return speech.state=="line_missing" and video.caption.visible,5),"Missing bilingual line leaves subtitles visible")
		app._on_player_setting("narration_line",0)
		check(video.seek_absolute(500,"exact") and speech.prepared.is_empty(),"Cancel obsolete speech")
		await wait_for(func(): return not video.control.in_flight)
		app._on_player_setting("narration_enabled",false)
		await process_frame
		check(not video.narration.enabled and await wait_for(func(): return video.caption.visible,1),"Recover subtitles")
	else: check(false,"Decoded video")
	video.close_video()
	var path := "user://speech-"+Crypto.new().generate_random_bytes(12).hex_encode()+".txt"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string("Hello there.\nA second paragraph for the voice.\n")
	file.close()
	app._open_book(host.video_uri(ProjectSettings.globalize_path(path)),"Speech.txt")
	var book: Node = app.book
	if await wait_for(func(): return book.count>0 and not book._textures.is_empty()):
		check(book.narration.supported() and book.narration.start(),"Original reader starts")
		check(await wait_for(func(): return host._book_audio.state=="speaking"),"Paragraph playing")
		print("PCVR_NARRATION book=",host._book_audio.state," error=",host._book_audio.problem)
		check(book._reading_rect(0).has_area(),"Spoken words highlighted")
		check(await wait_for(func(): return host._book_audio.finished>0),"Actual audio completion")
		book.narration.stop()
		check(not host._book_audio.continuous and host._book_audio.engine.child.is_empty(),"Release voice resources")
	else: check(false,"Open spoken book")
	app._close_book_quietly()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)
