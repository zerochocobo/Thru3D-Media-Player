extends "res://scripts/scene_import/scene_gallery.gd"
## Resumable downloads of the models that are not in the package. A pack is one archive pinned by
## SHA-256 that unpacks to a folder of pinned files:
##   {"file", "bytes", "sha256", "directory" (default: the pack's name), "files": {path: {"bytes", "sha256"}}}
## Members larger than PART lie in the archive as numbered parts, so unpacking never holds more than one
## part in memory. The plugin checks every file again before loading it.
const Portrait := preload("res://scripts/portrait_model.gd")
## Above every file of the language packs already published, which lie whole in their archives.
const PART := 32 * 1024 * 1024
const NOTICE := "LICENSE.txt"
## What a pack is doing, for ChoiceFields' download control.
const MISSING := "missing"
var specs := {}
## Where these packs are on the hub.
var repository := ""

func _setup(folder: String, packs: Dictionary, repo: String = "") -> void:
	directory = folder
	repository = repo
	specs = packs
	for code: String in packs: rows.append({"slug": code, "tiers": {"all": packs[code]}})

func site_order() -> Array:
	if not sites.is_empty(): return super.site_order()
	return Portrait.model_mirrors(OS.get_locale(), Portrait.Channel.current(), WORLD.slice(0, 1), MAINLAND, repository)

func busy() -> bool:
	return _thread != null or not _queue.is_empty()

func folder(code: String) -> String:
	return directory.path_join(str(specs[code].get("directory", code)))

func installed(code: String) -> bool:
	if not specs.has(code): return false
	var files: Dictionary = specs[code].files
	for name: String in files:
		var path := folder(code).path_join(name)
		if not FileAccess.file_exists(path) or FileAccess.get_size(path) != int(files[name].bytes): return false
	return true

func has_files(code: String) -> bool:
	if not specs.has(code): return false
	var path := directory.path_join(str(specs[code].file))
	if FileAccess.file_exists(path) or FileAccess.file_exists(path + ".partial"): return true
	return specs[code].files.keys().any(func(name): return FileAccess.file_exists(folder(code).path_join(name)))

func start(code: String) -> bool:
	if not specs.has(code) or busy(): return false
	states.erase(code)
	return request(code, "all")

func percent(code: String) -> int:
	return clampi(int(progress(code) * 100.0), 0, 99)

## "ready", "loading", "failed" or MISSING, with what the control shows beside it.
func view(code: String) -> Dictionary:
	var known := str(states.get(code, {}).get("state", ""))
	var state := MISSING
	if known in [LOADING, QUEUED]: state = LOADING
	elif installed(code): state = READY
	elif known in [FAILED, WITHDRAWN]: state = FAILED
	return {"id": code, "state": state, "bytes": int(specs[code].bytes), "percent": percent(code) if state == LOADING else 0,
		"error": str(states.get(code, {}).get("error", "")) if state == FAILED else ""}

static func _safe(name: String) -> bool:
	return not name.is_empty() and Array(name.split("/")).all(func(part): return part == part.validate_filename() and part not in ["", ".", ".."])

## Removes the pinned files and the folders that leaves empty. Anything unrecognized stays.
static func _clear(root: String, files: Dictionary) -> bool:
	if not DirAccess.dir_exists_absolute(root): return true
	var folders := {}
	for name: String in files:
		var path := root.path_join(name)
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK: return false
		var above := name.get_base_dir()
		while not above.is_empty(): folders[above] = true; above = above.get_base_dir()
	var inner := folders.keys()
	inner.sort_custom(func(a, b): return a.length() > b.length())
	for name: String in inner: _remove_empty(root.path_join(name))
	_remove_empty(root)
	return true

