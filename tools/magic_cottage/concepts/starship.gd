extends RefCounted
## The transfer station's outer gallery, on the sunward side of the ring.
## All dimensions in metres. The screen floats in front of the uninterrupted middle pane.

const X := Vector3.RIGHT
const Y := Vector3.UP
const Z := Vector3.BACK
const STEEL := Color("495e78")
const DARK := Color("111e31")
const SEAL := Color("080f1e")
const WHITE := Color("c3d6e3")
const ICE := Color("94e9ff")
const GOLD := Color("ffb056")
const COPPER := Color("da7038")
const PIVOT := Vector3(-1.2, 0, 2.0)
var k
var rng := RandomNumberGenerator.new()

func build(kit) -> void:
	build_landscape(kit)
	_gallery()
	_instruments()
	_bulkhead()

func build_landscape(kit) -> void:
	k = kit
	rng.seed = 73219
	k.layer = 1
	_sky()
	_limb()
	k.layer = 0
	_dock()
	_tug()

func _point(a: float, r: float, y: float, slope: float = 0.) -> Vector3:
	var p := PIVOT + Vector3(sin(a) * r, y, -cos(a) * r)
	p.y -= slope * p.x
	return p

func _grad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, ca: Color, cb: Color) -> void:
	k.tri_colors(a, b, c, ca, ca, cb)
	k.tri_colors(a, c, d, ca, cb, cb)

func _sky() -> void:
	# Keep the sky behind the far side of the atmosphere even when facing port.
	var cols := [Color("060916"), Color("030616"), Color("030616"), Color("020411")]
	for i in 32:
		var a := TAU * i / 32.
		var b := TAU * (i + 1) / 32.
		for j in 3:
			_grad(_point(a, 122, -150 + j * 96), _point(b, 122, -150 + j * 96),
				_point(b, 122, -54 + j * 96), _point(a, 122, -54 + j * 96), cols[j], cols[j + 1])
	for i in 820:
		var a := rng.randf_range(-1.85, 1.85)
		var p := _point(a, 106, rng.randf_range(-27, 67))
		var energy := pow(rng.randf(), 4)
		var r := .040 + .102 * energy
		var side := Vector3(cos(a), 0, sin(a))
		var col := Color("3b527b").lerp(Color("eef9ff"), energy)
		k.tri(p - side * r - Y * r, p + side * r, p + Y * r, col)
		if i % 43 == 0:
			k.disc(p, side * .086, Y * .086, WHITE, 6)
			k.disc(p, side * .24, Y * .021, ICE, 4)
			k.disc(p, side * .021, Y * .20, WHITE, 4)

func _planet(a: float, r: float) -> Vector3:
	return Vector3(-25 + sin(a) * r, -33 + cos(a) * r, -42)

func _limb() -> void:
	# One steep terminator across the glass. The bright rim is very thin against space.
	var stops := [0., 17., 29., 36., 40., 42., 43.2, 43.68, 43.91, 44., 44.16, 44.52, 45.5, 47., 48.7, 51.]
	var tones := ["05132c", "092044", "0d336a", "144f8b", "247fbc", "46afd7", "80daf3",
		"caf6ff", "ffffff", "e6faff", "71d8ff", "2e80cc", "11396f", "081935", "040b1e", "030616"]
	for i in 72:
		var a := -1.45 + i * .045
		var b := a + .045
		for j in stops.size() - 1:
			_grad(_planet(a, stops[j]), _planet(b, stops[j]), _planet(b, stops[j + 1]),
				_planet(a, stops[j + 1]), Color(tones[j]), Color(tones[j + 1]))
	# Clouds follow the curvature of the planet, in broken strokes of unequal depth.
	for i in 195:
		var a := rng.randf_range(-1.16, 1.16)
		k.motion(2,a)
		var start := rng.randf_range(28.0, 43.57)
		var span := rng.randf_range(.016, .18)
		var width := rng.randf_range(.025, .38) * minf(1., (44. - start) * .63)
		var drift := rng.randf_range(-1.7, .6)
		var shade := Color("174478").lerp(Color("b9eafa"), clampf((start - 30.) / 14. + rng.randf_range(-.24, .19), 0., 1.))
		var prev := _planet(a, start)
		var tail := prev
		var z := Z * (.02 + i * .0008)
		for j in range(1, 6):
			var t := j * .2
			var angle := a + t * span
			var r := minf(start + drift * t + width * sin(t * 5.), 43.65)
			var tip := _planet(angle, r)
			var low := _planet(angle, r - width * sin(t * PI) * rng.randf_range(.4, 1.6))
			k.quad(prev + z, tip + z, low + z, tail + z, shade)
			prev = tip
			tail = low
	for i in 24:
		var bearing := rng.randf_range(-1.16, 1.16)
		k.motion(2,bearing)
		var spot := _planet(bearing, rng.randf_range(29, 37.5)) + Z * .3
		for j in 13:
			var p := spot + X * rng.randfn(0., .84) + Y * rng.randfn(0., .32)
			var s := rng.randf_range(.018, .070)
			k.tri(p - X * s, p + X * s, p + Y * s, GOLD.lerp(WHITE, rng.randf()))
	k.motion(0)

