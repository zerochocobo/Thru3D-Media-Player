extends "spell_brush.gd"
## The room's eight-second apparitions. Positions and motion stay relative to the seated hall.
const Sound := preload("spell_audio.gd")
const GOLD := Color("#eabc68")
const WHITE := Color("#fff2cf")
const ICE := Color("#b6e7f7")
const TEAL := Color("#63d5c0")
const PURPLE := Color("#9a85d5")
const BROTH := Vector3(4.24,1.09,-.94)
const TONES := [Color("#96b6e6"),Color("#76545b"),Color("#b881b9"),Color("#6ddfc1"),Color("#ffce83"),
	Color("#a9def8"),Color("#ffd093"),Color("#b5a2ed"),Color("#86d5a3"),Color("#ffd28c")]
const SECOND_SOUND := ["weightless","watcher","collapse","aurora","moths","frost","meteors","backward","ivy","lanterns"]
var art := MultiMeshInstance3D.new()
var costumes := ShaderMaterial.new()
var curtain := ShaderMaterial.new()
var curtains := Node3D.new()
var meshes: MeshLibrary
var beat := 0
var frozen := false

func _ready() -> void:
	super()
	costumes.shader=preload("apparition_props.gdshader")
	meshes=load("res://environments/magic_cottage/apparition_props.res")
	art.multimesh=MultiMesh.new()
	art.multimesh.transform_format=MultiMesh.TRANSFORM_3D
	art.multimesh.use_custom_data=true
	art.multimesh.use_colors=true
	art.multimesh.mesh=meshes.get_item_mesh(0)
	art.multimesh.instance_count=64
	for i in 64:
		art.multimesh.set_instance_color(i,Color.WHITE)
		art.multimesh.set_instance_custom_data(i,Color(fposmod(i*.618034,1.),0,0,0))
	art.multimesh.custom_aabb=AABB(Vector3(-6,-1,-6),Vector3(12,8,10))
	art.material_override=costumes
	art.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(art)
	curtain.shader=preload("aurora_curtain.gdshader")
	inks.append(costumes)
	inks.append(curtain)
	var silk:=QuadMesh.new()
	silk.size=Vector2(8.3,1.76)
	silk.subdivide_width=96
	silk.subdivide_depth=10
	add_child(curtains)
	for i in 3:
		var piece:=MeshInstance3D.new()
		piece.mesh=silk
		piece.material_override=curtain
		piece.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		piece.position=Vector3(0,2.87+.22*i,-3.80+1.1*i)
		piece.rotation.z=.10*(i-1)
		curtains.add_child(piece)
	stop()

func open(id: int) -> void:
	visible=true
	beat=0
	frozen=false
	curtains.visible=id==3
	art.visible=id in [0,4,5,9]
	if art.visible:
		var style: int={0:6,4:0,5:7,9:1}[id]
		art.multimesh.mesh=meshes.get_item_mesh(style)
		costumes.set_shader_parameter("subject",style)
	art.multimesh.visible_instance_count=0
	begin()
	finish()

func stop() -> void:
	visible=false
	art.multimesh.visible_instance_count=0
	begin()
	finish()

func prop(index: int,position: Vector3,axes: Basis,scale_xyz: Vector3) -> void:
	art.multimesh.set_instance_transform(index,Transform3D(axes.scaled_local(scale_xyz),position))

func step(id: int,t: float,movie: bool,sound: Sound) -> void:
	var envelope:=smoothstep(0.,1.3,t)*(1.-smoothstep(6.55,8.,t))
	# Frost has finished branching from 2.71 s until the fade, so its strokes stay as written.
	var still:=id==5 and envelope>=1. and t>2.72
	if not (still and frozen): draw(id,t,envelope,movie)
	elif art.visible: costumes.set_shader_parameter("age",t)
	frozen=still
	# Echoes answer from a second place as the room reaches its peak and settles.
	var cue_time:=2.7 if beat==0 else 5.8
	if beat<2 and t>=cue_time:
		var at:=Vector3(-2.8,2.65,-4.40) if beat==0 else Vector3(2.6,2.,-3.45)
		var key: String=SECOND_SOUND[id]
		if id==0 and beat==1: key="escaped"
		if id==2 and beat==1: key="fire_impact"
		if id==6: key="fire_impact"
		if id==9: key="bronze_bell"
		sound.cue(key,at,-7. if beat==0 else -9.,.78 if beat==0 else 1.12,1)
		beat+=1

