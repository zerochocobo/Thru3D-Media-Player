extends RefCounted
## Firefly keeper's lookout. All distances below are in metres and the forest surrounds the deck.
var k
var rng := RandomNumberGenerator.new()


func build_landscape(kit) -> void:
	k = kit
	rng.seed = 922
	k.layer = 1
	_dusk()
	k.layer = 0
	_valley()
	k.layer = 3
	_orchard()
	k.layer = 0
	_rope_bridge()
	_fireflies()
	# Lash the rain fly's two high corners to the mast and the port fork.
	var hemp := Color("906239")
	k.beam(Vector3(-4.9,5.77,-2.41), Vector3(-5.66,5.8,-3.22),.056,.056,hemp)
	k.beam(Vector3(4.54,5.39,-1.05), Vector3(4.86,5.66,-1.02),.055,.055,hemp)
	k.beam(Vector3(4.67,5.21,-.64), Vector3(4.80,5.64,-.73),.07,.07,hemp)
	k.beam(Vector3(4.24,5.38,3.72), Vector3(4.43,5.3,2.97),.06,.06,hemp)


func _around(a: float) -> Vector3:
	return Vector3(sin(a), 0, -cos(a))


func _wash(a: Vector3, b: Vector3, c: Vector3, d: Vector3, lo: Color, hi: Color) -> void:
	k.tri_colors(a, b, c, lo, lo, hi)
	k.tri_colors(a, c, d, lo, hi, hi)


func _dusk() -> void:
	var sky := [Color("233542"), Color("ddb88c"), Color("edc999"), Color("8fb4ab"), Color("51838a"), Color("224751")]
	var heights := [-64., -6., 8., 23., 49., 101.]
	for i in 64:
		var p := _around(i * TAU / 64.) * 83.
		var q := _around((i + 1) * TAU / 64.) * 83.
		for j in range(1, heights.size()):
			var a: Vector3 = Vector3.UP * heights[j - 1]
			var b: Vector3 = Vector3.UP * heights[j]
			_wash(p + a, q + a, q + b, p + b, sky[j - 1], sky[j])
		k.tri(p + Vector3.UP * 101., q + Vector3.UP * 101., Vector3.UP * 107., sky[-1])
		k.tri(p - Vector3.UP * 64., q - Vector3.UP * 64., Vector3.DOWN * 70., sky[0])


	var light := Vector3(-14, 11, -67)
	k.disc(light, Vector3.RIGHT * 2.45, Vector3.UP * 2.45, Color("fff1c5"), 40)
	for i in 12:
		var p := Vector3(-5.8 + i * .77, 4.2 + .15 * absf(i-6) + rng.randf_range(-.25, .25), -24.)
		var bend := Vector3.RIGHT.rotated(Vector3.BACK, rng.randf_range(-.4, .4))
		# The shared root and individual beat phase let the two wings bank together.
		k.motion(2, p.x, i * 2.13, float(i))
		for s: int in [-1, 1]:
			var v := bend * s * rng.randf_range(.12, .24)
			k.tri(p, p + v * .46 + Vector3.UP * .11, p + v + Vector3.UP * .075, Color("55534f"))
	k.motion(0)


func _valley() -> void:
	for layer in 3:
		var r := 61. - layer * 16.
		var last := Vector3.ZERO
		var first := last
		var tone: Color = [Color("bbaf88"), Color("78938a"), Color("466f70")][layer]
		var bottom: Color = [Color("ebc799"), Color("d4c398"), Color("89ad99")][layer]
		for i in 145:
			var a := i * TAU / 144.
			var h := 4. + 6.*sin(3. * a + .1) + 2.*sin(9.*a + layer) - layer * 2.5 + rng.randf_range(-1.3, 1.3)
			var base := _around(a) * r
			var top := base + Vector3.UP * h
			if i == 0:
				first = top
			else:
				if i == 144: top = first
				var foot := Vector3(0,-17,0)
				_wash(last * Vector3(1,0,1) + foot, base + foot, top, last, bottom, tone)
			last = top
			if layer > 0:
				# Keep the original four draws at each station. The nearer grove,
				# bridge lights and fireflies use the same seeded stream.
				var crown := .48 + rng.randf() * .69
				var height := rng.randf_range(1.2, 3.6)
				var breadth := .48 + rng.randf() * .69
				var rise := rng.randf_range(1.2, 3.6)
				var u := _around(a+PI/2.)
				var root := base + Vector3.UP*(h-1.43) - _around(a)*1.16
				var mix_leaf := .32 + .18*sin(i*3.87+layer) + .1*cos(a*12.)
				var pine := tone.lerp(Color("294e50") if layer==2 else Color("567975"), mix_leaf)
				k.layer = 3
				var near := cos(a)>0.
				if near:
					_fir(root+u*(breadth-.95), u, crown, height+.67, pine, i+layer*127)
				else:
					k.tri_colors(root-u*crown,root+u*crown,root+Vector3.UP*height,tone,pine,pine)
				# Lower clumps sit in front of the ridge at uneven heights. Two
				# slanting faces give them a rounder outline than the emergent firs.
				var q := root + u*(.24+.56*crown)-_around(a)*.57
				var v := Vector3.UP*(rise*.65+.23)
				var side := u*breadth*(1.32+.33*sin(i*5.4))
				var sun := tone.lerp(Color("839572"),.08+.17*mix_leaf)
				var left := q-side*.52+v*.93
				var right := q+side*.36+v*(.86+.17*sin(i*2.4))
				k.tri_colors(q-side,q+side*.91,left,pine,tone,sun)
				k.tri_colors(left,q+side*.91,right,sun,tone,sun)
				k.layer = 0

