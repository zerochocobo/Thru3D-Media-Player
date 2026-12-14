extends RefCounted
## A tray and its contents share one coloured mesh. UV selects the rigid part
## and focus group. Painted highlights follow crystal_stand.gd.
const DARK := Color("291a21")
const WOOD := Color("985237")
const COPPER := Color("ac5f2c")
const GOLD := Color("e2ab57")
const GILT := Color("ffdc91")
const INK := Color("14233b")
const BLUE := Color("32669a")
const TEAL := Color("38aaa1")
const ICE := Color("9bede2")
const BONE := Color("ffead0")
const RED := Color("bc3821")
const UP := Vector3.UP
const X := Vector3.RIGHT
const Z := Vector3.BACK
const FACE := Basis(Vector3.RIGHT, Vector3.BACK, Vector3.DOWN)
var points := PackedVector3Array()
var normals := PackedVector3Array()
var gloss := .36
var colors := PackedColorArray()
var tags := PackedVector2Array()
var indices := PackedInt32Array()
var tag := Vector2.ZERO
var high := false
var distant := false

func part(number: int, focus := 0) -> void:
	tag = Vector2(number, focus)

func mesh() -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_TEX_UV] = tags
	arrays[Mesh.ARRAY_INDEX] = indices
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m

func point(p: Vector3, c: Color, normal := Vector3.ZERO) -> void:
	points.append(p)
	normals.append(UP if normal == Vector3.ZERO else normal)
	# Alpha is a material coefficient. All these batches remain opaque.
	colors.append(Color(c,0. if normal == Vector3.ZERO else gloss))
	tags.append(tag)

func face(a: int, b: int, c: int, d: int) -> void:
	indices.append_array(PackedInt32Array([a,b,c,c,d,a]))

func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, paint: Color, end: Color) -> void:
	var i := points.size()
	point(a, paint)
	point(b, paint)
	point(c, end)
	point(d, end)
	face(i, i+1, i+2, i+3)

func box(p: Vector3, size: Vector3, paint: Color, frame := Basis.IDENTITY) -> void:
	var h := frame.scaled_local(size * .5)
	for i in 3:
		var x := h[(i+1)%3]
		var z := h[(i+2)%3]
		for s: float in [-1.,1.]:
			var q := p + h[i]*s
			var tint := paint.darkened(.23 - frame[i].dot(Vector3(-.12,.23,.08))*s)
			quad(q-x-z, q+x-z, q+x+z, q-x+z, tint, tint)

func along(axis: Vector3) -> Basis:
	var y := axis.normalized()
	var x := y.cross(X if absf(y.x)<.94 else Z).normalized()
	return Basis(x,y,x.cross(y))

## Revolve [height, radius, colour] rows around local Y.
func turn(p: Vector3, profile: Array, sides := 14, frame := Basis.IDENTITY) -> void:
	if distant:
		sides = clampi(roundi(sides*.41),4,11)
	elif not high: sides = maxi(5,roundi(sides*.76))
	var last := 0
	var previous_cap := false
	var axes: Array[Vector3] = []
	var shine := PackedFloat32Array()
	for i in sides:
		var a := TAU*i/sides
		var u := frame.x*cos(a) + frame.z*sin(a)
		axes.append(u)
		var d := u.normalized()
		shine.append(.72+.12*d.z-.10*d.x+.16*d.y+.34*pow(maxf(0.,d.dot(Vector3(-.65,.15,.74))),13.))
	for j in profile.size():
		var row: Array = profile[j]
		var center := p + frame.y*float(row[0])
		var r := float(row[1])
		var c: Color = row[2]
		var cap := r == 0.
		var first := points.size()
		if cap: point(center,c)
		else:
			var lo: Array = profile[maxi(0,j-1)]
			var hi: Array = profile[mini(j+1,profile.size()-1)]
			var slope := clampf((float(lo[1])-float(hi[1]))/maxf(.0001,absf(float(hi[0])-float(lo[0]))),-1.,1.)
			for i in sides:
				point(center+axes[i]*r,c.darkened(1.-shine[i]),(axes[i].normalized()+frame.y.normalized()*slope).normalized())
		if j>0:
			for i in sides:
				var k := (i+1)%sides
				if previous_cap or cap:
					indices.append(last if previous_cap else first)
					indices.append((first if previous_cap else last)+i)
					indices.append((first if previous_cap else last)+k)
				else: face(last+i,last+k,first+k,first+i)
		previous_cap = cap
		last = first

func rod(a: Vector3, b: Vector3, r: float, color: Color, sides := 8, tip := -1.) -> void:
	var d := a.distance_to(b)
	if d < .00001: return
	var edge := tip if tip >= 0. else r
	turn(a,[[0.,0.,color],[0.,r,color],[d,edge,color],[d,0.,color]],sides,along(b-a))

func oval(p: Vector3, radii: Vector3, c: Color, frame := Basis.IDENTITY, sides := 10) -> void:
	turn(p,[[-1.,0.,c.darkened(.53)],[-.67,.74,c.darkened(.26)],[0.,1.,c],
		[.66,.75,c.lightened(.09)],[1.,0.,c.lightened(.32)]],sides,frame.scaled_local(radii))

func hoop(p: Vector3, radius: float, wire: float, c: Color, frame := Basis.IDENTITY,
		sides := 24, start := 0., end := TAU) -> void:
	var n := 3 if distant else 6 if high else 4
	if distant: sides = maxi(6,roundi(sides*.42))
	elif not high: sides = maxi(10,roundi(sides*.75))
	for i in sides+1:
		var theta := lerpf(start,end,float(i)/sides)
		var u := frame.x*cos(theta)+frame.z*sin(theta)
		var first := points.size()
		for j in n:
			var a := TAU*j/n
			var normal := u*cos(a)+frame.y*sin(a)
			point(p+u*radius+normal*wire,c.darkened(.18-normal.dot(Vector3(-.19,.33,.09))),normal.normalized())
			if i:
				var b := first+j
				var k := first+(j+1)%n
				face(b-n,k-n,k,b)
