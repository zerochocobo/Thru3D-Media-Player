extends RefCounted
## Selection reads only a room's manifest. Models and bakes belong to the
## active environment. Keep the original keys for existing giant-screen users.
const GRAND := "grand_cinema"
const SCOPE := "scope_cinema"
const STUDIO := "studio_cinema"
const VHS := "vhs_cinema"
const PUBLIC := [GRAND, SCOPE, STUDIO]
const LENSES := {
	GRAND: Vector3(1.15, CinemaBlueprint.ROW_COUNT * CinemaBlueprint.ROW_RISER + 4.0, CinemaBlueprint.ROOM_BACK + 0.43),
	SCOPE: Vector3(.86, 7.47, 22.03),
	STUDIO: Vector3(.68, 4.88, 12.33)
}
const SECTION := "appearance"
const LAST := "cinema_hall"
const VISITED := "cinema_visited"
const REVEALED := "cinema_vhs_revealed"
const ART := "cinema_vhs_art"

static func path(id: String, file: String) -> String:
	if id not in PUBLIC and id != VHS: return ""
	return "res://environments/%s/%s" % [id, file]

static func manifest(id: String) -> Dictionary:
	var src := path(id, "manifest.json")
	if src.is_empty() or not FileAccess.file_exists(src): return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(src))
	if not data is Dictionary or data.get("id") != id: return {}
	return data

static func ready_to_load(id: String) -> bool:
	for asset in ["cinema.glb", "cinema_light.jpg", "cinema_light_off.jpg"]:
		if not ResourceLoader.exists(path(id, asset)): return false
	return true

static func key(id: String, original: String) -> String:
	return original if id == GRAND else original + "_" + id

static func unlocked(cfg: ConfigFile) -> bool:
	var visits: Variant = cfg.get_value(SECTION, VISITED, [])
	return visits is Array and PUBLIC.all(func(id): return id in visits)

static func allowed(cfg: ConfigFile, id: String) -> bool:
	return id in PUBLIC or (id == VHS and unlocked(cfg))

static func restore(cfg: ConfigFile) -> String:
	var id := str(cfg.get_value(SECTION, LAST, GRAND))
	if id == GRAND or not allowed(cfg, id) or not ready_to_load(id): return GRAND
	if id == VHS and cfg.get_value(SECTION, REVEALED, false) != true: return GRAND
	return id

static func seat(cfg: ConfigFile, id: String) -> String:
	return str(cfg.get_value(SECTION, key(id, "cinema_seat"), ""))

static func art(cfg: ConfigFile) -> int:
	var index: Variant = cfg.get_value(SECTION, ART, 1)
	return int(index) if index in [0, 1, 2] else 1

## A visit means entering a ready, selected hall. Merely requesting a model
## or browsing another seating chart cannot count, even on a failed load.
static func record(cfg: ConfigFile, id: String, chosen: String) -> bool:
	if not allowed(cfg, id): return false
	var updates := {LAST: id}
	if not chosen.is_empty(): updates[key(id, "cinema_seat")] = chosen
	if id == VHS:
		updates[REVEALED] = true
	else:
		var previous: Variant = cfg.get_value(SECTION, VISITED, [])
		var visited: Array = previous.duplicate() if previous is Array else []
		if id not in visited:
			visited.append(id)
			updates[VISITED] = visited
	var changed := false
	for field in updates:
		if not cfg.has_section_key(SECTION, field) or cfg.get_value(SECTION, field) != updates[field]:
			cfg.set_value(SECTION, field, updates[field])
			changed = true
	return changed

static func seating_plan(host: Node3D, cfg: ConfigFile, locked: bool) -> Dictionary:
	var plan: Dictionary = host.seating_plan()
	if plan.is_empty(): return {}
	var current: String = host.hall_id
	var halls := {}
	halls[current] = plan.duplicate()
	if not locked:
		for id: String in PUBLIC + [VHS]:
			if current == id or not allowed(cfg, id): continue
			var data := manifest(id)
			if not data.has("seats") or not data.has("screen") or not data.has("default_seat"): continue
			halls[id] = {"seats": data.seats, "screen": data.screen, "default": data.default_seat,
				"current": "", "last": seat(cfg, id)}
	plan.merge({"hall": current, "halls": halls, "revealed": cfg.get_value(SECTION, REVEALED, false) == true,
		"decor": art(cfg)})
	return plan
