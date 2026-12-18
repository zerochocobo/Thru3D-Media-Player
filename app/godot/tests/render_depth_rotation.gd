extends SceneTree
## GitHub issue 18: a turned screen keeps 2D->3D parallax horizontal in the world.
## 1. The video shader's inverse warp moves each eye along depth_axis by the expected amount.
## 2. mpv_video_display turns the screen's angle and mirror into that axis and the bridge's quarter turns.
## 3. End to end on a turned, mirrored screen: the near disc's disparity between the eyes is horizontal on the
##    rendered view at 0/90/180/270 and an oblique angle; the former fixed axis is vertical at 90 (the bug).
## Anaglyphs (red: left eye, cyan: right) go to build/output/depth-rotation. Desktop OpenGL; the eye is forced
## through a uniform. XR multiview, Android and the bridge's native pair are not tested here.

const Video := preload("res://scripts/mpv_video_display.gd")
const SHIFT := 0.1
const CONVERGENCE := 0.35
const VIEW := 200
const SCREEN := Vector2(1.6, 0.9)
var failures: Array[String] = []
var checks := 0
var viewport: SubViewport
var quad: MeshInstance3D
var material: ShaderMaterial

class Host extends RefCounted:
	var turns: Array = []
	var cuts: Array[Vector4] = []
	func set_mpv_depth_trim(_id: int, left: float, top: float, right: float, bottom: float) -> bool:
		cuts.append(Vector4(left,top,right,bottom)); return true
	var views := 0
	func set_mpv_depth_view(_id: int, _shift: float, _plane: float) -> bool:
		views += 1; return true
	func set_mpv_depth_turns(id: int, value: int) -> bool:
		turns.append([id, value]); return true

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/depth-rotation")
	DirAccess.make_dir_recursive_absolute(output)
	await _logic()
	viewport = SubViewport.new()
	viewport.size = Vector2i(VIEW, VIEW)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var environment := WorldEnvironment.new()
	environment.environment = Environment.new()
	environment.environment.background_mode = Environment.BG_COLOR
	environment.environment.background_color = Color(0, 0, 0)
	viewport.add_child(environment)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 2.0
	camera.position.z = 2.0
	viewport.add_child(camera)
	quad = MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	viewport.add_child(quad)
	var shader := Shader.new()
	shader.code = FileAccess.get_file_as_string("res://shaders/video_rvm_pair.gdshader") \
		.replace('#include "res://shaders/video_coordinates.gdshaderinc"', FileAccess.get_file_as_string("res://shaders/video_coordinates.gdshaderinc")) \
		.replace("varying flat int eye_index;", "uniform int test_eye = 0;\nvarying flat int eye_index;") \
		.replace("eye_index = int(VIEW_INDEX);", "eye_index = test_eye;")
	material = ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("alpha_enabled", false)
	material.set_shader_parameter("depth_shift", SHIFT)
	material.set_shader_parameter("depth_convergence", CONVERGENCE)
	quad.material_override = material
	await _axis_math()
	await _trimmed_edges()
	await _world_disparity(output)
	for failure in failures: push_error(failure)
	print("Depth rotation: %s (%d checks, %d failures). XR multiview, Android and the native pair not tested." % [
		"passed" if failures.is_empty() else "FAILED", checks, failures.size()])
	quit(0 if failures.is_empty() else 1)

