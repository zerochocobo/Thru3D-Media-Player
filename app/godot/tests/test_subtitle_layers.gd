extends SceneTree
## Flat-screen PGS cues on their own compositor layer: the cue's part of the subtitle surface as a
## quad (or a cylinder section on a curved screen), copied once per cue into a bucket-sized swapchain.
const Video := preload("res://scripts/mpv_video_display.gd")
const VideoLayer := preload("res://scripts/video_layer.gd")
var checks := 0
var failures: Array[String] = []

class Host extends RefCounted:
	var created: Array = []
	var copies := 0
	var refuse_slot := -1
	func create_layer_image(slot: int, w: int, h: int, _levels: int, _static: bool) -> bool:
		if slot == refuse_slot: return false
		if created.is_empty() or created[-1] != [slot, w, h]: created.append([slot, w, h])
		return true
	func acquire_layer_image(_slot: int) -> int: return 1
	func copy_layer_texture(_slot: int, _texture: int) -> bool:
		copies += 1
		return true
	func release_layer_image(_slot: int, _mipmaps: bool) -> bool: return true
	func close_mpv_video(_id: int) -> void: pass
	func detach_mpv_pair(_id: int, _token: int) -> void: pass

class Layers extends "res://scripts/video_layer.gd":
	var shown := PackedFloat32Array()
	var orders := PackedInt32Array()
	var refuse_show := false
	func update_session() -> void: pass
	func available() -> bool: return true
	func supports(_geometry: int, _curved: bool) -> bool: return true
	func _apply(count: int, values: PackedFloat32Array, layer_orders := PackedInt32Array()) -> bool:
		shown = values
		orders = layer_orders
		return count > 0 and not refuse_show

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _cue(version: int, width: int, height: int) -> Dictionary:
	return {"version": version, "width": width, "height": height, "x": 960 - width / 2, "y": 1000 - height,
		"canvas_width": 1920, "canvas_height": 1080}

func _apply(video: Node3D, cue: Dictionary) -> void:
	var pixels := PackedByteArray()
	pixels.resize(int(cue.width) * int(cue.height) * 4)
	video.bitmap_subtitles.apply(video.material, cue, 1, pixels)

