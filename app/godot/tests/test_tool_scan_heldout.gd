extends SceneTree
## Local GL test. Pass -- --export to write the synthetic training data, then
## -- --compare to evaluate held-fit.bin. Add --dim to both for a noisy
## curved surface with head-pose errors, or --appliance for a full orbit.
## Add --detail for the 1024px texture path. References never enter the scanner.
const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const Appliance := preload("res://tests/test_tool_scan_plain.gd")
const Raster := preload("res://scripts/model_viewer/gaussian_raster.gd")
const Codec := preload("res://scripts/photo_portrait_splat.gd")
const Reader := preload("res://scripts/model_viewer/gaussian_file.gd")
const F := 359.0
const BASELINE := .06345
# Yaw, elevation, exposure gain. Successive samples on either axis are 16° apart.
const TRAIN := [
	Vector3(0,0,1), Vector3(-16,0,.973), Vector3(16,0,1.032),
	Vector3(-32,0,1.016), Vector3(32,0,.978), Vector3(0,16,1.028), Vector3(0,-16,.962),
]
const HOLD := [Vector3(-8,7,1), Vector3(23,-8,1)]
const BARS := Rect2(-.176,-.126,.124,.252)
const PALE := Rect2(.032,.012,.144,.114)
var dest := ProjectSettings.globalize_path("res://../../build/toolbox/")
var failed := false
var dim := false
var orbit := false
var detail := false

class Replay:
	var input: PackedByteArray
	var cameras: PackedByteArray
	var output: PackedByteArray
	func toolbox_scan_refine(core: PackedByteArray, views: PackedByteArray) -> PackedByteArray:
		if core!=input or views!=cameras: return PackedByteArray()
		return output

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, message: String) -> bool:
	if not ok:
		failed = true
		push_error(message)
	return ok

static func _camera(v: Vector3) -> Transform3D:
	var axes := Basis(Vector3.UP,deg_to_rad(v.x))*Basis(Vector3.RIGHT,deg_to_rad(-v.y))
	return Transform3D(axes,axes.z*.84)

static func _orbit(angle: float, up: float) -> Transform3D:
	var pos := Appliance.CENTRE+Vector3.BACK.rotated(Vector3.UP,deg_to_rad(angle))*.94+Vector3.UP*up
	return Transform3D(Basis.looking_at(Appliance.CENTRE-pos),pos)

# A 420 × 340 mm chart. World-space texture and two bar pitches give a
# reference defined independently of scanner resolution and training pixels.
static func _chart(p: Vector2) -> Color:
	if PALE.has_point(p): return Color(.884,.874,.85)
	if BARS.has_point(p):
		var stripe := floori(p.x/(.008 if p.y>0 else .014))
		return Color(.19,.20,.23) if stripe&1 else Color(.87,.86,.83)
	var detail := hash(Vector2i((p/.009).floor()))
	var tile := hash(Vector2i((p/.027).floor()))
	var base := Color(.79,.48,.24) if tile&1 else Color(.33,.59,.50)
	var value := (.31*(detail&255)+.12*((tile>>1)&255))/255.0-.215
	return base+Color(value,value,value,0)

func _hit(origin: Vector3, ray: Vector3) -> Vector3:
	if not dim: return origin-ray*(origin.z/ray.z)
	# Front patch of a cylinder whose nearest point is the world origin.
	var radius := .34
	var a := ray.x*ray.x+ray.z*ray.z
	var b := origin.x*ray.x+(origin.z+radius)*ray.z
	var c := origin.x*origin.x+(origin.z+radius)*(origin.z+radius)-radius*radius
	var det := b*b-a*c
	if det<0: return Vector3.INF
	return origin-ray*((b+sqrt(det))/a)

