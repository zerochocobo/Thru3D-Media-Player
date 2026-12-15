extends SceneTree
## Reproject a real multi-view scan into an independent view. In contrast
## to a point count, this tests how much of each surface can actually be seen.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const Codec := preload("res://scripts/photo_portrait_splat.gd")
const Reader := preload("res://scripts/model_viewer/gaussian_file.gd")
const W := 512
const F := 359.0
const C := (W-1)*.5
const BASELINE := .06345
const FRONT := .84
const WALL := 3.35
const HALF := Vector2(.21,.18)
const OFFSETS := [0.0,-.063,-.132,.080,.158]
var _failures := 0
var _directory := ProjectSettings.globalize_path("res://../../build/toolbox/scan-quality")

func _check(condition: bool, label: String) -> void:
	if not condition:
		push_error(label)
		_failures += 1

## A printed target with large solid areas, and a wall with alternating
## panels. The image is sampled in metres, independently for each eye.
static func _print_color(u: float, v: float, card: bool) -> Color:
	if card:
		if absf(u) > .19 or absf(v) > .16: return Color("db4727")
		if absf(v+.105) < .014 and absf(u) < .13: return Color("ffd552")
		if absf(u) < .105 and absf(v-.036) < .088:
			if u*u+(v-.036)*(v-.036)<.042*.042: return Color("21334d")
			return Color("f37733")
		return Color("f9e9ae")
	return Color("5a8f9c") if ((floori(u/.52)+floori(v/.58))&1) else Color("315677")

static func _eye(pose: Transform3D, right: bool, seed_value: int) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var image := Image.create(W,W,false,Image.FORMAT_RGB8)
	var from := pose.origin+pose.basis.x*(BASELINE if right else 0.0)
	for y in W:
		var skew := .45 if seed_value%4==2 else .24
		var left := pose.basis*Vector3(-C/F,(C-y+(skew if right else .0))/F,-1)
		var step := pose.basis.x/F
		for x in W:
			var ray := left+step*x
			var p := from-ray*((from.z+FRONT)/ray.z)
			var card := absf(p.x)<=HALF.x and absf(p.y)<=HALF.y
			if not card: p = from-ray*((from.z+WALL)/ray.z)
			var color := _print_color(p.x,p.y,card)
			var q := Vector2(p.x,p.y)/(.011 if card else .043)
			var mark := float(hash(Vector2i(q.floor()))&255)/255.0-.5
			var texture := mark*(.12 if absf(q.x+q.y)>8.0 else .018)
			var exposure := (.019 if right else .0)+rng.randf_range(-.009,.009)
			var value := exposure+texture
			image.set_pixel(x,y,color+Color(value,value,value,0))
	return image

