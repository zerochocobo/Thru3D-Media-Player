extends SceneTree
## Render the real strip sampler and the real perimeter, with ordinary GPU
## textures standing in for the Android decoder lease and PixelCopy.
const Extension := preload("res://scripts/screen_extension.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const Lamp := preload("res://scripts/passthrough_relight.gd")
const Surface := preload("res://scripts/media_surface.gd")
const SIZE := Vector2(16.0/9.0, 1.0)
const OUTPUT := "res://../../build/spill-dev/"
class Player extends Node:
	var material := ShaderMaterial.new()
	var _binding := Binding.new()
	var media := {"state":"paused", "last_pair":{"session_id":1}}
	var panel: MeshInstance3D
	var _flat := {"size": Vector2(16.0/9.0,1.0)}
	var screen_curve := 0.0
	var feather := 0.0
	var held := false
	func holding_seek_picture() -> bool: return held
	func active_mirror() -> Vector2i: return Vector2i.ZERO
	func screen_feather_active() -> bool: return feather > 0.0
	func screen_halo(peak: float, _plain_camera := false) -> Dictionary:
		return {"edge": Vector2(.06, feather), "overlay": true} if feather > 0.0 and peak > 0.0 else {}
	var stereo_sbs := false
	var top_bottom := false
	var depth_enabled := false
	func alpha_wanted() -> bool: return false
	func _curve_radius() -> float: return _flat.size.x/deg_to_rad(screen_curve)
	func _curve_rotation() -> float: return 0.0
	func effective_curve_mode() -> String: return "horizontal"
var player := Player.new()
var view := SubViewport.new()
var lamp := Lamp.new()
var frame := {"surface":player, "transform":Transform3D.IDENTITY, "size":SIZE, "flat":true,
	"glow_z": Lamp.VIDEO_GLOW_Z, "edge_priority": Lamp.VIDEO_EDGE_PRIORITY}
var checks := 0
var failures := 0

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAILED ", message)

func capture() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	return view.get_texture().get_image()

func check_seek_strips(layer: bool, radial: bool) -> void:
	var style := "layer=%s radial=%s" % [layer, radial]
	var ext := lamp._extension
	var binding := player._binding
	var pic := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	pic.fill(Color.RED)
	var texture := ImageTexture.create_from_image(pic)
	player.screen_curve = 0.
	player.material.set_shader_parameter("source_size", Vector2(320,180))
	player.material.set_shader_parameter("stereo_sbs", not layer)
	binding.layer = layer
	binding.warped = not layer
	binding.color_rid = texture.get_rid()
	var pair := {"session_id":10, "logical_session_id":5, "width":320, "height":180, "pts_us":5000}
	player.media = {"state":"paused", "last_pair":pair}
	lamp.set_extension(true,.55,1.,radial)
	lamp.update(.5,player,true,0.)
	if layer:
		lamp._apply(await lamp._sample_light(pic.duplicate(),true,pair),"layer")
		lamp.update(.5,player,true,0.)
	var before := (await capture()).get_pixel(500,140)
	check(before.r > .8 and before.a > .5, "Lit before seek " + style)
	player.held = true
	player.media = {"state":"opening", "last_pair":{}}
	pic.fill(Color.BLUE)
	texture.update(pic)
	for i in 2:
		lamp.update(1.,player,true,0.)
		var held := (await capture()).get_pixel(500,140)
		check(ext.visible and held == before and binding._consumers.is_empty(), "Keep rendered strips without a lease " + style)
	player.held = false
	pair.session_id = 11
	player.media.last_pair = pair
	lamp.update(.01,player,true,0.)
	if layer:
		check((await capture()).get_pixel(500,140) == before, "No gap while the new layer copy is pending " + style)
		lamp._apply(await lamp._sample_light(pic.duplicate(),true,pair),"layer")
		lamp.update(.01,player,true,0.)
	var after := (await capture()).get_pixel(500,140)
	check(after.b > .8 and after.a == before.a, "Replace strips at full opacity after seek " + style)
	player.media = {"state":"closed", "last_pair":{}}
	lamp.update(.01,player,true,0.)
	check(not ext.visible and not ext._copy and binding._consumers.is_empty(), "Close clears strips " + style)
	binding.color_rid = RID()

## Single-pixel edges expose any blur, black-bar bleed or accidental row mixing.
func check_radial(camera: Camera3D) -> void:
	var ext := lamp._extension
	var pic := Image.create_empty(1280,720,false,Image.FORMAT_RGBA8)
	pic.fill(Color.BLACK)
	pic.fill_rect(Rect2i(128,72,1024,576),Color.WHITE)
	pic.fill_rect(Rect2i(128,72,1024,1),Color.RED)
	pic.fill_rect(Rect2i(128,647,1024,1),Color.BLUE)
	for x in [128,1151]:
		pic.fill_rect(Rect2i(x,72,1,576),Color.MAGENTA)
		pic.fill_rect(Rect2i(x,194,1,44),Color.GREEN)
	for y in [72,647]:
		pic.fill_rect(Rect2i(879,y,40,1),Color.GREEN)
		pic.set_pixel(640,y,Color.CYAN)
	ext.accept_copy(pic)
	player.material.set_shader_parameter("video_trim",Vector4.ONE * .1)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.fov = 55.
	lamp.set_wrap(0.,camera.global_position)
	lamp.set_extension(true,.8,1.,true)
	lamp._place(frame,0.)
	var rays := await capture()
	rays.save_png(OUTPUT+"radial-flat.png")
	var atlas := ext._capture.get_texture().get_image()
	check(atlas.get_size() == Vector2i(1280,8), "Single sharp row per source edge and eye")
	check(atlas.get_pixel(640,0).g > .99 and atlas.get_pixel(638,0).g < .01, "One-pixel detail survives trim and stretch")
	check(rays.get_pixel(500,288).a == 0., "Radial stretch leaves the whole picture untouched")
	for point in [Vector3(.675,.75,0), Vector3(1.33,.375,0), Vector3(-1.33,.375,0), Vector3(.45,-.5,.55)]:
		var sample := rays.get_pixelv(Vector2i(camera.unproject_position(point)))
		check(sample.g > .98 and sample.r < .02 and sample.b < .02, "Top and sides radiate, floor follows the column at %s: %s" % [point,sample])
	# Supply only four native rows and a black thumbnail. The padding on
	# each short row must never be stretched into the picture.
	var rows := Image.create_empty(1280,4,false,Image.FORMAT_RGBA8)
	var lines := Extension.layer_lines(pic.get_size(),0,false,false,Vector4.ONE*.1,Vector2.ZERO)
	for row in 4:
		var i := 4 * row
		var start := Vector2i(lines[i],lines[i+1])
		var step := Vector2i.RIGHT if row < 2 else Vector2i.DOWN
		for column in (1280 if row < 2 else 720):
			rows.set_pixel(column,row,pic.get_pixelv(start + step * column))
	var thumb := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	thumb.fill(Color.BLACK)
	ext.accept_copy(thumb,rows,pic.get_size())
	await capture()
	var direct := ext._capture.get_texture().get_image()
	check(direct.get_data() == atlas.get_data(), "Native one-pixel layer lines match the cropped GPU texture")
	player.material.set_shader_parameter("mirror_axes",Vector2.ONE)
	await capture()
	direct = ext._capture.get_texture().get_image()
	check(direct.get_pixel(200,0).b > .99 and direct.get_pixel(960,2).g > .99, "Both mirror axes on the sharp layer copy")
	player.material.set_shader_parameter("mirror_axes",Vector2.ZERO)
	lamp.set_extension(true,.55,.4,true)
	lamp._place(frame,0.)
	var dim := await capture()
	check(absf(dim.get_pixel(440,133).a - .4) < .02, "Radial brightness")
	lamp.set_extension(true,.55,1.)
	lamp._place(frame,0.)
	await capture()
	check(ext._capture.size == Vector2i(384,128) and ext._display.shader == Extension.DISPLAY, "Paused switch restores filtered rows")
	player.material.set_shader_parameter("video_trim",Vector4.ZERO)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.fov = 75.

func run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT))
	view.size = Vector2i(1000,576)
	view.own_world_3d = true
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.0
	camera.position.z = 2.0
	view.add_child(camera)
	view.add_child(player)
	view.add_child(lamp)
	lamp.show_floor = false
	lamp.set_enabled(true)
	lamp.set_extension(true,.55,1.)
	player.material.shader = Binding.PAIR_SHADER
	var decoder := Extension.sampler(Binding.DECODER_SHADER)
	check(decoder != null and decoder.code.contains("samplerExternalOES color_texture") and decoder.code.contains("* color_uv_scale"),"External decoder sampler keeps the active texture area")
	player._binding.layer = true
	var pic := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	pic.fill(Color.RED)
	pic.fill_rect(Rect2i(0,90,320,90),Color.BLUE)
	var stats := await lamp._sample_light(pic,true)
	lamp._apply(stats,"layer")
	lamp._step(.5,true,true,frame,0.)
	var ext := lamp._extension
	var outside := await capture()
	outside.save_png(OUTPUT+"strips-render.png")
	var atlas := ext._capture.get_texture().get_image()
	atlas.save_png(OUTPUT+"atlas.png")
	check(ext.visible and not lamp._edge.visible and not lamp._glow.visible,"Only extension is visible")
	check(outside.get_pixel(500,288).a == 0.0,"The centre is untouched")
	check(outside.get_pixel(500,140).r > .8 and outside.get_pixel(500,435).b > .8,"Top and bottom match their sides")
	check(outside.get_pixel(760,222).r > .8 and outside.get_pixel(240,358).b > .8,"Sides keep a horizontal horizon")
	check(outside.get_pixel(765,220).a > outside.get_pixel(865,220).a and outside.get_pixel(990,220).a < .01,"Falloff")
	await check_radial(camera)
	var boxed := pic.duplicate() as Image
	boxed.fill_rect(Rect2i(0,0,320,27),Color.BLACK)
	boxed.fill_rect(Rect2i(0,171,320,9),Color.BLACK)
	player.material.set_shader_parameter("video_trim",Vector4(0,.15,0,.05))
	ext.accept_copy(boxed)
	outside = await capture()
	check(outside.get_pixel(500,140).r > .8 and outside.get_pixel(500,435).b > .8,"Extension follows asymmetric trim on the full layer copy")
	player.material.set_shader_parameter("video_trim",Vector4.ZERO)
	ext.accept_copy(pic)
	lamp.set_extension(true,.15,.5)
	lamp._place(frame,0)
	var short := await capture()
	check(short.get_pixel(760,222).a < .51 and short.get_pixel(760,222).a > .4 and short.get_pixel(865,220).a < .01,"Independent length and brightness")
	lamp.set_extension(true,.55,1.)
	player.stereo_sbs = true
	player.top_bottom = true
	ext.accept_copy(pic)
	lamp._place(frame,0)
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_pixel(192,20).r > .95 and atlas.get_pixel(192,90).b > .95,"Top-bottom keeps both eyes")
	player.material.set_shader_parameter("swap_eyes",true)
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_pixel(192,20).b > .95 and atlas.get_pixel(192,90).r > .95,"Swapped eyes on a paused layer")
	# Even with a user alignment offset, both eyes' side strips stay in the
	# common visible rectangle instead of sampling the discarded bands.
	var stereo_box := pic.duplicate() as Image
	stereo_box.fill_rect(Rect2i(0,0,64,180),Color.BLACK)
	stereo_box.fill_rect(Rect2i(288,0,32,180),Color.BLACK)
	ext.accept_copy(stereo_box)
	player.material.set_shader_parameter("video_trim",Vector4(.2,0,.1,0))
	player.material.set_shader_parameter("stereo_offset",Vector2(.1,0))
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_pixel(192,32).b > .95 and atlas.get_pixel(192,112).r > .95,"Aligned stereo extension respects both trimmed edges")
	player.material.set_shader_parameter("video_trim",Vector4.ZERO)
	player.material.set_shader_parameter("stereo_offset",Vector2.ZERO)
	lamp._use_source(player, ["page"])
	check(not ext.visible and not ext._copy and not lamp._has_frame, "Drop the previous source immediately")
	var web := frame.duplicate()
	web.page = true
	player.material.set_shader_parameter("mirror_axes",Vector2(0,1))
	lamp._apply(await lamp._sample_light(pic,true), "browser")
	lamp._step(.5,true,true,web,0.)
	outside = await capture()
	check(outside.get_pixel(500,140).r > .8 and outside.get_pixel(500,435).b > .8,"Page has independent orientation")
	# A narrow bright line must spread before it reaches the original edge.
	# The first row of the atlas tracks the inner boundary while paused.
	var pattern := Image.create_empty(320,180,false,Image.FORMAT_RGBA8)
	pattern.fill(Color.BLUE)
	pattern.fill_rect(Rect2i(0,23,320,9),Color.RED)
	pattern.fill_rect(Rect2i(158,0,4,180),Color.GREEN)
	ext.accept_copy(pattern)
	player.feather = .15
	lamp._place(web,0.)
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_pixel(80,0).r > .95 and atlas.get_pixel(80,10).b > .95, "Inside follows the image, contact follows the edge")
	check(atlas.get_pixel(192,0).g > .9 and atlas.get_pixel(192,10).g < .4, "Bright detail diffuses before reaching the outer strips")
	player.feather = .045
	lamp._place(web,0.)
	await capture()
	check(ext._capture.get_texture().get_image().get_pixel(80,0).b > .95, "Radius change resamples the paused picture")
	player.feather = 0.
	lamp.set_enabled(false)
	lamp._step(.01,false,false,web,0.)
	await capture()
	check(not ext.visible and not ext.is_processing() and not ext._copy,"Disabled light stays off")
	lamp.set_enabled(true)
	lamp._use_source(player, ["live"])
	frame.live = true
	lamp._step(.5,true,true,frame,0.)
	player.material.set_shader_parameter("swap_eyes",false)
	player.material.set_shader_parameter("mirror_axes",Vector2.ZERO)
	player.stereo_sbs = false
	player.top_bottom = false
	player._binding.layer = false
	player._binding.material = player.material
	pic.fill(Color.GREEN)
	pic.fill_rect(Rect2i(160,0,160,180),Color.RED)
	var tex := ImageTexture.create_from_image(pic)
	player._binding.color_rid = tex.get_rid()
	player._binding.ticket = {"frame_id":1,"slot_token":1}
	player.material.set_shader_parameter("stereo_sbs",true)
	player.material.set_shader_parameter("source_size",Vector2(320,180))
	player._binding.warped = true
	player.depth_enabled = true
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_pixel(192,24).g > .95 and atlas.get_pixel(192,70).r > .95,"Prewarped left and right")
	check(player._binding._consumers.has(ext._sample) and not ext._sample.get_shader_parameter("depth_enabled"),"Shares lease with no double warp")
	pic.fill_rect(Rect2i(0,0,160,180),Color.BLUE)
	tex.update(pic)
	player._binding.warp_revision += 1
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_pixel(192,24).b > .95 and atlas.get_pixel(192,70).r > .95,"Rewarping a paused pair refreshes strips without a new decoder frame")
	pic.fill_rect(Rect2i(0,0,160,180),Color.GREEN)
	tex.update(pic)
	player._binding.warp_revision += 1
	player.material.set_shader_parameter("video_trim",Vector4(.1,.2,.15,.1))
	pic.fill_rect(Rect2i(0,0,320,36),Color.BLACK)
	pic.fill_rect(Rect2i(0,162,320,18),Color.BLACK)
	for x in [0,160]:
		pic.fill_rect(Rect2i(x,0,16,180),Color.BLACK)
		pic.fill_rect(Rect2i(x+136,0,24,180),Color.BLACK)
	tex.update(pic)
	lamp.set_extension(true,1.,1.,true)
	lamp.set_wrap(150.,camera.global_position)
	lamp._place(frame,0.)
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_size() == Vector2i(180,8) and atlas.get_pixel(90,1).g > .99 and atlas.get_pixel(90,5).r > .99,
		"Radial stretch keeps both paused prewarped eyes separate")
	for row in 4:
		check(atlas.get_pixel(90,row).g > .99 and atlas.get_pixel(90,row+4).r > .99, "Both generated eyes trim edge %d" % row)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.rotation.y = deg_to_rad(-75.)
	var radial_side := await capture()
	check(radial_side.get_pixel(500,288).g > .9 and radial_side.get_pixel(500,288).r < .01, "Sharp wrapped side uses current eye")
	lamp.set_extension(true,.55,1.)
	player.material.set_shader_parameter("video_trim",Vector4.ZERO)
	pic.fill(Color.GREEN)
	pic.fill_rect(Rect2i(160,0,160,180),Color.RED)
	tex.update(pic)
	# Changing the surround must not disturb the paused 2D-to-3D pair.
	var samples := lamp.samples
	lamp.set_wrap(150.,camera.global_position)
	lamp._place(frame,0.)
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	camera.rotation.y = deg_to_rad(-75.)
	var wrapped := await capture()
	var side_pixel := wrapped.get_pixel(500,288)
	check(side_pixel.g > .2 and side_pixel.r < .01 and lamp.samples == samples and player._binding._consumers.has(ext._sample),
		"Side view keeps the pinned left eye without an extra readback")
	lamp.set_wrap(0.,camera.global_position)
	lamp._place(frame,0.)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.rotation.y = 0.
	player._binding.warped = false
	player.material.set_shader_parameter("stereo_sbs",false)
	player.material.set_shader_parameter("depth_shift",.16)
	player.material.set_shader_parameter("depth_convergence",.25)
	var depth := Image.create_empty(64,32,false,Image.FORMAT_R8)
	depth.fill(Color.WHITE)
	var mask := ImageTexture.create_from_image(depth)
	player._binding.alpha_rid = mask.get_rid()
	await capture()
	atlas = ext._capture.get_texture().get_image()
	check(atlas.get_pixel(192,1).g > .95 and atlas.get_pixel(192,65).r > .95,"Inverse warp uses each eye")
	player.depth_enabled = false
	player.material.set_shader_parameter("rotation_degrees",90)
	outside = await capture()
	check(outside.get_pixel(500,140).g > .8 and outside.get_pixel(500,435).r > .8,"Rotation follows video")
	player.material.set_shader_parameter("rotation_degrees",0)
	var panel := MeshInstance3D.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.texture_repeat = false
	panel.material_override = material
	panel.mesh = QuadMesh.new()
	panel.mesh.size = SIZE
	view.add_child(panel)
	player.panel = panel
	lamp.debug_parts.sample = false
	var file := OS.get_environment("SCREEN_EXTENSION_IMAGE")
	var scene := Image.load_from_file(file) if FileAccess.file_exists(file) else pic
	scene.generate_mipmaps()
	tex = ImageTexture.create_from_image(scene)
	player._binding.color_rid = tex.get_rid()
	player.material.set_shader_parameter("source_size",Vector2(scene.get_size()))
	material.albedo_texture = tex
	var flat := await capture()
	flat.save_png(OUTPUT+"extension-flat.png")
	camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	for angle in [100,180]:
		var radius := SIZE.x/deg_to_rad(float(angle))
		player.screen_curve = angle
		panel.mesh = Surface._cylinder(SIZE,radius)
		camera.fov = 84 if angle == 180 else 53
		camera.rotation.y = deg_to_rad(-61) if angle == 180 else 0.
		camera.position.z = radius if angle == 180 else 2.
		lamp.update(.5,player,true,0.)
		var curved := await capture()
		curved.save_png(OUTPUT+"extension-%d.png" % angle)
		check(curved.get_pixel(740,288).a > .1 and ext.mesh.get_aabb().size.z > 0,"Curved perimeter %d" % angle)
		if angle == 100:
			var coverage := 1.0
			for x in range(250,750):
				for y in range(109,160):
					coverage = minf(coverage,curved.get_pixel(x,y).a)
			check(coverage > .50, "No transparent seam above the curved screen, minimum alpha %s" % coverage)
		lamp.set_extension(true,.55,1.,true)
		lamp.update(.5,player,true,0.)
		var radial := await capture()
		radial.save_png(OUTPUT+"radial-%d.png" % angle)
		check(radial.get_pixel(740,288).a > .1 and ext._display.shader == Extension.RADIAL,"Radial curved perimeter %d" % angle)
		# Omit the opaque movie to inspect just the part drawn over a
		# compositor layer. Aim down the local normal near the top edge.
		panel.visible = false
		player.feather = .15
		var point := Vector3.ZERO
		if angle == 180:
			point = Vector3(sin(-camera.rotation.y), 0, 1.0 - cos(camera.rotation.y)) * radius
		for style in ["radial","extend","glow"]:
			lamp.set_extension(style != "glow",.55,1.,style == "radial")
			lamp.update(.5,player,true,0.)
			var overlay := await capture()
			var weights := []
			for height in [.505,.495,.425,.34]:
				var pixel := camera.unproject_position(point + Vector3.UP * height)
				weights.append(overlay.get_pixelv(Vector2i(pixel)).a)
			check(weights[0] > .9 and weights[1] > .9 and absf(weights[2] - .48) < .045 and weights[3] < .01,
				"Curved fade %d, %s: %s" % [angle, style, weights])
		lamp.set_extension(true,.55,1.)
		panel.visible = true
		player.feather = 0.
		lamp.update(.5,player,true,0.)
		check(not ext._band.visible, "No leftover inner band when disabling feather")
	lamp.update(.01,player,false,0.)
	check(not ext.visible and player._binding._consumers.is_empty(),"Hiding detaches the active texture")
	lamp.update(.5,player,true,0.)
	await capture()
	check(ext.visible and not player._binding._consumers.is_empty(),"Resuming shares the current frame")
	lamp.set_extension(false,.55,1.)
	check(not ext.visible and player._binding._consumers.is_empty(),"Detaches on style change")
	panel.visible = false
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.rotation = Vector3.ZERO
	camera.position.z = 2.0
	frame.plain_camera = true
	lamp.tint_room = true
	lamp._visibility = 1.0
	lamp._bar.fill(Vector3.ONE*Color(.5,.5,.5).srgb_to_linear().r)
	for setting in [Vector2(.75,.85),Vector2.ONE]:
		lamp.set_look(setting.x,setting.y)
		lamp._place(frame,0.)
		var halo := await capture()
		var previous := 2.0
		var worst_rise := 0.0
		for x in range(757,960,4):
			var p := halo.get_pixel(x,288)
			var luminance := p.r + .5 * (1.0-p.a)
			worst_rise = maxf(worst_rise,luminance-previous)
			previous = minf(previous,luminance)
		check(previous > .50 and worst_rise < .02, "No dark band over a gray room at %s" % setting)
		check(halo.get_pixel(900,288).r > .28, "Gray halo still bright at half a screen height")
	player._binding.color_rid = RID()
	player._binding.alpha_rid = RID()
	for layer in [true,false]:
		for radial in [false,true]:
			await check_seek_strips(layer,radial)
	lamp.release()
	view.queue_free()
	await process_frame
	await process_frame
	print("Picture extension: %d checks, %d failures" % [checks,failures])
	quit(0 if failures == 0 else 1)
