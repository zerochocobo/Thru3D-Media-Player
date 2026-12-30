extends Node3D
## New Year's Eve on a terrace in Oia, above the caldera. Metres; the floor under the seat is the origin,
## the picture hangs over the bay towards -z. Unlit throughout: tools/aegean_terrace bakes the light.
const Assets := preload("res://environments/aegean_terrace/assets.gd")
const FOLDER := "res://environments/aegean_terrace/"
const Ferry := preload("res://environments/aegean_terrace/ferry.gd")
const Street := preload("res://environments/aegean_terrace/street.gd")
const EYE := Vector3(0, 1.2, 0)
const SCREEN := Vector3(0, 2.06, -9.5)
const SIZE := Vector2(6.6, 3.7125)
## As tools/aegean_terrace/layers_plan.py: bearing from the screen, highest elevation, width, height.
const WINDOWS := {&"far": Vector4(-102, 5.5, 180, 13.5), &"town": Vector4(-102, 9, 180, 57), &"water": Vector4(-120, .4, 240, 60.4)}
## The roofs next door: yaw from, to, elevation from, pixels per degree and place on their sheet (ROOFS in pack.py).
const ROOFS := [[-18., 80., 5.2, 26., 0, 0], [80., 123.5, 12., 16., 0, 0], [-102., -83.5, -1., 14., 2286, 960], [123.5, 148., 10., 16., 0, 448]]
const SHEET := Vector2(2548, 1708)
## Middle bearings of the three pieces the town is cut into (tools/aegean_terrace/pack.py).
const FACING := [-72., -12., 48.]
const HOMES := Vector2i(290, 142)
## The evening deepens while a film plays, and comes back afterwards.
const EVENING := 1.
const FILM_EVENING := .30
const FILM_LAMPS := .42
const POOL := Vector4(-4.10, -1.22, 1.80, 3.36)  # x from, to; forward from, to
const POOL_LEVEL := .372
## Seconds for the film to appear in the pool or go from it.
const SURFACE := .3
const FALL := 20.
const RETURN := 5.
## Kind, from, to (metres right and ahead), speed, size, hull, head start, drawn before or after the islands, wake.
const FLEET := [[0, Vector2(-3600, 2500), Vector2(1500, 1450), 8., Vector2(118, 46), Vector3(.30, .29, .32), 370., 5, Vector3(120, 620, 18)],
	[0, Vector2(-5200, 7200), Vector2(3000, 7600), 9., Vector2(130, 50), Vector3(.28, .28, .32), 480., -10, Vector3(120, 700, 18)],
	[1, Vector2(-1500, 1500), Vector2(900, 900), 3.1, Vector2(16, 44), Vector3(.34, .33, .35), 330., 5, Vector3(26, 130, 6)],
	[1, Vector2(-1900, 1150), Vector2(700, 1100), 2.6, Vector2(15, 41), Vector3(.30, .29, .31), 210., 6, Vector3(24, 110, 6)],
	[2, Vector2(-900, 1000), Vector2(150, 640), 3.6, Vector2(9, 12), Vector3(.10, .13, .20), 160., 6, Vector3(34, 210, 3)],
	[3, Vector2(-56, 446), Vector2(-55, 446), 0., Vector2(20, 46), Vector3(.46, .46, .48), 0., 6, null], [3, Vector2(-69, 394), Vector2(-68, 394), 0., Vector2(13, 38), Vector3(.47, .47, .50), 0., 6, null],
	[3, Vector2(-62, 655), Vector2(-61, 655), 0., Vector2(15, 42), Vector3(.45, .45, .46), 0., 6, null], [3, Vector2(152, 1432), Vector2(151, 1432), 0., Vector2(16, 44), Vector3(.48, .47, .49), 0., 5, null]]
## Right, up, back; size.
const FLAMES := [[Vector3(1.58, .555, -1.22), 1.], [Vector3(-1.02, .515, -3.17), 1.], [Vector3(-4.72, .635, -1.35), 1.], [Vector3(.96, 1.228, 2.51), .8]]
const SEA_LEVEL := 1.2 - 132.5
## Clear and soft-edged things are drawn in the order given here, all of them before any menu, subtitle or cutout person.
const BEHIND_MENUS := -60

