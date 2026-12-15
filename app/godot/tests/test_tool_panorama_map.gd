extends SceneTree
## Use -- --preview with a rendering driver to inspect the same quad over
## light and dark backgrounds. The tests also run with --headless --xr-mode off.
const Map := preload("res://scripts/toolbox/tool_panorama_map.gd")
const CELLS := 48 * 24
var checks := 0
var errors := 0

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, detail: String) -> void:
	checks += 1
	if not ok:
		push_error(detail)
		errors += 1

func _gaze(map: Node3D) -> Vector2:
	return map._surface.get_shader_parameter("gaze_uv")

func _target(map: Node3D) -> Vector2:
	return map._surface.get_shader_parameter("target_uv")

func _partial() -> PackedByteArray:
	var grid := PackedByteArray()
	grid.resize(CELLS)
	for row in 24:
		for col in 48:
			var a := Vector2((col - 19.0)/15.0, (row - 10.0)/5.5)
			var b := Vector2((col - 32.0)/11.0, (row - 15.0)/4.5)
			grid[row*48+col] = roundi(255*clampf((minf(a.length(),b.length()) - 1.0)*6 + .5, 0, 1))
	grid[10*48 + 14] = 1
	return grid

func _run() -> void:
	var map := Map.new()
	root.add_child(map)
	var grid := PackedByteArray()
	grid.resize(CELLS)
	check(not map.visible and map.get_child_count() == 0, "hidden until capture")
	map.update_grid(grid, Basis.IDENTITY)
	check(map.visible and map.get_child_count() == 1, "only one quad")
	check(map.get_child(0).mesh.size == Vector2(.30,.15), "2:1 centred map")
	check(_target(map).x < 0 and _gaze(map).is_equal_approx(Vector2(.5,.5)), "finished sphere hides target")
	var texture := map._texture
	check(texture.get_size() == Vector2(48,24), "one byte per source cell")
	for row in 24:
		grid[row*48 + 12] = 255
		map.update_grid(grid, Basis.IDENTITY)
		var expected := Vector2(12.5/48,.5) if row >= 10 and row <= 13 else Vector2(-1,-1)
		check(_target(map).is_equal_approx(expected), "horizon-only guidance for row %d" % row)
		grid[row*48 + 12] = 0
	grid[10*48 + 12] = 1
	grid[9*48 + 24] = 255
	map.update_grid(grid, Basis(Vector3.RIGHT,-PI*.38))
	check(_gaze(map).y < .2 and _target(map).is_equal_approx(Vector2(12.5/48,.5)),
		"a tiny horizontal gap wins over larger holes above the horizon")
	grid.fill(0)
	grid[11*48 + 47] = 255
	grid[11*48 + 27] = 120
	map.update_grid(grid, Basis.IDENTITY)
	check(_target(map).is_equal_approx(Vector2(27.5/48,.5)), "nearest unfilled column even when partially filled")
	map.update_grid(grid, Basis(Vector3.UP, PI*.5))
	check(_gaze(map).is_equal_approx(Vector2(.75,.5)), "look right")
	map.update_grid(grid, Basis(Vector3.UP, -PI*.5))
	check(_gaze(map).is_equal_approx(Vector2(.25,.5)), "look left")
	map.update_grid(grid, Basis(Vector3.UP, -PI+.08))
	check(_gaze(map).x < .02 and _target(map).x > .98, "shortest turn across seam")
	var heading := _gaze(map).x
	map.update_grid(grid, Basis(Vector3.RIGHT,-PI*.5))
	check(_gaze(map).is_equal_approx(Vector2(heading, 0)), "zenith preserves last longitude")
	map.update_grid(grid, Basis(Vector3.RIGHT,PI*.5))
	check(_gaze(map).is_equal_approx(Vector2(heading, 1)), "nadir preserves last longitude")
	map.update_grid(grid, Basis(Vector3.FORWARD,PI*.4))
	check(_gaze(map).is_equal_approx(Vector2(.5,.5)), "roll does not change aim")
	grid.fill(255)
	grid[10] = 73
	map.update_grid(grid, Basis.IDENTITY)
	check(map._last == grid, "all raw missing fractions retained including optional rows")
	grid[10] = 0
	check(map._last[10] == 73, "caller may reuse the same array")
	map.update_grid(grid, Basis.IDENTITY)
	check(map._last == grid and _target(map).y == .5, "new data with stationary head")
	for row in range(10,14):
		for col in 48: grid[row*48+col] = 0
	map.update_grid(grid, Basis.IDENTITY)
	check(_target(map) == Vector2(-1,-1) and map._last[6] == 255, "completed ring hides amber, leaves poles unfilled")
	for col in 48:
		grid[13*48+col] = 22
		map.update_grid(grid, Basis(Vector3.RIGHT,.3))
		check(_target(map).is_equal_approx(Vector2((col+.5)/48,.5)), "gap column %d" % col)
		grid[13*48+col] = 0
	map.update_grid(PackedByteArray([255]), Basis.IDENTITY)
	check(not map.visible, "bad input hidden")
	map.update_grid(grid, Basis(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO))
	check(not map.visible, "lost tracking hidden")
	map.update_grid(grid, Basis.IDENTITY)
	map.reset()
	check(not map.visible and map._last.is_empty(), "reset releases old coverage")
	grid.fill(0)
	map.update_grid(grid, Basis.IDENTITY)
	check(map._texture == texture and map.get_child_count() == 1 and _target(map).x < 0, "restart reuses resources")
	map.free()
	if "--preview" in OS.get_cmdline_user_args():
		await _preview()
	print("Panorama map checks=",checks," errors=",errors)
	quit(1 if errors else 0)

