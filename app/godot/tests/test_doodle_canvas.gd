extends SceneTree
const Canvas := preload("res://scripts/toolbox/doodle_canvas.gd")
const Loader := preload("res://scripts/scene_import/scene_import_loader.gd")
const Props := preload("res://scripts/scene_import/scene_props.gd")
const OUT := "res://../../build/output/doodle_check/canvas"
var folder := ProjectSettings.globalize_path(OUT).simplify_path()
var checks := 0
var failures := 0

func _initialize() -> void:
	run.call_deferred()

func check(test: bool, label: String) -> void:
	checks += 1
	if not test:
		failures += 1
		push_error(label)

func _file(name: String) -> String:
	var path := folder.path_join(name + ".glb")
	if FileAccess.file_exists(path): DirAccess.remove_absolute(path)
	return path

func _visible_triangles(c: Node3D) -> int:
	var count := 0
	for node in c.get_children():
		if node.visible:
			for i in node.mesh.get_surface_count(): count += node.mesh.surface_get_array_index_len(i)/3
	return count

func _loader(path: String) -> void:
	var options := {"cache_dir":folder.path_join("read-%d"%Time.get_ticks_usec()),"limits":Props.LIMITS.low,"cull":false,"model_animations":true}
	for cached in [false, true]:
		var result := Loader.new().load_scene(path, "prop-low", options)
		check(result.has("root") and result.get("cached") == cached, "Load generated model")
		if not result.has("root"): return
		var mats := {}
		var names := {}
		var correct := true
		for obj in result.root.find_children("*", "MeshInstance3D", true, false):
			names[obj.name] = true
			for i in obj.mesh.get_surface_count():
				var mat: StandardMaterial3D = obj.get_active_material(i)
				mats[mat.resource_name] = [mat.albedo_color.to_html(false), mat.emission.to_html(false) if mat.emission_enabled else "-"]
				var a: Array = obj.mesh.surface_get_arrays(i)
				var positions: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
				var normals: PackedVector3Array = a[Mesh.ARRAY_NORMAL]
				var indices: PackedInt32Array = a[Mesh.ARRAY_INDEX]
				for k in range(0, indices.size(), 3):
					var v := indices[k]
					var n := (positions[indices[k+2]]-positions[v]).cross(positions[indices[k+1]]-positions[v])
					if not n.is_finite() or n.dot(normals[v]) <= 0.0:
						print("bad face ",obj.name," ",i," ",k," ",n," ",normals[v])
						correct = false
						break
		print(path.get_file()," cached=",cached," triangles=",result.info.stats.triangles, " batches=",result.info.stats.batches, " colors=",mats)
		check(correct, "Every face points outwards")
		check(names.size() == 4 and names.has("Round") and names.has("Neon") and names.has("Ribbon") and names.has("Stardust"), "One mesh per brush")
		check(mats.size()==8 and mats.get("Round_26e8bb")==["26e8bb","-"], "Round material")
		check(mats.get("Neon_33d9ff",[]).has("33d9ff") and mats.get("Gold")==["ffb72b","eda117"], "Linear emission")
		for i in 5: check(mats.get("Band%d"%i)==[Canvas.Ink.BANDS[i],"-"], "Ribbon color %d"%i)
		result.root.free()

func _orbit(c: Node3D) -> void:
	seed(893)
	var offset := Vector3(1.1, 0.02, -0.45)
	var axis := Basis(Vector3.BACK, 0.33) * Basis(Vector3.RIGHT, 1.15)
	for loop in 6:
		c.brush = "ribbon" if loop == 5 else "neon" if loop < 4 else "round"
		c.color = Color("26e8bb") if loop == 4 else Color("33d9ff")
		c.diameter = 0.058 if loop == 5 else 0.009
		var frame := axis if loop == 5 else Basis(Vector3.UP, loop*PI/4) if loop != 4 else Basis(Vector3.RIGHT,1.10)
		for i in 161:
			var angle := i*TAU/160
			var p := offset + frame*Vector3(cos(angle), sin(angle), 0)*(0.295 if loop==5 else 0.21)
			if i == 0: check(c.begin_stroke(p), "Begin orbit")
			else: c.extend_stroke(p)
		c.end_stroke()
	c.brush = "stars"
	c.diameter = 0.042
	check(c.begin_stroke(offset+Vector3(-0.28,0.14,0.04)), "Begin stardust")
	c.extend_stroke(offset+Vector3(-0.18,0.30,0.05))
	c.end_stroke()
	for p in [Vector3(0.214,0.181,-0.08),Vector3(0.289,0.22,0.09),Vector3(0.312,-0.132,0.026),Vector3(0.254,-0.185,-0.032)]:
		c.begin_stroke(offset+p)
		c.end_stroke()

