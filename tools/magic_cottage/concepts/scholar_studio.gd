extends RefCounted
## 秋水书榭 • A timber reading room on the edge of an autumn lake.
## All the scenery outside the veranda has depth, including the distant ridgelines.

const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const WATER := -.48
const WOOD := Color("643c2e")
const DARK := Color("322427")
const GOLD := Color("cb9253")
const PAPER := Color("fff2cb")
const TILE := Color("384043")
const INK := Color("202b30")
const MIST := Color("d7ded3")
const LAKE := Color("88aaa5")
var k
var rng := RandomNumberGenerator.new()

func build(kit) -> void:
	build_landscape(kit)
	_veranda()
	_desk()
	_planter()

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 19184
	_landscape()
	_bridge()
	_village()
	k.layer = 3
	_maple()
	k.layer = 0
	_falling_leaves()
	_koi()

func _koi() -> void:
	# Swim in a narrow arc below the veranda. Each fish has its own beat.
	for i in 6:
		var p := Vector3(-1.,WATER+.038,-8.25)
		var red := Color("c54521") if i%2 else Color("ef8629")
		k.motion(8,i*.94,.58+i*.11,i)
		k.disc(p,X*.255,Z*.083,Color("f6ddad") if i%3 else red,12)
		k.disc(p+X*.096+Y*.009,X*.091,Z*.069,red,7)
		k.disc(p-X*.108+Y*.006,X*.047,Z*.052,red,6)
		for s in [-1.,1.]:
			k.tri(p-X*.16,p-X*.36+Z*.096*s,p-X*.295,red)
			k.tri(p+X*.08,p-X*.041+Z*.126*s,p-X*.06,Color("e6ab77"))
	k.motion(0)

func _shade(a: Vector3, b: Vector3, c: Vector3, d: Vector3, low: Color, high: Color) -> void:
	k.tri_colors(a,b,c,low,low,high)
	k.tri_colors(c,d,a,high,high,low)

func _mirror(v: Vector3) -> Vector3:
	return Vector3(v.x, 2.0 * WATER - v.y, v.z)

func _shore(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color) -> void:
	k.quad(a,b,c,d,color)
	k.quad(_mirror(a),_mirror(b),_mirror(c),_mirror(d),color.lerp(LAKE,.49))

func _landscape() -> void:
	# The horizon is closed, even behind the seat. At the water level each
	# silhouette continues down into a lower contrast, blue-green reflection.
	var zenith := Color("759697")
	k.layer = 1
	var horizon := Color("ffebc8")
	var air := Color("a0bfbe")
	for i in 32:
		var a := Vector3(sin(i*TAU/32),0,-cos(i*TAU/32))*145
		var b := Vector3(sin((i+1)*TAU/32),0,-cos((i+1)*TAU/32))*145
		_shade(a,b,b+Y*90,a+Y*90,horizon,air)
		k.tri_colors(a+Y*90,b+Y*90,Y*151,air,air,zenith)
		_shade(a,b,(b-Y*85)*.4,(a-Y*85)*.4,Color("c7c9b0"),Color("486f75"))
		k.tri((a-Y*85)*.4,(b-Y*85)*.4,-Y*95,Color("486f75"))
	var sun := Vector3(12,24,-115)
	for i in 48:
		var a := X.rotated(Z,i*TAU/48.)
		var b := X.rotated(Z,(i+1)*TAU/48.)
		# A separate halo would cut a seam through the continuous cloud layer.
		k.tri(sun,sun+5.05*a,sun+5.05*b,Color("fffef0"))
	for i in 17:
		var p := Vector3(rng.randf_range(-45.,46.),rng.randf_range(20.,36.),-103.)
		if absf(p.x-10.8)<15. and p.y<27.: p.y += 7.
		var w := X*rng.randf_range(2.2,9.)
		var rise := Y*rng.randf_range(.11,.34)
		var c := Color("f7eacb").lerp(air,.08*rng.randf())
		k.tri(p-w,p+rise,p+w,c)
		k.tri(p-w,p-rise*.54,p+w,c)
	k.layer = 0
	for layer in 3:
		_mountains(layer)
	# Broken highlights. Narrow glints near the column of sunlight, broader
	# strokes in the shallows, with gaps to let the mirrored stonework read.
	for i in 570:
		var z := rng.randf_range(-28.,-7.)
		var x := rng.randf_range(z*.84,-z*.84)
		if i < 80:
			x = -.1*z + rng.randf_range(-1.,1.)
		var center := Vector3(x,WATER,z)
		var w := X*rng.randf_range(.07,.51)
		var d := Z*rng.randf_range(.033,.147)
		var color := LAKE.lerp(Color("d2d4b7"),rng.randf_range(-.73,.86))
		if absf(x+.10*z)<rng.randf_range(.16,1.04):
			color = Color("fff6ca").lerp(LAKE,rng.randf_range(.0,.36))
		k.motion(1,x,z)
		k.quad(center-w,center-d,center+w,center+d,color)
	for i in 7:
		var p := Vector3(-4.+i*.72,5.9-absf(i-2)*.30+rng.randf_range(-.13,.13),-27.)
		k.motion(2,p.x,p.y)
		for sign_v in [-1.,1.]:
			var v := X * float(sign_v)
			k.tri(p,p+v*.25+Y*.16,p+v*.14+Y*.04,Color("4b5f5d"))
	k.motion(0)

