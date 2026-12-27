extends SceneTree
# Insta360 originals: which files a list shows, the order they are opened in, and what is said when they
# do not open. Optionally test playback with a folder of your own original recordings.
const Recording := preload("res://pcvr/recording.gd")
const Failure := preload("res://pcvr/open_failure.gd")
const Files := preload("res://pcvr/files.gd")
const FILM := "VID_20010101_120000_00_008.insv"
const OTHER := "VID_20010101_120000_10_008.insv"
const SMALL := "LRV_20010101_120000_11_008.insv"
var checks := 0
var failures := 0

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_RECORDING "+label)

## Opens what [answers] says about a file and the one beside it, and remembers what was asked.
class Reader extends RefCounted:
	var answers := {}
	var asked := []
	var _last := {}
	func prepare_source(file: String,url: String,_headers: String,_audio: int,_gpu: bool,_proxy: String) -> bool:
		var other: Dictionary = get_meta("pcvr_insv_other",{})
		var name := (file if not file.is_empty() else url).get_file()
		var key := name if other.is_empty() else name+"+"+str(other.path if not str(other.path).is_empty() else other.url).get_file()
		asked.append(key)
		var answer: Variant = answers.get(key,"format")
		_last = {} if answer is bool else {"kind":"format"} if answer=="format" else {"kind":"codec","insv":answer}
		return answer is bool
	func get_open_failure() -> Dictionary: return _last
	func supports_gpu() -> bool: return true

## A drive answers one address at a time, and lists its folders a page at a time.
class Drive extends "res://pcvr/cloud.gd":
	var files := []
	var asked := []
	func send(id: int, _op: String, _account: Dictionary, args: Dictionary) -> void:
		var name := Sources.MediaUri.decode_path(str(args.uri).get_file())
		asked.append(name)
		response.emit.call_deferred(id,{"url":"http://127.0.0.1:9/lease/"+name} if name in files else {"error":"Missing"})
	func cancel(_id: int) -> void: pass
	func stop() -> void: pass

func opened(name: String,folder: Array,answers: Dictionary,listed := true) -> Reader:
	var reader := Reader.new()
	reader.answers = answers
	Recording.open(reader,{"file":"D:/film/"+name},name,-1,true,
		func(file: String): return {"file":"D:/film/"+file} if file in folder else {},
		func(): return folder if listed else [])
	return reader

func _initialize() -> void: run.call_deferred()

