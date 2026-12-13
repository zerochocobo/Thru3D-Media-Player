extends SceneTree
## The attic's books are part of its first-entry shader warm-up (user 2026-12-09: opening a book
## froze the attic): the open book is built parked before the room is covered, each of the three
## books paints its first spread once behind the veil, and opening a book afterwards still works.
const Warmup := preload("res://scripts/shader_warmup.gd")
const Workshop := preload("res://environments/magic_cottage/workshop.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAILED: ", label)

func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	var warmup: Node = Warmup.new()
	world.add_child(warmup)
	warmup.setup(camera, ConfigFile.new(), "")
	for i in 5: await process_frame

	var room := Workshop.new()
	room.archive.directory = ""
	world.add_child(room)
	_check(room.volume.model == null, "A new attic has not built its open book")
	room.warm_entry()
	var painted: Array[String] = []
	var submitted := {}
	var overlays := {}
	var pages := {}
	var model_held: bool = room.volume.model != null and Warmup.covering(room)
	var waited := 0
	while Warmup.covering(room) and waited < 600:
		await process_frame
		waited += 1
		for item in warmup._step.get("items", []):
			if not is_instance_valid(item) or not item.is_visible_in_tree() or not item.layers or Warmup._empty(item): continue
			if item in [room.volume.model._left, room.volume.model._right]:
				pages[item] = true
			if item is MultiMeshInstance3D and item.multimesh.visible_instance_count == 0: continue
			for mat in Warmup._materials(item):
				if mat is ShaderMaterial: submitted[mat.shader.resource_path.get_file()] = true
				if mat == room.hover_tint or mat == room.used_tint: overlays[mat] = true
		if painted.is_empty() or painted[-1] != room.volume.kind:
			if not room.volume.kind.is_empty(): painted.append(room.volume.kind)
	_check(model_held, "The book is built before the room is covered")
	_check(not Warmup.covering(room) and warmup.warmed(Workshop.WARM_PREFIX), "The attic finishes warming (%d frames)" % waited)
	for shader in ["observatory","room_sheen","crystal_ball","spell_ink","spell_glow","apparition_props","aurora_curtain","ivy_growth","botanical","hearth","infusion","vellum","wand"]:
		_check(submitted.has(shader+".gdshader"), shader + " submitted to the renderer during entry")
	_check(overlays.size()==2, "Both tints drew without picking up an ingredient")
	_check(room.magic.kind == -1 and not room.show_fx.visible and room.spell == -2, "No spell triggered during warm-up")
	for batch in room.magic.batches + room.show_fx.batches:
		_check(batch.visible_instance_count == 0, "No warm-up instances left in the room")
	room.warm_entry()
	_check(not Warmup.covering(room), "A cached entry does not replay the veil")
	print("Attic entry drew ", submitted.keys(), " over ", waited, " frames")
	_check(painted == ["Atlas", "Herbal", "Recipe"], "Each book paints its first spread once during the warm-up (%s)" % [painted])
	# The warm-up shows the hidden book for single frames to compile it, then hides it again.
	_check(not room.volume.visible and room.volume.model.process_mode == Node.PROCESS_MODE_DISABLED, "The book is closed and parked after the warm-up")

	room.open_book("Herbal")
	_check(room.volume.visible and room.volume.kind == "Herbal" and room.volume.model.process_mode == Node.PROCESS_MODE_INHERIT, "A warmed book still opens")
	# The four empty placeholders acquire a mesh only when a page is turned.
	# Make sure this cannot introduce an unwarmed shader or vertex format.
	var model := room.volume.model
	_check(pages.size() == 2, "Both open pages drew under the veil")
	model.turn(.5)
	model.riffle(.5, 1)
	for leaf in [model._leaf] + model._riffle:
		_check(leaf.material_override.shader == model._left.material_override.shader and
			leaf.mesh.surface_get_format(0) == model._left.mesh.surface_get_format(0), "Moving pages share the warmed format")
	room.volume.close()
	_check(not room.volume.visible, "And closes")
	room.free()

	# Enter from a skin with a pending trip home. Both must earn their own cache entry.
	warmup.forget_all()
	room = Workshop.new()
	room.style = "scholar_studio"
	room.archive.directory = ""
	world.add_child(room)
	room.warm_entry()
	room.choose_style("")
	room.tick(.5, 0, null)
	_check(Warmup.covering(room) and room.style == "scholar_studio" and not room.swap.is_empty(), "Return is queued under the veil")
	var drew_landscape := false
	for frame in 600:
		if not Warmup.covering(room): break
		await process_frame
		for item in warmup._step.get("items", []):
			if item == room.models.get_node("Landscape") and room.outdoor_motion in Warmup._materials(item):
				drew_landscape = true
	_check(drew_landscape, "The studio warms its moving geometry before the queued return")
	_check(warmup.warmed(Workshop.MOTION_WARM_PREFIX + "scholar_studio") and not warmup.warmed(Workshop.WARM_PREFIX), "Only the studio has finished")
	room.tick(.5, 0, null)
	_check(room.style == "" and Warmup.covering(room) and room._book_warm.size() == 3, "Returning to the attic starts its own book warm-up")
	var ray := [Workshop.SEAT, Workshop.SEAT.direction_to(room.homes.Jug)]
	_check(room.target(ray) == "Jug" and not room.press("right_hand", ray), "The warming jug cannot be grabbed")
	for frame in 600:
		if not Warmup.covering(room): break
		await process_frame
	_check(warmup.warmed(Workshop.WARM_PREFIX) and room._book_warm.is_empty(), "All three books warmed on return")
	_check(room.press("right_hand", ray), "The jug can be picked up after the return")
	room.cancel("right_hand")

	print("attic book warm-up: %d checks, %d failed" % [checks, failures.size()])
	world.queue_free()
	for i in 2: await process_frame
	quit(1 if failures.size() else 0)