var clock := 0.
## The evening goes on; apart from that the lamps turn down, for a film.
var darken := false
var hushed := false
## The viewer asked for another hour and waits to see it; a film's own dusk takes its time.
var at_once := false
var _low := false
var _assets: Assets
var _lit: Array[ShaderMaterial] = []
var _burning: Array[ShaderMaterial] = []
var _timed: Array[ShaderMaterial] = []
## Walls, floor, plants: what the film throws its light on. The pool shows the picture itself.
var _screenlit: Array[ShaderMaterial] = []
var _walls_lit := false
var _cars: MultiMesh
var _plane: MultiMesh
var _ships := []
var _homes: Image
var _table: ImageTexture
var _next_home := 0
var _table_changed := false
var _since_table := 0
var _playing := false
var _left := EVENING
var _hush := 0.
var _shown := Vector2.ONE * -1.
var _water: ShaderMaterial
var _film: Image
var _films: Array[ImageTexture] = [ImageTexture.new(), ImageTexture.new()]
var _film_since := 0.
var _film_gap := .1
var _film_turn := 1.
var _film_shown := 0.

func setup(low_end := false, assets: Assets = null) -> void:
	# Art reviews build the terrace directly; the player always finishes its threaded request first.
	_assets = assets if assets else load(Assets.PATH) as Assets
	_low = low_end
	var p := _assets.pictures
	_people()
	var stone := _material("terrace", {"dusk_tex": p.terrace_dusk, "lamp_tex": p.terrace_lamps, "film_tex": p.terrace_film, "grain": p.grain}, [_burning, _screenlit])
	var leaves := _material("threads", {}, [_burning, _screenlit, _timed])
	for key: StringName in _assets.shapes:
		var name := String(key)
		if name.begins_with("terrace"): _place(name, _assets.shapes[key], stone)
		elif name.begins_with("corner"):
			var r: Array = ROOFS[name.to_int()]
			var roof := _material("corner", {"dusk_tex": p.corner_dusk, "lamp_tex": p.corner_lamps, "homes": _table, "window": Vector4(r[0], r[2], SHEET.x / r[3], SHEET.y / r[3]),
				"corner_at": Vector2(r[4], r[5]) / SHEET, "yaw_end": r[1], "facing": deg_to_rad((r[0] + r[1]) / 2)})
			_place(name, _assets.shapes[key], roof)
		elif name == "wires" or (name.begins_with("plants") and name.contains("low") == _low): _place(name, _assets.shapes[key], leaves)
	var pool := PlaneMesh.new()
	pool.size = Vector2(2.96, 1.68)
	pool.center_offset = Vector3(-2.66, POOL_LEVEL, -2.62)
	_water = _material("pool_low" if _low else "pool", {"dome": p.dome, "waves": p.waves, "web": p.pool_net, "rim": POOL, "screen_at": SCREEN, "screen_size": SIZE}, [_timed])
	_place("pool", pool, _water)
	# What lies far off is drawn after the terrace, which hides much of it.
	_place("sea", _assets.shapes[&"sea"], _material("sea_low" if _low else "sea", {"dome": p.dome, "waves": p.waves, "water_sky": p.water_sky, "water_glow": p.water_glow, "window": WINDOWS.water}, [_timed]), 20)
	_place("dome", _assets.shapes[&"dome"], _material("dome", {"dome": p.dome}), 21)
	_place("stars", _assets.shapes[&"stars"], _material("stars", {}, [_timed]), -20)
	for layer: StringName in [&"far", &"town"]:
		for k in 3:
			var piece := StringName("%s_%d" % [layer, k])
			if not _assets.shapes.has(piece): continue
			_place(piece, _assets.shapes[piece], _material("layer", {"dusk_tex": p[layer + "_dusk"], "lamp_tex": p[layer + "_lamps"], "homes": _table, "window": WINDOWS[layer], "facing": deg_to_rad(FACING[k]), "first_row": 114. if layer == &"far" else 0.}), 0 if layer == &"far" else 10)
	# What the terrace walls hide from the seat was never baked. Whoever leans out finds the neighbours there.
	_streets()
	_moving()
	_place("glass", _assets.shapes[&"glass"], _material("glass", {"dome": p.dome}), 30)
	_flames()
	_apply()

func _material(shader: String, values := {}, groups := []) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(FOLDER + shader + ".gdshader")
	for k in values: m.set_shader_parameter(k, values[k])
	_lit.append(m)
	for g: Array in groups: g.append(m)
	return m

