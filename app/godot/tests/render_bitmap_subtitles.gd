extends SceneTree

const Video := preload("res://scripts/mpv_video_display.gd")
var failures: Array[String] = []

class Host extends RefCounted:
	var sequence := 0
	var track := 5
	var gap := false
	var reads := 0
	var pixels := PackedByteArray()
	func get_mpv_subtitles(_id: int, after: int) -> String:
		sequence = maxi(sequence, after) + 1
		return JSON.stringify({"session_id": 7, "sequence": sequence, "generation": 3, "source_epoch": 2,
			"mpv_source_handle": 55, "command_id": 1, "required_command_id": 1, "track_id": str(track),
			"timeline_valid": true, "age_ms": 0, "position_seconds": "2", "text": "",
			"bitmap": {"visible": track == 5 and not gap, "version": 1, "x": 256, "y": 800,
				"width": 1280, "height": 160, "canvas_width": 1920, "canvas_height": 1080}})
	func get_mpv_subtitle_bitmap(_id: int, _version: int) -> PackedByteArray:
		reads += 1
		return pixels
	func get_mpv_subtitle_bitmap_tinted(_id: int, _version: int, rgb: int) -> PackedByteArray:
		reads += 1
		# Decoder mock supplies the expected colored crop; native math is checked
		# by benchmarks/native_pgs using the production pgs_tint.cpp implementation.
		var patch := Image.create_empty(1280, 160, false, Image.FORMAT_RGBA8)
		patch.fill_rect(Rect2i(20, 20, 1240, 120), Color.hex((rgb << 8) | 255))
		return patch.get_data()
	func set_mpv_subtitle(_id: int, value: int) -> bool:
		track = value
		return true
	func get_mpv_subtitle_bitmap_styled(_id: int, _version: int, _rgb: int, opacity: float) -> PackedByteArray:
		reads += 1
		# Native premultiplied fade math is covered by pgs_bitmap_checks.
		var patch := Image.create_empty(1280, 160, false, Image.FORMAT_RGBA8)
		patch.fill_rect(Rect2i(20, 20, 1240, 120), Color(opacity, opacity, opacity, opacity))
		return patch.get_data()
	func close_mpv_video(_id: int) -> void:
		pass

func _initialize() -> void:
	call_deferred("_run")

func white_pixels(image: Image) -> int:
	var count := 0
	for y in image.get_height():
		for x in image.get_width():
			var p := image.get_pixel(x, y)
			if minf(p.r, minf(p.g, p.b)) > 0.85:
				count += 1
	return count

func bounds(mask: PackedInt32Array, width: int) -> Rect2i:
	var low := Vector2i(1 << 20, 1 << 20)
	var high := Vector2i(-1, -1)
	for index in mask:
		var at := Vector2i(index % width, index / width)
		low = low.min(at); high = high.max(at)
	return Rect2i(low, high - low + Vector2i.ONE)