func _editing(c: Node3D) -> void:
	check(c.is_empty() and not c.can_undo() and not c.can_redo(), "Empty state")
	check(not c.begin_stroke(Vector3.INF), "Invalid input")
	check(c.begin_stroke(Vector3.ZERO), "First point")
	for j in 20: c.extend_stroke(Vector3(0.00001*j, 0, 0))
	c.end_stroke()
	check(c.triangles()==48 and c.snapshot().strokes[0].points.size()==1, "Jitter becomes a single closed sphere")
	c.begin_stroke(Vector3.RIGHT)
	c.extend_stroke(Vector3(2,0,0))
	c.extend_stroke(Vector3.RIGHT)
	c.end_stroke()
	check(c.triangles()==112, "Foldback is split and capped")
	c.brush = "eraser"
	check(not c.can_erase(Vector3.ONE) and c.can_erase(Vector3(1.3,0,0)), "Eraser reaches segment interiors only")
	c.begin_stroke(Vector3(1.3,0,0))
	c.extend_stroke(Vector3.ZERO)
	c.end_stroke()
	check(c.is_empty(), "One gesture erases both strokes")
	c.undo()
	check(c.triangles()==112 and c.can_redo(), "Undo entire gesture")
	c.redo()
	check(c.is_empty(), "Redo erase")
	c.undo()
	c.clear()
	check(c.is_empty() and not c.can_redo(), "New action truncates redo")
	c.undo()
	check(c.triangles()==112, "Clearing is undoable")
	check(not c.restore({"version":1, "strokes":[null]}) and c.triangles()==112, "Bad restore is transactional")
	check(c.restore({"version":1, "strokes":[]}) and c.is_empty() and not c.can_undo(), "Reset to empty draft")
	check(c.export_glb(_file("empty")).has("error"), "Empty model refused")
	c.brush = "ribbon"
	c.diameter = 0.025
	c.begin_stroke(Vector3.ZERO)
	for j in range(1, 220): c.extend_stroke(Vector3(j*.02,0,0))
	check(_visible_triangles(c)==c.triangles(), "Long ribbon preview has no internal caps")
	c.end_stroke()
	check(_visible_triangles(c)==c.triangles(), "Long ribbon settles without extra geometry")
	c.begin_stroke(Vector3.ZERO)
	c.reset()
	check(c.is_empty() and not c.can_undo() and not c.can_redo() and _visible_triangles(c)==0, "Reset cancels preview and forgets history")
	c.brush = "round"
	c.begin_stroke(Vector3.ZERO)
	c.extend_stroke(Vector3(.02,0,0))
	c.extend_stroke(Vector3(.02,.0015,0))
	c.end_stroke()
	check(c.triangles()==64, "Tight corner within the stroke radius gets two caps")
	var broken: Dictionary = c.snapshot()
	broken.strokes[0].points[1] = Vector3.INF
	check(not c.restore(broken) and c.snapshot().strokes[0].points[1].is_finite(), "Snapshot does not alias live geometry")
	c.reset()
	c.brush = "stars"
	c.begin_stroke(Vector3.ZERO)
	for i in 200: c.extend_stroke(Vector3(0.0005 if i%2 else -0.0005,0,0))
	c.end_stroke()
	check(c.triangles()==16, "Holding still does not create a cloud of stars")
	c.reset()

func _digest() -> void:
	var pts := PackedVector3Array()
	for i in 3700: pts.append(Vector3(i*0.01,0,0))
	var data := {"version":1,"strokes":[{"id":1,"brush":"ribbon","diameter":0.012,"color":Color.WHITE,"points":pts}]}
	var a := _file("Large")
	var b := _file("Edited")
	var first := Canvas.export_snapshot(data, a)
	pts[2500].x += 0.0001
	var second := Canvas.export_snapshot(data, b)
	check(first.has("center") and second.has("center") and FileAccess.get_size(a)>3*1024*1024 and FileAccess.get_size(a)==FileAccess.get_size(b), "Two large drawings of equal size exported")
	var cache := preload("res://scripts/scene_import/scene_import_cache.gd")
	check(cache.key(a,"prop-source")!=cache.key(b,"prop-source"), "Change to one point changes the model id")
	var root_a := FileAccess.get_file_as_bytes(a).slice(20,200).get_string_from_utf8()
	var root_b := FileAccess.get_file_as_bytes(b).slice(20,200).get_string_from_utf8()
	check(root_a.contains("Doodle_") and root_b.contains("Doodle_") and root_a != root_b, "Distinct geometry digest at the start of the file")

