extends Node
## The viewer's own scene files: a private copy of each picked file plus a small catalog.
## Import results live in the cache beside it and are rebuilt from the copy when needed.
signal changed
## A picked file is now in the library; `fresh` is false when it was there already.
signal added(id: String, fresh: bool)
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Budget := preload("res://scripts/scene_import/scene_import_budget.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const GaussianFile := preload("res://scripts/model_viewer/gaussian_file.gd")
const GAUSSIAN_EXTENSIONS := GaussianFile.EXTENSIONS
## Scene-only gate. Gaussian viewing, file discovery and decorations remain available.
const GAUSSIAN_SCENES := false
const EXTENSIONS := ["glb", "fbx", "unity3d", "assetbundle", "bundle", "ab", "vrcw", "omission"] + (GAUSSIAN_EXTENSIONS if GAUSSIAN_SCENES else [])
const MAX_ENTRIES := 1000
## Allow for UTF-8 titles, saved poses, tier summaries and lighting in a full catalogue.
const MAX_CATALOG_BYTES := 8 * 1024 * 1024
const MAX_BYTES := 768 * 1024 * 1024
var directory := "user://scene_import"
var platform: Object
var entries := {}
## A large library must not stat every thumbnail for every menu refresh.
var _thumbs := {}
# Preserve disabled entries verbatim across edits to ordinary scenes. They are
# not candidates for startup, selection, room visits, deletion or activation.
var _hidden := {}
var catalog_loaded := false
var busy := false
var error := ""
var adding := ""
var _request := 0
var _connected: Object
var _thread: Thread
var _origin := ""

static func _extension(title: String, uri: String = "") -> String:
	var extension := title.get_extension().to_lower()
	if extension.is_empty() and not uri.is_empty():
		extension = uri.get_slice("?", 0).get_slice("#", 0).uri_decode().get_extension().to_lower()
	return extension

static func supported(title: String, uri: String = "") -> bool:
	return _extension(title, uri) in EXTENSIONS and (GAUSSIAN_SCENES or not is_gaussian("", uri))

static func is_gaussian(title: String, uri: String = "") -> bool:
	return _extension(title, uri) in GAUSSIAN_EXTENSIONS

static func _local_path(uri: String) -> String:
	var path := uri.trim_prefix("file://").uri_decode()
	if OS.get_name() == "Windows" and path.begins_with("/") and path.length() > 2 and path[2] == ":":
		path = path.trim_prefix("/")
	return path

func _sources() -> String:
	return directory.path_join("sources")

## A room's scene, shown while the viewer is a guest there (co_watch/scene_room.gd): in `entries`
## for the visit so everything reads it as usual, never written to the catalogue.
var visiting: Dictionary = {}
## id -> the viewer's own entry the visit covers, or null when there was none
var _own: Dictionary = {}

func visit(id: String, entry: Dictionary, path: String) -> void:
	if _hidden.has(id) or not supported(str(entry.get("file", "")), path): return
	if not _own.has(id): _own[id] = entries[id].duplicate(true) if entries.has(id) else null
	entries[id] = entry
	visiting[id] = path

## Makes a room's scene the viewer's own (the host allowed it): its file goes into the library.
func keep_visit(id: String) -> bool:
	if not visiting.has(id) or (_own.has(id) and _own[id] != null): return false
	var entry: Dictionary = entries[id].duplicate(true)
	entry["added"] = int(Time.get_unix_time_from_system())
	if not _copy_in(str(visiting[id]), _sources().path_join(str(entry.file))): return false
	_own[id] = entry
	return save_catalog()

static func _copy_in(from: String, to: String) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(to.get_base_dir()))
	return FileAccess.file_exists(to) or DirAccess.copy_absolute(from, ProjectSettings.globalize_path(to)) == OK

func end_visit() -> void:
	for id in _own:
		if _own[id] == null: entries.erase(id)
		else: entries[id] = _own[id]
	_own.clear()
	visiting.clear()

