extends Node3D
## Comic strip and wrap-around layouts of the picture viewer: a window on the inside of a cylinder around the
## reader. Reading slides the pages behind the window; adjusting changes the window. docs/design/COMIC_WRAP_20261230_CN.md
##
## Lengths are in [window heights] ("units"): 1 is the window across, whatever its size or distance. The place is
## a page and a part of it, never a sum over the book, so pages of unknown length elsewhere move nothing on show.
const Arc := preload("res://scripts/comic_arc.gd")
const Pages := preload("res://scripts/comic_pages.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
const Methods := preload("res://scripts/platform_methods.gd")
const Placement := preload("res://scripts/interface_move.gd")
const Log := preload("res://scripts/diagnostic_log.gd")
const I18n := preload("res://scripts/i18n.gd")
const STRIP := 5 # photo_gallery.gd Layout
const RING := 6
const MODES := {STRIP: "strip", RING: "ring"} # as the reading history has them
## Degrees from the reading direction; size is the window across. gap is a share of it.
const DEFAULTS := {
	STRIP: {"from": -30.0, "to": 60.0, "size": 32.0, "distance": 1.5, "gap": 0.0, "fit": "width",
		"speed": 1.0, "paged": false}, # the stick's speed as a factor of SPEED; a page at a time instead of sliding
	RING: {"from": -90.0, "to": 90.0, "size": 47.0, "distance": 3.0, "gap": 0.012, "fit": "height"}}
const PRESETS := {STRIP: [60, 90, 120, 180], RING: [90, 180, 270, 350]}
const SPANS := {STRIP: Vector2(30, 180), RING: Vector2(30, 350)}
const SIZES := {STRIP: Vector2(16, 60), RING: Vector2(24, 80)}
const DISTANCES := {STRIP: Vector2(1.2, 3.0), RING: Vector2(1.5, 6.0)}
const GAPS := Vector2(0.0, 0.06)
const SPEEDS := Vector2(0.5, 4.0)
const CELL := 0.7          # fit width: an ordinary page's width to the window's height
const SPREAD := 1.1        # wider than that to its height, a picture is two pages
const TALLEST := 2.0       # fit width: a page at most this many windows high
const LEAD := 12.0         # a strip's first picture starts this far above the eyes, its last ends as far below
## Kept low on purpose: a wall that fills the view and moves can make a reader ill.
const SPEED := 18.0        # degrees a second at full stick, or a page held
const FASTEST := 30.0      # let go while dragging
const STICK_DEAD := 0.2
const PUSH := 0.6
const HOLD_SECONDS := 0.45
const REPEAT_SECONDS := 0.8 # a strip read page by page, the stick held: time to see each page
const PAGE_SECONDS := 0.28
const SCREEN_SHARE := 0.9  # one screen of a strip keeps a tenth of the last
const DWELL_SECONDS := 2.0
const REST_SECONDS := 0.2
const TAP_DEGREES := 1.5   # further is a drag
const TAP_MIDDLE := {STRIP: 10.0, RING: 12.0}
const SETTLE_SECONDS := 0.6
const GRAB_DEGREES := 3.0  # how near a handle counts as on it
const UPLOAD_BYTES := 3 * 1024 * 1024
const SLOTS := [0, 4, 5, 6, 7, 2]
const PAPER := Color(0.11, 0.11, 0.12)
const ACCENT := Color(0.35, 0.72, 1.0)
const BEND := """
uniform vec2 arc; uniform vec2 rows; uniform float radius; uniform vec2 along; uniform vec2 across;
void vertex() {
	float angle = mix(arc.x, arc.y, UV.x);
	VERTEX = vec3(radius * sin(angle), mix(rows.x, rows.y, UV.y), -radius * cos(angle));
	NORMAL = vec3(-sin(angle), 0.0, cos(angle));
	UV = vec2(mix(along.x, along.y, UV.x), mix(across.x, across.y, UV.y));%s
}"""
const HOLE := """shader_type spatial;
render_mode unshaded, blend_mul, cull_disabled, depth_draw_%s, shadows_disabled, fog_disabled;%s
void fragment() { ALBEDO = vec3(0.0); ALPHA = 0.0; }"""
const PICTURE := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_%s, shadows_disabled, fog_disabled;
uniform sampler2D picture : source_color, filter_linear_mipmap_anisotropic, repeat_disable;
uniform bool lying; uniform float shown; uniform vec4 paper : source_color;%s
void fragment() { ALBEDO = mix(paper.rgb, texture(picture, lying ? UV.yx : UV).rgb, shown);%s }"""
# In a 3D scene a comic all around reaches into walls, floor and furniture. It is drawn over them, only what is within
# arm's reach, the hands above all, stays in front; then the depth is made the comic's own again, for what follows.
const REACH := 0.8
const OVER := """
	vec4 near = PROJECTION_MATRIX * vec4(0.0, 0.0, -min(%.2f, radius * 0.7), 1.0);
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION.z = near.z / near.w * POSITION.w;""" % REACH
const DEPTH := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_always, shadows_disabled, fog_disabled%s;%s
void fragment() { ALBEDO = vec3(0.0); ALPHA = 0.0; }"""

var photo: Node3D
var pages := Pages.new()
var mode := 0                # 0, STRIP or RING
var views := DEFAULTS.duplicate(true)
var zero := 0.0              # radians from straight ahead to the place being read
var anchor := Transform3D.IDENTITY
var placed := false
var covered := false         # a large menu is open: the comic waits behind it, not shown
var over_scene := false      # a 3D scene is around: nothing of it covers the comic
var focused := true          # the headset is worn and the player has the input
var menu_open := false       # looking at a panel is not reading the page behind it
var adjusting := false
var on_layer := false
var capture := {}            # {hand, kind, last, moved, held, ...}
var hover := {}              # hand -> handle
var pixels_per_degree := 27.0
var folders := {}            # hashed folder of ordinary pictures -> layout
var notes: RefCounted        # comic_wrap_notes.gd: the translations and frames on the pages, once there are any

var _wish := {}              # {at, part, end}: where a page of unknown size is to open once it is known
var _landed := {}            # the wish of a step that has just arrived
var _fresh_span := true
var _said_ms := 0
var _page := 0
var _part := 0.0             # of the page's own length, 0 its left or top end
var _uri := ""
var _speed := 0.0            # units a second
var _glide := {}             # {left, time, seconds}
var _stick := Vector2.ZERO
var _stick_used := false
var _push := {"side": 0, "time": 0.0}
var _rise := 0.0             # fit width: units a tall page is moved up
var _still := 0.0            # seconds since anything moved
var _faced := {"uri": "", "time": 0.0}
var _slid := false
var _told := Vector2.ZERO    # the size the open menu shows
var _before := {}
var _quiet := 0.0            # seconds the size has stayed as it is
var _shapes := {}            # uri -> Vector2, original pixels
var _starts := {}            # page -> content pixel of its left or top end, around an origin
var _canvas := 1.0           # fit width: the tiles' height in windows
var _tiles := {}             # tile -> {key, state, image, slot, row}
var _layer_failed := false
var _generation := -1
var _hole_sheet: ArrayMesh
var _sheet: ArrayMesh
var _shaders := {}           # name -> Shader
var _walls := {"hole": [], "picture": []}
var _labels := []
var _handles := {}
var _angle_labels := []
var _frame_index := 0

func _init() -> void:
	var bend := BEND % ""
	for one in [["hole", HOLE % ["always", bend]], ["picture", PICTURE % ["opaque", bend, ""]],
			["hole_over", HOLE % ["never", BEND % OVER]], ["picture_over", PICTURE % ["never", BEND % OVER, " ALPHA = 1.0;"]],
			["behind", DEPTH % ["", bend]], ["before", DEPTH % [", depth_test_inverted", bend]]]:
		_shaders[one[0]] = Shader.new(); _shaders[one[0]].code = one[1]

func _exit_tree() -> void:
	end(); pages.close()

func active() -> bool: return mode != 0
func strip() -> bool: return mode == STRIP
func by_page() -> bool: return strip() and view().paged
func view() -> Dictionary: return views.get(mode, views[STRIP])

# --- Opening and closing ---

## [part]: how far down page [at] of a strip reading stopped.
func begin(value: int, at: int, part: float = 0.0) -> void:
	if value not in MODES: return
	var fresh := mode != value
	mode = value
	pages.photo = photo; pages.lying = strip()
	if fresh:
		stop(); pages.clear(); _starts.clear(); _drop_tiles(); _shapes.clear(); pages.span = 0; _fresh_span = true; _rise = 0.0; _canvas = 1.0
		zero = 0.0; adjusting = false; _layer_failed = false
		recenter()
	visible = true
	jump(at, part)

func end() -> void:
	if mode == 0: return
	adjusting = false; stop()
	pages.clear(); _starts.clear(); _shapes.clear(); _drop_tiles()
	_hide_layer()
	_draw_none(); mode = 0; placed = false; visible = false

func stop() -> void:
	capture = {}; hover.clear(); _speed = 0.0; _glide = {}; _stick = Vector2.ZERO; _push = {"side": 0, "time": 0.0}; _landed = {}

## The arc in front of the reader again. Where it was let go of stays: size, distance, how much is above and below.
func recenter() -> void:
	placed = photo != null and is_instance_valid(photo.view_camera)
	var head: Transform3D = photo.view_camera.global_transform if placed else Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	if not head.is_finite() or absf(head.basis.determinant()) < 0.001: placed = false; return
	head.basis = head.basis.orthonormalized()
	# Sitting up, a glance at the floor must not tilt the ring. Lying down, ahead is where the face points.
	anchor = head if absf(head.basis.z.y) > 0.6 else Placement.menu_head(head)
	zero = 0.0
	_bound_zero()

# --- The book, seen from the left ---

func _count() -> int: return photo.queue.size()
func _entry(at: int) -> Dictionary: return photo.queue[at]
func _direction() -> int: return -1 if not strip() and photo.magazine.right_to_left else 1
func _beside(at: int, side: int) -> int:
	var next := at + side * _direction()
	return next if next >= 0 and next < _count() else -1

func _k() -> float: return 0.5 / tan(deg_to_rad(view().size) * 0.5) # units a radian
func _whole(units: float) -> float: return roundf(units * pages.span) / pages.span if pages.span > 0 else units # pixels
func _gap() -> float: return _whole(view().gap) if not strip() else 0.0
func _window() -> Vector2: return Vector2(deg_to_rad(view().from), deg_to_rad(view().to)) * _k()
func _height() -> float: return view().distance / _k() # metres
func _wide() -> bool: return mode == RING and view().fit == "width"

## A page's own pixels, zero until they are known.
func size_of(at: int) -> Vector2: return _shape(at) if at >= 0 and at < _count() else Vector2.ZERO

func _shape(at: int) -> Vector2:
	var uri := str(_entry(at).uri)
	if _shapes.has(uri): return _shapes[uri]
	var entry: Dictionary = pages.pages.get(uri, {})
	if not entry.is_empty() and entry.source.x > 0: _shapes[uri] = entry.source; return entry.source
	var info: Dictionary = _entry(at).get("photo_info", {})
	var size := Vector2(float(info.get("width", 0)), float(info.get("height", 0)))
	return size if size.x > 0 and size.y > 0 and not info.has("spread_layout") else Vector2.ZERO

## x: units along the arc, y: units across. Whole pixels, so that the layers and the eye buffers agree on every page.
func _extent(at: int) -> Vector2:
	var size := _raw_extent(at)
	return Vector2(maxf(_whole(size.x), 1.0 / maxf(pages.span, 1)), size.y)

func _length(at: int) -> int: return maxi(1, roundi(_extent(at).x * pages.span))

func _raw_extent(at: int) -> Vector2:
	var size := _shape(at)
	if size.x <= 0: size = Vector2(2, 3) if strip() else Vector2(CELL, 1) # until it is known
	if strip(): return Vector2(size.y / size.x, 1.0)
	if not _wide(): return Vector2(size.x / size.y, 1.0)
	var width := CELL * (2.0 if size.x > size.y * SPREAD else 1.0)
	var tall := width * size.y / size.x
	return Vector2(width, tall) if tall <= TALLEST else Vector2(TALLEST * size.x / size.y, TALLEST)

## The pages between two places, units from the one being read: [{at, from, to, tall}], left to right.
func _walk(low: float, high: float) -> Array:
	var result := []
	if _count() == 0: return result
	var gap := _gap(); var size := _extent(_page)
	var start := -_part * size.x
	var at := _page; var from := start
	while at >= 0:
		var extent := _extent(at)
		if at != _page: from -= extent.x + gap
		result.push_front({"at": at, "from": from, "to": from + extent.x, "tall": extent.y})
		if from - gap <= low or result.size() > 400: break
		at = _beside(at, -1)
	at = _beside(_page, 1); from = start + size.x + gap
	while at >= 0 and from < high and result.size() < 800:
		var extent := _extent(at)
		result.append({"at": at, "from": from, "to": from + extent.x, "tall": extent.y})
		from += extent.x + gap
		at = _beside(at, 1)
	return result

## Slides the pages by [units] to the left (upwards), and into the page then at the place being read.
func _move(units: float) -> void:
	if units == 0.0: return
	_part += units / _extent(_page).x
	for round in 1000:
		var size := _extent(_page).x; var gap := _gap()
		var side := 1 if _part * size > size + gap * 0.5 else -1 if _part * size < -gap * 0.5 else 0
		var next := _beside(_page, side) if side != 0 else -1
		if next < 0: break
		var over := _part * size
		var other := _extent(next).x
		_page = next
		_part = (over - size - gap) / other if side > 0 else (over + other + gap) / other
	_uri = str(_entry(_page).uri)

## The book's ends stop where they are read in comfort, not at the window's edge. True when it was held back.
func _clamp() -> bool:
	var lead := deg_to_rad(LEAD) * _k() if strip() else 0.001
	var cells := _walk(-lead, lead)
	if cells.is_empty(): return false
	var first: Dictionary = cells[0]; var last: Dictionary = cells[-1]
	var over := 0.0
	var window := _window()
	if strip():
		if _beside(first.at, -1) < 0: over = maxf(0.0, first.from + minf(lead, -window.x))
		if over == 0.0 and _beside(last.at, 1) < 0:
			# A book shorter than that stays at its beginning.
			var rest: Array = _walk(-lead * 2.0 - 0.001, 0.001)
			var short: float = minf(lead, window.y) - last.to
			if _beside(rest[0].at, -1) < 0: short = minf(short, maxf(0.0, -minf(lead, -window.x) - rest[0].from))
			over = -maxf(0.0, short)
	else:
		if _beside(first.at, -1) < 0: over = maxf(0.0, (first.from + first.to) * 0.5)
		if over == 0.0 and _beside(last.at, 1) < 0: over = minf(0.0, (last.from + last.to) * 0.5)
	if absf(over) < 0.000001: return false
	_move(over)
	return true

## Nothing moves, and has not for a moment: what the reader points at is meant.
func resting() -> bool: return capture.is_empty() and _glide.is_empty() and _speed == 0.0 and _still >= REST_SECONDS

## Which way the pages run on: 1 on to the right or down, -1 back, 0 not at all.
func heading() -> float:
	if not capture.is_empty(): return signf(capture.speed) if capture.kind == "slide" and capture.moved else 0.0
	return signf(_glide.left) if not _glide.is_empty() else signf(_speed)

## The page a ray ends on and where on it, 0 to 1 from its top left corner. {} beside the pages.
func place_at(origin: Vector3, direction: Vector3) -> Dictionary:
	var at: Variant = _aim(origin, direction) if active() and not covered and _count() > 0 else null
	if at == null or not _inside(at): return {}
	var cell := _page_at(at.x * _k())
	if cell.is_empty(): return {}
	var along: float = (at.x * _k() - cell.from) / (cell.to - cell.from); var up: float = at.y / _height()
	var uv := Vector2(up + 0.5, along) if strip() else Vector2(along, 0.5 - (up - _rise) / cell.tall)
	return {"at": cell.at, "uv": uv} if uv.y >= 0.0 and uv.y <= 1.0 else {}

func _center_of(at: int) -> float:
	var from := 0.0; var on := _page
	var offset := -_part * _extent(_page).x
	if at == _page: return offset + _extent(at).x * 0.5
	var side := signi(at - _page) * _direction()
	from = offset
	while on != at:
		var next := _beside(on, side)
		if next < 0: return 0.0
		from += (_extent(on).x + _gap()) if side > 0 else -(_extent(next).x + _gap())
		on = next
	return from + _extent(at).x * 0.5

func _page_at(units: float) -> Dictionary:
	for cell in _walk(minf(units, 0.0), maxf(units, 0.0) + 0.001):
		if units >= cell.from and units < cell.to: return cell
	return {}

# --- Turning pages ---

func jump(at: int, part: float = 0.0) -> bool:
	if at < 0 or at >= _count(): return false
	_glide = {}; _speed = 0.0; _rise = 0.0
	_open_at(at, part)
	_wish = {} if _known(at) else {"at": at, "part": part}
	_faced = {"uri": _uri, "time": 0.0}; _slid = true
	return true

func _open_at(at: int, part: float, end := false) -> void:
	_page = at; _uri = str(_entry(at).uri)
	_part = clampf(part, 0.0, 1.0) if strip() else 0.5
	if strip() and part <= 0.0:
		_move(_lead())
		if end: _move(_stops(_page_at(0.001 - _lead()))[-1])
	_clamp()

## How far above the eyes the top of a strip's page is read from.
func _lead() -> float: return minf(deg_to_rad(LEAD) * _k(), -_window().x)

## Where a strip's page is stopped at when it is read page by page, in units from here: its top where a book opens
## and, for one longer than the window, screen after screen down to its end.
func _stops(cell: Dictionary) -> Array:
	if cell.is_empty(): return [0.0]
	var room := _window().y + _lead()
	var over: float = cell.to - cell.from - room
	var more := ceili(over / (room * SCREEN_SHARE)) if over > 0.001 else 0
	return range(more + 1).map(func(index): return cell.from + _lead() + over * index / maxi(more, 1))

## The stop after or before [from]: {at, to}, {} at the book's ends. The same ones on the way on and back.
func _next_stop(from: float, way: int) -> Dictionary:
	var cell := _page_at(from - _lead() + way * 0.01)
	if cell.is_empty(): return {}
	var stops := _stops(cell).filter(func(stop): return (stop - from) * way > 0.005)
	if way < 0: return {} if stops.is_empty() else {"at": cell.at, "to": stops[-1]}
	var found := {"at": cell.at, "to": stops[0]} if not stops.is_empty() else {"at": _beside(cell.at, 1), "to": cell.to + _lead()}
	if found.at < 0: return {}
	# A short last page cannot come up that far: see _clamp().
	var below := minf(deg_to_rad(LEAD) * _k(), _window().y)
	var last: Dictionary = _walk(0.0, maxf(found.to, 0.0) + below)[-1]
	if _beside(last.at, 1) < 0: found.to = minf(found.to, last.to - below)
	return found if found.to - from > 0.005 else {}

## One page of a ring, one screen of a strip or one of its pages. [direction]: 1 is on in the book.
func step(direction: int) -> bool:
	if direction == 0 or _count() == 0 or covered: return false
	var left: float = _glide.get("left", 0.0)
	_speed = 0.0
	var way := signi(direction) * _direction()
	if by_page():
		var stop := _next_stop(left, way)
		if stop.is_empty(): return false
		_slide_by(stop.to)
		if not _known(stop.at): _glide.wish = {"at": stop.at, "part": 0.0, "end": way < 0}
		return true
	if strip():
		var window := _window()
		return _slide_by(left + way * (window.y - window.x) * SCREEN_SHARE)
	var cell := _page_at(left)
	var on: int = cell.get("at", _page)
	var centre := _center_of(on) - left
	# Stopped between two pages, a step first brings the one that is already half here.
	var target := on if way * centre > 0.02 else _beside(on, way)
	if target < 0: return false
	return _slide_by(_center_of(target))

func _slide_by(units: float) -> bool:
	_glide = {"left": units, "total": units, "time": 0.0, "seconds": PAGE_SECONDS}
	_still = 0.0; _slid = true
	return true

func can_step(direction: int) -> bool:
	if _count() == 0: return false
	if by_page(): return not _next_stop(_glide.get("left", 0.0), signi(direction)).is_empty()
	if _beside(_page, signi(direction) * _direction()) >= 0: return true
	if not strip(): return false
	var on := _part * _extent(_page).x; var lead := deg_to_rad(LEAD) * _k() + 0.01
	return _extent(_page).x - on > lead if direction > 0 else on > lead

## The stick of the hand that turns pages. True when it is used here.
func stick(value: Vector2) -> void:
	_stick = value; _stick_used = true

func wheel(steps: float) -> void:
	if covered or adjusting: return
	_speed = 0.0
	_slide_by(_glide.get("left", 0.0) + steps * _direction() * deg_to_rad(10.0) * _k())

## Where a ray ends on the pages; null beside them.
func ray_point(origin: Vector3, direction: Vector3) -> Variant:
	var at: Variant = _aim(origin, direction) if active() and not covered else null
	return Arc.point(_frame(), view().distance, zero + at.x, at.y) if at != null and _inside(at) else null

# --- Pointing ---

func _frame() -> Transform3D: return Arc.pose(anchor, strip(), 0.0)

## Radians from the place being read, and metres across. null beside the cylinder.
func _aim(origin: Vector3, direction: Vector3) -> Variant:
	if direction.is_zero_approx(): return null
	var at: Variant = Arc.hit(_frame(), view().distance, origin, direction)
	if at == null: return null
	return Vector2(wrapf(at.x - zero, -PI, PI), at.y)

func _inside(at: Vector2) -> bool:
	return at.x >= deg_to_rad(view().from) and at.x <= deg_to_rad(view().to) and absf(at.y) <= _height() * 0.5

## Where the handles are: {name: Vector2(radians from the place being read, metres across)}
func handle_places() -> Dictionary:
	var from := deg_to_rad(view().from); var to := deg_to_rad(view().to); var half := _height() * 0.5
	var places := {"from": Vector2(from, 0), "to": Vector2(to, 0), "corner0": Vector2(from, half), "corner1": Vector2(to, half),
		"corner2": Vector2(from, -half), "corner3": Vector2(to, -half)}
	# Beside the panel that is open meanwhile, not behind it.
	if not strip(): places.turn = Vector2(minf(to, deg_to_rad(28)), -half - view().distance * 0.08)
	elif to - from < PI - 0.02: places.turn = Vector2(0, half + view().distance * 0.08)
	return places

func _handle_at(at: Vector2) -> String:
	var best := ""; var nearest := deg_to_rad(GRAB_DEGREES)
	var places := handle_places()
	for name in places:
		var apart := Vector2(wrapf(at.x - places[name].x, -PI, PI), (at.y - places[name].y) / view().distance)
		if name in ["from", "to"] and absf(at.y) < _height() * 0.4: apart.y = 0.0 # anywhere along the edge
		if apart.length() < nearest: nearest = apart.length(); best = name
	return best

## [kind]: "slide" for a trigger or a pinch, "turn" for a grip. [held] says each frame whether it is still down;
## without it release() ends the drag. True when the press belongs to the comic.
func press(hand: String, origin: Vector3, direction: Vector3, kind: String = "slide", held := Callable()) -> bool:
	if not active() or covered or not capture.is_empty(): return false
	var at: Variant = _aim(origin, direction)
	if at == null: return false
	var name := _handle_at(at) if adjusting else ""
	if kind == "slide":
		if adjusting:
			if name.is_empty(): return false
			kind = name
		elif not _inside(at): return false
	elif not _inside(at) and name != "turn": return false
	_speed = 0.0; _glide = {}
	capture = {"hand": hand, "kind": kind, "last": at, "start": at, "moved": false, "held": held, "speed": 0.0, "time": 0.0,
		"part": _part, "angles": Vector2(view().from, view().to)}
	return true

func update_pointer(hand: String, origin: Vector3, direction: Vector3, tracked: bool = true) -> void:
	if not active(): return
	var at: Variant = _aim(origin, direction) if tracked and not covered else null
	if capture.get("hand", "") == hand:
		if at == null and not tracked: cancel(hand)
		elif at != null: capture.at = at
	if adjusting and at != null:
		hover[hand] = _handle_at(at)
		photo.gallery._show_pointer(hand, origin, {"point": Arc.point(_frame(), view().distance * 0.975, zero + at.x, at.y)})
	else: hover.erase(hand); photo.gallery.hide_pointer(hand)

## {"side": -1, 0 or 1} for a tap: which way from where the reader looks. {} when it was a drag or not ours.
func release(hand: String) -> Dictionary:
	if capture.get("hand", "") != hand: return {}
	var ended := capture; capture = {}
	if ended.kind != "slide": _changed(); return {"drag": true}
	if ended.moved:
		var top := deg_to_rad(FASTEST) * _k()
		_speed = clampf(ended.speed, -top, top)
		return {"drag": true}
	var away: float = wrapf(ended.start.x - _look(), -PI, PI)
	return {"side": 0 if absf(away) < deg_to_rad(TAP_MIDDLE[mode]) else int(signf(away))}

func cancel(hand: String = "") -> void:
	if hand.is_empty() or capture.get("hand", "") == hand: capture = {}

func has_capture() -> bool: return not capture.is_empty()

## The queue direction of a tap on that side.
func side_direction(side: int) -> int: return side * _direction()

## Radians from the place being read to where the head points; the place itself when it points elsewhere.
func _look() -> float:
	var at: Variant = _gaze()
	return at.x if at != null else 0.0

func _gaze() -> Variant:
	if photo == null or not is_instance_valid(photo.view_camera): return null
	var head: Transform3D = photo.view_camera.global_transform
	var at: Variant = _aim(head.origin, -head.basis.z)
	return at if at != null and _inside(Vector2(at.x, clampf(at.y, -_height() * 0.5, _height() * 0.5))) else null

func _drag(delta: float) -> void:
	if capture.held.is_valid() and not capture.held.call(): capture = {}; _changed(); return
	capture.time += delta
	if not capture.has("at"): return
	var at: Vector2 = capture.at
	var moved := Vector2(wrapf(at.x - capture.last.x, -PI, PI), at.y - capture.last.y)
	if not capture.moved:
		if Vector2(wrapf(at.x - capture.start.x, -PI, PI), (at.y - capture.start.y) / view().distance).length() < deg_to_rad(TAP_DEGREES): return
		capture.moved = true
	_still = 0.0
	match capture.kind:
		"slide":
			var units := -moved.x * _k()
			_move(units); _slid = true
			if _wide(): _lift(moved.y / _height())
			capture.speed = lerpf(capture.speed, units / maxf(delta, 0.001), 0.35)
			capture.last = at
		"turn":
			zero = zero + moved.x
			_bound_zero() # [last] is measured from [zero]: the same ray keeps the same place on the arc
		"from", "to":
			capture.angles[0 if capture.kind == "from" else 1] += rad_to_deg(moved.x)
			set_edge(capture.kind, capture.angles[0 if capture.kind == "from" else 1])
			capture.last = at
		_: # a corner
			set_size(rad_to_deg(2.0 * atan(absf(at.y) / view().distance)))
			capture.last = at

# --- The window ---

func _bound_zero() -> void:
	if strip(): zero = clampf(zero, -PI * 0.5 - deg_to_rad(view().from), PI * 0.5 - deg_to_rad(view().to))
	else: zero = wrapf(zero, -PI, PI)

func span() -> float: return view().to - view().from

## The other edge stays where it is.
func set_edge(name: String, degrees: float) -> void:
	if not is_finite(degrees): return
	var limits: Vector2 = SPANS[mode]; var value := view(); var at := rad_to_deg(zero)
	if name == "from":
		var low: float = value.to - limits.y
		if strip(): low = maxf(low, -90.0 - at)
		value.from = clampf(degrees, low, value.to - limits.x)
	else:
		var high: float = value.from + limits.y
		if strip(): high = minf(high, 90.0 - at)
		value.to = clampf(degrees, value.from + limits.x, high)
	_still = 0.0

func set_preset(degrees: float) -> void:
	var share := 1.0 / 3.0 if strip() and degrees < 179.0 else 0.5
	view().from = -degrees * share; view().to = degrees * (1.0 - share)
	_bound_zero(); _changed()

func set_size(degrees: float) -> void:
	if not is_finite(degrees): return
	view().size = clampf(degrees, SIZES[mode].x, SIZES[mode].y); _quiet = 0.0; _still = 0.0

func set_distance(metres: float) -> void:
	if is_finite(metres): view().distance = clampf(metres, DISTANCES[mode].x, DISTANCES[mode].y); _still = 0.0

func set_gap(share: float) -> void:
	if is_finite(share): view().gap = clampf(share, GAPS.x, GAPS.y); _starts.clear()

func set_fit(value: String) -> void:
	if mode != RING or value not in ["height", "width"] or view().fit == value: return
	view().fit = value; _starts.clear(); _rise = 0.0; _canvas = 1.0; _changed()

## Of the stick on a strip.
func set_speed(factor: float) -> void:
	if strip() and is_finite(factor): view().speed = clampf(factor, SPEEDS.x, SPEEDS.y)

func set_paged(value: bool) -> void:
	if strip(): view().paged = value; stop()

func set_turn(degrees: float) -> void:
	if is_finite(degrees): zero = deg_to_rad(degrees); _bound_zero(); _still = 0.0

## Two hands: the size as a factor of the usual one.
func scale_factor() -> float: return view().size / DEFAULTS[mode].size
func set_scale_factor(value: float) -> void: set_size(DEFAULTS[mode].size * value)

func restore_defaults() -> void:
	views[mode] = DEFAULTS[mode].duplicate(); _starts.clear(); _canvas = 1.0; _quiet = 0.0
	recenter(); _changed()

func start_adjusting() -> void:
	if adjusting or not active(): return
	stop(); adjusting = true
	_before = {"view": view().duplicate(), "zero": zero, "anchor": anchor}

func finish_adjusting(keep: bool = true) -> void:
	if not adjusting: return
	adjusting = false; stop()
	if not keep and _before.has("view"):
		views[mode] = _before.view; zero = _before.zero; anchor = _before.anchor; _starts.clear(); _quiet = 0.0
	_before = {}; _changed()

func settle() -> void: _changed()

## An edge pulled past the place being read: that place moves back inside, the pages stay where they are.
func _changed() -> void:
	if not active(): return
	var value := view()
	if value.from > -5.0 or value.to < 5.0:
		var middle: float = (value.from + value.to) * 0.5
		zero += deg_to_rad(middle); value.from -= middle; value.to -= middle
		_move(deg_to_rad(middle) * _k()); _bound_zero()
	_clamp()
	photo.changed.emit()

func _lift(units: float) -> void:
	var room := maxf(0.0, (_extent(_page).y - 1.0) * 0.5)
	_rise = clampf(_rise + units, -room, room)

func restore_settings(settings: ConfigFile) -> void:
	for layout in MODES:
		var saved: Variant = settings.get_value("photo_screen", "wrap_" + MODES[layout], {})
		var value: Dictionary = DEFAULTS[layout].duplicate()
		if saved is Dictionary:
			for key in ["from", "to", "size", "distance", "gap"]:
				if (saved.get(key) is float or saved.get(key) is int) and is_finite(float(saved[key])): value[key] = float(saved[key])
			if layout == RING and saved.get("fit") in ["height", "width"]: value.fit = saved.fit
			if layout == STRIP:
				var speed: Variant = saved.get("speed")
				if (speed is float or speed is int) and is_finite(float(speed)): value.speed = clampf(float(speed), SPEEDS.x, SPEEDS.y)
				value.paged = saved.get("paged") is bool and saved.paged
		value.size = clampf(value.size, SIZES[layout].x, SIZES[layout].y)
		value.distance = clampf(value.distance, DISTANCES[layout].x, DISTANCES[layout].y)
		value.gap = clampf(value.gap, GAPS.x, GAPS.y)
		var wide: float = value.to - value.from
		if value.from > 0.0 or value.to < 0.0 or wide < SPANS[layout].x - 0.01 or wide > SPANS[layout].y + 0.01 \
			or (layout == STRIP and (value.from < -180.0 or value.to > 180.0)):
			value.from = DEFAULTS[layout].from; value.to = DEFAULTS[layout].to
		views[layout] = value
	var known: Variant = settings.get_value("photo_screen", "wrap_folders", {})
	folders = {}
	if known is Dictionary:
		for key in known:
			if key is String and known[key] in MODES.values() and folders.size() < 200: folders[key] = known[key]

func save_settings(settings: ConfigFile) -> void:
	for layout in MODES: settings.set_value("photo_screen", "wrap_" + MODES[layout], views[layout].duplicate())
	settings.set_value("photo_screen", "wrap_folders", folders.duplicate())

func state() -> Dictionary:
	if not active(): return {}
	var shape := _shape(_page) if _page < _count() else Vector2.ZERO
	return {"kind": MODES[mode], "before": -view().from, "after": view().to, "long": mode == RING and shape.y > shape.x * 3.0, "from": view().from, "to": view().to, "span": span(), "turn": rad_to_deg(zero), "size": view().size,
		"distance": view().distance, "gap": view().gap, "fit": view().fit, "speed": view().get("speed", 1.0), "paged": by_page(), "adjusting": adjusting, "at": _part}

# --- Every frame ---

func tick(delta: float) -> void:
	if not active(): return
	_frame_index += 1
	delta = minf(delta, 0.05) # a long frame must not throw the page
	if not placed: recenter()
	if _count() == 0: _draw_none(); _hide_layer(); return
	if _page >= _count() or str(_entry(_page).uri) != _uri: _find_again()
	if covered or not is_visible_in_tree():
		stop(); _draw_none(); _hide_layer()
		if pages.span > 0: _load() # what is on show stays ready
		_stick_used = false
		return
	if not focused: stop()
	if not _wish.is_empty() and _known(_wish.at):
		_open_at(_wish.at, _wish.part, _wish.get("end", false)); _wish = {}
	var place := [_page, _part]
	_motion(delta)
	if place != [_page, _part] and _slid: _wish = {}
	if not _landed.is_empty(): _wish = _landed; _landed = {}
	if adjusting and not capture.is_empty() and Time.get_ticks_msec() > _said_ms: # the panel's numbers follow the hand
		_said_ms = Time.get_ticks_msec() + 120; photo.changed.emit()
	if menu_open and size_of(photo.index) != _told: _told = size_of(photo.index); photo.changed.emit()
	var window := _window()
	var cells := _walk(window.x, window.y)
	_size_up(delta)
	_load()
	_show(cells, window)
	_draw_handles()
	if focused and not adjusting: _read(delta)
	_stick_used = false

func _find_again() -> void:
	for at in _count():
		if str(_entry(at).uri) == _uri: _page = at; _starts.clear(); return
	_starts.clear(); jump(clampi(_page, 0, _count() - 1))

func _motion(delta: float) -> void:
	_still += delta
	var top := deg_to_rad(SPEED) * _k() * float(view().get("speed", 1.0))
	var want := 0.0
	if not capture.is_empty(): _drag(delta)
	elif not adjusting:
		if _stick_used:
			if strip() and not by_page():
				if absf(_stick.y) > STICK_DEAD: want = -signf(_stick.y) * pow((absf(_stick.y) - STICK_DEAD) / (1.0 - STICK_DEAD), 1.6) * top
			else:
				var push := Vector2(-_stick.y, _stick.x) if strip() else _stick
				var side := int(signf(push.x)) if absf(push.x) > PUSH and absf(push.x) > absf(push.y) else 0
				if side != _push.side:
					_push = {"side": side, "time": 0.0}
					if side != 0: step(side * _direction())
				elif side != 0:
					_push.time += delta
					if strip():
						if _push.time > REPEAT_SECONDS: _push.time = 0.0; step(side)
					elif _push.time > HOLD_SECONDS and _glide.is_empty(): want = side * top
				if side == 0 and _wide() and absf(_stick.y) > STICK_DEAD: _lift(-_stick.y * delta * 0.8)
		else: _push = {"side": 0, "time": 0.0}
		if want != 0.0 and strip(): _glide = {}
		if not _glide.is_empty():
			_glide.time += delta
			var t := clampf(_glide.time / _glide.seconds, 0.0, 1.0)
			var left: float = _glide.total * pow(1.0 - t, 3.0)
			_move(_glide.left - left); _glide.left = left; _still = 0.0
			if t >= 1.0: _landed = _glide.get("wish", {}); _glide = {}
		else:
			_speed = lerpf(_speed, want, 1.0 - exp(-delta / (0.12 if want != 0.0 else 0.18)))
			if want == 0.0 and absf(_speed) < deg_to_rad(0.4) * _k(): _speed = 0.0
			if _speed != 0.0: _move(_speed * delta); _still = 0.0; _slid = true
	if capture.is_empty() or capture.kind == "slide":
		if _clamp(): _speed = 0.0; _glide = {}
	if _wide() and capture.is_empty(): _lift(0.0) # another page may be less tall

## How many pixels the window is across. Settled, so that dragging a corner does not load the book again and again.
func _size_up(delta: float) -> void:
	_quiet += delta
	var want := clampi(roundi(pixels_per_degree * rad_to_deg(2.0 * tan(deg_to_rad(view().size) * 0.5)) / 16.0) * 16, 320, 2048)
	if strip():
		# As wide as the originals when they have fewer pixels: then nothing is scaled at all.
		var widest := 0.0
		for uri in pages.pages: widest = maxf(widest, pages.pages[uri].source.x)
		if widest > 0.0: want = clampi(roundi(widest), 64, want)
	var first: bool = strip() and _fresh_span and pages.span > 0 and pages.pages.values().any(func(entry): return entry.source.x > 0)
	if pages.span == 0 or first or (_quiet >= SETTLE_SECONDS and capture.is_empty() and (want > pages.span * 1.2 or want < pages.span * 0.6)):
		if first: _fresh_span = false
		if want != pages.span: pages.span = want; _starts.clear()

func _known(at: int) -> bool: return _shapes.has(str(_entry(at).uri)) or pages.pages.get(str(_entry(at).uri), {}).get("source", Vector2.ZERO).x > 0

## Fetches what is on show first, then what is about to be.
func _load() -> void:
	var window := _window()
	var margin := (Arc.TILE if _layers() else Pages.PART) / float(maxi(pages.span, 320)) + 0.5
	var near := _walk(window.x - margin, window.y + margin)
	var look := _look() * _k()
	var ahead := signf(_speed) if _speed != 0.0 else signf(_glide.get("left", 0.0))
	var order := []
	for cell in near:
		var apart := maxf(0.0, maxf(cell.from - look, look - cell.to))
		if cell.to < window.x or cell.from > window.y: apart += 10.0
		if ahead != 0.0 and (cell.from + cell.to) * 0.5 * ahead < 0.0: apart += 3.0
		order.append([apart, str(_entry(cell.at).uri), cell])
	order.sort_custom(func(a, b): return a[0] < b[0])
	pages.fetch(order.map(func(item): return item[1]))
	if pages.span > 0:
		for item in order:
			var cell: Dictionary = item[2]
			var entry: Dictionary = pages.pages.get(item[1], {})
			if entry.is_empty(): continue
			entry.tall = cell.tall
			var size := Vector2i(_length(cell.at), maxi(1, roundi(cell.tall * pages.span)))
			pages.hold(item[1], size.x, size.y, (window.x - margin - cell.from) * pages.span, (window.y + margin - cell.from) * pages.span, -cell.from * pages.span)
	for tile in pages.work(): _tile_built(tile)

# --- Tiles on the compositor's layers ---

func _layers() -> bool:
	var layer: RefCounted = photo.video_layer
	return not _layer_failed and photo.layer_enabled and layer != null and layer.available() and layer.supports(0, true)

func _drop_tiles() -> void:
	for tile in _tiles.values(): _free_slot(tile)
	_tiles.clear()

func _free_slot(tile: Dictionary) -> void:
	if int(tile.get("slot", -1)) < 0: return
	if on_layer and photo.video_layer: _hide_layer()
	if Methods.supports(photo.platform, "destroy_layer_image"): photo.platform.destroy_layer_image(tile.slot)
	tile.slot = -1

## Content pixels, known around the page being read as far as the pages' own sizes are.
func _place_pages(near: Array) -> void:
	if not _known(_page): _starts.clear(); return
	if not _starts.has(_page): _starts = {_page: 0}
	var gap := roundi(_gap() * pages.span)
	for side in [-1, 1]:
		var at := _page
		while true:
			var next := _beside(at, side)
			if next < 0 or not near.any(func(cell): return cell.at == next) or not _known(next): break
			if not _starts.has(next):
				_starts[next] = _starts[at] + _length(at) + gap if side > 0 else _starts[at] - gap - _length(next)
			at = next

func _tile_key(index: int, near: Array) -> Dictionary:
	var begin := index * Arc.STEP - Arc.MARGIN; var end := begin + Arc.TILE
	var pieces := []; var low := INF; var high := -INF
	for cell in near:
		if not _starts.has(cell.at): continue
		var length := _length(cell.at); var at: int = _starts[cell.at]
		low = minf(low, at if _beside(cell.at, -1) >= 0 else -INF); high = maxf(high, at + length if _beside(cell.at, 1) >= 0 else INF)
		if at + length <= begin or at >= end: continue
		var uri := str(_entry(cell.at).uri)
		if pages.failed(uri): continue
		var entry: Dictionary = pages.pages.get(uri, {})
		var tall := roundi(cell.tall * pages.span)
		if entry.get("state", "") != "ready" or entry.made != Vector2i(length, tall) or entry.get("renew", false): return {}
		for part in range(clampi((begin - at) / Pages.PART, 0, 1 << 20), clampi(ceili((end - at) / float(Pages.PART)), 0, Pages.part_count(length))):
			if not entry.parts.has(part): return {}
		pieces.append({"uri": uri, "at": at, "length": length, "top": roundi((_canvas * pages.span - tall) * 0.5), "version": entry.version})
	if pieces.is_empty() or low > begin or high < end: return {}
	return {"pieces": pieces, "key": str([pages.span, _canvas, pieces])}

func _tile_built(built: Dictionary) -> void:
	var tile: Dictionary = _tiles.get(built.tile, {})
	if tile.get("key", "") != built.key or not built.image is Image: return
	tile.state = "built"; tile.image = built.image; tile.row = 0; tile.erase("pieces")

## The stretches of the window the layers can show right now, in units: whole tiles only.
func _ready_ranges(near: Array, window: Vector2) -> Array:
	if not _layers() or pages.span == 0: return []
	if _generation != photo.video_layer.generation: _generation = photo.video_layer.generation; _drop_tiles()
	if _wide():
		var tallest := 1.0
		for cell in near: tallest = maxf(tallest, cell.tall)
		if tallest > _canvas: _canvas = ceilf(tallest * 16.0) / 16.0
	_place_pages(near)
	if not _starts.has(_page): return []
	var here := _here()
	var low: float = here + window.x * pages.span; var high: float = here + window.y * pages.span
	var needed := Arc.tiles_of(low, high)
	var ahead := Arc.tiles_of(low - 600.0, high + 600.0)
	var result := []
	for index in ahead:
		var want := _tile_key(index, near)
		if want.is_empty(): continue
		var tile: Dictionary = _tiles.get(index, {})
		if tile.get("key", "") != want.key:
			if not tile.is_empty(): _free_slot(tile)
			tile = {"key": want.key, "state": "wanted", "slot": -1, "pieces": want.pieces}
			_tiles[index] = tile
		if tile.state == "wanted": pages.build(index, tile.key, Vector2i(Arc.TILE, roundi(_canvas * pages.span)), tile.pieces)
		if tile.state == "ready" and index in needed: result.append(index)
	for index in _tiles.keys():
		if index not in ahead and (_tiles[index].state != "ready" or absf(index - here / Arc.STEP) > 4.0):
			_free_slot(_tiles[index]); _tiles.erase(index)
	_upload(needed)
	return result

## The content pixel at the place being read.
func _here() -> float: return _starts[_page] + _part * _extent(_page).x * pages.span

func _upload(needed: Array) -> void:
	var next := {}
	for index in _tiles:
		var tile: Dictionary = _tiles[index]
		if tile.state == "uploading": next = tile; break
		if tile.state == "built" and (next.is_empty() or index in needed): next = tile
	if next.is_empty(): return
	var platform: Object = photo.platform; var image: Image = next.image
	if next.state == "built":
		var slot := _slot(needed)
		if slot < 0: return
		var levels := int(floor(log(maxf(image.get_width(), image.get_height())) / log(2.0))) + 1
		var made: bool = platform.create_layer_image(slot, image.get_width(), image.get_height(), levels, true)
		photo.video_layer.invalidate()
		if not made or platform.acquire_layer_image(slot) <= 0: _layer_lost("create", slot); return
		next.slot = slot; next.state = "uploading"; next.row = 0
	var rows := mini(maxi(1, UPLOAD_BYTES / (image.get_width() * 4)), image.get_height() - int(next.row))
	var band := ImageTexture.create_from_image(image.get_region(Rect2i(0, next.row, image.get_width(), rows)))
	if not platform.copy_layer_band(next.slot, RenderingServer.texture_get_native_handle(band.get_rid()), next.row, rows): _layer_lost("copy", next.slot); return
	next.row += rows
	if next.row < image.get_height(): return
	if not platform.release_layer_image(next.slot, true): _layer_lost("release", next.slot); return
	next.state = "ready"; next.erase("image")

func _layer_lost(what: String, slot: int) -> void:
	Log.record("comic_wrap_layer_lost", {"at": what, "slot": slot, "span": pages.span})
	_layer_failed = true; _hide_layer(); _drop_tiles()

## A free slot, or the one of the tile furthest from the window.
func _slot(needed: Array) -> int:
	var used := {}
	for index in _tiles:
		if int(_tiles[index].slot) >= 0: used[_tiles[index].slot] = index
	for slot in SLOTS:
		if not used.has(slot): return slot
	var worst := -1; var apart := 0
	for slot in used:
		var index: int = used[slot]
		if index in needed or needed.is_empty(): continue
		var away: int = mini(absi(index - needed[0]), absi(index - needed[-1]))
		if away > apart: apart = away; worst = slot
	if worst < 0: return -1
	_free_slot(_tiles[used[worst]]); _tiles.erase(used[worst])
	return worst

func _hide_layer() -> void:
	if on_layer and photo.video_layer: photo.video_layer.hide(self)
	on_layer = false; photo.layer_shown = false

# --- Drawing ---

func _show(cells: Array, window: Vector2) -> void:
	var margin := Arc.TILE / float(maxi(pages.span, 320)) + 0.5
	var ready := _ready_ranges(_walk(window.x - margin, window.y + margin), window)
	var ranges := []
	if not ready.is_empty():
		var origin: Node3D = photo._origin()
		var extras := []
		var k := _k(); var radius: float = view().distance; var here := _here(); var height := _height()
		var first := here + window.x * pages.span; var last := here + window.y * pages.span
		var frame := _frame()
		for index in ready:
			var whole := Arc.tile_range(index)
			var from := roundf(clampf(whole.x - Arc.OVERLAP, first, last)); var to := roundf(clampf(whole.y + Arc.OVERLAP, first, last))
			if to - from < 2.0 or origin == null: continue
			var angle := (to - from) / pages.span / k
			var middle := zero + ((from + to) * 0.5 - here) / pages.span / k
			var rect := Rect2(from - index * Arc.STEP + Arc.MARGIN, roundf(((_canvas - 1.0) * 0.5 + _rise) * pages.span), to - from, pages.span)
			extras.append({"values": photo.video_layer.cylinder_values(origin, Arc.pose(anchor, strip(), middle), radius, angle, angle * radius / height,
				_tiles[index].slot, Vector2(Arc.TILE, roundi(_canvas * pages.span)), rect, VideoLayer.OPAQUE), "order": VideoLayer.ORDER})
			var a := (from - here) / pages.span; var b := (to - here) / pages.span
			if not ranges.is_empty() and a <= ranges[-1].y + 0.004: ranges[-1].y = b
			else: ranges.append(Vector2(a, b))
		if extras.is_empty() or not photo.video_layer.show_overlays(self, extras): ranges = []; _hide_layer()
		else: on_layer = true; photo.layer_shown = true
	elif on_layer: _hide_layer()
	_draw(cells, window, ranges)

func _draw_none() -> void:
	for kind in _walls:
		for wall in _walls[kind]: wall.visible = false
	for label in _labels: label.visible = false
	for handle in _handles.values(): handle.visible = false
	for label in _angle_labels: label.visible = false
	if notes: notes.hide()

func _draw(cells: Array, window: Vector2, ranges: Array) -> void:
	var holes := []; var pictures := []; var words := []
	var pixel := 1.0 / maxf(pages.span, 320)
	for cell in cells:
		var from := maxf(cell.from, window.x); var to := minf(cell.to, window.y)
		if to <= from: continue
		var uri := str(_entry(cell.at).uri)
		var open := [Vector2(from, to)] # what the layers leave
		if not pages.failed(uri):
			for part in ranges:
				# The hole ends a pixel inside the layers: no hairline there.
				var a := maxf(from, part.x + pixel); var b := minf(to, part.y - pixel)
				if b <= a: continue
				if not holes.is_empty() and a <= holes[-1].to + pixel * 1.5 and is_equal_approx(holes[-1].tall, cell.tall): holes[-1].to = b
				else: holes.append({"from": a, "to": b, "tall": cell.tall})
				var rest := []
				for piece in open:
					if a > piece.x + pixel * 3.0: rest.append(Vector2(piece.x, minf(piece.y, a)))
					if b < piece.y - pixel * 3.0: rest.append(Vector2(maxf(piece.x, b), piece.y))
				open = rest
		for piece in open: _picture_pieces(cell, uri, piece, pictures)
		if not pages.ready(uri): words.append({"cell": cell, "uri": uri, "from": from, "to": to})
	_put("hole", holes); _put("picture", pictures); _write(words)
	if notes: notes.draw(cells, window)
	for uri in pages.pages: # pictures the layers have taken over
		for part in pages.pages[uri].parts.values():
			if part.texture != null and _frame_index - part.used > 120 and _layers(): part.texture = null

var _made_frame := -1
func _picture_pieces(cell: Dictionary, uri: String, piece: Vector2, into: Array) -> void:
	var size: float = cell.to - cell.from
	var covered_to := piece.x
	var parts: Dictionary = pages.pages.get(uri, {}).get("parts", {})
	var indices := parts.keys(); indices.sort()
	for index in indices:
		var part: Dictionary = parts[index]
		var from: float = maxf(piece.x, cell.from + size * part.from / part.length); var to: float = minf(piece.y, cell.from + size * part.to / part.length)
		if to <= from: continue
		if part.texture == null and _made_frame != _frame_index:
			_made_frame = _frame_index
			part.texture = ImageTexture.create_from_image(part.image)
		part.used = _frame_index
		if from > covered_to + 0.0001: into.append({"from": covered_to, "to": from, "tall": cell.tall})
		var span: float = part.last - part.first
		into.append({"from": from, "to": to, "tall": cell.tall, "texture": part.texture,
			"along": Vector2(((from - cell.from) / size * part.length - part.first) / span, ((to - cell.from) / size * part.length - part.first) / span)})
		covered_to = to
	if covered_to < piece.y - 0.0001: into.append({"from": covered_to, "to": piece.y, "tall": cell.tall})

## Lays the pieces out on the wall, on as many sheets as it takes.
func _put(kind: String, pieces: Array) -> void:
	var walls: Array = _walls[kind]
	if _sheet == null: _sheet = Arc.sheet(48); _hole_sheet = Arc.sheet(240)
	while walls.size() < pieces.size():
		var wall := MeshInstance3D.new()
		wall.mesh = _hole_sheet if kind == "hole" else _sheet
		wall.top_level = true
		wall.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		wall.custom_aabb = AABB(Vector3.ONE * -8.0, Vector3.ONE * 16.0)
		add_child(wall); walls.append(wall)
	var frame := _frame(); var k := _k(); var height := _height()
	for index in walls.size():
		var wall: MeshInstance3D = walls[index]
		wall.visible = index < pieces.size()
		if not wall.visible: continue
		if wall.material_override == null or wall.get_meta("over") != over_scene: _dress(wall, kind)
		var piece: Dictionary = pieces[index]; var material: ShaderMaterial = wall.material_override
		var tall: float = piece.tall
		var top := minf(0.5, tall * 0.5 + _rise); var bottom := maxf(-0.5, -tall * 0.5 + _rise)
		wall.global_transform = frame
		var pass_: ShaderMaterial = material
		while pass_:
			pass_.set_shader_parameter("arc", Vector2(zero + piece.from / k, zero + piece.to / k))
			pass_.set_shader_parameter("rows", Vector2(top, bottom) * height)
			pass_.set_shader_parameter("radius", view().distance)
			pass_ = pass_.next_pass
		if kind == "hole": continue
		var texture: Texture2D = piece.get("texture")
		material.set_shader_parameter("shown", 1.0 if texture else 0.0)
		material.set_shader_parameter("paper", PAPER)
		material.set_shader_parameter("lying", strip())
		if texture == null: continue
		material.set_shader_parameter("picture", texture)
		material.set_shader_parameter("along", piece.along)
		var across := Vector2((tall * 0.5 + _rise - top) / tall, (tall * 0.5 + _rise - bottom) / tall)
		material.set_shader_parameter("across", Vector2(1.0 - across.x, 1.0 - across.y) if strip() else across)

## In a scene everything transparent of it is drawn before; menus, rays and handles come after. Translations lie between
## the pages and their depth.
func _dress(wall: MeshInstance3D, kind: String) -> void:
	var made := func(shader: String, priority: int, next: Material) -> ShaderMaterial:
		var material := ShaderMaterial.new(); material.shader = _shaders[shader]; material.render_priority = priority; material.next_pass = next
		return material
	wall.set_meta("over", over_scene)
	wall.material_override = made.call(kind + "_over", -13, made.call("behind", -11, made.call("before", -11, null))) if over_scene \
		else made.call(kind, -128 if kind == "hole" else -10, null)

func _write(words: Array) -> void:
	while _labels.size() < words.size():
		var label := Label3D.new()
		label.top_level = true; label.font_size = 48; label.outline_size = 0; label.modulate = Color(1, 1, 1, 0.75)
		label.render_priority = 2; label.alpha_cut = Label3D.ALPHA_CUT_DISABLED
		add_child(label); _labels.append(label)
	for index in _labels.size():
		var label: Label3D = _labels[index]
		label.visible = index < words.size()
		if not label.visible: continue
		var word: Dictionary = words[index]
		var text := "%d\n%s" % [word.cell.at + 1, I18n.t("Image unavailable · tap to retry") if pages.failed(word.uri) else I18n.t("Loading…")]
		if label.text != text: label.text = text
		label.pixel_size = _height() * 0.0008
		label.global_transform = Arc.facing(anchor, strip(), view().distance * 0.985, zero + (word.from + word.to) * 0.5 / _k(), 0.0)

## A page that could not be read, touched: it is fetched again.
func retry_at(origin: Vector3, direction: Vector3) -> bool:
	var at: Variant = _aim(origin, direction)
	if at == null or not _inside(at): return false
	var cell := _page_at(at.x * _k())
	if cell.is_empty() or not pages.failed(str(_entry(cell.at).uri)): return false
	pages.retry(str(_entry(cell.at).uri))
	return true

func _draw_handles() -> void:
	var places := handle_places() if adjusting else {}
	for name in ["from", "to", "corner0", "corner1", "corner2", "corner3", "turn"]:
		if not _handles.has(name):
			if not adjusting: continue
			var node := MeshInstance3D.new()
			node.mesh = BoxMesh.new() if name in ["from", "to"] else SphereMesh.new()
			var material := StandardMaterial3D.new()
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; material.disable_fog = true
			node.material_override = material; node.top_level = true
			node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			add_child(node); _handles[name] = node
		var node: MeshInstance3D = _handles[name]
		node.visible = places.has(name)
		if not node.visible: continue
		var lit: bool = capture.get("kind", "") == name or hover.values().has(name)
		var thick: float = view().distance * (0.009 if lit else 0.006)
		if node.mesh is BoxMesh: node.mesh.size = Vector3(_height() * 0.86, thick, thick) if strip() else Vector3(thick, _height() * 0.86, thick)
		else:
			var size: float = thick * (3.4 if name == "turn" else 2.4)
			node.mesh.radius = size * 0.5; node.mesh.height = size
		node.material_override.albedo_color = ACCENT if lit else Color.WHITE
		node.material_override.no_depth_test = over_scene; node.material_override.render_priority = -9 if over_scene else 0
		node.global_transform = Arc.facing(anchor, strip(), view().distance * 0.98, zero + places[name].x, places[name].y)
	while _angle_labels.size() < 2 and adjusting:
		var label := Label3D.new(); label.top_level = true; label.font_size = 64; label.outline_size = 16; label.render_priority = 3
		add_child(label); _angle_labels.append(label)
	for index in _angle_labels.size():
		var label: Label3D = _angle_labels[index]
		label.visible = adjusting
		if not adjusting: continue
		label.no_depth_test = over_scene; label.render_priority = -7 if over_scene else 3; label.outline_render_priority = -8 if over_scene else -1
		var inward: float = 5.0 if index == 0 else -5.0
		label.text = "%d°" % roundi(absf(view().from if index == 0 else view().to))
		label.pixel_size = view().distance * 0.0007
		label.global_transform = Arc.facing(anchor, strip(), view().distance * 0.96, zero + deg_to_rad((view().from if index == 0 else view().to) + inward), 0.0)

# --- What has been read ---

## Whether a strip is at its end. Page by page that is the last stop: the page's own end is then further down the window.
func at_end() -> bool: return _next_stop(0.0, 1).is_empty() if by_page() else _page_at(deg_to_rad(LEAD) * _k() + 0.02).is_empty()

## A ring's page is the one the reader looks at: at once after sliding, after a while when only the head turned.
## Sweeping past, the gap, a page not loaded or beside the arc change nothing. A strip has one place, straight
## ahead: whatever else is in the window comes back with it.
func _read(delta: float) -> void:
	if not capture.is_empty() or _still < 0.15: _faced.time = 0.0; return
	if strip():
		if not _slid or not pages.ready(_uri): return
		_slid = false
		var last := _count() - 1; var ended := at_end()
		# A last picture shorter than the way from the eyes to where the book stops.
		if _beside(_page, 1) == last and ended: photo.wrap_read(last, 1.0, true)
		else: photo.wrap_read(_page, snappedf(clampf(_part, 0.0, 1.0), 0.0001), _page < last or ended)
		return
	var gaze: Variant = _gaze()
	if gaze == null and not _slid: return
	var cell := _page_at(gaze.x * _k() if gaze != null else 0.0)
	if cell.is_empty(): return
	var uri := str(_entry(cell.at).uri)
	if not pages.ready(uri): return
	if uri != _faced.uri: _faced = {"uri": uri, "time": 0.0}
	_faced.time += delta
	if menu_open and not _slid: _faced.time = 0.0
	if not _slid and _faced.time < DWELL_SECONDS: return
	if not _slid and cell.at == photo.index: return
	_slid = false
	photo.wrap_read(cell.at, 0.0, true)
