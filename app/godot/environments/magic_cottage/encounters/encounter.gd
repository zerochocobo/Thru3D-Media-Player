extends Node3D
## Occasional visitors. The room, not the visitor, owns the clock, visibility,
## light and audio. No processes, physics, shadow maps or per-frame mesh edits.
const Model = preload("model.gd")
const Ocean = preload("ocean.gd")
const Forest = preload("forest.gd")
const Flight = preload("flight.gd")
const SkyEffects = preload("sky.gd")
const SOLID = preload("solid.gdshader")
const SOFT = preload("soft.gdshader")
const TIMES := {
	"deep_sea":22., "starship":18., "city_loft":16., "snow_cabin":20.,
	"tree_house":10., "scholar_studio":11., "sun_temple":15.,
	"captains_cabin":10., "desert_tent":14., "tea_house":18., "crystal_cave":16.
}

var focus := Vector3.ZERO
var strength := 0.
var duration := 0.
const POSTS := [-5.12,-3.17,-1.44,.18,1.79,3.43]
# Top rims of the six tapered posts in tree_house/room.res.
const HEIGHTS := [.96345,.871,.83687,.83545,.90372,.86603]
var _id := ""
var _passes: Array[ShaderMaterial] = []

func setup(id: String, high: bool) -> void:
	visible = false
	_id = id
	duration = TIMES.get(id,0.)
	var opaque: Model
	var glow := Model.new()
	match id:
		"deep_sea", "captains_cabin", "crystal_cave": opaque = Ocean.new()
		"snow_cabin", "tree_house": opaque = Forest.new()
		"starship", "city_loft", "scholar_studio", "sun_temple": opaque = Flight.new()
		"desert_tent", "tea_house": opaque = SkyEffects.new()
		_: return
	opaque.high = high
	opaque.build(id,glow)
	_install(opaque,SOLID)
	_install(glow,SOFT)
	sample(0.)

func _install(data: Model, shader: Shader) -> void:
	if data.indices.is_empty(): return
	var mesh_node := MeshInstance3D.new()
	mesh_node.mesh = data.surface()
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh_node.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	var material := ShaderMaterial.new()
	material.shader = shader
	_passes.append(material)
	mesh_node.material_override = material
	# Leave space for wing strokes, jumps, drifting particles and falling stars.
	mesh_node.custom_aabb = mesh_node.mesh.get_aabb().grow(12. if _id in ["crystal_cave","desert_tent","captains_cabin"] else 2.5)
	add_child(mesh_node)

func light(rgb: Vector3) -> void:
	for material in _passes:
		material.set_shader_parameter(&"room_light",rgb)

func _whale(t: float) -> Vector3:
	# Rise outside the forward rib before banking into the barrel roof.
	return Vector3(44.*t-22.-12.8*smoothstep(.43,.94,t),
		4.75+4.6*smoothstep(.37,.635,t),-10.65+18.*smoothstep(.472,.853,t))

func _face_path(dir: Vector3) -> Basis:
	var axis := dir.normalized()
	var side := axis.cross(Vector3.UP).normalized()
	return Basis(axis,side.cross(axis),side)

func sample(seconds: float) -> void:
	if duration <= 0.: return
	var s := clampf(seconds,0.,duration)
	var u := s/duration
	var travel := 0.
	var wait := 0.
	var f := Basis.IDENTITY
	var p := Vector3.ZERO
	var offset := Vector3.ZERO
	strength = smoothstep(.02,.42,u)*(1.-smoothstep(.64,.98,u))
	match _id:
		"deep_sea":
			p = _whale(u)
			f = _face_path(_whale(u+.001)-_whale(u-.001))*Basis(Vector3.RIGHT,.11*sin(7.*u))
		"city_loft":
			p = Vector3(62.*u-31.,5.1+1.9*cos(TAU*u)+.15*sin(s*1.9),-14.5+2.5*sin(u*PI))
			f = Basis(Vector3.UP,.25*u-.17)*Basis(Vector3.RIGHT,.12*sin(TAU*u))
		"starship":
			p = Vector3(86.*u-43.,5.65+1.25*cos(u*TAU),-16.5+2.7*sin(PI*u))
			f = Basis(Vector3.UP,.25*u-.13)*Basis(Vector3.RIGHT,.075)
		"snow_cabin":
			var theta := (minf(u,.36)+maxf(u-.62,0.)-.36)*3.06
			travel = theta*10.7
			wait = smoothstep(.32,.40,u)*(1.-smoothstep(.56,.65,u))
			p = Vector3(10.7*sin(theta),.463,1.82-10.7*cos(theta))
			f = Basis(Vector3.UP,-theta)
			offset.y = 1.14
		"tree_house":
			var progress := 3.*minf(1.,u/.4)+2.*maxf(0.,u-.66)/.34
			var span := mini(4,floori(progress))
			var a := progress-span
			var jump := clampf((a-.19)/.74,0.,1.)
			travel = sin(PI*jump)
			wait = smoothstep(.39,.46,u)*(1.-smoothstep(.57,.67,u))
			p = Vector3(lerpf(POSTS[span],POSTS[span+1],jump),
				lerpf(HEIGHTS[span],HEIGHTS[span+1],jump)-.009+travel*.55,-5.19)
			p.y -= 1.52*(1.-smoothstep(.0,.038,u)+smoothstep(.988,1.,u))
			f = Basis(Vector3.BACK,.39*sin(jump*TAU))
			offset.y = .25
		"scholar_studio":
			p = Vector3(35.*u-17.5,.84+3.4*(2.*u-1.)*(2.*u-1.)+2.*smoothstep(.46,.80,u),-8.8+.75*sin(u*PI))
			f = Basis(Vector3.BACK,.18*sin(TAU*(u-.42)))
		"sun_temple":
			p = Vector3(63.*u-30.,5.65+1.15*sin(5.*u),-17.+3.*sin(u*PI))
			f = Basis(Vector3.UP,.09)
		"captains_cabin":
			var dt := fposmod(s-.5,3.)-1.5
			p = Vector3(4.4*(s-5.),2.65-4.9*dt*dt,-13.5)
			f = Basis(Vector3.BACK,atan(-9.8*dt/4.4))
			strength = smoothstep(-1.,-.14,dt)*(1.-smoothstep(.14,1.,dt))
		"crystal_cave":
			p = Vector3(-2.2+4.4*u,-3.4+11.*u,-8.65+.95*sin(u*PI))
		"desert_tent":
			offset = Vector3(14.-27.*u,14.-9.*u,-27.)
		"tea_house":
			offset = Vector3(2.45-4.*u,.24,-9.4)
	transform = Transform3D(f,p)
	focus = p+offset
	for material in _passes:
		material.set_shader_parameter(&"pose",Vector4(s,u,travel,wait))
		material.set_shader_parameter(&"energy",strength)
