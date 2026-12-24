extends SceneTree
## The ring round the portrait passthrough icon turns only until the cut-out shows: drawn in the eye buffers,
## as the mask layer beside a compositor-layer video (whose claimed frames never carry Alpha), and for photos.
const Video := preload("res://scripts/mpv_video_display.gd")
const PlayerMenu := preload("res://scripts/player_menu.gd")
const PhotoMenu := preload("res://scripts/photo_menu.gd")
const Existing := preload("res://tests/test_subtitle_layers.gd")
var checks := 0
var failures: Array[String] = []

class Host extends Existing.Host:
	var mask := "0 0 0"
	func video_layer_mask() -> String: return mask

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("run")

func ring(menu: Node3D, state: Dictionary) -> bool:
	menu._state = state
	menu._update_highlights()
	return menu._matte_busy.visible

func run() -> void:
	var origin := XROrigin3D.new(); root.add_child(origin)
	var camera := XRCamera3D.new(); origin.add_child(camera)
	var video := Video.new(); origin.add_child(video); video.set_process(false)
	video.view_camera = camera
	var host := Host.new(); video.platform = host
	var layers := Existing.Layers.new(null); layers._flip = true; layers.alpha_blend = true
	video.video_layer = layers
	video.media.begin(7); video.media.state = "playing"; video.media.frame_counter = 1
	video.media.format = {"width": 3840, "height": 1920}
	video._waiting_first = false; video._layer_session = true
	video._layer_generation = layers.generation
	video._layer_alpha_allowed = true; video._layer_alpha_host = true # Quest, PICO 4 Ultra
	video.stereo_sbs = true; video.alpha_requested = true
	video.media.playback = {"layer_copy": {"mask_interval_ms": 40.0}}
	video._update_layer()
	check(video.video_layer_shown and not video.alpha_shown() and video.alpha_mask_fps() == 0.0,
		"The layer shows the film before the first mask: still preparing")
	host.mask = "1 640 360"
	video._update_layer()
	check(video.alpha_shown() and not video.alpha_enabled, "The first mask on its layer is the cut-out, whatever the claimed frame says")
	check(is_equal_approx(video.alpha_mask_fps(), 25.0), "The mask rate is known on the layer path")
	layers.refuse_show = true; video._update_layer()
	check(not video.alpha_shown(), "No layer on the headset, no cut-out")
	layers.refuse_show = false; video._update_layer()
	video.alpha_requested = false
	check(not video.alpha_shown(), "Switching it off ends it at once")

	var film := PlayerMenu.new(); root.add_child(film); film.set_process(false)
	film._matte_busy = film._busy_ring(film, 0.075)
	var state := {"has_video": true, "alpha_requested": true, "alpha_enabled": false, "portrait_requested": true}
	check(ring(film, state), "A flat film's cut-out is being prepared")
	state.alpha_enabled = true
	check(not ring(film, state), "The ring ends with the flat film's cut-out shown")
	state.alpha_enabled = false; state.error = "failed"
	check(not ring(film, state), "A failed film does not keep turning")

	var photo := PhotoMenu.new(); root.add_child(photo); photo.set_process(false)
	photo._matte_busy = photo._busy_ring(photo, 0.075)
	var still := {"has_image": true, "portrait_requested": true, "portrait_enabled": false, "portrait_error": ""}
	check(ring(photo, still), "A photo's cut-out is being prepared")
	still.portrait_enabled = true
	check(not ring(photo, still), "The ring ends with the photo's cut-out shown")
	still.portrait_enabled = false; still.portrait_error = "Portrait passthrough failed"
	check(not ring(photo, still), "A failed photo does not keep turning")
	film.free(); photo.free(); video.free(); origin.free()
	print("Matte ring checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(1 if failures.size() else 0)
