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
	room.prepare_books()
	var painted: Array[String] = []
	Warmup.cover(room, "attic_books")
	var model_held: bool = room.volume.model != null and Warmup.covering(room)
	var waited := 0
	while Warmup.covering(room) and waited < 600:
		await process_frame
		waited += 1
		if painted.is_empty() or painted[-1] != room.volume.kind:
			if not room.volume.kind.is_empty(): painted.append(room.volume.kind)
	_check(model_held, "The book is built before the room is covered")
	_check(not Warmup.covering(room) and warmup.warmed("attic_books"), "The attic finishes warming (%d frames)" % waited)
	_check(painted == ["Atlas", "Herbal", "Recipe"], "Each book paints its first spread once during the warm-up (%s)" % [painted])
	# The warm-up shows the hidden book for single frames to compile it, then hides it again.
	_check(not room.volume.visible and room.volume.model.process_mode == Node.PROCESS_MODE_DISABLED, "The book is closed and parked after the warm-up")

	room.open_book("Herbal")
	_check(room.volume.visible and room.volume.kind == "Herbal" and room.volume.model.process_mode == Node.PROCESS_MODE_INHERIT, "A warmed book still opens")
	room.volume.close()
	_check(not room.volume.visible, "And closes")

	print("attic book warm-up: %d checks, %d failed" % [checks, failures.size()])
	world.queue_free()
	for i in 2: await process_frame
	quit(1 if failures.size() else 0)
