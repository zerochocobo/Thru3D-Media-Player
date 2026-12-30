extends RefCounted
## Backend for the shared LocalLibraryPages flat view. Only explicit Windows
## directories. Never auto-scan a drive, chase junctions or index the installation.
const INDEX := "user://pcvr-library.json"
var path := INDEX
var roots := []
var entries := []
var built := 0
var guard := Mutex.new()
var host: Node
## A quiet pass compares the disk with the index after the list was opened. It
## reports nothing unless something changed.
const CHECK_MS := 60000
var checked := -CHECK_MS
var changes := 0 # edits made while a pass was reading the disk
## The current pass: thread, quiet, cancel, scanned, edits, side, result.
var worker: Thread
var job := {}
## Cancelled passes. One may still sit in a call to a sleeping drive, so
## nothing waits for them except closing the player.
var _retired := []
## True until the entries in memory are the ones on disk. Written by a thread.
var _unsaved := false
var writer: Thread
## The folders were chosen for the user and no scan of them has finished yet.
var _automatic := false
var _serial := 0
var _lists := []
var loading: Thread
var _waiting: Array[Callable] = []

func setup(owner: Node) -> void:
	host = owner
	if not FileAccess.file_exists(path): return
	# Tens of thousands of rows take longer to parse than one VR frame.
	loading = Thread.new()
	if loading.start(_load)!=OK:
		loading = null
		_accept(_read())

func _read() -> Dictionary:
	var saved = JSON.parse_string(FileAccess.get_file_as_string(path))
	return saved if saved is Dictionary and saved.get("roots") is Array and saved.get("entries") is Array else {}

func _load() -> void:
	_loaded.call_deferred(_read())

func _loaded(saved: Dictionary) -> void:
	if not loading: return
	loading.wait_to_finish()
	loading = null
	_accept(saved)
	var ready := _waiting
	_waiting = []
	for call in ready: call.call()

func _accept(saved: Dictionary) -> void:
	if saved.is_empty(): return
	roots = saved.roots
	entries = saved.entries
	built = int(saved.get("built",0))
	_automatic = saved.get("automatic",false)==true

func when_ready(action: Callable) -> void:
	if loading: _waiting.append(action)
	else: action.call_deferred()

## Once, for a library that never had any folder: the usual media folders. A
## first scan that was cut short by closing the player starts again.
func _first_use() -> void:
	if worker: return
	if _automatic and built==0 and not roots.is_empty():
		_start(false)
		return
	if FileAccess.file_exists(path) or not roots.is_empty(): return
	var next := []
	for kind in [OS.SYSTEM_DIR_MOVIES,OS.SYSTEM_DIR_MUSIC,OS.SYSTEM_DIR_DOWNLOADS,OS.SYSTEM_DIR_PICTURES]:
		var folder := usual_folder(kind)
		if _valid_root(folder) and not next.any(func(row): return _within(folder,row.path)): next.append({"path":folder,"name":folder.get_file()})
	if next.is_empty(): return
	_automatic = true
	_replace(next,[],0)
	_start(false)

func usual_folder(kind: int) -> String:
	return OS.get_system_dir(kind).replace("\\","/").simplify_path().trim_suffix("/")

func _start(silent: bool) -> bool:
	_serial += 1
	var pass_job := {"thread":Thread.new(),"quiet":silent,"cancel":false,"scanned":0,"result":null,"edits":changes,"side":".scan%d"%_serial}
	if pass_job.thread.start(_scan.bind(pass_job,roots.duplicate(true),entries),Thread.PRIORITY_LOW)!=OK: return false
	worker = pass_job.thread
	job = pass_job
	return true

## A file was deleted or renamed through the file actions of any list.
func changed(uri: String,result: Dictionary) -> void:
	if loading:
		_waiting.append(changed.bind(uri,result))
		return
	var moves := {}
	for move in result.get("moves",[]): moves[str(move.get("old_uri",""))] = move
	if result.get("deleted",false):
		moves[uri] = {}
		for row in entries:
			if str(row.uri).begins_with(preload("res://pcvr/files.gd").below(uri)): moves[row.uri] = {}
	if moves.is_empty() or not entries.any(func(row): return moves.has(row.uri)): return
	var next := []
	var told := []
	for row in entries:
		if not moves.has(row.uri):
			next.append(row)
			continue
		var move: Dictionary = moves[row.uri]
		told.append({"from":row.id,"to":str(row.id).get_base_dir().path_join(move.to) if move.has("new_uri") else ""})
		if not move.has("new_uri"): continue
		var moved: Dictionary = row.duplicate()
		moved.id = str(row.id).get_base_dir().path_join(move.to)
		moved.title = move.to
		moved.uri = move.new_uri
		next.append(moved)
	_replace(roots,next,built)
	if host and host.get("_shelf"): host._shelf.edited(told)

