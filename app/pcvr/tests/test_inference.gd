extends SceneTree

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

# Exercise the shared LLM request and reply format without contacting a provider.
class FixtureTranslator extends "res://scripts/comic_translation.gd":
	var sent := 0
	func _send(stage: String, _url: String, _headers: PackedStringArray, _method: HTTPClient.Method, body: String = "") -> void:
		_stage = stage
		_sent_at = Time.get_ticks_msec()
		if stage!="llm" or not body.contains("fixture-model"): return
		sent += 1
		var rows := []
		for i in current.size(): rows.append({"id":i+1,"text":"测试译文 "+str(i+1)})
		var message := {"content":JSON.stringify({"lines":rows})}
		var answer := JSON.stringify({"choices":[{"message":message,"finish_reason":"stop"}]}).to_utf8_buffer()
		_reply.call_deferred(HTTPRequest.RESULT_SUCCESS,200,PackedStringArray(),answer,generation,stage)

var errors := 0
var count := 0

func check(ok: bool, label: String) -> void:
	count += 1
	if not ok:
		push_error("PCVR_AI " + label)
		errors += 1

func _initialize() -> void:
	run.call_deferred()

func wait_until(predicate: Callable, duration := 12000) -> bool:
	var end := Time.get_ticks_msec()+duration
	while not predicate.call() and Time.get_ticks_msec()<end: await process_frame
	return predicate.call()

func select_fill(bar: Node) -> bool:
	if not bar.visible: bar.toggle()
	bar._activate(11)
	if not bar._depth_expanded: bar._activate(bar.DEPTH_GROUP)
	for key in bar.choices.targets.keys():
		var option: Dictionary = bar.choices.targets[key]
		if option.get("key")=="depth_render" and option.get("kind")=="open":
			bar._activate(key)
			break
	var picked := false
	for key in bar.choices.targets.keys():
		var option: Dictionary = bar.choices.targets[key]
		if option.get("key")=="depth_render" and option.get("kind")=="choose" and option.get("value")=="fill":
			bar._activate(key)
			picked = true
			break
	if bar.section!=0: bar._activate(bar.SETTINGS_CLOSE)
	return picked