## The axis and turns mpv_video_display sends for a screen angle and mirror.
func _logic() -> void:
	var video := Video.new()
	video._flat.size = SCREEN
	var cases := [ # rotation, mirror, axis, turns
		[0.0, Vector2i.ZERO, Vector2(1, 0), 0], [90.0, Vector2i.ZERO, Vector2(0, -1), 1],
		[180.0, Vector2i.ZERO, Vector2(-1, 0), 2], [-90.0, Vector2i.ZERO, Vector2(0, 1), 3],
		[270.0, Vector2i.ZERO, Vector2(0, 1), 3], [-180.0, Vector2i.ZERO, Vector2(-1, 0), 2],
		[90.0, Vector2i(1, 0), Vector2(0, 1), 3], [90.0, Vector2i(0, 1), Vector2(0, 1), 3],
		[90.0, Vector2i(1, 1), Vector2(0, -1), 1], [0.0, Vector2i(1, 0), Vector2(1, 0), 0],
		[180.0, Vector2i(0, 1), Vector2(-1, 0), 2], [-90.0, Vector2i(1, 0), Vector2(0, -1), 1]]
	for item in cases:
		video.screen_rotation = item[0]
		video.mirror_horizontal = item[1].x != 0; video.mirror_vertical = item[1].y != 0
		check(video.depth_view_axis().is_equal_approx(item[2]), "Axis at %s° mirror %s: %s, expected %s" % [item[0], item[1], video.depth_view_axis(), item[2]])
		check(video.depth_view_turns() == item[3], "Turns at %s° mirror %s: %d, expected %d" % [item[0], item[1], video.depth_view_turns(), item[3]])
	# Oblique (while dragging): the world's horizontal, one unit along it being the picture's extent there.
	video.mirror_horizontal = false; video.mirror_vertical = false
	video.screen_rotation = 30.0
	var c := cos(deg_to_rad(30.0)); var s := sin(deg_to_rad(30.0))
	var length := SCREEN.x * c * c + SCREEN.y * s * s
	check(video.depth_view_axis().is_equal_approx(Vector2(c * length / SCREEN.x, -s * length / SCREEN.y)), "Oblique axis follows the exact angle")
	check(video.depth_view_turns() == 0, "Oblique angle: the bridge keeps the nearest quarter turn")
	video.screen_rotation = 50.0
	check(video.depth_view_turns() == 1, "Past 45° the bridge turns a quarter")
	# The shader's axis and the bridge's turns follow a turn of the screen (set_screen_rotation -> _apply_stereo_view).
	video.material = ShaderMaterial.new()
	video.material.shader = preload("res://shaders/video_rvm_pair.gdshader")
	video.media.session_id = 7; video.depth_enabled = true; video.depth_requested = true
	var host := Host.new(); video.platform = host
	video.screen_rotation = 0.0
	video._apply_stereo_view()
	check(host.turns.back() == [7, 0] and video.material.get_shader_parameter("depth_axis") == Vector2(1, 0), "Unturned screen: plain axis, no turn")
	video.screen_rotation = 90.0
	video._apply_stereo_view()
	check(host.turns.back() == [7, 1] and video.material.get_shader_parameter("depth_axis").is_equal_approx(Vector2(0, -1)), "A quarter turn reaches the shader and the bridge")
	var count := host.views
	video._apply_stereo_view()
	check(host.views == count, "An unchanged turn is not sent again")
	video.mirror_horizontal = true
	video._apply_stereo_view()
	check(host.turns.back() == [7, 3] and host.views == count + 1, "A mirror at a quarter turn reverses the bridge's turn and redraws")
	video.media.last_pair = {"rotation_degrees":90}
	video._trim = Vector4(.1,.15,.2,.05)
	video._apply_stereo_view()
	check(host.cuts.back().is_equal_approx(Vector4(.15,.1,.05,.2)), "Mirrored display trim reaches unturned source")
	video.screen_rotation = 30.0
	video._screen_base = SCREEN
	video._flat.size = SCREEN * Vector2(.7,.8)
	video.mirror_horizontal = false
	check(video.depth_view_axis().is_equal_approx(Vector2(c * length / SCREEN.x, -s * length / SCREEN.y)), "Oblique parallax keeps the original UV scale after trim")
	video._trim = Vector4.ZERO
	video._apply_stereo_view()
	check(host.cuts.back() == Vector4.ZERO, "Disabling trim clears native edges")
	await RenderingServer.frame_post_draw
	check(video._binding.warp_revision == 1, "Rapid held-frame changes coalesce into a single redraw")
	video._apply_stereo_view()
	await RenderingServer.frame_post_draw
	check(video._binding.warp_revision == 1, "The unchanged paused frame stays cached")
	video.free()

func _square(screen: Vector2) -> void:
	quad.mesh.size = screen

