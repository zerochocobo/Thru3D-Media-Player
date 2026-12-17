extends RefCounted
## CPU geometry shared by the live tail, settled paint and the standalone GLB.
## Distances are metres in canvas space. Godot fronts wind clockwise.
const BANDS := ["ff4666", "ff993e", "ffd74c", "24d5b4", "8161ff"]
const BRUSHES := ["round", "neon", "ribbon", "stars", "lightning", "butterflies"]
const SCATTER := ["stars","butterflies"]
const MIN_WIDTH := 0.15
const Effects := preload("res://scripts/toolbox/doodle_effects.gd")
const BUTTERFLY_FACES := 112
const BLOCK_SEGMENTS := {"ribbon":128,"lightning":64,"butterflies":24}
const SIDES := 8
const FOLD := -0.35
const LIMIT := 100000
const MAX_STROKES := 2048
const MAX_COLORS := 32

static func valid(p: Vector3) -> bool:
	return p.is_finite() and p.length_squared() < 10000.0

static func valid_plane(plane: Plane) -> bool:
	return plane.is_finite() and plane.normal.is_normalized() and absf(plane.d) <= 100.0

static func reflected(p: Vector3, plane: Plane) -> Vector3:
	return p - plane.normal*(2.0*plane.distance_to(p))

static func stroke(id: int, brush: String, color: Color, diameter: float) -> Dictionary:
	return {"id":id, "brush":brush, "color":color, "diameter":diameter,
		"points":PackedVector3Array(), "widths":PackedFloat32Array(), "dirs":PackedVector3Array(), "axes":PackedVector3Array(), "arc":PackedFloat32Array(),
		"stars":PackedVector2Array(), "breaks":PackedByteArray(), "folds":0, "tris":0}

static func push_star(s: Dictionary, p: Vector3, spec: Vector2) -> void:
	s.bounds = AABB(p, Vector3.ZERO) if s.points.is_empty() else s.bounds.expand(p)
	s.points.append(p)
	s.stars.append(spec)
	s.tris += particle_faces(s.brush)

static func particle_faces(kind: String) -> int:
	return BUTTERFLY_FACES if kind == "butterflies" else 16

## Recompute all derived values. A damaged draft cannot provide its own
## triangle counts, normals or mesh indices. A bad stroke invalidates the lot.
static func read(data: Dictionary) -> Array:
	if data.get("version") != 1 or not data.get("strokes") is Array or data.strokes.size() > MAX_STROKES: return []
	var out := []
	var total := 0
	var last := 0
	var colors := {}
	for src in data.strokes:
		if not src is Dictionary or not src.get("id") is int or src.id <= last or src.id > 2147483647: return []
		if src.get("brush") not in BRUSHES or not src.get("points") is PackedVector3Array: return []
		if not src.get("diameter") is float or not (src.diameter >= 0.001 and src.diameter <= 0.25): return []
		if not src.get("color") is Color or not Vector3(src.color.r, src.color.g, src.color.b).is_finite(): return []
		if src.color != src.color.clamp() or src.color.a != 1.0: return []
		var pts: PackedVector3Array = src.points
		if pts.is_empty() or total + 16*pts.size() > LIMIT: return []
		last = src.id
		var s := stroke(last, src.brush, src.color, src.diameter)
		# Old drafts are full width. Scatter already stores the final size of each glyph.
		if src.has("widths") and (s.brush in SCATTER or not src.widths is PackedFloat32Array or src.widths.size() != pts.size()): return []
		if src.has("reflection"):
			var plane: Variant = src.reflection
			if not plane is Plane or not valid_plane(plane): return []
			for point in pts:
				if not valid(reflected(point,plane)): return []
			s.reflection = plane
		if s.brush not in ["stars","ribbon"]: colors[s.color.to_html(false)] = true
		if colors.size() > MAX_COLORS: return []
		if s.brush in SCATTER:
			if not src.get("star_basis") is Basis or not src.star_basis.is_finite() or not src.get("seed") is int: return []
			var frame: Basis = src.star_basis
			if not (frame.transposed()*frame).is_equal_approx(Basis.IDENTITY) or frame.determinant() < 0.0: return []
			if not src.get("stars") is PackedVector2Array or src.stars.size() != pts.size(): return []
			s.star_basis = frame
			s.seed = src.seed
			for i in pts.size():
				var spec: Vector2 = src.stars[i]
				if not valid(pts[i]) or not spec.is_finite() or spec.x <= 0 or spec.x > s.diameter*2.0: return []
				push_star(s, pts[i], spec)
		else:
			for i in pts.size():
				if not valid(pts[i]) or (i and pts[i].distance_squared_to(pts[i-1]) < 1e-10): return []
				var width: float = src.widths[i] if src.has("widths") else 1.0
				if not (width >= MIN_WIDTH and width <= 1.0): return []
				push(s, pts[i], width)
		total += s.tris
		if total > LIMIT: return []
		out.append(s)
	return out

