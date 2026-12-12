extends RefCounted
## Six enchanted intruders come through the real lancets and retreat down the side aisles.
const Brush := preload("spell_brush.gd")
const Sound := preload("spell_audio.gd")
const WINGS := ["bat_wing","scarab_wing","raven_wing"]
enum Foe { BAT, SCARAB, RAVEN }
const COUNT := 6
const GOAL := 4
const MAX_ON_SCREEN := 3
const ARRIVALS := [0.,1.8,2.7,5.5,7.8,9.1]
const SIDES := [-1.,1.,1.,-1.,-1.,1.]
const WIND := Color("#99dbea")
const BRASS := Color("#e9af57")
const PEARL := Color("#fff0c3")
const DUSK := Color("#413558")

class Visitor:
	var index: int
	var born: float
	var position: Vector3
	var heading := Vector3.BACK
	var size := 1.
	var next_beat := .55
	var wing_voice := 0

class Spark:
	var point: Vector3
	var born: float

var breed := Foe.BAT
var sound: Sound
var time := 0.
var next := 0
var hits := 0
var escaped := 0
var finished_at := -1.
var foes: Array[Visitor] = []
var sparks: Array[Spark] = []
var results := PackedInt32Array([0,0,0,0,0,0])
var figures: MultiMeshInstance3D
var plumage: ShaderMaterial

func clear_draw() -> void:
	if not is_instance_valid(figures): return
	var ink:=figures.get_parent() as Brush
	if ink: ink.inks.erase(plumage)
	figures.hide()
	figures.queue_free()
	figures=null
	plumage=null

func _mount(ink: Brush) -> void:
	if is_instance_valid(figures): return
	var meshes: MeshLibrary=load("res://environments/magic_cottage/apparition_props.res")
	var flock:=MultiMesh.new()
	flock.transform_format=MultiMesh.TRANSFORM_3D
	flock.use_custom_data=true
	flock.use_colors=true
	flock.mesh=meshes.get_item_mesh(3+breed)
	flock.instance_count=MAX_ON_SCREEN
	for i in MAX_ON_SCREEN: flock.set_instance_color(i,Color.WHITE)
	flock.visible_instance_count=0
	flock.custom_aabb=AABB(Vector3(-5,0,-6),Vector3(10,4,6))
	plumage=ShaderMaterial.new()
	plumage.shader=preload("apparition_props.gdshader")
	plumage.set_shader_parameter("subject",3+breed)
	var level: Variant=ink.inks[0].get_shader_parameter("room_light")
	if level!=null: plumage.set_shader_parameter("room_light",level)
	ink.inks.append(plumage)
	figures=MultiMeshInstance3D.new()
	figures.multimesh=flock
	figures.material_override=plumage
	figures.cast_shadow=GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	ink.add_child(figures)

func _init(style: Foe,audio: Sound) -> void:
	breed=style
	sound=audio
	arrive()

func window(index: int) -> Vector3:
	return Vector3(3.50*SIDES[index],1.99,-5.13)

func arrive() -> void:
	var foe := Visitor.new()
	foe.index=next
	foe.born=time
	foe.position=window(next)
	foe.size=.24
	foes.append(foe)
	sound.cue("window_open",foe.position,-7.,1.04 if SIDES[next]>0 else .92,2)
	next+=1

func path(foe: Visitor, age: float) -> Vector3:
	var id := foe.index
	var gate := window(id)
	var side: float = SIDES[id]
	var t := clampf((age-.60)/4.4,0.,1.)
	var forward := smoothstep(0.,1.,t)
	var retreat := smoothstep(5.1,7.,age)
	var travel := forward*(1.-retreat)
	var flap := sin(t*PI)*(1.-retreat)
	var z := lerpf(-5.13,-4.68,clampf(age/.6,0.,1.)*(1.-retreat)) + 3.46*travel
	var x := gate.x - side*(1.53+.15*(id%3))*travel
	var y := gate.y-.26*travel
	x += (.19 if breed==Foe.SCARAB else .33)*sin(age*2.2+id)*flap
	y += (.25 if breed==Foe.BAT else .16)*sin(age*3.1+id*.8)*flap
	return Vector3(x,y,z)