func run() -> void:
	check(Recording.kind(FILM)==Recording.NAMED and Recording.kind("a.LRV")==Recording.NAMED,"Named recordings")
	check(Recording.kind("vid_20010101_120000_00_008.mp4")==Recording.PERHAPS,"A renamed one")
	check(Recording.kind("film.mp4")==Recording.NONE and Recording.kind("")==Recording.NONE,"Any other film")
	check(Recording.other_lens(FILM)==OTHER and Recording.other_lens(OTHER)==FILM,"The other lens")
	check(Recording.other_lens("VID_20010101_120000_01_008.insv").is_empty() and Recording.other_lens("film.insv").is_empty(),"No other lens")
	check(Recording.second_lens(OTHER) and not Recording.second_lens(FILM),"Which lens is second")
	check(Recording.preview_of(FILM,["x.mp4",SMALL])==SMALL and Recording.preview_of(FILM,["LRV_20010101_120000_11_009.insv"]).is_empty(),"Its preview")
	for case in [
		[[FILM,OTHER,SMALL],[OTHER,SMALL]],
		[[FILM,SMALL],[]], # without the other lens the preview is what plays
		[[OTHER,SMALL],[]],
		[["VID_20010103_120000_00_005.insv","LRV_20010103_120000_01_005.lrv"],["LRV_20010103_120000_01_005.lrv"]],
		[["LRV_20010103_120000_01_005.lrv"],[]],
		[["a.mp4","VID_20010103_120000_00_005.mp4","VID_20010103_120000_10_005.mp4"],[]],
	]:
		var gone: Array = Recording.hidden(case[0]).keys()
		gone.sort()
		case[1].sort()
		check(gone==case[1],"Left out of "+str(case[0])+": "+str(gone))
	var rows := [{"title":FILM,"container":false},{"title":OTHER,"container":false},{"title":SMALL,"container":true}]
	check(Recording.leave_out(rows).map(func(r): return r.title)==[FILM,SMALL],"A folder of that name stays")
	rows = [{"title":"Film.mkv"},{"title":"._Film.mkv"},{"title":"._Lost.mkv"},{"title":"Photos"},{"title":"._Photos","container":true}]
	check(Recording.leave_out(rows).map(func(r): return r.title)==["Film.mkv","._Lost.mkv","Photos","._Photos"],"What macOS leaves beside a film")
	for ext in ["insv","lrv"]:
		check(ext in Files.VIDEO_EXTENSIONS and Files.media_kind("a."+ext.to_upper())=="video","Listed as a film: "+ext)

	var pair := FILM+"+"+OTHER
	check(opened(FILM,[FILM,OTHER],{pair:true}).asked==[pair],"Both files")
	check(opened(OTHER,[FILM,OTHER],{pair:true}).asked==[pair],"The second one opened: the first leads")
	check(opened(FILM,[FILM,OTHER],{FILM:"one_lens",pair:true},false).asked==[FILM,pair],"A folder not listed: the other is asked for when missed")
	check(opened("VID_20010103_120000_00_005.insv",["VID_20010103_120000_00_005.insv"],{"VID_20010103_120000_00_005.insv":true}).asked.size()==1,"Both lenses in one file")
	var alone := opened(FILM,[FILM,SMALL],{FILM:"one_lens",SMALL:true})
	check(alone.asked==[FILM,SMALL] and alone.get_meta("pcvr_insv_preview","")=="lens","The preview when a lens is missing "+str(alone.asked))
	var weak := opened(FILM,[FILM,OTHER,SMALL],{pair:"second_decoder",SMALL:true})
	check(weak.asked==[pair,SMALL] and weak.get_meta("pcvr_insv_preview","")=="decoder","The preview when the second decoder does not start")
	var cut := opened(FILM,[FILM,OTHER,SMALL],{pair:"other_unreadable",SMALL:true})
	check(cut.asked==[pair,pair,SMALL] and cut.get_meta("pcvr_insv_preview","")=="decoder","The other file is there but was not read "+str(cut.asked))
	var lost := opened(FILM,[FILM],{FILM:"one_lens"})
	check(Recording.failure(lost).get("insv")=="one_lens" and not lost.has_meta("pcvr_insv_preview"),"Nothing to play instead")
	var both := opened(FILM,[FILM,SMALL],{FILM:"one_lens",SMALL:"calibration"})
	check(Recording.failure(both).get("insv")=="one_lens","The film's own reason, not the preview's")
	var plain := opened("film.mp4",[],{"film.mp4":true})
	check(plain.asked==["film.mp4"] and not plain.has_meta("pcvr_insv"),"Any other film is not looked into")
	check(opened("VID_20010103_120000_00_005.mp4",[],{"VID_20010103_120000_00_005.mp4":true}).get_meta("pcvr_insv")==Recording.PERHAPS,"A renamed one is")

	for row in [["one_lens","insv_one_lens"],["second_decoder","insv_decoder"],["layout","insv_unsupported"],["calibration","insv_unsupported"]]:
		var told := Failure.report({"kind":"codec","insv":row[0]},"file")
		check(told.reason==row[1] and not Failure.message(told).is_empty(),"What is said about "+row[0])
	check(Failure.report({"kind":"read","insv":"other_unreadable"},"file").reason=="insv_one_lens"
		and Failure.report({"kind":"read","insv":"other_unreadable"},"cloud").reason=="stream_interrupted"
		and Failure.report({"kind":"read","insv":"other_unreadable","status":403},"cloud").reason=="access_denied","The other file refused")
	for row in [["one_lens","osv_unsupported"],["second_decoder","osv_decoder"],["layout","osv_unsupported"],["calibration","osv_unsupported"]]:
		var told := Failure.report({"kind":"codec","insv":row[0],"dji":true},"file")
		check(told.reason==row[1] and Failure.message(told).contains("DJI"),"What is said about a DJI file: "+row[0])
	for reason in ["insv_decoder","osv_decoder"]:
		check(not Failure.message({"reason":reason}).contains("headset"),"No headset in the PC's words")
	const DJI := "CAM_20200101120000_0001_D.OSV"
	var osmo := opened(DJI,[DJI],{DJI:"calibration"})
	check(osmo.asked==[DJI] and Recording.failure(osmo).get("dji",false),"A DJI file has no other lens and no preview to try "+str(osmo.asked))
	check(opened("CAM_20200102120000_0002_D_1.mp4",[],{"CAM_20200102120000_0002_D_1.mp4":true}).get_meta("pcvr_insv")==Recording.PERHAPS,"A renamed DJI file is looked into")

	var web := {"url":"http://nas/films/VID%2020.insv?key=a/b","headers":"H","proxy":""}
	check(Recording.beside_url(web,"VID 20.insv","VID 21.insv").get("url")=="http://nas/films/VID%2021.insv?key=a/b","Beside an address")
	check(Recording.beside_url(web,"other.insv","x").is_empty(),"An address that does not name the film")
	await drives()
	for folder in OS.get_cmdline_user_args():
		if not DirAccess.dir_exists_absolute(folder): continue
		await films(folder)
		await in_player(folder)
	print("PCVR_RECORDING checks=",checks," failures=",failures)
	quit(1 if failures else 0)

