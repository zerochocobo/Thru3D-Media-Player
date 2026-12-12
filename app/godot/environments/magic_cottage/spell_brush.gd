extends Node3D
## All strokes of one shape share a single XR draw, including across both hands.
enum { JEWEL, ROD, RING, PAPER, BELL, MEMBRANE, GLOW, BLOOM, FISH_BODY, CRESCENT }
const LIMITS := [320, 384, 72, 96, 8, 128, 768, 36, 6, 6]
const Shapes := preload("spell_shapes.gd")
var batches: Array[MultiMesh] = []
var counts := PackedInt32Array()
var inks: Array[ShaderMaterial] = []
static var _meshes: Array[Mesh] = []

func set_room_light(level: float) -> void:
	for ink in inks: ink.set_shader_parameter("room_light",level)

static func _make_meshes() -> void:
	var crystal := SphereMesh.new()
	crystal.radius = 1.
	crystal.height = 2.
	crystal.radial_segments = 10
	crystal.rings = 3
	var rod := CylinderMesh.new()
	rod.top_radius = 1.
	rod.bottom_radius = 1.
	rod.height = 1.
	rod.radial_segments = 6
	rod.rings = 0
	var ring := TorusMesh.new()
	ring.inner_radius = .90
	ring.outer_radius = 1.
	ring.rings = 32
	ring.ring_segments = 6
	var triangle := SurfaceTool.new()
	triangle.begin(Mesh.PRIMITIVE_TRIANGLES)
	for vertex in [Vector3.ZERO,Vector3.RIGHT,Vector3.UP]:
		triangle.set_normal(Vector3.BACK)
		triangle.add_vertex(vertex)
	_meshes.assign([crystal, rod, ring, Shapes.page(), bell_mesh(), triangle.commit(), QuadMesh.new(),
			Shapes.flower(), Shapes.koi(), Shapes.moon()])

func _ready() -> void:
	counts.resize(LIMITS.size())
	if _meshes.is_empty(): _make_meshes()
	for shape in _meshes:
		var id := batches.size()
		var ink := ShaderMaterial.new()
		if id == GLOW:
			ink.shader = preload("spell_glow.gdshader")
		else:
			ink.shader = preload("spell_ink.gdshader")
			ink.set_shader_parameter("shape",id)
		inks.append(ink)
		var batch := MultiMesh.new()
		batch.transform_format = MultiMesh.TRANSFORM_3D
		batch.use_colors = true
		batch.use_custom_data = id == GLOW or id == FISH_BODY
		batch.mesh = shape
		batch.instance_count = LIMITS[id]
		batch.visible_instance_count = 0
		batch.custom_aabb = AABB(Vector3(-7., -2., -8.), Vector3(14., 10., 14.))
		var node := MultiMeshInstance3D.new()
		node.multimesh = batch
		node.material_override = ink
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)
		batches.append(batch)

static func bell_mesh() -> ArrayMesh:
	var profile := [Vector2(.08,.88),Vector2(.34,.83),Vector2(.48,.73),Vector2(.53,.63),
		Vector2(.52,.55),Vector2(.49,.51),Vector2(.54,.44),Vector2(.56,.16),Vector2(.64,-.18),
		Vector2(.73,-.30),Vector2(.86,-.36),Vector2(.9,-.47),Vector2(.81,-.49),Vector2(.47,.04)]
	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in range(profile.size()-1):
		for side in 24:
			for corner: Vector2i in [Vector2i(0,0),Vector2i(1,0),Vector2i(0,1),Vector2i(1,0),Vector2i(1,1),Vector2i(0,1)]:
				var p: Vector2 = profile[row+corner.x]
				var angle := TAU*(side+corner.y)/24.
				surface.add_vertex(Vector3(p.x*cos(angle),p.y,p.x*sin(angle)))
	surface.generate_normals()
	return surface.commit()

func begin() -> void:
	counts.fill(0)

func finish() -> void:
	for i in batches.size():
		batches[i].visible_instance_count = counts[i]

func form(kind: int, p: Vector3, axes: Basis, size: Vector3, color: Color) -> void:
	var index := counts[kind]
	if index >= LIMITS[kind]: return
	batches[kind].set_instance_transform(index, Transform3D(axes.scaled_local(size), p))
	batches[kind].set_instance_color(index, color)
	counts[kind] += 1

func jewel(p: Vector3, scale_xyz: Vector3, color: Color, axes := Basis.IDENTITY) -> void:
	form(JEWEL, p, axes, scale_xyz, color)

func bead(p: Vector3, radius: float, color: Color) -> void:
	jewel(p, Vector3.ONE*radius, color)

func line(a: Vector3, b: Vector3, width: float, color: Color) -> void:
	var d := b-a
	var length := d.length()
	if length < .0001: return
	form(ROD, (a+b)*.5, Basis(Quaternion(Vector3.UP,d/length)), Vector3(width,length,width), color)

func hoop(p: Vector3, normal: Vector3, radius: float, color: Color) -> void:
	form(RING, p, Basis(Quaternion(Vector3.UP,normal)), Vector3.ONE*radius, color)

func wing(a: Vector3,b: Vector3,c: Vector3,color: Color) -> void:
	var normal := (b-a).cross(c-a)
	if normal.length_squared()>.00000001:
		form(MEMBRANE,a,Basis(b-a,c-a,normal.normalized()),Vector3.ONE,color)

func halo(p: Vector3,diameter: float,color: Color) -> void:
	_light(p,Basis.IDENTITY,Vector3.ONE*diameter,color,Color(0.,0.,0.))

## All luminous geometry shares one quad batch. INSTANCE_CUSTOM selects its profile
## and holds the taper, or animation phase. No shader clock runs while reading a book.
func _light(p: Vector3,axes: Basis,size: Vector3,color: Color,style: Color) -> void:
	var index := counts[GLOW]
	if index >= LIMITS[GLOW] or color.a <= .001 or size.x < .0001: return
	var batch := batches[GLOW]
	batch.set_instance_transform(index, Transform3D(axes.scaled_local(size), p))
	batch.set_instance_color(index,color)
	batch.set_instance_custom_data(index,style)
	counts[GLOW] = index+1

func glint(p: Vector3,diameter: float,color: Color) -> void:
	_light(p,Basis.IDENTITY,Vector3.ONE*diameter,color,Color(.25,0.,0.))

## Width is the full luminous envelope in metres. The hot core is about a seventh
## of it. Unlike a cylinder, this strip faces each eye about its actual 3D axis.
func streak(a: Vector3,b: Vector3,width: float,color: Color,end_width := -1.) -> void:
	var axis := b-a
	var length := axis.length()
	if length < .0001: return
	var tail := end_width if end_width >= 0. else width
	var span := maxf(maxf(width,tail),.0001)
	_light((a+b)*.5,Basis(Quaternion(Vector3.UP,axis/length)),Vector3(span,length,span),
		color,Color(.5,width/span,tail/span))

## A ringing wave or an engraved portal lies on the actual surface, never billboarded.
func wave(p: Vector3,axes: Basis,radius: float,color: Color,angle := 0.,portal := false) -> void:
	_light(p,axes,Vector3.ONE*radius*2.5,color,Color(1. if portal else .75,fposmod(angle/TAU,1.),0.))
