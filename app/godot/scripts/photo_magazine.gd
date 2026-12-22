extends RefCounted
## Sequential source requests reuse PhotoDisplay's decoder, cancellation and compositor.
## Pair corrections belong to the current album session, never to global file-mode memory.
var single_pages := {}
var _wide_pages := {}
# Both pages use the same packing for this reading session. -1 resolves from the opening page.
var source_layout := -1
var swap_eyes := false
# A page seen on its own before a wide scan must also be reachable on the way back.
var _starts := {}
var _back_pair := false
var right_to_left := false # Global reading preference; reset() clears only album-specific pairing.
var first := {}
var first_request := 0
var transfer := {}
var cache_directory := OS.get_cache_dir().path_join("thru3d-photo-spreads")
var photo: Node3D

func _init(owner: Node3D) -> void:
	photo = owner

func active() -> bool:
	return photo.gallery.mode == photo.Gallery.Layout.MAGAZINE

func single(at: int) -> bool:
	if at < 0 or at >= photo.queue.size(): return false
	var uri := str(photo.queue[at].uri)
	return single_pages.get(uri, _wide_pages.has(uri))

func set_source_layout(layout: int, swapped: bool) -> void:
	if source_layout != layout:
		# Width and pairing boundaries depend on one eye's aspect. Keep manual corrections.
		_wide_pages.clear()
		_starts.clear()
	source_layout = layout
	swap_eyes = swapped

static func wide(width: int, height: int, layout: int) -> bool:
	if layout == 1: return width > 2 * height
	if layout == 2: return 2 * width > height
	return width > height

func begin_turn(at: int, direction: int) -> void:
	var from: int = photo.pending_index if photo.pending_index >= 0 else photo.index
	_back_pair = direction < 0 and at + 2 == from
	if direction == 0 and at != photo.index: _starts.clear()

func displayed(at: int) -> void:
	if active() and photo.archive_mode: _starts[at] = true

## Only books auto-detect wide scans. An ordinary photo album may intentionally pair landscapes.
## A manual choice (including false) wins until the book is closed.
func check_width(at: int) -> bool:
	return photo.archive_mode and active() and at >= 0 and at < photo.queue.size() and not single_pages.has(str(photo.queue[at].uri))

func note_wide(at: int) -> void:
	if check_width(at): _wide_pages[str(photo.queue[at].uri)] = true

func count(at: int) -> int:
	if at < 0 or at >= photo.queue.size(): return 0
	return 1 if single(at) or at + 1 >= photo.queue.size() or single(at + 1) or _starts.has(at + 1) else 2

func target(direction: int) -> int:
	var at: int = photo.pending_index if photo.pending_index >= 0 else photo.index
	return target_from(at, direction)

func target_from(at: int, direction: int) -> int:
	if direction > 0: return at + count(at)
	if at <= 0: return -1
	return at - 1 if at == 1 or count(at - 2) == 1 else at - 2

func cancel() -> void:
	first.clear()
	if first_request > 0 and first_request != photo._display_request: photo._release_photo(first_request, true)
	first_request = 0
	if not transfer.is_empty():
		remove_file(str(transfer.path)); transfer = {}

func reset() -> void:
	cancel(); single_pages.clear(); set_source_layout(-1, false)

func reload() -> void:
	if not active(): set_source_layout(-1, false)
	var at: int = photo.pending_index if photo.pending_index >= 0 else photo.index
	if at < 0: return
	photo._release_full_photo(true, false) # Pairing changes can reuse the original page files.
	# Reloading the same index is not a turn backwards. Keep prefetch moving in reading order.
	photo._select(at, photo._navigation_direction)

func toggle_single() -> void:
	if not active() or photo.loading or photo.index < 0: return
	var uri: String = photo.queue[photo.index].uri
	single_pages[uri] = not single(photo.index)
	_starts.clear()
	reload()

func shift(direction: int) -> void:
	if not active(): return
	var at: int = photo.pending_index if photo.pending_index >= 0 else photo.index
	if at + direction < 0 or at + direction >= photo.queue.size(): return
	_starts.clear()
	photo.select_image(at + direction, direction)

