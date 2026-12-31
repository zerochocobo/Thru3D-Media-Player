extends SceneTree
## Fisheye on the equirect picture layer: lens span and remapped picture size, and which headsets show a lens film
## with AI passthrough, or a film's own mask, on the compositor.
const VideoLayer := preload("res://scripts/video_layer.gd")
const Display := preload("res://scripts/mpv_video_display.gd")
const Existing := preload("res://tests/test_subtitle_layers.gd")
const Frames := preload("res://tests/test_frame_picture_layer.gd")
const VR180 := Display.Geometry.Geometry.HALF_EQUIRECT
const FISHEYE := Display.Geometry.Geometry.FISHEYE

class Layers extends Existing.Layers:
	func supports(geometry: int, _curved: bool) -> bool: return geometry != FISHEYE # as VideoLayer.supports

class Host extends Existing.Host:
	var lenses: Array = []
	func set_mpv_layer_lens(values: PackedFloat32Array) -> void: lenses.append(values)
	func remap_layer_fisheye(_slot: int, _texture: int, _external: bool, _params: PackedFloat32Array) -> bool: return true
	var revised := 0
	func revise_mpv_video(_id: int, _stereo: bool, _alpha: bool, _profile: String, _at: int, _depth: bool, _tb: bool, _exact: bool, _forward_keyframe: bool = false) -> int:
		revised += 1
		return 9
	func set_mpv_playing(_id: int, _playing: bool) -> void: pass

var failures: Array[String] = []
var checks := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("run")

func film(host: Object, geometry: int, kind: Script = Display) -> Node3D:
	var video: Node3D = kind.new(); root.add_child(video); video.set_process(false)
	video.platform = host
	video.video_layer = Layers.new(null); video.video_layer._flip = true; video.video_layer.alpha_blend = true
	video.geometry = geometry; video.fisheye_fov = 190; video.stereo_sbs = true; video.local_uri = "file:///film.mp4"
	video._layer_alpha_allowed = true
	return video

## A lens film with AI passthrough: the layer copy unrolls it where the mask layer works.
func lens_with_alpha() -> void:
	var host := Host.new()
	var video := film(host, FISHEYE)
	check(not video._layer_wanted() and video.layer_block_reason() == "shape", "Without passthrough a lens film has no layer of its shape for the decoder")
	video.alpha_requested = true
	check(video._layer_wanted() and video.layer_capable(), "With AI passthrough the layer copy unrolls it")
	video._layer_requested = true; video._sync_layer_lens(true)
	var sent: PackedFloat32Array = host.lenses[-1]
	check(sent.size() == 6 and sent[0] == 1.0 and sent[1] == 0.0 and sent[2] == 190.0 and is_equal_approx(sent[3], deg_to_rad(190.0))
		and is_equal_approx(sent[4], PI) and sent[5] == 16.0, "The copy is told layout, angle, span and density: %s" % sent)
	video._layer_session = true; video._layer_requested = false; video._layer_alpha_host = true; video.requested_play = true
	check(video.lens_on_layer(), "The film on show is the unrolled one")
	var count := host.lenses.size()
	video._sync_layer_lens()
	check(host.lenses.size() == count, "Unchanged, nothing is sent again")
	video.fisheye_fov = 200; video._sync_layer_lens()
	check(host.lenses.size() == count + 1 and host.lenses[-1][2] == 200.0, "Another angle applies to the open film")
	video.top_bottom = true; video._sync_layer_lens()
	check(host.lenses[-1][0] == 2.0, "And another eye layout")
	video.top_bottom = false; video.fisheye_density = 20.0; video._sync_layer_lens()
	check(host.lenses[-1][5] == 16.0, "The matting model keeps the GPU a finer picture would take")
	video.alpha_requested = false; video._sync_layer_lens()
	check(video._layer_wanted() and host.lenses[-1][5] == 20.0, "Passthrough off again, the open session keeps showing it, finer")
	video.alpha_requested = true; video.alpha_over_scenery = true
	check(not video._layer_wanted() and not video._lens_layer(), "Alpha over a scene stays in the eye buffers")
	video.alpha_over_scenery = false
	video.geometry = VR180; video._sync_layer_lens()
	check(host.lenses[-1].is_empty() and not video.lens_on_layer(), "A VR180 film is not unrolled")
	video.free()
	var older := film(Existing.Host.new(), FISHEYE); older.alpha_requested = true
	check(not older._layer_wanted(), "A plugin without the lens copy keeps the eye buffers")
	older.free()

