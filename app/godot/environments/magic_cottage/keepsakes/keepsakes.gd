extends Node3D
## Seat-height side tray. Workshop owns ray selection, seat translation,
## visibility and audio. All paths and pivots below are local to the tray.
signal action(key: String, position: Vector3)
const Models := preload("models.gd")
const Inlay := preload("inlay.gdshader")
const TRAY := Transform3D(Basis(Vector3.UP,1.09),Vector3(-.585,.705,1.515))
const EYE := Vector3(0,1.15,1.82)
const UP := Vector3.UP
const X := Vector3.RIGHT
const Z := Vector3.BACK
const ONE := Vector3.ONE
var targets := {}
var keys := {}
var item := MeshInstance3D.new()
var paint := ShaderMaterial.new()
var poses := PackedVector4Array()
var focus := Vector3.ZERO
var style := ""
var age := 0.
var starts := {}
var hand := ""
var held := ""
var aim_point := Vector3.ZERO
var grip := Vector3.ZERO
var returned := -10.
var angle := 0.
var speed := 0.
var pointer := 0.
var last_string := -1
var strum := PackedFloat32Array()
var running := false
var switched := false
var switch_amount := 0.
var projection := 0.
var chart_open := false
var sleep_at := 0.
var ink := PackedVector4Array()
var ink_count := 0
var freehand := false
var prev_mark := Vector2.ZERO
var drawing := false

func setup(id: String, high: bool) -> void:
	style = id
	var model := Models.new()
	item.mesh = model.build(id,high)
	item.transform = TRAY
	# Include the lifted bird, projected chart and short airborne paths in culling.
	item.custom_aabb = AABB(Vector3(-1.,-.3,-.9),Vector3(2.5,1.64,2.5))
	if style in ["snow_cabin","scholar_studio"]:
		var end := Vector3(-4.36,.89,-2.62) if style=="snow_cabin" else Vector3(-1.,-.442,-8.25)
		item.custom_aabb = item.custom_aabb.expand(TRAY.affine_inverse()*(end-UP*.6)).grow(.23)
	item.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	paint.shader = Inlay
	item.material_override = paint
	add_child(item)
	for key: String in model.hits:
		var name_id := "Keep"+key.capitalize().replace(" ","")
		var target: Array = model.hits[key]
		keys[name_id] = key
		targets[name_id] = [TRAY*Vector3(target[0]),target[1]]
	if style=="scholar_studio":
		ink.resize(48)
		paint.set_shader_parameter("ink",ink)
	poses.resize(64)
	for i in 16: _pose(i)
	strum.resize(Models.STRINGS)
	strum.fill(-9.)
	tick(0.)

func light(rgb: Vector3) -> void:
	paint.set_shader_parameter("room_light",rgb)

func hover(id: String, on: bool) -> void:
	var slot := keys.keys().find(id)
	if slot < 0: return
	focus[slot] = 1. if on else 0.
	paint.set_shader_parameter("focus",focus)

func _pose(i: int, pivot := Vector3.ZERO, b := Basis.IDENTITY, move := Vector3.ZERO, tint := ONE) -> void:
	var v := pivot+move-b*pivot
	var j := i*4
	poses[j] = Vector4(b.x.x,b.y.x,b.z.x,v.x)
	poses[j+1] = Vector4(b.x.y,b.y.y,b.z.y,v.y)
	poses[j+2] = Vector4(b.x.z,b.y.z,b.z.z,v.z)
	poses[j+3] = Vector4(tint.x,tint.y,tint.z,1.)

func _since(key: String) -> float:
	return age-float(starts.get(key,-60.))

func _at_plane(ray: Array, depth: float) -> Vector3:
	var p: Vector3 = TRAY.affine_inverse()*Vector3(ray[0])
	var d := TRAY.basis.inverse()*Vector3(ray[1])
	if absf(d.z)<.001: return p
	return p+d*clampf((depth-p.z)/d.z,0.,2.)

func _strum(ray: Array) -> void:
	var p := _at_plane(ray,.022)
	var note := clampi(roundi(p.x/.031)+3,0,6)
	if note == last_string: return
	last_string = note
	strum[note] = age
	action.emit("harp",TRAY*Vector3((note-3)*.031,.169,.022))
	sleep_at = age+1.4

func _follow(ray: Array) -> void:
	# Head and mouse rays have no tracked palm. In those cases the bird lands
	# a forearm's length along the ray. Never bring a held part into the eyes.
	var start: Vector3 = ray[0]
	var d: Vector3 = ray[1]
	var wandless := start.distance_to(EYE)<.18
	var goal := start + d*(.49 if wandless else .045)
	if held=="bird": goal.y += -.045 if wandless else .026
	else: goal.y -= .033
	goal = goal.clamp(Vector3(-.88,.77,1.365),Vector3(.72,1.28,2.07))
	if goal.distance_to(EYE) < .34:
		goal.z = 1.431
	aim_point = TRAY.affine_inverse()*goal