func _place(name: String, shape: Mesh, m: ShaderMaterial, order := 0) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = name
	node.mesh = shape
	node.material_override = m
	m.render_priority = BEHIND_MENUS + order
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node

func _cards(name: String, count: int, shader: String, values: Dictionary, order: int, groups := []) -> MultiMesh:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_colors = true
	many.use_custom_data = true
	many.mesh = QuadMesh.new()
	many.mesh.size = Vector2.ONE
	many.instance_count = count
	_many(name, many, _material(shader, values, groups), order)
	return many

func _many(name: String, many: MultiMesh, m: ShaderMaterial, order: int) -> void:
	var node := MultiMeshInstance3D.new()
	node.name = name
	node.multimesh = many
	node.material_override = m
	m.render_priority = BEHIND_MENUS + order
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)

func _flames() -> void:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_custom_data = true
	many.mesh = QuadMesh.new()
	many.mesh.size = Vector2(.09, .09)
	many.mesh.center_offset = Vector3(0, .015, 0)
	many.instance_count = FLAMES.size()
	for i in FLAMES.size():
		many.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ONE * FLAMES[i][1]), FLAMES[i][0]))
		many.set_instance_custom_data(i, Color(i * 3.7, 0, 0))
	_many("flames", many, _material("flame", {}, [_timed]), 31)

## The table of homes: red and green say which windows of each patch of the town are lit.
func _people() -> void:
	_homes = Image.create_empty(HOMES.x, HOMES.y, false, Image.FORMAT_RG8)
	for i in _assets.life.homes.size(): _visit(i)
	_table = ImageTexture.create_from_image(_homes)
	_table_changed = false

func _visit(i: int) -> void:
	var hours: PackedFloat32Array = _assets.life.hours
	var home: int = _assets.life.homes[i]
	var on := fposmod(clock * hours[i * 3] + hours[i * 3 + 1], 1.) < hours[i * 3 + 2]
	var at := Vector2i((home >> 1) % HOMES.x, (home >> 1) / HOMES.x)
	var now := _homes.get_pixelv(at)
	var was := now.g > .5 if home & 1 else now.r > .5
	if was == on: return
	if home & 1: now.g = float(on)
	else: now.r = float(on)
	_homes.set_pixelv(at, now)
	_table_changed = true

func _streets() -> void:
	var paint := _material("street", {"grain": _assets.pictures.grain})
	# To the left they also stand before the end of the baked islands.
	var left := Street.new()
	left.block(Vector3(2.2, 0, 0), Vector3(7.2, 12., 5.), [Vector2(-1.7, -2.9), Vector2(1.6, -2.9)])
	left.vault(Vector3(-3.6, .75, -1.6), Vector3(5.2, 12., 7.), 1.7, Vector2(0, -2.6))
	left.chimney(Vector3(3.9, .55, -1.4), 1.3)
	_street("street_left", left.commit(), paint, -109., 25., 2.62, 12.)
	# To the right, further back, the row below the houses that were baked.
	var rear := Street.new(-17.)
	rear.block(Vector3(0, 0, 0), Vector3(9., 17., 7.), [Vector2(-2.6, -3.2), Vector2(.3, -3.2), Vector2(3., -3.2)])
	rear.vault(Vector3(-7.4, .5, .4), Vector3(5.8, 17., 7.), 1.9, Vector2(0, -3.1))
	rear.vault(Vector3(7.4, .1, .4), Vector3(5.8, 17., 7.), 1.9, Vector2(0, -3.1))
	rear.chimney(Vector3(1.9, .6, -1.), 1.4)
	_street("street_rear", rear.commit(), paint, 132., 48., 2.15, -6.)

func _street(label: String, houses: Mesh, paint: ShaderMaterial, bearing: float, distance: float, top: float, turned: float) -> void:
	var row := _place(label, houses, paint)
	row.rotation.y = deg_to_rad(-bearing + turned)
	row.position = Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(-bearing)) * distance
	row.position.y = top

