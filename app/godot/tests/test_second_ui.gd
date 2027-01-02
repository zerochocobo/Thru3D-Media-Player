extends SceneTree
## Compare both real hosts under the same state. A hidden node is never counted
## as a usable shortcut. Exercise release-based actions through real rays.
const Player := preload("res://scripts/modern_ui/player.gd")
const PhotoHost := preload("res://scripts/modern_ui/photo.gd")
const Puzzle := preload("res://scripts/modern_ui/puzzle.gd")
const Colors := preload("res://scripts/ui_theme.gd")
const Library := preload("res://scripts/modern_ui/library.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const Editor := preload("res://scripts/modern_ui/toolbar_editor.gd")
const Demo := preload("res://tests/render_second_ui.gd")
const Navigation := preload("res://tests/test_library_path_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const CastPanel := preload("res://scripts/cast_panel.gd")
const Policy := preload("res://scripts/media_privacy.gd")
const Sweep := preload("res://tests/test_player_menu_activation_sweep.gd")
const MediaServers := preload("res://tests/test_media_servers.gd")
const Servers := preload("res://scripts/media_server_browser.gd")
var video_targets := Player.bar_targets()
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		print("FAIL: ", label)

func target(menu: Node3D, id: int) -> Dictionary:
	for button in menu._buttons:
		if button.target == id and button.node.is_visible_in_tree(): return button
	return {}

func ray(button: Dictionary, y := 0.0) -> Array:
	var node: Node3D = button.node
	return [node.to_global(Vector3(0, y, 0.4)), -node.global_basis.z.normalized()]

func click(menu: Node3D, id: int, hand := "right_hand", y := 0.0) -> void:
	var button := target(menu, id)
	check(not button.is_empty(), "missing %d" % id)
	if button.is_empty(): return
	var aim := ray(button, y)
	var hit: Dictionary = menu.ray_hit(aim[0], aim[1])
	check(hit.get("target") == id and hit.get("enabled", false), "ray %d intercepted by %s" % [id, hit.get("target")])
	if hit.get("target") != id: return
	menu.press_pointer(hand, aim[0], aim[1], true)
	menu.release_pointer(hand, aim[0], aim[1], true)

func visible_actions(menu: Node3D, measure := false) -> Dictionary:
	var result := {}
	for button in menu._buttons:
		if not button.node.is_visible_in_tree(): continue
		var id: int = button.target
		if id in [Player.MORE, Player.EDIT, Player.FOLD, Library.Chrome.FEATURE]: continue
		if button.get("resting", false): continue # what the film cannot use now, greyed in the user's place
		if not result.has(id): result[id] = []
		result[id].append(button.enabled)
		if measure and button.enabled and (video_targets.has(id) or (menu is Library and id >= Library.NAV_BASE and id < Library.NAV_BASE + Library.NAV.size())):
			var aim := ray(button)
			var hit: Dictionary = menu.ray_hit(aim[0], aim[1])
			check(hit.get("target") == id, "ray parity for %d got %s" % [id, hit.get("target")])
	return result

func preferences() -> void:
	var prefs := Prefs.new()
	var config := ConfigFile.new()
	config.set_value("ui", "layout", "future")
	config.set_value("ui", "player_toolbar", {"version":2, "slots":[]})
	prefs.restore(config)
	check(prefs.modern() and prefs.toolbar == Prefs.DEFAULT_BAR, "safe defaults")
	config.set_value("ui", "layout", "classic")
	prefs.restore(config)
	check(not prefs.modern(), "whoever chose Classic keeps it")
	config.set_value("ui", "layout", "modern")
	config.set_value("ui", "player_toolbar", {"version":1, "slots":Prefs.LEGACY_BAR})
	prefs.restore(config)
	check(prefs.toolbar == Prefs.DEFAULT_BAR, "legacy defaults use recommended upper actions")
	config.set_value("ui", "player_toolbar", {"version":1, "slots":["video.picture", "video.picture", "bad", null, "video.volume", "video.pip"]})
	prefs.restore(config)
	check(prefs.modern() and prefs.toolbar == ["video.music", "video.picture", "", "", "", "", "video.pip", ""], "unknown and duplicate keys")
	check(video_targets.size() == Prefs.ACTIONS.size() and Prefs.ACTIONS.keys().all(func(k): return video_targets.values().has(k)), "every action is registered exactly once")
	var editor := Editor.new()
	editor.open(prefs)
	editor.press(Editor.RESET, prefs)
	editor.press(Editor.CANCEL, prefs)
	check(prefs.toolbar[2] == "", "reset is cancellable")
	config.set_value("ui", "player_toolbar", {"version":2, "slots":["video.record", "", "video.pip", "", "", "video.favorite"]})
	prefs.restore(config)
	check(prefs.toolbar == ["video.music", "video.record", "", "video.pip", "", "", "video.favorite", ""], "six-slot positions retained")
	var saved := ["video.music", "video.bookmarks", "video.favorite", "video.recenter", "video.picture", "video.screenshot", "video.record", "video.danmaku"]
	config.set_value("ui", "player_toolbar", {"version":3, "slots":saved.duplicate()})
	prefs.restore(config)
	check(prefs.toolbar == saved, "explicit eight-slot layout keeps pinned danmaku")
	editor.open(prefs)
	editor.press(Editor.RESET, prefs)
	editor.press(Editor.APPLY, prefs)
	check(prefs.toolbar == Prefs.DEFAULT_BAR, "default restored")
	prefs.apply_theme(config)
	check(Colors.current == "pearl" and Colors.light() and not Colors.glass and not config.has_section_key("ui", Colors.KEY) and not config.has_section_key("ui", Colors.MATERIAL_KEY), "implicit Pearl never saved as a user choice")
	prefs.layout = "classic"
	prefs.apply_theme(config)
	check(Colors.current == Colors.DEFAULT, "implicit classic color")
	for selected in ["ocean", "custom", Colors.DEFAULT]:
		config.set_value("ui", Colors.KEY, selected)
		config.set_value("ui", Colors.CUSTOM_KEY, {"background":"40192a", "accent":"ffb060", "text":"auto"})
		for layout in ["modern", "classic"]:
			prefs.layout = layout
			prefs.apply_theme(config)
			check(Colors.current == selected and Colors.custom_data.background == Color("40192a"), "preserve explicit " + selected)

func file_actions(menu: Node3D) -> void:
	var folder: Rect2 = target(menu, 100).rect
	var close: Rect2 = target(menu, 107).rect
	check(folder.end.x <= close.position.x and close.end.x < 0 and close.get_center().x - folder.get_center().x <= 0.11, "file actions grouped on left with separate hits")
	for id in [100, 107]:
		if not target(menu, id).enabled: continue
		var aim := ray(target(menu, id))
		check(menu.ray_hit(aim[0], aim[1]).get("target") == id, "file action %d reachable" % id)

func photos() -> void:
	var menu := PhotoHost.new()
	root.add_child(menu)
	menu.favorite_provider = func(): return {"enabled":true}
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	for change in [{}, {"gallery_focus":1}, {"layout":3}, {"layout":4, "archive_mode":true}, {"portrait_requested":true},
			{"layout":0,"animated":true}, {"has_image":false,"loading":true}, {"layout":1,"native_stereo":true}]:
		var state := Demo.photo_state().merged(change, true)
		menu.state_provider = func(): return state
		menu.ui_prefs.layout = "classic"
		menu._reset_navigation()
		menu.refresh()
		var baseline := visible_actions(menu)
		menu.ui_prefs.layout = "modern"
		for keys in [["", "", "", "", "", ""], Prefs.DEFAULT_PHOTO_BAR]:
			menu.ui_prefs.photo_toolbar = keys.duplicate()
			menu._reset_navigation(); menu.refresh()
			var actions := visible_actions(menu)
			menu._activate(Player.MORE)
			actions.merge(visible_actions(menu), true)
			menu._activate(Player.MORE)
			check(image_actions(actions) == baseline, "photo parity %s %s" % [change, keys])
		check(is_equal_approx(target(menu, 107).rect.get_center().y, 0.215), "photo close in upper row")
		file_actions(menu)
		for button in menu._buttons:
			if not button.node.is_visible_in_tree() or not button.enabled: continue
			if is_equal_approx(button.node.position.y, 0.215):
				check(absf(button.rect.get_center().x) + button.rect.size.x / 2 <= 0.58, "photo tray contains %d" % button.target)
			var aim := ray(button)
			var hit: Dictionary = menu.ray_hit(aim[0], aim[1])
			check(hit.get("target") == button.target, "photo %s ray %d got %s" % [change, button.target, hit.get("target")])
	var events := []
	menu.action_requested.connect(func(op): events.append(op))
	menu.state_provider = Demo.photo_state
	menu.refresh()
	click(menu, menu.PHOTO_PUZZLE, "left_hand")
	click(menu, menu.PHOTO_NEXT)
	click(menu, menu.PHOTO_LAYOUT)
	click(menu, menu.PHOTO_LAYOUT_BASE + 4)
	click(menu, menu.PHOTO_MAGAZINE_ORDER + 1)
	check(events == ["photo_puzzle", "photo_next", "photo_layout_4", "photo_magazine_rtl"], "photo actions once %s" % [events])
	for action in [menu.PHOTO_LAYOUT, menu.PHOTO_GALLERY, menu.MODE, menu.PHOTO_DEPTH]:
		var baseline := {}
		for layout in ["classic", "modern"]:
			menu.ui_prefs.layout = layout
			menu._reset_navigation()
			menu.refresh()
			click(menu, action)
			menu.refresh_values()
			if layout == "classic": baseline = visible_actions(menu)
			elif action in [menu.PHOTO_GALLERY, menu.MODE]:
				# A panel as wide as the bar takes the row of shortcuts' place, and nothing else's.
				var row := [menu.PHOTO_AUDIO, 100, 107, 108, menu.FAVORITE, menu.PHOTO_LAYOUT, menu.PHOTO_RETURN, menu.PHOTO_SHUFFLE, menu.PHOTO_PUZZLE, menu.PHOTO_ONLINE, menu.PHOTO_SAVE]
				var kept := baseline.duplicate()
				for id in row: kept.erase(id)
				check(visible_actions(menu) == kept and kept.size() < baseline.size(), "photo popup %d replaces only the shortcut row" % action)
				var low := INF
				for button in menu._buttons:
					if button.node.is_visible_in_tree() and not button.target in row and button.node.position.y > 0.15: low = minf(low, button.node.position.y - button.node.mesh.size.y * 0.5)
				check(low > 0.17 and low < 0.26, "photo popup %d stands on the bar: %.3f" % [action, low])
				click(menu, action)
				check(not target(menu, 107).is_empty() and not target(menu, menu.PHOTO_PUZZLE).is_empty(), "closing photo popup %d brings the row back" % action)
			else: check(image_actions(visible_actions(menu)) == baseline, "photo popup %d" % action)
	menu.free()
	var puzzle := Puzzle.new()
	root.add_child(puzzle)
	puzzle.visible = true
	puzzle.mode = "setup"
	puzzle.can_start = true
	puzzle.refresh()
	puzzle.requested.connect(func(op): events.append(op))
	for id in [11, 51, 61, 17]: click(puzzle, id)
	check(puzzle.standing and puzzle.piece_count == puzzle.difficulty_counts()[1] and puzzle.random_rotation and events.back() == "start", "puzzle options and start")
	puzzle.mode = "hub"
	puzzle.records = [Demo.puzzle_record()]
	puzzle.deleting = "x"
	puzzle.refresh()
	click(puzzle, 31)
	check(puzzle.deleting.is_empty() and events.back() == "start", "cancel keeps puzzle")
	puzzle.free()

## The classic bar has no buttons for the image shortcuts; test_bar_shortcuts.gd has these.
func image_actions(actions: Dictionary) -> Dictionary:
	for id in actions.keys():
		if PhotoHost.PhotoActions.owns(id): actions.erase(id)
	return actions

func video_popups() -> void:
	var state := Demo.video_state()
	state.picture_quality_supported = true
	state.audio_options = [{"value":1, "label":"Audio 1"}, {"value":2, "label":"Audio 2"}]
	state.subtitle_options = [{"id": 2, "title":"Subtitle 2", "codec":"subrip"}]
	var menu := Player.new()
	menu.state_provider = func(): return state
	root.add_child(menu)
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	for action in [111, menu.MODE]:
		var expected := {}
		for path in ["classic", "pinned", "overflow"]:
			menu.ui_prefs.layout = "classic" if path == "classic" else "modern"
			menu.ui_prefs.toolbar = ["", "", "", "", "", "", "", ""]
			if path == "pinned" and video_targets.has(action): menu.ui_prefs.toolbar[3] = video_targets[action]
			menu._reset_navigation()
			menu.refresh()
			var initial := visible_actions(menu)
			if path == "overflow" and video_targets.has(action): click(menu, Player.MORE)
			click(menu, action)
			menu.refresh_values()
			var added := visible_actions(menu)
			# An overflow command now remains on the bar as well as opening the popup.
			if path == "overflow" and video_targets.has(action):
				check(added.get(action) == [true], "one recent action outside popup")
				added.erase(action)
			for id in initial: added.erase(id)
			check(not added.is_empty() and not menu.tools_open(), "%s opens %s" % [path, action])
			if path == "classic": expected = added
			else: check(expected == added, "%s popup parity %d" % [path, action])
			if action != menu.MODE or path == "classic": continue
			for id in [100, 107, Player.MORE]: check(target(menu, id).is_empty(), "the mode panel takes the shortcut row's place")
			for id in [102, 109, 110, 112, menu.MODE, 11]: check(not target(menu, id).is_empty(), "the bar itself stays under the mode panel")
			click(menu, action)
			check(not target(menu, 107).is_empty() and not target(menu, Player.MORE).is_empty(), "closing the mode panel brings the row back")
	state.capture = {"available": true, "recording": true, "duration_ms": 1000}
	menu._reset_navigation(); menu.refresh(); click(menu, menu.MODE)
	check(not target(menu, menu.CAPTURE_RECORD).is_empty(), "a recording can be stopped beside the mode panel")
	menu.free()

## What a panel offers, whatever it looks like: its actions, and the settings its fields hold. An
## on/off pair counts once, because the modern row only shows the way out of its present state.
func offered(menu: Node3D, result: Dictionary) -> void:
	var pairs := {menu.SCREEN_CINEMA_OFF: menu.SCREEN_CINEMA, menu.GRIP_ROTATION_OFF: menu.GRIP_ROTATION_ON,
		menu.VR_SPACE_LOCK_OFF: menu.VR_SPACE_LOCK_ON, menu.VR_GAUGES_OFF: menu.VR_GAUGES_ON}
	if menu is PhotoHost: pairs.merge({menu.PHOTO_GROUND_VERTICAL_OFF: menu.PHOTO_GROUND_VERTICAL_ON, menu.PHOTO_STEADY_OFF: menu.PHOTO_STEADY_ON})
	for button in menu._buttons:
		if not button.node.is_visible_in_tree() or button.get("resting", false) or menu._choice_tile(button.target): continue
		var field: Dictionary = menu.choices.targets.get(button.target, {})
		if field.has("key"): result["field " + str(field.key)] = true
		elif button.target < menu.SLIDER_RESET_BASE or button.target >= menu.SLIDER_RESET_BASE + 1000: result[pairs.get(button.target, button.target)] = true
	for id in menu._adjust_rows: result["slider " + str(menu._adjust_rows[id].key)] = true

func same_offer(menu: Node3D, name: String, visit: Callable, ignored: Array) -> void:
	var seen := {}
	var shortcuts := {} # the modern strip gives its place to a panel opened from the bar, and returns with it closed
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		menu._reset_navigation(); menu.refresh()
		if layout == "modern":
			for button in menu._buttons:
				if button.node.is_visible_in_tree() and absf(button.node.position.y - 0.215) < 0.03: shortcuts[button.target] = true
		seen[layout] = {}
		visit.call(seen[layout])
	for id in ignored: seen.classic.erase(id); seen.modern.erase(id)
	var lost: Array = seen.classic.keys().filter(func(id): return not seen.modern.has(id) and not shortcuts.has(id))
	var extra: Array = seen.modern.keys().filter(func(id): return not seen.classic.has(id))
	check(seen.classic.size() > 3 and lost.is_empty() and extra.is_empty(), "%s offers the same in both layouts: lost %s, extra %s" % [name, lost, extra])

## No page under the settings' tabs may run out of the panel, however many of its rows are on offer: the
## 2D to 3D page did when it got one more (0.20.14, reported 2026-12-30). A row too many has to share a line
## or open a page: the lines may close up to 0.06 m (Playback with everything on offer has 0.063), not further.
func settings_room(script: GDScript = Player) -> void:
	var state := Demo.video_state().merged({"depth_available": true, "depth_requested": true, "alpha_available": true, "flat_passthrough_requested": true,
		"portrait_requested": true, "screen_curve_modes_available": true, "screen_curve_available": true, "can_mirror": true, "skip_range": {"available": true},
		"danmaku": {"api": true}, "media_format": {"width": 3840, "height": 2160}}, true)
	var menu: Node3D = script.new()
	menu.state_provider = func(): return state
	root.add_child(menu)
	menu.visible = true; menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		for page in ["playback", "depth stretch", "depth fill", "alpha", "screen", "screen vr"]:
			state.geometry = int(page == "screen vr"); state.stereo = page == "screen vr"
			state.depth_render = "fill" if page == "depth fill" else "stretch"
			menu._reset_navigation(); menu.section = 1
			menu._depth_expanded = page.begins_with("depth"); menu._alpha_expanded = page == "alpha"
			if page.begins_with("screen"): menu._activate(menu.SCREEN_SETTINGS)
			menu.refresh()
			var meshes: Array[Node] = menu.find_children("*", "MeshInstance3D", true, false).filter(func(node): return node.mesh is QuadMesh and not node.is_queued_for_deletion())
			var panels := meshes.filter(func(node): return node.mesh.size.is_equal_approx(Vector2(menu.POPUP_WIDTH, menu.SETTINGS_HEIGHT)))
			check(panels.size() == 1, "%s %s: one settings panel" % [layout, page])
			if panels.size() != 1: continue
			var rows := meshes.filter(func(node): return node.has_meta("card_row") or menu._buttons.any(func(button): return button.node == node and button.has("card_row")))
			var low := INF; var least := INF
			for row in rows:
				low = minf(low, (panels[0].global_transform.affine_inverse() * row.global_position).y - row.mesh.size.y * 0.5 + menu.SETTINGS_HEIGHT * 0.5)
				least = minf(least, row.mesh.size.y + menu.cards.SEAM)
			var foot := 0.015 if page.begins_with("screen") else 0.040 # the other pages keep the status line under their rows
			check(rows.size() > 3 and low >= foot, "%s %s: the last row ends %.3f m above the panel's edge, needs %.3f" % [layout, page, low, foot])
			check(least >= 0.06, "%s %s: rows closed up to %.4f m" % [layout, page, least])
	menu.free()

func panel_parity() -> void:
	var state := Demo.video_state().merged(Demo.extra_actions(), true)
	state.merge({"picture_quality_supported": true, "picture_anime4k": true, "picture_mono": true, "picture_anime4k_tiers": [true, true, true, true],
		"picture_clear_available": true, "picture_inherit_available": true, "picture_interpolation": true, "picture_source": "file",
		"screen_curve_modes_available": true, "screen_curve_available": true, "can_mirror": true, "spatial_fov_available": true, "depth_requested": true,
		"alpha_available": true, "portrait_requested": false, "playback_speed": 1.5, "screen_dimensions": Vector2(3.2, 1.8),
		"audio_options": [{"value": 1, "label": "Audio 1"}, {"value": 2, "label": "Audio 2"}, {"value": 3, "label": "3"}, {"value": 4, "label": "4"}, {"value": 5, "label": "5"}],
		"subtitle_options": [{"id": 2, "title": "Subtitle 2", "codec": "subrip"}], "subtitle_track": 2, "subtitle_below_available": true}, true)
	var menu := Player.new()
	menu.state_provider = func(): return state
	root.add_child(menu)
	menu.visible = true; menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	var headers := [400, menu.SETTINGS_CLOSE, 11, 12, menu.PLAYBACK_SETTINGS, menu.SCREEN_SETTINGS, menu.MORE, menu.EDIT, menu.FOLD,
		menu.CAPTURE, menu.CAPTURE_PICTURE, menu.CAPTURE_RECORD, menu.SCREEN_PLACEMENT_GROUP, menu.VR_VIEW_GROUP,
		menu.DANMAKU_OPEN] # In More; the shared-action test covers it.
	var open := func(result: Dictionary) -> void: menu.refresh(); offered(menu, result)
	same_offer(menu, "playback settings", func(result):
		menu._activate(11); offered(menu, result)
		menu._depth_expanded = true; open.call(result)
		menu._depth_expanded = false; menu._alpha_expanded = true; open.call(result), headers)
	for kind in ["flat", "upright", "vr"]:
		state.geometry = int(kind == "vr"); state.stereo = kind == "vr"; state.screen_cinema = kind == "upright"
		same_offer(menu, kind + " screen settings", func(result):
			menu._activate(menu.SCREEN_SETTINGS)
			for group in [menu.SCREEN_PLACEMENT_GROUP, menu.SCREEN_SHAPE_GROUP, menu.SCREEN_ROTATION_GROUP, menu.SCREEN_RECENTER_GROUP,
				menu.VR_VIEW_GROUP, menu.VR_ORIENTATION_GROUP, menu.VR_RECENTER_GROUP]:
				menu._expanded_screen_group = group; open.call(result), headers)
	for focus in 3:
		state.stereo_focus_mode = focus
		same_offer(menu, "stereo viewing %d" % focus, func(result):
			menu.section = 1; menu._adjustment = "stereo_view"; open.call(result), headers)
	state.geometry = 0; state.stereo = false; state.screen_cinema = false
	same_offer(menu, "picture", func(result):
		menu._activate(menu.PICTURE_OPEN)
		for tab in 3:
			menu._picture_tab = tab
			for advanced in [false, true]:
				menu._picture_advanced = advanced
				for page in 3: menu._grade_page = page; open.call(result), headers)
	for outside in 3:
		state.danmaku = {"available": true, "enabled": true, "density": 1, "mode": int(outside == 2), "cover_screen": outside == 0, "outside_available": true, "status": ""}
		same_offer(menu, "danmaku %d" % outside, func(result): menu._activate(menu.DANMAKU_OPEN); offered(menu, result), headers)
	same_offer(menu, "audio", func(result): menu._activate(111); offered(menu, result), headers)
	for geometry in 2:
		state.geometry = geometry
		same_offer(menu, "subtitles %d" % geometry, func(result):
			menu._activate(110)
			menu._set_subtitle_detail("appearance")
			for section in [menu.SUBTITLE_COMMON, menu.SUBTITLE_PLACEMENT, menu.SUBTITLE_COLORS]:
				menu._subtitle_section = section; open.call(result), headers + [menu.SUBTITLE_COMMON])
	menu.free()
	var photo := PhotoHost.new()
	var picture := Demo.photo_state()
	picture.merge({"layout": 0, "can_mirror": true, "fill_mode": "stretch", "native_stereo": false, "depth_mode_choice": true}, true)
	photo.state_provider = func(): return picture
	root.add_child(photo)
	photo.visible = true; photo.set_process(false)
	photo._layout_eye = Vector3(0, 0, 1.6)
	same_offer(photo, "photo settings", func(result):
		photo._activate(11)
		for group in photo.PHOTO_GROUPS: photo._expanded_photo_group = group[0]; photo.refresh(); offered(photo, result), headers + [photo.PHOTO_PICTURE_GROUP, photo.CLOSE])
	for layout in [0, 2, 3, 4]:
		picture.layout = layout; picture.gallery_focus = -1
		for page in ["photo_view", "photo_curve", "color_grade"]:
			same_offer(photo, "photo %s %d" % [page, layout], func(result):
				photo._adjustment = page
				for grade in 3: photo._grade_page = grade; photo.refresh(); offered(photo, result), headers)
	photo.free()

## Rules every playback panel keeps in both layouts: how tall it may be, and how a list opens on it.
func panel_rules() -> void:
	for layout in ["classic", "modern"]:
		var state := Demo.video_state().merged(Demo.extra_actions(), true)
		state.merge({"picture_quality_supported": true, "picture_quality": true, "picture_quality_available": true, "picture_anime4k": true, "picture_mono": true,
			"picture_anime4k_tiers": [true, true, true, true], "screen_curve_modes_available": true, "screen_curve_available": true, "alpha_available": true, "depth_available": true,
			"depth_requested": false, "listening_available": true, "listening_enabled": true, "listening_target": "zh-Hans", "narration_available": true}, true)
		var menu := Player.new()
		menu.state_provider = func(): return state
		root.add_child(menu)
		menu.visible = true; menu.set_process(false)
		menu._layout_eye = Vector3(0, 0, 1.6)
		menu.ui_prefs.layout = layout; menu.refresh()
		var lists := {}
		var visit := func(name: String) -> void:
			menu.refresh()
			check(menu._backdrop.mesh.size.y <= Player.SETTINGS_HEIGHT + 0.001, "%s %s stays low: %.3f" % [layout, name, menu._backdrop.mesh.size.y])
			for item: Dictionary in menu.choices.targets.values().filter(func(entry: Dictionary) -> bool: return entry.kind == "open"):
				menu.choices.opened = str(item.key); menu.choices.offset = 0; menu.refresh()
				open_list(menu, "%s %s %s" % [layout, name, item.key], lists)
				menu.choices.opened = ""; menu.refresh()
		menu._activate(11)
		for tab: Array in menu._settings_tabs():
			if tab[0] == 12: continue # information grows with the file
			menu._open_settings_tab(tab[0]); visit.call("settings %s" % tab[1])
		for group in [menu.SCREEN_SHAPE_GROUP, menu.SCREEN_ROTATION_GROUP, menu.SCREEN_RECENTER_GROUP]:
			menu._activate(menu.SCREEN_SETTINGS); menu._expanded_screen_group = group; visit.call("screen page %d" % group)
		menu._reset_navigation(); menu._activate(menu.PICTURE_OPEN)
		for tab in 3: menu._picture_tab = tab; visit.call("picture %d" % tab)
		menu._reset_navigation(); menu._activate(110)
		for detail in ["listening", "narration", "appearance"]: menu._set_subtitle_detail(detail); visit.call("subtitles %s" % detail)
		check(lists.size() >= 8, "%s lists were really opened: %d" % [layout, lists.size()])
		menu._reset_navigation(); menu._activate(11); menu._open_settings_tab(menu.DEPTH_GROUP)
		leave_list(menu, menu.ALPHA_GROUP, layout + " settings")
		check(menu._settings_tab() == menu.ALPHA_GROUP, layout + " settings went to the tab pressed")
		menu._reset_navigation(); menu._activate(110); menu._set_subtitle_detail("listening"); menu.refresh()
		leave_list(menu, menu.SUBTITLE_APPEARANCE, layout + " subtitles")
		check(menu._subtitle_detail_group() == "appearance", layout + " subtitles went to the tab pressed")
		# A running tool shows on its tab before the tab is opened.
		menu._reset_navigation(); menu._activate(11)
		check(running_tabs(menu).is_empty(), layout + " idle tools leave their tabs plain")
		state.depth_requested = true; state.depth_enabled = true; menu.refresh()
		check(running_tabs(menu) == [menu.DEPTH_GROUP], layout + " 2D to 3D running is marked on its tab")
		menu.free()

## One press on another tab puts the open list away and goes there.
func leave_list(menu: Node3D, tab: int, name: String) -> void:
	var fields: Array = menu.choices.targets.values().filter(func(item: Dictionary) -> bool: return item.kind == "open")
	check(not fields.is_empty(), name + " has a list to leave open")
	if fields.is_empty(): return
	menu.choices.opened = str(fields[0].key); menu.refresh()
	var aim := ray(target(menu, tab))
	menu.press_pointer("right", aim[0], aim[1], true); menu.release_pointer("right", aim[0], aim[1], true)
	check(menu.choices.opened.is_empty(), name + " list is put away by the tab")

func running_tabs(menu: Node3D) -> Array:
	return menu._settings_tabs().map(func(tab: Array) -> int: return tab[0]).filter(func(id: int) -> bool:
		return target(menu, id).node.get_children().any(func(child: Node) -> bool:
			return child is MeshInstance3D and child.visible and child.mesh.size.is_equal_approx(Vector2.ONE * 0.010)))

func open_list(menu: Node3D, name: String, lists: Dictionary) -> void:
	var options: Array = menu.choices.popup.get("choices", [])
	lists[name] = options.size()
	check(options.size() > 5 or menu.choices._shown == options.size(), "%s: a short list shows all %d" % [name, options.size()])
	check(menu.choices._shown >= mini(4, options.size()), "%s: %d of %d shown" % [name, menu.choices._shown, options.size()])
	var field: Dictionary = menu._buttons.filter(func(button: Dictionary) -> bool:
		var item: Dictionary = menu.choices.targets.get(button.target, {})
		return item.get("kind", "") == "open" and str(item.get("key", "")) == menu.choices.opened)[0]
	for button: Dictionary in menu._buttons:
		var item: Dictionary = menu.choices.targets.get(button.target, {})
		if item.get("kind", "") != "choose" or str(item.get("key", "")) != menu.choices.opened: continue
		check(not button.rect.grow(-0.001).intersects(field.rect), name + ": an option lies on its own field")
		var aim := ray(button)
		check(menu.ray_hit(aim[0], aim[1]).get("target") == button.target, name + ": the option takes its own ray")

func danmaku_placement() -> void:
	var key := "danmaku_ring_position"
	for path in ["classic", "pinned", "overflow"]:
		var menu := Player.new()
		var state := Demo.video_state().merged(Demo.extra_actions(), true)
		state.danmaku.outside_available = true
		state.danmaku.ring_position = "around"
		menu.state_provider = func(): return state
		menu.ui_prefs.layout = "classic" if path == "classic" else "modern"
		if path == "pinned": menu.ui_prefs.toolbar[0] = "video.danmaku"
		root.add_child(menu)
		menu.visible = true
		menu.set_process(false)
		menu._layout_eye = Vector3(0, 0, 1.6)
		var saved := []
		menu.setting_requested.connect(func(setting, value):
			state.danmaku[setting.trim_prefix("danmaku_")] = value
			if setting == key: saved.append(value))
		menu.refresh()
		if path == "overflow": click(menu, menu.MORE)
		click(menu, menu.DANMAKU_OPEN)
		check(choice(menu, key, null) < 0, path + " no placement when covering")
		click(menu, menu.DANMAKU_COVER)
		var field := target(menu, choice(menu, key, null))
		check(not field.is_empty() and field.select_caption.text == "Around the picture", path + " longest position fits")
		for placement in ["above", "below", "both", "around"]:
			click(menu, choice(menu, key, null))
			check(menu.choices.opened == key and menu.choices.popup.choices.size() == 4, path + " open placement")
			var option := target(menu, choice(menu, key, placement))
			check(not option.is_empty() and not option.rect.intersects(field.rect), path + " list clears placement field")
			click(menu, choice(menu, key, placement))
			check(menu._danmaku_open and menu.choices.opened.is_empty() and state.danmaku.ring_position == placement,
				path + " commit and keep panel " + placement)
		click(menu, choice(menu, key, null))
		check(menu.navigate_back() and menu.choices.opened.is_empty() and menu._danmaku_open, path + " cancel list only")
		check(saved == ["above", "below", "both", "around"], path + " one change per release")
		click(menu, menu.DANMAKU_MODE + 1)
		check(choice(menu, key, null) < 0 and not target(menu, menu.DANMAKU_OUTSIDE).is_empty(), path + " rain retains switch")
		click(menu, menu.DANMAKU_MODE)
		click(menu, choice(menu, key, null))
		state.danmaku.outside_available = false
		menu.refresh()
		check(choice(menu, key, null) < 0 and menu.choices.opened.is_empty(), path + " immersive video drops the list")
		check(menu.navigate_back() and not menu._danmaku_open, path + " back closes panel")
		menu.free()

func conditional_shortcuts() -> void:
	var menu := Player.new()
	var state := Demo.video_state().merged(Demo.extra_actions(), true)
	state.disc_menu_available = true
	state.disc_first_view = true
	state.source_uri = "file:///test-ui-disc.iso"
	menu.state_provider = func(): return state
	menu.favorite_provider = func(): return {"enabled":true}
	menu.ui_prefs.layout = "modern"
	root.add_child(menu)
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	menu.refresh()
	check(menu.disc_titles.opened and not target(menu, menu.DiscPanel.MENU_ROW).is_empty(), "first disc opens its title menu")
	menu._reset_navigation()
	menu.refresh()
	var events := []
	menu.action_requested.connect(func(op): events.append(op))
	var settings := []
	menu.setting_requested.connect(func(key, value): settings.append([key, value]))
	visible_actions(menu, true)
	for id in [100, 107, menu.MORE, menu.MUSIC_OPEN, menu.PIP, menu.BookmarkMenu.LIST, menu.FAVORITE, 108, menu.PICTURE_OPEN, menu.CAPTURE_PICTURE, menu.CAPTURE_RECORD]:
		check(not target(menu, id).is_empty(), "default toolbar shows %d directly" % id)
	check(target(menu, menu.DANMAKU_OPEN).is_empty(), "danmaku defaults to More")
	var saved := menu.ui_prefs.toolbar.duplicate()
	click(menu, menu.MORE)
	click(menu, menu.DANMAKU_OPEN)
	check(menu._danmaku_open and not menu._more, "selecting danmaku replaces More")
	var anchor: Rect2 = target(menu, menu.DANMAKU_OPEN).rect
	check(is_equal_approx(anchor.get_center().x, Editor.RECENT_X) and anchor.position.x > target(menu, menu.MORE).rect.end.x, "recent action right of More")
	click(menu, menu.DANMAKU_OPEN)
	check(not menu._danmaku_open, "close danmaku at recent button")
	visible_actions(menu, true)
	click(menu, menu.MORE)
	check(visible_actions(menu, true)[menu.DANMAKU_OPEN].size() == 1, "no duplicate recent hit in More")
	click(menu, menu.FOLD)
	click(menu, menu.DANMAKU_OPEN)
	check(menu._danmaku_open and target(menu, menu.DANMAKU_OPEN).rect == anchor, "reopen danmaku from same spot")
	menu._reset_navigation()
	menu.refresh()
	click(menu, 108)
	check(target(menu, menu.DANMAKU_OPEN).rect == anchor and menu.ui_prefs.toolbar == saved, "pinned action keeps recent and saved layout")
	state.source_uri = "file:///another.iso"
	menu.refresh()
	check(target(menu, menu.DANMAKU_OPEN).is_empty(), "new file clears recent even when it also has comments")
	click(menu, menu.MORE)
	click(menu, menu.DANMAKU_OPEN)
	state.picture_open_id = 2
	menu.refresh()
	check(not menu._danmaku_open and target(menu, menu.DANMAKU_OPEN).is_empty(), "reopen same file clears recent and its popup")
	click(menu, menu.MORE)
	click(menu, menu.DANMAKU_OPEN)
	menu.dismiss()
	menu.ui_prefs.layout = "classic"
	menu.ui_prefs.layout = "modern"
	menu.visible = true
	menu.refresh()
	check(target(menu, menu.DANMAKU_OPEN).is_empty(), "switching layouts while hidden clears recent")
	var quick := preload("res://scripts/music_quick_controls.gd")
	for slot in [0, 7, -1]:
		menu._layout_eye = Vector3(0, 0, 0.72 if slot < 0 else 1.6)
		var keys := ["", "", "", "", "", "", "", ""]
		if slot >= 0: keys[slot] = "video.music"
		menu.ui_prefs.apply_toolbar(keys)
		menu._reset_navigation()
		menu.refresh()
		if slot < 0: click(menu, menu.MORE)
		var aim := ray(target(menu, menu.MUSIC_OPEN))
		menu.update_pointer("left_hand", aim[0], aim[1], true)
		menu.music_quick._entered.left_hand = Time.get_ticks_msec() - quick.ENTER_MS - 2
		menu.update_pointer("left_hand", aim[0], aim[1], true)
		check(menu.music_quick.expanded and not target(menu, quick.PLAY).is_empty(), "music strip appears %d" % slot)
		check(menu.ray_hit(aim[0], aim[1]).get("target") == menu.MUSIC_OPEN, "hover keeps original ray on music")
		if target(menu, quick.PLAY).is_empty(): continue
		for id in [100, 107, menu.MORE, menu.MUSIC_OPEN]:
			var point := ray(target(menu, id))
			check(menu.ray_hit(point[0], point[1]).get("target") == id, "music leaves %d reachable" % id)
		click(menu, quick.PLAY, "right_hand")
		check(events.back() == "music_toggle", "music playback routed independently")
		menu.update_pointer("left_hand", aim[0], aim[1], false)
		check(menu.music_quick.expanded, "right hand still over music keeps controls open")
		var strip: Node3D = menu.music_quick._panel
		var title_point := strip.to_global(Vector3(0, 0, 0.15))
		menu.music_quick._last_inside = Time.get_ticks_msec() - quick.LEAVE_MS - 2
		menu.update_pointer("right_hand", title_point, -strip.global_basis.z.normalized(), true)
		check(menu.music_quick.expanded, "hover on tilted music title keeps strip open")
		menu.update_pointer("right_hand", aim[0], aim[1], false)
		menu.music_quick._last_inside = Time.get_ticks_msec() - quick.LEAVE_MS - 2
		menu.update_pointer("left_hand", aim[0], aim[1], false)
		check(not menu.music_quick.expanded and target(menu, quick.PLAY).is_empty(), "music retracts")
		click(menu, menu.MUSIC_OPEN)
		check(events.back() == "music_open", "manage music")
		if slot < 0: check(target(menu, menu.MUSIC_OPEN).rect == anchor, "music becomes recent")
		if slot >= 0: keys[slot] = "video.danmaku"
		menu.ui_prefs.apply_toolbar(keys)
		menu._reset_navigation()
		menu.refresh()
		if slot < 0: click(menu, menu.MORE)
		click(menu, menu.DANMAKU_OPEN)
		check(menu._danmaku_open and menu._adjust_rows.has(menu.DANMAKU_TRANSPARENCY), "danmaku settings and transparency")
		if slot < 0: check(target(menu, menu.DANMAKU_OPEN).rect == anchor and target(menu, menu.MUSIC_OPEN).is_empty(), "recent action replaced")
		var bounds: Rect2 = menu._popup_surfaces[0].get_meta("menu_surface_bounds")
		check(bounds.position.x >= -0.581 and bounds.end.x <= 0.581, "danmaku popup fits")
		click(menu, menu.DANMAKU_TOGGLE)
		check(settings.back() == ["danmaku_enabled", false], "danmaku toggles")
		menu._reset_navigation()
		menu.refresh()
		click(menu, menu.MORE)
		click(menu, menu.DiscPanel.BUTTON)
		check(menu.disc_titles.opened, "disc titles in More")
	# A compact More popover with only the music entry used to shift sideways.
	state.danmaku = {"available":false}
	state.disc_menu_available = false
	menu.ui_prefs.apply_toolbar(["video.pip", "video.bookmarks", "video.favorite", "video.recenter", "video.picture", "video.screenshot", "video.record", ""])
	menu._reset_navigation()
	menu.refresh()
	click(menu, menu.MORE)
	var original: Vector3 = target(menu, menu.MUSIC_OPEN).node.global_position
	var edge := ray(target(menu, menu.MUSIC_OPEN))
	menu.update_pointer("left_hand", edge[0], edge[1], true)
	menu.music_quick._entered.left_hand = Time.get_ticks_msec() - quick.ENTER_MS - 2
	menu.update_pointer("left_hand", edge[0], edge[1], true)
	check(menu.music_quick.expanded and target(menu, menu.MUSIC_OPEN).node.global_position.is_equal_approx(original), "small More stays fixed on hover")
	state.audio_play_during_video = false
	state.danmaku = {"available":false}
	state.disc_menu_available = false
	menu._reset_navigation()
	menu.refresh()
	click(menu, menu.MORE)
	for id in [menu.MUSIC_OPEN, quick.PLAY, menu.DANMAKU_OPEN, menu.DiscPanel.BUTTON]:
		check(target(menu, id).is_empty(), "unavailable conditional action %d stays hidden" % id)
	menu.free()

func video() -> void:
	var menu := Player.new()
	var state := Demo.video_state()
	menu.state_provider = func(): return state
	menu.favorite_provider = func(): return {"enabled": true}
	root.add_child(menu)
	menu.visible = true
	menu.set_process(false)
	menu._layout_eye = Vector3(0, 0, 1.6)
	for changes in [{}, {"has_video":false}, {"geometry":2}, {"spatial_video":true}, {"seekable":false}, {"cast":{"live_mirror":true}}, {"capture":{"available":true, "recording":true}}]:
		state = Demo.video_state().merged(changes, true)
		menu.state_provider = func(): return state
		menu.ui_prefs.layout = "classic"
		menu._reset_navigation()
		menu.refresh()
		var fixed := {}
		for id in [101, 102, 103, 104, 109, 110, 111, 112, menu.MODE, 11, menu.BookmarkMenu.ADD]:
			var entry := target(menu, id)
			if not entry.is_empty(): fixed[id] = entry.rect
		menu._capture_open = true
		menu.refresh()
		var baseline := visible_actions(menu)
		baseline.erase(menu.CAPTURE) # Classic hover trigger, replaced by its two actual commands.
		menu.ui_prefs.layout = "modern"
		for keys in [Prefs.DEFAULT_BAR, ["","","","","","","",""], ["video.pip","video.record","video.favorite","video.bookmarks","video.picture","video.recenter","video.music","video.danmaku"]]:
			menu.ui_prefs.toolbar = keys.duplicate()
			menu._reset_navigation()
			menu.refresh()
			var actions := visible_actions(menu, true)
			file_actions(menu)
			for id in fixed: check(target(menu, id).get("rect") == fixed[id], "fixed playback key %d" % id)
			for id in [100, 107, Player.MORE]:
				var entry := target(menu, id)
				check(not entry.is_empty() and is_equal_approx(entry.rect.get_center().y, 0.215), "upper fixed action %d" % id)
			if state.capture.get("recording", false):
				check(actions.has(menu.CAPTURE_RECORD) and menu._capture_time.visible, "stop and clock always available")
			menu._activate(Player.MORE)
			actions.merge(visible_actions(menu, true), true)
			# The classic bar has no buttons for the controller shortcuts; test_bar_shortcuts.gd has these.
			for id in actions.keys():
				if Player.QuickActions.owns(id): actions.erase(id)
			check(actions == baseline, "video parity %s %s %s" % [changes, keys, baseline.keys().filter(func(k): return baseline[k] != actions.get(k))])
	state = Demo.video_state()
	menu.state_provider = func(): return state
	menu.ui_prefs.toolbar = Prefs.DEFAULT_BAR.duplicate()
	menu._reset_navigation()
	menu.refresh()
	for title in ["第八章 · ".repeat(40), "Full length title · ".repeat(18)]:
		state.title = title
		menu.refresh_values()
		var plate: MeshInstance3D = menu._title.get_meta("filename_plate")
		check(is_equal_approx(menu._title.position.x, -0.522) and menu._title.horizontal_alignment == HORIZONTAL_ALIGNMENT_LEFT, "left-aligned filename")
		var end := menu._title.position.x + plate.position.x + float(plate.mesh.size.x) * 0.5
		check(end < target(menu, menu.WATCH).rect.position.x, "live title stays clear of the watch")
		for capture in [{}, {"available":true, "recording":true}]:
			state.capture = capture
			menu.refresh()
			var drawn: String = menu._title.text
			var moved := [0]
			var count_moves := func(): moved[0] += 1
			menu.composition_layout_changed.connect(count_moves)
			menu.refresh_values()
			check(drawn == menu._title.text and moved[0] == 0, "long title drawn at its final length")
			menu.composition_layout_changed.disconnect(count_moves)
	state.capture = {"available":true, "ready":true}
	menu.refresh()
	var events := []
	menu.action_requested.connect(func(op): events.append(op))
	click(menu, Player.MORE)
	click(menu, Player.EDIT)
	check(menu.toolbar_editor.opened() and target(menu, menu.SCENERY).is_empty(), "editor isolated")
	click(menu, Editor.SLOT + 1)
	for i in Prefs.ACTIONS.size():
		var option := target(menu, Editor.ACTION + i)
		for id in [Editor.EMPTY, Editor.RESET, Editor.APPLY, Editor.CANCEL]:
			check(not option.rect.intersects(target(menu, id).rect), "editor action clear of footer")
	var answers := []
	menu.cast_requested.connect(func(operation): answers.append(operation))
	var draft: Array = menu.toolbar_editor.draft.duplicate()
	menu.cast_state = {"enabled":true, "pending":{"token":1, "title":"Phone video"}}
	menu.refresh()
	for pair in [[CastPanel.ACCEPT, "accept"], [CastPanel.REJECT, "reject"]]:
		click(menu, pair[0])
		check(answers.back() == pair[1], "cast request answered over the editor")
		check(target(menu, pair[0]).rect.position.y > Editor.BOARD.y * 0.5, "cast request clear of the editor")
	check(menu.toolbar_editor.draft == draft and menu.toolbar_editor.selected == 1, "cast request keeps the draft")
	menu.cast_state = {}
	menu.refresh()
	check(target(menu, CastPanel.ACCEPT).is_empty() and menu.toolbar_editor.opened(), "editor alone after the request")
	click(menu, Editor.SLOT + 5, "left_hand")
	menu.refresh_values()
	check(menu.toolbar_editor.draft[5] == "video.bookmarks" and events.is_empty(), "swap on draft only")
	click(menu, Editor.APPLY)
	check(menu.device_status.visible and not menu.has_meta("menu_capture_region"), "footer restored")
	check(is_equal_approx(target(menu, menu.BookmarkMenu.LIST).rect.get_center().x, Editor.SLOT_X[5]), "bookmark moves on apply")
	click(menu, menu.CAPTURE_PICTURE)
	click(menu, menu.CAPTURE_RECORD, "left_hand")
	check(events == ["capture_screenshot", "capture_record"], "two independent capture presses")
	menu.ui_prefs.toolbar = ["","","","","","","",""]
	state.whisper_available = true
	menu.refresh()
	click(menu, Player.MORE)
	click(menu, menu.BookmarkMenu.LIST)
	check(menu.bookmarks.opened and not menu._more, "bookmark release replaces overflow")
	check(is_equal_approx(target(menu, menu.BookmarkMenu.LIST).rect.get_center().x, Editor.RECENT_X), "bookmark release sets recent action")
	menu._reset_navigation()
	menu.refresh()
	click(menu, Player.MORE)
	click(menu, menu.CAPTURE_PICTURE, "right_hand", -0.035)
	check(events.slice(-1) == ["capture_screenshot"] and not menu._more, "overflow caption takes screenshot")
	state.bookmark_seekable = true
	state.bookmarks.append({"id":"near", "position_ms":288001, "label":"Near"})
	menu.refresh()
	click(menu, Player.MORE)
	click(menu, menu.BookmarkMenu.GROUP)
	check(menu.bookmarks.opened and menu.bookmarks.subset.size() == 2, "timeline group opens its own list")
	check(not target(menu, menu.CAPTURE_PICTURE).is_empty() and target(menu, menu.BookmarkMenu.LIST).is_empty(), "timeline group does not replace recent action")
	menu._reset_navigation()
	menu.refresh()
	click(menu, 109)
	check(menu._volume_open and is_equal_approx(target(menu, menu.VOLUME).rect.get_center().x, menu.VOLUME_X), "fixed volume rail")
	check(target(menu, Player.MORE).is_empty() and target(menu, 100).is_empty() and target(menu, 107).is_empty() and not target(menu, 102).is_empty(), "Volume replaces only the shortcut row")
	var volume := []
	menu.volume_requested.connect(func(level, muted): volume.append([level, muted]))
	click(menu, 109)
	check(volume.size() == 1, "double mute")
	click(menu, 109)
	click(menu, menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].get("key") == "quiet_boost")[0])
	check(menu._volume_open, "volume enhancement retains rail")
	click(menu, menu.VOLUME_CLOSE)
	check(not menu._volume_open and not target(menu, Player.MORE).is_empty() and not target(menu, menu.CAPTURE_PICTURE).is_empty(), "Volume close restores More and recent action")
	click(menu, 112)
	click(menu, menu.DEPTH_BOOST)
	check(menu._depth_open and is_equal_approx(target(menu, menu.DEPTH).rect.get_center().x, menu._depth_x()), "fixed depth rail")
	menu.navigate_back()
	state.capture = {"available":true, "recording":true, "duration_ms":63100}
	menu.refresh()
	check(not target(menu, menu.CAPTURE_RECORD).rect.intersects(target(menu, 102).rect), "stop and play have independent hit areas")
	menu._activate(109)
	check(target(menu, Player.MORE).is_empty() and not target(menu, menu.CAPTURE_RECORD).is_empty(), "Stop remains available during volume adjustment")
	menu.navigate_back()
	click(menu, 112)
	check(menu._depth_open, "depth slider can open during recording")
	click(menu, menu.CAPTURE_RECORD)
	check(events.back() == "capture_record", "unassigned stop remains reachable over depth")
	menu._reset_navigation()
	menu.ui_prefs.toolbar[7] = "video.record"
	menu.refresh()
	click(menu, 112)
	var count := events.size()
	click(menu, menu.CAPTURE_RECORD)
	check(events.size() == count + 1 and events.back() == "capture_record", "slot eight stop remains reachable over depth")
	menu._reset_navigation()
	menu.ui_prefs.toolbar[7] = ""
	state.capture = {"available":true, "ready":true}
	for slot in [-1, 5]:
		menu.ui_prefs.toolbar[5] = "" if slot < 0 else "video.pip"
		menu.refresh()
		if slot < 0: click(menu, Player.MORE)
		click(menu, menu.PIP)
		# A single PiP tile is 0.13 wide and clamps against the 1.16 m tray.
		var expected_x: float = minf(Editor.RECENT_X, 0.58 - 0.065) if slot < 0 else Editor.SLOT_X[slot]
		var add := target(menu, menu.PIP_ADD)
		check(not add.is_empty() and is_equal_approx(add.rect.get_center().x, expected_x), "PiP anchored to current shortcut")
		menu._reset_navigation()
	menu.refresh()
	click(menu, Player.MORE)
	click(menu, Player.EDIT)
	click(menu, Editor.SLOT)
	click(menu, Editor.ACTION + Prefs.ACTIONS.keys().find("video.record"))
	click(menu, Editor.APPLY)
	check(is_equal_approx(target(menu, menu.CAPTURE_RECORD).rect.get_center().x, Editor.SLOT_X[0]), "recording can be pinned")
	click(menu, 11)
	check(menu.section == 1 and not menu._popup_surfaces.is_empty(), "settings opened")
	if not menu._popup_surfaces.is_empty():
		var surface: Node3D = menu._popup_surfaces[0]
		var mid: Vector2 = surface.get_meta("menu_surface_bounds").get_center()
		var bar_top: float = menu.to_global(Vector3(0, 0.145, 0)).y
		check(absf(surface.to_global(Vector3(mid.x, mid.y, 0)).x) < 0.01, "settings straight ahead")
		var initial_bounds: Rect2 = surface.get_meta("menu_surface_bounds")
		var original_top := surface.to_global(Vector3(mid.x, initial_bounds.end.y, 0))
		for id in [menu.SCREEN_SETTINGS, menu.PLAYBACK_SETTINGS, 12]:
			click(menu, id)
			var panel: Node3D = menu._popup_surfaces[0]
			var bounds: Rect2 = panel.get_meta("menu_surface_bounds")
			var top := panel.to_global(Vector3(bounds.get_center().x, bounds.end.y, 0))
			check(top.distance_to(original_top) < 0.003, "settings tabs stay in place %d %s/%s" % [id, top, original_top])
			check(panel.to_global(Vector3(bounds.get_center().x, bounds.position.y, 0)).y >= bar_top, "settings stand above the bar %d" % id)
	menu._reset_navigation()
	menu.clone_panel.opened = true
	menu._activate(Player.MORE)
	check(not menu.tools_open() and menu.clone_panel.opened, "do not cover voice management")
	menu.clone_panel.opened = false
	var attached := Library.new()
	attached.experience._catalog.clear()
	menu.add_child(attached)
	menu.expanded_library = attached
	attached.visible = true
	attached.position.y = 1.1
	menu.refresh()
	click(menu, Player.MORE)
	check(not attached.visible and menu._more, "More folds attached library")
	menu.navigate_back()
	var seeks := []
	menu.seek_requested.connect(func(ms): seeks.append(ms))
	for x in [-0.5, 0.0, 0.5]:
		menu._activate_hit({"target": menu.SEEK, "point":Vector3(x * menu.BAR_SEEK, 0, 0)})
	check(seeks == [0, state.duration_ms / 2, state.duration_ms], "seek edges and midpoint")
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		menu._reset_navigation()
		menu.refresh()
		var timeline := target(menu, menu.SEEK)
		for x in [-0.5, 0.0, 0.5]:
			var local := Vector3(x * menu.BAR_SEEK, 0, 0.4)
			menu._seek_card.show(menu, Library.Chrome.Landscape, int((x + 0.5) * state.duration_ms), state.duration_ms)
			var card: MeshInstance3D = menu._seek_card.back
			check(absf(card.position.x) + card.mesh.size.x / 2 <= menu._seek_card.EDGE + 0.0001, "seek preview fits " + layout)
			var origin: Vector3 = timeline.node.to_global(local)
			var direction: Vector3 = -timeline.node.global_basis.z.normalized()
			check(menu.ray_hit(origin, direction).get("target") == menu.SEEK, "timeline reachable below preview " + layout)
			menu.press_pointer("right_hand", origin, direction, true)
			menu.release_pointer("right_hand", origin, direction, true)
		check(seeks.slice(-3) == [0, state.duration_ms / 2, state.duration_ms], "seek by ray " + layout + str(seeks))
		var choice_row := menu._setting_choices("hdr_to_sdr")
		check(choice_row.choices.front().value == ("off" if layout == "modern" else "on"), "playback HDR order")
	menu.free()

