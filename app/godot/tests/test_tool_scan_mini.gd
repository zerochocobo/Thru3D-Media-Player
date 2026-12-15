extends SceneTree
## Two faces with different colours exercise depth ordering without XR or a camera.
const Mini := preload("res://scripts/toolbox/tool_scan_mini.gd")
const Scanner := preload("res://scripts/toolbox/tool_scan.gd")
const Fixture := preload("res://tests/test_tool_scan.gd")
var output := ProjectSettings.globalize_path("res://../../build/toolbox/mini")
var changes := 0
var checks := 0
var failures := 0

func _initialize() -> void: _run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _faces(box := false, rear := false) -> Dictionary:
	var scan := Scanner.new()
	scan._cell = .004
	for z in [.15, -.15]:
		for y in range(-40, 41):
			for x in range(-50, 51):
				if box and x*x+y*y < 16 and (not rear or z>0): continue
				var color := Color("fb5347") if z > 0 else Color("2775fe")
				if y > 18 and x < -18: color = Color("49ea7a")
				scan._merge(Vector3(.01*x, .01*y, z), color, .008, 1)
	if box:
		for y in [.4, -.4]:
			for z in range(-15, 16):
				for x in range(-50, 51):
					scan._merge(Vector3(.01*x, y, .01*z), Color.YELLOW if y>0 else Color.MAGENTA, .008, 1)
	return scan.finish(36000)

func _wait(mini: Mini, name: String) -> Image:
	var start := Time.get_ticks_msec()
	var before := changes
	while mini._thread and Time.get_ticks_msec() - start < 10000: await process_frame
	_check(mini.visible and changes == before + 1, name + " presents the latest result once")
	if not mini.visible: return Image.create(Mini.W, Mini.H, false, Image.FORMAT_RGBA8)
	var frame: Image = mini._plane.material_override.albedo_texture.get_image()
	print(name, " took ", Time.get_ticks_msec()-start, "ms")
	_check(frame.get_size() == Vector2i(Mini.W,Mini.H) and frame.get_pixel(0,0).a == 0, name + " fills a transparent panel")
	_check(frame.save_png(output.path_join(name+".png")) == OK, name + " image saved")
	return frame

func _panel(x: float, y: float, scale: float) -> Vector2:
	return Vector2(x,y)*scale/Mini.PIXELS*Mini.SIZE

func _marked(image: Image, x: float, y: float, scale: float) -> bool:
	var color := image.get_pixel(roundi(Mini.W*.5+x*scale), roundi(Mini.H*.5-y*scale))
	return color.is_equal_approx(Color("ffc930"))

