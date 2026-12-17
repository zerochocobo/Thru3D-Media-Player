extends SceneTree
## Run with -- --render to capture the six live and reloaded brushes, or
## -- --roundtrip after verify_canvas.py -- --effects to test Blender's GLB.
## -- --movie renders the same fixture into 128 frames at 24 fps.
## --render --pressure shows a light-to-full-to-light squeeze on each brush.
const Canvas := preload("res://scripts/toolbox/doodle_canvas.gd")
const Ink := Canvas.Ink
const Fx := Ink.Effects
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
const TINT := ["26e8bb","26e8bb","ffffff","ffffff","ab7aff","ff8536"]
var folder := ProjectSettings.globalize_path("res://../../build/output/doodle_check/canvas").simplify_path()
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(test: bool, label: String) -> void:
	checks += 1
	if not test:
		failures += 1
		push_error(label)

func _draw(c: Node3D, pressure := false) -> void:
	seed(67334)
	for j in 6:
		c.brush = Ink.BRUSHES[j]
		c.color = Color(TINT[j])
		c.diameter = .037 if j in [2,3] else .022
		if pressure: c.diameter = .012 if j == 5 else .025
		for i in range(81):
			var t := i/80.0
			var p := Vector3((t-.5)*.75,(2.5-j)*.115 + .018*sin(t*TAU*1.5),0)
			var width := .15 + .85*smoothstep(0,.55,t)*(1.0-smoothstep(.60,1.0,t)) if pressure else 1.0
			if i == 0: check(c.begin_stroke(p,width),"Begin "+c.brush)
			else: c.extend_stroke(p,width)
		c.end_stroke()

func _pressure(c: Canvas) -> void:
	for kind in Ink.BRUSHES:
		c.reset()
		c.brush = kind
		c.diameter = .025
		check(c.begin_stroke(Vector3.ZERO,.15), "Light dot "+kind)
		var tiny := c._tail.mesh.get_aabb().size.length()
		c.extend_stroke(Vector3.ZERO,1.0)
		c.extend_stroke(Vector3.ZERO,.15)
		c.end_stroke()
		check(c.bounds().size.length() > 6.0*tiny and c.snapshot().strokes[0].points.size()==1, "Stationary dot retains peak "+kind)
		c.reset()
		c.mirror = true
		c.straight = true
		c.begin_stroke(Vector3(.1,0,0),.15)
		for i in range(1,13): c.extend_stroke(Vector3(.1+.06*i,0,0),minf(.2+.1*i,1.0))
		c.extend_stroke(Vector3(.84,0,0),.15)
		c.end_stroke()
		var pair: Dictionary = bytes_to_var(var_to_bytes(c.snapshot()))
		var bounds := c.bounds()
		var stroke: Dictionary = pair.strokes[0]
		if kind in Ink.SCATTER:
			check(stroke.stars[-2].x > stroke.stars[0].x*2, "Particle size tracks pressure "+kind)
		else:
			check(is_equal_approx(stroke.widths[0],.15) and stroke.widths[-2]>.95 and is_equal_approx(stroke.widths[-1],.15), "Ruler taper "+kind)
		check(c.restore(pair) and c.bounds().is_equal_approx(bounds) and _faces(c)==c.triangles(), "Mirrored draft preserves size "+kind)
	c.reset()
	c.brush = "neon"
	c.diameter = .025
	c.begin_stroke(Vector3.ZERO,.15)
	for i in range(1,26):
		c.extend_stroke(Vector3.RIGHT*(i*.03),1.0 if i==12 else .15)
	c.end_stroke()
	var data := c.snapshot()
	var s: Dictionary = Ink.read(data)[0]
	check(s.widths.size()==26 and s.widths[12]==1.0, "Pressure survives chunk boundaries")
	check(not c.can_erase(Vector3(.09,.022,0)) and c.can_erase(Vector3(.36,.022,0)), "Hit test follows tube radius")
	for row in [s, Canvas.Model._simpler(s)]:
		var ink := Ink.new()
		ink.add(row)
		var surface: Ink.Surface = ink.surfaces.values()[0]
		check(Array(surface.vertices).any(func(p): return absf(p.y)>.010 and is_equal_approx(p.x,.36)), "Pressure peak survives export")
		check(is_equal_approx(surface.uv[0].y,.025*.5*.15), "Halo follows tube radius")
	c.undo()
	c.redo()
	check(c.snapshot().strokes[0].widths == s.widths, "Pressure survives undo and redo")
	for bad in [NAN,INF,0.0,1.1]:
		data.strokes[0].widths[2] = bad
		check(not c.restore(data) and c.snapshot().strokes[0].widths == s.widths, "Reject invalid pressure without losing drawing")
	data.strokes[0].widths = PackedFloat32Array([.4])
	check(not c.restore(data), "Reject mismatched pressure count")
	data.strokes[0].erase("widths")
	check(c.restore(data) and c.can_erase(Vector3(.09,.022,0)), "Old drafts stay full width")