## Favourites and tags must keep references to hidden scenes too.
func catalog_entries() -> Dictionary:
	if _own.is_empty() and _hidden.is_empty(): return entries
	var saved := entries.merged(_hidden)
	for id in _own:
		if _own[id] == null: saved.erase(id)
		else: saved[id] = _own[id]
	return saved

func source_path(id: String) -> String:
	if visiting.has(id): return str(visiting[id])
	var entry: Dictionary = entries.get(id, {})
	return ProjectSettings.globalize_path(_sources().path_join(str(entry.get("file", "")))) if not entry.is_empty() else ""

func remember_thumb(id: String) -> void:
	_thumbs[id] = true

func thumbnail_path(id: String) -> String:
	return ProjectSettings.globalize_path(directory.path_join("thumbs").path_join(id + ".jpg"))

func load_catalog() -> void:
	_thumbs.clear()
	entries.clear()
	_hidden.clear()
	catalog_loaded = false
	var parser := JSON.new()
	var file := FileAccess.open(directory.path_join("library.json"), FileAccess.READ)
	if file == null or file.get_length() > MAX_CATALOG_BYTES or parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary: return
	var saved: Variant = parser.data.get("entries")
	if not saved is Dictionary: return
	catalog_loaded = true
	var added_below := 1 if int(parser.data.get("version", 1)) < 2 else 0
	for id in saved:
		var entry: Variant = saved[id]
		# Only names this library could have written, and only files that are still there.
		if not entry is Dictionary or not str(id).is_valid_hex_number() or str(entry.get("file", "")) != "%s.%s" % [id, str(entry.get("file", "")).get_extension()]: continue
		if not GAUSSIAN_SCENES and is_gaussian(str(entry.file)):
			_hidden[str(id)] = entry
			continue
		if not supported(str(entry.file)) or not FileAccess.file_exists(_sources().path_join(str(entry.file))): continue
		entries[str(id)] = {"title": str(entry.get("title", "")).left(160), "name": str(entry.get("name", "")).left(255), "file": str(entry.file), "bytes": int(entry.get("bytes", 0)),
			"added": int(entry.get("added", 0)), "summary": entry.get("summary", {}) if entry.get("summary") is Dictionary else {}}
		if _entry_valid(entry.get("entry")):
			entries[str(id)]["entry"] = entry.entry
			if entry.get("entry_grounded") == true: entries[str(id)]["entry_grounded"] = true
		if entry.get("backdrop") is String and not str(entry.backdrop).is_empty(): entries[str(id)]["backdrop"] = str(entry.backdrop).left(64)
		if entry.get("light_direction") in LIGHT_DIRECTIONS: entries[str(id)]["light_direction"] = entry.light_direction
		if entry.get("lighting") in LIGHT_TYPES: entries[str(id)]["lighting"] = entry.lighting
		var level: Variant = entry.get("light_percent")
		if (level is float or level is int) and is_finite(level) and float(level) == floorf(level) and int(level) in LIGHT_LEVELS:
			entries[str(id)]["light_percent"] = int(level)
		if (entry.get("size") is float or entry.get("size") is int) and is_finite(entry.size) and not is_equal_approx(clampf(entry.size, SIZE_RANGE.x, SIZE_RANGE.y), 1.0):
			entries[str(id)]["size"] = clampf(entry.size, SIZE_RANGE.x, SIZE_RANGE.y)
			if entry.get("size_stop") is float or entry.get("size_stop") is int: entries[str(id)]["size_stop"] = clampi(int(entry.size_stop) + added_below, 0, SIZE_STOPS.size() - 1)
		if (entry.get("unit") is float or entry.get("unit") is int) and is_finite(entry.unit) and entry.unit > 0.0: entries[str(id)]["unit"] = float(entry.unit)
		if entry.get("origin") is String and not str(entry.origin).is_empty(): entries[str(id)]["origin"] = str(entry.origin).left(64)
		if _screen_valid(entry.get("screen")):
			entries[str(id)]["screen"] = entry.screen
			entries[str(id)]["screen_pinned"] = entry.get("screen_pinned") == true

