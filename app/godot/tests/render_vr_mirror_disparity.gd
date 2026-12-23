extends SceneTree
## Measure signed disparity from the final images, not from the shader's eye selector.
## Run with tools/ui_theme_regression.py --graphics --tests render_vr_mirror_disparity.
const Video := preload("res://scripts/mpv_video_display.gd")
const Layer := preload("res://scripts/video_layer.gd")
const Binding := preload("res://scripts/pair_texture_binding.gd")
const SIZE := Vector2i(512, 256)
const F := 256.0
const MARKS := [Vector2(-84, -38), Vector2(0, 28), Vector2(78, -12)]
const DISPARITY := [16.0, 6.0, 0.0]
const COLORS := [Color.RED, Color.GREEN, Color.BLUE]
const FLIPS := [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]
var view := SubViewport.new()
var camera := Camera3D.new()
var video := Video.new()
var origin := Node3D.new()
var layer := Layer.new(null)
var output := ProjectSettings.globalize_path("res://../../build/output/vr-mirror-disparity")
var errors: Array[String] = []
var records := {}
var max_error := 0.0
var max_layer_error := 0.0
var ipd := 0.0

func _initialize() -> void: run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok: errors.append(message)

# Encode three known correspondences. Coordinates are relative to the screen centre.
# At f=256 px and a 64 mm baseline these are depths of 1.024 m, 2.73 m and infinity.
func mark_uv(i: int, eye: int, lens: bool) -> Vector2:
	var p: Vector2 = MARKS[i] + Vector2((0.5 - eye) * DISPARITY[i], 0)
	var ray := camera.basis * Vector3(p.x, -p.y, -F).normalized()
	var span := TAU if video.geometry == 3 else (deg_to_rad(video.fisheye_fov) if video.geometry == 2 else PI)
	if lens:
		return Vector2(.5, .5) + p.normalized() * atan(p.length() / F) / span
	return Vector2(.5 + atan2(ray.x, -ray.z) / span, .5 - asin(ray.y) / PI)

func pattern(eye_size: Vector2i) -> ImageTexture:
	var img := Image.create_empty(eye_size.x * (1 if video.top_bottom else 2), eye_size.y * (2 if video.top_bottom else 1), false, Image.FORMAT_RGB8)
	for eye in 2:
		var slot := 1 - eye if video.swap_eyes else eye
		var offset := Vector2i(0, slot * eye_size.y) if video.top_bottom else Vector2i(slot * eye_size.x, 0)
		for i in 3:
			var centre := mark_uv(i, eye, video.geometry == 2) * Vector2(eye_size)
			for y in range(int(centre.y) - 9, int(centre.y) + 10):
				for x in range(int(centre.x) - 9, int(centre.x) + 10):
					var weight := clampf(7.5 - Vector2(x + .5, y + .5).distance_to(centre), 0, 1)
					img.set_pixel(offset.x + posmod(x, eye_size.x), offset.y + y, COLORS[i] * weight)
	return ImageTexture.create_from_image(img)

# Separate RGB centroids in the read-back frame. Missing markers must fail.
func centroids(img: Image) -> Array[Vector2]:
	var sums: Array[Vector2] = [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]
	var weights := [0.0, 0.0, 0.0]
	img.convert(Image.FORMAT_RGBA8)
	var pixels := img.get_data()
	for index in range(0, pixels.size(), 4):
		if (pixels[index] | pixels[index+1] | pixels[index+2]) < 8: continue
		var point := Vector2((index >> 2) % SIZE.x, floorf(float(index >> 2) / SIZE.x)) + Vector2(.5, .5) - Vector2(SIZE) * .5
		for i in 3:
			sums[i] += point * pixels[index+i]
			weights[i] += pixels[index+i]
	for i in 3:
		check(weights[i] > 2000, "Missing marker %d" % i)
		sums[i] /= maxf(weights[i], 1.0)
	return sums

func eye_position(eye: int) -> Vector3:
	return camera.basis.x * ((eye - .5) * ipd)

