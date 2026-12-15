extends SceneTree
## A small appliance on the floor. The first view is from above, followed
## by progressively lower views of the front. All geometry is in metres.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const F := 359.0
const BASELINE := .06345
const BOX := AABB(Vector3(-.21,.062,-.15),Vector3(.42,.248,.30))
const PARTS := [
	BOX,
	AABB(Vector3(-.28,.038,-.20),Vector3(.56,.024,.40)),
	AABB(Vector3(-.24,.0,.12),Vector3(.09,.038,.08)),
	AABB(Vector3(.15,.0,.12),Vector3(.09,.038,.08)),
	AABB(Vector3(-.26,.0,.105),Vector3(.13,.015,.135)),
	AABB(Vector3(.13,.0,.105),Vector3(.13,.015,.135)),
]
const VIEWS := [Vector3(.0,1.37,.74),Vector3(-.22,.89,.87),Vector3(.14,.54,.91),Vector3(0,.18,.80)]
const TOWER := [
	AABB(Vector3(-.15,.062,-.12),Vector3(.30,.488,.24)),
	AABB(Vector3(-.18,.038,-.14),Vector3(.36,.024,.28)),
	AABB(Vector3(-.15,.0,.075),Vector3(.07,.038,.065)),
	AABB(Vector3(.08,.0,.075),Vector3(.07,.038,.065)),
	AABB(Vector3(-.165,.0,.055),Vector3(.10,.015,.12)),
	AABB(Vector3(.065,.0,.055),Vector3(.10,.015,.12)),
]
# The second pass observes the base without a camera at floor level.
const TOWER_VIEWS := [Vector3(0,1.55,.25),Vector3(-.22,.8,.95),Vector3(.17,.75,.88),Vector3(0,.70,.86)]
var failures := 0

func _check(condition: bool, message: String) -> void:
	if not condition:
		push_error(message)
		failures += 1

