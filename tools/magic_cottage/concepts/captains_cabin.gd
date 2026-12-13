extends RefCounted
## Stern view across a headland roadstead. Neither horizon nor cabin rolls.
var k
var rng := RandomNumberGenerator.new()
const SUN := -.125
const SEA := -1.48

func build(kit) -> void:
	build_landscape(kit)

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 14253
	k.layer = 1
	_horizon()
	k.layer = 0
	_water()
	# Sheltered coast to port, then the beacon on the starboard head.
	_headland(-1.29,.92,43.,6.24,Color("655c71"))
	_headland(-1.04,.57,27.,4.02,Color("464c5b"))
	_headland(.95,.57,47.,5.3,Color("726475"))
	_headland(1.44,.65,32.,4.55,Color("45495b"))
	_beacon(Vector3(16.1,SEA,-21.65))
	_schooner(Vector3(-7.06,SEA,-31.65),.52,.32)
	_schooner(Vector3(16.52,SEA,-33.42),.44,-.12)
	_schooner(Vector3(18.12,SEA,-8.14),.93,-.93)
	_schooner(Vector3(-17.72,SEA,-3.01),.86,.91)
	_quarterlights()

func _quarterlights() -> void:
	# A small reflection of the sunset held in each dark quarterlight.
	for side: float in [-1.,1.]:
		var normal := Vector3(-side,0,-.134).normalized()
		var tangent := Vector3(.134*side,0,-1.).normalized()
		var p := Vector3(4.846*side,1.94,2.18)+normal*.033
		for i in 20:
			var a := TAU*i/20.
			var b := TAU*(i+1)/20.
			var l := (tangent*cos(a)+Vector3.UP*sin(a))*.493
			var r := (tangent*cos(b)+Vector3.UP*sin(b))*.493
			var shade := Color("a86154") if i < 10 else Color("4e6276")
			k.tri_colors(p,p+l,p+r,shade,Color("182939"),Color("182939"))
		k.beam(p-tangent*.49,p+tangent*.49,.032,.032,Color("8d6443"))
		k.beam(p-Vector3.UP*.49,p+Vector3.UP*.49,.029,.032,Color("8d6443"))
		k.band(p+normal*.01,tangent*.445,Vector3.UP*.445,.97,Color("e0a678"),8,.41,1.34)
	# A single channel beneath the foot of the three ratlines.
	k.beam(Vector3(5.37,.735,-.78),Vector3(5.37,.735,-2.43),.23,.108,Color("643d25"))

func _polar(a: float, r: float, h: float) -> Vector3:
	return Vector3(sin(a)*r,h,-cos(a)*r)

func _fade(p: Vector3, q: Vector3, r: Vector3, s: Vector3, low: Color, high: Color) -> void:
	k.tri_colors(p,q,r,low,low,high)
	k.tri_colors(p,r,s,low,high,high)

func _horizon() -> void:
	var levels := [-12.,-1.5,5.6,12.,24.,48.,93.]
	var sky := [Color("92576b"),Color("ff9967"),Color("ffbc81"),Color("d38b84"),Color("827395"),Color("436389"),Color("204469")]
	for i in 36:
		var a := TAU*i/36.
		var b := TAU*(i+1)/36.
		var haze := pow(.5+.5*cos(a-SUN),8.)
		for j in 6:
			var colour: Color = sky[j].lerp(Color("ffeb9d"),haze*.36 if j<3 else 0.)
			var upper: Color = sky[j+1].lerp(Color("ffeb9d"),haze*.36 if j<2 else 0.)
			_fade(_polar(a,83.,levels[j]),_polar(b,83.,levels[j]),_polar(b,83.,levels[j+1]),_polar(a,83.,levels[j+1]),colour,upper)
	var sun := _polar(SUN,72.,6.62)
	k.disc(sun,Vector3.RIGHT*2.66,Vector3.UP*2.66,Color("fff6ce"),40)
	for i in 23:
		var a := rng.randf_range(-2.2,2.2)
		var p := _polar(a,64.,rng.randf_range(4.,21.))
		var u := Vector3(cos(a),0,sin(a))*rng.randf_range(2.,11.)
		var v := Vector3.UP*rng.randf_range(.32,1.54)
		var shade := Color("8a6683").lerp(Color("e3927a"),rng.randf_range(.2,.8))
		for j in 6:
			var t := j/3.-1.
			var start := p+u*t
			var end := p+u*(t+1./3.)
			var height := v*(1.-absf(t))*(.86+.19*cos(21.*t+i))
			var right_height := v*(1.-absf(t+1./3.))*(.86+.19*cos(21.*(t+1./3.)+i))
			k.tri_colors(start,end,start+height,Color("ffcb91"),Color("f6af91"),shade)
			k.tri_colors(end,start+height,end+right_height,Color("f6af91"),shade,shade)
	for i in 13:
		var a := rng.randf_range(-1.5,1.41)
		var p := _polar(a,18.,rng.randf_range(2.6,5.88))
		k.motion(6, i, p.x, p.z)
		for side: float in [-1.,1.]:
			var u := Vector3(cos(a),0,sin(a))*side
			var elbow := p+u*.217+Vector3.UP*.126
			k.tri(p,elbow,elbow-Vector3.UP*.054,Color("554657"))
			k.tri(elbow,elbow-Vector3.UP*.054,elbow+u*.158-Vector3.UP*.025,Color("554657"))
	k.motion(0)