func _moving() -> void:
	var lamps: PackedFloat32Array = _assets.life.glints
	var shines := _cards("glints", lamps.size() / 7, "glint", {"gain": .16, "homes": _table}, 15, [_timed])
	for i in shines.instance_count:
		var k := i * 7
		shines.set_instance_transform(i, Transform3D(Basis(), Vector3(lamps[k], lamps[k + 1], lamps[k + 2])))
		shines.set_instance_custom_data(i, Color(lamps[k + 3], lamps[k + 4], lamps[k + 5], lamps[k + 6]))
		shines.set_instance_color(i, Color(1., .60, .27))
	_cars = _cards("cars", mini(_assets.life.routes.size() * 3, 24), "glint", {"gain": .9, "homes": _table}, 14, [_timed])
	var ferry: ArrayMesh = Ferry.new().build()
	for s: Array in FLEET:
		var way: Vector2 = s[2] - s[1]
		var node: MeshInstance3D
		var mirror: MeshInstance3D = null
		if s[0] == 0:
			node = _place("ferry", ferry, _material("ferry", {"paint": s[5] / .30}), s[7])
			node.scale.x = s[4].x / ferry.get_aabb().size.x
			node.rotation.y = atan2(way.y, way.x)
			# What the water gives back of her: drawn after the wake she leaves and before the ship herself.
			var under := QuadMesh.new()
			under.size = Vector2(s[4].x, 34.)
			under.center_offset = Vector3(0, -17., 0)
			under.subdivide_depth = 5
			mirror = _place("ferry_mirror", under, _material("ferry_mirror", {"size": under.size, "paint": s[5] / .30}, [_timed]), s[7] - 1)
		else:
			var card := QuadMesh.new()
			card.size = s[4]
			# A row of corners at the waterline: what is under it takes the depth of the sea.
			card.subdivide_depth = 1
			node = _place("ship", card, _material("ship", {"kind": s[0], "size": s[4], "hull": s[5], "bow": signf(way.x)}, [_timed]), s[7])
		var wake: MeshInstance3D = null
		if s[8]:
			var strip := PlaneMesh.new()
			# Subdivide the long trail before compressing its depth, otherwise
			# its middle goes under the sea between the four distant vertices.
			strip.subdivide_depth = 19 if s[0] == 0 else 3
			strip.subdivide_width = 3
			strip.size = Vector2(s[8].x, s[8].y)
			strip.center_offset = Vector3(0, 0, s[8].y * .5 + s[4].x * (.46 if s[0] == 0 else .42))
			wake = _place("wake", strip, _material("wake", {"size": strip.size, "beam": s[8].z, "strength": .8 if s[0] == 0 else .6}, [_timed]), s[7] - 1)
			wake.rotation.y = atan2(-way.x, way.y)
		_ships.append([node, s[1], way, s[3] / way.length(), s[6], wake, mirror])
	# Place the feet by the actual roof silhouettes, not the centre of the cloth.
	# Draw between sea and town so the parapets occlude the lower pole in both eyes.
	_flag(31.64, 298., -1.32, .7)
	_flag(39.45, 206., .20, 2.1)
	_plane = _cards("plane", 2, "glint", {"gain": 1.4, "homes": _table}, -5, [_timed])

func _flag(bearing: float, distance: float, roof: float, phase: float) -> void:
	var azimuth := deg_to_rad(bearing)
	var foot := EYE + Vector3(sin(azimuth), tan(deg_to_rad(roof)), -cos(azimuth)) * distance
	var pole := CylinderMesh.new()
	pole.bottom_radius = .067
	pole.top_radius = .042
	pole.height = 4.6
	pole.radial_segments = 8
	pole.rings = 0
	var mast := _place("pole", pole, _material("flag", {"pole": true}), 8)
	mast.position = foot + Vector3.UP * 1.15
	var fabric := PlaneMesh.new()
	fabric.orientation = PlaneMesh.FACE_Z
	fabric.size = Vector2(1.56, 1.04)
	fabric.subdivide_width = 19
	fabric.subdivide_depth = 5
	fabric.center_offset = Vector3(fabric.size.x * .5, 0., 0.)
	var flag := _place("flag", fabric, _material("flag", {"phase": phase}, [_timed]), 9)
	flag.position = foot + Vector3.UP * 2.78
	flag.rotation.y = deg_to_rad(-14.)
	flag.extra_cull_margin = .6

## Colour of the film's left, middle and right, already as strong as the picture is lit.
## [strength] is how much of it the viewer wants on the walls; the pool shows the picture itself, see reflect().
func light(left: Color, centre: Color, right: Color, strength := 1.) -> void:
	# The bake used a white picture of one; a film at full white glows about as much as the lamps do.
	for m in _screenlit: _throw(m, left, centre, right, 2.2 * strength)
	_light_walls(strength > 0.)

