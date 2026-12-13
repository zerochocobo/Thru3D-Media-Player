extends RefCounted
## The moon rises above a caravan. Strips of dunes are folded along the crest,
## with the cool slip face and warm reflected light painted separately.
var k
var rng := RandomNumberGenerator.new()
const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 271828
	k.layer = 1
	sky()
	k.layer = 0
	k.disc(-Y*.043, X*78., Z*78., Color("644456"),64)
	for i in range(4):
		var radius: float = [12.,19.,32.,49.][i]
		var c := Color(["66405b","533765","514778","856288"][i])
		for j in 128:
			var a := crest(i,j*TAU/128.,radius)
			var b := crest(i,(j+1)*TAU/128.,radius)
			var l := a*Vector3(.6,0,.6)-Y*.04
			var r := b*Vector3(.6,0,.6)-Y*.04
			var prev := crest(i,(j-1)*TAU/128.,radius)
			var next := crest(i,(j+2)*TAU/128.,radius)
			var left := c.lerp(Color("da8e71"),clampf(.18+.33*(b.y-prev.y),0.,.49))
			var right := c.lerp(Color("da8e71"),clampf(.18+.33*(next.y-a.y),0.,.49))
			k.tri_colors(l,r,a,c.darkened(.38),c.darkened(.38),left)
			k.tri_colors(r,b,a,c.darkened(.38),right,left)
			k.quad(a,b,b*Vector3(1.14,0,1.14),a*Vector3(1.14,0,1.14),c.darkened(.46))
			k.quad(a,b,b+Y*.023,a+Y*.023,left.lightened(.20))
	# The moving silhouettes follow a single ridge, with real depth between them.
	for i in 5:
		var bearing := -.26-i*.15
		var p := crest(1,bearing,19.)
		camel(p-Y*.045, .95+rng.randf()*.25, i in [1,4], bearing)
	for t in [Vector3(-5.,.96,-8.5),Vector3(-8.,1.44,-7.),Vector3(-10.3,1.18,-4.6),Vector3(9.5,.85,-3.5)]:
		tent(Vector3(t.x,-.025,t.z),t.y)
	for j in 12:
		var center := rng.randf_range(-.96,1.27)
		for t in 7:
			var p := crest(2,rng.randfn(center,.022),32.)
			k.disc(p+Y*.1, X*.045, Y*rng.randf_range(.04,.15),Color("ffbd62"),5)
	for pos in [Vector3(-4.35,0,-6.55),Vector3(8.2,0,-2.7)]:
		fire(pos)
	for i in 138:
		var p := Vector3(rng.randf_range(-9.,9.),-.04,rng.randf_range(-10.,-4.8))
		var s := rng.randf_range(.035,.17)
		k.tri(p-X*s,p+X*s,p+Y*s*.55,Color("43283d"))
		k.tri(p-X*s,p+Y*s*.55,p-Z*s,Color("99605a"))

func crest(layer: int, a: float, r: float) -> Vector3:
	var t := a+1.7*layer
	var h := .048 + .047*layer + .037*sin(5.*t)+.024*cos(9.*t+.7)+.013*sin(14.*t)
	return -Z.rotated(Y,a)*r*(1.+.065*sin(4.*t))+Y*r*maxf(.004,h)

func sky_tint(a: float, h: float) -> Color:
	var c := Color("132049").lerp(Color("814b78"), exp(-h*.094))
	var moon := exp(-9.*(1.-cos(a-.15))-pow((h-18.)/11.,2))
	return c.lerp(Color("6995b8"),moon*.59).lerp(Color("ffab70"),exp(-h*.24))

func sky() -> void:
	for i in 48:
		var a := i*TAU/48.
		var b := (i+1)*TAU/48.
		var l := -Z.rotated(Y,a)*75.
		var r := -Z.rotated(Y,b)*75.
		var y := -.6
		for h: float in [3.,6.,11.,16.,21.,29.,43.,75.]:
			k.tri_colors(l+Y*y,r+Y*y,r+Y*h,sky_tint(a,y),sky_tint(b,y),sky_tint(b,h))
			k.tri_colors(l+Y*y,l+Y*h,r+Y*h,sky_tint(a,y),sky_tint(a,h),sky_tint(b,h))
			y = h
		k.tri(l+Y*y,r+Y*y,Y*91.,Color("132049"))
	for i in 1620:
		var a := rng.randf_range(-2.4,2.4)
		var alt := rng.randfn(.46+a*.32,.075) if i<820 else rng.randf_range(.12,1.29)
		var p := Vector3(0,sin(alt),-cos(alt)).rotated(Y,a)*63.
		if p.y<6. or p.distance_to(Vector3(-9.,16.,-60.))<4.: continue
		var w := .037+.074*pow(rng.randf(),3)
		var t := X.rotated(Y,a)*w
		var white := Color("7389c0").lerp(Color("fff1cf"),rng.randf())
		if i%7 == 0: k.motion(1, a*51., w*15.)
		k.tri(p-t,p+t,p+Y*w*1.45,white)
		if i%41==0:
			k.tri(p-t*.42,p+t*.42,p-Y*w*3.,white)
			k.tri(p-Y*w*.45,p+Y*w*.55,p+t*3.,white)
		k.motion(0)
	# A trail stretches along its orbit, then shortens as the embers burn out.
	for j in 2:
		var p := Vector3(22.-j*39.,18.+j*4.,-53.)
		k.motion(2, p.x, p.y, j*33.)
		k.tri_colors(p-Y*.044,p+Y*.044,p+X*4.8+Y*1.9,Color("efe9cd"),Color("fffbde"),Color("425785"))
	k.motion(0)
	# Two arcs sharing their tips leave the actual sky visible in the crescent.
	var moon := Vector3(-8.,15.,-55.)
	k.layer = 5
	for j in 48:
		var a := lerpf(-2.23,2.23,j/48.)
		var b := lerpf(-2.23,2.23,(j+1)/48.)
		k.quad(arc(moon,a),arc(moon,b),inside(moon,b),inside(moon,a),Color("fff1c7"))
	k.layer = 6
	k.disc(moon-Z*.18,X*3.09,Y*3.09,Color("ffffe2"),48)
	k.layer = 1

