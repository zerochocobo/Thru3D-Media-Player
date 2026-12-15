extends SceneTree
## A textured 340 × 280 mm panel cut through to reveal a distant backdrop.
## Compare exact repeats with observations from several sides of the normal.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const F := 359.0
const BASELINE := .06345
const HOLE := Rect2(.045,-.060,.075,.120)
const VIEWS := [
	# Yaw, pitch and subpixel calibration residual in the right image.
	Vector3(0,0,0), Vector3(-8,3,.17), Vector3(9,-4,-.18),
	Vector3(15,6,.12), Vector3(-16,-5,-.14),
]
const W := 340
const H := 280
const BELT := Rect2i(38,38,150,204) # More than 25 mm from any edge.
const OPEN := Rect2i(226,91,53,98) # 11 mm inside the opening.
var failures := 0

func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

static func _eye(pose: Transform3D, right: bool, residual: float, seed_value: int) -> Image:
	# Default is the harder case. Move the wall beyond the capture volume
	# with -- --far-wall to isolate repeated surface measurements.
	var gap := .90 if "--far-wall" in OS.get_cmdline_user_args() else .52
	var image := Image.create(512,512,false,Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var origin := pose.origin + pose.basis.x*(BASELINE if right else 0.0)
	var step := pose.basis.x/F
	for y in 512:
		var left := pose.basis*Vector3((-255.5+(residual if right else 0.0))/F,(255.5-y+(.16 if right else 0.0))/F,-1)
		for x in 512:
			var ray := left+step*x
			var p := origin-ray*(origin.z/ray.z)
			var color := Color(.77,.51,.26)
			if absf(p.x)>.17 or absf(p.y)>.14 or HOLE.has_point(Vector2(p.x,p.y)):
				p = origin-ray*((origin.z+gap)/ray.z)
				color = Color(.17,.31,.76)
			var fine := float(hash(Vector2i((Vector2(p.x,p.y)/.009).floor())) & 255)/255.0
			var coarse := float(hash(Vector2i((Vector2(p.x,p.y)/.026).floor())) & 255)/255.0
			var detail := (fine-.5)*.31+(coarse-.5)*.14+rng.randf_range(-.009,.009)+(.014 if right else .0)
			image.set_pixel(x,y,color+Color(detail,detail,detail,0))
	return image

static func _frame(index: int) -> Dictionary:
	var view: Vector3 = VIEWS[index]
	if "--mild" in OS.get_cmdline_user_args(): view.z *= .5
	var axes := Basis(Vector3.UP,deg_to_rad(view.x))*Basis(Vector3.RIGHT,deg_to_rad(-view.y))
	var pose := Transform3D(axes,axes.z*.84-axes.x*(BASELINE*.5))
	return {"left":_eye(pose,false,view.z,701+2*index),"right":_eye(pose,true,view.z,702+2*index),
		"fx":F,"fy":F,"cx":255.5,"cy":255.5,"baseline":BASELINE,"pose":pose}

static func _fraction(mask: PackedByteArray, rect: Rect2i) -> float:
	var hits := 0
	for y in range(rect.position.y,rect.end.y):
		for x in range(rect.position.x,rect.end.x):
			hits += mask[y*W+x]
	return float(hits)/rect.get_area()

static func _percentile(values: PackedFloat32Array, q: float) -> float:
	if values.is_empty(): return 0.0
	values.sort()
	return values[floori((values.size()-1)*q)]

## Project exported splats at normal incidence. Approximate the front
## coverage with a circular mask at twice the projected horizontal sigma.
## Depth ranges are measured per 6 mm square, not over unrelated silhouettes.
static func _measure(scan: RefCounted, label: String) -> Dictionary:
	var model: Dictionary = scan.finish(120000)
	if model.is_empty(): return {}
	var points: PackedVector3Array = model.points
	var data: PackedFloat32Array = model.image.get_data().to_float32_array()
	var sigmas := PackedFloat32Array()
	var thickness := PackedFloat32Array()
	var mask := PackedByteArray()
	mask.resize(W*H)
	var through := 0
	var bridges := 0
	var background := 0
	var tiles := {}
	for i in points.size():
		var p: Vector3 = scan.focus_world(points[i])*1000.0
		var at := Vector2(p.x+170,p.y+140)
		var pixel := Vector2i(at.floor())
		var sigma := 1000.0*sqrt(maxf(0.0,data[i*16+4]))
		if p.z < -300: background += 1
		if OPEN.has_point(pixel):
			if absf(p.z)<35: bridges += 1
			else: through += 1
		if BELT.has_point(pixel) and absf(p.z)<35:
			sigmas.append(sigma)
			var tile := (pixel-BELT.position)/6
			var span: Vector2 = tiles.get(tile,Vector2(p.z,p.z))
			tiles[tile] = Vector2(minf(p.z,span.x),maxf(p.z,span.y))
		if not OPEN.grow(15).has_point(pixel) and not BELT.grow(15).has_point(pixel): continue
		# Count any occlusion of the hole, but do not let the wall conceal
		# gaps on the front face.
		if absf(p.z)>35 and not OPEN.grow(15).has_point(pixel): continue
		var r := mini(15,ceili(sigma*2))
		for y in range(pixel.y-r,pixel.y+r+1):
			for x in range(pixel.x-r,pixel.x+r+1):
				if Vector2(x+.5,y+.5).distance_squared_to(at)<=4*sigma*sigma: mask[y*W+x] = 1
	for span: Vector2 in tiles.values(): thickness.append(span.y-span.x)
	var stats := {"total":points.size(),"belt":sigmas.size(),"sigma_mm":_percentile(sigmas,.5),
		"coverage":_fraction(mask,BELT),"hole_filled":_fraction(mask,OPEN),
		"bridges":bridges,"deep_in_hole":through,"background":background,
		"thickness_mm":_percentile(thickness,.5),"p90_mm":_percentile(thickness,.9)}
	print("Planar ",label," ",stats)
	return stats

func _initialize() -> void:
	var first := _frame(0)
	var repeat := Scan.new()
	_check(repeat.add(first)>0,"The panel is measurable in a single view")
	var one := _measure(repeat,"single")
	if one.is_empty():
		quit(1)
		return
	for i in 5: repeat.add(first.duplicate())
	var same := _measure(repeat,"six identical")
	var scan := Scan.new()
	scan.add(first.duplicate())
	for i in range(1,VIEWS.size()):
		var frame := _frame(i)
		_check(scan.add(frame)>0,"The overlapping view %d contributes points"%i)
	var many := _measure(scan,"five perspectives")
	if same.is_empty() or many.is_empty():
		_check(false,"The repeated and multi-view models must both be present")
		quit(1)
		return
	_check(same.total<=one.total*1.05 and same.sigma_mm>=one.sigma_mm*.96,"Repeating one frame cannot manufacture detail")
	_check(many.coverage>=one.coverage-.015 and many.coverage>.90,"Refinement retains the covered surface")
	_check(one.hole_filled<.03 and same.hole_filled<.03 and many.hole_filled<.03,"A real opening remains clear")
	_check(many.background<many.total*.005,"The backdrop remains outside the model")
	_check(many.sigma_mm<one.sigma_mm*.94,"Independent evidence permits smaller splats")
	_check(many.belt<one.belt*2.0 and many.p90_mm<9.0,"Overlapping measurements fuse into one thin surface")
	print("Planar scan: ",failures," failures")
	quit(1 if failures else 0)
