extends Node
## The viewer's own things to put in a scene: a private copy of each picked model or picture,
## and where each one stands in every place it was put (an imported scene, a panorama, the
## dark background, passthrough). A placement names its thing; nothing is merged into a file.
signal changed
## A picked file is now here; `fresh` is false when it was here already.
signal added(id: String, fresh: bool)
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const MODELS := ["glb", "fbx"]
const IMAGES := ["jpg", "jpeg", "png", "webp"]
const MAX_ITEMS := 128
const MAX_PLACED := 32
const MAX_MODEL_BYTES := 128 * 1024 * 1024
const MAX_IMAGE_BYTES := 64 * 1024 * 1024
var directory := "user://scene_props"
var platform: Object
var items := {}
## place -> [{item, at: [x, y, z, qx, qy, qz, qw, scale]}], in the place's own space.
var places := {}
var busy := false
var error := ""
var adding := ""
var _request := 0
var _connected: Object
var _thread: Thread

static func kind_of(title: String) -> String:
	var extension := title.get_extension().to_lower()
	return "model" if extension in MODELS else "image" if extension in IMAGES else ""

func _sources() -> String:
	return directory.path_join("sources")

func source_path(id: String) -> String:
	var item: Dictionary = items.get(id, {})
	return ProjectSettings.globalize_path(_sources().path_join(str(item.get("file", "")))) if not item.is_empty() else ""

func thumbnail_path(id: String) -> String:
	return ProjectSettings.globalize_path(directory.path_join("thumbs").path_join(id + ".jpg"))

static func _numbers(value: Variant, count: int) -> bool:
	return value is Array and value.size() == count and value.all(func(number: Variant) -> bool: return (number is float or number is int) and is_finite(number))

func load_catalog() -> void:
	items.clear()
	places.clear()
	var parser := JSON.new()
	var file := FileAccess.open(directory.path_join("library.json"), FileAccess.READ)
	if file == null or file.get_length() > 1024 * 1024 or parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary: return
	var saved: Variant = parser.data.get("items")
	if not saved is Dictionary: return
	for id in saved:
		var item: Variant = saved[id]
		# Only names this library could have written, and only files that are still there.
		if not item is Dictionary or not str(id).is_valid_hex_number() or str(item.get("file", "")) != "%s.%s" % [id, str(item.get("file", "")).get_extension()]: continue
		var kind := kind_of(str(item.file))
		if kind.is_empty() or not FileAccess.file_exists(_sources().path_join(str(item.file))): continue
		items[str(id)] = {"title": str(item.get("title", "")).left(160), "name": str(item.get("name", "")).left(255), "file": str(item.file),
			"bytes": int(item.get("bytes", 0)), "added": int(item.get("added", 0)), "kind": kind}
		if (item.get("triangles") is float or item.get("triangles") is int) and is_finite(item.triangles) and item.triangles > 0: items[str(id)]["triangles"] = int(item.triangles)
	var kept: Variant = parser.data.get("places")
	if not kept is Dictionary: return
	for place in kept:
		if not kept[place] is Array or str(place).length() > 96: continue
		var rows: Array = []
		for row in kept[place]:
			if rows.size() < MAX_PLACED and row is Dictionary and items.has(str(row.get("item", ""))) and _numbers(row.get("at"), 8) and float(row.at[7]) > 0.0:
				rows.append({"item": str(row.item), "at": row.at})
		if not rows.is_empty(): places[str(place)] = rows

func save_catalog() -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	var partial := directory.path_join("library.json.partial")
	var file := FileAccess.open(partial, FileAccess.WRITE)
	if file == null: return false
	file.store_string(JSON.stringify({"version": 1, "items": items, "places": places}))
	file.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(partial), ProjectSettings.globalize_path(directory.path_join("library.json"))) == OK

## How many triangles a model turned out to have, learnt the first time it is read: its card says so from then on.
func note_triangles(id: String, triangles: int) -> void:
	if not items.has(id) or triangles <= 0 or int(items[id].get("triangles", 0)) == triangles: return
	items[id]["triangles"] = triangles
	save_catalog()