static func _entry_valid(value: Variant) -> bool:
	return value is Array and value.size() in [4, 5] and value.all(func(number: Variant) -> bool: return (number is float or number is int) and is_finite(number))

## Where the viewer chose to enter this scene, in the scene's own space; null while the scene decides.
func entry(id: String) -> Variant:
	var saved: Variant = entries.get(id, {}).get("entry")
	return Transform3D(Basis(Vector3.UP, float(saved[3])), Vector3(saved[0], saved[1], saved[2])) if _entry_valid(saved) else null

## How large the viewer shows a scene, as a share of the size it was modelled at (what its file calls
## a metre is checked as it is read, see scene_import_units.gd). The size is a coarse stop times a
## fine share; the stop is kept so the coarse row stays where the viewer left it.
const SIZE_STOPS: Array[float] = [0.01, 0.05, 0.1, 0.2, 0.5, 1.0, 2.0, 5.0, 10.0, 20.0, 100.0]
const SIZE_STOP_NAMES: Array[String] = ["1/100", "1/20", "1/10", "1/5", "1/2", "×1", "×2", "×5", "×10", "×20", "×100"]
const SIZE_FINE := Vector2(0.5, 2.0)
const SIZE_RANGE := Vector2(0.005, 200.0)
const ONE_STOP := 5
## The row ended at 1/20 and ×20 in catalogues of version 1, and the sizes at these.
const SIZE_RANGE_ONCE := Vector2(0.025, 40.0)
const LIGHT_DIRECTIONS := preload("res://scripts/scene_import/scene_light.gd").BEARINGS
const LIGHT_TYPES := ["day", "moon", "warm", "off"]
const LIGHT_LEVELS := [25, 50, 75, 100, 125, 150]
const CATALOG_VERSION := 2

func size(id: String) -> float:
	return clampf(float(entries.get(id, {}).get("size", 1.0)), SIZE_RANGE.x, SIZE_RANGE.y)

## The coarse stop a scene's size sits on: the one saved with it, else the nearest on a log scale.
func size_stop(id: String) -> int:
	var saved: Variant = entries.get(id, {}).get("size_stop")
	if saved is int or saved is float:
		var stop := clampi(int(saved), 0, SIZE_STOPS.size() - 1)
		var share := size(id) / SIZE_STOPS[stop]
		if share >= SIZE_FINE.x - 0.001 and share <= SIZE_FINE.y + 0.001: return stop
	return nearest_stop(size(id))

static func nearest_stop(value: float) -> int:
	var best := ONE_STOP
	for index in SIZE_STOPS.size():
		if absf(log(value / SIZE_STOPS[index])) < absf(log(value / SIZE_STOPS[best])) - 0.0001: best = index
	return best

## The fine share of a scene's size, against its coarse stop.
func size_fine(id: String) -> float:
	return clampf(size(id) / SIZE_STOPS[size_stop(id)], SIZE_FINE.x, SIZE_FINE.y)

## Saves a size; `stop` is the coarse stop it was set from, or -1 to take the nearest.
func set_size(id: String, value: float, stop: int = -1) -> bool:
	if not entries.has(id) or not is_finite(value): return false
	var previous: Dictionary = entries[id].duplicate()
	value = clampf(value, SIZE_RANGE.x, SIZE_RANGE.y)
	stop = clampi(stop, 0, SIZE_STOPS.size() - 1) if stop >= 0 else nearest_stop(value)
	if is_equal_approx(value, size(id)) and stop == size_stop(id): return true
	if is_equal_approx(value, 1.0) and stop == ONE_STOP:
		entries[id].erase("size"); entries[id].erase("size_stop")
	else:
		entries[id]["size"] = value
		entries[id]["size_stop"] = stop
	if save_catalog(): return true
	entries[id] = previous
	return false

