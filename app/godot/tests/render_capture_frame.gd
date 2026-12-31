extends SceneTree
## The frame shown before a picture of the current view is taken, over a bright and a dark film, in every language.
const Frame := preload("res://scripts/capture_frame.gd")
const View := preload("res://scripts/capture_view.gd")
const I18n := preload("res://scripts/i18n.gd")
var failures: Array[String] = []
var checks := 0

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures.append(message)

func _initialize() -> void: call_deferred("run")

func run() -> void:
	var output := ProjectSettings.globalize_path("res://../../build/output/original-capture/ui")
	DirAccess.make_dir_recursive_absolute(output)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1200, 1200); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; root.add_child(viewport)
	var world := WorldEnvironment.new(); world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR; viewport.add_child(world)
	var camera := Camera3D.new(); camera.fov = 90; viewport.add_child(camera)
	var frame := Frame.new(); camera.add_child(frame)
	for shade in [Color(0.95, 0.96, 0.98), Color(0.04, 0.05, 0.06)]:
		world.environment.background_color = shade
		for language in I18n.ids():
			I18n.use(language); frame.open("file:///film.mp4")
			for wait in 5: await RenderingServer.frame_post_draw
			var image := viewport.get_texture().get_image()
			var name := language + ("-bright" if shade.r > 0.5 else "-dark")
			check(image.save_png(output.path_join("frame-" + name + ".png")) == OK, "Save " + name)
			# Each corner is where the saved picture ends, whatever is behind it.
			for side: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]:
				var edge := View.TANGENT * side
				var inside := camera.unproject_position(camera.to_global(Vector3(edge.x - side.x * 0.003, edge.y - side.y * 0.003, -1)))
				check(image.get_pixelv(Vector2i(inside)).get_luminance() > 0.9, name + " corner drawn at the picture's end " + str(side))
				var rim := camera.unproject_position(camera.to_global(Vector3(edge.x - side.x * 0.06, edge.y + side.y * 0.002, -1)))
				if shade.r > 0.5: check(image.get_pixelv(Vector2i(rim)).get_luminance() < 0.75, name + " corner stands out on a bright film")
			var hint: Label3D = frame._labels[0]
			check(hint.get_aabb().size.x < View.TANGENT.x * 1.7, name + " hint stays inside the frame")
			var below := camera.unproject_position(camera.to_global(Vector3(hint.get_aabb().size.x * 0.5 + 0.012, -View.TANGENT.y + 0.06, -1)))
			check(image.get_pixelv(Vector2i(below)).get_luminance() < 0.5, name + " hint has a dark ground of its own")
			check(frame.pointer_hit(Vector3.ZERO, Vector3.FORWARD).is_empty(), name + " frame cannot be pointed at")
	for failure in failures: push_error(failure)
	print("Capture frame render: %d checks, %d failures" % [checks, failures.size()])
	quit(1 if failures else 0)