static func different_eyes(tex: Texture2D) -> bool:
	if not tex: return false
	var image := tex.get_image()
	if not image or image.is_empty(): return false
	var w := image.get_width()/2
	var h := image.get_height()
	var left := image.get_region(Rect2i(0,0,w,h))
	var right := image.get_region(Rect2i(w,0,w,h))
	return not left.is_invisible() and not right.is_invisible() and left.get_data()!=right.get_data()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if not "Thru3D-PCVR-Test" in OS.get_user_data_dir():
		quit(2)
		return
	var app := Harness.new()
	app.settings_path = "user://pcvr-ai.cfg"
	root.add_child(app)
	current_scene = app
	var v: Node = app.video
	var bar: Node = app.video_menu
	v.audio_muted = true
	v.default_auto_depth = false
	v.subtitle_auto_load = false
	check(v.open_local("file://"+args[0].replace("\\","/").uri_encode(),"Sample"),"Open fixture")
	check(await wait_until(func(): return v._drawn_pts>=0),"Presentation")
	v.pause_playback()
	check(v.listening.available(),"ASR available")
	v.preview_picture("exposure",0.5)
	check(is_equal_approx(v.color_grade.values().exposure,0.5),"Exposure adjustment")
	v.preview_picture("exposure",0.0)
	var initial_format: Dictionary = v.media.format.duplicate()
	v.media.format.width = initial_format.height*2
	v.set_projection(2)
	v.set_stereo_layout(1)
	v.set_packed_mask(true)
	check(v.packed_mask_on() and v.material.get_shader_parameter("packed_alpha")==true,"Packed fisheye")
	check(v.alpha_enabled,"Its own mask shows")
	check(v.seek_absolute(1000,"exact") and v.alpha_enabled,"Its own mask stays through a jump")
	v.suspend_for_xr(true)
	check(v.alpha_enabled,"And while the headset is off")
	v.suspend_for_xr(false)
	check(await wait_until(func(): return not v.control.in_flight),"The jump ends")
	check(v.alpha_enabled or v.media.format.width!=initial_format.height*2,"And after it")
	v.media.format.width = initial_format.height*2
	v.set_packed_mask(true)
	v.set_stereo_layout(2)
	check(not v.alpha_enabled,"Not in a layout without it")
	v.seek_absolute(0,"exact") # The listening below needs all four seconds.
	check(await wait_until(func(): return not v.control.in_flight),"Back to the start")
	check(not v.packed_mask_on() and not v.material.get_shader_parameter("packed_alpha"),"Clear incompatible mask")
	v.media.format = initial_format
	v.set_stereo_layout(0)
	v.set_projection(0)
	for layout in ["classic","modern"]:
		app.ui_prefs.layout = layout
		bar.refresh()
		check(bar._enabled("depth") and bar._enabled("alpha"),layout+" model buttons")
		bar._activate(bar.PICTURE_OPEN)
		check(bar._adjustment=="picture",layout+" open color controls")
		bar._activate(bar.PICTURE_OPEN)
		check(bar._adjustment!="picture",layout+" close color controls")
		bar._activate(104)
		check(v.alpha_requested,layout+" matte action")
		if not v.alpha_requested: break
		check(await wait_until(func(): return v.alpha_ready() or not v.alpha_requested),"Matte timeout")
		check(v.alpha_ready() and v.material.get_shader_parameter("alpha_enabled")==true,"Matte bound")
		print("PCVR_AI matte ",v.vision.worker.backend)
		if layout=="classic":
			app._on_setting_changed("matte_backend","cpu")
			app._on_setting_changed("matte_model","fast")
			check(await wait_until(func(): return v.alpha_ready() and v.vision.worker.mode=="rvm" and v.vision.worker.backend=="CPU"),"Standard RVM on CPU")
			var size_before: String = app._alpha_profile()
			for side in [512,640,768]:
				var model := "p%d" % side
				app._on_setting_changed("matte_model",model)
				check(await wait_until(func(): return v.alpha_ready() and v.vision.worker.mode==model),"Dedicated "+model+" video")
				check(v.vision.matte_size==side and app._alpha_profile()==size_before,"Fixed size preserves preference")
				check(app._library_settings().alpha_profile=="%dx%d" % [side,side],"Settings show the active size")
			app._on_setting_changed("alpha_profile",size_before)
			check(v.vision.matte_model=="matte","Changing the size exits the fixed model")
			app._on_setting_changed("matte_model","lite")
			app._on_setting_changed("matte_backend","gpu")
			check(await wait_until(func(): return v.alpha_ready() and v.vision.worker.mode=="matte"),"Switch back to lightweight")
		v.set_stereo_layout(1)
		check(not v.set_depth(true),"Stereo must not take mono depth")
		check(await wait_until(func(): return v.alpha_ready() and v.vision.layout==1),"Stereo matte")
		v.set_stereo_layout(0)
		v.set_alpha(false)
		bar.refresh()
		v.depth_sweep = layout=="classic"
		bar._activate(112)
		check(v.depth_requested,layout+" depth action")
		if not v.depth_requested: break
		check(await wait_until(func(): return v.depth_ready() or not v.depth_requested),"Depth timeout")
		check(v.depth_ready() and v.material.get_shader_parameter("depth_enabled")==true,"Depth bound")
		if layout=="classic":
			check(v.vision.sweep.running(),"The 3D picture sweeps in")
			check(await wait_until(func(): return not v.vision.sweep.running()) and v.depth_enabled,"And the flat one is gone after it")
		else: check(not v.vision.sweep.running(),"No sweep where the viewer turned it off")
		print("PCVR_AI depth ",v.vision.worker.backend)
		check(bar._cast_allowed("depth_backend"),layout+" depth execution setting")
		if layout=="classic":
			app._on_setting_changed("depth_backend","cpu")
			check(await wait_until(func(): return v.depth_ready() and v.vision.worker.backend=="CPU"),"Move active depth to CPU")
			app._on_setting_changed("depth_backend","gpu")
			check(await wait_until(func(): return v.depth_ready()),"Restore automatic depth provider")
		if v.depth_ready():
			var map: Image = v.vision.preview.get_image()
			check(map.get_size()==Vector2i(1024,288),"Depth size")
			var bytes := map.get_data()
			var distinct := false
			for b in bytes:
				if absi(b-bytes[0]) > 20:
					distinct = true
					break
			check(distinct,"Depth contrast")
		check(select_fill(bar),layout+" choose fill via playback settings")
		check(v.set_depth_strength(2.5),"Depth 250%")
		check(await wait_until(func(): return v._binding.warped and v.vision.pair.output!=null),"Video layered output")
		check(v.material.get_shader_parameter("stereo_sbs") and not v.material.get_shader_parameter("depth_enabled"),"No second parallax")
		var serial: int = v.vision.pair.serial
		var start_position: int = v._drawn_pts
		v.toggle_play()
		check(await wait_until(func():return v._drawn_pts>start_position+150 and v.vision.pair.serial>serial+2),layout+" moving paired frames")
		v.pause_playback()
		check(different_eyes(v.material.get_shader_parameter("color_texture")),layout+" left and right pixels actually differ")
		var depth_pid := int(v.vision.worker.child.get("pid",0))
		var before_pair: Texture2D = v.vision.pair.output
		check(v.set_alpha(true) and v.depth_ready() and v.vision.pair.output==before_pair,"Mask activation keeps previous depth")
		check(await wait_until(func(): return v.alpha_ready() and v.depth_ready()),"Depth plus matte")
		check(v._binding.warped and v.material.get_shader_parameter("pc_warped_matte") and v.material.get_shader_parameter("alpha_texture")==v.vision.pair.output,"Layered stereo and mask share the same source samples")
		var mixed_serial := int(v.vision.pair.serial)
		v.toggle_play()
		check(await wait_until(func():return v.vision.pair.serial>mixed_serial+3 and v.alpha_ready() and v._binding.warped),"Playing layered stereo with mask")
		v.pause_playback()
		v.set_alpha(false)
		check(v.depth_ready() and v.vision.pair.output==before_pair and not v.alpha_enabled,"Mask release keeps current depth")
		app._on_setting_changed("depth_render","stretch")
		check(await wait_until(func(): return v.depth_ready() and not v._binding.warped and not v.material.get_shader_parameter("pc_warped_matte")),"Return to depth")
		v.toggle_play()
		check(await wait_until(func(): return v.vision.pair.made.has("limited") and v.vision.pair.limited==v.vision.pair.made.limited),"The map comes ready from the model's thread")
		v.pause_playback()
		check(depth_pid>0 and v.vision.worker.child.get("pid",0)==depth_pid,"Mask toggle keeps the same depth worker")
		check(v.set_depth_strength(1.2),"Depth control")
		check(v.seek_absolute(250,"exact"),"Seek while model active")
		# The old picture and its own depth stay up briefly, marked as old.
		check(v.vision.held and v.vision.last==-1,"Old map is only held")
		check(await wait_until(func(): return v.depth_ready() and not v.vision.held),"Restore after seek")
		check(v.set_chroma_key(true) and v.chroma_active() and not v.depth_requested,"Key suspends depth")
		check(v.panel.material_override == v.chroma.material_or_null(),"Chroma on display")
		v.set_chroma_preset("green") # a film starts in the colour used last, blue in the second round
		check(v.set_chroma_preset("blue") and v.chroma.material_or_null().get_shader_parameter("chroma_preset")==1,"Blue key")
		check(v.preview_chroma_parameter("chroma_similarity",14.0),"Key preview")
		check(v.set_chroma_key(false) and v.depth_requested and v.panel.material_override==v.material,"Key restores depth")
		v.set_depth(false)
		check(not v.depth_enabled and not v.alpha_enabled,"Model disabled")
	var original_buses := AudioServer.bus_count
	check(v.listening.model!=null and v.listening.packs!=null,"Model management")
	check(v.listening.packs.installed("zh") and not v.listening.packs.remove("zh"),"Bundled Mandarin")
	check(v.listening.set_option("listening_model","moonshine"),"Select built-in")
	check(v.listening.set_option("listening_source","en"),"English")
	if args.has("sense"):
		check(v.listening.set_option("listening_model","sensevoice") and v.listening.backend()=="sensevoice","Select SenseVoice")
	check(v.listening.set_option("listening_enabled",true),"Enable audio")
	v.toggle_play()
	var ok := await wait_until(func(): return v.listening.samples>1000 and v.listening.worker.backend=="CPU")
	print("PCVR_AI audio ",v.listening.worker.backend," samples=",v.listening.samples," playing=",v.requested_play," pts=",v._drawn_pts," epoch=",v.listening.worker.epoch)
	check(ok,"Audio path")
	if args.has("speech"):
		check(await wait_until(func(): return "hello" in v.caption.text.to_lower() or "test" in v.caption.text.to_lower() or "fox" in v.caption.text.to_lower(),10000),"Recognized line in player")
	var diag: Dictionary = v.layout_snapshot()
	check(not diag.subtitles.has("text") and not diag.subtitles.has("cue"),"No caption content in diagnostics")
	check(v.listening.set_option("listening_enabled",false),"Disable audio")
	check(v._desktop_player.volume_db <= -79.0 and v.audio_muted,"Keep muted on detach")
	check(AudioServer.bus_count==original_buses and not v.caption.visible,"Cleanup")
	await check_film(app,args)
	v.close_video()
	app.queue_free()
	await process_frame
	await process_frame
	print("PCVR_INFERENCE checks=",count," errors=",errors)
	quit(1 if errors else 0)

