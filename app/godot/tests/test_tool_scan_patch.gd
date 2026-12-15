extends SceneTree
## True stereo rescan. The initial view and the close pass use different
## positions, orientations and colours. No previous view is projected into
## either eye. A blue layer can occlude some or all of the selected patch.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const W := 512
const F := 359.0
const C := (W-1)*.5
const BASELINE := .06345
const Z := .84
const PATCH := Vector3(.055,.023,-Z)
const R := .06
var _space := Transform3D(Basis(Vector3.UP,.68),Vector3(-.52,1.43,.32))
var _failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		push_error(message)

static func _eye(pose: Transform3D, right: bool, mode: String) -> Image:
	var photo := Image.create(W,W,false,Image.FORMAT_RGB8)
	var origin := pose.origin+pose.basis.x*(BASELINE if right else 0.0)
	for y in W:
		var start := pose.basis*Vector3(-C/F,(C-y+(.17 if right else .0))/F,-1)
		var step := pose.basis.x/F
		for x in W:
			var ray := start+step*x
			var p := origin-ray*((Z+origin.z)/ray.z)
			var shade := Color(.27,.72,.25) if mode=="first" else Color(.77,.30,.21)
			if mode=="wall" or absf(p.x)>.18 or absf(p.y)>.16:
				p = origin-ray*((1.29+origin.z)/ray.z)
				shade = Color(.23,.30,.75)
			elif mode=="opening" and p.distance_to(PATCH)<.032:
				p = origin-ray*((Z+.045+origin.z)/ray.z)
				shade = Color(.23,.30,.75)
			elif mode=="block" or mode=="edge":
				var nearer := origin-ray*((Z-.044+origin.z)/ray.z)
				if mode=="block" or nearer.x>PATCH.x+.021:
					p = nearer
					shade = Color(.23,.30,.75)
			var a := float(hash(Vector2i((Vector2(p.x,p.y)/.012).floor()))&255)/255-.5
			var b := float(hash(Vector2i((Vector2(p.x,p.y)/.024).floor()))&255)/255-.5
			var light := a*.26+b*.12+(.012 if right else .0)
			if mode=="weak" and absf(p.x-PATCH.x)<.024: light *= .01
			photo.set_pixel(x,y,shade+Color(light,light,light,0))
	return photo

func _frame(mode: String) -> Dictionary:
	var position := Vector3(0,.18,0) if mode=="first" else Vector3(.165,.035,-.205)
	var axis := Basis.looking_at(Vector3(0,0,-Z)-position)
	var pose := Transform3D(axis,position-axis.x*(BASELINE*.5))
	return {"left":_eye(pose,false,mode),"right":_eye(pose,true,mode),"pose":_space*pose,
		"fx":F,"fy":F,"cx":C,"cy":C,"baseline":BASELINE}

func _reject(scan: RefCounted, frame: Dictionary, label: String) -> void:
	var points: PackedVector3Array = scan._positions.duplicate()
	var colours: PackedColorArray = scan._colors.duplicate()
	var hits: PackedInt32Array = scan._hits.duplicate()
	var sizes: PackedFloat32Array = scan._sizes.duplicate()
	var old: Dictionary = scan.preview()
	frame["focus_hits"] = 99
	_check(scan.add(frame)==0 and frame.focus_hits==0,label+" rejected")
	_check(points==scan._positions and colours==scan._colors and hits==scan._hits and sizes==scan._sizes,
		label+" cannot modify the model")
	_check(old.instances==scan.preview().instances,label+" cannot change the preview")

func _accept(scan: RefCounted, frame: Dictionary, point: Vector3, radius: float) -> void:
	frame.focus = {"point":point,"radius":radius}
	var points: PackedVector3Array = scan._positions.duplicate()
	var colours: PackedColorArray = scan._colors.duplicate()
	var hits: PackedInt32Array = scan._hits.duplicate()
	var sizes: PackedFloat32Array = scan._sizes.duplicate()
	var old_cell: float = scan._cell
	var began := Time.get_ticks_usec()
	var count: int = scan.add(frame)
	var elapsed := Time.get_ticks_usec()-began
	_check(count>=Scan.MIN_FOCUS and count==frame.focus_hits,"A new stereo measurement is required")
	_check(not frame.has("evidence") and frame.get("target")==scan._target,"A detail pass does not claim an entire view")
	_check(scan._cell==old_cell and scan._positions.size()<=Scan.MAX_VOXELS,"No global coarsening")
	var total := 0
	var fresh := 0
	var outside := 0
	var wrong_layer := 0
	var inverse: Transform3D = scan._origin.affine_inverse()
	var local := _space.affine_inverse()
	for i in scan._positions.size():
		if i<points.size() and scan._hits[i]==hits[i]:
			if points[i]!=scan._positions[i] or colours[i]!=scan._colors[i] or sizes[i]!=scan._sizes[i]: outside += 1
			continue
		var p: Vector3 = inverse*scan._positions[i]
		if p.distance_to(point)>radius+.00001: outside += 1
		if i<points.size() and (inverse*points[i]).distance_to(point)>radius+.00001: outside += 1
		if absf((local*p).z+Z)>.025: wrong_layer += 1
		total += scan._hits[i]-(hits[i] if i<points.size() else 0)
		if scan._colors[i].r>scan._colors[i].g: fresh += 1
	_check(total==count,"Each reported sample is a new observation")
	_check(outside==0 and wrong_layer==0,"Only selected surface can change")
	_check(fresh>0,"New camera colour survives fusion")
	print("Patch %.0f mm: %d hits, %d new voxels, %d outside, %d wrong layer, %.1f ms" % [
		1000*radius,count,scan._positions.size()-points.size(),outside,wrong_layer,elapsed/1000.0])

