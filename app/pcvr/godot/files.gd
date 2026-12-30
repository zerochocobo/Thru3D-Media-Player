extends "res://scripts/environments/cinema_desktop_files.gd"
## Windows owns drive authentication. Editing requires a verified snapshot.
const BOOK_FORMATS := preload("res://scripts/book_reader.gd").EXTENSIONS
const COMIC_FORMATS := ["cbz", "cbr"]
const MUSIC := preload("res://scripts/background_audio_catalog.gd").EXTENSIONS
const IMAGE_EXTENSIONS := preload("res://scripts/image_info.gd").EXTENSIONS
const Scenes := preload("res://scripts/scene_import/scene_import_library.gd")
const Props := preload("res://scripts/scene_import/scene_props_library.gd")
const DecorStereo := preload("res://pcvr/decor_stereo.gd")
const TEXT := preload("res://pcvr/captions.gd")
const PAGE := 1000
const PAGE_PREFIX := "pcvr-page://"
var _latest := 0
var _guard := Mutex.new()

func photo_cache_usage() -> String:
	return DecorStereo.usage()

func clear_photo_cache() -> void:
	DecorStereo.clear_cache()

func clear_photo_preview_cache() -> void:
	DecorStereo.clear_cache()

# Optional shortcuts only. Windows resolves mounted SMB paths with the
# current user's session. Do not probe servers or request/store passwords.
static func shortcuts(value: String) -> Array:
	var result := []
	var seen := {}
	for token in value.split(";", false):
		var path := token.strip_edges().replace("\\", "/")
		if path.contains("://") or path.contains("@") or path.contains("..") or path.length() > 2048: continue
		if path.begins_with("//"):
			if path.contains(":") or path.begins_with("//?/") or path.begins_with("//./"): continue
			if path.get_slice("/", 2).is_empty() or path.get_slice("/", 3).is_empty(): continue
		elif path.length() < 4 or path.substr(1, 2) != ":/" or path.count(":") != 1: continue
		if not path.ends_with("/"): path += "/"
		if seen.has(path.to_lower()): continue
		seen[path.to_lower()] = true
		result.append({"id": path, "title": path, "container": true, "volume": true,
			"removable": false, "can_delete": false, "can_rename": false})
		if result.size() >= 32: break
	return result

## How the address of everything in a folder begins. Windows paths are encoded whole.
static func below(uri: String) -> String:
	return uri+"%2F" if uri.begins_with("file://") else uri.trim_suffix("/")+"/"

static func library_kind(name: String) -> String:
	var kind := media_kind(name)
	if kind == "archive" and name.get_extension().to_lower() in COMIC_FORMATS: return "book"
	return kind

static func media_kind(name: String) -> String:
	var ext := name.get_extension().to_lower()
	if ext in IMAGE_EXTENSIONS: return "image"
	if ext in VIDEO_EXTENSIONS or ext in ["iso","strm"]: return "video"
	if ext in MUSIC: return "audio"
	if ext in BOOK_FORMATS: return "book"
	if ext in preload("res://pcvr/volume.gd").FORMATS: return "archive"
	if ext=="pdf": return "pdf"
	if Scenes.supported(name) or Props.viewable(name): return "scene"
	return ""

func _volumes() -> Array:
	var result := super._volumes()
	for location in [OS.SYSTEM_DIR_MOVIES,OS.SYSTEM_DIR_PICTURES,OS.SYSTEM_DIR_MUSIC,OS.SYSTEM_DIR_DOWNLOADS,OS.SYSTEM_DIR_DESKTOP]:
		var folder := OS.get_system_dir(location).replace("\\","/")
		if folder.is_empty() or not DirAccess.dir_exists_absolute(folder): continue
		result.append({"id":folder,"title":folder.get_file(),"container":true,"volume":true,
			"removable":false,"can_delete":false,"can_rename":false})
	result.append_array(shortcuts(OS.get_environment("THRU3D_PCVR_FOLDERS")))
	return result

func media_local_browse(path: String) -> int:
	return _browse(path, false)

func media_subtitle_local_browse(path: String) -> int:
	return _browse(path, true)

func _browse(path: String, subtitle: bool) -> int:
	_serial += 1
	var id := _serial
	_guard.lock()
	_latest = id
	_guard.unlock()
	var worker := Thread.new()
	_workers[id] = worker
	if worker.start(_folder.bind(id, path, subtitle)) != OK:
		_workers.erase(id)
		_deliver.call_deferred(id, {"source":"local", "state":"error", "path":path, "error":"Folder unavailable"})
	return id

