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
	return await capture()

## Compare the projection with the coverage of the exact same tilted quad.
## With a saturated halo, each edge sample should belong to the quad or to
## the halo. A gap would expose a strip of the camera between the two.
func plain_camera_edge(camera: Camera3D, panel: MeshInstance3D, size: Vector2, yaw: float) -> void:
	viewport.msaa_3d = Viewport.MSAA_4X
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = 82
	var pose := Transform3D(Basis.from_euler(Vector3(.12, yaw, -.28)), Vector3(0, 0, -.76))
	panel.mesh.size = size
	panel.transform = pose
	video._flat.size = size
	video.set_screen_style(Vector2.ZERO, true)
	var frame := {"surface": video, "transform": pose, "size": size, "flat": true,
		"glow_z": Runtime.VIDEO_GLOW_Z, "edge_priority": Runtime.VIDEO_EDGE_PRIORITY, "plain_camera": true}
	var white := StandardMaterial3D.new()
	white.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	panel.material_override = white
	lamp._visibility = 0.0
	lamp._place(frame, 0.0)
	var coverage := await capture()
	var source := ShaderMaterial.new()
	source.shader = Binding.plain_variant(Binding.PAIR_SHADER)
	var image := Image.create_empty(64, 64, false, Image.FORMAT_RGBA8)
	image.fill(Color.WHITE)
	var texture := ImageTexture.create_from_image(image)
	source.set_shader_parameter("source_size", Vector2(64, 64))
	source.set_shader_parameter("color_texture", texture)
	source.set_shader_parameter("alpha_texture", texture)
	panel.material_override = source
	var movie := await capture()
	panel.material_override = video._hole_material
	var off := await capture()
	# A clear projection alone cannot reveal a missed sample. Repeat over white.
	var background := quad(-3.0, 8.0, white)
	var hole := await capture()
	background.free()
	lamp._visibility = 1.0
	lamp.set_look(.35, .6)
	lamp._bar.fill(Vector3.ZERO)
	lamp._place(frame, 0.0)
	var black := await capture()
	lamp._bar.fill(Vector3.ONE * .01)
	lamp._place(frame, 0.0)
	var dim := await capture()
	lamp._bar.fill(Vector3.ONE)
	lamp.set_look(1.0, 1.0)
	lamp._place(frame, 0.0)
	var lit := await capture()
	var edge_pixels := 0
	var gaps := 0
	var worst := Vector3.ZERO
	var excess := 0.0
	var dimming := 0.0
	var hole_error := 0.0
	var movie_error := 0.0
	for y in range(1, coverage.get_height() - 1):
		for x in range(1, coverage.get_width() - 1):
			var alpha := coverage.get_pixel(x, y).a
			excess = maxf(excess, alpha + lit.get_pixel(x, y).a - 1.0)
			hole_error = maxf(hole_error, absf(alpha + hole.get_pixel(x, y).a - 1.0))
			movie_error = maxf(movie_error, absf(alpha - movie.get_pixel(x, y).a))
			if alpha == 1.0: continue
			if alpha == 0.0 and coverage.get_pixel(x-1, y).a == 0.0 and coverage.get_pixel(x+1, y).a == 0.0 \
					and coverage.get_pixel(x, y-1).a == 0.0 and coverage.get_pixel(x, y+1).a == 0.0: continue
			edge_pixels += 1
			worst.x = maxf(worst.x, off.get_pixel(x, y).a)
			worst.y = maxf(worst.y, black.get_pixel(x, y).a)
			var pixel := dim.get_pixel(x, y)
			dimming = maxf(dimming, .5 * pixel.a - pixel.r)
			var gap := 1.0 - alpha - lit.get_pixel(x, y).a
			if gap > .02: gaps += 1
			worst.z = maxf(worst.z, gap)
	print("Plain camera edge: %d samples, %d gaps, max unlit alpha / dark alpha / gap %s" % [edge_pixels, gaps, worst])
	print("Unlit movie / aperture error: ", movie_error, " / ", hole_error)
	check(movie_error < .01, "Eye-buffer video preserves the tilted quad's sample coverage")
	check(hole_error < .01, "The full aperture clears every covered sample without a lamp")
	check(edge_pixels > 400 and worst.x < .01, "Unlit projection clears the tilted screen")
	check(worst.y < .01, "A black halo does not darken the camera around the picture")
	check(dimming < .01, "A dim grey halo preserves a mid-grey room")
	check(excess < .01, "The light stays outside the movie")
	check(gaps == 0, "No camera slit beside a bright tilted picture")

func capture() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()

