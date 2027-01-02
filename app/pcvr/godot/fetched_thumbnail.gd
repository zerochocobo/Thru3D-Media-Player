extends RefCounted
## List pictures that are not one local file decoded on the spot: the picture that stands for a folder, a
## picture of a DLNA server, the cover beside the films of a drive, the small picture a drive has of a film
## (LocalThumbnailPrefetch.kt). One at a time.
const FIRST := 1 << 32
const MOST := 32*1024*1024
const COVER := 2*1024*1024
const Images := preload("res://pcvr/files.gd").IMAGE_EXTENSIONS
const MediaUri := preload("res://scripts/media_uri.gd")
var fetch: Callable # as fetch_photo() of the sources
var fetch_small: Callable # (item, callback({"result","picture"})) -> int: the drive's own small picture
var fetch_url: Callable # the same for an address a DLNA server named itself
var children: Callable # (uri of a DLNA folder, how many, callback({"entries"})) -> int
var _id := FIRST
var _busy := false
var _threads := []
var _thread: Thread
var _path := ""
var _reply := {}

static func eligible(item: Dictionary) -> bool:
	var scheme := str(item.get("uri","")).get_slice("://",0)
	if item.get("kind")=="folder": return scheme=="dlna" or scheme=="file" and not _place(item.uri).begins_with("//")
	return item.get("kind")=="image" and scheme in ["dlna","cloud"] or scheme=="cloud" and item.get("thumb",false)

static func _place(uri: String) -> String:
	var path := MediaUri.decode_path(uri.trim_prefix("file://"))
	return path.substr(1) if path.begins_with("/") and path.substr(2,1)==":" else path

func start(item: Dictionary) -> int:
	_threads = _threads.filter(_unfinished)
	if _busy or not _threads.is_empty(): return -1
	_id += 1
	_busy = true
	var id := _id
	_reply = {"uri":item.uri,"state":"reading","sampled":0,"size":item.get("size",-1),"modified":item.get("modified",-1)}
	var limit := clampi(int(item.get("sample_limit",0)),0,32)
	var asked := 0
	if item.kind=="folder" and str(item.uri).begins_with("file://"):
		_thread = Thread.new()
		if limit>0: asked = int(_thread.start(_folder.bind(_place(item.uri),limit),Thread.PRIORITY_LOW)==OK)
		if asked==0: _thread = null
	elif item.kind=="folder":
		if limit>0: asked = children.call(item.uri,limit,_listed.bind(id))
	elif item.get("thumb",false): asked = fetch_small.call(item,_small.bind(id))
	else:
		_path = str(item.get("name",item.uri))
		asked = fetch.call(item.uri,_fetched.bind(id),MOST)
	if asked<=0: _reply.state = "missing"
	return _id

static func _unfinished(thread: Thread) -> bool:
	if thread.is_alive(): return true
	thread.wait_to_finish()
	return false

func _listed(answer: Dictionary,id: int) -> void:
	if id!=_id or not _busy: return
	var rows: Array = answer.get("entries",[])
	_reply.sampled = rows.size()
	rows = rows.filter(func(r): return not r.container and r.kind in ["video","image"])
	var chosen := {}
	for rule: Callable in [func(r): return r.kind=="image",func(r): return r.has("cover")]:
		for row: Dictionary in rows: if chosen.is_empty() and rule.call(row): chosen = row
	if chosen.is_empty():
		_reply.state = "missing"
		return
	_reply.entry = chosen
	_path = str(chosen.title)
	var art := str(chosen.get("cover",chosen.get("thumbnail_uri","")))
	var asked: int = fetch.call(chosen.uri,_fetched.bind(id),MOST) if art.is_empty() else fetch_url.call(art,_fetched.bind(id),COVER)
	if asked<=0: _reply.state = "missing"

func _fetched(answer: Dictionary,id: int) -> void:
	if id!=_id or not _busy: return
	var bytes: PackedByteArray = answer.get("bytes",PackedByteArray())
	_thread = Thread.new()
	if bytes.is_empty() or _thread.start(_shrink.bind(_path,bytes),Thread.PRIORITY_LOW)!=OK:
		_thread = null
		_reply.state = "missing"

## Only "none" says something about the file itself. Anything else is asked for again later.
func _small(answer: Dictionary,id: int) -> void:
	if id!=_id or not _busy: return
	var bytes := Marshalls.base64_to_raw(str(answer.get("picture",""))) if answer.get("result")=="ready" else PackedByteArray()
	_thread = Thread.new()
	if bytes.is_empty() or _thread.start(_open_small.bind(bytes),Thread.PRIORITY_LOW)!=OK:
		_thread = null
		_reply.state = "missing" if answer.get("result") in ["none","ready"] else "temporary"

## Its size is not the film's, so no facts come with it. Quark's are WebP.
static func _open_small(bytes: PackedByteArray) -> Dictionary:
	var image := Image.new()
	var code := ERR_FILE_UNRECOGNIZED
	match bytes.slice(0,2).hex_encode():
		"ffd8": code = image.load_jpg_from_buffer(bytes)
		"5249": code = image.load_webp_from_buffer(bytes)
		"8950": code = image.load_png_from_buffer(bytes)
	return {"jpeg":preload("res://scripts/thumbnail_cache.gd").encode(image)} if code==OK else {}

static func _shrink(path: String,bytes: PackedByteArray) -> Dictionary:
	return preload("res://scripts/photo_display.gd")._decode({"info":{"path":path},"pc_thumbnail_only":true,"pc_loader":func(): return bytes})

static func _folder(path: String,limit: int) -> Dictionary:
	var folder := DirAccess.open(path)
	if not folder: return {}
	var best := 0
	var chosen := ""
	var seen := 0
	folder.list_dir_begin()
	while seen<limit and best<4:
		var name := folder.get_next()
		if name.is_empty(): break
		seen += 1
		if folder.current_is_dir() or name.begins_with(".") or name.get_extension().to_lower() not in Images: continue
		var rank: int = {"folder":4,"cover":3,"poster":2}.get(name.get_basename().to_lower(),1)
		if rank>best:
			best = rank
			chosen = name
	folder.list_dir_end()
	if chosen.is_empty(): return {"sampled":seen}
	var file := path.path_join(chosen)
	var facts := [FileAccess.get_size(file),1000*FileAccess.get_modified_time(file)]
	var result: Dictionary = preload("res://pcvr/local_thumbnail.gd")._picture(file)
	if facts!=[FileAccess.get_size(file),1000*FileAccess.get_modified_time(file)]: result = {}
	return result.merged({"sampled":seen,"uri":"file://"+file.uri_encode(),"size":facts[0],"modified":facts[1]})

func poll(id: int) -> String:
	if id!=_id or not _busy: return '{"state":"gone"}'
	if _thread and not _thread.is_alive():
		var done: Dictionary = _thread.wait_to_finish()
		_thread = null
		var jpeg: PackedByteArray = done.get("jpeg",PackedByteArray())
		done.erase("jpeg")
		_reply.merge(done,true)
		_reply.state = "missing" if jpeg.is_empty() else "ready"
		_jpeg = jpeg
	return JSON.stringify(_reply)

var _jpeg := PackedByteArray()
func take(id: int) -> PackedByteArray:
	if id!=_id: return PackedByteArray()
	var data := _jpeg
	cancel(id)
	return data

func cancel(id: int) -> void:
	if id!=_id: return
	_busy = false
	_jpeg = PackedByteArray()
	if _thread: _threads.append(_thread)
	_thread = null

func shutdown() -> void:
	cancel(_id)
	for thread: Thread in _threads: thread.wait_to_finish()
	_threads.clear()