func _dock() -> void:
	# Looking through, not along, the axis of the neighbouring docking wheel.
	var center := Vector3(8.9, 4.6, -21.8)
	var axis := Vector3(-.89, .18, .42).normalized()
	var right := Y.cross(axis).normalized()
	var top := axis.cross(right)
	var back := center - axis * .51
	# The inhabited rim and spokes rotate around the fixed transfer drum.
	k.motion(1)
	for i in 48:
		var a := TAU * i / 48.
		var b := TAU * (i + 1) / 48.
		var r := right * cos(a) + top * sin(a)
		var t := top * cos(a) - right * sin(a)
		var frame := Basis(r, t, axis)
		var tone := Color("3a5278").lerp(Color("e0e6df"), .53 + .44 * r.y)
		k.box(center + r * 4.60, Vector3(.48, .593, .94), tone, frame)
		k.box(center + r * 4.58 + axis * .48, Vector3(.22, .61, .04), DARK, frame)
		k.band(center + axis * .51, right * 4.63, top * 4.63, .985, GOLD if i % 6 == 0 else ICE, 2, a + .02, b)
		if i % 6 == 0:
			k.beam(back + r * .62, back + r * 4.5, .17, .17, STEEL)
			k.beam(center + r * .64 + axis, center + r * 4.57, .09, .09, WHITE)
			k.box(center + r * 4.96, Vector3(.31, .70, .66), COPPER, frame)
	k.motion(0)
	var tip := center + axis * 2.6
	k.beam(back - axis, tip, 1.12, 1.12, STEEL)
	for i in 5:
		var p := tip + axis * (.05 - i * .72)
		k.disc(p, right * .92, top * .92, DARK if i == 0 else WHITE, 16)
		k.band(p + axis * .02, right * .90, top * .90, .84, GOLD if i == 0 else STEEL, 16)
	k.beam(back, back + X * 24, .68, .78, STEEL)
	# The radial spokes meet a ridged pressure drum with a dark recessed lock.
	for j in 16:
		var a := TAU * j / 16.
		var b := TAU * (j+1) / 16.
		var u := right * cos(a) + top * sin(a)
		var v := right * cos(b) + top * sin(b)
		var tone := STEEL.lerp(WHITE, clampf(.42 + u.y*.55, 0., .85))
		var f := tip + u * .811
		var g := tip + v * .811
		k.quad(f, g, g - axis*3.8, f - axis*3.8, tone)
		k.quad(f, g, g + axis*.063, f + axis*.063, DARK)
		if j%4 == 0:
			k.beam(f + u*.06, f-axis*3.8+u*.06, .067,.063, COPPER)
	k.band(tip + axis*.083,right*.674,top*.674,.846, SEAL,24)
	k.band(tip + axis*.087,right*.53,top*.53,.936, STEEL,24)
	k.band(tip + axis*.088,right*.416,top*.416,.964, ICE,24)
	k.disc(tip + axis*.083,right*.391,top*.391,SEAL,24)
	for s: float in [-1.,1.]:
		var rail: Vector3 = back + Z*.43 + Y*s*.596
		k.beam(rail,rail + X*5.91,.082,.09, WHITE)
		for j in 3:
			k.beam(rail + X*j*1.92,rail + X*(j*1.92+.96)-Y*s*1.19,.09,.08,STEEL)
	# Radiators face away from the solar cells. The bus terminates in a relay module.
	var cap := back+X*22.92
	k.beam(cap-X*2.7,cap+X*1.54,1.82,1.84,WHITE)
	for x in [-2.68,-1.99,-.91,.27,1.54]:
		k.box(cap+X*x,Vector3(.18,1.94,1.96), STEEL)
	k.box(cap+X*1.77,Vector3(.39,1.44,1.41),COPPER)
	k.box(cap+X*2.17,Vector3(.47,.94,.96),DARK)
	for s: float in [-1.,1.]:
		k.beam(cap + Y*s*1.,cap + Y*s*4.2,.164,.168,WHITE)
		k.motion(4, s*.73)
		k.box(cap + Y*s*4.26, Vector3(.2,.23,.22), GOLD)
		k.motion(0)
		for j in 4:
			k.beam(cap+Y*s*(1.7+.5*j)-X*.88,cap+Y*s*(1.7+.5*j)+X*.88,.09,.07,STEEL)
	k.beam(cap + Z*.84,cap+Z*2.36,.22,.26,STEEL)
	for i in 20:
		var a := TAU * i / 20.
		var b := TAU * (i+1) / 20.
		var m := cap + Z*2.26
		var p := m + X*cos(a)*1.73 + Y*sin(a)*1.73 + Z*.63
		var q := m + X*cos(b)*1.73 + Y*sin(b)*1.73 + Z*.63
		k.tri_colors(p,q,m,WHITE,WHITE,STEEL)
		k.tri_colors(p,q,m-Z*.26,STEEL,STEEL,DARK)
		if i % 5 == 0:
			k.beam(p,m+Z*1.43,.048,.041,WHITE)
	k.box(cap+Z*3.7,Vector3(.27,.25,.22),COPPER)
	for i in 8:
		var q := back + X * (6.6 + 1.84 * i)
		k.box(q, Vector3(1.72, 1.16, 1.28), WHITE if i % 3 else COPPER)
		k.box(q + Z * .67, Vector3(1.5, .53, .075), SEAL)
		for j in 5:
			k.box(q + Z * .72 + X * (j - 2) * .26, Vector3(.15, .10, .03), ICE)
		if i % 3 == 0:
			k.beam(q, q + Y * 3.9, .09, .09, WHITE)
			for s: int in [-1, 1]:
				k.beam(q + X*s*.08 + Y*1.24, q + X*s*2.16 + Y*1.24,.055,.061,STEEL)
				k.beam(q + X*s*.08 + Y*3.88, q + X*s*2.16 + Y*3.88,.055,.061,STEEL)
				k.beam(q + X*s*2.16 + Y*1.24,q + X*s*2.16 + Y*3.88,.052,.06,WHITE)
				for row in 6:
					var tile := q + Y * (1.44 + .44 * row) + X * s * 1.14
					k.quad(tile - X - Y * .20, tile + X - Y * .20, tile + X + Y * .20, tile - X + Y * .20, Color("1d3b73").lerp(Color("3764a1"),row*.185))
					var p: Vector3 = tile + Z*.022
					k.quad(p-X*.014-Y*.2,p+X*.014-Y*.2,p+X*.014+Y*.2,p-X*.014+Y*.2,Color("6389bb"))
			k.beam(q-Y*.55,q-Y*2.02,.147,.16,STEEL)
			for row in 4:
				var t := q - Y*(.94 + .32*row)
				k.box(t,Vector3(3.89,.25,.41), STEEL if row%2 else Color("8091aa"))

