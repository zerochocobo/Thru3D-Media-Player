extends RefCounted
## Nile terrace in the last light. All scenery is made once at pack time.
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const WATER := -.79
var k
var rng := RandomNumberGenerator.new()

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 3409
	k.layer = 1
	sky()
	k.layer = 0
	river()
	for s in [-1,1]:
		for i in 9:
			k.box(Vector3(s*(6.2+i*.32),-.16-i*.16,-1.6),Vector3(.5,.32,9.55+i*.54),Color("a95637"))
		obelisk(Vector3(s*6.35,-.32,-9.8),6.52 if s<0 else 5.76)
		for j in 3:
			var root := Vector3(s*(9.8+rng.randf_range(-1.,1.)),WATER,3-j*3.5)
			shingle(root,2.45)
			palm(root,rng.randf_range(3.55,5.75))
	for i in 9:
		k.box(Vector3(0,-.151-i*.16,-6.38-i*.31),Vector3(12.4+i*.66,.307,.42),Color("db8650"))
	# Two landings frame the steps.
	for s in [-1,1]:
		k.box(Vector3(s*6.35,-.95,-9.7),Vector3(2.2,1.36,5.5),Color("924630"))
		k.box(Vector3(s*6.35,-.28,-9.7),Vector3(2.34,.12,5.6),Color("ed995b"))
		for j in range(6):
			k.box(Vector3(s*8.6,-1.,-10-j*3.6),Vector3(1.8,.83,3.63),Color("9c5036"))
			for x in [-.74,.74]:
				k.box(Vector3(s*8.6+x,-.30,-10-j*3.6),Vector3(.16,.75,.16),Color("562b32"))
				k.disc(Vector3(s*8.6+x,.15,-9.9-j*3.6),X*.085,Y*.13,Color("ffdf80"),6)
	for i in 12:
		var p := Vector3(rng.randf_range(-34.,38.),WATER,-rng.randf_range(33.,40.))
		palm(p,rng.randf_range(2.,5.5))
	for i in 33:
		var p := Vector3(rng.randf_range(-38.,39.),WATER,-rng.randf_range(37.,41.))
		var h := rng.randf_range(1.,3.8)
		k.box(p+Y*h*.5,Vector3(rng.randf_range(1.,3.),h,2.),Color("944351").lerp(Color("f79459"),rng.randf()*.65))
		if i%3==0: k.box(p+Y*h,Vector3(1.23,.28,1.8),Color("fd985c"))
		k.quad(p+Z*1.02,p+Z*1.02+X*.34,p+Z*1.02+X*.34+Y*h*.6,p+Z*1.02+Y*h*.6,Color("683241"))
	for p in [Vector3(2.5,14,-58),Vector3(19,9.3,-51),Vector3(-22,7,-48),Vector3(35,13,-50)]:
		var a := Vector3(p.x,WATER,p.z)
		var h: float = p.y*.865
		var v := a+Y*h
		# Narrow courses catch the light at slightly different angles.
		var left := a-X*h*1.1
		var right := a+X*h*1.1
		var near := a+Z*h
		for j in 27:
			var u := j/27.
			var t := (j+1.)/27.
			var scale := .94+.032*sin(23.*j)+.041*t
			var face := Color("fa9954")*scale
			var shade := Color("a45053")*scale
			k.quad(left.lerp(v,u),near.lerp(v,u),near.lerp(v,t),left.lerp(v,t),Color(face,1.))
			k.quad(near.lerp(v,u),right.lerp(v,u),right.lerp(v,t),near.lerp(v,t),Color(shade,1.))
		k.tri(v+Z*.05,v+(-X*1.1-Y)*h*.115+Z*.05,v+(Z-Y)*h*.115+Z*.05,Color("ffe79e"))
	sail(Vector3(-1.45,WATER,-14.),.86)
	sail(Vector3(8.24,WATER,-26.),1.12)
	sail(Vector3(14.2,WATER,-12.),1.)
	for i in 9:
		var a := Vector3(5.3+i*.8,5.4+absf(4-i)*.26+rng.randf()*.34,-22.-rng.randf()*4.)
		k.motion(1,a.x,a.y)
		for s in [-1,1]:
			var b: Vector3 = a+X*s*.23+Y*rng.randf_range(-.1,.17)
			k.tri(a,b,b+Y*.065,Color("582e43"))
			k.tri(b+Y*.065,b,b+X*s*.21-Y*.04,Color("582e43"))
	k.motion(0)