## Measure the deepest local minimum between two brighter samples. A single
## gradual rise or fall is fine. A dip followed by a rebound outlines the quad.
func outside_dip(image: Image) -> float:
	var worst := 0.0
	for x in [-1,0,1]:
		for y in [-1,0,1]:
			if x == 0 and y == 0: continue
			var direction := Vector2i(x,y)
			var start := Vector2i.ONE * (PAD + Mask.SIZE / 2) + direction * (Mask.SIZE / 2)
			start -= direction.max(Vector2i.ZERO)
			var high := 0.0
			var low := 1.0
			for step in PAD + 1:
				var level := image.get_pixelv(start + direction * step).r
				worst = maxf(worst, minf(high,level) - low)
				if level >= high:
					high = level
					low = level
				low = minf(low,level)
	return worst

## Quest grey-card regression. The native movie is added to the decoded
## projection. Adding the two encoded values hid a 17-level dark rim.
func check_partial_fade(frame: Dictionary) -> void:
	var grey := Image.create_empty(320, 180, false, Image.FORMAT_RGBA8)
	grey.fill(Color(.5, .5, .5))
	lamp._apply(await lamp._sample_light(grey, true), "layer")
	lamp._bar = lamp._bar_target.duplicate()
	var source := grey.get_pixel(0, 0).srgb_to_linear().r
	var worst_dip := 0.
	var worst_rim := 0.
	for extend in [true, false]:
		lamp.set_extension(extend, .50, .65)
		for width in [.05, .1475, .30]:
			var edge := Vector2(.16, width)
			for strength in [.50, .65, .90, 1.]:
				video.set_screen_style(edge, true, strength)
				lamp._place(frame, 0.)
				var img := await capture()
				var mask := Mask.create(1., edge, Mask.MAX_HALO_ALPHA, strength)
				var rim := 0.
				var dip := 0.
				for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
					var at: Vector2i = Vector2i.ONE * 256 + direction * 256 - direction.max(Vector2i.ZERO)
					var seam := img.get_pixelv(at + Vector2i.ONE * PAD + direction).r
					for i in ceili(width * 512):
						var p: Vector2i = at - direction * i
						var over := img.get_pixelv(p + Vector2i.ONE * PAD)
						var movie := mask.get_pixelv(p).a * (1. - over.a)
						var light := over.srgb_to_linear().r + source * movie
						var level := Color(light, light, light).linear_to_srgb().r
						if i == 0: rim = maxf(rim, movie)
						dip = maxf(dip, minf(seam, .5) - level)
				check(rim < .01 and dip < .012, "Grey rim, extend %s radius %s strength %s: %s / %s" % [extend, width, strength, rim, dip])
				worst_dip = maxf(worst_dip, dip)
				worst_rim = maxf(worst_rim, rim)
	print("Grey feather: maximum dip ", worst_dip * 255., " levels, first pixel movie share ", worst_rim)

