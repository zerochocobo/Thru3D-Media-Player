extends RefCounted
## Downloads the covers a DLNA server declares: the visible page, then the next one. They share the
## readers and the pace of library_thumbnail_prefetch. Four per folder, once the cap, left most tiles
## empty (2026-12-27).
const Cache := preload("res://scripts/thumbnail_cache.gd")
const Info := preload("res://scripts/image_info.gd")
const BYTE_LIMIT := 512 * 1024
const FILE_BYTE_LIMIT := 2 * 1024 * 1024
const SETTLE_MS := 300
const FAILURE_MS := 120000
var menu: Node
var requests := 0
## Cover key -> its request, from the start of the download until the picture is stored.
var _active: Dictionary = {}
var _failed: Dictionary = {}
var _place := []
var _eligible_at := 0
var _visit := ""

func _init(host: Node) -> void:
	menu = host

func tick() -> void:
	if not _present():
		cancel()
		return
	var visit: String = menu._artwork_scope()
	if visit != _visit:
		_visit = visit
		cancel()
	if not _settled(): return # downloads run on; their pictures wait until the list stands still
	var wrote := false
	for key in _active.keys():
		var cover: Dictionary = _active[key]
		if wrote or cover.task < 0 or not WorkerThreadPool.is_task_completed(cover.task): continue
		WorkerThreadPool.wait_for_task_completion(cover.task)
		_active.erase(key)
		if cover.generation != Cache.generation: continue
		_store(cover)
		wrote = true
	var now := Time.get_ticks_msec()
	var place := [visit, menu._visible_line(), menu.media_filter]
	if place != _place:
		_place = place
		_eligible_at = now + SETTLE_MS
	if now < _eligible_at or not menu._covers.is_empty() or menu.thumbnail_prefetch.server_pause() \
			or menu.thumbnail_prefetch.free_lanes() <= 0: return
	var choice := _next()
	if not choice.is_empty(): _begin(choice)

func _store(cover: Dictionary) -> void:
	var encoded: PackedByteArray = cover.encoded
	var stored := false
	if not encoded.is_empty():
		stored = Cache.store_encoded(cover.key, encoded, true)
		if stored: Cache.texture(cover.key)
	if stored: _failed.erase(cover.key)
	else: _fail(cover.key)
	menu.thumbnail_prefetch.record_declared_cover(cover.kind,
		"stored" if stored else ("decode_failed" if encoded.is_empty() else "cache_failed"), 200, cover.bytes, cover.started)

func _present() -> bool:
	return (menu.visible and not menu.compact and menu.section == menu.Section.DLNA
		and not menu._dlna_server.is_empty() and not Cache.clearing() and Cache.ready()
		and not menu.file_actions.editing and not menu._pending.values().has("dlna_browse"))

func _settled() -> bool:
	return not menu.has_pointer_capture() and absf(menu._fling) <= 0.4 and Time.get_ticks_msec() - menu._stick_ms >= SETTLE_MS

func _next() -> Dictionary:
	for button in menu._buttons:
		var choice := _choice(button.get("thumbnail_row", {}))
		if not choice.is_empty(): return choice
	for row in menu.thumbnail_prefetch.ahead_rows():
		var choice := _choice(row)
		if not choice.is_empty(): return choice
	return {}

func _choice(row: Dictionary) -> Dictionary:
	var key := _cover_key(row)
	if key.is_empty() or _active.has(key) or Cache.has(key) or Time.get_ticks_msec() < int(_failed.get(key, 0)): return {}
	var kind := "folder" if row.has("folder_cover_key") else str(row.get("kind", "video"))
	return {"key": key, "url": str(row.get("folder_cover_url", key)), "kind": kind, "generation": Cache.generation}

static func _cover_key(row: Dictionary) -> String:
	return str(row.get("folder_cover_key", row.get("cover", "")))

## An unsuccessful XML URL can fall back to the same bounded path as an absent URL.
func awaiting_cover(row: Dictionary) -> bool:
	var key := _cover_key(row)
	return not key.is_empty() and (not _failed.has(key) or Cache.has(key))

func _begin(cover: Dictionary) -> void:
	var http := HTTPRequest.new()
	cover.merge({"started": Time.get_ticks_msec(), "http": http, "task": -1, "bytes": 0, "encoded": PackedByteArray()})
	_active[cover.key] = cover
	# On its own thread, leaving the list or running out of time holds the whole player until the server
	# answers (as danmaku_api once did).
	http.use_threads = false
	http.download_chunk_size = FILE_BYTE_LIMIT # all that has arrived, each frame; 64 KB took twice as long
	http.body_size_limit = BYTE_LIMIT if cover.kind == "folder" else FILE_BYTE_LIMIT
	http.max_redirects = 0
	http.accept_gzip = false
	http.timeout = 5.0
	menu.add_child(http)
	http.request_completed.connect(_received.bind(cover))
	if http.request(cover.url) == OK:
		requests += 1
	else:
		menu.thumbnail_prefetch.record_declared_cover(cover.kind, "request_failed", 0, 0, cover.started)
		_fail(cover.key)
		_active.erase(cover.key)
		http.queue_free()

func _received(result: int, status_code: int, _headers: PackedStringArray, bytes: PackedByteArray, cover: Dictionary) -> void:
	if not is_same(_active.get(cover.key), cover): return
	cover.http.queue_free()
	cover.http = null
	var elapsed: int = Time.get_ticks_msec() - cover.started
	# A missing or oversized picture is an answer; silence and server errors are not.
	menu.thumbnail_prefetch.server_answered(result in [HTTPRequest.RESULT_SUCCESS, HTTPRequest.RESULT_BODY_SIZE_LIMIT_EXCEEDED]
		and status_code < 500 and status_code != 429, elapsed)
	if result != HTTPRequest.RESULT_SUCCESS or status_code != 200:
		menu.thumbnail_prefetch.record_declared_cover(cover.kind, menu.ThumbnailPrefetch.declared_cover_failure(result),
			status_code, bytes.size(), cover.started)
		_fail(cover.key)
		_active.erase(cover.key)
		return
	cover.bytes = bytes.size()
	cover.task = WorkerThreadPool.add_task(_decode.bind(cover, bytes, 2048 if cover.kind == "folder" else 4096))

static func _decode(cover: Dictionary, bytes: PackedByteArray, max_dimension: int) -> void:
	var header := Info.inspect_header(bytes)
	if header.is_empty() or int(header.width) > max_dimension or int(header.height) > max_dimension: return
	var image := Image.new()
	var code := FAILED
	match str(header.codec):
		"jpg": code = image.load_jpg_from_buffer(bytes)
		"png": code = image.load_png_from_buffer(bytes)
		"webp": code = image.load_webp_from_buffer(bytes)
	if code == OK and not image.is_empty(): cover.encoded = Cache.encode(image)

func _fail(key: String) -> void:
	_failed.erase(key)
	_failed[key] = Time.get_ticks_msec() + FAILURE_MS
	if _failed.size() > 256: _failed.erase(_failed.keys().front())

func cancel() -> void:
	for cover in _active.values():
		if is_instance_valid(cover.http):
			cover.http.cancel_request()
			cover.http.queue_free()
		if cover.task >= 0: WorkerThreadPool.wait_for_task_completion(cover.task) # a few milliseconds of decoding
	_active.clear()

func finish() -> void:
	cancel()