func draw(id: int,t: float,envelope: float,movie: bool) -> void:
	begin()
	if art.visible: costumes.set_shader_parameter("age",t)
	match id:
		0: gravity(t,envelope)
		1: visitor(t,envelope)
		2: collapse(t,envelope,movie)
		3:
			curtain.set_shader_parameter("age",t)
			curtains.position.y=.9 if movie else 0.
		4: moths(t,movie)
		5: winter(t,envelope)
		6: shower(t,envelope)
		7: orrery(t,envelope,movie)
		8: pollen(t,envelope)
		9: procession(t,movie)
	finish()

func gravity(t: float,e: float) -> void:
	for i in 32:
		var a:=TAU*i/32.+.47*t+.08*sin(i*.74+t)
		var radius:=2.4+.59*sin(7.1*i)
		var p:=Vector3(cos(a)*radius,.05+e*(.76+1.62*absf(sin(i*7.3))+.15*sin(t*2.+i)),-1.7+sin(a)*radius)
		var axes:=Basis(Vector3.UP,t+i)*Basis(Vector3.FORWARD,t*.65+i)*Basis(Vector3.RIGHT,.65*sin(1.9*t+i))
		prop(i,p,axes,Vector3(.17,.23,.14)*maxf(e,.001))
		if i%3==0:
			glint(p+axes*Vector3(.085,.112,0)*e,.11*e,GOLD)
			streak(p,p+Vector3(sin(a),-.21,-cos(a))*.33,.018,Color(GOLD,e*.56),.002)
	art.multimesh.visible_instance_count=32
	for i in 3:
		var radius:=fposmod(t*.67+i*1.18,3.54)
		if radius>.05: wave(Vector3(0,.046,-1.54),Basis(Vector3.RIGHT,-PI*.5),radius*e,Color(TEAL,e*(1.-radius/3.54)*.69),t*.37)

## The watcher is only the eye at the windows and its shadow on the wall (observatory.gdshader);
## the giant hands that gripped the sills were removed after play-testing.
func visitor(_t: float,_e: float) -> void:
	pass

func collapse(t: float,e: float,movie: bool) -> void:
	var sink:=Vector3(3.49,2.03,-4.77) if movie else Vector3(0,2.35,-4.62)
	var wide:=1.15 if movie else 1.95
	for i in 20:
		var phase:=fposmod(t*(.24+.014*(i%4))+i*.049,1.)
		var a:=TAU*i/20.+phase*3.05+t*.46
		var p:=sink+Vector3(cos(a)*wide,sin(a)*.94,1.78)*(1.-phase)+Vector3(cos(a)*.46,sin(a)*.39,0)
		var shine:=sin(phase*PI)*e
		glint(p,.087*shine,WHITE)
		for j in 6:
			var b:=a-.065*(j+1)
			var tail:=sink+Vector3(cos(b)*wide,sin(b)*.94,1.78)*(1.-phase+.018*(j+1))+Vector3(cos(b)*.46,sin(b)*.39,0)
			streak(p,tail,(.052-.007*j)*e,Color(WHITE.lerp(PURPLE,j*.18),shine*(1.-j/6.)),(.045-.007*j)*e)
			p=tail
	if t>4.8 and t<6.4:
		var u:=(t-4.8)/1.6
		wave(sink+Vector3.BACK*.2,Basis.IDENTITY,.68+u*(.65 if movie else 2.8),Color(GOLD,sin(PI*u)))

func moths(t: float,movie: bool) -> void:
	for i in 60:
		var a:=i*2.4+t*(1.07+.07*(i%4))
		var release:=smoothstep(.026*i,1.37+.026*i,t)*(1.-smoothstep(6.+.009*i,7.85,t))
		var radius:=1.6+.039*i
		var sky:=Vector3(cos(a)*radius,2.1+.85*sin(a*1.4+i*.31)+.062*sin(9.*t+i),-1.73+sin(a)*1.24)
		if movie and absf(sky.x)<2.: sky.y+=1.45
		var p:=BROTH.lerp(sky,release)+Vector3.UP*.55*sin(release*PI)
		var axes:=Basis(Vector3.UP,-a+PI)*Basis(Vector3.FORWARD,.39*sin(t*3.+i)+.27)*Basis(Vector3.RIGHT,.19*cos(2.*a+i))
		var size:=release*(.68+.48*absf(sin(i*3.2)))
		prop(i,p,axes,Vector3.ONE*maxf(.001,size))
		if i%3==0: halo(p,.37*size,Color(GOLD,.56))
		var drift:=fposmod(i*.62+t,1.)
		glint(p+axes*Vector3(.08*sin(t*5.+i),-.10*drift,.48*drift),.062*size,Color(GOLD,sin(drift*PI)))
	art.multimesh.visible_instance_count=60