func drives() -> void:
	var pair := FILM+"+"+OTHER
	var net := preload("res://pcvr/network.gd").new()
	var drive := Drive.new()
	drive.files = [FILM,OTHER,SMALL]
	net._cloud = drive
	net.catalog = "user://recording-%d.bin"%Time.get_ticks_usec()
	root.add_child(net)
	var id: String = net._id()
	net._saved[id] = {"id":id,"kind":"cloud","provider":"115_client","name":"Drive","mount":"/m"}
	var folder := "cloud://"+id+"/My%20films/"
	var from := func(name: String,answers: Dictionary) -> Array:
		var reader := Reader.new()
		reader.answers = answers
		drive.asked.clear()
		var done := []
		check(net.prepare(folder+name,-1,func(stream): done.append(stream),false,0,reader)>0,"Asked the drive for "+name)
		var until := Time.get_ticks_msec()+15000
		while done.is_empty() and Time.get_ticks_msec()<until: await process_frame
		return [not done.is_empty() and done[0]==reader,reader.asked,drive.asked.duplicate(),net.open_facts]
	var got: Array = await from.call(FILM,{FILM:"one_lens",pair:true})
	check(got[0] and got[1]==[FILM,pair] and got[2]==[FILM,OTHER],"The other lens from a drive "+str(got))
	var rows: Array = [FILM,OTHER,SMALL,"holiday.mp4"].map(func(n): return {"name":n,"id":n,"folder":false,"size":9,"modified":1,"created":1})
	var page: Dictionary = drive.page({"path":"/"+id+"/My films","subtitle":false,"folder_id":"","order":"","orders":[],"fallback":false},
		{"items":rows,"total":4,"offset":0,"page_size":100,"next_offset":-1})
	check(page.entries.map(func(r): return r.title)==[FILM,"holiday.mp4"],"A drive's list "+str(page.entries.map(func(r): return r.title)))
	got = await from.call(FILM,{pair:true})
	check(got[0] and got[1]==[pair],"Both at once when the list has named them "+str(got))
	got = await from.call(FILM,{pair:"second_decoder",SMALL:true})
	check(got[0] and got[1]==[pair,SMALL],"The preview from a drive "+str(got))
	drive.files = [FILM]
	got = await from.call(FILM,{FILM:"one_lens"})
	check(not got[0] and Failure.report(got[3],"cloud").reason=="insv_one_lens","Told what is missing "+str(got))
	drive.files.append("holiday.mp4")
	got = await from.call("holiday.mp4",{"holiday.mp4":true})
	check(got[0] and got[2]==["holiday.mp4"],"Nothing more is asked for any other film "+str(got))
	net.queue_free()
	await process_frame