func _mountains(layer: int) -> void:
	var radius: float = [96.,54.,31.][layer]
	var tint: Color = [Color("bebfae"),Color("8fa9a1"),Color("3f716e")][layer]
	var mist := MIST.lerp(Color("f7e6bd"),.21)
	var last := Vector3.ZERO
	var foot := Vector3.ZERO
	var seam := Vector3.ZERO
	var last_color := tint
	# Extra profile samples in the central two radians; no need for the same
	# density in the folds of the landscape behind the house.
	for i in 233:
		var u := float(i-116)/116.
		var t := u*(.68+2.46159265*absf(u))
		var x := t + 1.45*layer
		var h := .082+.061*sin(5*x)+.033*sin(x*11)+.014*sin(x*33)+.007*sin(x*71)
		h += .023*pow(absf(sin(x*42.5)),.64)+rng.randf_range(-.006,.006)
		h += (.23-.055*layer)*smoothstep(.18,.96,absf(t+.10*layer))
		h *= 1.-.57*smoothstep(.0,.14,.14-absf(t-.065))
		var base := Vector3(sin(t)*radius,WATER,-cos(t)*radius)
		var top := base+Y*radius*maxf(h,.025)
		if i==0: seam = top
		if i==232:
			base = Vector3(seam.x,WATER,seam.z)
			top = seam
		var ridge := tint.lerp(mist,.08+.063*sin(t*43.+layer))
		# The solid rear bay hides the mountain profiles behind the pavilion.
		if i and absf(t) < 2.1:
			k.tri_colors(foot,base,top,mist,mist,ridge)
			k.tri_colors(foot,top,last,mist,ridge,last_color)
			_shade(_mirror(foot),_mirror(base),_mirror(top),_mirror(last),mist.lerp(LAKE,.52),ridge.lerp(LAKE,.50))
		foot = base
		last = top
		last_color = ridge

func _bridge() -> void:
	var origin := Vector3(-6.93,WATER,-18.25)
	var across := Vector3(.98,0,-.195)
	var depth := Vector3(-.33,0,-1.64)
	var limestone := Color("9ba697")
	var dark_stone := Color("586a62")
	# The sample spacing narrows at each spring of the arch.
	var cuts: Array[Vector2] = []
	for i in 8:
		cuts.append(Vector2(-6.8+.45*i,0.))
	for i in 23:
		var angle := PI*i/22.
		cuts.append(Vector2(-3.2*cos(angle),1.81*sin(angle)))
	for i in range(1,9):
		cuts.append(Vector2(3.2+.45*i,0.))
	for i in cuts.size()-1:
		var x0 := cuts[i].x
		var x1 := cuts[i+1].x
		var a := origin+across*x0+Y*cuts[i].y
		var b := origin+across*x1+Y*cuts[i+1].y
		var p := origin+across*x0+Y*(.58+1.98*cos(x0*.226))
		var q := origin+across*x1+Y*(.58+1.98*cos(x1*.226))
		var color := limestone.darkened(.08+rng.randf_range(0,.08))
		_shore(a,b,q,p,color)
		# Two masonry courses and a lighter sill. The seams terminate
		# against the voussoirs rather than extending across the opening.
		for j in 2:
			var v := a.lerp(p,.53+.22*j)+Z*.026
			var w := b.lerp(q,.53+.22*j)+Z*.026
			k.quad(v,w,w+Y*.024,v+Y*.024,color.darkened(.23))
			var t := v.lerp(w,.18+.55*(j%2))
			k.quad(t,t+X*.026,t+X*.026+(q-b)*.17,t+(q-b)*.17,color.darkened(.18))
		_shore(a+depth,b+depth,q+depth,p+depth,color.darkened(.11))
		_shore(p,q,q+depth,p+depth,limestone)
		if cuts[i].y+cuts[i+1].y>0.:
			_shore(a,b,b+depth,a+depth,dark_stone.darkened(.14))
			var v := a+Vector3(.003,0,.016)
			var w := b+Vector3(.003,0,.016)
			var va := v+(v-origin)*.102
			var wb := w+(w-origin)*.102
			_shore(v,w,wb,va,dark_stone.lightened(rng.randf_range(.00,.24)))
			_shore(va,wb,wb+Y*.042,va+Y*.042,Color("c7c6a6"))
		for edge: Vector3 in [Vector3.ZERO,depth]:
			var start := p+edge
			var end := q+edge
			_shore(start,end,end+Y*.102,start+Y*.102,Color("ddd8bd"))
			_shore(start+Y*.47,end+Y*.47,end+Y*.55,start+Y*.55,dark_stone)
			k.quad(start+Y*.55,end+Y*.55,end+Y*.55+depth*.055,start+Y*.55+depth*.055,Color("efeacb"))
			if i%2==0: _bridge_post(start)
			if i==cuts.size()-2: _bridge_post(end)
	# A wooded quay receives each end of the bridge. Both continue behind it
	# far enough that the deck still meets land when the eye is raised.
	for west in [false,true]:
		var quay := Vector3(-.08,WATER,-19.83) if not west else Vector3(-14.43,WATER,-17.2)
		_island(quay,Vector3(2.45,.67,1.84),Color("657167"))
		for j in 2:
			var foot := quay+X*(j*.95-.45)+Y*.44
			var crown := foot+Y*(1.84-j*.59)+X*.38
			_branch(foot,crown,.084,.032)
			_reflected_trunk(foot,crown,.084)
			for i in 3:
				var center := crown+Vector3((i-1)*.52,-absf(i-1)*.46,0)
				_branch(foot.lerp(crown,.56),center,.041,.013)
				_foliage(center,.61-.056*j,Color("35534d").lightened(.058*i))
				k.disc(_mirror(center),X*.51,Y*.17,Color("536f69"),10)
	_boat()

func _bridge_post(a: Vector3) -> void:
	k.box(a+Y*.315,Vector3(.105,.63,.105),Color("8d9785"))
	k.box(a+Y*.643,Vector3(.137,.079,.137),Color("ded9bb"))
	var base := _mirror(a)
	k.quad(base-X*.054,base+X*.054,base+X*.054-Y*.62,base-X*.054-Y*.62,Color("86958b"))

func _island(center: Vector3, size: Vector3, stone: Color) -> void:
	var a := center+X*size.x
	var p := center+X*size.x*.82+Y*size.y
	for i in range(1,19):
		var angle := TAU*i/18.
		var rim := Vector3(cos(angle)*size.x,0.,sin(angle)*size.z)
		var b := center+rim*(rng.randf_range(.91,1.1) if i<18 else 1.)
		var q := center+rim*.82+Y*size.y
		_shore(a,b,q,p,stone.darkened(rng.randf_range(.0,.22)))
		k.tri(center+Y*size.y,p,q,Color("697054"))
		a = b
		p = q

