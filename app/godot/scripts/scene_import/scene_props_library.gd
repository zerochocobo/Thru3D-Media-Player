extends Node
## The viewer's own things to put in a scene: a private copy of each picked model or picture,
## and where each one stands in every place it was put (an imported scene, a panorama, the
## dark background, passthrough). A placement names its thing; nothing is merged into a file.
signal changed
## A picked file is now here; `fresh` is false when it was here already.
signal added(id: String, fresh: bool)
const Cache := preload("res://scripts/scene_import/scene_import_cache.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const MODELS := ["glb", "fbx"]
const GaussianFile := preload("res://scripts/model_viewer/gaussian_file.gd")
const GAUSSIANS := GaussianFile.EXTENSIONS
const IMAGES := ["jpg", "jpeg", "png", "webp"]
const MAX_ITEMS := 128
const MAX_PLACED := 32
const MAX_MODEL_BYTES := 128 * 1024 * 1024
const MAX_IMAGE_BYTES := 64 * 1024 * 1024
## Models only looked at in the model viewer, not kept in My items: the most there are, and the
## most room they take; past either the one seen longest ago goes.
const MAX_VIEWED := 10
const MAX_VIEWED_BYTES := 1024 * 1024 * 1024
var directory := "user://scene_props"
var platform: Object
var items := {}
# Invalidate the open card list on local edits and temporary room
# overrides. Re-read after an unsuccessful save too, after any rollback.
var card_revision := 0
## place -> [{item, at: [x, y, z, qx, qy, qz, qw, scale]}], in the place's own space.
var places := {}
var busy := false
var error := ""
## A drawing reports its own save failure in the toolbox instead of opening the scene menu.
var drawing_result := false
var adding := ""
## Whether the file being copied in goes into My items (false: the model viewer, recently viewed only).
var _adding_kept := true
var _request := 0
var _connected: Object
var _thread: Thread

static func _extension(title: String, uri: String = "") -> String:
	var extension := title.get_extension().to_lower()
	if extension.is_empty() and not uri.is_empty():
		extension = uri.get_slice("?", 0).get_slice("#", 0).uri_decode().get_extension().to_lower()
	return extension

static func kind_of(title: String, uri: String = "") -> String:
	var extension := _extension(title, uri)
	if extension in GAUSSIANS: return "gaussian"
	return "model" if extension in MODELS else "image" if extension in IMAGES else ""

static func viewable(title: String, uri: String = "") -> bool:
	return kind_of(title, uri) in ["model", "gaussian"]

static func _local_path(uri: String) -> String:
	var path := uri.trim_prefix("file://").uri_decode()
	if OS.get_name() == "Windows" and path.begins_with("/") and path.length() > 2 and path[2] == ":":
		path = path.trim_prefix("/")
	return path

func _sources() -> String:
	return directory.path_join("sources")

## A room's items and layout while the viewer is a guest there (co_watch/scene_room.gd): read like
## the viewer's own, never written to the catalogue.
var visiting: Dictionary = {}
var _own_items: Dictionary = {}
var _own_places: Dictionary = {}

func visit(id: String, item: Dictionary, path: String) -> void:
	card_revision += 1
	if not _own_items.has(id): _own_items[id] = items[id].duplicate(true) if items.has(id) else null
	items[id] = item
	visiting[id] = path

func visit_place(place: String, rows: Array) -> void:
	card_revision += 1
	if not _own_places.has(place): _own_places[place] = places[place].duplicate(true) if places.has(place) else null
	places[place] = rows

## Makes a room's item the viewer's own (the host allowed it).
func keep_visit(id: String) -> bool:
	if not visiting.has(id) or (_own_items.has(id) and _own_items[id] != null): return false
	var item: Dictionary = items[id].duplicate(true)
	item["added"] = int(Time.get_unix_time_from_system())
	item["kept"] = true
	if not _copy_in(str(visiting[id]), _sources().path_join(str(item.file))): return false
	_own_items[id] = item
	return save_catalog()

## The room's layout for a place the viewer has not decorated becomes the viewer's.
func keep_visit_place(place: String) -> bool:
	if not _own_places.has(place) or _own_places[place] != null: return false
	_own_places[place] = places[place].duplicate(true)
	return save_catalog()

static func _copy_in(from: String, to: String) -> bool:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(to.get_base_dir()))
	return FileAccess.file_exists(to) or DirAccess.copy_absolute(from, ProjectSettings.globalize_path(to)) == OK