static func _eye(pose: Transform3D, right: bool, seed_value: int, tall := false) -> Image:
	var source := Image.create(512,512,false,Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var origin := pose.origin+pose.basis.x*(BASELINE if right else 0.0)
	var parts := TOWER if tall else PARTS
	for y in 512:
		var left := pose.basis*Vector3(-255.5/F,(255.5-y+(.3 if right else .0))/F,-1)
		var step := pose.basis.x/F
		for x in 512:
			var ray := left+step*x
			var id := -1
			var shade := Color(.25,.46,.55)
			var p: Vector3
			for i in parts.size():
				var hit: Variant = parts[i].intersects_ray(origin,ray)
				if not hit is Vector3 or (id>=0 and origin.distance_squared_to(hit)>=origin.distance_squared_to(p)): continue
				id = i
				p = hit
			if id==0:
				shade = Color(.8,.44,.18) if p.y>.309 else Color(.82,.74,.49)
				if p.y<.309 and p.y>.23 and absf(p.x)<.175: shade = Color(.19,.12,.11)
			elif id==1: shade = Color(.20,.74,.22)
			elif id in [2,3]: shade = Color(.68,.24,.79)
			elif id>=4:
				# The left pad on the taller model uses the floor material.
				if not tall or id!=4: shade = Color(.79,.18,.14)
			elif ray.y<-.01: p = origin-ray*(origin.y/ray.y)
			else: continue
			var a := float(hash(Vector3i((p/.013).floor()))&255)/255.0
			var b := float(hash(Vector3i((p/.036).floor()))&255)/255.0
			var detail := (a-.5)*.22+(b-.5)*.16+rng.randf_range(-.01,.01)+(.018 if right else .0)
			source.set_pixel(x,y,shade+Color(detail,detail,detail,0))
	return source

func _tower() -> void:
	var scan := Scan.new()
	for i in TOWER_VIEWS.size():
		var pos: Vector3 = TOWER_VIEWS[i]
		var axes := Basis.looking_at(Vector3(0,.27,0)-pos)
		var pose := Transform3D(axes,pos-axes.x*(BASELINE*.5))
		var frame := {"left":_eye(pose,false,377+i*2,true),"right":_eye(pose,true,378+i*2,true),
			"fx":F,"fy":F,"cx":255.5,"cy":255.5,"pose":pose,"baseline":BASELINE}
		_check(scan.add(frame)>0,"Tower view %d usable"%i)
		print("Tower view ",i," evidence ",frame.get("evidence",{}))
		var evidence: Dictionary = frame.get("evidence",{})
		_check(evidence.get("measured",0)>100 and evidence.get("area",0)>=8,"Tower evidence has spatial support")
		if i==0 or i>=2: _check(evidence.get("bottom")==bool(i>=2),"Tower lower edge requires a usable side view")
	var model := scan.finish(120000)
	if model.is_empty():
		_check(false,"No tower")
		return
	var world := scan._origin.affine_inverse()
	var plate := {}
	var pads := [{},{}]
	var base := 0
	var top := 0
	var stray := 0
	for i in scan._positions.size():
		var p: Vector3 = world*scan._positions[i]
		var color: Color = scan._colors[i]
		if absf(p.x)<.15 and absf(p.y-.55)<.018: top += 1
		if absf(p.x)<.15 and absf(p.z-.12)<.018 and p.y<.13 and p.y>.065: base += 1
		if absf(p.x)<.18 and absf(p.y-.05)<.017 and absf(p.z-.14)<.017 and color.g>maxf(color.r,color.b)+.2:
			plate[floori((p.x+.18)/.02)] = true
		if absf(absf(p.x)-.115)<.05 and p.y>=.004 and p.y<=.018 and absf(p.z-.175)<.012:
			if (p.x<0 and color.b>color.r+.16) or (p.x>0 and color.r>color.g+.3):
				pads[int(p.x>0)][floori((absf(p.x)-.065)/.02)] = true
		if absf(p.x)>.26 or absf(p.z)>.25: stray += 1
	print("Tower sphere bottom %.3f m, top %d, low %d, base %d/18, same colour pad %d/5, red pad %d/5, outside %.2f%%" % [
		scan._target.y-scan._radius,top,base,plate.size(),pads[0].size(),pads[1].size(),100.0*stray/scan._positions.size()])
	_check(scan._target.y-scan._radius>.06,"The original sphere would miss the tower base")
	_check(top>200 and base>200 and plate.size()>=15,"Tower includes the overhanging lower edge")
	_check(pads[0].size()>=3 and pads[1].size()>=4,"Tower feet survive even in the same colour as the floor")
	_check(stray<scan._positions.size()*.01,"No interpolated curtains of floor around the tower")

func _initialize() -> void:
	_tower()
	var scan := Scan.new()
	var target := Vector3.ZERO
	var level := Basis.IDENTITY
	for i in VIEWS.size():
		var pos: Vector3 = VIEWS[i]
		var axes := Basis.looking_at(Vector3(0,.16,0)-pos)
		var pose := Transform3D(axes,pos-axes.x*(BASELINE*.5))
		var frame := {"left":_eye(pose,false,233+i*2),"right":_eye(pose,true,234+i*2),"pose":pose,
			"fx":F,"fy":F,"cx":255.5,"cy":255.5,"baseline":BASELINE}
		var n := scan.add(frame)
		_check(n>0,"View %d usable"%i)
		if n==0: continue
		print("Device view ",i," evidence ",frame.evidence)
		_check(frame.evidence.measured<n and frame.evidence.area>=8,"Device counts direct stereo hits separately")
		_check(frame.evidence.bottom==(i>0),"Only side views can establish the foot of the device")
		if i==0:
			target = scan._target
			_check(scan.finish(120000).points==scan._positions,"One top view stays facing the viewer")
		if i==1:
			level = Basis.looking_at((target-pos).slide(Vector3.UP),Vector3.UP)
		_check(frame.get("target")==target and BOX.has_point(target),"Target stays inside the appliance")
		print("View %d: %d samples, %d%% measured, focus %.3f m, centre %s, radius %.3f" % [
			i,n,frame.get("matched_pct",0),frame.distance,scan._target,scan._radius])
	var model := scan.finish(120000)
	if model.is_empty():
		quit(1)
		return
	var world := scan._origin.affine_inverse()
	var snapshot := scan.preview()
	var positions: PackedVector3Array = model.points
	var exported := Transform3D(level,world.origin)
	for i in range(0,snapshot.visible,100):
		var k := i*16
		var sample := Vector3(snapshot.instances[k+3],snapshot.instances[k+7],snapshot.instances[k+11])
		var index: int = scan._preview_indices[i]
		_check(sample.distance_to(exported*positions[index])<.0001,"Level export faces first side and agrees with world preview")
	var top := 0
	var floor_points := 0
	var low := 0
	var coverage := {}
	var plate := {}
	var feet := {}
	var pads := {}
	for i in scan._positions.size():
		var p: Vector3 = world*scan._positions[i]
		var color: Color = scan._colors[i]
		var col := floori((p.x+.28)/.02)
		if p.y<.05 and color.b>color.g and color.g>color.r and (absf(p.x)>.30 or absf(p.z)>.26): floor_points += 1
		if absf(p.x)<.28 and absf(p.y-.05)<.017 and absf(p.z-.2)<.017 and color.g>maxf(color.r,color.b)+.2:
			plate[col] = true
		if absf(absf(p.x)-.195)<.045 and absf(p.y-.026)<.015 and absf(p.z-.2)<.017 and color.b>color.g+.2:
			feet[col] = true
		if absf(absf(p.x)-.195)<.065 and absf(p.y-.0075)<.010 and absf(p.z-.24)<.017 and color.r>color.g+.3:
			pads[col] = true
		if absf(p.y-.31)<.025 and absf(p.z)<.14 and absf(p.x)<.21: top += 1
		if absf(p.z-.15)<.025 and absf(p.x)<.20 and p.y>=.07 and p.y<.29:
			if p.y<.14: low += 1
			coverage[Vector2i(floori((p.x+.20)*50),floori((p.y-.07)*50))] = true
	var front := float(coverage.size())/(20*11)
	var floor_share := float(floor_points)/int(model.points.size())
	print("Device %d splats, top %d, lower front %d, front surface %.1f%%, floor %.1f%%" % [
		model.points.size(),top,low,100*front,100*floor_share])
	print("Occupied 2 cm columns on 38 mm raised base, legs and 15 mm pads: ",plate.size(),"/28, ",feet.size(),"/10, ",pads.size(),"/14")
	_check(plate.size()>=22 and feet.size()>=5 and pads.size()>=8,"Raised base, legs and pads survive support filtering")
	_check(top>200 and low>200 and front>.77,"Top and bottom of the appliance are present")
	_check(floor_share<.012,"Preserve contacts without bridging floor pixels across the base")
	print("Scan appliance: ",failures," failures")
	quit(1 if failures else 0)
