extends SceneTree
## Matched seat, lighting and outdoor clock for both revisions. Use --reel for a
## 30 fps sequence. The fixed test card is the same one used by review_motion.gd.
const Workshop = preload("res://environments/magic_cottage/workshop.gd")
const Film = preload("res://environments/magic_cottage/film_screen.gd")
const FPS := 30
var room := Workshop.new()
var view := SubViewport.new()
var eye := Camera3D.new()
var panel: MeshInstance3D
var out := ""
var failed := false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not args[0].is_absolute_path() or DisplayServer.get_name()=="headless":
		quit(2)
		return
	out = args[0]
	DirAccess.make_dir_recursive_absolute(out)
	var reel := "--reel" in args
	Engine.time_scale = 0.
	seed(31)
	view.size = Vector2i(1280,720) if reel else Vector2i(1600,900)
	view.msaa_3d = Viewport.MSAA_4X
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(eye)
	eye.position = Film.SEAT
	room.archive.directory = out.path_join("journal")
	room.high_quality = "--low" not in args
	room.scene_settings = ConfigFile.new()
	room.scene_settings.set_value("magic_cottage","deep_sea_weather","clear")
	view.add_child(room)
	room.set_style("deep_sea")
	var kit: String = get_script().resource_path.get_base_dir().path_join("concepts")
	panel = load(kit.path_join("render.gd")).screen(load(kit.path_join("room_kit.gd")).new())
	view.add_child(panel)
	room.film_pose = Film.HOME
	room.film_size = Vector2(4.5,2.55)
	panel.visible = false
	eye.look_at(Film.HOME.origin)
	for i in 4: await RenderingServer.frame_post_draw
	if "--near" in args:
		await near_shots(reel)
		view.queue_free()
		await process_frame
		quit(1 if failed else 0)
		return
	if "--probe" in args:
		await bake_probe()
		view.queue_free()
		await process_frame
		quit(1 if failed else 0)
		return
	var count := 0
	for shot in ["canyon","visit","deck","film"]:
		var filming: bool = shot=="film"
		panel.visible = filming
		room.set_film(filming)
		room.fade_lights(.25 if filming else 1.,2.)
		room.vista.quiet()
		room.vista.next_visit = 1000.
		if filming:
			room.tick(2.,0,null)
			room.vista.screen_light([Color("ebaca1"), Color("f4c495"), Color("788fdb")],2.)
		if shot=="visit":
			room.vista.start_visit(0)
			room.vista.seconds = 8.5
		var frames := (180 if filming else 120) if reel else 1
		for j in frames:
			var t := float(j)/FPS if reel else (2.8 if filming else 2.)
			var progress := t/(6. if filming else 4.)
			var sweep := smoothstep(0.,1.,progress)-.5
			eye.position = Film.SEAT
			var yaw := .0
			var pitch := .0
			eye.fov = 66.
			match shot:
				"canyon":
					pitch = 17.+7.*sweep
					yaw = 21.*sweep
				"visit":
					pitch = 26.+18.*sweep
					yaw = 16.*sweep
					eye.fov = 62.
					room.vista.seconds = 8.5 + t - 1./FPS
				"deck":
					pitch = -12.+12.*sweep
					yaw = 33.+19.*sweep
					eye.position.x += sweep*.24
					eye.fov = 58.
				"film":
					pitch = 12.
					yaw = 0.
					eye.fov = 65.
			eye.rotation = Vector3(deg_to_rad(pitch),-deg_to_rad(yaw),0.)
			var speed := .558 if filming else 1.
			room.outdoor_time = (t-1./FPS)*speed
			room.tick(1./FPS,0,null)
			await save_frame(("%05d" % count) if reel else shot)
			count += 1
		print("DEEP SEA ",shot," ",count)
	if not reel:
		for pose in [["roof",72.,0.],["side",8.,-82.],["aft",15.,167.]]:
			room.set_film(false)
			panel.visible = false
			room.fade_lights(1.,2.)
			eye.rotation = Vector3(deg_to_rad(pose[1]),deg_to_rad(pose[2]),0.)
			room.tick(1.6,0,null)
			await save_frame(pose[0])
	view.queue_free()
	await process_frame
	quit(1 if failed else 0)