class Surface:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var faces := PackedInt32Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var tuning := Vector2.ZERO
	var effect := false

	func vertex(p: Vector3, n: Vector3) -> void:
		vertices.append(p)
		normals.append(n)
		if effect: uv.append(tuning)

	func triangle(a: int, b: int, c: int) -> void:
		faces.append(a)
		faces.append(b)
		faces.append(c)

	func join(a: int, b: int, c: int, d: int) -> void:
		triangle(a, b, c)
		triangle(b, d, c)

	func append(other: Surface) -> void:
		var offset := vertices.size()
		vertices.append_array(other.vertices)
		normals.append_array(other.normals)
		uv.append_array(other.uv)
		uv2.append_array(other.uv2)
		if not offset:
			faces.append_array(other.faces)
		else:
			for index in other.faces: faces.append(index + offset)

var surfaces := {}

func _surface(key: String) -> Surface:
	if not surfaces.has(key): surfaces[key] = Surface.new()
	return surfaces[key]

func merge(other: RefCounted) -> void:
	for key in other.surfaces: _surface(key).append(other.surfaces[key])

static func colors(key: String) -> Array[Color]:
	if key == "Velvet": return [Color("221f42")]
	if key == "Pearl": return [Color("fff4ce")]
	if key == "Gold": return [Color("ffb72b"), Color("eda117")]
	if key.begins_with("Band"): return [Color(BANDS[int(key.right(1))])]
	var ink := Color(key.get_slice("_", 1))
	if key.begins_with("Bolt"): return [ink.lightened(0.38), ink]
	if key.begins_with("Neon"): return [ink.darkened(0.58), ink]
	return [ink]

func mesh(materials: Dictionary) -> ArrayMesh:
	var result := ArrayMesh.new()
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	for key in surfaces:
		var surface: Surface = surfaces[key]
		arrays[Mesh.ARRAY_VERTEX] = surface.vertices
		arrays[Mesh.ARRAY_NORMAL] = surface.normals
		arrays[Mesh.ARRAY_INDEX] = surface.faces
		arrays[Mesh.ARRAY_TEX_UV] = surface.uv if not surface.uv.is_empty() else null
		arrays[Mesh.ARRAY_TEX_UV2] = surface.uv2 if not surface.uv2.is_empty() else null
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		if not materials.has(key): Effects.material(key, colors(key).back(), materials)
		result.surface_set_material(result.get_surface_count() - 1, materials[key])
	return result

## A rotation-minimising frame. Each append changes only the former end
## tangent. Its predecessor's frame never depends on a future point.
static func _axis(direction: Vector3) -> Vector3:
	var ref := Vector3.UP if absf(direction.y) < 0.9 else Vector3.RIGHT
	return ref.slide(direction).normalized()

## Even a turn below 90° can invert triangles when the next sample is
## much closer than the brush radius. Limit the projected intrusion of
## either ring to less than half of the shortest adjacent segment.
static func would_fold(s: Dictionary, p: Vector3) -> bool:
	var pts: PackedVector3Array = s.points
	var n := pts.size()
	if n < 2: return false
	var delta := p - pts[n-1]
	var dot: float = s.dirs[n-2].dot(delta.normalized())
	if dot < FOLD: return true
	var distance_sq := minf(delta.length_squared(), pts[n-2].distance_squared_to(pts[n-1]))
	return (1.0 - dot)*s.diameter*s.diameter > 1.85*distance_sq

