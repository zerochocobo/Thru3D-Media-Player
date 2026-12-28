extends RefCounted
## Files of a room's scene, named by their content: the host lists each with its SHA-256 and one
## hash per 1 MiB piece; a guest keeps what it received under that name. A piece is written to disk
## as soon as it checks out, so a dropped connection only costs the pieces still in flight.
##
## Guest side, under `root` (user://co_watch/files):
##   <sha>          a whole file, checked
##   <sha>.part     pieces received so far, at their own offsets
##   <sha>.have     one byte per piece: 1 = written and checked
##   index.json     when each whole file was last used, for trimming

const PIECE := 1048576
const LIMIT := 4 * 1024 * 1024 * 1024

var root := "user://co_watch/files"
## path -> {bytes, modified, sha, pieces}; whole-file hashes of the host's own files, so a room
## that opens again does not read every file again.
var _known: Dictionary = {}
var _known_path := "user://co_watch/hashes.json"
var _used: Dictionary = {}
## sha -> {task, out}: whole-file checks running on a worker; task is -1 once it was waited for
var _finishing := {}


func _init(directory := "user://co_watch") -> void:
	root = directory.path_join("files")
	_known_path = directory.path_join("hashes.json")
	DirAccess.make_dir_recursive_absolute(root)
	_known = _read_json(_known_path)
	_used = _read_json(root.path_join("index.json"))


## The engine crashes on quitting when a task was never waited for, and one still reading would keep
## its file from being moved: a check still running when the room is left is told to stop.
func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	for job: Dictionary in _finishing.values():
		job.out.stop = true
	for job: Dictionary in _finishing.values():
		if job.task >= 0:
			WorkerThreadPool.wait_for_task_completion(job.task)


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var value: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return value if value is Dictionary else {}


static func _write_json(path: String, value: Dictionary) -> void:
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify(value))
	file.close()
	DirAccess.rename_absolute(path + ".new", path)


static func sha_of(data: PackedByteArray) -> String:
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	if not data.is_empty():
		context.update(data)
	return context.finish().hex_encode()


static func valid_sha(value: Variant) -> bool:
	return value is String and value.length() == 64 and value.is_valid_hex_number()


static func piece_count(bytes: int) -> int:
	return maxi(1, ceili(bytes / float(PIECE)))


# Host: describe a file

