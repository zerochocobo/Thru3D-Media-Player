extends RefCounted
## PDF pages for the picture viewer and the book. Each document has its own helper, which
## reads the file in pieces and ends when the last reader lets go. Pages stay in memory.
const MediaUri := preload("res://scripts/media_uri.gd")
const Pages := preload("res://scripts/pdf_pages.gd")
const EDGE := 4096
const DOCUMENTS := 8
const KEPT := 4
const OPEN_MS := 120000
const PAGE_MS := 45000
const IDLE_MS := 120000 # A page left on screen needs no helper. The next one starts it again.
const ERRORS := ["PDF_NETWORK_UNAVAILABLE","PDF_PAGE_LIMIT","PDF_NOT_SEEKABLE","PDF_PASSWORD_UNSUPPORTED","PDF_UNAVAILABLE"]
var owner: WeakRef
var open := {}
var _retired := [] # Helpers that were stopped. Their threads may still wait for a share that is gone.

func _init(node: Node) -> void: owner = weakref(node)

static func program() -> String:
	return preload("res://pcvr/services.gd").new().program().get_base_dir().path_join("Thru3D-Pdf.exe")

## A drive or a share the user opened. Anything else is not a document path.
static func local_path(uri: String) -> String:
	if not uri.begins_with("file://"): return ""
	var path := MediaUri.decode_path(uri.trim_prefix("file://"))
	if path.begins_with("/") and path.substr(2,2)==":/": path = path.substr(1)
	var share := path.begins_with("//") and path.length()>4 and path[2] not in ["/","?","."] and not path.contains(":")
	if not (path.substr(1,2)==":/" or share) or path.contains("\\") or "/../" in path: return ""
	return path

class Document extends RefCounted:
	var uri := ""
	var hint := {}
	var refs := 1
	var count := 0
	var expired := false
	var locating := false
	var helper: Helper
	var lock := Mutex.new()
	var jobs := []
	var given := [] # Taken by the helper's thread, answer not seen here yet.
	var kept := {}
	var order := []
	var last := 0
	var used := 0

## A process and the thread that talks to it. Once stopped it never comes back: the next page
## starts another, and whatever this one still says is ignored.
class Helper extends RefCounted:
	var child := {}
	var thread := Thread.new()
	var wake := Semaphore.new()
	var ended := false

func has(key: String) -> bool: return open.has(key)

func start(id: int,uri: String,hint: Dictionary) -> bool:
	if open.size()>=DOCUMENTS or not Pages.named(uri) or not FileAccess.file_exists(program()): return false
	var document := Document.new()
	document.uri = uri
	document.hint = hint
	open[str(id)] = document
	if _locate(str(id),document): return true
	open.erase(str(id))
	return false

func _locate(key: String,document: Document) -> bool:
	if document.locating: return true
	document.locating = _find(key,document)
	return document.locating

func _find(key: String,document: Document) -> bool:
	if document.uri.begins_with("file://"):
		var path := local_path(document.uri)
		if path.is_empty(): return false
		_located.call_deferred({"source":{"file":path}},key,document)
		return true
	return owner.get_ref()._photo_source(document.uri,_located.bind(key,document))>0

func _located(reply: Dictionary,key: String,document: Document) -> void:
	document.locating = false
	if open.get(key)!=document or document.expired: return
	var source: Dictionary = reply.get("source",{})
	if source.is_empty():
		_opened(key,document,{"error":"PDF_NETWORK_UNAVAILABLE"})
		return
	var request := {"op":"open"}
	for name in ["file","url","headers","proxy"]:
		if source.has(name): request[name] = source[name]
	_reap()
	var helper := Helper.new()
	helper.child = preload("res://pcvr/children.gd").start(program(),[])
	if helper.child.is_empty():
		_opened(key,document,{"error":"PDF_UNAVAILABLE"})
		return
	document.lock.lock()
	document.helper = helper
	document.jobs.push_front(request)
	document.lock.unlock()
	helper.wake.post()
	if helper.thread.start(_serve.bind(key,document,helper))!=OK:
		_stop(document)
		_opened(key,document,{"error":"PDF_UNAVAILABLE"})

## Runs on the helper's thread until the helper ends or is stopped.
func _serve(key: String,document: Document,helper: Helper) -> void:
	while true:
		helper.wake.wait()
		document.lock.lock()
		var done := helper.ended
		var job: Dictionary = document.jobs.pop_front() if not done and not document.jobs.is_empty() else {}
		if not job.is_empty(): document.given.append(job)
		var request := job.duplicate()
		document.lock.unlock()
		if done: return
		if job.is_empty(): continue
		_watch.call_deferred(key,document,helper,job)
		var reply := _exchange(helper.child.stdio,request,key,document)
		_answered.call_deferred(key,document,helper,job,reply)
		if reply.is_empty(): return