func _tug() -> void:
	# Flying around a second berth. All three marks share one rigid transform.
	var c := Vector3(-21.4, 7.9, -19.7)
	k.motion(3)
	k.box(c, Vector3(2.63,.67,.84), STEEL)
	k.box(c + X*1.28, Vector3(.69,.8,.92), WHITE)
	k.box(c + X*1.62, Vector3(.09,.41,.74), SEAL)
	k.box(c + X*1.69, Vector3(.08,.24,.5), ICE)
	for i in 3:
		k.box(c + X*(.49-i*.65), Vector3(.56,.83,.96), WHITE if i != 1 else COPPER)
		k.box(c + X*(.49-i*.65) + Y*.42, Vector3(.32,.05,.46), DARK)
	for side: float in [-1., 1.]:
		var engine := c-X*1.23+Z*side*.53
		k.box(engine, Vector3(.76,.36,.32), DARK)
		k.box(engine-X*.29, Vector3(.21,.42,.38), STEEL)
		k.box(engine-X*.416, Vector3(.05,.27,.27), ICE)
		var boom := c+Y*.14-X*.27
		k.beam(boom,boom+Z*side*2.52,.098,.116,WHITE)
		for j in 4:
			var p := boom + Z*side*(.84+.44*j)
			k.box(p, Vector3(1.72,.052,.402), Color("315a88"))
		k.motion(3, .33 if side > 0 else .61)
		k.box(boom+Z*side*2.54, Vector3(.14,.14,.14), GOLD)
		k.motion(3)
	k.motion(0)