func films(folder: String) -> void:
	for name in DirAccess.get_files_at(folder):
		if name.get_extension().to_lower() not in ["insv","lrv","osv"]: continue
		var stream = ClassDB.instantiate("VideoStreamFFmpeg")
		var ok := Recording.open_file(stream,folder.path_join(name),-1,stream.supports_gpu())
		check(ok,"Opens "+name+" "+str(Recording.failure(stream)))
		if not ok: continue
		var player := VideoStreamPlayer.new()
		player.stream = stream
		player.volume_db = -80
		root.add_child(player)
		player.play()
		var until := Time.get_ticks_msec()+15000
		var film := {}
		while film.is_empty() and Time.get_ticks_msec()<until:
			await process_frame
			var texture := player.get_video_texture()
			if texture and not texture.has_meta("pcvr_gl"): texture.set_meta("pcvr_gl",RenderingServer.texture_get_native_handle(texture.get_rid()))
			if texture and texture.has_meta("pcvr_pts_ms"): film = Recording.shown(texture,stream)
		var size := Vector2i(player.get_video_texture().get_size()) if player.get_video_texture() else Vector2i.ZERO
		check(film.get("insv",false) and size.x==2*size.y,"A panorama from "+name+" "+str(size))
		print("PCVR_RECORDING film ",size," ",film)
		# The tracks of the two lenses may stop some pictures apart. The film ends all the same.
		var over := [false]
		player.finished.connect(func(): over[0] = true)
		player.stream_position = maxf(0.0,player.get_stream_length()-2.0)
		var from := Time.get_ticks_msec()
		check(await ready_when(func(): return over[0],15000),"Comes to its end: "+name)
		print("PCVR_RECORDING end ms=",Time.get_ticks_msec()-from)
		player.stop()
		player.free()
		await cover(folder.path_join(name),name)

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

func ready_when(test: Callable, ms := 20000) -> bool:
	var until := Time.get_ticks_msec()+ms
	while not test.call() and Time.get_ticks_msec()<until: await process_frame
	return test.call()

## In the player itself: a panorama, and levelled or not while it is paused.
func in_player(folder: String) -> void:
	var name := ""
	for file in DirAccess.get_files_at(folder):
		if file.begins_with("VID") or file.begins_with("vid") or file.begins_with("CAM"):
			name = file
			break
	if name.is_empty(): return
	var app := Harness.new()
	app.settings_path = "user://recording-player-%d.cfg"%Time.get_ticks_usec()
	root.add_child(app)
	current_scene = app
	var v: Node = app.video
	v.audio_muted = true
	v.subtitle_auto_load = false
	check(v.open_local("file://"+folder.path_join(name).replace("\\","/").uri_encode(),name),"The player takes "+name)
	check(await ready_when(func(): return v._drawn_pts>=0),"A picture in the player from "+name)
	check(v.geometry==3 and v.stereo_layout()==0,"360 with one picture "+str([v.geometry,v.stereo_layout()]))
	check(v.insta360_steady and app._menu_state().get("insta360_steady_available",false),"Stabilization is offered")
	v.pause_playback()
	check(await ready_when(func(): return v.media.state=="paused",6000),"Paused")
	for i in 20: await process_frame
	var look := func() -> PackedByteArray:
		var image: Image = v._desktop_texture.get_image()
		if image==null or image.is_empty(): return PackedByteArray()
		image.convert(Image.FORMAT_RGB8)
		image.resize(256,128)
		return image.get_data()
	var level: PackedByteArray = look.call()
	var at: int = v._drawn_pts
	for i in 20: await process_frame
	check(not level.is_empty() and look.call()==level,"A paused picture stands still")
	v.set_insta360_steady(false)
	for i in 20: await process_frame # reading an 8K picture back holds up the frames that bring the next one
	check(await ready_when(func(): return v._drawn_pts>=0 and v.control.in_flight==0,8000),"Drawn again")
	for i in 20: await process_frame
	check(look.call()!=level,"The paused picture follows the switch")
	check(absi(v._drawn_pts-at)<=80 and v.media.state=="paused","And stays where it was "+str([at,v._drawn_pts]))
	print("PCVR_RECORDING player ",name," ",v._desktop_texture.get_size()," pts=",at)
	v.close_video()
	app.queue_free()
	for i in 3: await process_frame

## What a list shows: the camera's own panorama, not one lens's circle.
func cover(path: String,name: String) -> void:
	var maker := preload("res://pcvr/local_thumbnail.gd").new()
	var id := maker.start(JSON.stringify({"uri":"file://"+path.replace("\\","/").uri_encode(),"kind":"video","sample_limit":1}))
	var state := {}
	var until := Time.get_ticks_msec()+8000
	while id>0 and Time.get_ticks_msec()<until:
		state = JSON.parse_string(maker.poll(id))
		if state.get("state")!="reading": break
		await process_frame
	var jpeg := maker.take(id)
	var picture := Image.new()
	check(state.get("state")=="ready" and picture.load_jpg_from_buffer(jpeg)==OK,"A cover for "+name+" "+str(state))
	print("PCVR_RECORDING cover ",picture.get_size()," ",state.get("facts",{}))
	FileAccess.open("user://cover-"+name+".jpg",FileAccess.WRITE).store_buffer(jpeg)
	maker.shutdown()
