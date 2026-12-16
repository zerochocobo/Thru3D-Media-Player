extends SceneTree

const Scan := preload("res://scripts/toolbox/tool_scan.gd")
const Preview := preload("res://scripts/toolbox/tool_scan_preview.gd")
const Codec := preload("res://scripts/photo_portrait_splat.gd")
const Reader := preload("res://scripts/model_viewer/gaussian_file.gd")
var failures := 0
var checks := 0

func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failures += 1
		push_error(message)

## Two textured planes at known distances. Translation of one baseline moves
## the near (red) card by 12 px, the far (blue) wall by only 3 px.
func _image(offset: int) -> Image:
	var img := Image.create(256,192,false,Image.FORMAT_RGB8)
	for y in 192:
		for x in 256:
			var u := x+offset*12
			var card := u>=92 and u<=174 and y>=60 and y<=132
			if not card: u = x+offset*3
			var t := float(hash(Vector2i(u,y)) & 255)/255.0
			img.set_pixel(x,y,Color(.4+.6*t,.35*t,.25*t) if card else Color(.3*t,.44*t,.35+.65*t))
	return img

func _pair(index: int, scene: bool) -> Dictionary:
	return {"left":_image(index),"right":_image(index+1),"pose":Transform3D(Basis.IDENTITY,Vector3(.06*index,0,0)),
		"fx":128.0,"fy":128.0,"cx":127.5,"cy":95.5,"baseline":.06,"scene":scene}

func _fractional() -> void:
	# 7.75 matching pixels, non-integer disparity and different exposure
	# between sensors. The sensor is twice the working resolution.
	var frames := []
	for eye in 2:
		var image := Image.create(512,384,false,Image.FORMAT_RGB8)
		for y in 384:
			for x in 512:
				var u := (x+eye*15.5)/4.0
				var a := float(hash(Vector2i(floori(u),y/4)) & 255)/255.0
				var b := float(hash(Vector2i(floori(u)+1,y/4)) & 255)/255.0
				var shade := lerpf(a,b,u-floorf(u))*.75+.05+eye*.045
				image.set_pixel(x,y,Color(shade,shade,shade))
		frames.append(image)
	var frame := {"left":frames[0],"right":frames[1],"pose":Transform3D.IDENTITY,"fx":256.0,
		"fy":256.0,"cx":255.5,"cy":191.5,"baseline":.06,"scene":false}
	var scanner := Scan.new()
	var start := Time.get_ticks_msec()
	var n := scanner.add(frame)
	var elapsed := Time.get_ticks_msec()-start
	print("Subpixel surface ",n," points, ",frame.get("distance",0),"m, ",elapsed,"ms")
	check(n>4500 and absf(float(frame.get("distance",0))-15.36/15.50)<.04,"Metric depth, detail sampling, exposure shift")

func _large_room() -> void:
	# Identical textured bays on a long wall. A headset pitched down at
	# the first bay must not tilt the entire room or clip the other end.
	var scanner := Scan.new()
	var frame := _pair(0,true)
	var yaw := Basis(Vector3.UP,.7)
	var start := Vector3(-3,1.6,5)
	frame.pose = Transform3D(yaw*Basis(Vector3.RIGHT,deg_to_rad(-11.2)),start)
	check(scanner.add(frame)>0,"Tilted first view is accepted")
	check(scanner._origin.basis.is_equal_approx(yaw.inverse()),"Scene keeps gravity and initial heading")
	var initial := scanner.finish(120000)
	if initial.is_empty(): return
	for bay in range(1,9):
		frame.pose.origin = start + yaw.x*(3.0*bay)
		check(scanner.add(frame)>0,"Translated scene view %d" % bay)
	var room := scanner.finish(120000)
	check(room.points.size()<=120000,"Large scene respects the headset budget")
	var extension: float = room.bounds.size.x-initial.bounds.size.x
	check(absf(extension-24.0)<.15,"View-depth limit does not crop a long scan")
	var bytes := Codec.encode(room.image,room.points.size(),1.0)
	var path := "user://scan-large-room.splat"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()
	var result := Reader.new().read(path,120000)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	check(not result.has("error") and result.points.size()==room.points.size() and absf(result.bounds.size.x-room.bounds.size.x)<.1,
		"Saved and reopened scene spans all camera positions")
	print("Large scene ",room.points.size()," splats, ",room.bounds.size," m, ",bytes.size()," bytes")
	var vertical := Scan.new()
	frame.pose = Transform3D(yaw*Basis(Vector3.RIGHT,PI*.5),start)
	check(vertical.add(frame)>0 and vertical._origin.basis.is_equal_approx(yaw.inverse()),"Vertical start uses camera right for heading")