func winter(t: float,e: float) -> void:
	for side: float in [-1.,1.]:
		# Frost ferns: a curling stem whose fronds shorten toward the tip, each frond with a pair of
		# twigs, and a six-armed crystal where the stem stops.
		for root in 5:
			var start:=Vector3(side*(3.98-.63*root),.066,-4.12+.31*root)
			var d:=Vector3(-side*.40,0.,.91).normalized()
			var curl:=side*(.13 if root%2 else -.09)
			var prev:=start
			for j in range(1,7):
				var growth:=smoothstep(j*.15+root*.31,j*.15+root*.31+.57,t)*e
				d=d.rotated(Vector3.UP,curl)
				var lateral:=d.cross(Vector3.UP)
				var p:=prev+d*.34*growth
				line(prev,p,(.017-.0015*j)*growth,ICE)
				var reach:=(.30-.035*j)*growth
				for s: float in [-1.,1.]:
					var frond:=(lateral*s*.80+d*.60).normalized()
					var mid:=prev.lerp(p,.5)
					var tip:=mid+frond*reach
					line(mid,tip,.008*growth,TEAL.lerp(ICE,.55))
					var twig_at:=mid+frond*reach*.55
					line(twig_at,twig_at+(frond+d*.9).normalized()*reach*.35,.005*growth,ICE)
				prev=p
			var bloom:=smoothstep(.9+root*.31,1.45+root*.31,t)*e
			for k in 3:
				var arm:=Vector3.RIGHT.rotated(Vector3.UP,PI*k/3.+root)*.075*bloom
				line(prev-arm,prev+arm,.007*bloom,WHITE)
		for j in 11:
			# Attach the crystals to the great arch and the two smaller side arches.
			var a:=(j+.5)*PI/16.
			var root:=Vector3(side*2.63*sin(a),2.13+2.63*cos(a),-4.945)
			if j>=8:
				a=(j-9)*.72
				root=Vector3(side*(3.5+.627*sin(a)),2.66+.627*cos(a),-5.0)
			var length:=(.24+.27*absf(sin(j*4.1)))*e
			var index:=j+(0 if side<0 else 11)
			var tip:=root+Vector3.DOWN*length*1.8
			var size:=maxf(e,.001)
			prop(index,root,Basis(Vector3.UP,7.*index),Vector3(.071*size,maxf(.001,length*1.8),.065*size))
			glint(tip,.15*e,ICE)
	art.multimesh.visible_instance_count=22

## Meteors pour from both upper windows toward the floor: a bright head in a glow, a long tail
## that cools from white to ice to violet, a spark trail, and a ring and burst where each lands.
func shower(t: float,e: float) -> void:
	for i in 27:
		var side:= -1. if i%2==0 else 1.
		var big:=i%5==0
		var a:=Vector3(side*(2.5+1.6*absf(sin(i*2.))),3.65+.63*sin(i*1.8),-4.60)
		var b:=Vector3(side*(1.70+1.50*absf(cos(i*1.3))),.14,-2.80+.68*sin(i*2.1))
		var phase:=fposmod(t*(.34+.045*(i%4))+i*.145,1.)
		if phase<.74:
			var u:=phase/.74
			var p:=a.lerp(b,u*u)
			var prev:=p
			for k in 6:
				var tail:=a.lerp(b,maxf(0.,u*u-.055*(k+1)*(1.4 if big else 1.)))
				var w:=(.106 if big else .054)*(1.-k/6.)*e
				var hue:=WHITE.lerp(ICE,k/3.) if k<3 else ICE.lerp(PURPLE,(k-3)/3.)
				streak(prev,tail,w,Color(hue,(1.-k/6.)*e),w*.78)
				prev=tail
				if k%2==1: bead(tail+Vector3(sin(i*5.+k),cos(i*3.+k),0.)*.03,.006*e,GOLD)
			glint(p,(.28 if big else .15)*e,WHITE)
			halo(p,(.62 if big else .26)*e,GOLD if big else ICE)
		else:
			var u:=(phase-.74)/.26
			# The landing ring spreads and is gone before it could dim to a grey band on the floor.
			wave(b+Vector3.UP*.01,Basis(Vector3.RIGHT,-PI*.5),(.08+(.66 if big else .39)*u)*e,Color(GOLD if big else ICE,(1.-u)*e))
			if i%3==0 or big:
				for j in 7:
					var angle:=TAU*j/7.+i
					var q:=b+Vector3(cos(angle)*u*.41,.50*sin(PI*u),sin(angle)*u*.41)
					glint(q,.083*(1.-u)*e,GOLD)
				if u<.35: halo(b+Vector3.UP*.08,(.9 if big else .5)*(1.-u/.35)*e,GOLD)