func stereo_size() -> void:
	for layout in ["classic", "modern"]:
		var menu := Player.new()
		menu.ui_prefs.layout = layout
		root.add_child(menu)
		menu.set_process(false)
		menu.visible = true
		var state := Demo.stereo_state()
		menu.state_provider = func(): return state
		menu.adjustment_requested.connect(func(key, value): state[key] = value)
		menu.section = 1
		menu._adjustment = "stereo_view"
		menu.refresh()
		check(menu._adjust_rows[Player.STEREO_SIZE].label.text == "+12", layout + " signed size")
		click(menu, Player.NUDGE_UP + Player.STEREO_SIZE)
		check(state.stereo_size == 13, layout + " one size step up")
		click(menu, Player.NUDGE_DOWN + Player.STEREO_SIZE)
		check(state.stereo_size == 12, layout + " one size step down")
		click(menu, Player.SLIDER_RESET_BASE + Player.STEREO_SIZE)
		check(state.stereo_size == 0 and state.stereo_focus == 1.5, layout + " size reset leaves focus intact")
		state.geometry = 2
		state.space_lock = true
		menu.refresh()
		check(not target(menu, Player.STEREO_SIZE).enabled and not target(menu, Player.NUDGE_UP + Player.STEREO_SIZE).enabled,
			layout + " space lock blocks size slider and nudges on fisheye")
		state.space_lock = false
		for mode in [[2, 1], [0, 0], [3, 0]]:
			state.geometry = mode[0]
			state.viewing_eye = mode[1]
			menu.refresh()
			check(not menu._adjust_rows.has(Player.STEREO_SIZE), layout + " size hidden outside binocular VR180 and fisheye")
		menu.free()