func _obsolete(id: int) -> bool:
	_guard.lock()
	var stale := id != _latest
	_guard.unlock()
	return stale

static func partition(rows: Array, _path: String, page: int) -> Array:
	if page >= 0:
		var first := page * PAGE
		return rows.slice(first, first + PAGE) if first < rows.size() else []
	# The common list already pages UI rows. Keep legacy page bookmarks readable.
	return rows

func _folder(id: int, key: String, subtitle: bool) -> void:
	if key.is_empty():
		super._read(id, key)
		return
	var result := {"source": "local", "state": "ready", "path": key, "all_files": true, "entries": []}
	var path := key
	var page := -1
	if key.begins_with(PAGE_PREFIX):
		page = clampi(int(key.get_slice("/", 2)), 0, 100000)
		path = key.get_slice("/", 3).uri_decode()
	var dir := DirAccess.open(path) if path.is_absolute_path() and not path.contains("://") else null
	if not dir or dir.list_dir_begin() != OK:
		result.state = "error"
		result.error = "Folder unavailable"
	else:
		var rows := []
		var name := dir.get_next()
		while not name.is_empty():
			if _obsolete(id): break
			var full := path.path_join(name)
			var folder := dir.current_is_dir()
			var ext := name.get_extension().to_lower()
			var scene := Scenes.supported(name) or Props.viewable(name)
			var index := preload("res://scripts/disc_titles.gd").folder_index(name)
			var include := (TEXT.CODECS.has(ext) or TEXT.BITMAP.has(ext)) if subtitle else ext in preload("res://pcvr/volume.gd").FORMATS or ext=="pdf" or index or ext in ["iso","strm"] or scene or ext in VIDEO_EXTENSIONS or ext in IMAGE_EXTENSIONS or ext in MUSIC or ext in BOOK_FORMATS
			if name not in [".", ".."] and (folder or include):
				var row := {"id": full, "title": name, "container": folder, "can_delete": false, "can_rename": false}
				if folder and name.to_upper()=="BDMV" and FileAccess.file_exists(full.path_join("index.bdmv")):
					row.disc_uri = video_uri(full)
				if not folder:
					row.kind = "subtitle" if subtitle else ("image" if ext in IMAGE_EXTENSIONS else ("audio" if ext in MUSIC else ("book" if ext in BOOK_FORMATS else "video")))
					# The shared picker validates the URI before sending it to
					# the player. Preserve separators for every local subtitle.
					row.uri = TEXT.source_uri(full) if subtitle else video_uri(full)
					if ext in preload("res://pcvr/volume.gd").FORMATS: row.kind = "archive"
					if ext=="pdf": row.kind = "pdf"
					if index: row.title = preload("res://scripts/disc_titles.gd").folder_title(row.uri,name)
					if scene and not subtitle: row.kind = "scene"
				rows.append(row)
			name = dir.get_next()
		dir.list_dir_end()
		if not _obsolete(id):
			if not subtitle: rows = preload("res://pcvr/recording.gd").leave_out(rows)
			rows.sort_custom(func(a, b):
				if a.container != b.container: return a.container
				return str(a.title).naturalnocasecmp_to(str(b.title)) < 0)
			result.entries = partition(rows, path, page)
			var storage = ClassDB.instantiate("PcvrStorage") if ClassDB.class_exists("PcvrStorage") else null
			var dates: Dictionary = storage.folder_dates(path) if storage and storage.has_method("folder_dates") else {}
			for row in result.entries:
				if _obsolete(id): break
				if row.container: row.modified = int(dates.get(row.title,-1))
				if row.container and storage and not subtitle:
					row.delete_uri = video_uri(row.id)
					row._stamp = storage.folder_stamp(row.id)
					row.can_delete = not row._stamp.is_empty()
				if not row.container:
					row.size = maxi(0, FileAccess.get_size(row.id))
					row.modified = FileAccess.get_modified_time(row.id) * 1000
					if storage and storage.has_method("file_stamp") and not subtitle and not row.id.begins_with("//") and not row.id.to_lower().begins_with(preload("res://pcvr/portable.gd").install_dir(OS.get_executable_path()).to_lower()+"/"):
						row._stamp = storage.file_stamp(row.id)
						row.can_delete = not row._stamp.is_empty()
						row.can_rename = row.can_delete
	_deliver.call_deferred(id, result)

func _exit_tree() -> void:
	_guard.lock()
	_latest = -1
	_guard.unlock()
	super._exit_tree()
