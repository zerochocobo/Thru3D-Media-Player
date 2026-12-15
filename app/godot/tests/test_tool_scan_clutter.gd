extends "res://tests/test_tool_scan_review.gd"
## Model-space samples after fusion, independent of the quality of stereo matching.
## The yellow flask is completely hidden behind the blue flask in the front view.
const I18n := preload("res://scripts/i18n.gd")
var canvas: SubViewport
var camera: Camera3D

func _flask(scan: RefCounted, centre: Vector3, scale: float, enamel: Color) -> void:
	for ring in 84:
		var radius := lerpf(.046, .022, smoothstep(53, 69, ring))
		if ring < 3: radius -= (3-ring)*.001
		if ring >= 70: radius = .024
		var paint := enamel
		if ring >= 70 or ring < 5: paint = Color("37485c")
		if ring in [5, 6, 69, 70]: paint = Color("dbe4ea")
		for i in 112:
			var angle := TAU*i/112
			var p := Vector3(radius*cos(angle),ring*.0025,radius*sin(angle))
			var light := .65 + .32*sin(angle-.5)
			scan._merge(centre + p*scale, paint.darkened(1.0-light), .0018, 1)
	for x in range(-11,12):
		for z in range(-11,12):
			if x*x+z*z <= 121:
				scan._merge(centre + Vector3(x*.002,.208,z*.002)*scale,Color("8298ac"),.0018,1)

func _shot(name: String) -> void:
	if not camera: return
	camera.look_at(panel.global_position)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var dir := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(dir)
	var path := dir.path_join("clutter-"+name+".png")
	if canvas.get_texture().get_image().save_png(path) != OK:
		failures += 1
		push_error("Unable to save " + path)

func _isolate() -> void:
	var device := Fixture.Device.new()
	panel.begin("scan", device, HEAD)
	device.phase = "ready"
	panel.tick(HEAD,{})
	panel.capture.start(HEAD)
	panel.capture._next = Time.get_ticks_msec()+30000
	var scan: RefCounted = panel.capture._scanner
	scan._cell = .0018
	_flask(scan, Vector3(0,0,.065), 1., Color("25d9e1"))
	var target: PackedVector3Array = scan._positions.duplicate()
	_flask(scan, Vector3(0,0,-.075), .76, Color("ffbb34"))
	var both: int = scan._positions.size()
	_flask(scan, Vector3(-.135,0,.05), .9, Color("ff7157"))
	# A small overhanging shelf can only be removed by changing Y.
	for i in 100:
		for j in 12:
			scan._merge(Vector3(.045-i*.002,.243,.048+j*.003),Color("987254"),.002,1)
	var total: int = scan._positions.size()
	panel.capture.views = 1
	panel.tick(HEAD,{})
	if not _press(panel.PRIMARY) or not await _preview(): return
	if not _press(panel.CROP_MODEL) or not await _crop_ready(): return
	await _shot("before")
	var goal := AABB(Vector3(-.065,-.005,0),Vector3(.13,.23,.13))
	var full: Rect2 = panel._mini.projection_rect(panel._box)
	var face: Rect2 = panel._mini.projection_rect(goal)
	if not _drag(Vector2(full.position.x,full.end.y),Vector2(face.position.x,face.end.y)): return
	_check(scan.count_in_crop(panel._box)==both,"The XY cut removes the shelf and side flask but keeps the hidden one")
	await _shot("front")
	if not _press(panel.TIP_UP) or not await _crop_ready(): return
	var cap: Vector2 = panel._mini.projection_rect(AABB(Vector3(0,.208,.065),Vector3.ZERO)).position
	var hit: Dictionary = panel._mini.pick(cap)
	_check(hit.has("point") and absf(hit.point.y-.208)<.003,"The shelf already cut from the front cannot obscure the cap from above")
	var top: Rect2 = panel._mini.projection_rect(panel._box)
	var far: float = panel._mini.projection_rect(goal).end.y
	if not _drag(Vector2(top.get_center().x,top.end.y),Vector2(top.get_center().x,far)): return
	_check(scan.count_in_crop(panel._box)==target.size(),"A Z cut removes the second flask")
	await _shot("top")
	if not _press(panel.PRIMARY) or not await _preview(): return
	_check(panel.capture.miniature.points==target,"The preview keeps the complete target including its base")
	await _shot("after")
	if not _press(panel.CROP_MODEL) or not await _crop_ready(): return
	if not _press(panel.TIP_UP) or not await _crop_ready(): return
	hit = panel._mini.pick(cap)
	_check(hit.has("point") and absf(hit.point.y-.208)<.003,"Reopening uses the same depth cut")
	if not _press(panel.UNDO_CROP) or not await _crop_ready(): return
	hit = panel._mini.pick(cap)
	_check(hit.has("point") and absf(hit.point.y-.243)<.003,"Reset reveals previously hidden shelf")
	if not _press(panel.SECONDARY) or not await _preview(): return
	if not _press(panel.SECONDARY) or not await _until(func(): return not panel.visible,"Finish isolated object"): return
	_check(output.has("generated") and output.generated.points==target,"Only the original target reaches the viewer")
	print("Clutter: ",total," -> ",both," -> ",target.size()," points")

func _run() -> void:
	I18n.use("zh")
	panel = Session.new()
	if DisplayServer.get_name() != "headless":
		canvas = SubViewport.new()
		canvas.size = Vector2i(1280,900)
		canvas.own_world_3d = true
		canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(canvas)
		camera = Camera3D.new()
		camera.fov = 42
		canvas.add_child(camera)
		canvas.add_child(panel)
	else:
		root.add_child(panel)
	panel.completed.connect(func(value: Dictionary): output=value)
	await _isolate()
	_check(not panel.visible and output.has("generated"), "The three-item crop completes")
	if panel.visible: panel.leave()
	panel.free()
	if canvas: canvas.free()
	print("Clutter crop: ",checks," checks, ",failures," failures")
	quit(0 if failures==0 else 1)