func _strip(a: float, b: float, r: float, y: float, r2: float, y2: float, color: Color, tilt: float = 0.) -> void:
	k.quad(_point(a, r, y, tilt), _point(b, r, y, tilt), _point(b, r2, y2, tilt), _point(a, r2, y2, tilt), color)

func _gallery() -> void:
	for i in 36:
		var a := deg_to_rad(-98. + 5.5 * i)
		var b := a + deg_to_rad(5.5)
		var c := Color("1c3046").lerp(Color("355775"), .5 - .48 * sin(a))
		# The inlays and panel seams are shared edges in the deck, never decals over it.
		var inset := c.lerp(DARK, .42)
		k.tri(PIVOT, _point(a, 1.15, 0), _point(b, 1.15, 0), DARK)
		_grad(_point(a, 1.15, 0), _point(b, 1.15, 0), _point(b, 4.53, 0), _point(a, 4.53, 0), DARK, inset)
		_strip(a, b, 4.53, 0., 4.63, 0., SEAL)
		_strip(a, b, 4.63, 0., 4.68, 0., STEEL)
		var p := _point(a, 4.68, 0)
		var q := _point(b, 4.68, 0)
		var u := _point(a, 6.31, 0)
		var v := _point(b, 6.31, 0)
		k.quad(p, p.lerp(q, .042), u.lerp(v, .042), u, SEAL)
		_grad(p.lerp(q, .042), q, v, u.lerp(v, .042), inset, c)
		_strip(a, b, 6.31, 0., 6.45, 0., SEAL)
		_strip(a, b, 6.45, 0., 6.55, .016, Color("68bcdb") if i % 5 else GOLD)
		_strip(a, b, 6.55, .016, 6.64, 0., SEAL)
		_strip(a, b, 6.64, 0., 7.62, 0., c.darkened(.26))
		_strip(a, b, 7.62, 0., 7.85, .22, STEEL)
		_strip(a, b, 7.85, .22, 7.92, .33, SEAL)
		_strip(a, b, 7.92, .33, 8.20, .34, WHITE)
		_strip(a, b, 8.20, .34, 8.22, .14, DARK)
		# A single swept roof, with one side reaching down to the service console.
		var apex := PIVOT + Y * (4.88 - .19 * PIVOT.x)
		k.tri(apex, _point(a, 7.65, 4.88, .19), _point(b, 7.65, 4.88, .19), DARK)
		_strip(a, b, 6.1, 4.83, 6.41, 4.55, STEEL, .19)
		_strip(a, b, 6.41, 4.55, 7.32, 4.55, SEAL, .19)
		_strip(a, b - .002, 6.48, 4.54, 7.11, 4.54, c, .19)
		_strip(a, b - .005, 6.46, 4.52, 6.53, 4.52, ICE, .19)
		_strip(a, b, 7.31, 4.55, 7.64, 4.25, WHITE, .19)
		_strip(a, b, 7.64, 4.25, 8.10, 4.25, STEEL, .19)
		_strip(a, b, 8.10, 4.25, 8.10, 4.98, SEAL, .19)
	for deg in [-90., -60., -28., 46., 70., 92.]:
		var a := deg_to_rad(deg)
		var base := _point(a, 7.87, .19)
		var neck := _point(a + .07, 7.90, 3.74, .19)
		var head := _point(a + .105, 7.40, 4.53, .19)
		var foot := _point(a - .025, 7.12, -.13)
		k.beam(base, neck, .26, .27, SEAL)
		k.beam(foot, base.lerp(neck, .23), .42, .38, STEEL)
		k.beam(neck, head, .45, .42, STEEL)
		var inward := Vector3(-sin(a), 0, cos(a))
		k.beam(base + inward * .15, neck + inward * .15, .13, .13, WHITE)
		k.beam(base.lerp(neck, .31) + inward * .23, base.lerp(neck, .46) + inward * .23, .056, .056, COPPER)