func capture(label: String) -> Array:
	var eyes := []
	for eye in 2:
		camera.position = eye_position(eye)
		video.material.set_shader_parameter("test_eye", eye)
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var img := view.get_texture().get_image()
		eyes.append(centroids(img))
		if label.begins_with("rgb-1-sbs-plain"):
			check(img.save_png(output.path_join("%s-%d.png" % [label, eye])) == OK, "Save " + label)
	return eyes

# Project source points forward through the actual XrCompositionLayerEquirect2KHR
# submission. Rect, origin flag, pose and angular limits alone determine the result.
# The fisheye layer receives the already rectified equirectangular picture.
func layer_points(eye_size: Vector2i, baseline_flip: bool) -> Array:
	layer._surface_flip = baseline_flip
	var dims := Vector2(eye_size) * (Vector2(1, 2) if video.top_bottom else Vector2(2, 1))
	var data := layer.layer_values(video, origin, Layer.SURFACE, dims)
	var eyes := [[], []]
	check(data.size() == 2 * Layer.STRIDE, "Expected two sphere layers")
	for start in range(0, data.size(), Layer.STRIDE):
		var row := data.slice(start, start + Layer.STRIDE)
		var eye := int(row[1]) - 1
		var basis := Basis(Quaternion(row[5], row[6], row[7], row[8]))
		var rect := Rect2(row[9], row[10], row[11], row[12])
		var inverted := (row[17] > .5) != baseline_flip
		if inverted: rect.position.y = dims.y - rect.end.y
		var slot := int(rect.get_center().y / eye_size.y) if video.top_bottom else int(rect.get_center().x / eye_size.x)
		var offset := Vector2(0, slot * eye_size.y) if video.top_bottom else Vector2(slot * eye_size.x, 0)
		for i in 3:
			var pixel := offset + mark_uv(i, 1 - slot if video.swap_eyes else slot, false) * Vector2(eye_size)
			check(rect.has_point(pixel), "Layer lost a source marker")
			var uv := (pixel - rect.position) / rect.size
			if inverted: uv.y = 1.0 - uv.y
			var yaw := (uv.x - .5) * row[14]
			var lat := lerpf(row[15], row[16], uv.y)
			var centre := Vector3(row[2], row[3], row[4])
			var target := centre + basis * Vector3(sin(yaw)*cos(lat), sin(lat), -cos(yaw)*cos(lat)) * row[13]
			var ray := camera.basis.inverse() * (target - eye_position(eye))
			check(ray.z < 0, "Layer points behind viewer")
			eyes[eye].append(Vector2(ray.x, -ray.y) * (-F / ray.z))
	return eyes

