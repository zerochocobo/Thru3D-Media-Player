extends Node3D
## A drawing in metres relative to this node. The host owns tool input, the
## world transform, persistence and the decision to publish the finished GLB.
const Ink := preload("res://scripts/toolbox/doodle_mesh.gd")
const Model := preload("res://scripts/toolbox/doodle_glb.gd")
const LIMIT := Ink.LIMIT
const CHUNK := 8
const GROUP_SIZE := 3072
const HISTORY := 48

var brush := "round"
var color := Color("33d9ff")
var diameter := 0.012
var star_basis := Basis.IDENTITY
var straight := false
var mirror := false
var mirror_plane := Plane(Vector3.RIGHT,0)
var _line := false
var _glyphs := []
var _glyph_widths := PackedFloat32Array()
var _ruler_profile := PackedVector2Array()
var _width := 1.0
var _start_width := 1.0
var _refine := false
var _ruler_step := 0.0005
var _copies := 1
var _plane := Plane(Vector3.RIGHT,0)

var _strokes := []
var _undo := []
var _redo := []
var _before_erase := []
var _next := 1
var _total := 0
var _full := false
var _groups := {}
var _materials := {}
var _current := {}
var _tail: MeshInstance3D
var _settled := Ink.new()
var _fixed: MeshInstance3D
var _preview := []
var _first := 0
var _last_block: Ink
var _last_key := -1
var _tip := Vector3.ZERO
var _next_star := 0.0
var _rng := RandomNumberGenerator.new()
var _erasing := false

func triangles() -> int:
	return _total + _copies*int(_current.get("tris", 0))

func is_empty() -> bool:
	return _strokes.is_empty() and _current.is_empty()

## Exact settled mesh bounds in canvas space, including the brush radius.
func bounds() -> AABB:
	var box := AABB()
	var first := true
	for group in _groups.values():
		for node in group:
			var part: AABB = node.mesh.get_aabb()
			box = part if first else box.merge(part)
			first = false
	return box

func limit_reached() -> bool:
	return _full or triangles() >= LIMIT or _strokes.size() >= Ink.MAX_STROKES

func near_limit() -> bool:
	return limit_reached() or triangles() >= 85000 or _strokes.size() >= 1800

func can_undo() -> bool:
	return not _undo.is_empty()

func can_redo() -> bool:
	return not _redo.is_empty()

func _remember(previous: Array) -> void:
	_undo.append(previous)
	if _undo.size() > HISTORY: _undo.pop_front()
	_redo.clear()

func undo() -> void:
	end_stroke()
	if not can_undo(): return
	_redo.append(_strokes)
	_change(_undo.pop_back())

func redo() -> void:
	end_stroke()
	if not can_redo(): return
	_undo.append(_strokes)
	_change(_redo.pop_back())

func clear() -> void:
	end_stroke()
	if _strokes.is_empty(): return
	_remember(_strokes)
	_change([])

## Session boundary, unlike the reversible "clear drawing" edit.
func reset() -> void:
	if is_instance_valid(_tail) and not _current.is_empty(): _remove_node(_tail)
	if _fixed: _remove_node(_fixed)
	for node in _preview: _remove_node(node)
	_tail = null
	_fixed = null
	_preview = []
	_settled = Ink.new()
	_current = {}
	_before_erase = []
	_erasing = false
	_next_star = 0.0
	_first = 0
	_tip = Vector3.ZERO
	star_basis = Basis.IDENTITY
	_line = false
	_glyphs.clear()
	_glyph_widths.clear()
	_refine = false
	_copies = 1
	straight = false
	mirror = false
	mirror_plane = Plane(Vector3.RIGHT,0)
	_change([])
	# Discard the draft's colours, but retain the nine compiled programs for
	# new drawings, recovered drafts and subsequent visits to this tool.
	for key in _materials.keys():
		if not _materials[key] is Shader: _materials.erase(key)
	_undo.clear()
	_redo.clear()
	_next = 1

