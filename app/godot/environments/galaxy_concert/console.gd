extends Node3D
## A four-way show controller clamped to the mixing rail. The local +Z axis
## faces the operator, so the ray and each cap use the same travel in metres.
const FINISH := preload("res://environments/galaxy_concert/console.gdshader")
const PITCH := .096
const CAP_Y := .009
const FACE_Z := .014
const HIT_HALF := .045
const GELS := [Color("ffbd48"), Color("76d9ff"), Color("ff5633"), Color.WHITE]
const CASE := Color("252b3b")
const EDGE := Color("667487")
const RUBBER := Color("0d101a")
const RAIL := Vector3(.445, .93, 37.27)
const RIM := 1
const SKIRT := 2
const FACE := 3
const GAUGE := 4

# One small mipmapped atlas, rasterised once like the player's menu icons.
const LEGENDS := """<svg xmlns="http://www.w3.org/2000/svg" width="512" height="128" viewBox="0 0 512 128">
<g fill="none" stroke="white" stroke-width="6" stroke-linecap="round" stroke-linejoin="round">
 <path d="M48 102H80 M57 89Q49 68 30 65 M71 89Q79 68 98 65 M60 86Q58 54 39 40 M68 86Q70 54 89 40 M64 55V40"/>
 <g fill="white" stroke="none"><path d="M64 12 L68 21 77 25 68 29 64 38 60 29 51 25 60 21Z M25 34L28 41 36 44 28 47 25 55 22 47 14 44 22 41Z M103 34L106 41 114 44 106 47 103 55 100 47 92 44 100 41Z"/></g>
 <g transform="translate(128,0)">
  <path d="M47 68C25 72 19 47 36 39 Q37 23 53 26 C66 10 94 20 91 41 C110 42 109 72 81 68 M47 48 Q57 50 57 60 M76 46Q69 49 70 56"/>
  <path d="M48 101H80 M48 77L53 89 M64 69V89 M80 77L75 89"/>
 </g>
 <path transform="translate(256,0)" fill="white" stroke="none" d="M63 13C90 28 68 57 88 59Q96 55 93 42C118 70 97 105 72 108C88 88 69 83 67 66C60 80 43 85 54 108C33 103 15 82 34 49Q32 65 44 64C60 52 49 39 63 13Z"/>
 <g transform="translate(384,0)" stroke-width="7">
  <path stroke="#ff548f" d="M51 78L16 41"/><path stroke="#ffcc56" d="M57 73L38 26"/>
  <path stroke="#63ffd5" d="M64 69V20"/><path stroke="#59c6ff" d="M71 73L90 26"/>
  <path stroke="#c495ff" d="M77 78L112 41"/>
  <path d="M46 100L51 89H77L82 100Z" stroke-width="6"/>
 </g>
</g></svg>"""

var _finish := ShaderMaterial.new()
var _hover := -1
var _focus := Vector4.ZERO
var _travel := Vector4.ZERO
var _remaining := Vector4.ZERO
var _elapsed := Vector4.ONE

func _init() -> void:
	name = "ShowConsole"
	# Mount on the operator's side, level with the rail. Keep the upper
	# edge below the screen even from a low, reclined position.
	position = RAIL + Vector3(0.,.008,.139)
	rotation = Vector3(deg_to_rad(-44.),deg_to_rad(-6.),0.)
	var sheet := Image.new()
	if sheet.load_svg_from_string(LEGENDS) != OK:
		push_error("Could not load concert button legends")
		return
	sheet.fix_alpha_edges()
	sheet.generate_mipmaps()
	_finish.shader = FINISH
	_finish.set_shader_parameter("legends", ImageTexture.create_from_image(sheet))
	var body := MeshInstance3D.new()
	body.name = "Hardware"
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	body.mesh = Hardware.new().build(transform.affine_inverse())
	body.material_override = _finish
	body.extra_cull_margin = .003
	add_child(body)

static func _x(index: int) -> float:
	return (index - 1.5) * PITCH