func sky() -> void:
	for i in 64:
		var a := -Z.rotated(Y,i*TAU/64.)
		var b := -Z.rotated(Y,(i+1)*TAU/64.)
		var prev_l := a*82.-Y*4.
		var prev_r := b*82.-Y*4.
		var prev_c := Color("ff9951")
		for row in [[3.,"ffbf6a"],[11.,"ff9851"],[22.,"ce5b58"],[43.,"703e67"],[82.,"402e5a"]]:
			var l: Vector3 = a*82.+Y*row[0]
			var r: Vector3 = b*82.+Y*row[0]
			var c := Color(row[1])
			k.tri_colors(prev_l,prev_r,l,glow(prev_l,prev_c),glow(prev_r,prev_c),glow(l,c))
			k.tri_colors(prev_r,l,r,glow(prev_r,prev_c),glow(l,c),glow(r,c))
			prev_l=l
			prev_r=r
			prev_c=c
		k.tri(prev_l,prev_r,Y*95.,prev_c)
		var base := a*68.-Y*3.
		k.tri(base-(b-a)*72.,base+(b-a)*104.,base+Y*rng.randf_range(6.,12.),Color("d1725a"))
	var sun := Vector3(-17.2,7.8,-62.)
	k.disc(sun,X*4.3,Y*4.3,Color("fffad2"),64)
	for i in 48:
		var p := Vector3(rng.randf_range(-54.,54.),rng.randf_range(6.,21.),-52.)
		if absf(p.x+14.)<6. and p.y < 11.: continue
		k.tri_colors(p-X*6.,p+X*5.,p+Y*rng.randf_range(.12,.5),Color("ff9459"),Color("ff9f63"),Color("db635a"))

func glow(p: Vector3, c: Color) -> Color:
	var sun := Vector3(-17.2,7.8,-62.).normalized()
	return c.lerp(Color("fff387"),.96*exp(-p.normalized().distance_squared_to(sun)*36.))

func river() -> void:
	# Long strips of reflected light follow the sun's bearing, narrowing towards the stairs.
	var origin := Y*WATER
	var shine := Vector3(-.277,0,-1).normalized()
	for i in 144:
		var a := -Z.rotated(Y,TAU*i/144.)
		var b := -Z.rotated(Y,TAU*(i+1)/144.)
		var ca := Color("dc6d57").lerp(Color("ffe486"),pow(maxf(0.,a.dot(shine)),110))
		var cb := Color("dc6d57").lerp(Color("ffe486"),pow(maxf(0.,b.dot(shine)),110))
		k.tri_colors(origin,origin+a*84,origin+b*84,Color("aa4642"),ca,cb)
	for i in 1080:
		var d := rng.randf_range(7.,39.)
		var x := rng.randfn(-.277*d,d*.052) if i<385 else rng.randf_range(-24.,24.)
		var p := origin+Vector3(x,.005+rng.randf()*.027,-d)
		var w := X*rng.randf_range(.09,.76)
		var c := Color("ee8762") if i%2==0 else Color("753244")
		if absf(x/d+.277)<.071: c = Color("ffe386") if i%3 else Color("fffcbb")
		if d < 24. or absf(x/d+.277)<.13: k.motion(2,x,d)
		k.tri(p-w,p+w,p+Z*rng.randf_range(.02,.14),c)
		k.motion(0)

func shingle(p: Vector3, width: float) -> void:
	for j in 15:
		var a := p+X.rotated(Y,j*TAU/15.)*width
		var b := p+X.rotated(Y,(j+1)*TAU/15.)*width
		k.tri_colors(a,b,p+Y*.56, Color("552939"),Color("542a40"),Color("d67648"))
		var d := p-a
		k.tri(a,a+d*.65,a+d*.4+Y*(.25+.44*sin(j*3.8)),Color("452337"))

func palm(p: Vector3, h: float) -> void:
	var o := p+Vector3(rng.randf_range(-.75,.75),h,0)
	k.beam(p,o,h*.046,h*.05,Color("592e3a"))
	if p.z > -30.: k.motion(3,o.x,o.z,h)
	for i in 12:
		var t := X.rotated(Y,TAU*i/12+rng.randf()*.34)
		var v := t.cross(Y)*h*.038
		var l := t*h*rng.randf_range(.25,.43)
		var m := o+l*.47+Y*h*(.115 if i%2 else .017)
		var tip := o+l-Y*h*(.04 if i%2 else .20)
		for s in [-1,1]:
			var c := Color("643337") if s>0 else Color("37243a")
			k.tri(o,m+v*s,m+Y*.065,c)
			k.tri(m+Y*.065,m+v*s,tip,c)
			for j in (0 if p.z < -30. else 4):
				var f := j*.21
				var q := m.lerp(tip,f)
				k.tri(q,q+v*s*1.38*(1.-f)-Y*h*.034+l*.12,q.lerp(tip,.29),c)
	k.motion(0)

