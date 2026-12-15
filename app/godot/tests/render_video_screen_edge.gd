extends SceneTree
## Desktop GPU comparison with the CPU mask. A white wall behind the
## production hole or a black movie should retain exactly 1 - video coverage.
const Mask := preload("res://scripts/screen_edge_mask.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
var viewport := SubViewport.new()
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	run.call_deferred()

func quad(z: float, material: Material) -> MeshInstance3D:
	var panel := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE
	panel.mesh = mesh
	panel.material_override = material
	panel.position.z = z
	viewport.add_child(panel)
	return panel

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func draw() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()

func run() -> void:
	viewport.size = Vector2i.ONE * Mask.SIZE
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 1.0
	viewport.add_child(camera)
	var wall := StandardMaterial3D.new()
	wall.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	var background := quad(-3.0, wall)
	var surface := ShaderMaterial.new()
	quad(-2.0, surface)
	var white := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	white.fill(Color.WHITE)
	var texture := ImageTexture.create_from_image(white)
	var black := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	black.fill(Color.BLACK)
	var movie := ImageTexture.create_from_image(black)
	var source := Binding.PAIR_SHADER
	var hole := preload("res://shaders/video_layer_hole.gdshader")
	for shader in [source, Binding.plain_variant(source), Binding.depth_variant(source), hole]:
		surface.shader = shader
		background.visible = shader == hole
		surface.set_shader_parameter("video_geometry", 0)
		if shader != hole:
			surface.set_shader_parameter("color_texture", texture)
			surface.set_shader_parameter("alpha_texture", texture)
			surface.set_shader_parameter("source_size", Vector2(64, 64))
			surface.set_shader_parameter("stereo_sbs", false)
			surface.set_shader_parameter("alpha_enabled", false)
		for edge in [Vector2(0.08, 0.04), Vector2(0.0, 0.055), Vector2(0.25, 0.15), Vector2(0.08, 0.0), Vector2.ZERO]:
			var reference := Mask.create(2.0, edge)
			surface.set_shader_parameter("screen_edge", Mask.parameters(2.0, edge))
			surface.set_shader_parameter("separate_subtitles", edge.y > 0.05)
			var image := await draw()
			var mismatches := 0
			var worst := 0.0
			for y in [0, 2, 6, 13, 20, 26, 36, 50, 256, 498, 511]:
				for x in Mask.SIZE:
					var expected := reference.get_pixel(x, y).a
					if shader == hole: expected = 1.0 - expected
					var actual := image.get_pixel(x, y)
					var alpha_error := absf(actual.a - expected)
					var rgb := actual.srgb_to_linear().r if shader == hole and edge.y > 0.0 else actual.r
					var color_error := absf(rgb - expected)
					var diff := maxf(alpha_error, color_error)
					worst = maxf(worst, diff)
					# Hard arcs use quad derivatives rather than the analytic normal.
					# The compatibility renderer also rounds very dark RGB in linear space.
					var hard: bool = edge.x > 0 and edge.y == 0
					var color_limit := 0.032 if expected < 0.05 else 0.025
					if (hard and diff > 0.065) or (not hard and (alpha_error > 0.008 or color_error > color_limit)):
						if mismatches < 5: print("Pixel %d,%d expected %.5f, got %s" % [x, y, expected, actual])
						mismatches += 1
			check(mismatches == 0, "%s %s: %d bad pixels, maximum error %.4f" % [shader, edge, mismatches, worst])
		if shader == hole: continue
		# A bright background must show through only the rim of even a pitch-black movie.
		background.visible = true
		surface.set_shader_parameter("color_texture", movie)
		for width in [0.05, 0.15]:
			surface.set_shader_parameter("screen_edge", Mask.parameters(16.0 / 9.0, Vector2(0.05, width)))
			var composed := await draw()
			for y in [80, 256, 431]:
				for x in [80, 256, 431]:
					var pixel := composed.get_pixel(x, y)
					check(pixel.a == 1.0 and pixel.v < 0.01, "%s: background leak at %d,%d: %s" % [shader, x, y, pixel])
			var rim := composed.get_pixel(256, roundi(width * Mask.SIZE * 0.5)).r
			check(composed.get_pixel(256, 0).r > 0.95 and rim > 0.2 and rim < 0.85, "The edge still feathers into the background")
	viewport.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("Rendered video screen edge: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
