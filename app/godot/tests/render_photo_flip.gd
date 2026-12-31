extends SceneTree
## Flipped VR pictures, as each eye sees them. A world seen in a mirror looks to the left eye as the plain one did to
## the right eye from the other side, turned over: that holds for every pixel only if the eyes trade their pictures
## as well, and it is what keeps near things near. Up and down the eyes stay.
## Run with tools/ui_theme_regression.py --graphics --tests render_photo_flip.
const Photo := preload("res://scripts/photo_display.gd")
const Tiles := preload("res://scripts/panorama_tiles.gd")
const SIZE := Vector2i(384, 192)
const FLIPS := [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]
const LOOKS := [Vector2(0, 0), Vector2(0.55, 0.25)]
var view := SubViewport.new()
var camera := Camera3D.new()
var photo := Photo.new()
var errors: Array[String] = []
var checks := 0
var worst := 0.0
var least_wrong := 255.0
var output := ProjectSettings.globalize_path("res://../../build/output/photo-flip")

class Host extends RefCounted:
	func panorama_3d_supported() -> bool: return true
	func prepare_panorama_3d(_id: int, _strength: float) -> bool: return true

func _initialize() -> void: run.call_deferred()

## The sphere stays about the camera, which has no head to follow here.
func flip(axes: Vector2i) -> void:
	photo._mirror_axes = axes
	photo._apply_geometry()
	photo.panel.transform = Transform3D.IDENTITY

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: errors.append(message)

## Two different pictures, so that taking the wrong eye cannot pass.
func eye_picture(size: Vector2i, eye: int) -> Image:
	var random := RandomNumberGenerator.new(); random.seed = 11 + eye
	var image := Image.create_empty(size.x / 32, size.y / 32, false, Image.FORMAT_RGBA8)
	for y in image.get_height():
		for x in image.get_width(): image.set_pixel(x, y, Color(random.randf(), random.randf(), random.randf()))
	image.resize(size.x, size.y, Image.INTERPOLATE_BILINEAR)
	return image

func packed(size: Vector2i, below: bool, trade := false) -> Image:
	var eyes := [eye_picture(size, 0), eye_picture(size, 1)]
	if trade: eyes.reverse()
	var image := Image.create_empty(size.x * (1 if below else 2), size.y * (2 if below else 1), false, Image.FORMAT_RGBA8)
	for i in 2: image.blit_rect(eyes[i], Rect2i(Vector2i.ZERO, size), Vector2i(0, size.y) * i if below else Vector2i(size.x, 0) * i)
	image.generate_mipmaps()
	return image

func show_picture(image: Image, geometry: int, stereo: bool, below: bool, swap: bool, info := {}) -> void:
	var texture := ImageTexture.create_from_image(image)
	photo._texture = texture; photo._full_image = image; photo._size = Vector2(image.get_size())
	photo._metadata = info; photo.geometry = geometry; photo.stereo_sbs = stereo; photo.top_bottom = below; photo.swap_eyes = swap
	photo.fisheye_fov = 190
	photo.depth_enabled = false; photo._stereo_texture = null; photo._display_depth_data = {}
	photo.material.set_shader_parameter("photo_texture", texture)
	photo._detail_material.set_shader_parameter("photo_texture", texture)
	flip(Vector2i.ZERO)
	photo.panel.visible = true

func frame(eye: int) -> Image:
	for target in [photo.material, photo._detail_material]: target.set_shader_parameter("test_eye", eye)
	for part in photo.panorama_tiles.tiles.values() + photo.panorama_tiles.details.values(): part.material_override.set_shader_parameter("test_eye", eye)
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	return image

func difference(a: Image, b: Image) -> float:
	var one := a.get_data(); var two := b.get_data()
	var sum := 0
	for i in one.size(): sum += absi(one[i] - two[i])
	return float(sum) / one.size()

