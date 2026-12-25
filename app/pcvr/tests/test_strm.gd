extends SceneTree
## Films behind .strm files, opened from this PC. test_network.gd opens one of a drive.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

const Strm := preload("res://pcvr/strm.gd")
var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_STRM "+label)

func until(rule: Callable,limit := 15000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while not rule.call() and Time.get_ticks_msec()<end: await process_frame
	return rule.call()

func words() -> void:
	var saved := {"nas":{"kind":"smb","host":"box/films"},"nas2":{"kind":"smb","host":"box"},"web":{"kind":"cloud"}}
	for row in [
		["file://C%3A%2Ffilms%2Fa.strm","D:\\other\\b.mkv","file://D%3A%2Fother%2Fb.mkv"],
		["file://C%3A%2Ffilms%2Fa.strm","..\\b c.mkv","file://C%3A%2Fb%20c.mkv"],
		["file://C%3A%2Ffilms%2Fa.strm","../../b.mkv","STRM_INVALID_ADDRESS"],
		["file://C%3A%2Ffilms%2Fa.strm","https://host.test/a b.mp4?key=1&x=2","https://host.test/a%20b.mp4?key=1&x=2"],
		["smb://nas/dir/a.strm","../b.mkv","smb://nas/b.mkv"],
		["smb://nas/dir/a.strm","\\\\BOX\\films\\new\\c.mkv","smb://nas/new/c.mkv"],
		["smb://nas/dir/a.strm","smb://box/music/c.mkv","smb://nas2/music/c.mkv"],
		["smb://nas/dir/a.strm","\\\\elsewhere\\films\\c.mkv","STRM_SMB_CONNECTION_REQUIRED"],
		["cloud://web/my%20films/a.strm","b+c.mkv","cloud://web/my%20films/b%2Bc.mkv"],
		["cloud://web/my%20films/a.strm","/top.mkv","cloud://web/top.mkv"],
		["cloud://web/a.strm","ftp://host/a.mkv","STRM_UNSUPPORTED_ADDRESS"],
		["cloud://web/a.strm","cloud://gone/a.mkv","STRM_TARGET_UNAVAILABLE"],
		["https://host.test/list/a.strm?t=1","b.mp4?t=2","https://host.test/list/b.mp4?t=2"],
		["https://host.test/list/a.strm","/b.mp4","https://host.test/b.mp4"],
		["file://%2F%2Fnas%2Ffilms%2Fnew%2Fa.strm","../b.mkv","file://%2F%2Fnas%2Ffilms%2Fb.mkv"],
		["file://%2F%2Fnas%2Ffilms%2Fnew%2Fa.strm","/c.mkv","file://%2F%2Fnas%2Ffilms%2Fc.mkv"],
		["file://%2F%2Fnas%2Ffilms%2Fa.strm","../../other/b.mkv","STRM_INVALID_ADDRESS"]]:
		var got := Strm.target(row[0],row[1],saved)
		check(got.get("uri",got.get("reason"))==row[2],row[1]+" -> "+str(got))
	check(Strm.parse("\ufeff# note\r\n\r\n a.mkv \r\n".to_utf8_buffer()).get("line")=="a.mkv","One line")
	check(Strm.parse(PackedByteArray([0xff,0xfe])+"a.mkv".to_utf16_buffer()).get("line")=="a.mkv","UTF-16")
	for row in [["","STRM_EMPTY"],["a\nb","STRM_MULTIPLE_TARGETS"],["a|b","STRM_UNSUPPORTED_ADDRESS"]]: check(Strm.parse(row[0].to_utf8_buffer()).get("reason")==row[1],row[1])
	check(Strm.signed("http://me:p%40ss@host.test:81/a@b/电影 1.mp4?k=1")=={"url":"http://host.test:81/a@b/%E7%94%B5%E5%BD%B1%201.mp4?k=1",
		"headers":"Authorization: Basic "+Marshalls.utf8_to_base64("me:p@ss")+"\r\n"},"A sign-in within the address")
	check(Strm.signed("https://host.test/a%20b.mp4")=={"url":"https://host.test/a%20b.mp4","headers":""},"A plain address stays as it is")
	check(Strm.named("smb://nas/50% off.STRM") and Strm.named("http://h/a.strm?x=b.mp4") and not Strm.named("http://h/a.mp4?x=b.strm"),"Names")

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	words()
	var samples := ProjectSettings.globalize_path("res://../../build/output/cinema-desktop-video/samples").simplify_path()
	var folder := ProjectSettings.globalize_path("user://shortcuts")
	DirAccess.make_dir_recursive_absolute(folder.path_join("films"))
	DirAccess.copy_absolute(samples.path_join("synthetic-audio.mp4"),folder.path_join("films/real one.mp4"))
	var write := func(name: String,text: String) -> String:
		FileAccess.open(folder.path_join(name),FileAccess.WRITE).store_string(text)
		return folder.path_join(name)
	write.call("Film.srt","1\n00:00:00,000 --> 00:01:00,000\nBeside\n")
	write.call("second.strm","films\\real one.mp4")
	var app := Harness.new()
	app.settings_path = "user://shortcut.cfg"
	root.add_child(app)
	current_scene = app
	var video: Node = app.video
	video.audio_muted = true
	var rows := []
	video.sources.media_list.connect(func(_id,raw): rows.append(JSON.parse_string(raw)))
	video.sources.media_local_browse(write.call("Film.strm","second.strm").get_base_dir())
	check(await until(func(): return rows.any(func(reply): return reply.get("entries",[]).any(func(r): return r.title=="Film.strm" and r.get("kind")=="video"))),"Listed "+str(rows).left(300))
	var uri: String = video.sources.video_uri(folder.path_join("Film.strm"))
	check(video.open_library(uri,"Film.strm",{},true) and await until(func(): return video._desktop_texture!=null and video.local_uri==uri),"Opens through two of them")
	check(await until(func(): return video.subtitles.requested_track>0),"With the subtitles beside the shortcut")
	check(video._pc_reopen(-1,100,true,{}) and await until(func(): return not video._opening and not video._candidate and video.local_uri==uri),"And again at the same place")
	video.close_video()
	for row in [["loop.strm","loop.strm","STRM_RECURSIVE"],["empty.strm","","STRM_EMPTY"],["gone.strm","nothing.mp4",""]]:
		video.picker_error = ""
		video.open_library(video.sources.video_uri(write.call(row[0],row[1])),row[0],{},true)
		await until(func(): return not video._opening and not video.picker_error.is_empty())
		check(not video.picker_error.is_empty() and (row[2].is_empty() or video.picker_error in [preload("res://scripts/playback_errors.gd").MESSAGES[row[2]],preload("res://scripts/i18n.gd").t(preload("res://scripts/playback_errors.gd").MESSAGES[row[2]])]),row[0]+": "+video.picker_error)
	app.queue_free()
	for i in 4: await process_frame
	print("PCVR_STRM checks=",checks," failures=",failures)
	quit(1 if failures else 0)
