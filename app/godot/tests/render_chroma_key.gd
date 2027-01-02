extends SceneTree
## GPU pixel verification of video_chroma.gdshader (OpenGL Compatibility):
## pure green, studio green, blue screen, skin/hair/yellow preservation, bounded despill,
## pre-grade keying, embedded subtitle compositing over alpha=0, and fisheye outside-lens alpha=0.

const ChromaKey := preload("res://scripts/video_chroma_key.gd")
const ColorGrade := preload("res://scripts/color_grade.gd")

var checks := 0
var failures: Array[String] = []

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _build_patch_image() -> Image:
	# 6 horizontal strips (256x64):
	# 0: Pure #00FF00 (PTMediaServer default)
	# 1: Lit studio green (0.12, 0.72, 0.15)
	# 2: Human skin (0.80, 0.58, 0.46)
	# 3: Dark hair (0.05, 0.05, 0.05)
	# 4: Bright yellow (0.90, 0.85, 0.15)
	# 5: Green-spilled rim edge (0.45, 0.70, 0.26)
	# 6: Studio blue (0.06, 0.16, 0.75)
	# 7: Pure #0000FF blue
	var colors := [
		Color(0.0, 1.0, 0.0, 1.0),
		Color(0.12, 0.72, 0.15, 1.0),
		Color(0.80, 0.58, 0.46, 1.0),
		Color(0.05, 0.05, 0.05, 1.0),
		Color(0.90, 0.85, 0.15, 1.0),
		Color(0.45, 0.70, 0.26, 1.0),
		Color(0.06, 0.16, 0.75, 1.0),
		Color(0.0, 0.0, 1.0, 1.0),
	]
	var img := Image.create_empty(256, 64, false, Image.FORMAT_RGBA8)
	for i in colors.size():
		img.fill_rect(Rect2i(i * 32, 0, 32, 64), colors[i])
	return img

func _render(viewport: SubViewport) -> Image:
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await process_frame
	await process_frame
	return viewport.get_texture().get_image()

func _sample_patch(img: Image, index: int) -> Color:
	return img.get_pixel(index * 32 + 16, 32)