## One real first dab per brush, with the same vertex formats, shaders and
## additive passes as the live tail. Never enter stroke history or the draft.
func brush_samples() -> Node3D:
	var samples := Node3D.new()
	for kind in Ink.BRUSHES:
		var dab := Ink.stroke(1, kind, color, diameter)
		if kind in Ink.SCATTER:
			dab.star_basis = Basis.IDENTITY
			Ink.push_star(dab, Vector3.ZERO, Vector2(diameter * .5, 0))
		else:
			Ink.push(dab, Vector3.ZERO)
		var ink := Ink.new()
		ink.add(dab)
		var item := MeshInstance3D.new()
		item.name = kind
		item.mesh = ink.mesh(_materials)
		item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		# ShaderWarmup shows hidden items only for their own covered frame.
		item.hide()
		samples.add_child(item)
	return samples

func _visual() -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.extra_cull_margin = 0.1
	add_child(node)
	return node

func _remove_node(node: MeshInstance3D) -> void:
	node.visible = false
	node.queue_free()

func _assign_group(s: Dictionary, copies: int = 1) -> void:
	s.group = s.id
	if not _strokes.is_empty():
		var prev: Dictionary = _strokes.back()
		if prev.subtotal + s.tris*copies <= GROUP_SIZE:
			s.group = prev.group
			s.subtotal = prev.subtotal + s.tris*copies
			return
	s.subtotal = s.tris*copies

## History entries share immutable stroke records. Only repaint a block if
## its set of stroke ids changed. A very long stroke gets a block of its own.
func _change(next: Array) -> void:
	_last_key = -1
	_last_block = null
	var old := {}
	var dirty := {}
	for s in _strokes: old[s.id] = s.group
	_strokes = next
	_total = 0
	_full = false
	for s in next:
		_total += s.tris
		if not old.erase(s.id): dirty[s.group] = true
	for group in old.values(): dirty[group] = true
	for key in dirty: _regroup(key)

func _regroup(key: int, fresh: Ink = null) -> void:
	var combined := fresh if fresh else Ink.new()
	if fresh and key == _last_key:
		_last_block.merge(fresh)
		combined = _last_block
	elif not fresh or _current.id != key:
		for s in _strokes:
			if s.group == key and (not fresh or s.id < _current.id): combined.add(s)
	if fresh:
		_last_key = key
		_last_block = combined
	if combined.surfaces.is_empty():
		for node in _groups.get(key, []): _remove_node(node)
		_groups.erase(key)
	else:
		if not _groups.has(key): _groups[key] = [_visual()]
		while _groups[key].size()>1: _remove_node(_groups[key].pop_back())
		_groups[key][0].mesh = combined.mesh(_materials)

func _hit(point: Vector3) -> int:
	if not Ink.valid(point): return -1
	var rubber := maxf(0.01, diameter * 0.8)
	for i in range(_strokes.size()-1, -1, -1):
		var s: Dictionary = _strokes[i]
		var p := point
		if s.has("reflection"):
			p = Ink.reflected(p,s.reflection)
		var reach: float = rubber + s.diameter*(1.8 if s.brush == "butterflies" else 0.5)
		if s.brush == "lightning": reach = rubber + 4.0*s.diameter
		if not (s.bounds as AABB).grow(reach).has_point(p): continue
		var pts: PackedVector3Array = s.points
		if s.brush in Ink.SCATTER:
			for j in pts.size():
				if pts[j].distance_to(p) <= rubber+s.stars[j].x: return i
		elif s.brush == "lightning":
			for j in maxi(1,pts.size()-1):
				if pts.size()>1 and Geometry3D.get_closest_point_to_segment(p,pts[j],pts[j+1]).distance_to(p)>reach: continue
				var path := Ink.bolt_path(s,j)
				var width := maxf(s.widths[j],s.widths[mini(j+1,pts.size()-1)])
				for k in range(1,path.size()):
					var start := path[1] if k==3 and path.size()==5 else path[k-1]
					if Geometry3D.get_closest_point_to_segment(p,start,path[k]).distance_to(p)<=rubber+s.diameter*width*0.4: return i
		else:
			if p.distance_to(pts[0]) <= rubber + s.diameter*s.widths[0]*.5: return i
			for j in range(1, pts.size()):
				var near := Geometry3D.get_closest_point_to_segment(p, pts[j-1], pts[j])
				if p.distance_to(near) > reach: continue
				var t := near.distance_to(pts[j-1]) / pts[j].distance_to(pts[j-1])
				if p.distance_to(near) <= rubber + s.diameter*.5*lerpf(s.widths[j-1],s.widths[j],t): return i
	return -1

