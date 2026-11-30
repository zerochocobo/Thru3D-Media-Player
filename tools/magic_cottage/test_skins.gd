extends SceneTree
## The attic's skins: the crystal ball walks through every one without going home in between,
## the small ball goes home, and the plant and the jug are there in each.
## Args: <journal dir>
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
const Skins := preload("res://environments/magic_cottage/skins/catalog.gd")
var errors := 0
var checks := 0

func check(ok: bool, reason: String) -> void:
	checks += 1
	if not ok:
		errors += 1
		push_error(reason)

func _initialize() -> void:
	run.call_deferred()

func ray(w: Node, id: String) -> Array:
	var at: Vector3 = w.room.to_global(Vector3(w.targets[id][0]) + w.node_offset(id))
	var from: Vector3 = w.room.to_global(Workshop.SEAT)
	return [from, (at - from).normalized()]

func settle(w: Node) -> void:
	for i in 400:
		w.tick(.02, w.archive.last_ms, Transform3D(Basis.IDENTITY, Workshop.SEAT))
		await process_frame
		if w.swap.is_empty() and w.skin_fade >= 1.: return

func run() -> void:
	var w := Workshop.new()
	w.archive.directory = OS.get_cmdline_user_args()[0]
	root.add_child(w)
	var pose := Transform3D(Basis.IDENTITY, Workshop.SEAT)
	w.align_to(pose)
	w.tick(.01, w.archive.last_ms, pose)
	var names: Array = Skins.SKINS.keys()
	check(names.size() >= 2, "at least two skins are published")
	check(w.style == "" and w.targets.has("Ball") and not w.targets.has("Home") and not w.home_ball.visible, "the attic shows the ball and no way home")
	check(w.target(ray(w, "Ball")) == "Ball", "the ball can be pointed at from the seat")
	var changes: Array = []
	w.style_changed.connect(func(style: String): changes.append(style))
	w.archive.effective_ms = 1500000
	var species: int = w.archive.species
	var seen: Array = []
	for i in names.size():
		var promised: String = w.next_style
		check(w.press("right_hand", ray(w, "Ball")), "pressing the ball is taken")
		w.release("right_hand", ray(w, "Ball"))
		check(not w.press("left_hand", ray(w, "Ball")) or w.swap.to == promised, "a second press while the room changes does not skip a room")
		w.release("left_hand", null)
		await settle(w)
		check(w.style == promised and promised != "", "the ball opens the room it showed: " + promised + " got " + w.style)
		check(not seen.has(w.style), "no room comes twice before all were seen: " + w.style)
		seen.append(w.style)
		check(w.targets.has("Home") and w.home_ball.visible, "a skin shows the way home")
		check(w.targets.has("Jug") and w.targets.has("Plant") and not w.targets.has("Kettle") and not w.targets.has("Atlas"), "a skin keeps the jug and the plant only")
		check(w.target(ray(w, "Plant")) == "Plant" and w.target(ray(w, "Jug")) == "Jug", "plant and jug can be pointed at in " + w.style)
		check(w.archive.species == species and w.plant.visible, "the same plant stands in " + w.style)
		check(w.models.has_node("Fire") and w.models.has_node("Recipe") and w.models.has_node("Dose5"), "attic names still answer in " + w.style)
		check(w.press("right_hand", ray(w, "Jug")) and w.held.has("right_hand"), "the jug can be lifted in " + w.style)
		w.cancel("right_hand")
		check(w.models.has_node("Planter") and w.models.get_node("Planter") is MeshInstance3D and w.models.get_node("Planter").mesh != null, "the pot is its own piece in " + w.style)
		var planter: MeshInstance3D = w.models.get_node("Planter")
		var sided := true
		for s in planter.mesh.get_surface_count():
			var m := planter.mesh.surface_get_material(s)
			if m is BaseMaterial3D and m.cull_mode != BaseMaterial3D.CULL_DISABLED: sided = false
		check(sided, "the pot held up close has no missing faces in " + w.style)
	check(seen.size() == names.size() and changes == seen, "every skin was visited once and reported")
	check(w.next_style != "" and w.next_style != w.style, "after the round the ball offers another room")
	check(w.press("right_hand", ray(w, "Home")), "pressing the small ball is taken")
	w.release("right_hand", null)
	await settle(w)
	check(w.style == "" and w.skin.is_empty() and changes.back() == "", "the small ball goes home to the attic")
	check(w.targets.has("Kettle") and w.targets.has("Atlas") and w.targets.has("Dose0") and not w.targets.has("Home"), "the attic's own things answer again")
	check(w.target(ray(w, "Kettle"), "Kettle") == "Kettle" and w.target(ray(w, "Atlas")) == "Atlas", "kettle and atlas are where they were")
	# The trigger brings the pot and its plant to the hand; letting go sends them home.
	var pot_home: Vector3 = w.models.get_node("Planter").position
	var soil: Vector3 = w.plant.position
	check(not w.grab_pot("left_hand", ray(w, "Kettle")), "pointing elsewhere takes nothing")
	check(w.press("left_hand", ray(w, "Plant")) and w.pot_hand == "left_hand", "the trigger on the plant takes the pot")
	var hand_at: Vector3 = w.room.to_global(Workshop.SEAT + Vector3(-.2, -.2, -.3))
	for i in 80:
		w.aim("left_hand", [hand_at, Vector3(0, 0, -1)], .02)
		w.tick(.02, w.archive.last_ms, pose)
	var near: Vector3 = w.room.to_local(hand_at) + Vector3(0, -.10, -.38)
	check(w.plant.position.distance_to(near) < .02, "the plant comes to the hand: " + str(w.plant.position.distance_to(near)))
	check((w.models.get_node("Planter").position - pot_home).distance_to(w.plant.position - soil) < .001, "the pot moves with its plant")
	check(not w.press("right_hand", ray(w, "Plant")) and not w.owners.has("right_hand"), "one hand holds the pot at a time")
	check(w.release("left_hand", null) and w.pot_hand == "" and not w.release("left_hand", null), "letting go is taken once")
	for i in 120: w.tick(.02, w.archive.last_ms, pose)
	check(w.plant.position.distance_to(soil) < .001 and w.models.get_node("Planter").position.distance_to(pot_home) < .001, "pot and plant are back on the bench")
	w.choose_style(names[0])
	await settle(w)
	check(w.style == names[0], "a style can be chosen by name")
	w.choose_style("no_such_room")
	await settle(w)
	check(w.style == names[0], "an unknown style changes nothing")
	w.free()
	var again := Workshop.new()
	again.archive.directory = OS.get_cmdline_user_args()[0]
	again.style = names[1]
	root.add_child(again)
	check(again.style == names[1] and not again.skin.is_empty() and again.targets.has("Home"), "the attic opens in the style it was left in")
	again.free()
	print("SKIN CHECKS ", checks, " failures ", errors)
	quit(1 if errors else 0)
