extends SceneTree
## A tilted monochrome appliance panel. Disparity is linear in the left
## image on a plane. Invert it for the right camera instead of shifting a
## noisy photograph, so that the two sensors share no read noise.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const W := 512
const F := 359.0
const BASELINE := .06345
const Z := .836
const SLOPE := .016
const CENTRE := (W-1)*.5
const STRIDE := 2
const GRID := Rect2i(42,42,86,86)
var failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		failures += 1

static func _eye(right: bool, noise: float, seed_value: int, blank := false) -> Image:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value*2+int(right)
	var data := PackedByteArray()
	data.resize(W*W)
	var shift := F*BASELINE/Z
	for y in W:
		var v := y+(.28 if right else 0.0)
		for x in W:
			var u := (x+shift-SLOPE*CENTRE)/(1.0-SLOPE) if right else float(x)
			var luma := 53.0 + (2.0 if right else 0.0)
			if not blank:
				# Skew the grain so the left eye's samples never all coincide
				# with cell boundaries. Pixel-aligned squares bias disparity.
				var grain := (hash(Vector2i(floori((u+.13*v)*.254),floori((v-.07*u)*.245)))&255)/255.0-.5
				var paint := (hash(Vector2i(floori(u*.085),floori(v*.085)))&255)/255.0-.5
				luma += 2.0*sin(u*.029+v*.008) + grain*10.0 + paint*6.0
				if v>110 and v<202 and u>102 and u<400:
					var slot := absf(fposmod(u+v*.026,14.0)-7.0)
					luma -= 26.0*(1.0-smoothstep(1.4,2.6,slot))
			data[y*W+x] = clampi(roundi(luma+rng.randfn(0,noise)),0,255)
	var image := Image.create_from_data(W,W,false,Image.FORMAT_L8,data)
	image.convert(Image.FORMAT_RGB8)
	return image

static func _half(eye: Image) -> Image:
	var copy := eye.duplicate() as Image
	copy.resize(W>>1,W>>1,Image.INTERPOLATE_BILINEAR)
	return copy

static func _nonzero(samples: PackedFloat32Array) -> int:
	var n := 0
	for d in samples:
		if d>0: n+=1
	return n

## Match the object mode through measured depth only. The completion
## and fusion stages cannot earn credit for interpolating an empty area.
static func _measure(left: Image, right: Image) -> Dictionary:
	var a := _half(left)
	var b := _half(right)
	var subtle := Scan._subtle(a,GRID,STRIDE)
	var bf := BASELINE*F*.5
	var samples := Scan._match(Scan._luma(a,subtle),Scan._luma(b,subtle),W>>1,STRIDE,GRID,ceili(bf/.23)+1)
	var raw := _nonzero(samples)
	Scan._refine(samples,left,right,STRIDE,GRID,subtle)
	var fine := _nonzero(samples)
	var depth := Scan._smooth(samples,GRID.size.x,true)
	for i in depth.size():
		var x := GRID.position.x+(i%GRID.size.x)*STRIDE
		var y := GRID.position.y+(i/GRID.size.x)*STRIDE
		if depth[i]<bf/2.0 or depth[i]>bf/.23 or not Scan._agrees(a,b,x,y,depth[i]): depth[i]=0
	Scan._remove_islands(depth,GRID.size.x)
	depth = Scan._denoise(depth,GRID.size.x)
	var direct := depth.duplicate()
	var added := Scan._rescue_dim(depth,left,right,a,b,STRIDE,GRID,ceili(bf/.23)+1,bf)
	var changed := 0
	var errors := PackedFloat32Array()
	var new_errors := PackedFloat32Array()
	var new_outliers := 0
	var outliers := 0
	var vent := 0
	var paint := 0
	for i in depth.size():
		if depth[i]<=0: continue
		var x := (GRID.position.x+(i%GRID.size.x)*STRIDE)*2+.5
		var y := (GRID.position.y+(i/GRID.size.x)*STRIDE)*2+.5
		var truth := F*BASELINE/(F*BASELINE/Z+SLOPE*(x-CENTRE))
		var mm := 1000.0*absf(bf/depth[i]-truth)
		if direct[i]>0:
			if depth[i]!=direct[i]: changed += 1
		else:
			new_errors.append(mm)
			if mm>30: new_outliers+=1
		errors.append(mm)
		if mm>30: outliers+=1
		elif y>110 and y<202 and x>102 and x<400: vent+=1
		else: paint+=1
	errors.sort()
	new_errors.sort()
	var n := errors.size()
	return {"subtle":subtle,"coarse":raw,"refined":fine,"kept":n,
		"direct":_nonzero(direct),"added":added,"changed":changed,"new_outliers":new_outliers,
		"new_p50":snappedf(new_errors[added>>1],.01) if added else -1,
		"new_p95":snappedf(new_errors[floori(added*.95)],.01) if added else -1,
		"matched_pct":snappedf(100.0*n/GRID.get_area(),.01),"vent_ok":vent,"paint_ok":paint,
		"p50_mm":snappedf(errors[n>>1],.01) if n else -1,
		"p95_mm":snappedf(errors[floori(n*.95)],.01) if n else -1,"outside_30mm":outliers}

func _gates() -> void:
	var left := _eye(false,2.5,1907)
	var right := _eye(true,2.5,1907)
	var photo := _half(left)
	var pair := _half(right)
	var bf := BASELINE*F*.5
	var depth := PackedFloat32Array()
	depth.resize(GRID.get_area())
	for i in ceili(depth.size()*.13): depth[i] = 14.0
	_check(Scan._rescue_dim(depth,left,right,photo,pair,STRIDE,GRID,ceili(bf/.23)+1,bf)==0,"Skip already populated frames")
	depth.fill(0)
	photo.fill(Color.WHITE)
	pair.fill(Color.WHITE)
	_check(Scan._rescue_dim(depth,left,right,photo,pair,STRIDE,GRID,ceili(bf/.23)+1,bf)==0,"Skip bright frames")

func _initialize() -> void:
	_gates()
	for sample in [1907,875]:
		for noise in [0.75,2.5,4.5]:
			var m := _measure(_eye(false,noise,sample),_eye(true,noise,sample))
			print("Panel seed ",sample," noise ",noise," ",m)
			_check(m.changed==0 and m.kept==m.direct+m.added,"Keep every previous disparity unchanged")
			_check(m.added>100 and m.paint_ok>=50 and m.vent_ok>=Scan.MIN_VALID,"Recover real measurements on both paint and vents")
			_check(m.new_p50<10 and m.new_p95<30 and m.new_outliers*20<m.added,"Rescued depth must agree with the known plane")
	var empty := _measure(_eye(false,4.5,1907,true),_eye(true,4.5,1907,true))
	print("Blank panel ",empty)
	_check(empty.kept<Scan.MIN_VALID,"Independent sensor noise cannot establish a surface")
	print("Low-light stereo: ",failures," failures")
	quit(1 if failures else 0)
