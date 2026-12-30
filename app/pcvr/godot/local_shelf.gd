extends RefCounted
## The local library's media-server view: films, series, NFO details and artwork, as the headset's own code
## recognises them (WindowsLibrary.kt). local_index.gd decides which folders and when they are read again.
const Host := preload("res://pcvr/services.gd")
const Sources := preload("res://pcvr/sources.gd")
const Thumbnail := preload("res://pcvr/local_thumbnail.gd")
const Volume := preload("res://pcvr/volume.gd")
const MISSING := {"state":"error","error":"Cover unavailable"}
var folder := "user://local-library"
var host: Node
var lock := Mutex.new()
var closing := false
var playing := false
var frames := {} # name -> what to take the picture from, the page on screen last
var failed := {}
var making := false
var _host: RefCounted
var _reader: RefCounted
var _comics: RefCounted # Reads the front pages, apart from the comic that is open.
var _front: Thread
var _tasks := []
var waiting := {} # ticket -> a page that needs the folders to be read first
var _keeper: Thread
var _wanted := {}
var _shown: Variant = null # the folders the service has something to show for
var _current := -1 # and the state of the index it has read

var _cleared := false # Nothing is read again until the user updates the library.

func setup(owner: Node) -> void: host = owner

func _call(action: String, extra := {}) -> Dictionary:
	if closing: return {}
	if not _host: _host = Host.new()
	return _host.send({"op":"library","action":action,"folder":ProjectSettings.globalize_path(folder)}.merged(extra))

static func kinds() -> Dictionary:
	var files := preload("res://pcvr/files.gd")
	var out := {}
	for list in [files.IMAGE_EXTENSIONS,files.VIDEO_EXTENSIONS,["iso","pdf"],files.MUSIC,files.BOOK_FORMATS,files.COMIC_FORMATS,files.Scenes.EXTENSIONS]:
		for ext in list:
			var kind: String = files.media_kind("a."+ext)
			if not kind.is_empty(): out[str(ext)] = kind
	return out

## On a worker.
func answer(q: Dictionary) -> Dictionary:
	if q.has("_failed"): return {"state":"error","error":"Library update failed"}
	lock.lock()
	var reply := _ask(q)
	lock.unlock()
	if q.action!="cover" or reply.get("state")=="error": return reply
	if reply.has("frame"):
		return {"state":"error","error":"Cover pending","frame":reply.frame} if not failed.has(reply.frame.name) else MISSING
	var bytes := PackedByteArray()
	if reply.has("image"): bytes = Marshalls.base64_to_raw(reply.image)
	elif FileAccess.get_size(str(reply.get("path","")))<=48*1024*1024: bytes = FileAccess.get_file_as_bytes(reply.path)
	return Sources._cover(bytes,int(q.get("max_width",512)),48*1024*1024)

## A page that was asked for. What is known is shown at once; the first reading, or other folders, are waited for.
func request(index: RefCounted, q: Dictionary, ticket: int, run: Callable) -> void:
	if q.action=="preview": # beside the film, whether or not the library holds it
		run.call()
		return
	if _cleared:
		if index.built<=0:
			run.call()
			return
		_cleared = false
	var wanted := {"roots":index.roots.map(func(row): return str(row.path).trim_suffix("/")),"stamp":index.built}
	var known: bool = wanted.roots==_shown
	if known: run.call()
	else: waiting[ticket] = {"q":q,"run":run}
	if known and _current>=wanted.stamp: return
	_wanted = wanted
	if not _keeper: _keep_up()

func cancel(ticket: int) -> void: waiting.erase(ticket)

func _keep_up() -> void:
	_keeper = Thread.new()
	if _keeper.start(_sync.bind(_wanted))!=OK:
		_keeper = null
		_flush(true)

## Reading the folders happens in the service. This asks how far it is.
func _sync(wanted: Dictionary) -> void:
	var refused := 0
	var stale := false
	while not closing and not _cleared:
		lock.lock()
		var state := _call("sync",wanted.merged({"kinds":kinds(),"own":[preload("res://pcvr/portable.gd").install_dir(OS.get_executable_path()),OS.get_user_data_dir()]}))
		lock.unlock()
		if state.get("ready",false):
			_synced.call_deferred(wanted,true)
			return
		if state.has("error"): break
		if state.is_empty():
			refused += 1
			if refused>2: break
		elif state.get("usable",false) and not stale:
			stale = true
			_known.call_deferred(wanted.roots)
		OS.delay_msec(120)
	_synced.call_deferred(wanted,false)

func _known(roots: Array) -> void:
	_shown = roots
	_flush()

func _synced(wanted: Dictionary, ok: bool) -> void:
	if closing or not _keeper: return
	_keeper.wait_to_finish()
	_keeper = null
	if _cleared:
		_flush()
		return
	var updated: bool = ok and _shown==wanted.roots # pages were shown before this was read
	if ok:
		_shown = wanted.roots
		_current = wanted.stamp
	if _wanted!=wanted: _keep_up()
	if _wanted.roots==wanted.roots: _flush(not ok)
	if updated: host.media_list.emit(0,JSON.stringify({"state":"local_scan_end","source":"medialib","server_id":"local","outcome":"done","quiet":true,"files":0,"unavailable":0}))