## Passthrough switched on before the film's first report: the request waits for it, and is not lost.
func early_request() -> void:
	for geometry in [VR180, FISHEYE]:
		var host := Host.new()
		var video := film(host, geometry, Frames.Reopen)
		video.media.begin(5)
		video._layer_requested = geometry == VR180; video.alpha_requested = true
		video._request_revision()
		check(video.opens.is_empty() and host.revised == 0 and not video._pending_revision.is_empty(), "While the film is being set up the request waits, shape %d" % geometry)
		video.media.playback = {"layer_active": geometry == VR180, "source_start_ms": 61000}
		video._layer_session = geometry == VR180
		video._try_revision()
		check(video.opens.size() == 1 and host.revised == 0 and not video.opens[0].eye_buffer, "Then the film opens with the matting copy, shape %d: %s" % [geometry, video.opens])
		check(video.opens.size() == 1 and video.opens[0].position == 61000, "Where it was to start, shape %d" % geometry)
		video.free()

## PICO Space Pro blends no layer by a mask layer: it keeps drawing its own cut-out picture.
func space_pro() -> void:
	for geometry in [VR180, FISHEYE]:
		var host := Host.new()
		var video := film(host, geometry)
		video._layer_alpha_allowed = false; video._alpha_picture_allowed = true; video.alpha_requested = true
		check(not video._lens_layer() and not video._layer_wanted(), "Space Pro never opens AI passthrough on the mask layer, shape %d" % geometry)
		check(video.pip.compositor.alpha_picture(), "Space Pro draws its own cut-out picture, shape %d" % geometry)
		video._layer_requested = false; video._sync_layer_lens(true)
		check(host.lenses.all(func(lens): return lens.is_empty()), "And no lens is handed to a layer copy, shape %d" % geometry)
		video.alpha_requested = false; video.packed_file = true; video.packed_alpha = true
		check(video._fisheye_layer_config() and not video.pip.compositor.alpha_picture(),
			"A film's own mask is one picture with its own alpha there too, shape %d" % geometry)
		video.free()
		# PICO 4 and older: AI passthrough in the eye buffers, whatever the shape.
		var first := film(Host.new(), geometry)
		first._layer_alpha_allowed = false; first.alpha_requested = true
		check(not first._layer_wanted() and not first.pip.compositor.alpha_picture(), "Older PICO headsets keep the eye buffers, shape %d" % geometry)
		first.free()

## A film whose frame carries its own mask, VR180 as well as fisheye.
func own_mask() -> void:
	var video := film(Host.new(), VR180)
	check(not video._fisheye_layer_config(), "A plain VR180 film stays on the decoder's own surface")
	video.packed_file = true; video.packed_alpha = true
	check(video._fisheye_layer_config() and video.layer_capable(), "With its own mask it takes the picture layer")
	video.fisheye_density = 20.0
	check(video._lens_density() == 16.0, "At the lighter density, as every passthrough")
	video.packed_alpha = false
	check(video._fisheye_layer_config(), "The mask switched off, the picture layer still leaves its blocks away")
	video.packed_alpha = true; video.alpha_over_scenery = true
	check(not video._fisheye_layer_config() and video.layer_block_reason() == "background", "Over a scene it stays in the eye buffers, and the log says so")
	check(video.view_diagnostic() == "180 lr own_mask", "The log names shape, eyes and cut-out: %s" % video.view_diagnostic())
	video.alpha_over_scenery = false; video.top_bottom = true
	check(not video._fisheye_layer_config(), "Only a full side by side frame carries the mask")
	video.free()

class QualityHost extends Host:
	var remapped: Array = []
	var enhanced := 0
	func create_layer_image(_slot: int, _width: int, _height: int, _count: int, _keep: bool) -> bool: return true
	func acquire_layer_image(_slot: int) -> int: return 1
	func release_layer_image(_slot: int, _keep: bool) -> bool: return true
	func remap_layer_fisheye(_slot: int, _texture: int, _external: bool, params: PackedFloat32Array) -> bool:
		remapped.append(params); return true
	func enhance_layer_fisheye(_slot: int, _texture: int, _external: bool, _params: PackedFloat32Array, _look: PackedFloat32Array) -> bool:
		enhanced += 1; return true
	func set_layer_picture_quality(_on: bool) -> void: pass
	func enhance_layer_texture() -> void: pass