func _boat() -> void:
	# Black-awning boat, three-quarter view. The cane hoops and bow are
	# picked out in reflected sunlight; the dark open end faces the reader.
	var origin := Vector3(.48,WATER,-12.6)
	k.motion(3)
	var axis := X.rotated(Y,-.38)
	var side := Z.rotated(Y,-.38)
	var cane := Color("c19354")
	var lacquer := Color("2a2b2d")
	for i in 16:
		var u := i*.125-1.
		var v := u+.125
		var p := origin+axis*1.96*u
		var q := origin+axis*1.96*v
		var a := p+Y*(.223+.23*pow(u,4))
		var b := q+Y*(.223+.23*pow(v,4))
		var du := side*.447*(1.-u*u)
		var dv := side*.447*(1.-v*v)
		k.quad(a-du,a+du,b+dv,b-dv,Color("664837"))
		for s: float in [-1.,1.]:
			var r := a+du*s
			var t := b+dv*s
			var foot := p+du*s*.79-axis*.53*pow(u,3)
			var aft := q+dv*s*.79-axis*.53*pow(v,3)
			_shore(foot,aft,t,r,lacquer)
			_shore(r,t,t+Y*.047,r+Y*.047,cane)
			var a1 := foot.lerp(r,.62)+side*s*.017
			var b1 := aft.lerp(t,.62)+side*s*.017
			k.quad(a1,b1,b1+Y*.023,a1+Y*.023,Color("8e5139"))
			k.quad(r+Y*.047,t+Y*.047,t-dv*s*.13+Y*.047,r-du*s*.13+Y*.047,Color("976942"))
	var center := origin+axis*.20+Y*.246
	var dark := Color("223139")
	var bright := Color("505b5a")
	for i in 12:
		var a := i*PI/12.
		var b := (i+1)*PI/12.
		var p := center+Y*.64*sin(a)+side*.432*cos(a)
		var q := center+Y*.64*sin(b)+side*.432*cos(b)
		var shade := dark.lerp(bright,.8*sin(a)+rng.randf_range(.0,.15))
		_shore(p-axis*.72,p+axis*.72,q+axis*.72,q-axis*.72,shade)
		k.tri(p-axis*.72,q-axis*.72,center-axis*.72,INK)
		for j in 5:
			var offset := axis*(.36*j-.72)+Y*.009+side*(.013*cos(a))
			k.quad(p+offset,q+offset,q+offset+axis*.026,p+offset+axis*.026,cane)
	var lamp := center+axis*.94+side*.075
	k.beam(lamp,lamp+Y*.59,.028,.028,WOOD)
	k.beam(lamp+Y*.59,lamp+Y*.59+axis*.31,.033,.033,WOOD)
	k.beam(lamp+Y*.59+axis*.22,lamp+Y*.37+axis*.22,.012,.012,WOOD)
	k.disc(lamp+Y*.339+axis*.22,X*.085,Y*.111,Color("cc623b"),12)
	k.disc(lamp+Y*.351+axis*.22+Z*.012,X*.054,Y*.076,Color("ffc369"),10)
	var oar := origin-axis*.96+Y*.27+side*.34
	var blade := oar+Y*.27+axis*.78-side*.52
	var paddle := oar.lerp(blade,-1.)
	k.beam(paddle,blade,.043,.043,WOOD)
	k.beam(paddle,oar.lerp(blade,-.62),.072,.098,Color("845e3a"))
	for i in 16:
		var p := origin+side*rng.randf_range(.41,.81)+axis*rng.randf_range(-1.91,1.91)
		var w := axis*rng.randf_range(.04,.37)
		k.motion(4,p.x,p.z)
		k.quad(p-w,p-side*.028,p+w,p+side*.027,Color("c2d1bb"))
	k.motion(0)

