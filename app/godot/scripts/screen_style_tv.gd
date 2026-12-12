extends Node3D
## Like cinema_screen_border.gd, build in the screen's own XY plane. One unit is a
## picture height. Only the aspect changes the cut-out. The parent handles pose and scale.
## The cabinet and even its knobs stay behind the face so they cannot clip the image
## at oblique viewing angles. The back is one-sided, away from the video layer's hole.

const FINISH := preload("res://shaders/screen_style_tv.gdshader")
const WOOD_FINISH := preload("res://shaders/screen_style_walnut.gdshader")
const TYPES := ["modern", "silver", "wood", "retro"]
const INK := Color("111319")
const RUBBER := Color("252730")
const CHROME := Color("bcc2c8")
enum { PAINT, METAL, WALNUT, GRILLE, TUNER, DIAL, KNURL, CHAMPAGNE, BAKELITE, LAMP, VENTS }

var _body := MeshInstance3D.new()
var _kind := ""
var _stand := ""
var _aspect := 0.0

func _init() -> void:
	_body.name = "Cabinet"
	_body.visible = false
	_body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var material := ShaderMaterial.new()
	material.shader = FINISH
	_body.material_override = material
	add_child(_body)

func configure(kind: String, aspect: float, stand: String) -> void:
	_body.visible = kind in TYPES and is_finite(aspect) and aspect > 0.0
	if not _body.visible: return
	if kind == _kind and is_equal_approx(_aspect, aspect) and stand == _stand: return
	if (kind == "wood") != (_kind == "wood"):
		var material := ShaderMaterial.new()
		material.shader = WOOD_FINISH if kind == "wood" else FINISH
		if kind == "wood":
			material.set_shader_parameter("veneer", load("res://environments/grand_cinema/cinema_wood_walnut.jpg"))
			material.set_shader_parameter("markings", load("res://assets/screen_styles/walnut_tuner.png"))
		_body.material_override = material
	_kind = kind
	_stand = stand
	_aspect = aspect
	if kind == "wood":
		_body.material_override.set_shader_parameter("half_width", aspect * .5)
		_body.mesh = Walnut.new().build(kind, aspect, stand)
	else:
		_body.mesh = Cabinet.new().build(kind, aspect, stand)

func rear_z() -> float:
	return _body.mesh.get_aabb().position.z if _body.visible else 0.0