func _ground() -> void:
	var positions := PackedVector3Array()
	var ids := PackedInt32Array()
	for y in 30:
		for x in 20:
			positions.append(Vector3(.02*x-.2,-.12,-1.2+.01*y))
			if y>0 and y<29: ids.append(y*20+x)
	var cutoff := Scan._support_plane(positions,ids,20,Vector3(0,0,-1),.25)
	check(cutoff>-.12 and cutoff<-.095,"Flat support under the subject is removed")

## Project real scan samples against light and dark surfaces. Desktop GL
## verifies the instanced path while headless runs exercise geometry and reset.
func _preview(snapshot: Dictionary) -> void:
	var view := SubViewport.new()
	view.size = Vector2i(1080,720)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.fov = 60
	view.add_child(camera)
	var panel := Node3D.new()
	view.add_child(panel)
	var dots := Preview.new()
	panel.add_child(dots)
	dots.apply_snapshot(snapshot, 2.0)
	panel.position = Vector3(5,4,3)
	check(dots.visible and dots.global_position == Vector3.ZERO and dots.global_basis.get_scale().is_equal_approx(Vector3.ONE * 2),
		"Preview stays in the tracking frame and follows XR world scale")
	check(dots.multimesh.visible_instance_count == snapshot.visible, "One instance per sampled voxel")
	if DisplayServer.get_name() != "headless":
		for side in [-1, 1]:
			var plane := MeshInstance3D.new()
			var quad := QuadMesh.new()
			quad.size = Vector2(3, 4)
			plane.mesh = quad
			plane.position = Vector3(1.5*side, 0, -2)
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.albedo_color = Color("192331") if side == -1 else Color("f0ede9")
			plane.material_override = mat
			view.add_child(plane)
		dots._process(1.0)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		var path := ProjectSettings.globalize_path("res://../../build/toolbox")
		DirAccess.make_dir_recursive_absolute(path)
		image.save_png(path.path_join("scan-preview.png"))
		var lit := 0
		var shaded := 0
		for y in range(195,525):
			for x in range(390,690):
				var c := image.get_pixel(x,y)
				if x<540 and c.g>.35: lit += 1
				if x>=540 and c.r<.76: shaded += 1
		print("Visible pixels, dark and bright surfaces: ",lit," / ",shaded)
		check(lit>300 and shaded>300 and lit+shaded<30000,"Dots show against both backgrounds without hiding the subject")
	dots.reset()
	check(not dots.visible and dots.multimesh==null,"Reset releases the sample buffer")
	view.free()

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var scan := Scan.new()
	check(scan.add({})==0 and scan.finish(300000).is_empty(),"Missing frames cannot create a model")
	var first := _pair(0,false)
	var second := _pair(1,false)
	var invalid := first.duplicate()
	invalid.baseline = 0
	check(scan.add(invalid)==0,"Monocular inputs must be rejected")
	invalid.baseline = .06
	invalid.fx = NAN
	check(scan.add(invalid)==0,"Invalid calibration must be rejected")
	invalid.fx = first.fx
	invalid.right = first.left
	check(scan.add(invalid)==0,"No disparity must reject identical frames")
	invalid = first.duplicate()
	invalid.erase("pose")
	check(scan.add(invalid)==0,"Missing tracking pose must be rejected")
	invalid.right = _image(0)
	invalid.left = _image(0)
	invalid.left.fill(Color.GRAY)
	invalid.right.fill(Color.GRAY)
	check(scan.add(invalid)==0,"Flat walls must not yield arbitrary depths")
	check(scan.preview().is_empty(), "No preview until a valid match")
	var start := Time.get_ticks_msec()
	var n := scan.add(first)
	check(first.evidence.kept>=first.evidence.measured and first.evidence.measured>0,"Object measurements exclude filled cells")
	var elapsed := Time.get_ticks_msec()-start
	check(n>500 and absf(float(first.get("distance",0))-.64)<.01,"Near centre has calibrated metric depth")
	var model := scan.finish(120000)
	if not model.is_empty():
		var size: Vector3 = model.bounds.size
		check(absf(size.x-.41)<.05 and absf(size.y-.36)<.05,"Static object crop excludes background")
		check(size.z<.055 and absf(model.bounds.get_center().z+.64)<.015,"Geometry faces camera -Z")
		var count: int = model.points.size()
		var before := scan.preview()
		check(before.count==count and before.visible>0 and before.visible <= Scan.PREVIEW_LIMIT,
			"Preview reports full model count but limits visible instances")
		check(before.instances==scan.preview().instances, "Sampling is stable for a static scan")
		await _preview(before)
		var m := scan.add(second)
		var fused := scan.finish(300000)
		var after := scan.preview()
		var fresh := 0
		for i in after.visible:
			fresh += int(after.instances[i*16+15])
		check(fresh>0 and fresh<after.visible and before.instances[15]==1, "New coverage flashes without mutating previous snapshots")
		print("Object ",n,", ",m," → ",fused.points.size()," splats in ",elapsed," ms (first pair), ",fused.bounds)
		check(m>500 and fused.points.size()<count+m,"World-space voxel fusion merges overlap")
		check(absf(fused.bounds.get_center().x-model.bounds.get_center().x)<.01 and fused.bounds.size.x-size.x<.02,"Camera translation must not displace the subject")
		var reduced := scan.finish(111)
		check(reduced.points.size()==111 and reduced.image.get_width()==Codec.WIDTH,"Viewer budget is respected")
		var bytes := Codec.encode(fused.image,fused.points.size(),1.0)
		var path := "user://scan-test.splat"
		var file := FileAccess.open(path,FileAccess.WRITE)
		file.store_buffer(bytes)
		file.close()
		var result := Reader.new().read(path,120000)
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		check(not result.has("error") and result.points.size()==fused.points.size(),"Round-trip through production .splat reader")
		if result.has("image"):
			var c: Color = result.image.get_pixel(3,0)
			check(c.r>c.b,"Captured object colour survives export")
		var rear := first.duplicate()
		rear.pose = Transform3D(Basis(Vector3.UP,PI),Vector3(.06,0,-1.44))
		check(scan.add(rear)>500,"Reverse view collected")
		var both := scan.finish(300000)
		check(absf(both.bounds.size.z-.16)<.05,"Rotation and translation place the back surface behind the front")
		scan._coarsen()
		var coarse := scan.finish(300000)
		check(scan.preview().count==coarse.points.size(), "Preview follows voxel budget reduction")
		check(coarse.points.size()<both.points.size() and coarse.bounds.size.distance_to(both.bounds.size)<.02,
			"Adaptive voxel reduction retains all surfaces")
		var stray := first.duplicate()
		stray.pose = Transform3D(Basis.IDENTITY, Vector3(3,0,0))
		check(scan.add(stray)==0 and scan.finish(300000).points.size()==coarse.points.size(),
			"Object mode stays locked to the original subject after tracking moves away")
		check(stray.get("outside_stage")=="volume","Off-subject depth was rejected by the volume, not the base")
	else: check(false,"No valid object")
	first.scene = true
	check(scan.add(first)==0,"Mixing scene and object modes must be rejected")
	var room := Scan.new()
	first.pose = Transform3D(Basis(Vector3.UP, PI/2), Vector3(4,1,2))
	start = Time.get_ticks_msec()
	var k := room.add(first)
	elapsed = Time.get_ticks_msec()-start
	var full := room.finish(300000)
	var overview := room.preview()
	if not overview.is_empty():
		var local := first.pose.affine_inverse() as Transform3D
		var aligned := 0
		for i in int(overview.visible):
			var at := i*16
			var p := Vector3(overview.instances[at+3],overview.instances[at+7],overview.instances[at+11])
			var depth := -(local*p).z
			if absf(depth-.64)<.05 or absf(depth-2.56)<.20: aligned += 1
		check(aligned>.97*overview.visible and overview.visible==Scan.PREVIEW_LIMIT,"Scene preview positions follow the first camera's full pose")
	check(k>1500 and full.has("bounds"),"Room capture includes textured surroundings")
	if full.has("bounds"):
		print("Scene ",k," → ",full.points.size()," splats in ",elapsed," ms, ",full.bounds)
		var measured := [0,0]
		for p: Vector3 in full.points:
			if absf(-p.z-.64)<.05: measured[0]+=1
			if absf(-p.z-2.56)<.20: measured[1]+=1
		check(measured[0]>200 and measured[1]>900,"Triangulation resolves front and back planes")
		check(measured[0]+measured[1] > .97*full.points.size(),"Outliers below 3% on known two-plane scene")
	_fractional()
	_ground()
	_large_room()
	print("Tool scan: ",checks," checks, ",failures," failures")
	quit(1 if failures else 0)