func _house(pos: Vector3, span: float, height: float, plaster: Color) -> void:
	var a := pos-X*span
	var b := pos+X*span
	var rise := Y*height
	_shore(a,b,b+rise,a+rise,plaster)
	_shore(a+Z*.015,b+Z*.015,b+Y*.47+Z*.015,a+Y*.47+Z*.015,TILE)
	_shade(a+rise*.8+Z*.02,b+rise*.8+Z*.02,b+rise+Z*.02,a+rise+Z*.02,plaster,plaster.darkened(.30))
	for j in 3:
		var v := pos+X*span*(j-1)*.57+Y*height*.38+Z*.036
		var w := span*.17*X
		var h := Y*height*.36
		_shore(v-w,v+w,v+w+h,v-w+h,Color("55453b"))
		for i in 5:
			var u := v+w*(i-2)*.4+Z*.02
			k.quad(u,u+X*.045,u+h+X*.045,u+h,Color("bc915d"))
		k.box(v,Vector3(w.length()*2.3,.076,.18),TILE)
		k.box(v+h,Vector3(w.length()*2.3,.084,.16),WOOD)
	for j in 24:
		var u := j/12.-1.
		var v := u+1./12.
		var p := pos+Vector3(span*u,height+.18*pow(absf(u),7.),.48)
		var q := pos+Vector3(span*v,height+.18*pow(absf(v),7.),.48)
		var r := pos+Vector3(span*u,height+1.17+.12*pow(absf(u),4.),-1.34)
		var s := pos+Vector3(span*v,height+1.17+.12*pow(absf(v),4.),-1.34)
		var rear := -Z*3.86
		_shore(p,q,s,r,TILE.lightened(rng.randf_range(0.,.11)))
		k.quad(r,s,q+rear,p+rear,TILE)
		_shore(p,q,q-Y*.14,p-Y*.14,INK)
		k.quad(r,s,s+Y*.14,r+Y*.14,INK)
		k.quad(p+Y*.021,r+Y*.021,r+X*.055+Y*.021,p+X*.055+Y*.021,Color("65706b"))
	for sign_v: float in [-1.,1.]:
		var side := pos+X*span*sign_v
		var back := side-Z*2.75
		_shore(side,back,back+rise,side+rise,plaster.darkened(.19))
		_shore(side+X*.015*sign_v,back+X*.015*sign_v,back+X*.015*sign_v+Y*.47,side+X*.015*sign_v+Y*.47,TILE)
		# Stepped horse-head gable, lime plaster returning above the tiled roof.
		var peak := side+rise-Z*1.34+Y*1.29
		var front_lip := side+rise+Z*.48+Y*.18
		var back_lip := back+rise-Z*.63+Y*.18
		k.tri(side+rise,front_lip,side+rise+Y*.473,plaster.darkened(.19))
		k.tri(back+rise,back_lip,back+rise+Y*.523,plaster.darkened(.19))
		k.beam(front_lip,front_lip.lerp(peak,.25),.13,.15,TILE)
		k.beam(back_lip,back_lip.lerp(peak,.26),.13,.15,TILE)
		var contour: Array[Vector2] = [
			Vector2(.0,0.),Vector2(.0,.77),Vector2(-.45,.77),Vector2(-.45,1.25),
			Vector2(-1.,1.25),Vector2(-1.,1.73),Vector2(-1.75,1.73),Vector2(-1.75,1.25),
			Vector2(-2.30,1.25),Vector2(-2.30,.77),Vector2(-2.75,.77),Vector2(-2.75,0.)]
		for j in range(1,contour.size()-1,2):
			var p := side+rise+Z*contour[j].x
			var q := side+rise+Z*contour[j+1].x
			var high := Y*contour[j].y
			k.quad(p,q,q+high,p+high,plaster.darkened(.18))
			var cap := X*.14*sign_v
			k.quad(p+high,p+high-cap,q+high-cap,q+high,plaster.darkened(.33))
			var step := Y*contour[j-1].y
			k.quad(p+step,p+high,p+high-cap,p+step-cap,plaster.darkened(.27))
			var lip := cap*.13
			k.quad(p+high+lip,q+high+lip,q+high-Y*.12+lip,p+high-Y*.12+lip,Color("846b50"))
			k.beam(p+high+Z*.061,q+high-Z*.061,.17,.092,TILE)
			for n in 4:
				var start := (p+high+Z*.05).lerp(q+high-Z*.05,n*.25)
				var tile := start+Y*.047
				k.quad(tile+cap*.60,tile-cap*.60,tile-cap*.60-Z*.044,tile+cap*.60-Z*.044,Color("66675d"))
		var window := side+X*.033*sign_v-Z*1.375+Y*height*.59
		k.disc(window,Z*.52,Y*.52,Color("4c5249"),20)
		k.band(window+X*.019*sign_v,Z*.58,Y*.58,.88,TILE,20)
		for i in range(-2,3):
			var p := window+X*.047*sign_v+Z*.186*i
			var h := Y*sqrt(.261-.0346*i*i)
			k.quad(p-h,p+h,p+h+Z*.039,p-h+Z*.039,GOLD)
	# The return keeps the gable sealed when looking along the gallery.
	k.quad(a-Z*2.75,b-Z*2.75,b-Z*2.75+rise,a-Z*2.75+rise,plaster.darkened(.2))

func _village() -> void:
	_house(Vector3(6.93,WATER,-14.),2.8,2.99,Color("fff0d4"))
	_house(Vector3(12.33,WATER,-12.9),2.50,3.91,Color("e8ddc4"))
	_house(Vector3(-16.7,WATER,-12.),2.28,2.93,Color("e3e0c8"))
	# Water gallery turns into the village on the right, its other end runs
	# well behind the side screen and has an actual post and a closed gable.
	for i in 11:
		var p := Vector3(7.05,WATER,-14.+i*1.74)
		var bay := Z*1.74
		_shore(p,p+bay,p+bay+Y*.83,p+Y*.83,Color("515b50"))
		_shore(p+Y*.83,p+bay+Y*.83,p+bay+Y*.93,p+Y*.93,Color("e3d7b4"))
		k.quad(p+Y*.93,p+X*2.95+Y*.93,p+X*2.95+Y*.93+bay,p+bay+Y*.93,Color("947454"))
		k.box(p+Y*2.,Vector3(.15,2.22,.15),WOOD)
		var edge := p-X*.59+Y*3.18
		var ridge := X*2.+Y*.91
		_shore(edge,edge+bay,edge+bay+ridge,edge+ridge,TILE)
		k.quad(edge+ridge,edge+ridge+bay,edge+bay+X*4.,edge+X*4.,Color("49413a"))
		_shore(edge,edge+bay,edge+bay-Y*.13,edge-Y*.13,INK)
		k.beam(p+Y*1.53,p+Y*1.53+bay,.09,.09,WOOD)
		for j in 2:
			var post := p+bay*(.25+j*.50)
			k.beam(post+Y*.93,post+Y*1.53,.06,.06,WOOD)
		k.beam(p+Y*2.54,p+Y*3.04+Z*.44,.085,.085,WOOD)
		k.beam(p+bay+Y*2.54,p+Y*3.04+bay-Z*.44,.085,.085,WOOD)
		k.beam(p+Y*3.04,p+bay+Y*3.04,.17,.16,DARK)
		for j in 8:
			var e := edge+bay*j/8.
			k.quad(e+Y*.025,e+ridge+Y*.025,e+ridge+Y*.025+Z*.06,e+Y*.025+Z*.06,Color("586360"))
		if i==10:
			k.box(p+bay+Y*2.,Vector3(.15,2.22,.15),WOOD)
			k.tri(edge+bay,edge+bay+ridge,edge+bay+X*4.,Color("d0bc8d"))
			k.quad(p+bay,p+bay+X*3.,p+bay+X*3.+Y*3.18,p+bay+Y*3.18,Color("ccbb9b"))
	# Round garden windows along the sheltered wall.
	var wall := Vector3(10.,WATER,-14.)
	for i in 11:
		var p := wall+Z*i*1.74
		var q := p+Z*1.74
		_shade(p,q,q+Y*3.36,p+Y*3.36,Color("ecdbaf"),Color("9d926f"))
		k.beam(p+Y*3.34,q+Y*3.34,.19,.28,TILE)
		if i%2==1:
			var fan := p+Z*.87+Y*1.37-X*.029
			k.disc(fan+Y*.65,Z*.58,Y*.58,Color("416057"),18)
			k.band(fan+Y*.65-X*.02,Z*.66,Y*.66,.86,TILE,18)
			for j in range(-2,3):
				var v := fan+Y*.65-X*.063+Z*.17*j
				var rise := Y*sqrt(.33-.029*j*j)
				k.quad(v-rise,v+rise,v+rise+Z*.041,v-rise+Z*.041,Color("bd976c"))
	# Return of the west bank wraps round the house rather than stopping under its gable.
	for i in 9:
		var a := Vector3(-14.+.24*sin(i*.75),WATER,-16.+i*2.35)
		var b := Vector3(-14.+.24*sin((i+1)*.75),WATER,-16.+(i+1)*2.35)
		_shore(a,b,b+Y*.56,a+Y*.56,Color("626e61"))
		_shore(a+Y*.56,b+Y*.56,b+Y*.64,a+Y*.64,Color("b8af92"))
		k.quad(a+Y*.64,b+Y*.64,b-X*2.+Y*.64,a-X*2.+Y*.64,Color("75825c"))
		if i>2:
			var p := a-X*.61+Y*.50
			var rise := Y*rng.randf_range(1.7,3.04)
			var fork := p+rise*.62+X*.15
			_branch(p,fork,.15,.084)
			for j in 4:
				var v := p+rise+Z*(j-1.5)*.64+X*(.21+.25*sin(i+j))+Y*(.46*sin(j+i*1.50))
				_branch(fork,v,.083,.018)
				_foliage(v,.98,Color("386451"),true)
				for m in 4:
					var stem := v+Z*(m-1.5)*.185+X*.12
					k.tri(v,stem,stem+Y*.04,Color("536943"))
					var tail := stem+X*.26-Y*rng.randf_range(.47,1.26)
					k.tri_colors(stem-Z*.066,stem+Z*.066,tail,Color("44604c"),Color("608051"),Color("92a46a"))