func _replace(folders: Array,items: Array,stamp: int) -> void:
	roots = folders
	entries = items
	built = stamp
	changes += 1
	_save()

func _save() -> void:
	_unsaved = true
	if writer: return
	writer = Thread.new()
	if writer.start(_write.bind(roots,entries,built,_automatic,writer))!=OK: writer = null

func _write(folders: Array,items: Array,stamp: int,automatic: bool,source: Thread) -> void:
	_written.call_deferred(_prepare(folders,items,stamp,".new",automatic),folders,items,automatic,source)

func _written(ok: bool,folders: Array,items: Array,automatic: bool,source: Thread) -> void:
	if not writer or writer!=source: return
	writer.wait_to_finish()
	writer = null
	if not is_same(items,entries) or not is_same(folders,roots) or automatic!=_automatic: _save()
	elif ok and _publish(".new"): _unsaved = false
	else: push_warning("Media library index not saved")

func gone(uri: String) -> bool:
	for row in entries:
		if row.uri!=uri: continue
		# An unplugged drive is not a deleted file.
		return not FileAccess.file_exists(row.id) and roots.any(func(root): return _within(row.id,root.path) and DirAccess.dir_exists_absolute(root.path))
	return false

func _prepare(folders: Array,items: Array,stamp: int,side: String,automatic := false) -> bool:
	var file := FileAccess.open(path+side,FileAccess.WRITE)
	if not file or not file.store_string(JSON.stringify({"roots":folders,"entries":items,"built":stamp,"automatic":automatic})): return false
	file.flush()
	if file.get_error()!=OK: return false
	file.close()
	return true

func _publish(side: String) -> bool:
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(path+side),ProjectSettings.globalize_path(path))==OK

func _discard(side: String) -> void:
	if FileAccess.file_exists(path+side): DirAccess.remove_absolute(ProjectSettings.globalize_path(path+side))

func status() -> Dictionary:
	var info := {"locations":roots.size(),"files":entries.size(),"built":built}
	if worker and not job.quiet: info.scan = _progress()
	return info

func _progress() -> Dictionary:
	guard.lock()
	var count := int(job.get("scanned",0))
	guard.unlock()
	return {"found":count,"files":count}

## Either view was opened: the first use picks folders, later ones compare the disk quietly.
func look() -> void:
	_first_use()
	if not worker and not roots.is_empty() and built>0 and Time.get_ticks_msec()-checked>=CHECK_MS: _start(true)

## Prepares the reply for every indexed file on its own thread. `done` receives
## the finished text and the identities that deleting or renaming will need.
func list_all(done: Callable) -> void:
	look()
	var lister := Thread.new()
	_lists.append(lister)
	if lister.start(_list.bind(entries,status(),done,lister))!=OK:
		_lists.erase(lister)
		done.call_deferred("",{})

func _list(items: Array,info: Dictionary,done: Callable,source: Thread) -> void:
	var known := {}
	var rows := []
	for row in items:
		var shown: Dictionary = row.duplicate()
		shown.erase("_stamp")
		rows.append(shown)
		if not str(row.get("_stamp","")).is_empty() and row.get("modified",0)>0:
			known[row.uri] = {"name":row.title,"local":row.id,"size":row.size,"modified":row.modified,"stamp":row._stamp,"kind":row.kind}
	var text := JSON.stringify({"state":"ready","source":"local","path":"library://all","all_files":true,"library":info,"entries":rows})
	_listed.call_deferred(text,known,done,source)

func _listed(text: String,known: Dictionary,done: Callable,source: Thread) -> void:
	if source not in _lists: return
	source.wait_to_finish()
	_lists.erase(source)
	done.call(text,known)

static func _within(path: String,root: String) -> bool:
	var dir := root.trim_suffix("/").to_lower()
	return path.to_lower()==dir or path.to_lower().begins_with(dir+"/")

func _allowed(path: String) -> bool:
	if path.length()<3 or path.substr(1,2)!=":/" or path.contains("\\") or path.contains("..") or path.count(":")!=1: return false
	if path.simplify_path().trim_suffix("/")!=path.trim_suffix("/"): return false
	return not _within(path,preload("res://pcvr/portable.gd").install_dir(OS.get_executable_path())) and not _within(path,OS.get_user_data_dir())

