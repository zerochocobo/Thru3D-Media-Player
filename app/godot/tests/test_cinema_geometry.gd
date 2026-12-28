extends SceneTree

const Blueprint := preload("res://scripts/environments/cinema_blueprint.gd")
const Resize := preload("res://scripts/environments/cinema_picture_resize.gd")
const MODEL := "res://environments/grand_cinema/cinema.glb"
const Loader := preload("res://scripts/environments/cinema_loader.gd")
var checks := 0
var failures: Array[String] = []

func check(condition: bool, message: String) -> void:
	checks += 1
	if not condition:
		failures.append(message)

func vector(values: Array) -> Vector3:
	return Vector3(float(values[0]), float(values[1]), float(values[2]))

func _initialize() -> void:
	var data := Blueprint.manifest()
	check(data.schema_version == 1 and data.units == "metres", "Manifest declares its schema and metre units")
	check(data.seats.size() == 322 and data.design.row_count == 14 and data.design.seats_per_row == 23,
		"GT auditorium has fourteen rows and twenty-three individually selectable seats per row")
	check(is_equal_approx(data.screen.width / data.screen.height, 1.43), "The active screen is 1.43:1")
	check(is_equal_approx(data.screen.width, 32.0) and data.screen.height > 22.3 and data.screen.height < 22.5,
		"GT active screen measures 32 metres wide and about 22.38 metres high")
	check(data.room.width == 34.0 and is_equal_approx(data.room.depth, 37.4) and data.room.height == 26.0,
		"Architecture encloses a 34 by 37.4 by 26 metre hall")
	check(data.room.width - data.screen.width <= 2.0, "The screen spans the front wall instead of hanging inside a frame")
	check(is_equal_approx(float(data.screen.position[1]) - float(data.screen.height) * 0.5, Blueprint.SCREEN_BOTTOM)
		and data.room.height - (float(data.screen.position[1]) + float(data.screen.height) * 0.5) < 3.0,
		"Tall screen starts near the floor and reaches close to the ceiling")
	var screen := vector(data.screen.position)
	var rise := Blueprint.ROW_RISER
	var first_level: float = data.design.first_level
	check(is_zero_approx(screen.x) and is_zero_approx(data.screen.yaw), "The screen faces the hall centreline")
	check(data.default_seat == "I12" and data.spawn.seat_id == "I12", "Default seat is the centre of the ninth row")
	var preferred := vector(_seat(data, "I12").eye_position)
	var last := vector(_seat(data, "N12").eye_position)
	check(preferred.is_equal_approx(Vector3(0, 1.12 + first_level + 8 * rise, 19.8))
		and vector(data.spawn.eye_position).is_equal_approx(preferred) and is_zero_approx(data.spawn.yaw),
		"Default spawn sits on the screen axis in I12")
	check(last.is_equal_approx(Vector3(0, 1.12 + first_level + 13 * rise, 28.8)), "N12 sits on the screen axis in the last row")
	# Relaxed eyes rest 10-15 degrees below the horizon (SMPTE EG 18, UNIC handbook).
	# The default seat looks slightly down at the picture centre and never cranes to the top.
	var pitch_to := func(eye: Vector3, height: float) -> float: return rad_to_deg(atan2(height - eye.y, eye.z - screen.z))
	var top_edge := screen.y + float(data.screen.height) * .5
	check(pitch_to.call(preferred, screen.y) < 0.0 and pitch_to.call(preferred, screen.y) > -3.0
		and pitch_to.call(preferred, top_edge) < 25.0, "I12 looks level at the picture centre and under 25 degrees to its top")
	check(pitch_to.call(last, screen.y) > -12.0, "The last row stays within the resting gaze")
	for hall in ["scope_cinema", "studio_cinema"]:
		var other := Blueprint.manifest(hall)
		var eye := vector(other.spawn.eye_position)
		var gaze := rad_to_deg(atan2(float(other.screen.position[1]) - eye.y, eye.z - float(other.screen.position[2])))
		check(gaze < 0.0 and gaze > -3.0, "%s default seat looks level at the picture: %.2f" % [hall, gaze])
	var preferred_distance := preferred.z - float(data.screen.position[2])
	var last_distance := last.z - float(data.screen.position[2])
	var preferred_fov := rad_to_deg(2.0 * atan(float(data.screen.width) * 0.5 / preferred_distance))
	var last_fov := rad_to_deg(2.0 * atan(float(data.screen.width) * 0.5 / last_distance))
	check(preferred_distance > 23.7 and preferred_distance < 23.9 and preferred_fov > 67 and preferred_fov < 69,
		"Default seat retains an immersive 68 degree horizontal screen coverage")
	check(preferred_distance / float(data.screen.height) > 1.0 and preferred_distance / float(data.screen.height) < 1.1,
		"Default viewing distance stays near one screen height")
	check(last_distance > 32.7 and last_distance < 32.9 and last_fov > 51 and last_fov < 53,
		"Wider rows retain over 51 degrees horizontal coverage at the rear")
	check(last_distance / float(data.screen.height) < 1.5, "Rear viewing distance stays within 1.5 screen heights")
	var first_eye := vector(_seat(data, "A12").eye_position)
	var rake := rad_to_deg(atan2(last.y - first_eye.y, last.z - first_eye.z))
	check(rake > 27.7 and rake < 27.9 and is_equal_approx(data.design.row_riser, rise)
		and is_equal_approx(data.design.row_pitch, 1.8), "Uniform 27.8 degree giant-screen rake preserves the 1.8m row pitch")
	check(is_equal_approx(vector(_seat(data, "A02").eye_position).x - vector(_seat(data, "A01").eye_position).x, 0.9),
		"Premium chairs sharing wide consoles keep a 0.9m pitch")
	check(is_equal_approx(data.design.clear_row_passage, 0.92),
		"Behind the low wall each deck keeps a 0.92 m footwell and passage")
	for hall in ["scope_cinema", "studio_cinema"]:
		check(is_equal_approx(Blueprint.manifest(hall).design.clear_row_passage, 1.0), hall + " keeps a full one-metre passage")
	_check_row_walls(data, screen)
	var ids := {}
	# The picture sits 35 mm in front of the backing. At maximum curvature its
	# bottom corners are closer than any other point along the bottom edge.
	var flat_z := screen.z + 0.035
	var corner_z := flat_z + Resize.Border.at(Resize.MIN_RADIUS, float(data.screen.width) * 0.5 / Resize.MIN_RADIUS, 0.0).z
	var flat_clearance := INF
	var curved_clearance := INF
	# Widescreen films fill the full width; their lower edge is what the maximum
	# curve brings nearest to the front rows. The 1.43 picture is judged flat.
	var wide_bottom := screen.y - float(data.screen.width) * 9.0 / 32.0
	for seat: Dictionary in data.seats:
		check(not ids.has(seat.id), "Seat %s is unique" % seat.id)
		ids[seat.id] = true
		var eye := vector(seat.eye_position)
		var exit := vector(seat.exit_position)
		var row := int(seat.row)
		var column := int(seat.column)
		check(row >= 1 and row <= 14 and column >= 1 and column <= 23
			and seat.id == "%s%02d" % [String.chr(64 + row), column]
			and eye.is_equal_approx(Vector3((column - 12) * 0.9, 1.12 + first_level + (row - 1) * rise, 5.4 + (row - 1) * 1.8))
			and is_equal_approx(exit.y, first_level + (row - 1) * rise) and is_zero_approx(seat.yaw),
			"Seat %s follows the centred layout and deck height" % seat.id)
		var supported := false
		for floor: Dictionary in data.walkable:
			var minimum := vector(floor.min)
			var maximum := vector(floor.max)
			if exit.x >= minimum.x and exit.x <= maximum.x and exit.z >= minimum.z and exit.z <= maximum.z:
				supported = supported or is_equal_approx(exit.y, float(floor.height))
		check(supported, "Seat %s exits onto a supported floor" % seat.id)
		for bounds: Dictionary in data.colliders:
			var minimum := vector(bounds.min)
			var maximum := vector(bounds.max)
			# A standing traveller at the exit has a 0.22m radius and floor-to-head body.
			if maximum.y > exit.y + 0.15 and minimum.y < exit.y + 1.75:
				var closest := Vector2(clampf(exit.x, minimum.x, maximum.x), clampf(exit.z, minimum.z, maximum.z))
				check(Vector2(exit.x, exit.z).distance_to(closest) >= 0.22,
					"Seat %s egress clears collider %s" % [seat.id, bounds.id])
			# Selected seats need head clearance even though the seated body overlaps the chair.
			if maximum.y > eye.y - 0.1 and minimum.y < eye.y + 0.15:
				var closest := Vector2(clampf(eye.x, minimum.x, maximum.x), clampf(eye.z, minimum.z, maximum.z))
				check(Vector2(eye.x, eye.z).distance_to(closest) >= 0.22,
					"Seat %s head clears collider %s" % [seat.id, bounds.id])
		# Conservatively extend the full back height to its front face across the entire row.
		for previous in range(row - 1):
			var back_z := Blueprint.FIRST_ROW_Z + previous * Blueprint.ROW_PITCH + Blueprint.SEAT_Z_OFFSET + 0.10
			var back_y := first_level + previous * Blueprint.ROW_RISER + Blueprint.SEAT_BACK_TOP
			var flat_y := lerpf(Blueprint.SCREEN_BOTTOM, eye.y, (back_z - flat_z) / (eye.z - flat_z))
			var curved_y := lerpf(wide_bottom, eye.y, (back_z - corner_z) / (eye.z - corner_z))
			flat_clearance = minf(flat_clearance, flat_y - back_y)
			curved_clearance = minf(curved_clearance, curved_y - back_y)
			check(flat_y > back_y and curved_y > back_y, "Seat %s sees the lower screen over row %d" % [seat.id, previous + 1])
	check(flat_clearance > 0.07 and curved_clearance > 0.05,
		"Picture bottom clears chair backs (1.43 flat %.4fm, 16:9 at maximum curve %.4fm)" % [flat_clearance, curved_clearance])
	# Eye-to-eye clearance (C value) over the row ahead: 200 mm rates as good, 150 mm as acceptable.
	for row in range(2, 15):
		var eye := vector(_seat(data, "%s12" % String.chr(64 + row)).eye_position)
		var ahead := vector(_seat(data, "%s12" % String.chr(63 + row)).eye_position)
		var c := lerpf(wide_bottom, eye.y, (ahead.z - screen.z) / (eye.z - screen.z)) - ahead.y
		check(c >= (0.20 if row <= 9 else 0.15), "Row %d clears the eyes ahead: %.3f" % [row, c])
	# The guard and the kerbs ahead of the front row stay under the foot of the picture.
	for bounds: Dictionary in data.colliders:
		if not (str(bounds.id).begins_with("guard_") or str(bounds.id).begins_with("kerb_")): continue
		for seat: Dictionary in data.seats:
			if absf(float(seat.eye_position[0])) > 9.0 and str(bounds.id).begins_with("kerb_") and int(seat.row) < 3: continue
			var eye := vector(seat.eye_position)
			var line := lerpf(Blueprint.SCREEN_BOTTOM, eye.y, (float(bounds.max[2]) - screen.z) / (eye.z - screen.z))
			if str(bounds.id).begins_with("kerb_") and int(seat.row) < 3: line += 0.25
			check(line >= float(bounds.max[1]) - 0.005, "%s sees the picture foot over %s: %.3f" % [seat.id, bounds.id, line - float(bounds.max[1])])
	var rear_sightline_clearance := INF
	for bounds: Dictionary in data.colliders:
		if str(bounds.id).begins_with("seat_") and str(bounds.id).ends_with("_back"):
			var maximum := vector(bounds.max)
			if maximum.z < last.z:
				var fraction := (maximum.z - float(data.screen.position[2])) / last_distance
				var ray_y := lerpf(Blueprint.SCREEN_BOTTOM, last.y, fraction)
				rear_sightline_clearance = minf(rear_sightline_clearance, ray_y - maximum.y)
	check(rear_sightline_clearance > 0.18, "Rear-row sightline clears preceding seated backs by more than 18cm")
	check(data.design.steps_per_row == 5 and is_equal_approx(data.design.stair_riser, rise / 5.0) and data.design.stair_riser <= 0.2
		and is_equal_approx(data.design.stair_tread, 0.36), "Each row rises in five 19cm steps with 36cm treads")
	for side in ["left", "right"]:
		var stairs := {}
		for floor: Dictionary in data.walkable:
			if str(floor.id).begins_with("stair_%s_" % side):
				stairs[floor.id] = floor
		check(stairs.size() == 70, "The %s aisle contains seventy steps" % side)
		for step in range(70):
			var stair_id := "stair_%s_%02d_%d" % [side, step / 5 + 1, step % 5]
			var start_z := float(data.design.stair_start_z) + step * 0.36
			check(stairs.has(stair_id) and is_equal_approx(stairs[stair_id].height, data.design.front_level + step * rise / 5.0)
				and is_equal_approx(stairs[stair_id].min[2], start_z) and is_equal_approx(stairs[stair_id].max[2], start_z + 0.36),
				"Stair %s follows the uninterrupted five-step rise" % stair_id)
	var document := GLTFDocument.new()
	var state := GLTFState.new()
	var error := document.append_from_file(MODEL, state)
	var triangles := 0
	var surfaces := 0
	check(error == OK, "The baked GLB loads through the runtime glTF parser")
	if error == OK:
		var loaded := document.generate_scene(state)
		check(loaded != null, "The baked GLB instantiates without editor import")
		if loaded != null:
			var meshes := _meshes(loaded)
			var names := meshes.map(func(item: MeshInstance3D): return str(item.name))
			check("Hall" in names and "Fixtures" in names, "Architecture and light fixtures are separate meshes")
			if "Hall" in names and "Fixtures" in names:
				_check_ceiling(meshes[names.find("Hall")], meshes[names.find("Fixtures")], data, flat_z, corner_z)
			var near := meshes.filter(func(item: MeshInstance3D): return str(item.name).begins_with("Seats_") and str(item.name).ends_with("_near"))
			var far := meshes.filter(func(item: MeshInstance3D): return str(item.name).begins_with("Seats_") and str(item.name).ends_with("_far"))
			var chunks := near + far
			check(near.size() == data.design.row_count * 6 and far.size() == near.size(),
				"Each row ships five four-seat runs and one three-seat run in both detail levels")
			_check_seat_runs(chunks, data)
			check(Loader.follow_seat_detail(loaded) == near.size() and chunks.all(func(item): return item.visibility_range_begin == 0. and item.visibility_range_end == 0.),
				"Runtime shows every run once, near or far, without the engine's own distance ranges")
			loaded.get_node("SeatRuns").follow(preferred)
			# Worst case actually drawn from the default seat: all architecture and
			# distant chairs, plus detailed runs whose centres lie within the switch range.
			var drawn := 0
			var near_max := 0
			for item: MeshInstance3D in meshes:
				var item_triangles := 0
				for surface in range(item.mesh.get_surface_count()):
					surfaces += 1
					var indices: int = item.mesh.surface_get_array_index_len(surface)
					item_triangles += (indices if indices > 0 else item.mesh.surface_get_array_len(surface)) / 3
				triangles += item_triangles
				if item in near: near_max = maxi(near_max, item_triangles)
				if item.visible: drawn += item_triangles
			check(near_max <= 9600, "A detailed four-seat run stays within 9,600 triangles: %d" % near_max)
			check(drawn < 250000, "Default seat draws fewer than 250,000 triangles for Quest 2: %d" % drawn)
			print("CINEMA_BUDGET drawn=%d near_run_max=%d" % [drawn, near_max])
			for item: MeshInstance3D in meshes:
				for surface in range(item.mesh.get_surface_count()):
					var material: StandardMaterial3D = item.mesh.surface_get_material(surface) as StandardMaterial3D
					check(material != null and material.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED,
						"%s surface %d is unlit; lighting is baked" % [item.name, surface])
			if "Hall" in names:
				var hall: MeshInstance3D = meshes[names.find("Hall")]
				var scanned := 0
				for surface in hall.mesh.get_surface_count():
					var material := hall.mesh.surface_get_material(surface) as StandardMaterial3D
					var arrays: Array = hall.mesh.surface_get_arrays(surface)
					if material.albedo_texture != null and material.albedo_texture.get_width() >= 1024 							and arrays[Mesh.ARRAY_TEX_UV2] != null and not arrays[Mesh.ARRAY_TEX_UV2].is_empty():
						scanned += 1
				check(hall.mesh.get_surface_count() >= 8 and scanned == hall.mesh.get_surface_count(),
					"Every architecture finish carries a 1024px scan plus a light-bake UV2: %d/%d" % [scanned, hall.mesh.get_surface_count()])
				var light := load(Loader.LIGHT_PATH) as Texture2D
				check(light != null and light.get_width() >= 2048, "The lighting bake ships beside the model at 2048px or more")
				check(Loader.apply_baked_surfaces(loaded, light) == hall.mesh.get_surface_count()
					and hall.get_surface_override_material(0) is ShaderMaterial,
					"Runtime multiplies every scanned finish by the light bake in one unlit shader")
			if "Fixtures" in names:
				var fixtures: MeshInstance3D = meshes[names.find("Fixtures")]
				check(fixtures.mesh.get_surface_count() >= 6, "Step, sconce, exit and screen fixtures keep their distinct colours")
				var black_surfaces := 0
				var black_points := PackedVector3Array()
				for surface in fixtures.mesh.get_surface_count():
					var material := fixtures.mesh.surface_get_material(surface) as StandardMaterial3D
					var key := material.resource_name.get_slice(".", 0)
					if key == "Masking" and material.albedo_color == Color.BLACK and material.transparency == BaseMaterial3D.TRANSPARENCY_DISABLED:
						black_surfaces += 1
						black_points = fixtures.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
				check(black_surfaces == 1, "Both black surfaces share one opaque digital-black draw")
				for side in [-1.0, 1.0]:
					for y in [Blueprint.SCREEN_BOTTOM, Blueprint.SCREEN_BOTTOM + Blueprint.SCREEN_HEIGHT]:
						var edge := Vector3(side * Blueprint.SCREEN_WIDTH * .5, y, screen.z - .06)
						check(_has_vertex(black_points, edge), "Black screen backing reaches %s" % edge)
					check(_has_vertex(black_points, Vector3(side * Blueprint.ROOM_HALF_WIDTH, 0, screen.z - .12)),
						"Black surround reaches the wall on side %d" % side)
			if not chunks.is_empty():
				var chunk: MeshInstance3D = chunks[0]
				var arrays: Array = chunk.mesh.surface_get_arrays(0)
				var material := chunk.mesh.surface_get_material(0) as StandardMaterial3D
				check(material.albedo_texture != null and arrays[Mesh.ARRAY_COLOR] != null and not arrays[Mesh.ARRAY_COLOR].is_empty(),
					"Seat chunks combine a chair texture with per-vertex baked hall lighting")
			var chair := _seat_bounds(near, vector(_seat(data, "A01").eye_position))
			check(chair.size.x > 0.85 and chair.size.x <= 0.91 and chair.size.z > 0.6 and chair.size.z <= 0.805,
				"Actual GLB chair plus its shared console spans one 0.9m pitch and 0.80m depth: %s" % chair.size)
			check(chair.size.y > 1.0 and chair.size.y <= 1.17, "Actual high-back chair height remains human-sized: %s" % chair.size)
			loaded.free()
	check(triangles > 0 and triangles < 1000000, "Both chair detail levels together stay below 1,000,000 stored triangles")
	check(surfaces <= 200, "Auditorium stores at most 200 surfaces")
	check(FileAccess.get_file_as_bytes(MODEL).size() < 28 * 1024 * 1024, "Baked GLB with real scans stays below 28 MiB")
	var textures := Array(DirAccess.get_files_at("res://environments/grand_cinema")).filter(
		func(file: String): return file.get_extension() in ["jpg", "png"])
	check(textures.size() >= 9 and "cinema_light.jpg" in textures, "Scans, chair texture and light bake are all extracted")
	for texture in textures:
		var settings := FileAccess.get_file_as_string("res://environments/grand_cinema/%s.import" % texture)
		check("compress/mode=2" in settings and "mipmaps/generate=true" in settings,
			"Extracted %s imports VRAM-compressed with mipmaps for headsets" % texture)
	var manifest_json: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://environments/grand_cinema/manifest.json"))
	var expected_json: Variant = JSON.parse_string(JSON.stringify(data, "\t", false))
	check(manifest_json is Dictionary and manifest_json == expected_json, "Committed manifest matches its source blueprint")
	if failures.is_empty():
		print("CINEMA_GEOMETRY_OK checks=%d triangles=%d surfaces=%d default_fov=%.3f rear_fov=%.3f rake=%.3f rear_clearance=%.3f flat_clearance=%.4f curved_clearance=%.4f" % [checks,
			triangles, surfaces, preferred_fov, last_fov, rake, rear_sightline_clearance, flat_clearance, curved_clearance])
		quit(0)
	else:
		for failure in failures:
			push_error(failure)
		print("CINEMA_GEOMETRY_FAILED %d/%d" % [failures.size(), checks])
		quit(1)