func video_details() -> void:
	var menu := Player.new()
	root.add_child(menu)
	menu.set_process(false)
	menu.visible = true
	var previous := I18n.language
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		for language in I18n.ids():
			I18n.use(language)
			var state := Demo.video_state()
			state.bookmark_seekable = true
			menu.state_provider = func(): return state
			menu.refresh()
			var line := menu._status
			var seek := target(menu, menu.SEEK)
			var marker := target(menu, menu.BookmarkMenu.GROUP)
			check(line.text.contains(I18n.t("Per eye") + " 2560×1440  71 fps") and line.position.y > seek.rect.end.y, "Per-eye result above timeline " + layout + language)
			check(menu.text_width(line.text, 14) <= menu.BAR_SEEK and marker.rect.end.y < seek.rect.position.y, "Markers keep their lane")
			var aim := ray(marker)
			check(marker.enabled and menu.ray_hit(aim[0], aim[1]).get("target") == menu.BookmarkMenu.GROUP, "Marker still reachable")
			state.output_fps = 72
			menu.refresh_values()
			check(menu._status == line and line.text.ends_with("72 fps"), "Live output changes in place")
			state.picture_quality = false
			menu.refresh_values()
			check(not menu._status.visible and menu._status.text.is_empty(), "Turning off quality hides both sets of values even with live FPS")
			state.picture_quality = true
			state.bookmarks = []
			state.shown_picture = {"size":[3840,2160]}
			state.output_fps = 24
			menu.refresh()
			line = menu._status
			var plain := "3840×2160  23.976 fps"
			check(line.text == plain and line.position.y < seek.rect.position.y and line.font_size == menu.TEXT_BODY * menu.TEXT_RASTER_SCALE, "Full-size source below a clear timeline")
			aim = ray(target(menu, menu.SEEK))
			menu.press_pointer("right_hand", aim[0], aim[1], true)
			check(not line.visible, "Dragging leaves no metadata under the pointer")
			menu.cancel_pointer("right_hand")
			check(line.visible and line.text == plain, "Cancel restores video details immediately")
			state.timeline_points = [{"position_ms":0,"title":"Intro"}, {"position_ms":3000000,"title":"Main"}]
			menu.refresh()
			line = menu._status
			check(line.text.begins_with("Intro") and line.text.ends_with(plain), "Short chapter shares the line")
			state.picture_quality = false
			menu.refresh_values()
			check(menu._status.text == "Intro", "Turning off quality preserves the chapter")
			state.picture_quality = true
			menu.refresh_values()
			line = menu._status
			check(line.text.ends_with(plain), "Turning quality back on restores details")
			aim = ray(target(menu, menu.SEEK))
			menu.update_pointer("left_hand", aim[0], aim[1], true)
			check(line.text == "Main", "Hover gives the target chapter the whole line")
			menu.update_pointer("left_hand", aim[0], aim[1], false)
			state.timeline_points[0].title = "A very long chapter title ".repeat(7)
			menu.refresh_values()
			check(line.text == menu._chapter_caption() and not line.text.contains("fps"), "Long chapter retains the original space")
			state.timeline_points[0].title = "Intro"
			state.loading_caption = "Preparing"
			menu.refresh_values()
			check(line.text == "Preparing" and line.font_size == menu.TEXT_TITLE * menu.TEXT_RASTER_SCALE, "Preparation retains its original size")
			state.loading_caption = ""
			state.seek_feedback = {"phase":"preview","origin_ms":1000,"target_ms":2000,"delta_ms":1000,"alpha":0.5}
			menu.refresh_values()
			check(line.text == menu._seek_status() and not line.text.contains("fps") and is_equal_approx(line.modulate.a, 0.5), "Seek feedback retains its fade")
			state.seek_feedback = {}
			menu.refresh_values()
			check(line.text.ends_with(plain) and line.modulate.a == 1.0, "Details return after seeking")
	menu.free()
	I18n.use(previous)