## A single indexed surface per television, including trim, speaker, switches and stand.
## Contours are counterclockwise. Joining them from the aperture out, then backwards
## and finally in, gives the clockwise front faces used by Godot.
class Cabinet:
	var vertices := PackedVector3Array()
	var colours := PackedColorArray()
	var indices := PackedInt32Array()
	var normals := PackedVector3Array()
	var finish_scale := 3.0

	func build(kind: String, aspect: float, stand: String) -> ArrayMesh:
		var picture := Vector2(aspect * .5, .5)
		var margin: float = {"modern":.016, "silver":.05, "retro":.09}[kind]
		var chin: float = {"modern":.018, "silver":.055, "retro":.114}[kind]
		var depth: float = {"modern":.042, "silver":.09, "retro":.38}[kind]
		var trim: Color = {"modern":Color("32363d"), "silver":CHROME, "retro":Color("37393c")}[kind]
		var finish := PAINT if kind == "retro" else METAL
		var radius := margin * .48
		var bevel := margin * .18
		var centre := Vector2(0.0, -chin * .5)
		var half := picture + Vector2.ONE * margin + centre.abs()
		var lip := _loop(Vector2.ZERO, picture, 0, 0)
		var gasket := _loop(Vector2.ZERO, picture + Vector2.ONE * margin * .32, radius * .47, -.002)
		var edge := _loop(Vector2.ZERO, picture + Vector2.ONE * margin * .50, radius * .74, -.014)
		var rim := _loop(centre, half - Vector2.ONE * bevel, radius - bevel, -.014)
		var shell := _loop(centre, half, radius, -.014 - bevel)
		var back := _loop(centre, half, radius, -depth)
		_join(lip, gasket, INK)
		_join(gasket, edge, RUBBER if kind != "silver" else Color("70777f"), METAL)
		_join(edge, rim, trim, finish)
		_join(rim, shell, trim.lightened(.12), finish)
		_join(shell, back, trim.darkened(.1), finish)
		_rear(centre, half, depth, back, kind == "retro")
		match kind:
			"modern":
				_plate(Vector2(0,-.524), Vector2(.085,.016), -.005, -.019, INK)
				_plate(Vector2(0,-.524), Vector2(.022,.004), -.003, -.006, Color("98eee9"))
			"silver":
				for side in [-1,1]:
					_plate(Vector2(side * half.x * .53,-.555), Vector2(half.x * .71,.045), -.011, -.016, Color("757c83"), GRILLE)
				_plate(Vector2(0,-.555), Vector2(.22,.038), -.009, -.013, INK)
				_plate(Vector2(.071,-.555), Vector2(.022,.007), -.005, -.009, Color("a8ffdc"))
			"retro":
				_retro_controls(half.x)
		_support(stand, centre.x, centre.y - half.y, half.x, depth)
		return _mesh()

	func _mesh() -> ArrayMesh:
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_COLOR] = colours
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_INDEX] = indices
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		return mesh

	func _retro_controls(w: float) -> void:
		_plate(Vector2(0,-.623), Vector2(w * 1.85,.095), -.01, -.018, INK)
		for side in [-1,1]:
			_plate(Vector2(side * w * .641,-.623), Vector2(w * .51,.071), -.006, -.012, Color("5b5955"), GRILLE)
		var pitch := minf(.081,w * .084)
		for i in 7:
			_plate(Vector2((i - 3) * pitch,-.631), Vector2(pitch * .82,.033), -.004, -.012,
				Color("d85535") if i == 0 else Color("8a8885"), METAL)
		_plate(Vector2(pitch * 3,-.598), Vector2(.018,.007), -.006, -.012, Color("ffae45"))

	func _rear(centre: Vector2, half: Vector2, depth: float, back: PackedVector3Array, crt: bool) -> void:
		var rear := -depth - (.257 if crt else .033)
		var shoulder := _loop(centre, half * .93, .025, -depth)
		var size := half * (.62 if crt else .89)
		var cap := _loop(centre, size, .024, rear)
		_join(back, shoulder, RUBBER)
		_join(shoulder, cap, Color("34373d"))
		_cap(cap, Color("282a31"), true)
		for side in [-1,1]:
			var at := centre + size * Vector2(.56 * side,.66)
			_plate(at, Vector2(size.x * .66,.088), rear - .004, rear + .01, Color("3e4147"), GRILLE)
			for i in 3:
				_plate(at + Vector2(0,(i-1)*.026), Vector2(size.x * .67,.007), rear - .01, rear, Color("484b50"))

	func _support(stand: String, x: float, bottom: float, w: float, depth: float) -> void:
		var z := minf(-depth * .5, -.024)
		if stand == "base":
			_plate(Vector2(x,bottom - .056), Vector2(minf(.19,w*.41),.154), z+.023, z-.035, RUBBER, METAL)
			_plate(Vector2(x,bottom - .136), Vector2(w*.90,.036), minf(0.0,z+.19), z-.19, Color("424550"), METAL)
		elif stand == "feet":
			for side in [-1,1]:
				var centre: float = x + w * .75 * side
				_plate(Vector2(centre,bottom - .036), Vector2(.035,.126), z+.016, z-.017, RUBBER, METAL, .57 * side)
				_plate(Vector2(centre+.029*side,bottom - .089), Vector2(.051,.018), minf(0.0,z+.126), z-.126, Color("424550"), METAL)

	## Rectangular accents and feet with a small bevel. Coordinates at the back of
	## the cabinet use a negative extrusion so the cap faces away from the viewer.
	func _plate(at: Vector2, size: Vector2, front: float, rear: float, colour: Color,
			finish := PAINT, angle := 0.0, flush := false) -> void:
		var taper := minf(minf(size.x,size.y)*.15, .004)
		var outer := _loop(at,size*.5,0,rear,angle,1)
		var inner := _loop(at,size*.5 - Vector2.ONE * taper,0,front,angle,1)
		var flipped := front < rear
		_join(outer if flipped else inner, inner if flipped else outer, colour.darkened(.15), finish)
		_cap(inner, colour, flipped, finish)
		if not flush: _cap(outer, colour, not flipped, finish)

	func _loop(at: Vector2, half: Vector2, radius: float, z: float, angle := 0.0, count := 5) -> PackedVector3Array:
		var points := PackedVector3Array()
		for i in 4:
			var corner := (half - Vector2.ONE * radius) * Vector2(1 if i in [0,3] else -1, 1 if i < 2 else -1)
			for j in count:
				var arc := Vector2.from_angle((i + float(j) / maxi(count - 1, 1)) * PI*.5) * radius
				var point := at + (corner + arc).rotated(angle)
				points.append(Vector3(point.x,point.y,z))
		return points

	func _join(a: PackedVector3Array, b: PackedVector3Array, colour: Color, finish := PAINT) -> void:
		for i in a.size():
			var j := (i + 1) % a.size()
			var normal := (b[i] - a[i]).cross(a[j] - a[i] + b[j] - b[i]).normalized()
			if normal.is_zero_approx(): continue
			var start := vertices.size()
			_vertex(a[i], normal, colour, finish)
			_vertex(a[j], normal, colour, finish)
			_vertex(b[i], normal, colour, finish)
			_vertex(b[j], normal, colour, finish)
			indices.append_array(PackedInt32Array([start,start+1,start+2,start+2,start+1,start+3]))

	func _cap(points: PackedVector3Array, colour: Color, rear := false, finish := PAINT) -> void:
		var start := vertices.size()
		for point in points:
			_vertex(point, Vector3.FORWARD if rear else Vector3.BACK, colour, finish)
		for i in range(1,points.size()-1):
			indices.append(start)
			indices.append(start+i if rear else start+i+1)
			indices.append(start+i+1 if rear else start+i)

	func _vertex(point: Vector3, normal: Vector3, colour: Color, finish: int) -> void:
		vertices.append(point)
		normals.append(normal)
		colours.append(Color(colour, finish / finish_scale))

