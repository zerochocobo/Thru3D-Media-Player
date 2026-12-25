extends RefCounted
## A song played or tried straight from a folder of a share, a drive or a server. It is fetched whole and kept
## until another one is asked for. The list of the background music has its own copies (incoming.gd).
const Catalog := preload("res://scripts/background_audio_catalog.gd")
const MediaUri := preload("res://scripts/media_uri.gd")
var _fetch := preload("res://pcvr/incoming.gd").new()
var _kept := {} # sort: {"uri","path"}
var _asked := {} # sort: {"id","uri","done"}

func _init() -> void: _fetch.finished.connect(_ready_now)

static func remote(uri: String) -> bool:
	return uri.contains("://") and uri.get_slice("://",0) not in ["file","res","user"]

func file(sort: String,uri: String) -> String:
	var kept: Dictionary = _kept.get(sort,{})
	return kept.path if kept.get("uri","")==uri and FileAccess.file_exists(kept.path) else ""

## [done] gets the path, empty when it could not be had. A later request of the same sort replaces this one.
func bring(sort: String,uri: String,title: String,find: Callable,done: Callable) -> bool:
	stop(sort)
	forget(sort)
	var ending := Catalog.extension(title)
	if ending not in Catalog.EXTENSIONS: ending = Catalog.extension(MediaUri.filename(uri))
	if ending not in Catalog.EXTENSIONS: ending = "mka"; done = _named.bind(done) # servers list songs without one
	var id: int = _fetch.start(sort,uri,"song."+ending,find)
	if id>0: _asked[sort] = {"id":id,"uri":uri,"done":done}
	return id>0

## The ending the first bytes ask for. What stays is for the decoder that looks for itself.
static func kind(path: String) -> String:
	var file := FileAccess.open(path,FileAccess.READ)
	var head := file.get_buffer(48) if file else PackedByteArray()
	if head.size()<48: return ""
	var word := head.slice(0,4).get_string_from_ascii()
	if word=="RIFF": return "wav"
	if word=="OggS": return "opus" if head.slice(28,36).get_string_from_ascii()=="OpusHead" else "ogg"
	if word.begins_with("ID3") or head[0]==0xff and (head[1]&0xe6)==0xe2: return "mp3"
	return ""

func _named(path: String,done: Callable) -> void:
	var right := "" if path.is_empty() else kind(path)
	if not right.is_empty():
		var better := path.get_basename()+"."+right
		if DirAccess.rename_absolute(path,better)==OK:
			for kept in _kept.values(): if kept.path==path: kept.path = better
			path = better
	done.call(path)

func _ready_now(sort: String,id: int,result: Dictionary) -> void:
	var asked: Dictionary = _asked.get(sort,{})
	if asked.get("id",0)!=id: return
	_asked.erase(sort)
	var path := str(result.get("path","")) if result.get("state")=="ready" else ""
	if not path.is_empty(): _kept[sort] = {"uri":asked.uri,"path":path}
	if asked.done.is_valid(): asked.done.call(path)

func stop(sort: String) -> void:
	if not _asked.has(sort): return
	_fetch.cancel(sort,_asked[sort].id)
	_asked.erase(sort)

func forget(sort: String) -> void:
	if _kept.has(sort) and FileAccess.file_exists(_kept[sort].path): DirAccess.remove_absolute(_kept[sort].path)
	_kept.erase(sort)

func pump() -> void: _fetch.pump()

func shutdown() -> void:
	_fetch.shutdown()
	for sort in _kept.keys(): forget(sort)
