extends SceneTree
const Menu := preload("res://scripts/ray_menu.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
func _initialize() -> void: call_deferred("run")

func check_name_hover(menu: Node3D, target: int, full_name: String, truncated: bool, context: String) -> void:
	var matches: Array = menu._buttons.filter(func(button): return button.target == target)
	check(matches.size() == 1, context + " has a row target")
	if matches.size() != 1: return
	var node: Node3D = matches[0].node
	menu.update_pointer("right_hand", node.to_global(Vector3(0, 0, 1)), -node.global_basis.z, true)
	if truncated:
		check(menu._tips.get(target) == full_name and menu._tooltip != null and menu._tooltip.visible and menu._tooltip.get_child(0).text == full_name, context + " hover reveals the truncated name")
	else:
		check(not menu._tips.has(target) and (menu._tooltip == null or not menu._tooltip.visible), context + " complete name has no duplicate tooltip")

## PICO Space Pro: the eyes move to a tip to read it. A head ray on the tip keeps it; a controller
## ray still reaches the button the tip covers.
func check_gaze_tooltips() -> void:
	var script := GDScript.new()
	script.source_code = "extends \"res://scripts/ray_menu.gd\"\nvar activated: Array = []\nfunc _activate(target: int) -> void:\n\tactivated.append(target)\n"
	script.reload()
	var menu: Node3D = script.new(); root.add_child(menu); menu.visible = true
	menu._button(20, "", Vector2.ZERO, Vector2(0.15, 0.08), true, "folder")
	menu._button(21, "", Vector2(0, 0.085), Vector2(0.15, 0.08), true, "folder")
	menu._tips[20] = "Read me"; menu._tips[21] = "Covered"
	var aim := func(point: Vector3) -> Array: return [point + menu.global_basis.z, -menu.global_basis.z]
	var on_button: Array = aim.call(menu.to_global(Vector3.ZERO))
	var hand := "right_hand"
	menu.update_pointer(hand, on_button[0], on_button[1], true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "Read me", "Gaze fixture shows the lower button's tip")
	var on_tip: Array = aim.call(menu._tooltip.global_position)
	check(not menu.ray_hit(on_tip[0], on_tip[1]).is_empty() and int(menu.ray_hit(on_tip[0], on_tip[1]).target) == 21, "Fixture tip covers the upper button")
	menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	check(menu._tooltip.get_child(0).text == "Covered", "A controller ray still moves to the covered button")
	menu.head_pointers[hand] = true
	var away: Array = aim.call(menu.to_global(Vector3(0.6, -0.4, 0)))
	var settle := func() -> void: menu._tip_dwell[hand].since = Time.get_ticks_msec() - menu.TOOLTIP_GAZE_DWELL_MS
	menu.update_pointer(hand, away[0], away[1], true); menu._hide_tooltip()
	menu.update_pointer(hand, on_button[0], on_button[1], true)
	check(not menu._tooltip.visible and menu._hover[hand] == 20, "Eyes passing over a button light it and bring up no tip")
	settle.call(); menu.update_pointer(hand, on_button[0], on_button[1], true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "Read me", "Staying on it does")
	# Beside the covered button the tip is only a tip: the eyes read it.
	var beside: Array = aim.call(menu._tooltip.global_position + menu.global_basis.x * (menu._tooltip.mesh.size.x / 2 - 0.005))
	var covers_side: bool = not menu.ray_hit(beside[0], beside[1]).is_empty()
	if not covers_side:
		menu.update_pointer(hand, beside[0], beside[1], true)
		check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "Read me" and menu._hover[hand] == 20, "Eyes on the tip keep it and its button")
		check(menu.press_pointer(hand, beside[0], beside[1], true) and menu.activated.is_empty(), "A pinch while reading clicks nothing")
	# Over the covered button the eyes have that button, and the tip stays while they are in it.
	menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	check(menu._hover[hand] == 21, "The button under the tip is the eyes' to take")
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "Read me", "with the tip still up, not swapped at once")
	check(menu.press_pointer(hand, on_tip[0], on_tip[1], true) and menu.activated == [21], "and a pinch clicks it")
	menu.activated.clear()
	menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	check(not menu._tip_dwell.has(hand), "The covered button's own tip is not counting down")
	menu._tooltip_gaze_ms = Time.get_ticks_msec() - 5000
	menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "Read me", "However long the eyes read, the tip is not swapped for the covered button's")
	menu.update_pointer(hand, away[0], away[1], true); menu._tooltip_gaze_ms = -1; menu._hide_tooltip()
	menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	settle.call(); menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	check(menu._tooltip.get_child(0).text == "Covered", "With no tip over it, staying on that button brings its own")
	menu.update_pointer(hand, away[0], away[1], true); menu._tooltip_gaze_ms = -1; menu._hide_tooltip()
	menu.update_pointer(hand, on_button[0], on_button[1], true); settle.call()
	menu.update_pointer(hand, on_button[0], on_button[1], true)
	menu.update_pointer(hand, away[0], away[1], true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "Read me", "The tip waits a moment for the eyes to arrive")
	menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "Read me", "Arriving after the gap still finds the tip")
	menu._tooltip_gaze_ms = Time.get_ticks_msec() - menu.TOOLTIP_GAZE_GRACE_MS - 1
	menu.update_pointer(hand, away[0], away[1], true)
	check(not menu._tooltip.visible, "Looking elsewhere past the grace hides the tip")
	menu.update_pointer(hand, on_tip[0], on_tip[1], true)
	check(not menu._tooltip.visible and menu._hover[hand] == 21, "With no tip showing, the eyes reach the upper button")
	menu.update_pointer(hand, away[0], away[1], true)
	menu._tooltip_gaze_ms = -1; menu._hide_tooltip()
	check(menu.press_pointer(hand, on_button[0], on_button[1], true) and menu.activated == [20], "Looking at a button and pinching still clicks it")
	menu.pointer_held = func(_hand: String) -> bool: return true
	menu.update_pointer(hand, on_button[0], on_button[1], true)
	check(not menu._tooltip.visible, "A held pinch hides the tip as before")
	menu.update_pointer(hand, away[0], away[1], true)
	check(not menu._tip_dwell.has(hand), "Leaving the button while holding also resets gaze dwell")
	menu.free()

