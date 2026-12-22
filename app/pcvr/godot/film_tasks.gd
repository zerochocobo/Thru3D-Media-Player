extends "res://scripts/subtitle_tasks.gd"
## A single bounded file reader. The common translation queue still owns batching and retries.
const Worker := preload("res://pcvr/inference.gd")
const INDEX := "user://pcvr-film-jobs.json"
const MAX_CUES := 40000
var worker := Worker.new()
var jobs := []
var current := {}
var cues := []
var active_id := ""
var attaching := ""
var deadline := 0
var instance := 0
const SharedRules := preload("res://pcvr/services.gd")
var rules := SharedRules.new()
var pending_batch := {}
var transient := {}
var storage: Object

func supported() -> bool:
	return ClassDB.class_exists("PcvrStorage") and FileAccess.file_exists(Worker.program().get_base_dir().path_join("Thru3D-Film.exe"))

func _path(uri: String) -> String:
	if not uri.begins_with("file://") or not Privacy.is_local(uri): return ""
	var path: String = video._local_path(uri).replace("\\","/")
	if path.length()<4 or path.substr(1,2)!=":/" or path.substr(2).contains(":") or path.contains("/../"): return ""
	if path.get_extension().to_lower() not in preload("res://scripts/environments/cinema_desktop_files.gd").VIDEO_EXTENSIONS: return ""
	return path

func load_settings(config: ConfigFile) -> void:
	super.load_settings(config)
	worker.film = true
	worker.force_cpu = true
	video.tree_exiting.connect(shutdown)
	report = {"jobs":jobs,"paused":false}
	var stored: Variant = _read(INDEX,524288)
	if not stored is Array: return
	for job in stored:
		if jobs.size()>=64: break
		if not job is Dictionary or not _valid(job): continue
		if job.state not in ["complete","cancelled","error"]: job.state = "paused"
		if job.state=="complete" and not FileAccess.file_exists(_cache(job)):
			job.state = "error"
			job.reason = "cache_write_error"
		jobs.append(job)

func _valid(job: Dictionary) -> bool:
	for key in ["media","uri","id","stamp","title","backend","language","target","state"]:
		if not job.get(key) is String: return false
	return Privacy.persist_allowed(job.uri) and not _path(job.uri).is_empty() and job.media==Memory.key_for(job.uri) and \
		job.get("persistent")==true and job.backend in ["moonshine","sensevoice"] and _model(job) in Worker.MODES and \
		job.language in ["en","ja","zh","ko","yue","ar","de","es"] and job.id==_id(job)

func shutdown() -> void:
	_release()

# Only explicit "clear all file settings" reaches this routine. Removing a job
# alone deliberately keeps the generated data for a subsequent enqueue.
func clear_local_cache() -> bool:
	_release()
	jobs.clear()
	transient.clear()
	attaching = ""
	report = {"jobs":jobs,"paused":false}
	notice = ""
	var folder := DirAccess.open(ProjectSettings.globalize_path("user://").simplify_path())
	if not folder: return false
	var cache_name := RegEx.create_from_string("^pcvr-film-(jobs|[a-f0-9]{64})\\.json(\\.part)?$")
	var ok := true
	for name in folder.get_files():
		if not cache_name.search(name): continue
		if folder.is_link(name) or folder.remove(name)!=OK: ok = false
	return ok

func _id(job: Dictionary) -> String:
	return str([job.uri,job.stamp,int(job.get("track",0)),job.backend,job.language,job.target]).sha256_text()

func _model(job: Dictionary) -> String:
	return ("sense-" if job.backend=="sensevoice" else "")+str(job.language)

func _cache(job: Dictionary) -> String:
	return "user://pcvr-film-"+_id(job)+".json"

func _read(path: String, limit: int) -> Variant:
	if not FileAccess.file_exists(path): return null
	var file := FileAccess.open(path,FileAccess.READ)
	if not file or file.get_length()>limit: return null
	return JSON.parse_string(file.get_as_text())

