extends RefCounted
## The pages of comic_wrap.gd: fetches them one after another, nearest first, and keeps only the parts near the
## window as pictures. A page may be far longer than a texture (800x20000), so it is never held whole when its
## pixels lie in a file. All decoding, scaling and joining runs on one thread of its own.
const Arc := preload("res://scripts/comic_arc.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const PART := 2048    # pixels along one part
const EDGE := 8       # a part's picture reaches this far into its neighbours: filtering sees no join
const HEAD := 16      # a T3DI file's header: "T3DI", width, height, version

var photo: Node3D
var lying := false
var span := 0         # pixels across the window
var least := 0        # pixels across the words need to be recognised
var pages := {}       # uri -> page
var _asked := {}      # the one request under way: {uri, id, across, serial}
var _serial := 0
var _thread: Thread
var _job := {}
var _connected: Object

## {state: waiting|asked|ready|failed, source: Vector2 of the original picture, native: Vector2i of the pixels at hand,
##  path or image, lease, across, parts: {index: part}, made: the length and height the parts were made for,
##  fresh: parts for another size, version: how often they were replaced}
func page(uri: String) -> Dictionary:
	if not pages.has(uri): pages[uri] = {"state": "waiting", "source": Vector2.ZERO, "parts": {}, "made": Vector2i.ZERO, "fresh": {}, "lease": 0, "version": 0}
	return pages[uri]

func ready(uri: String) -> bool: return pages.get(uri, {}).get("state", "") == "ready" or not pages.get(uri, {}).get("parts", {}).is_empty()

func failed(uri: String) -> bool: return pages.get(uri, {}).get("state", "") == "failed" and pages[uri].parts.is_empty()

func retry(uri: String) -> void:
	if failed(uri): pages[uri].state = "waiting"

func clear() -> void:
	_cancel()
	for uri in pages.keys(): _drop(uri)

func close() -> void:
	clear()
	if _thread: _thread.wait_to_finish(); _thread = null
	_job = {}

## [wanted]: uris, the most urgent first. Whatever else is held goes.
func fetch(wanted: Array) -> void:
	for uri in pages.keys():
		if uri not in wanted: _drop(uri)
	if not _asked.is_empty(): return
	for uri in wanted:
		var entry := page(uri)
		# Enlarged a good deal since: again with more pixels, unless there are none left to have.
		var short: bool = entry.state == "ready" and maxi(span, least) > int(entry.across) * 1.25 and entry.source.x > entry.native.x * 1.05
		if entry.state != "waiting" and not short: continue
		_ask(uri, entry); return

func _ask(uri: String, entry: Dictionary) -> void:
	_serial += 1
	if entry.state == "waiting": entry.state = "asked"
	var across := clampi(roundi(maxi(span, least) * maxf(1.0, float(entry.get("tall", 1.0)))), 64, 4096)
	_asked = {"uri": uri, "id": 0, "across": across, "serial": _serial}
	var platform: Object = photo.platform
	if Methods.supports(platform, "open_comic_page"):
		if _connected != platform:
			_connected = platform; platform.connect("comic_page_ready", _native_ready)
		var id: int = platform.open_comic_page(uri, across, lying)
		if id <= 0: _answer({}); return
		_asked.id = id
	else: photo.load_comic_page(uri, across, lying, _arrived.bind(_serial))

func _native_ready(id: int, payload: String) -> void:
	var info: Variant = JSON.parse_string(payload)
	if id != int(_asked.get("id", 0)) or id == 0:
		if photo.platform: photo.platform.release_comic_page(id)
		return
	var result := {}
	if info is Dictionary and info.get("state") == "ready":
		result = {"path": str(info.path), "lease": id, "native": Vector2i(int(info.width), int(info.height)),
			"source": Vector2(float(info.source_width), float(info.source_height))}
	else: photo.platform.release_comic_page(id)
	_answer(result)

## A whole picture instead of a file: the PC and the desktop tests. null when it cannot be had.
## [source]: its own size, where it was shrunk while it was read.
func _arrived(image: Variant, source: Vector2, serial: int) -> void:
	if serial != int(_asked.get("serial", -1)): return
	_answer({"image": image, "native": image.get_size(), "source": source} if image is Image and not image.is_empty() else {})

func _answer(result: Dictionary) -> void:
	var asked := _asked; _asked = {}
	var entry: Dictionary = pages.get(asked.uri, {})
	if entry.is_empty() or result.is_empty() or result.native.x < 1 or result.native.y < 1:
		if result.has("lease"): photo.platform.release_comic_page(result.lease)
		if not entry.is_empty():
			if entry.state == "asked": entry.state = "failed"
			else: entry.across = asked.across # the pixels at hand stay
		return
	_release(entry)
	entry.erase("image"); entry.erase("path")
	entry.merge(result, true)
	entry.state = "ready"; entry.across = asked.across; entry.fresh = {}; entry.renew = true

func _cancel() -> void:
	if int(_asked.get("id", 0)) > 0 and photo.platform: photo.platform.cancel_comic_page(_asked.id); photo.platform.release_comic_page(_asked.id)
	if pages.get(_asked.get("uri", ""), {}).get("state", "") == "asked": pages[_asked.uri].state = "waiting"
	_asked = {}

func _release(entry: Dictionary) -> void:
	if int(entry.get("lease", 0)) > 0 and photo.platform: photo.platform.release_comic_page(entry.lease)
	entry.lease = 0

func _drop(uri: String) -> void:
	if _asked.get("uri", "") == uri: _cancel()
	_release(pages[uri]); pages.erase(uri)

# --- Parts ---

static func part_count(length: int) -> int: return ceili(length / float(PART))

## The parts of [uri], [length] pixels long and [tall] across, that [from, to) needs. True when they are all here.
## Parts made for another size stay on show until the new ones have replaced them all. The one nearest to [eye], the
## pixel being looked at, is read first: far down a long page each takes a while.
func hold(uri: String, length: int, tall: int, from: float, to: float, eye := 0.0) -> bool:
	var entry: Dictionary = pages.get(uri, {})
	if entry.get("state", "") != "ready" or length < 1: return false
	var made := Vector2i(length, tall)
	if entry.made != made or entry.get("renew", false):
		if entry.parts.is_empty(): entry.made = made; entry.renew = false
		elif entry.get("next", Vector2i.ZERO) != made: entry.next = made; entry.fresh = {}
	var first := clampi(floori(from / PART), 0, part_count(length) - 1); var last := clampi(floori((to - 0.001) / PART), 0, part_count(length) - 1)
	var changing: bool = entry.made != made or entry.get("renew", false)
	var parts: Dictionary = entry.fresh if changing else entry.parts
	for index in parts.keys():
		if index < first - 1 or index > last + 1: parts.erase(index)
	var missing := range(first, last + 1).filter(func(index): return not parts.has(index))
	if not missing.is_empty():
		var nearest: int = missing.reduce(func(a, b): return a if absf((a + 0.5) * PART - eye) <= absf((b + 0.5) * PART - eye) else b)
		_wants.append({"uri": uri, "index": nearest, "made": made, "entry": entry})
		return false
	if changing: entry.parts = entry.fresh; entry.fresh = {}; entry.made = made; entry.renew = false; entry.version += 1
	return true

var _wants := []   # parts asked for this frame, in the order asked
var _builds := []  # tiles asked for this frame

## A tile of [size] pixels made of [pieces]: {uri, at: content pixel of the page's start, length, across: pixels, from: top}.
func build(index: int, key: String, size: Vector2i, pieces: Array) -> void: _builds.append({"tile": index, "key": key, "size": size, "pieces": pieces})

## Returns finished tiles: {tile, key, image}.
func work() -> Array:
	var done := []
	if _thread and not _thread.is_alive():
		var result: Variant = _thread.wait_to_finish(); _thread = null
		if _job.has("tile"):
			done.append({"tile": _job.tile, "key": _job.key, "image": result})
			_builds = _builds.filter(func(other): return other.key != _job.key) # asked for before it was known to be done
		else:
			var entry: Dictionary = _job.entry
			var parts: Dictionary = entry.fresh if entry.made != _job.made or entry.get("renew", false) else entry.parts
			if pages.get(_job.uri, {}) == entry and (entry.made == _job.made or entry.get("next", Vector2i.ZERO) == _job.made):
				if result is Image: parts[_job.index] = _job.shape.merged({"image": result})
				else: entry.state = "failed"
		_job = {}
	if _thread == null and (not _wants.is_empty() or not _builds.is_empty()):
		var tile: bool = _wants.is_empty()
		_job = _builds[0] if tile else _wants[0]
		var work: Callable
		if tile:
			for piece in _job.pieces: # copies: the thread must not read what the frame writes
				piece.parts = pages[piece.uri].parts.values().map(func(part): return {"image": part.image, "from": part.from, "to": part.to, "first": part.first})
			work = _join.bind(_job.tile, _job.size, _job.pieces, lying)
		else:
			_job.shape = shape(_job.index, _job.made.x)
			work = _read.bind(_job.entry.get("path", ""), _job.entry.get("image"), _job.entry.native, _job.made, _job.shape, lying)
		_thread = Thread.new()
		if _thread.start(work) != OK: _thread = null; _job = {}
	_wants.clear(); _builds.clear()
	return done

func busy() -> bool: return _thread != null or not _asked.is_empty()

## Which pixels of a page part [index] shows, [from, to), and which its picture holds.
static func shape(index: int, length: int) -> Dictionary:
	var from := index * PART; var to := mini(length, from + PART)
	return {"from": from, "to": to, "first": maxi(0, from - EDGE), "last": mini(length, to + EDGE), "length": length, "texture": null, "used": 0}

## [region] of a page's own pixels, from its file or from the whole picture. null when they are gone.
static func crop(path: String, whole: Variant, native: Vector2i, region: Rect2i) -> Image:
	var picture: Image
	if whole is Image: picture = whole.get_region(region)
	else:
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null or file.get_buffer(4).get_string_from_ascii() != "T3DI" or file.get_32() != native.x or file.get_32() != native.y: return null
		var row := native.x * 4
		file.seek(HEAD + region.position.y * row)
		var bytes := file.get_buffer(region.size.y * row)
		if bytes.size() != region.size.y * row: return null
		picture = Image.create_from_data(native.x, region.size.y, false, Image.FORMAT_RGBA8, bytes)
		if region.size.x != native.x: picture = picture.get_region(Rect2i(region.position.x, 0, region.size.x, region.size.y))
	if picture == null or picture.is_empty(): return null
	if picture.has_mipmaps(): picture.clear_mipmaps()
	if picture.get_format() != Image.FORMAT_RGBA8: picture.convert(Image.FORMAT_RGBA8)
	return picture

## One part, exactly as many pixels as it takes in the content.
static func _read(path: String, whole: Variant, native: Vector2i, made: Vector2i, part: Dictionary, lying: bool) -> Variant:
	var along := native.y if lying else native.x; var across := native.x if lying else native.y
	var scale := made.x / float(along)
	var first := clampi(floori(part.first / scale), 0, along - 1); var last := clampi(ceili(part.last / scale), first + 1, along)
	var picture := crop(path, whole, native, Rect2i(0, first, across, last - first) if lying else Rect2i(first, 0, last - first, across))
	if picture == null: return null
	var length: int = part.last - part.first
	if made.x != along or made.y != across:
		var size := Vector2i(roundi((last - first) * scale), made.y)
		var wide := Vector2i(size.y, size.x) if lying else size
		var smaller := size.y < across
		picture.resize(maxi(1, wide.x), maxi(1, wide.y), Image.INTERPOLATE_LANCZOS if smaller else Image.INTERPOLATE_CUBIC)
		var skip := clampi(part.first - roundi(first * scale), 0, maxi(0, size.x - length))
		if skip > 0 or size.x != length:
			var exact := Image.create_empty(made.y if lying else length, length if lying else made.y, false, Image.FORMAT_RGBA8)
			exact.blit_rect(picture, Rect2i(0, skip, made.y, length) if lying else Rect2i(skip, 0, length, made.y), Vector2i.ZERO)
			picture = exact
	picture.generate_mipmaps()
	return picture

## Pages side by side as one opaque tile; a strip's comes out lying on its left side.
static func _join(tile: int, size: Vector2i, pieces: Array, lying: bool) -> Image:
	var image := Image.create_empty(size.y if lying else size.x, size.x if lying else size.y, false, Image.FORMAT_RGBA8)
	image.fill(Color.BLACK)
	var begin := tile * Arc.STEP - Arc.MARGIN
	for piece in pieces:
		for part in piece.parts:
			var picture: Image = part.image
			if picture.has_mipmaps(): picture = Image.create_from_data(picture.get_width(), picture.get_height(), false, Image.FORMAT_RGBA8,
				picture.get_data().slice(0, picture.get_width() * picture.get_height() * 4))
			var a := maxi(begin, piece.at + part.from); var b := mini(begin + size.x, piece.at + part.to)
			if b <= a: continue
			var skip: int = a - piece.at - part.first
			if lying: image.blit_rect(picture, Rect2i(0, skip, picture.get_width(), b - a), Vector2i(piece.top, a - begin))
			else: image.blit_rect(picture, Rect2i(skip, 0, b - a, picture.get_height()), Vector2i(a - begin, piece.top))
	if lying: image.rotate_90(COUNTERCLOCKWISE)
	return image