func _reflected_trunk(a: Vector3, b: Vector3, width: float) -> void:
	var u := _mirror(a)
	var v := _mirror(b)
	k.quad(u-X*width,u+X*width,v+X*width*.48,v-X*width*.48,Color("506762"))

func _branch(base: Vector3, tip: Vector3, width: float, narrow: float) -> void:
	var along := (tip-base).normalized()
	var side := along.cross(Z if absf(along.z)<.92 else X).normalized()
	var cross_v := along.cross(side)
	var a := base+side*width
	var b := tip+side*narrow
	for i in range(1,5):
		var v := side*cos(i*PI*.5)+cross_v*sin(i*PI*.5)
		var c := base+v*width
		var d := tip+v*narrow
		k.quad(a,b,d,c,Color("382b29").lightened(.034*i))
		a = c
		b = d

func _foliage(pos: Vector3, size: float, col: Color, west := false) -> void:
	# The radial facets run all the way to the end of the twig. The smaller
	# leaves grow from points on those exact edges, never loose in space.
	var tilt := rng.randf_range(-.28,.28)
	var axis := X.rotated(Z,tilt).rotated(Y,rng.randf_range(-.45,.36))
	var vertical := Y.rotated(Z,tilt)
	var outward := Z
	if west:
		axis = axis.rotated(Y,PI*.5)
		vertical = vertical.rotated(Y,PI*.5)
		outward = X
	var middle := pos
	var last := pos+(axis-outward*.16)*size
	var shade := col.darkened(.22)
	var highlight := Color("ffba44") if col.r>col.g else Color("99ac6d")
	if col.r > col.g: k.motion(5,pos.x,pos.y,pos.z)
	for i in range(1,15):
		var angle := i*TAU/14.
		var scale_v := size*(rng.randf_range(.74,1.14) if i<14 else 1.)
		var v := pos+(axis*cos(angle)+vertical*sin(angle)*.38-outward*.16)*scale_v
		var lit := col.lerp(highlight,.27+.26*sin(angle))
		k.tri_colors(last,v,middle,col,lit,shade)
		var bud := v.lerp(last,.48)
		var edge := (bud-pos).normalized()
		var tip := bud+edge*size*rng.randf_range(.09,.29)
		k.tri_colors(last,bud,tip,col,lit,lit.lightened(.08))
		if i%2 == 0:
			k.tri_colors(bud,v,v.lerp(tip,.59)+vertical*.064*size,lit,col,col.lightened(.1))
		last = v
	k.motion(0)

func _falling_leaves() -> void:
	# Each leaf lands at its own ring centre and drifts away on the surface.
	for j in 7:
		var at := Vector3(-3.95+j*.379,WATER+.015,-7.96-.58*sin(j*2.43))
		var age := j*2.71
		k.motion(6,at.x,at.z,age)
		var w := .070 + .014*cos(j*3.1)
		var hue := Color("eb7725") if j%2 else Color("d34b24")
		for i in 5:
			var ray := X.rotated(Y,PI*(.2+.4*i))
			k.tri_colors(at,at+ray*w,at+ray.rotated(Y,.63)*w*.48,hue.darkened(.24),hue,hue.lightened(.13))
			k.tri(at,at+ray*w,at+ray.rotated(Y,-.63)*w*.48,hue)
		k.motion(7,at.x,at.z,age)
		k.band(at,X*.31,Z*.31,.919,Color("d5d6b6"),16)
		k.band(at,X*.225,Z*.225,.9,Color("64938e"),13)
	k.motion(0)

