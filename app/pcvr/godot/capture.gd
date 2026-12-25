extends RefCounted
## Bridge for the common VideoCapture controller. Each request owns a separate
## process, a checked local source, and a new output beside the executable.
const Host := preload("res://pcvr/services.gd")
const Worker := preload("res://pcvr/inference.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
var owner: Node
var storage: Object
var stamp := ""
var path := ""
var seq := 0
var jobs := {}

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

func can_record() -> bool:
	return stamp.length()==56 and original_capture_supported()

func current_frame() -> Dictionary:
	if not original_capture_supported() or owner._waiting_audio or not owner._frame_ready or owner._candidate or owner.control.in_flight or owner.control.pending or owner._drawn_pts<0: return {}
	return {"position_ms":owner._drawn_pts}

func original_capture_request(json: String) -> int:
	var req: Variant = JSON.parse_string(json)
	if not req is Dictionary or not original_capture_supported() or jobs.size()>=2: return 0
	if req.get("kind") not in ["screenshot","clip","live_clip"] or req.get("uri")!=owner.local_uri or req.has("pip"): return 0
	if req.has("audio_title"): return 0
	var snapshot_only := not can_record()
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
		"last":int(req.get("start_us",0)),"result":{},"host":Host.new(),"worker":Worker.new()}
	if snapshot_only:
		if not owner._desktop_texture: return 0
		var image: Image = owner._desktop_texture.get_image()
		if not image or image.is_empty(): return 0
		job.session = owner._desktop_session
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

static func _fail(job: Dictionary,why := "Capture save failed") -> void:
	job.result = {"state":"error","error":why}

func _prepare(job: Dictionary) -> void:
	var q: Dictionary = job.request
	if not job.picture and int(q.end_us)<=int(q.start_us):
		_fail(job,"Recording is too short")
		return
	var args := {"op":"capture","picture":job.picture,"mode":q.mode}
	if q.has("loop_id"): args.merge({"source":q.source_name,"start":int(q.start_us),"end":int(q.end_us)})
	if not job.host.begin(args): _fail(job)

func _launch(job: Dictionary,layout: Dictionary) -> void:
	if job.has("png"):
		job.layout = layout
		return
	if layout.is_empty() or storage.file_stamp(job.path)!=job.stamp:
		_fail(job)
		return
	var q: Dictionary = job.request
	if layout.has("base"):
		for ext in ["mp4","mkv"]:
			var name: String = "pcvr-clip-"+str(layout.base)+"."+ext
			if FileAccess.file_exists(Worker.data_dir().path_join(name)):
				job.result = {"state":"exists","name":name,"directory":Worker.data_dir()}
				return
	var data := StreamPeerBuffer.new()
	data.put_data(Crypto.new().generate_random_bytes(16).hex_encode().to_ascii_buffer())
	data.put_64(int(q.get("position_us",q.get("start_us",0))))
	data.put_64(int(q.get("end_us",0)))
	data.put_32(int(q.get("audio_index",-1)))
	for field in [str(layout.mode).to_utf8_buffer(), Marshalls.base64_to_raw(layout.chunk) if job.picture else PackedByteArray(), str(layout.get("base","")).to_utf8_buffer()]:
		data.put_u32(field.size())
		data.put_data(field)
	data.put_data((str(job.stamp)+str(job.path)).to_utf8_buffer())
	if not job.worker.send("picture" if job.picture else "clip",data.data_array,0,0): _fail(job)

func original_capture_status(id: int) -> String:
	if not jobs.has(id): return '{"state":"error"}'
	var job: Dictionary = jobs[id]
	if job.live: return '{"state":"recording"}'
	if job.host.thread:
		var result: Variant = job.host.poll()
		if result==null: return '{"state":"saving"}'
		job.host.close()
		_launch(job,result)
	if job.has("png"):
		if job.png.is_alive(): return '{"state":"saving"}'
		var png: PackedByteArray = job.png.wait_to_finish()
		if job.result.is_empty():
			_fail(job)
			if png.size()>33 and job.get("layout",{}).has("chunk") and original_capture_supported() and owner._desktop_session==job.session and owner.local_uri==job.request.uri:
				var name := "pcvr-capture-"+Crypto.new().generate_random_bytes(16).hex_encode()+".png"
				var dest := Worker.data_dir().path_join(name)
				var output := FileAccess.open(dest,FileAccess.WRITE) if not FileAccess.file_exists(dest) else null
				if output:
					var ok := output.store_buffer(png.slice(0,33)) and output.store_buffer(Marshalls.base64_to_raw(job.layout.chunk)) and output.store_buffer(png.slice(33))
					output.flush()
					ok = ok and output.get_error()==OK
					output.close()
					if ok: job.result = {"state":"saved","kind":"screenshot","name":name,"directory":Worker.data_dir(),"uri":"file://"+dest.uri_encode()}
					else: DirAccess.remove_absolute(dest)
	if job.worker.busy():
		var reply: Dictionary = job.worker.poll()
		if reply.is_empty(): return '{"state":"saving"}'
		if reply.has("commit") and not job.get("publishing",false):
			if storage.file_stamp(job.path)==job.stamp and Privacy.cache_allowed(job.request.uri) and Privacy.persist_allowed(job.request.uri):
				job.publishing = true
				if job.worker.send(job.worker.mode,PackedByteArray(),0x50434f4b,0): return '{"state":"saving","progress":99}'
		job.worker.stop()
		_fail(job)
		if reply.has("data"):
			var report: Variant = JSON.parse_string(reply.data.get_string_from_utf8())
			if report is Dictionary and report.get("state") in ["saved","error"]:
				job.result = report
				if report.state=="saved":
					report.directory = Worker.data_dir()
					report.kind = "screenshot" if job.picture else "clip"
					report.uri = "file://"+report.directory.path_join(report.name).uri_encode()
	jobs.erase(id)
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
	stamp = ""
	path = ""

static func read_layout(file: String) -> Dictionary:
	if not file.get_file().begins_with("pcvr-capture-") or file.get_extension().to_lower()!="png": return {}
	var input := FileAccess.open(file,FileAccess.READ)
	if not input: return {}
	var host := Host.new()
	var reply := host.send({"op":"capture_read","prefix":Marshalls.raw_to_base64(input.get_buffer(mini(input.get_length(),8192)))})
	host.close()
	return reply.get("mode",{})
