extends SceneTree
## Compare identical frames with just the extra batch toggled, from both eyes.
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
const Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
const Tray := preload("res://environments/magic_cottage/keepsakes/keepsakes.gd")
var view := SubViewport.new()
var eye := Camera3D.new()
var room := Workshop.new()
var out := ""
var errors := 0

func _initialize() -> void:
	run.call_deferred()
func verify(ok: bool, label: String) -> void:
	if not ok:
		errors += 1
		push_error(label)
func frame() -> Image:
	await RenderingServer.frame_post_draw
	var img := view.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	return img
func run() -> void:
	out = OS.get_cmdline_user_args()[0]
	room.archive.directory = out.path_join("journal")
	view.size = Vector2i(896,504)
	view.own_world_3d = true
	view.msaa_3d = Viewport.MSAA_2X
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	view.add_child(eye)
	view.add_child(room)
	var sheet := Image.create_empty(1152,216*11,false,Image.FORMAT_RGB8)
	var row := 0
	for id: String in Skins.SKINS:
		for high in [false,true]:
			room.high_quality = high
			room.set_style(id)
			room.set_film(false)
			var v := room.vista
			verify(v._choose_visit()==0 and not v.surprise.visible,id+" original first")
			for which in [1,2]:
				var extra := v.surprise
				v.start_visit(which)
				var name := extra.key
				var tris: int = extra.mesh.surface_get_array_index_len(0)/3 if extra.mesh else 0
				if name=="windows": verify(extra.mesh==null,"reuse the city")
				else: verify(tris<=3400 and tris>0 and extra.mesh.get_surface_count()==1,name+" batch")
				verify(v.encounter.visible==(name in ["calf","fawn","cone"]),name+" exclusive")
				v.start_visit(3-which)
				verify(name==extra.key,name+" cannot interrupt")
				for i in 81:
					extra.sample(extra.duration*i/80.,v.encounter,v.keepsakes)
					verify(extra.transform.is_finite() and extra.focus.is_finite() and extra.strength<=1.,name+" finite")
				v.quiet()
				v.start_visit(which)
				var phase: float = {"cone":.45,"petal":.81,"station":.54,"fireworks":.50,"windows":.70,"calf":.43}.get(name,.5)
				v.seconds = extra.duration*phase
				v.tick(.01,6.,1.,false)
				verify(extra.visible and v.seconds>0.,name+" active")
				if high:
					var target := Vector3(0,1.73,-5.)
					if name=="petal": target = Tray.TRAY.origin
					eye.position = Workshop.SEAT
					eye.fov = 34. if name=="petal" else 61.
					eye.look_at(target)
					var counts := []
					for side in [-1.,1.]:
						eye.position = Workshop.SEAT+eye.basis.x*(.032*side)
						if name=="windows": v._windows(Vector2.ZERO)
						extra.visible = false
						var before := await frame()
						extra.visible = true
						if name=="windows": v._windows(Vector2(v.seconds/extra.duration,extra.strength))
						var after := await frame()
						var changed := 0
						for y in range(0,504,2):
							for x in range(0,896,2):
								var diff := after.get_pixel(x,y)-before.get_pixel(x,y)
								if maxf(absf(diff.r),maxf(absf(diff.g),absf(diff.b)))>.027: changed += 1
						counts.append(changed)
						verify(changed>=5,name+" hidden from eye "+str(side))
						if side<0.:
							after.save_jpg(out.path_join(name+".jpg"),.95)
							after.resize(384,216,Image.INTERPOLATE_LANCZOS)
							sheet.blit_rect(after,Rect2i(0,0,384,216),Vector2i((which-1)*384,row*216))
					print(name," ",tris," tris ",counts)
				room.set_film(true)
				v.start_visit(1)
				v.tick(120.,7.,.32,true)
				verify(not extra.visible and not v.encounter.visible and v.seconds<0. and not v.audio._enabled,name+" film quiet")
				if name=="windows": verify(room.outdoor_motion.get_shader_parameter("offices")==Vector2.ZERO,"dark windows after visit")
				if name in ["shafts","resonance"]:
					for m in v.receivers: verify(is_zero_approx(m.get_shader_parameter("miracle")),"no event light in film")
				room.set_film(false)
			# Exercise the actual random scheduler separately from forced review
			# poses. Rain followed by a clearing is necessary for the rainbow.
			v.rng.seed = 51931
			var found := {}
			for i in 54:
				v.phase = Vector4(0,0,1,0)
				v.weather = .1
				if id=="scholar_studio": v._rain_memory = 100. if i%3==1 else 0.
				var pick := v._choose_visit()
				found[pick] = true
				v.start_visit(pick)
				v._finish_visit()
			verify(found.size()==3,id+" all events reachable")
			v._rain_memory = 0.
			v.weather = 1.
			v.phase = Vector4(0,1,0,0)
			if id in ["tree_house","snow_cabin","desert_tent","scholar_studio"]:
				for i in 18: verify(v._choose_visit()!=2,id+" time and weather gate")
			if high:
				for key in ["Jug","Planter"]:
					room.models.get_node(key).mesh = room.close_vessels[key]
				eye.position = Vector3(2.97,1.72,-3.36)
				eye.fov = 38.
				eye.look_at(Vector3(4.,1.38,-3.36))
				var props := await frame()
				props.save_jpg(out.path_join(id+"-vessels.jpg"),.94)
				props.resize(384,216,Image.INTERPOLATE_LANCZOS)
				sheet.blit_rect(props,Rect2i(0,0,384,216),Vector2i(768,row*216))
		row += 1
	sheet.save_jpg(out.path_join("sheet.jpg"),.95)
	view.queue_free()
	await process_frame
	print("SURPRISES failures ",errors)
	quit(int(errors>0))
