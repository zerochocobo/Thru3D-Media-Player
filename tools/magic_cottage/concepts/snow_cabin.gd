extends RefCounted
## Ski lodge at first light. Depth layers wrap around the projecting, glass-walled bay.
## Uses the eye and screen coordinates of tools/magic_cottage/skins/README.md in Godot axes.

var k
var rng := RandomNumberGenerator.new()

func build_landscape(kit) -> void:
	_outdoors(kit)
	_firelight()

func _outdoors(kit) -> void:
	k = kit
	rng.seed = 39401
	landscape()

func build(kit) -> void:
	_outdoors(kit)
	shelter()
	stove()
	reading_nook()

func strip(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ca: Color, cb: Color, cc: Color, cd: Color) -> void:
	k.tri_colors(a,b,c,ca,cb,cc)
	k.tri_colors(c,d,a,cc,cd,ca)

func polar(angle: float, r: float, height: float) -> Vector3:
	return Vector3(r * sin(angle), height, 1.82 - r * cos(angle))

func landscape() -> void:
	# Warm eastern sky, three separated ridgelines and snowy facets catching the sunrise.
	var heights := [-45., 1., 8., 16., 32., 85.]
	k.layer = 1
	var hues := [Color("8794ae"), Color("f4bda0"), Color("ffd3aa"), Color("d4969b"), Color("6a7296"), Color("1c304e")]
	for i in 36:
		var a := TAU * i / 36.
		var b := a + TAU / 36.
		for j in 5:
			strip(polar(a,68,heights[j]),polar(b,68,heights[j]),polar(b,68,heights[j+1]),polar(a,68,heights[j+1]),hues[j],hues[j],hues[j+1],hues[j+1])
	var sun := polar(.19,56.,10.0)
	k.disc(sun, Vector3.RIGHT * 1.57, Vector3.UP * 1.57, Color("fffad8"))
	k.layer = 0
	for tier in 3:
		var back := [Color("c1848a"),Color("80718b"),Color("666586")][tier] as Color
		var face := [Color("fcd6b5"),Color("edbbab"),Color("bd9da3")][tier] as Color
		var snow := [Color("fce1cd"),Color("d1b6b7"),Color("877f9a")][tier] as Color
		var r := 49. - tier * 10.
		var prior := Vector3.ZERO
		var last_toe := Vector3.ZERO
		for i in 169:
			var a := TAU * i / 168.
			var saddle := 1. - exp(-pow(wrapf(a-.19,-PI,PI)/.24,2.))
			var ridge := 1.1 + r * (.10 + .119 * saddle + .046 * sin(7. * a + 3.8 - tier * 1.3) + .025 * cos(13. * a - tier) + .011 * cos(31. * a) + rng.randf_range(-.007,.007) - .052 * tier)
			var p := polar(a,r,ridge)
			# The snow line follows broad folds across successive faces, avoiding
			# an identical white triangle on every section of the ridge.
			var run := .026*cos(a*8.+tier)
			var toe := polar(a+run,r-1.08,ridge-1.66-.71*cos(10.*a+tier)-.21*sin(27.*a))
			if i > 0:
				var grade := clampf(.32+(p.y-prior.y)*sin(a-.19)*1.4,.01,.94)
				var upper := snow.lerp(face,grade)
				var lower := back.lerp(upper,.15+.43*grade)
				strip(prior,p,toe,last_toe,upper,upper,lower,lower)
				var foot := polar(a,r-1.34,-14.)
				var previous_foot := polar(a-TAU/168.,r-1.34,-14.)
				strip(last_toe,toe,foot,previous_foot,lower,lower,snow,snow)
			prior = p
			last_toe = toe
	# Beyond the deck the little village rises up the opposite slope.
	for i in 64:
		var a := TAU * i / 64.
		var b := TAU * (i + 1) / 64.
		strip(polar(a,8.65,-.24),polar(b,8.65,-.24),polar(b,12.,.91),polar(a,12.,.91),
				Color("968ba4"),Color("968ba4"),Color("e1d8e3"),Color("e1d8e3"))
		strip(polar(a,12.,.91),polar(b,12.,.91),polar(b,31.,2.22),polar(a,31.,2.22),
				Color("e1d8e3"),Color("e1d8e3"),Color("dbaaaa"),Color("dbaaaa"))
	for i in 337:
		var a := rng.randf_range(-1.85,1.85)
		var r := rng.randf_range(24.,26.)
		var h := rng.randf_range(.88,1.68) + .48 * absf(sin(5. * a))
		var at := polar(a,r,1.68)
		var width := Vector3(cos(a),0,sin(a)) * h * .16
		for j in 3:
			var base := at + Vector3.UP*h*j*.241
			var side := width*(1.-j*.22)
			k.tri_colors(base-side,base+side,base+Vector3.UP*h*.56,Color("87849e"),Color("8f8ca7"),Color("585777"))
	# The two hamlets are separated by an open snowy saddle directly below the sun.
	var hamlets := [-.99,-.72,-.59,-.47,-.34,-.23,-.13,.39,.5,.65,.77,.91]
	for i in hamlets.size():
		var a: float = hamlets[i]
		var r := rng.randf_range(21.2,23.9) if i%3 != 1 else rng.randf_range(15.4,18.9)
		var p := polar(a,r,.82 + .069 * (r - 12.))
		k.box(p+Vector3.UP*.40,Vector3(1.48,1.,.97),Color("584052").lerp(Color("714c45"),rng.randf()))
		k.box(p+Vector3(.4,1.15,0),Vector3(.18,.53,.21),Color("48394f"))
		for sign_x in [-1.,1.]:
			k.box(p+Vector3(.38*sign_x,1.025,0),Vector3(.97,.16,1.25),Color("fff0ec"),Basis(Vector3.BACK,-sign_x*.43))
			k.box(p+Vector3(.37*sign_x,.54,.505),Vector3(.24,.31,.02),Color("ffcf75"))
			k.box(p+Vector3(.37*sign_x,.54,.52),Vector3(.026,.31,.014),Color("815449"))
		k.box(p+Vector3(0,.33,.504),Vector3(.25,.64,.018),Color("382e40"))
		if i%3 == 1:
			k.box(p+Vector3(.13,.96,.53),Vector3(1.32,.076,.38),Color("ecdcdd"))
			for post in [-.48,.74]:
				k.box(p+Vector3(post,.5,.64),Vector3(.05,.94,.05),Color("583f4e"))
		k.tri(p+Vector3(-.72,.88,.49),p+Vector3(.72,.88,.49),p+Vector3(0,1.19,.49),Color("704958"))
	for i in 38:
		var a := rng.randf_range(-1.7,1.7)
		var r := rng.randf_range(11.25,13.4)
		if i < 7:
			a = [-.59,-.55,-.48,-.24,.04,.52,.68][i]
		var h := rng.randf_range(1.25,2.1) + smoothstep(.29,.71,absf(a))*1.68
		if absf(a) < .47 and i > 6: continue
		var p := polar(a,r,.81 + .34 * minf(r-12.,0.))
		k.box(p+Vector3.UP*h*.126,Vector3(.115,.27*h,.115),Color("322d37"))
		var bank := polar(a,r,.923+.069*maxf(0.,r-12.)+.34*minf(r-12.,0.))
		var lateral := Vector3(cos(a),0,sin(a))*.5
		var down := Vector3(sin(a),.069 if r>12. else .34,-cos(a))*.44
		k.disc(bank,lateral,down,Color("afa7c0"),8)
		# A loose edge of nearby evergreens with low snow on the upper planes.
		for j in 7:
			var y := h * (.08 + j * .124)
			var tip := p + Vector3.UP * (y+h*.205)
			var l := h * (.175 - j * .019)*rng.randf_range(.88,1.06)
			for t in 7:
				var f := t * TAU / 7. + j
				var g := f + TAU / 7.
				var q := p + Vector3(cos(f)*l,y+sin(3*f)*.051,sin(f)*l)
				var v := p + Vector3(cos(g)*l,y+sin(3*g)*.051,sin(g)*l)
				k.tri_colors(q,v,tip,Color("14273c"),Color("202c41"),Color("49526b"))
				k.tri_colors(q.lerp(tip,.34),v.lerp(tip,.17),tip+Vector3.UP*.03,Color("75849b"),Color("abb4cc"),Color("ddced1"))
		# A single gust sometimes dislodges a pocket of powder from a high bough.
		# Keep its origin on the visible face of the spruce, away from the glass.
		if i == 6:
			var twig := p + Vector3(-.63,.0,.78)*h*.084 + Vector3.UP*h*.72
			for flake in 22:
				var seed := fmod(flake*.618034,1.)
				var center := twig + Vector3((seed-.5)*.14,0,0)
				var side := Vector3(.78,0,.63)*(.012+.022*seed)
				k.motion(5,seed,twig.y,h*.72)
				k.tri(center-side,center+side,center+Vector3.UP*.041,Color("ece8ef"))
			k.motion(0)
	# Snowdrifts and the cedar railing, visible through the corner lights as well.
	k.box(Vector3(0,-.14,-5.91),Vector3(11.5,.29,1.68),Color("a49eb6"))
	for s in [-1.,1.]:
		k.box(Vector3(s*5.82,-.15,-1.2),Vector3(1.06,.29,9.2),Color("ad9eb2"))
	for i in 10:
		k.box(Vector3(i*1.24-5.58,.34,-6.63),Vector3(.085,.72,.1),Color("49303d"))
	k.box(Vector3(0,.698,-6.63),Vector3(11.44,.076,.14),Color("6c4f54"))
	k.box(Vector3(0,.753,-6.63),Vector3(11.46,.066,.17),Color("d8d4e3"))
	for s in [-1.,1.]:
		for i in 7:
			k.box(Vector3(s*6.24,.334,2.91-i*1.42),Vector3(.10,.71,.084),Color("49303d"))
		k.box(Vector3(s*6.24,.697,-1.33),Vector3(.14,.077,8.61),Color("6c4f54"))
		k.box(Vector3(s*6.24,.756,-1.33),Vector3(.17,.065,8.62),Color("d8d4e3"))
	k.disc(Vector3(0,-.246,1.82),Vector3.RIGHT*8.73,Vector3.BACK*8.73,Color("a79aac"),48)
	for i in 162:
		var a := rng.randf_range(-1.35,1.35)
		var pos := polar(a,rng.randf_range(10.25,14.),rng.randf_range(.05,5.))
		var radius := .009+.013*fmod(i*.381966,1.)
		k.motion(1,pos.y,pos.x,pos.z)
		k.disc(pos,Vector3(cos(a),0,sin(a))*radius,Vector3.UP*radius,Color("fff4ee"),5)
	k.motion(0)