func end_visit() -> void:
	card_revision += 1
	for id in _own_items:
		if _own_items[id] == null: items.erase(id)
		else: items[id] = _own_items[id]
	for place in _own_places:
		if _own_places[place] == null: places.erase(place)
		else: places[place] = _own_places[place]
	_own_items.clear()
	_own_places.clear()
	visiting.clear()

func _saved(own: Dictionary, current: Dictionary) -> Dictionary:
	if own.is_empty(): return current
	var saved := current.duplicate()
	for key in own:
		if own[key] == null: saved.erase(key)
		else: saved[key] = own[key]
	return saved

func source_path(id: String) -> String:
	if visiting.has(id): return str(visiting[id])
	var item: Dictionary = items.get(id, {})
	return ProjectSettings.globalize_path(_sources().path_join(str(item.get("file", "")))) if not item.is_empty() else ""

func thumbnail_path(id: String) -> String:
	return ProjectSettings.globalize_path(directory.path_join("thumbs").path_join(id + ".jpg"))

static func _numbers(value: Variant, count: int) -> bool:
	return value is Array and value.size() == count and value.all(func(number: Variant) -> bool: return (number is float or number is int) and is_finite(number))

func load_catalog() -> void:
	card_revision += 1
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
			"bytes": int(item.get("bytes", 0)), "added": int(item.get("added", 0)), "kind": kind,
			# Written before the model viewer: everything was in My items, and nothing had been viewed.
			"kept": bool(item.get("kept", true)), "seen": int(item.get("seen", 0))}
		if kind == "model" and item.get("drawing") == true: items[id]["drawing"] = true
		if item.get("up") is Array and item.up.size() == 2 and int(item.up[0]) in [0, 1, 2]: items[str(id)]["up"] = [int(item.up[0]), 1 if float(item.up[1]) >= 0.0 else -1]
		if (item.get("triangles") is float or item.get("triangles") is int) and is_finite(item.triangles) and item.triangles > 0: items[str(id)]["triangles"] = int(item.triangles)
		if kind == "gaussian" and (item.get("splats") is float or item.get("splats") is int) and is_finite(item.splats) and item.splats > 0: items[str(id)]["splats"] = int(item.splats)
		if item.get("poses") is Dictionary:
			var poses := {}
			for key in item.poses:
				if key is String and not key.is_empty() and key.length() <= 80 and _pose_ref(item.poses[key]):
					poses[key] = item.poses[key]
			if not poses.is_empty(): items[str(id)]["poses"] = poses
	var kept: Variant = parser.data.get("places")
	if not kept is Dictionary: return
	for place in kept:
		if not kept[place] is Array or str(place).length() > 96: continue
		var rows: Array = []
		for row in kept[place]:
			if rows.size() < MAX_PLACED and row is Dictionary and items.has(str(row.get("item", ""))) and _numbers(row.get("at"), 8) and float(row.at[7]) > 0.0:
				var placement := {"item": str(row.item), "at": row.at}
				if items[placement.item].kind == "image" and row.has("picture"):
					var picture := Picture.pack(Picture.config(row.picture))
					if not picture.is_empty(): placement["picture"] = picture
				var animation := animation_config(row.get("animation"))
				if _pose_ref(row.get("pose")): placement["pose"] = row.pose
				elif not animation.is_empty(): placement["animation"] = animation
				rows.append(placement)
		if not rows.is_empty(): places[str(place)] = rows

func save_catalog() -> bool:
	card_revision += 1
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(directory))
	var partial := directory.path_join("library.json.partial")
	var file := FileAccess.open(partial, FileAccess.WRITE)
	if file == null: return false
	var bytes := JSON.stringify({"version": 1, "items": _saved(_own_items, items), "places": _saved(_own_places, places)}).to_utf8_buffer()
	if bytes.size() > 1024 * 1024: return false # Keep every successfully written catalogue readable.
	file.store_buffer(bytes)
	file.flush()
	if file.get_error() != OK: return false
	file.close()
	return DirAccess.rename_absolute(ProjectSettings.globalize_path(partial), ProjectSettings.globalize_path(directory.path_join("library.json"))) == OK