## Newest first, each with how many of it stand in `place`.
func rows(place: String = "") -> Array:
	var result: Array = []
	for id in items:
		var item: Dictionary = items[id].duplicate()
		item["id"] = id
		item["thumb"] = FileAccess.file_exists(thumbnail_path(id))
		item["placed"] = placed(place).filter(func(row: Dictionary) -> bool: return str(row.item) == id).size()
		result.append(item)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.added) > int(b.added) or (int(a.added) == int(b.added) and str(a.id) > str(b.id)))
	return result

func placed(place: String) -> Array:
	return places.get(place, [])

static func pack(local: Transform3D) -> Array:
	var turn := local.basis.orthonormalized().get_rotation_quaternion()
	return [local.origin.x, local.origin.y, local.origin.z, turn.x, turn.y, turn.z, turn.w, local.basis.get_scale().x]

static func unpack(at: Array) -> Transform3D:
	var turn := Quaternion(at[3], at[4], at[5], at[6])
	if turn.length_squared() < 0.0001: turn = Quaternion.IDENTITY
	return Transform3D(Basis(turn.normalized()).scaled(Vector3.ONE * float(at[7])), Vector3(at[0], at[1], at[2]))

## Replaces what stands in a place: [{item, at}].
func set_placed(place: String, rows: Array) -> bool:
	if place.is_empty(): return false
	var previous: Variant = places.get(place)
	var kept: Array = rows.filter(func(row: Dictionary) -> bool: return items.has(str(row.item))).slice(0, MAX_PLACED)
	if kept.is_empty(): places.erase(place)
	else: places[place] = kept
	if save_catalog(): return true
	if previous == null: places.erase(place)
	else: places[place] = previous
	error = "Could not save decoration"
	return false

## A scene removed from the scene library takes its arrangement with it.
func forget_place(place: String) -> void:
	if places.erase(place): save_catalog()

func progress() -> float:
	if _request > 0 and Methods.supports(platform, "scene_file_import_progress"): return clampf(float(platform.scene_file_import_progress(_request)), -1.0, 1.0)
	return -1.0 if busy else 0.0

## Starts copying one picked file (media-library URI or a local path) into the library.
func add(uri: String, title: String, bytes: int = -1) -> bool:
	if busy: return false
	error = ""
	var kind := kind_of(title)
	for id in items:
		if bytes > 0 and int(items[id].bytes) == bytes and str(items[id].get("name", "")) == title:
			added.emit(id, false)
			return false
	if kind.is_empty(): error = "Unsupported file for decoration"
	elif items.size() >= MAX_ITEMS: error = "My items is full"
	elif bytes > (MAX_MODEL_BYTES if kind == "model" else MAX_IMAGE_BYTES): error = "File is too large to place"
	if not error.is_empty():
		changed.emit()
		return false
	adding = title
	var method := "import_prop_file" if Methods.supports(platform, "import_prop_file") else "import_scene_file" if kind == "model" and Methods.supports(platform, "import_scene_file") else ""
	if not method.is_empty():
		if _connected != platform:
			_connected = platform
			platform.connect("scene_file_imported", _on_imported)
		_request = int(platform.call(method, uri, title))
		if _request > 0:
			busy = true
			changed.emit()
			return true
		error = "Could not copy file"
		changed.emit()
		return false
	var path := uri.trim_prefix("file://")
	if platform != null or not FileAccess.file_exists(path):
		error = "Could not copy file"
		changed.emit()
		return false
	busy = true
	_thread = Thread.new()
	_thread.start(_copy.bind(path))
	changed.emit()
	return true

func cancel() -> void:
	if _request > 0 and Methods.supports(platform, "cancel_scene_file_import"): platform.cancel_scene_file_import(_request)
	if _request > 0:
		_request = 0
		busy = false
		changed.emit()

