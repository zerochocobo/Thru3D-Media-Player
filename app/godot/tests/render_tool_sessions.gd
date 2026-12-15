extends SceneTree
## Render the actual capture panel in front of simulated tracking coordinates.
## The four fixtures work without camera permission or access to headset data.
const Session := preload("res://scripts/toolbox/tool_session.gd")
const Fake := preload("res://tests/test_toolbox.gd").Device
const Sphere := preload("res://tests/test_tool_panorama_map.gd")
const Appliance := preload("res://tests/test_tool_scan_appliance.gd")
const I18n := preload("res://scripts/i18n.gd")
const Palette := preload("res://scripts/ui_theme.gd")
const T := Transform3D.IDENTITY
var failures := 0
var renders := 0
var out := ProjectSettings.globalize_path("res://../../build/toolbox")
var viewport: SubViewport

func _initialize() -> void:
	_run.call_deferred()

func _shot(panel: Node3D, name: String) -> void:
	renders += 1
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	if image.save_png(out.path_join("tool-%s-%s.png" % [name,I18n.language])) != OK:
		failures += 1
	for button in panel._buttons:
		for caption in button.node.get_children():
			if caption is Label3D and caption.get_aabb().size.x > button.rect.size.x:
				push_error("Text too wide "+caption.text)
				failures += 1
	if panel._hint.get_aabb().size.x > .96:
		push_error("Hint too wide "+panel._hint.text)
		failures += 1

func _proof(panel: Session, camera: Camera3D, name: String) -> void:
	var deadline := Time.get_ticks_msec()+6000
	while panel._mini._thread and Time.get_ticks_msec()<deadline: await process_frame
	if not panel._mini.visible or panel._mini._thread:
		push_error("CPU preview timeout "+name)
		failures += 1
	panel.tick(T,{})
	camera.look_at(panel.global_position)
	await _shot(panel,name)

func _inspection(panel: Session, camera: Camera3D) -> void:
	await _proof(panel,camera,"scan-review")
	var aim := panel._mini.global_position.normalized()
	panel.press_pointer("right_hand",Vector3.ZERO,aim,true)
	if panel._region.is_empty():
		push_error("No patch selected")
		failures += 1
	await _proof(panel,camera,"scan-selected")
	panel._activate(Session.CLEAR_PATCH)
	panel._activate(Session.TIP_UP)
	await _proof(panel,camera,"scan-tilt")
	panel._activate(Session.CROP_MODEL)
	await _proof(panel,camera,"scan-crop")
	var rect := panel._mini.projection_rect(panel._box)
	panel._start_box(rect.end,"right_hand")
	panel._drag_box(rect.end - rect.size*.16)
	panel._box_drag = {}
	await _proof(panel,camera,"scan-crop-inset")
	panel._activate(Session.TIP_UP)
	await _proof(panel,camera,"scan-crop-top")
	panel._activate(Session.TIP_DOWN)
	await _proof(panel,camera,"scan-crop-front")
	panel._activate(Session.SECONDARY)
	await _proof(panel,camera,"scan-review-back")

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(out)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280,900)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 42
	camera.rotation.x = deg_to_rad(-8.)
	viewport.add_child(camera)
	var panel := Session.new()
	viewport.add_child(panel)
	var device := Fake.new()
	var sphere_fixture := Sphere.new()
	var grid := sphere_fixture._partial()
	sphere_fixture.free()
	var sample := preload("res://scripts/toolbox/tool_scan.gd").new()
	# Use an actual reconstructed upright appliance. A flat, front-only
	# fixture cannot expose a missing base or the depth cut in a top view.
	var observations := []
	for i in Appliance.TOWER_VIEWS.size():
		var pos: Vector3 = Appliance.TOWER_VIEWS[i]
		var axes := Basis.looking_at(Vector3(0,.27,0)-pos)
		var pose := Transform3D(axes,pos-axes.x*(Appliance.BASELINE*.5))
		var pair := {"left":Appliance._eye(pose,false,377+i*2,true),"right":Appliance._eye(pose,true,378+i*2,true),
			"fx":Appliance.F,"fy":Appliance.F,"cx":255.5,"cy":255.5,"pose":pose,"baseline":Appliance.BASELINE}
		sample.add(pair)
		observations.append({"direction":(pose.origin-pair.target).normalized(),"evidence":pair.evidence})
	var snapshot := sample.preview()
	var model := sample.finish(36000)
	for locale in ["zh","zh_Hant","ja","en"]:
		I18n.use(locale)
		Palette.use("default" if locale in ["zh","en"] else "pearl")
		camera.rotation.x = 0.0 # The ruler's toolbar sits above the working area.
		panel.begin("ruler",device,T)
		for point in [Vector3(-.18,.10,-.85),Vector3(.12,.10,-.85),Vector3(.12,.10,-.85),Vector3(.12,-.08,-.85)]:
			if panel.ruler.marks.size() == 2: panel._activate(panel.PRIMARY)
			panel.tick(T,{"right_hand":point})
			panel.action("right_hand")
		panel.tick(T,{})
		await _shot(panel,"ruler")
		panel.leave()
		camera.rotation.x = deg_to_rad(-8.)
		for mode in ["stereo","panorama","scan"]:
			panel.begin(mode,device,T)
			if mode == "panorama":
				await _shot(panel,"panorama-choose")
				panel._activate(panel.PRIMARY)
			device.phase = "ready"
			panel.tick(T,{})
			if mode == "panorama":
				panel.capture.start(T)
				panel.capture._next = Time.get_ticks_msec()+20000
				panel.capture.views = 8
				panel.capture.coverage = grid
			if mode == "scan":
				panel.capture.start(T)
				panel.capture._next = Time.get_ticks_msec()+20000
				panel.capture.views = observations.size()
				panel.capture.snapshot = snapshot
				for view in observations: panel.capture.guide.accept(view.direction,view.evidence)
			panel.tick(T,{})
			await _shot(panel,mode)
			if mode == "scan":
				panel._activate(Session.PRIMARY)
				if panel._phase != "building_preview" or not panel.capture.paused:
					push_error("Preview did not pause scanning")
					failures += 1
				panel.capture.miniature = model
				panel.tick(T,{})
				if panel._phase == "review" and not model.is_empty():
					await _inspection(panel,camera)
					camera.rotation.x = deg_to_rad(-8.)
					panel._activate(Session.PRIMARY)
					panel.capture._next = Time.get_ticks_msec()+20000
					for i in 8:
						panel.capture.guide.accept(Vector3.BACK.rotated(Vector3.UP, i*PI/4),{"measured":100,"area":11})
					panel.capture.guide.accept(Vector3.UP,{"measured":100,"area":11})
					panel.tick(T,{})
					await _shot(panel,"scan-ready")
				else:
					push_error("Missing model review")
					failures += 1
			if mode == "panorama":
				var ring := grid.duplicate()
				for cell in range(9*48,16*48): ring[cell] = 0
				panel.capture.coverage = ring
				panel.capture.ring_ready = true
				panel.capture._guide_due = 0
				panel.tick(T,{})
				await _shot(panel,"panorama-ring")
			if mode == "stereo" and locale == "zh":
				panel._activate_hit({"target":panel.PRIMARY,"hand":"right_hand"})
				panel._aim_until = Time.get_ticks_msec()+870
				panel.tick(T,{})
				await _shot(panel,"timer")
			panel.leave()
	viewport.free()
	await process_frame
	print("Tool panels: ",renders," renders, ",failures," failures")
	quit(1 if failures else 0)