## {sha, bytes, pieces} for a file, or {} when it cannot be read. Remembered by path, size and
## modification time. Reads the whole file the first time: call it off the main thread.
func describe(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var bytes := file.get_length()
	var modified := FileAccess.get_modified_time(path)
	var known: Dictionary = _known.get(path, {})
	if int(known.get("bytes", -1)) == bytes and int(known.get("modified", -1)) == modified and valid_sha(known.get("sha")):
		return {"sha": known.sha, "bytes": bytes, "pieces": known.pieces}
	var whole := HashingContext.new()
	whole.start(HashingContext.HASH_SHA256)
	var pieces: Array[String] = []
	while file.get_position() < bytes:
		var chunk := file.get_buffer(PIECE)
		if chunk.is_empty():
			return {}
		whole.update(chunk)
		pieces.append(sha_of(chunk))
	if bytes == 0:
		pieces.append(sha_of(PackedByteArray()))
	var sha := whole.finish().hex_encode()
	_known[path] = {"bytes": bytes, "modified": modified, "sha": sha, "pieces": pieces}
	_write_json(_known_path, _known)
	return {"sha": sha, "bytes": bytes, "pieces": pieces}


## A piece of a host file, or an empty array.
static func read_piece(path: String, index: int) -> PackedByteArray:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or index * PIECE >= maxi(file.get_length(), 1):
		return PackedByteArray()
	file.seek(index * PIECE)
	return file.get_buffer(PIECE)


# Guest: what is here

func path_of(sha: String) -> String:
	return root.path_join(sha)


func has(sha: String) -> bool:
	return valid_sha(sha) and FileAccess.file_exists(path_of(sha))


## Indices of the pieces still missing for a described file.
func missing(sha: String, bytes: int) -> Array[int]:
	var count := piece_count(bytes)
	var result: Array[int] = []
	if has(sha):
		return result
	var have := _have(sha, count)
	for index in count:
		if have[index] == 0:
			result.append(index)
	return result


## Bytes still to fetch for a described file.
func missing_bytes(sha: String, bytes: int) -> int:
	var total := 0
	for index in missing(sha, bytes):
		total += mini(PIECE, bytes - index * PIECE) if bytes > 0 else 0
	return total


func _have(sha: String, count: int) -> PackedByteArray:
	var have := FileAccess.get_file_as_bytes(path_of(sha) + ".have")
	# Pieces only count if the part file is still there to hold them.
	if have.size() != count or not FileAccess.file_exists(path_of(sha) + ".part"):
		have = PackedByteArray()
		have.resize(count)
	return have


## Stores one piece after checking it against the host's list. Returns false for a bad piece,
## which is then fetched again.
func put_piece(sha: String, description: Dictionary, index: int, data: PackedByteArray) -> bool:
	var bytes := int(description.bytes)
	var pieces: Array = description.pieces
	var count := piece_count(bytes)
	if index < 0 or index >= count or pieces.size() != count or has(sha):
		return false
	var expected := mini(PIECE, bytes - index * PIECE) if bytes > 0 else 0
	if data.size() != expected or sha_of(data) != str(pieces[index]):
		return false
	var part := path_of(sha) + ".part"
	var file := FileAccess.open(part, FileAccess.READ_WRITE if FileAccess.file_exists(part) else FileAccess.WRITE)
	if file == null:
		return false
	file.seek(index * PIECE)
	file.store_buffer(data)
	file.close()
	var have := _have(sha, count)
	have[index] = 1
	var marks := FileAccess.open(path_of(sha) + ".have", FileAccess.WRITE)
	if marks == null:
		return false
	marks.store_buffer(have)
	marks.close()
	if have.count(1) == count:
		finish(sha, bytes)
	return true


## Every piece is here: the whole file is checked on a worker (a scene can be hundreds of
## megabytes, too long to read through on the frame), then settle() puts it in place.
func finish(sha: String, bytes: int) -> void:
	if _finishing.has(sha) or has(sha):
		return
	var part := path_of(sha) + ".part"
	var out := {"ok": false, "stop": false}
	_finishing[sha] = {"task": WorkerThreadPool.add_task(_check_whole.bind(part, sha, bytes, out)), "out": out}


static func _check_whole(part: String, sha: String, bytes: int, out: Dictionary) -> void:
	var file := FileAccess.open(part, FileAccess.READ)
	if file == null:
		return
	var whole := HashingContext.new()
	whole.start(HashingContext.HASH_SHA256)
	while file.get_position() < file.get_length():
		if out.stop:
			return
		whole.update(file.get_buffer(PIECE))
	var length := file.get_length()
	file.close()
	out.ok = length == bytes and whole.finish().hex_encode() == sha


## Whether whole-file checks are still running.
func finishing() -> bool:
	return not _finishing.is_empty()


## Puts files whose check is done in place; returns the hashes that failed it, which start over.
func settle() -> Array[String]:
	var failed: Array[String] = []
	for sha: String in _finishing.keys():
		var job: Dictionary = _finishing[sha]
		# The pool forgets a task once it was waited for: asked again, it would never be completed.
		if job.task >= 0:
			if not WorkerThreadPool.is_task_completed(job.task):
				continue
			WorkerThreadPool.wait_for_task_completion(job.task)
			job.task = -1
		if not job.out.ok:
			_finishing.erase(sha)
			# Every piece checked out, so only a disk fault gets here: start the file over.
			forget(sha)
			failed.append(sha)
			continue
		# A part still open elsewhere cannot be renamed on some systems: tried again next time.
		if not has(sha) and DirAccess.rename_absolute(path_of(sha) + ".part", path_of(sha)) != OK:
			continue
		_finishing.erase(sha)
		DirAccess.remove_absolute(path_of(sha) + ".have")
		touch(sha)
	return failed


## Notes that a whole file was used now, so trimming keeps it longest.
func touch(sha: String) -> void:
	_used[sha] = int(Time.get_unix_time_from_system())
	_write_json(root.path_join("index.json"), _used)


func forget(sha: String) -> void:
	for suffix in ["", ".part", ".have"]:
		if FileAccess.file_exists(path_of(sha) + suffix):
			DirAccess.remove_absolute(path_of(sha) + suffix)
	_used.erase(sha)


## Total bytes held, whole files and parts.
func held() -> int:
	var total := 0
	for name in DirAccess.get_files_at(root):
		if name.get_basename().length() == 64:
			var file := FileAccess.open(root.path_join(name), FileAccess.READ)
			if file:
				total += file.get_length()
	return total


## Removes the files used longest ago until the cache fits `limit`; never the ones in `keep`.
func trim(keep: Array = [], limit := LIMIT) -> void:
	var total := held()
	if total <= limit:
		return
	var names: Array[String] = []
	for name in DirAccess.get_files_at(root):
		var sha := name.get_slice(".", 0)
		if valid_sha(sha) and not names.has(sha) and not keep.has(sha):
			names.append(sha)
	names.sort_custom(func(a: String, b: String) -> bool: return int(_used.get(a, 0)) < int(_used.get(b, 0)))
	for sha in names:
		if total <= limit:
			break
		for suffix in ["", ".part"]:
			var file := FileAccess.open(path_of(sha) + suffix, FileAccess.READ)
			if file:
				total -= file.get_length()
		forget(sha)
	_write_json(root.path_join("index.json"), _used)


func clear() -> void:
	for name in DirAccess.get_files_at(root):
		DirAccess.remove_absolute(root.path_join(name))
	_used.clear()
