extends RefCounted
## The flooded fault. The same facets continue below the water as a darkened,
## inverted vault. Only the narrow ripples interrupt the reflection.
const TIDE := -.46
const OPE := Vector3(4.6, 13.3, -11.9)
const DEPTH := Color("082632")
var k
var rng := RandomNumberGenerator.new()


func build_landscape(kit) -> void:
	k = kit
	rng.seed = 245
	k.layer = 1
	_vault()
	k.layer = 0
	_shore()
	# The upper beds overlap behind the bench, with a cool shadow in their seams.
	_wash(Vector3(-6.,-.5,4.2),Vector3(6.,-.5,4.2),Vector3(6.,9.,4.2),Vector3(-6.,9.,4.2),
		Color("334459"),Color("3d5174"),false)
	_cascade()
	_lake()


func _ray(a: float) -> Vector3:
	return Vector3(sin(a), 0, -cos(a))


func _mirror(v: Vector3) -> Vector3:
	return Vector3(v.x, 2.*TIDE - v.y, v.z)


func _dim(col: Color) -> Color:
	return col.lerp(DEPTH, .58) * Color(.72,.97,1.)


func _facet(a: Vector3, b: Vector3, c: Vector3, ca: Color, cb: Color, cc: Color, reflect := true) -> void:
	k.tri_colors(a,b,c,ca,cb,cc)
	if reflect:
		k.tri_colors(_mirror(a),_mirror(b),_mirror(c),_dim(ca),_dim(cb),_dim(cc))


func _wash(a: Vector3, b: Vector3, c: Vector3, d: Vector3, lo: Color, hi: Color, reflect := true) -> void:
	_facet(a,b,c,lo,lo,hi,reflect)
	_facet(a,c,d,lo,hi,hi,reflect)


func _vault() -> void:
	# Eroded rings around the skylight fan out into the lower, winding caves.
	var shell: Array[PackedVector3Array] = []
	var rings := [Vector3(1.78,18.,4.4), Vector3(2.28,14.2,4.21), Vector3(2.31,11.6,4.92),
		Vector3(3.08,11.45,5.22), Vector3(4.74,12.5,5.59), Vector3(6.8,10.3,8.73),
		Vector3(11.,10.7,14.), Vector3(17.8,7.33,16.), Vector3(24.,5.59,25.3),
		Vector3(27.,2.08,30.), Vector3(28.,TIDE,30.)]
	var colors := [Color("bef6ef"), Color("7fc5ce"), Color("bceadf"), Color("3d697c"),
		Color("2d425a"), Color("192839"), Color("121b30"), Color("203049"), Color("223e56"),
		Color("356a7a"), Color("518b97")]
	const SIDES := 52
	var noise := PackedFloat32Array()
	for i in SIDES:
		noise.append(rng.randf_range(.86,1.14))
	for j in rings.size():
		var ring := PackedVector3Array()
		var span: Vector3 = rings[j]
		for i in SIDES:
			var r := _ray(i*TAU/SIDES + .09*sin(j*.74)) * noise[i]
			var p := OPE * Vector3(1,0,1) + (r * span).rotated(Vector3.UP, .31)
			p.y = span.y + (rng.randf_range(-.64,.64) if j < rings.size()-1 else 0.)
			ring.append(p)
			if j == 0:
				var sky := Color("e2fff9")
				if i > 0: _facet(Vector3(4.6,20.,-11.9),ring[i-1],p,sky,sky,sky)
				if i == SIDES-1: _facet(Vector3(4.6,20.,-11.9),p,ring[0],sky,sky,sky)
		if j > 0:
			var prev := shell[-1]
			for i in SIDES:
				var tone: Color = colors[j-1]
				var shade: Color = colors[j]
				var f := rng.randf_range(.79,1.)
				var tint := Color(f,f,f)
				_facet(prev[i-1],prev[i],ring[i],tone*tint,tone*tint,shade*tint)
				_facet(prev[i-1],ring[i],ring[i-1],tone,shade,shade)
		shell.append(ring)
	# Needles of wet limestone trace the underside of the fracture.
	for i in 98:
		var ring: int = rng.randi_range(3,6)
		var p := shell[ring][rng.randi_range(0,SIDES-1)]
		var tip := p - Vector3.UP * rng.randf_range(.27,2.83)
		var size := rng.randf_range(.10,.63)
		var tone: Color = colors[ring]
		for j in 5:
			var a := p + _ray(j*TAU/5.) * size
			var b := p + _ray((j+1)*TAU/5.) * size
			var light := tone.lerp(Color("729eac"), .14 if j < 3 else .03)
			_facet(a,b,tip,tone,tone,light,false)


