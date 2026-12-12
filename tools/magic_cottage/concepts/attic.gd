extends RefCounted
## The open crown of an astronomer's clock tower. The sky and the town continue
## beyond the copper dome, so a lean changes the alignment of the different layers.
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const O := Vector3(0, 0, -.62)
const INK := Color("171528")
const BRONZE := Color("975937")
const GOLD := Color("e8a854")
const LIGHT := Color("ffe6a0")
const WOOD := Color("67303a")
var k
var rng := RandomNumberGenerator.new()

func build(kit) -> void:
	k = kit
	rng.seed = 761
	sky()
	town()
	var first: int = k.vertices.size()
	floor_map()
	dome()
	library()
	alchemy()
	for i in range(first, k.vertices.size()):
		var p: Vector3 = k.vertices[i]
		var sun := exp(-p.distance_squared_to(Vector3(-2.58,2.52,-1.42)) * .63)
		var red := exp(-p.distance_squared_to(Vector3(3.57,2.21,-2.44)) * .47)
		var magic := exp(-p.distance_squared_to(Vector3(3.78,1.45,-1.42)) * 2.2)
		var col: Color = k.colors[i]
		if col != LIGHT:
			var fill := .46 + .19 * smoothstep(0.,1.2,p.y)
			if p.y < .04: fill = 1.16 - .72 * smoothstep(1.6,4.,p.distance_to(O))
			var tint := Color(fill*.93,fill*.86,fill*1.02) + Color(.95,.71,.32) * sun + Color(.89,.48,.17) * red + Color(.08,.85,.86) * magic
			k.colors[i] = Color(col.r*tint.r, col.g*tint.g, col.b*tint.b)
	orrery()

## The packed room has a real brass dial and animated constellation glass. Complete
## the study beyond the field of view with a second ring of roofs and the zenith.
func build_landscape(kit) -> void:
	k = kit
	rng.seed = 761
	sky(false)
	town()
	for i in 24:
		var a := radial(i*TAU/24.)*90.
		var b := radial((i+1)*TAU/24.)*90.
		var high := Color("0b0d2c")
		var low := Color("37325d")
		k.tri_colors(a-Y*30,b-Y*30,a+Y*72,low,low,high)
		k.tri_colors(a+Y*72,b+Y*72,b-Y*30,high,high,low)
		k.tri(a+Y*72,b+Y*72,Y*72,high)
		k.tri(a-Y*30,b-Y*30,-Y*30,INK)
	for i in 560:
		var p := radial(rng.randf()*TAU)*rng.randf_range(1.,61.)+Y*62.
		var s := rng.randf_range(.024,.127)
		k.tri(p-X*s,p+X*s,p+Z*s*2.,Color("e6d2bd"))
	for i in range(-10,11):
		var x := i*1.34
		var w := rng.randf_range(.56,.85)
		var h := rng.randf_range(-1.8,-.63)+absf(x)*.082
		var p := Vector3(x,h,rng.randf_range(-13.,-10.))
		var color := Color("19162f").lerp(Color("392346"),rng.randf())
		k.box(p-Y*2.,Vector3(w*2.,4.,1.4),color)
		var top := p+Y*rng.randf_range(.6,1.18)
		var dark := color.darkened(.25)
		for corner in 4:
			var a := p+radial(PI*.25+corner*PI*.5)*w*1.55
			var b := p+radial(PI*.75+corner*PI*.5)*w*1.55
			k.tri_colors(a,b,top,dark,dark,Color("69436a"))
		for j in 3:
			for row in 3:
				if rng.randf() < .45: continue
				var b := p+X*(j-1)*.31-Y*(row*.46+.37)+Z*.702
				k.quad(b,b+X*.107,b+X*.107+Y*.195,b+Y*.195,Color("ffc780").darkened(rng.randf()*.60))