class GuidePack extends "res://scripts/builtin_experience.gd":
	var held := true
	func preparing() -> bool: return held or super.preparing()

func guide() -> void:
	const Start := Library.StartPage
	const TAB := Library.Collections.HOME_TAB
	const GUIDE := TAB + Library.Collections.GUIDE
	var editions := {"zh":"tao-zh-hans.epub", "zh_Hant":"tao-zh-hant.epub", "en":"peter-rabbit-en.epub", "ja":"yamanashi-ja.epub"}
	for layout in ["classic", "modern"]:
		var menu := Library.new()
		menu.ui_prefs.layout = layout
		menu.ui_prefs.apply_theme(ConfigFile.new())
		var pack := GuidePack.new()
		menu.experience = pack
		menu.bind_experience_guide(ConfigFile.new(), "user://test-guide.cfg", true)
		var chosen := []
		var models := []
		var scenes := []
		menu.chosen.connect(func(uri, _title): chosen.append(uri))
		menu.recent_model_chosen.connect(func(row): models.append(row))
		menu.scenery_requested.connect(func(): scenes.append(true))
		root.add_child(menu)
		menu.toggle()
		check(menu._start_page() and menu.rows.is_empty(), layout + " fresh install starts on guide")
		check(not target(menu, Start.PLAY).get("enabled", true) and target(menu, Start.OPEN).enabled, "cold copy only disables examples")
		menu._activate(Start.PLAY)
		check(chosen.is_empty(), "no blocking play during copy")
		click(menu, TAB)
		pack.held = false
		while pack.preparing(): await process_frame
		await process_frame
		check(menu.collections.home_tab == 0 and target(menu, Start.PLAY).is_empty(), "copy does not reopen guide")
		menu.dismiss()
		menu.toggle()
		check(menu.collections.home_tab == 0, "empty history does not override a chosen tab")
		pack.held = true
		click(menu, GUIDE)
		var loading: Node = target(menu, Start.PLAY).node
		pack.held = false
		await process_frame
		await process_frame
		check(target(menu, Start.PLAY).enabled and target(menu, Start.PLAY).node == loading, "ready in place")
		menu.catalog = Demo.Fake.Catalog.new()
		menu._local_stack = [{"id":"/Movies", "title":"Movies"}]
		for language in editions:
			I18n.use(language)
			menu.refresh()
			check(menu.rows.is_empty() and menu.video_queue().is_empty() and menu.image_queue().is_empty(), "guide does not expose history")
			for id in [Library.Chrome.FEATURE, menu.VIEW_GRID, menu.FILTER_BASE, menu.RECENT_NEXT, menu.CLEAR_HISTORY]:
				check(target(menu, id).is_empty(), "no file action in guide %s" % id)
			for id in [TAB, TAB + 1, GUIDE, Start.PLAY, Start.PHOTO, Start.SCENE, Start.BOOK, Start.MODEL, Start.OPEN]:
				var button := target(menu, id)
				check(not button.is_empty() and button.enabled, "guide action %s %d" % [language, id])
				if button.is_empty(): continue
				var label: Label3D = button.node.get_child(0)
				var box := label.get_aabb()
				check(box.size.x <= button.rect.size.x, "guide caption fits " + label.text)
				var aim := ray(button)
				check(menu.ray_hit(aim[0], aim[1]).get("target") == id, "clear guide target %d" % id)
			click(menu, Start.BOOK)
			check(not chosen.is_empty() and chosen.back().ends_with(editions[language]), "localized reading sample " + language)
			menu.set_compact(false, true)
			menu.visible = true
		click(menu, Start.SCENE)
		check(scenes.size() == 1, "same scene chooser")
		click(menu, Start.MODEL)
		check(models.size() == 1 and models[0].uri.ends_with("star-lantern-owl.glb") and models[0].bytes > 0, "open real model")
		for sample in [[Start.PLAY, "pottery-studio.mp4", ["depth"]], [Start.PHOTO, "greenhouse-after-rain.jpg", ["depth"]]]:
			var before := chosen.size()
			click(menu, sample[0])
			check(chosen.size() == before + 1 and chosen.back().ends_with(sample[1]), "single selection " + sample[1])
			check(menu.sample_guides(chosen.back()).get(chosen.back()) == sample[2], "sample cue")
			menu.set_compact(false, true)
			menu.visible = true
			check(menu._start_page() and menu._local_path() == "/Movies", "guide return keeps local directory")
		click(menu, Start.OPEN)
		check(menu.navigate_back() and not menu.collections.choosing_source, "controller back to guide")
		click(menu, Start.OPEN)
		click(menu, Start.BACK)
		for item in Start.sources(menu):
			click(menu, Start.OPEN)
			check(target(menu, Start.PLAY).is_empty(), "no poster under sources")
			click(menu, Start.SOURCE + item.section)
			check(menu.section == item.section, "guide opens " + item.title)
			click(menu, menu.NAV_BASE + menu.Section.RECENT)
		click(menu, TAB + 1)
		check(menu.collections.home_tab == 1 and target(menu, Start.OPEN).is_empty(), "favorites still independent")
		click(menu, TAB)
		check(menu.rows.size() == 1 and menu.rows[0].title == "最近 A", "history stays intact")
		click(menu, GUIDE)
		menu.set_compact(true)
		check(menu.collections.home_tab == 0 and target(menu, GUIDE).is_empty(), "no attached onboarding")
		menu.set_compact(false)
		menu.playback_expanded = true
		menu.refresh()
		check(target(menu, GUIDE).is_empty(), "no expanded onboarding")
		menu.playback_expanded = false
		pack._paths.clear()
		menu.collections.switch_tab(menu.Collections.GUIDE)
		check(not target(menu, Start.PLAY).enabled and target(menu, Start.OPEN).enabled, "missing samples leave source chooser usable")
		menu.free()
	I18n.use("en")

