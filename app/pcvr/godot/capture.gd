extends RefCounted
## Bridge for the common VideoCapture controller. Each request owns a separate
## process, a checked local source, and a new output in the folder for them.
const Host := preload("res://pcvr/services.gd")
const Worker := preload("res://pcvr/inference.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
const CANNOT_CUT := "This film cannot be cut to one eye" # as eye_cut.h says it
var owner: Node
var storage: Object
var stamp := ""
var path := ""
var seq := 0
var jobs := {}
var _namer: RefCounted # answers for the naming page while that is open
var _no_names := false

func bind(player: Node) -> void:
	owner = player
	stamp = ""
	path = ""
	if not owner.local_uri.begins_with("file://") or not ClassDB.class_exists("PcvrStorage"): return
	var value := str(owner._local_path(owner.local_uri)).replace("\\","/")
	if value.length()<4 or value.substr(1,2)!=":/" or value.substr(2).contains(":"): return
	if not storage: storage = ClassDB.instantiate("PcvrStorage")
	stamp = storage.file_stamp(value)
	path = value

func original_capture_supported() -> bool:
	if not is_instance_valid(owner) or not Worker.available(): return false
	if str(owner.local_uri).get_slice("://",0) not in ["file","smb","dlna","cloud","medialib"]: return false
	if owner._dvd or owner.cast_token>0 or owner._web_handoff or owner._suspended or owner.pip.active(): return false
	if not Privacy.cache_allowed(owner.local_uri) or not Privacy.persist_allowed(owner.local_uri): return false
	if owner._bookmark_metadata.get("from_favorites",false): return false
	if owner.sources and not owner.sources._active_private.is_empty(): return false
	return owner._has_desktop_video()

## One eye, or the view ahead. A matter of this program, not of the film that is open: the settings ask as well.
func original_capture_views_supported() -> bool: return Worker.available()

func can_record() -> bool:
	return stamp.length()==56 and original_capture_supported()

func current_frame() -> Dictionary:
	if not original_capture_supported() or owner._waiting_audio or not owner._frame_ready or owner._candidate or owner.control.in_flight or owner.control.pending or owner._drawn_pts<0: return {}
	return {"position_ms":owner._drawn_pts}

func _views() -> String:
	return str(preload("res://pcvr/two_views.gd").found(owner).get("kind",""))

## A film with its eyes in two streams or layers gives a file one of them, and only that one. On show it has both side
## by side, so a picture of one eye is cut from there.
static func _eyes(req: Dictionary,views: String) -> void:
	if req.has("view"): req.view.apart = req.kind!="screenshot" and not views.is_empty()

func original_capture_request(json: String) -> int:
	var req: Variant = JSON.parse_string(json)
	if not req is Dictionary or not original_capture_supported() or jobs.size()>=2: return 0
	if req.get("kind") not in ["screenshot","clip","live_clip"] or req.get("uri")!=owner.local_uri or req.has("pip"): return 0
	if req.has("audio_title"): return 0
	var views := _views()
	var snapshot_only: bool = not can_record() or (req.kind=="screenshot" and req.has("view") and not views.is_empty())
	_eyes(req,views)
	if not snapshot_only and storage.file_stamp(path)!=stamp: return 0
	if snapshot_only and (req.kind!="screenshot" or current_frame().is_empty()): return 0
	var live: bool = req.kind=="live_clip"
	var picture: bool = req.kind=="screenshot"
	if live:
		if int(req.session_id)!=owner.media.session_id: return 0
		# The recorder reads the film alone, not the sound beside it.
		if int(owner.media.playback.details.get("audio_track_id",0))>=preload("res://pcvr/sidecars.gd").SOUND: return 0
		req.audio_index = int(owner.media.playback.details.get("audio_track_id",0))-1
	seq += 1
	var job := {"request":req,"picture":picture,"path":path,"stamp":stamp,"live":live,
		"last":int(req.get("start_us",0)),"result":{},"host":Host.new(),"worker":Worker.new(),
		# Asked now: a recording can end because another film has begun.
		"views":views,"size":owner._desktop_texture.get_size() if owner._desktop_texture else Vector2.ZERO}
	if snapshot_only:
		if not owner._desktop_texture: return 0
		var image: Image = owner._desktop_texture.get_image()
		if not image or image.is_empty(): return 0
		job.session = owner._desktop_session
		job.image = image # The thread does not hold it, and without it there is nothing left to pack.
		job.size = Vector2(image.get_size())
		if not req.has("view"):
			job.png = Thread.new()
			if job.png.start(image.save_png_to_buffer)!=OK: return 0
	job.worker.film = true
	jobs[seq] = job
	if not live: _prepare(job)
	return seq

func original_capture_clock(id: int,position: int,_playing: bool) -> void:
	if jobs.has(id) and jobs[id].live: jobs[id].last = maxi(position,jobs[id].last)

func original_capture_stop(id: int,end: int) -> bool:
	if not jobs.has(id) or not jobs[id].live: return false
	var job: Dictionary = jobs[id]
	job.live = false
	job.request.end_us = maxi(end,job.last)
	_prepare(job)
	return true

## What the naming page shows, from the same code that names the files. Starting that program takes a moment, so the
## first question is left with it and names_ready tells when to ask again; an answer after that takes a millisecond.
func original_capture_names(json: String) -> String:
	if _no_names: return "{}"
	if not _namer: _namer = Host.new()
	var asked: Variant = JSON.parse_string(json)
	if asked is Dictionary and is_instance_valid(owner):
		for req in asked.values(): _eyes(req,_views())
		json = JSON.stringify(asked)
	var ask := {"op":"capture_names","json":json}
	if _namer.running() and not _namer.thread:
		var told := str(_namer.send(ask).get("names","{}"))
		_no_names = not _namer.running()
		return told
	if not _namer.thread and not _namer.begin(ask,10000): _no_names = true
	return "{}"

func names_ready(shown: bool) -> bool:
	if not shown:
		if _namer: _namer.close()
		_namer = null
		_no_names = false
		return false
	if not _namer or not _namer.thread or _namer.thread.is_alive(): return false
	_no_names = _namer.poll().is_empty()
	return not _no_names

static func _fail(job: Dictionary,why := "Capture save failed") -> void:
	job.result = {"state":"error","error":why}

func _prepare(job: Dictionary) -> void:
	var q: Dictionary = job.request
	if not job.picture and int(q.end_us)<=int(q.start_us):
		_fail(job,"Recording is too short")
		return
	# A film with its eyes in two streams or layers gives one of them to a file; what is on show has both, side by side.
	if job.has("image"): q.erase("packing")
	var args := {"op":"capture","request":q,"folder":folder(),"home":Worker.data_dir(),"size":[int(job.size.x),int(job.size.y)],
		"one_eye":not job.has("image") and not job.views.is_empty() and (job.picture or job.views!="fs3d")}
	if not job.host.begin(args): _fail(job)

func _launch(job: Dictionary,layout: Dictionary) -> void:
	if job.has("png"):
		job.layout = layout
		return
	if layout.is_empty() or not _still_there(job):
		_fail(job)
		return
	var q: Dictionary = job.request
	for told in ["both_eyes","other_eye"]:
		if layout.get(told,false): job[told] = true
	if layout.has("exists"):
		job.result = {"state":"exists","name":layout.exists,"directory":Worker.data_dir() if layout.get("older",false) else folder()}
		return
	job.record = str(layout.get("record",""))
	var data := StreamPeerBuffer.new()
	data.put_data(Crypto.new().generate_random_bytes(16).hex_encode().to_ascii_buffer())
	data.put_64(int(q.get("position_us",q.get("start_us",0))))
	data.put_64(int(q.get("end_us",0)))
	data.put_32(int(q.get("audio_index",-1)))
	for field in [str(layout.mode).to_utf8_buffer(), Marshalls.base64_to_raw(layout.chunk) if job.picture else PackedByteArray(), str(layout.get("base","")).to_utf8_buffer()]:
		data.put_u32(field.size())
		data.put_data(field)
	var look: Array = layout.get("look",[])
	for value in layout.get("cut",[-1,0,0])+(layout.lens+layout.size if look.size()==16 else [0,0,0,0])+[int(job.size.x),int(job.size.y),0 if q.get("unmarked",false) else 1]: data.put_32(int(value))
	for i in 16: data.put_float(float(look[i]) if look.size()==16 else 0.0)
	var image: Image = job.get("image")
	if image:
		job.erase("image")
		job.shown = true
	else: data.put_data((str(job.stamp)+str(job.path)).to_utf8_buffer())
	if not job.worker.send("shown" if image else "picture" if job.picture else "clip",data.data_array,0,0,false,image): _fail(job)

## What is being saved is still what was asked for: the same file, or for a picture on show the same film.
func _still_there(job: Dictionary) -> bool:
	if job.has("image") or job.has("shown"): return original_capture_supported() and owner._desktop_session==job.session and owner.local_uri==job.request.uri
	return storage.file_stamp(job.path)==job.stamp

func original_capture_status(id: int) -> String:
	if not jobs.has(id): return '{"state":"error"}'
	var job: Dictionary = jobs[id]
	if job.live: return '{"state":"recording"}'
	if job.host.thread:
		var result: Variant = job.host.poll()
		if result==null: return '{"state":"saving"}'
		job.host.close()
		if job.result.is_empty(): _launch(job,result)
	if job.has("png"):
		if job.png.is_alive(): return '{"state":"saving"}'
		var png: PackedByteArray = job.png.wait_to_finish()
		if job.result.is_empty():
			_fail(job)
			if png.size()>33 and job.get("layout",{}).has("base") and original_capture_supported() and owner._desktop_session==job.session and owner.local_uri==job.request.uri:
				var name := str(job.layout.base)+".png"
				var dest := folder().path_join(name)
				DirAccess.make_dir_absolute(folder())
				var output := FileAccess.open(dest,FileAccess.WRITE) if not FileAccess.file_exists(dest) else null
				if output:
					var ok := output.store_buffer(png.slice(0,33)) and output.store_buffer(Marshalls.base64_to_raw(job.layout.chunk)) and output.store_buffer(png.slice(33))
					output.flush()
					ok = ok and output.get_error()==OK
					output.close()
					if ok: job.result = {"state":"saved","kind":"screenshot","name":name,"directory":folder(),"uri":"file://"+dest.uri_encode()}
					else: DirAccess.remove_absolute(dest)
	if job.worker.busy():
		var reply: Dictionary = job.worker.poll()
		if reply.is_empty(): return '{"state":"saving"}'
		if reply.has("commit") and not job.get("publishing",false):
			if _still_there(job) and Privacy.cache_allowed(job.request.uri) and Privacy.persist_allowed(job.request.uri):
				job.publishing = true
				if job.worker.send(job.worker.mode,PackedByteArray(),0x50434f4b,0): return '{"state":"saving","progress":99}'
		job.worker.stop()
		_fail(job)
		if reply.has("data"):
			var report: Variant = JSON.parse_string(reply.data.get_string_from_utf8())
			if report is Dictionary and report.get("error")==CANNOT_CUT and job.request.has("view"):
				# This codec has no cropping of its own. A recording is never lost to this choice: it is kept whole.
				job.request.erase("view")
				job.both_eyes = true
				job.result = {}
				_prepare(job)
				return '{"state":"saving"}'
			if report is Dictionary and report.get("state") in ["saved","error"]:
				job.result = report
				if report.state=="saved":
					report.directory = folder()
					report.kind = "screenshot" if job.picture else "clip"
					report.uri = "file://"+report.directory.path_join(report.name).uri_encode()
					# By the viewer's own rule a loop is known again from a record. The clip is safe either way.
					if not job.get("record","").is_empty() and job.host.begin({"op":"capture_saved","home":Worker.data_dir(),"record":job.record,"name":report.name},5000):
						return '{"state":"saving","progress":99}'
	jobs.erase(id)
	if job.result.get("state") in ["saved","exists"]:
		for told in ["both_eyes","other_eye"]:
			if job.get(told,false): job.result[told] = true
	return JSON.stringify(job.result)

func original_capture_cancel(id: int) -> bool:
	if not jobs.has(id): return false
	var job: Dictionary = jobs[id]
	if not job.result.is_empty() or job.get("publishing",false): return false
	job.live = false
	job.host.close()
	job.worker.stop()
	job.result = {"state":"cancelled"}
	return true

func stop() -> void:
	for item in jobs.values():
		item.host.close()
		if item.has("png"): item.png.wait_to_finish()
		if item.get("publishing",false) and item.worker.task:
			item.worker.task.wait_to_finish()
			item.worker.task = null
		item.worker.stop()
	jobs.clear()
	names_ready(false)
	stamp = ""
	path = ""

## Told by the mark right behind the picture's header, so a file may be called anything and moved anywhere.
static func read_layout(file: String) -> Dictionary:
	if file.get_extension().to_lower()!="png": return {}
	var input := FileAccess.open(file,FileAccess.READ)
	if not input: return {}
	var head := input.get_buffer(mini(input.get_length(),8192))
	if head.slice(37,52)!="tEXtthru3d_mode".to_ascii_buffer(): return {}
	var host := Host.new()
	var reply := host.send({"op":"capture_read","prefix":Marshalls.raw_to_base64(head)})
	host.close()
	return reply.get("mode",{})

## Pictures and clips have a folder of their own beside the settings. Those of earlier versions stay among the settings.
static func folder() -> String:
	return Worker.data_dir().path_join("Captures")

## A screenshot, recording or clip where they are saved: a piece of a film, whatever its name says.
static func saved_here(uri: String) -> bool:
	if not uri.begins_with("file://"): return false
	var place := MediaUri.decode_path(uri.trim_prefix("file://")).replace("\\","/").get_base_dir()
	return place.nocasecmp_to(folder())==0 or place.nocasecmp_to(Worker.data_dir())==0