func _maple() -> void:
	var base := Vector3(-6.38,WATER,-6.7)
	var fork := Vector3(-6.,1.60,-6.9)
	var elbow := Vector3(-4.55,2.89,-7.36)
	var tip := Vector3(-2.98,3.32,-7.95)
	var end := tip+Vector3(1.53,.46,.1)
	_island(base,Vector3(1.52,.45,1.17),Color("586453"))
	_branch(base,fork,.30,.21)
	_branch(fork,elbow,.23,.122)
	_branch(elbow,tip,.13,.047)
	_branch(tip,end,.048,.015)
	for i in 15:
		var root := fork.lerp(elbow,i/7.) if i<8 else elbow.lerp(tip,(i-8)/7.)
		var bend := root+Vector3(rng.randf_range(-1.42,1.03),rng.randf_range(.26,.87),rng.randf_range(-.56,.18))
		var p := bend+Vector3(rng.randf_range(-.68,.72),rng.randf_range(.2,.92),rng.randf_range(-.2,.3))
		_branch(root,bend,.053,.032)
		_branch(bend,p,.036,.014)
		for j in 4:
			var place := p+Vector3(rng.randf_range(-.65,.69),rng.randf_range(-.31,.26),rng.randf_range(-.45,.48))
			_branch(p,place,.019,.007)
			_foliage(place,rng.randf_range(.29,.68),Color("8c2721").lerp(Color("ee6c29"),rng.randf()))
	for j in 8:
		var root := tip.lerp(end,j/7.)
		var cluster := root+Vector3(.12,.16+.078*sin(j*1.97),-.06*j)
		_branch(root,cluster,.021,.009)
		_foliage(cluster,.43-.026*j,Color("c84021").lightened(.045*(j%3)))
	for i in 22:
		var p := base+Vector3(rng.randf_range(-3.1,1.25),0.,rng.randf_range(-1.3,1.4))
		var span := X*rng.randf_range(.34,.93)
		var high := Y*rng.randf_range(.15,.8)
		_shore(p-span,p+span,p+span*.38+high,p-span*.6+high*.8,Color("384741").lightened(rng.randf_range(.0,.19)))
	for i in 17:
		var p := Vector3(rng.randf_range(-4.2,2.5),WATER+.006,rng.randf_range(-10.45,-7.))
		k.quad(p-X*.096,p-Z*.07,p+X*.096,p+Z*.07,Color("d16a2d"))
	# Crooked pines on the whitewashed quay, rooted in a common stone terrace.
	var bank := Vector3(5.74,WATER,-13.62)
	_island(bank,Vector3(2.13,.61,1.43),Color("526455"))
	for i in 5:
		var p := bank+Vector3(-1.43+i*.68,.47,rng.randf_range(.15,.62))
		var height := rng.randf_range(1.74,3.49)
		var knee := p+Vector3(rng.randf_range(-.30,.32),height*.56,0.)
		var top := p+Vector3(rng.randf_range(-.46,.26),height,.16)
		_branch(p,knee,.083,.063)
		_branch(knee,top,.069,.017)
		_reflected_trunk(p,top,.072)
		for j in 4:
			var root := knee.lerp(top,j/3.)
			var target := root+X*rng.randf_range(-.53,.59)+Y*.10
			_branch(root,target,.032,.014)
			_foliage(target,rng.randf_range(.48,.87),Color("335d52"))
			# Broad reflected silhouettes beneath the branches.
			var shadow := _mirror(target)
			k.disc(shadow,X*.59,Y*.17,Color("557972"),8)
	# Dark reed tussocks break up the lower edges of the two stone banks.
	for i in 31:
		var angle := (i%19)*PI/18.
		var origin := bank if i<19 else Vector3(-.08,WATER,-19.83)
		var radius := Vector3(2.11,0,1.46) if i<19 else Vector3(2.34,0,1.8)
		var p := origin+Vector3(cos(angle)*radius.x,0,sin(angle)*radius.z)
		var height := rng.randf_range(.14,.40)
		for j in 6:
			var blade := p+Vector3(rng.randf_range(-.22,.22),height*rng.randf_range(.7,1.38),rng.randf_range(-.11,.11))
			var foot := p+X*rng.randf_range(-.11,.11)
			var tip_color := Color("a29d50") if j%3==0 else Color("758a52")
			k.tri_colors(foot,foot+X*.067,blade,Color("394631"),Color("536342"),tip_color)
			k.tri(foot,foot+X*.067,_mirror(blade),Color("526b5a"))

func _panel(origin: Vector3, sideways: Vector3, width: float) -> void:
	var span := sideways*width
	k.quad(origin,origin+span,origin+span+Y*3.64,origin+Y*3.64,Color("ab8b68"))
	var facing := sideways.cross(Y)
	var o := origin+facing*.035
	for i in 10:
		var v := o+span*i/9.
		k.beam(v,v+Y*3.64,.047,.052,DARK)
	for y in [.08,.63,.79,2.83,3.02,3.52]:
		var p := o+Y*float(y)
		k.beam(p,p+span,.08,.07,WOOD)
	for i in 3:
		var p := o+span*(i+.5)/3.+Y*1.82+facing*.02
		var a := span/6.
		k.beam(p+a,p+Y*.76,.04,.04,WOOD)
		k.beam(p-a,p+Y*.76,.04,.04,WOOD)
		k.beam(p+a,p-Y*.76,.04,.04,WOOD)
		k.beam(p-a,p-Y*.76,.04,.04,WOOD)

