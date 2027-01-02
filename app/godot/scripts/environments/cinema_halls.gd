extends RefCounted
## Selection reads only a room's manifest. Models and bakes belong to the
## active environment. Keep the original keys for existing giant-screen users.
const GRAND := "grand_cinema"
const SCOPE := "scope_cinema"
const STUDIO := "studio_cinema"
const VHS := "vhs_cinema"
const PUBLIC := [GRAND, SCOPE, STUDIO]
const LENSES := {
	GRAND: Vector3(1.15, 17.49, CinemaBlueprint.ROOM_BACK + 0.43),
	SCOPE: Vector3(.86, 9.04, 22.03),
	STUDIO: Vector3(.68, 5.57, 12.33)
}
## How much dimmer than it is lit a hall's map is stored (HOUSE_STORED in tools/cinema/build_full_lighting.py).
## The loader puts it back on every finish with the lift, so a film watched with a little light stays dark.
const HOUSE_STORED := {GRAND: .58}
## Extra light and a little colour for the walls, floor and ceiling while the house lights are up.
## Red, green and blue on top of the bake; nothing changes while a film plays (cinema_baked_surface).
const HOUSE_LIFT := {
	GRAND: {
		"Fabric": Vector3(1.15, 1.2, 1.3), "FabricDeep": Vector3(1.15, 1.2, 1.3), "Velvet": Vector3(1.75, 1.2, 1.3),
		"Cloud": Vector3(.64, .79, .73), "Ceiling": Vector3(1.15, .95, .95), "Wood": Vector3(.95, .85, .72), "Door": Vector3(.95, .85, .72),
		"Carpet": Vector3(.2, .26, .26), "Tread": Vector3(.2, .26, .26), "Riser": Vector3(.2, .26, .26),
		"Stage": Vector3(.1, .0, .0), "Reveal": Vector3(.22, .0, .02),
	},
	SCOPE: {
		"Fabric": Vector3(1.0, 1.55, 2.2), "FabricDeep": Vector3(1.1, 1.6, 2.2), "Velvet": Vector3(1.0, 1.3, 1.8), "Reveal": Vector3(1.4, 1.3, 1.2),
		"Cloud": Vector3(2.3, 1.95, 1.5), "Ceiling": Vector3(1.0, 1.3, 1.9), "Wood": Vector3(2.4, 1.7, 1.1), "Door": Vector3(2.4, 1.7, 1.1),
		"Carpet": Vector3(1.1, 1.6, 2.4), "Tread": Vector3(1.1, 1.6, 2.4), "Riser": Vector3(1.1, 1.6, 2.4),
	},
	STUDIO: {
		"Fabric": Vector3(1.8, 1.35, .95), "FabricDeep": Vector3(1.9, 1.4, 1.0), "Velvet": Vector3(1.9, 1.3, .95), "Reveal": Vector3(1.2, .9, .6),
		"Cloud": Vector3(1.7, 1.45, 1.05), "Ceiling": Vector3(1.4, 1.0, .7), "Wood": Vector3(.85, .6, .3), "Door": Vector3(1.3, .95, .55),
		"Carpet": Vector3(1.9, 1.35, 1.0), "Tread": Vector3(1.9, 1.35, 1.0), "Riser": Vector3(1.9, 1.35, 1.0),
	},
	VHS: {
		"Plaster": Vector3(.40, .32, .16), "Ceiling": Vector3(.30, .26, .18), "Veneer": Vector3(.9, .65, .4), "DarkWood": Vector3(.9, .65, .4),
		"Walnut": Vector3(.35, .25, .12), "Cord": Vector3(.7, 1.3, 1.5), "Rug": Vector3(.4, .25, .15), "Drape": Vector3(.35, .12, .08),
	},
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