func _crag(c: Vector3, spread: Vector3, layers: Array, colors: Array, sides := 10, reflect := true) -> void:
	# Each profile has a slight dip to the left. Independent offsets keep the
	# sedimentary beds visible as the surface passes from water to dry stone.
	var radii := PackedFloat32Array()
	var prev := PackedVector3Array()
	# Keep the reflected caustic in the same draw as the wet lip of each nearby pillar.
	var wet_base := layers.size() > 6 and c.z > -17.0 and c.z < -5.0
	for i in sides:
		radii.append(rng.randf_range(.82,1.21))
	for j in layers.size():
		var profile: Vector2 = layers[j]
		var ring := PackedVector3Array()
		for i in sides:
			var a := TAU * i / sides + .057 * j
			var p := c + _ray(a) * spread * profile.x * radii[i] * rng.randf_range(.93,1.08)
			p.y += profile.y
			if j > 0:
				p.y += (sin(a)*.7 + rng.randf_range(-.36,.36)) * minf(profile.y*.13, .5)
			ring.append(p)
		if j > 0:
			if wet_base and j == 1: k.motion(6)
			if wet_base and j == 4: k.motion(0)
			for i in sides:
				var facing := sin(TAU*i/sides + .55)
				var lo: Color = colors[j-1]
				var hi: Color = colors[j]
				var q := rng.randf_range(.79,1.) * (.76 - .24*facing)
				var tint := Color(q,q,q)
				_wash(prev[i],prev[i-1],ring[i-1],ring[i],lo*tint,hi*tint,reflect)
		prev = ring
	if layers[-1].x > .001:
		var peak: Vector3 = c + Vector3.UP * layers[-1].y
		for i in sides:
			var col: Color = colors[-1]
			_facet(prev[i-1],prev[i],peak,col,col,col,reflect)


func _shore() -> void:
	var bed := [Vector2(1.,0.),Vector2(.93,.13),Vector2(.82,.21),Vector2(1.,.33),
		Vector2(.90,1.71),Vector2(.76,2.09),Vector2(.82,2.7),Vector2(.64,3.97),
		Vector2(.70,4.30),Vector2(.75,5.49),Vector2(.71,5.71),Vector2(.98,8.16),Vector2(1.58,12.)]
	var wet := [Color("66edde"), Color("23718b"),Color("314d62"),Color("37566b"),
		Color("35475d"),Color("1d2f45"),Color("33445c"),Color("192938"),
		Color("354c61"),Color("2a4255"),Color("1e3044"),Color("2c3d52"),Color("17253b")]
	var sun := [Color("92ffdf"), Color("54afb9"),Color("366f91"),Color("5a94a4"),
		Color("5991aa"),Color("4e7387"),Color("739caa"),Color("486582"),
		Color("6192a7"),Color("406581"),Color("213f5c"),Color("5a8fa1"),Color("253f56")]
	_crag(Vector3(7.68,TIDE,-10.41),Vector3(2.1,1,1.74),bed,sun,16)
	_crag(Vector3(6.67,TIDE,-11.40),Vector3(.97,1,1.15),bed,sun,8)
	for p: Vector4 in [Vector4(-9.1,-6.9,3.54,4.), Vector4(-8.1,-13.9,4.72,4.66), Vector4(-13.,-2.,3.4,6.1),
			Vector4(-5.4,-21.7,6.2,4.38), Vector4(9.7,-25.,3.7,4.8),Vector4(16.2,-18.,3.73,5.31),
			Vector4(16.,-5.,4.3,5.9),Vector4(10.6,4.35,4.29,5.61),
			Vector4(5.7,9.54,5.97,4.38),Vector4(-7.,9.,6.,4.)]:
		_crag(Vector3(p.x,TIDE,p.y),Vector3(p.z,1,p.w),bed,wet,11)
	# Smaller outcrops show the bend of the submerged path as it passes the column.
	for j in 31:
		var u := j/30.
		var center := Vector3(sin(u*5.)*2.51 - 2.6, TIDE, -8.67 - 24.*u)
		if j >= 19:
			center = Vector3(rng.randf_range(9.18,14.),TIDE,rng.randf_range(-6.,-1.71))
		if j <= 8:
			center = Vector3(rng.randf_range(-6.1,-3.61),TIDE,rng.randf_range(-12.3,-6.9))
		var w := rng.randf_range(.36,1.71)
		var h := rng.randf_range(.24,1.31)
		_crag(center,Vector3(w,1,w*.72),[Vector2(1.,0),Vector2(.91,.091),Vector2(.81,h*.74),Vector2(.42,h)],
			[Color("50d8ca"),Color("457089"), Color("384968"), Color("54738c")],7)