func obelisk(p: Vector3, h: float) -> void:
	k.box(p+Y*.29,Vector3(1.62,.6,1.62),Color("8d4337"))
	k.box(p+Y*.64,Vector3(1.78,.16,1.78),Color("f8a04e"))
	var top := p+Y*h
	for i in 4:
		var a := (X+Z).rotated(Y,i*PI/2.)
		var b := (X+Z).rotated(Y,(i+1)*PI/2.)
		var c := Color("fcaa53") if i==2 else Color("8a4141")
		var foot := Color("51233b") if i!=2 else Color("db6341")
		k.tri_colors(p+a*.59,p+b*.59,top+a*.36,foot,foot,c)
		k.tri_colors(p+b*.59,top+a*.36,top+b*.36,foot,c,c)
		k.tri(top+a*.36,top+b*.36,top+Y*1.02,Color("ffdd6c") if i%2 else Color("cc6936"))
	var ink := Color("3f1d32")
	var gold := Color("ed8852")
	for s in [-1,1]:
		var u: Vector3 = p+Y*.73+Z*.588+X*s*.258
		var v: Vector3 = top+Z*.38+X*s*.185
		k.quad(u-X*.014,u+X*.014,v+X*.011,v-X*.011,gold)
	# Recessed cartouches, reed marks and sun glyphs on the two piers.
	for i in 10:
		var f := .165+i*.081
		var a := p+Y*h*f+Z*(.612-.23*f)
		var r := .159-.056*f
		match i%4:
			0:
				k.disc(a,X*r,Y*r,ink,14)
				k.disc(a+Z*.006,X*r*.56,Y*r*.56,gold,14)
			1:
				for j in 3:
					var v := a+Y*.068*j
					k.quad(v-X*r,v+X*r,v+X*r+Y*.021,v-X*r+Y*.021,ink)
			2:
				k.tri(a-X*r,a+X*r,a+Y*.21,ink)
				k.tri(a-X*r,a-X*.18-Y*.063,a+X*r-Y*.063,ink)
			3:
				k.band(a+Y*.12,X*.088,Y*.096,.58,ink,12)
				k.quad(a-X*.023-Y*.135,a+X*.023-Y*.135,a+X*.023+Y*.051,a-X*.023+Y*.051,ink)
				k.quad(a-X*r,a+X*r,a+X*r+Y*.032,a-X*r+Y*.032,ink)

func sail(p: Vector3, scale: float) -> void:
	k.motion(4,p.x,p.z)
	var o := p+Y*.27*scale
	var tip := o+Vector3(-.93,3.45,0)*scale
	var bow := o+X*scale*1.52
	var stern := o-X*scale*1.52
	k.quad(bow,stern,p-X*scale,p+X*scale,Color("441e32"))
	k.beam(o,tip,.052,.05,Color("372341"))
	k.beam(o,tip+X*1.91*scale-Y*.82*scale,.052,.052,Color("542333"))
	var clew := bow+Y*.22
	var peak := tip+X*1.88*scale-Y*.82*scale
	# Wind fills the panels between the taut edges of the lateen sail.
	for side in [0,1]:
		var end := tip if side else clew
		var straw := Color("e59452") if not side else Color("ffda88")
		var dusk := Color("a24c3d") if not side else Color("ce7c48")
		for j in 8:
			var u := j / 8.
			var v := (j + 1) / 8.
			var a := end.lerp(peak,u)
			var b := end.lerp(peak,v)
			var panel := straw.lerp(dusk, .24 + .2*cos(u*PI))
			var seam := panel.darkened(.11 if j % 3 == 0 else .035)
			k.motion(5,p.x,p.z,scale)
			var c := o.lerp(a,.55)
			var d := o.lerp(b,.55)
			k.tri_colors(o,c,d,seam,panel,panel.lightened(.21))
			k.tri_colors(c,a,b,panel,seam,straw)
			k.tri_colors(b,d,c,straw,panel.lightened(.21),panel)
	k.motion(4,p.x,p.z)
	k.beam(tip,peak,.04,.04,Color("472134"))
	k.beam(peak,bow,.018,.018,Color("6a3433"))
	k.beam(tip,stern,.019,.019,Color("592b2d"))
	k.motion(6,p.x,p.z,tip.x)
	k.tri(tip,tip+X*.63,tip+Y*.22,Color("a63437"))
	k.motion(4,p.x,p.z)
	k.tri(o,tip,stern+Y*.28,Color("d2734d"))
	for j in 24:
		var q := p+Z*j*.107+Y*.033
		var wid := X*rng.randf_range(.23,1.)*(1.-j/28.)
		k.motion(7,p.x,p.z,j)
		k.tri(q-wid,q+wid,q+Z*.09,Color("803442") if j<5 else Color("ed9e59"))
	k.motion(0)
