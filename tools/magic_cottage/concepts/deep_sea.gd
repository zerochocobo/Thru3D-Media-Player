extends RefCounted
## The expedition saloon hangs over a drowned timber hull. A shelf of coral
## on the east wall catches the last light of the surface.
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
var rng := RandomNumberGenerator.new()
var root_height := 0.
var k

func build(kit) -> void:
	build_landscape(kit)

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 5293
	k.layer = 1
	_water()
	k.layer = 0
	_shelf()
	_wreck()
	_whale()
	_shoals()
	_reef()

func _water() -> void:
	# A closed water column. Slanted shafts are interpolated as part of its colour.
	var levels := [-51., -5., 5., 21., 50.]
	var water := [Color("020f1b"),Color("063a49"),Color("066071"),Color("26a8ac"),Color("87dac5")]
	for i in 184:
		var a := float(i)*TAU/184.
		var b := float(i+1)*TAU/184.
		var prev := Vector3.ZERO
		var other := Vector3.ZERO
		var c0 := Color.BLACK
		var c1 := Color.BLACK
		for j in levels.size():
			var h: float = levels[j]
			var p := Vector3(sin(a)*54.+h*.29,h,-cos(a)*54.)
			var q := Vector3(sin(b)*54.+h*.29,h,-cos(b)*54.)
			var shade: Color = water[j]
			var glow := Color("c4ffee")
			var c := shade.lerp(glow,_shaft(a)*smoothstep(-15.,46.,h))
			var d := shade.lerp(glow,_shaft(b)*smoothstep(-15.,46.,h))
			if j:
				k.tri_colors(prev,other,q,c0,c1,d)
				k.tri_colors(prev,q,p,c0,d,c)
			else:
				k.tri(p,q,-Y*61,water[0])
			prev = p
			other = q
			c0 = c
			c1 = d
		k.tri_colors(prev,other,Vector3(14,65,-11),c0,c1,Color("d7ffe9"))

func _shaft(angle: float) -> float:
	var light := .49+.13*cos(14.*angle)+.19*sin(58.*angle)+.18*cos(22.*angle)
	return light*light*pow(maxf(0.,cos(angle-.13)),5.)*.86

func _shelf() -> void:
	for layer in 3:
		var last := Vector3.ZERO
		for i in 125:
			var a := i*TAU/124.
			var r := 34.-layer*8.+rng.randf_range(-1.,1.)
			var height := -1.1-layer*1.36+sin(a*6.+layer*1.3)*1.6+sin(a*13.)*.91
			height += smoothstep(.3,1.,absf(sin(a)))*3.66 + rng.randf_range(-.53,.52)
			var v := Vector3(sin(a)*r,height,-cos(a)*r)
			if i:
				var tint: Color = [Color("084752"),Color("063547"),Color("082334")][layer]
				var base := last-Y*12-X*1.4
				var end := v-Y*12-X*1.4
				k.tri_colors(last,v,end,tint,tint.lightened(.023),Color("051722"))
				k.tri_colors(last,base,end,tint,Color("051622"),Color("051722"))
			last = v
	# Silt settles on the near walls of a dark fissure.
	for s: float in [-1.,1.]:
		var shelf := Vector3(9.4*s,.34,-9.9)
		for j in 32:
			var p := shelf+Vector3(s*rng.randf_range(-1.,3.),rng.randf_range(-1.56,.67),rng.randf_range(-6.,11.))
			var radius := rng.randf_range(.75,2.07)
			_rock(p,radius)
			if j%2==0:
				_fan(p+Y*.24,rng.randf_range(.94,2.08),.25*s)
			else:
				for i in 5:
					var foot := p + X*rng.randf_range(-.46,.46)
					var h := rng.randf_range(.62,1.69)
					var tip := foot+Y*h+X*.26
					var mid := foot+Y*h*.58-X*.14
					k.tri_colors(foot,mid-X*.13,tip,Color("032433"),Color("14645a"),Color("5c9964"))
					k.tri_colors(foot,mid+X*.08,tip,Color("032433"),Color("125149"),Color("50794d"))

