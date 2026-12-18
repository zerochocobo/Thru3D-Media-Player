extends SceneTree
## Desktop paired-eye checks for the production workshop and cylinder mesh.
## Pass an absolute build directory after --. No headset or video decoder.
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
const Surface := preload("res://scripts/media_surface.gd")
const Film := preload("res://environments/magic_cottage/film_screen.gd")
var view := SubViewport.new()
var eye := Camera3D.new()
var room := Workshop.new()
var panel := MeshInstance3D.new()
var errors := 0
var checks := 0
var out := ""

func _initialize() -> void:
	run.call_deferred()

func verify(ok: bool, label: String) -> void:
	checks += 1
	if ok: return
	errors += 1
	push_error(label)

func frame() -> Image:
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	return image

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not args[0].is_absolute_path() or DisplayServer.get_name()=="headless":
		quit(2)
		return
	out = args[0]
	DirAccess.make_dir_recursive_absolute(out)
	Engine.time_scale = 0.
	view.size = Vector2i(800,450)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(eye)
	view.add_child(panel)
	var paint := StandardMaterial3D.new()
	paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	paint.albedo_color = Color("e4af9a")
	panel.material_override = paint
	panel.visible = false
	room.archive.directory = out.path_join("journal")
	room.scene_settings = ConfigFile.new()
	view.add_child(room)
	for high in [false,true]:
		room.high_quality = high
		room.set_style("deep_sea")
		var v := room.vista
		var swim := v.ocean
		verify(swim.mesh==v.encounter.get_child(0).mesh,"one whale mesh")
		check_furniture()
		v.start_visit(0)
		v.seconds = 8.
		room.tick(.02,0,null)
		verify(v.encounter.visible and not swim.visible,"idle visit")
		await check_light(high)
		room.set_film(true)
		room.fade_lights(.25,2.)
		room.tick(2.,0,null)
		verify(swim.visible and not v.encounter.visible and v.seconds<0. and not v.audio._enabled,"silent swim")
		v.screen_enabled = false
		var t := room.outdoor_time
		room.tick(.5,0,null)
		verify(is_equal_approx(room.outdoor_time-t,.279),"no seek dependency")
		for n in 5:
			await check_panel(n,high)
		room.fade_lights(0.,2.)
		panel.visible = false
		var black := await frame()
		var peak := 0.
		for y in range(16,230,5):
			for x in range(80,720,5):
				peak = maxf(peak,black.get_pixel(x,y).v)
		verify(peak<.015,"blackout "+str(peak))
		room.set_film(false)
		room.fade_lights(1.,2.)
		room.set_seat_lift(0.,true)
		room.tick(.02,0,null)
		verify(not swim.visible and v.exterior.get_shader_parameter("panel_bounds")==Vector3.ZERO,"reset film")
		v.start_visit(0)
		room.tick(1.,0,null)
		verify(v.encounter.visible and not swim.visible,"visit restored")
		room.set_style("")
		await process_frame
	room.queue_free()
	view.queue_free()
	await process_frame
	print("DEEP SEA ",checks," checks, ",errors," failures")
	quit(1 if errors else 0)