func files() -> void:
	var menu := Library.new()
	var platform := Navigation.Platform.new()
	menu.experience._catalog.clear()
	menu.catalog = Demo.Catalog.new()
	root.add_child(menu)
	menu.attach_platform(platform)
	menu.visible = true
	menu.set_process(false)
	menu.section = Library.Section.RECENT
	menu.load_view_mode("grid")
	menu.ui_prefs.layout = "modern"
	for language in I18n.ids():
		I18n.use(language)
		menu.refresh()
		for item in menu.NAV_ORDER:
			if item == Library.Section.WEB and not menu.Distribution.web_browser_enabled(): continue
			var button := target(menu, Library.NAV_BASE + item)
			check(not button.is_empty() and menu._tips.has(Library.NAV_BASE + item), "localized navigation " + language)
	menu.refresh()
	check(not menu._resume_row().is_empty(), "resume has a positive position")
	for pair in [[65000, "1:05"], [7503000, "2:05:03"]]:
		Library.Chrome.update_feature(menu, menu._banner, menu._resume_row().merged({"position_ms":pair[0]}, true))
		check(menu._banner.elapsed.text == pair[1], "resume time " + pair[1])
	menu.refresh()
	var mode := Policy.mode
	Policy.configure(Policy.NONE)
	check(menu._resume_row().is_empty(), "history opt-out")
	Policy.configure(mode)
	menu._recent_page = 1
	check(not menu._feature_page(), "no accidental page two play")
	menu._recent_page = 0
	var chosen := []
	menu.chosen.connect(func(uri, _title): chosen.append(uri))
	click(menu, Library.Chrome.FEATURE)
	check(chosen == [menu.catalog.list_recent()[0].uri], "one correct resume")
	menu.visible = true
	for source in [Library.Section.LOCAL, Library.Section.SMB, Library.Section.DLNA, Library.Section.CLOUD]:
		menu.section = source
		menu._local_stack = [{"id":"/disk", "title":"Disk"}]
		menu._smb_server = "smb-account"
		menu._smb_path = "share"
		menu._dlna_server = "dlna-account"
		menu._dlna_stack = [{"id":"root","title":"Root"}]
		if source == Library.Section.LOCAL: menu._load_section()
		elif source == Library.Section.SMB: menu._request("smb_browse", platform.media_smb_browse(menu._smb_server, menu._smb_path))
		elif source == Library.Section.DLNA: menu._request("dlna_browse", platform.media_dlna_browse(menu._dlna_server, "root"))
		else: menu._load_section()
		await process_frame
		for view in ["grid","list"]:
			menu.ui_prefs.layout = "classic"
			menu.load_view_mode(view)
			menu.refresh()
			menu._set_scroll(2.0)
			var position := menu.scroll
			var cols := menu._cols()
			var before := visible_actions(menu)
			var classic_actions := before.duplicate(true)
			var names := menu.rows.map(func(row): return row.title)
			menu.ui_prefs.layout = "modern"
			menu.refresh()
			# The wide board holds one more tile a row: the same position shows other files, the same tools.
			var wide_grid: bool = menu._wide() and cols == Library.COLS
			check(not menu._side.visible and menu._cols() == (6 if wide_grid else cols), "source navigation %d %s: %d of %d columns" % [source, view, menu._cols(), cols])
			var after := visible_actions(menu, true)
			var files := func(actions: Dictionary) -> Array: return actions.keys().filter(func(id): return id >= menu.ROW_BASE and id < menu.ROW_BASE + menu.rows.size())
			if wide_grid:
				check(files.call(after).size() >= files.call(before).size(), "source %d shows no fewer files" % source)
				for id in files.call(before): before.erase(id)
				for id in files.call(after): after.erase(id)
			check(before == after, "source %d %s ID/availability" % [source, view])
			check(is_equal_approx(position, menu.scroll) and names == menu.rows.map(func(row): return row.title), "directory retained")
			menu.directory_music.report = {"label":"Evening", "added":3, "existing":1, "failed":2}
			menu.refresh()
			var retry := target(menu, menu.directory_music.RETRY)
			check(not retry.is_empty(), "failed import offers retry %d" % source)
			if not retry.is_empty():
				var strip: Rect2 = Rect2(retry.rect.get_center() - Vector2(0.48, 0.045), Vector2(0.6, 0.09))
				for item in menu.NAV_ORDER:
					var tab := target(menu, Library.NAV_BASE + item)
					check(tab.is_empty() or not tab.rect.intersects(strip), "import notice clear of navigation %d" % item)
				var board_top: float = menu._backdrop.position.y + menu._backdrop.mesh.size.y * 0.5
				var nav_y: float = target(menu, Library.NAV_BASE + Library.Section.LOCAL).rect.get_center().y
				check(nav_y - Library.SourceRail.REST * 0.5 > board_top, "navigation above the file panel")
				check(strip.position.y >= nav_y + Library.SourceRail.REST * 0.5, "import notice above the rail")
				if not menu._crumbs().is_empty():
					var back := target(menu, menu.BACK)
					check(not back.is_empty() and back.rect.end.y < board_top, "return button inside the file panel")
			menu.directory_music.report = {}
			menu.ui_prefs.layout = "classic"
			menu.refresh()
			check(menu._side.visible and classic_actions == visible_actions(menu), "roundtrip %s" % view)
	menu.free()

