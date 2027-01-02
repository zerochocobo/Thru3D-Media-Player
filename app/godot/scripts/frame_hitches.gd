extends RefCounted
## JGD275KN: "the panel flashes, the picture jerks". frame_budget.gd reports a low average over ten seconds, and
## its frames were fine on average: single ones took 50 to 250 ms, most of them on turning a page, some with no
## cause in the log. Each such frame is recorded with the page it fell on and where its time went, a few a
## minute, and the minute is summed up. A minute without one says nothing. Numbers and page names only.

const HITCH_USEC := 50000
## Longer than this is a pause of the whole app (headset off, system panel), not a frame.
const PAUSE_USEC := 1000000
const MINUTE_USEC := 60000000
const PER_MINUTE := 8

## Microseconds the app's own pieces of work took since the last frame was looked at.
static var work := {}
static func spent(what: String, started: int) -> void:
	work[what] = int(work.get(what, 0)) + Time.get_ticks_usec() - started

var _last := 0
var _frame_at := 0 # the nodes' own work begins
var _draw_at := 0 # drawing begins
var _drawn_at := 0 # and is handed over; until the next frame begins the app waits for the headset
var _repaints := 0
var _minute_at := 0
var _minute := _fresh()

static func _fresh() -> Dictionary:
	return {"count": 0, "over_100_ms": 0, "worst_ms": 0, "pages": {}}

func listen(tree: SceneTree) -> void:
	# Methods, not lambdas: the rendering server outlives this object, and only a method's connection ends with it.
	tree.process_frame.connect(_frame_begins)
	RenderingServer.frame_pre_draw.connect(_drawing_begins)
	RenderingServer.frame_post_draw.connect(_drawing_ends)

func _frame_begins() -> void: _frame_at = Time.get_ticks_usec()
func _drawing_begins() -> void: _draw_at = Time.get_ticks_usec()
func _drawing_ends() -> void: _drawn_at = Time.get_ticks_usec()

## One call per frame, always at the same place in it. watched: the picture is before the viewer and nothing is
## being loaded for the start. repaints: menu layers drawn so far. page is asked only when there is something
## to say. Returns [event, details] pairs to record.
func tick(now: int, watched: bool, repaints: int, page: Callable) -> Array:
	var events := []
	var before := _last
	var took := now - before
	var painted := repaints - _repaints
	var done := work
	_last = now; _repaints = repaints
	if not done.is_empty(): work = {}
	if _minute_at == 0 or took >= PAUSE_USEC: _minute_at = now if _minute_at == 0 else _minute_at + took
	if before > 0 and watched and took >= HITCH_USEC and took < PAUSE_USEC:
		var hitch := {"ms": took / 1000}
		if before <= _draw_at and _draw_at <= _drawn_at and _drawn_at <= _frame_at and _frame_at <= now:
			hitch.merge({"process_ms": (_draw_at - before + now - _frame_at) / 1000, "draw_ms": (_drawn_at - _draw_at) / 1000,
				"wait_ms": (_frame_at - _drawn_at) / 1000})
		for what in done: hitch[what + "_ms"] = int(done[what]) / 1000
		hitch["repaints"] = painted
		hitch.merge(page.call())
		_minute.count += 1
		_minute.over_100_ms += int(took >= 100000)
		_minute.worst_ms = maxi(_minute.worst_ms, hitch.ms)
		var name := str(hitch.get("menu", ""))
		_minute.pages[name] = int(_minute.pages.get(name, 0)) + 1
		if _minute.count <= PER_MINUTE: events.append(["frame_hitch", hitch])
	if now - _minute_at >= MINUTE_USEC:
		if _minute.count > 0: events.append(["frame_hitches", _minute])
		_minute = _fresh(); _minute_at = now
	return events
