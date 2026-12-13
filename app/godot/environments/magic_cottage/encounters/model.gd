extends RefCounted
## One indexed batch per pass. Coordinates are metres. The four auxiliary
## values belong to the local joint or particle and are constant per primitive.
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const O := Vector3.ZERO
var high := true
var points := PackedVector3Array()
var colors := PackedColorArray()
var uv := PackedVector2Array()
var uv2 := PackedVector2Array()
var indices := PackedInt32Array()
var kind := Vector2.ZERO
var pair := Vector2.ZERO

func build(_id: String,_glow) -> void:
	pass

func mark(id := 0, a := 0., b := 0., c := 0.) -> void:
	kind = Vector2(id,a)
	pair = Vector2(b,c)

func _point(p: Vector3, color: Color) -> void:
	points.append(p)
	colors.append(color)
	uv.append(kind)
	uv2.append(pair)

func _face(a: int,b: int,c: int) -> void:
	indices.append(a)
	indices.append(b)
	indices.append(c)

func tri(a: Vector3,b: Vector3,c: Vector3,col: Color) -> void:
	var start := points.size()
	_point(a,col)
	_point(b,col)
	_point(c,col)
	_face(start,start+1,start+2)

func quad(a: Vector3,b: Vector3,c: Vector3,d: Vector3,col: Color) -> void:
	strip(a,b,c,d,col,col)

func strip(a: Vector3,b: Vector3,c: Vector3,d: Vector3,col: Color,end: Color) -> void:
	var start := points.size()
	_point(a,col)
	_point(b,col)
	_point(c,end)
	_point(d,end)
	_face(start,start+1,start+2)
	_face(start,start+2,start+3)

func lit(color: Color, amount: float) -> Color:
	return Color(color.r*amount,color.g*amount,color.b*amount,color.a)

func box(p: Vector3,size: Vector3,col: Color,frame := Basis.IDENTITY) -> void:
	var half := frame.scaled_local(size*.5)
	for i in 3:
		var u := half[(i+1)%3]
		var v := half[(i+2)%3]
		for sign_v: float in [-1.,1.]:
			var n := frame[i]*sign_v
			var m := p + half[i]*sign_v
			quad(m-u-v,m+u-v,m+u+v,m-u+v,lit(col,.80+.24*n.y+.09*n.z+.07*n.x))

func rod(a: Vector3,b: Vector3,r: float,tip: float,col: Color,sides := 6) -> void:
	var f := (b-a).normalized()
	var g := f.cross(Y if absf(f.y)<.97 else Z).normalized()
	var h := f.cross(g)
	var start := points.size()
	for i in sides:
		var v := Vector2.from_angle(i*TAU/sides)
		var n := g*v.x+h*v.y
		var c := lit(col,.83+.19*n.y+.12*n.z+.08*n.x)
		_point(a+n*r,c)
		_point(b+n*tip,c)
		var j := start+i*2
		var q := start+((i+1)%sides)*2
		_face(j,j+1,q)
		_face(j+1,q+1,q)
	for i in range(1,sides-1):
		_face(start,start+i*2,start+i*2+2)
		_face(start+1,start+i*2+1,start+i*2+3)

## Cross sections running from tail to nose. Each holds x, y, height and width.
func loft(rows: Array,top: Color,under: Color,sides: int,offset := O,scale_v := 1.) -> void:
	var start := points.size()
	for j in rows.size():
		var row: Vector4 = rows[j]
		for i in sides:
			var v := Vector2.from_angle(i*TAU/sides)
			var tone := top.lerp(under,smoothstep(.05,.72,-v.y))
			tone = lit(tone,.87+.12*v.x+.17*v.y)
			_point(offset + Vector3(row.x,row.y+row.z*v.y,row.w*v.x)*scale_v,tone)
			if j == 0: continue
			var a := start+j*sides+i
			var b := start+j*sides+(i+1)%sides
			_face(a-sides,b-sides,a)
			_face(a,b-sides,b)

func oval(p: Vector3,radii: Vector3,col: Color,sides := 8,rings := 5,frame := Basis.IDENTITY) -> void:
	if not high:
		sides = mini(sides,6)
		rings = mini(rings,4)
	var start := points.size()
	for j in rings+1:
		var v := Vector2.from_angle(PI*j/rings)
		for i in sides:
			var u := Vector2.from_angle(TAU*i/sides)
			var n := Vector3(v.y*u.x,v.x,v.y*u.y)
			var c := lit(col,.80+.24*n.y+.12*n.z+.08*n.x)
			_point(p + frame*(radii*n), c)
			if j == 0: continue
			var a := start+j*sides+i
			var b := start+j*sides+(i+1)%sides
			if j>1: _face(a-sides,b-sides,a)
			if j<rings: _face(a,b-sides,b)

func disk(p: Vector3,u: Vector3,v: Vector3,col: Color,edge: Color,sides := 20) -> void:
	var start := points.size()
	_point(p,col)
	for i in sides:
		var turn := Vector2.from_angle(TAU*i/sides)
		_point(p+u*turn.x+v*turn.y,edge)
		_face(start,start+1+i,start+1+(i+1)%sides)

func ring(p: Vector3,u: Vector3,v: Vector3,ratio: float,col: Color,sides := 20) -> void:
	var start := points.size()
	for i in sides:
		var turn := Vector2.from_angle(TAU*i/sides)
		var radial := u*turn.x+v*turn.y
		_point(p+radial*ratio,col)
		_point(p+radial,col)
		var a := start+i*2
		var b := start+((i+1)%sides)*2
		_face(a,a+1,b)
		_face(a+1,b+1,b)

func surface() -> ArrayMesh:
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	a[Mesh.ARRAY_VERTEX] = points
	a[Mesh.ARRAY_COLOR] = colors
	a[Mesh.ARRAY_TEX_UV] = uv
	a[Mesh.ARRAY_TEX_UV2] = uv2
	a[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,a)
	return mesh