## [place] turns the view, or the magnifier, to a yaw and a pitch.
func compare(name: String, stereo: bool, place: Callable) -> void:
	for look: Vector2 in LOOKS:
		for axes: Vector2i in FLIPS:
			var sign := Vector2.ONE - 2.0 * Vector2(axes)
			flip(axes); place.call(look)
			var seen := [await frame(0), await frame(1)]
			flip(Vector2i.ZERO); place.call(look * sign)
			var plain := [await frame(0), await frame(1)]
			for image: Image in plain:
				if axes.x: image.flip_x()
				if axes.y: image.flip_y()
			for eye in 2:
				var right := difference(seen[eye], plain[(eye + axes.x) % 2])
				worst = maxf(worst, right)
				check(right < 1.0, "%s %s look %s eye %d is off by %.2f" % [name, axes, look, eye, right])
				if stereo:
					var wrong := difference(seen[eye], plain[(eye + axes.x + 1) % 2])
					least_wrong = minf(least_wrong, wrong)
					check(wrong > 8.0, "%s %s: the other eye's picture would pass (%.2f)" % [name, axes, wrong])
			if name == "vr180 side by side" and look == LOOKS[0]: seen[0].save_png(output.path_join("vr180-left-%d%d.png" % [axes.x, axes.y]))

func turn(look: Vector2) -> void: camera.basis = Basis(Vector3.UP, -look.x) * Basis(Vector3.RIGHT, look.y)

func magnify(look: Vector2) -> void:
	photo._detail_direction = Basis(Vector3.UP, -look.x) * Basis(Vector3.RIGHT, look.y) * Vector3.FORWARD
	photo.inspect = true; photo.magnification = 1.5
	photo._update_inspect()
	photo.panorama_tiles._update_materials()
	photo._detail.visible = true
	photo._detail.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 0, -0.5))

## The magnifier alone: what it shows does not depend on where its window hangs.
func compare_magnifier(name: String, stereo: bool) -> void:
	camera.basis = Basis.IDENTITY
	photo.panel.layers = 2
	for tile in photo.panorama_tiles.tiles.values(): tile.layers = 2
	camera.cull_mask = 1
	await compare(name + " magnified", stereo, magnify)
	photo.inspect = false; photo._detail.visible = false; photo.panel.layers = 1; camera.cull_mask = 0xfffff

func give_tiles(stereo: bool) -> void:
	var tiles := photo.panorama_tiles
	tiles.clear()
	tiles.dimensions = Vector2i(2048, 1024); tiles._stereo = stereo
	var edge := Tiles.STEREO_TILE if stereo else Tiles.TILE
	var eyes := [eye_picture(tiles.dimensions, 5), eye_picture(tiles.dimensions, 6)]
	for row in 1024 / edge:
		for column in 2048 / edge:
			var cell := Vector2i(column, row)
			var rect := Tiles.core_rect(tiles.dimensions, cell, edge)
			var image: Image = eyes[0].get_region(rect)
			if stereo:
				image = Image.create_empty(edge * 2, edge, false, Image.FORMAT_RGBA8)
				for i in 2: image.blit_rect(eyes[i], rect, Vector2i(edge * i, 0))
			image.generate_mipmaps()
			tiles._install(cell, image, {"x": rect.position.x, "y": rect.position.y, "width": rect.size.x, "height": rect.size.y})
	tiles.visible = true

## A disc nearer than the rest, in numbers: where the left eye sees it less where the right eye does.
func nearness(swap_back: bool) -> float:
	var at := []
	for eye in 2:
		if swap_back: photo.material.set_shader_parameter("swap_eyes", false)
		var image := await frame(eye)
		var sum := 0.0; var weight := 0.0
		for y in image.get_height():
			for x in image.get_width():
				var red := image.get_pixel(x, y).r
				if red > 0.5: sum += x * red; weight += red
		check(weight > 50, "the disc is in sight")
		at.append(sum / maxf(weight, 1.0))
	return at[0] - at[1]