func _paper(ray: Array) -> Vector2:
	var p := TRAY.affine_inverse()*Vector3(ray[0])
	var d := TRAY.basis.inverse()*Vector3(ray[1])
	var t := (.01-p.y)/minf(-.001,d.y)
	var tip := p+d*clampf(t,0.,1.8)
	return Vector2(clampf(tip.x,-.157,-.009),clampf(tip.z,-.087,.087))

func _line(ray: Array) -> void:
	var next := _paper(ray)
	if prev_mark.distance_to(next)<(.006 if drawing else .017): return
	if not drawing and (not freehand or ink_count>=ink.size()):
		ink_count = 0
		ink.fill(Vector4.ZERO)
	if ink_count>=ink.size(): return
	freehand = true
	drawing = true
	ink[ink_count] = Vector4(prev_mark.x,prev_mark.y,next.x,next.y)
	ink_count += 1
	prev_mark = next
	paint.set_shader_parameter("ink",ink)

func press(which: String, id: String, ray: Array) -> bool:
	if ray.size()<2 or not keys.has(id) or hand!="": return false
	hand = which
	held = keys[id]
	starts[held] = age
	sleep_at = age+4.
	var event := held
	match held:
		"ink":
			prev_mark = _paper(ray)
			drawing = false
		"record":
			running = not running
			if not running: event = "stop_record"
		"shade": switched = not switched
		"chart": chart_open = not chart_open
		"coffee","bird","lantern":
			_follow(ray)
			grip = aim_point
		"wheel":
			var v := _at_plane(ray,Models.HUB.z)-Models.HUB
			pointer = atan2(v.y,v.x)
			speed = 1.9 if v.x<0 else -1.9
		"harp":
			_strum(ray)
			return true
		"crystal2","crystal3": event = "crystal"
	action.emit(event,targets[id][0])
	return true

func aim(which: String, ray: Array, delta: float) -> void:
	if which!=hand or hand=="": return
	if ray.size()<2:
		release(which,[])
		return
	match held:
		"ink": _line(ray)
		"coffee","bird","lantern": _follow(ray)
		"harp": _strum(ray)
		"wheel":
			var v := _at_plane(ray,Models.HUB.z)-Models.HUB
			if Vector2(v.x,v.y).length()<.03: return
			var a := atan2(v.y,v.x)
			var change := angle_difference(pointer,a)
			pointer = a
			if absf(change)<.001: return
			speed = clampf(change/maxf(.001,delta),-5.,5.)
			angle += change
			sleep_at = age+4.

func release(which: String, ray: Array) -> void:
	if which!=hand or hand=="": return
	if held in ["coffee","bird","lantern"]:
		returned = maxf(age,float(starts[held])+.94)
		if ray.is_empty():
			starts.erase(held)
			returned = -10.
	if held=="ink" and not ray.is_empty():
		_line(ray)
		# A tap starts a fresh calligraphy demonstration. A drag appends
		# the actual path, preserving strokes between lifts of the brush.
		if not drawing and freehand:
			freehand = false
			ink_count = 0
			ink.fill(Vector4.ZERO)
			paint.set_shader_parameter("ink",ink)
			starts.ink = age
	if held=="wheel" and ray.is_empty(): speed = 0.
	sleep_at = maxf(age+2.,sleep_at)
	hand = ""
	held = ""
	last_string = -1

func tick(delta: float) -> void:
	if not visible: return
	var asleep := age>sleep_at and hand==""
	age += delta
	if asleep and not running and not chart_open and style not in ["starship","tree_house","deep_sea","desert_tent"]: return
	match style:
		"scholar_studio": _scholar()
		"tea_house": _tea()
		"snow_cabin": _lodge()
		"starship": _stars(delta)
		"tree_house": _bird()
		"deep_sea": _sea()
		"desert_tent": _desert()
		"crystal_cave": _crystals()
		"captains_cabin":
			if hand=="" or _since("wheel")<.115: angle += speed*delta
			speed *= exp(-delta*2.45)
			_pose(1,Models.HUB,Basis(Z,angle))
		"sun_temple":
			for i in strum.size():
				var t := age-strum[i]
				var f := exp(-6.*t)
				_pose(i+4,Vector3.ZERO,Basis.IDENTITY,X*(.009*sin(t*62.)*f),ONE+Vector3(.08,.65,2.)*f)
		"city_loft":
			switch_amount = move_toward(switch_amount,1. if running else 0.,delta*2.52)
			angle -= delta*3.49*switch_amount
			_pose(1,Models.DISC,Basis(UP,angle))
			_pose(2,Models.ARM,Basis(UP,-.88*switch_amount),UP*(.018*sin(PI*switch_amount)))
			_pose(3,Vector3.ZERO,Basis.IDENTITY,Vector3.ZERO,ONE*(1.+1.56*switch_amount))
	paint.set_shader_parameter("poses",poses)
	if not held.is_empty(): grip = grip.lerp(aim_point,1.-exp(-delta*17.))