static func _remove_empty(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir and dir.get_files().is_empty() and dir.get_directories().is_empty(): DirAccess.remove_absolute(path)

func remove(code: String) -> bool:
	if not specs.has(code) or states.get(code, {}).get("state") in [LOADING, QUEUED]: return false
	var root := ProjectSettings.globalize_path(folder(code))
	var archive := ProjectSettings.globalize_path(directory).path_join(str(specs[code].file))
	for file in [archive, archive + ".partial"]:
		if FileAccess.file_exists(file) and DirAccess.remove_absolute(file) != OK: return false
	states.erase(code)
	return _clear(root + ".installing", specs[code].files) and _clear(root, specs[code].files)

func _fetch(job: Dictionary, base: String) -> Dictionary:
	var code: String = job.slug
	var files: Dictionary = specs[code].files
	var target := base.path_join(str(specs[code].get("directory", code)))
	var stage := target + ".installing"
	var path := base.path_join(str(job.file))
	var dir := DirAccess.open(base)
	if not dir or not files.keys().all(_safe) or not _clear(stage, files): return {"error": "Download failed"}
	var verified: bool = FileAccess.file_exists(path) and FileAccess.get_size(path) == int(job.bytes) and FileAccess.get_sha256(path) == job.sha256
	var needed := 0 if verified else int(job.bytes)
	if not verified and FileAccess.file_exists(path + ".partial"):
		needed -= clampi(FileAccess.get_size(path + ".partial"), 0, needed)
	for item in files.values(): needed += int(item.bytes)
	var free := dir.get_space_left()
	if free > 0 and free < needed: return {"error": "Not enough storage"}
	if not verified:
		var result := super._fetch(job, base)
		if result.get("state") != READY: return result
	if _stopped(): return {"cancelled": true}
	var problem := _unpack(path, stage, files)
	if problem.is_empty() and not _stopped(): problem = _place(stage, target, files)
	_clear(stage, files)
	if _stopped() and not problem.is_empty(): return {"cancelled": true}
	if not problem.is_empty(): return {"error": problem}
	DirAccess.remove_absolute(path)
	return {"state": READY, "path": target}

func _unpack(path: String, stage: String, files: Dictionary) -> String:
	# The entire archive has already matched the app's SHA-256. Never use
	# archive paths as destinations or extract arbitrary entries.
	var reader := ZIPReader.new()
	if reader.open(path) != OK: return "Downloaded file is damaged"
	var names := {}
	for name in reader.get_files():
		if not name.ends_with("/"): names[name] = true
	var expected := 1
	for name: String in files: expected += parts(name, int(files[name].bytes)).size()
	if names.size() != expected or not names.has(NOTICE): return "Downloaded file is damaged"
	for name: String in files:
		var output := stage.path_join(name)
		if DirAccess.make_dir_recursive_absolute(output.get_base_dir()) != OK: return "Not enough storage"
		var file := FileAccess.open(output, FileAccess.WRITE)
		if not file: return "Not enough storage"
		for part: String in parts(name, int(files[name].bytes)):
			if _stopped(): return "Cancelled"
			if not names.has(part): return "Downloaded file is damaged"
			if not file.store_buffer(reader.read_file(part)): return "Not enough storage"
		file.close()
		if FileAccess.get_size(output) != int(files[name].bytes) or FileAccess.get_sha256(output) != files[name].sha256: return "Downloaded file is damaged"
	reader.close()
	return ""

## The archive members of one file, in order.
static func parts(name: String, bytes: int) -> Array:
	if bytes <= PART: return [name]
	return range(ceili(float(bytes) / PART)).map(func(index): return "%s.part%03d" % [name, index])

## Each file replaces its old version at once: a folder kept from an earlier build may hold more than ours.
func _place(stage: String, target: String, files: Dictionary) -> String:
	for name: String in files:
		var output := target.path_join(name)
		if DirAccess.make_dir_recursive_absolute(output.get_base_dir()) != OK: return "Download failed"
		if FileAccess.file_exists(output) and DirAccess.remove_absolute(output) != OK: return "Download failed"
		if DirAccess.rename_absolute(stage.path_join(name), output) != OK: return "Download failed"
	return ""
