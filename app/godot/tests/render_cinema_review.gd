extends SceneTree
## Same viewpoints before and after a rebuild, measured from each room's own seats
## and floors so a change of rake or chair moves the camera with it.
## godot --path app/godot --script res://tests/render_cinema_review.gd -- tag=before halls=grand,scope
const Room := preload("res://scripts/environments/cinema_environment.gd")
const PICTURE := "res://backgrounds/previews/belfast.jpg"
const FilmSampler := preload("res://scripts/environments/cinema_film_light.gd")
const SIZE := Vector2i(1600, 1200)
## Average linear colours of the test picture's left, centre and right thirds.
const DIM := 0.85

var failures := 0
var viewport: SubViewport
var room: Node3D
var rig: Node3D
var camera: Camera3D
var picture: MeshInstance3D
var folder := ""
var report := {}

func _initialize() -> void: call_deferred("_run")

func _option(name: String, fallback: String) -> String:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(name + "="): return argument.trim_prefix(name + "=")
	return fallback

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("The review needs a graphics window")
		quit(2)
		return
	folder = ProjectSettings.globalize_path("res://../../build/output/cinema-review").path_join(_option("tag", "now"))
	DirAccess.make_dir_recursive_absolute(folder)
	viewport = SubViewport.new()
	viewport.size = SIZE
	viewport.own_world_3d = true
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	rig = Node3D.new()
	camera = Camera3D.new()
	camera.near = .05
	camera.far = 120.
	viewport.add_child(rig)
	rig.add_child(camera)
	picture = MeshInstance3D.new()
	picture.mesh = QuadMesh.new()
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.albedo_texture = load(PICTURE)
	material.albedo_color = Color(DIM, DIM, DIM)
	picture.material_override = material
	viewport.add_child(picture)
	# "gpu=Adreno (TM) 650" shows what the older headsets draw.
	preload("res://scripts/environments/cinema_near_seats.gd").assumed_adapter = _option("gpu", "")
	var wanted := _option("only", "")
	for hall in _option("halls", "grand,scope,studio,vhs").split(","):
		await _hall(hall + "_cinema", wanted)
	var file := FileAccess.open(folder.path_join("report.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "  "))
	file.close()
	viewport.free()
	quit(1 if failures else 0)

func _hall(id: String, wanted: String) -> void:
	if room: room.free()
	room = Room.new()
	room.hall_id = id
	viewport.add_child(room)
	room.configure(rig, camera)
	room.select(true)
	var deadline := Time.get_ticks_msec() + 45000
	while not room.active and room.error.is_empty() and Time.get_ticks_msec() < deadline: await process_frame
	if not room.active:
		push_error("%s: %s" % [id, room.error])
		failures += 1
		return
	room.set_process(false)
	var screen: Dictionary = room._manifest.screen
	var centre := Vector3(screen.position[0], screen.position[1], screen.position[2])
	var photo: Texture2D = picture.material_override.albedo_texture
	var aspect := 16. / 9. if id != "scope_cinema" else 2.39
	if id == "vhs_cinema": aspect = 4. / 3.
	picture.position = centre + Vector3(0, 0, .02)
	var film := _strips(photo, _fit(screen, aspect))
	var stats := {"nodes": 0, "triangles": 0, "views": {}}
	for node in room._model.find_children("*", "MeshInstance3D", true, false):
		stats.nodes += 1
		for surface in node.mesh.get_surface_count():
			var count: int = node.mesh.surface_get_array_index_len(surface)
			stats.triangles += (count if count > 0 else node.mesh.surface_get_array_len(surface)) / 3
	for view in _views(id, centre, screen):
		if not wanted.is_empty() and not view[0] in wanted.split(","): continue
		camera.global_position = view[1]
		camera.look_at(view[2], Vector3.UP if absf((view[2] - view[1]).normalized().y) < .98 else Vector3.FORWARD)
		camera.fov = view[3]
		# Sight lines are judged with the picture that reaches lowest.
		_fit(screen, screen.aspect_ratio if str(view[0]).begins_with("sight-") else aspect)
		for mode in ["on", "film"]:
			if mode not in view[4]: continue
			room._light_mix = 1. if mode == "on" else 0.
			room._light_target = room._light_mix
			picture.visible = mode == "film" or view[0] == "seat-screen"
			room.set_film_light(film if picture.visible else [Color.BLACK, Color.BLACK, Color.BLACK])
			room._apply_lighting()
			for i in 3: await process_frame
			await RenderingServer.frame_post_draw
			var name := "%s-%s-%s" % [id.trim_suffix("_cinema"), view[0], mode]
			viewport.get_texture().get_image().save_jpg(folder.path_join(name + ".jpg"), .93)
			stats.views[view[0] + "-" + mode] = {
				"draws": viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_DRAW_CALLS_IN_FRAME),
				"triangles": viewport.get_render_info(Viewport.RENDER_INFO_TYPE_VISIBLE, Viewport.RENDER_INFO_PRIMITIVES_IN_FRAME)}
	report[id] = stats
	print(id, " ", JSON.stringify(stats))

## Sizes the picture and lets the photograph fill it without stretching.
func _fit(screen: Dictionary, aspect: float) -> Vector2:
	var width := minf(screen.width, screen.height * aspect)
	picture.mesh.size = Vector2(width, width / aspect)
	var source: Vector2 = picture.material_override.albedo_texture.get_size()
	var fill := Vector2(1., source.x / source.y / aspect) if source.x / source.y < aspect else Vector2(aspect / (source.x / source.y), 1.)
	picture.material_override.uv1_scale = Vector3(fill.x, fill.y, 1.)
	picture.material_override.uv1_offset = Vector3((1. - fill.x) * .5, (1. - fill.y) * .5, 0.)
	return fill

## Average linear colour behind each vertical third, as the player samples it.
func _strips(photo: Texture2D, fill: Vector2) -> Array:
	var image := photo.get_image()
	if image.is_compressed(): image.decompress()
	image.convert(Image.FORMAT_RGB8)
	var area := Rect2i(Vector2i(Vector2(image.get_size()) * (Vector2.ONE - fill) * .5), Vector2i(Vector2(image.get_size()) * fill))
	image = image.get_region(area)
	image.resize(3, 1, Image.INTERPOLATE_LANCZOS)
	var colors := []
	for i in 3: colors.append((image.get_pixel(i, 0) * Color(DIM, DIM, DIM)).srgb_to_linear() * (1. / FilmSampler.REFERENCE))
	return colors

func _floor_at(x: float, z: float) -> float:
	for area in room._manifest.walkable:
		if x >= area.min[0] and x <= area.max[0] and z >= area.min[2] and z <= area.max[2]: return area.height
	return 0.

func _stand(x: float, z: float, height := 1.65) -> Vector3:
	return Vector3(x, _floor_at(x, z) + height, z)

func _eye(id: String) -> Vector3:
	for seat in room._manifest.seats:
		if seat.id == id: return Vector3(seat.eye_position[0], seat.eye_position[1], seat.eye_position[2])
	failures += 1
	return Vector3.ZERO

func _views(id: String, centre: Vector3, screen: Dictionary) -> Array:
	var both := ["on", "film"]
	var lit := ["on"]
	var eye := _eye(room._manifest.default_seat)
	var spot := _option("spot", "").split_floats(",", false)
	var extra := []
	if spot.size() == 7:
		extra.append(["spot", eye + Vector3(spot[0], spot[1], spot[2]), eye + Vector3(spot[3], spot[4], spot[5]), spot[6], both])
	if id == "vhs_cinema":
		return extra + [
			["turn-left", eye, eye + Vector3(-1., .0, -.45), 95., lit],
			["turn-right", eye, eye + Vector3(1., .0, -.45), 95., lit],
			["turn-back", eye, eye + Vector3(.35, 0., 1.), 95., lit],
			["turn-up", eye, eye + Vector3(0., .75, -1.), 95., lit],
			["seat-screen", eye, centre, 80., both],
			["seat-down", eye, eye + Vector3(0, -.8, -.75), 75., both],
			["seat-left", eye, eye + Vector3(-1.2, -.35, -.35), 80., both],
			["seat-right", eye, eye + Vector3(1.2, -.35, -.5), 80., both],
			["seat-behind", eye, eye + Vector3(.5, -.4, 1.), 80., lit],
			["overview", Vector3(1.23, 1.60, 2.52), Vector3(-.20, .96, .64), 80., both],
			["opposite", Vector3(-1.51, 1.50, 2.72), Vector3(.26, 1.01, .52), 80., both],
			["chair", Vector3(-1.52, 1.19, 1.84), Vector3(0, .59, 1.7), 70., lit],
			["table", eye, Vector3(0, .40, .98), 45., lit],
			["ceiling", eye, Vector3(.2, 2.42, .3), 80., lit],
			# Leaning in, or walking up to things: half a metre away.
			["near-tissue", Vector3(-.30, .74, 1.46), Vector3(-.33, .44, 1.085), 40., both],
			["near-table", Vector3(.12, .78, 1.42), Vector3(.16, .41, 1.0), 48., both],
			["near-knob", Vector3(-.48, .88, .46), Vector3(-.58, .74, 0), 34., both],
			["near-panel", Vector3(.34, .84, .50), Vector3(.38, .68, 0), 40., both],
			["near-recorder", Vector3(.12, .66, .72), Vector3(.06, .40, .10), 48., both],
			["near-lamp", Vector3(1.02, 1.10, .34), Vector3(1.38, .92, -.24), 48., both],
			["near-arm", Vector3(.12, 1.10, 1.95), Vector3(.52, .62, 1.78), 55., both],
		]
	var design: Dictionary = room._manifest.design
	var row: int = room._manifest.seats.filter(func(s): return s.id == room._manifest.default_seat)[0].row
	var column: int = (int(design.seats_per_row) + 1) / 2
	var ahead := _eye("%s%02d" % [String.chr(64 + row - 1), column])
	var side_x := (float(design.platform_half_width) + float(design.aisle_outer_x)) * .5
	var half: float = design.room_half_width
	var back: float = design.room_back
	var end_seat := _eye("%s%02d" % [String.chr(64 + row), int(design.seats_per_row)])
	var last := _eye("%s%02d" % [String.chr(64 + int(design.row_count)), column])
	var sight := []
	if float(design.get("row_wall_height", 0.)) > 0.:
		# Over the low wall: sitting upright, and with the head right back against the rest.
		for id_ in ["I12", "N12"]:
			var from := _eye(id_)
			for lean in [["upright", 0.], ["leaned", .19]]:
				var at := from + Vector3(0, 0, lean[1])
				sight.append(["sight-%s-%s" % [str(id_).to_lower(), lean[0]], at, Vector3(0, centre.y, centre.z), 70., ["film"]])
	return extra + sight + [
		# What the hall itself looks like: the first glance around from the seat.
		["turn-left", eye, eye + Vector3(-1., .06, -.45), 95., lit],
		["turn-right", eye, eye + Vector3(1., .06, -.45), 95., lit],
		["turn-back", eye, eye + Vector3(.35, 0., 1.), 95., lit],
		["turn-up", eye, eye + Vector3(0., .75, -1.), 95., lit],
		["last-screen", last, Vector3(0, centre.y, centre.z), 95., both],
		["last-level", last, last + Vector3.FORWARD, 95., both],
		["seat-screen", eye, centre, 80., both],
		# The screen with nothing on it, as the hall is entered.
		["seat-bare", eye, centre, 80., lit],
		["seat-level", eye, eye + Vector3.FORWARD, 80., both],
		["seat-down", eye, eye + Vector3(0, -.95, -1.), 75., both],
		# Within arm's reach: what a viewer sees glancing down, aside and back from the seat.
		["near-lap", eye, eye + Vector3(.02, -.80, -.10), 90., both],
		["near-arm", eye, eye + Vector3(.45, -.50, -.06), 55., both],
		["near-side", eye, eye + Vector3(1., -.42, .10), 75., both],
		["near-back", eye, eye + Vector3(.28, -.12, .45), 85., both],
		["near-lean", eye + Vector3(-.30, -.12, .02), eye + Vector3(-.62, -.55, .02), 65., lit],
		["seat-ahead", eye, ahead + Vector3(0, -.3, .1), 42., both],
		["seat-side", eye, eye + Vector3(3., -.75, -.35), 75., both],
		["seat-behind", eye, eye + Vector3(1.2, .1, 3.), 80., both],
		["chair", ahead + Vector3(1.25, .35, -1.25), ahead + Vector3(.05, -.55, .1), 50., lit],
		["chair-back", ahead + Vector3(-.95, .45, 1.45), ahead + Vector3(0, -.45, .2), 50., lit],
		["front", _stand(half * .25, -1.2), Vector3(0, last.y * .55, last.z * .62), 80., both],
		# The last row from the aisle behind it: nothing shades those backs.
		["rear-seat", Vector3(last.x - .55, last.y + .45, last.z + 1.45), last + Vector3(0, -.62, .2), 60., both],
		["rear-corner", _stand(half - 2.2, back - 1.4), Vector3(-half * .25, last.y * .45, 4.), 80., both],
		["aisle", _stand(side_x, end_seat.z + 1.4), end_seat + Vector3(.4, -.8, -2.6), 72., both],
		["aisle-down", _stand(side_x, end_seat.z + .6), Vector3(side_x, _floor_at(side_x, 3.), 0.), 75., both],
		["wall", _stand(side_x, end_seat.z), Vector3(half, end_seat.y + .4, end_seat.z + 1.8), 62., both],
		["wall-far", eye, Vector3(half, eye.y + 1.5, eye.z - 6.), 75., both],
		["ceiling", eye, Vector3(0, float(room._manifest.room.height), eye.z - 5.), 80., lit],
		["booth", _stand(0., back - 5.), Vector3(0, last.y + 1.8, back), 65., lit],
		["door", _stand(half * .60, -2.4), Vector3(half, 1.35, 1.2), 62., lit],
		["front-stairs", _stand(half * .40, -2.6), Vector3(side_x + .3, 1.6, 4.), 70., both],
		["second-row", _eye("B%02d" % column), centre, 95., both],
	]