class PickerPlatform extends Navigation.Platform:
	func media_subtitle_local_browse(path: String) -> int:
		return reply({"state": "ready", "path": path, "entries": entries(path)})
	func media_smb_servers() -> int: return reply({"state": "ready", "servers": []})

class ServerPlatform extends MediaServers.Platform:
	func media_local_browse(_path: String) -> int: return 9001 # Never answered: only leaving the page matters.

## File pickers, archives, forms and media pages: the sources above the board in the modern layout,
## the column beside it in the classic one, the same actions in both, each under its own ray.
func library_pages() -> void:
	var visits := {
		"image": func(menu): menu.begin_image_picker(),
		"panorama": func(menu): menu.begin_background_picker(),
		"voice": func(menu): menu.begin_voice_picker(),
		"scene": func(menu): menu.begin_scene_picker(),
		"film": func(menu): menu.begin_film_picker(),
		"audio": func(menu): menu.begin_audio_import(),
		"subtitle": func(menu): menu.begin_subtitle_picker({"source": "local", "local": [{"id": "/disk", "title": "Disk"}]}),
		"smb": func(menu): menu.section = Library.Section.SMB; menu.refresh(); menu._activate(Library.ADD),
		"smb edit": func(menu):
			menu.section = Library.Section.SMB; menu.refresh(); menu._activate(Library.ADD)
			menu._editor.id = "nas"; menu._editor.host = "192.168.1.2",
		"dlna": func(menu): menu.section = Library.Section.DLNA; menu.refresh(); menu._activate(Library.ADD),
		"cloud accounts": func(menu): menu.section = Library.Section.CLOUD; menu.account_panel.open("cloud"),
		"server types": func(menu): menu.section = Library.Section.MEDIA_SERVER; menu.account_panel.open("server"),
		"server form": func(menu):
			menu.section = Library.Section.MEDIA_SERVER; menu.account_panel.kind = "server"; menu.account_panel.start("server", "emby"),
		"server form over keys": func(menu):
			menu.section = Library.Section.MEDIA_SERVER; menu.account_panel.kind = "server"; menu.account_panel.start("server", "emby")
			menu.account_panel.system_keyboard = true,
		"cloud form": func(menu):
			menu.section = Library.Section.CLOUD; menu.account_panel.kind = "cloud"; menu.account_panel.start("cloud", "115"),
		"cloud form code": func(menu):
			menu.section = Library.Section.CLOUD; menu.account_panel.kind = "cloud"; menu.account_panel.start("cloud", "115")
			menu.account_panel.view = "sms"; menu.account_panel.fields.assign(["sms"]); menu.account_panel.field = "sms"
			menu.account_panel.data.sms_sent = true,
		"server home": func(menu): media_page(menu, "home"),
		"server films": func(menu): media_page(menu, "scenes"),
		"server search": func(menu): media_page(menu, "scenes"); menu.server_browser.keyboard = "search",
		"server settings": func(menu): media_page(menu, "home"); menu.server_browser.settings_open = true,
		"server sorting": func(menu): media_page(menu, "scenes"); menu.server_browser.action(Servers.ACTION + 4),
	}
	for language in ["zh", "en"]:
		I18n.use(language)
		for name: String in visits:
			var actions := {}
			for layout in ["classic", "modern"]:
				var menu := Library.new()
				menu.experience._catalog.clear()
				var platform = MediaServers.Platform.new() if name.begins_with("server") or name.begins_with("cloud") else PickerPlatform.new()
				root.add_child(menu)
				menu.ui_prefs.layout = layout
				menu.attach_platform(platform)
				menu.visible = true
				menu.set_process(false)
				visits[name].call(menu)
				await process_frame
				menu.refresh()
				var what := "%s %s %s" % [name, layout, language]
				if layout == "classic":
					check(menu._side.visible == (not menu._media_page()), what + ": sources beside the board")
					actions = visible_actions(menu)
					# A media page keeps the sources behind a key here; the other layout always shows them.
					if menu._media_page(): check(actions.erase(Servers.ACTION + 19), what + ": key to the sources")
				else:
					var offered := visible_actions(menu)
					if menu._media_page():
						for source in Library.NAV.size(): offered.erase(Library.NAV_BASE + source)
					check(actions == offered, what + ": same actions, %s against %s" % [offered.keys().filter(func(id): return not actions.has(id)), actions.keys().filter(func(id): return not offered.has(id))])
					page_places(menu, what)
				menu.free()
				if not platform is RefCounted: platform.free()
	I18n.use("en")

