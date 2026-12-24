extends SceneTree
## Render the actual scene mesh with both stereo samplers, depth testing and source alpha.
const Props := preload("res://scripts/scene_import/scene_props.gd")
const Picture := preload("res://scripts/scene_import/scene_picture.gd")
var output := ProjectSettings.globalize_path("res://../../build/decor-pictures/render")
var checks := 0
var failed := 0
var view := SubViewport.new()

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		printerr("FAIL ", label)
		failed += 1

func draw(name: String) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	image.save_png(output.path_join(name + ".png"))
	return image

func texture(colour: Color) -> Texture2D:
	var source := Image.create(256, 128, false, Image.FORMAT_RGBA8)
	source.fill(Color.MAGENTA)
	source.fill_rect(Rect2i(128, 0, 128, 128), colour)
	source.generate_mipmaps()
	return ImageTexture.create_from_image(source)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	view.size = Vector2i(600, 600)
	view.transparent_bg = true
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.6
	view.add_child(camera)
	var props := Props.new()
	view.add_child(props)
	props.setup(null)
	props._hang_picture(texture(Color.BLUE), false, "print.png", {"id": "a", "local": Transform3D(Basis.IDENTITY, Vector3(0, 0, -2))})
	var item: Dictionary = props.items[0]
	item.picture.crop = Rect2(0.5, 0, 0.5, 1)
	Picture.apply(item)
	var mono := await draw("mono")
	check(mono.get_pixel(80, 300).r < 0.05 and mono.get_pixel(80, 300).b > 0.95, "opaque path only shows selected half")
	check(mono.get_pixel(30, 300).a == 0.0, "quad shrinks to crop")
	item.eyes = [texture(Color.RED), texture(Color.GREEN)]
	item.picture.stereo = true
	for amount in [0.0, 0.2]:
		item.picture.feather = amount
		Picture.apply(item)
		for eye in 2:
			item.picture_quad.material.set_shader_parameter("test_eye", eye)
			var image := await draw("eye-%d-%d" % [eye, roundi(amount * 100)])
			var centre := image.get_pixel(300, 300)
			check(centre[eye] > 0.95 and centre[1 - eye] < 0.05 and centre.b < 0.05 and centre.a > 0.99, "selected eye and full centre")
			check(image.get_pixel(155, 300).b < 0.05, "crop in each eye")
			if amount > 0:
				for pixel in [Vector2i(100, 300), Vector2i(500, 300), Vector2i(300, 100), Vector2i(300, 500)]:
					var alpha := image.get_pixelv(pixel).a
					check(alpha > 0.4 and alpha < 0.6, "smooth fade at each margin")
				check(image.get_pixel(55, 300).a < 0.05, "feather reaches transparency")
			else:
				check(image.get_pixel(55, 300).a > 0.99, "hard edge with feather off")
	var block := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE * 0.1
	block.mesh = mesh
	var solid := StandardMaterial3D.new()
	solid.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	block.material_override = solid
	block.position.z = -1.0
	view.add_child(block)
	var hidden := await draw("occlusion")
	check(hidden.get_pixel(300, 300).b > 0.95, "nearer object occludes the stereo print")
	block.visible = false
	item.picture.stereo = false
	item.surface.albedo_texture = texture(Color(1, 1, 0, 0.5))
	Picture.apply(item)
	var alpha := await draw("transparent")
	check(absf(alpha.get_pixel(300, 300).a - 0.5) < 0.03 and absf(alpha.get_pixel(100, 300).a - 0.25) < 0.03, "source alpha multiplies feather")
	print("Render scene pictures: %d checks, %d failures" % [checks, failed])
	quit(1 if failed else 0)
