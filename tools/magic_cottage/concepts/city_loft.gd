extends RefCounted
## From the loft the river bends past a suspension bridge. The buildings
## nearest the glass have recessed rooftop plant and illuminated interiors.

const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const WATER := -7.5
const MOON_POS := Vector3(-21, 31.55, -102)
const AMBER := Color("fcbb78")
const LILAC := Color("9387bc")
const MOON := Color("ffe2ad")
const SIGNAL := Color("ff5b54")
var k
var rng := RandomNumberGenerator.new()

func build(kit) -> void:
	build_landscape(kit)

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 201613
	k.layer = 1
	_twilight()
	k.layer = 0
	_financial_district()
	_bridge()
	_rooftops()
	_quays()
	_last_train()

func _last_train() -> void:
	# The riverside viaduct passes between the near roofs and the next block.
	# Cars are hidden behind the station walls at either end of their run.
	var rail := Vector3(-1.5, -1.82, -20.2)
	var concrete := Color("352e4e")
	k.box(rail-Y*.19, Vector3(36.,.38,.89), concrete)
	for j in 8:
		var p := rail + X*(j-3.5)*4.73
		k.box(p-Y*3.,Vector3(.48,5.43,.56),concrete)
		_slit(p-X*.94+Z*.46-Y*.22,X*1.88,.042,Color("c38272"))
	for side in [-1.,1.]:
		var p: Vector3 = rail + X*side*16.4
		k.box(p+Y*.53,Vector3(3.65,1.12,1.25),concrete)
		k.box(p+Y*1.11,Vector3(4.35,.12,1.58),Color("554560"))
		_slit(p-X*1.77+Z*.642+Y*.77,X*3.54,.10,AMBER)
	# Car windows and different seat silhouettes travel with their own coach.
	k.motion(5)
	for j in 5:
		var p := rail - X*j*2.91
		k.box(p+Y*.45,Vector3(2.84,.77,.68), Color("897b92"))
		var edge := p + Z*.352 - X*1.42
		_slit(edge+Y*.11,X*2.84,.10,Color("ce4f52"))
		_slit(edge+Y*.28,X*2.84,.45,Color("232442"))
		for i in 6:
			var pane := edge + X*(.08+i*.456) + Z*.012 + Y*.34
			_slit(pane,X*.389,.315,Color("ffe79b") if (j+i)%3 else Color("eab283"))
			if (i+j)%2:
				_slit(pane+X*.12+Z*.009,X*.127,.11+.08*cos(7*i+j),concrete)
		if j==0 or j==4:
			_slit(edge+X*(2.66 if j==0 else .02)+Y*.18+Z*.016,X*.151,.11,MOON if j==0 else SIGNAL)
	k.motion(0)

func _strip(p: Vector3, u: Vector3, v: Vector3, bottom: Color, top: Color) -> void:
	k.tri_colors(p, p + u, p + u + v, bottom, bottom, top)
	k.tri_colors(p, p + u + v, p + v, bottom, top, top)

func _slit(p: Vector3, u: Vector3, h: float, c: Color) -> void:
	k.quad(p, p + u, p + u + h * Y, p + h * Y, c)

func _rad(a: float) -> Vector3:
	return Vector3(sin(a), 0, -cos(a))

func _glow(p: Vector3, shade: Color) -> Color:
	var distance := 128. * p.normalized().distance_to(MOON_POS.normalized())
	return shade.lerp(Color("ef9b87"), .51 * exp(-distance * distance / 62.))