## A scene's file was read and `unit` is what one of its units turned out to be in metres. Places
## and a size kept from before that was known are brought along, once. Returns how much larger the
## numbers of its space are now; 1 when nothing changed.
func take_unit(id: String, unit: float) -> float:
	if not entries.has(id) or not is_finite(unit) or unit <= 0.0: return 1.0
	var ratio := unit / float(entries[id].get("unit", 1.0))
	if is_equal_approx(ratio, 1.0): return 1.0
	var item: Dictionary = entries[id].duplicate(true)
	item["unit"] = unit
	for place in ["entry", "screen"]:
		if item.has(place): for axis in 3: item[place][axis] = float(item[place][axis]) * ratio
	if item.has("size"):
		var before := float(item.size)
		item.erase("size")
		item.erase("size_stop")
		var now := clampf(before / ratio, SIZE_RANGE.x, SIZE_RANGE.y)
		# At the end of the row the viewer could go no further: that was not the size they wanted.
		if before > SIZE_RANGE_ONCE.x * 1.01 and before < SIZE_RANGE_ONCE.y * 0.99 and not is_equal_approx(now, 1.0):
			item["size"] = now
			item["size_stop"] = nearest_stop(now)
	entries[id] = item
	save_catalog()
	return ratio

func direction(id: String) -> String:
	var choice: Variant = entries.get(id, {}).get("light_direction")
	return str(choice) if choice in LIGHT_DIRECTIONS else "auto"

func set_direction(id: String, choice: String) -> bool:
	if not entries.has(id) or visiting.has(id) or choice not in LIGHT_DIRECTIONS: return false
	var previous: Dictionary = entries[id]
	entries[id] = previous.merged({"light_direction": choice}, true)
	if save_catalog(): return true
	entries[id] = previous
	return false

func lighting(id: String) -> String:
	return str(entries.get(id, {}).get("lighting", "day"))

func light_percent(id: String) -> int:
	return int(entries.get(id, {}).get("light_percent", 100))

func set_lighting(id: String, kind: String, percent: int) -> bool:
	if not entries.has(id) or kind not in LIGHT_TYPES or percent not in LIGHT_LEVELS: return false
	var previous: Dictionary = entries[id]
	var updated := previous.duplicate()
	updated["lighting"] = kind
	updated["light_percent"] = percent
	entries[id] = updated
	if save_catalog(): return true
	entries[id] = previous
	return false

## The panorama the viewer put behind a scene that has no sky of its own; empty for none.
func backdrop(id: String) -> String:
	return str(entries.get(id, {}).get("backdrop", ""))

func set_backdrop(id: String, panorama: String) -> bool:
	if not entries.has(id): return false
	var previous := backdrop(id)
	if panorama.is_empty(): entries[id].erase("backdrop")
	else: entries[id]["backdrop"] = panorama.left(64)
	if save_catalog(): return true
	if previous.is_empty(): entries[id].erase("backdrop")
	else: entries[id]["backdrop"] = previous
	return false

## The posture (index into the controller's list) the entry point was saved with.
func entry_pose(id: String) -> int:
	var saved: Variant = entries.get(id, {}).get("entry")
	return maxi(0, int(saved[4])) if _entry_valid(saved) and saved.size() == 5 else 0

## Older scans and viewpoints saved in flight store the eyes. Keep the five
## coordinates unchanged and mark only scans saved while standing on a floor.
func entry_grounded(id: String) -> bool:
	return entries.get(id, {}).get("entry_grounded") == true

func set_entry(id: String, place: Transform3D, posture: int = 0, grounded: bool = false) -> bool:
	if not entries.has(id) or not place.is_finite(): return false
	var previous: Dictionary = entries[id].duplicate()
	entries[id]["entry"] = [place.origin.x, place.origin.y, place.origin.z, place.basis.get_euler().y, posture]
	if grounded: entries[id]["entry_grounded"] = true
	else: entries[id].erase("entry_grounded")
	if save_catalog(): return true
	entries[id] = previous
	return false