func _throw(m: ShaderMaterial, left: Color, centre: Color, right: Color, gain: float) -> void:
	m.set_shader_parameter("film_left", Vector3(left.r, left.g, left.b) * gain)
	m.set_shader_parameter("film_centre", Vector3(centre.r, centre.g, centre.b) * gain)
	m.set_shader_parameter("film_right", Vector3(right.r, right.g, right.b) * gain)

## Walls that get nothing do not look the film up either.
func _light_walls(wanted: bool) -> void:
	_walls_lit = wanted
	for m in _screenlit: m.set_shader_parameter("film_on", _playing and wanted)

## Where the picture hangs, for the pool mirrors it, and [part] of the film on it: from x, y; width, height, less than
## nothing when turned about. From the seat the pool only mirrors what is low over the water, and beyond it. A picture
## that hangs higher or nearer would leave it empty, so it is mirrored from behind the pool, just as large to the eye,
## and lower: the image follows it up a little way and stays.
func picture(centre: Vector3, axes: Basis, size: Vector2, part: Vector4) -> void:
	var away := Vector2(centre.x - EYE.x, centre.z - EYE.z)
	var bearing := clampf(atan2(-away.x, -away.y), atan2(-POOL.y, POOL.w), atan2(-POOL.x, POOL.z))
	var edge := minf(-POOL.x / sin(bearing), POOL.w / cos(bearing))
	var half := (absf(axes.x.y) * size.x + absf(axes.y.y) * size.y) * .5
	var back := lerpf(1., maxf(1., (edge + .2) / maxf(away.length(), .3)), clampf((centre.y - half - POOL_LEVEL) / .3, 0., 1.))
	centre = EYE + (centre - EYE) * back
	size *= back
	half *= back
	var lowest := POOL_LEVEL + maxf(0., away.length() * back - edge) * (EYE.y - POOL_LEVEL) / edge
	var above := centre.y - half - lowest
	if above > 0.: centre.y -= above - .12 * (1. - exp(-above / .4))
	_water.set_shader_parameter("screen_at", centre)
	_water.set_shader_parameter("screen_x", axes.x)
	_water.set_shader_parameter("screen_y", axes.y)
	_water.set_shader_parameter("screen_z", axes.z)
	_water.set_shader_parameter("screen_size", size)
	_water.set_shader_parameter("film_part", part)

func mirror(on: bool) -> void:
	_water.set_shader_parameter("mirror", on)

## The film as it is now, however small, for the pool; null when it has none to show.
func reflect(image: Image) -> void:
	if image == _film: return
	var first := _film == null
	_film = image
	if not image: return
	_film_gap = clampf(clock - _film_since, .02, .3)
	_film_since = clock
	_films.reverse()
	for texture: ImageTexture in _films if first and _film_shown <= 0. else [_films[1]]:
		if texture.get_size() == Vector2(image.get_size()) and texture.get_format() == image.get_format(): texture.update(image)
		else: texture.set_image(image)
	_film_turn = 0.
	_water.set_shader_parameter("film_was", _films[0])
	_water.set_shader_parameter("film_now", _films[1])
	_water.set_shader_parameter("film_turn", 0.)

func _ripple(delta: float) -> void:
	if _film_turn < 1.:
		_film_turn = minf(1., _film_turn + delta / _film_gap)
		_water.set_shader_parameter("film_turn", _film_turn)
	var wanted := float(_film != null)
	if _film_shown == wanted: return
	_film_shown = move_toward(_film_shown, wanted, delta / SURFACE)
	_water.set_shader_parameter("film_shown", _film_shown)

## Whether there is a picture to light the walls. True when that changed.
func film(occupied: bool) -> bool:
	if occupied == _playing: return false
	_playing = occupied
	_light_walls(_walls_lit)
	return true

