extends "res://scripts/listening_packs.gd"
## Keep the mobile catalog, progress, mirrors, cancellation and account-free
## downloads. Extract only the pinned names under a fixed prefix beside the EXE.
const OPTIONAL := ["de","es","ar"]
## These come with the PC version.
const BUNDLED := ["zh","ja","en"]

func _name(code: String, key: String) -> String:
	var base := directory
	if code in BUNDLED and not OS.has_feature("editor"):
		base = OS.get_executable_path().get_base_dir()
	return base.path_join("moon-" + code + "-" + key)

func installed(code: String) -> bool:
	if code not in OPTIONAL and code not in BUNDLED: return false
	for key: String in catalog[code].files:
		var path := _name(code,key)
		if not FileAccess.file_exists(path) or FileAccess.get_size(path) != int(catalog[code].files[key].bytes): return false
	return true

func _owned(code: String) -> Array:
	if code not in OPTIONAL: return []
	var archive := directory.path_join(str(catalog[code].file))
	var paths := [archive,archive+".partial"]
	for key: String in catalog[code].files:
		var path := _name(code,key)
		paths.append_array([path,path+".installing"])
	return paths

func has_files(code: String) -> bool:
	return _owned(code).any(func(file): return FileAccess.file_exists(file))

func remove(code: String) -> bool:
	if busy() or code not in OPTIONAL: return false
	for file: String in _owned(code):
		if FileAccess.file_exists(file) and DirAccess.remove_absolute(file) != OK: return false
	states.erase(code)
	return true

func _fetch(job: Dictionary, folder: String) -> Dictionary:
	var code: String = job.slug
	if code not in OPTIONAL: return {"error":"Download failed"}
	var path := folder.path_join(str(job.file))+".partial"
	var files: Dictionary = catalog[code].files
	var required := int(job.bytes)
	for item in files.values(): required += int(item.bytes)
	var dir := DirAccess.open(folder)
	if not dir or (dir.get_space_left()>0 and dir.get_space_left()<required): return {"error":"Not enough storage"}
	for attempt in 2:
		var outcome := _gather(job,path)
		if not outcome.is_empty(): return outcome
		if FileAccess.get_size(path)==int(job.bytes) and FileAccess.get_sha256(path)==job.sha256: break
		if DirAccess.remove_absolute(path)!=OK or attempt==1: return {"error":"Downloaded file is damaged"}
	var archive := ZIPReader.new()
	if archive.open(path)!=OK: return {"error":"Downloaded file is damaged"}
	for key: String in files:
		if _stopped(): return {"cancelled":true}
		if key!=key.validate_filename(): return {"error":"Downloaded file is damaged"}
		var data := archive.read_file(key)
		if data.size()!=int(files[key].bytes): return {"error":"Downloaded file is damaged"}
		var temp := _name(code,key)+".installing"
		var stream := FileAccess.open(temp,FileAccess.WRITE)
		if not stream or not stream.store_buffer(data): return {"error":"Not enough storage"}
		stream.close()
		if FileAccess.get_sha256(temp)!=files[key].sha256: return {"error":"Downloaded file is damaged"}
	archive.close()
	if _stopped(): return {"cancelled":true}
	for key: String in files:
		var dest := _name(code,key)
		if DirAccess.rename_absolute(dest+".installing",dest)!=OK: return {"error":"Download failed"}
	DirAccess.remove_absolute(path)
	return {"state":READY,"path":_name(code,"encoder.ort")}