func _instruments() -> void:
	# Starboard arboretum. The top preserves the planter and jug's 1.13 m shelf.
	k.box(Vector3(4.39, .55, -3.21), Vector3(.65, 1.06, 1.59), DARK)
	k.box(Vector3(4.16, 1.07, -3.24), Vector3(1.01, .12, 1.71), WHITE)
	k.box(Vector3(4.16, .966, -3.24), Vector3(.97, .05, 1.64), ICE)
	for i in 9:
		k.box(Vector3(4.05, .56, -3.91 + .17 * i), Vector3(.09, .70, .046), STEEL)
	var pot := Vector3(4.05, 1.13, -3.64)
	for i in 16:
		var a := TAU * i / 16.
		var b := a + TAU / 16.
		var r := X * cos(a) + Z * sin(a)
		var t := X * cos(b) + Z * sin(b)
		k.quad(pot + r * .149, pot + t * .149, pot + t * .226 + Y * .39, pot + r * .226 + Y * .39, Color("442937").lerp(Color("ba724d"), .5 - .46 * cos(a)))
		var h := pot + Y * .37
		var leaf := h + r * rng.randf_range(.10, .46) + Y * rng.randf_range(.15, .62)
		var mid := h.lerp(leaf, .6) + Y * .10
		var green := Color("15505b").lerp(Color("5c9d88"), rng.randf())
		k.tri_colors(h, mid - t * .10, leaf, DARK, green, green.lightened(.13))
		k.tri_colors(h, leaf, mid + t * .08, DARK, green.lightened(.13), green.darkened(.32))
	k.disc(pot + Y * .39, X * .226, Z * .226, DARK, 16)
	for side: int in [-1, 1]:
		var p := Vector3(-3.57, .77, -2.23) if side < 0 else Vector3(3.52, .77, -1.02)
		var normal := Vector3(-side * .72, 0, .69).normalized()
		var right := Y.cross(normal)
		var base := Basis(right, Y, normal)
		var tilted := base * Basis(X, .40)
		k.box(p - Y * .42, Vector3(1.65, .72, .50), DARK, base)
		k.box(p - Y * .25 + normal * .25, Vector3(1.53, .036, .04), COPPER, base)
		k.box(p, Vector3(1.86, .095, .70), STEEL, tilted)
		var q := p + tilted.y * .055
		k.box(q, Vector3(1.73, .022, .61), SEAL, tilted)
		var origin := q + tilted.y * .017 - right * .40
		for j in 4:
			var s := .061 * (j + 1)
			k.band(origin, right * s, tilted.z * s, .94, ICE if j % 2 else GOLD, 26, j * .68, j * .68 + 5.43)
		for j in 19:
			var d := q + right * (.015 + j * .041) + tilted.y * .018 + tilted.z * .16
			k.beam(d, d - tilted.z * rng.randf_range(.05, .37), .014, .014, GOLD if j % 4 == 0 else ICE)
		for j in 7:
			k.box(q + tilted.y * .025 + right * (.042 + j * .12) + tilted.z * .237, Vector3(.095, .025, .035), WHITE, tilted)

func _bulkhead() -> void:
	k.box(Vector3(-1.2, -.10, 2.83), Vector3(17.4, .19, 1.7), DARK)
	k.box(Vector3(-1.2, 3.2, 3.42), Vector3(17.4, 6.4, .2), DARK)
	k.box(Vector3(-1.2, 6.4, 2.8), Vector3(17.4, .22, 2.0), DARK)
	for side: int in [-1, 1]:
		for j in 6:
			var x := -1.2 + side * (1.84 + j * 1.19)
			k.box(Vector3(x, 1.8, 3.24), Vector3(1.16, 3.5, .16), STEEL)
			k.box(Vector3(x, 2.40, 3.15), Vector3(1.15, .22, .04), SEAL)
			k.box(Vector3(x, 2.45, 3.11), Vector3(.93, .04, .02), ICE)
		k.box(Vector3(side * 1.12, .48, 1.93), Vector3(.20, .54, .93), STEEL)
		k.box(Vector3(side * 1.12, .76, 1.93), Vector3(.21, .064, .92), COPPER)
	k.box(Vector3(0, .25, 1.93), Vector3(2.27, .36, .97), DARK)
	for i in 3:
		var x := .67 * (i - 1)
		k.box(Vector3(x, .42, 1.87), Vector3(.65, .12, .75), STEEL)
		k.box(Vector3(x, .90, 2.34), Vector3(.65, 1., .20), STEEL, Basis(X, .13))
		k.box(Vector3(x, 1.31, 2.28), Vector3(.57, .15, .14), COPPER)
