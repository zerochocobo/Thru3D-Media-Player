extends MeshInstance3D
## Only one variant plays at a time. A calf, fawn or dropped cone shares
## the established primary path. All others completely replace that visitor.
const Models = preload("rarities.gd")
const Visitor = preload("encounter.gd")
const Tray = preload("../keepsakes/keepsakes.gd")
const EVENTS := {
	"deep_sea":["calf","manta"], "snow_cabin":["fawn","aurora"],
	"scholar_studio":["boat","rainbow"], "tree_house":["cone","flies"],
	"starship":["station","sunrise"],
	"city_loft":["fireworks","windows"], "desert_tent":["caravan","galaxy"],
	"captains_cabin":["sail","spout"], "tea_house":["petal","robin"],
	"sun_temple":["shafts","halo"], "crystal_cave":["resonance","moths"]
}
const GLOW := ["aurora","flies","rainbow","sunrise","fireworks","galaxy","shafts","halo","resonance","moths"]
var choices := {}
var key := ""
var focus := Vector3.ZERO
var strength := 0.
var duration := 0.
var material: ShaderMaterial
var lighting := Vector3.ONE

func setup(id: String, high: bool) -> void:
	visible = false
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	for which: String in EVENTS[id]:
		if which=="windows": continue
		var data: Visitor.Model
		if which=="calf":
			data = Visitor.Ocean.new()
			data.high = false
			data.build(id,Visitor.Model.new())
		elif which=="fawn":
			var fawn := Visitor.Forest.new()
			fawn.high = false
			fawn._stag(true)
			data = fawn
		else:
			var model := Models.new()
			model.high = high
			model.populate(which)
			data = model
		var shape := data.surface()
		var paint := ShaderMaterial.new()
		paint.shader = Visitor.SOFT if which in GLOW else Visitor.SOLID
		shape.surface_set_material(0,paint)
		choices[which] = shape

func start(which: String, main: Visitor) -> void:
	key = which
	main.visible = key in ["","calf","fawn","cone"]
	visible = not key.is_empty()
	duration = main.duration
	if not visible: return
	if key=="windows":
		mesh = null
		return
	mesh = choices[key]
	custom_aabb = mesh.get_aabb().grow(16. if key=="station" else 4.5)
	material = mesh.surface_get_material(0)
	if key not in ["calf","fawn"]: duration = 19. if key!="petal" else 8.

func sample(s: float, main: Visitor, tray: Tray) -> void:
	var u := clampf(s/duration,0.,1.)
	strength = smoothstep(0.,.21,u)*(1.-smoothstep(.78,1.,u))
	if main.visible:
		main.sample(s)
		if s>=main.duration: main.visible = false
		if key.is_empty():
			focus = main.focus
			strength = main.strength
			return
	var p := Vector3.ZERO
	var frame := Basis.IDENTITY
	var move := 0.
	var rest := 0.
	var scale_f := smoothstep(0.,.045,u)*(1.-smoothstep(.955,1.,u)) if key not in GLOW else 1.
	var t := 2.*u-1.
	match key:
		"calf":
			var v := u-.078
			p = main._whale(v)+Vector3(-.81,1.73,-1.09)
			frame = main._face_path(main._whale(v+.001)-main._whale(v-.001))
			scale_f = .39
		"fawn":
			var v := u-.042
			var theta := (minf(v,.36)+maxf(v-.62,0.)-.36)*3.06-.084
			p = Vector3(10.43*sin(theta),.463,1.82-10.43*cos(theta))
			frame = Basis(Vector3.UP,-theta)
			move = theta*17.5
			rest = smoothstep(.32,.40,v)*(1.-smoothstep(.56,.65,v))
			scale_f = .63
		"cone":
			p = Vector3(.18,.836,-5.185)
			var drop := smoothstep(5.4,6.54,s)
			p.y += (1.-drop)*.229
			scale_f *= smoothstep(5.18,5.74,s)
			frame = Basis(Vector3.BACK,.19*sin(s*11.)*drop*(1.-smoothstep(6.5,7.6,s)))
		"manta":
			p = Vector3(18.*t+2.,3.6+.76*sin(s*.59),-11.6)
			frame = Basis(Vector3.RIGHT,.41*sin(s*.51))
		"aurora": p = Vector3(0,3.51,-12.4)
		"boat":
			p = Vector3(t*10.,-.46+.043*sin(1.92*s),-8.59)
			frame = Basis(Vector3.UP,-.13)*Basis(Vector3.RIGHT,.048*sin(s*1.61))
		"rainbow": p = Vector3(-.16,-.8,-10.6)
		"flies": p = Vector3(.3,1.77,-6.67)
		"station":
			p = Vector3(-t*6.4+2.38,4.23,-14.6)
			frame = Basis(Vector3.BACK,.091*sin(s*.25))
		"sunrise": p = Vector3(-2.4,1.64+u*3.85,-15.8)
		"fireworks": p = Vector3(.0,5.,-14.5)
		"windows":
			focus = Vector3(t*11.,2.,-20.)
			return
		"caravan":
			move = .91-u*2.59
			scale_f = 1.
		"galaxy": p = Vector3(0,4.83,-13.)
		"sail","spout":
			p = Vector3(t*(13. if key=="sail" else 7.),-.09+.096*sin(s*1.45),-12.1)
			frame = Basis(Vector3.BACK,.037*sin(s*1.79))
		"petal":
			var f := 1.-smoothstep(.0,.73,u)
			var height := .034+tray.poses[17].w
			var cup := Vector3(.025,height+.001,.005)+Vector3(.135*sin(s*3.4),.62,.07*cos(s*2.31))*f
			p = tray.position+Tray.TRAY*cup
			frame = Basis(Vector3.UP,s*1.85)*Basis(Vector3.BACK,f*sin(7.*s))
		"robin":
			move = 1.-smoothstep(.07,.28,u)+smoothstep(.71,.91,u)
			# Second stepping stone in concepts/tea_house.gd.
			p = Vector3(-1.24+signf(t)*move*7.,.017+move*2.9,-7.405)
			frame = Basis(Vector3.UP,.49*sin(1.4*s))
		"shafts": p = Vector3(0,.011,0)
		"halo":
			p = Vector3(0,3.92,-10.)
			frame = Basis(Vector3.BACK,.14*s)
		"resonance": p = Vector3(0,1.87,-7.95)
		"moths": p = Vector3(t*6.4,2.+sin(.81*s),-7.9)
	transform = Transform3D(frame.scaled(Vector3.ONE*maxf(.0001,scale_f)),p)
	focus = main.focus if main.visible else p
	if key=="caravan": focus = Vector3(0,1.,-12.).rotated(Vector3.UP,move+.38)
	material.set_shader_parameter("room_light",lighting)
	material.set_shader_parameter("pose",Vector4(s,u,move,rest))
	material.set_shader_parameter("energy",strength)