func _rock(p: Vector3, r: float) -> void:
	# A crumbling rim over a darker, undercut column. Use the same two
	# draws per sector as before so the fish, wreck and bubble seeds stay put.
	var rim: Array[Vector3] = []
	var light: Array[Color] = []
	var foot: Array[Vector3] = []
	k.layer = 7
	for i in 9:
		var a := TAU*i/9.
		var rough := rng.randf()
		var split := rng.randf()
		var v := Vector3(cos(a),0,sin(a))*r
		rim.append(p+v*(.73+.41*rough)+Y*(split*.67-.35))
		foot.append(p+v*(.51+.41*split)-Y*(.45+.28*rough))
		light.append(Color("16545b").lerp(Color("4f9984"),split*.63+rough*.36))
	for i in 9:
		var j := (i+1)%9
		var peak := p+Y*.36
		var middle := peak.lerp(rim[i],.70)+Y*(.16*sin(i*3.21+p.x))
		var end := peak.lerp(rim[j],.70)+Y*(.16*sin(j*3.21+p.x))
		var shade := Color("0b2e3f")
		k.tri_colors(peak,middle,end,Color("27675f"),light[i],light[j])
		k.tri_colors(middle,rim[i],rim[j],light[i],light[i].darkened(.48),light[j].darkened(.32))
		k.tri_colors(middle,rim[j],end,light[i],light[j].darkened(.32),light[j])
		k.tri_colors(rim[i],foot[i],rim[j],light[i].darkened(.49),shade,light[j].darkened(.64))
		k.tri_colors(rim[j],foot[i],foot[j],light[j].darkened(.65),shade,shade)
		k.tri_colors(foot[i],foot[j],p-Y*8.,shade,shade,Color("041523"))
	k.layer = 0

func _fan(p: Vector3, h: float, tilt: float) -> void:
	var right := Vector3(1.82-p.z,0.,p.x).normalized().rotated(Y,.53*tilt)
	var red := Color("b33739").lerp(Color("d77836"),rng.randf())
	var dense := p.length()<13.7 and p.z<1.6 and h>1.18
	root_height = p.y
	for i in 7:
		var length := h*rng.randf_range(.64,.86)
		var a := (i-3)*.42+.068*sin(i*8.2+p.z)
		var q := p + Y*.21*h + right*.07*h*sin(a)
		_twig(p,q,right,.041*h,.018*h,Color("533341"),red)
		_branch(q,right,red,length,a,.018*h,3 if dense else 1,i*7.31+p.x)

func _twig(a: Vector3, b: Vector3, right: Vector3, low: float, high: float, dark: Color, light: Color) -> void:
	# Alpha 32..224 carries height above the root for the current. Neighbouring
	# fork ends have the same weight, and the foot stays in the rock.
	dark.a = (32.+clampf((a.y-root_height)*68.,0.,192.))/255.
	light.a = (32.+clampf((b.y-root_height)*68.,0.,192.))/255.
	var d := (b-a).normalized()
	var w := (right*d.y-Y*d.dot(right)).normalized()
	k.tri_colors(a-w*low,a+w*low,b+w*high,dark,dark,light)
	k.tri_colors(b+w*high,b-w*high,a-w*low,light,light,dark)

func _branch(p: Vector3, right: Vector3, red: Color, length: float, angle: float, radius: float, depth: int, seed_value: float) -> void:
	# Sweep the forks back toward the light. A slight twist separates the
	# silhouettes under translation without facing the mesh toward the camera.
	var a := angle+.16*cos(seed_value)
	var direction := Y*cos(a)+right*sin(a)+right.cross(Y)*.23*sin(seed_value)
	var q := p+direction*length*.36
	var color := red.lerp(Color("ff9c46"),.23)
	_twig(p,q,right,radius,radius*.72,red,color)
	if depth==0:
		var v := direction*length*.29
		var curl := right*length*.12*cos(seed_value)
		_twig(q,q+v+curl,right,radius*.76,radius*.49,color,Color("ffcf90"))
		if p.length()<11.8:
			_twig(q,q+Y*.21*length-curl,right,radius*.67,radius*.46,color,Color("ffb477"))
		return
	for s: float in [-1.,1.]:
		var bend := .31+.19*sin(seed_value*4.15+s*2.32)
		_branch(q,right,color,length*(.66+.085*s*cos(seed_value)),a*.74+s*bend,radius*.73,depth-1,seed_value*1.39+4.74*s)

