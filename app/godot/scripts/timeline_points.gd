extends RefCounted
## Read-only time points that a source supplies for the open video: server chapters today;
## container chapters, intro markers and preview stills can join as further origins.
## Personal bookmarks stay in bookmark_store; nothing here is ever written to it.
const MAX_POINTS := 500
const PREFIX := "point:"

## Each point: id, position_ms, origin, title, and the source's own still when it has one.
static func from_metadata(metadata: Dictionary) -> Array:
	var result: Array = []
	var markers: Variant = metadata.get("markers", [])
	if not markers is Array: return result
	for marker in markers:
		if not marker is Dictionary or not (marker.get("position_ms") is int or marker.get("position_ms") is float): continue
		var time := int(marker.position_ms)
		if time < 0 or result.size() >= MAX_POINTS: continue
		var point := {"position_ms": time, "origin": "chapter", "title": str(marker.get("title", "")).strip_edges().left(150)}
		if marker.get("image") is Dictionary: point.image = marker.image.duplicate(true)
		result.append(point)
	result.sort_custom(func(a, b): return a.position_ms < b.position_ms)
	for index in result.size(): result[index].id = PREFIX + str(index)
	# One chapter covering the whole video marks nothing.
	return result if result.size() > 1 else []

static func owns(id: String) -> bool:
	return id.begins_with(PREFIX)

static func find(points: Array, id: String) -> Dictionary:
	for point in points:
		if point.id == id: return point
	return {}

## The point whose span contains the position.
static func at(points: Array, position_ms: int) -> Dictionary:
	var current := {}
	for point in points:
		if int(point.position_ms) > position_ms: break
		current = point
	return current