func _write(path: String, value: Array) -> bool:
	var pending := path+".part"
	var data := JSON.stringify(value).to_utf8_buffer()
	if data.size()>16777216: return false
	var file := FileAccess.open(pending,FileAccess.WRITE)
	if not file or not file.store_buffer(data): return false
	file.flush()
	if file.get_error()!=OK: return false
	file.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(pending),ProjectSettings.globalize_path(path))==OK

func _save_jobs() -> void:
	var saved := jobs.filter(func(job): return job.persistent and Privacy.persist_allowed(job.uri))
	if saved.is_empty() and not FileAccess.file_exists(INDEX): return
	if not _write(INDEX,saved): notice = I18n.t("Unable to save subtitle cache")

func _load_cues(job: Dictionary) -> Array:
	if transient.has(job.id): return transient[job.id]
	if not job.persistent or not Privacy.persist_allowed(job.uri): return []
	var rows: Variant = _read(_cache(job),16777216)
	if not rows is Array or rows.size()>MAX_CUES: return []
	for row in rows:
		if not row is Dictionary or not row.get("text") is String or not row.has("a") or not row.has("b"): return []
	return rows

func _store_cues() -> bool:
	if current.persistent and Privacy.persist_allowed(current.uri):
		return _write(_cache(current),cues)
	current.persistent = false
	transient[current.id] = cues
	return true

func _find(id: String) -> Dictionary:
	for job: Dictionary in jobs:
		if job.id==id: return job
	return {}

func _same(job: Dictionary) -> bool:
	if not storage: storage = ClassDB.instantiate("PcvrStorage")
	var path := _path(job.uri)
	return not path.is_empty() and not job.stamp.is_empty() and storage.file_stamp(path)==job.stamp

func _enqueue(value: Dictionary) -> bool:
	var live: bool = value.operation=="enqueue"
	var uri := str(video.local_uri if live else value.get("uri",""))
	var path := _path(uri)
	if path.is_empty() or jobs.size()>=64: return false
	if not storage: storage = ClassDB.instantiate("PcvrStorage")
	var stamp: String = storage.file_stamp(path)
	if stamp.is_empty(): return false
	var track := maxi(0,int(video.media.playback.details.get("audio_track_id",0))) if live else 0
	var job := {"uri":uri,"media":Memory.key_for(uri),"title":str(value.title).left(256),"track":track,
		"stamp":stamp,"language":value.language,"target":value.target,"backend":value.backend,"state":"queued",
		"persistent":Privacy.persist_allowed(uri),"progress":0,"savable":true}
	if _model(job) not in Worker.MODES: return false
	job.id = _id(job)
	if not _find(job.id).is_empty(): return true
	jobs.append(job)
	return true

func _release() -> void:
	worker.stop()
	translator.reset(true)
	_sent.clear()
	_stamp = ""
	_work = {}
	cues = []
	current = {}
	active_id = ""
	rules.close()
	pending_batch = {}

func _finish(reason := "") -> void:
	current.state = "complete" if reason.is_empty() else "error"
	current.reason = reason
	if reason.is_empty(): current.progress = 100
	_release()
	_save_jobs()

func command(value: Dictionary) -> bool:
	if not supported(): return false
	var op := str(value.get("operation",""))
	var job := _find(str(value.get("id","")))
	notice = ""
	match op:
		"enqueue", "enqueue_uri":
			if not _enqueue(value):
				notice = I18n.t("Unable to add subtitle task")
				report.add_error = "source_unavailable"
				return false
			report.erase("add_error")
		"pause_all", "resume_all": report.paused = op=="pause_all"
		"clear_done":
			for item in jobs.duplicate():
				if item.state in ["complete","cancelled"]:
					transient.erase(item.id)
					jobs.erase(item)
		_:
			if job.is_empty(): return false
			match op:
				"pause", "cancel", "remove":
					if op=="pause" and job.state not in ["queued","listening","translating"]: return false
					if op=="remove":
						transient.erase(job.id)
						jobs.erase(job)
					else: job.state = "paused" if op=="pause" else "cancelled"
					if job.id==active_id and op!="pause": _release()
				"first":
					jobs.erase(job)
					jobs.push_front(job)
				"resume", "retry", "retranslate":
					if op=="retranslate":
						if job.state!="complete" or job.target.is_empty(): return false
						job.redo = true
						job.saved = ""
						job.save_error = ""
					if job.id==active_id:
						job.state = "translating" if worker.mode.is_empty() else "listening"
					else: job.state = "queued"
					job.reason = ""
				"save":
					if job.state!="complete": return false
					job.saved = ""
					job.save_error = _export(job)
				"attach":
					if job.state!="complete": return false
					attaching = job.id
					deadline = Time.get_ticks_msec()+15000
					return true
				"translation_error":
					if job.id==active_id: _finish("translation_error")
					return true
				_: return false
	_save_jobs()
	return true

