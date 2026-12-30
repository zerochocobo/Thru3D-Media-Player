extends RefCounted
## Fetches a server video's chapters when it was opened without its detail page:
## straight from a card, from recent, or as the next video of a queue.
const Methods := preload("res://scripts/platform_methods.gd")
signal loaded(uri: String, markers: Array)
## The same answer names the show and the number of an episode opened by its title alone.
signal identified(uri: String, detail: Dictionary)
var platform: Object
var _connected: Object
var _pending := 0
var _uri := ""
var _generation := 0

## "medialib://server/scene/id?source=version" names the server and the item.
static func target(uri: String) -> Dictionary:
	if not uri.begins_with("medialib://"): return {}
	var parts := uri.trim_prefix("medialib://").get_slice("?", 0).split("/")
	if parts.size() != 3 or parts[1] != "scene" or parts[0].is_empty() or parts[2].is_empty(): return {}
	return {"server_id": parts[0], "scene_id": parts[2]}

## The markers of whichever entry of a detail answer is the playing uri.
static func pick(detail: Dictionary, uri: String) -> Array:
	var rows: Array = [detail]
	for part in detail.get("parts", []):
		if part is Dictionary: rows.append(part)
	for row in rows.duplicate():
		for version in row.get("versions", []):
			if version is Dictionary: rows.append(version)
	for row in rows:
		if str(row.get("uri", "")) == uri and row.get("markers") is Array: return row.markers
	if not uri.contains("?") and str(detail.get("id", "")) == str(target(uri).get("scene_id", "")) and detail.get("markers") is Array: return detail.markers
	return []

func start(uri: String, metadata: Dictionary) -> void:
	cancel()
	var item := target(uri)
	# A node that came from the detail page already says what chapters it has.
	if item.is_empty() or metadata.has("markers") or not Methods.supports(platform, "media_server_request"): return
	if _connected != platform:
		if is_instance_valid(_connected) and _connected.is_connected("media_list", _receive): _connected.disconnect("media_list", _receive)
		_connected = platform
		if platform.has_signal("media_list"): platform.connect("media_list", _receive)
	_generation += 1; _uri = uri
	_pending = int(platform.media_server_request(JSON.stringify({"action": "detail", "server_id": item.server_id, "scene_id": item.scene_id, "generation": _generation})))
	if _pending <= 0: _pending = 0; _uri = ""

func cancel() -> void:
	if _pending > 0 and Methods.supports(platform, "media_server_cancel"): platform.media_server_cancel(_pending)
	_pending = 0; _uri = ""

func _receive(id: int, payload: String) -> void:
	if _pending <= 0 or id != _pending: return
	var uri := _uri
	_pending = 0; _uri = ""
	var parsed: Variant = JSON.parse_string(payload)
	if not parsed is Dictionary or parsed.get("state") != "ready" or int(parsed.get("generation", -1)) != _generation or not parsed.get("detail") is Dictionary: return
	identified.emit(uri, parsed.detail)
	loaded.emit(uri, pick(parsed.detail, uri))
