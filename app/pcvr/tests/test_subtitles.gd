extends SceneTree
## Search, private store, both tracks, per-film memory across a restart and save-beside-film.
## The relay runs in this process. Nothing leaves the computer.
const Store := preload("res://pcvr/subtitle_store.gd")
const SRT := "1\n00:00:00,000 --> 00:00:03,900\n%s\n"

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

class Relay:
	var server := TCPServer.new()
	var peers := []
	var paths := []
	var port := 0
	func start() -> bool:
		for candidate in range(47310,47340):
			if server.listen(candidate,"127.0.0.1")==OK:
				port = candidate
				return true
		return false
	func tick() -> void:
		while server.is_connection_available(): peers.append({"peer":server.take_connection(),"data":PackedByteArray()})
		for item in peers.duplicate():
			item.peer.poll()
			var count: int = item.peer.get_available_bytes()
			if count>0: item.data.append_array(item.peer.get_data(count)[1])
			var text: String = item.data.get_string_from_utf8()
			var split := text.find("\r\n\r\n")
			if split<0: continue
			var length := 0
			for line in text.left(split).split("\r\n"):
				if line.to_lower().begins_with("content-length:"): length = int(line.get_slice(":",1))
			if text.length()<split+4+length: continue
			var path := text.get_slice(" ",1)
			paths.append(path)
			var body := answer(path,text.substr(split+4)).to_utf8_buffer()
			item.peer.put_data(("HTTP/1.1 200 OK\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % body.size()).to_utf8_buffer()+body)
			item.peer.disconnect_from_host()
			peers.erase(item)
	func answer(path: String, body: String) -> String:
		if path.begins_with("/api/tmdb/search"):
			return JSON.stringify({"results":[{"id":"603","mediaType":"movie","title":"Fixture Film","releaseYear":1999}]})
		if path.ends_with("/search"):
			var row := func(ref,language): return {"ref":ref,"format":"srt","language":language,"ticket":"t-"+ref,"release":"WEB","machine":false,"hi":false}
			return JSON.stringify({"items":[row.call("first","en"),row.call("second","zh")]})
		return SRT % ("Second line" if body.contains("t-second") else "First line")

var failed := false
var checks := 0
var relay := Relay.new()
var app: Node
var video: Node
var menu: Node
var folder := ProjectSettings.globalize_path("user://subtitle-films")
var film := folder.path_join("Fixture.Film.1999.mp4")
var third := folder.path_join("Third.Film.2002.mp4")
var other := folder.path_join("Other.Film.2001.mp4")

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failed = true
		push_error("PCVR_TEST "+label)

func until(condition: Callable, seconds := 12.0) -> bool:
	var end := Time.get_ticks_msec()+int(seconds*1000)
	while Time.get_ticks_msec()<end:
		relay.tick()
		if condition.call(): return true
		await process_frame
	return false

func boot() -> void:
	app = Harness.new()
	app.settings_path = "user://pcvr-subtitle-tests.cfg"
	root.add_child(app)
	current_scene = app
	video = app.video
	menu = app.player_menu
	video.audio_muted = true

func open(path: String) -> bool:
	if not video.open_local(preload("res://pcvr/files.gd").video_uri(path),path.get_file()): return false
	if not await until(func(): return video._has_desktop_video() and video._layout_basename==path.get_file()): return false
	video.loop_enabled = true
	return await until(func(): return video.subtitle_search.state.get("ready",false))

func ask(data: Dictionary) -> Dictionary:
	var search = video.subtitle_search
	search.request(video.media.session_id,data)
	await until(func(): return str(search.state.get("busy","")).is_empty())
	return search.state

func shown(text: String) -> Callable:
	return func(): return video.caption.visible and video.caption.text==text

func run() -> void:
	var sample := OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(folder)
	# The drive's film of an earlier run still has the first subtitle, which would then rightly stay.
	for name in DirAccess.get_files_at(Store.folder()): DirAccess.remove_absolute(Store.folder().path_join(name))
	for path in [film,other,third]: check(DirAccess.copy_absolute(sample,path)==OK,"Fixture film")
	check(relay.start(),"Relay on this computer")
	Store.relay = "http://127.0.0.1:%d" % relay.port
	boot()
	video.sources.media_file_management_enabled(false)
	check(await open(film),"Film opens and its stored subtitles are listed")
	check(relay.paths.is_empty(),"Listing stays offline")
	menu._state = app._menu_state()
	check(menu._subtitle_groups().any(func(row): return row.group=="search" and row.enabled),"Search entry in the player menu")
	var state: Dictionary = await ask({"action":"titles","query":"Fixture Film","locale":"en-US"})
	check(state.get("titles",[]).size()==1 and state.error.is_empty(),"Titles")
	state = await ask({"action":"search","id":"603","type":"movie","language":"en,zh","title":"Fixture Film","year":1999})
	check(state.get("items",[]).size()==2 and not JSON.stringify(state).contains("t-first"),"Results without tickets")
	state = await ask({"action":"download","ref":"first"})
	var first := str(state.get("saved",""))
	state = await ask({"action":"download","ref":"second"})
	var second := str(state.get("saved",""))
	check(FileAccess.file_exists(Store.path(first)) and FileAccess.file_exists(Store.path(second)) and state.files.size()==2,"Two files in the private store")
	await ask({"action":"select","uri":first})
	check(await until(shown("First line")),"Main subtitle")
	var track: Dictionary = video.subtitle_tracks().filter(func(row): return row.get("source_uri","")==first)[0]
	check(track.language=="en" and track.title.ends_with(".srt") and not track.title.contains(first.get_file().left(20)),"Readable track name")
	check(video.track_memory.lookup(video.local_uri).get("subtitle",{}).get("uri","")==first,"Remembered for this film")
	check(video.dual_subtitles.set_enabled(true),"Second track on")
	await ask({"action":"select","uri":second})
	check(await until(shown("First line\nSecond line")),"Both subtitles")
	await ask({"action":"remove","uri":first})
	check(FileAccess.file_exists(Store.path(first)),"A subtitle on screen is not deleted")
	# Save beside the film. The switch in General decides, and an existing file stays.
	state = await ask({"action":"export","uri":first})
	check(state.error=="export_disabled","File management off")
	video.sources.media_file_management_enabled(true)
	state = await ask({"action":"export","uri":first})
	var beside := folder.path_join(str(state.get("exported","")))
	check(state.error.is_empty() and beside.get_file()=="Fixture.Film.1999.en.srt" and FileAccess.get_file_as_string(beside).contains("First line"),"Saved beside the film")
	var edited := FileAccess.open(beside,FileAccess.WRITE)
	edited.store_string("edited")
	edited.close()
	state = await ask({"action":"export","uri":first})
	check(state.error=="export_exists" and FileAccess.get_file_as_string(beside)=="edited","Existing file kept")
	DirAccess.remove_absolute(beside)
	# A file with the film's name comes on by itself until the viewer decides otherwise.
	var sidecar := FileAccess.open(third.get_basename()+".srt",FileAccess.WRITE)
	sidecar.store_string(SRT % "Beside")
	sidecar.close()
	check(await open(third) and await until(shown("Beside")),"Same-name subtitle loads")
	check(not video.track_memory.lookup(video.local_uri).has("subtitle"),"An automatic choice is not a preference")
	# Another film has its own list and choice.
	check(await open(other) and video.subtitle_search.state.files.is_empty() and video.subtitles.requested_track==0,"Another film starts clean")
	check(await open(film) and await until(shown("First line\nSecond line")),"Both return with the film")
	video.close_video()
	app.queue_free()
	await process_frame
	await process_frame
	boot()
	check(await open(film) and await until(shown("First line\nSecond line")),"Both return after a restart")
	check(video.dual_subtitles.set_enabled(false) and await until(shown("First line")),"Second track off")
	check(video.set_subtitle_track(0),"Main subtitle off")
	state = await ask({"action":"remove","uri":first})
	check(not FileAccess.file_exists(Store.path(first)) and state.files.size()==1,"Deleted")
	check(await open(other) and await open(film),"Reopen")
	await until(func(): return false,1.0)
	check(video.subtitles.requested_track==0 and not video.dual_subtitles.enabled,"Off is remembered too")
	# A changed file in the store is not used.
	var damaged := FileAccess.open(Store.path(second),FileAccess.WRITE)
	damaged.store_string(SRT % "Someone else's text")
	damaged.close()
	await ask({"action":"select","uri":second})
	check(await until(func(): return not video.subtitle_file_error.is_empty()) and video.subtitles.requested_track==0,"Changed file refused")
	check(video.sources.subtitle_storage_bytes(false)>0 and video.sources.subtitle_storage_bytes(true)==-1,"Storage row; not cleared during playback")
	# 115 hidden space: no entry at all.
	var actual: String = video.local_uri
	video.local_uri = "cloud://hidden115-1/film.mp4"
	check(video.pc_subtitle_service()==null,"No search in the hidden space")
	video.local_uri = actual
	relay.server.stop()
	state = await ask({"action":"titles","query":"Fixture Film"})
	check(state.error=="offline","Clear error without a connection")
	video.close_video()
	check(video.sources.subtitle_storage_bytes(true)==0 and not FileAccess.file_exists(Store.path(second)),"Cleared after playback")
	# The companion of a search ends with its film. Nothing deleted comes back from its memory.
	check(relay.server.listen(relay.port,"127.0.0.1")==OK and await open(film),"Same film again")
	check(video.subtitle_search.state.files.is_empty(),"Cleared list")
	await ask({"action":"titles","query":"Fixture Film","locale":"en-US"})
	await ask({"action":"search","id":"603","type":"movie","language":"en,zh","title":"Fixture Film","year":1999})
	state = await ask({"action":"download","ref":"first"})
	check(state.files.size()==1,"Found and stored again")
	video.close_video()
	check(video.sources.subtitle_storage_bytes(true)==0 and await open(film),"Cleared and opened at once")
	check(video.subtitle_search.state.files.is_empty(),"Deleted subtitles are not listed %d"%video.subtitle_search.state.files.size())
	await drive_film(sample)
	await far_off(sample.get_base_dir().path_join("pcvr-timed.mkv"))
	video.close_video()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_TEST checks=",checks," failed=",failed)
	quit(1 if failed else 0)

## Lines inside the film, one every two seconds, moved a minute earlier and back, then later.
func far_off(film: String) -> void:
	check(video.open_library(video.sources.video_uri(film),film.get_file(),{},true) and await until(func(): return video._frame_ready and video.local_uri.ends_with("pcvr-timed.mkv")),"Open the timed film")
	check(video.set_subtitle_track(int(video.subtitle_tracks()[0].id)),"Choose its own lines")
	var says := func() -> bool:
		var place: float = (video._desktop_clock_ms if video._desktop_clock_ms>=0 else video._drawn_pts)/1000.0-video.subtitle_delay
		return video.caption.visible and video.caption.text=="line %d"%(int(place)/2*2)
	check(await until(says),"In time")
	for seconds in [-60.0,-12.5,0.0,4.0]:
		var asked := Time.get_ticks_msec()
		check(video.set_subtitle_delay(seconds) and video.subtitle_delay==seconds and await until(says),"Moved by %s: %s at %d"%[seconds,video.caption.text,video._drawn_pts])
		print("PCVR_FAR delay=",seconds," shown_ms=",Time.get_ticks_msec()-asked," text=",video.caption.text," at=",video._drawn_pts)
	check(video.set_subtitle_delay(-60.0) and await until(says),"A minute earlier once more")
	video.seek_absolute(20000,"exact")
	check(await until(func(): return video.control.in_flight==0 and video._drawn_pts>=20000 and says.call()),"And after a jump: %s at %d"%[video.caption.text,video._drawn_pts])

## A found subtitle goes up to the folder of a drive's film.
func drive_film(sample: String) -> void:
	var drive = load("res://pcvr_tests/test_inference.gd").Drive.new()
	drive.film = FileAccess.get_file_as_bytes(sample)
	video.sources._saved["drive"] = {"id":"drive","kind":"cloud","provider":"webdav","name":"Drive","url":"http://127.0.0.1:%d/dav"%drive.begin(),"username":"u","password":"p"}
	video.sources._cloud.program = preload("res://pcvr/services.gd").program().get_base_dir().path_join("Thru3D-Cloud.exe")
	check(video.open_library("cloud://drive/Films/A%20film.mp4","A film") and await until(func(): return video._has_desktop_video() and video.local_uri.begins_with("cloud://") and video.subtitle_search.state.get("ready",false)),"A drive's film plays")
	video.loop_enabled = true
	await ask({"action":"titles","query":"Fixture Film","locale":"en-US"})
	await ask({"action":"search","id":"603","type":"movie","language":"en,zh","title":"Fixture Film","year":1999})
	var found := str((await ask({"action":"download","ref":"first"})).get("saved",""))
	video.sources.media_file_management_enabled(false)
	check((await ask({"action":"export","uri":found})).error=="export_disabled","File management off for a drive too")
	video.sources.media_file_management_enabled(true)
	var state: Dictionary = await ask({"action":"export","uri":found})
	check(state.error.is_empty() and state.get("exported","")=="A film.en.srt" and str(drive.files.get("/dav/Films/A film.en.srt","")).contains("First line"),
		"Saved beside the drive's film: "+str([state.error,state.get("exported",""),drive.files.keys()]))
	drive.files["/dav/Films/A film.en.srt"] = "edited"
	state = await ask({"action":"export","uri":found})
	check(state.error=="export_exists" and drive.files["/dav/Films/A film.en.srt"]=="edited" and drive.overwritten==0,"An existing file of the drive is kept: "+state.error)
	drive.files.erase("/dav/Films/A film.mp4")
	state = await ask({"action":"export","uri":found})
	check(state.error=="export_changed","The film moved away: "+state.error)
	drive.end()