func _faces(c: Node3D) -> int:
	var total := 0
	for node in c.get_children():
		if node.visible:
			for i in node.mesh.get_surface_count(): total += node.mesh.surface_get_array_index_len(i)/3
	return total

func _mirror(c: Node3D) -> void:
	for kind in Ink.BRUSHES:
		c.reset()
		c.brush = kind
		c.diameter = .011
		c.straight = true
		c.mirror = true
		c.mirror_plane = Plane(Vector3.RIGHT, .02)
		var a := Vector3(.10,0,0)
		var b := Vector3(.40,0,0)
		var twin := Vector3(-.06,0,0)
		check(c.begin_stroke(a),kind+" starts")
		c.extend_stroke(Vector3(0,1,0))
		c.extend_stroke(b)
		check(_faces(c) == c.triangles(),kind+" mirror preview")
		c.end_stroke()
		var data: Dictionary = bytes_to_var(var_to_bytes(c.snapshot()))
		var total: int = c.triangles()
		check(data.strokes.size()==2 and c.bounds().size.y<0.20,kind+" ruler replaces the intermediate point")
		check(absf(c.bounds().get_center().x-.02)<0.0001 and _faces(c)==total,kind+" mirrored bounds")
		check(c.swatch_at(twin).get("brush")==kind and c.swatch_at(a).diameter==.011,kind+" sample the reflection")
		c.undo()
		check(c.is_empty() and _faces(c)==0,kind+" pair undo")
		c.redo()
		check(_faces(c)==total and c.restore(data) and _faces(c)==total,kind+" redo and restore")
		c.brush = "eraser"
		c.begin_stroke(twin)
		c.end_stroke()
		check(_faces(c)==total/2 and c.can_erase(a) and not c.can_erase(twin),kind+" erase only one")
		c.undo()
		check(c.triangles()==total,kind+" undo eraser")
	c.reset()
	c.mirror = true
	c.brush = "round"
	c.begin_stroke(Vector3(.10,0,0))
	for i in range(1,3400): c.extend_stroke(Vector3(.1,i*.013,0.0))
	c.end_stroke()
	check(c.limit_reached() and c.triangles()<=Canvas.LIMIT and _faces(c)==c.triangles(),"Mirror charges both halves")
	c.brush = "eraser"
	c.begin_stroke(Vector3(.1,0,0))
	c.end_stroke()
	check(not c.limit_reached() and _faces(c) == c.triangles(),"Erasing half of a large mirror mesh")