func _begin(job: Dictionary) -> void:
	current = job
	active_id = job.id
	instance += 1
	if not _same(job):
		_finish("source_changed")
		return
	cues = _load_cues(job)
	if not cues.is_empty():
		_transcribed()
		return
	job.state = "listening"
	job.progress = 0
	if not worker.send(_model(job),(str(job.stamp)+_path(job.uri)).to_utf8_buffer(),int(job.track)<<8,0):
		_finish("source_unavailable")

func _receive(data: PackedByteArray) -> bool:
	if data.size()<4: return false
	var progress := data.decode_u32(0)
	if progress>100: return false
	var i := 4
	while i<data.size():
		if i+12>data.size() or cues.size()>=MAX_CUES: return false
		var a := data.decode_u32(i)
		var b := data.decode_u32(i+4)
		var n := data.decode_u32(i+8)
		i += 12
		if i+n>data.size() or b<=a or b>86400000: return false
		var text := data.slice(i,i+n).get_string_from_utf8().strip_edges()
		if not text.is_empty(): cues.append({"a":a,"b":b,"start":a/1000.0,"text":text,"language":current.language})
		i += n
	current.progress = progress
	return true

func _transcribed() -> void:
	worker.stop()
	if not _same(current):
		_finish("source_changed")
		return
	if cues.is_empty():
		_finish("source_incomplete")
		return
	if current.get("redo",false):
		for row in cues:
			row.erase("translation")
			row.erase("engine")
		current.redo = false
	if not rules.begin({"op":"film","rows":cues,"target":current.target,"language":current.language}):
		_finish("cache_write_error")

func _processed() -> void:
	if not pending_batch.has("rows"):
		_finish("cache_write_error")
		return
	cues = pending_batch.rows
	pending_batch.erase("rows")
	if cues.is_empty():
		_finish("source_incomplete")
		return
	if not _store_cues():
		_finish("cache_write_error")
		return
	current.total = cues.size()
	current.translated = int(pending_batch.translated)
	if pending_batch.cues.is_empty():
		_finish()
		return
	current.state = "translating"
	_save_jobs()

func _pc_work() -> Dictionary:
	return pending_batch.merged({"id":active_id,"cache_instance":str(instance),"cache_key":active_id,
		"language":current.language,"target":current.target})

func subtitle_translation_store(payload: String) -> bool:
	var packet: Variant = JSON.parse_string(payload)
	if not packet is Dictionary or current.is_empty() or packet.cache_key!=active_id or \
			packet.cache_instance!=str(instance) or packet.target!=current.target: return false
	if rules.begin({"op":"commit","rows":packet.rows}): return true
	_finish("translation_error")
	return false

func _rules_complete() -> void:
	var result: Variant = rules.poll()
	if result == null: return
	if not result.has("cues") or not _same(current):
		_finish("source_changed" if result.has("cues") else "cache_write_error")
		return
	var first := pending_batch.is_empty()
	pending_batch = result
	if first:
		_processed()
		return
	current.translated = int(result.translated)
	if result.has("rows"):
		cues = result.rows
		pending_batch.erase("rows")