func _water() -> void:
	var rings := [0.,9.,14.,24.,41.,68.,79.]
	var water := [Color("092e3d"),Color("134e60"),Color("286777"),Color("467789"),Color("6f7d91"),Color("af8292"),Color("c2898f")]
	for i in 44:
		var a := TAU*i/44.
		var b := TAU*(i+1)/44.
		for j in 6:
			_fade(_polar(a,rings[j],SEA),_polar(b,rings[j],SEA),_polar(b,rings[j+1],SEA),_polar(a,rings[j+1],SEA),water[j],water[j+1])
	# Sunset sparkles and directional wavelets on the horizontal sea.
	for j in 532:
		var r := rng.randf_range(7.,62.)
		var a := rng.randf_range(-2.11,2.11)
		var tint := Color("6a949d").lerp(Color("ced1bc"),rng.randf_range(.0,.5))
		if j < 174:
			a = SUN+rng.randfn(0.,.027+1.24/r)
			tint = Color("f1aa80").lerp(Color("ffecac"),rng.randf())
		elif j%2:
			tint = Color("164256").lerp(Color("5a6780"),r/63.)
		var p := _polar(a,r,SEA+.024)
		var u := Vector3(cos(a),0,sin(a))*rng.randf_range(.18,1.63)
		var v := Vector3.UP*rng.randf_range(.029,.123)
		k.motion(1, 1. if j < 174 else 0., p.x, p.z)
		k.tri_colors(p-u,p+u,p+v,tint,tint,tint.lightened(.08))
	k.motion(0)
	# Two curling wakes emerge under the stern, spreading out between foam caps.
	for side: float in [-1.,1.]:
		for i in 47:
			var y := 7.32+i*.69
			var p := Vector3(side*(.82+y*.228),SEA+.12,-y)
			var end := p+Vector3(side*.228*.69,0,-.69)
			var age := i/47.
			var wash := Color("5dadab").lerp(Color("507b8e"),age)
			var white := Color("f2e5c2").lerp(Color("7da4a5"),age)
			var edge := Vector3.RIGHT*side
			_fade(p-edge*1.36,end-edge*1.36,end+edge*.32,p+edge*.32,wash.darkened(.18),wash)
			for j in 5:
				var f := p+edge*rng.randf_range(-1.42,.53)+Vector3.UP*.057
				var v := edge*rng.randf_range(.17,.59)
				k.motion(2, side, age, j)
				k.tri_colors(f-v,f+v,f+Vector3(side*.17,rng.randf_range(.03,.17),-.83),wash,white,white)
			k.motion(0)

func _headland(mid: float, span: float, radius: float, height: float, hue: Color) -> void:
	var low: Array[Vector3] = []
	var high: Array[Vector3] = []
	for j in 37:
		var t := j/18.-1.
		var a := mid+t*span
		var h := height*(1.-t*t)*(.77+.18*sin(a*12.)+.11*sin(a*28.)+rng.randf_range(-.065,.065))
		var r := radius+rng.randf_range(-1.73,1.73)
		low.append(_polar(a,r,SEA-.14))
		high.append(_polar(a,r+1.37,SEA+.19+h))
		if j == 0: continue
		var face := hue.lerp(Color("b47066"),rng.randf_range(0.,.29))
		_fade(low[j-1],low[j],high[j],high[j-1],hue.darkened(.38),face)
		var crest := _polar(a,r+2.,SEA+.26+h)
		k.tri_colors(high[j-1],high[j],crest,face,face,hue.lightened(.11))