func _copy(path: String) -> Dictionary:
	var input := FileAccess.open(path, FileAccess.READ)
	if input == null or input.get_length() <= 0 or input.get_length() > MAX_MODEL_BYTES: return {"state": "error", "error": "Could not copy file"}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_sources()))
	var target := _sources().path_join("%d.%s" % [Time.get_ticks_usec(), path.get_extension().to_lower()])
	var output := FileAccess.open(target, FileAccess.WRITE)
	if output == null: return {"state": "error", "error": "Could not copy file"}
	while input.get_position() < input.get_length():
		output.store_buffer(input.get_buffer(mini(1024 * 1024, input.get_length() - input.get_position())))
		if output.get_error() != OK:
			output.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
			return {"state": "error", "error": "Could not copy file"}
	output.close()
	return {"state": "ready", "path": ProjectSettings.globalize_path(target), "bytes": input.get_length()}

func _process(_delta: float) -> void:
	if _thread and not _thread.is_alive():
		var result: Dictionary = _thread.wait_to_finish()
		_thread = null
		_finish(result)

func _on_imported(id: int, payload: String) -> void:
	if id != _request: return
	_request = 0
	var parser := JSON.new()
	_finish(parser.data if parser.parse(payload) == OK and parser.data is Dictionary else {"state": "error"})

func _finish(result: Dictionary) -> void:
	busy = false
	if result.get("state", "") != "ready":
		if not result.get("cancelled", false): error = "Could not copy file"
		changed.emit()
		return
	var saved := str(result.get("path", ""))
	var kind := kind_of(saved)
	var id := Cache.key(saved, "prop-source")
	var landed := ""
	var fresh := false
	if id.is_empty() or kind.is_empty() or int(result.get("bytes", 0)) > (MAX_MODEL_BYTES if kind == "model" else MAX_IMAGE_BYTES):
		DirAccess.remove_absolute(saved)
		error = "File is too large to place" if not id.is_empty() and not kind.is_empty() else "Could not copy file"
	elif items.has(id):
		DirAccess.remove_absolute(saved)
		landed = id
	else:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_sources()))
		var file := "%s.%s" % [id, saved.get_extension().to_lower()]
		var target := ProjectSettings.globalize_path(_sources().path_join(file))
		# The platform leaves its copy in another folder of the same storage: a rename, else a copy.
		if DirAccess.rename_absolute(saved, target) != OK and DirAccess.copy_absolute(saved, target) != OK: error = "Could not copy file"
		if FileAccess.file_exists(saved): DirAccess.remove_absolute(saved)
		if error.is_empty():
			items[id] = {"title": adding.get_basename().left(160), "name": adding.left(255), "file": file, "bytes": int(result.get("bytes", 0)), "added": int(Time.get_unix_time_from_system()), "kind": kind}
			if save_catalog():
				landed = id
				fresh = true
			else:
				DirAccess.remove_absolute(target)
				items.erase(id)
				error = "Could not save decoration"
	changed.emit()
	if not landed.is_empty(): added.emit(landed, fresh)

func rename(id: String, title: String) -> bool:
	var clean := title.strip_edges().replace("\n", " ").replace("\r", " ").left(80)
	if not items.has(id) or clean.is_empty(): return false
	var previous: String = items[id].title
	items[id].title = clean
	if not save_catalog():
		items[id].title = previous
		return false
	changed.emit()
	return true

## Removes things from the library, and with them every copy standing in any place.
func remove(ids: Array, cache_dir: String = "") -> bool:
	for id in ids:
		if not items.has(str(id)): continue
		var path := source_path(str(id))
		if not cache_dir.is_empty():
			for tier in ["prop-low", "prop-high"]: Cache.remove(Cache.key(path, tier), cache_dir)
		DirAccess.remove_absolute(path)
		if FileAccess.file_exists(thumbnail_path(str(id))): DirAccess.remove_absolute(thumbnail_path(str(id)))
		items.erase(str(id))
	for place in places.keys():
		places[place] = (places[place] as Array).filter(func(row: Dictionary) -> bool: return items.has(str(row.item)))
		if (places[place] as Array).is_empty(): places.erase(place)
	var saved := save_catalog()
	if not saved: error = "Could not save decoration"
	changed.emit()
	return saved

func _exit_tree() -> void:
	if _thread: _thread.wait_to_finish()
