extends SceneTree
## godot_console --headless --xr-mode off --path app/godot --script <absolute script> -- [skin id]
## Check the installed room and its real interaction targets, including a film at 0.6 m.
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
const Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
const Film := preload("res://environments/magic_cottage/film_screen.gd")
const POSE := Transform3D(Basis.IDENTITY, Workshop.SEAT)
const Placement := preload("res://scripts/seat_placement.gd")
const HAND := "left_hand"
var errors := 0
var checks := 0
var w := Workshop.new()

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		push_error(message)

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var styles := PackedStringArray(Skins.SKINS.keys()) if args.is_empty() else args
	styles.insert(0, "")
	styles.append("")
	w.archive.directory = ProjectSettings.globalize_path("res://../../build/skin-layout/journal").simplify_path()
	root.add_child(w)
	w.align_to(POSE)
	var origins := {}
	for style: String in styles:
		w.set_style(style)
		check(w.style == style, "Missing skin " + style)
		check(w.has_landscape and w.models.has_node("Landscape"), "Full scenery in " + style)
		check_motion(style)
		for pane in w.sky_panes:
			check(pane.visible == (style == ""), "Window visibility after switching to " + style)
		for part in ["Planter", "Jug"]:
			var node: MeshInstance3D = w.models.get_node(part)
			if not origins.has(part): origins[part] = node.transform
			check(node.mesh != null and node.transform.is_equal_approx(origins[part]), part + " changed on swap")
			if not style.is_empty():
				check(node.mesh.get_surface_count()==1 and node.get_active_material(0).shader==preload("res://environments/magic_cottage/keepsakes/vessels.gdshader"),style+" vessel batch "+part)
				var packed := node.mesh.surface_get_arrays(0)
				var vertices: PackedVector3Array = packed[Mesh.ARRAY_VERTEX]
				var tip := Workshop.Vessels.LIP if part=="Jug" else Workshop.SOIL-node.position
				var distance := 100.
				for v in vertices: distance = minf(distance,v.distance_to(tip))
				check(distance<.002,style+" vessel registration "+part)
				check(absf(node.position.y+node.get_aabb().position.y-1.13)<.003,style+" bench "+part)
				check(packed[Mesh.ARRAY_INDEX].size()<=1650,style+" bench geometry "+part)
				var close: Mesh = w.close_vessels[part]
				check(close.surface_get_array_index_len(0)<=9000,style+" hand geometry "+part)
				check(close.surface_get_array_index_len(0)>packed[Mesh.ARRAY_INDEX].size(),style+" detail "+part)
		for lift: float in [0., Workshop.LIFT_MAX]:
			# Check the bud at rest and a mature specimen on the raised seat.
			w.archive.effective_ms = 0 if lift == 0. else w.archive.FULL
			w.set_seat_lift(lift, true)
			for posture in ["recline", "lie", "sit"]:
				var offset := Placement.offset(posture)
				w.align_to(POSE, 0., offset)
				w.tick(.016, w.archive.last_ms, POSE)
				check(w.room.to_local(POSE.origin).is_equal_approx(Workshop.SEAT + offset + Vector3.UP * lift), style + " anchored " + posture)
				layout(lift, style != "", posture)
			if style != "":
				interact()
				near_screen()
		w.set_seat_lift(0., true)
	w.free()
	print("SKIN LAYOUT checks ", checks, " failures ", errors)
	quit(1 if errors else 0)

func check_motion(style: String) -> void:
	if style.is_empty():
		check(not w.outdoor_motion and w.moving_materials.is_empty(), "No stale landscape animation in the observatory")
		return
	var landscape := w.models.get_node("Landscape") as MeshInstance3D
	check(landscape.mesh.get_surface_count() == 2 and w.outdoor_motion != null, style + " requires one moving batch")
	if w.outdoor_motion == null: return
	var expected := 2
	if style in ["desert_tent","deep_sea"]: expected = 3
	if style == "snow_cabin": expected = 5
	if style == "sun_temple": expected = 5
	check(w.vista != null and w.has_relief,style + " missing environment")
	check(w.moving_materials.size() == expected, style + " indoor effects")
	check(w.outdoor_motion != landscape.mesh.surface_get_material(1), style + " local clock")
	var start := w.outdoor_time
	w.visible = false
	w.tick(.12,0,null)
	check(w.outdoor_time == start, style + " clock hidden")
	w.visible = true
	w.tick(.5,0,null)
	check(is_equal_approx(w.outdoor_time-start,.5), style + " idle motion")
	w.set_film(true)
	w.tick(.1,0,null)
	check(w.outdoor_activity < 1. and w.outdoor_activity > .32 and w.outdoor_time>start+.5, style + " smooth handoff")
	w.tick(2.,0,null)
	start = w.outdoor_time
	w.tick(1.,0,null)
	check(is_equal_approx(w.outdoor_time-start,.558), style + " film speed")
	w.fade_lights(.25,2.)
	for mat in w.moving_materials:
		check(is_equal_approx(mat.get_shader_parameter("scene_time"), w.outdoor_time), style + " shared time")
		check(is_equal_approx(mat.get_shader_parameter("activity"),.32), style + " film activity")
		var light: Vector3 = mat.get_shader_parameter("room_light")
		check(light.is_equal_approx(Vector3.ONE*pow(w.brightness*.25,1.23)), style + " follows room light")
	w.set_film(false)
	w.fade_lights(1.,2.)
	w.tick(2.,0,null)
	check(w.outdoor_activity == 1., style + " activity restored")

func ray(point: Vector3) -> Array:
	return [POSE.origin, (w.room.to_global(point) - POSE.origin).normalized()]