func _plates(p: Vector3, s: float, scale: float, warm: bool) -> void:
	var top := Color("df7041") if warm else Color("83b761")
	var lip := Color("ffd78b") if warm else Color("d6df91")
	var toward := Vector3(-s,0.,.19).normalized()
	k.layer = 16
	for j in 4:
		var base := p+Y*j*.264*scale+toward*(1.25+.16*cos(4.8*j)-.166*j)
		var hub := base+Vector3(0,0,.41*sin(p.z+j*4.))*scale
		var radius := (.87+.14*sin(j*5.+p.z)-.056*j)*scale
		var last := Vector3.ZERO
		var prev := Vector3.ZERO
		for i in 19:
			var a := TAU*i/18.
			var r := radius*(1.+.11*cos(5.*a+j)+.06*sin(7.*a))
			var delta := Vector3(cos(a),.088+.064*sin(a*3.+j)+.12*s*cos(a),sin(a))*r
			var edge := hub+delta
			var inner := hub+delta*.91-Y*.037
			if i:
				k.tri_colors(hub,prev,inner,top.darkened(.61),top,top)
				k.tri_colors(prev,last,edge,top,lip,lip)
				k.tri_colors(prev,edge,inner,top,lip,top)
				k.tri_colors(last,hub-Y*.31*scale,edge,top.darkened(.26),Color("192d3a"),top.darkened(.28))
			last = edge
			prev = inner
	k.layer = 0

func _wreck() -> void:
	var base := Vector3(-10.02,-.14,-16.07)
	var along := Vector3(.88,-.11,-.48).normalized()
	var side := Vector3(.48,0,.88)
	var rust := Color("593e33")
	var shadow := Color("1a2929")
	var nose := base+along*5.30
	k.beam(base-along*4.8,nose,.36,.31,shadow)
	for i in 13:
		var u := (i-6)/6.
		var p := base+along*4.98*u
		var radius := (1.-u*u*.74)*1.47
		for s: float in [-1.,1.]:
			var a := p+side*s*radius+Y*.77
			var b := a+side*s*.30+Y*(1.9+.47*sin(i*1.24))
			var c := b-side*s*.29+Y*rng.randf_range(.32,1.3)
			k.beam(p,a,.19,.22,shadow)
			k.beam(a,b,.19,.18,rust)
			k.beam(b,c,.17,.16,shadow)
			k.beam(b+side*s*.09,c+side*s*.09,.026,.122,Color("476755"))
			if i%3==0:
				k.beam(b,p+Y*1.87,.14,.11,shadow)
	k.beam(nose,nose+Y*3.85+along*.9,.28,.22,rust)
	k.beam(nose+Y*3.35,nose+Y*4.22+along*2.1,.13,.11,shadow)
	var mast := base-along*.54
	var head := mast+Y*8.96+X*1.28
	k.beam(mast,head,.213,.21,shadow)
	var yard := Vector3(.957,-.107,.283).normalized()
	var spar := mast.lerp(head,.81)
	var spar_low := mast.lerp(head,.56)
	k.beam(spar_low-yard*3.94,spar_low+yard*3.94,.17,.154,rust)
	k.beam(spar_low+yard*3.94,spar+yard*2.96,.038,.038,shadow)
	k.beam(spar_low-yard*3.94,spar-yard*2.96,.038,.038,shadow)
	for i in 12:
		var u := (i-6)/6.
		var v := (i-5)/6.
		var a := base+along*4.98*u
		var b := base+along*4.98*v
		for s: float in [-1.,1.]:
			var p := a + side*s*(1.-u*u*.74)*1.47 + Y*.77
			var q := b + side*s*(1.-v*v*.74)*1.47 + Y*.77
			k.quad(a,p,q,b,shadow)
			for j in 6:
				var up := (.3*Y + side*s*.046)
				var f := p + up*j
				var g := q + up*j
				if i in [2,3,6,7] and j>3:
					continue
				k.quad(f,g,g+up*.96,f+up*.96,rust.darkened(.12+sin(i+j)*.096))
				if j == 3:
					k.beam(f + side*s*.032,g + side*s*.032,.082,.069,shadow)
			if i%3 != 0:
				k.beam(p+Y*.28+side*s*.05, p+Y*1.97+side*s*.38,.126,.138,shadow)
				var hole := p.lerp(q,.5)+Y*.61+side*s*.14
				var along_face := (q-p).normalized()
				k.disc(hole,along_face*.174,Y*.167,Color("132b31"),11)
				k.band(hole+side*s*.017,along_face*.193,Y*.192,.82,Color("746348"),11)
			k.beam(p+Y*1.75+side*s*.28,q+Y*1.75+side*s*.28,.122,.128,Color("694c38"))
	for i in 18:
		var u := (i-9)/9.
		var a := spar+yard*u*2.95
		var b := spar+yard*(u+.093)*2.95
		var sag := -Y*rng.randf_range(.39,1.71) + Z*.55 - X*.43
		var tone := Color("466963")
		k.tri_colors(a,b,a+sag,tone,Color("729082"),tone)
		if i%3:
			k.tri_colors(b,b+sag*.91,a+sag,Color("729082"),Color("527067"),tone)
	k.beam(spar-yard*3.,spar+yard*3.,.12,.14,Color("3e4741"))
	for s: float in [-1.,1.]:
		k.beam(head,spar+yard*2.91*s,.026,.023,shadow)
		k.beam(spar+yard*2.91*s,mast+side*1.52*s+Y*2.05,.023,.023,shadow)
	for i in 12:
		var p := base+along*rng.randf_range(-4.6,5.)+side*rng.randf_range(-1.,1.)
		_rock(p,rng.randf_range(1.49,2.43))