## How many triangles a model turned out to have, learnt the first time it is read: its card says so from then on.
func note_triangles(id: String, triangles: int) -> void:
	if not items.has(id) or triangles <= 0 or int(items[id].get("triangles", 0)) == triangles: return
	items[id]["triangles"] = triangles
	save_catalog()

func note_splats(id: String, splats: int) -> void:
	if not items.has(id) or splats <= 0 or int(items[id].get("splats", 0)) == splats: return
	items[id]["splats"] = splats
	save_catalog()

## My items, newest first, each with how many of it stand in `place`. Models only viewed are not among them.
func rows(place: String = "") -> Array:
	var counts := {}
	for row in placed(place):
		var id := str(row.item)
		counts[id] = int(counts.get(id, 0)) + 1
	var result: Array = []
	for id in items:
		if not items[id].get("kept", true): continue
		var item: Dictionary = items[id].duplicate()
		item["id"] = id
		item["thumb"] = FileAccess.file_exists(thumbnail_path(id))
		item["placed"] = int(counts.get(id, 0))
		result.append(item)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.added) > int(b.added) or (int(a.added) == int(b.added) and str(a.id) > str(b.id)))
	return result

## Models opened in the model viewer, the one seen last first, kept or not.
func recent() -> Array:
	var result: Array = []
	for id in items:
		if int(items[id].get("seen", 0)) <= 0: continue
		var item: Dictionary = items[id].duplicate()
		item["id"] = id
		item["thumb"] = FileAccess.file_exists(thumbnail_path(id))
		result.append(item)
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.seen) > int(b.seen) or (int(a.seen) == int(b.seen) and str(a.id) > str(b.id)))
	return result

## The copy already made of a picked file (same name, same size); empty when there is none.
func find(title: String, bytes: int) -> String:
	if bytes <= 0: return ""
	# Different scans can have the same export name and point count (and thus
	# the same file size). Resolve Gaussian files by content after the copy.
	if kind_of(title) == "gaussian": return ""
	for id in items:
		if items[id].get("drawing", false): continue
		if int(items[id].bytes) == bytes and str(items[id].get("name", "")) == title: return id
	return ""

## The model viewer opened this one now: it leads recently viewed, and the oldest of those only
## viewed go past the limits.
func seen(id: String) -> void:
	if not items.has(id): return
	# Later than any before it, even within the same second.
	var latest := 0
	for other in items: latest = maxi(latest, int(items[other].get("seen", 0)))
	items[id]["seen"] = maxi(int(Time.get_unix_time_from_system()), latest + 1)
	trim(id)
	save_catalog()
	changed.emit()

## Removes the models only viewed (not kept) past MAX_VIEWED or MAX_VIEWED_BYTES, oldest first; never `keep`.
func trim(keep: String = "", cache_dir: String = "") -> Array:
	var viewed: Array = items.keys().filter(func(id: String) -> bool: return not items[id].get("kept", true) and id != keep)
	viewed.sort_custom(func(a: String, b: String) -> bool: return int(items[a].get("seen", 0)) < int(items[b].get("seen", 0)))
	var total := 0
	for id in items:
		if not items[id].get("kept", true): total += int(items[id].bytes)
	var count := viewed.size() + (1 if items.has(keep) and not items[keep].get("kept", true) else 0)
	var gone: Array = []
	for id in viewed:
		if count <= MAX_VIEWED and total <= MAX_VIEWED_BYTES: break
		gone.append(id)
		count -= 1
		total -= int(items[id].bytes)
	if not gone.is_empty(): remove(gone, cache_dir)
	return gone

## "Add to My items" in the model viewer: the copy already here is kept, nothing is copied again.
func keep(id: String) -> bool:
	if not items.has(id) or items[id].get("kept", true): return false
	var previous := int(items[id].get("added", 0))
	items[id]["kept"] = true
	items[id]["added"] = int(Time.get_unix_time_from_system())
	if not save_catalog():
		items[id]["kept"] = false
		items[id]["added"] = previous
		error = "Could not save decoration"
		return false
	changed.emit()
	return true

