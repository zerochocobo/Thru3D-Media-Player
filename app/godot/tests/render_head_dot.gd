extends SceneTree
## The dot of a ray from the head (eyes, mouse, head pointing) beside a controller's, on menus of a
## dark and a light theme and over black, grey and white pictures. Pictures: build/output/head-dot.
const Menu := preload("res://scripts/ray_menu.gd")
const Feedback := preload("res://scripts/controller_feedback.gd")
const HeadDot := preload("res://scripts/head_dot.gd")
var checks := 0
var failures: Array[String] = []
var viewport: SubViewport
var output := ""

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: run.call_deferred()

func shot(name: String) -> Image:
	await process_frame; await RenderingServer.frame_post_draw; await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	image.save_png(output.path_join(name + ".png"))
	return image

## The strongest difference from the plain background, and the most colour, around a pixel.
func marks(image: Image, at: Vector2, plain: Color) -> Vector2:
	var most := Vector2.ZERO
	for y in range(-14, 15):
		for x in range(-14, 15):
			var c := image.get_pixelv(Vector2i(at) + Vector2i(x, y))
			most.x = maxf(most.x, absf(c.get_luminance() - plain.get_luminance()))
			most.y = maxf(most.y, maxf(c.r, maxf(c.g, c.b)) - minf(c.r, minf(c.g, c.b)))
	return most

func run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/head-dot")
	DirAccess.make_dir_recursive_absolute(output)
	viewport = SubViewport.new(); viewport.size = Vector2i(900, 480); viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS; viewport.msaa_3d = Viewport.MSAA_4X; root.add_child(viewport)
	var camera := Camera3D.new(); camera.fov = 25; viewport.add_child(camera)
	var screen := MeshInstance3D.new(); screen.mesh = QuadMesh.new(); screen.mesh.size = Vector2(6, 4); screen.position.z = -2.0
	var paper := StandardMaterial3D.new(); paper.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; paper.render_priority = -10
	screen.material_override = paper; viewport.add_child(screen)
	for sample in [["dark", Color(0.065, 0.075, 0.095)], ["grey", Color(0.5, 0.5, 0.5)], ["light", Color(0.96, 0.96, 0.96)]]:
		paper.albedo_color = sample[1]
		# Left half: a menu's dots. Right half: the dots over a picture.
		var menu := Menu.new(); viewport.add_child(menu); menu.position.z = -1.99; menu.set_process(false); menu.visible = true
		for node in menu.get_children(): if node is Node3D: node.visible = false
		var spots := {}
		for item in [["right_hand", false, -0.42], ["right", true, -0.18]]:
			var hand: String = item[0]
			menu.head_pointers[hand] = item[1]
			var spot := Vector3(item[2], 0, -1.99)
			menu._draw_pointer(hand, Vector3(item[2], -0.1, -1), spot, true, true)
			spots["menu_head" if item[1] else "menu_controller"] = spot
		check(menu._pointers.right_hand.line.visible and not menu._pointers.right_hand.rim.visible, "A controller keeps its beam and dot")
		var feedbacks := []
		for item in [["idle", false, 0.18], ["pressed", true, 0.42]]:
			var feedback := Feedback.new(); viewport.add_child(feedback); feedbacks.append(feedback)
			feedback.beamless["right_hand"] = true; feedback.wake("right_hand")
			var spot := Vector3(item[2], 0, -2.0)
			feedback.update_hand("right_hand", Transform3D.IDENTITY, [Vector3.ZERO, spot.normalized()], spot, item[1], false, 0.01)
			spots["world_" + item[0]] = spot
		var image := await shot(sample[0])
		var plain := image.get_pixel(450, 40)
		for key in spots:
			if key == "menu_controller": continue
			var most := marks(image, camera.unproject_position(spots[key]), plain)
			check(most.x > 0.1, "%s is findable on %s: %.2f" % [key, sample[0], most.x])
			check(most.y < 0.08, "%s has no colour on %s: %.2f" % [key, sample[0], most.y])
		check(marks(image, camera.unproject_position(spots.menu_controller), plain).y > 0.3, "The controller's dot keeps its colour on " + sample[0])
		# A real hand taking over gets its own look back.
		menu.head_pointers["right"] = false
		menu._draw_pointer("right", Vector3(0, -0.1, -1), spots.menu_head, true, true)
		var back: Dictionary = menu._pointers.right
		check(not back.rim.visible and back.dot.scale == Vector3.ONE and back.material.albedo_color == back.color, "A controller taking over restores its dot")
		for feedback in feedbacks: feedback.free()
		menu.free()
	check(HeadDot.SCALE < 1.0, "The head's dot is the smaller one")
	for failure in failures: push_error(failure)
	print("Head dot render: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
