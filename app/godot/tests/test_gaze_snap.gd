extends SceneTree
## Gaze snapping (ray_menu.gd SNAP_DEGREES): a gaze ray missing in a menu's gaps counts as the button
## within a degree, keeps the one it was on to KEEP_DEGREES, takes another button it hits at once, and
## leaves the point where the eyes are. Other rays aim exactly. The dot eases slower on a button
## (gaze_pinch.gd BUTTON_SMOOTH_SECONDS).
const Menu := preload("res://scripts/ray_menu.gd")
const Gaze := preload("res://scripts/gaze_pinch.gd")
const EYE := Vector3(0, 1.6, 0)
var checks := 0
var failures: Array[String] = []

class PaintMenu extends Menu:
	var passes := 0
	var activated := NONE
	func _update_highlights() -> void:
		passes += 1
		super._update_highlights()
	func _activate(id: int) -> void:
		activated = id

class Plugin extends RefCounted:
	func has_java_method(method: String) -> bool: return method == "gaze_pinch_state"
	func gaze_pinch_state() -> int: return 2 | 4

func expect(ok: bool, label: String) -> void:
	checks += 1
	if not ok: failures.append(label)

func _initialize() -> void: _run.call_deferred()

## A ray from the eye to (x, y) on the menu's plane, 1.5 m ahead.
func aim(x: float, y: float) -> Array: return [EYE, (Vector3(x, 1.6 + y, -1.5) - EYE).normalized()]

func hit(menu: Node3D, ray: Array, hand := "") -> Dictionary:
	Menu.eye_rays.clear()
	if not hand.is_empty(): Menu.eye_rays[hand] = ray
	return menu.ray_hit(ray[0], ray[1])

func target(result: Dictionary) -> int: return int(result.get("target", Menu.NONE)) if not result.is_empty() else Menu.NONE

