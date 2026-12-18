extends "res://tests/render_feather_halo.gd"
## Render from the seat, including looking straight out to the sides.
## Both styles should surround a flat movie without moving the picture itself.
const OUTPUT := "res://../../build/spill-dev/"
const Surface := preload("res://scripts/media_surface.gd")
const SIZE := Vector2(16. / 9., 1.)
var camera := Camera3D.new()
var frame := {"surface":video, "transform":Transform3D(Basis.IDENTITY,Vector3(0,0,-1.5)),
	"size":SIZE, "flat":true, "glow_z":Runtime.VIDEO_GLOW_Z, "edge_priority":Runtime.VIDEO_EDGE_PRIORITY}

func look(yaw: float, pitch := 0.) -> Image:
	camera.rotation = Vector3(deg_to_rad(pitch),deg_to_rad(yaw),0)
	return await capture()

func render_wrap(degrees: float, eye := Vector3.ZERO) -> void:
	lamp.set_wrap(degrees, eye)
	lamp._place(frame, 0.)

func run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT))
	root.add_child(video)
	video.set_process(false)
	video.geometry = 0
	video._flat.size = SIZE
	video._binding.layer = true
	viewport.size = Vector2i(960,600)
	viewport.transparent_bg = true
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	viewport.add_child(camera)
	camera.fov = 90.
	var picture := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	picture.fill(Color(.5,.5,.5))
	var material := ShaderMaterial.new()
	material.shader = Binding.PAIR_SHADER
	material.render_priority = -10
	material.set_shader_parameter("alpha_enabled",false)
	material.set_shader_parameter("source_size",Vector2(picture.get_size()))
	var tex := ImageTexture.create_from_image(picture)
	material.set_shader_parameter("color_texture",tex)
	material.set_shader_parameter("alpha_texture",tex)
	var panel := quad(-1.5,1.,material)
	panel.mesh.size = SIZE
	var original := panel.mesh
	viewport.add_child(lamp)
	lamp.show_floor = false
	lamp.set_enabled(true)
	lamp.set_extension(true,1.,1.)
	lamp.set_look(.75,.85)
	video.set_screen_style(Vector2(.06,.15),true)
	material.set_shader_parameter("screen_edge",video._screen_edge)
	lamp._follow_edge(video)
	lamp._apply(await lamp._sample_light(picture,true),"layer")
	lamp._bar = lamp._bar_target.duplicate()
	lamp._visibility = 1.
	for extend in [true,false]:
		lamp.set_extension(extend,1.,1.)
		var base: Image
		var mesh: Mesh
		var previous := -1.
		for angle in [0.,90.,180.]:
			render_wrap(angle)
			var front := await look(0.)
			if angle == 0.: base = front
			if angle == 90.: mesh = lamp._extension.mesh
			if angle == 180.:
				check(lamp._extension.mesh == mesh,"A new angle reuses the mesh")
			check(base.get_region(Rect2i(320,210,320,180)).get_data() == front.get_region(Rect2i(320,210,320,180)).get_data(),
				"Inside of the screen stays fixed at %s" % angle)
			var lowest := 1.
			for y in range(192,408):
				for x in range(295,665):
					lowest = minf(lowest,front.get_pixel(x,y).r)
			check(lowest > .42,"Unbroken feather at %s, extend %s, minimum %s" % [angle,extend,lowest])
			var side := await look(-75.)
			var level := side.get_pixel(480,300).r
			print("Extend ",extend," angle ",angle," at 75 degrees ",level)
			check(level > previous+.025,"Increasing wrap exposes more of the surround at 75 degrees")
			previous = level
			if angle == 180.:
				var oblique := await look(-60.)
				var minimum := 1.
				for y in range(115,480):
					for x in range(1,320):
						minimum = minf(minimum, oblique.get_pixel(x,y).r)
				check(minimum > .35, "No isolated gaps at a grazing angle, minimum %s" % minimum)
				for direction in [Vector2(90,0),Vector2(-90,0),Vector2(0,90),Vector2(0,-90)]:
					var around := await look(direction.x,direction.y)
					check(around.get_pixel(480,300).r > .08, "Visible at %s with extension %s" % [direction,extend])
		check(original == panel.mesh and panel.transform == frame.transform, "Original panel and pose are unchanged")
		render_wrap(0.)
		var restored := await look(0.)
		check(base.get_data() == restored.get_data(), "Zero restores the previous rendering")
		if extend:
			# At 1.5 heights away, a 60-degree glance falls 1.71 heights past the
			# side edge or 2.10 past the top. The former maximum ended at 1.2.
			for direction in [Vector2(60,0),Vector2(-60,0),Vector2(0,60),Vector2(0,-60)]:
				var distant := await look(direction.x, direction.y)
				var alpha := distant.get_pixel(480,300).a
				print("Flat maximum at ", direction, ": ", alpha)
				check(alpha > .29, "Flat maximum reaches %s" % direction)
			lamp.set_extension(true,.55,1.)
			render_wrap(0.)
			var normal := await look(-60.)
			check(normal.get_pixel(480,300).a == 0., "Default still fades before the far periphery")
			check(is_equal_approx(lamp._extension._display.get_shader_parameter("reach"), .6825),
				"Default extension length is unchanged")
	for mode in ["horizontal","vertical","spherical"]:
		frame.flat = false
		var span := SIZE.x if mode == "horizontal" else (SIZE.y if mode == "vertical" else SIZE.length())
		var radius := span / PI
		var rotation := PI / 2.0 if mode == "vertical" else 0.
		frame.bend = {"radius":radius,"mode":mode,"rotation":rotation}
		panel.mesh = Surface.ScreenSphere.mesh(SIZE,radius) if mode == "spherical" else Surface._cylinder(SIZE,radius,48,rotation)
		for extend in [true,false]:
			lamp.set_extension(extend,1.,1.)
			render_wrap(150.)
			var centre := await look(0.)
			var side := await look(-75.)
			check(absf(centre.get_pixel(480,300).r - .5) < .02 and side.get_pixel(480,300).r > .08,
				"Curved picture with wrapped surround %s, extend %s" % [mode,extend])
		lamp.set_extension(true,1.,1.,true)
		render_wrap(150.)
		var radial := await look(-75.)
		check(radial.get_pixel(480,300).r > .45, "Radial stretch follows a wrapped %s screen" % mode)
	panel.mesh = original
	frame.erase("bend")
	frame.flat = true
	var file := OS.get_environment("SCREEN_EXTENSION_IMAGE")
	if FileAccess.file_exists(file):
		var scene := Image.load_from_file(file)
		scene.convert(Image.FORMAT_RGBA8)
		material.set_shader_parameter("source_size",Vector2(scene.get_size()))
		material.set_shader_parameter("color_texture",ImageTexture.create_from_image(scene))
		scene.resize(320,180,Image.INTERPOLATE_LANCZOS)
		lamp._apply(await lamp._sample_light(scene,true),"layer")
		lamp._bar = lamp._bar_target.duplicate()
		for extend in [true,false]:
			lamp.set_extension(extend,1.,1.)
			for angle in [0,150,180]:
				render_wrap(angle)
				for yaw in [0,-60]:
					var preview := await look(yaw)
					preview.convert(Image.FORMAT_RGB8)
					preview.save_png(OUTPUT + "wrap-%s-%d-%d.png" % ["extend" if extend else "glow", angle, -yaw])
	# Plain screens must also wrap, without relying on the feather strip mesh.
	video.set_screen_style(Vector2.ZERO,true)
	material.set_shader_parameter("screen_edge",Vector4.ZERO)
	lamp._follow_edge(null)
	lamp.set_extension(true,1.,1.)
	lamp._apply(await lamp._sample_light(picture,true),"layer")
	lamp._visibility = 1.
	render_wrap(150.)
	var plain := await look(90.)
	check(plain.get_pixel(480,300).r > .1 and not lamp._extension._band.visible, "Plain extension wraps with feather off")
	lamp.set_extension(false,1.,1.)
	lamp._visibility = 1.0
	for mode in ["fixed","breathing","follow"]:
		lamp.set_color_mode(mode,Color.WHITE)
		lamp._bar.fill(Vector3.ONE * .4)
		render_wrap(180.)
		var side := await look(90.)
		check(side.get_pixel(480,300).r > .10 and not lamp._extension.visible,"Plain halo wraps in %s" % mode)
	# Native browser apertures draw late, so only the inner feather sits
	# above them. The wrapped outer surface stays below adjacent windows.
	panel.visible = false
	var page := Browser.new()
	page.layer = Browser.Layer.new()
	page.layer.quality = true
	page.set_screen_style(Vector2(.06,.15),true)
	frame.page = true
	frame.surface = page
	frame.edge_priority = Runtime.BROWSER_EDGE_PRIORITY
	frame.glow_z = Runtime.BROWSER_GLOW_Z
	lamp._follow_edge(page)
	lamp._apply(await lamp._sample_light(picture,true),"browser")
	lamp._bar = lamp._bar_target.duplicate()
	for extend in [true,false]:
		lamp.set_extension(extend,1.,1.)
		render_wrap(180.)
		var web := await look(0.)
		var side := await look(75.)
		check(web.get_pixel(480,300).a == 0. and web.get_pixel(480,215).a > .4 and side.get_pixel(480,300).r > .15,
			"Native page keeps its aperture, feather and wrap")
		check(lamp._extension._inside.render_priority > 25 and lamp._extension._display.render_priority < 25,
			"Page draw order remains split")
	lamp.set_color_mode("fixed",Color.WHITE)
	lamp._follow_edge(null)
	lamp._visibility = 1.
	lamp._bar.fill(Vector3.ONE * .4)
	render_wrap(180.)
	var fixed_page := await look(0.)
	check(lamp._glow.mesh.get_surface_count() == 2 and fixed_page.get_pixel(480,215).a > .25, "Fixed light retains the native aperture")
	video._binding.layer = false
	lamp.release()
	page.free()
	viewport.free()
	video.free()
	for failure in failures: push_error(failure)
	print("Screen wrap: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