func _flush(failed_now := false) -> void:
	var ready := waiting
	waiting = {}
	for row in ready.values():
		if failed_now: row.q._failed = true
		row.run.call()

func _ask(q: Dictionary) -> Dictionary:
	var query := {}
	for key in q: if not str(key).begins_with("_"): query[key] = q[key]
	if q.action=="preview" and str(q.get("uri","")).begins_with("file://"): query.path = Sources.MediaUri.decode_path(str(q.uri).trim_prefix("file://"))
	var reply := _call("query",{"query":query})
	if reply.is_empty(): return {"state":"error","error":"Server unavailable"}
	if reply.has("error"): return {"state":"error","error":reply.error}
	if not Sources.crop_preview(reply): return {"state":"error","error":"Server unavailable"}
	reply.state = "ready"
	return reply

func edited(moves: Array) -> void:
	if moves.is_empty() or (not _host and not FileAccess.file_exists(folder.path_join("index.json"))): return
	_current = -2 # the next page reads the folders again, behind what is known
	_aside("edit",{"moves":moves})

func clear() -> void:
	_cleared = true
	frames.clear()
	failed.clear()
	_shown = null
	_current = -1
	if not DirAccess.dir_exists_absolute(folder): return
	_aside("clear",{})

func _aside(action: String, extra: Dictionary) -> void:
	for task in _tasks.duplicate():
		if task.is_alive(): continue
		task.wait_to_finish()
		_tasks.erase(task)
	var task := Thread.new()
	if task.start(_locked.bind(action,extra))==OK: _tasks.append(task)

func _locked(action: String, extra: Dictionary) -> void:
	lock.lock()
	_call(action,extra)
	lock.unlock()

## A film without a poster shows a picture from itself, a comic its front page. The card asks again once it exists.
func make(frame: Dictionary) -> void:
	frames.erase(frame.name)
	frames[frame.name] = frame
	if making: return
	making = true
	if not _reader: _reader = Thumbnail.new()
	while not frames.is_empty() and not closing:
		if playing:
			await host.get_tree().create_timer(0.5).timeout
			continue
		var name: String = frames.keys().back()
		var next: Dictionary = frames[name]
		frames.erase(name)
		var bytes := await _read(next)
		if closing: break
		if bytes.is_empty() or not _keep(name,bytes): failed[name] = true
		host.media_list.emit(0,JSON.stringify({"state":"local_covers","source":"medialib","server_id":"local","added":[next.id]}))
	if _comics and not closing:
		_comics.close()
		_comics = null
	making = false

static func _first_page(reader: RefCounted, path: String) -> PackedByteArray:
	var reply: Dictionary = reader.send({"op":"cover","file":path})
	var page := Marshalls.base64_to_raw(reply.bytes) if reply.get("bytes") is String else PackedByteArray()
	if page.is_empty(): return page
	var made := Sources._cover(page,512,24*1024*1024)
	if made.has("image"): return made.image.save_jpg_to_buffer(0.86)
	return preload("res://pcvr/fetched_thumbnail.gd")._shrink(path,page).get("jpeg",PackedByteArray())

func _comic(path: String) -> PackedByteArray:
	if not _comics: _comics = Volume.new()
	_front = Thread.new()
	if _front.start(_first_page.bind(_comics,path),Thread.PRIORITY_LOW)!=OK:
		_front = null
		return PackedByteArray()
	while not closing and _front.is_alive(): await host.get_tree().process_frame
	if closing: return PackedByteArray() # shutdown() waits for it.
	var picture: PackedByteArray = _front.wait_to_finish()
	_front = null
	return picture

func _read(frame: Dictionary) -> PackedByteArray:
	if frame.kind=="comic": return await _comic(frame.path)
	var id: int = _reader.start(JSON.stringify({"uri":host.video_uri(frame.path),"kind":frame.kind}))
	if id<=0: return PackedByteArray()
	var end := Time.get_ticks_msec()+12000
	while not closing and Time.get_ticks_msec()<end:
		var state := str(JSON.parse_string(_reader.poll(id)).state)
		if state=="ready": return _reader.take(id)
		if state!="reading": break
		await host.get_tree().process_frame
	_reader.cancel(id)
	return PackedByteArray()

func _keep(name: String, bytes: PackedByteArray) -> bool:
	var place := folder.path_join("frames")
	DirAccess.make_dir_recursive_absolute(place)
	var file := FileAccess.open(place.path_join(name+".new"),FileAccess.WRITE)
	if not file or not file.store_buffer(bytes): return false
	file.close()
	return DirAccess.rename_absolute(place.path_join(name+".new"),place.path_join(name))==OK

func shutdown() -> void:
	closing = true
	if _reader: _reader.shutdown()
	if _comics: _comics.abort()
	if _front: _front.wait_to_finish()
	_front = null
	if _comics: _comics.close()
	_comics = null
	waiting.clear()
	if _keeper: _keeper.wait_to_finish()
	_keeper = null
	for task in _tasks: task.wait_to_finish()
	_tasks.clear()
	lock.lock()
	if _host: _host.close()
	_host = null
	lock.unlock()
	host = null