## Called before accepting a decoded source. Never request both pages concurrently:
## Android's foreground photo bridge has one current request.
func prepare(result: Dictionary, job: Dictionary) -> bool:
	if not active() or result.has("error"):
		cancel(); return false
	if result.get("magazine_registered", false): return false
	if result.get("wide_second", false):
		note_wide(int(job.index) + 1)
		if _back_pair:
			photo._select(int(job.index) + 1, -1)
		else:
			_show_first(job)
		return true
	if result.get("magazine", false):
		cancel()
		if not job.has("magazine_path"):
			remember_spread(result)
			return false
		# Native depth and person masks must read the entire joined spread, never page two.
		var registered_job := job.duplicate(); registered_job.erase("magazine_first")
		transfer = {"result":result, "job":registered_job, "path":job.magazine_path}
		photo._request = photo.platform.open_photo("file://" + str(job.magazine_path)) if FileAccess.file_exists(job.magazine_path) else 0
		register_pages(photo.platform, photo._request, result)
		photo._release_photo(int(job.id))
		transfer["id"] = photo._request
		if photo._request <= 0: ready(photo._request, {"state":"error"})
		return true
	var at := int(job.index)
	if source_layout < 0:
		var mode: Dictionary = photo._resolved_mode(at, result.info)
		set_source_layout((2 if mode.top_bottom else 1) if mode.stereo_sbs else 0, mode.swap_eyes)
	if wide(result.image.get_width(), result.image.get_height(), source_layout) and check_width(at):
		note_wide(at)
		# Opening in the middle of an unread volume, the nearer page comes first.
		if _back_pair:
			photo._select(at + 1, -1)
			return true
	if count(at) == 1: return false
	first = result
	first_request = int(job.id)
	var uri := str(photo.queue[int(job.index) + 1].uri)
	photo._request = photo.platform.open_photo(uri) if photo.platform else -int(job.id)
	if photo._request <= 0 and photo.platform:
		photo.loading = false; photo.error = "Image unavailable"; photo._restore_display(); cancel(); photo.changed.emit()
	elif not photo.platform:
		photo._on_ready(photo._request, JSON.stringify({"state": "ready", "path": preload("res://scripts/media_uri.gd").decode_path(uri.trim_prefix("file://"))}))
	return true

func _show_first(job: Dictionary) -> void:
	# The second request became current on Android. Restore the original lease for depth and OCR.
	var at := int(job.index)
	if photo.platform and (not photo.Methods.supports(photo.platform, "activate_photo") or not photo.reading_render.activate(first_request, at)):
		photo._select(at, int(job.direction))
		return
	photo._release_photo(int(job.id))
	var page := first
	first = {}
	photo._request = first_request
	first_request = 0
	photo._prepare_display(page, {"id":photo._request, "serial":job.serial, "index":at, "info":page.info, "direction":job.direction})

func prepare_pair(job: Dictionary, page: Dictionary) -> void:
	job["magazine_first"] = page.duplicate() # Cancellation must not clear the worker's source snapshot.
	job["magazine_rtl"] = right_to_left
	job["magazine_layout"] = source_layout
	job["check_wide_second"] = job.has("index") and check_width(int(job.index) + 1)

func decorate(job: Dictionary) -> void:
	if first.is_empty(): return
	prepare_pair(job, first)
	if photo.Methods.supports(photo.platform, "prepare_photo_3d") or photo.Methods.supports(photo.platform, "prepare_photo_depth"):
		DirAccess.make_dir_recursive_absolute(cache_directory)
		job["magazine_path"] = cache_directory.path_join("spread-%d-%d-%d.t3di" % [Time.get_ticks_usec(), photo.get_instance_id(), photo._serial])

