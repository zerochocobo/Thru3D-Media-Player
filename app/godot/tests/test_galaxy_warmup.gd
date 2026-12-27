extends SceneTree
## Draw the real batches in GL. An ordinary movie can open or close while
## the first-use veil is showing a normally hidden material for one frame.
const Concert := preload("res://scripts/environments/galaxy_concert/concert.gd")
const Warm := preload("res://scripts/shader_warmup.gd")

var checks := 0
var failures: Array[String] = []
var warm := Warm.new()
var rig := Node3D.new()
var eye := Camera3D.new()

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func prepared(low: bool) -> Node3D:
	var host := Concert.new()
	root.add_child(host)
	host.low_end = low
	host.configure(rig,eye)
	host.prepare()
	var deadline := Time.get_ticks_msec()+60000
	while host.loading and Time.get_ticks_msec()<deadline: await process_frame
	check(host.is_ready and not host.active,"prepared while hidden")
	return host

func enter(host: Node3D) -> void:
	host.select(true)
	host.set_presented(true)
	check(host.active,"the seat is applied")

func exercise(low: bool) -> void:
	warm.forget_all()
	var host := await prepared(low)
	if not host.is_ready: return
	var scene: Node3D = host._model
	check(Warm.covering(scene) and not scene.visible,"no early draw")
	if not Warm.covering(scene): return
	var session: Dictionary = warm._sessions.back()
	var held: Dictionary = session.saved.duplicate(true)
	var stage: Node3D = scene.stage
	var face: MeshInstance3D = scene.screens.get_child(0)
	var poster: MeshInstance3D = stage.get_node("MainPoster")
	var players: MeshInstance3D = stage.get_node("Performers")
	var stick: MeshInstance3D = host.sticks.get_child(1)
	var materials := {}
	var closed := false
	var opened := false
	for item: GeometryInstance3D in held:
		check(item.layers==0,"held until covered "+str(item.name))
	check(held.has(stick) and held.has(poster) and held.has(face),"covers hands and stage")
	enter(host)
	# Stand-ins for the two live picture meshes. The actual movie and
	# OpenXR leases are exercised separately in test_galaxy_screens.
	for wing: MeshInstance3D in scene.screens.get_children():
		wing.mesh = QuadMesh.new()
	scene.film(null,true)
	var deadline := Time.get_ticks_msec()+60000
	while Warm.covering(scene) and Time.get_ticks_msec()<deadline:
		await RenderingServer.frame_post_draw
		var items: Array = warm._step.get("items",[])
		for item in items:
			for mat in Warm._materials(item):
				if mat is ShaderMaterial: materials[mat.shader.resource_path.get_file()] = true
		# Force transitions in the exact frame whose old visibility would
		# otherwise be restored by the next shader step.
		if not low and poster in items and not closed:
			scene.film(null,false)
			closed = true
		if low and face in items and not opened:
			scene.screens._present(StandardMaterial3D.new())
			opened = true
	for i in 3: await RenderingServer.frame_post_draw
	check(not Warm.covering(scene) and not host._warming and warm.warmed(Concert.ID),"finishes")
	check(opened==low and closed!=low,"transition occurred")
	for item: GeometryInstance3D in held:
		var before: Dictionary = held[item]
		check(item.layers==before.layers and item.cast_shadow==before.shadow and
				is_equal_approx(item.extra_cull_margin,before.margin) and
				is_equal_approx(item.visibility_range_end,before.range_end) and
				is_equal_approx(item.visibility_range_begin,before.range_begin),"restores "+str(item.name))
	check(stick.visible==false and not host.sticks.get_child(0).visible,"no phantom hands")
	check(face.visible==low and scene.screens.get_child(1).visible==low,"both picture surfaces")
	check(poster.visible!=low and players.visible!=low and stage.get_node("WingPosters").visible!=low,
			"posters and performers agree with the final film state")
	check(stage.get_node("Spots").visible!=low,"overhead lamps follow tier")
	for label in ["Cascade","Crown","Meteors"]:
		var item := scene.cosmos.find_child(label,true,false) as MeshInstance3D
		check(item!=null and item.visible!=low,"tier restored "+label)
	for shader in ["venue.gdshader","wave.gdshader","panel.gdshader","performers.gdshader",
			"tube.gdshader","tube_glow.gdshader"]:
		check(materials.has(shader),"warm draw for "+shader)
	host.set_presented(false)
	host.set_presented(true)
	check(not Warm.covering(scene),"tracking resumes without another veil")
	print("CONCERT_WARM low=",low," groups=",session.order.size()," materials=",materials.size())
	host.select(false)
	host.free()
	# Return to the same scene on the same device.
	host = await prepared(low)
	if host.is_ready:
		enter(host)
		check(not host._warming and not Warm.covering(host._model),"cached on next visit")
	host.select(false)
	host.free()

func _run() -> void:
	root.add_child(rig)
	rig.add_child(eye)
	eye.position = Vector3.UP*1.6
	root.add_child(warm)
	warm.setup(eye,ConfigFile.new(),"")
	warm.probe = true
	var first := await prepared(false)
	if first.is_ready:
		enter(first)
		var deadline := Time.get_ticks_msec()+60000
		while warm._step.is_empty() and Time.get_ticks_msec()<deadline:
			await RenderingServer.frame_post_draw
		check(not warm._step.is_empty(),"entered a real step")
		first.select(false)
		for i in 3: await RenderingServer.frame_post_draw
		check(warm._sessions.is_empty() and not warm.warmed(Concert.ID),"exit mid-step does not poison cache")
	first.free()
	await exercise(false)
	await exercise(true)
	warm.free()
	rig.free()
	print("Concert warm checks=",checks," failures=",failures.size()," ",failures)
	quit(0 if failures.is_empty() else 1)