func _run() -> void:
	var origin := XROrigin3D.new()
	root.add_child(origin)
	var video := Video.new()
	origin.add_child(video)
	video.set_process(false)
	var host := Host.new()
	video.platform = host
	video.video_layer = Layers.new(null)
	video.video_layer._flip = true
	video.geometry = 0
	video.stereo_sbs = false
	video._layer_session = true
	video.global_position = Vector3(0, 1.5, -3)
	video.panel.visible = true
	_apply(video, _cue(1, 300, 50))
	var extras: Array = video._subtitle_layer_extras(origin)
	check(extras.size() == 1 and video._subtitle_on_layer, "A flat PGS cue goes on its own layer")
	var values: PackedFloat32Array = extras[0].values
	check(int(values[0]) == 0 and int(values[26]) == VideoLayer.SUBTITLE_SLOT and int(values[27]) == VideoLayer.SOURCE_ALPHA
		and int(extras[0].order) == VideoLayer.OVERLAY_ORDER, "Premultiplied quad from the subtitle slot above the video")
	check(host.created == [[VideoLayer.SUBTITLE_SLOT, 512, 64]] and host.copies == 1, "One copy into a 256 x 64 bucket: %s" % [host.created])
	check(Rect2(values[9], values[10], values[11], values[12]).is_equal_approx(Rect2(0, 0, 300, 50)), "The cue's pixels at the bucket's top left: %s" % [Rect2(values[9], values[10], values[11], values[12])])
	var rect: Vector4 = video.material.get_shader_parameter("bitmap_subtitle_rect")
	var screen: Vector2 = video._flat.size
	var expected: Vector3 = video.subtitle_transform() * Vector3((rect.x + rect.z / 2 - 0.5) * screen.x, (0.5 - rect.y - rect.w / 2) * screen.y, 0)
	check(Vector3(values[2], values[3], values[4]).is_equal_approx(expected), "Placed where the surface drew the cue: %s vs %s" % [Vector3(values[2], values[3], values[4]), expected])
	check(is_equal_approx(values[13], rect.z * screen.x) and is_equal_approx(values[14], rect.w * screen.y), "Sized as the cue's part of the screen")
	video._subtitle_layer_extras(origin)
	check(host.copies == 1, "An unchanged cue is not copied again")
	video.set_screen_rotation(90.0)
	var rotated: PackedFloat32Array = video._subtitle_layer_extras(origin)[0].values
	var upright := Vector2(screen.y, screen.x)
	var fit := minf(upright.x / screen.x, upright.y / screen.y)
	var extent := Vector2(rect.z, rect.w) * screen * fit
	var centre := Vector3((rect.x + rect.z * 0.5 - 0.5) * upright.x, (0.5 - rect.y - rect.w) * upright.y + extent.y * 0.5, 0)
	check(Vector2(rotated[13], rotated[14]).is_equal_approx(extent) and host.copies == 1,
		"A quarter turn fits the original PGS proportions without uploading the cue again")
	check(Vector3(rotated[2], rotated[3], rotated[4]).is_equal_approx(video.subtitle_transform() * centre),
		"The PGS baseline is measured from the rotated picture")
	video._subtitle_on_layer = false
	video._sync_subtitle_surface()
	var fallback: Vector4 = video._subtitle_material.get_shader_parameter("bitmap_subtitle_rect")
	check(video._subtitle_surface.visible and (Vector2(fallback.z, fallback.w) * upright).is_equal_approx(extent),
		"Eye-buffer fallback uses the same rotated layout as the compositor")
	video.subtitle_flat_position = 1.0
	video.bitmap_subtitles.apply(video.material, _cue(1, 300, 50), 1, PackedByteArray(), 1.0, video.subtitle_flat_position)
	rotated = video._subtitle_layer_extras(origin)[0].values
	var top := rotated[3] + rotated[14] * 0.5
	check(is_equal_approx(top, video.panel.global_position.y + upright.y * 0.5) and host.copies == 1,
		"The vertical position control reaches the rotated picture's top without re-uploading PGS pixels")
	video.subtitle_flat_position = 0.0
	video.set_screen_rotation(0.0)
	_apply(video, _cue(2, 400, 60))
	video._subtitle_layer_extras(origin)
	check(host.copies == 2 and host.created.size() == 1, "A new cue of the same bucket reuses the swapchain")
	# Curved screen: a section of the screen's own cylinder.
	video.set_screen_curve(0.35)
	values = video._subtitle_layer_extras(origin)[0].values
	var radius: float = video._curve_radius()
	rect = video.material.get_shader_parameter("bitmap_subtitle_rect")
	var pose := Transform3D(Basis(Quaternion(values[5], values[6], values[7], values[8])), Vector3(values[2], values[3], values[4]))
	var angle := (rect.x + rect.z / 2 - 0.5) * screen.x / radius
	var on_mesh: Vector3 = video.subtitle_transform() * Vector3(sin(angle) * radius, (0.5 - rect.y - rect.w / 2) * screen.y, (1.0 - cos(angle)) * radius)
	check(int(values[0]) == 1 and is_equal_approx(values[13], radius) and is_equal_approx(values[14], rect.z * screen.x / radius),
		"A curved screen gets a cylinder section of its radius")
	check((pose * Vector3(0, 0, -radius)).is_equal_approx(on_mesh), "The section's middle lies on the curved screen: %s vs %s" % [pose * Vector3(0, 0, -radius), on_mesh])
	video.set_screen_curve(0.0)
	# A cue scaled past the screen edge is clipped as the surface clipped it.
	video.subtitle_size = 2.0
	var wide := _cue(3, 1900, 100)
	var pixels := PackedByteArray(); pixels.resize(1900 * 100 * 4)
	video.bitmap_subtitles.apply(video.material, wide, 1, pixels, 2.0)
	values = video._subtitle_layer_extras(origin)[0].values
	check(values[9] > 0.0 and values[9] + values[11] < 1900.0, "Only the cue's on-screen part is shown")
	# Fallbacks: rotated surfaces, no layer session.
	video.material.set_shader_parameter("rotation_degrees", 90)
	check(video._subtitle_layer_extras(origin).is_empty() and not video._subtitle_on_layer, "A rotated source keeps the eye-buffer surface")
	video.material.set_shader_parameter("rotation_degrees", 0)
	video._layer_session = false
	check(video._subtitle_layer_extras(origin).is_empty(), "No layer outside a layer session")
	video._layer_session = true
	video.bitmap_subtitles.clear(video.material)
	check(video._subtitle_layer_extras(origin).is_empty(), "No cue, no layer")
	video.free()
	_depth_layers(origin)
	_tint_layers(origin)
	_immersive_layers(origin)
	_trimmed_layers(origin)
	_film_3d_layers(origin)
	origin.free()
	print("Subtitle layers: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)

func _immersive_layers(origin: XROrigin3D) -> void:
	var video := Video.new(); origin.add_child(video); video.set_process(false)
	video.platform = Host.new(); video.video_layer = Layers.new(null)
	video._layer_session = true; video.panel.visible = true
	video.stereo_sbs = true; video.swap_eyes = true
	video.caption.text = "VR"; video.caption.visible = true
	for geometry in [1, 2, 3]:
		video.geometry = geometry; video._apply_geometry(); video._place_caption()
		video._check_subtitle_generation()
		video._subtitle_layer_version = video.projected_subtitles.version # Already in the mocked swapchain.
		for eye in [0, 1, 2]:
			video.subtitle_eye = eye
			var extras: Array = video._subtitle_layer_extras(origin)
			check(extras.size() == 1 and extras[0].values[1] == eye, "VR subtitle layer follows the physical eye despite swapped views")
		video.subtitle_eye = 0
		video.subtitle_size = 2.0
		var reference := PackedFloat32Array()
		for cue in ["短句", "自动换行".repeat(20), "短句", "第一行\n".repeat(9) + "末行", "短句"]:
			video.caption.text = cue
			video._place_caption()
			video._subtitle_layer_version = video.projected_subtitles.version
			var layers: Array = video._subtitle_layer_extras(origin)
			video._sync_subtitle_surface()
			check(layers.size() == 1 and layers[0].values[1] == 0 and video.caption.layers == 0
				and not video._subtitle_surface.visible, "One shared VR quad without a second eye-buffer caption")
			if layers.size() != 1: continue
			if reference.is_empty(): reference = layers[0].values
			check(layers[0].values == reference, "Changing line count preserves the entire OpenXR quad including pose and size")
	video.subtitle_eye = 2
	video.viewing_eye = 1
	check(video.effective_subtitle_eye() == 0 and video.subtitle_eye == 2, "Duplicating a movie view restores binocular text without erasing the preference")
	video.free()

func _tint_layers(origin: XROrigin3D) -> void:
	var video := Video.new(); origin.add_child(video); video.set_process(false)
	var host := Host.new(); video.platform = host; video.video_layer = Layers.new(null)
	video._layer_session = true; video.panel.visible = true
	var cue := _cue(1, 4, 1)
	var copies := 0
	for rgb in [0xffffff, 0xffe066, 0x80eaff, 0xffffff]:
		check(video.bitmap_subtitles.needs_pixels(cue, 1, rgb), "New tint invalidates the same paused cue")
		var patch := Image.create_empty(4, 1, false, Image.FORMAT_RGBA8)
		patch.fill(Color.hex((rgb << 8) | 255))
		video.bitmap_subtitles.apply(video.material, cue, 1, patch.get_data(), 1, 0, rgb)
		var texture := video.bitmap_subtitles.texture
		check(video._subtitle_layer_extras(origin).size() == 1 and host.copies == copies + 1, "Changing color uploads the independent layer once")
		copies = host.copies
		check(video.bitmap_subtitles.image.get_pixel(0, 0).is_equal_approx(patch.get_pixel(0, 0)), "Layer copy input contains the new tint, including Original restoration")
		if DisplayServer.get_name() != "headless":
			check(video._subtitle_texture.get_image().get_pixel(0, 0).is_equal_approx(patch.get_pixel(0, 0)), "Actual GPU layer bucket contains the selected tint")
		check(not video.bitmap_subtitles.needs_pixels(cue, 1, rgb), "Unchanged tint needs no new native pixels")
		video.bitmap_subtitles.apply(video.material, cue, 1, PackedByteArray(), 1.5, 0.5, rgb)
		video._subtitle_layer_extras(origin)
		check(video.bitmap_subtitles.texture == texture and host.copies == copies, "Resizing, repositioning and paused frames reuse the tinted texture")
	check(video.bitmap_subtitles.needs_pixels(cue, 2, 0xffffff), "A new source cannot reuse the same version's tint")
	video.bitmap_subtitles.clear(video.material)
	check(video._subtitle_layer_extras(origin).is_empty(), "Clearing a tinted cue removes its layer")
	video.free()

func _depth_layers(origin: XROrigin3D) -> void:
	var camera := XRCamera3D.new()
	origin.add_child(camera)
	var video := Video.new()
	origin.add_child(video)
	video.set_process(false)
	video.view_camera = camera
	var host := Host.new()
	var layers := Layers.new(null)
	layers._flip = true
	video.platform = host
	video.video_layer = layers
	video.media.begin(7)
	video.media.state = "playing"
	video.media.frame_counter = 1
	video.panel.visible = true
	video.depth_requested = true
	video.depth_enabled = true
	video._binding.warped = true
	video._binding.ticket = {"session_id": 7, "width": 1920, "height": 1080, "slot_token": 1, "warp_texture_id": 77}
	video._apply_geometry()
	var cue := _cue(1, 300, 50)
	_apply(video, cue)
	video._update_layer()
	check(video.video_layer_shown and layers.shown.size() == VideoLayer.STRIDE * 3,
		"2D->3D submits its stereo picture and a PGS overlay together")
	check(video._subtitle_on_layer and not video._subtitle_surface.visible,
		"A submitted depth PGS overlay hides the duplicate eye-buffer surface")
	if layers.shown.size() == VideoLayer.STRIDE * 3:
		var values := layers.shown.slice(VideoLayer.STRIDE * 2)
		check(values[1] == 0 and values[26] == VideoLayer.SUBTITLE_SLOT and values[27] == VideoLayer.SOURCE_ALPHA
			and layers.orders == PackedInt32Array([VideoLayer.ORDER, VideoLayer.ORDER, VideoLayer.OVERLAY_ORDER]),
			"Depth PGS is an unwarped premultiplied overlay visible to both eyes above the stereo video")
	var copies := host.copies
	video._update_layer()
	check(host.copies == copies, "Paused depth playback reuses both the picture and subtitle copies")
	var at_default := layers.shown.slice(VideoLayer.STRIDE * 2)
	video.subtitle_pop_out = 0.0
	video._update_layer()
	var on_screen := layers.shown.slice(VideoLayer.STRIDE * 2)
	check(is_equal_approx(at_default[13], on_screen[13] * 0.7) and is_equal_approx(at_default[4], on_screen[4] * 0.7), "Default pop-out brings PGS forward without changing its apparent size")
	video.subtitle_pop_out = 60.0
	video._update_layer()
	var at_max := layers.shown.slice(VideoLayer.STRIDE * 2)
	check(is_equal_approx(at_max[13], on_screen[13] * 0.4) and is_equal_approx(at_max[4], on_screen[4] * 0.4), "Maximum pop-out preserves apparent PGS size at 40% of screen distance")
	video.subtitle_pop_out = 0.0
	for eye in [1, 2]:
		video.subtitle_eye = eye
		video._update_layer()
		check(layers.shown[VideoLayer.STRIDE * 2 + 1] == eye and layers.shown[1] == 1 and layers.shown[VideoLayer.STRIDE + 1] == 2, "Only the PGS quad is restricted to the selected eye")
		video.set_subtitle_below_screen(true)
		check(layers.shown[VideoLayer.STRIDE * 2 + 1] == eye and video._depth_subtitles.hole.visible and video._depth_subtitles.hole.material_override.get_shader_parameter("subtitle_eye") == eye, "Below-screen layer and its hole use the same physical eye")
		video.set_subtitle_below_screen(false)
	video.subtitle_eye = 0
	var pixels := PackedByteArray(); pixels.resize(300 * 50 * 4)
	video.bitmap_subtitles.apply(video.material, cue, 1, pixels, 1.5, 0.5)
	video._update_layer()
	if layers.shown.size() == VideoLayer.STRIDE * 3:
		var values := layers.shown.slice(VideoLayer.STRIDE * 2)
		check(is_equal_approx(values[13], 450.0 / 1920 * video._flat.size.x)
			and values[3] > video.subtitle_transform().origin.y - video._flat.size.y * 0.25,
			"Depth PGS size and position adjust the submitted layer geometry")
	check(host.copies == copies, "Depth PGS adjustments do not reupload unchanged pixels")
	video.set_screen_curve(0.35)
	video._update_layer()
	check(layers.shown.size() == VideoLayer.STRIDE * 3 and layers.shown[VideoLayer.STRIDE * 2] == 1,
		"Curved 2D->3D submits the PGS cylinder section")
	video.subtitle_eye = 2; video._update_layer()
	check(layers.shown[VideoLayer.STRIDE * 2 + 1] == 2, "PGS cylinders use the same visibility as quads")
	video.subtitle_eye = 0
	video.set_screen_curve(0.0)
	video.bitmap_subtitles.clear(video.material)
	video._update_layer()
	check(layers.shown.size() == VideoLayer.STRIDE * 2 and not video._subtitle_on_layer and not video._subtitle_surface.visible,
		"A depth subtitle gap/off immediately removes its overlay")
	_apply(video, _cue(2, 300, 50))
	video._update_layer()
	check(layers.shown.size() == VideoLayer.STRIDE * 3 and video._subtitle_on_layer,
		"A new PGS cue returns during depth playback")
	# If its swapchain cannot be uploaded, the subtitle must stay above the video hole.
	video._bitmap_layer_texture = null
	host.refuse_slot = VideoLayer.SUBTITLE_SLOT
	video._update_layer()
	check(video._subtitle_layer_failed and video.video_layer_shown and not video._subtitle_on_layer and video._subtitle_surface.visible
		and video.material.get_shader_parameter("separate_subtitles") == true,
		"A refused subtitle layer falls back to a separate visible surface over the depth picture")
	host.refuse_slot = -1
	video._subtitle_layer_failed = false
	video.material.set_shader_parameter("rotation_degrees", 90)
	video._update_layer()
	check(video._subtitle_surface.visible and not video._subtitle_on_layer
		and video._subtitle_material.get_shader_parameter("rotation_degrees") == 90,
		"Rotated depth source keeps its oriented subtitle surface over the video")
	video.material.set_shader_parameter("rotation_degrees", 0)
	# Failure after subtitle preparation must not leave it hidden on a layer that was never shown.
	host.refuse_slot = VideoLayer.PICTURE_SLOT
	video._binding.ticket.slot_token = 2
	video._update_layer()
	check(not video.video_layer_shown and not video._subtitle_on_layer
		and video.panel.material_override == video.material
		and video.material.get_shader_parameter("separate_subtitles") == false,
		"A refused depth picture restores inline PGS in the eye buffers in the same frame")
	video.subtitle_pop_out = 20; video._update_layer()
	check(video._subtitle_surface.visible and video._subtitle_surface.global_transform.is_equal_approx(video.flat_subtitle_plane())
		and video.material.get_shader_parameter("separate_subtitles") == true, "A popped-out PGS cue retains its depth after layer failure")
	video.subtitle_eye = 2; video._update_layer()
	check(video._subtitle_surface.visible and video._subtitle_material.get_shader_parameter("subtitle_eye") == 2, "PGS eye-buffer fallback filters the selected eye")
	host.refuse_slot = -1
	video._update_layer()
	check(video.video_layer_shown and video._subtitle_on_layer and not video._subtitle_surface.visible,
		"Depth picture recovery submits the cached PGS overlay")
	layers.refuse_show = true
	video._update_layer()
	check(not video.video_layer_shown and not video._subtitle_on_layer,
		"A refused layer submission also restores subtitle fallback")
	layers.refuse_show = false
	video._binding.warped = false
	video.depth_enabled = false
	video.depth_requested = false
	video._apply_geometry()
	video._update_layer()
	check(not video.video_layer_shown and not video._subtitle_on_layer
		and video.material.get_shader_parameter("bitmap_subtitle_enabled") == true and video.effective_subtitle_eye() == 0
		and video.material.get_shader_parameter("separate_subtitles") == false,
		"Turning conversion off retains the current PGS cue on the ordinary video shader")
	video.free()
	camera.free()

## Removing black bars makes the screen shorter or narrower; the letters keep their shape and size.
func _trimmed_layers(origin: XROrigin3D) -> void:
	var video := Video.new()
	origin.add_child(video)
	video.set_process(false)
	video.platform = Host.new()
	video.video_layer = Layers.new(null)
	video.video_layer._flip = true
	video.local_uri = "file:///bars.mkv"
	video.media.format = {"width": 1920, "height": 1080, "pixel_aspect": 1.0}
	video._layer_session = true
	video._apply_geometry()
	video.panel.visible = true
	var cue := _cue(1, 600, 80)
	_apply(video, cue)
	var values: PackedFloat32Array = video._subtitle_layer_extras(origin)[0].values
	var original := Vector2(values[13], values[14])
	video.caption.text = "Text captions"; video.caption.visible = true
	video._place_caption()
	var letters: float = video.caption.pixel_size * video.caption.font_size
	video.caption.visible = false
	for margins in [[0.0, 0.128, 0.0, 0.128], [0.0, 0.2, 0.0, 0.0], [0.125, 0.0, 0.125, 0.0], [0.1, 0.15, 0.05, 0.05]]:
		video.black_bars.restore(margins)
		video._apply_geometry()
		_apply(video, cue)
		var label := str(margins)
		check(video._trim != Vector4.ZERO, "The picture is trimmed " + label)
		values = video._subtitle_layer_extras(origin)[0].values
		check(Vector2(values[13], values[14]).is_equal_approx(original), "A trimmed screen keeps the bitmap caption's size %s: %s vs %s" % [label, Vector2(values[13], values[14]), original])
		check(Rect2(values[9], values[10], values[11], values[12]).is_equal_approx(Rect2(0, 0, 600, 80)), "The whole caption stays on the trimmed screen " + label)
		var at: Vector3 = video.flat_subtitle_plane().affine_inverse() * Vector3(values[2], values[3], values[4])
		var bottom := 0.5 - (at.y - values[14] * 0.5) / video._flat.size.y
		check(is_equal_approx(bottom, 1000.0 / 1080.0) and absf(at.x) < 0.0001, "The caption is placed on the visible picture %s: %s" % [label, bottom])
		video._subtitle_on_layer = false
		video._sync_subtitle_surface()
		var rect: Vector4 = video._subtitle_material.get_shader_parameter("bitmap_subtitle_rect")
		check((Vector2(rect.z, rect.w) * video._flat.size).is_equal_approx(original), "The eye-buffer surface keeps it too " + label)
		video.subtitle_below_screen = true
		video._sync_subtitle_surface()
		check(video._depth_subtitles.bitmap.mesh.size.is_equal_approx(original), "So does a caption below the screen " + label)
		video.subtitle_below_screen = false
		video._sync_subtitle_surface()
		video.caption.visible = true; video._place_caption()
		check(is_equal_approx(video.caption.pixel_size * video.caption.font_size, letters)
			and is_equal_approx(video.caption.global_basis.x.length(), video.caption.global_basis.y.length()), "Text captions keep their letters " + label)
		video.caption.visible = false
		# The position slider still travels the whole visible picture.
		video.bitmap_subtitles.apply(video.material, cue, 1, PackedByteArray(), 1.0, 1.0)
		values = video._subtitle_layer_extras(origin)[0].values
		at = video.flat_subtitle_plane().affine_inverse() * Vector3(values[2], values[3], values[4])
		check(is_equal_approx(at.y + values[14] * 0.5, video._flat.size.y * 0.5) and Vector2(values[13], values[14]).is_equal_approx(original), "The top position is the visible top " + label)
	# A sign at the very top, a caption at one side, and one image holding both a sign and dialogue.
	video.black_bars.restore([0.0, 0.128, 0.0, 0.128])
	video._apply_geometry()
	var top := _cue(2, 600, 80); top.y = 0
	_apply(video, top)
	values = video._subtitle_layer_extras(origin)[0].values
	check(Vector2(values[13], values[14]).is_equal_approx(original) and is_equal_approx(values[12], 80.0), "A caption at the top edge is not cut")
	var tall := _cue(3, 600, 1000); tall.y = 40
	_apply(video, tall)
	values = video._subtitle_layer_extras(origin)[0].values
	check(is_equal_approx(values[13] / values[14], 0.6) and is_equal_approx(values[12], 1000.0) and values[14] <= video._flat.size.y * 1.0001,
		"An image taller than the visible picture shrinks evenly instead of losing a line")
	video.black_bars.restore([0.125, 0.0, 0.125, 0.0])
	video._apply_geometry()
	var side := _cue(4, 600, 80); side.x = 1320
	_apply(video, side)
	values = video._subtitle_layer_extras(origin)[0].values
	check(Vector2(values[13], values[14]).is_equal_approx(original) and is_equal_approx(values[11], 600.0), "A caption at the side edge is not cut")
	# Turning the option off restores the authored rectangle exactly.
	video.black_bars.restore()
	video._apply_geometry()
	_apply(video, cue)
	check(video.material.get_shader_parameter("bitmap_subtitle_rect") == video.BitmapSubtitles.adjusted_rect(cue, 1.0, 0.0)
		and is_equal_approx(video.material.get_shader_parameter("bitmap_subtitle_rect").w, 80.0 / 1080.0), "The full picture keeps the authored placement")
	# A file stored turned: its captions lie along the file's own axes.
	video.black_bars.restore([0.0, 0.2, 0.0, 0.0])
	video._apply_geometry()
	video.material.set_shader_parameter("rotation_degrees", 90)
	_apply(video, cue)
	var turned: Vector4 = video.material.get_shader_parameter("bitmap_subtitle_rect")
	check(is_equal_approx(turned.z, 600.0 / 1920.0 / 0.8) and is_equal_approx(turned.w, 80.0 / 1080.0), "A turned file is corrected along its own axes: %s" % turned)
	video.free()

## Plays the native side: lays a 600 x 80 line of a 1920 x 1080 Blu-ray caption out on the picture it was
## told about, by mpv's own rule (fit by height, centre across), or on the whole frame.
class Film extends Host:
	var frame := Vector2(1920, 1080)
	var told: Array = []
	var reads := 0
	func set_mpv_subtitle_picture(id: int, shape: float) -> bool:
		told.append([id, shape])
		return true
	func get_mpv_subtitles(_id: int, _after: int) -> String:
		reads += 1
		return ""
	func cue(version: int) -> Dictionary:
		var shape: float = told[-1][1] if not told.is_empty() else 0.0
		var canvas := (frame * minf(1.0, 1920.0 / maxf(frame.x, frame.y))).round()
		if shape > 0.0: canvas = Vector2(minf(1920.0, 1920.0 * shape), minf(1920.0, 1920.0 / shape)).round()
		var scale := canvas.y / 1080.0
		return {"version": version, "width": roundi(600 * scale), "height": roundi(80 * scale),
			"x": roundi((canvas.x - 1920 * scale) / 2 + 660 * scale), "y": roundi(920 * scale), "canvas_width": int(canvas.x), "canvas_height": int(canvas.y)}

## A full-size 3D film packs two pictures in a frame. Its captions look as they do in the 2D film.
func _film_3d_layers(origin: XROrigin3D) -> void:
	var video := Video.new()
	origin.add_child(video)
	video.set_process(false)
	var film := Film.new()
	video.platform = film
	video.video_layer = Layers.new(null)
	video.video_layer._flip = true
	video.media.begin(7)
	video.media.last_pair = {"session_id": 7}
	video._waiting_first = false
	video._layer_session = true
	video.subtitle_pop_out = 0.0 # a 3D film's caption otherwise stands nearer, and smaller to match
	var poll := func() -> void:
		video._subtitle_poll_ms = 0
		video.panel.visible = true
		video._poll_subtitles()
	var version := 0
	var lay := func(frame: Vector2, layout: int) -> PackedFloat32Array:
		film.frame = frame
		video.media.format = {"width": int(frame.x), "height": int(frame.y), "pixel_aspect": 1.0}
		video.stereo_sbs = layout != 0; video.top_bottom = layout in [2, 4]; video.stereo_half = layout in [3, 4]
		video._apply_geometry()
		poll.call()
		version += 1
		_apply(video, film.cue(version + film.told.size() * 100 + int(frame.x) * layout))
		return video._subtitle_layer_extras(origin)[0].values
	var flat: PackedFloat32Array = lay.call(Vector2(1920, 1080), 0)
	check(film.told.is_empty() and film.reads == 1, "An ordinary film's captions are read at once, with nothing new said to the player")
	check(is_equal_approx(flat[13] / flat[14], 7.5), "The line of the 2D film: %s" % (flat[13] / flat[14]))
	for film_3d in [[Vector2(3840, 1080), 1, "full side by side, as a 3D Blu-ray plays"], [Vector2(1920, 2160), 2, "full top and bottom"],
		[Vector2(1920, 1080), 3, "half side by side"], [Vector2(1920, 1080), 4, "half top and bottom"]]:
		var reads := film.reads
		var values: PackedFloat32Array = lay.call(film_3d[0], film_3d[1])
		check(absf(values[13] - flat[13]) < 0.002 and absf(values[14] - flat[14]) < 0.002,
			"The letters keep the 2D film's shape, %s: %s vs %s" % [film_3d[2], Vector2(values[13], values[14]), Vector2(flat[13], flat[14])])
		check(absf(values[2] - flat[2]) < 0.002 and absf(values[3] - flat[3]) < 0.002, "And its place, " + film_3d[2])
		var shape: float = film.told[-1][1]
		check(is_equal_approx(shape, 16.0 / 9.0) if film_3d[1] in [1, 2] else shape == 0.0, "The player is told one eye's shape, %s: %s" % [film_3d[2], shape])
		if film_3d[1] in [1, 3]: check(film.reads == reads, "A caption laid out for the previous picture is not shown, " + film_3d[2])
		poll.call()
		check(film.reads > reads, "Captions are read again right after, " + film_3d[2])
	# A 3D film opened after a 3D film is told too: the new player knows nothing yet.
	lay.call(Vector2(3840, 1080), 1)
	var told := film.told.size()
	poll.call()
	check(film.told.size() == told, "Nothing is repeated while the picture stays")
	video.media.begin(8); video.media.last_pair = {"session_id": 8}
	poll.call()
	check(film.told.size() == told + 1 and film.told[-1][0] == 8, "A new film is told again: %s" % [film.told[-1]])
	# Black bars of a 3D film: the letters still keep their shape.
	video.local_uri = "file:///bars3d.mkv"
	var whole: PackedFloat32Array = lay.call(Vector2(3840, 1080), 1)
	video.black_bars.restore([0.0, 0.128, 0.0, 0.128])
	video._apply_geometry()
	_apply(video, film.cue(9001))
	var trimmed: PackedFloat32Array = video._subtitle_layer_extras(origin)[0].values
	check(video._trim != Vector4.ZERO and Vector2(trimmed[13], trimmed[14]).is_equal_approx(Vector2(whole[13], whole[14])), "Also with the black bars removed")
	video.free()
