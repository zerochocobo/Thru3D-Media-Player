extends RefCounted
## Loads the stills a server keeps for a video: one per chapter, and where the server prepared them
## (Emby thumbnail sets, Jellyfin Trickplay) one every few seconds; for a local file, the same sets saved beside it. One request at a time; a few are held.
const Methods := preload("res://scripts/platform_methods.gd")
const WIDTH := 320
const KEEP := 12
const KEEP_FRAMES := 24
const TIMEOUT_MS := 8000
signal arrived
var platform: Object
var _connected: Object
var _textures := {}
var _failed := {}
var _pending := 0
var _pending_key := ""
var _pending_eye := {}
var _generation := 0
var _decoding := false
var _deadline := 0
## Stills along the open video: whether the server has any, and the ones already fetched with the span each covers.
var _preview_uri := ""
var _preview_eye := {}
var _preview_known := ""
var _preview_errors := 0
var _frames: Array = []
var _last_frame: Texture2D

## Which half of a stereo frame to show; empty for a flat video.
static func eye(state: Dictionary) -> Dictionary:
	# A server's stills of a frame-sequential file are single eye pictures: only the player pairs them.
	if not state.get("stereo", false) or state.get("frame_sequential", false): return {}
	var second := bool(state.get("swap_eyes", false))
	var mirror: Vector2i = state.get("mirror_axes", Vector2i.ZERO)
	if mirror != Vector2i.ZERO:
		var viewing := int(state.get("viewing_eye", 0))
		if viewing == 2 or (viewing == 0 and mirror.x != 0): second = not second
	return {"top_bottom": bool(state.get("top_bottom", false)), "half": bool(state.get("stereo_half", false)), "second": second}

static func crop(picture: Image, part: Dictionary) -> Image:
	if part.is_empty(): return picture
	var size := picture.get_size()
	var half := Vector2i(size.x, size.y / 2) if part.top_bottom else Vector2i(size.x / 2, size.y)
	if half.x < 2 or half.y < 2: return picture
	var start := Vector2i(0, half.y if part.second else 0) if part.top_bottom else Vector2i(half.x if part.second else 0, 0)
	var cropped := picture.get_region(Rect2i(start, half))
	# A half-packed eye was squeezed into its half; restore the shape of the frame.
	if part.half: cropped.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
	return cropped

## The still for a position. Until it arrives this is the last one shown, or null when there is none yet;
## always null for a video whose server prepared none.
func preview(uri: String, position_ms: int, part: Dictionary = {}) -> Texture2D:
	var item := _item(uri)
	if item.is_empty(): return null
	if uri != _preview_uri or part != _preview_eye:
		if uri != _preview_uri: _preview_known = ""; _preview_errors = 0
		_preview_uri = uri; _preview_eye = part.duplicate(); _frames.clear(); _last_frame = null
	if _preview_known == "no": return null
	_expire()
	for frame in _frames:
		if position_ms >= int(frame.start_ms) and position_ms < int(frame.end_ms):
			_last_frame = frame.texture; return _last_frame
	if _pending <= 0 and _connect():
		_generation += 1; _pending_key = "preview:" + uri; _pending_eye = part
		_pending = int(platform.media_server_request(JSON.stringify({"action": "preview", "server_id": item.server_id, "generation": _generation,
			"scene_id": item.scene_id, "source_id": item.source_id, "position_ms": position_ms, "uri": item.get("uri", "")})))
		_deadline = Time.get_ticks_msec() + TIMEOUT_MS
		if _pending <= 0: _pending = 0; _preview_known = "no"
	return _last_frame

## An answer that never comes must not keep every later still waiting.
func _expire() -> void:
	if _pending <= 0 or _decoding or Time.get_ticks_msec() < _deadline: return
	if Methods.supports(platform, "media_server_cancel"): platform.media_server_cancel(_pending)
	_generation += 1; _pending = 0; _pending_key = ""

static func _item(uri: String) -> Dictionary:
	# A local file can have stills Emby or Jellyfin saved beside it (BIF, Trickplay); the local library reads them.
	if uri.begins_with("file://"): return {"server_id": "local", "scene_id": "file", "source_id": "", "uri": uri}
	if not uri.begins_with("medialib://"): return {}
	var parts := uri.trim_prefix("medialib://").get_slice("?", 0).split("/")
	if parts.size() != 3 or parts[1] != "scene" or parts[0].is_empty() or parts[2].is_empty(): return {}
	var source := ""
	for pair in uri.get_slice("?", 1).split("&"):
		if pair.begins_with("source="): source = pair.trim_prefix("source=").uri_decode()
	return {"server_id": parts[0], "scene_id": parts[2], "source_id": source}