static func _screen_valid(value: Variant) -> bool:
	return value is Array and value.size() == 7 and value.all(func(number: Variant) -> bool: return (number is float or number is int) and is_finite(number))

## Where the viewer fixed the screen in this scene: the middle of its bottom edge, in the scene's
## own space. Null while the screen follows the viewer. The place is kept when the switch is off.
func screen_pin(id: String) -> Variant:
	var item: Dictionary = entries.get(id, {})
	var saved: Variant = item.get("screen")
	if not item.get("screen_pinned", false) or not _screen_valid(saved): return null
	var turn := Quaternion(saved[3], saved[4], saved[5], saved[6])
	if turn.length_squared() < 0.0001: return null
	return Transform3D(Basis(turn.normalized()), Vector3(saved[0], saved[1], saved[2]))

## Null turns the switch off and keeps the last place.
func set_screen_pin(id: String, place: Variant) -> bool:
	if not entries.has(id) or (place != null and not (place is Transform3D and (place as Transform3D).is_finite())): return false
	var previous: Dictionary = entries[id].duplicate(true)
	entries[id]["screen_pinned"] = place != null
	if place is Transform3D:
		var at: Vector3 = place.origin
		var turn: Quaternion = (place as Transform3D).basis.orthonormalized().get_rotation_quaternion()
		entries[id]["screen"] = [at.x, at.y, at.z, turn.x, turn.y, turn.z, turn.w]
	if save_catalog(): return true
	entries[id] = previous
	return false

func save_catalog() -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	var partial := directory.path_join("library.json.partial")
	var bytes := JSON.stringify({"version": CATALOG_VERSION, "entries": catalog_entries()}).to_utf8_buffer()
	if bytes.size() > MAX_CATALOG_BYTES: return false
	var file := FileAccess.open(partial, FileAccess.WRITE)
	if file == null or not file.store_buffer(bytes): return false
	file.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(partial), ProjectSettings.globalize_path(directory.path_join("library.json"))) == OK

func rows() -> Array:
	var result: Array = []
	# One directory scan for a large library. The Windows staging step places
	# the pictures beside the catalogue and gives them a prefix.
	if entries.size() > 128 and _thumbs.is_empty():
		var sample := thumbnail_path("")
		var files := {}
		if DirAccess.dir_exists_absolute(sample.get_base_dir()):
			for leaf in DirAccess.get_files_at(sample.get_base_dir()): files[leaf] = true
		var stem := sample.get_file().trim_suffix(".jpg")
		for id in entries: _thumbs[id] = files.has(stem + str(id) + ".jpg")
	for id in entries:
		var item: Dictionary = entries[id].duplicate(true)
		item["id"] = id
		if not _thumbs.has(id): _thumbs[id] = FileAccess.file_exists(thumbnail_path(id))
		item["thumb"] = _thumbs[id]
		result.append(item)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.added) < int(b.added))
	return result

func progress() -> float:
	if _request > 0 and Methods.supports(platform, "scene_file_import_progress"): return clampf(float(platform.scene_file_import_progress(_request)), -1.0, 1.0)
	return -1.0 if busy else 0.0

## Starts copying one picked file (media-library URI or a local path) into the library.
## `bytes` is the size the source reports, when it does: with the name it spots a file that is
## already here before anything is copied. The copy's content is compared afterwards either way.
func add(uri: String, title: String, bytes: int = -1) -> bool:
	if busy: return false
	error = ""
	if not supported(title, uri):
		error = "Unsupported scene format"
		changed.emit()
		return false
	# Two scans at the same point budget can have the same name and byte count.
	var gaussian := is_gaussian(title, uri)
	if not gaussian:
		for id in entries:
			if bytes > 0 and int(entries[id].bytes) == bytes and str(entries[id].get("name", "")) == title:
				added.emit(id, false)
				return false
	if gaussian and bytes > GaussianFile.MAX_BYTES: error = "Model file too large"
	elif entries.size() >= MAX_ENTRIES: error = "Scene library is full"
	if not error.is_empty():
		changed.emit()
		return false
	adding = title
	if Methods.supports(platform, "import_scene_file"):
		if _connected != platform:
			_connected = platform
			platform.connect("scene_file_imported", _on_imported)
		var ext := _extension(title, uri)
		var transfer := title if not title.get_extension().is_empty() or ext.is_empty() else "%s.%s" % [title, ext]
		_request = int(platform.import_scene_file(uri, transfer))
		if _request > 0:
			busy = true
			changed.emit()
			return true
		error = "Scene import unavailable"
		changed.emit()
		return false
	var path := _local_path(uri)
	if not FileAccess.file_exists(path):
		error = "Scene import unavailable"
		changed.emit()
		return false
	busy = true
	_thread = Thread.new()
	if _thread.start(_copy.bind(path, _extension(title, uri))) != OK:
		_thread = null
		busy = false
		error = "Scene import unavailable"
	changed.emit()
	return busy