func _twilight() -> void:
	var levels := [-14., 0., 10., 21., 40., 63., 110., 232.]
	var tones := ["645270", "a6627b", "ca797c", "80537a", "403869", "292951", "161d40", "0a1025"]
	for i in 40:
		var p := _rad(i * TAU / 40.) * 128.
		var q := _rad((i + 1) * TAU / 40.) * 128.
		# Interpolate the aureole into the sky itself. The patch shares its
		# perimeter with the ordinary bands so that it has no circular edge.
		var cols := 8 if i in [37,38,39] else 1
		for x in cols:
			var u := p.lerp(q, float(x)/cols)
			var v := p.lerp(q, float(x+1)/cols)
			for j in levels.size() - 1:
				var rows := 7 if cols > 1 and j in [3,4] else 1
				for y in rows:
					var a := float(y)/rows
					var b := float(y+1)/rows
					var low := Y * lerpf(levels[j],levels[j+1],a)
					var high := Y * lerpf(levels[j],levels[j+1],b)
					var s := Color(tones[j]).lerp(Color(tones[j+1]),a)
					var t := Color(tones[j]).lerp(Color(tones[j+1]),b)
					k.tri_colors(u+low,v+low,v+high,_glow(u+low,s),_glow(v+low,s),_glow(v+high,t))
					k.tri_colors(u+low,v+high,u+high,_glow(u+low,s),_glow(v+high,t),_glow(u+high,t))
		k.tri(p + Y * WATER, q + Y * WATER, Y * WATER, Color("292649"))
	k.disc(MOON_POS, X * 3.48, Y * 3.48, MOON, 40)
	for i in 104:
		var a := rng.randf_range(-1.9, 1.9)
		var p := 112. * _rad(a) + Y * rng.randf_range(32., 95.)
		k.tri(p - X * .11, p + X * .11, p + Y * .16, Color("9686af"))
	# Broken paths of reflected light on a river slightly below the trees.
	for i in 54:
		var x := rng.randf_range(-60., 75.)
		var tint := LILAC if i % 3 else AMBER
		for j in 9:
			var p := Vector3(x + rng.randf_range(-.54, .54), WATER + .014 + j*.004, rng.randf_range(-62., -22.))
			var w := X * rng.randf_range(.17, 1.04)
			var tip := p + w * .75 + Z * rng.randf_range(.25, .97)
			var c := Color("352c53").lerp(tint, rng.randf_range(.07, .56))
			if p.x > 0. and p.x < 47. and p.z > -46.:
				k.motion(4,p.x+p.z)
				k.tri(p, p+w, tip, c)
				k.motion(0)

func _financial_district() -> void:
	# Thin silhouettes in the residual light, followed by freestanding blocks
	# set back from the waterfront. Keep the right bank low behind the bridge.
	for i in 90:
		var a := -1.83 + i * .042
		var p := _rad(a) * rng.randf_range(86., 93.)
		var across := _rad(a + PI/2.)
		var h := rng.randf_range(12., 26.) - 5.*maxf(sin(a), 0)
		var w := rng.randf_range(2.9, 6.)
		var c := Color("594770").lerp(Color("92617c"), rng.randf())
		_strip(p - across*w*.5 + Y*WATER, across*w, h*Y, Color("50416a"), c)
		for j in 4:
			var t := p * .999 + Y * (WATER + h - j*1.4 - .8)
			_slit(t-across*w*.31, across*w*.62, .21, c.lerp(AMBER, rng.randf_range(.12, .47)))
	for i in 40:
		var a := -1.77 + i*.089
		var pos := _rad(a) * rng.randf_range(59., 67.)
		var h := rng.randf_range(6., 17.) - maxf(sin(a), 0.) * 5.
		if i%9 == 0:
			h *= 1.72
		_building(pos + Y*h, rng.randf_range(3.1, 5.42), 3.84, 2, i)
	for i in 12:
		var a := -1.65 + i*.169
		var p := _rad(a) * rng.randf_range(31., 38.)
		var h := rng.randf_range(.5, 7.85)
		if i in [5, 10]:
			h += 6.8
		_building(p + Y * h, 4.2, 3.8, 1, i)

func _building(top: Vector3, w: float, d: float, tier: int, style: int) -> void:
	var colour := Color("171b34").lerp(Color("544675"), tier * .34 + rng.randf()*.19)
	var hot := AMBER if style % 3 != 0 else Color("98b9ec")
	var sx := signf(top.x)
	var sz := signf(top.z)
	var p := top - X * sx * w*.5 - Z * sz * d*.5
	var height := top.y - WATER + .1
	var clear := .021 if tier == 0 else .048
	var dx := X * sx * w
	var dz := Z * sz * d
	k.quad(p, p+dx, p+dx+dz, p+dz, colour.lightened(.14))
	for side in 2:
		var u := dx if side == 0 else dz
		var normal := -Z*sz if side == 0 else -X*sx
		var face := colour if side == 0 else colour.darkened(.31)
		_strip(p - Y * height, u, Y * height, face.darkened(.41), face)
		var origin := p + normal * clear
		var floors := [9, 11, 12]
		var pitch := [.98, 1.28, 1.49]
		var cols := 6 - tier*2
		var fraction := 1. / cols
		for floor_index in floors[tier]:
			var level: float = (floor_index + .88) * pitch[tier]
			if level > height:
				break
			var row := origin - Y * level
			if style%3 == 1 and tier < 2:
				_slit(row - Y*.13, u, .084, face.lerp(LILAC, .32))
			for col in cols:
				if rng.randf() < .22 + .12*tier:
					continue
				var pane := row + u * ((col + .11) * fraction)
				var light := hot if rng.randf() > .34 else Color("ffc5a1")
				var tint := face.lerp(light, rng.randf_range(.11, .94-tier*.17))
				var window := u * (fraction*.78)
				var occupied: bool = (style*3 + col + floor_index*5 + side*7) % 9 == 0
				if occupied: k.motion(1, float(style)*2.37 + float(col)*.91 + float(floor_index)*4.1)
				_slit(pane, window, .43, tint)
				if occupied: k.motion(0)
				if tier == 1 or (tier == 2 and style%3 == 2):
					_slit(pane+normal*.018 + window*.46, window*.048, .43, face)
				if tier == 0:
					var rail := pane + normal * .012
					_slit(rail + window*.31, window*.055, .43, face)
					_slit(rail, window, rng.randf_range(.04,.13), tint.darkened(.48))
		if style % 4 == 0:
			_slit(origin + u*.03 - Y*height, u*.033, height, face.lerp(hot,.69))
		if tier < 2 or style % 2 == 0:
			_slit(origin - Y*.26, u, .073, face.lerp(hot,.79))
	if style % 2 == 0:
		k.box(top + Y*.41, Vector3(w*.66, .82, d*.69), colour)
	if style % 4 == 0:
		k.box(top + Y*1.25, Vector3(w*.39, .92, d*.36), colour)
		k.box(top + Y*2.72, Vector3(.071, 2.22, .071), colour)
		k.motion(2, float(style)*.54)
		k.box(top + Y*3.84, Vector3(.148,.22,.148), SIGNAL)
		k.motion(0)

