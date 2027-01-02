extends "res://scripts/subtitle_tasks.gd"
## A single bounded file reader. The common translation queue still owns batching and retries.
const Worker := preload("res://pcvr/inference.gd")
const Sources := preload("res://pcvr/sources.gd")
const OpenFailure := preload("res://pcvr/open_failure.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const INDEX := "user://pcvr-film-jobs.json"
## "moonshine" is what films queued by an earlier version call the small recognizer.
const BACKENDS := ["tinyasr","moonshine","sensevoice"]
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

## The shared folder a file is in, and its place there. {} for anything not in a saved one.
func _share(uri: String) -> Dictionary:
	if not uri.begins_with("smb://") or not is_instance_valid(video.sources): return {}
	var account: Dictionary = video.sources._saved.get(uri.get_slice("/",2),{})
	var relative := uri.trim_prefix("smb://"+uri.get_slice("/",2)+"/")
	if account.get("kind")!="smb" or not Sources.valid_host(str(account.host).get_slice("/",0)) \
			or not Sources.safe_path(account.host) or not Sources.safe_path(relative): return {}
	return {"account":account,"relative":relative}

## A film of a drive, a media server or a DLNA server: read through the address the player would open.
static func _remote(uri: String) -> bool:
	return uri.get_slice("://",0) in ["cloud","medialib","dlna"] and uri.contains("://") and not uri.begins_with("cloud://hidden115-")

static func _away(uri: String) -> bool: return uri.begins_with("smb://") or _remote(uri)

## Stands where the decoder would, and keeps the address it is handed. On a worker.
class Address extends RefCounted:
	var file := ""
	var body := PackedByteArray()
	var _failure := {}
	func supports_gpu() -> bool: return false
	func get_open_failure() -> Dictionary: return _failure
	func prepare_source(path: String,url: String,headers: String,_audio: int,_gpu: bool,proxy: String) -> bool:
		file = path
		if not file.is_empty(): return true
		# A server may name an address only it can reach. The next one is its own.
		if not url.begins_with("http://127.0.0.1:"):
			var said: Dictionary = ClassDB.instantiate("PcvrStorage").request(url,headers,"GET","",proxy,1)
			if not said.has("body") and not said.has("too_large") and int(said.get("code",0))/100!=3:
				_failure = {"kind":"source","status":int(said.get("code",0))}
				return false
		body = PackedByteArray()
		for text in [url,headers,proxy]:
			if not body.is_empty(): body.append(0)
			body.append_array(text.to_utf8_buffer())
		return true

func _path(uri: String) -> String:
	var path := ""
	if uri.begins_with("smb://"):
		var share := _share(uri)
		if share.is_empty(): return ""
		path = "//"+share.account.host+"/"+share.relative
	else:
		if not uri.begins_with("file://") or not Privacy.is_local(uri): return ""
		path = video._local_path(uri).replace("\\","/")
		if path.length()<4 or path.substr(1,2)!=":/" or path.substr(2).contains(":") or path.contains("/../"): return ""
	if path.get_extension().to_lower() not in FILM_TYPES: return ""
	return path

## What a film is known by while it is read. A folder mounted as a drive, such as CloudDrive2's, has no file numbers:
## its films go by date and size. Such a stamp opens a film for reading and lets add_subtitle() put a new file beside
## it. Everything that deletes, renames, moves or replaces refuses it.
const MOUNTED := "000000000000000000000000"
func _stamp_of(path: String) -> String:
	if not storage: storage = ClassDB.instantiate("PcvrStorage")
	return storage.file_stamp(path) if path.begins_with("//") else str(storage.read_identity(path).get("stamp",""))

## Never a name, a path or an address. What follows the last dot may be part of a name.
const FILM_TYPES := preload("res://scripts/environments/cinema_desktop_files.gd").VIDEO_EXTENSIONS
func _log(event: String, reason: String, uri: String, details := {}) -> void:
	var type := uri.get_extension().to_lower()
	Log.record(event,{"reason":reason,"source_type":uri.get_slice("://",0) if uri.contains("://") else "","file_type":type if type in FILM_TYPES else "other"}.merged(details))

func _log_refused(reason: String, uri: String, live: bool) -> void:
	var details := {"while_playing":live}
	if reason=="source_unavailable" and not _remote(uri):
		var path := _path(uri)
		# A share that does not answer would hold the picture up.
		var told: Dictionary = {"why":"place"} if path.is_empty() else {"why":"share"} if path.begins_with("//") else storage.read_identity(path)
		details.merge({"why":str(told.get("why","mounted" if told.get("mounted",false) else "")),"code":int(told.get("code",0))})
	_log("pcvr_film_refused",reason,uri,details)

func _log_save(job: Dictionary, reason: String, code := 0) -> void:
	_log("pcvr_film_not_saved",reason,job.uri,{"mounted":job.stamp.begins_with(MOUNTED),"code":code})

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
		if job.state not in ["complete","cancelled","error"]: _pause(job)
		job.erase("saving") # The player was closed in the middle of it.
		if job.state=="complete" and not FileAccess.file_exists(_cache(job)):
			job.state = "error"
			job.reason = "cache_write_error"
		jobs.append(job)

func _valid(job: Dictionary) -> bool:
	for key in ["media","uri","id","stamp","title","backend","language","target","state"]:
		if not job.get(key) is String: return false
	# The saved shares are not read yet when the queue is restored.
	return Privacy.persist_allowed(job.uri) and (_away(job.uri) or not _path(job.uri).is_empty()) and job.media==Memory.key_for(job.uri) and \
		job.get("persistent")==true and job.backend in BACKENDS and Worker.knows(_model(job)) and job.id==_id(job)

func shutdown() -> void:
	_release()
	for at in _errands: at.thread.wait_to_finish()
	_errands.clear()

## A server that is gone keeps whoever asks it waiting, so the main thread never does.
var _errands := []
var _address: Address
var _ticket := 0
var _asking := 0 # the instance whose shared folder has not answered yet
func _errand(work: Callable, then: Callable) -> void:
	var thread := Thread.new()
	if thread.start(work)==OK: _errands.append({"thread":thread,"then":then})
	else: then.call(null)

func _run_errands() -> void:
	for at in _errands.duplicate():
		if at.thread.is_alive(): continue
		_errands.erase(at)
		at.then.call(at.thread.wait_to_finish())

static func _reach(share: Dictionary, stamp: String) -> String:
	var told := {}
	var path := Sources.smb_root(share.account,share.relative,told)
	if path.is_empty(): return "access_denied" if told.get("auth_required",false) else "source_unavailable"
	var now: String = ClassDB.instantiate("PcvrStorage").file_stamp(path)
	if not now.is_empty(): return "" if now==stamp else "source_changed"
	return "not_found" if DirAccess.dir_exists_absolute(path.get_base_dir()) and not FileAccess.file_exists(path) else "source_unavailable"

## Why a film could not be opened, where the page has words for it.
func _refusal(uri: String) -> String:
	var said: String = OpenFailure.report(video.sources.open_facts,OpenFailure.source_of(uri)).reason
	if said=="server_timeout": said = "network_timeout"
	return said if said in MOVED or ADD_ERRORS.has(said) else "source_unavailable"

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
	var cache_name := RegEx.create_from_string("^pcvr-film-(jobs|(net-)?[a-f0-9]{64})\\.json(\\.part)?$")
	var ok := true
	for name in folder.get_files():
		if not cache_name.search(name): continue
		if folder.is_link(name) or folder.remove(name)!=OK: ok = false
	return ok

## Clearing what is known about network films only.
func clear_network_cache() -> bool:
	if _away(current.get("uri","")): _release()
	for job in jobs.duplicate():
		if not _away(job.uri): continue
		transient.erase(job.id)
		jobs.erase(job)
	_save_jobs()
	var folder := DirAccess.open(ProjectSettings.globalize_path("user://").simplify_path())
	if not folder: return false
	var ok := true
	for name in folder.get_files():
		if name.begins_with("pcvr-film-net-") and (folder.is_link(name) or folder.remove(name)!=OK): ok = false
	return ok

func _id(job: Dictionary) -> String:
	return str([job.uri,job.stamp,int(job.get("track",0)),job.backend,job.language,job.target]).sha256_text()

func _model(job: Dictionary) -> String:
	return ("sense-" if job.backend=="sensevoice" else "")+str(job.language)

func _cache(job: Dictionary) -> String:
	return "user://pcvr-film-"+("net-" if _away(job.uri) else "")+_id(job)+".json"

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
	# Asked before the job began, and again by the reader, which keeps the file from being written to.
	if _remote(job.uri) or job.id==active_id and job.uri.begins_with("smb://"): return true
	var path := _path(job.uri)
	return not path.is_empty() and not job.stamp.is_empty() and _stamp_of(path)==job.stamp

## Why it cannot be added, or nothing.
func _enqueue(value: Dictionary) -> String:
	var live: bool = value.operation=="enqueue"
	var uri := str(video.local_uri if live else value.get("uri",""))
	var path := _path(uri)
	var remote := _remote(uri)
	if jobs.size()>=64: return "queue_full"
	if path.is_empty() and not remote: return "source_unavailable"
	if not storage: storage = ClassDB.instantiate("PcvrStorage")
	# A file of a share was looked at when its folder was listed. One that is playing answers at once.
	var stamp: String = str(video.sources.share_stamps.get(uri,"")) if uri.begins_with("smb://") else ""
	if remote: stamp = "net"
	elif stamp.is_empty() and (live or not uri.begins_with("smb://")): stamp = _stamp_of(path)
	if stamp.is_empty(): return "source_unavailable"
	var track := maxi(0,int(video.media.playback.details.get("audio_track_id",0))) if live else 0
	if track>=preload("res://pcvr/sidecars.gd").SOUND: track = 0 # a file beside the film: listen to the film's own
	var job := {"uri":uri,"media":Memory.key_for(uri),"title":str(value.title).left(256),"track":track,
		"stamp":stamp,"language":value.language,"target":value.target,"backend":value.backend,"state":"queued",
		"persistent":Privacy.persist_allowed(uri),"progress":0,"savable":not remote or uri.begins_with("cloud://")}
	if not Worker.knows(_model(job)): return "source_unavailable"
	job.id = _id(job)
	if _find(job.id).is_empty(): jobs.append(job)
	return ""

func _release() -> void:
	_asking = 0
	if _ticket>0 and is_instance_valid(video.sources): video.sources.cancel_prepare(_ticket)
	_ticket = 0
	_address = null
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
	if not reason.is_empty():
		_log("pcvr_film_stopped",reason,current.uri,{"stage":current.state,"progress":int(current.get("progress",0)),
			"mounted":current.stamp.begins_with(MOUNTED),"model":_model(current)})
	current.state = "complete" if reason.is_empty() else "error"
	current.reason = reason
	if reason.is_empty(): current.progress = 100
	# A drive may still list a folder that was moved away. The picker then starts at the drive.
	elif reason in MOVED and current.uri.begins_with("cloud://"): report.add_error = reason
	_release()
	_save_jobs()

func command(value: Dictionary) -> bool:
	if not supported(): return false
	var op := str(value.get("operation",""))
	var job := _find(str(value.get("id","")))
	notice = ""
	match op:
		"enqueue", "enqueue_uri":
			var refused := _enqueue(value)
			if not refused.is_empty():
				notice = I18n.t("Unable to add subtitle task")
				report.add_error = refused
				_log_refused(refused,str(video.local_uri if op=="enqueue" else value.get("uri","")),op=="enqueue")
				return false
			report.erase("add_error")
		# Each film is paused by itself, so that its card says so and one added later still runs.
		"pause_all":
			for item in _unfinished(): _pause(item)
		"resume_all":
			for item in jobs:
				if item.state in ["paused","error"]: _resume(item)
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
					elif op=="pause": _pause(job)
					else: job.state = "cancelled"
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
					_resume(job)
				"save":
					if job.state!="complete": return false
					job.saved = ""
					job.save_error = ""
					var refused := _export(job)
					if refused!=job.save_error: _log_save(job,refused) # else _saved_files() has
					job.save_error = refused
				"attach":
					if job.state!="complete": return false
					attaching = job.id
					deadline = Time.get_ticks_msec()+15000
					return true
				"translation_error":
					if job.id==active_id: _finish("translation_error")
					return true
				_: return false
	_note_paused()
	_save_jobs()
	return true

func _unfinished() -> Array: return jobs.filter(func(job): return job.state not in ["complete","cancelled","error"])

func _note_paused() -> void:
	var left := _unfinished()
	report.paused = not left.is_empty() and left.all(func(job): return job.state=="paused")

func _pause(job: Dictionary) -> void:
	job.state = "paused"
	job.reason = "" # such as waiting for the player

func _resume(job: Dictionary) -> void:
	job.state = "queued" if job.id!=active_id else "translating" if worker.mode.is_empty() and _asking==0 else "listening"
	if job.get("reason","")==report.get("add_error",""): report.erase("add_error")
	job.reason = ""

func _begin(job: Dictionary) -> void:
	current = job
	active_id = job.id
	instance += 1
	if not _away(job.uri):
		_listen("" if _same(job) else "source_changed",job,instance)
		return
	job.state = "listening"
	job.progress = 0
	_asking = instance
	if _remote(job.uri):
		_address = Address.new()
		if is_instance_valid(video.sources): _ticket = video.sources.prepare(job.uri,0,_found.bind(job,instance),true,0,_address)
		if _ticket<=0: _finish("source_unavailable")
		return
	var share := _share(job.uri)
	if share.is_empty(): _finish("source_unavailable")
	else: _errand(_reach.bind(share,job.stamp),_listen.bind(job,instance))

func _found(there: Variant, job: Dictionary, asked: int) -> void:
	if asked==instance and job.id==active_id: _ticket = 0
	_listen("" if there!=null else _refusal(job.uri),job,asked)

func _listen(refused: Variant, job: Dictionary, asked: int) -> void:
	if asked!=instance or job.id!=active_id: return
	_asking = 0
	if job.state=="paused":
		_release()
		return
	if refused!="":
		_finish("source_unavailable" if refused==null else refused)
		return
	cues = _load_cues(job)
	if not cues.is_empty():
		_transcribed()
		return
	job.state = "listening"
	job.progress = 0
	var body := (str(job.stamp)+_path(job.uri)).to_utf8_buffer()
	var kind := 2 if job.uri.begins_with("smb://") else 0
	if _address and _address.file.is_empty():
		body = _address.body
		kind = 4
	elif _address: # a media server on this PC's own files
		body = (_stamp_of(_address.file)+_address.file).to_utf8_buffer()
	if not worker.send(_model(job),body,(int(job.track)<<8)|kind,0): _finish("source_unavailable")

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
	_run_errands()
	if not attaching.is_empty(): _attach()
	_note_paused()
	if jobs.is_empty() or not storage and not supported(): return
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
		_finish("source_unavailable" if current.progress==0 and cues.is_empty() else "source_incomplete")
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

## What to say about saving at once. A shared folder or a mounted drive answers later, through _saved_files().
func _export(job: Dictionary) -> String:
	var drive: bool = job.uri.begins_with("cloud://")
	if _remote(job.uri) and not drive: return "export_source"
	if not is_instance_valid(video.sources) or not video.sources._editing: return "export_disabled"
	var shared: bool = job.uri.begins_with("smb://")
	if job.get("saving",false): return ""
	var mounted: bool = job.stamp.begins_with(MOUNTED) # looks for the film itself, off this thread
	if not shared and not drive and not mounted and not _same(job): return "export_changed"
	var rows := _load_cues(job)
	if rows.is_empty(): return "export_source"
	var texts := []
	for lang in [job.language,job.target]:
		if lang.is_empty(): continue
		var data := _srt(rows,lang==job.target).to_utf8_buffer()
		if data.is_empty(): return "export_source"
		texts.append([lang,data])
	var known: Dictionary = job.get("exports",{}).duplicate(true)
	if drive:
		job.saving = true
		_to_drive(job,texts,known,PackedStringArray())
		return job.get("save_error","")
	var path := _path(job.uri)
	if mounted:
		job.saving = true
		_errand(_add_files.bind(path,job.stamp,texts,known),_saved_files.bind(job))
		return ""
	if not shared:
		_saved_files(_write_files(path,job.stamp,job.target,texts,known),job)
		return job.save_error
	var share := _share(job.uri)
	if share.is_empty(): return "export_source"
	job.saving = true
	_errand(func() -> Dictionary:
		var refused := _reach(share,job.stamp)
		return {"error":{"source_changed":"export_changed","not_found":"export_changed","access_denied":"export_denied"}.get(refused,"export_folder")} if not refused.is_empty() \
			else _write_files(path,job.stamp,job.target,texts,known),_saved_files.bind(job))
	return ""

const DRIVE_SAYS := {"exists":"export_exists","moved":"export_changed","folder":"export_folder","large":"export_large","check":"export_check"}

## One after another. A drive never replaces a file: new text whose name is taken gets one with the time in it, the
## language last, where other players look for it.
func _to_drive(job: Dictionary,texts: Array,known: Dictionary,names: PackedStringArray,dated := false) -> void:
	if texts.is_empty():
		_saved_files({"names":names,"exports":known},job)
		return
	var lang: String = texts[0][0]
	var data: PackedByteArray = texts[0][1]
	var sha := data_sha(data)
	var before: Dictionary = known.get(lang,{})
	var same: bool = before.get("sha","")==sha
	var stem := Sources.MediaUri.decode_path(job.uri).get_file().get_basename()
	var name: String = stem+"."+lang+".srt"
	if same: name = before.name
	elif dated: name = stem+"."+Time.get_datetime_string_from_system().replace("-","").replace(":","").replace("T","-")+"."+lang+".srt"
	var refused := "export_source" if not RegEx.create_from_string("^[a-zA-Z0-9-]{1,20}$").search(lang) else str(video.sources.save_beside(job.uri,name,data,func(result: String):
		if result=="exists" and not same and not dated: _to_drive(job,texts,known,names,true)
		elif result=="copied" or (result=="exists" and same):
			known[lang] = {"name":name,"sha":sha}
			names.append(name)
			_to_drive(job,texts.slice(1),known,names)
		else: _saved_files({"error":DRIVE_SAYS.get(result,"export_failed"),"exports":known},job)))
	if not refused.is_empty(): _saved_files({"error":refused,"exports":known},job)

func _saved_files(done: Variant, job: Dictionary) -> void:
	job.erase("saving")
	if not done is Dictionary: done = {"error":"export_folder"}
	job.save_error = str(done.get("error",""))
	if done.has("exports"): job.exports = done.exports
	if job.save_error.is_empty(): job.saved = ", ".join(done.names)
	else: _log_save(job,job.save_error,int(done.get("code",0)))
	_save_jobs()

## On a worker, for a film of a mounted drive. As on a drive that is signed in to, no file is ever replaced: new text
## whose name is taken gets one with the time in it.
static func _add_files(path: String, stamp: String, texts: Array, exports: Dictionary) -> Dictionary:
	var names := PackedStringArray()
	var files: Object = ClassDB.instantiate("PcvrStorage")
	var stem := path.get_file().get_basename()
	var there := func(name: String, data: PackedByteArray) -> bool:
		var file := path.get_base_dir().path_join(name)
		return FileAccess.file_exists(file) and FileAccess.get_size(file)==data.size() and FileAccess.get_sha256(file)==data_sha(data)
	for row in texts:
		var lang: String = row[0]
		var data: PackedByteArray = row[1]
		var before: Variant = exports.get(lang)
		var name: String = stem+"."+lang+".srt"
		if before is Dictionary and before.get("sha","")==data_sha(data) and there.call(str(before.get("name","")),data): name = before.name
		elif not there.call(name,data):
			var done: Dictionary = files.add_subtitle(path,stamp,lang,data)
			if done.error=="export_exists":
				var time := Time.get_datetime_string_from_system().replace("-","").replace(":","").replace("T","-")
				name = stem+"."+time+"."+lang+".srt"
				done = files.add_subtitle(path,stamp,time+"."+lang,data)
			if done.error!="": return {"error":done.error,"code":done.code,"exports":exports}
		exports[lang] = {"name":name,"sha":data_sha(data)}
		names.append(name)
	return {"names":names,"exports":exports}

## May run on a worker. Touches nothing but the files beside [path].
static func _write_files(path: String, stamp: String, target_language: String, texts: Array, exports: Dictionary) -> Dictionary:
	var names := PackedStringArray()
	var files: Object = ClassDB.instantiate("PcvrStorage")
	for row in texts:
		var lang: String = row[0]
		var data: PackedByteArray = row[1]
		var previous: Variant = exports.get(lang,"")
		var saved := str(previous.get("stamp","") if previous is Dictionary else previous)
		var suffix := str(previous.get("suffix",lang) if previous is Dictionary else lang)
		if not RegEx.create_from_string("^[a-zA-Z0-9-]{1,20}$").search(suffix): return {"error":"export_source","exports":exports}
		var target: String = path.get_basename()+"."+suffix+".srt"
		if not saved.is_empty() and FileAccess.file_exists(target):
			var known: String = files.file_stamp(target)
			if known==saved and FileAccess.get_sha256(target)==data_sha(data):
				names.append(target.get_file())
				continue
			if lang==target_language and known==saved:
				var tag := int(Time.get_unix_time_from_system())
				for attempt in 10:
					suffix = str(tag+attempt)+"-"+lang
					target = path.get_basename()+"."+suffix+".srt"
					if not FileAccess.file_exists(target): break
		var err: String = files.save_subtitle(path,stamp,suffix,data)
		if not err.is_empty(): return {"error":err,"exports":exports}
		exports[lang] = {"stamp":files.file_stamp(target),"suffix":suffix}
		names.append(target.get_file())
	return {"names":names,"exports":exports}

static func data_sha(data: PackedByteArray) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(data)
	return hash.finish().hex_encode()