func advance(delta: float) -> void:
	time+=delta
	for i in range(foes.size()-1,-1,-1):
		var foe := foes[i]
		var age := time-foe.born
		if age>=7.:
			sound.stop_voice(foe.wing_voice)
			sound.cue("escaped",window(foe.index),-8.,1.,2)
			results[foe.index]=-1
			escaped+=1
			foes.remove_at(i)
			continue
		foe.position=path(foe,age)
		if age>=foe.next_beat:
			foe.wing_voice=sound.cue(WINGS[breed],foe.position,-11.,.95+.04*(foe.index%3),0)
			foe.next_beat=age+1.36
		sound.follow(foe.wing_voice,foe.position)
		var heading:=path(foe,age+.025)-foe.position
		if heading.length_squared()>.000001: foe.heading=heading.normalized()
		foe.size=lerpf(.24,1.,smoothstep(0.,.94,age))*(1.-.66*smoothstep(6.1,7.,age))
	while next<COUNT and foes.size()<MAX_ON_SCREEN and time>=float(ARRIVALS[next]): arrive()
	for i in range(sparks.size()-1,-1,-1):
		if time-sparks[i].born>.60: sparks.remove_at(i)
	if next==COUNT and foes.is_empty() and finished_at<0.: finished_at=time

func first_hit(a: Vector3,b: Vector3,width: float) -> Visitor:
	var ray := b-a
	var length := ray.length()
	if length<.0001: return null
	ray/=length
	var nearest: Visitor
	var near_t := INF
	for foe in foes:
		var t := clampf((foe.position-a).dot(ray),0.,length)
		if t>=near_t: continue
		if (a+ray*t).distance_squared_to(foe.position)<=pow(.22*foe.size+width,2.):
			nearest=foe
			near_t=t
	return nearest

func repel(foe: Visitor) -> void:
	if not foes.has(foe): return
	sound.stop_voice(foe.wing_voice)
	sound.cue("repelled",foe.position,-7.,.94+hits*.045,2)
	results[foe.index]=1
	hits+=1
	var spark := Spark.new()
	spark.point=foe.position
	spark.born=time
	sparks.append(spark)
	foes.erase(foe)

func splash(p: Vector3,radius: float) -> void:
	for i in range(foes.size()-1,-1,-1):
		var foe:=foes[i]
		if foe.position.distance_to(p)<=radius+.22*foe.size: repel(foe)

func chain(foe: Visitor) -> PackedVector3Array:
	var points := PackedVector3Array()
	while foe and points.size()<3:
		var p := foe.position
		points.append(p)
		repel(foe)
		foe=null
		var distance:=1.85
		for candidate in foes:
			var gap:=candidate.position.distance_to(p)
			if gap<distance:
				foe=candidate
				distance=gap
	return points