## A preview may select the centre of a hole using the depth of its rim.
## Leave a 35 mm gap in the first capture, and verify that only fresh
## observations from the second capture can repopulate it.
func _hole(scan: RefCounted, frame: Dictionary, point: Vector3) -> void:
	var patch := Scan.new()
	patch._origin = scan._origin
	patch._cell = scan._cell
	patch._radius = scan._radius
	patch._target = scan._target
	var anchor := patch._origin*point
	for i in scan._positions.size():
		var p: Vector3 = scan._positions[i]
		if p.distance_to(anchor)>=.035: patch._merge(p,scan._colors[i],scan._sizes[i],scan._hits[i])
	var begin := patch._positions.size()
	_accept(patch,frame.duplicate(),point,R)
	var restored := 0
	for i in range(begin,patch._positions.size()):
		if patch._positions[i].distance_to(anchor)<.030: restored += 1
	_check(restored>10,"Restore geometry inside a genuine hole")
	print("New voxels in the central 30 mm of a 35 mm hole: ",restored)

	# Preserve room for just two new voxels. Measured overlapping cells
	# can improve, but a detail pass must not discard the other 119998.
	for i in Scan.MAX_VOXELS-2-patch._positions.size():
		patch._merge(Vector3(4+i%400*.02,i/400*.02,0),Color.BLUE,.01,1)
	var before := patch._positions.size()
	var sample := frame.duplicate()
	sample.focus = {"point":point,"radius":R}
	_check(patch.add(sample)>0 and patch._cell==scan._cell and patch._positions.size()>=before \
		and patch._positions.size()<=Scan.MAX_VOXELS,"Saturated model cannot be globally coarsened by a patch")

## The stored hit is behind or in front of the actual surface. The rest
## of the old scan supplies a rim, never any new measurements.
func _depth_error(scan: RefCounted, close: Dictionary, point: Vector3, error: float, radius := R) -> void:
	var patch := Scan.new()
	patch._origin = scan._origin
	patch._cell = scan._cell
	patch._radius = scan._radius
	patch._target = scan._target
	var anchor := patch._origin*point
	for i in scan._positions.size():
		var p: Vector3 = scan._positions[i]
		if p.distance_to(anchor)>=.023: patch._merge(p,scan._colors[i],scan._sizes[i],scan._hits[i])
	var stale: Vector3 = point+close.pose.basis.z*error
	if error!=0.0: patch._merge(patch._origin*stale,Color.BLUE,.003,1)
	var n := patch._positions.size()
	var frame := close.duplicate()
	frame.focus = {"point":stale,"radius":radius}
	var count := patch.add(frame)
	var restored := 0
	var wrong := 0
	for i in range(n,patch._positions.size()):
		var p := patch._positions[i]
		if p.distance_to(anchor)<.022: restored += 1
		if absf((_space.affine_inverse()*patch._origin.affine_inverse()*p).z+Z)>.024: wrong += 1
	print("Old depth offset %.0f mm, radius %.0f mm: %d measured, %d restored, %d wrong layer" % [error*1000,radius*1000,count,restored,wrong])
	_check(count>=Scan.MIN_FOCUS and restored>=8 and wrong==0,"New measurement corrects signed depth error on a supported surface")

func _opening(scan: RefCounted, point: Vector3) -> void:
	var frame := _frame("opening")
	frame.focus = {"point":point,"radius":R}
	var before: PackedInt32Array = scan._hits.duplicate()
	var count: int = scan.add(frame)
	var wrong := 0
	var hidden := 0
	var local: Transform3D = _space.affine_inverse()*scan._origin.affine_inverse()
	for i in scan._positions.size():
		if i<before.size() and before[i]==scan._hits[i]: continue
		var p: Vector3 = local*scan._positions[i]
		if absf(p.z+Z)>.022: wrong += 1
		if Vector2(p.x-PATCH.x,p.y-PATCH.y).length()<.020: hidden += 1
	print("Physical opening: %d measured, %d rear hits, %d inside" % [count,wrong,hidden])
	_check(count>10 and wrong==0 and hidden==0,"A real opening must not acquire its background or be filled")