## The same way through a picker and a media page in the modern layout, by ray.
func library_page_steps() -> void:
	for hand in ["left_hand", "right_hand"]:
		var menu := Library.new()
		menu.experience._catalog.clear()
		var platform := PickerPlatform.new()
		root.add_child(menu)
		menu.ui_prefs.layout = "modern"
		menu.attach_platform(platform)
		menu.visible = true
		menu.set_process(false)
		menu.section = Library.Section.RECENT
		menu.begin_film_picker()
		await process_frame
		menu.refresh()
		click(menu, Library.NAV_BASE + Library.Section.SMB, hand)
		check(menu.section == Library.Section.SMB and menu.film_picker_mode, hand + " picker changes source and stays open")
		click(menu, Library.NAV_BASE + Library.Section.LOCAL, hand)
		check(menu.section == Library.Section.LOCAL and menu.film_picker_mode, hand + " picker returns to local files")
		click(menu, Library.CLOSE, hand)
		check(not menu.film_picker_mode and menu.section == Library.Section.RECENT, hand + " cancel returns to where the picker opened")
		menu.free()
		menu = Library.new()
		menu.experience._catalog.clear()
		var servers := ServerPlatform.new()
		root.add_child(menu)
		menu.ui_prefs.layout = "modern"
		menu.attach_platform(servers)
		menu.visible = true
		menu.set_process(false)
		media_page(menu, "home")
		menu.server_browser.sources_open = true # As the other layout may have left it.
		menu.refresh()
		check(not menu.server_browser.sources_open, hand + " no hidden column to close first")
		click(menu, Servers.ACTION + 180, hand)
		check(menu.server_browser.settings_open, hand + " media settings open")
		check(menu._buttons.all(func(button): return not button.enabled or button.target >= Servers.ACTION + 181), hand + " media settings hold the page and the sources")
		menu.server_browser.back(); menu.refresh()
		check(not menu.server_browser.modal_open() and menu._media_page(), hand + " back closes only the settings")
		click(menu, Library.NAV_BASE + Library.Section.LOCAL, hand)
		check(menu.section == Library.Section.LOCAL and not menu._media_page(), hand + " sources leave the media page")
		menu.free(); servers.free()

func media_page(menu: Node3D, view: String) -> void:
	menu.section = Library.Section.MEDIA_SERVER
	var browser: RefCounted = menu.server_browser
	browser.server = {"id": "nas", "name": "NAS", "provider": "emby"}
	browser.capabilities = {"artwork": true, "navigation": ["genres", "tags", "folders"], "facets": ["genres", "tags"], "sorts": ["created_at", "title"], "favorite_scope": "server"}
	browser.view = view
	var films: Array = range(6).map(func(i): return {"id": str(i), "title": "Film %d" % i, "uri": "medialib://nas/scene/%d" % i, "duration_ms": 60000})
	browser.home_data = {"libraries": [{"id": "films", "title": "Films"}], "recent": films, "resume": [], "latest": []}
	browser.entries = films; browser.total = 90

func page_places(menu: Node3D, what: String) -> void:
	check(not menu._side.visible and menu.get_meta("ui_rendered", "") == "modern", what + ": no side column")
	var picking: bool = not menu._file_browsing_plain()
	for source in Library.NAV_ORDER:
		if source == Library.Section.WEB and not menu.Distribution.web_browser_enabled(): continue
		var offered: bool = not picking or source in menu._picker_sections()
		check(target(menu, Library.NAV_BASE + source).is_empty() != offered, what + ": source %d" % source)
	var board := Rect2(Vector2(menu._backdrop.position.x, menu._backdrop.position.y) - menu._backdrop.mesh.size * 0.5, menu._backdrop.mesh.size)
	var placed: Array = []
	var music := target(menu, Library.MUSIC_OPEN)
	if not music.is_empty() and not menu._media_page():
		check(absf(board.position.y - music.rect.get_center().y - 0.085) < 0.03, what + ": music right under the board, %s" % (board.position.y - music.rect.get_center().y))
	for button in menu._buttons:
		if not button.node.is_visible_in_tree() or button.node.get_parent() != menu: continue
		var centre: Vector2 = button.rect.get_center()
		check(Vector2(button.node.position.x, button.node.position.y).is_equal_approx(centre), what + ": %d is drawn where it is pressed" % button.target)
		if centre.y < board.position.y: continue # The keys under the board.
		if button.target < Library.NAV_BASE or button.target >= Library.NAV_BASE + Library.NAV.size():
			check(board.grow(0.001).encloses(button.rect), what + ": %d stays on the board" % button.target)
		if not button.enabled or menu.server_browser.modal_open(): continue
		for other in placed:
			check(not other.rect.grow(-0.001).intersects(button.rect), what + ": %d and %d apart" % [other.target, button.target])
		placed.append(button)
		var aim := ray(button)
		check(menu.ray_hit(aim[0], aim[1]).get("target") == button.target, what + ": %d under its own ray" % button.target)

func choice(menu: Node3D, key: String, value: Variant) -> int:
	for id in menu.choices.targets:
		var field: Dictionary = menu.choices.targets[id]
		if field.get("key") == key and field.get("value") == value: return id
	return -1

## Chooses the way a user does: directly where the options stand side by side, else from the list.
func pick(menu: Node3D, key: String, value: Variant, hand := "right_hand") -> void:
	if choice(menu, key, value) < 0:
		click(menu, choice(menu, key, null), hand)
		check(menu.choices.opened == key, key + " opens its list")
	click(menu, choice(menu, key, value), hand)

func first_launch() -> void:
	var viewport := SubViewport.new()
	viewport.own_world_3d = true
	root.add_child(viewport)
	var main := Sweep.InputMain.new()
	main.settings_path = "user://guide-first-%d.cfg" % Time.get_ticks_usec()
	main.display = Sweep.SupportedDisplay.new()
	viewport.add_child(main)
	main.set_process(false)
	main.report_timer.stop()
	var logo: Node = main.xr_camera.get_node("StartupLogo")
	logo._finish()
	check(main.recent_menu.visible and main.recent_menu._start_page(), "startup logo opens the guide on a fresh install")
	await process_frame
	await process_frame
	viewport.free()

