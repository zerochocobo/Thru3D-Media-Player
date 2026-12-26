extends SceneTree
const Player := preload("res://scripts/player_menu.gd")
const Library := preload("res://scripts/library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
const Capture := preload("res://scripts/menu_composition.gd")
var failures: Array[String] = []
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func button(menu: Node3D, id: int) -> Dictionary:
	for entry in menu._buttons:
		if entry.target == id: return entry
	return {}

func tap(menu: Node3D, id: int) -> bool:
	var entry := button(menu, id)
	if entry.is_empty() or not entry.enabled: return false
	var node: Node3D = entry.node
	var origin := node.to_global(Vector3(0, 0, 0.4))
	var direction := -node.global_basis.z
	if int(menu.ray_hit(origin, direction).get("target", -1)) != id: return false
	menu.press_pointer("right_hand", origin, direction, true)
	menu.release_pointer("right_hand", origin, direction, true)
	return true

func field(menu: Node3D, key: String, kind: String = "") -> int:
	for id in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[id]
		if item.get("key", "") == key and (kind.is_empty() or item.kind == kind): return id
	return -1

func _initialize() -> void: run.call_deferred()

# Check live ray targets independently of the code that builds the sections.
func check_sections(menu: Node3D, scenario: String, common: Array, placement: Array, colors: Array) -> void:
	menu.refresh()
	var seen := []
	var expected := {Player.SUBTITLE_COMMON: common, Player.SUBTITLE_PLACEMENT: placement, Player.SUBTITLE_COLORS: colors}
	for target in expected:
		# Placement and colours are pages of the adjustments: their head leads back.
		if menu._subtitle_section != Player.SUBTITLE_COMMON:
			check(tap(menu, menu._subtitle_section) and menu._subtitle_section == Player.SUBTITLE_COMMON, scenario + " page leads back")
		if target != Player.SUBTITLE_COMMON:
			check(tap(menu, target) and menu._subtitle_section == target, scenario + " page reachable: " + str(target))
		var keys := []
		for id in menu.choices.targets:
			var item: Dictionary = menu.choices.targets[id]
			if item.kind in ["reset", "nudge"]: continue
			if item.key not in keys: keys.append(item.key)
			var node: Node3D = button(menu, id).node
			var hit: Dictionary = menu.ray_hit(node.to_global(Vector3(0, 0, 0.4)), -node.global_basis.z)
			check(hit.get("target") == id and hit.get("enabled", false), scenario + " field reachable: " + item.key)
		keys.sort()
		var wanted: Array = expected[target].duplicate()
		wanted.sort()
		check(keys == wanted, scenario + " expected " + str(wanted) + ", got " + str(keys))
		seen.append_array(keys)
	var all: Array = menu._subtitle_controls().map(func(row): return row.field.key)
	seen.sort(); all.sort()
	check(seen == all, scenario + " every applicable adjustment is visible exactly once")
	check(tap(menu, Player.SUBTITLE_COLORS) and menu._subtitle_section == Player.SUBTITLE_COMMON and menu._subtitle_open, scenario + " back keeps the panel")

func check_appearance() -> void:
	var menu := Player.new()
	root.add_child(menu); menu.set_process(false)
	var state := {"has_video": true, "source_uri": "file:///test.mkv", "geometry": 0, "subtitle_below_available": true,
		"subtitle_track": 1, "subtitle_options": [{"id": 1, "codec": "subrip"}], "subtitle_timing_key": "primary"}
	menu.state_provider = func(): return state
	menu.toggle(); menu._activate(110)
	var sync_size := ["subtitle_delay", "subtitle_size"]
	var text := sync_size + ["subtitle_line"]
	var colors := ["subtitle_style", "subtitle_backdrop", "subtitle_transparency"]
	var flat := ["subtitle_flat_position", "subtitle_below_screen"]
	var stereo := ["subtitle_eye", "subtitle_pop_out"]
	check_sections(menu, "Flat text", text, flat, colors)
	state.subtitle_stereo = true
	state.subtitle_options[0].codec = "ass"
	check_sections(menu, "Flat stereo", text, flat + stereo, colors)
	for eye in [1, 2]:
		state.subtitle_eye = eye
		check_sections(menu, "One eye %d" % eye, text, flat + ["subtitle_eye"], colors)
	state.subtitle_eye = 0; state.subtitle_below_screen = true
	check_sections(menu, "Below screen", text, ["subtitle_below_screen"] + stereo, colors)
	state.subtitle_below_screen = false
	for codec in ["hdmv_pgs_subtitle", "dvd_subtitle"]:
		state.subtitle_options[0].codec = codec
		check_sections(menu, codec, sync_size, flat + stereo, ["subtitle_pgs_tint", "subtitle_transparency"])
	state.listening_enabled = true
	check_sections(menu, "Live captions over bitmap track", ["subtitle_size", "subtitle_line"], flat + stereo, colors)
	state.listening_enabled = false; state.subtitle_below_available = false
	state.subtitle_options[0].codec = "webvtt"
	var vr := ["subtitle_follow_view", "subtitle_direction", "subtitle_horizontal_position", "subtitle_vertical_position"]
	for geometry in [1, 2, 3]:
		state.geometry = geometry; state.subtitle_stereo = geometry != 2
		state.subtitle_follow_view = geometry != 1; state.subtitle_distance_measured = geometry == 3
		state.subtitle_direction = geometry % 2
		var position := vr.duplicate()
		if state.subtitle_stereo: position.append("subtitle_eye")
		if not state.subtitle_distance_measured: position.append("subtitle_distance")
		check_sections(menu, "Immersive geometry %d" % geometry, text, position, colors)
	state.geometry = 0; state.subtitle_stereo = false
	state.dual_subtitles_enabled = true; state.subtitle_edit_secondary = true
	state.secondary_subtitle_track = 2; state.secondary_subtitle_timing_key = "secondary"; state.secondary_subtitle_delay = -1.5
	var sidecar := {"id": 2, "codec": "sami", "external": true, "source_file": "test.smi", "encoding": "auto"}
	state.subtitle_options.append(sidecar)
	state.subtitle_encoding_row = preload("res://scripts/file_subtitle_encoding.gd").row(sidecar, state.source_uri)
	check_sections(menu, "Secondary sidecar", ["secondary_subtitle_delay", "subtitle_size", "subtitle_line", "subtitle_encoding"], ["subtitle_flat_position"], colors)
	check(menu._subtitle_section == Player.SUBTITLE_COMMON, "Open companion controls")
	var delay := field(menu, "secondary_subtitle_delay", "slider")
	check(menu.choices.targets[delay].subtitle_key == "secondary" and menu.choices.sliders[delay].label.text == "-1.5 s", "Companion retains its own sync key and time")
	var secondary: Dictionary = menu.choices.sliders[delay]
	check(is_equal_approx(secondary.reset.node.position.y, secondary.node.position.y) and secondary.nudges[1].rect.end.x <= secondary.reset.rect.position.x, "Companion reset stays on the same row to the right of plus")
	check(tap(menu, field(menu, "subtitle_encoding", "open")) and menu.choices.opened == "subtitle_encoding", "External encoding opens")
	check(tap(menu, Player.SUBTITLE_COLORS) and menu.choices.opened.is_empty(), "Changing section dismisses the encoding list")
	check(tap(menu, Player.SUBTITLE_CLOSE) and tap(menu, 110) and menu._subtitle_section == Player.SUBTITLE_COLORS, "The same movie remembers the section")
	state.source_uri = "file:///next.mkv"; menu.refresh()
	check(tap(menu, 110) and menu._subtitle_section == Player.SUBTITLE_COMMON, "A different movie starts on common adjustments")
	menu.free()

func run() -> void:
	check_appearance()
	for locale in I18n.ids():
		I18n.use(locale)
		for mode in 4:
			var cinema := mode % 2 == 1
			var low_end := mode >= 2
			var state := {"has_video": true, "source_uri": "file:///side-panel.mkv", "duration_ms": 120000,
				"subtitle_options": [{"id": 1, "title": "中文", "codec": "subrip"}, {"id": 2, "title": "English", "codec": "subrip"}], "subtitle_track": 1,
				"subtitle_files_available": true, "subtitle_files_state": "ready", "subtitle_files": ["movie.ja.srt"],
				"narration_available": true, "narration_enabled": true, "narration_status": "speaking", "narration_language": "zh", "narration_voice": "Yuewen",
				"narration_volume": 75.0, "narration_duck": 50.0, "listening_available": true, "listening_enabled": false,
				"subtitle_delay": 1.2, "subtitle_timing_key": "track:1"}
			var events: Array = []
			var world := Node3D.new(); root.add_child(world)
			var camera := Camera3D.new(); world.add_child(camera)
			var menu := Player.new(); world.add_child(menu); menu.set_process(false)
			menu.state_provider = func(): return state
			menu.setting_requested.connect(func(key, value): state[key] = value.value if value is Dictionary else value; events.append([key, value]))
			menu.subtitle_requested.connect(func(id): state.subtitle_track = id; events.append(["track", id]))
			menu.position = Vector3(-0.25, -0.45, -1.7)
			menu.layout_head_provider = func(): return Transform3D.IDENTITY
			menu.set_layout_viewer(Transform3D.IDENTITY)
			menu.set_cinema_world_anchor(cinema)
			menu.toggle(); menu._activate(110)
			check(menu._subtitle_detail_group() == "narration" and not menu.choices.targets.is_empty(), "Active feature details initially expanded " + locale)
			check(menu._subtitle_groups().map(func(group): return group.group) == ["listening", "narration", "appearance"], "Approved entry order")
			check(not menu._subtitle_group_states.listening.visible and menu._subtitle_group_states.narration.visible, "Dots mark what is running")
			var footer_position: Vector3 = menu._subtitle_status_label.global_position
			var main_size: Vector2 = menu._subtitle_main_bounds.size
			var tab_places := [Player.SUBTITLE_LISTENING, Player.SUBTITLE_NARRATION, Player.SUBTITLE_APPEARANCE].map(func(id): return button(menu, id).node.global_position)
			var heights := []
			for group in [Player.SUBTITLE_LISTENING, Player.SUBTITLE_NARRATION, Player.SUBTITLE_APPEARANCE]:
				check(tap(menu, group) and menu._subtitle_detail_group() == {Player.SUBTITLE_LISTENING: "listening", Player.SUBTITLE_NARRATION: "narration", Player.SUBTITLE_APPEARANCE: "appearance"}[group], "Ray opens tab " + str(group))
				heights.append(menu._subtitle_panel_bounds.size.y)
				check(is_equal_approx(button(menu, Player.SUBTITLE_ROW + 1).node.position.x, menu._subtitle_main_bounds.get_center().x) and menu._subtitle_main_bounds.size.x == main_size.x and main_size.x < 0.5, "Left column stays narrow while details switch")
				check(menu._subtitle_status_label.position.is_equal_approx(Vector3(menu._subtitle_main_bounds.get_center().x, menu._subtitle_panel_bounds.position.y + 0.042, 0.004)) and menu._subtitle_status_label.text == I18n.t("Reading subtitles…"), "Narration status remains at left column bottom")
				check(is_zero_approx(menu._subtitle_panel_bounds.get_center().x), "The whole two-column plate is centered above transport")
				check([Player.SUBTITLE_LISTENING, Player.SUBTITLE_NARRATION, Player.SUBTITLE_APPEARANCE].map(func(id): return button(menu, id).node.global_position) == tab_places, "Opening a tab moves none of them")
				check(menu._subtitle_panel_bounds.size.y <= Player.SETTINGS_HEIGHT + 0.0001, "The panel stays low")
				check(events.is_empty() and state.narration_enabled and not state.listening_enabled, "Opening a group never changes options or starts/stops a feature")
				check(menu.choices.targets.keys().all(func(id): return button(menu, id).node.position.x > menu._subtitle_main_bounds.end.x), "Existing fields are in the right pane")
				check(not menu.allows_playback_sticks(), "Submenus retain playback shortcut isolation")
				var controls: Array = menu._buttons.filter(func(entry): return entry.enabled and entry.node.position.y > 0.285)
				var overlaps: Array = []
				for i in controls.size():
					for j in range(i + 1, controls.size()):
						if controls[i].rect.grow(-0.001).intersects(controls[j].rect.grow(-0.001)):
							overlaps.append([controls[i].target, controls[j].target])
				check(overlaps.is_empty(), "Narrow columns keep distinct ray hit areas: " + str(overlaps))
				if group == Player.SUBTITLE_APPEARANCE:
					var minus := -1; var plus := -1
					for id in menu.choices.targets:
						var item: Dictionary = menu.choices.targets[id]
						if item.get("key") == "subtitle_delay" and item.kind == "nudge":
							if item.step < 0: minus = id
							else: plus = id
					var sync: Dictionary = menu.choices.sliders[field(menu, "subtitle_delay", "slider")]
					check(button(menu, minus).rect.end.x < sync.node.position.x + sync.left and button(menu, plus).rect.position.x > sync.node.position.x + sync.left + sync.width, "Sync minus and plus flank the full-width rail")
					check(sync.label.position.y > 0.02 and sync.width > 0.3, "Sync time is above the rail without stealing its width %s %s" % [sync.label.position.y, sync.width])
				var divider: Node3D = menu._decorations.filter(func(node): return node is MeshInstance3D and node.mesh is QuadMesh and is_equal_approx(node.mesh.size.x, 0.003))[0]
				for edge in [-1, 1]:
					var seam_hit: Dictionary = menu.ray_hit(divider.to_global(Vector3(0, edge * (menu._subtitle_panel_bounds.size.y / 2 - 0.005), 0.4)), -divider.global_basis.z)
					check(not seam_hit.is_empty() and seam_hit.target == menu.NONE, "Inside seam consumes rays through both square corners")
			check(is_equal_approx(heights.max(), heights.min()), "Every tab is as high as the others")
			check(tap(menu, Player.SUBTITLE_NARRATION), "Return to narration")
			check(tap(menu, field(menu, "narration_language", "open")), "Open original reading-language chooser by ray")
			check(not menu.choices.opened.is_empty() and menu.choices.targets.keys().filter(func(id): return menu.choices.targets[id].kind == "choose").all(func(id): return button(menu, id).node.position.x > menu._subtitle_main_bounds.end.x), "Raised dropdown options also stay on the right")
			check(is_equal_approx(menu._subtitle_panel_bounds.size.x, Player.SUBTITLE_MAIN_WIDTH + Player.SUBTITLE_DETAIL_WIDTH), "Both columns are one plate")
			var capture := Capture.new(); world.add_child(capture)
			capture.configure(world, camera, null, [menu], low_end, true); capture.set_process(false); capture.update()
			check(capture.layer_reservation() == 5, "Two columns preserve the existing five-provider budget")
			var items: Array[Dictionary] = []
			capture._gather(capture.active, items, capture._root_pose().affine_inverse(), false)
			var missed: Array[String] = []
			for item in items:
				if item.shown and not capture.slots.any(func(slot): return slot.used and slot.nodes.has(item.node)):
					missed.append(item.node.text if item.node is Label3D else str(item.node.get_class()))
			check(missed.is_empty(), "VR composition captures both panels, footer and raised dropdown: " + str(missed))
			for slot in capture.slots:
				if slot.used and not slot.empty:
					check(float(slot.raw.size.x) / slot.layer.quad_size.x >= Capture.DENSITY * capture._scale() * 0.9, "Connected panels preserve compositor density")
			capture.shutdown("test_complete"); capture.free()
			var language_choice := -1
			for id in menu.choices.targets:
				if menu.choices.targets[id].get("key") == "narration_language" and menu.choices.targets[id].get("value") == "zh": language_choice = id
			check(tap(menu, language_choice) and events.back() == ["narration_language", "zh"], "Existing choice signal survives translated layout")
			footer_position = menu._subtitle_status_label.global_position
			state.narration_status = "preparing"; state.narration_progress = 50; menu.refresh_values()
			check(menu._subtitle_status_label.text.contains("50%") and menu._subtitle_status_label.global_position.is_equal_approx(footer_position), "Footer updates progress without moving")
			check(tap(menu, Player.SUBTITLE_FILES) and menu._subtitle_file_ids.size() == 1, "Original external subtitle disclosure still works")
			var file_id: int = menu._subtitle_file_ids.keys()[0]
			check(button(menu, file_id).node.position.x < 0.55, "External file list stays in the original panel")
			var long_name := "A very long subtitle filename with the complete language and release information.zh-Hans.srt"
			state.subtitle_files = [long_name]; menu.refresh()
			var file_button := button(menu, file_id)
			check(file_button.node.get_child(0).text != long_name and menu._tips[file_id] == long_name, "Long filenames are abbreviated with the complete name on hover")
			menu.update_pointer("right_hand", file_button.node.to_global(Vector3(0, 0, 0.4)), -file_button.node.global_basis.z, true)
			check(menu._tooltip.visible and menu._tooltip.get_child(0).text == long_name, "Ray hover displays the entire filename")
			menu.update_pointer("right_hand", Vector3.ZERO, Vector3.ZERO, false)
			check(tap(menu, Player.SUBTITLE_FILES) and tap(menu, Player.SUBTITLE_ROW + 2) and state.subtitle_track == 2, "Track selection remains directly available")
			check(tap(menu, Player.SUBTITLE_LISTENING), "Listening opens without toggling it")
			check(tap(menu, field(menu, "listening_enabled", "choose")) and state.listening_enabled, "Original listening switch still emits its existing setting")
			state.narration_enabled = false; state.narration_available = false; state.listening_state = "ready"; state.listening_caption = "Listening status"; menu.refresh()
			check(menu._subtitle_group_states.listening.visible and not menu._subtitle_group_states.narration.visible, "Tab dots reflect real capability transitions")
			check(tap(menu, Player.SUBTITLE_NARRATION) and not button(menu, field(menu, "narration_enabled")).enabled, "Live subtitles allow configuring narration but never enable unsupported TTS")
			check(menu._subtitle_status_label.text == "Listening status", "Listening status stands under the tracks")
			var before := events.size()
			check(tap(menu, Player.SUBTITLE_CLOSE) and not menu._subtitle_open and events.size() == before and state.listening_enabled, "Closing the panel stops nothing")
			world.free()
	var settings := {"subtitle_size": 125.0, "voice_manager": {"narration_clone_supported": true}, "subtitle_defaults": {"listening_source": "ja", "listening_target": "zh-Hans"}}
	var library := Library.new(); root.add_child(library); library.set_process(false)
	library.settings_provider = func(): return settings
	var changes: Array = []
	library.setting_changed.connect(func(key, value): changes.append([key, value]))
	library.visible = true; library.section = library.Section.SETTINGS; library.tab = library.VIDEO_TAB; library.refresh()
	check(library.rows.filter(func(row): return row.has("settings_page")).map(func(row): return row.settings_page) == ["matching", "output", "depth", "alpha", "subtitles", "placement", "listening"]
		and library.rows.back().get("voice_manager", false), "Subtitle pages stand beside the other video pages")
	for page in ["listening", "subtitles", "placement", "listening"]:
		library.close_settings_page(); library._choose(library.rows.filter(func(row): return row.get("settings_page") == page)[0])
		check(library.settings_page == page and changes.is_empty(), "Opening a page changes no setting")
		check(library.rows.any(func(row): return row.get("settings_page") == "speech") == (page == "listening"), "Listening defaults have their own page")
		check(library.rows.any(func(row): return row.get("key") == "subtitle_size") == (page == "subtitles"), "Appearance defaults sit with the languages")
		check(library.rows.any(func(row): return row.get("key") == "subtitle_eye") == (page == "placement"), "Stereo defaults sit with the placement")
		check(library.rows.any(func(row): return row.get("key") == "subtitle_distance") == (page == "placement"), "VR defaults sit with the placement")
	settings.subtitle_follow_view = true
	library.open_settings_page("placement")
	check(not library.rows.any(func(row): return row.get("key") == "subtitle_distance")
		and library.rows.any(func(row): return row.get("key") == "subtitle_horizontal_position" and row.title == I18n.t("Horizontal offset"))
		and library.rows.any(func(row): return row.get("key") == "subtitle_vertical_position" and row.title == I18n.t("Vertical offset")),
		"Global follow uses offset controls instead of fixed placement")
	library.open_settings_page("placement")
	check(library.close_settings_page() and library.close_settings_page() and library.settings_page.is_empty() and changes.is_empty(), "Leaving the pages changes no setting")
	check(settings.subtitle_size == 125.0 and settings.subtitle_defaults.listening_source == "ja", "Grouping preserves global defaults")
	library.free()
	for failure in failures: push_error(failure)
	print("Subtitle side panels: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