## A veneered tube set. The bezel, recessed instrument panel and rear shell are
## all part of the same opaque surface. The broadcast aperture remains rectangular.
class Walnut extends Cabinet:
	const CHARCOAL := Color("282521")
	const BLACK := Color("100e0d")
	const ALLOY := Color("b5a898")
	const NICKEL := Color("948b7d")
	const DEPTH := .52
	const FACE := -.074
	const HEIGHT := .646

	func build(_model: String, aspect: float, stand: String) -> ArrayMesh:
		finish_scale = 15.0
		var picture := Vector2(aspect * .5, .5)
		var centre := Vector2(.166,0)
		var half := Vector2(picture.x+.315,HEIGHT)
		# Thin rubber seal, deep graphite surround, polished return and a recessed
		# shadow line. The first edge touches the image, the metal never crosses it.
		var last := _loop(Vector2.ZERO, picture, 0.0, 0, 0, 10)
		for section in [
			[.012,.030,-.003,BLACK,PAINT], [.019,.046,-.012,Color("43403c"),BAKELITE],
			[.048,.105,-.037,Color("252320"),BAKELITE], [.060,.116,-.039,BLACK,PAINT],
			[.071,.124,-.030,Color("726859"),CHAMPAGNE], [.077,.127,-.030,ALLOY,CHAMPAGNE],
			[.084,.131,-.037,NICKEL,CHAMPAGNE], [.090,.137,-.066,CHARCOAL,BAKELITE],
			[.095,.141,FACE,BLACK,PAINT]]:
			var rim := _loop(Vector2.ZERO,picture+Vector2.ONE*section[0],section[1],section[2],0,10)
			_join(last,rim,section[3],section[4])
			last = rim
		# A gently eased front arris, a joint around the removable trim and a
		# matching lip at the rear. Keep grain in box coordinates on each side.
		for section in [
			[.016,FACE,1.0], [.008,-.076,1.0], [.002,-.082,1.0], [0.0,-.090,1.0],
			[0.0,-.115,.95], [.002,-.118,.64], [.002,-.121,.30], [0.0,-.123,.88],
			[0.0,-DEPTH+.012,1.0], [.004,-DEPTH+.004,.87], [.012,-DEPTH,.72]]:
			var edge := _loop(centre,half-Vector2.ONE*section[0],.041-section[0],section[1],0,10)
			_join(last,edge,Color.WHITE*section[2],WALNUT)
			last = edge
		_controls(picture.x+.271)
		_housing(centre,half,last)
		# The projecting toe sits under the front rail. Feet are substantial
		# black mouldings instead of the thin struts of the modern TV.
		_plate(Vector2(centre.x,-HEIGHT-.009),Vector2(half.x*1.89,.031),-.108,-.468,CHARCOAL,BAKELITE)
		if stand == "feet":
			for side in [-1,1]:
				var foot := Vector2(centre.x+half.x*.78*side,-HEIGHT-.052)
				_plate(foot,Vector2(.141,.066),-.129,-.453,Color("322c27"),BAKELITE)
				_plate(foot-Vector2(0,.034),Vector2(.132,.015),-.135,-.446,BLACK)
		else:
			_support(stand,centre.x,-HEIGHT-.014,half.x,DEPTH)
		return _mesh()

	func _controls(x: float) -> void:
		var at := Vector2(x,0)
		# The screened legends sit on the flat centre of the inset. The two
		# metal rims and the groove are modelled so their highlights move.
		var last := _loop(at,Vector2(.145,.56),.009,-.063)
		_cap(last,Color("34312e"),false,TUNER)
		for section in [[.003,-.061,BLACK,PAINT],[.006,-.051,NICKEL,CHAMPAGNE],
				[.010,-.051,ALLOY,CHAMPAGNE],[.013,-.054,NICKEL,CHAMPAGNE],
				[.016,-.072,CHARCOAL,BAKELITE],[.020,FACE,BLACK,PAINT]]:
			var edge := _loop(at,Vector2(.145,.56)+Vector2.ONE*section[0],.009+section[0],section[1])
			_join(last,edge,section[2],section[3])
			last = edge
		for side in [-1,1]:
			for y in [-.546,.546]: _screw(Vector2(x+.130*side,y),-.063)
		_knob(Vector2(x,.386),-.89)
		_knob(Vector2(x,.117),.39)
		_plate(Vector2(x,-.081),Vector2(.260,.065),-.061,-.065,BLACK)
		for i in 4:
			var key := Vector2(x+(i-1.5)*.060,-.081)
			var front := -.047 if i==0 else -.039
			var colour := Color("9e341a") if i==0 else Color("c2b7a1")
			_plate(key,Vector2(.056,.049),front,-.062,colour,BAKELITE)
			_plate(key+Vector2(0,.011),Vector2(.043,.0025),front+.0005,front-.001,colour.lightened(.18))
		_plate(Vector2(x-.090,-.130),Vector2(.033,.009),-.062,-.065,BLACK)
		_plate(Vector2(x-.090,-.130),Vector2(.026,.006),-.059,-.063,Color("fe7c32"),LAMP)
		_plate(Vector2(x+.034,-.130),Vector2(.168,.0027),-.062,-.064,NICKEL,METAL)
		var speaker := Vector2(x,-.339)
		_plate(speaker,Vector2(.265,.392),-.061,-.065,BLACK)
		_plate(speaker,Vector2(.254,.381),-.059,-.063,Color("514638"),GRILLE)
		for i in 22:
			_plate(speaker+Vector2(0,(i-10.5)*.017),Vector2(.256,.009),-.050,-.060,Color("554a40"),BAKELITE)
		for side in [-1,1]:
			_plate(speaker+Vector2(side*.129,0),Vector2(.005,.382),-.049,-.062,CHARCOAL)

	func _circle(at: Vector2, radius: float, z: float, segments := 48) -> PackedVector3Array:
		var points := PackedVector3Array()
		for i in segments:
			var p := at + Vector2.from_angle(TAU*i/segments)*radius
			points.append(Vector3(p.x,p.y,z))
		return points

	func _knob(at: Vector2, angle: float) -> void:
		var last := _circle(at,.042,-.017)
		_cap(last,Color("bdb19e"),false,DIAL)
		for section in [
			[.046,-.014,ALLOY,CHAMPAGNE], [.050,-.014,NICKEL,CHAMPAGNE],
			[.054,-.018,Color("574f42"),METAL], [.055,-.019,BLACK,PAINT],
			[.061,-.017,Color("443e37"),BAKELITE], [.065,-.020,Color("48453d"),BAKELITE],
			[.065,-.052,Color("403b34"),KNURL], [.067,-.055,BLACK,PAINT],
			[.071,-.055,BLACK,PAINT], [.073,-.051,ALLOY,CHAMPAGNE],
			[.077,-.051,NICKEL,CHAMPAGNE], [.081,-.061,CHARCOAL,BAKELITE],
			[.083,-.063,BLACK,PAINT]]:
			var rim := _circle(at,section[0],section[1])
			_join(last,rim,section[2],section[3])
			last = rim
		# Raised grip and ivory index on the grip, with a tiny undercut.
		_plate(at,Vector2(.034,.116),-.012,-.022,BLACK,BAKELITE,angle)
		_plate(at,Vector2(.030,.114),-.003,-.014,Color("3a3733"),BAKELITE,angle)
		_plate(at+Vector2(0,.041).rotated(angle),Vector2(.006,.028),-.002,-.005,Color("f1e4ca"),PAINT,angle)

	func _screw(at: Vector2, z: float) -> void:
		var seat := _circle(at,.008,z,12)
		var cap := _circle(at,.006,z+.002,12)
		_join(cap,seat,BLACK)
		_cap(cap,NICKEL,false,METAL)
		_plate(at,Vector2(.009,.0022),z+.0025,z+.001,BLACK,PAINT,at.y*8.0)

	func _housing(centre: Vector2, half: Vector2, back: PackedVector3Array) -> void:
		var last := back
		# Moulded rear enclosure follows the picture axis, offset from the tuner.
		# Shift the tube towards the picture only as fast as the shell narrows.
		# This keeps even portrait windows free of inward-facing folds.
		for section in [[.97,.0,BLACK],[.96,.018,Color("433c34")],
				[.93,.025,Color("302b27")],[.76,.054,Color("322e28")],
				[.69,.064,BLACK],[.64,.206,Color("3a362f")],
				[.61,.23,Color("302e28")],[.57,.236,Color("403c34")]]:
			var offset := maxf(0.0,centre.x-minf(half.x*.9,.46)*(.97-section[0]))
			var ring := _loop(Vector2(offset,0),half*section[0],.045,-DEPTH-section[1],0,10)
			_join(last,ring,section[2],BAKELITE)
			last = ring
		_cap(last,Color("332e29"),true,BAKELITE)
		for sign_x in [-1,1]:
			for sign_y in [-1,1]:
				var at := half * Vector2(.29*sign_x,.38*sign_y)
				_plate(at,Vector2(half.x*.46,.132),-DEPTH-.239,-DEPTH-.231,Color("4a453e"),VENTS,0,true)
		# The connector plate is directly behind the transparent video aperture.
		# Leave its hidden cap open so it cannot paint over a compositor layer.
		_plate(Vector2(0,0),Vector2(.34,.115),-DEPTH-.24,-DEPTH-.231,BLACK,PAINT,0,true)
		for x in [-.105,-.035,.035,.105]:
			var ring := _circle(Vector2(x,0),.023,-DEPTH-.242,16)
			var hole := _circle(Vector2(x,0),.016,-DEPTH-.251,16)
			_join(ring,hole,NICKEL,METAL)
			_cap(hole,BLACK,true)
