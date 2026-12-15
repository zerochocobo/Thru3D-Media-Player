extends SceneTree
## Exercise the shared menu compositor with host capture, no XR runtime or cameras.
const Layers := preload("res://scripts/menu_composition.gd")
const Session := preload("res://scripts/toolbox/tool_session.gd")
const Device := preload("res://tests/test_toolbox.gd").Device
const I18n := preload("res://scripts/i18n.gd")
const HAND := "right_hand"
const HEAD := Transform3D.IDENTITY
var checks := 0
var errors := 0
var panel: Session
var camera: Camera3D
var device := Device.new()
var projections := 0
var sample_model := {}

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		push_error(message)

func _target(id: int) -> Vector3:
	for button in panel._buttons:
		if button.target == id: return button.node.global_position.normalized()
	return Vector3.ZERO

func _click(id: int) -> void:
	var ray := _target(id)
	check(panel.ray_hit(Vector3.ZERO, ray).get("target") == id, "Ray matches button %d" % id)
	check(panel.press_pointer(HAND, Vector3.ZERO, ray, true), "Press handled %d" % id)

func _run() -> void:
	var origin := Node3D.new()
	root.add_child(origin)
	camera = Camera3D.new()
	origin.add_child(camera)
	panel = Session.new()
	root.add_child(panel)
	panel._mini.preview_changed.connect(func(): projections += 1)
	var fixture := preload("res://tests/test_tool_scan.gd").new()
	var sample := preload("res://scripts/toolbox/tool_scan.gd").new()
	for i in 2: sample.add(fixture._pair(i,false))
	sample_model = sample.finish(36000)
	fixture.free()
	check(not sample_model.is_empty(), "Scan fixture contains a model")
	var fallback := Layers.new()
	root.add_child(fallback)
	fallback.eye_buffer_only = true
	fallback.configure(origin, camera, null, [], false)
	fallback.register_menu(panel)
	panel.begin("ruler", device, HEAD)
	fallback.update()
	check(fallback.snapshot().fallback == "eye_buffer_only" and not fallback.enabled, "Eye buffer policy has an explicit fallback")
	check(panel._backdrop.layers & camera.cull_mask != 0 and panel._backdrop.is_visible_in_tree(), "Fallback draws the controls")
	_click(Session.EXIT_TOOL)
	check(not panel.visible, "Exit works before marking any points")
	fallback.free()
	for low in [false,true]:
		var layers := Layers.new()
		root.add_child(layers)
		layers.configure(origin, camera, null, [], low, true)
		# The host test explicitly drives updates below. Running _process as
		# well would retire a two-frame capture in a single game frame.
		layers.set_process(false)
		layers.register_menu(panel)
		layers.keepalive_ms = 0
		await _ruler(layers)
		await _cameras(layers)
		layers.free()
		await process_frame
	panel.free()
	origin.free()
	await process_frame
	print("Toolbox menu composition: %d checks, %d failures" % [checks,errors])
	quit(1 if errors else 0)

func _captured(layers: Layers) -> void:
	layers.update()
	check(layers.active == panel and layers.snapshot().layers == 1, "One active menu quad for " + panel.kind)
	check(panel._backdrop.layers & Layers.GROUP_MASK != 0 and panel._hint.layers == panel._backdrop.layers, "Caption and controls captured together")
	for spatial in [panel.ruler, panel._preview, panel._reticle]:
		check(spatial.has_meta("menu_eye_buffer"), "World content excluded from menu capture")
	check(panel.ruler.pins[0].layers & camera.cull_mask != 0 and panel.ruler.line.layers & camera.cull_mask != 0, "Marks and line keep real depth")
	check(panel._preview.layers & camera.cull_mask != 0 and panel._reticle.layers & camera.cull_mask != 0, "Reconstruction and finder keep real depth")