## The face the viewer last stood a model on: its own axis (0-2) and which way along it is up.
func remember_up(id: String, up: Array) -> void:
	if not items.has(id) or up.size() != 2: return
	var value := [clampi(int(up[0]), 0, 2), 1 if float(up[1]) >= 0.0 else -1]
	if items[id].get("up", [1, 1]) == value: return
	if value == [1, 1]: items[id].erase("up")
	else: items[id]["up"] = value
	save_catalog()

func placed(place: String) -> Array:
	return places.get(place, [])

static func _pose_ref(value: Variant) -> bool:
	return value is String and value.length() == 64 and value.is_valid_hex_number()

func _pose_dir(id: String) -> String:
	return directory.path_join("poses").path_join(id)

func read_pose(id: String, ref: String) -> Dictionary:
	if not items.has(id) or not _pose_ref(ref): return {}
	var path := _pose_dir(id).path_join(ref)
	if not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != ref: return {}
	var value: Variant = bytes_to_var(FileAccess.get_file_as_bytes(path))
	return value if value is Dictionary else {}

## Immutable revisions let old placements keep their pose when a name is reused.
func save_pose(id: String, title: String, pose: Dictionary) -> bool:
	if not items.has(id) or pose.is_empty(): return false
	title = title.strip_escapes().strip_edges().left(80)
	if title.is_empty(): return false
	var dir := _pose_dir(id)
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir)) != OK: return false
	var bytes := var_to_bytes(pose)
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(bytes)
	var ref := digest.finish().hex_encode()
	var path := dir.path_join(ref)
	if not FileAccess.file_exists(path) or FileAccess.get_sha256(path) != ref:
		var partial := path + ".partial"
		var file := FileAccess.open(partial, FileAccess.WRITE)
		if file == null: return false
		file.store_buffer(bytes)
		file.close()
		if FileAccess.get_sha256(partial) != ref or DirAccess.rename_absolute(partial, path) != OK: return false
	var old: Dictionary = items[id]
	var updated := old.duplicate(true)
	var poses: Dictionary = updated.get("poses", {})
	poses[title] = ref
	updated["poses"] = poses
	updated["kept"] = true
	if not old.get("kept", true): updated["added"] = int(Time.get_unix_time_from_system())
	items[id] = updated
	if not save_catalog():
		items[id] = old
		return false
	changed.emit()
	return true

static func animation_config(value: Variant) -> Dictionary:
	if not value is Dictionary: return {}
	var random: Variant = value.get("random", false)
	if random is bool and random: return {"random": true}
	var clip: Variant = value.get("clip")
	return {"clip": str(clip)} if (clip is String or clip is StringName) and not str(clip).is_empty() else {}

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

## The space of a place has other numbers than when its things were put down (see the scene library's take_unit).
func rescale_place(place: String, ratio: float) -> void:
	if not places.has(place): return
	for row in places[place]:
		for index in [0, 1, 2, 7]: row.at[index] = float(row.at[index]) * ratio
	save_catalog()

## A scene removed from the scene library takes its arrangement with it.
func forget_place(place: String) -> void:
	if places.erase(place): save_catalog()

func progress() -> float:
	if _request > 0 and Methods.supports(platform, "scene_file_import_progress"): return clampf(float(platform.scene_file_import_progress(_request)), -1.0, 1.0)
	return -1.0 if busy else 0.0

