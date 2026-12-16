extends SceneTree
## Pale dehumidifier with a smooth central belt, against a distinctly
## coloured, textured room. No ground-truth depth is supplied to the scanner.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const F := 359.0
const BASELINE := .06345
const BODY := AABB(Vector3(-.18,.02,-.13),Vector3(.36,.60,.26))
const CENTRE := Vector3(0,.32,0)
const ROOM := 1.02
const ANGLES := [45,0,315,270,225,180,135,90]
const SIDES := ["front","right","back","left"]
var failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _texture(p: Vector3) -> float:
	var a := float(hash(Vector3i((p/.011).floor())) & 255)/255.0
	var b := float(hash(Vector3i((p/.028).floor())) & 255)/255.0
	return (a-.5)*.23+(b-.5)*.15

static func _surface(p: Vector3) -> Color:
	var side := absf(p.x)>.17999
	var along := p.z if side else p.x
	var half := .13 if side else .18
	var value := .786 if side else .885
	if p.y<.12 or p.y>.52:
		# Vents, joins and a lightly textured strip at the top and base.
		value += _texture(p)*.70
		if p.y>.538 and p.y<.591 and absf(along)<half-.018 and fposmod(p.y,.011)<.004: value -= .27
	elif absf(along)>half-.011: value += _texture(p)*.80
	elif side and absf(along+.097)<.001: value -= .27
	else:
		# Only slow shading, without painted-on texture or stereo noise correlation.
		value += .012*sin(12.0*along)+.01*cos(p.y*11.0)
	return Color(value,value+.004,value+.011)

static func _eye(pose: Transform3D, right: bool, seed_value: int, scale: int = 1) -> Image:
	var side := 512*scale
	var image := Image.create(side,side,false,Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var origin := pose.origin+pose.basis.x*(BASELINE if right else 0.0)
	var step := pose.basis.x/(F*scale)
	var principal := (side-1)*.5
	for y in side:
		var left := pose.basis*Vector3(-principal/(F*scale),(principal-y+(.20 if right else .0))/(F*scale),-1)
		for x in side:
			var ray := left+step*x
			var hit: Variant = BODY.intersects_ray(origin,ray)
			var color: Color
			if hit is Vector3: color = _surface(hit)
			else:
				var depth := 30.0
				if absf(ray.x)>.001: depth = (signf(ray.x)*ROOM-origin.x)/ray.x
				if absf(ray.z)>.001: depth = minf(depth,(signf(ray.z)*ROOM-origin.z)/ray.z)
				color = Color(.17,.29,.76)
				if ray.y<-.001 and -origin.y/ray.y<depth:
					depth = -origin.y/ray.y
					color = Color(.17,.62,.28)
				var detail := _texture(origin+ray*depth)
				color += Color(detail,detail,detail,0)
			var noise := rng.randf_range(-.008,.008)+(.012 if right else 0.0)
			image.set_pixel(x,y,color+Color(noise,noise,noise,0))
	return image

## Count 2 cm cells in a 36 cm high window strictly inside each blank face.
## Ignore edges, seams and vent strips. Wrong-depth and room points do not
## contribute even if the rendered splat footprint would cover a cell.
static func _measure(scan: RefCounted) -> Dictionary:
	var world: Transform3D = scan._origin.affine_inverse()
	var cells := [{},{},{},{}]
	var wall := 0
	var floor_points := 0
	var stray := 0
	var wrong := 0
	var total: int = scan._positions.size()
	for i in total:
		var p: Vector3 = world*scan._positions[i]
		var c: Color = scan._colors[i]
		if not BODY.grow(.035).has_point(p): stray += 1
		if c.b>c.r+.25: wall += 1
		if c.g>c.r+.25: floor_points += 1
		if p.y<.14 or p.y>=.50 or c.r<.60: continue
		var side := -1
		var u := 0.0
		if absf(absf(p.z)-.13)<.020 and absf(p.x)<.15:
			side = 0 if p.z>0 else 2
			u = p.x+.15
		elif absf(absf(p.x)-.18)<.020 and absf(p.z)<.10:
			side = 1 if p.x>0 else 3
			u = p.z+.10
		elif minf(absf(absf(p.z)-.13),absf(absf(p.x)-.18))>.025: wrong += 1
		if side>=0: cells[side][Vector2i(floori(u/.02),floori((p.y-.14)/.02))] = true
	var pct := PackedInt32Array()
	for side in 4: pct.append(roundi(100.0*cells[side].size()/(270 if side%2==0 else 180)))
	return {"points":total,"pct":pct,"wall":wall,"floor":floor_points,"stray":stray,"wrong":wrong}

func _initialize() -> void:
	var scan := Scan.new()
	var guide := preload("res://scripts/toolbox/tool_scan_guide.gd").new()
	var state := {}
	# -- --close projects the blank strip wider than the original 72 px
	# interpolation span. Preserve identical angles, exposures and textures.
	var distance := .74 if "--close" in OS.get_cmdline_user_args() else .94
	print("Distance from optical centre to appliance centre ",distance," m")
	for angle: int in ANGLES:
		var pos := CENTRE + Vector3.BACK.rotated(Vector3.UP,deg_to_rad(angle))*distance
		var axes := Basis.looking_at(CENTRE-pos,Vector3.UP)
		var pose := Transform3D(axes,pos-axes.x*(BASELINE*.5))
		var frame := {"left":_eye(pose,false,390+angle*2),"right":_eye(pose,true,391+angle*2),
			"fx":F,"fy":F,"cx":255.5,"cy":255.5,"baseline":BASELINE,"pose":pose}
		if angle%90==0:
			var direct := Scan.new()
			var alone := frame.duplicate()
			var n := direct.add(alone)
			print("Direct ",SIDES[angle/90]," added ",n," matched ",alone.matched_pct,"% ",_measure(direct))
		var added := scan.add(frame)
		if frame.has("target"):
			guide.accept(pos-frame.target,frame.get("evidence",{}) if added>0 else {})
		print("Sector ",guide.current," count ",guide.count," evidence ",frame.get("evidence",{}))
		state = _measure(scan)
		print("Around ",angle," added ",added," matched ",frame.matched_pct,"% focus ",snappedf(frame.get("distance",-1),.001)," ",state)
		if angle==45: print("First lock ",scan._target," radius ",scan._radius)
	_check(guide.count==8 and not guide.top,"Eight independent side views complete only the ring")
	_check(state.points>400, "A textured outline anchors the model")
	for side in 4:
		_check(state.pct[side]>=85, "The smooth centre is represented on the "+SIDES[side]+" face")
	_check(state.wall<=state.points*.01 and state.floor<=state.points*.01, "No wall or floor in place of the body")
	_check(state.stray<=state.points*.025 and state.wrong<=state.points*.025,"No detached surfaces away from the casing")
	print("Plain appliance: ",failures," failures")
	quit(1 if failures else 0)