func _bridge() -> void:
	# A twin-towered suspension span, tilted to show the far carriageway.
	var c := Vector3(28., .08, -34.5)
	var u := Vector3(.92, 0, .39).normalized()
	var out := u.cross(Y)
	var axes := Basis(u, Y, out)
	var frame := Color("462e4d")
	var paint := Color("b9564f")
	k.box(c, Vector3(58.,.67,2.76), frame, axes)
	for s: float in [-1.,1.]:
		var tip := c + s*u*28.8
		for j in 4:
			var pier := tip - s*u*3.38*j
			k.box(pier-Y*3.98,Vector3(.77,7.74,2.15),frame,axes)
			k.box(pier-Y*6.82,Vector3(1.75,1.68,3.18),paint.darkened(.56),axes)
		k.box(tip+s*u*3.74-Y*4.15,Vector3(7.64,8.23,12.1),frame,axes)
		k.box(tip+s*u*5.67-Y*.04, Vector3(12.4,.56,2.76),frame,axes)
		# A covered approach hides the traffic wrap at each end of the span.
		var tunnel := tip+s*u*4.2
		k.box(tunnel+Y*1.32,Vector3(7.52,.27,3.21),frame,axes)
		k.box(tunnel+Y*.74+out*1.41,Vector3(7.52,.99,.24),frame,axes)
		k.box(tunnel+Y*1.08+out*1.54,Vector3(7.12,.09,.04),AMBER,axes)
		for j in 6:
			var p := tip + u*j*.86*s + out*4.28
			k.box(p-Y*1.4,Vector3(.84,4.2,2.3),Color("282642"),axes)
			k.box(p+Y*.03 + out*1.17,Vector3(.61,.26,.08),AMBER,axes)
	for side in [-1., 1.]:
		var base: Vector3 = c + out * side * 1.24
		for pair in [-1., 1.]:
			var p: Vector3 = base + u * pair * 11.
			k.box(p + Y*.89, Vector3(.66,15.8,.69), paint, axes)
			k.box(p + Y*8.84, Vector3(.72,.16,.78), MOON, axes)
			k.box(p + out*.349 + Y*4.34, Vector3(.25,7.8,.04), AMBER, axes)
			if side > 0:
				for j in 3:
					k.box(p - out*1.24 + Y*(2.72+2.62*j), Vector3(.53,.61,2.56), paint, axes)
		for i in 48:
			var x := (i - 24) * 1.1
			var h := _cable(x)
			var foot := base + u*x
			var a := foot + Y*h
			var b := foot + u*1.1 + Y*_cable(x+1.1)
			k.quad(a, b, b+Y*.126, a+Y*.126, AMBER)
			k.quad(foot, foot + u*.062, a + u*.062, a, frame)
			if i%4==0:
				_slit(foot+Y*.36, u*.34, .072, AMBER)
			var bulb := a + Y*.091 + out*.064
			if side > 0:
				k.disc(bulb, u*.087, Y*.087, MOON, 5)
			else:
				k.tri(bulb-u*.08,bulb+u*.08,bulb+Y*.12,AMBER)
		# Two lanes. Each car wraps as a unit beyond the approaches. Keep the
		# roofline above the guard rail and the lamps inset from the towers.
		for i in 15:
			var offset: float = i*4.4+1.32*sin(i*2.43+side)
			var p: Vector3 = c+u*(offset-33.)+out*side*.57+Y*.36
			var bus := i%6 == 1
			var length_v := 1.86 if bus else .94
			var height := .58 if bus else .34
			var paintwork := Color("65547b") if i%3 else Color("b67058")
			k.motion(3,offset,side)
			k.box(p+Y*height*.5,Vector3(length_v,height,.42),paintwork,axes)
			var face: Vector3 = p + out*.218 - u*length_v*.5
			_slit(face+Y*height*.43+u*.097, u*(length_v-.194),height*.4,Color("332844"))
			var tail: Vector3 = face+u*(length_v-.23 if side>0. else .02)
			var head: Vector3 = face+u*(.02 if side>0. else length_v-.23)
			_slit(tail+Y*.065, u*.21,.112,SIGNAL)
			_slit(head+Y*.075, u*.21,.112,MOON)
			k.motion(0)

