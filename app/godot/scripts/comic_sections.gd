extends RefCounted
## The words on a comic strip or on the pages around the reader, for photo_comic_reader.gd. The recogniser takes
## 1600 pixels at most, so a long page is read in sections, the one nearest to where the reader looks first.
## Neighbouring sections share a stretch, and those of a strip reach into the pages before and after, because one
## picture often ends in the middle of a bubble. What two sections both found is kept once.
const Methods := preload("res://scripts/platform_methods.gd")
const Pages := preload("res://scripts/comic_pages.gd")
const Notes := preload("res://scripts/comic_wrap_notes.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const LONGEST := 1600     # pixels of a section, the recogniser's limit
const SHARED := 500       # of two neighbours: a bubble no higher lies whole in one of them
const STRIP_ACROSS := 1000
const SHEET_ACROSS := 1130 # an ordinary page is 1600 high then, as in the single layout
const STRIP_SQUEEZE := 0.88 # a page a little too long is made smaller instead of read twice
const SHEET_SQUEEZE := 0.64
const EDGE := 90.0        # pixels: a bubble this near to a cut may lack a line
const SLOTS := 32         # ComicSpeechRouting.SECTIONS
const SPARE := 0.6        # window heights beyond the window that are read as well
const AHEAD_VOICES := 4   # bubbles whose speech is prepared before they are pointed at
const LOST_MS := 30000    # without an answer: the player was in the background meanwhile, for one

var reader: RefCounted
var photo: Node3D
var wrap: Node3D
var notes: RefCounted
var known := {}           # key -> {slot, uri, at, index, count, long, from, to, cut_from, cut_to, region, state, serial, blocks, page_size}
var live := []            # what is shown and read: {key, slot, block, at, rect and balloon: of its page 0..1}
var _plans := {}          # uri -> {across, along, long, before, after, spans}
var _begun := false
var _serial := 0
var _thread: Thread
var _job := {}
var _waiting := ""        # key of the section the recogniser has
var _failed := {}         # key -> how often its pixels could not be had
var _look_at := 0
var _more := false        # sections in the window still to be read
var _queued := {}
var _voices_at := 0
var _asked_at := 0
var _restarts := 0

func _init(owner: RefCounted) -> void:
	reader = owner; photo = owner.photo; wrap = photo.wrap
	notes = Notes.new(photo)

static func supported(platform: Object) -> bool:
	return Methods.supports(platform, "comic_reader_sections") and Methods.supports(platform, "comic_reader_forget")

func reset() -> void:
	known.clear(); live.clear(); _plans.clear(); _failed.clear(); _queued.clear()
	_begun = false; _waiting = ""; _more = false; _look_at = 0; _restarts = 0
	wrap.pages.least = 0
	notes.settle([])

func close() -> void:
	reset(); notes.shut()
	if _thread: _thread.wait_to_finish(); _thread = null
	_job = {}

# --- Cutting ---

## Where the sections of a page [long] pixels long begin and end, in its pixels. It may reach [before] and [after] beyond.
static func plan(long: float, before: float, after: float, squeeze: float) -> Array:
	var whole := before + long + after
	if whole <= LONGEST / squeeze: return [Vector2(-before, long + after)]
	var count := maxi(2, ceili((whole - SHARED) / float(LONGEST - SHARED)))
	var stride := (whole - LONGEST) / (count - 1)
	return range(count).map(func(index): return Vector2(index * stride - before, index * stride - before + LONGEST))

func _plan(at: int, uri: String, entry: Dictionary) -> Dictionary:
	if _plans.has(uri): return _plans[uri]
	var size: Vector2 = entry.source; var native := Vector2(entry.native)
	var strip: bool = wrap.strip()
	var along := 1 if strip or size.y >= size.x else 0 # down the page, or across a wide one
	var across := minf(native[1 - along], (1600.0 if size.x > size.y * 1.1 else float(STRIP_ACROSS)) if strip else float(SHEET_ACROSS))
	var long := size[along] / size[1 - along] * across
	var before := SHARED * 0.5 if strip and at > 0 else 0.0
	var after := SHARED * 0.5 if strip and at + 1 < photo.queue.size() else 0.0
	_plans[uri] = {"across": across, "along": along, "long": long, "spans": plan(long, before, after, STRIP_SQUEEZE if strip else SHEET_SQUEEZE)}
	return _plans[uri]

func _key(uri: String, index: int) -> String: return uri + "#" + str(index)

func _ready(at: int) -> Dictionary:
	if at < 0 or at >= photo.queue.size(): return {}
	var entry: Dictionary = wrap.pages.pages.get(str(photo.queue[at].uri), {})
	return entry if entry.get("state", "") == "ready" and entry.native.x > 0 else {}

## The section to be read next: {key, uri, at, index, count, span, plan}, or nothing.
func _next() -> Dictionary:
	var window: Vector2 = wrap._window(); var look: float = wrap._look() * wrap._k()
	var heading: float = wrap.heading()
	var best := {}; var nearest := INF; var kept := {}
	_more = false
	for cell in wrap._walk(window.x - SPARE, window.y + SPARE):
		var uri := str(photo.queue[cell.at].uri)
		if wrap.pages.failed(uri): continue
		var entry := _ready(cell.at)
		if entry.is_empty(): _more = true; continue
		var cut := _plan(cell.at, uri, entry)
		for index in cut.spans.size():
			var span: Vector2 = cut.spans[index]
			var low: float = cell.from; var high: float = cell.to
			if wrap.strip() or cut.along == 0:
				var unit: float = (cell.to - cell.from) / cut.long
				low = cell.from + span.x * unit; high = cell.from + span.y * unit
			if high < window.x - SPARE or low > window.y + SPARE: continue
			var apart := maxf(0.0, maxf(low - look, look - high)) + absf((low + high) * 0.5 - look) * 0.05
			if heading != 0.0 and ((low + high) * 0.5 - look) * heading < 0.0: apart += 1.0
			var key := _key(uri, index)
			kept[key] = apart
			if known.has(key) or int(_failed.get(key, 0)) > 1: continue
			if high > window.x and low < window.y: _more = true
			if apart >= nearest: continue
			# A picture not here yet that the section reaches into: it waits, others do not.
			if span.x < 0 and _missing(cell.at - 1): continue
			if span.y > cut.long and _missing(cell.at + 1): continue
			nearest = apart
			best = {"key": key, "uri": uri, "at": cell.at, "index": index, "count": cut.spans.size(), "span": span, "plan": cut, "apart": apart}
	if not best.is_empty() and known.size() >= SLOTS:
		var worst := ""; var furthest: float = best.apart
		for key in known:
			var apart: float = kept.get(key, INF)
			if apart > furthest and key != _waiting: furthest = apart; worst = key
		if worst.is_empty(): return {}
		_forget(worst)
	return best

func _missing(at: int) -> bool:
	return at >= 0 and at < photo.queue.size() and not wrap.pages.failed(str(photo.queue[at].uri)) and _ready(at).is_empty()

func _forget(key: String) -> void:
	reader.photo.platform.comic_reader_forget(reader.epoch, known[key].slot)
	known.erase(key)

func _slot() -> int:
	var used := {}
	for section in known.values(): used[section.slot] = true
	for slot in SLOTS:
		if not used.has(slot): return slot
	return -1

## The pixels to be taken, and the section they make.
func _order(next: Dictionary) -> void:
	var cut: Dictionary = next.plan; var strip: bool = wrap.strip()
	var from: float = next.span.x; var to: float = next.span.y
	var pieces := []
	for step in ([-1, 0, 1] if strip else [0]):
		var other: Dictionary = _ready(next.at + step)
		var long: float = other.source.y / other.source.x * cut.across if strip and not other.is_empty() else cut.long
		var start: float = -long if step < 0 else cut.long if step > 0 else 0.0
		var a := maxf(from, start); var b := minf(to, start + long)
		if step != 0 and (other.is_empty() or b - a < 8.0): # nothing there: the section ends with its page
			if step < 0: from = maxf(from, 0.0)
			else: to = minf(to, cut.long)
			continue
		if b <= a: continue
		if step < 0: from = a
		if step > 0: to = b
		pieces.append({"entry": other, "uri": str(photo.queue[next.at + step].uri), "a": (a - start) / long, "b": (b - start) / long, "from": a, "to": b})
	var scale := minf(1.0, LONGEST / (to - from))
	var size := Vector2i.ZERO
	size[cut.along] = clampi(roundi((to - from) * scale), 16, LONGEST); size[1 - cut.along] = clampi(roundi(cut.across * scale), 16, LONGEST)
	var parts := []
	for piece in pieces:
		var native: Vector2i = piece.entry.native
		var region := Rect2i(Vector2i.ZERO, native); var target := Rect2i(Vector2i.ZERO, size)
		region.position[cut.along] = clampi(floori(piece.a * native[cut.along]), 0, native[cut.along] - 1)
		region.size[cut.along] = clampi(ceili(piece.b * native[cut.along]), region.position[cut.along] + 1, native[cut.along]) - region.position[cut.along]
		target.position[cut.along] = clampi(roundi((piece.from - from) * scale), 0, size[cut.along] - 1)
		target.size[cut.along] = clampi(roundi((piece.to - from) * scale), target.position[cut.along] + 1, size[cut.along]) - target.position[cut.along]
		parts.append({"path": piece.entry.get("path", ""), "image": piece.entry.get("image"), "native": native, "region": region, "target": target})
	var region := Rect2(0, 0, 1, 1)
	region.position[cut.along] = from / cut.long; region.size[cut.along] = (to - from) / cut.long
	_serial += 1
	_job = {"key": next.key, "epoch": reader.epoch, "size": size, "uris": pieces.map(func(piece): return piece.uri),
		"paths": pieces.map(func(piece): return piece.entry.get("path", "")), "section": {"uri": next.uri, "at": next.at, "index": next.index, "count": next.count,
		"along": cut.along, "pixels": (to - from) * scale, "cut_from": from > 1.0 or from < -1.0, "cut_to": to < cut.long - 1.0 or to > cut.long + 1.0,
		"region": region, "state": "asked", "serial": _serial, "blocks": [], "page_size": [size.x, size.y]}}
	_thread = Thread.new()
	if _thread.start(_picture.bind(size, parts)) != OK: _thread = null; _job = {}

static func _picture(size: Vector2i, parts: Array) -> Variant:
	var whole := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	for part in parts:
		var piece: Image = Pages.crop(part.path, part.image, part.native, part.region)
		if piece == null or piece.is_empty(): return null
		piece.convert(Image.FORMAT_RGB8)
		if piece.get_size() != part.target.size:
			piece.resize(part.target.size.x, part.target.size.y, Image.INTERPOLATE_LANCZOS if part.target.size.y < piece.get_height() else Image.INTERPOLATE_BILINEAR)
		whole.blit_rect(piece, Rect2i(Vector2i.ZERO, part.target.size), part.target.position)
	return whole.get_data()

# --- Every frame ---

func tick(now: int) -> void:
	if not reader.active(): return
	var platform: Object = photo.platform
	if not reader.supported() or not supported(platform): reader.state = "unavailable"; return
	if not _begun:
		if wrap.pages.span == 0: return
		reader.configure()
		reader.epoch = maxi(reader.epoch, 1) # the first picture since the start: 0 is no document
		if not platform.comic_reader_sections(reader.epoch): reader.state = "unavailable"; return
		_begun = true; reader.state = "recognizing"
	wrap.pages.least = STRIP_ACROSS if wrap.strip() else LONGEST
	if _thread and not _thread.is_alive():
		var bytes: Variant = _thread.wait_to_finish(); _thread = null
		var job := _job; _job = {}
		if job.epoch == reader.epoch:
			var slot := _slot()
			if bytes is PackedByteArray and slot >= 0 and not known.has(job.key) \
					and platform.comic_reader_page(reader.epoch, slot, job.size.x, job.size.y, bytes):
				job.section.slot = slot; known[job.key] = job.section; _waiting = job.key; _asked_at = now
			# A page that has been let go of meanwhile is no fault of its pixels.
			elif job.uris.all(func(uri): return wrap.pages.pages.get(uri, {}).get("path", "") == job.paths[job.uris.find(uri)]):
				_failed[job.key] = int(_failed.get(job.key, 0)) + 1
	var status: Dictionary = reader.read_status(now)
	if status.has("pages"): _arrived(status.pages)
	if not _waiting.is_empty() and now - _asked_at > LOST_MS and _restarts < 3:
		var tries := _restarts + 1
		reader.clear(); _restarts = tries; return
	if now >= _look_at:
		_look_at = now + 100
		_check_places()
		if _thread == null and _waiting.is_empty():
			var next := _next()
			if not next.is_empty(): _order(next)
	var any: bool = live.size() > 0
	reader.state = "speech_error" if reader.speech_state == "error" else "ready" if any else "recognizing" if _more or not _waiting.is_empty() or _thread != null else "no_dialogue"
	if _restarts >= 3 and now - _asked_at > LOST_MS and not _waiting.is_empty(): reader.state = "unavailable"

func _arrived(list: Array) -> void:
	for page: Dictionary in list:
		for key in known:
			var section: Dictionary = known[key]
			if section.slot != int(page.get("page", -1)) or section.state != "asked": continue
			section.state = str(page.get("state", "error")); section.blocks = page.get("blocks", [])
			var size: Variant = page.get("page_size")
			if size is Array and size.size() == 2: section.page_size = size
			if key == _waiting: _waiting = ""; _restarts = 0
			if section.state != "ready": Log.record("comic_section_failed", {"index": section.index, "count": section.count})
	_publish()

## The queue may have been read afresh: a page is where its address is.
func _check_places() -> void:
	var moved := false
	for key in known.keys():
		var section: Dictionary = known[key]
		if section.at < photo.queue.size() and str(photo.queue[section.at].uri) == section.uri: continue
		if key == _waiting: continue
		_forget(key); moved = true
	for uri in _plans.keys():
		if not wrap.pages.pages.has(uri) and not known.values().any(func(section): return section.uri == uri): _plans.erase(uri)
	if moved: _publish()

# --- One of each ---

func _length(section: Dictionary) -> float:
	var size: Vector2 = wrap.size_of(section.at)
	return size.y / size.x if size.x > 0 else 1.0

## What of all sections is shown: [{key, slot, block, at, rect}]. Rects of a strip are compared along the whole of it.
func _publish() -> void:
	live.clear()
	var strip: bool = wrap.strip()
	var order := known.values().filter(func(section): return section.state == "ready")
	order.sort_custom(func(a, b): return a.at < b.at)
	var starts := {}; var lengths := {}; var place := 0.0; var last := -1
	for section in order:
		if starts.has(section.at): continue
		if last >= 0: place += lengths[last] + (0.0 if section.at == last + 1 else 100.0)
		starts[section.at] = place; lengths[section.at] = _length(section) if strip else 1.0
		last = section.at
	order.sort_custom(func(a, b): return a.serial < b.serial)
	var found := {} # by page: only the same page's and the next ones' can be the same bubble
	for section in order:
		if not found.has(section.at): found[section.at] = []
		var size := Vector2(section.page_size[0], section.page_size[1])
		if size.x <= 0 or size.y <= 0: continue
		for block: Dictionary in section.blocks:
			if not block.get("eligible", false): continue
			var bounds: Array = block.get("rect", block.get("hit_rect", []))
			if bounds.size() != 4: continue
			var hit: Array = block.get("hit_rect", bounds)
			var near: float = minf(bounds[section.along], hit[section.along]); var far: float = maxf(bounds[section.along + 2], hit[section.along + 2])
			var spare := minf(near if section.cut_from else INF, section.pixels - far if section.cut_to else INF)
			var rect := Rect2(section.region.position + Vector2(bounds[0], bounds[1]) / size * section.region.size, Vector2(bounds[2] - bounds[0], bounds[3] - bounds[1]) / size * section.region.size)
			var one := {"section": section, "block": block, "rect": rect, "spare": spare, "near": near, "far": far}
			one.wide = Rect2(rect.position.x, starts[section.at] + rect.position.y * lengths[section.at], rect.size.x, rect.size.y * lengths[section.at])
			one.balloon = Rect2(section.region.position + Vector2(hit[0], hit[1]) / size * section.region.size, Vector2(hit[2] - hit[0], hit[3] - hit[1]) / size * section.region.size)
			var twins := []; var better := false
			for at in ([section.at - 1, section.at, section.at + 1] if strip else [section.at]):
				for other in found.get(at, []):
					if other.section.serial == section.serial or not one.wide.intersects(other.wide) or not same(one.wide, other.wide): continue
					twins.append(other)
					better = better or other.spare >= EDGE or (spare < EDGE and other.wide.get_area() >= one.wide.get_area())
			if better: continue
			for other in twins: found[other.section.at].erase(other)
			found[section.at].append(one)
	for one in found.values().reduce(func(all, some): return all + some, []):
		var section: Dictionary = one.section
		# Too near to a cut, and the neighbour that has it whole is still to be read.
		if one.spare < EDGE and _unread_beside(section, -1 if section.cut_from and one.near <= one.spare else 1): continue
		var at: int = section.at; var rect: Rect2 = one.rect; var balloon: Rect2 = one.balloon
		if strip: # a bubble found beyond the page's end belongs to the page it is on
			var length: float = lengths[at]; var middle: float = rect.get_center().y
			var other := at - 1 if middle < 0.0 else at + 1 if middle >= 1.0 else at
			var size: Vector2 = wrap.size_of(other)
			if other != at and size.x > 0:
				var own := size.y / size.x
				var moved := func(from: Rect2) -> Rect2:
					return Rect2(from.position.x, (from.position.y * length + (own if other < at else -length)) / own, from.size.x, from.size.y * length / own)
				rect = moved.call(rect); balloon = moved.call(balloon); at = other
		live.append({"key": "%d:%d" % [section.slot, one.block.id], "slot": section.slot, "block": one.block, "at": at, "rect": rect, "balloon": balloon})
	reader.pages = []
	var regions := []; regions.resize(SLOTS); regions.fill(Rect2())
	var shown := {}
	for one in live: shown[one.key] = true
	var look: float = wrap._look() * wrap._k() if wrap.active() and wrap._count() > 0 else 0.0
	var apart := {}
	for section in order: apart[section.slot] = absf((section.at + section.region.get_center().y - wrap._page - wrap._part) if strip else wrap._center_of(section.at) - look) if wrap.active() and wrap._count() > 0 else 0.0
	order.sort_custom(func(a, b): return apart[a.slot] < apart[b.slot])
	for section in order:
		regions[section.slot] = section.region
		reader.pages.append({"page": section.slot, "page_size": section.page_size, "state": "ready",
			"blocks": section.blocks.filter(func(block): return not block.get("eligible", false) or shown.has("%d:%d" % [section.slot, block.id]))})
	reader.rects = regions
	notes.settle(live)
	reader.translation.observe(reader.pages, reader.rects, reader.epoch)

## Most of the smaller one lies in the other.
static func same(a: Rect2, b: Rect2) -> bool:
	return a.intersection(b).get_area() > 0.5 * minf(a.get_area(), b.get_area())

func _unread_beside(section: Dictionary, side: int) -> bool:
	var index: int = section.index + side
	if index >= 0 and index < section.count: return not _settled(_key(section.uri, index))
	var at: int = section.at + side
	if not wrap.strip() or at < 0 or at >= photo.queue.size(): return false
	var uri := str(photo.queue[at].uri)
	if wrap.pages.failed(uri): return false
	if not _plans.has(uri): return true
	return not _settled(_key(uri, 0 if side > 0 else _plans[uri].spans.size() - 1))

func _settled(key: String) -> bool: return known.get(key, {}).get("state", "asked") != "asked" or int(_failed.get(key, 0)) > 1

# --- Pointing and speech ---

## The bubble a ray ends on: as photo_comic_reader.gd hit(), with the address of its page.
func hit(origin: Vector3, direction: Vector3) -> Dictionary:
	var place: Dictionary = wrap.place_at(origin, direction)
	if place.is_empty(): return {}
	var fallback := {}
	for page: Dictionary in reader.pages:
		var section: Dictionary = _of_slot(page.page)
		if section.is_empty(): continue
		var uv: Vector2 = place.uv
		if section.at != place.at:
			if not wrap.strip() or absi(section.at - place.at) != 1: continue
			var here: Vector2 = wrap.size_of(place.at); var there: Vector2 = wrap.size_of(section.at)
			if here.x <= 0 or there.x <= 0: continue
			var length := here.y / here.x; var own := there.y / there.x
			uv.y = (uv.y * length + (own if place.at > section.at else -length)) / own
		var target: Dictionary = reader.hit([page.merged({"page": 0}, true)], [section.region], uv)
		if target.is_empty(): continue
		target.page = page.page; target.key = "%d:%d" % [page.page, target.id]
		for one in live:
			if one.key != target.key: continue
			target.at = one.at; target.rect = one.balloon
			if one.block.get("geometry_verified", one.block.get("verified", true)): return target
			if fallback.is_empty(): fallback = target
	return fallback

func _of_slot(slot: int) -> Dictionary:
	for section in known.values():
		if section.slot == slot: return section
	return {}

## At rest, the voice prepares the bubbles nearest to where the reader looks.
func prepare_speech(still: bool, now: int) -> void:
	if not still or now < _voices_at: return
	_voices_at = now + 200
	if not reader.reads() or live.is_empty() or not Methods.supports(photo.platform, "comic_reader_queue"): return
	var identity: String = reader._configured + "/" + reader._speech_mode
	if _queued.get("", "") != identity: _queued = {"": identity}
	var window: Vector2 = wrap._window(); var look: float = wrap._look() * wrap._k()
	var near := []
	for cell in wrap._walk(window.x, window.y):
		for one in live:
			if one.at != cell.at: continue
			var middle: Vector2 = one.rect.get_center()
			near.append([absf((cell.from + (cell.to - cell.from) * (middle.y if wrap.strip() else middle.x)) - look) + (0.0 if wrap.strip() else middle.y * 0.2), one])
	near.sort_custom(func(a, b): return a[0] < b[0])
	for item in near.slice(0, AHEAD_VOICES):
		var one: Dictionary = item[1]
		if reader.translation.enabled and not reader._speech_ready.has(one.key): continue
		var name: String = one.key + str(one.block.get("text", "")).md5_text()
		if _queued.has(name): continue
		if photo.platform.comic_reader_queue(reader.epoch, one.slot, int(one.block.id)): _queued[name] = true