func can_erase(point: Vector3) -> bool:
	return _hit(point) >= 0

func swatch_at(point: Vector3) -> Dictionary:
	var index := _hit(point)
	if index < 0: return {}
	var s: Dictionary = _strokes[index]
	return {"brush":s.brush, "color":s.color, "diameter":s.diameter}

func _erase(p: Vector3) -> void:
	var index := _hit(p)
	if index < 0: return
	if _before_erase.is_empty(): _before_erase = _strokes
	var kept := _strokes.duplicate()
	kept.remove_at(index)
	_change(kept)

func _valid_pair(point: Vector3) -> bool:
	return Ink.valid(point) and (_copies == 1 or Ink.valid(Ink.reflected(point,_plane)))

func begin_stroke(point: Vector3, width: float = 1.0) -> bool:
	if _erasing or not _current.is_empty() or not Ink.valid(point): return false
	if brush == "eraser":
		_erasing = true
		_erase(point)
		return true
	if brush not in Ink.BRUSHES or not is_finite(diameter) or not is_finite(width): return false
	_line = straight
	_refine = false
	# Ignore less than half a millimetre of physical movement even when
	# the drawing is shrunk to a twentieth of its original size.
	if _line:
		var scale_x := global_basis.x.length() if is_inside_tree() else 1.0
		_ruler_step = clampf(0.0005*XRServer.world_scale/maxf(scale_x,0.001),0.0005,0.01)
	_plane = mirror_plane
	_copies = 2 if mirror else 1
	if mirror and (not Ink.valid_plane(_plane) or not _valid_pair(point)): return false
	var dot := Ink.particle_faces(brush) if brush in Ink.SCATTER else 48
	if _strokes.size()+_copies > Ink.MAX_STROKES or _total + dot*_copies > LIMIT:
		_full = true
		return false
	var swatch := Color.WHITE if brush in ["stars", "ribbon"] else Color(color.to_html(false))
	if brush not in ["stars","ribbon"]:
		var palette := {}
		for s in _strokes:
			if s.brush not in ["stars","ribbon"]: palette[s.color] = true
		if not palette.has(swatch) and palette.size() >= Ink.MAX_COLORS:
			_full = true
			return false
	_full = false
	_current = Ink.stroke(_next, brush, swatch, clampf(diameter, 0.001, 0.25))
	_width = clampf(width,Ink.MIN_WIDTH,1.0)
	_start_width = _width
	_ruler_profile.clear()
	_next += 1
	_tip = point
	_first = 0
	if brush in Ink.SCATTER:
		_current.seed = randi()
		_rng.seed = _current.seed
		_current.star_basis = star_basis.orthonormalized()
		_star(point, true, _width)
	else: Ink.push(_current, point, _width)
	_tail = _visual()
	_paint()
	return true