## Picture quality mode saved as on for a film with its own mask: the mask still goes on the picture layer,
## at the same density, without the mode or the gamma and saturation only the mode can carry there.
func own_mask_with_quality() -> void:
	for geometry in [VR180, FISHEYE]:
		var shape := "shape %d" % geometry
		var host := QualityHost.new()
		var video := film(host, geometry)
		video.video_layer.picture_quality = true
		video.fisheye_density = 20.0
		video.media.format = {"width": 8192, "height": 4096, "unapplied_rotation_degrees": 0, "pixel_aspect": 1.0}; video.media.last_pair = {"pts_us": 1}
		video._binding.ticket = {"width": 8192, "height": 4096, "slot_token": 1, "session_id": 0}
		var xr_origin := XROrigin3D.new(); root.add_child(xr_origin)
		video.color_grade.adjust("saturation", 1.4)
		video.picture_quality = true
		if geometry == FISHEYE:
			video._sync_picture_lock()
			check(video._fisheye_quality() and video.picture_quality_available() and not video.color_grade.curves_locked, "Without a mask the mode and its colours stay, " + shape)
			video._show_fisheye_picture(xr_origin, [])
			check(host.enhanced == 1 and host.remapped.is_empty(), "And the mode draws the picture, " + shape)
		video.packed_file = true; video.packed_alpha = true
		check(video._packed_mask_shown(), "The film's own mask is in use, " + shape)
		for quality in [true, false]:
			video.picture_quality = quality
			video._sync_picture_lock()
			var saved := "mode %s, %s" % ["on" if quality else "off", shape]
			check(video._fisheye_layer_config() and video.layer_capable(), "The own mask takes the picture layer, " + saved)
			check(video.color_grade.curves_locked and is_equal_approx(video.color_grade.values(true).saturation, 1.4), "Saturation waits and is kept, " + saved)
			check(video._lens_density() == 16.0, "At passthrough's density, " + saved)
			check(video.picture_quality_blocker() == "packed", "The menu can name the reason, " + saved)
		video.picture_quality = true
		var drawn := host.enhanced
		video._show_fisheye_picture(xr_origin, [])
		check(host.enhanced == drawn and host.remapped.size() == 1 and host.remapped[0].size() == 14 and host.remapped[0][9] == 1.0,
			"The plain remap draws it with its cut-out, %s: %s" % [shape, host.remapped])
		video.alpha_over_scenery = true; video._sync_picture_lock()
		check(not video._fisheye_layer_config() and not video.color_grade.curves_locked, "Over a scene the eye buffers draw it, colours included, " + shape)
		video.alpha_over_scenery = false; video._fisheye_failed = true; video._sync_picture_lock()
		check(not video._fisheye_layer_config() and not video.color_grade.curves_locked, "And where the remap failed, " + shape)
		video._fisheye_failed = false; video.packed_file = false; video.packed_alpha = false; video._sync_picture_lock()
		check(video.picture_quality and not video.color_grade.curves_locked and is_equal_approx(video.color_grade.values().saturation, 1.4),
			"The mask off, the film has its mode and colours again, " + shape)
		xr_origin.free(); video.free()

func run() -> void:
	lens_with_alpha()
	own_mask_with_quality()
	early_request()
	space_pro()
	own_mask()
	var span180 := VideoLayer.fisheye_span(180.0)
	var span190 := VideoLayer.fisheye_span(190.0)
	check(is_equal_approx(span180.x, PI) and is_equal_approx(span180.y, PI), "180 lens spans 180 x 180")
	check(is_equal_approx(span190.x, deg_to_rad(190.0)) and is_equal_approx(span190.y, PI), "190 lens spans 190 across, 180 high (equirect limit)")
	check(is_equal_approx(VideoLayer.fisheye_span(30.0).x, deg_to_rad(90.0)), "Implausible lens widths clamp")
	var source := Vector2i(8000, 4000)
	check(Display.fisheye_picture_size(source, span180, true, false, 16.0) == Vector2i(5760, 2880), "8K side by side 180: 2880 per view at 16 px/degree")
	check(Display.fisheye_picture_size(source, span190, true, false, 16.0) == Vector2i(6080, 2880), "190 lens: wider views, same height")
	check(Display.fisheye_picture_size(Vector2i(4000, 8000), span180, true, true, 16.0) == Vector2i(2880, 5760), "Top-bottom views stack")
	check(Display.fisheye_picture_size(Vector2i(4096, 4096), span180, false, false, 16.0) == Vector2i(2880, 2880), "Mono fisheye: one view")
	check(Display.fisheye_picture_size(Vector2i(3840, 1920), span180, true, false, 16.0) == Vector2i(3840, 1920), "Never denser than the source view")
	var picture := Display.fisheye_picture_size(source, span180, true, false, 12.0)
	check(picture.x % 16 == 0 and picture.y % 16 == 0, "Sizes are multiples of 16")
	print("Fisheye layer: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)