func _lift(key: String) -> float:
	return smoothstep(0.,.51,_since(key))*(1.-smoothstep(0.,.58,age-returned) if held!=key else 1.)

func _scholar() -> void:
	var t := _since("ink")
	var nib := Models.NIB
	if freehand:
		for i in 4: _pose(i+4,Models.STROKES[i][0],Basis.from_scale(Vector3.ZERO))
		if held=="ink": nib = Vector3(prev_mark.x,.009,prev_mark.y)
	elif t<2.3:
		var q := clampf((t-.26)/.42,0.,4.)
		var previous := Models.NIB
		for i in 4:
			var a: Vector3 = Models.STROKES[i][0]
			var b: Vector3 = Models.STROKES[i][1]
			var f := smoothstep(.23,1.,q-i)
			_pose(i+4,a,Basis.from_scale(ONE*f))
			if i==mini(3,int(q)):
				nib = previous.lerp(a,smoothstep(0.,.23,q-i))+UP*(.029*sin(PI*clampf((q-i)/.23,0.,1.)))+(b-a)*f
			previous = b
		nib = nib.lerp(Models.NIB,smoothstep(1.94,2.3,t))
	_pose(1,Models.NIB,Basis(Z,-.26-.13*sin(minf(t,2.3)*6.)),nib-Models.NIB)
	for i in 6:
		var start := Vector3(.112,.052,-.014)
		var goal := TRAY.affine_inverse()*Vector3(-1.+.115*sin(i*4.),-.442-position.y,-8.25+.23*cos(i*3.))
		var f := clampf((_since("feed")-.026*i)/1.12,0.,1.)
		var offset := (goal-start)*f+UP*(f*(1.-f)*(5.47+.28*sin(i)))
		var refill := smoothstep(1.29,1.59,_since("feed"))
		var size := refill if f>=1. else 1.+.82*sin(PI*f)
		_pose(8+i,start,Basis.from_scale(ONE*size),offset if f<1. else Vector3.ZERO)

func _tea() -> void:
	var t := _since("tea")
	var lift := smoothstep(0.,.41,t)*(1.-smoothstep(1.48,2.,t))
	var tilt := smoothstep(.19,.61,t)*(1.-smoothstep(1.21,1.58,t))
	var rotation := Basis(Z,-.83*tilt)
	var offset := Vector3(.042,.132,0)*lift
	_pose(1,Models.POT,rotation,offset)
	var height := .032+.026*smoothstep(.52,1.4,t) if starts.has("tea") else .032
	_pose(4,Vector3.ZERO,Basis.IDENTITY,UP*(height-.032))
	var end := Vector3(.025,height,.018)
	var start := Models.POT+rotation*(Models.SPOUT-Models.POT)+offset
	var amount := smoothstep(.43,.54,t)*(1.-smoothstep(1.34,1.46,t))
	_pose(5,Vector3.ZERO,Basis(X,(start-end)*amount,Z)*Basis.from_scale(Vector3(amount,1,amount)),end)
	t = _since("chime")
	_pose(2,Vector3(.154,.284,.017),Basis(Z,.66*sin(10.5*t)*exp(-1.69*t)))

func _lodge() -> void:
	var t := _since("log")
	var start := Vector3(-.102,.102,0)
	var goal := TRAY.affine_inverse()*Vector3(-4.36,.89-position.y,-2.62)
	var f := smoothstep(0.,.84,t)
	var arc := (goal-start)*f+UP*(2.45*f*(1.-f))
	var scale := 1.-smoothstep(.83,1.,f)+smoothstep(.95,1.34,t)
	_pose(1,start,Basis(Z,TAU*f).scaled(ONE*scale),arc if f<1. else Vector3.ZERO)
	var lift := _lift("coffee")
	var offset := (grip-Models.PALM)*lift+UP*(.075*sin(lift*PI))
	_pose(2,Models.PALM,Basis.IDENTITY,offset)
	for i in 3:
		t = _since("coffee")
		var steam := (1.-smoothstep(2.,3.,t)) if lift==0. else 1.
		var fume := fmod(t*.71+i*.31,1.)
		var q := Models.PALM+UP*.048
		_pose(4+i,q,Basis.from_scale(ONE*(steam*sin(fume*PI))),offset+UP*(fume*.062)+X*(sin(fume*4.+i)*.013))