func _cable(x: float) -> float:
	if absf(x) < 11.:
		return 1.79 + x*x*.055
	return .43 + .035 * (26. - absf(x)) * (26. - absf(x))

func _rooftops() -> void:
	_building(Vector3(-15.,2.84,-4.5), 6.5, 5.6, 0, 1)
	_building(Vector3(-9.5,-.33,-13.), 5.6, 6.2, 0, 3)
	_building(Vector3(14.4,.36,-6.6), 6.1, 6.6, 0, 5)
	_building(Vector3(9.4,-1.98,-11.), 5.2, 5.6, 0, 3)
	for p in [Vector3(-9.5,-.33,-13.), Vector3(14.4,.36,-6.6), Vector3(9.4,-1.98,-11.)]:
		for side in [-1.,1.]:
			k.box(p + Y*.128 + Z*side*2.63, Vector3(5.13,.26,.105), Color("4f4261"))
			k.box(p + Y*.128 + X*side*2.51, Vector3(.105,.26,5.2), Color("493854"))
			for j in 3:
				var q: Vector3 = p + X*(j*.92-.9) + Z*side*.82
				k.box(q + Y*.43, Vector3(.76,.86,1.11), Color("383658"))
				for r in 4:
					_slit(q + Z*.565 - X*.31 + Y*(.29+r*.136), X*.62, .058, Color("151931"))
		var mast: Vector3 = p + X*1.95 - Z*.8
		k.box(mast + Y*1.06, Vector3(.082,2.12,.082), Color("171d39"))
		k.motion(2, p.x*.72)
		k.box(mast + Y*2.18, Vector3(.128,.14,.128), SIGNAL)
		k.motion(0)
		for s in [-1.,1.]:
			k.beam(mast+Z*s*.76, mast+Y*1.33, .036,.036, Color("373858"))

func _quays() -> void:
	var stone := Color("35304d")
	# Terraced quays turn downriver beyond the closest roof. Thin ribbons
	# of light only lie on the sides of buildings facing the river.
	for j in 13:
		var tip := Vector3(21.2+j*3.6, WATER+.64, -11.4+j*.19)
		k.box(tip,Vector3(3.61,1.45,10.),stone)
		k.box(tip+Y*.82-Z*4.14,Vector3(3.61,.34,.26),Color("53415e"))
		k.box(tip+Y*1.11-Z*4.14,Vector3(2.84,.14,.26),AMBER)
		var height := 2.94+4.46*rng.randf()
		var roof := tip+Y*height+Z*rng.randf_range(-1.,2.)
		k.box(roof-Y*height*.5,Vector3(3.29,height,3.7),Color("22203e"))
		k.box(roof+Y*.36, Vector3(1.83,.91,1.24),Color("302b46"))
		for i in 4:
			if height < i+1.2:
				break
			var p := roof-X*1.67-Y*(1.12+i*1.03)
			for u in 4:
				var tint := stone.lerp(AMBER,rng.randf_range(.03,.88))
				_slit(p+Z*(u*.81-1.51), Z*.59, .29,tint)
		var base := tip+Z*2.25-Y*.55
		for i in 16:
			var a := base+Z*rng.randf_range(3.1,27.)+X*rng.randf_range(-.58,.58)
			var w := Z*rng.randf_range(.21,1.02)
			k.motion(4, a.x*.97+a.z*3.74)
			k.tri(a-w,a+w,a+X*.18,stone.lerp(AMBER,rng.randf_range(.07,.39)))
			k.motion(0)
	for i in 32:
		var p := Vector3(7.5+i*.94, WATER+.16, -19.31)
		for j in 9:
			var a := p+Z*rng.randf_range(.0, 6.51)
			var r := rng.randf_range(.16,.68)
			k.motion(4, a.x*1.48+a.z*2.79)
			k.tri(a-Z*r,a+Z*r,a+X*.11,stone.lerp(LILAC,rng.randf_range(.16,.62)))
			k.motion(0)