func _valid_root(path: String) -> bool:
	if not _allowed(path) or not DirAccess.dir_exists_absolute(path): return false
	var parent := path.left(3)
	for name in path.substr(3).split("/",false):
		var dir := DirAccess.open(parent)
		if not dir or dir.is_link(name): return false
		parent = parent.path_join(name)
	return true

func _children(path: String) -> Array:
	var result := []
	if path.is_empty():
		for row in host._volumes(): result.append({"name":row.title,"path":row.id})
	elif _allowed(path):
		var dir := DirAccess.open(path)
		if dir:
			for folder in dir.get_directories():
				if dir.is_link(folder): continue
				var child := path.path_join(folder)
				if _allowed(child): result.append({"name":folder,"path":child})
	return result

func request(q: Dictionary) -> Dictionary:
	var reply := {"state":"ready","server_id":"local","all_files":true}
	var failed := {"state":"error","error":"Library update failed"}
	match q.action:
		"local_folders":
			reply.path = str(q.get("path",""))
			reply.folders = _children(reply.path)
		"local_locations":
			_drop_quiet()
			if worker: return failed
			var next := []
			for value in q.paths:
				var folder := str(value)
				if not _allowed(folder) or (not roots.any(func(row):return row.path==folder) and not _valid_root(folder)): return failed
				next.append({"path":folder,"name":folder.get_file() if not folder.ends_with("/") else folder})
			var retained := entries.filter(func(row):return next.any(func(r):return _within(row.id,r.path)))
			_automatic = false
			_replace(next,retained,0)
		"local_scan":
			if roots.is_empty(): return {"state":"error","error":"Choose a folder"}
			_drop_quiet()
			if not worker and not _start(false): return failed
			reply.scan = _progress()
		"local_cancel":
			cancel()
			if _automatic:
				_automatic = false
				_save()
		"local_clear":
			_drop_quiet()
			if worker: return failed
			_automatic = false
			_replace(roots.map(func(row):return {"name":row.name,"path":row.path}),[],0)
			if host.get("_shelf"): host._shelf.clear()
		"local_forget":
			reply.uri = str(q.get("uri",""))
			changed(reply.uri,{"deleted":true})
		"local_status": pass
		_: return failed
	reply.chosen = roots
	reply.local = status()
	return reply

func cancel() -> void:
	guard.lock()
	job.cancel = true
	guard.unlock()

func _drop_quiet() -> void:
	if not worker or not job.quiet: return
	cancel()
	_retired.append(worker)
	worker = null
	job = {}

func _tell() -> void:
	if worker and not job.quiet and host:
		host.media_list.emit(0,JSON.stringify({"state":"local_scan","source":"medialib","server_id":"local","scan":_progress()}))

func _cancelled(pass_job: Dictionary) -> bool:
	guard.lock()
	var stop: bool = pass_job.cancel
	guard.unlock()
	return stop

func _count(pass_job: Dictionary,count: int) -> void:
	guard.lock()
	pass_job.scanned = count
	guard.unlock()