func _weak(scan: RefCounted, point: Vector3) -> void:
	var frame := _frame("weak")
	frame.focus = {"point":point,"radius":R}
	var before: PackedInt32Array = scan._hits.duplicate()
	var count: int = scan.add(frame)
	var left := 0
	var right := 0
	var empty := 0
	var local: Transform3D = _space.affine_inverse()*scan._origin.affine_inverse()
	for i in scan._positions.size():
		if i<before.size() and before[i]==scan._hits[i]: continue
		var p: Vector3 = local*scan._positions[i]
		if p.x<PATCH.x-.024: left += 1
		if p.x>PATCH.x+.024: right += 1
		if absf(p.x-PATCH.x)<.010: empty += 1
	print("Low texture strip: %d direct hits, left=%d, right=%d, centre=%d" % [count,left,right,empty])
	_check(left>10 and right>10 and empty==0,"Collect both measured sides without fabricating central measurements")

func _floor(first: Dictionary, close: Dictionary, point: Vector3) -> void:
	# Rotate the same textured plane into a horizontal surface. Supply
	# the support height and colour previously established by a wide view.
	var scan := Scan.new()
	var level := Transform3D(Basis(Vector3.RIGHT,-PI*.5),_space.origin)*_space.affine_inverse()
	var view := first.duplicate()
	view.pose = level*first.pose
	_check(scan.add(view)>0,"Fixture for measured floor")
	scan._floor_y = _space.origin.y-Z+.004
	scan._floor_rgb = Vector3(.77,.30,.21)
	view = close.duplicate()
	view.pose = level*close.pose
	view.focus = {"point":level*point,"radius":R}
	_reject(scan,view,"Known same-colour support plane")

func _initialize() -> void:
	var scan := Scan.new()
	var original := _frame("first")
	_check(scan.add(original)>0 and not original.has("focus_hits"),"Ordinary object scan")
	var model := scan.finish(120000)
	if model.is_empty():
		quit(1)
		return
	var selected := Vector3.ZERO
	var nearest := INF
	var target := _space*PATCH
	var world := scan._origin.affine_inverse()
	for i in model.points.size():
		var p: Vector3 = world*scan._positions[i]
		var distance := p.distance_squared_to(target)
		if distance<nearest:
			nearest = distance
			selected = scan.focus_world(model.points[i])
	_check(not scan._object_export.is_equal_approx(Basis.IDENTITY) and selected.distance_to(target)<.012,
		"Selected levelled model point maps back to the actual surface in tracking metres")
	var request := {"point":selected,"radius":R}
	var close := _frame("close")
	close.focus = request
	_check(Scan.new().add(close)==0 and close.focus_hits==0,"Cannot patch an empty scan")
	for mode in ["wall","block"]:
		var other := _frame(mode)
		other.focus = request
		_reject(scan,other,mode)
	var wrong := close.duplicate()
	wrong.pose = Transform3D(Basis(Vector3.UP,PI)*close.pose.basis,close.pose.origin)
	_reject(scan,wrong,"Target behind the camera")
	wrong = close.duplicate()
	wrong.focus = {"point":_space*Vector3(.185,.17,-Z),"radius":.02}
	_reject(scan,wrong,"Empty corner")
	wrong.focus = {"point":selected,"radius":INF}
	_reject(scan,wrong,"Invalid radius")
	var empty := Image.create(W,W,false,Image.FORMAT_RGB8)
	empty.fill(Color.GRAY)
	wrong = close.duplicate()
	wrong.left = empty
	wrong.right = empty
	_reject(scan,wrong,"Featureless stereo")
	_hole(scan,close,selected)
	_floor(original,close,selected)
	_depth_error(scan,close,selected,-.035)
	_depth_error(scan,close,selected,.035)
	_depth_error(scan,close,selected,-.045,.020)
	_depth_error(scan,close,selected,.045,.020)
	_depth_error(scan,close,selected,0,.020)
	var seen := Scan.new()
	_check(seen.add(_frame("opening"))>0,"Scan of a real opening")
	_opening(seen,selected)
	_weak(scan,selected)
	_opening(scan,selected)
	_accept(scan,close,selected,.02)
	_accept(scan,_frame("edge"),selected,R)
	_accept(scan,close,selected,.10)
	print("Scan patch: ",_failures," failures")
	quit(1 if _failures else 0)