func run() -> void:
	var menu := Menu.new(); root.add_child(menu); menu.visible = true
	menu._button(10, "", Vector2.ZERO, Vector2(0.15, 0.08), true, "folder")
	menu._button(11, "", Vector2(0.2, 0), Vector2(0.15, 0.08), true, "folder")
	for empty in [null, "", " \t\r\n ", "\u00a0\u3000", "\u200b\ufeff", 0, {}]:
		menu._tips[10] = empty
		menu.update_pointer("right_hand", menu.to_global(Vector3(0, 0, 1)), -menu.global_basis.z, true)
		check(menu._tooltip == null, "Empty metadata never allocates a tooltip: " + str(empty))
	menu._tips[10] = "  A real filename  "
	menu.update_pointer("right_hand", menu.to_global(Vector3(0, 0, 1)), -menu.global_basis.z, true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == "A real filename", "Normal tooltip still shows trimmed text")
	var held_queries: Array[String] = []
	menu.pointer_held = func(hand: String) -> bool:
		held_queries.append(hand)
		return false
	menu.update_pointer("left_hand", Vector3.ZERO, Vector3.ZERO, false)
	check(menu._tooltip.visible and held_queries == ["right_hand"], "An idle second hand preserves the other hand's tooltip")
	held_queries.clear()
	menu.update_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
	for frame in 3: menu._update_tooltip()
	check(held_queries.is_empty() and not menu._tooltip.visible and menu._tooltip_owner.is_empty(), "Idle hands release the tooltip once without polling triggers")
	menu.pointer_held = Callable()
	menu.update_pointer("right_hand", menu.to_global(Vector3(0, 0, 1)), -menu.global_basis.z, true)
	for empty in [null, "", " \t\n", "\u200b\u3000", {}]:
		menu._tips[11] = empty
		menu.update_pointer("right_hand", menu.to_global(Vector3(0.2, 0, 1)), -menu.global_basis.z, true)
		check(not menu._tooltip.visible and menu._tooltip.get_child(0).text.is_empty(), "Empty next item clears old content")
	menu._tips[10] = "Disabled reason"
	menu._buttons[0].enabled = false; menu._buttons[0].hover_disabled = true
	menu.update_pointer("right_hand", menu.to_global(Vector3(0, 0, 1)), -menu.global_basis.z, true)
	check(menu._tooltip.visible, "Meaningful disabled explanation remains available")
	menu._buttons[0].node.visible = false; menu._update_tooltip()
	check(not menu._tooltip.visible, "Clipped row cannot leave a tooltip behind")
	menu._buttons[0].node.visible = true; menu._update_tooltip()
	check(menu._tooltip.visible, "Restored hovered row shows its content")
	menu.dismiss()
	check(not menu._tooltip.visible and menu._tooltip.get_child(0).text.is_empty(), "Dismiss removes the old tooltip")
	menu.visible = true; menu._update_tooltip()
	check(not menu._tooltip.visible, "Reopening without a hover has no black box")
	var long_name := "A very long filename with Chinese 中文 and 日本語 " + "long-name-".repeat(18) + ".mp4"
	menu._buttons[0].enabled = true; menu._tips[10] = long_name
	menu.update_pointer("right_hand", menu.to_global(Vector3(0, 0, 1)), -menu.global_basis.z, true)
	check(menu._tooltip.visible and menu._tooltip.get_child(0).text == long_name and menu._tooltip.mesh.size.x <= 0.901 and menu._tooltip.mesh.size.y > 0.046, "Long names remain complete in a bounded multiline tooltip")
	menu._buttons[0].node.position.y += 0.13
	menu.update_pointer("right_hand", menu.to_global(Vector3(0, 0.13, 1)), -menu.global_basis.z, true)
	check(menu._tooltip.position.y > 0.13, "Tooltip follows the tile's actual scrolled position")
	var library := preload("res://scripts/library_menu.gd").new(); root.add_child(library); library.visible = true
	var previous_language: String = library.I18n.choice
	library.I18n.use("zh")
	library.attach_platform(RefCounted.new())
	library.section = library.Section.CLOUD
	for compact in [false, true]:
		library.compact = compact
		library.refresh()
		var refresh_buttons: Array = library._buttons.filter(func(button): return button.target == library.REFRESH)
		var layout := "Compact" if compact else "Expanded"
		check(refresh_buttons.size() == 1, layout + " cloud toolbar has a refresh button")
		if refresh_buttons.size() != 1: continue
		var button: Node3D = refresh_buttons[0].node
		library.update_pointer("right_hand", button.to_global(Vector3(0, 0, 1)), -button.global_basis.z, true)
		check(library._tooltip != null and library._tooltip.visible and library._tooltip.get_child(0).text == "刷新", layout + " cloud refresh shows its localized tooltip")
	library.I18n.use(previous_language)
	for section in [library.Section.LOCAL, library.Section.SMB, library.Section.DLNA, library.Section.CLOUD]:
		for layout in ["grid", "list", "compact"]:
			library._clear_layout(); library.section = section; library.compact = layout == "compact"; library.view_mode = "list"
			library.rows.assign([{"title": long_name, "icon": "folder"}, {"title": "Short.mp4", "icon": "video"}])
			if layout == "compact": library._draw_compact_rows()
			else:
				library._list = Node3D.new(); library.add_child(library._list); library._decorations.append(library._list)
				for i in library.rows.size():
					if layout == "grid": library._tile(library.ROW_BASE + i, library.rows[i], Vector2(i * 0.4, 0))
					else: library._media_row_button(library.ROW_BASE + i, library.rows[i], Vector2(0, -i * 0.12))
			check_name_hover(library, library.ROW_BASE, long_name, true, "%s/%s long" % [section, layout])
			check_name_hover(library, library.ROW_BASE + 1, "Short.mp4", false, "%s/%s short" % [section, layout])
	for compact in [false, true]:
		for home_tab in [0, 1]:
			library._clear_layout(); library.section = library.Section.RECENT; library.compact = compact; library.collections.home_tab = home_tab
			library._list = Node3D.new(); library.add_child(library._list); library._decorations.append(library._list)
			for i in 2:
				library._media_row_button(library.ROW_BASE + i, {"title": long_name if i == 0 else "Short.mp4", "uri": "file:///tooltip-%d.mp4" % i}, Vector2(0, -i * 0.12))
			check_name_hover(library, library.ROW_BASE, long_name, true, "Recent/favorites long")
			check_name_hover(library, library.ROW_BASE + 1, "Short.mp4", false, "Recent/favorites short")
	for layout in ["grid", "poster", "list"]:
		library._clear_layout(); library.section = library.Section.MEDIA_SERVER; library.compact = false
		library.server_browser.view = "scenes"; library.server_browser.capabilities = {"artwork": layout != "grid"}
		library._list = Node3D.new(); library.add_child(library._list); library._decorations.append(library._list)
		for i in 2:
			var row := {"title": long_name if i == 0 else "Short.mp4", "scene": {"basename": long_name if i == 0 else "original-name.mp4"}}
			if layout == "list": library.server_browser.media_row(library.ROW_BASE + i, row, Vector2(0, -i * 0.14))
			else: library.server_browser.tile(library.ROW_BASE + i, row, Vector2(i * 0.4, 0))
		check_name_hover(library, library.ROW_BASE, long_name, true, "Media server %s long" % layout)
		check_name_hover(library, library.ROW_BASE + 1, "Short.mp4", false, "Media server %s short" % layout)
	# Wrapping alone does not hide any characters. A complete two-line title needs no tooltip.
	library._clear_layout(); library._list = Node3D.new(); library.add_child(library._list); library._decorations.append(library._list)
	var wrapped_name := "中".repeat(70)
	check(library.server_browser.wrapped_lines(wrapped_name, 1.19, 20).size() == 2, "Fixture uses a complete two-line title")
	library.server_browser.media_row(library.ROW_BASE, {"title": wrapped_name}, Vector2.ZERO)
	check_name_hover(library, library.ROW_BASE, wrapped_name, false, "Media server wrapped title")
	library.free()
	check_gaze_tooltips()
	menu.queue_free(); await process_frame
	for failure in failures: push_error(failure)
	print("Menu tooltips: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
