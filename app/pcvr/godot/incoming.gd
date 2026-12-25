extends RefCounted
## Files a viewer picks for the player's own collection, from this PC, a share, a drive or a server: a scene,
## a model, a picture, a song. One of each sort at a time, as SceneFileImport.kt and BackgroundAudioImport.kt.
signal finished(sort: String,id: int,result: Dictionary)
const MediaUri := preload("res://scripts/media_uri.gd")
const PIECE := 1024*1024
const SORTS := {
	"scene":{"most":768*1024*1024,"room":512*1024*1024,"large":"Scene file is larger than 768 MB","full":"Not enough space to save scene","failed":"Could not download scene","cut":"Incomplete scene download"},
	"audio":{"most":512*1024*1024,"room":64*1024*1024,"large":"Audio file is empty or larger than 512 MB","full":"Not enough space to save audio","failed":"Could not download audio","cut":"Incomplete audio download"},
	"song":{"most":64*1024*1024,"room":64*1024*1024,"large":"","full":"","failed":"","cut":""},
	"trial":{"most":64*1024*1024,"room":64*1024*1024,"large":"","full":"","failed":"","cut":""}}
const PART := "pcvr-incoming-"

class Job:
	var id := 0
	var sort := ""
	var title := ""
	var target := ""
	var source := {}
	var origin: Object
	var thread: Thread
	var stopped := false
	var done := 0
	var total := -1
	var after: Callable

	func copy() -> Dictionary:
		var result := _copy()
		if result.get("state")!="ready" or stopped:
			DirAccess.remove_absolute(target)
			if stopped: result = {"state":"error","cancelled":true}
		elif after.is_valid(): result = after.call(target,title)
		return result

	func _copy() -> Dictionary:
		var words: Dictionary = SORTS[sort]
		var file: FileAccess
		if source.has("url"):
			if stopped or not origin.open(source.url,source.get("headers",""),source.get("proxy","")): return {"state":"error","error":words.failed}
			total = origin.size()
		else:
			file = FileAccess.open(str(source.get("file","")),FileAccess.READ)
			if not file: return {"state":"error","error":words.failed}
			total = file.get_length()
		if total>words.most or (total<=0 and sort=="audio"): return {"state":"error","error":words.large}
		if total<=0: return {"state":"error","error":words.failed}
		var folder := DirAccess.open("user://")
		if not folder or folder.get_space_left()<total+words.room: return {"state":"error","error":words.full}
		var output := FileAccess.open(target,FileAccess.WRITE)
		if not output: return {"state":"error","error":words.full}
		while done<total:
			if stopped: return {}
			var count := mini(PIECE,total-done)
			var piece: PackedByteArray = file.get_buffer(count) if file else origin.read(done,count)
			if piece.size()!=count: return {"state":"error","error":words.cut}
			if not output.store_buffer(piece): return {"state":"error","error":words.full}
			done += count
		output.close()
		if FileAccess.get_size(target)!=total: return {"state":"error","error":words.full}
		return {"state":"ready","path":ProjectSettings.globalize_path(target),"title":title.left(160),"bytes":total}

var _jobs := {} # sort -> Job
var _ending: Array[Job] = []
var _serial := 0

## What a run that was ended has left. Only names that this file makes.
static func sweep() -> void:
	var name := RegEx.create_from_string("^"+PART+"[0-9a-f]{16}[.][0-9a-z]{1,12}$")
	for file in DirAccess.get_files_at("user://"):
		if name.search(file): DirAccess.remove_absolute("user://"+file)

## [find] asks where a file is that no path reaches: find.call(uri,callback), more than 0 when it was asked.
func start(sort: String,uri: String,title: String,find: Callable,after := Callable()) -> int:
	if _jobs.has(sort): return -1
	var extension := title.get_extension().to_lower()
	if not RegEx.create_from_string("^[0-9a-z]{1,12}$").search(extension): return -1
	_serial += 1
	var job := Job.new()
	job.id = _serial
	job.sort = sort
	job.title = title
	job.after = after
	job.target = "user://"+PART+Crypto.new().generate_random_bytes(8).hex_encode()+"."+extension
	_jobs[sort] = job
	var path := MediaUri.decode_path(uri.trim_prefix("file://")) if uri.begins_with("file://") else uri
	if path.substr(1,2) in [":/",":\\"]:
		_begin(job,{"file":path})
		return job.id
	if find.is_valid() and find.call(uri,_found.bind(job))>0: return job.id
	_jobs.erase(sort)
	return -1

func _found(result: Dictionary,job: Job) -> void:
	if _jobs.get(job.sort)==job: _begin(job,result.get("source",{}))

func _begin(job: Job,source: Dictionary) -> void:
	job.source = source
	if source.has("url"): job.origin = ClassDB.instantiate("PcvrSource")
	job.thread = Thread.new()
	if (source.has("url") and job.origin or source.has("file")) and job.thread.start(job.copy)==OK: return
	job.thread = null
	_tell.call_deferred(job,{"state":"error","error":SORTS[job.sort].failed})

func _tell(job: Job,result: Dictionary) -> void:
	if _jobs.get(job.sort)!=job: return
	_jobs.erase(job.sort)
	finished.emit(job.sort,job.id,result)

func progress(sort: String,id: int) -> float:
	var job: Job = _jobs.get(sort)
	if not job or job.id!=id: return 0.0
	return clampf(float(job.done)/job.total,0.0,1.0) if job.total>0 else -1.0

func cancel(sort: String,id: int) -> void:
	var job: Job = _jobs.get(sort)
	if not job or job.id!=id: return
	_jobs.erase(sort)
	job.stopped = true
	if job.origin: job.origin.close()
	if job.thread: _ending.append(job)

func pump() -> void:
	for job: Job in _jobs.values():
		if job.thread and not job.thread.is_alive(): _tell(job,job.thread.wait_to_finish())
	_ending = _ending.filter(func(job: Job):
		if job.thread.is_alive(): return true
		_discard(job)
		return false)

## It may have been complete just before it was cancelled.
static func _discard(job: Job) -> void:
	var result: Dictionary = job.thread.wait_to_finish()
	if result.get("state")=="ready" and (job.sort!="audio" or result.get("created",false)): DirAccess.remove_absolute(result.path)

func shutdown() -> void:
	for sort in _jobs.keys(): cancel(sort,_jobs[sort].id)
	for job in _ending: _discard(job)
	_ending.clear()