## Starts copying one picked file (media-library URI or a local path) into the library. `kept`:
## it goes into My items; false for one the model viewer opens, which stays among recently viewed.
func add(uri: String, title: String, bytes: int = -1, kept: bool = true) -> bool:
	if busy: return false
	drawing_result = false
	error = ""
	var kind := kind_of(title, uri)
	var known := find(title, bytes)
	if not known.is_empty():
		# Picked for My items after it was only viewed: it is kept now.
		if kept: keep(known)
		added.emit(known, false)
		return false
	if kind.is_empty(): error = "Unsupported file for decoration"
	# Gaussian copies are identified by content, so check capacity after deduplication.
	elif items.size() >= MAX_ITEMS and kind != "gaussian": error = "My items is full"
	elif bytes > (MAX_IMAGE_BYTES if kind == "image" else MAX_MODEL_BYTES): error = "File is too large to place"
	if not error.is_empty():
		changed.emit()
		return false
	adding = title
	_adding_kept = kept
	var method := "import_prop_file" if Methods.supports(platform, "import_prop_file") else "import_scene_file" if kind == "model" and Methods.supports(platform, "import_scene_file") else ""
	if not method.is_empty():
		if _connected != platform:
			_connected = platform
			platform.connect("scene_file_imported", _on_imported)
		var ext := _extension(title, uri)
		var transfer := title if not title.get_extension().is_empty() or ext.is_empty() else "%s.%s" % [title, ext]
		_request = int(platform.call(method, uri, transfer))
		if _request > 0:
			busy = true
			changed.emit()
			return true
		error = "Could not copy file"
		changed.emit()
		return false
	var path := _local_path(uri)
	if platform != null or not FileAccess.file_exists(path):
		error = "Could not copy file"
		changed.emit()
		return false
	busy = true
	_thread = Thread.new()
	if _thread.start(_copy.bind(path)) != OK:
		_thread = null
		busy = false
		error = "Could not copy file"
	changed.emit()
	return busy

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
		var amount := mini(1024 * 1024, input.get_length() - input.get_position())
		var chunk := input.get_buffer(amount)
		if chunk.size() != amount or not output.store_buffer(chunk):
			output.close()
			DirAccess.remove_absolute(ProjectSettings.globalize_path(target))
			return {"state": "error", "error": "Could not copy file"}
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
	if result.get("state") == "ready" and kind_of(str(result.get("path", ""))) == "gaussian":
		_thread = Thread.new()
		if _thread.start(GaussianFile.identify.bind(result)) == OK: return
		_thread = null
	_finish(result)

## The viewer encoded a generated model in our private sources directory. Return its
## id directly: the caller decides whether to place it or enter it after leaving the viewer.
func adopt_gaussian(path: String, title: String, kept: bool = true, sha256: String = "") -> String:
	if busy: return ""
	drawing_result = false
	error = ""
	var saved := ProjectSettings.globalize_path(path).simplify_path()
	var folder := ProjectSettings.globalize_path(_sources()).simplify_path()
	if saved.get_base_dir() != folder or saved.get_extension().to_lower() != "splat" or not FileAccess.file_exists(saved):
		error = "Could not copy file"
		return ""
	# Reusing a registered path must never remove the source as a duplicate temporary file.
	for id in items:
		if str(items[id].file).nocasecmp_to(saved.get_file()) != 0: continue
		if kept and not items[id].get("kept", true) and not keep(id): return ""
		return str(id)
	var size := FileAccess.get_size(saved)
	if size <= 0 or size % 32 != 0 or size > MAX_MODEL_BYTES:
		error = "File is too large to place" if size > MAX_MODEL_BYTES else "Could not read Gaussian splats"
		DirAccess.remove_absolute(saved)
		return ""
	adding = title.strip_edges()
	if adding.get_extension().to_lower() != "splat": adding += ".splat"
	_adding_kept = kept
	return _finish({"state": "ready", "path": saved, "bytes": size, "sha256": sha256}, false)

## The drawing exporter has already read this standalone GLB back. Consume only a
## private staging file, never a public export or another item's registered file.
func adopt_generated_glb(path: String, title: String) -> String:
	if busy: return ""
	drawing_result = true
	error = ""
	var saved := ProjectSettings.globalize_path(path).simplify_path()
	var folder := ProjectSettings.globalize_path(_sources()).simplify_path()
	if saved.get_base_dir() != folder or saved.get_extension().to_lower() != "glb" or not FileAccess.file_exists(saved):
		error = "Could not save decoration"
		return ""
	for id in items:
		if str(items[id].file).nocasecmp_to(saved.get_file()) == 0:
			if items[id].get("drawing", false) and not visiting.has(id): return str(id)
			error = "Could not save decoration"
			return ""
	var file := FileAccess.open(saved, FileAccess.READ)
	var size := file.get_length() if file else 0
	var header := file.get_buffer(20) if size >= 20 else PackedByteArray()
	if file: file.close()
	if size > MAX_MODEL_BYTES or header.size() != 20 or header.decode_u32(0) != 0x46546c67 \
			or header.decode_u32(4) != 2 or header.decode_u32(8) != size or header.decode_u32(16) != 0x4e4f534a \
			or header.decode_u32(12) <= 0 or header.decode_u32(12) > size - 20:
		error = "File is too large to place" if size > MAX_MODEL_BYTES else "Could not save decoration"
		DirAccess.remove_absolute(saved)
		return ""
	adding = title.strip_edges()
	if adding.get_extension().to_lower() != "glb": adding += ".glb"
	_adding_kept = true
	return _finish({"state": "ready", "path": saved, "bytes": size, "drawing": true}, false)

