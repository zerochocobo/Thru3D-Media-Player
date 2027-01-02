extends RefCounted
## The originals of pictures viewed from a share, a drive or a server, kept on this PC so that a folder seen once
## opens without the network (PhotoOriginals.kt). Files are named after a hash of the address: no path, account or
## title is written. The least recently viewed leave first. What may be kept is told per address, before it is opened.
const RESERVE := 1024*1024*1024 # left free on the disk whatever the limit says
const SCHEMES := ["smb","cloud","medialib","dlna"]
const SUFFIX := ".original"
var place := "user://pcvr-originals"
var _lock := Mutex.new() # _allowed, _known and _limit; never held while a file is read or written
var _limit := 0
var _allowed := {} # address: Vector2i is too small for a size, so [size, modified]; not positive: unknown
var _known := {} # key: {"file","size","modified","used","ext"}
var _read := false
var _tasks: Array[int] = []

static func key(uri: String) -> String: return uri.sha256_text().left(40)

## Zero keeps nothing and empties the folder. Files are looked at on another thread.
func set_limit(bytes: int) -> void:
	_lock.lock()
	_limit = maxi(0,bytes)
	_lock.unlock()
	_later(_settle)

func allow(uri: String,wanted: bool,size: int,modified: int) -> void:
	_lock.lock()
	_allowed.erase(uri)
	if wanted and uri.get_slice("://",0) in SCHEMES:
		_allowed[uri] = [size,modified]
		if _allowed.size()>256: _allowed.erase(_allowed.keys()[0])
	_lock.unlock()

## Whether the kept file may still be the picture the folder lists. Without facts from the listing only its
## server can tell: see unsure(). [limit]: as for a download, a larger one is not read ahead.
func holds(uri: String,limit: int) -> bool:
	_lock.lock()
	var entry: Dictionary = _known.get(key(uri),{})
	var facts: Array = _allowed.get(uri,[])
	var ok := _limit>0 and not entry.is_empty() and not facts.is_empty()
	if ok:
		# Two listings of one file may round its date differently.
		var other: bool = facts[0]>0 and facts[0]!=entry.size or facts[1]>0 and entry.modified>0 and absi(facts[1]-entry.modified)>=2000
		if other: _known.erase(key(uri))
		ok = not other and entry.size<=limit
		if other: DirAccess.remove_absolute(entry.file)
	_lock.unlock()
	return ok

## The size the kept file has when nothing but its server can say that it is unchanged, or 0.
func unsure(uri: String) -> int:
	_lock.lock()
	var facts: Array = _allowed.get(uri,[0,0])
	var size: int = _known.get(key(uri),{}).get("size",0) if facts[0]<=0 and facts[1]<=0 else 0
	_lock.unlock()
	return size

## On a worker. Empty: it has to be fetched.
func take(uri: String) -> Dictionary:
	var name := key(uri)
	_lock.lock()
	var entry: Dictionary = _known.get(name,{})
	_lock.unlock()
	if entry.is_empty(): return {}
	var bytes := FileAccess.get_file_as_bytes(entry.file)
	if bytes.size()!=entry.size:
		forget(uri)
		return {}
	var now := int(Time.get_unix_time_from_system()*1000)
	_lock.lock()
	# The name carries when it was last viewed: Godot cannot set a file's date.
	if is_same(_known.get(name),entry):
		var file := _path(name,entry.size,entry.modified,now,entry.ext)
		if DirAccess.rename_absolute(entry.file,file)==OK:
			entry.file = file
			entry.used = now
	_lock.unlock()
	return {"bytes":bytes,"name":"picture."+str(entry.ext)}

## Nothing waits for the disk: the picture is on its way to the screen already.
func keep(uri: String,name: String,bytes: PackedByteArray) -> void:
	_lock.lock()
	var facts: Array = _allowed.get(uri,[])
	# Not the file the folder lists: a server's own smaller version of it.
	var wanted: bool = not facts.is_empty() and not bytes.is_empty() and bytes.size()<=_limit and (facts[0]<=0 or facts[0]==bytes.size()) and not _known.has(key(uri))
	_lock.unlock()
	if wanted: _later(_store.bind(uri,name.get_extension().to_lower(),bytes,maxi(0,facts[1])))