func _stress(c: Node3D) -> void:
	c.brush = "round"
	c.diameter = 0.005
	c.begin_stroke(Vector3.ZERO)
	var times := []
	for i in range(1, 6400):
		var t := Time.get_ticks_usec()
		c.extend_stroke(Vector3(i*.005,0,0))
		times.append(Time.get_ticks_usec()-t)
	times.sort()
	var lift := Time.get_ticks_usec()
	c.end_stroke()
	print("Long stroke: ", c.triangles(), " triangles, tail p50/p95 us ", times[3200], "/", times[6080], " lift us ",Time.get_ticks_usec()-lift)
	check(c.triangles()==100000 and c.limit_reached() and c.near_limit(), "Stops at budget")
	check(_visible_triangles(c)==c.triangles(), "Settled blocks are neither missing nor doubled")
	check(not c.begin_stroke(Vector3.ZERO), "Cannot overshoot")
	c.undo()
	check(not c.limit_reached() and c.is_empty(), "Capacity returns on undo")
	c.redo()
	check(c.triangles()==100000, "Long stroke restored")

func _preview() -> void:
	# No lights or ambient environment, as on the passthrough background.
	var viewport := SubViewport.new()
	viewport.size = Vector2i(960, 816)
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	var drawing := Canvas.new()
	viewport.add_child(drawing)
	_orbit(drawing)
	var camera := Camera3D.new()
	viewport.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = .74
	camera.position = drawing.bounds().get_center() + Vector3.BACK * 2
	await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	check(image.save_png(folder.path_join("Canvas.png"))==OK, "Capture live drawing")
	var bright := 0
	for x in range(0, image.get_width(), 4):
		for y in range(0, image.get_height(), 4):
			var c := image.get_pixel(x,y)
			if c.g > 0.5 and c.g > c.r*2 and c.g > c.b: bright += 1
	check(bright>50, "Round brush remains bright against dark surroundings")
	viewport.free()

func run() -> void:
	DirAccess.make_dir_recursive_absolute(folder)
	if "--render" in OS.get_cmdline_user_args():
		await _preview()
	elif "--roundtrip" in OS.get_cmdline_user_args():
		_loader(folder.path_join("Canvas-return.glb"))
	else:
		var c := Canvas.new()
		root.add_child(c)
		_editing(c)
		_orbit(c)
		var original_bounds: AABB = c.bounds()
		check(_visible_triangles(c)==c.triangles(), "All brush previews agree with the geometry counts")
		var data: Dictionary = bytes_to_var(var_to_bytes(c.snapshot()))
		var total: int = c.triangles()
		check(c.restore(data) and c.triangles()==total, "Draft survives serialization")
		check(c.bounds().is_equal_approx(original_bounds) and _visible_triangles(c)==total, "Draft bounds and visible meshes survive restore")
		var path := _file("Canvas")
		var worker := Thread.new()
		check(worker.start(Canvas.export_snapshot.bind(data, path))==OK, "Worker starts")
		c.clear()
		# Joining immediately must work even during teardown without a
		# render frame to service blocking GPU queries from the worker.
		var result: Dictionary = worker.wait_to_finish()
		print("Export: ", result)
		check(result.get("triangles")==total and c.is_empty(), "Snapshot independent of edits")
		if result.has("center"):
			check(result.center.distance_to(original_bounds.get_center())<1e-5, "GLB centered exactly on the live mesh")
			check(result.center.distance_to(Vector3(1.1,0.02,-0.45)) < 0.1, "Bounds include width and stars")
			_loader(path)
			c.undo()
			var copy := _file("repeat")
			check(c.export_glb(copy)==result and FileAccess.get_sha256(copy)==FileAccess.get_sha256(path), "Identical content after undo")
			check(c.export_glb(copy).has("error"), "Existing files untouched")
			var lite: Dictionary = c.export_glb(_file("simple"),true)
			check(lite.get("triangles",total)<total and c.triangles()==total, "Simplify leaves draft intact")
		c.clear()
		_stress(c)
		c.free()
		_digest()
	print("DOODLE_CANVAS ",checks," checks, ",failures," failed")
	quit(1 if failures else 0)