func _firelight() -> void:
	# Hot seams along charred splits, amber tongues curling around cooler edges.
	var origin := Vector3(-4.61,.725,-2.92)
	var u := Vector3(.714,0,-.70)
	var v := Vector3.UP
	var n := Vector3(.70,0,.714)
	for i in 3:
		var p := origin+n*(.37+.057*i)+v*(.037+i*.041)
		var a := p-u*.47
		var b := p+u*.47
		a.y += .023*i
		b.y -= .021*i
		k.beam(a,b,.076,.076,Color("482227"))
		k.motion(4,1.)
		strip(a+n*.052,b+n*.052,b+n*.054+v*.032,a+n*.054+v*.022,Color("381d23"),Color("63201b"),Color("f16418"),Color("fcb337"))
		k.motion(0)
	for i in 18:
		var x := rng.randf_range(-.455,.455)
		var height := (.52-.45*absf(x))*rng.randf_range(.52,1.61)
		var spread := rng.randf_range(.065,.133)
		var root := origin+u*x+n*rng.randf_range(.39,.527)+v*.094
		var bend := rng.randf_range(-.103,.112)
		var last := root
		var wide := u*spread*.83
		var core := Color("fff8ac")
		var outside := Color("dc3611")
		k.motion(2,i*2.39996,height)
		for j in 6:
			var t := (j+1.)/6.
			var center := root+v*height*t+u*(bend*t+.079*t*sin(t*6.+i))+n*.033*t
			var w := u*spread*(1.-t)*(.94+.20*sin(t*PI*2.))
			var hot := Color("fff6a8").lerp(Color("fb5011"),t*t)
			var edge := Color("ff9f17").lerp(Color("cd3511"),t)
			for s in [-1.,1.]:
				strip(last+s*wide,last+n*.025,center+n*.025,center+s*w,outside,core,hot,edge)
			last = center
			wide = w
			core = hot
			outside = edge
	for i in 29:
		var p := origin+u*rng.randf_range(-.45,.42)+v*rng.randf_range(.44,.737)+n*rng.randf_range(.13,.44)
		k.motion(3,p.y,fmod(i*.618034,1.))
		k.tri_colors(p-u*.009,p+u*.008,p+v*.033,Color("ffcd70"),Color("ff8b37"),Color("ff6621"))
	# Fragmented reflection crossing the grain of the floor and hearth slab.
	for i in 72:
		var x := rng.randf_range(-3.78,-2.67)
		var falloff := clampf((-x-2.67)*.78,0.,1.)
		var p := Vector3(x,.003,-2.21+rng.randf_range(-.69,.61))
		var width := Vector3.RIGHT*rng.randf_range(.048,.327)
		var edge := Color("563420")
		k.motion(4,falloff)
		k.tri_colors(p-width,p+width,p+Vector3.BACK*.021,edge,edge,edge.lerp(Color("da8539"),falloff))
	k.motion(0)