func _scan(pass_job: Dictionary,folders: Array,previous: Array) -> void:
	var silent: bool = pass_job.quiet
	var items := []
	var storage: Object = ClassDB.instantiate("PcvrStorage") if ClassDB.class_exists("PcvrStorage") else null
	# Opening every file for its identity is the slow part. A quiet pass keeps
	# what it knows. Deleting checks the identity again anyway.
	var known := {}
	for row in previous: known[row.uri] = row
	var told := Time.get_ticks_msec()
	var visited := {}
	var offline := []
	for root in folders:
		var pending := []
		if not _valid_root(root.path):
			root.state = "missing"
			offline.append(root.path)
		else:
			pending.append(root.path)
			root.state = "ok"
		while not pending.is_empty() and not _cancelled(pass_job):
			var place := str(pending.pop_back())
			if visited.has(place.to_lower()): continue
			visited[place.to_lower()] = true
			var dir := DirAccess.open(place)
			if not dir or dir.list_dir_begin()!=OK:
				offline.append(place)
				root.state = "missing"
				continue
			var name := dir.get_next()
			while not name.is_empty() and not _cancelled(pass_job):
				var full := place.path_join(name)
				if name not in [".",".."] and not dir.is_link(name) and _allowed(full):
					if dir.current_is_dir(): pending.append(full)
					else:
						var kind := str(host.library_kind(name))
						if not kind.is_empty():
							var row := {"id":full,"title":name,"kind":kind,"container":false,
								"uri":host.video_uri(full),"size":maxi(0,FileAccess.get_size(full)),
								"modified":FileAccess.get_modified_time(full)*1000}
							var old: Dictionary = known.get(row.uri,{})
							if silent and old.get("size")==row.size and old.get("modified")==row.modified and old.has("_stamp"): row._stamp = old._stamp
							else: row._stamp = storage.file_stamp(full) if storage else ""
							row.can_delete = not row._stamp.is_empty()
							row.can_rename = row.can_delete
							items.append(row)
							if Time.get_ticks_msec()-told>400:
								told = Time.get_ticks_msec()
								_count(pass_job,items.size())
								_tell.call_deferred()
				name = dir.get_next()
			dir.list_dir_end()
			_count(pass_job,items.size())
		if _cancelled(pass_job): break
		# A drive can disappear during enumeration without an I/O error.
		if root.state=="ok" and not DirAccess.dir_exists_absolute(root.path):
			root.state = "missing"
			offline.append(root.path)
	if not offline.is_empty() and not _cancelled(pass_job):
		var seen := {}
		for row in items: seen[str(row.id).to_lower()] = true
		for row in previous:
			if _cancelled(pass_job): break
			var key := str(row.id).to_lower()
			if not seen.has(key) and offline.any(func(place):return _within(key,place)):
				items.append(row)
				seen[key] = true
	for root in folders:
		if _cancelled(pass_job): break
		root.files = items.filter(func(row):return _within(row.id,root.path)).size()
	var stamp := int(Time.get_unix_time_from_system())
	var same := silent and not _cancelled(pass_job) and items.size()==previous.size() and items.all(func(row):
		var old: Dictionary = known.get(row.uri,{})
		return old.get("kind")==row.kind and old.get("size")==row.size and old.get("modified")==row.modified and old.get("_stamp")==row._stamp)
	var prepared := not same and not _cancelled(pass_job) and _prepare(folders,items,stamp,pass_job.side)
	guard.lock()
	pass_job.result = {"roots":folders,"entries":items,"built":stamp,"prepared":prepared,"same":same}
	guard.unlock()
	_finished.call_deferred(pass_job)

func _finished(pass_job: Dictionary) -> void:
	var source: Thread = pass_job.thread
	if source in _retired:
		source.wait_to_finish()
		_retired.erase(source)
		_discard(pass_job.side)
		return
	if source!=worker: return
	source.wait_to_finish()
	worker = null
	checked = Time.get_ticks_msec()
	var result: Dictionary = pass_job.result
	var stopped: bool = pass_job.cancel
	if pass_job.edits!=changes and not stopped:
		# Deleted or renamed while the disk was being read. Read it once more.
		_discard(pass_job.side)
		if not pass_job.quiet: _start(false)
		return
	if pass_job.quiet and (result.same or stopped):
		_discard(pass_job.side)
		return
	var outcome := "cancelled" if stopped else ("done" if result.prepared and _adopt(result,pass_job.side) else "failed")
	if outcome!="done": _discard(pass_job.side)
	host.media_list.emit(0,JSON.stringify({"state":"local_scan_end","source":"medialib","server_id":"local",
		"outcome":outcome,"quiet":pass_job.quiet,"files":result.entries.size(),"unavailable":result.roots.filter(func(row):return row.get("state","")!="ok").size()}))

func _adopt(result: Dictionary,side: String) -> bool:
	if not _publish(side): return false
	roots = result.roots
	entries = result.entries
	built = result.built
	_automatic = false
	if writer: _unsaved = true # an older write is on its way to the same file
	else: _unsaved = false
	return true

func shutdown() -> void:
	guard.lock()
	var finished: bool = job.get("result")!=null and not job.cancel
	guard.unlock()
	cancel()
	for thread in [worker,writer,loading]+_retired+_lists:
		if thread: thread.wait_to_finish()
	if worker:
		if finished and job.result.prepared and job.edits==changes: _adopt(job.result,job.side)
		else: _discard(job.side)
	if _unsaved and _prepare(roots,entries,built,".new",_automatic): _publish(".new")
	worker = null
	job = {}
	writer = null
	loading = null
	_retired.clear()
	_lists.clear()
	_waiting.clear()
	host = null