func orrery(t: float,e: float,movie: bool) -> void:
	var center:=Vector3(0,3.78,-3.83) if movie else Vector3(0,2.39,-3.67)
	var radius:=(.72 if movie else 1.49)*e
	if radius<.01: return
	for i in 3:
		var axes:=Basis(Vector3.BACK,float(i)*1.02)*Basis(Vector3.UP,t*(.58 if i%2 else -.77)+i)*Basis(Vector3.RIGHT,.52)
		var r:=radius*(1.-i*.12)
		var gilding:=GOLD if i!=1 else TEAL
		# Narrow double armillary rails, with long enamel markers every sixth tick.
		for k in 60:
			var a:=TAU*k/60.
			var d:=axes*Vector3(cos(a),sin(a),0)
			var next:=axes*Vector3(cos(a+TAU/60.),sin(a+TAU/60.),0)
			line(center+d*r,center+next*r,.014*e,gilding)
			streak(center+d*(r-.045*e),center+next*(r-.045*e),.014*e,Color(gilding,.89))
			if k%2==0:
				line(center+d*(r-.054*e),center+d*(r+(.064 if k%6==0 else .014)*e),.007*e,IVORY_TINT)
			if k%6==0:
				jewel(center+d*(r+.063*e),Vector3(.024,.036,.025)*e,gilding,axes*Basis(Vector3.BACK,a-PI*.5))
		var a:=-t*(1.43+i*.23)+i*2.2
		var planet:=center+axes*Vector3(cos(a),sin(a),0)*r
		bead(planet,(.103+.022*i)*e,[TEAL,PURPLE,GOLD][i])
		hoop(planet,axes.y,(.16+.022*i)*e,IVORY_TINT)
		glint(planet+axes*Vector3(.08,.067,.075)*e,.19*e,WHITE)
		for k in 12:
			var b:=a+(k+1)*.058
			var satellite:=axes*Vector3(cos(b),sin(b),0)
			glint(center+satellite*r,(.119-.009*k)*e,Color(gilding,.70))
	bead(center,.12*e,WHITE)
	glint(center,.94*e,GOLD)
	halo(center,.71*e,GOLD)
	for i in 16:
		var angle:=i*TAU/16.+t*.21
		var d:=Vector3(cos(angle),sin(angle),0.)
		streak(center+d*.12*e,center+d*(.28 if i%2 else .39)*e,.048*e,GOLD,.004)

const IVORY_TINT := Color("#e9d1a2")

func pollen(t: float,e: float) -> void:
	for i in 30:
		var h:=fposmod(t*.22+i*.035,1.)
		var side:= -1. if i%2 else 1.
		var distance:=.28+h*5.98
		var angle:=maxf(0.,distance-2.13)/2.63
		var orbit:=2.57-.35*sin(i*2.4+t)
		var p:=Vector3(side*orbit*cos(angle),minf(distance,2.13)+orbit*sin(angle),-4.88+.045*cos(t*.93+i))
		glint(p,(.092+.044*sin(t*4.+i))*e,Color(WHITE,e*sin(h*PI)))
		if i%3==0: halo(p,.23*e,Color(TEAL,e*sin(h*PI)))
		if i%2: streak(p,p+Vector3(.03*sin(t*4.+i),-.21,0.),.027*e,Color(TEAL,sin(h*PI)*e),.003)

func procession(t: float,movie: bool) -> void:
	var crown:=smoothstep(3.1,5.7,t)
	for i in 24:
		var a:=TAU*i/24.+.46*t
		var rise:=smoothstep(.035*i,.90+.035*i,t)*(1.-smoothstep(6.35+.018*i,7.95,t))
		var lane:=Vector3(cos(a)*3.25,1.55+.58*sin(a*2.+t),-1.63+sin(a)*1.86)
		if movie and absf(lane.x)<2.: lane.y+=1.65
		var ring:=Vector3(cos(a)*2.50,3.36+.24*cos(a*3.),-1.83+sin(a)*1.09)
		var p:=lane.lerp(ring,crown)
		p.y+=(1.-rise)*1.25
		var axes:=Basis(Vector3.UP,a+.31*sin(t*1.4+i))*Basis(Vector3.FORWARD,.16*sin(t*2.2+i))
		prop(i,p,axes,Vector3.ONE*maxf(.001,rise*(1.08+.12*cos(i*14.))))
		halo(p,.93*rise,Color(GOLD,.55))
		for k in 3:
			var d:=fposmod(t*.75+i*.063+.33*k,1.)
			glint(p+axes*Vector3(.14*sin(i*2.+d),-.36-d*.51,.26*d),.093*rise,Color(GOLD,sin(d*PI)))
	art.multimesh.visible_instance_count=24