func _has_vertex(vertices: PackedVector3Array, point: Vector3) -> bool:
	for vertex in vertices:
		if vertex.is_equal_approx(point): return true
	return false

func _meshes(node: Node) -> Array:
	var found: Array = [node] if node is MeshInstance3D else []
	for child in node.get_children():
		found.append_array(_meshes(child))
	return found

## Separate flat pieces of a surface: vertices joined by shared triangles.
func _pieces(vertices: PackedVector3Array, indices: PackedInt32Array) -> Array[PackedVector3Array]:
	var root := range(vertices.size())
	var find := func(i: int) -> int:
		while root[i] != i: i = root[i]
		return i
	for t in range(0, indices.size(), 3):
		var a: int = find.call(indices[t])
		for k in [1, 2]: root[find.call(indices[t + k])] = a
	var groups := {}
	for i in vertices.size():
		var a: int = find.call(i)
		var group: PackedVector3Array = groups.get(a, PackedVector3Array())
		group.append(vertices[i])
		groups[a] = group
	var out: Array[PackedVector3Array] = []
	out.assign(groups.values())
	return out

# Check the exported surfaces, including the rake, rather than just the builder's parameters.
func _check_ceiling(hall: MeshInstance3D, fixtures: MeshInstance3D, data: Dictionary, flat_z: float, corner_z: float) -> void:
	var panels := {}
	var lights := {}
	var points := PackedVector3Array()
	var pitch: float = data.room.depth / 7.0
	for node: MeshInstance3D in [hall, fixtures]:
		for surface in node.mesh.get_surface_count():
			var key := node.mesh.surface_get_material(surface).resource_name.get_slice(".", 0)
			if key not in ["HallCloud", "Star"]: continue
			var arrays: Array = node.mesh.surface_get_arrays(surface)
			var vertices: PackedVector3Array = node.transform * arrays[Mesh.ARRAY_VERTEX]
			if key == "Star":
				# Three kinds share this draw: strips and can lights in the rafts, and the two
				# long housings that wash the side walls.
				var strips := PackedVector3Array()
				var cans := 0
				var washers := 0
				for piece: PackedVector3Array in _pieces(vertices, arrays[Mesh.ARRAY_INDEX]):
					var box := AABB(piece[0], Vector3.ZERO)
					for p: Vector3 in piece: box = box.expand(p)
					if box.size.z > 5.0: washers += 1
					elif box.size.x < .2: cans += 1
					else: strips.append_array(piece)
				check(cans == 30 and washers == 2, "Two can lights in each raft and one lamp housing along either wall %d/%d" % [cans, washers])
				points.append_array(vertices)
				vertices = strips
			else:
				var fill: PackedColorArray = arrays[Mesh.ARRAY_COLOR] if arrays[Mesh.ARRAY_COLOR] != null else PackedColorArray()
				var lit := false
				var shaded := false
				for color in fill:
					if color.r > .75: lit = true
					if color.r < .20: shaded = true
				check(fill.size() == vertices.size() and lit and shaded, "Felt retains lit and shaded bevels after GLB export")
				points.append_array(vertices)
			for p: Vector3 in vertices:
				var z: float = p.z - data.design.room_front
				var row := roundi(z / pitch) - 2
				var roof := lerpf(data.room.height, data.design.ceiling_rear, z / data.room.depth)
				# Measure drop from the sloped roof so bounds do not conflate rake and thickness.
				var point := Vector3(p.x, roof - p.y, p.z)
				# The middle panel is wider. Split inside the gap (5.63 to 6.49 m).
				var lane := 0 if absf(p.x) < 6.0 else int(signf(p.x))
				var cell := Vector2i(lane, row)
				if key == "HallCloud":
					var bounds: AABB = panels.get(cell, AABB(point, Vector3.ZERO))
					panels[cell] = bounds.expand(point)
				else:
					var slot := Vector3i(lane, row, -1 if p.x < lane * 11.05 else 1)
					var bounds: AABB = lights.get(slot, AABB(point, Vector3.ZERO))
					lights[slot] = bounds.expand(point)
	check(panels.size() == 15 and lights.size() == 20, "Five rows of three rafts and twenty outer light strips")
	for row in 5:
		var middle: AABB = panels.get(Vector2i(0, row), AABB())
		check(middle.size.x > 11 and middle.position.z > Blueprint.SCREEN_Z + 7, "Clear apron and wide centre raft %d" % row)
		for side in [-1, 1]:
			var outer: AABB = panels.get(Vector2i(side, row), AABB())
			check(outer.size.x > 9 and outer.position.z > Blueprint.SCREEN_Z + 7 and
				absf(outer.end.y - middle.end.y - .47) < .005, "Raised centre and clear outer raft %s/%s" % [row, side])
			for half in [-1, 1]:
				var strip: AABB = lights.get(Vector3i(side, row, half), AABB())
				check(strip.size.x > 2 and strip.size.z < .1 and strip.size.y < .002 and absf(strip.get_center().x) > 8
					and absf(strip.end.y - outer.end.y - .03) < .002, "Paired flush lights clear the felt %s/%s/%s" % [row, side, half])

	# Extend the closest top corner across the whole width. Each vertex must
	# clear this plane, which also bounds every point of its triangle.
	var top: float = data.screen.position[1] + data.screen.height * .5
	for screen_z: float in [flat_z, corner_z]:
		var clearance := INF
		for seat: Dictionary in data.seats:
			var eye := vector(seat.eye_position)
			var slope := (top - eye.y) / (eye.z - screen_z)
			for p: Vector3 in points:
				clearance = minf(clearance, p.y - (eye.y + (eye.z - p.z) * slope))
		print("Minimum ceiling clearance above sightlines at screen z=%.3f: %.3f m" % [screen_z, clearance])
		check(clearance > 0.0 and clearance < INF, "All seats see the full upper screen below the suspended panels")

