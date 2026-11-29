extends SceneTree
## The prop lamps light props and leave everything else alone (needs a real renderer: run without --headless).
const Props := preload("res://scripts/scene_import/scene_props.gd")
var output := ProjectSettings.globalize_path("res://../../build/output/scene-props")

func _initialize() -> void:
	_run.call_deferred()

func _ball(at: Vector3, layers: int) -> MeshInstance3D:
	var ball := MeshInstance3D.new()
	ball.mesh = SphereMesh.new()
	ball.mesh.material = StandardMaterial3D.new()
	ball.position = at
	ball.layers = layers
	root.add_child(ball)
	return ball

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(output)
	root.size = Vector2i(640, 320)
	var surroundings := WorldEnvironment.new()
	surroundings.environment = Environment.new()
	surroundings.environment.background_mode = Environment.BG_COLOR
	surroundings.environment.background_color = Color.BLACK
	surroundings.environment.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
	root.add_child(surroundings)
	var camera := Camera3D.new()
	camera.position = Vector3(0, 0, 3)
	root.add_child(camera)
	var props: Node3D = Props.new()
	root.add_child(props)
	props.setup(null)
	props.items.append({"node": Node3D.new(), "triangles": 0, "kind": "model"})  # Something to light.
	props.relight()
	_ball(Vector3(-0.8, 0, 0), 1 | Props.LAYER)
	_ball(Vector3(0.8, 0, 0), 1)
	for frame in 6: await process_frame
	var image := root.get_texture().get_image()
	image.save_png(output.path_join("lamps.png"))
	var lit := image.get_pixel(262, 150).get_luminance()
	var unlit := image.get_pixel(378, 160).get_luminance()
	var ok := lit > 0.2 and unlit < 0.02
	print("Scene props render: prop %.3f, other %.3f, %s" % [lit, unlit, "passed" if ok else "FAILED"])
	(props.items[0].node as Node).free()
	quit(0 if ok else 1)
