extends RefCounted
## One background conversion/read at a time. The current place owns the two textures;
## another copy with the same settings just binds them to its own material.
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const DepthEyes := preload("res://scripts/depth_eyes.gd")
const SIGNAL := &"decor_stereo_ready"
# Even with 8/12 different square prints, at most 48/200 MiB of additional RGBA8 mip chains.
const LOW_EDGE := 768
const HIGH_EDGE := 1280
static var _sequence := 0
var _platform: Object
var _wanted := {}
var _edge := HIGH_EDGE
var _queued_provider := false
var _jobs := {} # token -> picture key
var _results := {}
var _reading := 0
var _reader := -1

func setup(platform: Object, low: bool, queued_provider: bool = OS.has_feature("android")) -> void:
	close()
	_queued_provider = queued_provider
	_edge = LOW_EDGE if low else HIGH_EDGE
	if not Methods.supports(platform, "request_decor_stereo") or not Methods.supports(platform, "cancel_decor_stereo"): return
	if not platform.has_signal(SIGNAL): return
	_platform = platform
	_platform.connect(SIGNAL, _ready_pair, CONNECT_DEFERRED)

func _cancel(token: int) -> void:
	_jobs.erase(token)
	_results.erase(token)
	if is_instance_valid(_platform): _platform.cancel_decor_stereo(token)

func close() -> void:
	for token in _jobs.keys(): _cancel(token)
	_wanted.clear()
	if is_instance_valid(_platform) and _platform.is_connected(SIGNAL, _ready_pair):
		_platform.disconnect(SIGNAL, _ready_pair)
	_platform = null
	if _reader >= 0:
		WorkerThreadPool.wait_for_task_completion(_reader)
		_reader = -1
		_reading = 0

func forget(key: String) -> void:
	if Methods.supports(_platform, "forget_decor_stereo"): _platform.forget_decor_stereo(key)

static func _strength(config: Dictionary) -> float:
	# Limit disparity relative to the visible width, including when the crop is enlarged.
	return clampf(snappedf(config.strength * config.crop.size.x, 0.01), Picture.MIN_STRENGTH, Picture.MAX_STRENGTH)

func sync(items: Array, visiting: Dictionary, visible: bool) -> void:
	_wanted.clear()
	var loaded := {}
	for item in items:
		if not item.has("picture"): continue
		item.stereo_supported = is_instance_valid(_platform) and not item.transparent and not visiting.has(item.id)
		var config: Dictionary = item.get("picture_before", {}).get("picture", item.picture)
		if not config.stereo or not item.stereo_supported:
			item.stereo_status = "off"
			item.erase("pair_key")
			if item.erase("eyes"): Picture.apply(item)
			continue
		var key := "%s-%d-%.2f-%d" % [item.id, _edge, _strength(config), DepthEyes.mode()]
		if item.get("pair_key", "") == key and item.has("eyes"):
			loaded[key] = item.eyes
			item.stereo_status = "ready"
			continue
		if not _wanted.has(key): _wanted[key] = []
		_wanted[key].append(item)
		item.stereo_status = "working"
	for key in loaded:
		if _wanted.has(key): _deliver(key, loaded[key])
	if not visible: _wanted.clear()
	for token in _jobs.keys():
		if not _wanted.has(_jobs[token]): _cancel(token)
	_next()

func _next() -> void:
	if not is_instance_valid(_platform): return
	# Android's serial worker lets cache hits pass a miss deferred by video playback.
	# A provider with just one inference slot takes the next request after delivery.
	for key in _wanted.keys():
		if not _queued_provider and not _jobs.is_empty(): return
		if key in _jobs.values(): continue
		var item: Dictionary = _wanted[key][0]
		var config: Dictionary = item.get("picture_before", {}).get("picture", item.picture)
		_sequence = (_sequence % 2147483646) + 1
		if _platform.request_decor_stereo(_sequence, item.source_path, item.id, _edge, _strength(config)):
			_jobs[_sequence] = key
		else: _deliver(key, [])

func _ready_pair(token: int, payload: String) -> void:
	if not _jobs.has(token) or token == _reading: return
	_results[token] = JSON.parse_string(payload)
	_read_next()

func _read_next() -> void:
	if _reader >= 0 or _results.is_empty(): return
	var token: int = _results.keys()[0]
	var result: Variant = _results[token]
	_results.erase(token)
	if not result is Dictionary or not result.get("path") is String:
		_finish(token, [])
		return
	var width := int(result.get("width", 0))
	var height := int(result.get("height", 0))
	if width < 2 or width % 2 or width > _edge * 2 or height < 1 or height > _edge:
		_finish(token, [])
		return
	var path: String = result.path
	_reading = token
	_reader = WorkerThreadPool.add_task(func() -> void:
		var images := _read(path, width, height)
		_read_done.call_deferred(token, images))

static func _read(path: String, width: int, height: int) -> Array:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file or file.get_length() != width * height * 4: return []
	var data := file.get_buffer(width * height * 4)
	if data.size() != width * height * 4: return []
	var packed := Image.create_from_data(width, height, false, Image.FORMAT_RGBA8, data)
	var images := []
	for x in [0, width / 2]:
		var eye := packed.get_region(Rect2i(x, 0, width / 2, height))
		if eye.generate_mipmaps() != OK: return []
		images.append(eye)
	return images

func _read_done(token: int, images: Array) -> void:
	if token != _reading or _reader < 0: return
	WorkerThreadPool.wait_for_task_completion(_reader)
	_reader = -1
	_reading = 0
	var textures := []
	if _jobs.has(token):
		for image in images: textures.append(ImageTexture.create_from_image(image))
	_finish(token, textures)

func _finish(token: int, textures: Array) -> void:
	if _jobs.has(token):
		_deliver(_jobs[token], textures)
		_jobs.erase(token)
	_next()
	_read_next()

func _deliver(key: String, textures: Array) -> void:
	for item in _wanted.get(key, []):
		if not is_instance_valid(item.node) or item.node.is_queued_for_deletion(): continue
		if textures.is_empty():
			item.erase("eyes")
			item.erase("pair_key")
			item.stereo_status = "error"
		else:
			item.eyes = textures
			item.pair_key = key
			item.stereo_status = "ready"
		Picture.apply(item)
	_wanted.erase(key)