func forget(uri: String) -> void:
	_lock.lock()
	_drop(key(uri))
	_lock.unlock()

func clear() -> void:
	_lock.lock()
	for name: String in _known.keys(): _drop(name)
	_allowed.clear() # one being written right now is not wanted either; every opening says so anew
	_lock.unlock()

func bytes_kept() -> int:
	_lock.lock()
	var all := 0
	for entry: Dictionary in _known.values(): all += entry.size
	_lock.unlock()
	return all

func shutdown() -> void:
	for task in _tasks: WorkerThreadPool.wait_for_task_completion(task)
	_tasks.clear()

func _later(work: Callable) -> void:
	for task in _tasks.duplicate():
		if not WorkerThreadPool.is_task_completed(task): continue
		WorkerThreadPool.wait_for_task_completion(task)
		_tasks.erase(task)
	_tasks.append(WorkerThreadPool.add_task(work))

func _path(name: String,size: int,modified: int,used: int,ext: String) -> String:
	return place.path_join("%s.%d.%d.%d.%s%s"%[name,size,modified,used,ext,SUFFIX])

func _drop(name: String) -> void:
	if not _known.has(name): return
	DirAccess.remove_absolute(_known[name].file)
	_known.erase(name)

func _settle() -> void:
	var found := {}
	var folder := DirAccess.open(place) if not _read else null
	if folder:
		for file in folder.get_files():
			var parts := file.trim_suffix(SUFFIX).split(".")
			var path := place.path_join(file)
			var whole := file.ends_with(SUFFIX) and parts.size()==5 and parts[1].is_valid_int() and parts[2].is_valid_int() and parts[3].is_valid_int()
			if whole and not found.has(parts[0]) and FileAccess.get_size(path)==int(parts[1]):
				found[parts[0]] = {"file":path,"size":int(parts[1]),"modified":int(parts[2]),"used":int(parts[3]),"ext":parts[4]}
			elif file.ends_with(SUFFIX) or file.ends_with(".part"): folder.remove(file) # cut short, or a second version
	_lock.lock()
	_read = true
	_known.merge(found)
	_prune()
	_lock.unlock()

func _store(uri: String,ext: String,bytes: PackedByteArray,modified: int) -> void:
	DirAccess.make_dir_recursive_absolute(place)
	var folder := DirAccess.open(place)
	if not folder or folder.get_space_left()<RESERVE+bytes.size(): return
	if ext.is_empty() or ext.length()>5 or not ext.is_valid_identifier(): ext = "jpg"
	var name := key(uri)
	var part := place.path_join("%s.%d.part"%[name,Time.get_ticks_usec()])
	var file := FileAccess.open(part,FileAccess.WRITE)
	if not file: return
	var whole := file.store_buffer(bytes)
	file.close()
	var now := int(Time.get_unix_time_from_system()*1000)
	var path := _path(name,bytes.size(),modified,now,ext)
	_lock.lock()
	# The limit may have become zero, or the picture private, while it was written.
	if whole and _limit>0 and _allowed.has(uri) and not _known.has(name) and DirAccess.rename_absolute(part,path)==OK:
		_known[name] = {"file":path,"size":bytes.size(),"modified":modified,"used":now,"ext":ext}
		_prune()
	_lock.unlock()
	if FileAccess.file_exists(part): DirAccess.remove_absolute(part)

func _prune() -> void:
	var all := 0
	for entry: Dictionary in _known.values(): all += entry.size
	if all<=_limit: return
	var oldest := _known.keys()
	oldest.sort_custom(func(a,b): return _known[a].used<_known[b].used)
	for name: String in oldest:
		if all<=_limit: break
		all -= _known[name].size
		_drop(name)