func _height(index: int) -> float:
	return FACE_Z + .002 * _focus[index] - .007 * _travel[index]

func button_center(index: int) -> Vector3:
	return to_global(Vector3(_x(index),CAP_Y,_height(index)))

func hit(origin: Vector3, direction: Vector3) -> Dictionary:
	if not is_visible_in_tree() or not origin.is_finite() or not direction.is_finite(): return {}
	var inverse := global_transform.affine_inverse()
	var start := inverse * origin
	# Normalize before transforming so the parameter remains a world distance.
	var ray := inverse.basis * direction.normalized()
	if ray.z >= -.00001: return {}
	for i in 4:
		var distance := (_height(i) - start.z) / ray.z
		if distance <= 0.: continue
		var p := start + ray * distance
		if absf(p.x - _x(i)) <= HIT_HALF and absf(p.y - CAP_Y) <= HIT_HALF:
			return {"index":i,"distance":distance}
	return {}

func set_hover(index: int) -> void:
	_hover = index

func advance(delta: float, fx: Node3D) -> void:
	var focus := _focus
	var travel := _travel
	var remaining := _remaining
	for i in 4:
		focus[i] = move_toward(focus[i], 1. if i == _hover else 0., delta * 12.)
		remaining[i] = clampf(fx.remaining(i),0.,1.) if fx else 0.
		if remaining[i] > _remaining[i] + .001: _elapsed[i] = 0.
		if _elapsed[i] < .32:
			_elapsed[i] += delta
			var t := _elapsed[i]
			travel[i] = smoothstep(0.,.052,t) - smoothstep(.08,.215,t) - .10 * (smoothstep(.16,.23,t)-smoothstep(.23,.32,t))
	if _focus != focus:
		_focus = focus
		_finish.set_shader_parameter("focus",_focus)
	if _travel != travel:
		_travel = travel
		_finish.set_shader_parameter("travel",_travel)
	if _remaining != remaining:
		_remaining = remaining
		_finish.set_shader_parameter("remaining",_remaining)

