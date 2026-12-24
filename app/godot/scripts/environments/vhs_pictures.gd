extends RefCounted
## Existing picture props stay in the room's coordinates. The normal placement
## file stores the result, so taking a picture down needs no extra save data.
## Coordinates follow the mat and panelling in tools/cinema/build_vhs_room.py.
const FRAMES := {"ArtLeft": Vector3(-1.39,1.78,-.87), "ArtRight": Vector3(1.39,1.78,-.87)}
const PRINT := Vector2(.56,.84)
const MOUNT := Vector3(0,0,.009)

static func occupied(items: Array, except: Node3D = null) -> Dictionary:
	var result := {}
	for item in items:
		if item.kind != "image" or item.node == except: continue
		for key in FRAMES:
			if item.node.position.distance_to(FRAMES[key] + MOUNT) < .003: result[key] = true
	return result

## Keep a framed print centered in its mat after trimming or restoring it.
static func refit(item: Dictionary, previous: Transform3D, items: Array) -> void:
	for centre in FRAMES.values():
		if previous.origin.distance_to(centre + MOUNT) < .003:
			item.node.transform = previous
			hang(item, items)
			return

static func hang(item: Dictionary, items: Array) -> void:
	if item.get("kind") != "image": return
	var picture: Node3D = item.node
	var p := picture.position
	var size: Vector3 = item.extent
	for key in FRAMES:
		var centre: Vector3 = FRAMES[key]
		var d := (p - centre).abs()
		if d.x > PRINT.x * .5 or d.y > PRINT.y * .5 or d.z > .20: continue
		if occupied(items, picture).has(key): return
		var fit := minf(PRINT.x / size.x, PRINT.y / size.y)
		picture.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * fit), centre + MOUNT)
		return
	# Straighten near the side or back walls, only if the whole picture fits
	# above the wood wainscot and away from the door. Retain the chosen scale.
	var half := size * picture.basis.get_scale() * .5
	if p.y - half.y < .91 or p.y + half.y > 2.28: return
	var yaw := 0.0
	if absf(absf(p.x) - 1.84) <= .14 and p.z - half.x >= .48 and p.z + half.x <= 2.85:
		yaw = -signf(p.x) * PI * .5
		p.x = signf(p.x) * 1.82
	elif absf(p.z - 3.05) <= .14 and p.x - half.x >= -.51 and p.x + half.x <= 1.69:
		yaw = PI
		p.z = 3.03
	else: return
	picture.transform = Transform3D(Basis(Vector3.UP, yaw).scaled(picture.basis.get_scale()), p)
