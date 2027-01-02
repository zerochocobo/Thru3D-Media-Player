extends SceneTree
## Gaze snapping (ray_menu.gd SNAP_DEGREES): a gaze ray missing in a menu's gaps counts as the button
## within a degree, keeps the one it was on to KEEP_DEGREES, takes another button it hits at once, and
## leaves the point where the eyes are. Other rays aim exactly. The dot eases slower on a button
## (gaze_pinch.gd BUTTON_SMOOTH_SECONDS).
const Menu := preload("res://scripts/ray_menu.gd")
const Gaze := preload("res://scripts/gaze_pinch.gd")
const UiTheme := preload("res://scripts/ui_theme.gd")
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

## _update_hover in its own time: [ms since the last step, target] -> what is lit.
func _dwell(menu: Node3D) -> void:
	var hand := "right_hand"
	var clock := [1000]
	var step := func(ms: int, id: int) -> Array:
		clock[0] += ms
		menu._update_hover(hand, id, clock[0])
		return menu.highlighted_targets()
	Menu.eye_rays[hand] = aim(0, 0)
	step.call(0, 1)
	expect(step.call(140, 1) == [] and step.call(10, 1) == [1], "The eyes light a menu told of them only by eye_rays, after 150 ms")
	expect(step.call(11, 2) == [1] and step.call(11, 1) == [1], "One sample on the next button leaves A lit")
	expect(step.call(11, Menu.NONE) == [1] and step.call(80, Menu.NONE) == [1] and step.call(11, 1) == [1], "as a moment beside it does")
	step.call(11, 2)
	expect(step.call(140, 2) == [1] and step.call(10, 2) == [2], "B takes over from A with no dark gap")
	step.call(11, Menu.NONE)
	expect(step.call(80, Menu.NONE) == [2] and step.call(20, Menu.NONE) == [], "Off every button the light goes in a tenth of a second")
	step.call(11, 1); step.call(150, 1)
	for id in [2, 1002, 2]: step.call(80, id)
	expect(step.call(20, 1002) == [], "Roaming too fast for anything to light, the old one goes too")

	# A pinch before the dwell.
	step.call(11, 1); step.call(150, 1)
	var held := {"on": false}
	menu.press_held = func(which: String) -> bool: return held.on and which == hand
	Menu.eye_rays["left_hand"] = Menu.eye_rays[hand]
	menu._update_hover("left_hand", 1, clock[0]); menu._update_hover("left_hand", 1, clock[0] + 150)
	step.call(150, 2)
	held.on = true
	expect(step.call(11, 2) == [2, 2], "A pinch lights what it takes for both hands, and A goes out")
	expect(menu.highlighted_targets(true).is_empty(), "but nothing comes up under a pinch already made")
	held.on = false
	step.call(150, 2)
	expect(menu.highlighted_targets(true).has(2), "until the eyes have rested there")
	menu._update_hover("left_hand", 2, clock[0])
	held.on = true
	expect(step.call(11, Menu.NONE).is_empty(), "A pinch beside a lit button puts it out at once")
	held.on = false
	Menu.eye_rays.erase("left_hand"); menu._update_hover("left_hand", Menu.NONE, clock[0])

	# Redrawn layouts.
	step.call(11, 1); step.call(150, 1)
	menu._hover.clear()
	expect(menu.highlighted_targets().is_empty() and step.call(11, 1) == [1], "A redraw keeps what is under the eyes lit")
	menu._hover.clear()
	expect(step.call(11, 2) == [], "and carries nothing over to another button")
	menu._update_hover(hand, 2, clock[0], false)
	expect(menu.highlighted_targets() == [2], "An untracked hand holds no light of the eyes")
	Menu.eye_rays.clear(); menu.press_held = Callable(); menu.clear_pointer_visuals()

## Under the eyes the hover is quieter; under a hand or a controller it is as it was.
func _quiet(menu: Node3D) -> void:
	var fill := func(id: int) -> Color:
		return menu._buttons.filter(func(button): return button.target == id)[0].node.material_override.get_shader_parameter("surface_color")
	var saved := UiTheme.current
	for theme in [UiTheme.DEFAULT] + UiTheme.SCHEMES.keys():
		UiTheme._colors = UiTheme._live(UiTheme.palette(theme))
		var tile := UiTheme.color("tile"); var hover := UiTheme.color("hover"); var selected := UiTheme.color("selected")
		var quiet := UiTheme.eye_hover(tile, hover)
		var ratio := UiTheme._contrast(quiet, tile)
		expect(ratio <= UiTheme.EYE_HOVER_CONTRAST + 0.001 and ratio >= minf(1.45, UiTheme._contrast(hover, tile)), "%s: eyes %.2f" % [theme, ratio])
		expect(UiTheme._contrast(UiTheme.color("text"), quiet) >= minf(4.5, UiTheme._contrast(UiTheme.color("text"), hover)) - 0.01, "%s: text reads on it" % theme)
		expect(UiTheme._contrast(UiTheme.eye_hover(selected, hover), selected) >= 1.15, "%s: a selected button still answers the eyes" % theme)
		expect(UiTheme.eye_hover(Color(tile, 0.0), hover) != UiTheme.color("panel"), "%s: so does a bare one" % theme)
	UiTheme._colors = UiTheme._live(UiTheme.palette(saved))
	menu._buttons[0].base_color = UiTheme.color("tile"); menu._buttons[1].base_color = UiTheme.color("tile")
	menu._update_hover("left_hand", 1, 0); menu._update_highlights()
	expect(fill.call(1).is_equal_approx(UiTheme.color("hover")), "A controller's hover keeps the full fill")
	menu.eye_pointers.right_hand = true
	menu._update_hover("right_hand", 2, 1000); menu._update_hover("right_hand", 2, 1150); menu._update_highlights()
	expect(fill.call(2).is_equal_approx(UiTheme.eye_hover(UiTheme.color("tile"), UiTheme.color("hover"))) and not fill.call(2).is_equal_approx(UiTheme.color("hover")), "The eyes' is quieter")
	menu._update_hover("left_hand", 2, 0); menu._update_highlights()
	expect(fill.call(2).is_equal_approx(UiTheme.color("hover")), "unless a hand's ray is on it too")
	menu.eye_pointers.clear(); menu.clear_pointer_visuals(); menu._update_highlights()
	expect(fill.call(2).is_equal_approx(UiTheme.color("tile")), "and it goes back to rest")

