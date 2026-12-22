extends "res://pcvr/services.gd"
## The Windows book process has no cloud credentials or page cache on disk.
## Exactly one selected source is held until the library leaves the archive.
const MediaUri := preload("res://scripts/media_uri.gd")
const FORMATS := ["zip","cbz","rar","cbr","7z"]
var session := ""
var opening := 0
var _waiting := []
var _active: Callable
var _event: Callable
var _remember: Callable

func _open() -> bool:
	if not child.is_empty(): return true
	var exe := program().get_base_dir().path_join("Thru3D-Cloud.exe")
	if not FileAccess.file_exists(exe): return false
	child = OS.execute_with_pipe(exe,["--volume"],true)
	return not child.is_empty()

func read_book(id: int,uri: String,password: String,event: Callable,remember: Callable) -> bool:
	if not uri.begins_with("file://"): return false
	var path := MediaUri.decode_path(uri.trim_prefix("file://"))
	if path.substr(1,2)!=":/" or path.get_extension().to_lower() not in FORMATS: return false
	release()
	if not begin({"op":"open","file":path,"password":password}): return false
	opening = id
	_event = event
	_remember = remember
	return true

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
		if child.is_empty() or not begin({"op":"page","session":session,"index":next[0]}):
			if _active.is_valid(): _active.call({})
			_active = Callable()

func release() -> void:
	close()
	opening = 0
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