func _pixels(layers: Layers, name: String) -> void:
	if "--capture" not in OS.get_cmdline_user_args(): return
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var folder := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(folder)
	for slot in layers.slots:
		if not slot.used or slot.empty or slot.tooltip: continue
		var raw: Image = slot.raw.get_texture().get_image()
		var submitted: Image = slot.submit.get_texture().get_image()
		check(raw.get_data() == submitted.get_data(), "Submitted image preserves the menu pixels")
		check(raw.save_png(folder.path_join("tool-quad-%s-%s.png" % [name,"low" if layers.low_end else "high"])) == OK, "Saved local quad capture")
		if name in ["scan","scan-review"]:
			# Starting at +Z, the visited +X side belongs on the right.
			var right := _pixel(slot, submitted, panel._scan_map.to_global(Vector3(.037,0,0)))
			var left := _pixel(slot, submitted, panel._scan_map.to_global(Vector3(-.037,0,0)))
			check(right.g > .7 and right.g > left.g+.25, "The progress ring shows the visited side on the right")
		if name in ["scan-review","scan-crop","scan-crop-inset"]:
			var centre := _pixel(slot, submitted, panel._mini.global_position)
			check(centre.r > .26 and centre.r > centre.g*1.4, "The submitted preview contains the red card")
		if name.begins_with("scan-crop"):
			var rect := panel._mini.projection_rect(panel._box)
			for x in [rect.position.x,rect.get_center().x,rect.end.x]:
				for y in [rect.position.y,rect.get_center().y,rect.end.y]:
					if x == rect.get_center().x and y == rect.get_center().y: continue
					var grip := _pixel(slot,submitted,panel._mini.to_global(Vector3(x,y,0)))
					check(grip.g > .73 and grip.b > .56, "Visible crop handle %s %s" % [name,Vector2(x,y)])
		if name == "scan-selected":
			var marker := _pixel(slot,submitted,panel._mini.global_position)
			check(marker.r > .7 and marker.g > .48 and marker.b < .48, "Gold selection dot appears in submitted proof")
		for button in panel._buttons:
			var local: Vector3 = slot.layer.to_local(button.node.global_position)
			var uv := Vector2(.5 + local.x / slot.layer.quad_size.x, .5 - local.y / slot.layer.quad_size.y)
			check(raw.get_pixelv(Vector2i(uv * Vector2(raw.get_size()))).a > .5, "Aiming at the button reaches visible pixels")
		# Input is polled in the next game frame, outside the post-draw
		# callback, where UPDATE_ONCE is still being retired by the renderer.
		await process_frame
		return
	check(false, "No submitted menu for " + name)

func _pixel(slot, image: Image, point: Vector3) -> Color:
	var local: Vector3 = slot.layer.to_local(point)
	var uv := Vector2(.5 + local.x / slot.layer.quad_size.x, .5 - local.y / slot.layer.quad_size.y)
	return image.get_pixelv(Vector2i(uv * Vector2(image.get_size())))

func _ruler(layers: Layers) -> void:
	for locale in ["zh","zh_Hant","ja","en"]:
		I18n.use(locale)
		panel.begin("ruler", device, HEAD)
		panel.tick(HEAD, {HAND: Vector3(0,-.3,-.55)})
		await process_frame
		_captured(layers)
		check(panel.global_position.y > .2 and panel._backdrop.mesh.size.y < .15, "Compact strip above the working area")
		check(panel._hint.get_aabb().size.y < Session.RULER_SIZE.y, "Hint fits " + locale)
		if locale == "en": await _pixels(layers,"ruler-start")
		# A nearby tip on the line of sight to the panel would be obscured.
		var point := panel.global_position * .5
		panel.tick(HEAD, {HAND: point})
		check(not panel.ruler.overlaps_panel(panel.global_transform,Vector3.ZERO,Session.RULER_SIZE), "Strip yields to the actual tip")
		panel.action(HAND)
		panel.tick(HEAD, {})
		_captured(layers)
		var undo := _target(Session.SECONDARY)
		panel.update_pointer(HAND, Vector3.ZERO, undo, true)
		layers.update()
		check(panel._tooltip.visible and layers.snapshot().layers == 2 and panel._tooltip.layers != panel._backdrop.layers, "Tooltip has its own quad")
		check(panel._pointers[HAND].dot.layers & camera.cull_mask != 0, "Live cursor stays in the eye buffer")
		var held := panel.global_transform
		panel.tick(HEAD,{HAND:held.origin * .6})
		check(held.is_equal_approx(panel.global_transform), "Controls stay still while aiming")
		_click(Session.SECONDARY)
		check(not panel.ruler.can_undo(), "Undo available after only one point")
		for p in [Vector3(-.24,.01,-.6), Vector3(.26,.01,-.6)]:
			panel.tick(HEAD, {HAND:p})
			panel.action(HAND)
		await process_frame
		_captured(layers)
		check(panel._hint.text == "50.0 cm", "Result uses the measured distance")
		if locale == "zh": await _pixels(layers,"ruler-result")
		for button in panel._buttons:
			var caption: Label3D = button.node.get_child(0)
			check(caption.get_aabb().size.x <= button.rect.size.x, "Caption fits " + locale + " " + caption.text)
		_click(Session.PRIMARY)
		_click(Session.SECONDARY)
		check(panel.ruler.marks.size() == 2, "Previous segment can be restored")
		_click(Session.THIRD)
		check(not panel.ruler.can_undo(), "Clear removes measurement history")
		_click(Session.EXIT_TOOL)
		layers.update()
		check(layers.active == null and layers.snapshot().layers == 0 and panel._backdrop.layers == 1, "Dismissal parks slots and restores masks")
	# An entire horizontal measurement can cross the strip even with both endpoints outside.
	panel.begin("ruler",device,HEAD)
	for side in [-1., 1.]:
		var point := panel.to_global(Vector3(.72 * side,0,0)) * .6
		panel.tick(HEAD, {HAND:point})
		panel.action(HAND)
	panel.tick(HEAD,{})
	check(not panel.ruler.overlaps_panel(panel.global_transform,Vector3.ZERO,Session.RULER_SIZE), "Line and its label stay clear")
	var a: Vector3 = panel.ruler.pins[0].global_position
	var head := Transform3D(Basis(Vector3.RIGHT,-1.1), Vector3(.6,0,0))
	panel.tick(head,{})
	check(panel.ruler.pins[0].global_position.is_equal_approx(a), "Moving the controls never moves a measurement")
	check((head.affine_inverse() * panel.global_position).normalized().dot(Vector3.FORWARD) > .8, "Controls follow a large turn and step")
	panel.leave()

