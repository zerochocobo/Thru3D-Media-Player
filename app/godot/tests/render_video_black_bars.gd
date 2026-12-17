extends SceneTree
## Desktop GL. Test both production flat movie shaders with an asymmetric
## source whose outer black frame must disappear on all four sides.
const Menu := preload("res://scripts/player_menu.gd")
const Bars := preload("res://scripts/video_black_bars.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
var output := ProjectSettings.globalize_path("res://../../build/flat-bars-1217")
var failures: Array[String] = []
var viewport := SubViewport.new()

func _initialize() -> void:
	run.call_deferred()

func snapshot(name: String) -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	image.save_png(output.path_join(name+".png"))
	return image

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	viewport.size = Vector2i(1200,960)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.fov = 65
	viewport.add_child(camera)
	var menu := Menu.new()
	var bars := Bars.new()
	bars.restore([0.1,0.15,0.2,0.05])
	menu.state_provider = func(): return {"has_video":true,"source_uri":"file:///bars-preview.mp4",
		"geometry":0,"stereo":false,"screen_distance":2.0,"screen_scale":100.0,
		"screen_dimensions":Vector2(1.7778,1),"black_bars":bars.ui()}
	camera.add_child(menu)
	menu.set_process(false)
	menu.visible = true
	menu.position = Vector3(0,-0.5,-1.5)
	menu._activate(Menu.SCREEN_SETTINGS)
	menu._activate(Menu.SCREEN_SHAPE_GROUP)
	for language in ["zh","zh_Hant","en","ja"]:
		Menu.I18n.use(language)
		menu.refresh()
		await snapshot(language+"-mode")
		bars.begin_edit()
		menu.refresh()
		await snapshot(language+"-trim")
		bars.cancel()
	menu.queue_free()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.0
	viewport.size = Vector2i(640,360)
	var mesh := QuadMesh.new()
	mesh.size = Vector2(16.0/9,1)
	var im := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	im.fill(Color.BLACK)
	im.fill_rect(Rect2i(32,27,224,144),Color.WHITE)
	var texture := ImageTexture.create_from_image(im)
	var panel := MeshInstance3D.new()
	panel.position.z = -2
	panel.mesh = mesh
	viewport.add_child(panel)
	var material := ShaderMaterial.new()
	panel.material_override = material
	for shader in [Binding.PAIR_SHADER,Binding.plain_variant(Binding.PAIR_SHADER)]:
		material.shader = shader
		material.set_shader_parameter("color_texture", texture)
		material.set_shader_parameter("alpha_texture", texture)
		material.set_shader_parameter("source_size", Vector2(320,180))
		material.set_shader_parameter("stereo_sbs", false)
		material.set_shader_parameter("alpha_enabled", false)
		material.set_shader_parameter("video_trim", bars.saved)
		var image := await snapshot("trimmed")
		for x in [4,320,635]:
			for y in [4,180,355]:
				if image.get_pixel(x,y).r < 0.95: failures.append("Black pixels at %d,%d" % [x,y])
	material.set_shader_parameter("video_trim",Vector4.ZERO)
	var overlay := MeshInstance3D.new()
	overlay.mesh = mesh
	var preview := ShaderMaterial.new()
	preview.shader = preload("res://shaders/video_trim_preview.gdshader")
	preview.set_shader_parameter("margins",bars.saved)
	preview.set_shader_parameter("selected_edge",0)
	overlay.material_override = preview
	panel.add_child(overlay)
	var shown := await snapshot("trim-overlay")
	if shown.get_pixel(64,180).g < 0.6 or shown.get_pixel(64,180).r > 0.6: failures.append("Selected edge not highlighted")
	if shown.get_pixel(320,180).r < 0.95 or shown.get_pixel(32,180).r > 0.1: failures.append("Preview missing original frame")
	var lamp := preload("res://scripts/passthrough_relight.gd").new()
	root.add_child(lamp)
	im.fill(Color.BLACK)
	im.fill_rect(Rect2i(0,23,320,134), Color.WHITE)
	texture.update(im)
	for probe in [true, false, true]:
		var sample := await lamp._capture_image(texture.get_rid(),false,false,Vector2.ONE,false,probe)
		if probe:
			if not is_equal_approx(Bars.measure(sample).bars.y, 23.0/180): failures.append("Eye sample lost the original bars")
		elif sample.get_size() != Vector2i(48,27): failures.append("Ambient sampling size changed")
	lamp.queue_free()
	viewport.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Video black bars render: %d failures" % failures.size())
	quit(0 if failures.is_empty() else 1)