func check_furniture() -> void:
	var shell: MeshInstance3D = room.models.get_node("Shell")
	var deck: ShaderMaterial
	for s in shell.mesh.get_surface_count():
		var mat := shell.get_active_material(s) as ShaderMaterial
		if not mat or not mat.shader.resource_path.ends_with("/deck.gdshader"): continue
		deck = mat
		var arrays := shell.mesh.surface_get_arrays(s)
		var exposure: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
		var albedo: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
		var diffuse := Vector2.ONE
		var points := shell.transform*(arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		var under := Vector2.ZERO
		var sun := 0.
		var shade := 1.
		for i in points.size():
			var p := points[i]
			if absf(p.x)<.7 and absf(p.z)<1.: sun = maxf(sun,exposure[i].x-exposure[i].y)
			if absf(p.x)>3.8: shade = minf(shade,exposure[i].x)
			var side := 0 if p.x<0. else 1
			under[side] = maxf(under[side],exposure[i].y)
			if exposure[i].y>.95: diffuse[side] = minf(diffuse[side],albedo[i].a)
		print("DECK fixed min ",shade," clear ",sun," desk shadows ",under)
		verify(shade<.5 and sun>.92 and under.x>.9 and under.y>.9,"separate deck and desk visibility")
		print("DECK diffuse attenuation ",diffuse)
		verify(diffuse.x<.65 and diffuse.y<.65,"desk-free deck diffuse bake")
	verify(deck!=null,"plank surface")
	var desks: Array[MeshInstance3D] = [room.models.get_node("PortDesk"),room.models.get_node("StarboardDesk")]
	for desk in desks:
		verify(desk.visible and desk.mesh.get_surface_count()==1 and desk.get_active_material(0)==room.room_shaders[&"ocean_brass"],"one surface "+desk.name)
		var triangles := desk.transform*desk.mesh.get_faces()
		for lift: float in [0.,.6]:
			for offset: Vector3 in [Vector3.ZERO,Vector3(0.,-.29,-.31)]:
				for id in ["Jug","Plant","Ball","Home"]:
					var destination: Vector3 = room.targets[id][0]
					if id in ["Ball","Home"]: destination.y += lift
					for hand: Vector3 in [Vector3(-.032,0,0),Vector3(.032,0,0),Vector3(-.22,-.22,-.26),Vector3(.22,-.22,-.26)]:
						var origin := Film.SEAT+hand+offset+Vector3.UP*lift
						var clear := true
						for i in range(0,triangles.size(),3):
							if Geometry3D.segment_intersects_triangle(origin,destination,triangles[i],triangles[i+1],triangles[i+2])!=null:
								clear = false
								break
						verify(clear,"%s cuts %s lift=%s offset=%s hand=%s"%[desk.name,id,lift,offset,hand])
	room.set_film(true)
	room.film_size = Vector2(4.5,2.55)
	room.set_film_curve(0.,0.)
	for s: float in [-1.,1.,0.]:
		room.film_pose = Transform3D(Basis(Vector3.UP,-s*.79),Vector3(s*3.6,1.5,-1.7)) if s else Film.HOME
		room.tick(0.,0,null)
		var expected := Vector2(0. if s<0 else 1.,0. if s>0 else 1.)
		verify(Vector2(float(desks[0].visible),float(desks[1].visible))==expected,"desk clearance "+str(s))
		verify(deck.get_shader_parameter("tables")==expected,"matching shadow "+str(s))
		if s>0.: verify(not room.ball.visible and not room.targets.has("Ball"),"glass and hit target withdrawn")
		if s==0.: verify(room.ball.visible and room.targets.has("Ball"),"glass and hit target restored")
	room.set_film(false)

func check_light(high: bool) -> void:
	# Freeze the camera, meshes and fish. Advance only the lighting on a
	# single material. This catches an unbound map even if the shot looks OK.
	room.align_to(Transform3D(Basis.IDENTITY,Film.SEAT))
	room.tick(0.,0,null)
	eye.global_position = Film.SEAT
	var body := room.vista.ocean.material_override as ShaderMaterial
	var deck: ShaderMaterial
	for mat in room.vista.receivers:
		if mat.shader.resource_path.ends_with("/deck.gdshader"): deck = mat
	verify(deck!=null,"deck receives illumination")
	if not deck: return
	for mat: ShaderMaterial in [body,deck,room.room_shaders[&"ocean_brass"]]:
		verify(mat.get_shader_parameter("focus_map")==room.vista.exterior.get_shader_parameter("focus_map"),"same focus")
		eye.rotation = Vector3(deg_to_rad(18. if mat==body else -14.),0.,0.)
		var t: float = mat.get_shader_parameter("scene_time")
		var a := await frame()
		mat.set_shader_parameter("scene_time",t+1.7)
		var b := await frame()
		mat.set_shader_parameter("scene_time",t)
		var changes := 0
		for y in range(0,450,2):
			for x in range(0,800,2):
				var difference := a.get_pixel(x,y)-b.get_pixel(x,y)
				if absf(difference.g)>.03: changes += 1
		var id := mat.shader.resource_path.get_file().get_basename()
		print(id," high=",high," light-only changes ",changes)
		verify(changes>10,id+" moving light")

func check_panel(n: int, high: bool) -> void:
	var size: Vector2 = [Vector2(4.5,2.55),Vector2(6.8,3.48),Vector2(4.8,2.5),Vector2(3.4,1.9),Vector2(3.4,1.9)][n]
	var radius: float = [0.,5.,3.9,0.,4.][n]
	var rotation := .31 if n==2 else .0
	var pose := Film.HOME
	if n>0: pose.origin = Vector3(0.,2.26,-4.15)
	if n==2: pose = Transform3D(Basis(Vector3.UP,-.24)*Basis(Vector3.FORWARD,.11),Vector3(1.,2.24,-3.65))
	if n>=3:
		var side := -1. if n==3 else 1.
		pose = Transform3D(Basis(Vector3.UP,-side*.79),Vector3(side*2.77,1.37,-.94))
	room.set_seat_lift(.6 if n in [1,2] else 0.,true)
	room.align_to(Transform3D(Basis(Vector3.UP,.28),Vector3(1.,1.47,-2.)))
	room.film_pose = pose
	room.film_size = size
	room.set_film_curve(radius,rotation)
	room.tick(.02,0,null)
	var body := room.vista.ocean.material_override as ShaderMaterial
	var inverse: Transform3D = body.get_shader_parameter("world_to_sea")
	verify((inverse*room.room.global_transform).is_equal_approx(Transform3D.IDENTITY),"light follows seat")
	if radius>0.:
		panel.mesh = Surface._cylinder(size,radius,48,rotation)
	else:
		var quad := QuadMesh.new()
		quad.size = size
		panel.mesh = quad
	panel.visible = true
	panel.global_transform = room.room.global_transform*pose
	for offset: float in [-.032,.032]:
		var label := ("hi" if high else "lo")+str(n)+("L" if offset<0. else "R")
		eye.global_transform = room.global_transform*Transform3D(Basis.IDENTITY,Film.SEAT+Vector3.RIGHT*offset)
		eye.look_at(panel.global_position+Vector3.UP*.72)
		if n>=3: eye.look_at(panel.global_position)
		room.visible = false
		var reference := await frame()
		room.visible = true
		var pixels := PackedVector2Array()
		for y in range(0,450,3):
			for x in range(0,800,3):
				if reference.get_pixel(x,y).r>.70: pixels.append(Vector2(x,y))
		verify(pixels.size()>1200,label+" screen visible")
		var blocked := 0
		for phase in [0.,3.,6.,9.,16.,32.,48.,62.]:
			room.outdoor_time = phase
			room.tick(0.,0,null)
			var image := await frame()
			if phase==3.: image.save_jpg(out.path_join(label+".jpg"),.96)
			for point in pixels:
				if image.get_pixelv(point)!=reference.get_pixelv(point): blocked += 1
		verify(blocked==0,label+" occlusion "+str(blocked))
		var water := room.vista.exterior
		var to_panel: Transform3D = water.get_shader_parameter("world_to_panel")
		var bounds: Vector3 = water.get_shader_parameter("panel_bounds")
		verify((to_panel*panel.global_transform).is_equal_approx(Transform3D.IDENTITY),label+" screen placement")
		verify(is_equal_approx(bounds.x,size.x*.5) and (bounds.z>0.)==(radius>0.),label+" curved bounds")
		print(label," samples ",pixels.size()*8," changed ",blocked)