func _connect() -> bool:
	if not Methods.supports(platform, "media_server_request"): return false
	if _connected != platform:
		if is_instance_valid(_connected) and _connected.is_connected("media_list", _receive): _connected.disconnect("media_list", _receive)
		_connected = platform
		if platform.has_signal("media_list"): platform.connect("media_list", _receive)
	return true

## Runs on a worker thread: a still is some twenty kilobytes of JSON and JPEG, and parsing and decoding
## it on the main thread would cost a frame on a headset.
func _decode(key: String, payload: String, generation: int, part: Dictionary) -> void:
	var parsed: Variant = JSON.parse_string(payload)
	var result := {"state": "error"}
	if parsed is Dictionary and parsed.get("state") == "ready" and int(parsed.get("generation", -1)) == generation:
		var picture := Image.new()
		if key.begins_with("preview:"):
			if not parsed.get("available", false): result = {"state": "none"}
			elif parsed.get("image") is String and picture.load_jpg_from_buffer(Marshalls.base64_to_raw(parsed.image)) == OK and int(parsed.get("end_ms", 0)) > int(parsed.get("start_ms", 0)):
				result = {"state": "ready", "image": crop(picture, part), "start_ms": int(parsed.start_ms), "end_ms": int(parsed.end_ms)}
			else: result = {"state": "none"}
		elif picture.load(str(parsed.get("path", ""))) == OK: result = {"state": "ready", "image": crop(picture, part)}
	_decoded.call_deferred(key, generation, result)

func _decoded(key: String, generation: int, result: Dictionary) -> void:
	_decoding = false
	if generation != _generation or key != _pending_key: return
	_pending = 0; _pending_key = ""
	if not key.begins_with("preview:"):
		if result.state != "ready":
			if _failed.size() >= 64: _failed.clear()
			_failed[key] = true; return
		if _textures.size() >= KEEP: _textures.erase(_textures.keys()[0])
		_textures[key] = ImageTexture.create_from_image(result.image)
		arrived.emit(); return
	if key.trim_prefix("preview:") != _preview_uri: return
	match result.state:
		"error":
			# A passing failure is tried again on the next move; a second one settles it for this video.
			_preview_errors += 1
			if _preview_errors >= 2: _preview_known = "no"; arrived.emit()
		"none": _preview_known = "no"; arrived.emit()
		_:
			_preview_known = "yes"; _preview_errors = 0
			if _frames.size() >= KEEP_FRAMES: _frames.pop_front()
			_frames.append({"start_ms": result.start_ms, "end_ms": result.end_ms, "texture": ImageTexture.create_from_image(result.image)})
			arrived.emit()

## The still when it is ready; otherwise null, and it is asked for.
func texture(uri: String, picture: Dictionary, part: Dictionary = {}) -> Texture2D:
	if not uri.begins_with("medialib://") or str(picture.get("id", "")).is_empty(): return null
	var server := uri.trim_prefix("medialib://").get_slice("/", 0)
	var key := JSON.stringify([server, picture.get("id"), picture.get("image_type"), picture.get("image_index"), picture.get("image_tag"), part])
	if _textures.has(key): return _textures[key]
	_expire()
	if _failed.has(key) or _pending > 0 or not _connect(): return null
	_generation += 1; _pending_key = key; _pending_eye = part
	_pending = int(platform.media_server_request(JSON.stringify({"action": "cover", "server_id": server, "generation": _generation,
		"scene_id": str(picture.id), "image_type": str(picture.get("image_type", "Chapter")), "image_index": int(picture.get("image_index", 0)),
		"image_tag": str(picture.get("image_tag", "")), "max_width": WIDTH})))
	_deadline = Time.get_ticks_msec() + TIMEOUT_MS
	if _pending <= 0: _pending = 0; _failed[key] = true
	return null

func _receive(id: int, payload: String) -> void:
	if _pending <= 0 or id != _pending or _decoding: return
	# The request stays pending until its still is decoded, so one still is in the works at a time.
	_decoding = true
	WorkerThreadPool.add_task(_decode.bind(_pending_key, payload, _generation, _pending_eye.duplicate()))