## The same from a shared folder: this computer's own drive share, where it is open to this account.
func check_share(app: Node, tasks: RefCounted, sample: String) -> void:
	var v: Node = app.video
	var folder := ProjectSettings.globalize_path("user://share-film-"+str(Time.get_ticks_usec()))
	DirAccess.make_dir_absolute(folder)
	check(DirAccess.copy_absolute(sample,folder+"/Shared film.mp4")==OK,"Prepare shared fixture")
	var drive := folder.left(1)+"$"
	if DirAccess.open("//localhost/"+drive+folder.substr(2))==null:
		print("PCVR_AI no share to test")
		return
	v.sources._saved["share"] = {"id":"share","kind":"smb","provider":"smb","name":"Share","host":"localhost/"+drive,"user":"","password":""}
	var uri := "smb://share"+folder.substr(2)+"/Shared film.mp4"
	check(not tasks.enqueue_file(uri,"Shared"),"A shared file that no list has shown")
	var listed := {}
	var hear := func(id,body): listed[id] = body
	v.sources.media_list.connect(hear)
	var ticket: int = v.sources.media_smb_browse("share",folder.substr(3))
	check(await wait_until(func(): return listed.has(ticket)),"List the share")
	# The picker goes on to another folder with that one ticked.
	var next: int = v.sources.media_smb_browse("share",folder.get_base_dir().substr(3))
	check(await wait_until(func(): return listed.has(next)) and v.sources._shares.get(uri,{}).is_empty(),"List another folder")
	v.sources.media_list.disconnect(hear)
	var row: Array = JSON.parse_string(listed.get(ticket,"{}")).get("entries",[]).filter(func(r): return r.get("uri","")==uri)
	check(row.size()==1 and app.recent_menu.file_actions.subtitle_film(row[0]),"Offered in the picker")
	check(tasks.enqueue_file(uri,"Shared"),"Enqueue a shared film")
	var job: Dictionary = tasks.jobs.back()
	check(job.uri==uri and await wait_until(func(): return job.state in ["complete","error"],20000) and job.state=="complete","Shared film "+job.state+" "+str(job.get("reason","")))
	check("hello" in str(tasks._load_cues(job)).to_lower(),"Recognized shared film")
	v.sources.media_file_management_enabled(true)
	tasks.command({"operation":"save","id":job.id})
	check(await wait_until(func(): return not job.get("saving",false)) and job.save_error=="" and FileAccess.file_exists(folder+"/Shared film.en.srt"),"Save beside a shared film "+str(job.get("save_error")))
	v.sources.media_file_management_enabled(false)
	var cached: String = tasks._cache(job)
	check("film-net-" in cached and FileAccess.file_exists(cached),"Kept apart from local ones")
	var before: int = tasks.jobs.size()
	app._clear_file_settings(true)
	check(not FileAccess.file_exists(cached) and tasks.jobs.size()==before-1,"Cleared with the network ones")
	v.sources._saved.erase("share")