## Takes a file the app itself brought in (a gallery download, already whole and checked) by
## moving it into the library. `origin` names the gallery scene, so its card knows it is here.
func adopt(path: String, title: String, origin: String, sha256: String = "") -> bool:
	if not supported(path) or (not GAUSSIAN_SCENES and is_gaussian(title)):
		error = "Unsupported scene format"
		return false
	if busy or entries.size() >= MAX_ENTRIES:
		error = "" if busy else "Scene library is full"
		return false
	error = ""
	adding = title
	_origin = origin
	# A first scene of all may come from the gallery: the folder picked files land in is not there yet.
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_sources()))
	_finish({"state": "ready", "path": path, "bytes": FileAccess.get_size(path), "sha256": sha256})
	_origin = ""
	return error.is_empty()

## Gallery scene -> the library entry holding it.
func origins() -> Dictionary:
	var found := {}
	for id in entries:
		var origin := str(entries[id].get("origin", ""))
		if not origin.is_empty(): found[origin] = id
	return found

func cancel() -> void:
	if _request > 0 and Methods.supports(platform, "cancel_scene_file_import"): platform.cancel_scene_file_import(_request)
	if _request > 0:
		_request = 0
		busy = false
		changed.emit()

func _copy(path: String, extension: String) -> Dictionary:
	var input := FileAccess.open(path, FileAccess.READ)
	if input == null or input.get_length() <= 0 or input.get_length() > MAX_BYTES: return {"state": "error", "error": "Scene import unavailable"}
	if extension in GAUSSIAN_EXTENSIONS and input.get_length() > GaussianFile.MAX_BYTES: return {"state": "error", "error": "Model file too large"}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_sources()))
	var target := _sources().path_join("%d.%s" % [Time.get_ticks_usec(), extension])
	var output := FileAccess.open(target, FileAccess.WRITE)
	if output == null: return {"state": "error", "error": "Could not save scene"}
	while input.get_position() < input.get_length():
		var chunk := input.get_buffer(mini(1024 * 1024, input.get_length() - input.get_position()))
		if chunk.is_empty() or not output.store_buffer(chunk):
			output.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
			return {"state": "error", "error": "Could not save scene"}
	output.close()
	return GaussianFile.identify({"state": "ready", "path": ProjectSettings.globalize_path(target), "bytes": input.get_length()})

func _process(_delta: float) -> void:
	if _thread and not _thread.is_alive():
		var result: Dictionary = _thread.wait_to_finish()
		_thread = null
		_finish(result)

func _on_imported(id: int, payload: String) -> void:
	if id != _request: return
	_request = 0
	var parser := JSON.new()
	var result: Dictionary = parser.data if parser.parse(payload) == OK and parser.data is Dictionary else {"state": "error"}
	if GAUSSIAN_SCENES and result.get("state") == "ready" and is_gaussian(str(result.get("path", ""))):
		_thread = Thread.new()
		if _thread.start(GaussianFile.identify.bind(result)) == OK: return
		_thread = null
	_finish(result)