static func push(s: Dictionary, p: Vector3, width: float = 1.0) -> void:
	var pts: PackedVector3Array = s.points
	var n := pts.size()
	var fold := would_fold(s, p)
	pts.append(p)
	s.widths.append(width)
	s.arc.append(s.arc[n-1] + p.distance_to(pts[n-1]) if n else 0.0)
	if n == 0:
		s.bounds = AABB(p, Vector3.ZERO)
		s.tris = 44 if s.brush == "ribbon" else 48
		return
	s.bounds = s.bounds.expand(p)
	var dirs: PackedVector3Array = s.dirs
	var axes: PackedVector3Array = s.axes
	var d := (p - pts[n-1]).normalized()
	s.breaks.append(1 if fold else 0)
	if n == 1 or fold:
		axes.append(_axis(d))
		if fold: s.folds += 1
	else:
		axes.append((Quaternion(dirs[n-2], d) * axes[n-2]).slide(d).normalized())
	dirs.append(d)
	if s.brush == "lightning":
		s.tris = bolt_faces(n)
		return
	s.tris = n * 24 + (1 + s.folds) * 20 if s.brush == "ribbon" else (n + 1 + s.folds) * SIDES * 2

static func _end_frame(s: Dictionary, segment: int, at_start: bool) -> Basis:
	var d: Vector3 = s.dirs[segment]
	var u: Vector3 = s.axes[segment]
	var other := segment - 1 if at_start else segment + 1
	if other >= 0 and other < s.dirs.size() and not s.breaks[maxi(segment,other)]:
		# Both sides of a join (even in two separate chunks) use the exact same ring.
		var before := mini(segment, other)
		var prev: Vector3 = s.dirs[before]
		d = (prev + s.dirs[before+1]).normalized()
		u = (Quaternion(prev, d) * s.axes[before]).slide(d).normalized()
	return Basis(u, d.cross(u), d)

func add(s: Dictionary, first: int = 0, stop: int = -1, simple: bool = false) -> void:
	if not s.has("reflection") or s.brush in SCATTER:
		_emit(s, first, stop, simple)
		return
	var copy: RefCounted = get_script().new()
	copy._emit(s, first, stop, simple)
	copy.reflect(s.reflection)
	merge(copy)

## Both glyphs are symmetric across their local Y axis. Reflect their
## basis once instead of reversing the winding and hinge of every face.
func particle(s: Dictionary, i: int, p: Vector3) -> void:
	var spec: Vector2 = s.stars[i]
	var frame: Basis = s.star_basis * Basis(Vector3.BACK,spec.y)
	if s.has("reflection"):
		var normal: Vector3 = s.reflection.normal
		frame = Basis(-frame.x.bounce(normal),frame.y.bounce(normal),frame.z.bounce(normal))
	if s.brush == "butterflies":
		_butterfly(p,frame,spec.x,s.color.to_html(false))
	else:
		_star(_surface("Gold"),p,frame,spec.x)

## Fixed-size glyphs on a ruler keep their attributes, orientation and
## indices while the hand moves. Reposition only their vertices in bulk.
func cache_particle(s: Dictionary, i: int, slot: int) -> void:
	particle(s,i,Vector3.ZERO)
	if not slot: return
	for buf: Surface in surfaces.values():
		var offset := slot*buf.vertices.size()
		for j in buf.faces.size(): buf.faces[j] += offset

func place_particle(shape: RefCounted, p: Vector3) -> void:
	var move := Transform3D(Basis.IDENTITY,p)
	for key in shape.surfaces:
		var source: Surface = shape.surfaces[key]
		var target := _surface(key)
		target.vertices.append_array(move*source.vertices)
		target.normals.append_array(source.normals)
		target.uv.append_array(source.uv)
		target.uv2.append_array(source.uv2)
		target.faces.append_array(source.faces)