func integration() -> void:
	var folder := ProjectSettings.globalize_path("res://../../build/second_ui")
	DirAccess.make_dir_recursive_absolute(folder)
	var path := folder.path_join("test.cfg")
	var config := ConfigFile.new()
	config.set_value("appearance", "background", "dark")
	config.set_value("ui", "language", "en")
	config.set_value("ui", "layout", "classic") # the poses saved below are at its size
	config.save(path)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1280, 800)
	viewport.own_world_3d = true
	root.add_child(viewport)
	var main := Sweep.InputMain.new()
	main.settings_path = path
	main.display = Sweep.SupportedDisplay.new()
	viewport.add_child(main)
	main.set_process(false)
	main.video.set_process(false)
	main.photo.set_process(false)
	main.report_timer.stop()
	var menu: Node3D = main.recent_menu
	check(menu.collections.home_tab == 0, "existing settings do not open the tutorial")
	var browser: Variant = menu.web_browser
	var player: Node3D = main.video_menu
	var session: int = main.video.media.session_id
	var depth_poses := {}
	for mode in main.PlaybackMenuDepth.MODES:
		var key := main._menu_depth_key(player, mode)
		var base := Transform3D(Basis.IDENTITY, Vector3(0.28, 1.1, -1.4))
		depth_poses[key] = main.PlaybackMenuDepth.place(base, Transform3D.IDENTITY, mode)
		main.interface_move.placements[key] = depth_poses[key]
	menu.visible = true
	main.ui_prefs.library_zoom = 1.1
	menu.section = Library.Section.SETTINGS
	menu._activate(Library.TAB_BASE + Library.DISPLAY_TAB)
	for layout in ["modern", "classic", "modern"]:
		click(menu, choice(menu, Prefs.LayoutKey, layout))
		await process_frame
		await process_frame
		check(menu.ui_prefs.layout == layout and player.ui_prefs.layout == layout, "settings switch " + layout)
		check(is_equal_approx(menu.global_basis.x.length(), 1.1 if layout == "modern" else 1.0), "library scale on switch")
		for key in depth_poses:
			var original: Transform3D = depth_poses[key]
			var moved: Transform3D = main.interface_move.placements[key]
			var pivot := Vector3(0, -0.025, 0)
			check((moved * pivot).is_equal_approx(original * pivot), "saved depth centre preserved " + key)
			check(is_equal_approx(moved.basis.x.length() / original.basis.x.length(), 0.86 if layout == "modern" else 1.0), "saved depth scale " + key)
		check(main.photo_menu.ui_prefs == menu.ui_prefs and Colors.current == ("pearl" if layout == "modern" else Colors.DEFAULT) and not Colors.glass, "switch theme and photo host")
		var hdr: Dictionary = menu._video_output_rows({})[0]
		check(hdr.choices[0].value == ("off" if layout == "modern" else "on"), "HDR option order")
		check(menu._storage_stop_icon() == ("eject" if layout == "modern" else "stop"), "USB action icon")
		check(main.recent_menu == menu and menu.web_browser == browser and main.video_menu == player and session == main.video.media.session_id, "same session")
		check(menu.section == Library.Section.SETTINGS and menu.tab == Library.DISPLAY_TAB, "settings stay open")
		menu._set_scroll(menu._max_scroll())
		var bottom: float = menu.scroll
		menu.refresh()
		check(is_equal_approx(menu.scroll, bottom), "bottom row stays reachable after refresh")
		menu.open_settings_page("listening")
		for mode in ["missing", "always", "off"]:
			pick(menu, "listening_auto_start", mode, "left_hand")
			var saved := ConfigFile.new()
			check(menu.choices.opened.is_empty() and main.video.listening.auto_start == mode and not main.video.listening.enabled, layout + " chooses " + mode + " for new videos")
			check(saved.load(path) == OK and saved.get_value("live_interpretation", "auto_start", "") == mode and not saved.has_section_key("live_interpretation", "enabled"), layout + " saves only the preference")
		click(menu, choice(menu, "listening_translation_only", true))
		check(main.video.listening.translation_only, layout + " selects translation only in settings")
		var previous: Callable = player.state_provider
		player.state_provider = func(): return Demo.listening_state().merged(main.video.listening.model_state(), true)
		player.visible = true
		player.refresh()
		player._subtitle_open = true
		player._set_subtitle_detail("listening")
		player.refresh()
		check(player._state.listening_translation_only and player._state.listening_auto_start == "off", layout + " player shares global preferences")
		pick(player, "listening_auto_start", "always")
		click(player, choice(player, "listening_translation_only", false))
		var prefs := ConfigFile.new()
		check(prefs.load(path) == OK and prefs.get_value("live_interpretation", "auto_start", "") == "always" and prefs.get_value("live_interpretation", "translation_only", true) == false, layout + " player saves both preferences")
		player._reset_navigation()
		player.state_provider = previous
		player.visible = false
		menu.refresh()
		check(menu.rows.any(func(row): return row.get("key") == "listening_auto_start" and row.value == "always") and menu.rows.any(func(row): return row.get("key") == "listening_translation_only" and row.value == false), layout + " settings reflect player choices")
		menu._activate(Library.TAB_BASE + Library.DISPLAY_TAB)
	click(menu, choice(menu, Prefs.PhotoEditKey, true))
	check(menu.toolbar_editor.opened() and menu.toolbar_editor.photo and menu.toolbar_editor.draft == Prefs.DEFAULT_PHOTO_BAR, "Display opens the image bar's editor")
	click(menu, Editor.SLOT + 5)
	click(menu, Editor.ACTION + Prefs.PHOTO_ACTIONS.keys().find("photo.mirror"))
	click(menu, Editor.APPLY)
	var images := Prefs.new()
	config.load(path)
	images.restore(config)
	check(images.photo_toolbar[5] == "photo.mirror" and images.toolbar == Prefs.DEFAULT_BAR, "the image bar is saved by itself")
	click(menu, choice(menu, Prefs.EditKey, true))
	check(menu.toolbar_editor.opened() and not menu.toolbar_editor.photo, "Display opens toolbar editor")
	click(menu, Editor.SLOT)
	var answers := []
	menu.cast_requested.connect(func(operation): answers.append(operation))
	for request in [[{"airplay_pin":"4821"}, CastPanel.CANCEL_AIRPLAY, "airplay_cancel"], [{"pending":{"token":1, "title":"Phone video"}}, CastPanel.REJECT, "reject"]]:
		menu.cast_state = request[0]
		menu.refresh()
		# The real session answers at once, so look before pressing.
		check(target(menu, Editor.APPLY).is_empty() and menu.toolbar_editor.opened(), "library shows the sender over the editor " + request[2])
		click(menu, request[1])
		check(answers.back() == request[2], "library answers the sender " + request[2])
	menu.cast_state = {}
	menu.refresh()
	check(menu.toolbar_editor.opened() and menu.toolbar_editor.selected == 0, "library draft returns after the request")
	click(menu, Editor.EMPTY)
	click(menu, Editor.APPLY)
	var restored := Prefs.new()
	config.load(path)
	restored.restore(config)
	check(restored.modern() and restored.toolbar[0] == "", "saved slots survive restart")
	menu.visible = false
	player.visible = true
	player._reset_navigation()
	player.refresh()
	player._activate(Player.MORE)
	player._activate(Player.EDIT)
	main.video.requested_play = true
	main.video.media.state = "playing"
	main._menu_touched_ms = Time.get_ticks_msec() - 6000
	main._update_controls_visibility(player)
	check(player.visible and player.toolbar_editor.opened(), "thinking time does not discard a draft")
	player.navigate_back()
	for host in [player, main.photo_menu]:
		main.player_menu = host
		main.photo_active = host == main.photo_menu
		host.visible = true
		host._layout_eye = Vector3(0, 0, 1.6)
		host._reset_navigation()
		host.refresh()
		menu.reparent(host, false)
		host.expanded_library = menu
		menu.playback_expanded = true
		menu.set_compact(false)
		menu.visible = true
		menu.section = Library.Section.SETTINGS
		menu._activate(Library.TAB_BASE + Library.DISPLAY_TAB)
		for explicit in [false, true]:
			if explicit: Colors.save_choice(main.settings, "ocean")
			elif main.settings.has_section_key("ui", Colors.KEY): main.settings.erase_section_key("ui", Colors.KEY)
			await process_frame
			for layout in ["classic", "modern"]:
				click(menu, choice(menu, Prefs.LayoutKey, layout))
				await process_frame
				await process_frame
				var pose: Transform3D = menu.transform
				check(host.get_meta("ui_rendered") == layout and menu.ui_prefs.layout == layout, "attached host switches " + layout)
				check(Colors.current == ("ocean" if explicit else "pearl" if layout == "modern" else Colors.DEFAULT), "attached palette")
				menu.refresh()
				check(pose.is_equal_approx(menu.transform), "attached menu does not jump on next redraw " + layout)
		menu.visible = false
		host.expanded_library = null
		host.visible = false
	automatic_listening(main, folder)
	viewport.free()

func automatic_listening(main: Node3D, folder: String) -> void:
	var video: Node3D = main.video
	var menu: Node3D = main.video_menu
	var live: RefCounted = video.listening
	var previous: Object = video.platform
	var platform := preload("res://tests/test_live_interpretation.gd").Platform.new()
	platform.report.cues = [{"start": 0.0, "end": 1.0, "text": "こんにちは", "translation": "你好"},
		{"start": 1.0, "end": 2.0, "text": "また明日"}]
	video.platform = platform
	main.player_menu = menu
	main.photo_active = false
	menu.set_process(false)
	video.media.begin(42)
	video.media.state = "playing"
	video.media.playback = {"details": {"audio_tracks": [{"id": 1}], "subtitle_tracks": []}}
	video._subtitle_auto_pending = false
	video.subtitles.select(0)
	live.translator.close()
	live.translator = preload("res://tests/test_translation_llm_client.gd").FakeTranslator.new(video, false)
	live.target = "zh-Hans"
	live.translation_only = true
	for layout in ["classic", "modern"]:
		menu.ui_prefs.layout = layout
		var dir := folder.path_join("caption-switch-" + layout)
		live.memory = live.Memory.new(dir)
		video.local_uri = "file:///auto-" + layout + ".mkv"
		var uri: String = video.local_uri
		live.set_option("listening_auto_start", "always")
		live.reset_source(uri)
		menu.visible = true
		menu._reset_navigation()
		menu.refresh()
		menu._activate(110)
		menu._set_subtitle_detail("listening")
		menu.refresh()
		check(choice(menu, "listening_enabled", true) >= 0, layout + " switch starts off while waiting for tracks")
		# The next playback position update is not due yet. Captions can start meanwhile.
		main._player_values_due = Time.get_ticks_msec() + 250
		menu._refresh_ms = Time.get_ticks_msec() + 1000
		video._restore_tracks()
		live.tick()
		check(live.text_at(0.5) == "你好" and live.memory.lookup(uri).is_empty(), layout + " automatic translation shown before a manual choice")
		check(live.translator.enabled and live.text_at(1.5) == "また明日", layout + " untranslated speech still shown")
		var toggle := choice(menu, "listening_enabled", false)
		check(toggle >= 0 and menu._subtitle_group_states.listening.visible, layout + " header switch and left state turn on with automatic speech")
		if toggle >= 0:
			var pill: Node = target(menu, toggle).node.find_child("Switch", false, false)
			check(pill != null and pill.get_meta("switch_on"), layout + " switch is drawn on")
			click(menu, toggle)
		check(not live.translator.enabled and live.translator.current.is_empty() and live.translator.jobs.is_empty(), layout + " translation stops on the click")
		live.tick()
		check(not live.enabled and not platform.configurations.back().enabled and live.text_at(0.5).is_empty(), layout + " one press stops automatic speech")
		check(live.auto_start == "always" and choice(menu, "listening_enabled", true) >= 0, layout + " off affects this film only")
		live.memory = live.Memory.new(dir)
		live.memory.load_saved()
		check(live.memory.lookup(uri) == {"enabled": false}, layout + " explicit off saved on disk")
		click(menu, Player.SUBTITLE_NARRATION)
		check(menu._subtitle_detail_group() == "narration", layout + " visit narration before switching films")
		menu.visible = false
		video.local_uri = uri + ".next"
		live.set_option("listening_auto_start", "missing")
		live.reset_source(video.local_uri)
		video._restore_tracks()
		check(live.enabled, layout + " next film still starts automatically")
		menu.toggle()
		menu._activate(110)
		check(menu._subtitle_detail_group() == "listening" and choice(menu, "listening_enabled", false) >= 0, layout + " automatic captions show the active switch on opening")
		menu.visible = false
		video.local_uri = uri
		live.set_option("listening_auto_start", "always")
		live.reset_source(uri)
		video._restore_tracks()
		live.tick()
		check(not live.enabled and not platform.configurations.back().enabled, layout + " reopened film stays off despite Always")
	video.platform = previous
	video.local_uri = ""
	live.reset_source()

func run() -> void:
	I18n.use("en")
	# "-- panels" or "-- shell" runs one half, so the two can run side by side.
	var only := OS.get_cmdline_user_args()
	if not "shell" in only and not "pages" in only:
		preferences()
		photos()
		video()
		video_details()
		stereo_size()
		video_popups()
		panel_parity()
		settings_room()
		panel_rules()
		danmaku_placement()
		conditional_shortcuts()
	if only == PackedStringArray(["pages"]): await library_pages(); await library_page_steps()
	elif not "panels" in only:
		await guide()
		await files()
		await library_pages(); await library_page_steps()
		await first_launch()
		await integration()
	for failure in failures: push_error(failure)
	print("Second UI: %d checks, %d failures" % [checks, failures.size()])
	quit(int(not failures.is_empty()))