func _assess(scan: RefCounted, scene: bool) -> void:
	var label := "scene" if scene else "object"
	var model: Dictionary = scan.finish(120000)
	_check(not model.is_empty(),label+" produces a usable model")
	if model.is_empty(): return
	var data := Codec.encode(model.image,model.points.size(),1.0)
	var path := _directory.path_join(label+".splat")
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_buffer(data)
	file.close()
	var reopened := Reader.new().read(path,120000)
	_check(reopened.has("points") and reopened.points.size()==model.points.size(),"Export keeps every point")
	if not reopened.has("points"): return
	var image := Image.create(W,W,false,Image.FORMAT_RGB8)
	var texels: PackedFloat32Array = reopened.image.get_data().to_float32_array()
	var depth_map := PackedFloat32Array()
	depth_map.resize(W*W)
	depth_map.fill(INF)
	var bad := 0
	var total: int = model.points.size()
	# Unseen view between two capture positions. Use the 2-sigma footprint
	# of each exported Gaussian for a deterministic CPU visibility mask.
	var camera := Vector3(.043,.012,.0)
	for i in total:
		var p: Vector3 = reopened.points[i]*Vector3(1,-1,-1)-Vector3(BASELINE*.5,0,0)-camera
		var depth := -p.z
		if absf(depth-FRONT)>.04 and (not scene or absf(depth-WALL)>.22): bad += 1
		if depth<=0: continue
		var offset := i*16
		var color := Color(texels[offset+12],texels[offset+13],texels[offset+14])
		var u := C+F*p.x/depth
		var v := C-F*p.y/depth
		var radius := 2.0*sqrt(texels[offset+4])*F/depth
		for y in range(maxi(0,ceili(v-radius)),mini(W,floori(v+radius)+1)):
			for x in range(maxi(0,ceili(u-radius)),mini(W,floori(u+radius)+1)):
				if (x-u)*(x-u)+(y-v)*(y-v)>radius*radius or depth_map[y*W+x]<=depth: continue
				depth_map[y*W+x] = depth
				image.set_pixel(x,y,color)
	image.save_png(_directory.path_join(label+".png"))
	var expected := [0,0]
	var usable := [0,0]
	for y in range(56,W-56):
		for x in range(56,W-56):
			var uv := Vector2(x-C,C-y)/F
			var xy := uv*FRONT+Vector2(camera.x,camera.y)
			var delta := xy.abs()-HALF
			var edge := maxf(delta.x,delta.y)
			if absf(edge)<.01: continue
			var card := edge<0
			if not card and not scene: continue
			var id := 0 if card else 1
			expected[id] += 1
			var d := FRONT if card else WALL
			if absf(depth_map[y*W+x]-d)>(.04 if card else .22): continue
			var p := uv*d+Vector2(camera.x,camera.y)
			var diff := image.get_pixel(x,y)-_print_color(p.x,p.y,card)
			if Vector3(diff.r,diff.g,diff.b).length()<.22: usable[id] += 1
	var front := float(usable[0])/int(expected[0])
	var wall := float(usable[1])/maxi(1,expected[1])
	print("%s %d splats, cell=%.4f, front %.2f%%, wall %.2f%%, bad %.2f%% bounds " % [
		label,total,scan._cell,100*front,100*wall,100.0*bad/total],model.bounds)
	# A room uses a coarser sampling grid. On a 42 cm card its 13 mm
	# voxels span several pixels along the printed contours.
	_check(front>(.78 if scene else .85),label+" foreground coverage with correct depth and colour")
	if scene: _check(wall>.80,"Wall coverage with correct depth and colour")
	_check(bad<total*(.035 if scene else .025),label+" outliers")
	_check(model.bounds.size.z<(.09 if not scene else 3.1),label+" outliers do not shrink the model in hand")

## Four walls at 1.8 m. Isolate the loss due to voxel reduction and splat
## size from optical matching errors. Project the filtered 12 cm stripes
## back onto the source sinusoid (analytical Gaussian frequency response).
func _room_budget() -> void:
	var scan := Scan.new()
	scan._scene = true
	scan._cell = .013
	var k := TAU/.12
	var pitch := 1.8*3/F
	var samples := 0
	for wall in 4:
		var axes := Basis(Vector3.UP,wall*PI*.5)
		for y in 160:
			for x in 240:
				var p := Vector3((x+.5)*.015-1.8,(y+.5)*.015-1.2,-1.8)
				var c := .5+.4*sin(k*p.x)
				scan._merge(axes*p,Color(c,c,c),.72*pitch,1)
				samples += 1
				if scan._cells.size()>=Scan.MAX_VOXELS: scan._coarsen()
	var model := scan.finish(Scan.MAX_VOXELS)
	var texels: PackedFloat32Array = model.image.get_data().to_float32_array()
	var modulation := .0
	var expected := .0
	var sigma := .0
	var n := 0
	for i in model.points.size():
		var p: Vector3 = model.points[i]
		if p.z> -1.795 or absf(p.x)>1.68: continue
		var reference := sin(k*p.x)
		var variance := texels[i*16+4]
		modulation += (texels[i*16+12]-.5)*reference*exp(-.5*k*k*variance)
		expected += .4*reference*reference
		sigma += sqrt(variance)
		n += 1
	print("Room %d samples -> %d splats, cell=%.1f mm sigma=%.2f mm modulation=%.1f%%" % [
		samples,model.points.size(),scan._cell*1000,1000*sigma/n,100*modulation/expected])
	_check(scan._cell>.016 and scan._positions.size()<=Scan.MAX_VOXELS,"Room crosses the coarsening threshold")
	_check(model.bounds.size.distance_to(Vector3(3.6,2.4,3.6))<.06,"All four walls survive reduction")
	_check(modulation/expected>.65,"Wall texture survives voxel reduction")