func timber(p: Vector3) -> Color:
	var heat := exp(-((p - Vector3(-3.4,.62,-2.27))/Vector3(1.74,1.8,1.96)).length_squared())
	var window := smoothstep(-.6,5.,-p.z) + smoothstep(2.,4.6,p.x)*.53
	return Color("392730").lerp(Color("9e6753"),window*.72).lerp(Color("e98745"),heat)

func shelter() -> void:
	# A mono-pitch roof rises towards the view. Board strips carry the firelight.
	k.box(Vector3(0,-.09,-.91),Vector3(9.6,.15,8.62),Color("1d1821"))
	for i in 38:
		var x := i*.25-4.75
		var grain := rng.randf_range(.88,1.06)
		for j in 12:
			var a := Vector3(x,0,3.25-j*.72)
			var b := a + Vector3.RIGHT*.246
			var c := b + Vector3.FORWARD*.72
			var d := a + Vector3.FORWARD*.72
			strip(a,b,c,d,timber(a)*grain,timber(b)*grain,timber(c)*grain,timber(d)*grain)
		var tint := Color("412331").lerp(Color("885036"),rng.randf_range(.2,.9))
		k.box(Vector3(x+.125,3.55,-1.19),Vector3(.247,.1,9.34),tint,Basis(Vector3.RIGHT,.145))
	k.box(Vector3(0,3.65,-1.19), Vector3(9.7,.1,9.34),Color("291a22"),Basis(Vector3.RIGHT,.145))
	for x in [-4.56,-2.92,-1.29,.34,1.97,3.6,4.57]:
		k.beam(Vector3(x,2.81,3.2),Vector3(x,4.12,-5.78),.18,.24,Color("522e25"))
	k.box(Vector3(0,3.795,-5.12),Vector3(9.55,.44,.28),Color("572e23"))
	k.box(Vector3(0,3.788,-5.3),Vector3(9.55,.55,.12),Color("271a22"))
	k.box(Vector3(0,3.07,-.41),Vector3(9.55,.35,.29),Color("482524"))
	# Rear wall and solid side of the chimney.
	for j in 16:
		k.box(Vector3(0,.103+j*.208,3.17),Vector3(9.54,.203,.1),Color("4c302c"))
		k.box(Vector3(-4.66,.105+j*.215,.19),Vector3(.16,.211,6.2),Color("78402b"))
	for x in [-4.65,-2.72,2.94,4.65]:
		k.box(Vector3(x,1.94,-5.1),Vector3(.145,3.88,.19),Color("422530"))
		k.box(Vector3(x+.068,1.94,-4.996),Vector3(.018,3.88,.021),Color("a46443"))
	k.box(Vector3(0,.148,-5.13),Vector3(9.56,.30,.33),Color("452327"))
	k.box(Vector3(0,.305,-5.07),Vector3(9.52,.064,.45),Color("88533b"))
	for side in [-1.,1.]:
		for z in [-3.05,-.58,1.76,3.14]:
			k.box(Vector3(side*4.64,1.73,z),Vector3(.21,3.46,.19),Color("462431"))
		k.box(Vector3(side*4.65,.16,-.96),Vector3(.2,.32,8.3),Color("673626"))
		k.beam(Vector3(side*4.64,2.68,3.22),Vector3(side*4.64,3.9,-5.15),.24,.49,Color("472b24"))