func sky(study := true) -> void:
	var stops := [-44., -4., 1., 5., 10., 19., 38., 72.]
	var palette := ["263263","594775","ec9076","8e5393","434484","252971","0e1346","080c22"]
	for i in range(1, stops.size()):
		var a := Vector3(-110, stops[i-1], -64)
		var b := Vector3(-110, stops[i], -64)
		var ca := Color(palette[i-1])
		var cb := Color(palette[i])
		k.tri_colors(a,a+X*220,b,ca,ca,cb)
		k.tri_colors(b,b+X*220,a+X*220,cb,cb,ca)
	for i in 870:
		var p := Vector3(rng.randf_range(-72,72), rng.randf_range(3,49), -61)
		var r := rng.randf_range(.02,.092)
		var c := Color("7984c2").lerp(Color("fffbd9"),rng.randf())
		k.tri(p-X*r, p+X*r, p+Y*r*1.9, c)
		if i % 16 == 0:
			k.quad(p-X*.08,p+Y*.44,p+X*.08,p-Y*.44,LIGHT)
			k.quad(p-Y*.07,p-X*.35,p+Y*.07,p+X*.35,LIGHT)
	var moon := Vector3(7.5, 9.4, -39)
	for i in 60:
		var t := -PI*.5 + PI*i/60.
		var u := t+PI/60.
		var a := X*cos(t)*2.6
		var b := X*cos(u)*2.6
		var c := moon + Y*sin(t)*2.6
		var d := moon + Y*sin(u)*2.6
		k.quad(c+a,d+b,d+b*.46,c+a*.46,Color("fff2c5"))
	if not study: return
	var last := Vector3.ZERO
	for mark in [Vector2(-13,9), Vector2(-10,8), Vector2(-8.4,10), Vector2(-6,9.5), Vector2(-3.2,12), Vector2(-.8,11.)]:
		var p := Vector3(mark.x,mark.y,-42)
		if last != Vector3.ZERO: k.beam(last,p,.048,.05,Color("97baf9"))
		k.disc(p,X*.125,Y*.125,Color("fff2d8"),10)
		last = p
	# A great astronomical arc, recessed beyond the real railing.
	var pivot := Vector3(0, .25, -8.6)
	for r: float in [5.05,5.18,5.42]:
		k.band(pivot,X*r,Y*r,.993, GOLD if r < 5.4 else BRONZE,96,0.,PI)
	for i in 101:
		var a := PI * i / 100.
		var axis := X * cos(a) + Y * sin(a)
		var width := .019 if i%5 == 0 else .008
		var reach := 4.85 if i%5 == 0 else 5.17
		k.beam(pivot + axis * reach, pivot + axis * 5.42,width,.02,LIGHT)

func town() -> void:
	for layer in 3:
		var z := -45. + 15. * layer
		var fog := Color("765283").lerp(Color("24204d"), layer * .5)
		for j in range(-24,25):
			var x := j * 1.65
			var h := rng.randf_range(-2.6, .75) + (absf(x) * .045)
			var p := Vector3(x,h,z+rng.randf_range(-1.,1.))
			var width := rng.randf_range(1.,1.5)
			var col := fog.lerp(INK,rng.randf()*.35)
			k.quad(p-X*width-Y*12,p+X*width-Y*12,p+X*width,p-X*width,col)
			var spire := rng.randf_range(.45,1.25)
			if abs(j)%7 == 3: spire = 2.85
			k.tri(p-X*width*1.15,p+X*width*1.15,p+Y*spire,col.darkened(.12))
			if spire > 2.:
				k.beam(p+Y*spire,p+Y*(spire+.65),.05,.05,GOLD)
			for i in 5:
				var q := p+Vector3(rng.randf_range(-.8,.8),-rng.randf_range(.2,2.1),.04)
				var light := LIGHT if rng.randf() > .45 else Color("ef9368")
				k.quad(q,q+X*.08,q+X*.08+Y*.17,q+Y*.17,light)

func radial(t: float) -> Vector3:
	return Vector3(sin(t),0,-cos(t))

func floor_map() -> void:
	k.box(O-Y*.10,Vector3(11,.18,10),INK)
	for i in 96:
		var a := radial(i * TAU / 96.)
		var b := radial((i+.99) * TAU / 96.)
		var dark := Color("231d33").lerp(Color("463049"), rng.randf()*.44)
		var warm := Color("6e3938").lerp(Color("312441"),.5-.5*a.z)
		k.tri_colors(O,O+a*4.95,O+b*4.95,dark,warm,warm)
	for r: float in [1.14,1.22,1.59,2.62,2.67,2.92,3.48]:
		k.band(O+Y*.01, X*r,Z*r,1.-.018/r,BRONZE.lightened(.08),96)
	for i in 120:
		var a := radial(TAU*i/120.)
		var w := Y.cross(a) * (.019 if i%5 == 0 else .009)
		k.tri(O+a*2.68+Y*.012-w,O+a*2.68+Y*.012+w,O+a*(2.9 if i%5 == 0 else 2.78)+Y*.012,GOLD)
	for i in 16:
		var a := radial(TAU*i/16.)
		var p := O + Y*.015
		var b := a.rotated(Y,PI/16.) * .44
		var end := p + a * (2.35 if i%2 == 0 else 1.5)
		k.tri(p,p+b,end,Color("a56a44"))
		k.tri(p,p+a.rotated(Y,-PI/16.)*.44,end,Color("69403a"))

