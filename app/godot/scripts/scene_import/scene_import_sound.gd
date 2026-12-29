extends RefCounted
## What the place around the viewer of an imported scene sounds like (scene_sound.gd names it). It is felt out
## on entering, and again once the viewer has gone somewhere else and stands still: every change opens the
## sound output anew, so not with each step. Places are in the scene's own space, `size` as it is shown.
signal changed
const Room := preload("res://scripts/scene_import/scene_import_room.gd")
const SceneSound := preload("res://scripts/scene_sound.gd")
const ELSEWHERE := 1.5 # Metres from where it was last felt out.
const STILL := 0.15 # Metres between two looks.
const LOOK_MS := 700
var place := ""
var _block := {}
var _found := {}
var _felt := Vector3.INF
var _seen := Vector3.INF
var _size := 1.0
var _task := -1
var _due := 0

func enter(block: Dictionary, eye: Vector3, size: float) -> void:
	leave()
	_block = block; _felt = eye; _size = size
	_found = Room.around(block, eye)
	place = SceneSound.surroundings(_found, size)

func leave() -> void:
	_finish()
	_block = {}; _found = {}; _seen = Vector3.INF; place = ""

func _finish() -> void:
	if _task >= 0: WorkerThreadPool.wait_for_task_completion(_task)
	_task = -1

func _name() -> void:
	var before := place
	place = SceneSound.surroundings(_found, _size, place)
	if place != before: changed.emit()

## In every frame while the scene shows.
func follow(eye: Vector3, size: float) -> void:
	if _block.is_empty(): return
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task): return
		_finish(); _name()
	if Time.get_ticks_msec() < _due: return
	_due = Time.get_ticks_msec() + LOOK_MS
	var still := eye.distance_to(_seen) * size < STILL
	_seen = eye
	if not still: return
	if not is_equal_approx(size, _size): _size = size; _name()
	if eye.distance_to(_felt) * size < ELSEWHERE: return
	_felt = eye
	var block := _block
	_task = WorkerThreadPool.add_task(func() -> void: _found = Room.around(block, eye))