func _star(point: Vector3, first: bool, width: float) -> void:
	var size: float = _current.diameter
	var offset := Vector3.ZERO
	if not first and not _line:
		offset = Vector3(_rng.randf_range(-0.25, 0.25), _rng.randf_range(-0.25, 0.25), _rng.randf_range(-0.25, 0.25)) * size
	var fly: bool = _current.brush == "butterflies"
	var scale := 3.5 if fly else 1.0
	# Keep density and the triangle budget independent of trigger travel.
	var spec := Vector2(scale*size*width*(0.5 if first else _rng.randf_range(0.28 if fly else 0.21, 0.5)), _rng.randf_range(-0.52, 0.52))
	Ink.push_star(_current, point+offset if _valid_pair(point+offset) else point, spec)
	_next_star = scale*size * _rng.randf_range(1.2, 1.8)

func _scatter(point: Vector3, previous_width: float) -> void:
	var distance := point.distance_to(_tip)
	# Do not accumulate the arc length of a motionless hand's jitter.
	if distance < clampf(_current.diameter*0.2, 0.002, 0.005): return
	var direction := (point-_tip)/distance
	var span := distance
	var changed := false
	# After a tracking jump or while working at very small scale, spread
	# a bounded number of particles across this frame's travelled span.
	var remaining := 2 if _current.brush=="butterflies" else 6
	while distance >= _next_star and remaining>0:
		if triangles() + Ink.particle_faces(_current.brush)*_copies > LIMIT:
			_full = true
			break
		var step := maxf(_next_star,distance/remaining)
		_tip += direction*step
		distance -= step
		remaining -= 1
		_star(_tip, false, lerpf(previous_width, _width, 1.0-distance/span))
		changed = true
	_next_star -= distance
	_tip = point
	if changed and not _line: _paint()

## Keep pressure changes by distance along the ruler. Re-aiming the
## line moves them with it, and easing off only tapers the very end.
func _ruler_sample(length: float) -> void:
	while not _ruler_profile.is_empty() and _ruler_profile[-1].x >= length-.001:
		_ruler_profile.resize(_ruler_profile.size()-1)
	if length < .001: return
	_ruler_profile.append(Vector2(length,_width))
	var n := _ruler_profile.size()
	if n < 2: return
	# Uniform lines still use one segment. Bound the work on a long drag
	# by discarding the sample best predicted by its two neighbours.
	var best := INF
	var remove := -1
	var a := Vector2(0,_start_width)
	for i in n-1:
		var b := _ruler_profile[i]
		var c := _ruler_profile[i+1]
		var error := absf(b.y - lerpf(a.y,c.y,(b.x-a.x)/(c.x-a.x)))
		if error < best:
			best = error
			remove = i
		a = b
	if best < .005 or n > 12: _ruler_profile.remove_at(remove)

func _ruler_width(distance: float) -> float:
	var a := Vector2(0,_start_width)
	for b in _ruler_profile:
		if distance <= b.x: return lerpf(a.y,b.y,(distance-a.x)/(b.x-a.x))
		a = b
	return _width

## The ruler replaces a provisional line. Moving the tip back after
## reaching the budget must still be able to shorten it.
func _preview_line(point: Vector3) -> void:
	var s := _current
	var origin: Vector3 = s.points[0]
	var length := point.distance_to(origin)
	_current = Ink.stroke(s.id,s.brush,s.color,s.diameter)
	_full = false
	_tip = origin
	if s.brush in Ink.SCATTER:
		_current.seed = s.seed
		_current.star_basis = s.star_basis
		_rng.seed = s.seed
		_star(origin,true,_start_width)
		var fly: bool = s.brush == "butterflies"
		# Bound the amount rebuilt on a ruler drag, still cover its full
		# length. Settled and freehand particles keep the ordinary budget.
		var spacing: float = s.diameter*(5.25 if fly else 1.5)
		var target := mini(roundi(length/spacing), 14 if fly else 40)
		var ready := _glyphs.size()/_copies-1
		var steps := mini(target,ready+(1 if fly else 4))
		_refine = steps < target
		for i in range(1,steps+1):
			if triangles()+Ink.particle_faces(s.brush)*_copies>LIMIT:
				_full = true
				break
			# Reposition cached glyphs with their original sizes. Newly
			# added ones use the pressure when the ruler reached that slot.
			if _glyph_widths.size() < i: _glyph_widths.append(_width)
			_star(origin.lerp(point,float(i)/steps),false,_glyph_widths[i-1])
	else:
		Ink.push(_current,origin,_start_width)
		_ruler_sample(length)
		if length >= .001:
			var bolt: bool = s.brush == "lightning"
			var steps := clampi(ceili(length/(s.diameter*1.85)),1,16) if bolt else _ruler_profile.size()
			for i in range(1,steps+1):
				var faces := Ink.bolt_faces(i) if bolt else (i*24+20 if s.brush=="ribbon" else (i+1)*16)
				if _total+faces*_copies>LIMIT:
					_full = true
					break
				var t := float(i)/steps if bolt else _ruler_profile[i-1].x/length
				var width := _ruler_width(length*t) if bolt else _ruler_profile[i-1].y
				Ink.push(_current, point if i==steps else origin.lerp(point,t), width)
	_tip = point
	_paint()