func _limits(c: Node3D) -> void:
	c.reset()
	c.brush = "neon"
	c.mirror = true
	c.mirror_plane = Plane(Vector3.RIGHT,101)
	check(not c.begin_stroke(Vector3.ZERO),"Reject out of range planes")
	c.mirror_plane = Plane(Vector3.RIGHT,20)
	check(not c.begin_stroke(Vector3.LEFT*60),"Reject reflected point at the boundary")
	check(c.begin_stroke(Vector3.LEFT*59),"Accept pair within range")
	c.extend_stroke(Vector3.LEFT*58)
	c.extend_stroke(Vector3.LEFT*61)
	c.end_stroke()
	var state: Dictionary = c.snapshot()
	check(c.restore(state) and state.strokes[1].points.size()==2,"Out of range extension ignored")
	state.strokes[1].reflection = Plane(Vector3.RIGHT,21)
	check(not c.restore(state),"Reject draft with out of range reflection")
	c.reset()
	c.brush = "lightning"
	c.diameter = .02
	c.straight = true
	c.begin_stroke(Vector3.ZERO)
	c.extend_stroke(Vector3.RIGHT)
	c.end_stroke()
	var tip := Ink.bolt_path(Ink.read(c.snapshot())[0],2)[4]
	check(c.can_erase(tip),"Fork tip can be selected")

func _bench(c: Node3D) -> void:
	for ruler in [false,true]:
		for kind in Ink.BRUSHES:
			c.reset()
			c.brush = kind
			c.diameter = .005
			c.straight = ruler
			c.mirror = ruler
			c.begin_stroke(Vector3(.1,0,0))
			var samples := PackedInt32Array()
			for i in range(1,49 if ruler else 161):
				var p := Vector3(.1 + (20.0 if ruler else .01*i),.012*sin(i*.4),.02*cos(.27*i))
				var start := Time.get_ticks_usec()
				c.extend_stroke(p)
				samples.append(Time.get_ticks_usec()-start)
			var finish := Time.get_ticks_usec()
			c.end_stroke()
			var lift := Time.get_ticks_usec()-finish
			samples.sort()
			print("Doodle ms ",kind," ruler+mirror=",ruler," median=",samples[samples.size()/2]*.001,
				" p95=",samples[floori(samples.size()*.95)]*.001," lift=",lift*.001," triangles=",c.triangles())
			check(_faces(c)==c.triangles() and c.triangles()<=Canvas.LIMIT,kind+" preview count")
			if ruler:
				check(c.triangles()<=5600 and c.bounds().size.x>40.0,kind+" 20m mirror bound")
			check(c.restore(c.snapshot()),kind+" stress restore")

func _loaded(path: String, cache: String, cached: bool) -> Node3D:
	var options := {"cache_dir":cache,"limits":Props.LIMITS.low,"cull":false,"model_animations":true}
	var result := Loader.new().load_scene(path, "prop-low", options)
	check(result.has("root") and result.get("cached")==cached,"Model load "+path.get_file())
	if not result.has("root"): return null
	var model: Node3D = result.root
	var materials := Fx.attach(model,0.35)
	check(materials.size()==12,"All six effects reattached")
	for mat: ShaderMaterial in materials:
		check(is_equal_approx(mat.get_shader_parameter("level"),0.35),"Dim "+mat.resource_name)
	Fx.set_dim(materials,1.0)
	var oriented := true
	for obj in model.find_children("*","MeshInstance3D",true,false):
		for i in obj.mesh.get_surface_count():
			var mat: Material = obj.mesh.surface_get_material(i)
			var applied: ShaderMaterial = obj.get_active_material(i)
			check(mat is StandardMaterial3D and applied.get_shader_parameter("level")==1.0,"Instance override leaves original intact")
			var a: Array = obj.mesh.surface_get_arrays(i)
			if not mat.resource_name.begins_with("Round_"): check(a[Mesh.ARRAY_TEX_UV]!=null,"Arc data "+mat.resource_name)
			if mat.resource_name in ["Velvet","Gold","Pearl"] or mat.resource_name.begins_with("Wing_"):
				check(a[Mesh.ARRAY_TEX_UV2]!=null,"Pivot data "+mat.resource_name)
			var positions: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
			var indices: PackedInt32Array = a[Mesh.ARRAY_INDEX]
			for k in range(0,indices.size(),3):
				var v := indices[k]
				var n := (positions[indices[k+2]]-positions[v]).cross(positions[indices[k+1]]-positions[v])
				if not n.is_finite() or n.dot(normals[v])<=0:
					print("Bad winding ",obj.name," ",mat.resource_name," ",k," ",n)
					oriented=false
					break
	check(oriented,"All faces wind outwards")
	print("Reopened ", path.get_file()," cached=",cached," triangles=",result.info.stats.triangles," materials=",materials.size())
	return model

