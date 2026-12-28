extends Node
## The scene of a co-watch room. The host writes down what it shows (gather, then describe off the
## main thread); a guest checks the list it received (read), finds which files it already has
## (plan), and shows the host's scene for the visit only (visit, leave). Nothing of the visit goes
## into the guest's own libraries; the settings it changes are written to a journal first, so a
## crash during a visit is undone at the next start (recover).

const Files := preload("res://scripts/co_watch/scene_files.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const VERSION := 1
const JOURNAL := "user://co_watch/visit.json"
const BUILTIN: Array[String] = ["cinema", "private_beach", "magic_cottage", "christmas_cabin", "belfast", "morning", "night", "dark", "passthrough"]
## Settings that belong to the scene. Seats, viewing positions, brightness, the wand and the
## weather stay each viewer's own.
const SETTINGS := {
	"magic_cottage": ["style", "seat_lift", "pose", "scale", "rotation", "at_arch_depth"],
	"appearance": ["cinema_curve_degrees", "cinema_lights"],
	"private_beach": ["time_mode", "hours", "night_hours", "screen"],
}
## What showing a scene writes besides SETTINGS: put back after the visit. Being seated in the
## host's cinema or set down on the host's beach saves the guest's seat and viewing place too.
const SHOWN := {
	"appearance": ["background", "background_yaw", "custom_path", "custom_title", "custom_orientation", "background_asset_id", "cinema_seat"],
	"private_beach": ["view"],
	"scene_import": ["active"],
}
const SCENE_KEYS: Array[String] = ["title", "name", "size", "size_stop", "unit", "entry", "backdrop", "screen", "screen_pinned"]
const ITEM_KEYS: Array[String] = ["title", "name", "kind", "up"]
const PANORAMA_KEYS: Array[String] = ["title", "sha256", "recipe", "orientation", "geometry"]
const SCENE_TYPES: Array[String] = ["glb", "fbx", "unity3d", "assetbundle", "bundle", "ab", "vrcw", "omission"]
const ITEM_TYPES: Array[String] = ["glb", "fbx", "jpg", "jpeg", "png", "webp"]
const MAX_FILES := 80
const MAX_ROWS := 32
const MAX_BYTES := 8 * 1024 * 1024 * 1024

var app: Node
var visiting := false
## Why the last visit could not show the host's scene, if it could not.
var failed := ""
var manifest: Dictionary = {}
## Where showing the host's scene has got to: "prepare" (copying it into place), "load", or "".
var stage := ""
var stage_fraction := -1.0


# Host

## What the host shows now, with the files still named by path: {manifest, paths}. Main thread.
## Rooms open only where people can walk about: the cinema, the beach and the viewer's own 3D
## scenes they can move in. The attic seats everyone; panoramas, dark and passthrough have nowhere
## to go (user's rule, 2026-12-10).
static func room_allowed(app: Node) -> bool:
	# A pending selection still shows the old scene. Do not lock and advertise it
	# while the replacement can still commit. Guests use the room's own scene path.
	var scenery: Node = app.get("scenery")
	if scenery and scenery.global_background_pending(): return false
	var scenes: Node = app.get("scene_import")
	if scenes and not str(scenes.active_id).is_empty():
		# Protocol v1 cannot describe splats. Keep local captures out of room transfers.
		return scenes.movable() and not scenes.is_gaussian()
	var choice := str(app.background.choice) if app.get("background") else ""
	if choice == "cinema":
		# Protocol v1 has a single seat coordinate system, the original auditorium.
		if app.has_method("_current_hall") and app._current_hall() != "grand_cinema": return false
		return app.has_method("_cinema_scene_active") and app._cinema_scene_active()
	if choice == "private_beach":
		return app.has_method("_beach_active") and app._beach_active()
	return false


static func gather(app: Node, allow_saving := false) -> Dictionary:
	var paths: Array[String] = []
	var add_path := func(path: String) -> int:
		if not paths.has(path):
			paths.append(path)
		return paths.find(path)
	var result := {"v": VERSION, "background": str(app.background.choice), "yaw": float(app.background.yaw), "settings": {}, "items": {}, "panoramas": {}, "save": allow_saving}
	for section in SETTINGS:
		for key in SETTINGS[section]:
			if app.settings.has_section_key(section, key):
				var value: Variant = encode(app.settings.get_value(section, key))
				if value != null:
					result.settings["%s/%s" % [section, key]] = value
	var scenery: Node = app.get("scenery")
	var panoramas: Object = scenery.library if scenery else null
	var add_panorama := func(id: String) -> void:
		if panoramas == null or not panoramas.assets.has(id) or not FileAccess.file_exists(panoramas.image_path(id)):
			return
		var asset: Dictionary = {}
		for key in PANORAMA_KEYS:
			if panoramas.assets[id].has(key):
				asset[key] = panoramas.assets[id][key]
		asset["file"] = add_path.call(panoramas.image_path(id))
		result.panoramas[id] = asset
	if result.background == "custom":
		var id := str(panoramas.bindings.get("global", {}).get("id", "")) if panoramas else ""
		add_panorama.call(id)
		result.background = id if result.panoramas.has(id) else "dark"
	var scenes: Node = app.get("scene_import")
	if scenes and not str(scenes.active_id).is_empty() and scenes.library.entries.has(scenes.active_id) and not scenes.is_gaussian():
		var id := str(scenes.active_id)
		var entry: Dictionary = scenes.library.entries[id]
		var scene := {"id": id, "ext": scenes.library.source_path(id).get_extension().to_lower(), "file": add_path.call(scenes.library.source_path(id))}
		for key in SCENE_KEYS:
			if entry.has(key):
				scene[key] = entry[key]
		add_panorama.call(str(entry.get("backdrop", "")))
		result["scene"] = scene
		result.background = "dark"
	var decor: Node = app.get("scene_decor")
	var place := str(decor.place) if decor else ""
	if not place.is_empty():
		var rows: Array = []
		var placed: Array = decor.library.placed(place)
		# Room transfers send entire files. A reversible crop must not reveal
		# excluded pixels, even through an earlier copy of the same original.
		var cropped := {}
		for row in placed:
			if row.has("picture") and Picture.config(row.picture).crop != Picture.FULL:
				cropped[str(row.item)] = true
		for row in placed:
			var id := str(row.get("item", ""))
			if cropped.has(id): continue
			var item: Dictionary = decor.library.items.get(id, {})
			var path: String = decor.library.source_path(id)
			if item.is_empty() or path.get_extension().to_lower() not in ITEM_TYPES or not FileAccess.file_exists(path):
				continue
			if not result.items.has(id):
				var record := {"ext": path.get_extension().to_lower(), "file": add_path.call(path)}
				for key in ITEM_KEYS:
					if item.has(key):
						record[key] = item[key]
				result.items[id] = record
			var kept := {"item": id, "at": row.at}
			# A guest cannot run private-library inference on a temporary room file.
			if row.has("picture"):
				var effects := Picture.config(row.picture)
				if effects.feather > 0.0: kept["picture"] = {"feather": effects.feather}
			if row.has("animation"):
				kept["animation"] = row.animation
			var pose := str(row.get("pose", ""))
			var pose_path: String = decor.library._pose_dir(id).path_join(pose)
			if Files.valid_sha(pose) and FileAccess.file_exists(pose_path):
				kept["pose"] = add_path.call(pose_path)
			rows.append(kept)
		result["decor"] = {"place": place, "rows": rows}
	return {"manifest": result, "paths": paths}


## Replaces file paths with their hashes and lists the files: run off the main thread.
static func describe(gathered: Dictionary, files: Files) -> Dictionary:
	var described: Array = []
	for path in gathered.paths:
		var info := files.describe(path)
		if info.is_empty():
			return {}
		info["ext"] = path.get_extension().to_lower()
		described.append(info)
	var result: Dictionary = gathered.manifest.duplicate(true)
	var sha_of := func(index: Variant) -> String: return str(described[int(index)].sha)
	for id in result.panoramas:
		result.panoramas[id].file = sha_of.call(result.panoramas[id].file)
	if result.has("scene"):
		result.scene.file = sha_of.call(result.scene.file)
	for id in result.items:
		result.items[id].file = sha_of.call(result.items[id].file)
	if result.has("decor"):
		for row in result.decor.rows:
			if row.has("pose"):
				row.pose = sha_of.call(row.pose)
	result["files"] = described
	result["id"] = JSON.stringify(result, "", true).sha256_text()
	return result


## Settings values as JSON: transforms as 12 numbers, everything else plain.
static func encode(value: Variant) -> Variant:
	if value is Transform3D:
		var t: Transform3D = value
		return {"t3": [t.basis.x.x, t.basis.x.y, t.basis.x.z, t.basis.y.x, t.basis.y.y, t.basis.y.z, t.basis.z.x, t.basis.z.y, t.basis.z.z, t.origin.x, t.origin.y, t.origin.z]}
	if value is bool or value is int or value is float or value is String:
		return value
	if value is Dictionary:
		for key in value:
			if not (value[key] is int or value[key] is float or value[key] is bool or value[key] is String):
				return null
		return value
	return null


static func decode(value: Variant) -> Variant:
	if value is Dictionary and value.has("t3"):
		var n: Variant = value.t3
		if not n is Array or n.size() != 12 or not n.all(func(x: Variant) -> bool: return (x is float or x is int) and is_finite(float(x))):
			return null
		var t := Transform3D(Vector3(n[0], n[1], n[2]), Vector3(n[3], n[4], n[5]), Vector3(n[6], n[7], n[8]), Vector3(n[9], n[10], n[11]))
		return t if absf(t.basis.determinant()) > 0.001 else null
	return encode(value)


# Guest

static func _hex(value: Variant, length: int) -> bool:
	return value is String and (value.length() == length or length == 0) and not value.is_empty() and value.length() <= 64 and value.is_valid_hex_number()


static func _numbers(value: Variant, count: int) -> bool:
	return value is Array and value.size() == count and value.all(func(x: Variant) -> bool: return (x is float or x is int) and is_finite(float(x)))


## The host's list checked field by field; {} when anything in it is not what a host writes.
static func read(text: String) -> Dictionary:
	if text.length() > 1024 * 1024:
		return {}
	var value: Variant = JSON.parse_string(text)
	if not value is Dictionary or int(value.get("v", 0)) != VERSION or not value.get("files") is Array:
		return {}
	var list: Array = value.files
	if list.size() > MAX_FILES:
		return {}
	var shas: Array[String] = []
	var total := 0
	for info in list:
		if not info is Dictionary or not Files.valid_sha(info.get("sha")) or not (info.get("bytes") is float or info.get("bytes") is int) or not info.get("pieces") is Array:
			return {}
		var bytes := int(info.bytes)
		total += bytes
		if bytes < 0 or info.pieces.size() != Files.piece_count(bytes) or not info.pieces.all(func(p: Variant) -> bool: return Files.valid_sha(p)):
			return {}
		shas.append(str(info.sha))
	if total > MAX_BYTES:
		return {}
	var background := str(value.get("background", ""))
	if not (background in BUILTIN or (_hex(background, 64) and value.get("panoramas", {}).has(background))):
		return {}
	if value.has("save") and not value.save is bool:
		return {}
	if not (value.get("yaw") is float or value.get("yaw") is int) or not value.get("settings") is Dictionary or not value.get("items") is Dictionary or not value.get("panoramas") is Dictionary:
		return {}
	for key in value.settings:
		var parts := str(key).split("/")
		if parts.size() != 2 or not SETTINGS.has(parts[0]) or not SETTINGS[parts[0]].has(parts[1]) or decode(value.settings[key]) == null:
			return {}
	for id in value.panoramas:
		var asset: Variant = value.panoramas[id]
		if not _hex(id, 64) or not asset is Dictionary or not shas.has(str(asset.get("file"))):
			return {}
	if value.has("scene"):
		var scene: Variant = value.scene
		if not scene is Dictionary or not _hex(scene.get("id"), 0) or not shas.has(str(scene.get("file"))) or not str(scene.get("ext")) in SCENE_TYPES:
			return {}
		if scene.has("unit") and not (_numbers([scene.unit], 1) and float(scene.unit) > 0.0):
			return {}
		if scene.has("entry") and not _numbers(scene.entry, 5):
			return {}
		if scene.has("screen") and not _numbers(scene.screen, 7):
			return {}
		if scene.has("backdrop") and not (str(scene.backdrop) in BUILTIN or value.panoramas.has(str(scene.backdrop))):
			return {}
	for id in value.items:
		var item: Variant = value.items[id]
		if not _hex(id, 0) or not item is Dictionary or not shas.has(str(item.get("file"))) or not str(item.get("ext")) in ITEM_TYPES:
			return {}
	if value.has("decor"):
		var decor: Variant = value.decor
		if not decor is Dictionary or not decor.get("rows") is Array or decor.rows.size() > MAX_ROWS:
			return {}
		var place := str(decor.get("place", ""))
		var allowed: bool = place in ["dark", "passthrough"] or place.trim_prefix("panorama:") in BUILTIN or value.panoramas.has(place.trim_prefix("panorama:")) \
			or (value.has("scene") and place == "scene:" + str(value.scene.id))
		if not allowed:
			return {}
		for row in decor.rows:
			if not row is Dictionary or not value.items.has(str(row.get("item"))) or not _numbers(row.get("at"), 8):
				return {}
			if row.has("pose") and not shas.has(str(row.pose)):
				return {}
	return value


## Which files are here already: {local: {sha: path}, wanted: [descriptions], bytes}. Looks in the
## room cache and in the guest's own libraries (same size, then same hash). Reads whole files the
## first time, so call it off the main thread.
static func plan(list: Dictionary, files: Files, own_paths: Array[String]) -> Dictionary:
	var local := {}
	var wanted: Array = []
	var by_size := {}
	for path in own_paths:
		var file := FileAccess.open(path, FileAccess.READ)
		if file:
			var size := file.get_length()
			if not by_size.has(size):
				by_size[size] = []
			by_size[size].append(path)
	var bytes := 0
	for info in list.files:
		var sha := str(info.sha)
		if local.has(sha):
			continue
		if files.has(sha):
			local[sha] = files.path_of(sha)
			continue
		for path in by_size.get(int(info.bytes), []):
			if str(files.describe(path).get("sha", "")) == sha:
				local[sha] = path
				break
		if not local.has(sha):
			wanted.append(info)
			bytes += files.missing_bytes(sha, int(info.bytes))
	return {"local": local, "wanted": wanted, "bytes": bytes}


## The list cut down to the files the guest has, for when there is no direct connection to fetch
## the rest: scene files never go through the relay. A panorama or imported scene that is missing
## leaves the dark background; decoration whose file is missing is left out.
static func limited(list: Dictionary, local: Dictionary) -> Dictionary:
	var result := list.duplicate(true)
	var here := func(sha: Variant) -> bool: return local.has(str(sha))
	for id in list.panoramas:
		if not here.call(list.panoramas[id].file):
			result.panoramas.erase(id)
	if not result.panoramas.has(str(result.background)) and not str(result.background) in BUILTIN:
		result.background = "dark"
	if result.has("scene") and not here.call(result.scene.file):
		result.erase("scene")
		result.background = "dark"
	if result.has("scene") and result.scene.has("backdrop") and not (str(result.scene.backdrop) in BUILTIN or result.panoramas.has(str(result.scene.backdrop))):
		result.scene.erase("backdrop")
	for id in list.items:
		if not here.call(list.items[id].file):
			result.items.erase(id)
	if result.has("decor"):
		var place := str(result.decor.place)
		var kept: bool = place in ["dark", "passthrough"] or place.trim_prefix("panorama:") in BUILTIN or result.panoramas.has(place.trim_prefix("panorama:")) 			or (result.has("scene") and place == "scene:" + str(result.scene.id))
		result.decor.rows = result.decor.rows.filter(func(row: Dictionary) -> bool: return result.items.has(str(row.item)) and (not row.has("pose") or here.call(row.pose)))
		if not kept or result.decor.rows.is_empty():
			result.erase("decor")
	result.files = list.files.filter(func(info: Dictionary) -> bool: return here.call(info.sha))
	result["limited"] = result.files.size() < list.files.size()
	return result


## The guest's own files a room might share, for plan(). Main thread.
static func own_paths(app: Node) -> Array[String]:
	var paths: Array[String] = []
	var scenes: Node = app.get("scene_import")
	if scenes:
		for id in scenes.library.entries:
			paths.append(scenes.library.source_path(id))
	var decor: Node = app.get("scene_decor")
	if decor:
		for id in decor.library.items:
			paths.append(decor.library.source_path(id))
	var scenery: Node = app.get("scenery")
	if scenery:
		for id in scenery.library.assets:
			paths.append(scenery.library.image_path(id))
	return paths


## Shows the host's scene; `local` names every file of the list by path. Waits for the background.
func visit(list: Dictionary, local: Dictionary) -> bool:
	if visiting or app == null:
		return false
	failed = ""
	for info in list.files:
		if not local.has(str(info.sha)):
			return false
	await _copy_ahead(list, local)
	stage = "load"
	stage_fraction = -1.0
	app.room_scene_changing = true
	if app._cottage_screen.attached:
		app._cottage_screen.detach(app.settings, app.settings_path)
	var decor: Node = app.get("scene_decor")
	if decor:
		decor.reload()
	_write_journal()
	visiting = true
	manifest = list
	var scenery: Node = app.scenery
	for id in list.panoramas:
		var asset: Dictionary = list.panoramas[id].duplicate()
		asset.erase("file")
		asset["bytes"] = int(_info(list, list.panoramas[id].file).bytes)
		scenery.library.visit(id, asset, _viewable(id + ".image", str(local[list.panoramas[id].file])))
	scenery.library.hold_bindings()
	if decor:
		for id in list.items:
			var item: Dictionary = list.items[id]
			var record := {"title": str(item.get("title", "")).left(160), "name": str(item.get("name", "")).left(255), "file": "%s.%s" % [id, item.ext],
				"bytes": int(_info(list, item.file).bytes), "added": 0, "kind": str(item.get("kind", "model")), "kept": false}
			if item.has("up"):
				record["up"] = item.up
			decor.library.visit(id, record, _viewable(str(record.file), str(local[item.file])))
		if list.has("decor"):
			var rows: Array = []
			for row in list.decor.rows:
				var kept := {"item": str(row.item), "at": row.at}
				if row.has("picture"):
					kept["picture"] = {"feather": Picture.config(row.picture).feather}
				if row.has("animation"):
					kept["animation"] = row.animation
				if row.has("pose"):
					_copy_pose(decor.library, str(row.item), str(row.pose), str(local[row.pose]))
					kept["pose"] = str(row.pose)
				rows.append(kept)
			decor.library.visit_place(str(list.decor.place), rows)
	for key in list.settings:
		app.settings.set_value(key.get_slice("/", 0), key.get_slice("/", 1), decode(list.settings[key]))
	app.settings.set_value("appearance", "background_yaw", float(list.yaw))
	app.settings.save(app.settings_path)
	if app.cottage:
		app.cottage.choose_style(str(app.settings.get_value("magic_cottage", "style", "")))
		app.cottage.set_seat_lift(app._attic_lift())
	if decor:
		decor.reload()
	var scenes: Node = app.get("scene_import")
	if list.has("scene") and scenes:
		var scene: Dictionary = list.scene
		var entry := {"title": str(scene.get("title", "")).left(160), "name": str(scene.get("name", "")).left(255), "file": "%s.%s" % [scene.id, scene.ext],
			"bytes": int(_info(list, scene.file).bytes), "added": 0, "summary": {}}
		for key in SCENE_KEYS:
			if scene.has(key) and not entry.has(key):
				entry[key] = scene[key]
		scenes.library.visit(str(scene.id), entry, _viewable(str(entry.file), str(local[scene.file])))
		scenes.deactivate()
		scenes.activate(str(scene.id))
		await _settled(func() -> bool: return str(scenes.pending_id).is_empty())
		if str(scenes.active_id) != str(scene.id):
			# The scene did not load here: back to the guest's own, rather than a dark room.
			failed = str(scenes.error) if not str(scenes.error).is_empty() else "Scene could not be read"
			stage = ""
			app.room_scene_changing = false
			await leave()
			return false
	else:
		if scenes:
			scenes.deactivate()
		await _show(str(list.background))
	app.room_scene_changing = false
	app.set_room_scene_locked(true)
	stage = ""
	return true


## Back to the guest's own scene and settings.
func leave() -> void:
	if not visiting:
		return
	app.room_scene_changing = true
	if app._cottage_screen.attached:
		app._cottage_screen.detach(app.settings, app.settings_path)
	var journal := Files._read_json(JOURNAL)
	var scenes: Node = app.get("scene_import")
	if scenes:
		scenes.deactivate()
		scenes.library.end_visit()
	var decor: Node = app.get("scene_decor")
	if decor:
		decor.reload()
		decor.library.end_visit()
	app.scenery.library.end_visit()
	_restore(app.settings, journal)
	app.settings.save(app.settings_path)
	# The cinema keeps the seat it was given in memory too.
	var cinema: Variant = app.get("grand_cinema_environment")
	if cinema is Node:
		var local_hall := str(cinema.Halls.restore(app.settings))
		var seat := str(cinema.Halls.seat(app.settings, local_hall))
		if cinema.hall_id != local_hall:
			await _settled(func() -> bool: return not cinema.loading)
			cinema.switch_hall(local_hall, "")
		cinema.saved_seat = seat
	visiting = false
	manifest = {}
	if app.cottage:
		app.cottage.choose_style(str(app.settings.get_value("magic_cottage", "style", "")))
		app.cottage.set_seat_lift(app._attic_lift())
	var own_scene := str(app.settings.get_value("scene_import", "active", ""))
	if scenes and scenes.library.entries.has(own_scene):
		scenes.activate(own_scene)
	else:
		var binding: Dictionary = app.scenery.library.bindings.get("global", {})
		await _show(str(binding.get("id", app.settings.get_value("appearance", "background", "dark"))))
	DirAccess.remove_absolute(JOURNAL)
	_clear_viewing()
	app.room_scene_changing = false
	app.set_room_scene_locked(false)


## Keeps the room's scene in the guest's own libraries, when the host allowed it: the files, and
## the layout where the guest has none of its own. Returns how much was kept, {} when not allowed.
func save_to_own() -> Dictionary:
	if not visiting or manifest.get("save") != true:
		return {}
	var kept := {"scene": false, "panoramas": 0, "items": 0, "layout": false}
	for id in manifest.panoramas:
		if app.scenery.library.keep_visit(id):
			kept.panoramas += 1
	var scenes: Node = app.get("scene_import")
	if manifest.has("scene") and scenes:
		kept.scene = scenes.library.keep_visit(str(manifest.scene.id))
	var decor: Node = app.get("scene_decor")
	if decor:
		for id in manifest.items:
			if decor.library.keep_visit(id):
				kept.items += 1
		if manifest.has("decor"):
			kept.layout = decor.library.keep_visit_place(str(manifest.decor.place))
	return kept


## A visit still in the journal at start-up was cut short: put the guest's settings back. Call
## before anything reads the background settings.
static func recover(settings: ConfigFile, path: String) -> bool:
	if not FileAccess.file_exists(JOURNAL):
		return false
	_restore(settings, Files._read_json(JOURNAL))
	settings.save(path)
	DirAccess.remove_absolute(JOURNAL)
	_clear_viewing()
	return true


static func _restore(settings: ConfigFile, journal: Dictionary) -> void:
	var saved: Dictionary = journal.get("settings", {})
	for sections in [SETTINGS, SHOWN]:
		for section in sections:
			for key in sections[section]:
				var name := "%s/%s" % [section, key]
				if saved.has(name):
					settings.set_value(section, key, decode(saved[name]))
				elif settings.has_section_key(section, key):
					settings.erase_section_key(section, key)


func _write_journal() -> void:
	var saved := {}
	for sections in [SETTINGS, SHOWN]:
		for section in sections:
			for key in sections[section]:
				if app.settings.has_section_key(section, key):
					var value: Variant = encode(app.settings.get_value(section, key))
					if value != null:
						saved["%s/%s" % [section, key]] = value
	DirAccess.make_dir_recursive_absolute(JOURNAL.get_base_dir())
	Files._write_json(JOURNAL, {"settings": saved})


static func _info(list: Dictionary, sha: String) -> Dictionary:
	for info in list.files:
		if str(info.sha) == sha:
			return info
	return {}


## A panorama is shown from a file named after its id: a copy for the visit, removed after it.
## Received files are kept under their hash alone; the readers go by the extension, so what is on
## show is a copy named for it, removed when the visit ends.
## Copies what the visit shows into the viewing folder on a worker, so the frame keeps going
## while hundreds of megabytes are written; _viewable then finds each copy already there.
func _copy_ahead(list: Dictionary, local: Dictionary) -> void:
	var pairs: Array = []
	for id in list.panoramas:
		pairs.append([id + ".image", str(local[list.panoramas[id].file])])
	for id in list.items:
		pairs.append(["%s.%s" % [id, list.items[id].ext], str(local[list.items[id].file])])
	if list.has("scene"):
		pairs.append(["%s.%s" % [list.scene.id, list.scene.ext], str(local[list.scene.file])])
	stage = "prepare"
	stage_fraction = 0.0
	var count := {"done": 0}
	var task := WorkerThreadPool.add_task(func() -> void:
		for pair: Array in pairs:
			_viewable(str(pair[0]), str(pair[1]))
			count.done += 1)
	while not WorkerThreadPool.is_task_completed(task):
		stage_fraction = float(count.done) / maxf(1.0, pairs.size())
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	stage_fraction = 1.0


static func _viewable(name: String, from: String) -> String:
	var folder := JOURNAL.get_base_dir().path_join("viewing")
	DirAccess.make_dir_recursive_absolute(folder)
	var path := ProjectSettings.globalize_path(folder.path_join(name))
	if _length(path) != _length(from) or _length(path) < 0:
		DirAccess.copy_absolute(from, path)
	return path


static func _length(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	return file.get_length() if file else -1


static func _clear_viewing() -> void:
	for name in ["viewing", "panoramas"]:
		var folder := JOURNAL.get_base_dir().path_join(name)
		if not DirAccess.dir_exists_absolute(folder): continue
		for file in DirAccess.get_files_at(folder):
			DirAccess.remove_absolute(folder.path_join(file))


## Poses are read from the item's own folder by hash; a copy there is harmless to the viewer's own.
static func _copy_pose(library: Object, item: String, sha: String, from: String) -> void:
	var folder: String = library._pose_dir(item)
	if FileAccess.file_exists(folder.path_join(sha)):
		return
	DirAccess.make_dir_recursive_absolute(folder)
	DirAccess.copy_absolute(from, folder.path_join(sha))


## Selects a background, going through the dark one when it is already showing, so a built-in
## scene is built again with the room's settings.
func _show(id: String) -> void:
	var scenery: Node = app.scenery
	if str(app.background.choice) == id and id in ["cinema", "private_beach", "magic_cottage", "christmas_cabin"]:
		scenery.select("global", "dark")
		await _settled(func() -> bool: return str(app.background.choice) == "dark")
	if visiting and id == "cinema":
		var hall: Variant = app.get("grand_cinema_environment")
		if hall and hall.hall_id != "grand_cinema":
			await _settled(func() -> bool: return not hall.loading)
			hall.switch_hall("grand_cinema", "")
			hall.saved_seat = str(app.settings.get_value("appearance", "cinema_seat", ""))
	scenery.select("global", id)
	await _settled(func() -> bool: return scenery._pending.is_empty())


func _settled(done: Callable) -> void:
	var until := Time.get_ticks_msec() + 60000
	while not done.call() or not app.scenery._pending.is_empty():
		if Time.get_ticks_msec() > until:
			return
		await get_tree().process_frame