func _lantern(pos: Vector3) -> void:
	k.beam(pos+Y*.44,pos+Y*1.21,.027,.027,DARK)
	for i in 8:
		var a := X.rotated(Y,i*TAU/8.)*.285
		var b := X.rotated(Y,(i+1)*TAU/8.)*.285
		var p := pos+a
		var q := pos+b
		_shade(p-Y*.35,q-Y*.35,q,p,Color("d77835"),Color("fff3b3"))
		_shade(p,q,q+Y*.35,p+Y*.35,Color("fff3b3"),Color("ecac51"))
		k.beam(p-Y*.35,p+Y*.35,.022,.022,WOOD)
		for sign_v in [-1.,1.]:
			var jump := Y*.35*float(sign_v)
			k.beam(p+jump,q+jump,.059,.05,WOOD)
			k.quad(p+jump,q+jump,pos+b*.54+jump*1.23,pos+a*.54+jump*1.23,DARK)
	k.box(pos-Y*.45,Vector3(.23,.09,.23),GOLD)
	k.beam(pos-Y*.44,pos-Y*.72,.024,.024,Color("a03923"))
	k.box(pos-Y*.79,Vector3(.057,.21,.057),Color("c24d2e"))

func _veranda() -> void:
	# Long planks take the reflected light of the lake at the open end.
	k.box(Vector3(0,-.1,-.68),Vector3(9.4,.16,8.65),DARK)
	for i in 38:
		var x := (i-19)*.245
		var near := Vector3(x,0,3.55)
		var edge := Vector3(x,0,-4.92)
		var other := X*.241
		var band := near.lerp(edge,.65)
		var light := pow(maxf(0.,1.-absf(x+.38)/3.75),2.)
		var stain := rng.randf_range(.0,.13)
		var shadow := smoothstep(2.25,3.6,absf(x))*.47
		var mid := Color("694230").lightened(stain*.75+.10*light).darkened(shadow)
		var far := Color("815135").lightened(stain).lerp(Color("ebc88c"),.38*light).darkened(shadow)
		_shade(near,near+other,band+other,band,Color("362425").lightened(stain*.66),mid)
		_shade(band,band+other,edge+other,edge,mid,far)
		for j in 3:
			var pos := band+X*rng.randf_range(.014,.21)+Z*rng.randf_range(-2.5,2.8)+Y*.003
			var length_v := Z*rng.randf_range(.34,1.62)
			k.tri(pos-length_v,pos+X*.008,pos+length_v,mid.darkened(.05))
	k.box(Vector3(0,.037,-4.78),Vector3(9.52,.11,.29),WOOD)
	k.box(Vector3(0,.086,-4.63),Vector3(9.52,.022,.03),GOLD)
	k.box(Vector3(0,4.54,-.92),Vector3(10.01,.16,9.4),Color("3d2926"))
	for j in 30:
		var p := Vector3(-4.86+j*.335,4.35,-.98)
		k.box(p,Vector3(.117,.21,9.51),WOOD)
	for j in 4:
		var z := -4.34+j*2.52
		k.box(Vector3(0,4.063,z),Vector3(10.15,.43,.38),WOOD)
		k.box(Vector3(0,3.84,z),Vector3(10.25,.046,.4),DARK)
		k.box(Vector3(0,3.894,z+.198),Vector3(10.24,.023,.02),GOLD)
	for s in [-1.,1.]:
		var sign_v := float(s)
		for z0 in [-4.34,-1.82,.70,3.22]:
			var origin := Vector3(4.45*sign_v,0.,float(z0))
			k.box(origin+Y*1.97,Vector3(.29,3.92,.29),WOOD)
			k.box(origin+Y*.19,Vector3(.44,.36,.44),Color("585456"))
			k.box(origin+Y*.41,Vector3(.39,.09,.39),GOLD)
			k.box(origin+Y*3.59,Vector3(.67,.18,.39),WOOD)
			k.box(origin+Y*3.76,Vector3(1.04,.17,.44),DARK)
			k.beam(origin+Y*3.12,origin+Y*3.84-X*sign_v*1.04,.12,.16,WOOD)
		var p := Vector3(3.24*sign_v,0.,-4.34)
		k.box(p+Y*1.94,Vector3(.235,3.88,.235),Color("523126"))
		k.box(p+Y*.17,Vector3(.34,.34,.34),Color("505051"))
		k.box(p+Y*.38,Vector3(.305,.08,.305),GOLD)
		for i in 3:
			k.box(p+Y*(3.53+.119*i),Vector3(.37+i*.23,.12,.29),WOOD)
		k.beam(p+Y*3.13,p+Y*3.80-X*sign_v*.88,.10,.14,WOOD)
		var start := Vector3(sign_v*4.46,0.,-4.32)
		for h in [.18,.64,.76]:
			var a := start+Y*float(h)
			k.beam(a,a+Z*5.,.09,.10,WOOD)
		for j in 20:
			var a := start+Z*j*.25
			k.beam(a+Y*.2,a+Y*.65,.042,.052,DARK)
		var side := Vector3(4.45*sign_v,0.,1.96)
		k.box(Vector3(4.45*sign_v,3.96,-.56),Vector3(.27,.69,7.75),DARK)
		_panel(side-Z*1.26*sign_v,Z*sign_v,2.52)
		_panel(Vector3(3.24*sign_v,0.,-4.34) if sign_v>0 else Vector3(-4.45,0.,-4.34),X,1.21)
	for i in 5:
		_panel(Vector3(4.45-i*1.78,0.,3.22),-X,1.78)
	k.box(Vector3(0,3.8,3.22),Vector3(9.2,.38,.33),WOOD)
	_lantern(Vector3(3.42,2.77,-3.20))
	_lantern(Vector3(-3.94,2.82,-1.76))
	# Partly rolled bamboo blind, cinched with two cords.
	for j in 13:
		var p := Vector3(-1.68,3.81-j*.046,-4.14)
		k.box(p,Vector3(2.72,.037,.032),Color("ac763a").darkened(.025*(j%3)))
	for x in [-2.72,-.68]:
		k.beam(Vector3(x,3.88,-4.10),Vector3(x,3.05,-4.10),.029,.03,DARK)
	k.box(Vector3(-1.68,3.22,-4.14),Vector3(2.79,.064,.074),DARK)
	# The viewer's daybed.
	k.box(Vector3(0,.20,2.14),Vector3(2.65,.36,1.02),DARK)
	k.box(Vector3(0,.41,2.11),Vector3(2.56,.11,.95),Color("927651"))
	k.box(Vector3(0,.68,2.61),Vector3(2.64,.48,.1),WOOD)
	for s in [-1.,1.]:
		k.box(Vector3(float(s)*1.26,.59,2.12),Vector3(.1,.36,1.03),WOOD)