## The low walls behind the chairs. Their size and extent are the user's decision.
func _check_row_walls(data: Dictionary, screen: Vector3) -> void:
	var walls: Array = data.colliders.filter(func(bounds: Dictionary) -> bool: return str(bounds.id).begins_with("row_wall_"))
	check(walls.size() == 13, "Every deck edge from row B to row N carries a low wall")
	for hall in ["scope_cinema", "studio_cinema"]:
		check(Blueprint.manifest(hall).colliders.all(func(bounds: Dictionary) -> bool: return not str(bounds.id).begins_with("row_wall_")),
			hall + " has no low walls")
	for index in walls.size():
		var row := index + 2
		var low := vector(walls[index].min)
		var high := vector(walls[index].max)
		var seat := _seat(data, "%s12" % String.chr(64 + row))
		var ahead := vector(_seat(data, "%s12" % String.chr(63 + row)).eye_position)
		var eye := vector(seat.eye_position)
		var level := float(seat.exit_position[1])
		check(is_equal_approx(high.y, level + 0.45) and is_equal_approx(low.y, level - float(data.design.row_riser)),
			"Row %d low wall runs from the deck ahead to 0.45 m above its own" % row)
		check(is_equal_approx(low.x, -11.3) and is_equal_approx(high.x, 11.3) and is_equal_approx(high.z - low.z, 0.08),
			"Row %d low wall is 0.08 m deep and closes the whole row" % row)
		check(is_equal_approx(low.z, ahead.z + Blueprint.SEAT_LINE_FROM_EYE + Blueprint.SEAT_REAR),
			"Row %d low wall starts where the chair backs ahead end" % row)
		check(float(seat.exit_position[2]) - high.z >= 0.40, "Row %d leaves standing room behind its low wall" % row)
		for lean in [0.0, 0.10]:
			var from := eye + Vector3(0, 0, lean)
			for z in [low.z, high.z]:
				var line := lerpf(Blueprint.SCREEN_BOTTOM, from.y, (z - screen.z) / (from.z - screen.z))
				check(line >= high.y, "Row %d sees the foot of the picture over its low wall, leaning %.2f: %.3f" % [row, lean, line - high.y])

