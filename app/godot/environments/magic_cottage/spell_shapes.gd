extends RefCounted
## Small, reusable surfaces for the shared spell brush. Built during prewarm, never
## per cast. The paint and the mesh live in the same local frame in both eyes.

static func _surface() -> SurfaceTool:
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	return surface

static func _vertex(surface: SurfaceTool, p: Vector3, color: Color, uv := Vector2.ZERO) -> void:
	surface.set_color(color)
	surface.set_uv(uv)
	surface.add_vertex(p)

static func _finish(surface: SurfaceTool) -> ArrayMesh:
	surface.generate_normals()
	surface.index()
	return surface.commit()

const QUAD := [Vector2(0,0),Vector2(1,0),Vector2(0,1),Vector2(1,0),Vector2(1,1),Vector2(0,1)]

static func page() -> ArrayMesh:
	var tool := _surface()
	for x in 6:
		for y in 3:
			for corner: Vector2 in QUAD:
				var uv := (Vector2(x,y)+corner)/Vector2(6,3)
				var p := uv-Vector2.ONE*.5
				var curl := .46*p.x*p.x + .28*p.x*p.y + .035*sin(uv.x*TAU)
				_vertex(tool,Vector3(p.x,p.y,curl),Color.WHITE,uv)
	return _finish(tool)

## Three whorls. The lip of each petal rolls out, while its sides cup the centre.
static func flower() -> ArrayMesh:
	var tool := _surface()
	for row in 3:
		var count := 7-row*2
		for k in count:
			var angle := k*TAU/count + row*.53
			var axes := Basis(Vector3.BACK,angle)
			for x in 4:
				for y in 3:
					for corner: Vector2 in QUAD:
						var across := (x+corner.x)*.5-1.
						var u := (y+corner.y)/3.
						var radius := .095 + u*(.88-.255*row) - across*across*u*.18
						var width := (.51-.09*row)*sin(u*2.22+.19)
						var height := .1+row*.075+(.33+.19*row)*sin(u*1.91)+.12*across*across
						var p := axes*Vector3(radius,across*width,height-.14*pow(u,5.))
						var shade := Color("a11741").lerp(Color("ffc4b4"),u*(.96-row*.17))
						_vertex(tool,p,shade)
	return _finish(tool)

## The body is continuous from snout to tail. UV.x carries the distance along
## the spine for the travelling wave, UV.y opens the paired pectoral fins.
static func koi() -> ArrayMesh:
	var tool := _surface()
	const SECTIONS := [Vector2(-.197,.008),Vector2(-.180,.035),Vector2(-.149,.049),
		Vector2(-.085,.057),Vector2(-.02,.054),Vector2(.060,.041),Vector2(.115,.022),Vector2(.156,.013)]
	for j in SECTIONS.size()-1:
		for i in 14:
			for corner: Vector2 in QUAD:
				var section: Vector2 = SECTIONS[j+int(corner.x)]
				var a := TAU*(i+corner.y)/14.
				var radius := section.y
				var p := Vector3(cos(a)*radius,sin(a)*radius*1.18,section.x)
				var shade := Color("ffefce") if p.y>-.015 else Color("f8d4a1")
				_vertex(tool,p,shade,Vector2((p.z+.197)/.353,0))
	for side: float in [-1.,1.]:
		_fin(tool,Vector3(side*.042,-.009,-.113),Vector3(side*.052,-.024,-.041),
			Vector3(side*.115,-.045,-.013),Vector3(side*.085,-.034,.011),side)
		var tip := Vector3(0,side*.082,.295)
		_fin(tool,Vector3(0,side*.014,.132),Vector3(0,0,.148),tip,Vector3(.005,0,.222),0)
	_fin(tool,Vector3(0,.058,-.085),Vector3(0,.035,.091),Vector3(0,.124,.002),Vector3(0,.069,.085),0)
	return _finish(tool)

static func _fin(tool: SurfaceTool,a: Vector3,b: Vector3,c: Vector3,d: Vector3,side: float) -> void:
	for i in 8:
		for j in 3:
			for corner: Vector2 in QUAD:
				var u := (i+corner.x)/8.
				var v := (j+corner.y)/3.
				var p := a.lerp(b,u).lerp(c.lerp(d,u),v)
				p.z += sin(PI*u)*.015*v
				p.y += sin(PI*v)*.005 - absf(side)*sin(PI*u)*.014*v
				var hue := Color("f49b52").lerp(Color("fff2dc"),v).darkened(.11*fmod(i+corner.x,2.))
				_vertex(tool,p,hue,Vector2((p.z+.197)/.353,side*v))

## The two faces meet along pointed horns, with a raised ridge along the middle.
static func moon() -> ArrayMesh:
	var tool := _surface()
	for j in 4:
		for i in 32:
			for corner: Vector2 in QUAD:
				var u := (i+corner.x)/32.
				var a := lerpf(-2.23,2.23,u)
				var t := (j+corner.y)*PI*.5
				var width := .049*sin(u*PI)
				var radius := .144 + width*cos(t)
				var p := Vector3(cos(a)*radius,sin(a)*radius,width*.55*sin(t))
				var hue := Color("dfa551").lerp(Color("fff6c8"),absf(sin(t)))
				_vertex(tool,p,hue)
	return _finish(tool)