func _time(subject: Node3D, time: float) -> void:
	for obj in subject.find_children("*","MeshInstance3D",true,false):
		for i in obj.mesh.get_surface_count():
			var mat := obj.get_active_material(i) as ShaderMaterial
			if not mat: continue
			mat.set_shader_parameter("sample_time",time)
			if mat.next_pass: mat.next_pass.set_shader_parameter("sample_time",time)

func _render(subject: Node3D, label: String, movie: bool = false) -> void:
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1080,864)
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	if subject.get_parent(): subject.get_parent().remove_child(subject)
	viewport.add_child(subject)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = .76
	camera.position = Vector3.BACK*2
	var initial: Image
	if movie: DirAccess.make_dir_recursive_absolute(folder.path_join("frames"))
	for step in (128 if movie else 2):
		_time(subject,0.2+step*(1.0/24.0 if movie else 0.46))
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := viewport.get_texture().get_image()
		if movie:
			check(image.save_png(folder.path_join("frames/frame%03d.png"%step))==OK,"Save movie frame")
			continue
		check(image.save_png(folder.path_join(label+str(step)+".png"))==OK,"Save preview")
		if not step: initial=image
		else:
			var changed := [0,0,0,0,0,0]
			for x in range(0,1080,2):
				for y in range(42,822,2):
					var a := image.get_pixel(x,y)
					var b := initial.get_pixel(x,y)
					if absf(a.r-b.r)+absf(a.g-b.g)+absf(a.b-b.b)>.10: changed[(y-42)/130]+=1
			print(label," moving pixels /4 by row ",changed)
			for i in 6:
				check(changed[i]>50 if i else changed[i]==0,"Movement "+label+" "+Ink.BRUSHES[i])
	viewport.remove_child(subject)
	viewport.free()

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	var args := OS.get_cmdline_user_args()
	var c := Canvas.new()
	root.add_child(c)
	if "--movie" in args:
		_draw(c)
		await _render(c,"Brushes",true)
		c.free()
		print("DOODLE_MOVIE ",checks," checks, ",failures," failed")
		quit(1 if failures else 0)
		return
	var pressure := "--pressure" in args
	var path := folder.path_join("Effects-return.glb" if "--roundtrip" in args else ("Pressure.glb" if pressure else "Effects.glb"))
	if "--roundtrip" not in args:
		if "--render" not in args:
			_mirror(c)
			_limits(c)
			_bench(c)
			_pressure(c)
		c.reset()
		_draw(c, pressure)
		check(_faces(c)==c.triangles(),"All strokes retain their triangle count")
		if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
		var result: Dictionary = c.export_glb(path)
		print("Effects ",result)
		check(result.get("triangles")==c.triangles(),"File matches preview")
		if "--render" in args: await _render(c,"Pressure" if pressure else "Effects")
	c.free()
	var cache := folder.path_join("effects-%d"%Time.get_ticks_usec())
	for cached in [false,true]:
		var model := _loaded(path,cache,cached)
		if model:
			if cached and "--render" in args: await _render(model,"ReopenedPressure" if pressure else "Reopened")
			model.free()
	print("DOODLE_EFFECTS ",checks," checks, ",failures," failed")
	quit(1 if failures else 0)