# Six overlapping whorls form a broken silhouette. The leeward side catches
# the peach sky while the opposite side falls back into the blue gorge.
func _fir(p: Vector3, u: Vector3, width: float, height: float, green: Color, n: int) -> void:
	var axis := Vector3.UP*height+u*(.11*sin(n*7.41)*height)
	var w := u*minf(width,height*.225)
	var lo := green.darkened(.105)
	var light := green.lerp(Color("c6c391"),.09+.085*cos(n*3.47))
	k.tri_colors(p-w*.54,p+w*.61,p+axis,lo,green,light)
	for j in 6:
		var s := 1. if j%2 else -1.
		var t := .095+.105*j+.056*sin(7.61*n+j*3.78)
		var reach := .83+.34*sin(n*3.98+j*1.31)
		var out := w*s*(1.-t*.69)*reach
		var bough := p+axis*t+out
		var fork := p+axis*(t+.43*(1.-t))-out*.29
		var root := p+axis*maxf(0.,t-.17)+out*.095
		k.tri_colors(root,bough,fork,lo,light if s<0. else green,green)

# Broad foliage pads, lit on their crown and cool underneath.
func _crown(p: Vector3, w: float, green: Color, detail := false) -> void:
	var ring: Array[Vector3] = []
	for i in 7:
		ring.append(p + _around(i * TAU / 7.) * w * rng.randf_range(.74, 1.21) + Vector3.UP * w * rng.randf_range(-.11,.11))
	var lo := green.lerp(Color("142e32"), .59)
	# Only the low, silhouetted boughs catch the breeze. Distant stands stay baked.
	var sways := detail and p.y < 8.1
	if sways: k.motion(1)
	for i in 7:
		var a := ring[i]
		var b := ring[i-1]
		var tint := green.lightened(rng.randf_range(0,.09))
		k.tri_colors(p + Vector3.UP * w * .41, a, b, tint.lightened(.07), tint, green)
		k.tri_colors(p - Vector3.UP * w * .43, b, a, lo, green, tint)
		if detail:
			for j in 3:
				var c := a.lerp(b, rng.randf())
				var s := w * rng.randf_range(.036,.17)
				var ext := (c - p).normalized()
				var u := ext.cross(Vector3.UP) * s * .63
				var start := c - ext * s
				var tip := c + ext * s - Vector3.UP * s * (.45 + .32*j)
				if j == 0: continue
				var edge := start.lerp(tip,.68)
				k.tri_colors(start, edge-u, tip, lo, tint, tint.lightened(.045))
				k.tri_colors(start, tip, edge+u, lo, tint, green)
	if sways: k.motion(0)


func _grove(root: Vector3, h: float, w: float, tint: Color) -> void:
	var bark := tint.lerp(Color("33282c"), .60)
	var top := root + Vector3(.13 * h, h, -.7)
	var halfway := root.lerp(top, .64) + Vector3(-1.,0,.66)
	k.beam(root, halfway + Vector3.UP * .4, w, w * .78, bark)
	k.beam(halfway, top, w * .61, w * .65, bark)
	for i in 7:
		var b := halfway.lerp(top, i/7.)
		var e := b + _around(i * 2.41) * w * 2.6 + Vector3.UP * 1.83
		k.beam(b, e, w * .22, w * .32, bark)
		_crown(e, 2.6*w, tint)
		_crown(e + Vector3(w, w * .4, w), 1.99*w, tint)


func _orchard() -> void:
	var greens := [Color("647440"), Color("405d42"), Color("928342"), Color("487158")]
	for i in 22:
		var a := TAU * i / 22.
		var h := rng.randf_range(10.,23.) if absf(sin(a)) > .63 or cos(a) < 0 else rng.randf_range(7.,10.)
		if i in [2,3,4]: h = 8.
		var g: Color = greens[i%4]
		var r := rng.randf_range(15.,23.)
		_grove(_around(a) * r - Vector3.UP * 12., h, rng.randf_range(.95, 1.73), g.lerp(Color("3c6c68"), .48))
	for i in 48:
		var a := TAU * i / 48.
		var p := _around(a) * rng.randf_range(7.5,16.)
		p.y = rng.randf_range(-5.2,-1.86)
		_crown(p, rng.randf_range(1.8, 4.), greens[i%4])
	for centre: Vector3 in [Vector3(-5.68,8.,-.73), Vector3(-5.74,13.,-3.36), Vector3(6.3,9.3,2.98),
			Vector3(1.46,16.,4.8), Vector3(.1,5.89,-7.68), Vector3(-2.6,5.3,-6.85), Vector3(3.15,7.6,-6.55),
			Vector3(-.33,6.5,-4.06), Vector3(-4.8,6.,-4.1), Vector3(5.8,5.4,-2.3)]:
		for i in 6:
			var w := rng.randf_range(.98,1.75)
			var p := centre + _around(TAU * i / 5.) * (.0 if i == 5 else 1.11)
			p.y += rng.randf_range(-.18,.61)
			_crown(p, w, greens[rng.randi_range(0,3)], true)


