extends RefCounted
## Only receives paths from the shared MediaFileMove policy for one selected item.
const Sources := preload("res://pcvr/sources.gd")
const Operations := preload("res://pcvr/file_operations.gd")
const BIN := preload("res://scripts/library_move.gd").BIN
var storage: Object
var selected := {}
var writable: Callable
var account := {}
var source := ""
var target := ""
var committed := ""
var tried := false

func _physical(path: String) -> String:
	if account.is_empty():
		if path.length()==2 and path.ends_with(":"): path += "/"
		if path.left(2).nocasecmp_to(source.left(2))!=0 or path.substr(1,2)!=":/": return ""
		if path.length()>3 and not Sources.safe_path(path.substr(3)): return ""
		return path
	if path.get_slice("/",0)!=source.get_slice("/",0) and str(account.host).count("/")==0: return ""
	if not Sources.safe_path(path): return ""
	return "//"+Sources.place_of(account)+"/"+path

func run(a: Dictionary,q: Dictionary,allowed: Callable) -> Dictionary:
	storage = ClassDB.instantiate("PcvrStorage")
	if not storage.has_method("move_file"): return {}
	account = a
	selected = q.file
	writable = allowed
	source = selected.local
	var request: Dictionary = q.request
	if request.title!=source.get_file() or not writable.call(): return {}
	if not a.is_empty() and Sources.smb_root(a,source)!=_physical(source): return {}
	target = str(request.destination).trim_suffix("/")
	match request.operation:
		"trash": target = source.get_base_dir().trim_suffix("/")+"/"+BIN
		"restore": target = source.get_base_dir().get_base_dir().trim_suffix("/")
		"move": request.destination = target
		_: return {}
	if _physical(target).is_empty() or _physical(source).is_empty(): return {}
	request.move_key = selected.stamp
	var host := preload("res://pcvr/services.gd").new()
	var result := host.transact({"op":"move","source":source,"request":request},_store)
	if result.get("state")=="ready":
		if committed.is_empty() or result.get("move_key")!=selected.stamp: return {}
		result._path = committed
	return result

func _store(query: Dictionary) -> Dictionary:
	var path := str(query.path)
	if query.store=="authorize": return {"ok":writable.call()}
	var dest := _physical(path)
	if dest.is_empty(): return {}
	match query.store:
		"directory", "bin":
			if path!=source.get_base_dir().trim_suffix("/") and path!=target: return {}
			if query.store=="bin" and not DirAccess.dir_exists_absolute(dest):
				if path!=source.get_base_dir().trim_suffix("/")+"/"+BIN or not writable.call(): return {}
				if DirAccess.make_dir_absolute(dest)!=OK: return {}
			return {"ok":DirAccess.dir_exists_absolute(dest)}
		"stat":
			if path!=source and path.get_base_dir().trim_suffix("/")!=target: return {}
			if not FileAccess.file_exists(dest): return {"ok":not DirAccess.dir_exists_absolute(dest),"missing":true}
			var stamp: String = storage.file_stamp(dest)
			return {"ok":not stamp.is_empty(),"key":stamp,"size":FileAccess.get_size(dest),
				"modified":FileAccess.get_modified_time(dest)*1000}
		"move":
			if tried or path.get_base_dir().trim_suffix("/")!=target or not Operations.valid_stem(path.get_file()): return {}
			tried = true
			if not writable.call(): return {}
			committed = path
			return {"ok":storage.move_file(_physical(source),selected.stamp,_physical(target),path.get_file())}
		"uri":
			if path!=committed: return {}
			var uri := preload("res://pcvr/files.gd").video_uri(path) if account.is_empty() else "smb://"+str(account.id)+"/"+path
			return {"ok":true,"uri":uri}
	return {}