func _emit(s: Dictionary, first: int, stop: int, simple: bool) -> void:
	var pts: PackedVector3Array = s.points
	if s.brush == "lightning":
		_bolt(s, first, stop)
		return
	if s.brush in SCATTER:
		for i in range(first,pts.size() if stop < 0 else stop):
			particle(s,i,reflected(pts[i],s.reflection) if s.has("reflection") else pts[i])
		return
	var radius: float = s.diameter * 0.5 * s.widths[first]
	var rainbow: bool = s.brush == "ribbon"
	var sides := 6 if simple else SIDES
	var ink: Surface
	if not rainbow:
		ink = _surface(("Neon_" if s.brush == "neon" else "Round_") + s.color.to_html(false))
		ink.effect = s.brush == "neon"
		ink.tuning = Vector2(0,radius)
	if pts.size() == 1:
		if rainbow:
			_ribbon(pts[0] - Vector3.RIGHT * radius, pts[0] + Vector3.RIGHT * radius,
				Basis(Vector3.UP, Vector3.BACK, Vector3.RIGHT), Basis(Vector3.UP, Vector3.BACK, Vector3.RIGHT), radius, radius, true, true)
		else: _dot(ink, pts[0], radius, sides)
		return
	var start := -1
	for i in range(first, pts.size() - 1 if stop < 0 else stop):
		var a := _end_frame(s, i, true)
		var b := _end_frame(s, i, false)
		var cap_a: bool = i == 0 or s.breaks[i] != 0
		var cap_b: bool = i == pts.size()-2 or s.breaks[i+1] != 0
		var next_radius: float = s.diameter * 0.5 * s.widths[i+1]
		if rainbow:
			_ribbon(pts[i], pts[i+1], a, b, radius, next_radius, cap_a, cap_b, s.arc[i], s.arc[i+1])
		else:
			if cap_a or start < 0:
				ink.tuning = Vector2(s.arc[i], radius)
				start = _ring(ink, pts[i], a, radius, sides)
				if cap_a: _cap(ink, start, pts[i], -a.z, sides, false)
			ink.tuning = Vector2(s.arc[i+1], next_radius)
			var finish := _ring(ink, pts[i+1], b, next_radius, sides)
			_connect(ink, start, finish, sides)
			if cap_b: _cap(ink, finish, pts[i+1], b.z, sides, true)
			start = finish
		radius = next_radius

static func _ring(buf: Surface, p: Vector3, frame: Basis, radius: float, sides: int, latitude: float = 0.0) -> int:
	var first := buf.vertices.size()
	for j in sides:
		var angle := TAU * j / sides
		var n := (frame.x*cos(angle) + frame.y*sin(angle))*cos(latitude) + frame.z*sin(latitude)
		buf.vertex(p+n*radius, n)
	return first

static func _connect(buf: Surface, a: int, b: int, sides: int) -> void:
	for j in sides:
		var k := (j+1)%sides
		buf.join(a+j, b+j, a+k, b+k)

static func _cap(buf: Surface, ring: int, center: Vector3, normal: Vector3, sides: int, flip: bool, smooth: bool = false) -> void:
	var pole := buf.vertices.size()
	buf.vertex(center, normal)
	var edge := ring
	if not smooth:
		edge = pole+1
		for j in sides: buf.vertex(buf.vertices[ring+j], normal)
	for j in sides:
		var k := (j+1)%sides
		if flip: buf.triangle(pole, edge+k, edge+j)
		else: buf.triangle(pole, edge+j, edge+k)

static func _dot(buf: Surface, p: Vector3, r: float, sides: int) -> void:
	var a := _ring(buf, p, Basis.IDENTITY, r, sides, -PI/4)
	var b := _ring(buf, p, Basis.IDENTITY, r, sides)
	var c := _ring(buf, p, Basis.IDENTITY, r, sides, PI/4)
	_connect(buf, a, b, sides)
	_connect(buf, b, c, sides)
	_cap(buf, a, p + Vector3.FORWARD*r, Vector3.FORWARD, sides, false, true)
	_cap(buf, c, p + Vector3.BACK*r, Vector3.BACK, sides, true, true)

static func _quad(buf: Surface, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, m: Vector3) -> void:
	var idx := buf.vertices.size()
	buf.uv.append_array(PackedVector2Array([Vector2(buf.tuning.x,0),Vector2(buf.tuning.y,0),Vector2(buf.tuning.x,1),Vector2(buf.tuning.y,1)]))
	buf.vertex(a, n)
	buf.vertex(b, m)
	buf.vertex(c, n)
	buf.vertex(d, m)
	buf.join(idx, idx+1, idx+2, idx+3)

## Five solid stripes. Only the outer edges have side walls. Coincident
## interior faces would fight when looking along the ribbon.
func _ribbon(p: Vector3, q: Vector3, a: Basis, b: Basis, ra: float, rb: float, start: bool, finish: bool, d0: float = 0.0, d1: float = 0.0) -> void:
	var ah := a.y * (0.14*ra)
	var bh := b.y * (0.14*rb)
	var x := p - a.x*ra
	var y := q - b.x*rb
	for j in 5:
		var buf := _surface("Band%d" % j)
		buf.tuning = Vector2(d0,d1)
		var u := p + a.x * ((j+1)*0.4-1.0)*ra
		var v := q + b.x * ((j+1)*0.4-1.0)*rb
		_quad(buf, x-ah, y-bh, u-ah, v-bh, -a.y, -b.y)
		_quad(buf, u+ah, v+bh, x+ah, y+bh, a.y, b.y)
		if j == 0: _quad(buf, x+ah, y+bh, x-ah, y-bh, -a.x, -b.x)
		if j == 4: _quad(buf, u-ah, v-bh, u+ah, v+bh, a.x, b.x)
		if start: _quad(buf, x-ah, u-ah, x+ah, u+ah, -a.z, -a.z)
		if finish: _quad(buf, y+bh, v+bh, y-bh, v-bh, b.z, b.z)
		x = u
		y = v