func _cameras(layers: Layers) -> void:
	for mode in ["stereo","scan","panorama","doodle"]:
		panel.begin(mode, device, HEAD, "Stop recording before using tools" if mode == "doodle" else "")
		if panel.capture:
			device.phase = "ready"
			panel.tick(HEAD,{})
		await process_frame
		_captured(layers)
		if mode == "scan":
			panel.capture.start(HEAD)
			panel.capture._next = Time.get_ticks_msec()+10000
			panel.capture.views = 1
			panel.capture.snapshot = {"count":987}
			panel.tick(HEAD,{})
			_captured(layers)
			var count := layers.repaints
			var previous := panel._stats.text
			panel.capture.guide.accept(Vector3.BACK, {"measured":100,"area":11,"bottom":true})
			panel.tick(HEAD,{})
			layers.update()
			check(panel.capture.guide.count == 1 and panel._stats.text != previous and layers.repaints > count, "New scan progress repaints without the compositor keepalive")
			panel.capture.guide.accept(Vector3.RIGHT, {"measured":100,"area":11})
			panel.tick(HEAD,{})
			layers.update()
			count = layers.repaints
			previous = panel._stats.text
			panel.capture.guide.accept(Vector3.BACK, {"measured":100,"area":11})
			panel.tick(HEAD,{})
			layers.update()
			check(panel._stats.text == previous and layers.repaints > count, "Turning alone repaints the dial without changing text")
			check(panel._scan_map.is_visible_in_tree() and panel._scan_map.get_child(0).layers == panel._backdrop.layers, "Scan ring enters the menu quad")
			check(panel._phase == "scanning" and not panel._mini.visible, "Model proof is hidden while scanning")
			await _pixels(layers,"scan")
			await _review(layers)
		if mode == "panorama":
			var ray := _target(Session.SECONDARY)
			check(ray != Vector3.ZERO, "The 3D panorama button stays on the panel")
			check(panel.ray_hit(Vector3.ZERO,ray).is_empty(), "Disabled 3D panorama cannot be targeted")
			var starts := device.starts
			panel.press_pointer(HAND,Vector3.ZERO,ray,true)
			panel._activate_hit({"target":Session.SECONDARY,"enabled":true,"hand":HAND})
			check(device.starts == starts and panel.capture == null and not panel._aim_when_ready, "A press or stale 3D hit cannot start the camera or arm the shutter")
			_click(Session.PRIMARY)
			device.phase = "ready"
			panel.tick(HEAD,{})
			panel.capture.start(HEAD)
			panel.capture._next = Time.get_ticks_msec()+10000
			panel.capture.coverage.resize(48*24)
			panel.capture.coverage.fill(255)
			panel.capture.views = 1
			panel.tick(HEAD,{})
			_captured(layers)
			check(panel._map.get_child(0).layers == panel._backdrop.layers, "Map stays on its panel")
		if mode != "scan": await _pixels(layers,mode)
		panel.leave()
		layers.update()
		check(layers.active == null and layers.snapshot().layers == 0, "No leftover quad after " + mode)