func _rope_bridge() -> void:
	var fir := Color("684536")
	var rope := Color("b78b51")
	var x := Vector3(.64,0,.77).normalized()
	var f := x.cross(Vector3.UP) * -1.
	var origin := Vector3(4.20,.0,-5.42)
	var end := origin + f * 9.3 + Vector3.UP * 1.76
	var prev := origin
	var last := origin
	for i in 37:
		var u := i / 36.
		var p := origin.lerp(end,u) - Vector3.UP * (.64 * sin(PI * u))
		if i > 0:
			k.beam((p + prev)*.5 - x * .84, (p + prev)*.5 + x * .84, .222, .09, Color("9b7045").darkened(rng.randf()*.24))
		for s: int in [-1,1]:
			var a := p + x * s * .73
			if i % 2 == 0:
				k.beam(a, a + Vector3.UP, .035,.035,rope)
			if i % 3 == 0 and i:
				var b := last + x * s * .73
				for h: float in [.0,.95]:
					k.beam(b + Vector3.UP * h, a + Vector3.UP * h, .06,.06,rope)
		prev = p
		if i % 3 == 0: last = p
	_nest(end + f*2.18, x, f, fir)


func _nest(c: Vector3, x: Vector3, f: Vector3, fir: Color) -> void:
	var frame := Basis(x,Vector3.UP,-f)
	var honey := Color("ffc259")
	_grove(c + f * 1.84 + Vector3.DOWN * 12., 24., 1.96, Color("577038"))
	k.box(c - Vector3.UP * .13, Vector3(6.9,.31,4.9), Color("83573a"), frame)
	for s: int in [-1,1]:
		k.beam(c + f * 1.8 - Vector3.UP * 3., c + x * s * 3., .36,.36,fir)
	k.box(c + Vector3.UP * 1.29, Vector3(4.8, 2.6,3.1), Color("94603b"), frame)
	var face := c - f * 1.584
	for i in range(-2,3):
		var p := face + x * i * .965
		k.box(p + Vector3.UP * 1.22, Vector3(.79, 2.36, .08), fir, frame)
		k.motion(4, i * 1.92)
		k.box(p + Vector3.UP * 1.37 - f * .05, Vector3(.58, 1.03, .053), honey, frame)
		k.motion(0)
		k.beam(p+Vector3.UP * .8 - f*.1, p + Vector3.UP * 2. - f*.1, .05,.06,fir)
		k.beam(p + Vector3.UP * 1.43 - x*.35 - f*.1, p + Vector3.UP * 1.43 + x*.35 - f*.1, .05,.06,fir)
	for s: int in [-1,1]:
		var peak := face + Vector3.UP * 4.92 - x * .6
		var eaves := face + Vector3.UP * 2.38 + x * s * 3.16
		k.tri(face + Vector3.UP * 2.37,peak, eaves, Color("7c4936"))
		for j in 8:
			var b := eaves.lerp(peak, j/8.) - f * .54
			var a := eaves.lerp(peak, (j+1)/8.) - f * .53
			k.quad(b, a, a + f * 4.1, b + f * 4.1, Color("58413b").lightened(.036 * (j%2)))
			k.beam(b,a,.18,.20,Color("b88652"))
			k.beam(b,b + f * 4.1,.15,.16,Color("452e2e"))
	k.motion(4, 4.81)
	k.disc(face + Vector3.UP * 3.33 - f * .053, x*.44, Vector3.UP*.44, honey, 16)
	k.motion(0)
	k.band(face + Vector3.UP * 3.33 - f * .082, x*.50, Vector3.UP*.50, .85, fir, 16)


func _fireflies() -> void:
	# Small warm cores drift in two pockets of air beyond the rail. They never
	# cross the movie, even when the owner requests the whole width of the deck.
	for i in 32:
		var west := i < 18
		var p := Vector3(rng.randf_range(-6.5, -2.42) if west else rng.randf_range(3.66, 7.7),
			rng.randf_range(.35, 3.25), rng.randf_range(-9.2, -5.87))
		var r := rng.randf_range(.013, .028)
		k.motion(3, rng.randf_range(.0, TAU), p.x, p.y)
		k.disc(p, Vector3.RIGHT * r, Vector3.UP * r, Color("ffdb70"), 5)
	k.motion(0)