static func _star(buf: Surface, p: Vector3, frame: Basis, r: float) -> void:
	var prev := frame.x * (0.74*r)
	for j in range(1, 9):
		var angle := (j%8) * PI/4
		var edge := (frame.x*(0.74*cos(angle)) + frame.y*sin(angle)) * (0.32*r if j%2 else r)
		for sign_of_z in [-1, 1]:
			var tip: Vector3 = frame.z * r * 0.24 * sign_of_z
			var n: Vector3 = (edge-prev).cross(tip-prev).normalized() * sign_of_z
			var idx := buf.vertices.size()
			buf.vertex(p+prev, n)
			buf.vertex(p+edge, n)
			buf.vertex(p+tip, n)
			for delta: Vector3 in [prev, edge, tip]:
				buf.uv.append(Vector2(delta.x,delta.y))
				buf.uv2.append(Vector2(delta.z,r))
			if sign_of_z < 0: buf.triangle(idx, idx+1, idx+2)
			else: buf.triangle(idx, idx+2, idx+1)
		prev = edge


static func bolt_faces(n: int) -> int:
	return 48 if n == 0 else 32 * (n + (n+1)/4)

## Reuse the fork's centreline for erasing and sampling its thin tip.
static func bolt_radius(s: Dictionary, i: int) -> float:
	return s.diameter*0.22*s.widths[i]

static func bolt_path(s: Dictionary, i: int) -> PackedVector3Array:
	var r := bolt_radius(s,i)
	if s.points.size()==1:
		var p: Vector3 = s.points[0]
		return PackedVector3Array([p+Vector3(2,4,0)*r,p-Vector3.RIGHT*r,p+Vector3.RIGHT*r,p-Vector3(2,4,0)*r])
	var a: Vector3 = s.points[i]
	var b: Vector3 = s.points[i+1]
	r = .5*(r + bolt_radius(s,i+1))
	var axis: Vector3 = s.axes[i]
	var direction: Vector3 = s.dirs[i]
	var side := axis * (1 if sin(2.36*i-0.2)>0 else -1)
	var scale := minf(a.distance_to(b)*0.40,r*3.1)*(0.73+0.27*sin(i*11.0))
	var kink := a.lerp(b,0.51+0.19*sin(i*3.7)) + (side + axis.cross(direction)*sin(i*2.4)*0.6)*scale
	var path := PackedVector3Array([a,kink,b])
	if i%4==2:
		var spur := kink + (side+direction*(0.86+0.41*sin(i*5.3)))*r*4.4
		path.append(spur)
		path.append(spur + (side-direction*0.26)*r*(4.1+1.3*sin(i*2.2)))
	return path

## Each kink is two capped four-sided rods. A thinner fork grows from
## every fourth kink. Using the segment index keeps the fork fixed when
## the live tail rolls into a new batch.
func _bolt(s: Dictionary, first: int, stop: int) -> void:
	var buf := _surface("Bolt_" + s.color.to_html(false))
	buf.effect = true
	var pts: PackedVector3Array = s.points
	if pts.size()==1:
		var r := bolt_radius(s,0)
		var dot := bolt_path(s,0)
		_rod(buf,dot[0],dot[1],r,r,0.0,r*5)
		_rod(buf,dot[1],dot[2],r,r,r*5,r*7)
		_rod(buf,dot[2],dot[3],r,r*.18,r*7,r*12)
		return
	for i in range(first, pts.size()-1 if stop < 0 else stop):
		var path := bolt_path(s,i)
		var ra := bolt_radius(s,i)
		var rb := bolt_radius(s,i+1)
		var r := .5*(ra+rb)
		var t: float = 0.5*(s.arc[i]+s.arc[i+1])
		_rod(buf,path[0],path[1],ra,r,s.arc[i],t)
		_rod(buf,path[1],path[2],r,rb,t,s.arc[i+1])
		if path.size()>3:
			_rod(buf,path[1],path[3],r*0.66,r*0.4,t,t+r*5)
			_rod(buf,path[3],path[4],r*0.4,r*0.055,t+r*5,t+r*10)