func _translation_step() -> void:
	if pending_batch.cues.is_empty():
		_finish("" if _store_cues() else "cache_write_error")
	else:
		_translate()

func tick() -> void:
	if not attaching.is_empty(): _attach()
	if report.paused or jobs.is_empty() or not storage and not supported(): return
	if not current.is_empty() and current.state=="paused":
		if not jobs.any(func(job): return job.state=="queued"): return
		_release()
	var playing := bool(video.requested_play and video._has_desktop_video())
	var hold: bool = playing and (policy=="idle" or video.listening.active() or video._waiting_audio)
	if current.is_empty():
		if hold or Time.get_ticks_msec()<_poll: return
		_poll = Time.get_ticks_msec()+250
		for job in jobs:
			if job.state=="queued":
				_begin(job)
				break
		return
	if hold:
		current.reason = "playback_priority"
		return
	current.reason = ""
	if rules.thread:
		_rules_complete()
		return
	if current.state=="translating":
		if Time.get_ticks_msec()<_poll: return
		_poll = Time.get_ticks_msec()+300
		_translation_step()
		return
	var result := worker.poll()
	if result.is_empty(): return
	if not result.has("data") or not _receive(result.data):
		_finish("source_incomplete")
	elif current.progress==100: _transcribed()
	elif not worker.send(_model(current),PackedByteArray(),0,0): _finish("source_unavailable")

static func _srt(rows: Array, translated: bool) -> String:
	return SharedRules.new().send({"op":"srt","rows":rows,"translated":translated}).get("srt","")

func _attach() -> void:
	var job := _find(attaching)
	if job.is_empty() or Time.get_ticks_msec()>deadline:
		attaching = ""
		return
	if video.local_uri!=job.uri or not video._has_desktop_video() or not video._caption_jobs.is_empty() or not video._frame_ready: return
	attaching = ""
	if not _same(job): return
	var text := _srt(_load_cues(job),not job.target.is_empty())
	var rows: Array = video._captions.parse(text,false)
	if rows.is_empty(): return
	video._accept_caption({"path":ProjectSettings.globalize_path("user://pcvr-"+job.id+".srt"),"rows":rows},false)

func _export(job: Dictionary) -> String:
	if not is_instance_valid(video.sources) or not video.sources._editing: return "export_disabled"
	if not _same(job): return "export_changed"
	var rows := _load_cues(job)
	if rows.is_empty(): return "export_source"
	var names := PackedStringArray()
	var path := _path(job.uri)
	for lang in [job.language,job.target]:
		if lang.is_empty(): continue
		var data := _srt(rows,lang==job.target).to_utf8_buffer()
		if data.is_empty(): return "export_source"
		var previous: Variant = job.get("exports",{}).get(lang,"")
		var stamp := str(previous.get("stamp","") if previous is Dictionary else previous)
		var suffix := str(previous.get("suffix",lang) if previous is Dictionary else lang)
		if not RegEx.create_from_string("^[a-zA-Z0-9-]{1,20}$").search(suffix): return "export_source"
		var target: String = path.get_basename()+"."+suffix+".srt"
		if not stamp.is_empty() and FileAccess.file_exists(target):
			var known: String = storage.file_stamp(target)
			if known==stamp and FileAccess.get_sha256(target)==data_sha(data):
				names.append(target.get_file())
				continue
			if lang==job.target and known==stamp:
				var tag := int(Time.get_unix_time_from_system())
				for attempt in 10:
					suffix = str(tag+attempt)+"-"+str(lang)
					target = path.get_basename()+"."+suffix+".srt"
					if not FileAccess.file_exists(target): break
		var err: String = storage.save_subtitle(path,job.stamp,suffix,data)
		if not err.is_empty(): return err
		if not job.has("exports"): job.exports = {}
		job.exports[lang] = {"stamp":storage.file_stamp(target),"suffix":suffix}
		names.append(target.get_file())
	job.saved = ", ".join(names)
	return ""

static func data_sha(data: PackedByteArray) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(data)
	return hash.finish().hex_encode()
