extends RefCounted
## DPAPI for this Windows user. Replace a file only after decrypting the
## previous value and verifying that no other writer changed it.
var path: String
var _sealed := PackedByteArray()
var _readable := false
const LIMIT := 4194304

func _init(filename: String) -> void:
	path = filename

func _current() -> PackedByteArray:
	var f := FileAccess.open(path,FileAccess.READ)
	if not f or f.get_length()<=0 or f.get_length()>LIMIT: return PackedByteArray()
	return f.get_buffer(f.get_length())

func load_text(missing: String) -> String:
	_readable = false
	_sealed = PackedByteArray()
	if not FileAccess.file_exists(path):
		_readable = true
		return missing
	var sealed := _current()
	if sealed.is_empty(): return ""
	var bytes: PackedByteArray = ClassDB.instantiate("PcvrStorage").protect(sealed,false)
	var text := bytes.get_string_from_utf8()
	bytes.fill(0)
	if text.is_empty(): return ""
	_sealed = sealed
	_readable = true
	return text

func write_text(payload: String) -> bool:
	if not _readable or payload.is_empty(): return false
	var bytes := payload.to_utf8_buffer()
	var next: PackedByteArray = ClassDB.instantiate("PcvrStorage").protect(bytes,true)
	bytes.fill(0)
	if next.is_empty() or next.size()>LIMIT: return false
	var temp := path+"."+Crypto.new().generate_random_bytes(12).hex_encode()+".tmp"
	var f := FileAccess.open(temp,FileAccess.WRITE)
	if not f: return false
	var ok := f.store_buffer(next)
	f.close()
	if not ok or FileAccess.get_file_as_bytes(temp)!=next or FileAccess.file_exists(path)==_sealed.is_empty() \
			or _current()!=_sealed or DirAccess.rename_absolute(ProjectSettings.globalize_path(temp),ProjectSettings.globalize_path(path))!=OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(temp))
		return false
	_sealed = next
	return true
