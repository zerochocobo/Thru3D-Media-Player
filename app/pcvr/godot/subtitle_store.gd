extends RefCounted
## Online subtitle search and the private store for the playing film. One worker owns
## the companion, so starting it, the network and the disk never hold up a frame.
const Host := preload("res://pcvr/services.gd")
const Stored := preload("res://scripts/subtitle_sources.gd")
const Remote := preload("res://pcvr/sources.gd")
const FOLDER := "user://pcvr-subtitles"
## Fixed cases answer from this computer. The companion refuses any other address.
static var relay := ""
static var in_use := false
var video: Node
var _task: Thread
var _wake := Semaphore.new()
var _lock := Mutex.new()
var _next := {}
var _latest := 0
var _stop := false
var _closed := false # The film ended. Its companion still knows what was stored for it.
var _answers := []

func _init(owner: Node) -> void: video = owner

static func folder() -> String:
	return ProjectSettings.globalize_path(FOLDER)

static func path(uri: String) -> String:
	return folder().path_join(uri.trim_prefix("substore://local/")) if Stored.stored(uri) else ""

## The 115 hidden space leaves nothing on this computer, so nothing is fetched for it.
func usable() -> bool:
	return not video.local_uri.begins_with("cloud://hidden115-") and not video._web_handoff \
		and FileAccess.file_exists(Host.program())

func mpv_subtitle_search(session: int, sequence: int, payload: String) -> bool:
	var input: Variant = {} if payload.is_empty() else JSON.parse_string(payload)
	if not input is Dictionary: return false
	var job := {}
	if not input.is_empty():
		job = {"session":session,"sequence":sequence,"packet":{"op":"subtitle_run","id":sequence,"root":folder(),
			"uri":video.local_uri,"playlist":video.disc.playing,"input":input}}
		if not relay.is_empty(): job.packet.relay = relay
		if input.get("action")=="export": job.target = _target()
	if not _task:
		_task = Thread.new()
		if _task.start(_work,Thread.PRIORITY_LOW)!=OK:
			_task = null
			return false
	_lock.lock()
	_latest = sequence
	_next = job
	_lock.unlock()
	_wake.post()
	return true

## Called while the film is up. The panel drops anything but its newest request.
func deliver() -> void:
	in_use = true
	if not _task: return
	_lock.lock()
	var ready := _answers
	_answers = []
	_lock.unlock()
	for answer in ready:
		var code := str(answer.result.get("error",""))
		if not code.is_empty(): print("PC subtitle search failed: ",code)
		answer.result.request = answer.sequence
		video.subtitle_search.receive(answer.session,answer.result)

## Ends the search with its film, without waiting. The next request starts another companion.
func close() -> void:
	in_use = false
	if not _task: return
	_lock.lock()
	_closed = true
	_latest = -1
	_next = {}
	_answers = []
	_lock.unlock()
	_wake.post()

func stop() -> void:
	if not _task: return
	_lock.lock()
	_stop = true
	_lock.unlock()
	_wake.post()
	_task.wait_to_finish()
	_task = null

func _current(job: Dictionary) -> bool:
	_lock.lock()
	var value: bool = not _stop and _latest==job.sequence
	_lock.unlock()
	return value

func _work() -> void:
	var host: Host = null
	var searched := ""
	while true:
		_wake.wait()
		_lock.lock()
		var job := _next
		_next = {}
		var closing := _stop
		var ended := _closed
		_closed = false
		_lock.unlock()
		if closing: break
		if ended and host:
			host.close()
			host = null
			searched = ""
		if job.is_empty(): continue
		if not host: host = Host.new()
		var result := _serve(host,job)
		_lock.lock()
		if not _stop and _latest==job.sequence: _answers.append({"session":job.session,"sequence":job.sequence,"result":result})
		_lock.unlock()
		# Search results live in the companion. Without any, playback keeps no idle process.
		if job.packet.input.get("action")=="search": searched = job.packet.uri
		if searched!=job.packet.uri:
			host.close()
			host = null
			searched = ""
	if host: host.close()

func _serve(host: Host, job: Dictionary) -> Dictionary:
	var packet: Dictionary = job.packet
	if job.has("target"):
		var target: Dictionary = job.target
		if target.has("account"):
			var failure := {}
			target.video = Remote.smb_root(target.account,target.path,failure)
			target.erase("account")
			target.erase("path")
			if target.video.is_empty():
				return {"error":"export_denied" if failure.get("auth_required",false) else "export_folder"}
		packet.merge(target,true)
	host.send(packet)
	while not host.child.is_empty():
		if not _current(job):
			host.send({"op":"subtitle_cancel"})
			return {}
		var reply := host.send({"op":"subtitle_poll","id":packet.id,"wait":150})
		if reply.get("result") is Dictionary: return reply.result
		if reply.has("upload"):
			var answer := [""]
			var film: String = packet.uri
			var bytes := Marshalls.base64_to_raw(reply.upload)
			_upload.call_deferred(film,reply.name,bytes,answer)
			while answer[0].is_empty() and _current(job): OS.delay_msec(30)
			host.send({"op":"subtitle_uploaded","id":packet.id,"result":answer[0]})
	return {"error":"unavailable"}

func _upload(film: String,name: String,bytes: PackedByteArray,answer: Array) -> void:
	var refused := "export_failed"
	if is_instance_valid(video) and is_instance_valid(video.sources):
		refused = video.sources.save_beside(film,name,bytes,func(result: String): answer[0] = result)
	if not refused.is_empty(): answer[0] = refused

## Where the playing film lives. Discs, media servers and DLNA have no folder to write to.
func _target() -> Dictionary:
	var sources: Node = video.sources
	if not is_instance_valid(sources) or not sources._editing: return {"refused":"export_disabled"}
	var uri: String = video.local_uri
	var size := int(video._bookmark_metadata.get("size",0))
	if uri.begins_with("smb://"):
		var account: Dictionary = sources._saved.get(uri.get_slice("/",2),{})
		var remote := uri.trim_prefix("smb://"+uri.get_slice("/",2)+"/")
		if account.get("kind")!="smb" or not Remote.safe_path(remote): return {}
		return {"account":account.duplicate(),"path":remote,"size":size}
	if uri.begins_with("cloud://"): return {"drive":Remote.MediaUri.decode_path(uri).get_file()}
	var local: String = video._local_path(uri)
	if not uri.begins_with("file://") or not local.is_absolute_path(): return {}
	var program := OS.get_executable_path().get_base_dir().to_lower()+"/"
	if local.replace("\\","/").to_lower().begins_with(program): return {"refused":"export_read_only"}
	return {"video":local,"size":size}

## On the caption worker. A changed file is not what the viewer chose.
static func read(reader: RefCounted, row: Dictionary) -> Dictionary:
	var name := path(row.uri)
	if name.is_empty() or FileAccess.get_sha256(name)!=name.get_file().get_basename(): return {}
	reader.language = str(row.get("language",""))
	var result: Dictionary = reader.read_files(name,false,true)
	if not str(result.get("path","")).is_empty():
		result.path = row.uri
		result.title = str(row.get("label",""))+"."+row.uri.get_extension()
		result.language = reader.language
	return result

static func storage(clear: bool) -> int:
	if clear and in_use: return -1
	if not DirAccess.dir_exists_absolute(folder()): return 0
	var host := Host.new()
	var reply := host.send({"op":"subtitle_storage","root":folder(),"clear":clear})
	host.close()
	return int(reply.get("bytes",0))