func _eye(camera: Transform3D, gain: float, seed_value: int = 0, right: bool = false, scale: int = 1) -> Image:
	var side := 512*scale
	var image := Image.create(side,side,false,Image.FORMAT_RGB8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	var origin := camera.origin
	var step := camera.basis.x/(F*scale)
	var principal := (side-1)*.5
	for y in side:
		var start := camera.basis*Vector3(-principal/(F*scale),(principal-y+(.14 if right else 0.0))/(F*scale),-1)
		for x in side:
			var ray := start+step*x
			var hit := _hit(origin,ray)
			var color: Color
			if absf(hit.x)<=.21 and absf(hit.y)<=.17:
				color = _chart(Vector2(hit.x,hit.y))
			else:
				var wall := origin-ray*((origin.z+.91)/ray.z)
				var d := .18*float(hash(Vector2i((Vector2(wall.x,wall.y)/.022).floor()))&255)/255.0
				color = Color(.10+d,.23+d,.62+d)
			if dim: color *= .40
			if seed_value:
				var noise := (rng.randfn(0,.012) if dim else rng.randf_range(-.009,.009))+(.012 if right else .0)
				color = color*gain+Color(noise,noise,noise,0)
			image.set_pixel(x,y,color)
	return image

func _frame(i: int) -> Dictionary:
	if orbit:
		var pose := _orbit(i*22.5,.16 if i%2 else .0).translated_local(Vector3.LEFT*BASELINE*.5)
		var estimate := pose
		estimate.origin += Vector3(sin(i),cos(i),.0)*.0014
		estimate.basis *= Basis(Vector3.UP,.0018*sin(i))
		var packet := {"left":Appliance._eye(pose,false,390+i*2),"right":Appliance._eye(pose,true,391+i*2),
			"fx":F,"fy":F,"cx":255.5,"cy":255.5,"baseline":BASELINE,"pose":estimate}
		if detail: packet.detail_eye = Appliance._eye.bind(pose,false,390+i*2,2)
		return packet
	var view: Vector3 = TRAIN[i]
	var left := _camera(view).translated_local(Vector3.LEFT*BASELINE*.5)
	var right := left.translated_local(Vector3.RIGHT*BASELINE)
	var tracked := left
	if dim and i>0:
		tracked.origin += Vector3(sin(i),cos(i),0)*.001
		tracked.basis *= Basis(Vector3.UP,.002*sin(i*3.7))
	var result := {"left":_eye(left,view.z,371+2*i),"right":_eye(right,view.z,372+2*i,true),
		"fx":F,"fy":F,"cx":255.5,"cy":255.5,"baseline":BASELINE,"pose":tracked}
	if detail: result.detail_eye = _eye.bind(left,view.z,371+2*i,false,2)
	return result

func _write(name: String, data: PackedByteArray) -> void:
	var file := FileAccess.open(dest+name,FileAccess.WRITE)
	if not _check(file!=null,"Cannot open "+name): return
	_check(file.store_buffer(data),"Cannot write "+name)
	file.close()

func _fit_model(scan: RefCounted) -> Dictionary:
	var replay := Replay.new()
	replay.input = FileAccess.get_file_as_bytes(dest+"held-core.bin")
	replay.cameras = FileAccess.get_file_as_bytes(dest+"held-views.bin")
	replay.output = FileAccess.get_file_as_bytes(dest+"held-fit.bin")
	var result: Dictionary = scan.finalize_scan(null,replay)
	if not _check(result.fit_stats.optimized and scan._photos.views.is_empty(),"Stale fit or observations retained"): return {}
	print("Heldout final ",result.points.size())
	# Include 8-bit colour, orientation and opacity quantisation in the score.
	var file := "held-fit.splat"
	_write(file,Codec.encode(result.image,result.points.size(),1.0))
	var saved := Reader.new().read(dest+file,Scan.MAX_VOXELS)
	if not _check(saved.has("points") and saved.points.size()==result.points.size(),"Reopen failed"): return {}
	return saved

# Compare identical projected pixels in the centre of the chart, including gaps.
# A contrast of 1 means the measured white/black difference equals the reference.
func _measure_body(reference: Image, image: Image) -> Dictionary:
	var error := .0
	var count := 0
	var dark := 0
	for y in range(100,414):
		for x in range(100,414):
			var expected := reference.get_pixel(x,y)
			if expected.r<.42: continue # Blue wall and green floor
			var sample := image.get_pixel(x,y)
			var d := sample-expected
			error += 85*(absf(d.r)+absf(d.g)+absf(d.b))
			if expected.r-sample.r>.20: dark += 1
			count += 1
	return {"pixels":count,"rgb_mae_255":error/count,"dark":dark}

func _measure(pose: Transform3D, reference: Image, image: Image) -> Dictionary:
	var rgb_error := 0.0
	var total := 0
	var texture_error := 0.0
	var textured := 0
	var pale_sum := 0.0
	var pale_sq := 0.0
	var pale_n := 0
	var counts := Vector2.ZERO
	var bars := Vector2.ZERO
	var truth := Vector2.ZERO
	for y in range(128,384):
		for x in range(128,384):
			var ray := pose.basis*Vector3((x-255.5)/F,(255.5-y)/F,-1)
			var p := _hit(pose.origin,ray)
			if absf(p.x)>.18 or absf(p.y)>.13: continue
			var uv := Vector2(p.x,p.y)
			var sample := image.get_pixel(x,y)
			var target := reference.get_pixel(x,y)
			var delta := sample-target
			var error := 85.0*(absf(delta.r)+absf(delta.g)+absf(delta.b))
			rgb_error += error
			total += 1
			var luma := sample.get_luminance()*255
			if BARS.has_point(uv):
				var index := int(target.r>(.2 if dim else .5))
				counts[index] += 1
				bars[index] += luma
				truth[index] += target.get_luminance()*255
			elif PALE.grow(-.009).has_point(uv):
				pale_sum += luma
				pale_sq += luma*luma
				pale_n += 1
			elif not PALE.has_point(uv):
				texture_error += error
				textured += 1
	bars /= counts
	truth /= counts
	return {"pixels":total,"rgb_mae_255":rgb_error/total,"texture_mae_255":texture_error/textured,
		"contrast_ratio":(bars.y-bars.x)/(truth.y-truth.x),
		"pale_sigma_255":sqrt(maxf(0,pale_sq/pale_n-pow(pale_sum/pale_n,2)))}

func _run() -> void:
	dim = "--dim" in OS.get_cmdline_user_args()
	orbit = "--appliance" in OS.get_cmdline_user_args()
	detail = "--detail" in OS.get_cmdline_user_args()
	if detail: dest += "detail-tower/" if orbit else ("detail-dim/" if dim else "detail/")
	elif orbit: dest += "tower/"
	elif dim: dest += "dim/"
	DirAccess.make_dir_recursive_absolute(dest)
	var args := OS.get_cmdline_user_args()
	var scan := Scan.new()
	var hits := PackedInt32Array()
	for i in (16 if orbit else TRAIN.size()):
		hits.append(scan.add(_frame(i)))
	for view in scan._photos.views:
		_check(view.pitch==(8 if detail else 4),"Wrong training texture density")
		_check(view.rgb.get_size()==view.size*view.pitch,"Invalid cropped training observation")
	print("Heldout training hits=",hits," retained views=",scan._photos.views.size())
	var base := scan.finish(120000)
	var core := scan.finish(120000,null,true)
	if not _check(scan._photos.views.size()>=6 and not core.is_empty() and not base.is_empty(),"Insufficient training views"):
		quit(1)
		return
	_check(base.points==core.points,"Baseline and multi-view geometry differ")
	if "--export" in args:
		_write("held-core.bin",core.image.get_data().slice(0,core.points.size()*64))
		_write("held-views.bin",scan._photos.pack(scan._object_export))
	print("Heldout points=",core.points.size())
	var models := {"base":base,"core":core}
	if "--compare" in args:
		models.fit = _fit_model(scan)
	if DisplayServer.get_name()=="headless":
		_check("--export" in args and not "--compare" in args,"Use GL for held-out rendering")
		quit(int(failed))
		return
	if failed:
		quit(1)
		return
	var vp := SubViewport.new()
	vp.size = Vector2i(512,512)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(vp)
	var camera := Camera3D.new()
	vp.add_child(camera)
	camera.fov = rad_to_deg(2*atan(256.0/F))
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(.07,.084,.1)
	camera.environment = env
	var results := {}
	for i in HOLD.size():
		var v: Vector3 = HOLD[i]
		camera.transform = _orbit(-32 if i==0 else 72,.115) if orbit else _camera(v)
		var reference := Appliance._eye(camera.transform,false,917) if orbit else _eye(camera.transform,1.0)
		var suffix := "-%d.png"%i
		_check(reference.save_png(dest+"held-ref"+suffix)==OK,"Reference PNG failed")
		for name: String in models:
			var visual := Raster.new()
			visual.prepare(models[name],func(): return camera.global_transform)
			vp.add_child(visual)
			visual.global_transform = scan._origin.affine_inverse()*Transform3D(scan._object_export.inverse(),Vector3.ZERO)
			if name=="fit": visual.global_transform *= Transform3D(Basis(Vector3.RIGHT,Vector3.DOWN,Vector3.FORWARD),Vector3.ZERO)
			var deadline := Time.get_ticks_msec()+12000
			while visual.multimesh.visible_instance_count==0 and Time.get_ticks_msec()<deadline:
				await create_timer(.01).timeout
			_check(visual.multimesh.visible_instance_count!=0,"Raster sort timed out")
			for tick in 3: await RenderingServer.frame_post_draw
			var image := vp.get_texture().get_image()
			var key := "held-%s-%d"%[name,i]
			_check(image.save_png(dest+key+".png")==OK,"Render PNG failed")
			var metrics := _measure_body(reference,image) if orbit else _measure(camera.transform,reference,image)
			results[key] = metrics
			print(key," ",metrics)
			_check(metrics.rgb_mae_255<95.0,"No useful chart for "+key)
			if name=="fit":
				var before: Dictionary = results["held-base-%d"%i]
				_check(metrics.rgb_mae_255<before.rgb_mae_255,"Unseen-view error must fall")
				if orbit: _check(metrics.dark<before.dark,"Fewer dark spots on the casing")
				else: _check(metrics.contrast_ratio>before.contrast_ratio,"Stripes must remain distinct")
			visual.queue_free()
			await process_frame
	_write("held-metrics.json",JSON.stringify(results,"\t").to_utf8_buffer())
	vp.queue_free()
	await process_frame
	quit(int(failed))