func extend_stroke(point: Vector3, width: float = 1.0) -> void:
	if not Ink.valid(point) or not is_finite(width): return
	if _erasing:
		_erase(point)
		return
	if _current.is_empty() or not _valid_pair(point): return
	var previous_width := _width
	_width = clampf(width,Ink.MIN_WIDTH,1.0)
	# A stationary dab grows as the trigger is squeezed. Lifting in
	# place must not shrink the whole dot or append coincident rings.
	if _current.points.size() == 1 and _width > _start_width and point.distance_to(_current.points[0]) < .001:
		_start_width = _width
		if _current.brush in Ink.SCATTER:
			_current.stars[0].x = _current.diameter * _width * (1.75 if _current.brush == "butterflies" else .5)
			_glyphs.clear()
		else: _current.widths[0] = _width
		_paint()
		return
	if _line:
		if (_refine and not _full) or point.distance_to(_tip) >= _ruler_step: _preview_line(point)
		return
	if _full: return
	if _current.brush in Ink.SCATTER:
		_scatter(point, previous_width)
		return
	_tip = point
	var pts: PackedVector3Array = _current.points
	var prev := pts[pts.size()-1]
	var distance := prev.distance_to(point)
	var spacing := clampf(_current.diameter*0.44, 0.0025, 0.011)
	if _current.brush == "lightning": spacing = _current.diameter*1.85
	if distance < spacing: return
	# A light filter near rest. Leave quick flicks and sharp corners alone.
	var weight := lerpf(0.72, 1.0, clampf(distance/spacing-1.0, 0.0, 1.0))
	if pts.size() >= 2 and (point-prev).normalized().dot(_current.dirs[pts.size()-2]) < 0.8: weight = 1.0
	_append(prev.lerp(point, weight))

func _append(point: Vector3) -> void:
	var count: int = _current.points.size()
	var ribbon: bool = _current.brush == "ribbon"
	var added := 24 if ribbon else 16
	if Ink.would_fold(_current, point):
		added += 20 if ribbon else 16
	if _current.brush == "lightning": added = Ink.bolt_faces(count)-_current.tris
	if count > 1 and triangles() + added*_copies > LIMIT:
		_full = true
		return
	Ink.push(_current, point, _width)
	_paint()

## Leave a point of look-ahead before sealing a chunk. This keeps the
## outgoing frame and cap decision identical to a full rebuild on export.
func _paint_into(batch: Ink, stop: int = -1) -> void:
	if _line and _current.brush in Ink.SCATTER:
		var other := _current.duplicate()
		other.reflection = _plane
		for i in _current.points.size():
			var p: Vector3 = _current.points[i]
			for side in _copies:
				var slot: int = i*_copies+side
				if slot == _glyphs.size():
					var glyph := Ink.new()
					glyph.cache_particle(_current if not side else other,i,slot)
					_glyphs.append(glyph)
				batch.place_particle(_glyphs[slot],Ink.reflected(p,_plane) if side else p)
		return
	if _copies == 2 and _current.brush not in Ink.SCATTER:
		var copy := Ink.new()
		copy.add(_current,_first,stop)
		batch.merge(copy)
		copy.reflect(_plane)
		batch.merge(copy)
		return
	batch.add(_current, _first, stop)
	if _copies == 2:
		var twin := _current.duplicate()
		twin.reflection = _plane
		batch.add(twin,_first,stop)

