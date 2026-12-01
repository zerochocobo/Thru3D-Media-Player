extends RefCounted
## Personal organization is stored with the background library, independently of scene filenames.
var favorites: Array = []
var tags: Dictionary = {} # Stable tag ID -> {name, members}.
var filters: Dictionary = {} # Mode -> favorites, untagged, or a tag ID.
var persist: Callable

static func key(row: Dictionary) -> String:
	var id := str(row.get("id", ""))
	if row.get("builtin", false): return "builtin:" + id
	if row.get("scene", false):
		var origin := str(row.get("origin", ""))
		return "gallery:" + origin if not origin.is_empty() else "scene:" + id
	return "image:" + id

func snapshot() -> Dictionary:
	return {"favorites": favorites, "tags": tags, "filters": filters}

func restore(value: Variant) -> void:
	var data: Dictionary = value if value is Dictionary else {}
	favorites = data.get("favorites", []) if data.get("favorites") is Array else []
	filters = data.get("filters", {}) if data.get("filters") is Dictionary else {}
	tags = {}
	if data.get("tags") is Dictionary:
		for id in data.tags:
			var tag: Variant = data.tags[id]
			if tag is Dictionary and tag.get("members") is Array and tag.get("name") is String:
				tags[id] = tag

func _commit(before: Dictionary) -> bool:
	if before == snapshot() or persist.call(): return true
	restore(before)
	return false

func toggle_favorite(scene: String) -> bool:
	var before := snapshot().duplicate(true)
	if favorites.has(scene): favorites.erase(scene)
	else: favorites.push_front(scene)
	return _commit(before)

func set_filter(mode: String, choice: String) -> bool:
	var before := snapshot().duplicate(true)
	if choice.is_empty(): filters.erase(mode)
	else: filters[mode] = choice
	return _commit(before)

func tag_named(label: String) -> String:
	for id in tags:
		if label.nocasecmp_to(tags[id].name) == 0: return id
	return ""

func name_tag(id: String, label: String, initial: Array) -> bool:
	var clean := label.strip_edges()
	if clean.is_empty(): return false
	var other := tag_named(clean)
	if not other.is_empty() and other != id: return false
	var before := snapshot().duplicate(true)
	if id.is_empty():
		id = "tag:" + Crypto.new().generate_random_bytes(12).hex_encode()
		tags[id] = {"name": clean, "members": initial.duplicate()}
	elif tags.has(id): tags[id].name = clean
	else: return false
	return _commit(before)

func delete_tag(id: String) -> bool:
	var before := snapshot().duplicate(true)
	tags.erase(id)
	for mode in filters.keys():
		if filters[mode] == id: filters.erase(mode)
	return _commit(before)

func toggle_members(id: String, keys: Array) -> bool:
	if not tags.has(id) or keys.is_empty(): return false
	var before := snapshot().duplicate(true)
	var members: Array = tags[id].members
	var remove := keys.all(func(scene): return members.has(scene))
	for scene in keys:
		if remove: members.erase(scene)
		elif not members.has(scene): members.append(scene)
	return _commit(before)

func matches(scene: String, choice: String) -> bool:
	if choice == "favorites": return favorites.has(scene)
	if choice == "untagged":
		for tag in tags.values():
			if tag.members.has(scene): return false
		return true
	return tags.has(choice) and tags[choice].members.has(scene)

## Apply deletions or aliases to every membership, preserving favorite order.
func remap_members(mapping: Dictionary) -> void:
	if mapping.is_empty(): return
	var lists: Array = [favorites]
	for tag in tags.values(): lists.append(tag.members)
	for members: Array in lists:
		var updated := []
		for scene in members:
			var resolved: String = mapping.get(scene, scene)
			if not resolved.is_empty() and not updated.has(resolved): updated.append(resolved)
		members.assign(updated)

func sync_scenes(entries: Dictionary) -> bool:
	var before := snapshot().duplicate(true)
	var valid := {}
	var mapping := {}
	for id in entries:
		var origin := str(entries[id].get("origin", ""))
		var local := "scene:" + str(id)
		if origin.is_empty(): valid[local] = true
		else:
			mapping[local] = "gallery:" + origin
			valid[mapping[local]] = true
	var lists: Array = [favorites]
	for tag in tags.values(): lists.append(tag.members)
	for members: Array in lists:
		for scene: String in members:
			if (scene.begins_with("gallery:") or scene.begins_with("scene:")) and not valid.has(scene) and not mapping.has(scene):
				mapping[scene] = ""
	remap_members(mapping)
	return _commit(before)