func _finish(result: Dictionary) -> void:
	busy = false
	var landed := ""
	var fresh := false
	if result.get("state", "") != "ready":
		if not result.get("cancelled", false): error = str(result.get("error", "Could not download scene")).left(120)
		changed.emit()
		return
	var saved := str(result.get("path", ""))
	if not supported(saved):
		error = "Unsupported scene format"
		changed.emit()
		return
	var id := ""
	if is_gaussian(saved):
		if FileAccess.get_size(saved) > GaussianFile.MAX_BYTES:
			DirAccess.remove_absolute(saved)
			error = "Model file too large"
			changed.emit()
			return
		id = GaussianFile.source_id(saved, str(result.get("sha256", "")))
	else:
		id = Cache.key(saved, "source")
	if id.is_empty():
		DirAccess.remove_absolute(saved)
		error = "Could not save scene"
	elif entries.has(id):
		# The same file again: keep the first copy.
		DirAccess.remove_absolute(saved)
		landed = id
		if not _origin.is_empty() and not entries[id].has("origin"):
			entries[id]["origin"] = _origin
			save_catalog()
	else:
		var file := "%s.%s" % [id, saved.get_extension().to_lower()]
		if DirAccess.rename_absolute(saved, ProjectSettings.globalize_path(_sources().path_join(file))) != OK:
			DirAccess.remove_absolute(saved)
			error = "Could not save scene"
		else:
			entries[id] = {"title": adding.get_basename().left(160), "name": adding.left(255), "file": file, "bytes": int(result.get("bytes", 0)), "added": int(Time.get_unix_time_from_system()), "summary": {}}
			if not _origin.is_empty(): entries[id]["origin"] = _origin
			if not save_catalog():
				DirAccess.remove_absolute(ProjectSettings.globalize_path(_sources().path_join(file)))
				entries.erase(id)
				error = "Could not save scene"
			else:
				landed = id
				fresh = true
	changed.emit()
	if not landed.is_empty(): added.emit(landed, fresh)

## What the last import of this scene produced, kept for the card (triangles, what was cut).
func note_summary(id: String, tier: String, info: Dictionary) -> void:
	if not entries.has(id): return
	var stats: Dictionary = info.get("stats", {})
	var actions: Dictionary = info.get("actions", {})
	entries[id].summary[tier] = {"triangles": int(stats.get("triangles", 0)), "batches": int(stats.get("batches", 0)),
		"texture_bytes": int(stats.get("texture_bytes", 0)), "culled": int(actions.get("meshes_culled", 0)),
		"over_budget": info.get("over_budget", []), "source": str(info.get("source", ""))}
	if stats.has("splats"):
		entries[id].summary[tier]["splats"] = stats.splats
		entries[id].summary[tier]["drawn"] = stats.drawn
		var spawn: String = info.get("layout", {}).get("source", "")
		entries[id].summary[tier]["floor_spawn"] = spawn == "floor"
		entries[id].summary[tier]["outside_spawn"] = spawn == "outside"
	save_catalog()

func rename(id: String, title: String) -> bool:
	var clean := title.strip_edges().replace("
", " ").replace("
", " ").left(80)
	if not entries.has(id) or clean.is_empty(): return false
	var previous: String = entries[id].title
	entries[id].title = clean
	if not save_catalog():
		entries[id].title = previous
		return false
	changed.emit()
	return true

func remove(ids: Array) -> bool:
	for id in ids:
		if not entries.has(str(id)): continue
		var path := source_path(str(id))
		if not is_gaussian(path):
			for tier in [Budget.LOW, Budget.HIGH]: Cache.remove(Cache.key(path, tier), directory)
		DirAccess.remove_absolute(path)
		if FileAccess.file_exists(thumbnail_path(str(id))): DirAccess.remove_absolute(thumbnail_path(str(id)))
		_thumbs.erase(str(id))
		entries.erase(str(id))
	var saved := save_catalog()
	if not saved: error = "Could not save scene library"
	changed.emit()
	return saved

func _exit_tree() -> void:
	if _thread: _thread.wait_to_finish()