func _cascade() -> void:
	# Spring falls from a cleft behind a rock shelf to the left of the bend.
	var last := Vector3.ZERO
	var last_base := Vector3.ZERO
	for i in 24:
		var x := -3.48 + .094*i
		var top := Vector3(x,4.58 + .38 * sin(x) + .25 * sin(i*.64),-17.3 + sin(i*.61)*.26)
		var foot := Vector3(x + .36 * sin(i * 2.),TIDE,-16.19 + sin(i*.61)*.65)
		var base := Vector3(x,TIDE,top.z - .54)
		if i > 0:
			_wash(last_base,base,top,last,Color("2b6681"),Color("1e3045"))
			_wash(last,top,top + Vector3(-.6,1.,-1.6),last + Vector3(-.6,1.,-1.6),Color("446379"),Color("3c4f61"))
		last = top
		last_base = base
		var w := Vector3.RIGHT * rng.randf_range(.012,.094)
		var foam := Color("a2e9df").darkened(rng.randf_range(.12,.41))
		var bend: Vector3 = top.lerp(foot,.25) + Vector3(.08,.0,.43)
		# These short spans give the glints room to run downhill. _wash builds
		# the matching inverted spans below the waterline with the same seed.
		k.motion(1, i * .79)
		var lip := Color("478a99")
		for step in 6:
			var a := step / 6.
			var b := (step + 1) / 6.
			var low := foot.lerp(bend, a)
			var high := foot.lerp(bend, b)
			var lower_width := w * lerpf(1.35, 1., a)
			var upper_width := w * lerpf(1.35, 1., b)
			_wash(low-lower_width, low+lower_width, high+upper_width, high-upper_width,
				foam.lerp(lip, a), foam.lerp(lip, b))
		_wash(bend-w,bend+w,top+w,top-w,lip,Color("254459"))
		for j in 3:
			var p := foot + Vector3(rng.randf_range(-.26,.26),rng.randf_range(.016,.34),rng.randf_range(-.27,.62))
			k.motion(2, i * .137 + j * .36, p.y)
			k.disc(p, Vector3.RIGHT * rng.randf_range(.047,.31), Vector3.UP*.055, foam, 5)
		k.motion(0)
	# A projecting lip and broken stone shoulders feed the spring.
	for side: int in [-1,1]:
		var bed := [Vector2(1.,0.),Vector2(.84,.18),Vector2(.76,1.3),Vector2(.57,3.6),Vector2(.92,4.9),Vector2(.30,7.6)]
		_crag(Vector3(-2.36 + side*1.77,TIDE,-18.),Vector3(.99,1.,1.21),bed,
			[Color("68c5be"), Color("355c72"), Color("22354b"), Color("2a405f"), Color("172a41"), Color("1d3042")],8)
	for i in 86:
		var p := Vector3(rng.randf_range(2.7,8.9),rng.randf_range(.16,11.),rng.randf_range(-12.5,-8.1))
		k.motion(3, i * .413, p.x, p.y)
		k.disc(p, Vector3.RIGHT*.013, Vector3.UP*rng.randf_range(.014,.063), Color("b6dcd6"), 4)
	k.motion(0)


func _lake() -> void:
	# A bright trail across dark water forms under the opening, scattered in the
	# direction of the flow. Narrower copper blue rims trace the bases of the rocks.
	for i in 530:
		var x := rng.randf_range(-10.,15.)
		var z := rng.randf_range(-19.,1.)
		var hot := false
		if i < 241:
			z = rng.randf_range(-15.,-.7)
			x = 7.41 * (1.9-z)/13.3 + rng.randf_range(-2.,2.)
			hot = true
		var p := Vector3(x,TIDE+.008+rng.randf()*.004,z)
		var w := rng.randf_range(.066,.59)
		var axis := Vector3(w,.0,.09*w)
		var ripple := Vector3(.07*w,0,rng.randf_range(.021,.084))
		var tone := Color("2d6276").lerp(Color("88ded4"), rng.randf()*(.88 if hot else .26))
		if z > -3.5 and absf(x) < 4.8: continue # hidden under the shelf
		k.motion(4, x * .86 + z * .63, x, z)
		k.quad(p-axis,p+ripple,p+axis,p-ripple*.28,tone)
	for j in 4:
		var center := Vector3(-2.45,TIDE+.012+j*.005,-16.1)
		var radius := .9 + .25*j
		k.motion(5, float(j), center.x, center.z)
		k.band(center,Vector3.RIGHT*radius,Vector3.BACK*radius*.67,.964,Color("75c8c5"),22,-.04,.62*PI)
	k.motion(0)