func _preview() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(1000,560)
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = .39
	camera.environment = Environment.new()
	camera.environment.background_mode = Environment.BG_COLOR
	view.add_child(camera)
	var grid := _partial()
	var sample: Node3D
	var complete: Node3D
	for i in 4:
		var map := Map.new()
		view.add_child(map)
		if i == 0: sample = map
		map.position = Vector3(-.165 if i%2 == 0 else .165,.09 if i < 2 else -.09,-1.2)
		if i == 2:
			# High gaze, but only a small gap on the horizontal band counts.
			grid.fill(255)
			for row in range(7,17):
				for col in 48: grid[row*48+col] = 0
			grid[13*48+39] = 170
		elif i == 3:
			complete = map
			grid[13*48+39] = 0
		map.update_grid(grid,[Basis.IDENTITY,Basis(Vector3.UP, -PI+.03),Basis(Vector3.RIGHT,-PI*.37),Basis.IDENTITY][i])
	var output := ProjectSettings.globalize_path("res://../../build/toolbox")
	DirAccess.make_dir_recursive_absolute(output)
	for light in [true,false]:
		camera.environment.background_color = Color("f1f3f7") if light else Color("040508")
		await process_frame
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var image := view.get_texture().get_image()
		check(image != null and image.save_png(output.path_join("panorama-map-%s.png" % ("light" if light else "dark"))) == OK, "preview saved")
		var centre := camera.unproject_position(sample.position)
		var white := image.get_pixelv(Vector2i(centre))
		check(white.r > .8 and white.g > .8 and white.b > .8, "visible white head marker")
		var tile := Map.SIZE.x / 52.0 * view.size.y / camera.size
		var target := (_target(sample) - Vector2(.5,.5)) * Vector2(Map.COLS,Map.ROWS)
		var amber := image.get_pixelv(Vector2i(centre + target*tile))
		check(amber.r > .8 and amber.g > .5 and amber.b < .4, "amber next view marker")
		var filled := image.get_pixelv(Vector2i(centre + Vector2(-6.5,-1.5)*tile))
		var blank := image.get_pixelv(Vector2i(centre + Vector2(-20.5,-8.5)*tile))
		check(filled.g > blank.g + .4 and filled.b > blank.b + .3, "covered and uncovered tiles remain distinct")
		var done := camera.unproject_position(complete.position)
		var band := image.get_pixelv(Vector2i(done + Vector2(-5.5,1.5)*tile))
		var outside := image.get_pixelv(Vector2i(done + Vector2(-5.5,3.5)*tile))
		check(band.g > outside.g + .15 and outside.g > blank.g + .1, "central band stands out without losing optional coverage")
		var yellow := 0
		for y in range(int(done.y-12*tile),int(done.y+12*tile)):
			for x in range(int(done.x-24*tile),int(done.x+24*tile)):
				var c := image.get_pixel(x,y)
				if c.r > .8 and c.g > .5 and c.b < .4: yellow += 1
		check(yellow == 0, "no amber guidance after the ring is complete")
	view.free()