func _run() -> void:
	var output := OS.get_environment("QUEST_SUBTITLE_PREVIEW_DIR")
	if output.is_empty():
		push_error("PGS pixel output directory required")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(640, 360)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 1.6, 0)
	viewport.add_child(camera)
	var video := Video.new()
	viewport.add_child(video)
	video.view_camera = camera
	video.set_process(false)
	var host := Host.new()
	var patch := Image.create(1280, 160, false, Image.FORMAT_RGBA8)
	patch.fill(Color.TRANSPARENT)
	patch.fill_rect(Rect2i(20, 20, 1240, 120), Color.WHITE)
	host.pixels = patch.get_data()
	video.platform = host
	video.media.begin(7)
	video.media.playback = {"details": {"pgs_supported": true, "subtitle_tracks": [
		{"id": 5, "codec": "hdmv_pgs_subtitle", "title": "简体中文"}, {"id": 9, "codec": "subrip"}]}}
	video.media.last_pair = {"session_id": 7, "generation": 3, "source_epoch": 2, "mpv_source_handle": 55}
	video.subtitles.select(5)
	video.media.format = {"width": 1920, "height": 1080}
	video._apply_geometry()
	video.panel.visible = true
	var color := Image.create(2, 2, false, Image.FORMAT_RGB8)
	color.fill(Color(0.1, 0.4, 0.7))
	var alpha := Image.create(2, 2, false, Image.FORMAT_R8)
	alpha.fill(Color.BLACK)
	video.material.set_shader_parameter("color_texture", ImageTexture.create_from_image(color))
	video.material.set_shader_parameter("alpha_texture", ImageTexture.create_from_image(alpha))
	video.material.set_shader_parameter("source_size", Vector2(1920, 1080))
	video.material.set_shader_parameter("model_size", Vector2(2, 2))
	video.material.set_shader_parameter("stereo_sbs", false)
	var counts := {}
	var masks := {}
	for mode in ["normal", "unchanged", "small", "large", "lifted", "adjustment_reset", "rotation90", "rotation90_lifted", "rotation-90", "restored", "trimmed", "trimmed_surface", "untrimmed",
		"depth_shader", "depth_warped", "depth_layer_fallback", "depth_return", "alpha_zero", "gap", "vr", "off"]:
		video.subtitle_size = 0.5 if mode == "small" else (1.25 if mode == "large" else 1.0)
		video.subtitle_flat_position = 0.5 if mode in ["lifted", "rotation90_lifted"] else 0.0
		video.material.set_shader_parameter("alpha_enabled", mode == "alpha_zero")
		# Mock the depth outputs; the real compositor submission is checked by test_subtitle_layers.
		video.material.set_shader_parameter("depth_enabled", mode == "depth_shader")
		video.material.set_shader_parameter("stereo_sbs", mode == "depth_warped")
		video.material.set_shader_parameter("source_size", Vector2(3840 if mode == "depth_warped" else 1920, 1080))
		video.video_layer_shown = mode in ["depth_layer_fallback", "trimmed_surface"]
		video.panel.material_override = video._hole_material if video.video_layer_shown else video.material
		if mode == "rotation90": video.set_screen_rotation(90)
		if mode == "rotation-90": video.set_screen_rotation(-90)
		if mode == "restored": video.set_screen_rotation(0)
		if mode == "trimmed":
			video.local_uri = "file:///bars.mkv"
			video.black_bars.restore([0.0, 0.128, 0.0, 0.128])
			video._apply_geometry()
		if mode == "untrimmed":
			video.black_bars.restore()
			video._apply_geometry()
			video.local_uri = ""
		if mode == "gap": host.gap = true
		if mode == "vr":
			host.gap = false
			video.geometry = 1
			video._apply_geometry()
			if host.track != 0 or video.subtitle_tracks().size() != 1:
				failures.append("Entering VR must deselect and hide PGS while retaining text")
		if mode == "off":
			video.geometry = 0
			video._apply_geometry()
			video.set_subtitle_track(0)
		video._subtitle_poll_ms = 0
		video._poll_subtitles()
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := viewport.get_texture().get_image()
		counts[mode] = white_pixels(image)
		var mask := PackedInt32Array()
		for y in image.get_height():
			for x in image.get_width():
				var pixel := image.get_pixel(x, y)
				if minf(pixel.r, minf(pixel.g, pixel.b)) > 0.85: mask.append(y * image.get_width() + x)
		masks[mode] = mask
		image.save_png(output.path_join("pgs_" + mode + ".png"))
		var visible_cue: bool = mode not in ["gap", "vr", "off"]
		if visible_cue and counts[mode] < 100:
			failures.append("PGS must render above the video including transparent Alpha: " + mode)
		if mode in ["gap", "vr", "off"] and counts[mode] != 0:
			failures.append("PGS must disappear immediately: " + mode)
		if video.caption.visible:
			failures.append("PGS must never produce a duplicate text label")
		var state: Dictionary = video.layout_snapshot().subtitles
		if bool(state.bitmap_ready) != visible_cue:
			failures.append("PGS diagnostics must reflect the actual uploaded texture: " + mode)
		if state.bitmap_ready and (state.bitmap_texture_size != [1280, 160] or state.render_layer != "flat_PGS_bitmap_overlay"):
			failures.append("PGS texture dimensions/render layer must be reported correctly")
		if mode == "alpha_zero" and host.reads != 1:
			failures.append("Unchanged/paused PGS crop must upload only once")
	# Removing black bars shortens the screen, never the letters: drawn on the film and on their own surface.
	for pair in [["trimmed", "normal"], ["trimmed_surface", "depth_layer_fallback"]]:
		var mode: String = pair[0]
		var shown := bounds(masks[mode], viewport.size.x)
		var letters := bounds(masks[pair[1]], viewport.size.x)
		if absi(shown.size.x - letters.size.x) > 1 or absi(shown.size.y - letters.size.y) > 1:
			failures.append("Removing black bars must not flatten PGS (%s): %s, full picture %s" % [mode, shown.size, letters.size])
	if masks.untrimmed != masks.normal: failures.append("The full picture must restore the original PGS pixels")
	if counts.small >= counts.normal * 0.4 or counts.large <= counts.normal * 1.3:
		failures.append("PGS size slider must change the actual rendered bitmap area")
	if masks.adjustment_reset != masks.normal:
		failures.append("Resetting bitmap adjustments must restore its authored silhouette")
	if masks.lifted.is_empty() or masks.normal.is_empty() or masks.lifted[0] >= masks.normal[0]:
		failures.append("PGS position slider must lift the actual rendered crop")
	if masks.rotation90 != masks["rotation-90"] or masks.restored != masks.normal:
		failures.append("Both quarter turns use the same upright picture bounds, and straighten restores the original silhouette")
	if masks.rotation90_lifted.is_empty() or masks.rotation90.is_empty() or masks.rotation90_lifted[0] >= masks.rotation90[0]:
		failures.append("The PGS position slider moves rendered pixels up the rotated picture")
	var source_size: Vector2 = video._flat.size
	var rotated_size := Vector2(source_size.y, source_size.x)
	var fit := minf(rotated_size.x / source_size.x, rotated_size.y / source_size.y)
	var crop_size := source_size * Vector2(1280.0 / 1920.0, 160.0 / 1080.0) * fit
	var centre_x := (896.0 / 1920.0 - 0.5) * rotated_size.x
	var baseline_y := (0.5 - 960.0 / 1080.0) * rotated_size.y
	var half_width := crop_size.x * 620.0 / 1280.0
	var upright: Transform3D = video.subtitle_transform()
	var expected_min := camera.unproject_position(upright * Vector3(centre_x - half_width, baseline_y + crop_size.y * 140.0 / 160.0, 0))
	var expected_max := camera.unproject_position(upright * Vector3(centre_x + half_width, baseline_y + crop_size.y * 20.0 / 160.0, 0))
	var bright_min := Vector2(viewport.size)
	var bright_max := Vector2.ZERO
	for index in masks.rotation90:
		@warning_ignore("integer_division")
		var pixel := Vector2(index % viewport.size.x, index / viewport.size.x)
		bright_min = bright_min.min(pixel)
		bright_max = bright_max.max(pixel)
	if (bright_min - expected_min).abs().length() > 3.0 or (bright_max - expected_max).abs().length() > 3.0:
		failures.append("The rendered PGS crop retains its aspect and follows the rotated picture's baseline")
	for mode in ["depth_shader", "depth_warped", "depth_layer_fallback", "depth_return"]:
		var reference: PackedInt32Array = masks.alpha_zero if mode == "depth_layer_fallback" else masks.normal
		if masks[mode] != reference:
			failures.append("Depth conversion and layer fallback must retain the PGS silhouette: " + mode)
	var original_fetches := host.reads
	var tint_samples := {}
	video.geometry = 0; video._apply_geometry(); video.panel.visible = true
	video.set_subtitle_track(5)
	video.media.state = "paused"
	video.material.set_shader_parameter("alpha_enabled", false)
	# Selecting the track clears the old cue; do not race the production 50 ms poll window.
	video._subtitle_poll_ms = 0
	video._poll_subtitles()
	for preset in Video.SubtitleStyle.PGS_PRESETS:
		var before := host.reads
		video.subtitle_pgs_tint = preset.value
		# The setter must refresh this paused cue without polling or advancing frames.
		if video.bitmap_subtitles.tint != preset.rgb:
			failures.append("Paused tint setter did not immediately update the bitmap")
		var texture := video.bitmap_subtitles.texture
		video._poll_subtitles()
		if video.bitmap_subtitles.texture != texture or host.reads > before + 1:
			failures.append("Unchanged tinted cue must reuse the uploaded texture")
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		var tinted := viewport.get_texture().get_image()
		var target := Color.hex((int(preset.rgb) << 8) | 255)
		var matching := 0
		for y in tinted.get_height():
			for x in tinted.get_width():
				var pixel := tinted.get_pixel(x, y)
				if absf(pixel.r - target.r) < 0.03 and absf(pixel.g - target.g) < 0.03 and absf(pixel.b - target.b) < 0.03: matching += 1
		tint_samples[preset.value] = matching
		if matching < 100: failures.append("Tinted pixels missing from production shader: " + preset.value)
		tinted.save_png(output.path_join("pgs_tint_" + preset.value + ".png"))
	video.subtitle_pgs_tint = "original"
	if video.bitmap_subtitles.image.get_data() != host.pixels: failures.append("Original must restore exact source pixels after multiple color changes")
	for transparency in [50.0, 80.0, 0.0]:
		var before := host.reads
		video.subtitle_transparency = transparency
		var texture := video.bitmap_subtitles.texture
		if texture == null or host.reads != before + 1: failures.append("Paused transparency change must upload once")
		video._poll_subtitles()
		if video.bitmap_subtitles.texture != texture or host.reads != before + 1: failures.append("Same transparency must reuse its texture")
		var expected: float = 1.0 - transparency / 100.0
		if absf(video.bitmap_subtitles.image.get_pixel(30,30).a - expected) > 0.005: failures.append("PGS cached alpha differs from transparency")
		await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
		viewport.get_texture().get_image().save_png(output.path_join("pgs_transparency_%d.png" % transparency))
	if video.bitmap_subtitles.image.get_data() != host.pixels: failures.append("Zero transparency restores exact source pixels")
	video.subtitle_transparency = 80.0
	video.disc_menu.bitmap = video.subtitles.bitmap.duplicate()
	video.disc_menu.pixels = host.pixels
	video.disc.menu_session = true
	video.subtitle_pgs_tint = "pink"
	var menu_original := video.bitmap_subtitles.image.get_data() == host.pixels and video.bitmap_subtitles.tint == 0xffffff
	if not menu_original: failures.append("Disc menu graphics must retain their source colors regardless of subtitle tint")
	video.disc.menu_session = false
	var report := {"state": "passed" if failures.is_empty() else "failed", "white_pixels": counts,
		"pixel_fetches": host.reads, "original_pixel_fetches": original_fetches, "tint_samples": tint_samples, "disc_menu_original": menu_original, "failures": failures,
		"scope": "Production Godot shader and PGS state/pixel bridge with mock RGBA, desktop OpenGL; native decoder tested separately"}
	FileAccess.open(output.path_join("pgs-render-verification.json"), FileAccess.WRITE).store_string(JSON.stringify(report, "\t"))
	viewport.queue_free()
	await process_frame
	for failure in failures: push_error(failure)
	print("PGS bitmap rendering: ", report.state)
	quit(0 if failures.is_empty() else 1)
