extends "res://pcvr/services.gd"
## The Windows book process has no cloud credentials or page cache on disk.
## Exactly one selected source is held until the library leaves the archive.
const MediaUri := preload("res://scripts/media_uri.gd")
const FORMATS := ["zip","cbz","rar","cbr","7z"]
var session := ""
var opening := 0
var wanted := 0 # An archive whose place is still being asked for,
var owner := "" # and the account it belongs to.
var _patience := 60000
var _waiting := []
var _active: Callable
var _event: Callable
var _remember: Callable

func _open() -> bool:
	if not child.is_empty(): return true
	var exe := program().get_base_dir().path_join("Thru3D-Cloud.exe")
	if not FileAccess.file_exists(exe): return false
	child = preload("res://pcvr/children.gd").start(exe,["--volume"])
	return not child.is_empty()

func read_book(id: int,uri: String,password: String,event: Callable,remember: Callable) -> bool:
	if not uri.begins_with("file://"): return false
	var path := MediaUri.decode_path(uri.trim_prefix("file://"))
	if path.substr(1,2)!=":/" or path.get_extension().to_lower() not in FORMATS: return false
	release()
	return _start(id,{"op":"open","file":path,"password":password},event,remember)

func _start(id: int,packet: Dictionary,event: Callable,remember: Callable) -> bool:
	if not begin(packet,_patience): return false
	opening = id
	_event = event
	_remember = remember
	return true

## An archive of a share, a drive or a server: first where it is, then the same as for a file.
func locate(id: int,uri: String) -> void:
	release()
	wanted = id
	owner = uri.get_slice("/",2)

func read_source(id: int,name: String,source: Dictionary,password: String,event: Callable,remember: Callable) -> void:
	if id!=wanted: return
	wanted = 0
	var packet := {"op":"open","password":password,"title":name}
	for part in [["file","file"],["url","address"],["headers","headers"],["proxy","proxy"],["drive","drive"]]:
		if source.has(part[0]): packet[part[1]] = source[part[0]]
	_patience = 600000
	if (packet.has("file") or packet.has("address")) and _start(id,packet,event,remember): return
	event.call(id,JSON.stringify({"state":"error","error":"Archive could not be opened"}))

func request(uri: String,callback: Callable) -> bool:
	if session.is_empty() or not uri.begins_with("comic://"+session+"/"): return false
	var page := uri.get_slice("/",3)
	if not page.is_valid_int() or page!=str(int(page)) or int(page)<0 or int(page)>=20000 or uri.get_slice_count("/")!=4: return false
	if _waiting.size()>3: return false
	_waiting.append([int(page),callback])
	return true

func pump() -> void:
	if thread:
		var reply: Variant = poll()
		if reply==null: return
		if opening:
			var result: Dictionary = reply
			if result.get("state")=="ready":
				session = result.session
				if _remember.is_valid() and not _remember.call(): result.password_save_error = true
			else:
				close()
				if not result.has("error"): result = {"state":"error","error":"Archive could not be opened"}
			var id := opening
			opening = 0
			_remember = Callable()
			if _event.is_valid(): _event.call(id,JSON.stringify(result))
		else:
			var callback := _active
			_active = Callable()
			if callback.is_valid():
				var data := Marshalls.base64_to_raw(str(reply.bytes)) if reply.get("bytes") is String else PackedByteArray()
				callback.call({"bytes":data,"error":str(reply.get("error",""))})
	if not _waiting.is_empty() and not thread:
		var next: Array = _waiting.pop_front()
		_active = next[1]
		if child.is_empty() or not begin({"op":"page","session":session,"index":next[0]},_patience):
			if _active.is_valid(): _active.call({})
			_active = Callable()

func release() -> void:
	close()
	opening = 0
	wanted = 0
	owner = ""
	_patience = 60000
	session = ""
	_active = Callable()
	_event = Callable()
	_remember = Callable()
	_waiting.clear()

var _vault := preload("res://pcvr/services.gd").new()
var store := preload("res://pcvr/protected_file.gd").new("user://pcvr-book-keys.dat")

func keys(request: Dictionary) -> Dictionary:
	var saved := store.load_text('{"passwords":[],"links":[]}')
	if saved.is_empty(): return {}
	var result := _vault.send(request.merged({"op":"archive_keys","saved":saved}))
	if result.has("saved"):
		if not store.write_text(result.saved): return {}
		result.erase("saved")
		result.accepted = true
	return result

func verified(uri: String,password: String,persist: bool) -> bool:
	return not keys({"action":"verified","uri":uri,"value":password,"persist":persist}).is_empty()

func shutdown() -> void:
	release()
	_vault.close()
