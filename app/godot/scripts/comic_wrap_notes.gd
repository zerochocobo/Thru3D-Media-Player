extends "res://scripts/comic_translation_overlay.gd"
## Translations on a comic strip or on the pages around the reader: every bubble's text is a patch just inside the
## arc that moves with its page and ends at the window's edge. The patches share one texture. The frame around the
## bubble pointed at, and the Debug builds' outlines, move the same way. See comic_sections.gd for what they show.
const Arc := preload("res://scripts/comic_arc.gd")
const SIDE := 2048        # of the texture all patches share
const GUTTER := 3.0
const NEARER := 0.998     # of the arc's distance
const SKIRT_NEARER := 0.999
const STEP := 0.05        # window heights between two bends
const FITS_MS := 2        # of fitting text in one frame
const REDRAW_MS := 120    # new texts that come one after another are drawn together
const SLIDING_MS := 3000  # and wait this long for the pages to come to rest: drawing them costs a frame or two
const PLACE := """
uniform vec2 page; uniform vec2 size; uniform float k; uniform float zero; uniform float radius; uniform float height;
uniform float rise; uniform vec2 window; uniform bool lying;
varying vec2 at;
void vertex() {
	vec2 where = VERTEX.xy; // on its page, 0 to 1
	at.x = page.x + (lying ? where.y : where.x) * size.x;
	at.y = lying ? where.x - 0.5 : size.y * 0.5 + rise - where.y * size.y;
	float angle = zero + at.x / k;
	VERTEX = vec3(radius * sin(angle), at.y * height, -radius * cos(angle));
	NORMAL = vec3(-sin(angle), 0.0, cos(angle));%s
}
void clip_edge() { if (at.x < window.x || at.x > window.y || abs(at.y) > 0.5) discard; }
"""
const PATCH := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_%s, shadows_disabled, fog_disabled;
uniform sampler2D words : source_color, filter_linear, repeat_disable;%s
void fragment() { clip_edge(); ALBEDO = texture(words, UV).rgb;%s }"""
## Under a patch and a little larger. With the pages on their own layer the patch's edge is smoothed towards the hole,
## black by itself, which left a grey line around every text. No opacity here: only what the edge is mixed with.
const SKIRT := """shader_type spatial;
render_mode unshaded, blend_premul_alpha, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;
uniform vec4 ink : source_color;%s
void fragment() { clip_edge(); ALBEDO = ink.rgb; ALPHA = 0.0; }"""
const SKIRT_PIXELS := 4.0
const LINE := """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled, fog_disabled;
uniform vec4 ink : source_color;%s
void fragment() { clip_edge(); ALBEDO = ink.rgb; ALPHA = ink.a; }"""

var wrap: Node3D
var live := {}            # key -> {at, rect}
var _wanted := []         # [{id, key, text, target}]
var _slots := {}          # id -> {name, rect: in the texture, fit}
var _fits := {}           # name -> fitted text
var _todo := []
var _scale := 1.0
var _look := "light"
var _density := 0.0
var _shelf := {}          # {y, x, high}: where the next patch goes
var _dirty := false
var _dirty_at := 0
var _packed_anew := false # every patch has another place in the texture
var _drawn := {}          # ids that are in the texture by now
var revision := 0         # of the texts, for the voice
var _drawn_at := 0
var _meshes := {}         # page -> {node, items}
var _stale := true
var _shaders := {}
var _over := false
var _frame: MeshInstance3D
var _frame_at := -1
var _frame_key := ""
var _outlines := {}       # page -> node, Debug builds

func _init(owner: Node3D) -> void:
	super(owner)
	wrap = owner.wrap
	for one in [["patch", PATCH % ["opaque", PLACE % "", ""]], ["patch_over", PATCH % ["never", PLACE % wrap.OVER, " ALPHA = 1.0;"]], ["line", LINE % (PLACE % "")],
			["skirt", SKIRT % (PLACE % "")], ["skirt_over", SKIRT % (PLACE % wrap.OVER)]]:
		_shaders[one[0]] = Shader.new(); _shaders[one[0]].code = one[1]

func _create() -> void:
	if viewport: return
	viewport = SubViewport.new(); viewport.transparent_bg = true; viewport.size = Vector2i(SIDE, SIDE)
	viewport.disable_3d = true; viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	photo.add_child(viewport)
	canvas = BubbleCanvas.new(); canvas.size = Vector2(SIDE, SIDE); viewport.add_child(canvas)

## Which bubbles there are and where, whether translated or not.
func settle(list: Array) -> void:
	var before := live
	live = {}
	for one in list: live[one.key] = {"at": one.at, "rect": one.rect}
	for id in before: # a key may come to mean another bubble
		if live.get(id) != before[id]: _slots.erase(id)
	_stale = true
	if OS.is_debug_build(): _outline(list)
	if not _frame_key.is_empty() and not live.has(_frame_key): mark({}, 0.0)

func update(entries: Array, cache: Dictionary, scale: float, appearance: String = "light") -> void:
	revision += 1
	if scale != _scale or appearance != _look: _slots.clear(); _shelf = {}; _packed_anew = true
	_scale = scale; _look = appearance
	_wanted = []
	for entry: Dictionary in entries:
		var id := "%s:%s" % [entry.get("page", 0), entry.get("id", entry.key)]
		if cache.has(entry.key) and live.has(id): _wanted.append({"id": id, "text": str(cache[entry.key].text), "target": str(entry.get("target", "auto"))})
	if _wanted.is_empty(): clear(); return
	_plan()

## Pixels of the texture for one window height: what the headset can show of it.
func _pixels() -> float: return clampf(wrap.pixels_per_degree * wrap.view().size, 300.0, 1400.0)

func _plan() -> void:
	var density := _pixels()
	if _density <= 0.0 or density > _density * 1.2 or density < _density * 0.7: _density = density; _slots.clear(); _shelf = {}; _packed_anew = true
	var ids := {}
	for one in _wanted: ids[one.id] = true
	for id in _slots.keys():
		if not ids.has(id): _slots.erase(id)
	_todo = _wanted.filter(func(one): return _slots.get(one.id, {}).get("name", "") != _name(one))
	shown = _slots.size(); _stale = true
	if not _todo.is_empty(): _dirty = true

func _name(one: Dictionary) -> String:
	var size := _size_of(live.get(one.id, {}))
	return str([one.text, one.target, size, _scale])

## A patch covers the ink of its bubble and a pixel or so around it.
func _size_of(place: Dictionary) -> Vector2i:
	if place.is_empty() or place.at >= wrap._count(): return Vector2i.ZERO
	var extent := _page_size(place.at)
	return Vector2i((place.rect.size * extent * _density).ceil()).clamp(Vector2i.ONE * 4, Vector2i.ONE * (SIDE / 2))

## Window heights: x across the page, y down it.
func _page_size(at: int) -> Vector2:
	var extent: Vector2 = wrap._extent(at)
	return Vector2(extent.y, extent.x) if wrap.strip() else extent

## Fits and places the texts still missing, a little in each frame. True if they were drawn in this one.
func work() -> bool:
	if not _wanted.is_empty() and _pixels() > _density * 1.2: _plan()
	if _todo.is_empty() and not _dirty: return false
	_create()
	var until := Time.get_ticks_usec() + FITS_MS * 1000; var fitted := false
	while not _todo.is_empty():
		var one: Dictionary = _todo.pop_front(); var name := _name(one); var size := _size_of(live.get(one.id, {}))
		if size == Vector2i.ZERO: continue
		if not _fits.has(name):
			var padding := minf(6.0, minf(size.x, size.y) * 0.04)
			while _fits.size() >= 200: _fits.erase(_fits.keys()[0])
			fitted = true
			_fits[name] = fit_text(one.text, Fonts.ui_font(), Vector2(size) - Vector2.ONE * padding * 2.0, one.target, _scale)
		var fit: Dictionary = _fits[name]
		if fit.is_empty(): continue
		var rect: Variant = _room(size)
		if rect == null: # full: closer together, and smaller if that is not enough
			if _shelf.get("packed", false): _density *= 0.8
			_slots.clear(); _shelf = {"packed": true}; _packed_anew = true; _todo = _wanted.duplicate()
			_todo.sort_custom(func(a, b): return _size_of(live.get(a.id, {})).y > _size_of(live.get(b.id, {})).y)
			if _density < 100.0: _todo.clear()
			break
		_slots[one.id] = {"name": name, "rect": rect, "fit": fit}
		_dirty = true
		if Time.get_ticks_usec() > until: break
	shown = _slots.size()
	var now := Time.get_ticks_msec()
	if _dirty and _dirty_at == 0: _dirty_at = now
	if not _dirty or fitted or not (_todo.is_empty() or now - _drawn_at > REDRAW_MS): return false
	if not wrap.resting() and now - _dirty_at < SLIDING_MS: return false
	_paint()
	return true

func _room(size: Vector2i) -> Variant:
	var need := Vector2(size) + Vector2.ONE * GUTTER * 2.0
	var x: float = _shelf.get("x", 0.0); var y: float = _shelf.get("y", 0.0); var high: float = _shelf.get("high", 0.0)
	if x + need.x > SIDE: y += high; x = 0.0; high = 0.0
	if y + need.y > SIDE: return null
	_shelf.x = x + need.x; _shelf.y = y; _shelf.high = maxf(high, need.y)
	return Rect2(Vector2(x, y) + Vector2.ONE * GUTTER, Vector2(size))

func _paint() -> void:
	_dirty = false; _dirty_at = 0; _drawn_at = Time.get_ticks_msec(); _stale = true
	canvas.background = _paper()
	canvas.foreground = Color(0.98, 0.985, 1.0) if _look == "dark" else FOREGROUND
	canvas.items = []; _drawn.clear()
	for page in _meshes.values(): page.skirt.material_override.set_shader_parameter("ink", _paper())
	for id in _slots:
		_drawn[id] = _slots[id].rect
		var slot: Dictionary = _slots[id]
		canvas.items.append({"id": id, "mask": slot.rect.grow(GUTTER - 1.0), "paragraph": slot.fit.paragraph, "draw_scale": slot.fit.draw_scale,
			"position": slot.rect.position + (slot.rect.size - slot.fit.size) * 0.5})
	_redraw()

## The originals under these are shown.
func peek_at(ids: Array) -> void:
	var next := {}
	for id in ids: next[id] = true
	if next == hovered: return
	hovered = next; _stale = true

func peek(_points: Array) -> void: pass

# --- On the arc ---

## Called by comic_wrap.gd once the pages of this frame have their place.
func draw(cells: Array, window: Vector2) -> void:
	var painted := work()
	if _over != wrap.over_scene:
		_over = wrap.over_scene
		for page in _meshes.values(): _dress(page)
	if _stale and (not painted or _packed_anew): _build() # else in the next frame
	var places := {}
	for cell in cells: places[cell.at] = cell
	for at in _meshes:
		_place(_meshes[at].node, places.get(at, {}), window)
		_place(_meshes[at].skirt, places.get(at, {}) if wrap.on_layer else {}, window, SKIRT_NEARER)
	for at in _outlines: _place(_outlines[at], places.get(at, {}) if photo.comic.reads() else {}, window)
	if _frame: _place(_frame, places.get(_frame_at, {}) if not _frame_key.is_empty() else {}, window)

func hide() -> void:
	for page in _meshes.values(): page.node.visible = false; page.skirt.visible = false
	for node in _outlines.values(): node.visible = false
	if _frame: _frame.visible = false

func _place(node: MeshInstance3D, cell: Dictionary, window: Vector2, nearer := NEARER) -> void:
	node.visible = not cell.is_empty()
	if cell.is_empty(): return
	node.global_transform = wrap._frame()
	var material: ShaderMaterial = node.material_override
	material.set_shader_parameter("page", Vector2(cell.from, cell.to)); material.set_shader_parameter("size", Vector2(cell.to - cell.from, cell.tall))
	material.set_shader_parameter("k", wrap._k()); material.set_shader_parameter("zero", wrap.zero)
	material.set_shader_parameter("radius", wrap.view().distance * nearer); material.set_shader_parameter("height", wrap._height() * nearer)
	material.set_shader_parameter("rise", wrap._rise); material.set_shader_parameter("window", window); material.set_shader_parameter("lying", wrap.strip())

func _node(material: ShaderMaterial) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.top_level = true; node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb = AABB(Vector3.ONE * -8.0, Vector3.ONE * 16.0)
	node.material_override = material
	wrap.add_child(node)
	return node

func _dress(page: Dictionary) -> void:
	var under := ShaderMaterial.new()
	under.shader = _shaders.skirt_over if _over else _shaders.skirt
	under.render_priority = -12 if _over else -127 # right after the hole
	under.set_shader_parameter("ink", _paper())
	page.skirt.material_override = under; page.skirt.sorting_offset = -10.0
	var material := ShaderMaterial.new()
	material.shader = _shaders.patch_over if _over else _shaders.patch
	material.render_priority = -12 if _over else 0
	material.set_shader_parameter("words", viewport.get_texture())
	page.node.material_override = material

func _paper() -> Color: return Color(0.045, 0.055, 0.075) if _look == "dark" else BACKGROUND

func _build() -> void:
	_stale = false; _packed_anew = false
	var pages := {}
	for id in _slots:
		if hovered.has(id) or not live.has(id) or _drawn.get(id) != _slots[id].rect: continue
		var place: Dictionary = live[id]
		if not pages.has(place.at): pages[place.at] = []
		pages[place.at].append([place.rect, _slots[id].rect])
	for at in _meshes.keys():
		if not pages.has(at): _meshes[at].node.queue_free(); _meshes[at].skirt.queue_free(); _meshes.erase(at)
	for at in pages:
		if not _meshes.has(at):
			_meshes[at] = {"node": _node(null), "skirt": _node(null)}; _dress(_meshes[at])
		var made := str([pages[at], _page_size(at), wrap.strip(), _density])
		if _meshes[at].get("made", "") == made: continue
		_meshes[at].made = made
		_meshes[at].node.mesh = _sheet(pages[at], _page_size(at), 0.0)
		_meshes[at].skirt.mesh = _sheet(pages[at], _page_size(at), SKIRT_PIXELS / maxf(1.0, _density))

## One quad for each [place on the page, place in the texture], bent along the arc, [wider] window heights larger all round.
func _sheet(patches: Array, extent: Vector2, wider: float) -> ArrayMesh:
	var tool := SurfaceTool.new(); tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var strip: bool = wrap.strip(); var count := 0; var grown := Vector2.ONE * wider / extent.max(Vector2.ONE * 0.001)
	for one in patches:
		var on := Rect2(one[0].position - grown, one[0].size + grown * 2.0); var words := Rect2(one[1].position / SIDE, one[1].size / SIDE)
		var steps := clampi(ceili((on.size.y * extent.y if strip else on.size.x * extent.x) / STEP), 1, 60)
		for step in steps + 1:
			for side in 2:
				var share := Vector2(side, step / float(steps)) if strip else Vector2(step / float(steps), side)
				tool.set_uv(words.position + share * words.size)
				var point := on.position + share * on.size
				tool.add_vertex(Vector3(point.x, point.y, 0))
			if step < steps:
				var n := count + step * 2
				for index in [n, n + 2, n + 1, n + 1, n + 2, n + 3]: tool.add_index(index)
		count += (steps + 1) * 2
	return tool.commit()

# --- Lines ---

static func _box(mesh: ImmediateMesh, rect: Rect2) -> void:
	var corners := [rect.position, Vector2(rect.end.x, rect.position.y), rect.end, Vector2(rect.position.x, rect.end.y), rect.position]
	for edge in 4:
		for step in 8:
			for end in 2:
				var point: Vector2 = corners[edge].lerp(corners[edge + 1], (step + end) / 8.0)
				mesh.surface_add_vertex(Vector3(point.x, point.y, 0))

func _lines(ink: Color, priority: int) -> MeshInstance3D:
	var material := ShaderMaterial.new(); material.shader = _shaders.line; material.render_priority = priority
	material.set_shader_parameter("ink", ink)
	return _node(material)

## The frame of the bubble pointed at; a second line grows along its top while the ray rests there.
func mark(target: Dictionary, progress: float) -> void:
	if target.is_empty():
		_frame_key = ""
		if _frame: _frame.visible = false; _frame.set_meta("shown", "")
		return
	if _frame == null: _frame = _lines(Color.WHITE, 30)
	_frame_key = target.key; _frame_at = target.at
	var shown_now := str([target.key, target.rect, roundi(progress * 20)])
	if _frame.get_meta("shown", "") == shown_now: return
	_frame.set_meta("shown", shown_now)
	_frame.material_override.set_shader_parameter("ink", Color(0.25, 1.0, 0.7) if progress >= 1 else Color(0.4, 0.8, 1.0))
	var mesh := ImmediateMesh.new(); mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	var rect: Rect2 = target.rect; var lift := 0.012 / maxf(0.001, _page_size(target.at).y)
	_box(mesh, rect)
	if progress > 0.0:
		mesh.surface_add_vertex(Vector3(rect.position.x, rect.position.y - lift, 0)); mesh.surface_add_vertex(Vector3(rect.position.x + rect.size.x * progress, rect.position.y - lift, 0))
	mesh.surface_end(); _frame.mesh = mesh

func _outline(list: Array) -> void:
	for node in _outlines.values(): node.queue_free()
	_outlines.clear()
	var pages := {}
	for one in list:
		if not pages.has(one.at): pages[one.at] = ImmediateMesh.new(); pages[one.at].surface_begin(Mesh.PRIMITIVE_LINES)
		_box(pages[one.at], one.balloon)
	for at in pages:
		pages[at].surface_end()
		_outlines[at] = _lines(Color(0.4, 0.8, 1.0, 0.55), 28); _outlines[at].mesh = pages[at]; _outlines[at].visible = false

# --- As the flat layout's ---

func sync(_show: bool) -> void: pass
func visible(show: bool) -> void:
	if not show: hide()

func clear() -> void:
	_wanted.clear(); _todo.clear(); _slots.clear(); _shelf = {}; hovered.clear(); shown = 0; _dirty = false; _dirty_at = 0; _drawn.clear()
	if canvas: canvas.items = []
	for page in _meshes.values(): page.node.queue_free(); page.skirt.queue_free()
	_meshes.clear()

func close() -> void:
	clear(); _fits.clear()
	if viewport: viewport.queue_free(); viewport = null; canvas = null

func shut() -> void:
	close(); mark({}, 0.0); settle([])
	if _frame: _frame.queue_free(); _frame = null