func _table(top: Vector3, width: float, length_v: float) -> void:
	k.box(top-Y*.039,Vector3(width,.078,length_v),WOOD)
	k.box(top-Y*.099,Vector3(width-.05,.045,length_v-.06),DARK)
	k.box(top-Y*.156,Vector3(width-.095,.08,length_v-.11),WOOD)
	for s in [-1.,1.]:
		var x := X*float(s)*(width*.5-.083)
		var reach := Z*(length_v*.5-.10)
		for t in [-1.,1.]:
			var p := top+x+reach*float(t)
			var foot := p-Y*(top.y-.006)
			k.disc(foot,X*.152,Z*.084,Color("372325"),10)
			k.beam(p-Y*.13,p-Y*top.y,.086,.086,DARK)
			k.box(p-Y*(top.y-.054),Vector3(.1,.09,.1),WOOD)
			k.box(p-Y*.226,Vector3(.096,.063,.094),GOLD)
			k.beam(p-Y*.39,p-Y*.17-Z*float(t)*.18,.034,.037,WOOD)
		k.beam(top+x-reach-Y*.30,top+x+reach-Y*.30,.035,.04,WOOD)

func _pot(p: Vector3, profile: Array, color: Color, sides: int) -> void:
	for j in range(1,profile.size()):
		var a: Vector2 = profile[j-1]
		var b: Vector2 = profile[j]
		for i in sides:
			var u := X.rotated(Y,TAU*i/sides)
			var v := X.rotated(Y,TAU*(i+1)/sides)
			var shade := color.darkened(.19+.16*sin(i*TAU/sides+.72))
			k.quad(p+u*a.x+Y*a.y,p+v*a.x+Y*a.y,p+v*b.x+Y*b.y,p+u*b.x+Y*b.y,shade)

func _desk() -> void:
	# An unfinished album of landscapes, ink stone, stacked books and brush pot.
	var top := Vector3(-3.49,.86,-1.28)
	_table(top,1.04,3.14)
	var sheet := top+Y*.006+X*.05
	k.box(sheet,Vector3(.74,.01,1.34),Color("ddc591"))
	k.box(sheet+Y*.009,Vector3(.68,.01,1.12),PAPER)
	for s in [-1.,1.]:
		var p := sheet+Z*float(s)*.68
		k.beam(p-X*.47,p+X*.47,.054,.058,DARK)
		k.beam(p-X*.39,p+X*.39,.080,.08,Color("c09a62"))
	var stack := top+Z*.94
	for j in 3:
		var p := stack+Y*(.031+j*.059)-X*.09
		k.box(p,Vector3(.44,.048,.31),Color("cba773"))
		k.box(p+Y*.026,Vector3(.45,.009,.32),Color("364550"))
		k.box(p+Y*.034-X*.15,Vector3(.042,.006,.16),PAPER)
	var rest := top-Z*.99-X*.13
	_pot(rest,[Vector2(.097,0.),Vector2(.11,.245)],Color("96552e"),12)
	k.disc(rest+Y*.244,X*.11,Z*.11,DARK,12)
	for i in 7:
		var tip := rest+Y*rng.randf_range(.43,.62)+Vector3(rng.randf_range(-.13,.14),0.,rng.randf_range(-.15,.15))
		k.beam(rest+Y*.148,tip,.018,.018,GOLD)
		k.beam(tip-Y*.051,tip,.022,.022,DARK)
	var ink := top+X*.237-Z*.935
	k.box(ink+Y*.04,Vector3(.17,.08,.25),INK)
	k.disc(ink+Y*.081,X*.061,Z*.083,Color("151b1e"),14)
	for i in 21:
		var v := sheet+Vector3(.018*sin(i*.9),.018,(i-10)*.047)
		k.tri(v+X*.23,v-X*(.09+.13*sin(i*.42)),v+X*.22+Z*.046,Color("71857c"))
	k.box(sheet+Y*.021+X*.23+Z*.46,Vector3(.04,.004,.04),Color("b33826"))

func _planter() -> void:
	# Existing watering positions in the player, with the bench open to the view behind it.
	_table(Vector3(4.00,1.13,-3.36),.78,1.73)
	var pot := Vector3(4.05,1.13,-3.64)
	_pot(pot,[Vector2(.14,0.),Vector2(.165,.04),Vector2(.22,.25),Vector2(.24,.26),Vector2(.24,.31)], Color("82aa91"),18)
	k.disc(pot+Y*.307,X*.233,Z*.233,DARK,18)
	k.band(pot+Y*.312,X*.24,Z*.24,.93,Color("ced4af"),18)
	for j in 19:
		var p := pot+Y*.30
		var d := X.rotated(Y,j*2.41)
		var w := d.cross(Y)*.052
		var mid := p+d*.137+Y*rng.randf_range(.23,.39)
		var tip := p+d*rng.randf_range(.28,.45)+Y*rng.randf_range(.14,.55)
		k.quad(p,mid-w,tip,mid+w,Color("395e43").lerp(Color("adbd62"),rng.randf()))
	var jug := Vector3(4.00,1.13,-3.07)
	_pot(jug,[Vector2(.082,0.),Vector2(.148,.156),Vector2(.124,.219),Vector2(.065,.268),Vector2(.076,.313)],Color("a65d32"),16)
	k.band(jug+Y*.19+Z*.137,Z*.088,Y*.122,.80,WOOD,16)
	k.beam(jug+Y*.124,jug-Z*.248+Y*.239,.075,.075,Color("a76436"))
