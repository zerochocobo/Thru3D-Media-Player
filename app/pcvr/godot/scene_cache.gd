extends RefCounted
static var _pending := {}

static func write_paper(path: String,source: String,texture: Image) -> bool:
	var dest := ProjectSettings.globalize_path(path).simplify_path()
	if ProjectSettings.globalize_path(source).simplify_path().nocasecmp_to(dest)==0: return false
	var seal := dest+".identity"
	var storage = ClassDB.instantiate("PcvrStorage")
	if FileAccess.file_exists(dest) or FileAccess.file_exists(seal):
		if not FileAccess.file_exists(dest) or not FileAccess.file_exists(seal) or FileAccess.get_size(seal)>4096: return false
		var old: PackedByteArray = storage.protect(FileAccess.get_file_as_bytes(seal),false)
		if old.is_empty() or old.get_string_from_utf8()!="pcvr-paper-v1/"+FileAccess.get_sha256(dest): return false
	var data := texture.save_png_to_buffer()
	var hash := HashingContext.new()
	if data.is_empty() or hash.start(HashingContext.HASH_SHA256)!=OK or hash.update(data)!=OK: return false
	var identity := "pcvr-paper-v1/"+hash.finish().hex_encode()
	var proof: PackedByteArray = storage.protect(identity.to_utf8_buffer(),true)
	if proof.is_empty(): return false
	var temp := dest+"."+Crypto.new().generate_random_bytes(16).hex_encode()
	if FileAccess.file_exists(temp): return false
	var file := FileAccess.open(temp,FileAccess.WRITE)
	if not file or not file.store_buffer(data): return false
	file.close()
	if DirAccess.rename_absolute(temp,dest)!=OK: return false
	file = FileAccess.open(seal,FileAccess.WRITE)
	if not file or not file.store_buffer(proof): return false
	file.close()
	return true

# Only accept newly generated paths allocated during this session. A foreign
# GLB next to the launcher must never become a move/delete candidate.
static func allocate(folder: String,kind: String) -> String:
	var suffix := ".glb" if kind=="drawing" else ".splat"
	var path := folder.path_join("pcvr-"+kind+"-"+Crypto.new().generate_random_bytes(16).hex_encode()+suffix).simplify_path()
	if FileAccess.file_exists(path): return ""
	while _pending.size()>=128: _pending.erase(_pending.keys()[0])
	_pending[path] = kind
	return path

static func consume(path: String,kind: String) -> bool:
	if _pending.get(path)!=kind: return false
	_pending.erase(path)
	return true

## A PackedScene is executable data. A matching filename alone grants no
## authority to instantiate it or to clean up its companion files.
static func _identity(base: String,id: String) -> String:
	var scene := base.path_join("pcvr-model-"+id+".scn")
	if not FileAccess.file_exists(scene): return ""
	var digest := FileAccess.get_sha256(scene)
	if digest.length()!=64: return ""
	return "pcvr-scene-v1/"+id+"/"+digest

static func marked(base: String,id: String,summary: Dictionary) -> String:
	var identity := _identity(base,id)
	if identity.is_empty(): return ""
	var storage = ClassDB.instantiate("PcvrStorage")
	var proof: PackedByteArray = storage.protect(identity.to_utf8_buffer(),true)
	if proof.is_empty(): return ""
	return JSON.stringify(summary.merged({"pcvr_cache":Marshalls.raw_to_base64(proof)},true))

static func owns(base: String,id: String) -> bool:
	if id.length()!=32 or not id.is_valid_hex_number(false): return false
	var name := base.path_join("pcvr-model-"+id+".json")
	if not FileAccess.file_exists(name) or FileAccess.get_size(name)>65536: return false
	var parser := JSON.new()
	if parser.parse(FileAccess.get_file_as_string(name))!=OK or not parser.data is Dictionary: return false
	var seal := str(parser.data.get("pcvr_cache",""))
	if seal.is_empty(): return false
	var storage = ClassDB.instantiate("PcvrStorage")
	var data: PackedByteArray = storage.protect(Marshalls.base64_to_raw(seal),false)
	return not data.is_empty() and data.get_string_from_utf8()==_identity(base,id)
