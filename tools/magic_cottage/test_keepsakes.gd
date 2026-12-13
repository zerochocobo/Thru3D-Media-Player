extends SceneTree
## Run headless from app/godot, or pass -- <absolute build subdirectory>
## with the GL renderer to save close-ups looking left from the seated eye.
const Props := preload("res://environments/magic_cottage/keepsakes/keepsakes.gd")
const Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
const EYE := Vector3(0,1.15,1.82)
const ORIGINS := [EYE,Vector3(-.24,.93,1.58),Vector3(.24,.93,1.58)]
var errors := 0
var checks := 0
var view := SubViewport.new()
var cam: Camera3D
var sheet: Image
var out := ""

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, detail: String) -> void:
	checks += 1
	if ok: return
	errors += 1
	push_error(detail)

func hit(targets: Dictionary, ray: Array) -> String:
	var best := INF
	var found := ""
	for id in targets:
		var sphere: Array = targets[id]
		var v := Vector3(sphere[0])-Vector3(ray[0])
		var d := v.dot(ray[1])
		var radius: float = sphere[1]
		var miss := (v-Vector3(ray[1])*d).length()
		if d <= 0. or miss>radius: continue
		var near := d-sqrt(maxf(0.,radius*radius-miss*miss))
		if near < best:
			best = near
			found = id
	return found

func inspect(k: Props) -> void:
	var mesh := k.item.mesh
	check(mesh.get_surface_count()==1,k.style+" draw count")
	var data := mesh.surface_get_arrays(0)
	var xyz: PackedVector3Array = data[Mesh.ARRAY_VERTEX]
	var tags: PackedVector2Array = data[Mesh.ARRAY_TEX_UV]
	var n: int = mesh.surface_get_array_index_len(0)/3
	print(k.style,"  ",xyz.size()," vertices / ",n," tris / ",k.targets.keys())
	check(n<8000,k.style+" mesh budget")
	var low := Vector3.ONE*100.
	var high := -low
	var valid := true
	for i in xyz.size():
		if tags[i].x>=16.:
			if k.style!="scholar_studio" or tags[i].x>=64.: valid=false
			continue
		var slot := int(tags[i].x)*4
		if slot<0 or slot+3>=k.poses.size() or tags[i].y>3: valid = false; break
		var q := Vector4(xyz[i].x,xyz[i].y,xyz[i].z,1.)
		var p := Props.TRAY*Vector3(k.poses[slot].dot(q),k.poses[slot+1].dot(q),k.poses[slot+2].dot(q))
		if not p.is_finite() or p.distance_to(EYE)<.30: valid = false; break
		low = low.min(p)
		high = high.max(p)
	check(valid,k.style+" invalid palette, vertices or head clearance")
	check(low.z>1.22 and high.x<-.29 and high.y<1.16,k.style+" resting bounds "+str(low)+" to "+str(high))

func exercise(k: Props) -> void:
	var names := k.targets.keys()
	check(names.size()>0,k.style+" targets")
	var messages := []
	k.action.connect(func(key: String, p: Vector3): messages.append([key,p]))
	var shared := k.targets.duplicate()
	shared.merge({"Plant":[Vector3(4.05,1.523,-3.64),.31],"Jug":[Vector3(4.,1.346,-3.071),.24],
		"Home":[Vector3(1.48,.72,1.06),.125],"Ball":[Vector3(1.66,1.,1.15),.19]})
	for id in shared:
		var center: Vector3 = shared[id][0]
		for origin: Vector3 in ORIGINS:
			check(hit(shared,[origin,(center-origin).normalized()])==id,k.style+" cannot select "+id+" from "+str(origin))
		if not names.has(id): continue
		check(id.begins_with("Keep"),k.style+" target namespace")
		var ray := [EYE,(center-EYE).normalized()]
		k.hover(id,true)
		check(k.focus.length()>0.,k.style+" focus on")
		k.hover(id,false)
		check(k.focus.is_zero_approx(),k.style+" focus off")
		var initial := k.poses.duplicate()
		var count := messages.size()
		check(k.press("left_hand",id,ray),k.style+" press")
		check(not k.press("right_hand",id,ray),k.style+" double press")
		check(count<messages.size() and messages.back()[1].is_finite(),k.style+" action signal")
		var changed := false
		for i in 30:
			k.aim("left_hand",[EYE,(center+Vector3(.009,.004,.002)*i-EYE).normalized()],.02)
			k.tick(.02)
			if initial!=k.poses: changed = true
		check(changed,k.style+" no animation on "+id)
		if id=="KeepInk": check(k.freehand and k.ink_count>0,k.style+" freehand strokes")
		k.release("left_hand",ray)
		for i in 100: k.tick(.025)
		for row in k.poses: check(row.is_finite(),k.style+" invalid pose")
		check(k.press("right_hand",id,ray),k.style+" repeat")
		k.release("right_hand",[])
		check(k.hand=="" and k.held=="",k.style+" cancellation")
		if id=="KeepRecord": check(messages.back()[0]=="stop_record",k.style+" stop music")
	check(not k.press("left_hand","KeepMissing",[]),k.style+" unknown target")
	k.light(Vector3(.23,.24,.25))
	check(k.paint.get_shader_parameter("room_light").is_equal_approx(Vector3(.23,.24,.25)),k.style+" brightness")