func _whale() -> void:
	k.motion(1)
	var p := Vector3(-1.29,7.92,-21.95)
	var along := Vector3(.98,.093,-.162).normalized()
	var side := Y.cross(along).normalized()
	var up := along.cross(side)
	var profile := [Vector3(-5.3,.11,.17),Vector3(-4.17,.32,.32),Vector3(-2.93,.61,.51),
		Vector3(-1.96,.88,.66),Vector3(-.69,1.04,.88),Vector3(.81,1.07,.97),
		Vector3(2.06,1.05,.98),Vector3(3.31,.92,.93),Vector3(4.24,.73,.67),Vector3(4.67,.42,.41),Vector3(4.94,.19,.21),Vector3(5.01,.01,.01)]
	var skin := Color("093747")
	var belly := Color("80a4ab")
	for i in profile.size()-1:
		var a: Vector3 = profile[i]
		var b: Vector3 = profile[i+1]
		for j in 20:
			var v := Vector2.from_angle(j*TAU/20.)
			var w := Vector2.from_angle((j+1)*TAU/20.)
			var color := skin.lerp(belly,clampf(-v.y*1.54-.38,0.,1.)*.78)
			color = color.lerp(Color("208a97"),pow(maxf(.0,v.y),6.)*.68)
			var p1 := p+along*a.x+up*a.y*v.y+side*a.z*v.x
			var p2 := p+along*b.x+up*b.y*v.y+side*b.z*v.x
			var p3 := p+along*b.x+up*b.y*w.y+side*b.z*w.x
			var p4 := p+along*a.x+up*a.y*w.y+side*a.z*w.x
			k.quad(p1,p2,p3,p4,color)
	var tail := p-along*5.1
	for s: float in [-1.,1.]:
		var spread := (side*.81 + up*.63) * s
		var edge := tail + spread*2.37 - along*1.14
		var root := tail + spread*.93 - along*.16
		var notch := tail - along*.72
		var point := tail + spread*.88 - along*1.02
		k.quad(tail+along*.23,root,point,notch,skin)
		k.tri_colors(point, root, edge, skin, skin, Color("256578"))
		var shoulder := p+along*1.18+side*s*.68
		var tip := shoulder-along*2.63+side*s*1.72-up*1.79
		k.quad(shoulder+along*.38,shoulder-along*.59,tip,tip+along*.24+up*.05,Color("0b4d5b"))
		k.tri(shoulder-along*.51,tip,shoulder-along*1.46-up*.87+side*s*1.17,skin)
	k.tri(p-along*3.12+up*.42,p-along*2.68+up*.99,p-along*1.7+up*.74,skin)
	var far_eye := p+along*2.48+side*.983-up*.124
	k.disc(far_eye,X*.113,Y*.088,Color("45757d"),12)
	k.disc(far_eye+side*.021,X*.072,Y*.065,Color("011927"),12)
	var eye := p+along*2.48-side*.983-up*.124
	k.disc(eye,X*.113,Y*.088,Color("45757d"),12)
	k.disc(eye-side*.021,X*.072,Y*.065,Color("011927"),12)
	k.disc(eye-side*.038+Y*.018+X*.017,X*.02,Y*.016,Color("8ddadd"),8)
	for i in range(6,profile.size()-1):
		var a: Vector3 = profile[i]
		var b: Vector3 = profile[i+1]
		for j in 6:
			var t := .16 + j*.142
			var u := p + along*a.x - up*a.y*sin(t) - side*(a.z*cos(t)+.031)
			var v := p + along*b.x - up*b.y*sin(t) - side*(b.z*cos(t)+.031)
			k.quad(u,v,v-up*.029,u-up*.029,Color("06313e") if j==0 else Color("447381"))
			var u2 := u+side*2.*(a.z*cos(t)+.031)
			var v2 := v+side*2.*(b.z*cos(t)+.031)
			k.quad(u2,v2,v2-up*.029,u2-up*.029,Color("06313e") if j==0 else Color("447381"))
	k.motion(0)