func dome() -> void:
	for i in range(-11,12):
		var a := O + radial((i-.5)*TAU/24.)*4.86
		var b := O + radial((i+.5)*TAU/24.)*4.86
		for height: float in [.10,.245]:
			k.beam(a+Y*height,b+Y*height,.2,.11,WOOD)
			k.beam(a+Y*(height+.063),b+Y*(height+.063),.19,.02,GOLD)
		k.box(a+Y*.15,Vector3(.13,.31,.13),BRONZE)
		if abs(i) < 3: continue
		k.quad(a,b,b+Y*4.1,a+Y*4.1,Color("281c35"))
		k.quad(a+Y*4.1,b+Y*4.1,O+Y*6.1+(b-O)*.21,O+Y*6.1+(a-O)*.21,Color("3c2335"))
		k.beam(a,a+Y*4.1,.24,.24,WOOD)
		k.beam(a+Y*4.05,O+Y*6.12+(a-O)*.21,.23,.18,BRONZE)
		k.beam(a+Y*3.6,b+Y*3.6,.2,.14,GOLD)
	for z: float in [1.35,-.35,-2.]:
		var center := Vector3(0,1.17,z)
		for radius: float in [4.24,4.4,4.52]:
			var shade := GOLD if radius > 4.5 else WOOD
			k.band(center,X*radius,Y*radius,.979 if radius > 4.5 else .969,shade,48,0.,PI)
		for s: int in [-1,1]:
			k.box(center+X*(s*4.37)-Y*.59,Vector3(.29,1.25,.29),WOOD)
			for h: float in [.0,1.38,2.28,3.04]:
				var p := Vector3(s*sqrt(4.4*4.4-h*h),1.17+h,z)
				k.box(p,Vector3(.36,.12,.3),GOLD,Basis(Z,s*asin(h/4.4)))

func library() -> void:
	var covers := ["bd5c3c","51837d","344680","8a3448","503252","b77940"]
	for idx in range(4):
		var t := -1.09 - idx * .316
		var out := radial(t)
		var horiz := Y.cross(out)
		var rot := Basis(horiz,Y,out)
		var p := O + out * 4.18
		k.box(p+Y*1.87,Vector3(1.36,3.74,.15),INK,rot)
		for row in 8:
			var a := p+Y*(.14+row*.44)-out*.19
			k.box(a,Vector3(1.32,.061,.46),WOOD,rot)
			k.box(a-out*.237,Vector3(1.31,.013,.025),BRONZE,rot)
			for j in 11:
				var q := a+horiz*((j-5)*.108)-out*.038
				var h := rng.randf_range(.245,.385)
				var c := Color(covers[rng.randi()%covers.size()]).darkened(.06+.22*absf(row-4)/4.)
				k.box(q+Y*(.03+h*.5),Vector3(.101,h,.28),c,rot)
				k.box(q+Y*(.03+h*.76)-out*.143,Vector3(.083,.014,.01),GOLD,rot)
		k.box(p+horiz*.66-out*.26+Y*1.86,Vector3(.086,3.72,.43),BRONZE,rot)
	# The ladder leans across two shelf bays.
	for j in 2:
		var end := Vector3(-3.52,3.26,-1.64+j*.51)
		k.beam(end, end+Vector3(.72,-3.23,0),.073,.073,BRONZE)
	for j in 10:
		k.box(Vector3(-2.85-j*.068,.24+j*.306,-1.385),Vector3(.092,.051,.57),BRONZE)

func orrery() -> void:
	var pivot := Vector3(-2.46, 2.56, -1.10)
	k.beam(pivot+Y*.71,pivot+Y*2.38,.023,.023,BRONZE)
	for i in 4:
		var r := .89 - i*.119
		var axis := Vector3(.8,.27*i-.53,.47).normalized()
		var up := axis.cross(Vector3(.27*i-.5,.14,1)).normalized()
		k.band(pivot,axis*r,up*r,.981,GOLD if i%2==0 else BRONZE,64)
		var p := pivot + r*(axis*cos(i*1.7)+up*sin(i*1.7))
		k.disc(p,X*.074,Y*.074,LIGHT)
	for i in 4:
		k.disc(pivot+Z*.009*i,X*(.26-i*.044),Y*(.26-i*.044),Color("ee8427").lerp(Color("fffac8"),i/3.))
	for i in 16:
		var a := X*sin(i*PI/8.)+Y*cos(i*PI/8.)
		var b := Z.cross(a)
		k.tri(pivot+a*.27+b*.019,pivot+a*.27-b*.019,pivot+a*.35,LIGHT)