func check_extension(panel: MeshInstance3D, wall: MeshInstance3D) -> void:
	# Match the Quest report and the soft preset. The native movie uses the
	# mask below the projection, while a scene erases the band with its hole.
	lamp.set_enabled(true)
	lamp.set_extension(true,1.,1.)
	video._binding.layer = true
	var copy := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	copy.fill(Color.GREEN)
	lamp._apply(await lamp._sample_light(copy,true),"layer")
	lamp._visibility = 1.
	var frame := {"surface":video, "transform":panel.transform,"size":Vector2.ONE, "flat":true,
		"glow_z":Runtime.VIDEO_GLOW_Z,"edge_priority":Runtime.VIDEO_EDGE_PRIORITY}
	for edge in [Vector2(.25,.045),Vector2(.06,.15),Vector2(0,.30)]:
		for amount in [1.,.45]:
			wall.visible = true
			video.set_screen_style(edge,false,amount)
			lamp._place(frame,0.)
			var scene := await capture()
			wall.visible = false
			video.set_screen_style(edge,true,amount)
			lamp._place(frame,0.)
			var over := await capture()
			var alpha := video._screen_halo_alpha
			var mask := Mask.create(1.,edge,alpha,amount)
			var expected := Mask.create(1.,edge,0.,amount)
			var worst := Vector3.ZERO
			var aperture_error := 0.0
			for i in range(0,180,2):
				for pt in [Vector2i(256,i),Vector2i(i,256),Vector2i(i,i),Vector2i(511-i,511-i)]:
					var at: Vector2i = Vector2i.ONE*PAD + pt
					var c := expected.get_pixelv(pt).a
					var top := over.get_pixelv(at)
					var movie := mask.get_pixelv(pt).a * (1.-top.a)
					worst.x = maxf(worst.x,absf(movie-c))
					# The headset decodes projection RGB before adding the native layer.
					var light := Color(0, alpha, 0).srgb_to_linear().g
					worst.y = maxf(worst.y,absf(top.srgb_to_linear().g-light*(1.-c)))
					worst.z = maxf(worst.z,absf(scene.get_pixelv(at).srgb_to_linear().g-(1.-c)))
					aperture_error = maxf(aperture_error,absf(scene.get_pixelv(at).a-(1.-c)))
			check(aperture_error < .01, "Aperture tracks feather at %s, error %s" % [edge,aperture_error])
			check(alpha > .95 and worst.x < .02 and worst.y < .02 and worst.z < .04,
				"Extension meets feather %s strength %s: movie, overlay and scenery errors %s" % [edge,amount,worst])
			check(over.get_pixel(PAD+256,PAD+256).a==0., "Opaque centre stays free of extension")
	video.set_screen_style(Vector2(0,.30),true)
	lamp.set_extension(true,.55,.5)
	lamp._place(frame,0.)
	var dim := await capture()
	check(absf(dim.get_pixel(PAD+256,PAD).g-.96) < .02 and is_equal_approx(video._screen_halo_alpha,.96),
		"Dim surroundings preserve the native mask and picture brightness at the join")
	check(dim.get_pixel(PAD+256,1).g < .5 and dim.get_pixel(PAD+256,1).g > .3, "Extension dims outside the join")
	# The follow glow should differ only outside the picture. Reuse the
	# decoded frame while paused, including after changing the radius.
	video.set_screen_style(Vector2(.06,.15), true)
	lamp._follow_edge(video)
	lamp.set_extension(true,.55,1.)
	lamp._place(frame,0.)
	var extended := await capture()
	lamp.set_look(.75,.3)
	lamp._bar.fill(Vector3(1,0,0))
	lamp.set_extension(false,.55,1.)
	lamp._place(frame,0.)
	var glowing := await capture()
	var difference := 0.0
	for y in range(100):
		for x in range(0,512,3):
			var a := extended.get_pixel(PAD+x,PAD+y)
			var b := glowing.get_pixel(PAD+x,PAD+y)
			difference = maxf(difference, maxf(absf(a.g-b.g),absf(a.a-b.a)))
	check(difference < .01 and glowing.get_pixel(PAD+256,PAD+38).g > .42, "Same picture under both fades, error %s" % difference)
	check(glowing.get_pixel(PAD+256,PAD-1).r < .01 and glowing.get_pixel(PAD+256,2).r > .15,
		"Diffuse colour only enters outside the feather")
	# The previous double fade passed the inside checks above but left a
	# dark band about 20 pixels outside the picture, even with a solid fill.
	lamp.set_look(.75,.85)
	for grey in [.35,.50,.75]:
		var solid := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
		solid.fill(Color(grey,grey,grey))
		lamp._apply(await lamp._sample_light(solid,true),"layer")
		lamp._bar = lamp._bar_target.duplicate()
		for native in [false,true]:
			video.set_screen_style(Vector2(.06,.15),native)
			lamp._place(frame,0.)
			var dip := outside_dip(await capture())
			check(dip < .01, "Outer glow at grey %s, native %s: dip %s" % [grey,native,dip])
	await check_partial_fade(frame)
	lamp._extension.accept_copy(copy)
	lamp.set_extension(true,.55,1.)
	lamp._follow_edge(null)
	video.video_layer_shown = false
	video.set_screen_style(Vector2(.06,.15),true)
	var material := ShaderMaterial.new()
	material.shader = Binding.PAIR_SHADER
	material.render_priority = -10
	material.set_shader_parameter("alpha_enabled",false)
	material.set_shader_parameter("screen_edge",video._screen_edge)
	var red := Image.create_empty(32,32,false,Image.FORMAT_RGBA8)
	red.fill(Color.RED)
	var tex := ImageTexture.create_from_image(red)
	material.set_shader_parameter("color_texture",tex)
	material.set_shader_parameter("alpha_texture",tex)
	panel.material_override = material
	lamp.set_extension(true,.55,1.)
	lamp._place(frame,0.)
	var eye := await capture()
	var mix_pixel := eye.get_pixel(PAD+256,PAD+38)
	check(absf(mix_pixel.r-.5)<.02 and absf(mix_pixel.g-.5)<.02 and mix_pixel.a>.99,"Eye-buffer fade is applied once")
	panel.material_override = video._hole_material
	video._binding.layer = false
	video.video_layer_shown = true
	lamp.set_extension(false,.55,1.)
	lamp._visibility = 1.
	check(video._screen_halo_alpha==0. and not lamp._extension.visible,"Switching back clears compensation and extension")