func _shoals() -> void:
	for i in 219:
		var angle := rng.randf_range(.17,1.88)
		var r := rng.randf_range(11.,16.8)
		var v := Vector3(sin(angle),0,-cos(angle))
		var side := v.cross(Y)
		var p := v*r+Y*(1.19+r*(.31+.13*sin(angle*4.12)+rng.randfn(0.,.063)))
		var length_v := rng.randf_range(.092,.373)
		var along := (side+Y*(rng.randf_range(-.14,.19)+.29*cos(angle*4.12)))*length_v
		var high := Y*length_v*.40
		var tint := Color("094357").lerp(Color("cbcc7d"),rng.randf()*.57)
		# Keep each shoal's mean bearing while its members swim an ellipse.
		k.motion(2,angle,r,p.y)
		k.tri_colors(p-along,p+high,p+along,Color("06444e"),tint,Color("247780"))
		k.tri(p-along,p-high*.61,p+along,Color("043140"))
		k.tri(p-along*.12,p+high*.56,p+along*.64+high*.23,Color("649490"))
		k.tri(p+along*.7,p+along*1.43+high,p+along*1.43-high,Color("093f49"))
	k.motion(0)
	for i in 630:
		var a := rng.randf_range(-1.78,1.78)
		var p := Vector3(sin(a),0,-cos(a))*rng.randf_range(8.4,21.)+Y*rng.randf_range(-2.,10.)
		var size := rng.randf_range(.005,.019)
		k.tri(p-X*size,p+X*size,p+Y*size,Color("58b1ac").lerp(Color("eefde1"),rng.randf()))

func _reef() -> void:
	# Recent lava columns form the foot of the cliff. A gap between the
	# columns opens onto a second, blue ridge beyond the warmer anemones.
	for s: float in [-1.,1.]:
		for i in 17:
			var p := Vector3(s*rng.randf_range(10.6,13.8), rng.randf_range(-.5,2.1), 3.4-i*.96)
			p.y += .98*cos(i*.52)
			var r := rng.randf_range(.85,1.84)
			_rock(p,r)
			if i%3==0:
				_fan(p+Y*.28,rng.randf_range(.81,1.81),s*.63+.31)
			for j in 6:
				var u := Vector3(rng.randf_range(-.5,.52),0,rng.randf_range(-.54,.55))
				var b := p+u
				var h := rng.randf_range(.43,.9)
				var tip := b+Y*h + u*.35
				var width := rng.randf_range(.069,.14)
				for n in 6:
					var a := n*TAU/6.
					var v := (X*cos(a) + Z*sin(a))*width
					var w := (X*cos(a+PI/3.) + Z*sin(a+PI/3.))*width
					var red := Color("d57f55").lerp(Color("f2af59"),.5+.5*cos(a))
					k.tri_colors(b+v*.75,b+w*.75,tip+w,Color("29404a"),Color("464045"),red)
					k.tri_colors(b+v*.75,tip+w,tip+v,Color("29404a"),red,red)
					k.tri_colors(tip+v,tip+w,tip-Y*.118,Color("ffca67"),Color("ffcc82"),Color("70252c"))
	# Foreground colonies sit on separate outcrops. Preserve the blue channel
	# between them, the distant wreck and the trajectories of the moving shoals.
	var animals := rng.state
	for s: float in [-1.,1.]:
		for j in 3:
			var p := Vector3(9.28*s,1.46+.68*sin(j*4.14+s),-1.86-3.4*j+.22*s)
			_rock(p,1.49)
			_plates(p-Y*.48,s,.97+.09*j,j!=1)
			_fan(p+Y*.26,1.68+.52*sin(j*1.97+s),s*.43)
	rng.state = animals
	# The warm water over the fracture feeds chains of escaping bubbles.
	for j in 14:
		var s := -1. if j%2 else 1.
		var p := Vector3(s*rng.randf_range(7.,15.),.45,rng.randf_range(-18.,-7.))
		for i in 13:
			var q := p + Y*i*.40 + X*(sin(i*.61)*.21 + i*.053) + Z*rng.randf_range(-.26,.21)
			var r := rng.randf_range(.016,.064)
			var right := Vector3(1.,0.,.51*s).normalized()
			k.motion(3,q.x,q.y,q.z)
			k.band(q,right*r,Y*r,.81,Color("3d98a1"),5,-1.3,2.96)
			k.tri(q+Y*r*.69,q+Y*r*.78-right*r*.55,q+Y*r,Color("b5ebd9"))
	k.motion(0)
