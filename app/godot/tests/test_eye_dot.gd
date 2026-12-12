extends SceneTree
## The eyes' dot is the viewer's choice (head_dot.gd unseen, Settings > Controls > Gestures): off, a
## menu draws no dot for the hand the eyes point with, and draws it again for a held pinch or a
## controller. A wand that is not drawn has no tip for an enchantment to play on (wand_spells.gd).
const Menu := preload("res://scripts/ray_menu.gd")
const Library := preload("res://scripts/library_menu.gd")
const Gaze := preload("res://scripts/gaze_pinch.gd")
const HeadDot := preload("res://scripts/head_dot.gd")
const WandSpells := preload("res://environments/magic_cottage/wand_spells.gd")
const EYE := Vector3(0, 1.6, 0)
var checks := 0
var failures: Array[String] = []
var changes: Array = []

class Plugin extends RefCounted:
	func has_java_method(method: String) -> bool: return method == "gaze_pinch_state"
	func gaze_pinch_state() -> int: return Gaze.ON | Gaze.SYSTEM_PINCH

func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: _run.call_deferred()

func dot(menu: Node3D, hand: String) -> bool:
	var ray := [EYE, (Vector3(0, 1.6, -1.5) - EYE).normalized()]
	menu.update_pointer(hand, ray[0], ray[1], true)
	return menu._pointer(hand).dot.visible

func _run() -> void:
	var menu: Node3D = Menu.new()
	root.add_child(menu)
	menu.position = Vector3(0, 1.6, -1.5)
	menu._button(1, "A", Vector2(0, 0), Vector2(0.1, 0.06))
	await process_frame
	menu.visible = true
	menu.head_pointers["right_hand"] = true; menu.eye_pointers["right_hand"] = true
	HeadDot.unseen.clear()
	expect(dot(menu, "right_hand"), "With the dot on, the eyes' dot shows on the button they are on")
	HeadDot.unseen["right_hand"] = true
	expect(not dot(menu, "right_hand"), "With the dot off, no dot follows the eyes")
	expect(menu._hover.get("right_hand", Menu.NONE) == 1, "The button still takes the hover")
	menu.head_pointers["left_hand"] = false; menu.eye_pointers["left_hand"] = false
	expect(dot(menu, "left_hand"), "A controller in the other hand keeps its dot")
	HeadDot.unseen["right_hand"] = false
	expect(dot(menu, "right_hand"), "A held pinch brings the dot back")
	HeadDot.unseen.clear()

	# The settings rows.
	var library: Node3D = Library.new()
	root.add_child(library)
	library.settings_provider = func(): return {"version": "0.19.15"}
	library.setting_changed.connect(func(key, value): changes.append([key, value]))
	library.toggle(); library.section = Library.Section.SETTINGS; library.tab = Library.CONTROLS_TAB
	var page: RefCounted = library.controls_page
	var gaze := Gaze.new(); gaze.start(Plugin.new(), true)
	page.gaze_pinch = gaze; page.mode = 1
	library.refresh()
	var targets := func() -> Array: return library._buttons.map(func(b): return b.target)
	# A cloud drive's sign-in page: the dot stays on it with the dot off, as on a browser's page.
	library._hover["right_hand"] = Library.AccountPanel.WEB
	expect(library._eye_dot_needed("right_hand"), "The sign-in page keeps the eyes' dot")
	library._hover["right_hand"] = Library.AccountPanel.WEB_SCROLL
	expect(library._eye_dot_needed("right_hand"), "and so does its scroll bar")
	library._hover["right_hand"] = page.GAZE_DOT
	expect(not library._eye_dot_needed("right_hand"), "The menu's own buttons do not")
	library._hover.erase("right_hand")
	expect(page.GAZE_DOT in targets.call() and page.GAZE_DOT + 1 in targets.call(), "While the eyes point the dot row is drawn")
	expect(is_equal_approx(page.gesture_drop(), 2 * page.GAZE_ROW), "and the rows below make room for two")
	library._activate(page.GAZE_DOT)
	expect(changes == [["eye_dot", true]], "On asks the player for the dot (%s)" % [changes])
	changes.clear(); library._activate(page.GAZE_DOT + 1)
	expect(changes == [["eye_dot", false]], "Off asks to drop it")
	gaze.choose(false); library.refresh()
	expect(page.GAZE_DOT not in targets.call(), "With eye pointing set aside the dot row is gone")
	expect(is_equal_approx(page.gesture_drop(), page.GAZE_ROW), "and only its own row remains")
	changes.clear(); library._activate(page.GAZE_DOT)
	expect(changes.is_empty(), "A stale press on the dot row does nothing")

	# The enchantment's beads at the wand tip.
	var magic := WandSpells.new()
	root.add_child(magic)
	await process_frame
	magic.activate(WandSpells.FIRE)
	magic.track("right_hand", Vector3(0, 1.5, -0.3), Vector3.FORWARD, false)
	expect(magic.bare.has("right_hand") and magic.tips.has("right_hand"), "A wand that is not drawn still casts from its place, with nothing at the tip")
	magic.track("right_hand", Vector3(0, 1.5, -0.3), Vector3.FORWARD)
	expect(not magic.bare.has("right_hand"), "A drawn wand has its beads back")
	magic.track("left_hand", Vector3.ZERO, Vector3.FORWARD, false); magic.untrack("left_hand")
	expect(not magic.bare.has("left_hand"), "Untracking forgets the hand")

	for failure in failures: push_error(failure)
	print("%s eye dot: %d checks%s" % ["PASS" if failures.is_empty() else "FAIL", checks, "" if failures.is_empty() else ", %d failures" % failures.size()])
	quit(0 if failures.is_empty() else 1)