func _paint() -> void:
	var count: int = _current.points.size() - (0 if _current.brush in Ink.SCATTER else 1)
	var size := 2 if _current.brush == "butterflies" else CHUNK
	while not _line and count - _first > size:
		_paint_into(_settled, _first+size)
		_first += size
		if not _fixed: _fixed = _visual()
		_fixed.mesh = _settled.mesh(_materials)
		# A long stroke keeps completed blocks instead of re-uploading
		# the entire mesh on trigger release.
		var segments := int(Ink.BLOCK_SEGMENTS.get(_current.brush,192))
		if _first % segments == 0:
			_preview.append(_fixed)
			_fixed = null
			_settled = Ink.new()
	var tail := Ink.new()
	_paint_into(tail)
	_tail.mesh = tail.mesh(_materials)

func end_stroke() -> void:
	if _erasing:
		_erasing = false
		if not _before_erase.is_empty():
			_remember(_before_erase)
			_before_erase = []
	if _current.is_empty(): return
	var pts: PackedVector3Array = _current.points
	if not _line and not _full and _current.brush not in Ink.SCATTER and pts[pts.size()-1].distance_to(_tip) >= 0.001:
		_append(_tip)
	_remember(_strokes.duplicate())
	_assign_group(_current, _copies)
	_strokes.append(_current)
	if _copies == 2:
		var twin := _current.duplicate()
		twin.id = _next
		twin.reflection = _plane
		_next += 1
		_strokes.append(twin)
	_total += _current.tris*_copies
	_paint_into(_settled)
	_glyphs.clear()
	_glyph_widths.clear()
	if _preview.is_empty():
		_regroup(_current.group, _settled)
		_remove_node(_tail)
	else:
		_tail.mesh = _settled.mesh(_materials)
		_preview.append(_tail)
		_groups[_current.group] = _preview
		_preview = []
	if _fixed: _remove_node(_fixed)
	_fixed = null
	_settled = Ink.new()
	_current = {}

## Only finished strokes, with no live nodes, derived frames, poses or music.
func snapshot() -> Dictionary:
	var rows := []
	for s in _strokes:
		var item := {"id":s.id, "brush":s.brush, "diameter":s.diameter, "color":s.color, "points":s.points.duplicate()}
		if s.has("reflection"): item.reflection = s.reflection
		if s.brush in Ink.SCATTER:
			item.merge({"seed":s.seed, "star_basis":s.star_basis, "stars":s.stars.duplicate()})
		elif s.widths.count(1.0) != s.widths.size():
			item.widths = s.widths.duplicate()
		rows.append(item)
	return {"version":1, "strokes":rows}

func restore(data: Dictionary) -> bool:
	var rows := Ink.read(data)
	if rows.is_empty() and (data.get("version") != 1 or not data.get("strokes") is Array or not data.strokes.is_empty()): return false
	reset()
	var dirty := {}
	for s in rows:
		_assign_group(s)
		_strokes.append(s)
		_next = s.id + 1
		_total += s.tris
		dirty[s.group] = true
	for key in dirty: _regroup(key)
	return true

## Safe to bind to a worker with an isolated snapshot and a unique new path.
static func export_snapshot(data: Dictionary, path: String, simplify: bool = false) -> Dictionary:
	return Model.write(data, path, simplify)

func export_glb(path: String, simplify: bool = false) -> Dictionary:
	end_stroke()
	return export_snapshot(snapshot(), path, simplify)