func draw(ink: Brush) -> void:
	if finished_at>=0. and time-finished_at>2.8:
		clear_draw()
		return
	_mount(ink)
	plumage.set_shader_parameter("age",time)
	figures.multimesh.visible_instance_count=foes.size()
	for s: float in [-1.,1.]:
		var gate := Vector3(3.5*s,1.99,-4.85)
		for i in 3:
			var index: int = [0,3,4][i] if s<0. else [1,2,5][i]
			var p := gate+Vector3((i-1)*.15,.66-absf(i-1.)*.047,.02)
			var colour := WIND if results[index]==0 else BRASS if results[index]==1 else DUSK
			var axis:=Basis(Vector3.BACK,(1-i)*.24)
			ink.jewel(p,Vector3(.036,.061,.023),colour,axis)
			ink.jewel(p+Vector3.BACK*.021,Vector3(.018,.039,.013),PEARL if results[index]==1 else DUSK,axis)
			if results[index]==1: ink.glint(p+Vector3.BACK*.038,.18,BRASS)
		if finished_at>=0.:
			var hue := BRASS if hits>=GOAL else WIND
			var since := time-finished_at
			var fade:=1.-smoothstep(1.6,2.8,since)
			var bloom:=smoothstep(.0,.54,since)
			ink.wave(gate,Basis.IDENTITY,.28+.27*bloom,Color(hue,fade),s*since*.44,true)
			if hits>=GOAL:
				for k in 8:
					var a:=k*TAU/8.-s*since*.15
					var d:=Vector3(cos(a),sin(a),0.)
					ink.streak(gate+d*.08,gate+d*(.35 if k%2 else .49)*bloom,.040,Color(PEARL,fade),.003)
				ink.glint(gate,.48,Color(hue,fade))
			continue
		for foe in foes:
			var age:=time-foe.born
			if SIDES[foe.index]!=s or age>1.4: continue
			var flash:=sin(age*PI/1.4)
			ink.wave(gate,Basis.IDENTITY,.31+.17*flash,Color(WIND,flash),s*age,true)
			ink.halo(gate,.75,Color(WIND,flash*.73))
			for k in 14:
				var angle:=k*TAU/14.+age*s*(1.3 if k%2 else 2.4)
				var tip:=gate+Vector3(cos(angle),sin(angle),.24*age)*(.28+.14*flash+.066*sin(k*3.44+age*5.))
				ink.glint(tip,.083*flash,WIND if k%3 else PEARL)
			break
	for i in foes.size(): draw_foe(ink,foes[i],i)
	for spark in sparks:
		var u := clampf((time-spark.born)/.60,0.,1.)
		var tone: Color=[Color("#ff7943"),JADE_LIGHT,WIND][breed]
		ink.wave(spark.point,Basis.IDENTITY,.16+.5*smoothstep(0.,1.,u),Color(tone,.78*(1.-u)),u)
		ink.glint(spark.point,.96*(1.-u)*(1.-u),PEARL)
		for i in 22:
			var a := TAU*i/22.+.22*sin(4.38*i)
			var d:=Vector3(cos(a),sin(a),.47*sin(a*3.))*(.45+.23*sin(13.7*i))
			var q:=spark.point+d*(.15+u*(2.-u))-Vector3.UP*.20*u*u
			ink.streak(q-d*.24*(1.-u),q,.008,Color(tone,1.-u),.047*(1.-u))
			if i%3==0: ink.glint(q,.13*(1.-u),PEARL)

const JADE_LIGHT:=Color("#69ffd4")

func draw_foe(ink: Brush,foe: Visitor,index: int) -> void:
	# Visual banking and wing motion never change the target or its predictive path.
	var age:=time-foe.born
	var up:=Vector3.UP if absf(foe.heading.y)<.95 else Vector3.RIGHT
	var frame:=Basis.looking_at(foe.heading,up)*Basis(Vector3.FORWARD,.20*sin(age*2.2+foe.index))
	var flock:=figures.multimesh
	flock.set_instance_transform(index,Transform3D(frame.scaled_local(Vector3.ONE*foe.size),foe.position))
	flock.set_instance_custom_data(index,Color(foe.index*0.153,0,0,0))
	var accent: Color=[Color("#ff886f"),JADE_LIGHT,WIND][breed]
	ink.halo(foe.position+frame.z*.09*foe.size,.59*foe.size,Color(accent,.32))
	# A thin trail of dust separates the moving silhouettes from the dark timber.
	for j in 9:
		var u:=fposmod(time*1.56+j*.1111,1.)
		var q:=path(foe,maxf(0.,age-u*.52))+Vector3(.09*sin(j*6.9+time*2.),-.13*u+.043*cos(j*4.),0.)
		ink.glint(q,.061*foe.size,Color(accent,.88*sin(u*PI)))