func ceramic(p: Vector3, profile: Array, color: Color, sides: int = 12) -> void:
	for j in sides:
		var a := radial(j * TAU / sides)
		var b := radial((j+1) * TAU / sides)
		for l in range(1, profile.size()):
			var m: Vector2 = profile[l-1]
			var n: Vector2 = profile[l]
			var key := .64 + .31 * a.z - .16*a.x + .22*signf(m.x-n.x)
			k.quad(p+a*m.x+Y*m.y,p+b*m.x+Y*m.y,p+b*n.x+Y*n.y,p+a*n.x+Y*n.y,Color(color.r*key,color.g*key,color.b*key))

func alchemy() -> void:
	# An arcing bench follows the dome. Warm candles give way to green glass.
	for i in 6:
		var t := .91+i*.217
		var axis := radial(t)
		var side := Y.cross(axis)
		var rot := Basis(side,Y,axis)
		var p := O+axis*3.96
		k.box(p+Y*.53,Vector3(.89,1.06,.61),WOOD,rot)
		k.box(p+Y*1.08,Vector3(.96,.10,.9),BRONZE,rot)
		k.box(p+Y*.88-axis*.31,Vector3(.72,.034,.043),GOLD,rot)
		for sign_x: int in [-1,1]:
			var door := p - axis*.323 + side*.19*sign_x
			k.box(door+Y*.43,Vector3(.345,.66,.043),BRONZE,rot)
			k.box(door+Y*.43-axis*.024,Vector3(.286,.58,.012),WOOD,rot)
			k.box(door+Y*.62-axis*.05,Vector3(.06,.06,.066),GOLD,rot)
		var base := p+Y*1.13
		if i == 0:
			ceramic(base,[Vector2(.14,0),Vector2(.231,.27),Vector2(.242,.32),Vector2(.19,.32)],Color("e1885b"))
			for j in 17:
				var d := radial(j*2.4)
				var v := base+Y*.28
				var q := v+d*rng.randf_range(.14,.35)+Y*rng.randf_range(.24,.55)
				var sideway := d.cross(Y)*.068
				var mid := v.lerp(q,.55)+Y*.12
				k.quad(v,mid+sideway,q,mid-sideway,Color("52a799").lerp(Color("c1e991"),rng.randf()))
			continue
		if i == 2:
			ceramic(base,[Vector2(.20,0),Vector2(.36,.16),Vector2(.36,.29),Vector2(.30,.38),Vector2(.35,.41),Vector2(.31,.44)],Color("45586c"),20)
			k.disc(base+Y*.436,X*.317,Z*.317,Color("8affdc"))
			for j in 18:
				var a := base+Y*rng.randf_range(.46,1.18)+X*rng.randf_range(-.15,.15)+Z*rng.randf_range(-.22,.22)
				k.disc(a,Z*.018,Y*.018,Color("9cffda"),8)
			continue
		for j in 3:
			var q := base+side*(j-1)*.242+axis*rng.randf_range(-.17,.17)
			var c := Color(["82d2ba","d0a35f","9c68b9","8fc6ee","a8385c"][(i+j)%5])
			var h := rng.randf_range(.21,.40)
			ceramic(q,[Vector2(.059,0),Vector2(.102,.11),Vector2(.084,h*.7),Vector2(.034,h*.82),Vector2(.034,h)],c,9)
			k.box(q+Y*h,Vector3(.072,.053,.072),GOLD,rot)
	for j in 4:
		var q := Vector3(3.4,2.48+.26*cos(2.*j),-2.6+j*.94)
		k.beam(q,q+Y*2.6,.017,.017,BRONZE)
		ceramic(q-Y*.23,[Vector2(.11,0),Vector2(.17,.08),Vector2(.17,.38),Vector2(.11,.46)],Color("ffb342"),8)
		for m in 8:
			var v := q + radial(m*PI*.25)*.17
			k.beam(v-Y*.16,v+Y*.16,.018,.018,BRONZE)
		for h: float in [-.24,.24]:
			k.box(q+Y*h,Vector3(.31,.05,.31),BRONZE)
	# The cupola's hanging lamp and the shelf on opposite sides frame the film.
	for j in 21:
		var q := Vector3(rng.randf_range(2.68,3.7),rng.randf_range(1.5,3.6),rng.randf_range(-2.9,-1.1))
		k.disc(q,X*.014,Y*.014,LIGHT,6)