func measure(label: String, eyes: Array, before: Array, axes: Vector2i, calibrated: bool, is_layer: bool) -> void:
	var result := []
	for i in 3:
		var left: Vector2 = eyes[0][i]
		var right: Vector2 = eyes[1][i]
		var dx := left.x - right.x
		var original: Vector2 = before[0][i] - before[1][i]
		var centre: Vector2 = (before[0][i] + before[1][i]) * .5
		centre *= Vector2.ONE - 2.0 * Vector2(axes)
		var change := absf(dx - original.x)
		if is_layer: max_layer_error = maxf(max_layer_error, change)
		else: max_error = maxf(max_error, change)
		var tol := .002 if is_layer else .10
		check(change <= tol, "%s marker %d disparity changed %f -> %f" % [label, i, original.x, dx])
		check(centre.distance_to((left + right) * .5) < tol, label + " incorrect marker position")
		check(absf(absf(left.y - right.y) - absf(original.y)) < tol, label + " induced vertical disparity")
		if not calibrated:
			check(absf(dx - DISPARITY[i]) < (.002 if is_layer else .35), "%s marker %d expected %f got %f" % [label, i, DISPARITY[i], dx])
			check(absf(left.y - right.y) < .25, label + " vertical mismatch")
		result.append(dx)
	records[label] = result

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	view.size = SIZE
	view.own_world_3d = true
	view.transparent_bg = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(origin)
	origin.add_child(camera)
	camera.fov = rad_to_deg(2.0 * atan(.5 * SIZE.y / F))
	origin.add_child(video)
	video.set_process(false)
	video.stereo_sbs = true
	layer._flip = true
	for variant in ["rgb", "oes"]:
		var path := "res://shaders/video_rvm_pair" + ("_oes" if variant == "oes" else "") + ".gdshader"
		# Supply a desktop test view index and substitute the external decoder sampler only.
		var code := FileAccess.get_file_as_string(path).replace("void vertex() {", "uniform int test_eye;\nvoid vertex() {") \
			.replace("int(VIEW_INDEX)", "test_eye").replace("samplerExternalOES", "sampler2D")
		for geom in [1, 2, 3]:
			video.geometry = geom
			video.fisheye_fov = 190
			camera.rotation.y = PI if geom == 3 else 0.0
			var eye_size := Vector2i(2048 if geom == 3 else 1024, 1024)
			for tb in [false, true]:
				video.top_bottom = tb
				video.swap_eyes = tb # encode TB with the right eye on top
				var tex := pattern(eye_size)
				for calibrated in [false, true]:
					# First isolate encoded disparity, then move the two cameras
					# apart and retain a nonzero horizontal and vertical adjustment.
					ipd = .064 if calibrated else 0.0
					var tag := "%s-%d-%s-%s" % [variant, geom, "tb" if tb else "sbs", "offset" if calibrated else "plain"]
					var shader := Shader.new()
					shader.code = code if calibrated else Binding.plain_code(code)
					video.material.shader = shader
					video.stereo_horizontal = 0.75 if calibrated else 0.0
					video.stereo_vertical = -.35 if calibrated else 0.0
					video._apply_geometry()
					video.panel.transform = Transform3D.IDENTITY
					video.panel.visible = true
					video.material.set_shader_parameter("color_texture", tex)
					video.material.set_shader_parameter("source_size", Vector2(tex.get_size()))
					video.material.set_shader_parameter("alpha_enabled", false)
					video.material.set_shader_parameter("plain_fast_path", not calibrated)
					video.material.set_shader_parameter("separate_subtitles", true)
					var reference := []
					var layer_reference := {}
					for axes in FLIPS:
						video.mirror_horizontal = axes.x != 0
						video.mirror_vertical = axes.y != 0
						video._apply_stereo_view()
						var label := tag + "-" + str(axes.x + 2 * axes.y)
						var pair := await capture(label)
						if axes == Vector2i.ZERO: reference = pair
						measure(label, pair, reference, axes, calibrated, false)
						if variant == "rgb":
							for baseline in [true, false]:
								var points := layer_points(eye_size, baseline)
								if axes == Vector2i.ZERO: layer_reference[baseline] = points
								measure("layer-%s-" % baseline + label, points, layer_reference[baseline], axes, calibrated, true)
						if axes == Vector2i.RIGHT and not calibrated:
							# Cancel only the automatic exchange. The two nonzero disparities MUST reverse.
							video.material.set_shader_parameter("swap_eyes", not tb)
							var wrong := await capture(label + "-negative-control")
							for i in 2:
								var dx: float = wrong[0][i].x - wrong[1][i].x
								check(absf(dx + DISPARITY[i]) < .35, "Failed to detect inverted depth: " + label)
							records[label + "-negative-control"] = [wrong[0][0].x - wrong[1][0].x, wrong[0][1].x - wrong[1][1].x, wrong[0][2].x - wrong[1][2].x]
	print("RGB VR180 SBS original / horizontal / exchange cancelled: ", records["rgb-1-sbs-plain-0"], " / ", records["rgb-1-sbs-plain-1"], " / ", records["rgb-1-sbs-plain-1-negative-control"])
	print("Signed disparity: %d stereo pairs, max change %.6f px GPU / %.6f px layer, %d failures" % [records.size(), max_error, max_layer_error, errors.size()])
	var report := FileAccess.open(output.path_join("measurements.json"), FileAccess.WRITE)
	report.store_string(JSON.stringify({"signed_disparity_px":records, "max_gpu_change_px":max_error, "max_layer_change_px":max_layer_error, "failures":errors}, "\t"))
	report.close()
	view.free()
	for message in errors: push_error(message)
	quit(0 if errors.is_empty() else 1)