func _run() -> void:
	var menu := PaintMenu.new()
	root.add_child(menu)
	menu.position = Vector3(0, 1.6, -1.5)
	# A and B 10 x 6 cm, 4 cm apart (about 1.5 degrees at 1.5 m).
	menu._button(1, "A", Vector2(0, 0), Vector2(0.1, 0.06))
	menu._button(2, "B", Vector2(0.14, 0), Vector2(0.1, 0.06))
	menu._button(3, "C", Vector2(0, -0.2), Vector2(0.1, 0.06), false)
	await process_frame
	menu.visible = true

	var a := aim(0, 0)
	var b := aim(0.14, 0)
	menu.eye_pointers.right_hand = true
	menu.update_pointer("right_hand", EYE, a[1], true)
	expect(menu._hover.right_hand == 1 and menu.highlighted_targets().is_empty(), "Hit now, paint later")
	var before := menu.passes
	menu._highlight_due = Time.get_ticks_msec() + 1000
	menu.update_pointer("right_hand", EYE, b[1], true)
	expect(menu.passes == before and menu.highlighted_targets().is_empty(), "Scanning skips the colour pass")
	expect(menu.press_pointer("right_hand", EYE, b[1], true) and menu.activated == 2, "A quick pinch activates B")
	menu._eye_highlight_due.right_hand = Time.get_ticks_msec()
	menu.update_pointer("right_hand", EYE, b[1], true)
	expect(menu.passes == before + 1 and menu.highlighted_targets().has(2), "Dwell paints before periodic refresh")
	menu.update_pointer("right_hand", EYE, a[1], true)
	expect(menu.highlighted_targets().is_empty(), "Changing targets drops the old highlight immediately")
	menu.update_pointer("left_hand", EYE, a[1], true)
	expect(menu.highlighted_targets().has(1), "Another hand highlights A immediately")
	menu.update_pointer("right_hand", EYE, a[1], false)
	expect(menu._eye_highlight_due.is_empty(), "Losing tracking cancels the dwell")
	menu.clear_pointer_visuals()
	menu.eye_pointers.clear()

	expect(target(hit(menu, aim(0.0, 0.0), "right_hand")) == 1, "A gaze ray on A is A")
	var gap := hit(menu, aim(0.062, 0.0), "right_hand")
	expect(target(gap) == 1 and gap.get("snapped", false), "1.2 cm past A's edge (0.46 degrees) snaps to A")
	expect(absf((gap.point as Vector3).x - 0.062) < 0.002, "and the point stays where the eyes are (%s)" % [gap.get("point")])
	expect(target(hit(menu, aim(0.062, 0.0))) == Menu.NONE, "A ray not from the eyes aims exactly")
	expect(target(hit(menu, aim(0.08, 0.0), "right_hand")) == 2, "Nearer B than A: B")
	expect(target(hit(menu, aim(0.14, 0.0), "right_hand")) == 2, "A ray on B is B at once")

	# Keeping: 3.3 cm above A is 1.26 degrees, past SNAP_DEGREES but within KEEP_DEGREES.
	hit(menu, aim(0.0, 0.0), "right_hand")
	expect(target(hit(menu, aim(0.0, 0.063), "right_hand")) == 1, "The button it was on is kept to KEEP_DEGREES")
	Menu.eye_rays.clear()
	var fresh: Node3D = Menu.new()
	root.add_child(fresh)
	fresh.position = menu.position
	fresh._button(1, "A", Vector2(0, 0), Vector2(0.1, 0.06))
	await process_frame
	fresh.visible = true
	expect(target(hit(fresh, aim(0.0, 0.063), "left_hand")) == Menu.NONE, "but not taken from nothing that far off")
	expect(target(hit(menu, aim(0.0, 0.1), "right_hand")) == Menu.NONE, "7 cm off (2.7 degrees): nothing")
	expect(target(hit(menu, aim(0.0, -0.14), "right_hand")) == Menu.NONE, "A disabled button is not snapped to")
	var frame := Engine.get_process_frames()
	hit(menu, aim(0.062, 0.0), "right_hand")
	expect(Menu.eye_on_button_frame == frame, "A snapped gaze marks the frame it rested on a button")
	Menu.eye_rays.clear()

	# Only on the menu's own surface: off its panel nothing is snapped.
	fresh._backdrop.visible = false
	expect(target(hit(fresh, aim(0.062, 0.0), "right_hand")) == Menu.NONE, "Off the menu's panel a gap is a miss")
	expect(target(hit(fresh, aim(0.0, 0.0), "right_hand")) == 1, "though a button is still hit there")
	fresh._backdrop.visible = true

	# A popup hides the buttons under it from the eyes too; its own buttons snap.
	menu._button(4, "D", Vector2(0.45, 0), Vector2(0.1, 0.06))
	var popup: MeshInstance3D = menu._quad(Vector2(0.3, 0.3), Vector3(0.45, 0, 0.01), Color.BLACK, 12)
	menu.add_child(popup)
	menu._block_rays(popup, Vector2(0.3, 0.3))
	menu._button(5, "E", Vector2(0, -0.1), Vector2(0.1, 0.03), true, "", false, popup)
	await process_frame
	var covered := hit(menu, aim(0.45, 0.042), "right_hand")
	expect(target(covered) == Menu.NONE and not covered.is_empty(), "1.2 cm above D, on the popup over it: the popup, not D")
	expect(target(hit(menu, aim(0.45, -0.073), "right_hand")) == 5, "The popup's own button snaps")

	# Steadying is for buttons, not for a wide surface whose place is aimed at.
	menu._button(6, "bar", Vector2(0, 0.3), Vector2(0.6, 0.04))
	await process_frame
	Menu.eye_on_button_frame = -1
	expect(target(hit(menu, aim(0.1, 0.3), "right_hand")) == 6 and Menu.eye_on_button_frame == -1, "A 22-degree bar is hit but not steadied on")
	hit(menu, aim(0.0, 0.0), "right_hand")
	expect(Menu.eye_on_button_frame == Engine.get_process_frames(), "A small button is")
	Menu.eye_rays.clear()

	# The dot eases slower on a button, within FOLLOW_FROM only.
	var eased := []
	for on_button in [false, true]:
		var model := Gaze.new()
		model.start(Plugin.new(), true)
		var origin := [EYE, Vector3(0, 0, -1)]
		var turned := [EYE, Vector3(0, 0, -1).rotated(Vector3.UP, deg_to_rad(1.0))]
		for i in 20: model.track(origin, 1.0 / 72, true, Basis.IDENTITY, on_button)
		var ray: Array = []
		for i in 6: ray = model.track(turned, 1.0 / 72, true, Basis.IDENTITY, on_button)
		eased.append(rad_to_deg((ray[1] as Vector3).angle_to(origin[1])))
		for i in 30: model.track(origin, 1.0 / 72, true, Basis.IDENTITY, on_button)
		var glance := [EYE, Vector3(0, 0, -1).rotated(Vector3.UP, deg_to_rad(10.0))]
		ray = model.track(glance, 1.0 / 72, true, Basis.IDENTITY, on_button)
		expect(rad_to_deg((ray[1] as Vector3).angle_to(glance[1])) < 0.01, "A glance away is followed at once (on button %s)" % on_button)
	expect(eased[1] < eased[0] * 0.7, "On a button the dot eases slower (%.2f vs %.2f degrees after 6 frames)" % [eased[1], eased[0]])

	if failures.is_empty(): print("PASS gaze snap: %d checks" % checks)
	else:
		for failure in failures: push_error("FAIL: " + failure)
		print("FAILED gaze snap: %d of %d" % [failures.size(), checks])
	quit(0 if failures.is_empty() else 1)