func _seat(data: Dictionary, id: String) -> Dictionary:
	for item: Dictionary in data.seats:
		if item.id == id: return item
	return {}

func _check_seat_runs(chunks: Array, data: Dictionary) -> void:
	var by_name := {}
	for chunk: MeshInstance3D in chunks:
		by_name[str(chunk.name)] = chunk
	for row in range(1, 15):
		for run in range(6):
			var count := 3 if run == 5 else 4
			var first_id := "%s%02d" % [String.chr(64 + row), 4 * run + 1]
			var eye := vector(_seat(data, first_id).eye_position)
			var origin := eye + Vector3((count - 1) * Blueprint.SEAT_PITCH * 0.5, -Blueprint.SEATED_EYE_HEIGHT, Blueprint.SEAT_LINE_FROM_EYE)
			for detail in ["near", "far"]:
				var key := "Seats_%02d%s_%s" % [row, String.chr(65 + run), detail]
				var chunk: MeshInstance3D = by_name.get(key)
				check(chunk != null and chunk.transform.origin.distance_to(origin) < 0.002,
					"%s switches detail at the centre of its actual seats" % key)
				if chunk == null: continue
				# Only the headrests come within 10 cm of eye height. Measure their
				# actual positions so a correct pivot cannot hide a shifted mesh.
				var backs := {}
				for surface in chunk.mesh.get_surface_count():
					var vertices: PackedVector3Array = chunk.mesh.surface_get_arrays(surface)[Mesh.ARRAY_VERTEX]
					for local: Vector3 in vertices:
						var point := chunk.transform * local
						if point.y < eye.y - 0.10: continue
						var slot := roundi((point.x - eye.x) / Blueprint.SEAT_PITCH)
						var bounds: AABB = backs.get(slot, AABB(point, Vector3.ZERO))
						backs[slot] = bounds.expand(point)
				check(backs.size() == count, "%s contains %d chair backs" % [key, count])
				for slot in range(count):
					var back: AABB = backs.get(slot, AABB())
					check(back.size.x > 0.5 and absf(back.get_center().x - (eye.x + slot * Blueprint.SEAT_PITCH)) < 0.005
						and back.position.z > eye.z and back.end.y <= origin.y + Blueprint.SEAT_BACK_TOP,
						"%s chair %d has its headrest centred behind the eye and within the sightline envelope" % [key, slot + 1])

func _seat_bounds(chunks: Array, eye: Vector3) -> AABB:
	var minimum := Vector3(INF, INF, INF)
	var maximum := -minimum
	for chunk: MeshInstance3D in chunks:
		var arrays := chunk.mesh.surface_get_arrays(0)
		for local: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			var point := chunk.transform * local
			if point.x > eye.x - 0.55 and point.x < eye.x + 0.36 and absf(point.z - (eye.z + 0.10)) < 0.5 and point.y < eye.y:
				minimum = minimum.min(point)
				maximum = maximum.max(point)
	return AABB(minimum, maximum - minimum)