func _evidence_limits() -> void:
	var scan := Scan.new()
	scan._target = Vector3(0,.15,0)
	scan._radius = .3
	scan._floor_y = .005
	var points := PackedVector3Array()
	var ids := PackedInt32Array()
	var direct := PackedFloat32Array()
	var size := Vector2i(16,16)
	for y in size.y:
		for x in size.x:
			ids.append(ids.size())
			points.append(Vector3(x*.01,0,y*.01))
			direct.append(1.0 if x%4==0 and y%4==0 else .0)
	var eye := Vector3(0,.25,.9)
	var sparse := scan._evidence(ids,direct,points,size,eye)
	_check(sparse.measured==16 and sparse.area==0 and not sparse.bottom,"One real sample per tile cannot claim coverage")
	direct.fill(1.0)
	var ground := scan._evidence(ids,direct,points,size,eye)
	_check(ground.measured==256 and ground.area==16 and not ground.bottom,"Floor alone cannot claim the bottom of an object")
	for i in ids.size():
		points[i].y = .25-.25*float(i/size.x)/15
		if i/size.x>=8: direct[i] = 0
	var filled := scan._evidence(ids,direct,points,size,eye)
	_check(filled.measured==128 and filled.area==8 and not filled.bottom,"A synthesized lower half cannot count as a measured base")

func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(_directory)
	_evidence_limits()
	_room_budget()
	var item := Scan.new()
	var room := Scan.new()
	for i in OFFSETS.size():
		var dx: float = OFFSETS[i]
		var axes := Basis(Vector3.UP,atan2(dx,FRONT))
		var pose := Transform3D(axes,Vector3(dx,0,0)-axes.x*(BASELINE*.5))
		var frame := {"pose":pose,"fx":F,"fy":F,"cx":C,"cy":C,"baseline":BASELINE,
			"left":_eye(pose,false,399+i*2),"right":_eye(pose,true,400+i*2)}
		if i==0: frame.left.save_png(_directory.path_join("input.png"))
		var start := Time.get_ticks_msec()
		var a := item.add(frame)
		print("Card view ",i," evidence ",frame.get("evidence",{}))
		var evidence: Dictionary = frame.get("evidence",{})
		_check(evidence.get("bottom",false) and evidence.get("area",0)>=10,"Framed vertical card does not require a ground plane")
		if i==0: _check(item.finish(120000).points==item._positions,"A straight-on scan preserves orientation")
		var object_pct := int(frame.get("matched_pct",-1))
		frame.scene = true
		var b := room.add(frame)
		_check(not frame.has("evidence"),"An unrelated scan cannot reuse the previous evidence")
		var room_pct := int(frame.get("matched_pct",-1))
		print("Pair %d object=%d (%d%%) scene=%d (%d%%) total %d ms" % [i,a,object_pct,b,room_pct,Time.get_ticks_msec()-start])
		_check(object_pct>0 and object_pct<100 and room_pct>0 and room_pct<100,"Measured depth coverage")
		_check(a>0 and b>0,"Stereo alignment for pair %d"%i)
	_assess(item,false)
	_assess(room,true)
	print("Tool scan quality: ",_failures," failures")
	quit(1 if _failures else 0)
