extends SceneTree
## A 360 picture on the compositor layer shows through a hole cleared by the sphere's mesh, whose first and last
## columns meet straight behind the viewer. Every multisample there must be cleared: one left behind is a hairline
## of the scenery through the picture (Quest 3, 2026-12-28). Needs a renderer: run without --headless.
const Geometry := preload("res://scripts/video_geometry.gd")
var failures: Array[String] = []

func _initialize() -> void: _run.call_deferred()

func _run() -> void:
	var viewport := SubViewport.new()
	viewport.transparent_bg = true
	viewport.size = Vector2i(512, 512)
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.current = true
	var wall := StandardMaterial3D.new()
	wall.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	wall.albedo_color = Color.WHITE
	wall.cull_mode = BaseMaterial3D.CULL_DISABLED
	var scenery := MeshInstance3D.new()
	var box := BoxMesh.new(); box.size = Vector3.ONE * 200.0
	scenery.mesh = box; scenery.material_override = wall
	viewport.add_child(scenery)
	var hole := ShaderMaterial.new()
	hole.shader = load("res://shaders/video_layer_hole.gdshader")
	hole.render_priority = -128
	hole.set_shader_parameter("video_geometry", Geometry.Geometry.EQUIRECT_360)
	var sphere := MeshInstance3D.new()
	sphere.mesh = Geometry.hemisphere(50.0, 144, 72, TAU)
	sphere.material_override = hole
	viewport.add_child(sphere)
	# A photo's own shader stays under the hole for what the layer cannot show and must leave the join alone too.
	var photo := ShaderMaterial.new()
	photo.shader = load("res://shaders/photo.gdshader")
	photo.set_shader_parameter("video_geometry", Geometry.Geometry.EQUIRECT_360)
	photo.set_shader_parameter("layer_cut", Vector4(0, 0, 1, 1))
	var white := Image.create(8, 8, false, Image.FORMAT_RGBA8); white.fill(Color.WHITE)
	photo.set_shader_parameter("photo_texture", ImageTexture.create_from_image(white))
	var picture := MeshInstance3D.new()
	picture.mesh = sphere.mesh
	picture.material_override = photo
	viewport.add_child(picture)
	var checks := 0
	# The join lies at +Z. Turn, tilt and roll the head by odd amounts so it crosses the pixels differently each time.
	for step in 12:
		var pose: Vector3 = [Vector3(0, 180, 0), Vector3(0, 180.03, 0), Vector3(0, 179.6, 21), Vector3(12, 181.3, -21), Vector3(-25, 171, 7), Vector3(60, 180.2, 3)][step % 6]
		picture.visible = step >= 6
		camera.rotation_degrees = pose
		for frame in 4: await process_frame
		var image := viewport.get_texture().get_image()
		var left := 0; var most := 0.0
		for y in image.get_height():
			for x in image.get_width():
				var pixel := image.get_pixel(x, y)
				if pixel.a > 0.002 or pixel.r > 0.002: left += 1; most = maxf(most, maxf(pixel.a, pixel.r))
		checks += 1
		print("Photo" if picture.visible else "Film", " ", pose, ": ", left, " pixels left, at most ", snappedf(most, 0.01))
		if left > 0: failures.append("%s keeps a line along the join at %s: %d pixels" % ["Photo" if picture.visible else "Film", pose, left])
	for failure in failures: push_error(failure)
	print("Video hole join: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
