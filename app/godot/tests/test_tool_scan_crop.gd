extends SceneTree

const Crop := preload("res://scripts/toolbox/tool_scan_crop.gd")
const Mini := preload("res://scripts/toolbox/tool_scan_mini.gd")
var checks := 0
var errors := 0

func check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		push_error(detail)

func _initialize() -> void:
	_run.call_deferred()

func _run() -> void:
	var crop := Crop.new()
	root.add_child(crop)
	check(not crop.visible and crop.get_child_count() == 0, "No overlay before entering crop mode")
	check(Crop.SIZE == Mini.SIZE and crop.has_meta("menu_overlay_own"), "Same local coordinates as the proof")
	crop.draw_box(-Vector2.ONE,Vector2.ONE)
	var surface := crop._surface
	check(crop.visible and crop.get_child_count() == 1, "Single plane without ray interceptors")
	check(surface.render_priority > 13, "Drawn above the projected model")
	check(surface.get_shader_parameter("bounds") == Vector4(-.26,-.18,.26,.18), "Clamped to proof edges")
	for i in 50:
		var x := .13 + .001*i
		crop.draw_box(Vector2(x,.14),Vector2(-.11,-.06))
		check(surface.get_shader_parameter("bounds") == Vector4(-.11,-.06,x,.14), "Dragging across a corner keeps axes ordered")
	check(crop._surface == surface and crop.get_child_count() == 1, "Dragging reuses the quad and material")
	crop.reset()
	check(not crop.visible, "Reset hides the overlay")
	crop.draw_box(Vector2.ZERO, Vector2(.1,.1))
	check(crop.visible and crop._surface == surface, "Reopening reuses the same surface")
	for bad in [Vector2(NAN,.01), Vector2(.12,.03), Vector2(.4,.04)]:
		crop.draw_box(bad,Vector2(.12 if bad.x < .3 else .45,.12))
		check(not crop.visible, "Invalid or empty rectangles are hidden")
	crop.free()
	if "--preview" in OS.get_cmdline_user_args(): await _preview()
	print("Scan crop checks=",checks," errors=",errors)
	quit(1 if errors else 0)

func _preview() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(612,432)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = .432 # One pixel per millimetre
	view.add_child(camera)
	var proof := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Mini.SIZE
	proof.mesh = quad
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.render_priority = 13
	material.albedo_color = Color("e9926c")
	proof.material_override = material
	proof.position = Vector3.FORWARD
	view.add_child(proof)
	var crop := Crop.new()
	crop.position = proof.position
	view.add_child(crop)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var before := view.get_texture().get_image()
	var out := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(out)
	for full in [false,true]:
		var lo := Vector2(-.26,-.18) if full else Vector2(-.14,-.07)
		var hi := Vector2(.26,.18) if full else Vector2(.20,.15)
		crop.draw_box(lo,hi)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		var name := "scan-crop-full.png" if full else "scan-crop.png"
		check(image.save_png(out.path_join(name)) == OK, "Saved "+name)
		check(image.get_pixel(306,216) == before.get_pixel(306,216), "Original model colour retained inside")
		# Six pixels above the image, clear of the antialiased rim but on the quad.
		check(image.get_pixel(120,30) == before.get_pixel(120,30), "No veil beyond image edges")
		if not full:
			var dim := image.get_pixel(100,216).r / before.get_pixel(100,216).r
			check(dim > .2 and dim < .65, "Discarded area remains visible but dimmed")
		for i in 3:
			for j in 3:
				if i == 1 and j == 1: continue
				var p := Vector2(lerpf(lo.x,hi.x,i*.5),lerpf(lo.y,hi.y,j*.5))
				var sample := Vector2i(Vector2(306,216)+p*Vector2(1000,-1000))
				var c := image.get_pixelv(sample)
				check(c.g>.85 and c.b>.7, "All eight handles visible at "+str(p))
	view.free()