static func _rod(buf: Surface, a: Vector3, b: Vector3, ra: float, rb: float, t: float, end_t: float) -> void:
	var d := (b-a).normalized()
	var u := _axis(d)
	var frame := Basis(u,d.cross(u),d)
	a -= d*ra*0.22
	b += d*rb*0.22
	buf.tuning = Vector2(t,ra)
	var start := _ring(buf,a,frame,ra,4)
	_cap(buf,start,a,-d,4,false)
	buf.tuning = Vector2(end_t,rb)
	var finish := _ring(buf,b,frame,rb,4)
	_cap(buf,finish,b,d,4,true)
	_connect(buf,start,finish,4)

const WING := [Vector2(0,.20), Vector2(.35,.60), Vector2(.69,.81), Vector2(.94,.88),
	Vector2(1,.70), Vector2(.96,.38), Vector2(.79,.10), Vector2(.54,-.02),
	Vector2(.71,-.29), Vector2(.61,-.53), Vector2(.49,-.62), Vector2(.29,-.56),
	Vector2(.13,-.45), Vector2(0,-.32)]

static func _roll(x: Vector3, z: Vector3) -> float:
	var ref := _axis(z)
	return atan2(x.dot(z.cross(ref)),x.dot(ref))

## Pattern and cream spots are real, non-overlapping triangles, including
## in Blender. The two wing halves share a hinge at local x = 0.
func _butterfly(p: Vector3, frame: Basis, r: float, hex: String) -> void:
	var edge := _surface("Velvet")
	var fill := _surface("Wing_"+hex)
	var spot := _surface("Pearl")
	var axis := Vector2(_roll(frame.x, frame.z),r)
	for sign_x in [-1,1]:
		var unit := Vector2(r*sign_x,r)
		var pivot := Vector2(.20,.02)*unit
		for i in WING.size():
			var a: Vector2 = WING[i]*unit
			var b: Vector2 = WING[(i+1)%WING.size()]*unit
			var c := pivot.lerp(b,0.76)
			var d := pivot.lerp(a,0.76)
			_patch(fill,p,frame,axis,pivot,c,d)
			if i in [2,4,9]:
				var ab := (a+b)*0.5
				var bc := (b+c)*0.5
				var cd := (c+d)*0.5
				var da := (d+a)*0.5
				_patch(edge,p,frame,axis,da,a,ab)
				_patch(edge,p,frame,axis,ab,b,bc)
				_patch(edge,p,frame,axis,bc,c,cd)
				_patch(edge,p,frame,axis,cd,d,da)
				_patch(spot,p,frame,axis,ab,bc,da)
				_patch(spot,p,frame,axis,da,bc,cd)
			else:
				_patch(edge,p,frame,axis,a,b,c)
				_patch(edge,p,frame,axis,a,c,d)
		var a := Vector2(.012,.20)*unit
		var b := Vector2(.05,.22)*unit
		var c := Vector2(.215,.715)*unit
		var d := Vector2(.18,.68)*unit
		_patch(edge,p,frame,axis,a,b,c)
		_patch(edge,p,frame,axis,a,c,d)

static func _patch(buf: Surface, p: Vector3, frame: Basis, axis: Vector2, a: Vector2, b: Vector2, c: Vector2) -> void:
	var index := buf.vertices.size()
	for local: Vector2 in [a,b,c]:
		buf.vertex(p+frame.x*local.x+frame.y*local.y,frame.z)
		buf.uv.append(local)
		buf.uv2.append(axis)
	if (b-a).cross(c-a) < 0.0: buf.triangle(index,index+1,index+2)
	else: buf.triangle(index,index+2,index+1)

## Reflect the full tube, band or fork. Reversing winding keeps the
## backface rule unchanged.
func reflect(plane: Plane) -> void:
	for key in surfaces:
		var buf: Surface = surfaces[key]
		for i in buf.vertices.size():
			buf.vertices[i] = reflected(buf.vertices[i],plane)
			var n := buf.normals[i]
			buf.normals[i] = n.bounce(plane.normal)
		for i in range(0,buf.faces.size(),3):
			var v := buf.faces[i]
			buf.faces[i] = buf.faces[i+1]
			buf.faces[i+1] = v
