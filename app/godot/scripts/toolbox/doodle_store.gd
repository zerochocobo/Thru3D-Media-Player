extends RefCounted
## One resumable drawing. Writes are serialized and the next pending version
## supersedes earlier edits. A closed draft is never inferred from an IO failure.
const Methods := preload("res://scripts/platform_methods.gd")
const VERSION := 1
const MAX_BYTES := 16 * 1024 * 1024
var directory := "user://doodles"
var desktop_downloads := ""
var _writer: Thread
var _next := {}
var failed := false

func _path() -> String:
	return ProjectSettings.globalize_path(directory.path_join("current.draw"))

static func _read_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() < 8 or file.get_length() > MAX_BYTES: return {}
	if file.get_32() != file.get_length() - 4: return {}
	file.seek(0)
	var record: Variant = file.get_var(false)
	if not record is Dictionary or record.get("version") != VERSION: return {}
	if record.get("empty") == true: return record
	if not record.get("data") is Dictionary or not record.get("place") is String: return {}
	if not record.get("local") is Transform3D or not record.local.is_finite(): return {}
	var scale: Vector3 = record.local.basis.get_scale()
	if scale[scale.min_axis_index()] < 0.00001 or scale[scale.max_axis_index()] > 100000.0: return {}
	if not scale.is_equal_approx(Vector3.ONE * scale.x) or record.local.basis.determinant() <= 0: return {}
	if not record.local.basis.scaled(Vector3.ONE / scale.x).is_equal_approx(record.local.basis.orthonormalized()): return {}
	return record

func read() -> Dictionary:
	flush()
	var found := false
	for path in [_path(), _path()+".bak"]:
		if not FileAccess.file_exists(path): continue
		found = true
		var record := _read_file(path)
		if not record.is_empty(): return {} if record.get("empty", false) else record
	return {"error":"Could not open draft"} if found else {}

static func _write(path: String, record: Dictionary) -> bool:
	if FileAccess.file_exists(path.get_base_dir()): return false
	if DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK: return false
	var temp := path + ".part"
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null: return false
	file.store_var(record, false)
	file.flush()
	var ok := file.get_error() == OK and file.get_length() <= MAX_BYTES
	file.close()
	if not ok or _read_file(temp).is_empty():
		DirAccess.remove_absolute(temp)
		return false
	var backup := path + ".bak"
	if FileAccess.file_exists(path):
		if not _read_file(path).is_empty():
			if FileAccess.file_exists(backup) and DirAccess.remove_absolute(backup) != OK: return false
			if DirAccess.rename_absolute(path, backup) != OK: return false
		elif DirAccess.remove_absolute(path) != OK: return false
	if DirAccess.rename_absolute(temp, path) != OK:
		if FileAccess.file_exists(backup): DirAccess.rename_absolute(backup, path)
		return false
	if FileAccess.file_exists(backup): DirAccess.remove_absolute(backup)
	return true

func save(record: Dictionary) -> void:
	_next = record
	_next.version = VERSION
	poll()

func poll(wait: bool = false) -> void:
	if _writer:
		if not wait and _writer.is_alive(): return
		failed = not bool(_writer.wait_to_finish())
		_writer = null
	if _next.is_empty(): return
	var record := _next
	_next = {}
	var path := _path()
	_writer = Thread.new()
	if _writer.start(_write.bind(path,record),Thread.PRIORITY_LOW) != OK:
		_writer = null
		failed = not _write(path,record)

func flush() -> bool:
	while _writer or not _next.is_empty(): poll(true)
	return not failed

## Each worker owns just its staging file. Files for the private catalog are
## written inside the catalog's own source directory, never into Downloads.
static func staging(folder: String) -> String:
	var path := ProjectSettings.globalize_path(folder)
	if DirAccess.make_dir_recursive_absolute(path) != OK: return ""
	return path.path_join("drawing-" + Crypto.new().generate_random_bytes(16).hex_encode() + ".glb")

func publish(path: String, platform: Object) -> bool:
	if Methods.supports(platform,"save_drawing_glb"):
		return bool(platform.save_drawing_glb(path))
	if OS.get_name() == "Android": return false
	var base := desktop_downloads if not desktop_downloads.is_empty() else OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
	if base.is_empty() or FileAccess.file_exists(base): return false
	var folder := base.path_join("Thru3D/Drawings")
	if DirAccess.make_dir_recursive_absolute(folder) != OK: return false
	var destination := folder.path_join(path.get_file())
	if FileAccess.file_exists(destination): return false
	var partial := destination+".part"
	if DirAccess.copy_absolute(path, partial) == OK and FileAccess.get_size(partial) == FileAccess.get_size(path) and DirAccess.rename_absolute(partial, destination) == OK: return true
	if FileAccess.file_exists(partial): DirAccess.remove_absolute(partial)
	return false
