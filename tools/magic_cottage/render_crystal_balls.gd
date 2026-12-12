extends SceneTree
## Render the shared crystal balls at known scale, with fixed destinations for repeatable comparisons.
## Args: <absolute output directory>
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
var out: String
var camera: Camera3D
var viewport: SubViewport
var workshop: Workshop
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func shot(label: String, eye: Vector3, at: Vector3, angle: float) -> void:
	camera.global_position = workshop.room.to_global(eye)
	camera.look_at(workshop.room.to_global(at))
	camera.fov = angle
	for i in 3: await process_frame
	await RenderingServer.frame_post_draw
	var result := viewport.get_texture().get_image().save_png(out.path_join(label + ".png"))
	check(result == OK,"Could not save " + label)

func check_stands() -> void:
	for glass: MeshInstance3D in [workshop.ball,workshop.home_ball]:
		var stand: Array = glass.get_meta("stand")
		var stem: MeshInstance3D = stand[0]
		var top := stem.position.y+stem.scale.y*.5
		var radius: float = glass.mesh.radius
		check(top > glass.position.y-1.82*radius and top < glass.position.y-1.50*radius,"Stem engages collar")
		check(is_zero_approx(stem.position.y-stem.scale.y*.5),"Stem reaches floor")
		for part in stand+glass.get_children():
			check(part.is_visible_in_tree()==glass.is_visible_in_tree(),"All fittings follow crystal")
			var bounds: AABB = part.transform * part.get_aabb()
			check(maxf(bounds.size.x,bounds.size.z)<=2.*radius,"Stand inside glass footprint")

func run() -> void:
	out = OS.get_cmdline_user_args()[0]
	DirAccess.make_dir_recursive_absolute(out)
	viewport = SubViewport.new()
	viewport.size = Vector2i(960,880)
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	camera = Camera3D.new()
	viewport.add_child(camera)
	workshop = Workshop.new()
	workshop.archive.directory = out
	viewport.add_child(workshop)
	var pose := Transform3D(Basis.IDENTITY, Workshop.SEAT)
	workshop.align_to(pose)
	workshop.tick(.01, workshop.archive.last_ms, pose)
	check_stands()
	workshop.ball.material_override.set_shader_parameter("scene",load("res://environments/magic_cottage/skins/snow_cabin/preview.jpg"))
	await shot("attic",Workshop.SEAT,Vector3(1.66,.63,1.15),42.)
	await shot("glass",Vector3(.9,1.12,1.46),Vector3(1.66,.91,1.15),39.)
	workshop.set_hover("left_hand","Ball")
	workshop.set_hover("right_hand","Ball")
	workshop.set_hover("left_hand","")
	check(workshop.ball.material_override.get_shader_parameter("focused"),"One wand remains on the glass")
	await shot("hover",Vector3(.9,1.12,1.46),Vector3(1.66,.91,1.15),39.)
	workshop.set_hover("right_hand","")
	check(not workshop.ball.material_override.get_shader_parameter("focused"),"Last wand left the glass")
	workshop.set_style("tea_house")
	check_stands()
	workshop.ball.material_override.set_shader_parameter("scene",load("res://environments/magic_cottage/skins/starship/preview.jpg"))
	await shot("skin",Workshop.SEAT,Vector3(1.66,.63,1.15),42.)
	await shot("pair",Vector3(.87,.95,1.46),Vector3(1.57,.84,1.1),54.)
	workshop.set_seat_lift(.6,true)
	check_stands()
	await shot("lift",Workshop.SEAT+Vector3.UP*.6,Vector3(1.66,.96,1.15),57.)
	workshop.film_pose.origin.z = Workshop.SEAT.z-.75
	workshop.set_film(true)
	check(not workshop.ball.visible and not workshop.home_ball.visible,"Both crystals clear a nearby film")
	check_stands()
	workshop.set_film(false)
	check_stands()
	viewport.queue_free()
	await process_frame
	print("CRYSTAL BALLS failures ",failures)
	quit(1 if failures else 0)
