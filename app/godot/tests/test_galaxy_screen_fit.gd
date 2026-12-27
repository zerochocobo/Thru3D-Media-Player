extends "res://tests/test_galaxy_concert.gd"
## Drive real player placement, then capture what each XR runtime would receive.
## The desktop bridge records submissions without opening a decoder or XR session.
const Rig := preload("res://tests/test_galaxy_screens.gd")
const Geometry := preload("res://scripts/video_geometry.gd")
const CASES := [
	# Label, coded size, expected physical size, stereo, half resolution, over/under.
	["wide", Vector2i(1920,1080), Vector2(40,22.5), false,false,false],
	["scope", Vector2i(3840,1600), Vector2(40,40./2.4), false,false,false],
	["portrait", Vector2i(1080,1920), Vector2(12.65625,22.5), false,false,false],
	["classic", Vector2i(1440,1080), Vector2(30,22.5), false,false,false],
	["SBS", Vector2i(3840,1080), Vector2(40,22.5), true,false,false],
	["TB", Vector2i(1920,2160), Vector2(40,22.5), true,false,true],
	["half SBS", Vector2i(1920,1080), Vector2(40,22.5), true,true,false],
	["half TB", Vector2i(1920,1080), Vector2(40,22.5), true,true,true],
]
const RUNTIMES := [
	["Oculus","opengl3_es",true], ["Oculus","vulkan",false],
	["PICO","opengl3_es",false], ["PICO","vulkan",true],
	["custom","opengl3_es",true], ["custom","vulkan",true],
]
var layers := Rig.Layers.new(Rig.Bridge.new())
var screen_pair: Rig.Screens
var video: Node3D
var origin: XROrigin3D
var aperture := ShaderMaterial.new()
var context := ""


func _run() -> void:
	var main := player("dark")
	main._late.need("scenery")
	main.scenery.select("global",ID)
	await wait_choice(main,ID)
	if main._concert_active():
		var host: Node3D = main.concert_environment
		screen_pair = host._model.screens
		video = main.video
		origin = main.xr_origin
		var old: Rig.Layers = video.video_layer
		Rig.configure_recording(layers)
		video.video_layer = layers
		aperture.shader = Rig.Hole
		aperture.render_priority = -128
		video.geometry = Geometry.Geometry.FLAT
		main._sync_screen_styles()
		check(video.trim_blocked, "Fixed cinema screens suppress black-bar trimming")
		for spec: Array in CASES:
			_exercise(main, host, spec)
		host.sync_movie(null,false)
		video.video_layer = old
		video.video_layer_shown = false
		video.panel.material_override = video.material
		layers._provider.free()
	else:
		check(false,"Concert must be active")
	main.queue_free()
	await process_frame
	await process_frame
	print("Concert fit matrix ", checks, " checks, ", failures.size(), " failed")
	quit(1 if failures else 0)


func _match(ok: bool, label: String) -> void:
	check(ok, context + " " + label)


func _exercise(main: Node3D, host: Node3D, spec: Array) -> void:
	context = spec[0]
	var source := Vector2(spec[1])
	var expected: Vector2 = spec[2]
	video.media.format.width = spec[1].x
	video.media.format.height = spec[1].y
	video.stereo_sbs = spec[3]
	video.stereo_half = spec[4]
	video.top_bottom = spec[5]
	var eyes := 2 if video.stereo_sbs else 1
	video.screen_rotation = 25.
	video.wrist_tilt = 5.
	video.screen_curve = 12.
	video._apply_geometry()
	main._sync_cinema_screen()
	video.panel.visible = true
	host.sync_movie(video,true)
	_match(video._flat.size.is_equal_approx(expected), "fitted main size")
	_match(video.panel.global_position.distance_to(Layout.MAIN + Vector3.BACK*Rig.Screens.LIFT)<.0001, "centre")
	_match(is_zero_approx(video.screen_rotation) and is_zero_approx(video.screen_curve), "flat and upright")
	_match(video._layer_turns() == (eyes == 1), "only mono sources may rotate directly")
	layers.runtime_layers = 16
	video.layer_rotation = 0
	_match(_submit(source), "initial main submission")
	for face in screen_pair._faces:
		if not face.mesh:
			_match(false,"missing side mesh")
			return
		_match((face.mesh.size * Vector2(face.scale.x,face.scale.y)).is_equal_approx(expected*.4), "side size")
	# Exercise the raw layer mapping even for rotated stereo sources that
	# normally fall back to the eye buffers before reaching this point.
	for turn: int in [0,90,180,270]:
		video.layer_rotation = turn
		for runtime: Array in RUNTIMES:
			context = "%s %d° %s %s" % [spec[0],turn,runtime[0],runtime[1]]
			layers._surface_flip = Rig.Layers._surface_vertical_flip(runtime[0],runtime[1])
			if not _submit(source):
				_match(false,"submission")
				continue
			Rig.verify_records(layers, video.panel, origin, screen_pair, aperture, 0, eyes, _match)
			_match(layers._sent[17] == float(runtime[2]), "runtime orientation")
			var shape := Vector2(layers._sent[13],layers._sent[14])
			_match(shape.is_equal_approx(expected if turn % 180 == 0 else Vector2(expected.y,expected.x)), "turned size")
	video.layer_rotation = 0
	for budget in range(10):
		context = "%s budget %d" % [spec[0], budget]
		layers.runtime_layers = layers.reserved_layers + budget
		_match(_submit(source) == (budget >= eyes), "main budget")
		var both := budget >= eyes*3
		var count := eyes*3 if both else (eyes if budget >= eyes else 0)
		_match(layers._sent_count == count and screen_pair.showing == both, "paired fallback and shutters")
	# Same bridge, fresh session with no limit query. Preserve the primary
	# movie but do not submit optional wings against a previous session's budget.
	layers.bound = true
	_match(layers._provider.count == eyes*3 and layers._side_count == eyes*2, "full submission before rebind")
	layers._after_bind()
	_match(layers._provider._get_composition_layer_count() == 0 and layers._side_count == 0,
		"old swapchain unreachable immediately after rebind, even before the next movie update")
	_match(_submit(source) and layers._sent_count == eyes and not screen_pair.showing, "missing new session limits")


func _submit(source: Vector2) -> bool:
	var ok := layers.show(video, origin, Rig.Layers.SURFACE, source)
	if not ok: layers.hide(video)
	video.video_layer_shown = ok
	video.panel.material_override = aperture if ok else video.material
	screen_pair._process(0.)
	return ok