# All parts, including the two saddles on the rail, share one indexed draw.
class Hardware:
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var maps := PackedVector2Array()
	var parts := PackedVector2Array()
	var triangles := PackedInt32Array()

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, tint: Color, key := -1, part := 0, gauge := 0.) -> void:
		var k := vertices.size()
		var n := (b-a).cross(d-a).normalized()
		for p in [a,b,c,d]:
			vertices.append(p)
			normals.append(n)
			colors.append(tint)
			parts.append(Vector2(key,part))
			maps.append(Vector2(gauge,0.))
		triangles.append_array(PackedInt32Array([k,k+1,k+2,k,k+2,k+3]))

	func perimeter(x: float, y: float, w: float, h: float, r: float, z: float) -> PackedVector3Array:
		var loop := PackedVector3Array()
		for corner in 4:
			var cx := x + (w*.5-r) * (1. if corner in [0,3] else -1.)
			var cy := y + (h*.5-r) * (1. if corner<2 else -1.)
			for step in 4:
				var angle := (corner + step/3.) * PI*.5
				loop.append(Vector3(cx+r*cos(angle),cy+r*sin(angle),z))
		return loop

	func band(low: PackedVector3Array, high: PackedVector3Array, tint: Color, key := -1, part := 0) -> void:
		for i in low.size():
			var j := (i+1)%low.size()
			quad(low[i],low[j],high[j],high[i],tint,key,part)

	func plate(loop: PackedVector3Array, tint: Color, key := -1, part := 0) -> void:
		var k := vertices.size()
		var mid := (loop[0]+loop[8])*.5
		for i in loop.size():
			vertices.append(loop[i])
			normals.append(Vector3.BACK)
			colors.append(tint)
			parts.append(Vector2(key,part))
			var p := loop[i]-mid
			maps.append(Vector2(.5+p.x/.069,.5-p.y/.069))
			if i>1: triangles.append_array(PackedInt32Array([k,k+i-1,k+i]))

	func strip(x: float, y: float, w: float, h: float, z: float, tint: Color, key := -1, part := 0, gauge := 0.) -> void:
		var p := Vector3(x-w*.5,y-h*.5,z)
		var u := Vector3.RIGHT*w
		var v := Vector3.UP*h
		quad(p,p+u,p+u+v,p+v,tint,key,part,gauge)

	func cap(index: int) -> void:
		var x := (index-1.5)*PITCH
		var gel: Color = GELS[index]
		var socket := perimeter(x,CAP_Y,.091,.091,.016,.0003)
		var bezel := perimeter(x,CAP_Y,.087,.087,.014,.0032)
		var light := perimeter(x,CAP_Y,.082,.082,.012,.0033)
		var foot := perimeter(x,CAP_Y,.077,.077,.010,.0004)
		var shoulder := perimeter(x,CAP_Y,.076,.076,.010,.010)
		var top := perimeter(x,CAP_Y,.069,.069,.008,FACE_Z)
		band(socket,bezel,EDGE)
		band(bezel,light,gel,index,RIM)
		band(light,foot,RUBBER)
		band(foot,shoulder,gel,index,SKIRT)
		band(shoulder,top,gel,index,SKIRT)
		plate(top,gel,index,FACE)
		strip(x,-.050,.081,.011,.0004,RUBBER)
		for i in 8:
			strip(x+(i-3.5)*.0095,-.050,.0075,.0055,.0008,gel,index,GAUGE,(i+.5)/8.)

	func bracket(to_panel: Transform3D, side: int) -> void:
		var center := RAIL+Vector3.RIGHT*side*.137
		for i in 12:
			var a := TAU*i/12.
			var b := TAU*(i+1)/12.
			var u := Vector3(0.,cos(a),sin(a))
			var v := Vector3(0.,cos(b),sin(b))
			var p := center-Vector3.RIGHT*.019
			for pair in [[.031,.039,0.,0.,EDGE],[.039,.039,0.,.038,CASE],[.039,.031,.038,.038,EDGE]]:
				var left := p+Vector3.RIGHT*float(pair[2])
				var right := p+Vector3.RIGHT*float(pair[3])
				quad(to_panel*(left+u*pair[0]),to_panel*(left+v*pair[0]),to_panel*(right+v*pair[1]),to_panel*(right+u*pair[1]),pair[4])
		var anchor := to_panel*center
		band(perimeter(anchor.x,anchor.y,.034,.041,.005,anchor.z+.024),perimeter(anchor.x,.025,.05,.054,.006,-.043),CASE)

	func build(to_panel: Transform3D) -> ArrayMesh:
		var back := perimeter(0.,0.,.410,.121,.011,-.046)
		var shell := perimeter(0.,0.,.433,.139,.019,-.033)
		var lip := perimeter(0.,0.,.433,.139,.019,-.008)
		var rim := perimeter(0.,0.,.423,.129,.014,-.002)
		var deck := perimeter(0.,0.,.419,.125,.012,0.)
		plate(back,RUBBER)
		band(back,shell,CASE)
		band(shell,lip,Color("1b1e29"))
		band(lip,rim,EDGE)
		band(rim,deck,RUBBER)
		plate(deck,CASE)
		for side: int in [-1,1]:
			bracket(to_panel,side)
			for edge: int in [-1,1]:
				var x := .2*side
				var y := .052*edge
				plate(perimeter(x,y,.010,.010,.004,.0005),RUBBER)
				plate(perimeter(x,y,.007,.007,.003,.001),EDGE)
				strip(x,y,.0048,.0018,.0015,RUBBER)
			for k in 7:
				strip(.2*side,(k-3)*.009,.010,.004,.0005,RUBBER)
		for i in 4: cap(i)
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_TEX_UV] = maps
		arrays[Mesh.ARRAY_TEX_UV2] = parts
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = triangles
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES,arrays)
		return mesh
