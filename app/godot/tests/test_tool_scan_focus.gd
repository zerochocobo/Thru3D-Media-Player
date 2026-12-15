extends SceneTree

const Focus := preload("res://scripts/toolbox/tool_scan_focus.gd")
var checks := 0
var errors := 0

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		push_error(message)

func _run() -> void:
	var menu := Node3D.new()
	root.add_child(menu)
	menu.position = Vector3(1,-2,3)
	menu.scale = Vector3.ONE * 3.0
	var focus := Focus.new()
	menu.add_child(focus)
	check(not focus.visible and focus.get_child_count() == 0, "No cost before selection")
	check(focus.top_level and focus.has_meta("menu_eye_buffer"), "World feedback stays outside the menu")
	var point := Vector3(.14,.07,-.8)
	var head := Transform3D.IDENTITY
	for unit in [.25,1.0,2.5]:
		head.origin = Vector3(.11,.08,-.02)*unit
		focus.mark(head,point,.09,unit,false)
		check(focus.visible and focus.get_child_count() == 1, "One non-interactive quad")
		check(focus.global_position.is_equal_approx(point*unit), "Tracking metres are scaled once")
		check(is_equal_approx(focus.global_basis.x.length(),.09*unit), "Correct world radius")
		var toward := head.origin-focus.global_position
		check(focus.global_basis.z.normalized().dot(toward.normalized()) > .9999, "Faces both eyes")
	var plane := focus.get_child(0)
	menu.translate(Vector3(2,3,-4))
	head.origin.x += .24
	focus.mark(head,point,.09,2.5,true)
	check(focus.global_position.is_equal_approx(point*2.5), "Walking and menu changes do not drag the target")
	check(focus._material.get_shader_parameter("success") == true, "Successful rescan turns green")
	focus.hide()
	focus.mark(head,point,.09,2.5,false)
	check(focus.get_child(0) == plane and focus._material.get_shader_parameter("success") == false, "Reselecting reuses the gold ring")
	for p in [Vector3.BACK,head.origin,Vector3(NAN,0,-1)]:
		focus.mark(head,p,.09,1.0,false)
		check(not focus.visible, "Behind, coincident or invalid targets are hidden")
	focus.mark(head,point,0,1.0,false)
	check(not focus.visible, "No degenerate radius")
	menu.free()
	if "--preview" in OS.get_cmdline_user_args(): await _preview()
	print("Scan focus checks=",checks," errors=",errors)
	quit(1 if errors else 0)

func _preview() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(800,400)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = .4
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	view.add_child(camera)
	for side in [-1,1]:
		var focus := Focus.new()
		view.add_child(focus)
		focus.mark(Transform3D.IDENTITY,Vector3(.2*side,0,-1),.12,1.0,side > 0)
	var out := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(out)
	for light in [true,false]:
		camera.environment.background_color = Color("f1f3f7") if light else Color("040508")
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		check(image.save_png(out.path_join("scan-focus-%s.png" % ("light" if light else "dark"))) == OK, "Preview saved")
		var gold := image.get_pixel(200,80)
		var mint := image.get_pixel(600,80)
		check(gold.r>.85 and gold.g>.58 and gold.b<.45, "Gold on both backgrounds")
		check(mint.r<.4 and mint.g>.85 and mint.b>.48, "Green on both backgrounds")
		for centre in [200,600]:
			check(image.get_pixel(centre,200) == image.get_pixel(0,0), "Centre leaves camera view untouched")
	view.free()