func _selection(mini: Mini) -> void:
	mini.show_model(_faces(true,true))
	var recess := await _wait(mini,"recess")
	_check(recess.get_pixel(288,200).b>.9,"A rear surface shows through the missing front")
	var repair := mini.pick(Vector2.ZERO)
	print("Opening with visible rear at -0.15 m: picked ",repair.get("point"))
	_check(not repair.is_empty() and repair.point.distance_to(Vector3(0,0,.15))<.001,
		"The front rim sets repair depth without moving the selected pixel")
	# A ledge on one side only does not enclose the selected pixel.
	for y in range(160,241):
		for x in range(288,329): mini._view.depth[y*Mini.W+x] = -.15
	var ledge := mini.pick(Vector2.ZERO)
	_check(not ledge.is_empty() and ledge.point.distance_to(Vector3(0,0,-.15))<.001,
		"A single foreground edge cannot steal a rear pick")
	mini.show_model(_faces(true))
	var front := await _wait(mini,"box")
	var scale := .92*Mini.H/.8
	var crop := AABB(Vector3(-.4,.05,-.12),Vector3(.6,.17,.15))
	var xy := mini.projection_rect(crop)
	_check(xy.position.distance_to(_panel(-.4,.05,scale)) < .00001 and xy.end.distance_to(_panel(.2,.22,scale)) < .00001,
		"Front crop spans the requested XY bounds in panel metres")
	_check(front.get_pixel(288,200).a == 0, "The synthetic subject really has a hole")
	var hole := mini.pick(Vector2.ZERO)
	_check(not hole.is_empty() and hole.point.distance_to(Vector3(0,0,.15)) < .001, "Pick a hole using the depth at the rim")
	mini.select_region(hole)
	var open_ring: Image = mini._plane.material_override.albedo_texture.get_image()
	_check(open_ring.get_pixel(288,200).a == 0 and open_ring.get_pixel(324,200).is_equal_approx(Color("ffc930")),
		"Gold target marks the perimeter without obstructing the hole")
	open_ring.save_png(output.path_join("hole.png"))
	_check(mini.pick(Vector2(.258,.178)).is_empty() and mini.pick(Vector2(.27,0)).is_empty(),
		"Clicks far from the scan or outside the panel never select")
	var uv := _panel(.18,.08,scale)
	var region := mini.pick(uv)
	_check(not region.is_empty() and region.uv == uv and region.point.distance_to(Vector3(.18,.08,.15)) < .001
		and absf(region.radius*scale - 36.0)<.01, "Front pick uses metric scan coordinates, radius and panel position")
	if region.is_empty(): return
	mini.select_region(region)
	var marked: Image = mini._plane.material_override.albedo_texture.get_image()
	_check(_marked(marked,.18,.08,scale), "The nearest face carries a visible marker")
	marked.save_png(output.path_join("selected.png"))
	mini.tilt(5)
	var xz := mini.projection_rect(crop)
	var top_scale := .92*Mini.H/Vector2(1,.3).length()
	_check(xz.position.distance_to(_panel(-.4,-.03,top_scale)) < .00001 and xz.end.distance_to(_panel(.2,.12,top_scale)) < .00001,
		"Top crop spans X and negative Z, even before the projection finishes")
	_check(mini.pick(uv).is_empty() and mini._tilt == 3, "Ignore picks until the new angle is visible")
	var top := await _wait(mini, "top")
	scale = top_scale
	var above := mini.pick(_panel(.18,-.05,scale))
	_check(top.get_pixel(288,200).g > .9 and not above.is_empty() and above.point.distance_to(Vector3(.18,.4,.05))<.001,
		"Looking down sees the upper yellow face and reverses the projected depth")
	_check(_marked(top,.18,-.15,scale), "Marker follows the original point onto the top projection")
	mini.tilt(1)
	_check(mini._thread == null, "Clamped pitch never starts a redundant render")
	mini.turn(3)
	var side := await _wait(mini, "top_turned")
	var turned := mini.pick(_panel(.05,.18,scale))
	_check(not turned.is_empty() and turned.point.distance_to(Vector3(.18,.4,.05))<.001 and _marked(side,.15,.18,scale),
		"Yaw still turns the scan under an overhead camera")
	mini.tilt(-9)
	var bottom := await _wait(mini,"below")
	var below := mini.pick(_panel(.05,-.18,scale))
	_check(mini._tilt == -3 and bottom.get_pixel(288,200).b > .9 and not below.is_empty()
		and below.point.distance_to(Vector3(.18,-.4,.05))<.001 and _marked(bottom,.15,-.18,scale),
		"From below the magenta face is picked and the marker follows the same object-space position")
	mini.select_region({})
	var cleared: Image = mini._plane.material_override.albedo_texture.get_image()
	_check(cleared.get_data() == mini._view.image.get_data(), "Clearing the marker restores the unaltered image")
	mini.set_view(0,3)
	_check(mini.projection_rect(crop).is_equal_approx(xz), "Absolute view restores the top crop from below")
	mini.set_view(12,0)
	_check(mini.projection_rect(crop).is_equal_approx(xy), "Absolute view restores the front crop without a stale frame")
	var reset_front := await _wait(mini,"reset_front")
	_check(reset_front.get_data() == front.get_data(), "The requested crop and displayed view agree")
	mini.select_region(region)
	mini.reset()
	_check(mini.pick(Vector2.ZERO).is_empty() and mini._view.is_empty() and mini._region.is_empty() and mini._tilt == 0,
		"Reset discards selection, angle and depth")
	_check(mini.projection_rect(crop) == Rect2(), "A cleared model has no projected crop")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	var mini := Mini.new()
	root.add_child(mini)
	mini.preview_changed.connect(func(): changes += 1)
	var model := _faces()
	mini.show_model(model)
	var front := await _wait(mini, "front")
	_check(front.get_pixel(288,200).r > .9 and front.get_pixel(150,70).g > .8, "The near face occludes the blue back and Y stays upright")
	_check(mini.get_child_count() == 1 and mini._plane.mesh.size == Vector2(.52,.36), "One menu quad, no input surface")
	mini.turn(1)
	var angled := await _wait(mini, "angle")
	_check(angled.get_pixel(500,200).r > .9 and angled.get_pixel(75,200).b > .9, "One right turn reveals the farther surface to the left")
	mini.turn(1)
	mini.turn(4)
	var back := await _wait(mini, "back")
	_check(back.get_pixel(288,200).b > .9 and back.get_pixel(435,70).g > .8, "Half a turn shows the other face with correct handedness")
	mini.turn(-6)
	var same := await _wait(mini, "returned")
	_check(same.get_data() == front.get_data(), "Opposite turns restore the original image")
	mini.turn(-1)
	var before := changes
	mini.reset()
	while mini._thread: await process_frame
	_check(not mini.visible and changes == before and mini.get_child_count() == 0, "Resume scanning drops unfinished previews")
	await _selection(mini)
	var fixture := Fixture.new()
	var scanner := Scanner.new()
	scanner.add(fixture._pair(0,false))
	fixture.free()
	var actual := scanner.finish(36000)
	_check(not actual.is_empty(), "Synthetic stereo pair converts to a scan")
	mini.show_model(model)
	mini.show_model(actual)
	var frame := await _wait(mini, "stereo")
	_check(frame.get_used_rect().get_area() > 5000, "The actual scanner output is visible")
	mini.turn(1)
	mini.free()
	print("Scan mini: ", checks, " checks, ", failures, " failures")
	quit(0 if failures == 0 else 1)
