extends SceneTree
## Render the actual halo, aperture and native mask. The blue wall and green light
## make a gap visible in either channel even when the film is completely black.
const Runtime := preload("res://scripts/passthrough_relight.gd")
const Mask := preload("res://scripts/screen_edge_mask.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Layer := preload("res://scripts/video_layer.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Browser := preload("res://scripts/web_browser_surface.gd")
const PAD := 64
var viewport := SubViewport.new()
var lamp := Runtime.new()
var video := Video.new()
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, why: String) -> void:
	checks += 1
	if not ok: failures.append(why)

func quad(z: float, size: float, material: Material) -> MeshInstance3D:
	var panel := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2.ONE * size
	panel.mesh = mesh
	panel.position.z = z
	panel.material_override = material
	viewport.add_child(panel)
	return panel

func draw(edge: Vector2, native: bool, page: Node = null) -> Image:
	var surface: Node = page if page else video
	surface.set_screen_style(edge, native)
	lamp._place({"surface": surface, "transform": Transform3D(Basis.IDENTITY, Vector3(0, 0, -2)),
		"size": Vector2.ONE, "flat": true, "glow_z": Runtime.VIDEO_GLOW_Z,
		"edge_priority": Runtime.BROWSER_EDGE_PRIORITY if page else Runtime.VIDEO_EDGE_PRIORITY}, 0.0)
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()