func layout(lift: float, skin: bool, posture: String) -> void:
	var anchors := {"Plant": Workshop.SOIL, "Jug": w.homes.Jug, "Ball": Workshop.BALL + Vector3.UP * lift}
	if skin: anchors.Home = Workshop.HOME_BALL + Vector3.UP * lift
	var label := "%s %s lift=%.1f " % [w.style if skin else "attic", posture, lift]
	check(w.home_ball.visible == skin and w.targets.has("Home") == skin, label + "home ball")
	var eye := w.room.to_local(POSE.origin)
	var blocked := {}
	# The logical picker only compares the hit spheres and the film. Check solid furniture
	# independently against the entire segment, including the floating settle.
	for node: MeshInstance3D in w.models.find_children("*", "MeshInstance3D", true, false):
		if node.name in [&"Planter", &"Jug"] or not node.mesh or not node.is_visible_in_tree(): continue
		var faces := (w.room.global_transform.affine_inverse() * node.global_transform) * node.mesh.get_faces()
		for key in anchors:
			for i in range(0, faces.size(), 3):
				if Geometry3D.segment_intersects_triangle(eye, anchors[key], faces[i], faces[i+1], faces[i+2]) != null:
					blocked[key] = node.name
					break
	print("SKIN LAYOUT ", label, "blocked ", blocked)
	check(blocked.is_empty(), label + "occluded " + str(blocked))
	for key in anchors:
		var node := w.hover_node(key)
		check(node != null and node.is_visible_in_tree() and node.position.is_equal_approx(anchors[key]), label + key + " origin")
		check(w.targets.has(key) and anchors[key].is_equal_approx(w.targets[key][0] + w.node_offset(key)), label + key + " target")
		check(w.target(ray(anchors[key])) == key, label + key + " idle hit")
	w.film_pose = Film.HOME
	w.film_size = Vector2(4.5, 4.5 * 9. / 16.)
	w.set_film(true)
	for key in anchors:
		check(w.target(ray(anchors[key])) == key, label + key + " movie hit")
	w.set_film(false)

func interact() -> void:
	var at := ray(Workshop.SOIL)
	check(w.press(HAND, at) and w.pot_hand == HAND, "Grab pot")
	# The held pot's hit sphere is large at arm's length. The left hand
	# keeps it to the left, away from the right hand's path to the jug.
	var in_front := [POSE.origin + Vector3(-.25, -.08, 0.), Vector3.FORWARD]
	for i in 70:
		w.aim(HAND, in_front, .016, true)
		w.tick(.016, w.archive.last_ms, POSE)
	check(w.plant.global_position.distance_to(POSE.origin) < .52, "Pot reaches the viewer")
	var other := "right_hand"
	check(w.press(other, ray(w.homes.Jug)), "Take the jug with the free hand")
	check(w.held[other].node.mesh==w.close_vessels.Jug and w.models.get_node("Planter").mesh==w.close_vessels.Planter,"Near meshes on both hands")
	check(w.models.get_node("Planter").get_surface_override_material(0)!=null,"Preserve planter lighting")
	for i in 62:
		w.aim(other, ray(w.plant.position), .016, true)
		w.tick(.016, w.archive.last_ms, POSE)
	check(w.streams.has(other) and w.archive.wet, "Water a held plant")
	check(w.release(other, null) and not w.streams.has(other), "Put down the jug while holding the pot")
	check(w.release(HAND, at) and w.pot_hand.is_empty(), "Release pot")
	for i in 100: w.tick(.016, w.archive.last_ms, POSE)
	check(w.plant.position.is_equal_approx(Workshop.SOIL) and w.models.get_node("Planter").position.is_equal_approx(w.homes.Planter), "Pot returns")
	check(w.bench_pot==null and w.models.get_node("Planter").mesh!=w.close_vessels.Planter,"Restore bench mesh")
	check(w.press(HAND, ray(w.homes.Jug)) and w.held.has(HAND), "Grab jug")
	for i in 62: w.aim(HAND, at, .016, true)
	check(w.streams.has(HAND) and w.archive.wet and w.pearls.get_child_count() > 0, "Pour onto plant")
	check(w.release(HAND, at) and not w.held.has(HAND) and w.models.get_node("Jug").visible, "Jug returns")

func near_screen() -> void:
	var destination := w.next_style
	w.film_pose.origin.z = Film.SEAT.z - .6
	w.set_film(true)
	check(not w.ball.visible and not w.targets.has("Ball"), "No glass or shortcut cutting into the film")
	check(w.target(ray(w.ball.position)).is_empty(), "Clicking on a film never activates the hidden ball")
	w.film_pose.origin.z = Film.SEAT.z - .75
	check(not w.home_ball.visible and not w.targets.has("Home"), "Home ball also clears a film")
	for sphere in [w.ball, w.home_ball]:
		for part in sphere.get_meta("stand"): check(not part.visible, "Stand follows the ball")
	w.film_size *= .2
	check(w.ball.visible and w.home_ball.visible, "Narrow picture clears both balls")
	w.film_size *= 5.
	w.film_pose = Film.HOME
	check(w.targets.has("Ball") and w.targets.has("Home"), "Moving the film back restores both targets")
	w.film_pose.origin.z = Film.SEAT.z - .75
	w.set_film(false)
	check(w.target(ray(w.ball.position)) == "Ball" and w.target(ray(w.home_ball.position)) == "Home", "Ball hits after playback")
	check(w.next_style == destination, "Moving the screen does not change the next room")
	w.film_pose = Film.HOME