func stove() -> void:
	# Freestanding, tapered steel fire hood over a stone hearth.
	var base := Vector3(-3.45,0,-2.42)
	var frame := Basis(Vector3.UP,.68)
	for row in 4:
		for col in 5:
			var local := Vector3((col-2)*.47,(row+.5)*.128,-.25)
			k.box(base+frame*local,Vector3(.466,.122,1.36),Color("49353a").lerp(Color("ae6943"),rng.randf()*.8),frame)
	k.box(base+frame*Vector3(0,.54,-.23),Vector3(2.42,.08,1.43),Color("8c5235"),frame)
	k.box(base+frame*Vector3(0,.62,0),Vector3(1.55,.09,.93),Color("37222b"),frame)
	k.box(base+frame*Vector3(0,.94,-.42),Vector3(1.55,.68,.1),Color("743228"),frame)
	for j in 18:
		var a := j * TAU / 18.
		var b := a + TAU / 18.
		var rim := Vector3(cos(a),0,sin(a))
		var end := Vector3(cos(b),0,sin(b))
		var tint := Color("171721").lerp(Color("904932"),pow(maxf(0.,sin(a+1.2)),5.)*.64)
		strip(base+rim*.88+Vector3.UP*1.25,base+end*.88+Vector3.UP*1.25,base+end*.215+Vector3.UP*2.19,base+rim*.215+Vector3.UP*2.19,Color("643531"),Color("69372e"),tint,tint)
		k.quad(base+rim*.215+Vector3.UP*2.18,base+end*.215+Vector3.UP*2.18,base+end*.215+Vector3.UP*3.82,base+rim*.215+Vector3.UP*3.82,tint)
		k.beam(base+rim*.88+Vector3.UP*1.25,base+end*.88+Vector3.UP*1.25,.054,.054,Color("f19c52"))
	for j in 15:
		var p := base + frame*Vector3(rng.randf_range(-.53,.53),.685,rng.randf_range(-.26,.22))
		var width := frame.x * rng.randf_range(.055,.15)
		var top := p + frame.x * rng.randf_range(-.16,.16) + Vector3.UP * rng.randf_range(.16,.61)
		k.tri_colors(p-width,p+width,top,Color("ffda6a"),Color("fff2aa"),Color("f64b18"))
		k.tri_colors(p-width*.54+frame.z*.02,p+width*.6+frame.z*.02,p.lerp(top,.66)+frame.z*.02,Color("fffbce"),Color("fffbae"),Color("ffcd4a"))
	for x in [-.72,.72]:
		k.box(base+frame*Vector3(x,.94,0),Vector3(.046,.68,.054),Color("271b24"),frame)
	for row in 5:
		for col in 6 - row % 2:
			var at := Vector3(-4.07,.102+row*.152,.91-col*.181-(row%2)*.09)
			k.beam(at,at+Vector3.LEFT*.52,.155,.155,Color("522e25"))
			k.disc(at+Vector3.RIGHT*.02,Vector3.BACK*.08,Vector3.UP*.08,Color("ac7043"),9)

