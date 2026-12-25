extends SceneTree
## Songs played and tried straight from a folder that no path reaches.
class Sources extends "res://pcvr/network.gd":
	var place := ""
	var asked := 0
	func _incoming_place(uri: String,callback: Callable) -> int:
		if uri.contains("refused"): return 0
		asked += 1
		callback.call_deferred({"source":{"file":place.path_join({"smb://fake/tone.wav":"synthetic-audio-only.wav","dlna://box/12":"pcvr-speech.wav"}.get(uri,"none"))}})
		return 1

class Harness extends "res://pcvr/main.gd":
	var place := ""
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true
	func _create_files() -> Node:
		var files := Sources.new()
		files.place = place
		return files

var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_SONGS "+label)

func until(rule: Callable,limit := 15000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func left() -> int:
	return Array(DirAccess.get_files_at("user://")).filter(func(n): return n.begins_with("pcvr-incoming-")).size()

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var app := Harness.new()
	app.place = ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	app.settings_path = "user://songs.cfg"
	root.add_child(app)
	current_scene = app
	var files: Node = app.video.sources
	var music: Node = app.background_audio
	for i in 3: await process_frame
	music.stop_preview(false)
	check(music.play_directory_file("smb://fake/tone.wav","Tone.wav"),"Accepted")
	check(music.snapshot().audio_loading,"Shown as loading")
	check(await until(func(): return music.player.playing and music.player.stream!=null),"A song of a share plays: "+music.error)
	check(left()==1 and files.asked==1,"One copy")
	music.release_directory_source()
	check(music.play_directory_file("smb://fake/tone.wav","Tone.wav") and await until(func(): return music.player.playing) and files.asked==1,"Not fetched again")
	check(music.play_directory_file("dlna://box/12","A song without ending") and await until(func(): return music.player.playing and not music.snapshot().audio_loading),"A server's song without an ending plays: "+music.error)
	check(left()==1,"The one before is gone")
	music.play_directory_file("smb://fake/tone.wav","Tone.wav")
	music.play_directory_file("smb://refused/a.mp3","a.mp3")
	check(not music.error.is_empty() and not music.snapshot().audio_loading and music.paused,"One that cannot be had is reported")
	for i in 30: await process_frame
	check(not music.player.playing,"The one given up does not start")
	check(music.preview_audio("smb://fake/tone.wav","Tone.wav"),"Trying starts")
	check(await until(func(): return JSON.parse_string(files.audio_preview_status()).state=="ready"),"Trying plays")
	music.stop_preview()
	check(music.preview_audio("smb://fake/none.mp3","none.mp3") and await until(func(): return not music._preview_error.is_empty()),"One that is damaged says so")
	app.queue_free()
	for i in 4: await process_frame
	check(left()==0,"No copy is left behind")
	print("PCVR_SONGS checks=",checks," failures=",failures)
	quit(1 if failures else 0)