func _beacon(p: Vector3) -> void:
	var stone := Color("534b57")
	var chalk := Color("f2b284")
	for i in 10:
		var a := Vector3.RIGHT.rotated(Vector3.UP,TAU*i/10.)
		var b := Vector3.RIGHT.rotated(Vector3.UP,TAU*(i+1)/10.)
		_fade(p+a*2.75,p+b*2.75,p+b*.91+Vector3.UP*1.5,p+a*.91+Vector3.UP*1.5,stone.darkened(.38),stone)
		_fade(p+a*.85+Vector3.UP*1.5,p+b*.85+Vector3.UP*1.5,p+b*.49+Vector3.UP*5.6,p+a*.49+Vector3.UP*5.6,Color("78494a"),chalk.darkened(.17+.16*a.x))
		k.tri(p+a*.89+Vector3.UP*6.83,p+b*.89+Vector3.UP*6.83,p+Vector3.UP*7.62,stone)
	k.box(p+Vector3.UP*5.69,Vector3(1.82,.19,1.82),stone)
	k.motion(7)
	k.box(p+Vector3.UP*6.26,Vector3(.94,.97,.94),Color("ffdb8e"))
	k.motion(0)
	for i in 4:
		k.box(p+Vector3(.53,6.26,.53).rotated(Vector3.UP,PI*i/2.),Vector3(.083,1.1,.083),stone)

func _schooner(p: Vector3, s: float, angle: float) -> void:
	# Each sail is a cambered grid, with its own overlap and foot above deck.
	var u := Vector3.RIGHT.rotated(Vector3.UP,angle)*s
	var v := Vector3.UP*s
	var n := Vector3.BACK.rotated(Vector3.UP,angle)*s
	var wood := Color("493745")
	var rope := Color("795357")
	k.motion(3, angle, p.x, p.z)
	for j in 8:
		var t := j*.25-1.
		var a := p+u*t*4.86
		var b := a+u*1.215
		var x := a+n*(1.-t*t)+v*(.77+.52*t*t)
		var y := b+n*(1.-pow(t+.25,2.))+v*(.77+.52*pow(t+.25,2.))
		_fade(a-v*.07,b-v*.07,y,x,wood.darkened(.47),wood)
		k.beam(x,y,.094*s,.10*s,Color("dd9856"))
		k.quad(x,y,b+v*.82,a+v*.82,wood)
	k.beam(p-u*3.7+v*.91,p-u*6.66+v*1.89,.118*s,.118*s,wood)
	for i in 2:
		var base := p+u*(-1.8+i*2.86)+v*.65
		var top := base+v*(6.2+i*1.2)
		k.beam(base,top,.103*s,.106*s,wood)
		k.beam(top-v*.37,p+u*(i*10.4-6.59)+v*(1.86-i*.57),.029*s,.029*s,rope)
		k.tri(top,top-v*.62,top+u*1.55-v*.51,Color("b34840"))
		k.motion(4, angle, p.x, p.z)
		for j in 6:
			var row := j/6.
			var level := base+v*(.65+row*4.83)
			var above := level+v*.805
			for m in 4:
				var f := m/4.
				var width := 2.84-.85*row
				var start := level+u*(width*f)+n*(sin(f*PI)*.5)
				var end := level+u*(width*(f+.25))+n*(sin((f+.25)*PI)*.5)
				var end_up := above+u*((width-.14167)*(f+.25))+n*(sin((f+.25)*PI)*.5)
				var start_up := above+u*((width-.14167)*f)+n*(sin(f*PI)*.5)
				var colour := Color("f4bc80").darkened((f-.45)*.35+.18)
				_fade(start,end,end_up,start_up,colour.darkened(.23*(1.-row)),colour)
		k.motion(3, angle, p.x, p.z)
		k.beam(base+v*.634,base+v*.634+u*2.96,.07*s,.07*s,wood)
		k.beam(base+v*5.49,base+v*5.49+u*2.13,.07*s,.07*s,wood)
	k.tri_colors(p-u*6.06+v*1.98,p-u*2.03+v*1.31,p-u*1.99+v*6.03,Color("b8674c"),Color("ecb77e"),Color("ffd591"))
	k.motion(5, angle, p.x, p.z)
	for j in 19:
		var t := rng.randf_range(-4.18,4.18)
		var x := p+u*t+v*.092+n*rng.randf_range(.84,4.86)
		k.tri(x-u,x+n*.32,x+u,Color("525769"))
	k.motion(0)