func run() -> void:
	root.add_child(video)
	video.set_process(false)
	video.geometry = 0
	video._flat.size = Vector2.ONE
	video.video_layer_shown = true
	video.video_layer = Layer.new(null)
	video.video_layer.window_mask_applied = true
	video.video_layer.window_mask_owner = video
	viewport.size = Vector2i.ONE * (Mask.SIZE + 2 * PAD)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = float(viewport.size.y) / Mask.SIZE
	viewport.add_child(camera)
	var blue := StandardMaterial3D.new()
	blue.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	blue.albedo_color = Color.BLUE
	var wall := quad(-3, 2, blue)
	var panel := quad(-2, 1, video._hole_material)
	viewport.add_child(lamp)
	lamp.show_floor = false
	lamp._bar.fill(Vector3(0, 1, 0))
	lamp._visibility = 1.0
	for edge in [Vector2(0, .05), Vector2(.05, .05), Vector2(.25, .15), Vector2(.25, .025)]:
		wall.visible = true
		lamp.tint_room = false
		var scenery := await draw(edge, false)
		wall.visible = false
		lamp.tint_room = true
		var overlay := await draw(edge, true)
		var peak := video._screen_halo_alpha
		var coverage := Mask.create(1, edge)
		var compensated := Mask.create(1, edge, peak)
		var worst := Vector3.ZERO
		for y in [0, 3, 7, 12, 18, 25, 38, 50, 64, 80, 105, 128, 256, 511]:
			for x in Mask.SIZE:
				var c := coverage.get_pixel(x, y).a
				var under := scenery.get_pixel(PAD + x, PAD + y)
				var over := overlay.get_pixel(PAD + x, PAD + y)
				var movie := compensated.get_pixel(x, y).a * (1.0 - over.a)
				worst.x = maxf(worst.x, absf(movie - c))
				worst.y = maxf(worst.y, absf(under.g - over.g))
				worst.z = maxf(worst.z, absf(under.a - (1.0 - c)))
		print("Feather %s maximum movie, light, aperture errors %s" % [edge, worst])
		check(worst.x < .02 and worst.y < .04 and worst.z < .01, "Layer agreement %s" % edge)
		for result in [scenery, overlay]:
			var mid: Color = result.get_pixel(PAD + 256, PAD + int(edge.y * Mask.SIZE / 2))
			var outer: Color = result.get_pixel(PAD + 256, PAD - 1)
			var inner: Color = result.get_pixel(PAD + 256, PAD)
			check(outer.g > .25 and absf(outer.g - inner.g) < .025, "Continuous light at %s" % edge)
			check(mid.g > outer.g * .35 and mid.g < outer.g * .65, "Half light at %s" % edge)
			check(result.get_pixel(PAD + 256, PAD + 256).a == 0.0, "Centre untouched")
		check(scenery.get_pixel(PAD + 256, PAD).b < .9, "Wall dimmed through the feather")
		check(absf(overlay.get_pixel(PAD + 256, PAD).a - peak) < .02, "No exposed camera strip")
	# During the light's ramp and a full breathing cycle the mask remains static.
	var rim := Vector2(.25, .15)
	var original := Mask.create(1.0, rim)
	for level in [0.2, 1.0]:
		lamp.set_look(level, level)
		lamp.set_color_mode("breathing", Color.GREEN)
		for visibility in [.1, .5, 1.0]:
			lamp._visibility = visibility
			lamp._phase = visibility * TAU
			var projection := await draw(rim, true)
			var mask := Mask.create(1.0, rim, video._screen_halo_alpha)
			var error := 0.0
			for i in 150:
				for p in [Vector2i(i, 256), Vector2i(i, i)]:
					var alpha := projection.get_pixelv(Vector2i.ONE * PAD + p).a
					error = maxf(error, absf(mask.get_pixelv(p).a * (1.0 - alpha) - original.get_pixelv(p).a))
			check(error < .015, "Movie weight during fade %s at %s, error %s" % [visibility, level, error])
	# An eye-buffer movie draws directly over the light. Test black through white.
	video.video_layer_shown = false
	lamp.set_color_mode("fixed", Color.GREEN)
	lamp.set_look(.35, .6)
	var material := ShaderMaterial.new()
	material.shader = Binding.PAIR_SHADER
	material.render_priority = -10
	panel.material_override = material
	material.set_shader_parameter("video_geometry", 0)
	material.set_shader_parameter("stereo_sbs", false)
	material.set_shader_parameter("alpha_enabled", false)
	material.set_shader_parameter("source_size", Vector2(64, 64))
	material.set_shader_parameter("screen_edge", Mask.parameters(1.0, rim))
	for grey in [0.0, .5, 1.0]:
		var frame := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
		frame.fill(Color(grey, grey, grey))
		var texture := ImageTexture.create_from_image(frame)
		material.set_shader_parameter("color_texture", texture)
		material.set_shader_parameter("alpha_texture", texture)
		var lit := await draw(rim, true)
		lamp._visibility = 0
		var unlit := await draw(rim, true)
		lamp._visibility = 1
		var centre := Vector2i.ONE * (PAD + 256)
		var middle := Vector2i(PAD + 256, PAD + 38)
		check(lit.get_pixelv(centre) == unlit.get_pixelv(centre) and lit.get_pixelv(centre).a == 1.0,
			"Eye-buffer centre unchanged at grey %s" % grey)
		check(lit.get_pixelv(middle).g > unlit.get_pixelv(middle).g + .1, "Light reaches the eye-buffer edge")
		check(absf(lit.get_pixelv(middle).r - unlit.get_pixelv(middle).r) < .01, "Movie brightness preserved")
	var page := Browser.new()
	page.layer = Browser.Layer.new()
	page.layer.quality = true
	var hole := ShaderMaterial.new()
	hole.shader = Browser.HOLE
	hole.render_priority = 25
	panel.material_override = hole
	var neighbour := quad(-2, .08, hole)
	neighbour.position.x = .56
	var web := await draw(rim, true, page)
	var join := web.get_pixel(PAD + Mask.SIZE, PAD + 256)
	var inside := web.get_pixel(PAD + Mask.SIZE - 1, PAD + 256)
	check(join.g > .3 and absf(join.g - inside.g) < .025, "No seam between the two web passes")
	check(web.get_pixel(PAD + Mask.SIZE + 30, PAD + 256).a == 0.0, "Neighbouring page clears the outer glow")
	check(web.get_pixel(PAD + 38, PAD + 256).g > .1, "Web aperture retains the inner light")
	lamp.release()
	check(page.layer.halo_alpha == 0, "Disposing the light drops the native page correction")
	page.free()
	neighbour.visible = false
	panel.material_override = video._hole_material
	video.video_layer_shown = true
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = 82
	for size in [Vector2(.68, .38), Vector2(.42, .74)]:
		var pose := Transform3D(Basis.from_euler(Vector3(.12, .81, -.28)), Vector3(0, 0, -.76))
		panel.mesh.size = size
		panel.transform = pose
		video._flat.size = size
		video.set_screen_style(rim, true)
		lamp._place({"surface": video, "transform": pose, "size": size, "flat": true,
			"glow_z": Runtime.VIDEO_GLOW_Z, "edge_priority": Runtime.VIDEO_EDGE_PRIORITY}, 0.0)
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var angled := viewport.get_texture().get_image()
		for direction in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			var half: Vector2 = direction * size * .5
			var samples := PackedFloat32Array()
			for distance in [-.01, 0.0, .01, .075, .18]:
				var p: Vector2 = half - direction * distance * minf(size.x, size.y)
				var pixel := camera.unproject_position(pose * Vector3(p.x, p.y, 0))
				samples.append(angled.get_pixelv(Vector2i(pixel)).a)
			check(minf(samples[0], minf(samples[1], samples[2])) > .60 and samples[3] > .2 \
				and samples[3] < .5 and samples[4] < .01, "Angled %s at %s: %s" % [size, direction, samples])
	video.video_layer = null
	viewport.free()
	video.free()
	for failure in failures: push_error(failure)
	print("Rendered feather and halo: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