func arc(o: Vector3, a: float) -> Vector3:
	return o+Vector3(-cos(a),sin(a),0).rotated(Z,.52)*3.14

func inside(o: Vector3, a: float) -> Vector3:
	var f := a/2.23
	return o+Vector3(.615-.617*cos(1.571*f),.79*sin(1.571*f),0).rotated(Z,.52)*3.14

func camp_color(i: int) -> Color:
	return Color("4a263c") if i%2 else Color("934352")

func tent(p: Vector3, s: float) -> void:
	var tip := p+Y*1.66*s
	for i in range(10):
		var a := p+X.rotated(Y,TAU*i/10)*1.48*s
		var b := p+X.rotated(Y,TAU*(i+1)/10)*1.48*s
		var c := a.lerp(tip,.32)-Y*.17*s
		var d := b.lerp(tip,.32)-Y*.17*s
		k.tri(tip,c,d,camp_color(i))
		k.quad(a,b,d,c,Color("ffac5c") if i==8 else camp_color(i).darkened(.24))
		k.beam(c,a.lerp(p,-.32),.018,.018,Color("2c1d38"))
	k.beam(tip,tip+Y*.39,.035,.035,Color("2a213c"))
	k.tri(tip+Y*.36,tip+Y*.15,tip+Y*.25-X*.56,Color("ab3445"))

func fire(p: Vector3) -> void:
	k.motion(3,p.x)
	for i in range(40):
		var a := X.rotated(Y,i*TAU/40.)
		var b := X.rotated(Y,(i+1)*TAU/40.)
		k.tri_colors(p,a*1.75+p,b*1.75+p,Color("ff8a31"),Color("644456"),Color("644456"))
	for i in 9:
		var q := p+X.rotated(Y,i*TAU/9.)*.13
		k.motion(4,p.x,i)
		k.tri(q-X*.12,q+X*.12,q+Y*rng.randf_range(.3,.67),Color("ff6f2a") if i%2 else Color("ffdb63"))
	for i in 21:
		var q := p+Y*rng.randf_range(.3,1.28)+X*rng.randf_range(-.26,.34)
		k.motion(5,p.x,q.y)
		k.tri(q-X*.008,q+Y*.045,q+X*.008,Color("ffc758"))
	k.motion(0)

func camel(p: Vector3, s: float, rider: bool, bearing: float) -> void:
	# Four bent legs, saddle blankets and a curved neck, cut against the afterglow.
	var ink := Color("2b1c38")
	var o := p+Y*s*.93
	var side := Vector3(.89,0,.46)
	var flank := Vector3(-.46,0,.89)
	k.motion(6,bearing,p.y)
	k.disc(o,side*.59*s,Y*.25*s,ink,10)
	k.disc(o+Y*.18*s,side*.30*s,Y*.32*s,ink,9)
	for i in 4:
		var h := signf(i-1.5)
		var m := (-1. if i%2 else 1.)
		var root := o+h*side*.43*s+flank*m*.092
		var joint := root+(side*(h*.07+m*.09)-Y*.47)*s
		var foot := root+(side*m*.21-Y*1.16)*s
		k.motion(6,bearing,p.y,m*h)
		k.beam(root,joint,.095*s,.133*s,ink)
		k.beam(joint,foot,.055*s,.063*s,ink)
	k.motion(6,bearing,p.y)
	var neck := o-side*.66*s+Y*.074*s
	var head := o-side*.91*s+Y*.66*s
	k.beam(o-side*.29*s,neck,.19*s,.16*s,ink)
	k.beam(neck,head,.126*s,.14*s,ink)
	k.disc(head-side*.069*s,side*.186*s,Y*.094*s,ink,8)
	k.tri(head,head+Y*.18*s,head+side*.067*s,ink)
	var rug := o + flank*.16*s
	k.quad(rug-side*.22*s,rug+side*.2*s,rug+side*.16*s+Y*.36*s,rug-side*.18*s+Y*.36*s,Color("9d4250"))
	k.quad(rug-side*.216*s,rug+side*.197*s,rug+side*.2*s-Y*.045*s,rug-side*.22*s-Y*.045*s,Color("d68452"))
	if rider:
		var hat := o+Y*1.07*s
		k.beam(o,hat,.181*s,.22*s,ink)
		k.disc(hat,X*.135*s,Y*.158*s,ink,9)
		k.beam(o+Y*.76*s,head,.054,.048,ink)
	k.motion(0)