## Shader: with a uniform near map every texel reads shown - side * (near - plane) * k * axis.
func _axis_math() -> void:
	_square(Vector2(2, 2))
	quad.basis = Basis.IDENTITY
	var color := Image.create(256, 256, false, Image.FORMAT_RGB8)
	for y in 256:
		for x in 256:
			color.set_pixel(x, y, Color(x / 255.0, y / 255.0, 0.0))
	material.set_shader_parameter("color_texture", ImageTexture.create_from_image(color))
	material.set_shader_parameter("source_size", Vector2(256, 256))
	material.set_shader_parameter("model_size", Vector2(32, 32))
	material.set_shader_parameter("mirror_axes", Vector2.ZERO)
	for near in [1.0, 0.0]:
		var mask := Image.create(64, 32, false, Image.FORMAT_R8)
		mask.fill(Color(near, 0, 0))
		material.set_shader_parameter("alpha_texture", ImageTexture.create_from_image(mask))
		material.set_shader_parameter("depth_enabled", false)
		var reference := await _pixel(0, Vector2i(VIEW / 2, VIEW / 2))
		material.set_shader_parameter("depth_enabled", true)
		for axis in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, -1), Vector2(0, 1), Vector2(0.8, -0.45)]:
			material.set_shader_parameter("depth_axis", axis)
			for eye in 2:
				var sampled := await _pixel(eye, Vector2i(VIEW / 2, VIEW / 2))
				var side := 1.0 if eye == 0 else -1.0
				var expected: Vector2 = -side * (near - CONVERGENCE) * SHIFT * 0.5 * axis
				var actual := Vector2(sampled.r - reference.r, sampled.g - reference.g)
				check((actual - expected).length() < 2.5 / 255.0, "near %.0f axis %s eye %d: source moved %s, expected %s" % [near, axis, eye, actual, expected])
	material.set_shader_parameter("depth_axis", Vector2(1, 0))

## Strong depth would otherwise read the hidden bars at opposite edges
## in the two eyes. Test with and without the specialised depth shader.
func _trimmed_edges() -> void:
	var original := material.shader
	var color := Image.create(320, 180, false, Image.FORMAT_RGB8)
	color.fill(Color.BLACK)
	color.fill_rect(Rect2i(32,27,224,144),Color.WHITE)
	var near := Image.create(64,32,false,Image.FORMAT_R8)
	near.fill(Color.WHITE)
	for variant in [original, preload("res://scripts/pair_texture_binding.gd").depth_variant(original)]:
		if not variant:
			check(false, "Depth variant must build")
			continue
		material.shader = variant
		material.set_shader_parameter("color_texture",ImageTexture.create_from_image(color))
		material.set_shader_parameter("source_size",Vector2(320,180))
		material.set_shader_parameter("alpha_texture",ImageTexture.create_from_image(near))
		material.set_shader_parameter("model_size",Vector2(32,32))
		material.set_shader_parameter("alpha_enabled",false)
		material.set_shader_parameter("depth_enabled",true)
		material.set_shader_parameter("depth_shift",SHIFT)
		for turn in [0,90]:
			material.set_shader_parameter("rotation_degrees",turn)
			material.set_shader_parameter("video_trim",Vector4(.1,.15,.2,.05) if turn == 0 else Vector4(.05,.1,.15,.2))
			for axis in [Vector2.RIGHT, Vector2.UP]:
				material.set_shader_parameter("depth_axis",axis)
				for eye in 2:
					var image := await _eye_image(eye)
					for pt in [Vector2i(1,99),Vector2i(198,99),Vector2i(99,1),Vector2i(99,198)]:
						check(image.get_pixelv(pt).r > .95, "Hidden bar sampled at %s eye %d turn %d axis %s" % [pt,eye,turn,axis])
	material.shader = original
	material.set_shader_parameter("rotation_degrees",0)
	material.set_shader_parameter("video_trim",Vector4.ZERO)
	material.set_shader_parameter("depth_axis",Vector2.RIGHT)

func _pixel(eye: int, at: Vector2i) -> Color:
	material.set_shader_parameter("test_eye", eye)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGBF)
	return image.get_pixelv(at)

func _eye_image(eye: int) -> Image:
	material.set_shader_parameter("test_eye", eye)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	return image

## Centroid of the red disc on the rendered view.
func _disc(image: Image) -> Vector2:
	var sum := Vector2.ZERO
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var p := image.get_pixel(x, y)
			if p.r > 0.6 and p.g < 0.3 and p.b < 0.3:
				sum += Vector2(x, y); count += 1
	return sum / maxf(1, count)