func check_nearness() -> void:
	var image := Image.create_empty(2048, 1024, false, Image.FORMAT_RGBA8)
	image.fill(Color.BLACK)
	for eye in 2: # crossed: the left eye sees it further right
		var centre := Vector2(1024 * eye + 512 + 60 + (20 if eye == 0 else -20), 512)
		for y in range(480, 545):
			for x in range(int(centre.x) - 32, int(centre.x) + 33):
				if Vector2(x, y).distance_to(centre) < 30: image.set_pixel(x, y, Color.RED)
	show_picture(image, 1, true, false, false); turn(Vector2.ZERO)
	var before := await nearness(false)
	check(before > 5.0, "the disc starts out near: %.2f" % before)
	for axes: Vector2i in FLIPS:
		flip(axes)
		var after := await nearness(false)
		check(absf(after - before) < 0.2, "%s: a near disc stays as near: %.2f, %.2f" % [axes, before, after])
		if axes.x:
			var wrong := await nearness(true)
			check(absf(wrong + before) < 0.2, "%s: without trading eyes it would be far: %.2f" % [axes, wrong])
			print("near disc, left less right eye: %.2f px plain, %.2f px flipped %s, %.2f px without trading eyes" % [before, after, axes, wrong])

func run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	view.size = SIZE; view.own_world_3d = true; view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(camera); camera.fov = 70; camera.far = 200
	photo.history_enabled = false
	photo.mode_memory = preload("res://scripts/file_mode_memory.gd").new("user://flip-%d" % photo.get_instance_id())
	view.add_child(photo); photo.set_process(false); photo.gallery.set_process(false); photo.panorama_tiles.set_process(false)
	# The desktop has one view: name the eye.
	var tile_shader: Shader = Tiles.SHADER # the one its materials already use
	tile_shader.code = tile_shader.code.replace("void vertex() {", "uniform int test_eye = 0;\nvoid vertex() {").replace("int(VIEW_INDEX)", "test_eye")
	for case in [["vr180 side by side", 1, true, false, false], ["vr180 over under, right first", 1, true, true, true], ["fisheye", 2, true, false, false],
			["360 side by side", 3, true, false, false], ["360 over under", 3, true, true, false], ["vr180 of one eye", 1, false, false, false], ["360 of one eye", 3, false, false, false]]:
		var size := Vector2i(2048 if case[1] == 3 else 1024, 1024)
		show_picture(packed(size, case[3], case[4]) if case[2] else eye_picture(size, 0), case[1], case[2], case[3], case[4])
		await compare(case[0], case[2], turn)
		if case[0] in ["vr180 side by side", "360 of one eye"]: await compare_magnifier(case[0], case[2])
	# Only a window of the sphere, off centre both ways.
	show_picture(eye_picture(Vector2i(1024, 512), 0), 3, false, false, false, {"FullPanoWidthPixels": 2048, "FullPanoHeightPixels": 1024,
		"CroppedAreaImageWidthPixels": 1024, "CroppedAreaImageHeightPixels": 512, "CroppedAreaLeftPixels": 700, "CroppedAreaTopPixels": 180})
	await compare("part of a 360", false, turn)
	# A 360 picture turned to 3D by the player: the pair is its own texture.
	show_picture(eye_picture(Vector2i(2048, 1024), 0), 3, false, false, false)
	photo.depth_enabled = true; photo._stereo_texture = ImageTexture.create_from_image(packed(Vector2i(2048, 1024), false))
	photo._display_depth_data = {"panorama": true}; photo.platform = Host.new(); photo._display_request = 7
	await compare("360 made 3D", true, turn)
	photo.depth_enabled = false; photo._stereo_texture = null; photo.platform = null; photo._display_request = 0
	# The sharp tiles over a large 360, for one eye's picture and for a pair.
	for stereo in [false, true]:
		show_picture(eye_picture(Vector2i(2048, 1024), 0), 3, false, false, false)
		give_tiles(stereo)
		var name := "360 tiles" + (" in pairs" if stereo else "")
		await compare(name, stereo, turn)
		await compare_magnifier(name, stereo)
	photo.panorama_tiles.clear()
	await check_nearness()
	print("Photo flip: %d checks, %d failures; largest mean difference %.3f, least with the wrong eye %.1f of 255" % [checks, errors.size(), worst, least_wrong])
	view.free()
	for i in 3: await process_frame # what was queued to go, goes
	for message in errors: push_error(message)
	quit(0 if errors.is_empty() else 1)
