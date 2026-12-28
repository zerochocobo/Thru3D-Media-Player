extends Node
## Every run of up to four chairs ships twice: `Seats_XXy_near` for the rows around the viewer and
## `Seats_XXy_far` for the others. This shows exactly one of the two.
## The engine's own distance ranges did not: each mesh was measured from the middle of its own
## bounds, three centimetres apart, so a seated head drew neither or both; and every small movement
## across the line exchanged the chairs again, which was seen as distant chairs trembling.

const NEAR := "_near"
const FAR := "_far"
## The runs are chosen again only after the head has moved this far: looking around never does it.
const STEP := .35
## A run in detail keeps it this much farther, so walking along the line does not flicker either.
const KEEP := .5

var reach := 0.
var _camera: Node3D
var _runs: Array[Dictionary] = []
var _held := Vector3.INF

## Returns how many runs of chairs the hall has. Until the viewer is known all are drawn plainly.
func setup(model: Node, distance: float, camera: Node3D = null) -> int:
	name = "SeatRuns"
	reach = distance
	_camera = camera
	_runs.clear()
	_held = Vector3.INF
	for near: MeshInstance3D in model.find_children("Seats_*" + NEAR, "MeshInstance3D", true, false):
		var far := near.get_parent().get_node_or_null(str(near.name).trim_suffix(NEAR) + FAR) as MeshInstance3D
		if not far: continue
		near.visible = false
		far.visible = true
		_runs.append({"near": near, "far": far, "middle": near.get_aabb().get_center()})
	return _runs.size()

func _process(_delta: float) -> void:
	var viewer := _camera if is_instance_valid(_camera) else get_viewport().get_camera_3d()
	if viewer and viewer.is_inside_tree(): follow(viewer.global_position)

func follow(eye: Vector3) -> void:
	if eye.distance_squared_to(_held) <= STEP * STEP: return
	_held = eye
	for run in _runs:
		var near: MeshInstance3D = run.near
		var place := near.global_transform if near.is_inside_tree() else near.transform
		var away := (place * (run.middle as Vector3)).distance_to(eye)
		var close := away < reach + (KEEP if near.visible else 0.)
		near.visible = close
		run.far.visible = not close