func reading_nook() -> void:
	# Tea, a dog-eared paperback and a pot on a three-legged table.
	var table := Vector3(2.46, .59, -1.18)
	for i in 3:
		var outward := Vector3.RIGHT.rotated(Vector3.UP, i*TAU/3.)
		k.beam(table+outward*.25,table+outward*.39-Vector3.UP*.59,.061,.061,Color("583029"))
	for j in 24:
		var a := table + Vector3.RIGHT.rotated(Vector3.UP,j*TAU/24.)*.54
		var b := table + Vector3.RIGHT.rotated(Vector3.UP,(j+1)*TAU/24.)*.54
		k.quad(a,b,b-Vector3.UP*.061,a-Vector3.UP*.061,Color("5a332b"))
	k.disc(table,Vector3.RIGHT*.54,Vector3.BACK*.54,Color("bb805d"),24)
	for i in 3:
		var turn := Basis(Vector3.UP,.37 - .27*i)
		var at := table + Vector3(.06,.023+i*.047,.19)
		k.box(at,Vector3(.26,.037,.36),Color("d9bb95"),turn)
		k.box(at+Vector3.UP*.021,Vector3(.28,.009,.37),Color("2c3740") if i%2 == 0 else Color("933927"),turn)
		k.box(at+turn.x*.134,Vector3(.012,.045,.37),Color("553430"),turn)
	for i in 2:
		var p := table + Vector3(-.29+i*.40,0,-.135)
		var r := .083+.059*i
		var h := .16 + .14*i
		for j in 18:
			var a := Vector3.RIGHT.rotated(Vector3.UP,j*TAU/18.)*r
			var b := Vector3.RIGHT.rotated(Vector3.UP,(j+1)*TAU/18.)*r
			var tint := Color("743025").lerp(Color("fcaa53"),.5-.5*a.x/r) if i else Color("947e75").lerp(Color("ffddaf"),.5-.5*a.x/r)
			k.quad(p+a*.78,p+b*.78,p+b+Vector3.UP*h,p+a+Vector3.UP*h,tint)
		k.disc(p+Vector3.UP*h,Vector3.RIGHT*r,Vector3.BACK*r,Color("382534"),18)
		k.band(p+Vector3.UP*(h+.002),Vector3.RIGHT*r,Vector3.BACK*r,.87,Color("f7b169"),18)
		k.band(p+Vector3.UP*h*.54+Vector3.RIGHT*r,Vector3.RIGHT*r*.57,Vector3.UP*r*.74,.68,Color("eed3a1"),18)
		if i:
			k.box(p+Vector3.UP*(h+.023),Vector3(.075,.06,.075),Color("32212a"))
			k.beam(p+Vector3.UP*.12,p+Vector3(-.227,.276,0),.071,.059,Color("bc6040"))
	k.box(Vector3(3.88,.21,-.4),Vector3(1.38,.42,4.5),Color("4b2a27"))
	for i in 4:
		var at := Vector3(3.82,.53,1.25-i*1.1)
		k.box(at,Vector3(1.38,.23,1.09),Color("c58a67"))
		k.box(at+Vector3(.56,.25,0),Vector3(.23,.76,1.07),Color("9d604e"),Basis(Vector3.BACK,-.17))
		var hue := Color("d59247") if i%2 == 0 else Color("436169")
		k.box(at+Vector3(.26,.42,.14),Vector3(.23,.68,.72),hue,Basis(Vector3.BACK,-.42))
	# A thick woven throw with a pair of narrow stripes runs over the bench edge.
	for i in 25:
		var z := -.62 + i*.041
		var tint := Color("e1bb8e") if i in [2,4,20,22] else Color("8d3a34")
		var p := Vector3(3.06,.68+sin(i*1.4)*.008,z)
		k.box(p+Vector3(.35,0,0),Vector3(.72,.02,.042),tint)
		k.box(p-Vector3(0,.21,0),Vector3(.02,.42,.042),tint)
		k.box(p-Vector3(0,.46,0),Vector3(.01,.11,.015),Color("cda378"))
	k.box(Vector3(4,.52,-3.64),Vector3(.92,1.04,1.56),Color("66372b"))
	k.box(Vector3(4,1.085,-3.64),Vector3(1.05,.09,1.7),Color("996444"))
	k.box(Vector3(4.05,1.31,-3.64),Vector3(.42,.36,.42),Color("bc6645"))
	for i in 16:
		var a := i*2.4
		var o := Vector3(4.05,1.49,-3.64)
		var tip := o + Vector3(cos(a)*.34,rng.randf_range(.19,.6),sin(a)*.34)
		k.tri_colors(o,tip,tip.lerp(o,.48)+Vector3.UP*.14,Color("153735"),Color("84a475"),Color("456955"))
	for i in 3:
		var p := Vector3(3.52+i*.33,2.1+sin(i*2.)*.32,-2.18-i*.37)
		k.beam(p,p+Vector3.UP*1.5,.014,.014,Color("31212a"))
		k.box(p,Vector3(.26,.39,.26),Color("ffc877"),Basis(Vector3.UP,.48))
		for j in [-1.,1.]:
			k.box(p+Vector3.UP*.199*j,Vector3(.29,.041,.29),Color("653324"),Basis(Vector3.UP,.48))
	k.box(Vector3(0,.25,2.07),Vector3(2.95,.44,1.14),Color("563035"))
	k.box(Vector3(0,.80,2.56),Vector3(3.,.93,.26),Color("89564a"))