func _exchange(pipe: FileAccess,request: Dictionary,key: String,document: Document) -> Dictionary:
	request.erase("callback")
	request.erase("retried")
	var data := JSON.stringify(request).to_utf8_buffer()
	var size := PackedByteArray()
	size.resize(4)
	size.encode_u32(0,data.size())
	if not pipe.store_buffer(size) or not pipe.store_buffer(data): return {}
	data.fill(0)
	while true:
		var header := pipe.get_buffer(4)
		var size_of := header.decode_u32(0) if header.size()==4 else 0
		if size_of<1 or size_of>65535: return {}
		var text := pipe.get_buffer(size_of)
		var reply: Variant = JSON.parse_string(text.get_string_from_utf8())
		if not reply is Dictionary: return {}
		if reply.has("received"):
			_progress.call_deferred(key,document,reply)
			continue
		if reply.has("bytes"):
			var length := int(reply.bytes)
			if length<1 or length>64*1024*1024: return {}
			reply.bytes = pipe.get_buffer(length)
			if reply.bytes.size()!=length: return {}
		return reply
	return {}

func _progress(key: String,document: Document,reply: Dictionary) -> void:
	if open.get(key)==document and not document.count and not document.expired:
		owner.get_ref().archive_ready.emit(int(key),JSON.stringify({"state":"loading","received":reply.received,"total":reply.total}))

## A server that stops answering, or a page that never finishes drawing, ends the helper.
func _watch(key: String,document: Document,helper: Helper,job: Dictionary) -> void:
	if open.get(key)!=document or document.helper!=helper: return
	owner.get_ref().get_tree().create_timer((OPEN_MS if job.op=="open" else PAGE_MS)/1000.0).timeout.connect(
		_answered.bind(key,document,helper,job,{}))

## The first answer to a job counts, be it the helper's or the clock's.
func _answered(key: String,document: Document,helper: Helper,job: Dictionary,reply: Dictionary) -> void:
	if open.get(key)!=document or document.helper!=helper: return
	document.lock.lock()
	var at := document.given.find_custom(func(row): return is_same(row,job))
	if at>=0: document.given.remove_at(at)
	document.lock.unlock()
	if at<0: return
	if reply.is_empty():
		reply = {"error":"PDF_UNAVAILABLE" if document.uri.begins_with("file://") else "PDF_NETWORK_UNAVAILABLE"}
		_stop(document)
	if job.op=="open":
		_opened(key,document,reply)
		return
	# A lent address runs out, or a sleeping server drops the connection. Ask for it once more.
	var lost: bool = reply.get("error","")=="PDF_NETWORK_UNAVAILABLE"
	if lost: _stop(document)
	if lost and job.has("callback") and not job.get("retried",false):
		job.retried = true
		document.jobs.push_front(job)
	else:
		if reply.has("bytes"): _keep(document,_slot(job),reply.bytes)
		if job.has("callback"):
			if job.callback.is_valid(): job.callback.call({"bytes":reply.get("bytes",PackedByteArray()),"error":str(reply.get("error",""))})
			if open.get(key)!=document: return
			_ahead(document,job)
	# One damaged page or one lost connection must not take the waiting pages with it.
	if not document.helper:
		document.jobs = document.jobs.filter(func(row): return row.has("callback"))
		if not document.jobs.is_empty() and not _locate(key,document): _fail(document,"PDF_NETWORK_UNAVAILABLE")
	else:
		_next(document)
		_rest(key,document)

func _rest(key: String,document: Document) -> void:
	document.used += 1
	var used := document.used
	owner.get_ref().get_tree().create_timer(IDLE_MS/1000.0).timeout.connect(func():
		if open.get(key)!=document or document.used!=used: return
		document.lock.lock()
		var idle := document.jobs.is_empty() and document.given.is_empty()
		document.lock.unlock()
		if idle: _stop(document))

func _opened(key: String,document: Document,reply: Dictionary) -> void:
	if open.get(key)!=document: return
	if document.count:
		# Opened again for a waiting page. The document must still be the same one.
		if int(reply.get("pages",0))!=document.count:
			_stop(document)
			_fail(document,str(reply.get("error","PDF_UNAVAILABLE")))
		else: _next(document)
		return
	var count := int(reply.get("pages",0))
	if count<1 or count>20000:
		_stop(document)
		_refuse(key,document,str(reply.get("error","PDF_UNAVAILABLE")))
		return
	document.count = count
	if document.hint.get("reading_cover",false)==true:
		document.lock.lock()
		document.jobs.append({"op":"page","index":0,"edge":384,"callback":_covered.bind(key,document)})
		document.lock.unlock()
		_next(document)
		return
	_ready(key,document,"")

func _refuse(key: String,document: Document,error: String) -> void:
	if open.get(key)==document: owner.get_ref().archive_ready.emit(int(key),JSON.stringify({"state":"error","error":error if error in ERRORS else "PDF_UNAVAILABLE"}))

func _covered(reply: Dictionary,key: String,document: Document) -> void:
	if document.expired: _refuse(key,document,"PDF_NETWORK_UNAVAILABLE")
	else: _ready(key,document,Marshalls.raw_to_base64(reply.bytes) if not reply.bytes.is_empty() else "")