func contact(body: Node3D, k: Props) -> void:
	var seat := body.get_node("Settle") as MeshInstance3D
	var faces := seat.mesh.get_faces()
	var base_height := k.item.mesh.get_aabb().position.y+Props.TRAY.origin.y
	for z: float in [-.061,.061]:
		var pos := seat.transform.affine_inverse()*Props.TRAY*Vector3(-.119,0,z)
		var top := 0.
		for i in range(0,faces.size(),3):
			var hit_pos = Geometry3D.ray_intersects_triangle(pos,Vector3.DOWN,faces[i],faces[i+1],faces[i+2])
			if hit_pos!=null: top = maxf(top,(seat.transform*Vector3(hit_pos)).y)
		check(top>base_height-.007, k.style+" detached tray "+str(base_height)+" over "+str(top))

func preview(id: String, k: Props, index: int) -> void:
	var body: Node3D = load("res://environments/magic_cottage/skins/%s/room.res"%id).instantiate()
	view.add_child(body)
	contact(body,k)
	var target := Props.TRAY*Vector3(0,.113,0)
	cam.look_at(target)
	cam.fov = 42.
	cam.look_at(target+Vector3.UP*.051)

	for stage in 2:
		if stage:
			var key: String = k.targets.keys()[0]
			var center: Vector3 = k.targets[key][0]
			k.press("left_hand",key,[EYE,(center-EYE).normalized()])
			for i in 31: k.tick(.02)
			if id=="starship": cam.look_at(target+Vector3.UP*.181); cam.fov=58.
			if id=="tree_house": cam.look_at(target+Vector3.UP*.158); cam.fov=56.
			if id=="scholar_studio":
				for i in 14:
					var p := Props.TRAY*Vector3(-.15+.01*i,.01,-.068+.046*sin(i*.81))
					k.aim("left_hand",[EYE,(p-EYE).normalized()],.02)
					k.tick(.02)
		await process_frame
		await RenderingServer.frame_post_draw
		var picture := view.get_texture().get_image()
		check(picture.save_jpg(out.path_join(id+("-active.jpg" if stage else ".jpg")),.95)==OK,id+" preview write")
		if not stage:
			picture.convert(Image.FORMAT_RGB8)
			picture.resize(480,300,Image.INTERPOLATE_LANCZOS)
			sheet.blit_rect(picture,Rect2i(0,0,480,300),Vector2i(482*(index%3),302*(index/3)))
	cam.fov = 68.
	cam.look_at(target-Vector3.UP*.144)
	await process_frame
	await RenderingServer.frame_post_draw
	view.get_texture().get_image().save_jpg(out.path_join(id+"-feet.jpg"),.95)
	body.free()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	view.own_world_3d = true
	view.size = Vector2i(960,600)
	root.add_child(view)
	if not args.is_empty():
		out = args[0].replace("\\","/")
		if not out.is_absolute_path() or not "/build/" in out.simplify_path() or DisplayServer.get_name()=="headless":
			push_error("Preview requires a desktop renderer and an absolute build subdirectory.")
			quit(1)
			return
		DirAccess.make_dir_recursive_absolute(out)
		view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		view.msaa_3d = Viewport.MSAA_4X
		cam = Camera3D.new()
		view.add_child(cam)
		cam.position = EYE
		sheet = Image.create(1446,1208,false,Image.FORMAT_RGB8)
	var index := 0
	for id in Skins.SKINS:
		for high in [false,true]:
			var k := Props.new()
			view.add_child(k)
			k.setup(id,high)
			inspect(k)
			if high and out!="": await preview(id,k,index)
			else: exercise(k)
			k.free()
		index += 1
	if out!="": check(sheet.save_jpg(out.path_join("sheet.jpg"),.96)==OK,"contact sheet")
	print("Keepsakes: ",checks," checks, ",errors," failures")
	quit(1 if errors else 0)
