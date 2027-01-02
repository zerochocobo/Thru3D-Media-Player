extends RefCounted
## The pictures a user gave films for the library ("Set as preview picture"), kept apart from the automatic ones
## of thumbnail_cache.gd. Clearing the history or the cache leaves them alone, and so does running out of room
## there; taking one back shows the automatic picture again. They belong to a file's settings and go with those.
const Privacy := preload("res://scripts/media_privacy.gd")
const DIRECTORY := "user://chosen_previews"
const PREFIX := "chosen-"
const LOCAL := ".local.jpg"
const NETWORK := ".network.jpg"
static var _names: Dictionary = {} # digest -> file name
static var _loaded := false

static func allowed(uri: String) -> bool:
	return not uri.is_empty() and Privacy.persist_allowed(uri)

static func has(uri: String) -> bool:
	return not uri.is_empty() and has_digest(uri.sha1_text())

static func has_digest(digest: String) -> bool:
	_load()
	return _names.has(digest)

## "" without one.
static func path_of(digest: String) -> String:
	_load()
	return DIRECTORY.path_join(_names[digest]) if _names.has(digest) else ""

static func keep(uri: String, jpg: PackedByteArray) -> bool:
	if not allowed(uri) or jpg.is_empty(): return false
	_load()
	if DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK: return false
	var digest := uri.sha1_text()
	var name := PREFIX + digest + (LOCAL if Privacy.is_local(uri) else NETWORK)
	var path := DIRECTORY.path_join(name)
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if not file: return false
	file.store_buffer(jpg)
	var written := file.get_error() == OK and file.get_position() == jpg.size()
	file.close()
	if not written or DirAccess.rename_absolute(path + ".tmp", path) != OK:
		DirAccess.remove_absolute(path + ".tmp")
		return false
	if _names.get(digest, name) != name: DirAccess.remove_absolute(DIRECTORY.path_join(_names[digest]))
	_names[digest] = name
	return true

## True when none is left.
static func drop(digest: String) -> bool:
	_load()
	if not _names.has(digest): return true
	var path := DIRECTORY.path_join(_names[digest])
	if DirAccess.remove_absolute(path) != OK and FileAccess.file_exists(path): return false
	_names.erase(digest)
	return true

static func relocate(old_uri: String, new_uri: String) -> void:
	_load()
	var old := old_uri.sha1_text()
	var next := new_uri.sha1_text()
	if old == next or not _names.has(old): return
	drop(next)
	var name := PREFIX + next + (LOCAL if Privacy.is_local(new_uri) else NETWORK)
	if DirAccess.rename_absolute(DIRECTORY.path_join(_names[old]), DIRECTORY.path_join(name)) != OK: return
	_names.erase(old)
	_names[next] = name

static func clear(network_only: bool) -> bool:
	_load()
	var all := true
	for digest: String in _names.keys():
		if network_only and _names[digest].ends_with(LOCAL): continue
		all = drop(digest) and all
	return all

static func _load() -> void:
	if _loaded: return
	_loaded = true
	_names.clear()
	var folder := DirAccess.open(DIRECTORY)
	if not folder: return
	for name in folder.get_files():
		for ending in [LOCAL, NETWORK]:
			if not name.begins_with(PREFIX) or not name.ends_with(ending): continue
			var digest := name.trim_prefix(PREFIX).trim_suffix(ending)
			if digest.length() == 40 and digest.is_valid_hex_number(): _names[digest] = name

static func reset_for_test() -> void:
	_loaded = false
