extends SceneTree
# ChromaKey's eyedropper on a decoded film: the desktop texture, flat and VR180 side by side.
# godot_console --xr-mode off --path <stage> -s res://pcvr_tests/test_key_pick.gd -- <film>
# The film: black, in each half a green block left of its middle and a skin one right of it, both a quarter of the half away.
const Picker := preload("res://scripts/key_color_picker.gd")
var count := 0
var errors := 0

func check(ok: bool, label: String) -> void:
	count += 1
	if not ok: errors += 1; push_error("PCVR_KEY " + label)

func _initialize() -> void: run.call_deferred()

func hold(picker: RefCounted, stage: Node3D, eye: Vector3, way: Vector3) -> void:
	picker.press("right_hand", eye, way)
	for i in 60:
		picker.read_due(stage, eye)
		await process_frame
		if picker.found and not picker._reading: return

func run() -> void:
	var film := OS.get_cmdline_user_args()[0]
	var stage := Node3D.new(); root.add_child(stage)
	var head := Camera3D.new(); head.position = Vector3(0, 1.5, 0); stage.add_child(head)
	var video: Node3D = preload("res://pcvr/video.gd").new()
	stage.add_child(video)
	video.audio_muted = true
	video.view_camera = head
	check(video.open_local(film, "key.mp4"), "Open")
	var limit := Time.get_ticks_msec() + 8000
	while not video._has_desktop_video() and Time.get_ticks_msec() < limit: await process_frame
	check(video._has_desktop_video(), "First picture")
	for i in 5: await process_frame
	check(video.set_chroma_key(true) and video.chroma_active(), "Key on")
	check(video.set_chroma_preset("black") and video.chroma.material_or_null().get_shader_parameter("chroma_preset") == 2, "Black backdrop")
	for shape in ["flat", "180"]:
		video.set_projection(1 if shape == "180" else 0)
		video.stereo_sbs = shape == "180"
		for i in 3: await process_frame
		var picker := Picker.new()
		check(video.begin_key_pick(), shape + " eyedropper out")
		for i in 2: await process_frame
		check(float(video.chroma.material_or_null().get_shader_parameter("chroma_similarity")) < 0.0, shape + " whole film shows")
		picker.open(video)
		var middle: Vector3 = video.panel.global_position if shape == "flat" else head.global_position + Vector3.FORWARD * 10.0
		var size: Vector2 = video._flat.size if shape == "flat" else Vector2.ZERO
		for spot in [["black", 0.0, Color(0, 0, 0)], ["skin", 0.25, Color(0.8, 0.6, 0.48)], ["green", -0.25, Color(0.1, 0.5, 0.15)]]:
			var at: Vector3 = middle + Vector3(size.x * spot[1] * 1.5, 0, 0) if shape == "flat" else head.global_position + Vector3(sin(PI * spot[1]), 0, -cos(PI * spot[1])) * 10.0
			await hold(picker, stage, head.global_position, (at - head.global_position).normalized())
			var c: Color = picker.color
			check(picker.found and absf(c.r - spot[2].r) < 0.04 and absf(c.g - spot[2].g) < 0.04 and absf(c.b - spot[2].b) < 0.04, "%s %s read as %s" % [shape, spot[0], c])
			var key: Vector3 = video.chroma.material_or_null().get_shader_parameter("chroma_key")
			check(key.is_equal_approx(Vector3(c.r, c.g, c.b)), "%s %s reaches the picture" % [shape, spot[0]])
			picker.release("right_hand", null)
			check(picker.settled() == "taken", "%s %s taken" % [shape, spot[0]])
		picker.close()
		video.end_key_pick(false)
		check(video.chroma.preset == "black", shape + " given back")
	check(video.set_chroma_key(false) and video.panel.material_override == video.material, "Key off")
	print("PCVR_KEY checks=", count, " failed=", errors)
	video.close_video()
	stage.queue_free()
	await process_frame
	await process_frame
	quit(1 if errors else 0)