func _run() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(256, 64)
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_ALWAYS
	root.add_child(vp)

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 1.0
	cam.position = Vector3(0, 0, 2)
	vp.add_child(cam)

	var quad := MeshInstance3D.new()
	var mesh := QuadMesh.new()
	mesh.size = Vector2(4.0, 1.0)
	quad.mesh = mesh
	vp.add_child(quad)

	var controller := ChromaKey.new()
	var mat := controller.create_standalone_material(false)
	var src_tex := ImageTexture.create_from_image(_build_patch_image())
	mat.set_shader_parameter("color_texture", src_tex)
	mat.set_shader_parameter("source_size", Vector2(256, 64))
	mat.set_shader_parameter("video_geometry", 0)
	mat.set_shader_parameter("stereo_sbs", false)
	mat.set_shader_parameter("sharpness", 0.0)
	quad.material_override = mat

	# Pass 1: Default Green screen (similarity=0.55, smoothness=0.10, despill=0.55)
	var out1 := await _render(vp)
	check(_sample_patch(out1, 0).a < 0.02, "Pure #00FF00 keyed to transparent (a=%.3f)" % _sample_patch(out1, 0).a)
	check(_sample_patch(out1, 1).a < 0.02, "Studio green keyed to transparent (a=%.3f)" % _sample_patch(out1, 1).a)
	var skin := _sample_patch(out1, 2)
	check(skin.a > 0.98 and absf(skin.r - 0.80) < 0.04 and absf(skin.g - 0.58) < 0.04 and absf(skin.b - 0.46) < 0.04,
		"Human skin stays opaque and untouched (rgba=%s)" % str(skin))
	check(_sample_patch(out1, 3).a > 0.98, "Dark hair stays opaque (a=%.3f)" % _sample_patch(out1, 3).a)
	check(_sample_patch(out1, 4).a > 0.98, "Bright yellow stays opaque (a=%.3f)" % _sample_patch(out1, 4).a)
	check(_sample_patch(out1, 6).a > 0.98, "Blue stays opaque under Green preset (a=%.3f)" % _sample_patch(out1, 6).a)

	# Pass 2: Bounded Despill comparison on spilled rim patch (index 5)
	mat.set_shader_parameter("chroma_despill", 0.0)
	var no_despill := _sample_patch(await _render(vp), 5)
	mat.set_shader_parameter("chroma_despill", 0.9)
	var with_despill := _sample_patch(await _render(vp), 5)
	check(with_despill.g < no_despill.g - 0.04 and with_despill.r >= no_despill.r,
		"Bounded despill reduces excess green on rim without darkening skin/hair (g: %.3f -> %.3f, r: %.3f -> %.3f)" % [no_despill.g, with_despill.g, no_despill.r, with_despill.r])

	# Pass 3: Blue screen preset (preset=1)
	mat.set_shader_parameter("chroma_preset", 1)
	mat.set_shader_parameter("chroma_despill", 0.55)
	var out_blue := await _render(vp)
	check(_sample_patch(out_blue, 6).a < 0.02 and _sample_patch(out_blue, 7).a < 0.02,
		"Blue preset keys studio blue (%.3f) and pure blue (%.3f)" % [_sample_patch(out_blue, 6).a, _sample_patch(out_blue, 7).a])
	check(_sample_patch(out_blue, 0).a > 0.98 and _sample_patch(out_blue, 2).a > 0.98,
		"Blue preset preserves green (%.3f) and skin (%.3f)" % [_sample_patch(out_blue, 0).a, _sample_patch(out_blue, 2).a])

	# Pass 4: Pre-grade keying (changing color grade does NOT break green key mask!)
	mat.set_shader_parameter("chroma_preset", 0)
	var grade := ColorGrade.new()
	grade.select("Vivid")
	grade.adjust("exposure", 0.8)
	grade.apply(mat)
	var out_graded := await _render(vp)
	check(_sample_patch(out_graded, 0).a < 0.02 and _sample_patch(out_graded, 1).a < 0.02,
		"Color grading runs AFTER keying so green screen remains keyed out")
	check(_sample_patch(out_graded, 2).r > skin.r + 0.05,
		"Color grading still brightens foreground skin (%.3f > %.3f)" % [_sample_patch(out_graded, 2).r, skin.r])
	grade.select("Original")
	grade.apply(mat)

	# Pass 5: Embedded bitmap subtitle composited LAST over transparent keyed-out green region!
	var sub_img := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	sub_img.fill(Color(1.0, 1.0, 1.0, 1.0))
	var sub_tex := ImageTexture.create_from_image(sub_img)
	mat.set_shader_parameter("separate_subtitles", false)
	mat.set_shader_parameter("bitmap_subtitle_enabled", true)
	mat.set_shader_parameter("bitmap_subtitle_texture", sub_tex)
	mat.set_shader_parameter("bitmap_subtitle_rect", Vector4(0.0, 0.0, 0.125, 1.0)) # covers patch 0 (#00FF00)!
	var out_sub := await _render(vp)
	var sub_px := _sample_patch(out_sub, 0)
	check(sub_px.a > 0.95 and sub_px.r > 0.95 and sub_px.g > 0.95 and sub_px.b > 0.95,
		"Embedded subtitle renders crisp opaque white over keyed-out green area (rgba=%s)" % str(sub_px))
	mat.set_shader_parameter("bitmap_subtitle_enabled", false)

	# Pass 5b: a black backdrop. Left half: pure, noisy, lit, dark hair and skin patches; then somebody in
	# front of it with a three-pixel outline, seen over a light room.
	var dark := Image.create_empty(256, 64, false, Image.FORMAT_RGBA8)
	var greys := [0.0, 3.0 / 255.0, 6.0 / 255.0, 20.0 / 255.0]
	for i in 4: dark.fill_rect(Rect2i(i * 32, 0, 32, 64), Color(greys[i], greys[i], greys[i]))
	var person := Color(0.80, 0.58, 0.46)
	for x in range(128, 256):
		var share := clampf((x - 190.5) / 3.0, 0.0, 1.0)
		dark.fill_rect(Rect2i(x, 0, 1, 64), Color(person.r * share, person.g * share, person.b * share))
	mat.set_shader_parameter("color_texture", ImageTexture.create_from_image(dark))
	mat.set_shader_parameter("chroma_preset", 0)
	mat.set_shader_parameter("chroma_similarity", 0.90)
	check(_sample_patch(await _render(vp), 0).a > 0.98, "The widest green screen leaves black where it is")
	mat.set_shader_parameter("chroma_preset", 2)
	mat.set_shader_parameter("chroma_key", Vector3.ZERO)
	mat.set_shader_parameter("chroma_similarity", 0.06)
	mat.set_shader_parameter("chroma_smoothness", 0.04)
	var rims: Array[float] = []
	for strength in [0.0, 1.0]:
		mat.set_shader_parameter("chroma_despill", strength)
		var keyed := await _render(vp)
		if strength > 0.0:
			check(_sample_patch(keyed, 0).a < 0.02 and _sample_patch(keyed, 1).a < 0.02 and _sample_patch(keyed, 2).a < 0.02, "Black and its compression noise go")
			check(_sample_patch(keyed, 3).a > 0.5, "Dark hair beside it stays (a=%.3f)" % _sample_patch(keyed, 3).a)
			var inside := keyed.get_pixel(220, 32)
			check(inside.a > 0.98 and absf(inside.r - person.r) < 0.04, "The person is untouched (%s)" % inside)
		# The darkest the outline gets over a room of 0.8, against the darker of room and person.
		var rim := 0.0
		for x in range(180, 205):
			var px := keyed.get_pixel(x, 32)
			rim = maxf(rim, person.g - (px.g * px.a + 0.8 * (1.0 - px.a)))
		rims.append(rim)
	check(rims[0] > 0.2 and rims[1] < rims[0] * 0.35, "The dark outline is taken out (%.3f -> %.3f)" % rims)
	mat.set_shader_parameter("chroma_similarity", -1.0)
	mat.set_shader_parameter("chroma_despill", 0.0)
	check(_sample_patch(await _render(vp), 0).a > 0.98, "While the eyedropper is out the film shows whole")
	# An off-colour screen with its own colour picked.
	mat.set_shader_parameter("color_texture", src_tex)
	mat.set_shader_parameter("chroma_key", Vector3(0.12, 0.72, 0.15))
	mat.set_shader_parameter("chroma_similarity", 0.40)
	mat.set_shader_parameter("chroma_smoothness", 0.10)
	mat.set_shader_parameter("chroma_despill", 1.0)
	var own := await _render(vp)
	check(_sample_patch(own, 1).a < 0.02 and _sample_patch(own, 2).a > 0.98 and _sample_patch(own, 3).a > 0.98, "A picked green goes, skin and hair stay")
	mat.set_shader_parameter("chroma_preset", 0)
	mat.set_shader_parameter("chroma_similarity", 0.55)
	mat.set_shader_parameter("chroma_despill", 0.55)

	# Pass 6: Fisheye outside-lens alpha == 0 (transparent, never black box)
	var sphere := SphereMesh.new()
	sphere.radius = 5.0
	sphere.height = 10.0
	quad.mesh = sphere
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 90.0
	cam.position = Vector3.ZERO
	cam.rotation = Vector3(0, PI, 0) # look straight backwards (+Z), completely outside 180-deg fisheye (-Z)!
	mat.set_shader_parameter("video_geometry", 2)
	mat.set_shader_parameter("fisheye_fov", 180.0)
	var out_fish := await _render(vp)
	var back_px := out_fish.get_pixel(128, 32)
	check(back_px.a < 0.02, "Fisheye outside lens renders transparent alpha=0 (a=%.3f)" % back_px.a)

	vp.free()
	print("ChromaKey render: %d checks, %d failures" % [checks, failures.size()])
	for message in failures:
		push_error(message)
	quit(0 if failures.is_empty() else 1)