func _stars(delta: float) -> void:
	switch_amount = move_toward(switch_amount,1. if switched else 0.,delta*2.7)
	projection = move_toward(projection,1. if chart_open else 0.,delta*1.9)
	_pose(2,Models.LEVER,Basis(X,.62-1.24*switch_amount))
	for i in 4: _pose(8+i,Vector3.ZERO,Basis.IDENTITY,Vector3.ZERO,ONE*(1.-.84*smoothstep(i*.25,i*.25+.21,switch_amount)))
	angle += delta*(.34+projection*1.12)
	for i in 3:
		var ring := Basis(UP,i*.94)*Basis(X,.28+i*.41)
		_pose(i+4,Models.ORRERY,Basis(ring.y,angle*(1.+.56*i)))
	_pose(7,Models.ORRERY,Basis(UP,.19*sin(age*.51)).scaled(ONE*projection))
	_pose(1,Models.ORRERY,Basis.IDENTITY,Vector3.ZERO,ONE*(1.-.43*switch_amount))

func _bird() -> void:
	var t := _since("bird")
	var f := _lift("bird")
	var p := Models.PERCH
	var hop := sin(f*PI)
	var lean := Basis(UP,.29*sin(age*1.4)+.17*sin(2.39*age))
	var offset := (grip-p)*f+UP*(.177*hop+.003*sin(3.*age))
	_pose(1,p,lean,offset)
	var head := p+UP*.094+Z*.032
	var look := Basis(UP,.45*sin(age*1.75))*Basis(X,.14+.11*sin(age*2.74))
	_pose(4,head,lean*look,offset+(lean*(head-p)-(head-p)))
	for i in 2:
		var s := i*2.-1.
		var joint := p+Vector3(.034*s,.086,.008)
		var wings := Basis(UP,-s*1.37*hop)*Basis(X,(.75*sin(t*34.)-.41)*hop)
		_pose(5+i,joint,lean*wings,offset+lean*(joint-p)-(joint-p))
	_pose(7,p,lean*Basis(X,.15*sin(4.*age)),offset)

func _sea() -> void:
	var t := _since("tap")
	var p := Models.HUB-Z*.027+Vector3(0,.01,.043)
	var kick := exp(-2.35*t)*sin(8.8*t)
	var offset := Vector3(.039*sin(age*1.25)+.056*kick,.021*cos(age*2.25),-.005*cos(age*2.25))
	_pose(4,p,Basis(Z,.12*sin(age*2.75)),offset)
	_pose(5,p-X*.036,Basis(UP,.62*sin(age*8.+kick*7.)),offset)
	for i in 2:
		var f := clampf((t-i*.16)/.82,0.,1.)
		_pose(6+i,p,Basis.from_scale(ONE*(f if f<1. else 0.)))
	for i in 4:
		var f := clampf((t-i*.096)/1.1,0.,1.)
		_pose(8+i,p,Basis.from_scale(ONE*sin(f*PI)),UP*(.12*f)+X*(sin(f*7.+i)*.012))

func _desert() -> void:
	var lift := _lift("lantern")
	var top := Models.LAMP+UP*.296
	var swing := Basis(Z,.18*lift*sin(_since("lantern")*6.))
	var offset := (grip-top+UP*.161)*lift
	_pose(1,top,swing,offset)
	_pose(4,top,swing,offset,ONE*(1.+.51*lift+.06*sin(age*4.3)))
	var t := _since("coal")
	_pose(2,Models.COAL,Basis.IDENTITY,Vector3.ZERO,ONE*(1.+1.3*exp(-t*2.)))
	for i in 8:
		var f := clampf((t-.058*i)/.74,0.,1.)
		var arc := Vector3(.067*sin(i*4.),.48-.31*f,.058*cos(i*4.))*f
		_pose(5+i,Models.COAL,Basis.from_scale(ONE*(sin(f*PI))),arc)

func _crystals() -> void:
	for i in 3:
		var t := _since(["crystal","crystal2","crystal3"][i])
		var p := Vector3((i-1)*.138,.004,0)
		var f := clampf(t/1.13,0.,1.)
		_pose(1+i,p,Basis(Z,.079*exp(-4.*t)*sin(t*26.)),UP*(.028*sin(PI*f)),ONE*(1.+.77*exp(-t*3.)))
		_pose(4+i,p,Basis.from_scale(ONE*sin(f*PI)),UP*(f*.32))