func ready(id: int, info: Variant) -> bool:
	if transfer.is_empty() or id != int(transfer.id): return false
	if info is Dictionary and info.get("state") == "metadata": return true
	var pending := transfer; transfer = {}
	remove_file(str(pending.path)) # PhotoBridge owns its own source copy after ready.
	if int(pending.job.serial) != photo._serial or not active(): return true
	var result: Dictionary = pending.result
	if info is Dictionary and info.get("state") == "ready":
		result.info = info.duplicate()
		result.info["panorama"] = false
		result.info["native_stereo"] = false
		pending.job.id = id
	else:
		# The readable spread still works if native registration fails.
		result["depth_failed"] = true; pending.job.id = 0
		result.info["magazine_unregistered"] = true
		if id > 0: photo._release_photo(id, true)
		photo._request = 0
	remember_spread(result)
	photo._prepare_display(result, pending.job)
	return true

## The registered file already contains BOTH pages. Its info survives colour eviction
## and layer-backed recapture, even when the decoded result and its flags are gone.
static func remember_spread(result: Dictionary) -> void:
	result["magazine_registered"] = true
	result.info["spread_layout"] = {"magazine":true, "magazine_registered":true,
		"comic_rects":result.comic_rects, "source_info":result.source_info}

static func restore_spread(result: Dictionary) -> void:
	if result.info.has("spread_layout"):
		result.merge(result.info.spread_layout, true)

func cleanup_job(job: Dictionary) -> void:
	var path := str(job.get("magazine_path", ""))
	for entry in photo._prefetched.values():
		if path == str(entry.get("spread_path", "")): return
	if not path.is_empty() and path != str(transfer.get("path", "")): remove_file(path)

## 3D treats a registered spread's two pages apart: own depth, own warp, nothing across the seam.
static func register_pages(platform: Object, id: int, result: Dictionary) -> void:
	var rects: Array = result.get("comic_rects", [])
	if id > 0 and rects.size() == 2 and preload("res://scripts/platform_methods.gd").supports(platform, "set_photo_pages"):
		platform.set_photo_pages(id, float(rects[0].size.x))

static func remove_file(path: String) -> void:
	if not path.is_empty() and FileAccess.file_exists(path): DirAccess.remove_absolute(path)

## Native depth/stereo read the joined spread as raw RGBA rows. Encoding it as PNG/JPEG cost
## 0.5 s for a 3.6 MP spread on Quest 3 (seconds for PDF spreads), and Android decoded it twice more.
static func save_raw(image: Image, path: String) -> bool:
	return preload("res://scripts/raw_image.gd").write(image, path)

## Equal-height pages with no crop or gap. Bound the finished spread to 8192 x 4096.
static func compose(left: Image, right: Image, rtl: bool, layout: int = 0) -> Image:
	var ratio := float(left.get_width()) / left.get_height() + float(right.get_width()) / right.get_height()
	var columns := 2 if layout == 1 else 1
	var rows := 2 if layout == 2 else 1
	var limit := 8192.0 / ratio
	var height := mini(4096, mini(maxi(left.get_height(), right.get_height()), int(limit)))
	height = maxi(1, height / rows) * rows
	# Callers must supply worker-owned Image objects, never a cache-owned first page.
	# Consume those private images without another two full-size copies here.
	var pages: Array[Image] = [left, right]
	for page in pages:
		page.clear_mipmaps()
		page.convert(Image.FORMAT_RGBA8)
		# Round in eye pixels so both eyes have exactly the same page seam.
		var span := int(page.get_width() * minf(height, limit) / page.get_height() / columns)
		var page_width := clampi(span, 1, 8192 / columns - 1) * columns
		if page_width != page.get_width() or height != page.get_height():
			page.resize(page_width, height, Image.INTERPOLATE_CUBIC)
	if rtl: pages.reverse()
	var joined := Image.create(pages[0].get_width() + pages[1].get_width(), height, false, Image.FORMAT_RGBA8)
	# The shader and OpenXR layer split the finished texture in half. Pack SBS as
	# [A-left B-left | A-right B-right]. TB already lines up when placed side by side.
	var x := 0
	for eye in columns:
		for page in pages:
			var span := page.get_width() / columns
			joined.blit_rect(page, Rect2i(eye * span, 0, span, height), Vector2i(x, 0))
			x += span
	return joined
