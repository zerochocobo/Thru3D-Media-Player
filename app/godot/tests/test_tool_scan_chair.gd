extends SceneTree
## A camera initially aimed down at a chair's seat, then lowered to see the
## backrest. Render each eye in world space, including occlusions and parallax.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const F := 359.0
const BASELINE := .06345
const PARTS := [
	AABB(Vector3(-.24,.405,-.225),Vector3(.48,.055,.45)), # seat
	AABB(Vector3(-.225,.65,-.235),Vector3(.45,.38,.04)), # backrest
	AABB(Vector3(-.221,0,-.226),Vector3(.044,.66,.044)),
	AABB(Vector3(.177,0,-.226),Vector3(.044,.66,.044)),
	AABB(Vector3(-.221,0,.16),Vector3(.044,.41,.044)),
	AABB(Vector3(.177,0,.16),Vector3(.044,.41,.044)),
]
const WALL := -.62
const VIEWS := [
	[Vector3(0,1.29,.16),Vector3(0,.46,.07)],
	[Vector3(-.16,.96,.91),Vector3(0,.54,-.06)],
	[Vector3(0,.78,.79),Vector3(0,.78,-.21)],
	[Vector3(.46,.84,.72),Vector3(0,.76,-.20)],
	[Vector3(-.19,.47,.87),Vector3(0,.31,0)],
]
var failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _eye(pose: Transform3D, right: bool, seed_value: int) -> Image:
	var image := Image.create(512,512,false,Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var origin := pose.origin + pose.basis.x*(BASELINE if right else 0.0)
	var step := pose.basis.x/F
	for y in 512:
		var left := pose.basis*Vector3(-255.5/F,(255.5-y+(.22 if right else 0.0))/F,-1)
		for x in 512:
			var ray := left+step*x
			var depth := (WALL-origin.z)/ray.z if ray.z<-.001 else 40.0
			var shade := Color(.16,.28,.81)
			if ray.y<-.001 and -origin.y/ray.y<depth:
				depth = -origin.y/ray.y
				shade = Color(.16,.70,.29)
			var p := origin+ray*depth
			for i in PARTS.size():
				var hit: Variant = PARTS[i].intersects_ray(origin,ray)
				if not hit is Vector3 or origin.distance_squared_to(hit)>=origin.distance_squared_to(p): continue
				p = hit
				shade = Color(.82,.61,.2) if i==0 else Color(.8,.21,.16) if i==1 else Color(.67,.39,.13)
			var a := float(hash(Vector3i((p/.012).floor())) & 255)/255.0
			var b := float(hash(Vector3i((p/.032).floor())) & 255)/255.0
			var detail := (a-.5)*.26+(b-.5)*.15+rng.randf_range(-.01,.01)+(.018 if right else 0.0)
			image.set_pixel(x,y,shade+Color(detail,detail,detail,0))
	return image

static func _stats(scan: RefCounted) -> Dictionary:
	var transform: Transform3D = scan._origin.affine_inverse()
	var back := 0
	var seat := 0
	var wall := 0
	var floor_points := 0
	var cells := {}
	var high := -INF
	var top := -INF
	for i in scan._positions.size():
		var p: Vector3 = transform*scan._positions[i]
		var c: Color = scan._colors[i]
		if c.b>c.r+.28 or p.z<-.42: wall += 1
		if c.g>c.r+.25 and p.y<.14: floor_points += 1
		high = maxf(high,p.y)
		if absf(p.y-.46)<.02 and absf(p.x)<.24 and absf(p.z)<.225 and c.r>c.g+.08 and c.g>c.b+.15: seat += 1
		if not PARTS[1].grow(.023).has_point(p) or c.r<c.g+.30: continue
		back += 1
		top = maxf(top,p.y)
		if absf(p.x)<.20 and p.y>=.68 and p.y<1.0 and absf(p.z+.195)<.024:
			cells[Vector2i(floori((p.x+.20)/.04),floori((p.y-.68)/.04))] = true
	return {"seat":seat,"back":back,"coverage":cells.size(),"wall":wall,"floor":floor_points,"high":high,"back_top":top}

func _initialize() -> void:
	var scan := Scan.new()
	var state := {}
	for i in VIEWS.size():
		var position: Vector3 = VIEWS[i][0]
		var axes := Basis.looking_at(VIEWS[i][1]-position)
		var pose := Transform3D(axes,position-axes.x*(BASELINE*.5))
		var frame := {"left":_eye(pose,false,619+i*2),"right":_eye(pose,true,620+i*2),
			"pose":pose,"fx":F,"fy":F,"cx":255.5,"cy":255.5,"baseline":BASELINE}
		var added := scan.add(frame)
		state = _stats(scan)
		print("Chair view ",i," matched ",frame.matched_pct,"% focus ",frame.get("distance",-1)," added ",added,
			" total ",scan._positions.size()," ",state)
		if i==0:
			print("Seat lock ",scan._target," radius ",scan._radius," down ",scan._down," floor ",scan._floor_y)
			_check(state.seat>400 and state.back<20,"Start on the seat without the upper chair")
		if i==2:
			# The very same stereo pixels should reconstruct the panel on
			# their own, isolating a lost surface from a failed matcher.
			var control := Scan.new()
			control.add(frame.duplicate())
			var direct := _stats(control)
			print("Backrest-first control ",direct)
			_check(direct.coverage>=56 and direct.back_top>.98,"The direct view has sufficient recoverable backrest detail")
	_check(state.seat>400,"The seat survives later views")
	_check(state.coverage>=56 and state.back_top>.98,"At least 70% of the backrest and its top are captured")
	_check(state.wall<=scan._positions.size()*.005,"The textured wall stays outside the scan")
	_check(state.floor<=scan._positions.size()*.01,"The floor stays out of the chair")
	print("Chair scan: ",failures," failures")
	quit(1 if failures else 0)
