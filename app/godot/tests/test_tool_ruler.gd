extends SceneTree
## godot --headless --path app/godot --script res://tests/test_tool_ruler.gd
const Ruler := preload("res://scripts/toolbox/tool_ruler.gd")
const LEFT := "left_hand"
const RIGHT := "right_hand"

var checks := 0
var failed := 0

func check(value: bool, message: String) -> void:
	checks += 1
	if not value:
		failed += 1
		push_error(message)

func _initialize() -> void:
	_run.call_deferred()

func _pair(ruler: Ruler, a: Vector3, b: Vector3, unit := 1.0) -> void:
	ruler.update_tips({LEFT:a, RIGHT:b},unit)
	check(ruler.place(LEFT) and ruler.place(RIGHT),"place independent pair")

func _run() -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	camera.make_current()
	var panel := Node3D.new()
	panel.position = Vector3(3,2,1)
	root.add_child(panel)
	var ruler := Ruler.new()
	panel.add_child(ruler)
	var a := Vector3(-.15,0,-1)
	var b := a+Vector3(.3,.4,0)
	check(not ruler.can_undo() and not ruler.undo(),"empty undo is harmless")
	check(not ruler.place(LEFT) and not ruler.begin_next(),"no mark without tracking")
	ruler.update_tips({LEFT:Vector3(NAN,0,0)},1.0)
	check(not ruler.place(LEFT) and not ruler.pins[2].visible,"invalid tracking ignored")
	ruler.update_tips({LEFT:a},1.0)
	check(ruler.place(LEFT) and ruler.can_undo(),"mark from tracked hand")
	check(not ruler.line.visible and ruler.readout.text == "0.0 cm","coincident points have no invalid bar")
	check(not ruler.begin_next(),"incomplete segment cannot enter history")
	ruler.update_tips({},1.0)
	check(ruler.pins[0].visible and not ruler.readout.visible,"lost tip does not erase the start")
	ruler.update_tips({RIGHT:b},1.0)
	check(ruler.readout.text == "50.0 cm" and ruler.line.visible,"other hand previews the distance")
	check(ruler.place(RIGHT) and not ruler.place(LEFT),"two points lock the result")
	panel.position += Vector3(4,-1,-2)
	ruler.update_tips({},1.0)
	check(ruler.readout.text == "50.0 cm" and ruler.line.global_position.is_equal_approx((a+b)*.5),
		"world placement survives panel motion and tracking loss")
	check(ruler.begin_next() and ruler.marks.is_empty() and ruler.history_count() == 1,
		"new segment has an independent start")
	var stored = ruler._history[0]
	check(stored.label.text == "50.0 cm" and stored.bar.visible and not ruler.line.visible,
		"retained geometry and number stay visible")
	check(ruler.can_undo() and ruler.undo() and ruler.marks == PackedVector3Array([a,b]),
		"empty next segment undoes to the previous pair")
	check(ruler.active_hand == RIGHT and ruler.history_count() == 0 and not stored.label.visible,
		"undo restores hand and removes duplicate visuals")
	check(ruler.undo() and ruler.active_hand == LEFT and ruler.marks.size() == 1,
		"undo removes only the last point")
	check(ruler.undo() and not ruler.can_undo() and not ruler.readout.visible,"undo to empty ruler")

	_pair(ruler,a,a+Vector3.RIGHT*2,2.0)
	check(ruler.readout.text == "1.000 m","scale and exact metre boundary")
	ruler.begin_next()
	_pair(ruler,b,b+Vector3.UP*.6,2.0)
	check(ruler.readout.text == "30.0 cm" and ruler._history[0].label.text == "1.000 m",
		"two stored endpoints do not join the next segment")
	check(absf(ruler.readout.position.x-b.x) > .04,"vertical line does not cross the readout")
	ruler.update_tips({},1.0)
	check(ruler.readout.text == "60.0 cm" and ruler._history[0].label.text == "2.000 m",
		"unit changes refresh both active and retained figures")
	check(ruler.undo() and ruler.undo() and ruler.can_undo(),"undo pair leaves earlier measurement intact")
	check(ruler.undo() and ruler.readout.text == "2.000 m","restore earlier result under current scale")
	var near := ruler.readout.scale.x
	camera.position.z = 2
	ruler.update_tips({},1.0)
	check(ruler.readout.scale.x > near,"readout grows with viewing distance")
	camera.position.z = 0
	var tracked := {LEFT:a}
	ruler.update_tips(tracked,1.0)
	ruler.reset()
	check(tracked.has(LEFT) and not ruler.can_undo() and not ruler.line.visible,"reset leaves the input sample intact")

	for i in Ruler.MAX_HISTORY+1:
		_pair(ruler,a,b)
		if i < Ruler.MAX_HISTORY: ruler.begin_next()
	check(ruler._occupied.size() == Ruler.MAX_HISTORY+1,"all measurements have labels")
	for i in ruler._occupied.size():
		for j in i:
			check(not ruler._occupied[i].intersects(ruler._occupied[j]),"overlapping measurements have separate labels")
	var slots := ruler.get_child_count()
	for i in 15:
		ruler.begin_next()
		_pair(ruler,a+Vector3.RIGHT*i,b+Vector3.RIGHT*i)
	check(ruler.history_count() == Ruler.MAX_HISTORY and ruler.get_child_count() == slots,
		"history reuses a bounded number of drawing nodes")
	check(ruler._history[0].points[0].is_equal_approx(a+Vector3.RIGHT*(14-Ruler.MAX_HISTORY)),
		"oldest retained result rolls off first")
	ruler.reset()
	for child in ruler.get_children():
		check(not child.visible,"clear hides every marker, line and label")
	check(ruler.history_count() == 0 and not ruler.can_undo(),"clear also erases history")
	_pair(ruler,a,a+Vector3.FORWARD)
	check(ruler.line.transform.basis.z.is_equal_approx(Vector3.FORWARD),"directly away from the camera")
	check(ruler.readout.position.is_finite(),"foreshortened readout stays finite")
	ruler.begin_next()
	ruler.undo()
	check(ruler.readout.visible and ruler.line.visible,"restoring the same pair unhides cached geometry")
	ruler.reset()
	_pair(ruler,a,a)
	check(ruler.readout.text == "0.0 cm" and not ruler.line.visible,"zero length stays readable without a bar")
	ruler.begin_next()
	check(not ruler._history[0].bar.visible and ruler._history[0].label.visible,"zero length can be retained safely")
	check(ruler.get_child_count() == slots,"reuse nodes after clear")
	panel.free()
	camera.free()
	print("tool_ruler checks=",checks," failed=",failed)
	quit(1 if failed else 0)
