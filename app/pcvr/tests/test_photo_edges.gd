extends SceneTree
## Same forced-eye readback as tests/render_photo_depth_resolution.gd.
## A steep monotone near map next to a high contrast silhouette must not
## project the same edge twice. This does not exercise XR multiview.
const WIDTH := 1024

func _initialize() -> void: run.call_deferred()

func run() -> void:
	var target := SubViewport.new()
	target.size = Vector2i(WIDTH,256)
	target.own_world_3d = true
	target.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(target)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = 1.0
	camera.position.z = 2.0
	target.add_child(camera)
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	quad.mesh.size = Vector2(4,1)
	target.add_child(quad)
	var material := ShaderMaterial.new()
	material.shader = preload("res://shaders/photo.gdshader")
	quad.material_override = material
	var source := Image.create(WIDTH,64,false,Image.FORMAT_RGB8)
	source.fill(Color.BLACK)
	source.fill_rect(Rect2i(384,0,256,64),Color.WHITE)
	source.generate_mipmaps()
	material.set_shader_parameter("source_size",Vector2(WIDTH,64))
	material.set_shader_parameter("photo_texture",ImageTexture.create_from_image(source))
	material.set_shader_parameter("photo_depth",true)
	var near := Image.create(512,2,false,Image.FORMAT_R8)
	var repeats := 0
	var count := 0
	# The near map can differ from a real silhouette by several model columns.
	for bias in [-8,-4,0,4,8]:
		for x in 512:
			var distance := maxi(0,absi(x-256)-64+int(bias))
			var n := maxf(0.0,1.0-distance*(0.9/(512.0*0.035)))
			near.fill_rect(Rect2i(x,0,1,2),Color(n,0,0))
		material.set_shader_parameter("depth_texture",ImageTexture.create_from_image(near))
		for strength in [1.0,1.5,2.0]:
			material.set_shader_parameter("depth_strength",strength)
			for eye in [0,1]:
				material.set_shader_parameter("test_eye",eye)
				await RenderingServer.frame_post_draw
				await RenderingServer.frame_post_draw
				var row := target.get_texture().get_image()
				var last := false
				var edges := 0
				for x in range(256,768):
					var inside := row.get_pixel(x,128).r>0.5
					if inside!=last: edges += 1
					last = inside
				if edges!=2: repeats += 1
				count += 1
	print("PCVR_PHOTO_EDGES samples=",count," repeated_or_missing=",repeats)
	quit(1 if repeats else 0)