func advance(delta: float) -> void:
	clock += delta
	_left = move_toward(_left, FILM_EVENING if darken else EVENING, delta * (EVENING - FILM_EVENING) / (FALL if darken and not at_once else RETURN))
	_hush = move_toward(_hush, float(hushed), delta / (FALL if hushed and not at_once else RETURN))
	_apply()
	for m in _timed: m.set_shader_parameter("clock", clock)
	var flicker := .90 + .07 * sin(clock * 9.1 + sin(clock * 3.3) * 2.) + .05 * sin(clock * 17.3 + 1.) * sin(clock * 1.9)
	for m in _burning: m.set_shader_parameter("flicker", flicker)
	# Everybody's lamps are looked at once every two seconds, a few homes a frame.
	var homes: int = _assets.life.homes.size()
	for i in ceili(homes * minf(delta, .1) * .5):
		_visit(_next_home)
		_next_home = (_next_home + 1) % homes
	_since_table += 1
	if _table_changed and _since_table > 8:
		_table.update(_homes)
		_table_changed = false
		_since_table = 0
	_ripple(delta)
	_drive()
	_sail()

## Go straight to the hour that was asked for.
func settle() -> void:
	_left = FILM_EVENING if darken else EVENING
	_hush = float(hushed)
	_apply()

## How much of the sky's light is left, 1 to .3, and how far the lamps are down.
func _apply() -> void:
	var left := _left
	# A twenty-second dusk needs no new light every frame: each step is finer than a shade of the display.
	var now := Vector2(_left, _hush * .7)
	var step := (now - _shown).abs()
	var arrived := is_equal_approx(_left, FILM_EVENING if darken else EVENING) and is_equal_approx(_hush, float(hushed))
	if now == _shown or maxf(step.x, step.y) < .002 and not arrived: return
	_shown = now
	# As the sky goes, it goes blue; the eye opens as it gets dark, though never all the way.
	var sky := Vector3(pow(left, 1.25), pow(left, 1.1), pow(left, .92))
	var open := .62 * pow(left, -.30) * lerpf(1., .72, _hush)
	var lamps := lerpf(1., FILM_LAMPS, _hush)
	for m in _lit:
		m.set_shader_parameter("dusk", sky)
		m.set_shader_parameter("exposure", open)
		m.set_shader_parameter("lamps", lamps)

func _drive() -> void:
	var routes: Array[PackedVector3Array] = _assets.life.routes
	for i in _cars.instance_count:
		var way := routes[i % routes.size()]
		var span := (way.size() - 1) * 25.
		var speed := 13. + 5. * fposmod(i * .37, 1.)
		var back := i % 2 == 1
		var s := fposmod(clock * speed + i * 911., span + 700.)
		if s >= span:
			_cars.set_instance_color(i, Color.BLACK)
			_cars.set_instance_custom_data(i, Color(0, 0, 0, 0))
			continue
		s = clampf(span - s if back else s, 0., span - .01) / 25.
		var k := int(s)
		var p := way[k].lerp(way[k + 1], s - k)
		# Headlamps when it comes this way, tail lamps when it leaves.
		var towards := (way[k + 1] - way[k]).normalized().dot((EYE - p).normalized()) * (-1. if back else 1.)
		_cars.set_instance_transform(i, Transform3D(Basis(), p))
		_cars.set_instance_custom_data(i, Color(0, 0, 0, .20 if towards > -.2 else .12))
		_cars.set_instance_color(i, Color(1., .86, .66) * (1. + 2.2 * maxf(towards, 0.)) if towards > -.2 else Color(.9, .06, .02))

func _sail() -> void:
	for s: Array in _ships:
		var p: Vector2 = s[1] + s[2] * fposmod((clock + s[4]) * s[3], 1.)
		var node: MeshInstance3D = s[0]
		node.position = Vector3(p.x, SEA_LEVEL - p.length_squared() / (2. * 6.371e6 * 7. / 6.), -p.y)
		if node.mesh is QuadMesh: node.rotation.y = atan2(-p.x, p.y)
		if s[5]: s[5].position = node.position + Vector3.UP * (1.2 if node.mesh is ArrayMesh else .4)
		if s[6]: s[6].position = node.position
	# Every seven minutes a flight comes down to the airport on the far side.
	var f := fposmod(clock + 330., 420.) / 170.
	var where := Vector3(-3500., 1500., -15000.).lerp(Vector3(-13500., 60., -7600.), f)
	for i in 2:
		_plane.set_instance_transform(i, Transform3D(Basis(), where + Vector3(0, -30. * i, 0)))
		_plane.set_instance_custom_data(i, Color(0, 0, 0, 0. if f > 1. else (.16 if i == 0 else .10)))
		_plane.set_instance_color(i, Color.BLACK if f > 1. else (Color(1., .92, .80) if i == 0 else Color(1., .08, .05) * float(fposmod(clock, 1.2) < .12) * 1.5))
