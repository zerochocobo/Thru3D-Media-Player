extends "res://scripts/scene_import/scene_gallery.gd"
## One resumable archive per Moonshine language. Kotlin independently verifies
## every member before inference, including old APK-extracted Mandarin files.
const Portrait := preload("res://scripts/portrait_model.gd")
static var catalog: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://i18n/listening_packs.json"))

func _init(folder: String) -> void:
	directory = folder
	for code in catalog:
		rows.append({"slug":code, "tiers":{"all":catalog[code]}})

func site_order() -> Array:
	if not sites.is_empty(): return super.site_order()
	return Portrait.model_mirrors(OS.get_locale(), Portrait.Channel.current(), WORLD.slice(0, 1), MAINLAND)

func busy() -> bool:
	return _thread != null or not _queue.is_empty()

func installed(code: String) -> bool:
	if not catalog.has(code): return false
	var files: Dictionary = catalog[code].files
	for name in files:
		var path := directory.path_join(code).path_join(name)
		if not FileAccess.file_exists(path) or FileAccess.get_size(path) != int(files[name].bytes): return false
	return true

func has_files(code: String) -> bool:
	if not catalog.has(code): return false
	var path := directory.path_join(catalog[code].file)
	if FileAccess.file_exists(path) or FileAccess.file_exists(path + ".partial"): return true
	for name in catalog[code].files:
		if FileAccess.file_exists(directory.path_join(code).path_join(name)): return true
	return false

func start(code: String) -> bool:
	if not catalog.has(code) or busy(): return false
	states.erase(code)
	return request(code, "all")

static func _clear(folder: String, files: Dictionary) -> bool:
	if not DirAccess.dir_exists_absolute(folder): return true
	for name in files:
		var path := folder.path_join(name)
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK: return false
	# Never remove an unrecognized file.
	return DirAccess.remove_absolute(folder) == OK

func remove(code: String) -> bool:
	if busy() or not catalog.has(code): return false
	var path := ProjectSettings.globalize_path(directory).path_join(code)
	var zip := ProjectSettings.globalize_path(directory).path_join(catalog[code].file)
	for file in [zip, zip + ".partial"]:
		if FileAccess.file_exists(file) and DirAccess.remove_absolute(file) != OK: return false
	states.erase(code)
	return _clear(path + ".installing", catalog[code].files) and _clear(path, catalog[code].files)

func _fetch(job: Dictionary, folder: String) -> Dictionary:
	var code: String = job.slug
	var files: Dictionary = catalog[code].files
	var target := folder.path_join(code)
	var stage := target + ".installing"
	var path := folder.path_join(job.file)
	var dir := DirAccess.open(folder)
	if not dir or not _clear(stage, files): return {"error":"Download failed"}
	var verified: bool = FileAccess.file_exists(path) and FileAccess.get_size(path) == int(job.bytes) and FileAccess.get_sha256(path) == job.sha256
	var needed := 0 if verified else int(job.bytes)
	if not verified and FileAccess.file_exists(path + ".partial"):
		needed -= clampi(FileAccess.get_size(path + ".partial"), 0, needed)
	for item in files.values(): needed += int(item.bytes)
	var free := dir.get_space_left()
	if free > 0 and free < needed: return {"error":"Not enough storage"}
	if not verified:
		var result := super._fetch(job, folder)
		if result.get("state") != READY: return result
	if _stopped(): return {"cancelled":true}
	if DirAccess.make_dir_absolute(stage) != OK: return {"error":"Not enough storage"}
	var problem := _unpack(path, stage, files)
	if _stopped() or not problem.is_empty():
		_clear(stage, files)
		return {"cancelled":true} if _stopped() else {"error":problem}
	# Only a previously incomplete or damaged pack should occupy this path.
	if not _clear(target, files) or DirAccess.rename_absolute(stage, target) != OK:
		_clear(stage, files)
		return {"error":"Download failed"}
	DirAccess.remove_absolute(path)
	return {"state":READY, "path":target}

func _unpack(path: String, stage: String, files: Dictionary) -> String:
	# The entire archive has already matched the app's SHA-256. Never use
	# archive paths as destinations or extract arbitrary entries.
	var reader := ZIPReader.new()
	if reader.open(path) != OK: return "Downloaded file is damaged"
	var names := reader.get_files()
	if names.size() != files.size() + 1 or not names.has("LICENSE.txt"): return "Downloaded file is damaged"
	for name: String in files:
		if _stopped(): return "Cancelled"
		if not names.has(name) or name != name.validate_filename(): return "Downloaded file is damaged"
		var data := reader.read_file(name)
		if data.size() != int(files[name].bytes): return "Downloaded file is damaged"
		var output := stage.path_join(name)
		var file := FileAccess.open(output, FileAccess.WRITE)
		if not file: return "Not enough storage"
		file.store_buffer(data)
		file.close()
		if FileAccess.get_sha256(output) != files[name].sha256: return "Downloaded file is damaged"
	reader.close()
	return ""