func _ready(key: String,document: Document,cover: String) -> void:
	var rows := []
	for page in document.count:
		rows.append({"title":"%05d.png"%(page+1),"kind":"image","uri":"pdfpage://%s/%d"%[key,page],"pdf_page":page,"pdf_pages":document.count})
	var hint := document.hint.duplicate()
	hint.erase("reading_cover")
	var result := {"state":"ready","session":key,"source_file":hint,"entries":rows}
	if not cover.is_empty(): result.cover_jpg = cover
	owner.get_ref().archive_ready.emit(int(key),JSON.stringify(result))

func retain(key: String) -> bool:
	var document: Document = open.get(key)
	if not document or document.expired or not document.count: return false
	document.refs += 1
	return true

func release(key: String) -> void:
	var document: Document = open.get(key)
	if not document: return
	document.refs -= 1
	if document.refs>0: return
	open.erase(key)
	_stop(document)
	document.jobs = []
	document.kept.clear()

## The account behind these documents is gone or changed. Whoever still waits is told.
func expire(account: String) -> void:
	for key in open.keys():
		var document: Document = open[key]
		if document.expired or document.uri.begins_with("file://") or document.uri.get_slice("/",2)!=account: continue
		document.expired = true
		_stop(document)
		document.kept.clear()
		document.order.clear()
		if document.count: _fail(document,"PDF_NETWORK_UNAVAILABLE")
		else: _refuse.call_deferred(key,document,"PDF_NETWORK_UNAVAILABLE")

func page(uri: String,callback: Callable,edge := EDGE) -> bool:
	var key := uri.get_slice("/",2)
	var document: Document = open.get(key)
	var at := int(uri.get_slice("/",3))
	if not document or document.expired or at<0 or at>=document.count or uri!="pdfpage://%s/%d"%[key,at]: return false
	var job := {"op":"page","index":at,"edge":clampi(edge,256,EDGE),"callback":callback}
	if document.kept.has(_slot(job)):
		callback.call_deferred({"bytes":document.kept[_slot(job)],"error":""})
		_touch(document,_slot(job))
		_ahead(document,job)
		_next(document)
		return true
	document.lock.lock()
	for row in document.given:
		if row.get("ahead",false) and _slot(row)==_slot(job) and not row.has("callback"):
			row.callback = callback # Being drawn already.
			document.lock.unlock()
			return true
	# Pages drawn ahead give way. Readers asked earlier are still answered first.
	document.jobs = document.jobs.filter(func(row): return row.has("callback") or row.op=="open")
	var dropped: Dictionary = document.jobs.pop_front() if document.jobs.size()>24 and document.jobs[0].op!="open" else {}
	document.jobs.append(job)
	document.lock.unlock()
	if not dropped.is_empty() and dropped.callback.is_valid(): dropped.callback.call_deferred({"bytes":PackedByteArray(),"error":""})
	if not document.helper and not _locate(key,document):
		document.jobs.erase(job)
		return false
	_next(document)
	return true

func _next(document: Document) -> void:
	if document.helper: document.helper.wake.post()

static func _slot(job: Dictionary) -> Vector2i: return Vector2i(job.index,job.edge)

func _touch(document: Document,slot: Vector2i) -> void:
	document.order.erase(slot)
	document.order.append(slot)

func _keep(document: Document,slot: Vector2i,bytes: PackedByteArray) -> void:
	document.kept[slot] = bytes
	_touch(document,slot)
	while document.order.size()>KEPT: document.kept.erase(document.order.pop_front())

## The two pages the reader is heading for, so a turn does not wait for drawing.
func _ahead(document: Document,job: Dictionary) -> void:
	if int(job.edge)<1024 or not document.helper: return
	var step := -1 if int(job.index)<document.last else 1
	document.last = job.index
	document.lock.lock()
	if document.jobs.any(func(row): return row.has("callback")):
		document.lock.unlock()
		return
	document.jobs = []
	for distance in [1,2]:
		var next := {"op":"page","index":int(job.index)+step*distance,"edge":job.edge,"ahead":true}
		if next.index>=0 and next.index<document.count and not document.kept.has(_slot(next)): document.jobs.append(next)
	document.lock.unlock()

func _fail(document: Document,error: String) -> void:
	var waiting := document.jobs
	document.jobs = []
	for job in waiting:
		if job.has("callback") and job.callback.is_valid(): job.callback.call_deferred({"bytes":PackedByteArray(),"error":error})

## Ends the helper without waiting for it. Pages it had in hand go back to the front of the queue.
func _stop(document: Document) -> void:
	document.lock.lock()
	var helper := document.helper
	document.helper = null
	if helper: helper.ended = true
	document.jobs = document.given.filter(func(row): return row.has("callback"))+document.jobs
	document.given = []
	document.lock.unlock()
	if helper:
		if OS.is_process_running(helper.child.get("pid",0)): preload("res://pcvr/children.gd").end(helper.child.pid)
		helper.wake.post()
		_retired.append(helper)
	_reap()

func _reap(wait := false) -> void:
	for helper in _retired.duplicate():
		if helper.thread.is_alive() and not wait: continue
		if helper.thread.is_started(): helper.thread.wait_to_finish()
		_retired.erase(helper)

func shutdown() -> void:
	for document in open.values(): _stop(document)
	open.clear()
	_reap(true)
