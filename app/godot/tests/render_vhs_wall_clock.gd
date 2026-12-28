extends "res://tests/render_cinema_player.gd"
## Isolated room and real imported surfaces; no video, menu or decorations.
const Host := preload("res://scripts/environments/cinema_environment.gd")
const Clock := preload("res://scripts/environments/vhs_wall_clock.gd")
var fixed := {"hour": 3, "minute": 30, "second": 45}

func _run() -> void:
	output = ProjectSettings.globalize_path("res://../../build/output/cinema-clock")
	DirAccess.make_dir_recursive_absolute(output)
	if DisplayServer.get_name() == "headless": quit(2); return
	viewport = SubViewport.new()
	viewport.size = Vector2i(1280, 800)
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var rig := Node3D.new()
	var camera := Camera3D.new()
	viewport.add_child(rig)
	rig.add_child(camera)
	camera.position.y = 1.2
	var room := Host.new()
	viewport.add_child(room)
	room.configure(rig, camera)
	room.hall_id = room.Halls.VHS
	room.select(true)
	var limit := Time.get_ticks_msec() + 30000
	while room.loading and Time.get_ticks_msec() < limit: await process_frame
	check(room.active and room.hall_id == room.Halls.VHS, "Load real VHS room")
	if not failures.is_empty(): await _finish(); return
	var clock := room._model.get_node_or_null("WallClock") as Clock
	check(clock != null and not clock.is_stopped(), "Clock starts on arrival")
	if not clock: await _finish(); return
	var props := room._model.get_node("Seats_Props") as MeshInstance3D
	var mat := props.get_active_material(0) as ShaderMaterial
	check(props.mesh.get_surface_count() == 2 and mat.shader == room.Description.NEAR_PROP_SHADER, "Props and furniture are one surface each")
	# Everything here is within arm's reach, so it carries what the big halls spend on their near chairs.
	check(room.decor_base_triangles <= 98000, "Lounge triangles", room.decor_base_triangles)
	room.set_lighting("on", false)
	await _shot("A01")
	var draws := viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME)
	check(draws > 0 and draws <= 20, "A01 draws: the original 19 and the near armchair's own shader", draws)
	var first: Vector2 = mat.get_shader_parameter("second_hand")
	check(room.set_interaction("move"), "Stand up")
	await create_timer(1.2).timeout
	check(not first.is_equal_approx(mat.get_shader_parameter("second_hand")), "Real tick while standing without playback")
	camera.global_transform = Transform3D(Basis.IDENTITY, Vector3(0,2.083,.2))
	camera.fov = 30
	await _shot("live")
	clock.clock_provider = func(): return fixed
	clock.sync()
	check(_near(mat, "hour_hand", 105.375) and _near(mat, "minute_hand", 184.5) and _near(mat, "second_hand", 270), "03:30:45 angles")
	var image := await _shot("03-30-45")
	for point in [Vector3(.072,2.063,-.830), Vector3(-.009,1.973,-.82), Vector3(-.118,2.083,-.814)]:
		var sample := image.get_pixelv(Vector2i(camera.unproject_position(point)))
		check(sample.g < .33, "Rendered hand at " + str(point), sample)
	room.set_presented(false)
	check(clock.is_stopped(), "Stop while hidden")
	fixed = {"hour":23, "minute":59, "second":59}
	room.set_presented(true)
	check(not clock.is_stopped() and _near(mat,"second_hand",354), "Show resyncs immediately")
	fixed = {"hour":0, "minute":0, "second":0}
	clock.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	check(_near(mat,"hour_hand",0) and _near(mat,"minute_hand",0) and _near(mat,"second_hand",0), "Midnight on resume")
	fixed = {"hour":16, "minute":0, "second":15}
	clock.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(_near(mat,"hour_hand",120.125) and _near(mat,"second_hand",90), "Recheck local time on focus")
	room._release_hall()
	check(not is_instance_valid(clock), "No timer left after unloading")
	await _finish()

func _near(mat: ShaderMaterial, key: String, degrees: float) -> bool:
	var axis: Vector2 = mat.get_shader_parameter(key)
	return axis.distance_to(Vector2(sin(deg_to_rad(degrees)),cos(deg_to_rad(degrees)))) < .00001
