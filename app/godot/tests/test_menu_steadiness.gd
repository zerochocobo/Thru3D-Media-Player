extends SceneTree
## A shaking menu's log says whether the head pose jumped or the menu itself was moved (G8PZNGBV).
const Steadiness := preload("res://scripts/menu_steadiness.gd")
const FRAME := 1.0 / 72.0
var failures := 0
var checks := 0

func check(value: bool, message: String) -> void:
	checks += 1
	if not value: failures += 1; push_error(message)

## A minute of a head turning and swaying as heads do; act(frame, head, menu) may disturb it.
func minute(watch: RefCounted, menu: Node3D, act := Callable(), handled := false, following := false, open := true) -> Dictionary:
	var said := {}
	for frame in int(61.0 / FRAME):
		var at := frame * FRAME
		var head: Variant = Transform3D(Basis(Vector3.UP, sin(at * 1.5) * 0.9), Vector3(sin(at * 2.0) * 0.12, 1.6 + sin(at * 3.0) * 0.02, 0))
		if act.is_valid(): head = act.call(frame, head, menu)
		if following and head != null: menu.global_transform = head * Transform3D(Basis(), Vector3(0, 0, -1.5))
		var got: Dictionary = watch.tick(FRAME * (2.0 if frame % 500 == 499 else 1.0), head, menu if open else null, handled, following)
		if not got.is_empty(): said = got
	return said

func _initialize() -> void:
	var menu := Node3D.new(); root.add_child(menu)
	await process_frame
	menu.global_position = Vector3(0, 1.4, -1.5)
	check(minute(Steadiness.new(), menu).is_empty(), "A still menu and an ordinary head say nothing")
	check(minute(Steadiness.new(), menu, Callable(), false, true).is_empty(), "Nor does a menu that follows the head")
	var jumped := func(frame: int, head: Transform3D, _menu: Node3D) -> Transform3D:
		return head.translated(Vector3(0.03, 0, 0)) if frame in [1000, 2000] else head
	var said := minute(Steadiness.new(), menu, jumped)
	check(said.get("head_jumps", 0) >= 4 and said.max_head_mm >= 30 and said.menu_moves == 0, "A pose that strays for one frame is the head's: %s" % said)
	var turned := func(frame: int, head: Transform3D, _menu: Node3D) -> Transform3D:
		return Transform3D(head.basis * Basis(Vector3.UP, deg_to_rad(4.0)), head.origin) if frame == 1500 else head
	said = minute(Steadiness.new(), menu, turned)
	check(said.get("head_jumps", 0) >= 2 and said.max_head_degrees >= 4.0 and said.max_head_mm < 5, "So is a turn: %s" % said)
	var shaken := func(frame: int, head: Transform3D, panel: Node3D) -> Transform3D:
		panel.global_position.x = 0.006 if frame in [700, 900, 1100] else 0.0
		return head
	said = minute(Steadiness.new(), menu, shaken)
	check(said.get("menu_moves", 0) == 6 and said.max_menu_mm == 6 and said.head_jumps == 0, "A menu that moved by itself is the menu's: %s" % said)
	check(minute(Steadiness.new(), menu, shaken, true).is_empty(), "Dragging it is not shaking")
	check(minute(Steadiness.new(), menu, jumped, false, false, false).is_empty(), "Nothing is watched without a menu")
	var lost := func(frame: int, head: Transform3D, _menu: Node3D) -> Variant:
		return null if frame in range(800, 820) else head
	said = minute(Steadiness.new(), menu, lost)
	check(said.get("head_lost", 0) == 1 and said.head_jumps == 0, "A lost head is counted once and its return is no jump: %s" % said)
	menu.free()
	print("menu steadiness: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
