extends SceneTree
## godot_console --headless --xr-mode off --path app/godot --script <absolute script> -- [skin id]
## Check the installed room and its real interaction targets, including a film at 0.6 m.
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
const Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
const Film := preload("res://environments/magic_cottage/film_screen.gd")
const POSE := Transform3D(Basis.IDENTITY, Workshop.SEAT)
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
		for pane in w.sky_panes:
			check(pane.visible == (style == ""), "Window visibility after switching to " + style)
		for part in ["Planter", "Jug"]:
			var node: MeshInstance3D = w.models.get_node(part)
			if not origins.has(part): origins[part] = node.transform
			check(node.mesh != null and node.transform.is_equal_approx(origins[part]), part + " changed on swap")
		for lift: float in [0., Workshop.LIFT_MAX]:
			# Check the bud at rest and a mature specimen on the raised seat.
			w.archive.effective_ms = 0 if lift == 0. else w.archive.FULL
			w.set_seat_lift(lift, true)
			w.tick(.016, w.archive.last_ms, POSE)
			layout(lift, style != "")
			if style != "":
				interact()
				near_screen()
		w.set_seat_lift(0., true)
	w.free()
	print("SKIN LAYOUT checks ", checks, " failures ", errors)
	quit(1 if errors else 0)

func ray(point: Vector3) -> Array:
	return [POSE.origin, (w.room.to_global(point) - POSE.origin).normalized()]

func layout(lift: float, skin: bool) -> void:
	var anchors := {"Plant": Workshop.SOIL, "Jug": w.homes.Jug, "Ball": Workshop.BALL + Vector3.UP * lift}
	if skin: anchors.Home = Workshop.HOME_BALL + Vector3.UP * lift
	var label := "%s lift=%.1f " % [w.style if skin else "attic", lift]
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
	for i in 62:
		w.aim(other, ray(w.plant.position), .016, true)
		w.tick(.016, w.archive.last_ms, POSE)
	check(w.streams.has(other) and w.archive.wet, "Water a held plant")
	check(w.release(other, null) and not w.streams.has(other), "Put down the jug while holding the pot")
	check(w.release(HAND, at) and w.pot_hand.is_empty(), "Release pot")
	for i in 100: w.tick(.016, w.archive.last_ms, POSE)
	check(w.plant.position.is_equal_approx(Workshop.SOIL) and w.models.get_node("Planter").position.is_equal_approx(w.homes.Planter), "Pot returns")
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