func _finish(result: Dictionary, announce: bool = true) -> String:
	busy = false
	if result.get("state", "") != "ready":
		if not result.get("cancelled", false): error = "Could not copy file"
		changed.emit()
		return ""
	var saved := str(result.get("path", ""))
	var kind := kind_of(saved)
	var id := GaussianFile.source_id(saved, str(result.get("sha256", ""))) if kind == "gaussian" else Cache.key(saved, "prop-source")
	var drawing: bool = result.get("drawing", false)
	var landed := ""
	var fresh := false
	if id.is_empty() or kind.is_empty() or int(result.get("bytes", 0)) > (MAX_IMAGE_BYTES if kind == "image" else MAX_MODEL_BYTES):
		DirAccess.remove_absolute(saved)
		error = "File is too large to place" if not id.is_empty() and not kind.is_empty() else "Could not copy file"
	elif items.has(id):
		if saved != source_path(id): DirAccess.remove_absolute(saved)
		if drawing and visiting.has(id):
			error = "Scene locked while in a room"
		elif drawing and not items[id].get("drawing", false):
			var previous: Dictionary = items[id].duplicate()
			items[id]["drawing"] = true
			items[id]["kept"] = true
			if save_catalog(): landed = id
			else:
				items[id] = previous
				error = "Could not save decoration"
		elif not _adding_kept or items[id].get("kept", true) or keep(id): landed = id
	elif items.size() >= MAX_ITEMS:
		DirAccess.remove_absolute(saved)
		error = "My items is full"
	else:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(_sources()))
		var file := "%s.%s" % [id, saved.get_extension().to_lower()]
		var target := ProjectSettings.globalize_path(_sources().path_join(file))
		# The platform leaves its copy in another folder of the same storage: a rename, else a copy.
		var existing := FileAccess.file_exists(target)
		if existing:
			var existing_id := GaussianFile.source_id(target) if kind == "gaussian" else Cache.key(target, "prop-source")
			if existing_id != id: error = "Could not copy file"
		elif DirAccess.rename_absolute(saved, target) != OK and DirAccess.copy_absolute(saved, target) != OK:
			error = "Could not copy file"
		if saved != target and FileAccess.file_exists(saved): DirAccess.remove_absolute(saved)
		if error.is_empty():
			items[id] = {"title": adding.get_basename().left(160), "name": adding.left(255), "file": file, "bytes": int(result.get("bytes", 0)), "added": int(Time.get_unix_time_from_system()), "kind": kind,
				"kept": _adding_kept, "seen": 0}
			if drawing: items[id]["drawing"] = true
			if save_catalog():
				landed = id
				fresh = true
			else:
				if not existing: DirAccess.remove_absolute(target)
				items.erase(id)
				error = "Could not save decoration"
	changed.emit()
	if announce and not landed.is_empty(): added.emit(landed, fresh)
	return landed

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
			for tier in ["prop-low", "prop-high"]:
				Cache.remove(Cache.key(path, tier), cache_dir)
				if path.get_extension().to_lower() == "glb": Cache.remove(Cache.key(path, Cache.viewer_tier(tier)), cache_dir)
		DirAccess.remove_absolute(path)
		var pose_dir := _pose_dir(str(id))
		if DirAccess.dir_exists_absolute(pose_dir):
			for revision in DirAccess.get_files_at(pose_dir):
				DirAccess.remove_absolute(pose_dir.path_join(revision))
			DirAccess.remove_absolute(pose_dir)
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