## A landscape picture with a near red disc on a grey checker, on a screen turned and mirrored as the player does.
func _world_disparity(output: String) -> void:
	_square(SCREEN)
	var color := Image.create(320, 180, false, Image.FORMAT_RGB8)
	var mask := Image.create(128, 36, false, Image.FORMAT_R8)
	# Measured on a uniformly near picture: beside a near disc the hole is filled by stretching its edge,
	# which drags the red centroid. The disc's own near map is only drawn for the anaglyphs.
	var uniform := Image.create(128, 36, false, Image.FORMAT_R8)
	uniform.fill(Color(1, 0, 0))
	var uniform_texture := ImageTexture.create_from_image(uniform)
	# The disc sits off the picture's centre so mirrors and turns move it around the view.
	var disc := Vector2(0.62, 0.42)
	for y in 180:
		for x in 320:
			var uv := Vector2((x + 0.5) / 320.0, (y + 0.5) / 180.0)
			var inside := ((uv - disc) * Vector2(16, 9)).length() < 1.3
			var checker := 0.35 if (int(x / 20) + int(y / 20)) % 2 == 0 else 0.55
			color.set_pixel(x, y, Color(0.95, 0.1, 0.1) if inside else Color(checker, checker, checker))
	for y in 36:
		for x in 64:
			var uv := Vector2((x + 0.5) / 64.0, (y + 0.5) / 36.0)
			var value := 1.0 if ((uv - disc) * Vector2(16, 9)).length() < 1.3 else 0.0
			mask.set_pixel(x, y, Color(value, 0, 0)); mask.set_pixel(x + 64, y, Color(value, 0, 0))
	material.set_shader_parameter("color_texture", ImageTexture.create_from_image(color))
	var disc_texture := ImageTexture.create_from_image(mask)
	material.set_shader_parameter("source_size", Vector2(320, 180))
	material.set_shader_parameter("model_size", Vector2(64, 36))
	material.set_shader_parameter("depth_enabled", true)
	var video := Video.new()
	video._flat.size = SCREEN
	var pixels_per_metre := VIEW / 2.0
	for rotation in [0.0, 90.0, 180.0, 270.0, 30.0]:
		for mirror in [Vector2i.ZERO, Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
			video.screen_rotation = rotation
			video.mirror_horizontal = mirror.x != 0; video.mirror_vertical = mirror.y != 0
			quad.basis = Basis(Vector3.FORWARD, deg_to_rad(rotation))
			material.set_shader_parameter("mirror_axes", Vector2(mirror))
			for fixed in ([false, true] if mirror == Vector2i.ZERO else [false]):
				material.set_shader_parameter("depth_axis", Vector2(1, 0) if fixed else video.depth_view_axis())
				material.set_shader_parameter("alpha_texture", uniform_texture)
				var left := await _eye_image(0)
				var right := await _eye_image(1)
				var disparity := _disc(left) - _disc(right)
				# Near content: the left eye sees it further right (crossed), by the full parallax of the turned width.
				var c := cos(deg_to_rad(rotation)); var s := sin(deg_to_rad(rotation))
				var extent := SCREEN.x * c * c + SCREEN.y * s * s
				var expected := (1.0 - CONVERGENCE) * SHIFT * extent * pixels_per_metre
				var label := "%d° mirror %d%d%s" % [int(rotation), mirror.x, mirror.y, " (former fixed axis)" if fixed else ""]
				if fixed:
					if rotation == 90.0 or rotation == 270.0:
						check(absf(disparity.y) > 3.0, "%s: the former axis should part the eyes vertically, got %s" % [label, disparity])
				else:
					check(absf(disparity.y) < 1.0, "%s: vertical disparity %.2f px" % [label, disparity.y])
					check(disparity.x > expected * 0.7 and disparity.x < expected * 1.3, "%s: horizontal disparity %.2f px, expected about %.2f" % [label, disparity.x, expected])
				if mirror == Vector2i.ZERO and rotation in [0.0, 90.0, 30.0]:
					material.set_shader_parameter("alpha_texture", disc_texture)
					left = await _eye_image(0); right = await _eye_image(1)
					_anaglyph(left, right).save_png(output.path_join("rotate_%03d_%s.png" % [int(rotation), "before" if fixed else "after"]))
	video.free()

func _anaglyph(left: Image, right: Image) -> Image:
	var image := Image.create(left.get_width(), left.get_height(), false, Image.FORMAT_RGB8)
	for y in left.get_height():
		for x in left.get_width():
			var l := left.get_pixel(x, y); var r := right.get_pixel(x, y)
			image.set_pixel(x, y, Color(l.get_luminance(), r.get_luminance(), r.get_luminance()))
	return image