## A control without a fill of its own (a slider, a reset, a choice in a tray) is lit from what it is
## drawn on, and over the card it stands on.
func _grounds(menu: Node3D) -> void:
	var saved := UiTheme.current
	var count: int = menu._buttons.size()
	menu.cards.open()
	var card: MeshInstance3D = menu.cards.plate(0.4)
	var row := Node3D.new(); menu.add_child(row)
	menu._button(20, "", Vector2(0.2, 0.4), Vector2(0.3, 0.06)); menu._quiet_face(menu._buttons.back())
	menu._tray(Rect2(-0.4, 0.37, 0.3, 0.06), 12, card, 0.002, UiTheme.color("text")).position = Vector3(-0.25, 0, 0.002)
	menu._button(21, "", Vector2(-0.25, 0.4), Vector2(0.1, 0.05)); menu._quiet_face(menu._buttons.back())
	menu._buttons.back().node.material_override.render_priority = 13
	menu._button(22, "", Vector2(0, 0.8), Vector2(0.1, 0.05)); menu._quiet_face(menu._buttons.back())
	var slider: Dictionary = menu._buttons[count]
	expect(slider.node.material_override.render_priority > card.material_override.render_priority or slider.node.sorting_offset > card.sorting_offset, "A card never covers the hover of what stands on it")
	expect(menu._plate_under(slider.node) == card, "A slider's ground is its card")
	expect(menu._ground(menu._buttons[count + 1]).is_equal_approx(UiTheme.color("text")), "a tray on the card comes before the card")
	expect(menu._ground(menu._buttons[count + 2]).is_equal_approx(UiTheme.color("panel")), "and the panel is what is left")
	for theme in [UiTheme.DEFAULT] + UiTheme.SCHEMES.keys():
		UiTheme._colors = UiTheme._live(UiTheme.palette(theme)); UiTheme.current = theme
		for ground: Color in [Menu._card_tone(), Menu._card_fill(), UiTheme.color("tile")]:
			var ratio := UiTheme._contrast(UiTheme.eye_hover(Color(ground, 0.0), UiTheme.color("hover"), false, ground), ground)
			expect(ratio >= 1.35 and ratio <= UiTheme.EYE_HOVER_CONTRAST + 0.35, "%s: a bare control shows on %s: %.2f" % [theme, ground.to_html(), ratio])
	UiTheme.current = saved; UiTheme._colors = UiTheme._live(UiTheme.palette(saved))
	for button in menu._buttons.slice(count): button.node.free()
	menu._buttons.resize(count); menu._decorations.erase(card); card.free(); row.free(); menu.cards._card.clear()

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
	menu._eye_lights.right_hand.since -= Menu.EYE_HIGHLIGHT_MS
	menu.update_pointer("right_hand", EYE, b[1], true)
	expect(menu.passes == before + 1 and menu.highlighted_targets() == [2], "Dwell paints before periodic refresh")
	menu.update_pointer("right_hand", EYE, a[1], true)
	expect(menu.passes == before + 1 and menu.highlighted_targets() == [2], "B stays lit until A is")
	expect(menu.press_pointer("right_hand", EYE, a[1], true) and menu.activated == 1, "A pinch takes what the eyes are on, not what is still lit")
	expect(menu.highlighted_targets() == [1], "and that lights at once")
	menu.activated = Menu.NONE
	expect(not menu.press_pointer("right_hand", EYE, aim(0.0, 0.2)[1], true) and menu.activated == Menu.NONE, "A pinch on nothing takes nothing")
	expect(menu.highlighted_targets().is_empty(), "and puts out what was still lit")
	menu.update_pointer("left_hand", EYE, a[1], true)
	expect(menu.highlighted_targets() == [1], "A hand's own ray highlights A immediately")
	menu.update_pointer("right_hand", EYE, a[1], false)
	expect(not menu._eye_lights.has("right_hand"), "Losing tracking drops the eyes' highlight")
	menu.clear_pointer_visuals()
	menu.eye_pointers.clear()
	_dwell(menu)
	_quiet(menu)
	_grounds(menu)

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
