extends "res://scripts/scene_import/scene_gallery.gd"
## One optional download, two independently resumable files. The marker is the
## commit point shared with ListeningModels.kt, never a substitute for hashing.
const Portrait := preload("res://scripts/portrait_model.gd")
const ID := "sensevoice"
const MARKER := "c71f0ce00bec-f449eb28dc56.ready"
const UPSTREAM := "/csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17/resolve/2365baeacb507f821a0c8120fcee3d484dba7a07/"
const FILES := [
	{"file":"sensevoice-c71f0ce00bec.onnx", "upstream":"model.int8.onnx", "bytes":239233841,
	"sha256":"c71f0ce00bec95b07744e116345e33d8cbbe08cef896382cf907bf4b51a2cd51"},
	{"file":"sensevoice-f449eb28dc56.txt", "upstream":"tokens.txt", "bytes":315894,
	"sha256":"f449eb28dc567533d7fa59be34e2abca8784f771850c78a47fb731a31429a1dc"}]
const SIZE := 239549735

func _init(folder: String) -> void:
	directory = folder
	rows.append({"slug": ID, "tiers": {"all": FILES[0]}})

static func download_sites(locale: String, channel: String) -> Array:
	# Omit the rate-limited r2.dev mirror for this large download.
	var order := Portrait.model_mirrors(locale, channel, WORLD.slice(0, 1), MAINLAND, "SenseVoiceSmall_ONNX")
	order.append(["huggingface.co", 443, true, UPSTREAM])
	return order

func site_order() -> Array:
	if not sites.is_empty(): return super.site_order()
	return download_sites(OS.get_locale(), Portrait.Channel.current())

func _transfer(job: Dictionary, partial: String, held: int, site: Array) -> Dictionary:
	if site[3] == UPSTREAM:
		return _transfer_path(job, partial, held, site, UPSTREAM + str(job.upstream), 4)
	var result := super._transfer(job, partial, held, site)
	# A cached 404 at a mirror must not suppress a retry at another site.
	return {"error":"Download failed"} if result.get("state") == WITHDRAWN else result

func installed() -> bool:
	if not FileAccess.file_exists(directory.path_join(MARKER)): return false
	for item in FILES:
		var path := directory.path_join(item.file)
		if not FileAccess.file_exists(path) or FileAccess.get_size(path) != item.bytes: return false
	return true

func start() -> bool:
	if busy(): return false
	states.erase(ID)
	return request(ID, "all")

func busy() -> bool:
	return states.get(ID, {}).get("state") in [LOADING, QUEUED]

func percent() -> int:
	_lock.lock()
	var done := _received + (int(FILES[0].bytes) if _expected == FILES[1].bytes else 0)
	_lock.unlock()
	return clampi(int(done * 100.0 / SIZE), 0, 99)

func _filenames() -> Array:
	return [MARKER, MARKER + ".tmp", FILES[0].file, FILES[1].file, FILES[0].file + ".partial", FILES[1].file + ".partial"]

func has_files() -> bool:
	return _filenames().any(func(name): return FileAccess.file_exists(directory.path_join(name)))

func remove() -> bool:
	if busy(): return false
	for name in _filenames():
		var path := ProjectSettings.globalize_path(directory.path_join(name))
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK: return false
	states.erase(ID)
	return true

func _fetch(job: Dictionary, folder: String) -> Dictionary:
	var dir := DirAccess.open(folder)
	if not dir: return {"error":"Not enough storage"}
	var needed := SIZE
	for item in FILES:
		var path := folder.path_join(item.file)
		if FileAccess.file_exists(path) and FileAccess.get_size(path) == item.bytes and FileAccess.get_sha256(path) == item.sha256:
			needed -= int(item.bytes)
			continue
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK: return {"error":"Download failed"}
		if FileAccess.file_exists(path + ".partial"):
			needed -= clampi(FileAccess.get_size(path + ".partial"), 0, item.bytes)
	var free := dir.get_space_left()
	if free > 0 and free < needed: return {"error":"Not enough storage"}
	var order: Array = job.sites.duplicate()
	_good = []
	for item in FILES:
		if _stopped(): return {"cancelled":true}
		if FileAccess.file_exists(folder.path_join(item.file)): continue
		var part: Dictionary = item.duplicate()
		part.sites = order
		_lock.lock()
		_expected = int(item.bytes)
		_received = 0
		_lock.unlock()
		var outcome := super._fetch(part, folder)
		if outcome.get("state") != READY: return outcome
		# Fetch the vocabulary from the site that just delivered the weights.
		if order.has(_good):
			order.erase(_good)
			order.push_front(_good)
	if _stopped(): return {"cancelled":true}
	var marker := folder.path_join(MARKER)
	var file := FileAccess.open(marker + ".tmp", FileAccess.WRITE)
	if not file: return {"error":"Not enough storage"}
	file.store_line(ID)
	file.close()
	if DirAccess.rename_absolute(marker + ".tmp", marker) != OK: return {"error":"Download failed"}
	return {"state": READY, "path": marker}