func _wait_projection(layers: Layers, before: int) -> void:
	var deadline := Time.get_ticks_msec()+6000
	var old := layers.repaints
	while projections == before and Time.get_ticks_msec() < deadline: await process_frame
	panel.tick(HEAD,{})
	layers.update()
	check(projections > before and layers.repaints > old, "CPU proof changed and composition repainted")
	check(panel._mini.is_visible_in_tree() and panel._mini.get_child(0).layers == panel._backdrop.layers, "Projected model enters the menu quad")

func _review(layers: Layers) -> void:
	for pass_index in 2:
		_click(Session.PRIMARY)
		check(panel._phase == "building_preview" and panel.capture.paused, "Preview pauses the scanner")
		var before := projections
		panel.capture.miniature = sample_model
		panel.tick(HEAD,{})
		_captured(layers)
		check(panel._phase == "review" and panel._scan_map.visible, "Review still shows accepted directions")
		await _wait_projection(layers,before)
		check(panel._scan_map.get_child(0).layers == panel._backdrop.layers, "Review ring is captured with the proof")
		if pass_index == 1:
			_click(Session.SECONDARY)
			check(panel._phase == "finishing" and not panel._mini.visible, "Finishing clears the proof")
			return
		await _pixels(layers,"scan-review")
		_click(Session.PICK_PATCH)
		_captured(layers)
		check(not panel._region.is_empty(), "The visible patch can be selected")
		await _pixels(layers,"scan-selected")
		_click(Session.CLEAR_PATCH)
		for id in [Session.TURN_LEFT,Session.TURN_RIGHT,Session.TIP_UP,Session.TIP_DOWN]:
			before = projections
			_click(id)
			await _wait_projection(layers,before)
		await _crop(layers)
		_click(Session.PRIMARY)
		panel.capture._next = Time.get_ticks_msec()+10000
		panel.tick(HEAD,{})
		_captured(layers)
		check(panel._phase == "scanning" and panel._scan_map.visible and not panel._mini.visible, "Continue restores the same capture")
		check(panel.capture.guide.count == 2 and not panel.capture.paused, "Review preserves accepted views")

func _crop(layers: Layers) -> void:
	var before := projections
	_click(Session.CROP_MODEL)
	await _wait_projection(layers,before)
	check(panel._phase == "crop" and not panel._scan_map.visible, "Crop replaces progress with adjustment controls")
	check(panel._crop_frame.visible and panel._crop_frame.get_child(0).layers == panel._backdrop.layers, "Frame and proof share one submitted quad")
	await _pixels(layers,"scan-crop")
	var rect := panel._mini.projection_rect(panel._box)
	var to := rect.end - rect.size*.16
	var a := panel._mini.to_global(Vector3(rect.end.x,rect.end.y,0)).normalized()
	var b := panel._mini.to_global(Vector3(to.x,to.y,0)).normalized()
	check(panel.press_pointer(HAND,Vector3.ZERO,a,true) and panel.has_pointer_capture(), "Pressing the corner starts a drag")
	panel.update_pointer(HAND,Vector3.ZERO,b,true)
	panel.release_pointer(HAND,Vector3.ZERO,b,true)
	panel.update_pointer(HAND,Vector3.ZERO,b,false)
	check(not panel.has_pointer_capture() and panel._box.size.x < panel._extent.size.x and panel._box.size.y < panel._extent.size.y, "Both edges move on a corner drag")
	_captured(layers)
	await _pixels(layers,"scan-crop-inset")
	for id in [Session.TIP_UP,Session.TIP_DOWN]:
		before = projections
		_click(id)
		await _wait_projection(layers,before)
		check(panel._crop_top == (id == Session.TIP_UP), "Switch between top and front views")
		if panel._crop_top: await _pixels(layers,"scan-crop-top")
	_click(Session.UNDO_CROP)
	check(panel._box.is_equal_approx(panel._extent), "Undo restores the full frame")
	before = projections
	_click(Session.SECONDARY)
	await _wait_projection(layers,before)
	check(panel._phase == "review" and not panel._crop_frame.visible and panel._scan_map.visible, "Back to preview without leftover handles")