## Close-range comparisons. Same eye path in the original and rebuilt room.
func near_shots(reel: bool) -> void:
	var count := 0
	for item in [
		["bow",0.,-5.,69.,12.,4.],
		["port",-48.,-12.,44.,-16.,5.],
		["rose",2.,-34.,56.,28.,4.],
		["starboard",46.,-14.,44.,17.,5.],
		["reef",63.,6.,40.,23.,4.],
		["film",0.,3.,66.,0.,3.],
		["sill",-26.,-4.,35.,0.,0.],
		["books",-48.,-10.,26.,0.,0.],
		["dial",46.,-13.,27.,0.,0.],
		["side",-77.,1.,46.,0.,0.],
		["floor",-52.,-25.,46.,0.,0.]]:
		var shot: String = item[0]
		var duration: float = item[5]
		if reel and duration==0.: continue
		var film := shot=="film"
		panel.visible = film
		room.set_film(film)
		room.fade_lights(.25 if film else 1.,2.)
		room.vista.quiet()
		room.vista.next_visit = 1000.
		room.tick(2.,0,null)
		if film: room.vista.screen_light([Color("ebaca1"),Color("f4c495"),Color("788fdb")],2.)
		eye.fov = item[3]
		var frames := roundi(duration*FPS) if reel else 1
		for j in frames:
			var t := float(j)/FPS if reel else duration*.5
			var u := smoothstep(0.,1.,t/duration)-.5 if duration else 0.
			var yaw := float(item[1])+float(item[4])*u
			eye.rotation = Vector3(deg_to_rad(float(item[2])+3.*u),-deg_to_rad(yaw),0.)
			eye.position = Film.SEAT + eye.basis.x*u*.27
			room.outdoor_time = 1.8 + (t-1./FPS)*(.558 if film else 1.)
			room.tick(1./FPS,0,null)
			await save_frame(("%05d" % count) if reel else shot)
			count += 1
		print("NEAR ",shot," ",count)

func save_frame(label: String) -> void:
	await RenderingServer.frame_post_draw
	var image := view.get_texture().get_image()
	if image.save_jpg(out.path_join(label+".jpg"),.97)!=OK:
		failed = true
		push_error(label)

## A single, octahedrally encoded environment map. No runtime capture,
## moving animals, interface, recursive reflections or screen content.
func bake_probe() -> void:
	const SIZE := 512
	view.size = Vector2i(320,320)
	eye.position = Vector3(0,1.26,.22)
	eye.fov = 90.
	room.vista.quiet()
	room.tick(.0,0,null)
	for glass in [room.ball,room.home_ball]:
		if glass: glass.visible = false
	for item in room.models.get_children():
		if not item is MeshInstance3D or not item.mesh: continue
		if item.name in [&"PortDesk",&"StarboardDesk"]:
			item.visible = false
			continue
		for s in item.mesh.get_surface_count():
			var source: Material = item.mesh.surface_get_material(s)
			if not source: continue
			if source.resource_name in ["sheen","floor"]:
				item.set_surface_override_material(s,source)
			if source.resource_name=="landscape_motion":
				var hidden := ShaderMaterial.new()
				hidden.shader = Shader.new()
				hidden.shader.code = "shader_type spatial; void vertex(){VERTEX = vec3(0.);}"
				item.set_surface_override_material(s,hidden)
	var faces: Array[Image] = []
	var axes: Array[Basis] = []
	for dir in [Vector3.RIGHT,Vector3.LEFT,Vector3.UP,Vector3.DOWN,Vector3.BACK,Vector3.FORWARD]:
		eye.basis = Basis.looking_at(dir,Vector3.BACK if absf(dir.y)>.9 else Vector3.UP)
		await RenderingServer.frame_post_draw
		axes.append(eye.basis.transposed())
		faces.append(view.get_texture().get_image())
	var atlas := Image.create_empty(SIZE,SIZE,false,Image.FORMAT_RGB8)
	for y in SIZE:
		for x in SIZE:
			var v := (Vector2(x,y)+Vector2(.5,.5))*(2./SIZE)-Vector2.ONE
			var p := Vector3(v.x,1.-absf(v.x)-absf(v.y),v.y)
			if p.y<0.:
				p.x = (1.-absf(v.y))*signf(v.x)
				p.z = (1.-absf(v.x))*signf(v.y)
			var axis := p.abs().max_axis_index()
			var face := axis*2+int(p[axis]<0.)
			var dir := axes[face]*p
			var pixel := (Vector2(dir.x,-dir.y)/(-dir.z)+Vector2.ONE)*160.
			atlas.set_pixel(x,y,faces[face].get_pixel(clampi(int(pixel.x),0,319),clampi(int(pixel.y),0,319)))
	failed = atlas.save_png("res://environments/magic_cottage/vistas/deep_sea/room.png")!=OK