## A paused movie still moves slightly in view as the viewer breathes.
## Its aperture writes depth before the feather. All four sides must
## retain the overlay, even when viewed at an angle.
func paused_overlay(camera: Camera3D, panel: MeshInstance3D) -> void:
	viewport.msaa_3d = Viewport.MSAA_4X
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = 82
	var size := Vector2(1.60, .90)
	panel.mesh.size = size
	video._flat.size = size
	video.set_screen_style(Vector2(.15, .30), true)
	video._binding.layer = true
	lamp.set_enabled(true)
	lamp._follow_edge(video)
	var copy := Image.create_empty(320, 180, false, Image.FORMAT_RGBA8)
	copy.fill(Color.GREEN)
	lamp._apply(await lamp._sample_light(copy, true), "layer")
	for style in ["extend", "follow", "fixed"]:
		lamp.set_extension(style == "extend", .50, .65)
		lamp.set_color_mode("fixed" if style == "fixed" else "follow", Color.GREEN)
		lamp._follow_edge(video)
		lamp._visibility = 1.
		lamp._bar.fill(Vector3(0, 1, 0))
		lamp.set_look(.75, 1.)
		for angle in [0., 85.]:
			lamp.set_wrap(angle, Vector3.ZERO)
			var missed := 0
			var minimum := 1.
			var samples := 0
			for i in 6:
				var pose := Transform3D(Basis.from_euler(Vector3(.18, .42 + .002 * i, .32)), Vector3(0, .09, -1.57))
				panel.transform = pose
				lamp._place({"surface": video, "transform": pose, "size": size, "flat": true,
					"glow_z": Runtime.VIDEO_GLOW_Z, "edge_priority": Runtime.VIDEO_EDGE_PRIORITY}, 0.)
				var image := await capture()
				for normal in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
					for j in range(-8, 9):
						var p: Vector2 = normal * (size * .5 - Vector2.ONE * .09) + normal.orthogonal() * size * (j * .04)
						var pixel := camera.unproject_position(pose * Vector3(p.x, p.y, 0))
						if not Rect2(Vector2.ZERO, viewport.size).has_point(pixel): continue
						samples += 1
						minimum = minf(minimum, image.get_pixelv(Vector2i(pixel)).a)
						if image.get_pixelv(Vector2i(pixel)).a < .45: missed += 1
			print("Paused overlay ", style, " ", angle, " degrees: missing ", missed, " / ", samples, " minimum ", minimum)
			check(samples > 300 and missed == 0, "Missing paused feather at %s %s: %d" % [style, angle, missed])
	lamp.set_wrap(0., Vector3.ZERO)
	lamp.set_color_mode("follow", Color.WHITE)
	lamp._follow_edge(null)
	video._binding.layer = false
	lamp.release()
	lamp._visibility = 1.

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
	await check_extension(panel,wall)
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
			var ratio := mid.srgb_to_linear().g / maxf(outer.srgb_to_linear().g, .001)
			check(ratio > .35 and ratio < .65, "Half light at %s" % edge)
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
	lamp.set_color_mode("follow", Color.GREEN)
	lamp._follow_edge(page)
	var copy := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	copy.fill(Color.GREEN)
	lamp._apply(await lamp._sample_light(copy,true),"browser")
	lamp.set_look(.75,.85)
	for extend in [false,true]:
		lamp.set_extension(extend,.55,1.)
		lamp._place({"surface":page, "page":true, "transform":panel.transform, "size":Vector2.ONE, "flat":true,
			"glow_z":Runtime.BROWSER_GLOW_Z, "edge_priority":Runtime.BROWSER_EDGE_PRIORITY},0.)
		var result := await capture()
		var mid := result.get_pixel(PAD+38,PAD+256)
		check(absf(mid.srgb_to_linear().g - Color(0,.96,0).srgb_to_linear().g * .5) < .02 and absf(mid.a - .48) < .02,
			"Browser feather over the late aperture")
		check(result.get_pixel(PAD+Mask.SIZE+30,PAD+256).a == 0.0, "Neighbour still clears the outer strips")
	lamp.release()
	lamp._follow_edge(null)
	lamp.set_extension(false,.55,1.)
	lamp._visibility = 1.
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
	await paused_overlay(camera, panel)
	await plain_camera_edge(camera, panel, Vector2(.68, .38), .81)
	await plain_camera_edge(camera, panel, Vector2(.38, .68), -.58)
	video.video_layer = null
	viewport.free()
	video.free()
	for failure in failures: push_error(failure)
	print("Rendered feather and halo: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