## A drive on this PC that answers ranges, asks for its password and is away for a moment.
class Drive extends RefCounted:
	var film := PackedByteArray()
	var listener := TCPServer.new()
	var thread := Thread.new()
	var stop := false
	var refuse := 0
	var asked := 0
	var refused := 0
	func begin() -> int:
		listener.listen(0,"127.0.0.1")
		thread.start(_serve)
		return listener.get_local_port()
	func end() -> void:
		stop = true
		thread.wait_to_finish()
	func _serve() -> void:
		var peers := []
		while not stop:
			while listener.is_connection_available(): peers.append([listener.take_connection(),""])
			for row in peers.duplicate():
				row[0].poll()
				if row[0].get_status()!=StreamPeerTCP.STATUS_CONNECTED:
					peers.erase(row)
					continue
				if row[0].get_available_bytes()>0: row[1] += row[0].get_utf8_string(row[0].get_available_bytes())
				if not row[1].contains("\r\n\r\n"): continue
				var size := RegEx.create_from_string("(?i)\r\ncontent-length: (\\d+)").search(row[1])
				if size and row[1].get_slice("\r\n\r\n",1).to_utf8_buffer().size()<int(size.get_string(1)): continue
				_answer(row[0],row[1])
				row[0].disconnect_from_host()
				peers.erase(row)
			OS.delay_msec(2)
	var files := {"/dav/Films/A film.mp4":null}
	func _reply(peer: StreamPeerTCP,status: String,body := "") -> void:
		peer.put_data(("HTTP/1.1 %s\r\nContent-Type: application/xml\r\nETag: \"1\"\r\nContent-Length: %d\r\nConnection: close\r\n\r\n"%[status,body.to_utf8_buffer().size()]).to_utf8_buffer())
		peer.put_data(body.to_utf8_buffer())
	func _row(path: String) -> String:
		var folder: bool = not files.has(path)
		return "<D:response><D:href>%s</D:href><D:propstat><D:prop><D:displayname>%s</D:displayname>%s<D:getetag>\"1\"</D:getetag><D:getlastmodified>Mon, 12 Oct 2026 10:00:00 GMT</D:getlastmodified></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response>"%[
			"/".join(Array(path.split("/")).map(func(part): return part.uri_encode()))+("/" if folder else ""),path.get_file(),"<D:resourcetype><D:collection/></D:resourcetype>" if folder else
			"<D:resourcetype/><D:getcontentlength>%d</D:getcontentlength>"%(film.size() if files[path]==null else files[path].to_utf8_buffer().size())]
	## The parts of WebDAV that a drive needs to take a file.
	func _dav(peer: StreamPeerTCP,request: String) -> bool:
		var verb := request.get_slice(" ",0)
		var path := request.get_slice(" ",1).uri_decode().trim_suffix("/")
		if verb in ["PROPFIND","PUT","OPTIONS","MOVE","DELETE"] and not request.contains("Authorization: Basic "):
			peer.put_data("HTTP/1.1 401 Unauthorized\r\nWWW-Authenticate: Basic realm=\"drive\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_utf8_buffer())
			return true
		if verb=="PROPFIND":
			var known: bool = files.has(path) or files.keys().any(func(name): return name.begins_with(path+"/"))
			if not known:
				_reply(peer,"404 Not Found")
				return true
			var rows := _row(path)
			if request.to_lower().contains("\r\ndepth: 1"):
				var seen := {}
				for name: String in files:
					if name.begins_with(path+"/"): seen[path+"/"+name.trim_prefix(path+"/").get_slice("/",0)] = true
				for name in seen: rows += _row(name)
			_reply(peer,"207 Multi-Status",'<?xml version="1.0"?><D:multistatus xmlns:D="DAV:">'+rows+"</D:multistatus>")
		elif verb=="PUT":
			var taken := files.has(path)
			if taken: overwritten += 1
			files[path] = request.get_slice("\r\n\r\n",1)
			_reply(peer,"201 Created")
		elif verb=="MOVE":
			var there := RegEx.create_from_string("(?i)\r\ndestination: https?://[^/]+([^\r]+)").search(request).get_string(1).uri_decode()
			if files.has(there): _reply(peer,"412 Precondition Failed")
			else:
				files[there] = files[path]
				files.erase(path)
				_reply(peer,"201 Created")
		elif verb=="DELETE": _reply(peer,"204 No Content" if files.erase(path) else "404 Not Found")
		elif verb=="OPTIONS": _reply(peer,"200 OK")
		else: return false
		return true
	var overwritten := 0
	func _answer(peer: StreamPeerTCP,request: String) -> void:
		if _dav(peer,request): return
		if not files.has(request.get_slice(" ",1).uri_decode()):
			_reply(peer,"404 Not Found")
			return
		asked += 1
		var range := RegEx.create_from_string("(?i)range: bytes=(\\d+)-(\\d*)").search(request)
		var from := int(range.get_string(1)) if range else 0
		var last := mini(film.size()-1,int(range.get_string(2)) if range and not range.get_string(2).is_empty() else film.size()-1)
		if refuse>0 and asked>2 or not request.contains("Authorization: Basic "):
			refuse -= 1
			refused += 1
			peer.put_data("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".to_utf8_buffer())
			return
		var body := film.slice(from,last+1)
		peer.put_data(("HTTP/1.1 206 Partial Content\r\nContent-Range: bytes %d-%d/%d\r\nContent-Length: %d\r\nConnection: close\r\n\r\n"%[from,last,film.size(),body.size()]).to_utf8_buffer())
		peer.put_data(body)

func check_drive(app: Node, tasks: RefCounted, sample: String) -> void:
	var v: Node = app.video
	var drive := Drive.new()
	drive.film = FileAccess.get_file_as_bytes(sample)
	drive.refuse = 4
	var port := drive.begin()
	v.sources._saved["drive"] = {"id":"drive","kind":"cloud","provider":"webdav","name":"Drive","url":"http://127.0.0.1:%d/dav"%port,"username":"u","password":"p"}
	var uri := "cloud://drive/Films/A%20film.mp4"
	check(app.recent_menu.file_actions.subtitle_film({"kind":"video","uri":uri}),"A drive's film is offered")
	check(tasks.enqueue_file(uri,"Drive"),"Enqueue a drive's film")
	var job: Dictionary = tasks.jobs.back()
	check(job.uri==uri and await wait_until(func(): return job.state in ["complete","error"],30000) and job.state=="complete","Drive film "+job.state+" "+str(job.get("reason","")))
	check("hello" in str(tasks._load_cues(job)).to_lower() and drive.refused>=3,"Recognized over the network, across a refusal "+str([drive.asked,drive.refused]))
	check(job.savable and "film-net-" in tasks._cache(job),"Can be saved beside it, kept with the network ones")
	var save := func() -> String:
		tasks.command({"operation":"save","id":job.id})
		if not await wait_until(func(): return not job.get("saving",false),20000): return "timeout"
		return job.save_error
	v.sources.media_file_management_enabled(false)
	check(await save.call()=="export_disabled","Not while files may not be changed")
	v.sources.media_file_management_enabled(true)
	v.sources._cloud.program = preload("res://pcvr/services.gd").program().get_base_dir().path_join("Thru3D-Cloud.exe")
	var first: String = "/dav/Films/A film."+job.language+".srt"
	check(await save.call()=="" and "hello" in str(drive.files.get(first,"")).to_lower() and job.saved==first.get_file(),"Saved beside the drive's film: "+str([job.save_error,drive.files.keys()]))
	check(await save.call()=="" and drive.files.size()==2,"The same text is not saved twice")
	drive.files[first] = "someone else's"
	job.exports = {}
	check(await save.call()=="" and drive.files.size()==3 and drive.files[first]=="someone else's" and drive.overwritten==0,"A name that is taken stays; the new file has the time in its name: "+str(drive.files.keys()))
	check(RegEx.create_from_string("^A film\\.\\d{8}-\\d{6}\\."+job.language+"\\.srt$").search(job.saved)!=null,"Dated name "+job.saved)
	drive.files["/dav/Films/Another film.mp4"] = null
	drive.files.erase("/dav/Films/A film.mp4")
	job.exports = {}
	check(await save.call()=="export_changed","The film is no longer there: "+job.save_error)
	v.sources.media_file_management_enabled(false)
	# Gone from where it was listed. Its card says so, and the picker starts at the drive again.
	v.sources._saved.moved = v.sources._saved.drive.merged({"id":"moved","url":"http://localhost:%d/dav"%port},true)
	check(tasks.enqueue_file("cloud://moved/Films/Moved.mp4","Moved"),"Enqueue one that was moved")
	var moved: Dictionary = tasks.jobs.back()
	check(await wait_until(func(): return moved.state=="error",30000) and moved.reason=="not_found" and tasks.report.get("add_error")=="not_found","Moved film "+moved.state+" "+str(moved.get("reason","")))
	check(app.recent_menu.film_picker_mode==false and app.recent_menu._film_moved(),"The picker is told")
	var words: String = preload("res://scripts/subtitle_tasks.gd").caption(moved)
	check(words==preload("res://scripts/i18n.gd").t("The video is no longer where it was"),"Its card says why: "+words)
	drive.end()
	v.sources._saved.gone = v.sources._saved.drive.merged({"id":"gone","url":"http://127.0.0.1:9/dav"},true)
	check(tasks.enqueue_file("cloud://gone/film.mp4","Gone"),"Enqueue one out of reach")
	var lost: Dictionary = tasks.jobs.back()
	check(await wait_until(func(): return lost.state=="error",30000) and lost.reason=="source_unavailable","Says so when the drive is gone "+lost.state+" "+str(lost.get("reason","")))
	check(not tasks.report.has("add_error"),"Adding another clears it")
	for row in [job,lost,moved]: tasks.command({"operation":"remove","id":row.id})
	app._clear_file_settings(true)
	check(not FileAccess.file_exists(tasks._cache(job)),"Cleared with the network ones")
	for id in ["drive","gone","moved"]: v.sources._saved.erase(id)

## "Pause all" pauses the films that are there. One added afterwards still runs.
func check_pause(tasks: RefCounted, sample: String) -> void:
	var made := []
	for i in 2:
		var copy := ProjectSettings.globalize_path("user://pcvr-pause-test-%d-%d.mp4"%[Time.get_ticks_usec(),i])
		check(DirAccess.copy_absolute(sample,copy)==OK,"Prepare pause fixture")
		check(tasks.enqueue_file("file://"+copy.uri_encode(),"Pause %d"%i),"Enqueue %d"%i)
		made.append(tasks.jobs.back())
		if i==1: break
		check(await wait_until(func(): return made[0].state!="queued",5000),"First one begins")
		made[0].reason = "playback_priority"
		tasks.command({"operation":"pause_all"})
		check(made[0].state=="paused" and made[0].reason=="" and tasks.report.paused,"Each film is paused by itself "+str([made[0].state,made[0].reason]))
	check(not tasks.report.paused,"Not all of them any more")
	check(await wait_until(func(): return made[1].state in ["complete","error"],20000) and made[1].state=="complete" and made[0].state=="paused","The later one runs, the first waits "+str(made.map(func(job): return job.state)))
	check(await wait_until(func(): return tasks.report.paused,1000),"What is left is paused")
	tasks.command({"operation":"resume_all"})
	check(await wait_until(func(): return made[0].state in ["complete","error"],20000) and made[0].state=="complete" and not tasks.report.paused,"Resume all "+made[0].state)
	var count: int = tasks.jobs.size()
	while tasks.jobs.size()<64: tasks.jobs.append(made[0])
	check(not tasks.enqueue_file("file://"+sample.uri_encode(),"Full") and tasks.report.add_error=="queue_full","A full queue says so")
	tasks.jobs.resize(count)
	tasks.report.erase("add_error")
	for job in made:
		tasks.command({"operation":"remove","id":job.id})
		DirAccess.remove_absolute(job.uri.trim_prefix("file://").uri_decode())

func check_film(app: Node, args: PackedStringArray) -> void:
	var library: Node = app.recent_menu
	var tasks: RefCounted = app.subtitle_tasks
	var v: Node = app.video
	v.pause_playback()
	for layout in ["classic","modern"]:
		app.ui_prefs.layout = layout
		library.section = library.Section.TOOLBOX
		library._load_section()
		var slot: int = library.ToolCards.ITEMS.find_custom(func(t):return t.kind=="translation")
		check(slot>=0,layout+" find subtitle card by action")
		if slot>=0: library._activate(library.ToolCards.BASE+slot)
		check(library.translation_settings.opened and library.translation_settings.home.supported(),layout+" subtitle toolbox")
		library.begin_film_picker()
		check(library._picker_sections()==[library.Section.LOCAL,library.Section.SMB,library.Section.CLOUD],"Film selector")
		library.finish_film_picker()
		library.translation_settings.leave()
	check(tasks.supported(),"Film engine")
	tasks.mode = "original"
	check(not tasks.enqueue_file("cloud://hidden115-private/item","Private"),"No private source")
	check(tasks.enqueue(),"Generate from playback")
	if tasks.jobs.is_empty(): return
	var job: Dictionary = tasks.jobs[0]
	tasks.command({"operation":"pause","id":job.id})
	check(job.state=="paused","Task pause")
	tasks.command({"operation":"resume","id":job.id})
	check(await wait_until(func(): return job.state in ["complete","error"],20000),"Task finished")
	check(job.state==("complete" if args.has("speech") else "error"),"Film result "+job.state+" "+str(job.get("reason","")))
	if job.state=="complete":
		var rows: Array = tasks._load_cues(job)
		check(rows.size()>0 and "hello" in str(rows).to_lower(),"Recognized film")
		tasks.command({"operation":"attach","id":job.id})
		check(await wait_until(func(): return tasks.attaching.is_empty() and v._captions.tracks.size()>0,3000),"Use cached film subtitles")
		var restored = preload("res://pcvr/film_tasks.gd").new(v)
		restored.load_settings(app.settings)
		check(not restored.jobs.is_empty() and restored.jobs[0].state=="complete","Restore finished jobs")
		restored.shutdown()
		# Export only to a disposable copy of the fixture, never to a supplied video.
		var copy := ProjectSettings.globalize_path("user://pcvr-film-test-"+str(Time.get_ticks_usec())+".mp4")
		check(DirAccess.copy_absolute(args[0],copy)==OK,"Prepare export fixture")
		var uri := "file://"+copy.uri_encode()
		check(tasks.enqueue_file(uri,"Export"),"Enqueue picker result")
		var picked: Dictionary = tasks.jobs.back()
		if picked.id!=job.id:
			check(await wait_until(func(): return picked.state=="complete",20000),"Picker completed")
			v.sources.media_file_management_enabled(false)
			tasks.command({"operation":"save","id":picked.id})
			check(picked.get("save_error")=="export_disabled","Management gate")
			v.sources.media_file_management_enabled(true)
			tasks.command({"operation":"save","id":picked.id})
			var out := copy.get_basename()+".en.srt"
			check(FileAccess.file_exists(out) and "hello" in FileAccess.get_file_as_string(out).to_lower(),"Save SRT")
			var digest := FileAccess.get_sha256(out)
			tasks.command({"operation":"save","id":picked.id})
			check(picked.get("save_error")=="" and digest==FileAccess.get_sha256(out),"Reuse own SRT")
			picked.erase("exports")
			tasks.command({"operation":"save","id":picked.id})
			check(picked.get("save_error")=="export_exists" and digest==FileAccess.get_sha256(out),"Keep existing SRT")
			# Preserve existing files and remember the actual retranslated name.
			picked.target = "zh"
			var translated_rows := rows.duplicate(true)
			for line in translated_rows: line.translation = "初版"
			tasks.transient[picked.id] = translated_rows
			picked.exports = {"en":tasks.storage.file_stamp(out)}
			tasks.command({"operation":"save","id":picked.id})
			check(picked.save_error=="","Export pair")
			for line in translated_rows: line.translation = "新版"
			tasks.command({"operation":"save","id":picked.id})
			var revised := str(picked.get("saved",""))
			check(picked.save_error=="" and "-zh.srt" in revised,"Separate retranslation")
			tasks.command({"operation":"save","id":picked.id})
			check(picked.save_error=="" and picked.saved==revised,"Same retranslation stored once")
			v.sources.media_file_management_enabled(false)
			tasks.command({"operation":"remove","id":picked.id})
		await check_pause(tasks,args[0])
		await check_share(app,tasks,args[0])
		await check_drive(app,tasks,args[0])
		await check_translation(v,tasks,job,rows)
	tasks.command({"operation":"remove","id":job.id})
	check(tasks.jobs.is_empty(),"Clear job list")
	if job.state=="complete":
		var cached: String = tasks._cache(job)
		check(FileAccess.file_exists(cached),"Keep cache after removing task")
		app._clear_file_settings(true)
		check(FileAccess.file_exists(cached),"Network-only cleanup preserves local captions")
		app._clear_file_settings(false)
		check(not FileAccess.file_exists(cached) and not FileAccess.file_exists(tasks.INDEX),"Clear orphaned captions and jobs")

func check_translation(v: Node,tasks: RefCounted,job: Dictionary,rows: Array) -> void:
	const Service := preload("res://scripts/translation_service.gd")
	var sample := "pcvr-test-only-key"
	check(v.sources.translation_key_save(sample) and v.sources.translation_key_load()==sample,"Windows protected keys")
	check(not FileAccess.get_file_as_bytes(v.sources.TRANSLATION_KEYS).hex_encode().contains(sample.to_utf8_buffer().hex_encode()),"Encrypted data")
	check(v.sources.translation_key_save("") and v.sources.translation_key_load().is_empty(),"Forget test key")
	check(Service.accept_test({"provider":"ollama","model":"fixture-model","base_url":"http://127.0.0.1:11434/v1"},""),"Set test translator")
	var client := FixtureTranslator.new(v,false)
	client.llm_allowed = true
	client.use = "film"
	tasks.translator = client
	var translated := job.duplicate(true)
	translated.target = "zh-Hans"
	translated.id = tasks._id(translated)
	translated.persistent = false
	var repeated := rows.duplicate(true)
	while repeated.size()<27:
		var row: Dictionary = rows[repeated.size()%rows.size()].duplicate()
		row.a = int(repeated.back().b) + 1000
		row.b = row.a + 2000
		repeated.append(row)
	tasks.transient[translated.id] = repeated
	tasks.jobs.append(translated)
	for i in 2:
		tasks.command({"operation":"retranslate","id":translated.id})
		check(await wait_until(func(): return translated.state=="complete",8000),"Translate film")
		check(client.sent==i+1 and "测试译文" in tasks._srt(tasks._load_cues(translated),true),"Store translated cues")
		check(tasks._load_cues(translated).size()==repeated.size(),"Retain every occurrence with a distinct timestamp")
		if translated.state!="complete": break
	tasks.command({"operation":"remove","id":translated.id})
	Service.apply({"mode":"microsoft"})
