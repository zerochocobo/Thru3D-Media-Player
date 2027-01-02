extends SceneTree
const Library := preload("res://scripts/library_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
var events: Array = []

func check(ok: bool, text: String) -> void:
	checks += 1
	if not ok: failures.append(text)

func target(menu: Node3D, key: String, value: Variant = null, kind: String = "choose") -> int:
	for id in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[id]
		if item.get("kind") == kind and item.get("key") == key and (kind == "open" or menu.choices.same(item.get("value"), value)): return id
	return -1

func origin(menu: Node3D, id: int) -> Vector3:
	for button in menu._buttons:
		if button.target == id: return button.node.to_global(Vector3(0, 0, 1))
	return Vector3.ZERO

func tap(menu: Node3D, id: int) -> void:
	var point := origin(menu, id)
	menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
	menu.release_pointer("left_hand", point, -menu.global_basis.z, true)

func page_target(menu: Node3D, page: String) -> int:
	var index: int = menu.rows.find_custom(func(row): return row.get("settings_page") == page)
	menu._set_scroll(float(index))
	return Library.ROW_BASE + menu._row_slot(index)

## Scrolls a setting into view, for the ray.
func bring(menu: Node3D, key: String) -> void:
	menu._set_scroll(float(menu.rows.find(setting_row(menu, key))))

func setting_row(menu: Node3D, key: String) -> Dictionary:
	return menu.rows.filter(func(row): return row.get("key") == key)[0]

func _initialize() -> void: call_deferred("_run")

func _run() -> void:
	I18n.use("en")
	var state := {"seek_mode": "speed", "background": "belfast", "background_yaw": 0, "background_brightness": 1.0, "privacy_mode": "all"}
	var menu := Library.new()
	menu.section = Library.Section.SETTINGS; menu.tab = Library.GENERAL_TAB
	menu.settings_provider = func(): return state
	menu.setting_changed.connect(func(key, value):
		events.append([key, value]); state[key] = value
		if key == "language": I18n.use(str(value)))
	root.add_child(menu); menu.toggle(); menu.set_process(false)
	check(menu.rows.filter(func(row): return row.get("key", "") == "language").size() == 1 and menu.rows.any(func(row): return row.get("settings_page") == "privacy" and row.get("title", "") == I18n.t("Privacy settings") and row.icon == "next"), "One language row and the link to the privacy page")
	var open_id := target(menu, "language", null, "open")
	var value_button: Dictionary = menu._buttons.filter(func(button): return button.target == open_id)[0]
	check(value_button.node is MeshInstance3D and value_button.has("select_arrow"), "Resting choice has a filled surface and a vector dropdown arrow")
	var point: Vector3 = value_button.node.to_global(Vector3(value_button.rect.size.x / 2 - 0.032, 0, 1))
	check(menu.ray_hit(point, -menu.global_basis.z).get("target", -1) == open_id, "Arrow and value use the same dropdown ray target")
	menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
	check(menu.choices.opened.is_empty() and not menu.choices.capture.is_empty(), "Dropdown opens only on owning release")
	menu.release_pointer("right_hand", point, -menu.global_basis.z, true)
	check(menu.choices.opened.is_empty(), "Other hand cannot open a captured dropdown")
	menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
	check(menu.choices.opened == "language" and menu.choices.popup.choices.size() == I18n.choices().size(), "Opening reveals every language")
	menu.stick_scroll(-1.0, 0.5)
	check(events.is_empty(), "Stick scrolling never chooses a language")
	menu.stick_scroll(1.0, 0.5)
	var language_id := target(menu, "language", "zh")
	point = origin(menu, language_id)
	menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
	check(events.is_empty(), "Choice press does not apply immediately")
	menu.cancel_pointer("left_hand")
	menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
	check(events.is_empty() and menu.choices.opened == "language", "Cancelled choice leaves setting unchanged")
	tap(menu, target(menu, "language", "zh"))
	check(events == [["language", "zh"]] and menu.choices.opened.is_empty() and I18n.choice == "zh", "Language selects directly and closes the list")
	tap(menu, target(menu, "language", null, "open"))
	point = origin(menu, target(menu, "language", "ja"))
	menu.press_pointer("left_hand", point, -menu.global_basis.z, true)
	menu._activate(Library.TAB_BASE + Library.VIDEO_TAB)
	menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
	check(events.size() == 1 and menu.choices.capture.is_empty() and menu.choices.opened.is_empty(), "Tab switch cancels old dropdown ownership and stale release")
	check(menu.rows[0].key == "seek_mode" and menu.rows[0].choices.size() == 2 and menu.rows[1].key == "seek_step_seconds"
			and menu.rows[2].key == "hold_speed" and menu.rows[2].choices.size() == 3
			and menu.rows.slice(3).map(func(row): return row.settings_page) == ["matching", "output", "depth", "alpha", "subtitles", "placement", "listening"],
			"Video starts with quick seek and hold speed controls before its pages")
	check(menu.choices.targets.values().all(func(item): return item.get("key", "") in ["seek_mode", "seek_step_seconds", "hold_speed"]),
			"Links to pages carry no hidden ray controls")
	tap(menu, page_target(menu, "output"))
	check(setting_row(menu, "hdr_to_sdr").value == "on" and setting_row(menu, "output_width").compact
		and menu.rows.map(func(row): return row.key) == ["hdr_to_sdr", "output_width", "refresh_cap", "supersampling", "sharpness", "memory_mode"],
		"One page holds picture quality and performance")
	tap(menu, Library.BACK)
	tap(menu, page_target(menu, "depth"))
	check(setting_row(menu, "depth_render").compact
			and menu.rows.filter(func(row): return row.has("key")).map(func(row): return row.key) == ["video_auto_3d", "depth_sweep", "depth_render", "depth_eyes", "depth_position_default", "depth_foreground_default", "depth_edge_steady", "depth_edge_fade", "depth_motion", "depth_full_size", "depth_model", "depth_backend"],
			"2D to 3D leads with what changes the picture; edge treatment and where the model runs follow as advanced")
	var sweep := setting_row(menu, "depth_sweep")
	check(sweep.value == true and sweep.choices.map(func(o): return o.value) == [false, true] and not str(sweep.info).is_empty(),
		"The 3D sweep-in is on until the viewer turns it off")
	var depth_model := setting_row(menu, "depth_model")
	check(depth_model.value == "thru3d" and depth_model.choices.map(func(o): return o.label) == ["Thru3D", "ZipDepth"] and depth_model.choices.all(func(o): return not str(o.hint).is_empty())
		and not str(depth_model.info).is_empty(), "The project's own depth model unless the one before it is chosen, each explained")
	var backend := setting_row(menu, "depth_backend")
	check(backend.choices.map(func(o): return o.value) == ["gpu", "cpu"] and backend.choices.all(func(o): return not str(o.hint).is_empty())
		and not str(backend.info).is_empty(), "The depth model runs on the GPU or the CPU, each choice saying which model it uses")
	var motion := setting_row(menu, "depth_motion")
	check(motion.value == "blend" and motion.choices.map(func(o): return o.value) == ["off", "motion", "edge", "blend"]
		and motion.choices.all(func(o): return not str(o.hint).is_empty()) and not str(motion.info).is_empty(),
		"Depth interpolation offers off and three ways, the blend by default, each explained")
	var full_size := setting_row(menu, "depth_full_size")
	check(full_size.value == false and full_size.choices.map(func(o): return o.value) == [false, true] and not str(full_size.info).is_empty(),
		"Without a GPU preference 4K full resolution falls back to off, with its cost explained")
	tap(menu, Library.BACK)
	var alpha_point := origin(menu, page_target(menu, "alpha"))
	menu.press_pointer("left_hand", alpha_point, -menu.global_basis.z, true)
	check(menu.settings_page.is_empty(), "A page opens on trigger release, not on press")
	menu.cancel_pointer("left_hand")
	menu.release_pointer("left_hand", alpha_point, -menu.global_basis.z, true)
	check(menu.settings_page.is_empty(), "A cancelled press opens nothing")

	tap(menu, page_target(menu, "alpha"))
	check(menu.settings_page == "alpha" and menu.rows.slice(0, 2).map(func(row): return row.key) == ["alpha_auto_from_filename", "alpha_keep_background"],
		"The passthrough page opens with both behavior controls at the top")
	var alpha_row := setting_row(menu, "alpha_profile")
	check(alpha_row.compact and alpha_row.value == "320x320"
		and alpha_row.choices.map(func(o): return o.value) == ["256x256", "320x320", "384x384", "512x512"]
		and str(alpha_row.get("hint", "")).is_empty() and not str(alpha_row.info).is_empty()
		and alpha_row.choices.all(func(o): return o.hint == alpha_row.info),
		"Alpha model size sits above the frame rate: four square sizes, 320 by default, larger slower and smaller rougher")
	state.alpha_cold = ["512x512"]; state.alpha_warming = ["384x384"]; menu.refresh()
	var warming_row := setting_row(menu, "alpha_profile")
	check(warming_row.choices[3].get("hint", "") == "First use prepares the model, about 1 minute"
		and warming_row.choices[2].get("hint", "") == "Preparing the model"
		and warming_row.choices[1].hint == warming_row.info, "A cold or compiling size says so on its own option; ready ones keep the trade-off tooltip")
	bring(menu, "alpha_profile")
	tap(menu, target(menu, "alpha_profile", "512x512"))
	check(events.back() == ["alpha_profile", "512x512"], "Choosing a size reports it")
	state.erase("alpha_cold"); state.erase("alpha_warming"); state.alpha_profile = "320x320"; menu.refresh()
	var fps := setting_row(menu, "alpha_fps")
	check(fps.slider and fps.span == Vector3(10, 60, 1) and fps.value == 30 and not str(fps.hint).is_empty(),
		"Alpha frame rate is a 10-60 FPS slider defaulting to 30 with a passthrough hint")
	var feather := setting_row(menu, "alpha_feather")
	var shrink := setting_row(menu, "alpha_shrink")
	check(feather.value == 100 and shrink.value == 40 and shrink.span == Vector3(0, 100, 1),
		"Alpha feather and edge shrink follow the frame rate, as in the player settings")
	var interpolation := setting_row(menu, "alpha_mask_blend")
	check(interpolation.value == true and interpolation.choices.size() == 2
		and not str(interpolation.choices[0].hint).is_empty() and interpolation.choices[0].hint != interpolation.choices[1].hint,
		"Cut-out interpolation follows the edge sliders: on by default, each choice explains its cost")
	var matte := setting_row(menu, "matte_backend")
	check(matte.choices.map(func(o): return o.value) == ["gpu", "cpu"] and matte.choices.all(func(o): return not str(o.hint).is_empty())
			and not str(matte.info).is_empty(),
			"Where the matting model runs: GPU or CPU, each choice explained")
	bring(menu, "matte_backend")
	tap(menu, target(menu, "matte_backend", "cpu"))
	check(events.back() == ["matte_backend", "cpu"], "Choosing where the matting model runs reports it")
	var model := setting_row(menu, "matte_model")
	check(model.choices.map(func(o): return o.value) == ["fast", "lite"] and model.value == "lite"
		and model.choices.all(func(o): return not str(o.hint).is_empty()) and not str(model.info).is_empty()
		and menu.rows.find(model) == menu.rows.find(setting_row(menu, "matte_backend")) + 1,
		"The matting model follows where it runs: the new one unless the standard one was chosen")
	bring(menu, "matte_model")
	tap(menu, target(menu, "matte_model", "fast"))
	check(events.back() == ["matte_model", "fast"], "Choosing the standard matting model reports it")
	check(not menu.rows.any(func(row): return row.get("key", "") == "alpha_precision"), "AI precision stays hidden")
	check(alpha_row.choices[1].label.begins_with("320 ") and alpha_row.choices.filter(func(o): return o.label.contains(" ")).size() == 1,
		"Only the 320 size is marked as the default")
	tap(menu, Library.BACK)
	tap(menu, page_target(menu, "subtitles"))
	check(menu.settings_page == "subtitles", "Audio and subtitles open as their own page")
	var saved_events := events.size()
	check(setting_row(menu, "audio_language").value == "auto" and setting_row(menu, "subtitle_language").value == "auto"
		and not menu.rows.any(func(row): return row.get("key", "") == "audio_language_second"),
		"Audio and subtitles are automatic, and automatic audio needs no fallback")
	check(menu.rows.any(func(row): return row.get("section", false) and row.title == I18n.t("Subtitle style")) and not menu.rows.any(func(row): return row.get("key", "") == "alpha_profile"),
		"Subtitle style follows the languages on the same page")
	check(events.size() == saved_events, "Opening the section did not edit a language")
	menu._set_scroll(menu.rows.find(setting_row(menu, "subtitle_auto_load")))
	tap(menu, target(menu, "audio_language", null, "open"))
	check(menu.choices.popup.choices.size() == 31, "Audio dropdown includes automatic, default, original, system and all languages")
	tap(menu, target(menu, "audio_language", "original"))
	tap(menu, target(menu, "subtitle_language", null, "open"))
	tap(menu, target(menu, "subtitle_language", "zh"))
	check(state.get("audio_language") == "original" and state.get("subtitle_language") == "zh", "Controller chooses original audio and Chinese subtitles independently")
	check(not setting_row(menu, "subtitle_language_second").choices.any(func(option): return option.value == "zh"), "No duplicate fallback")
	tap(menu, target(menu, "subtitle_auto_load", false))
	check(not state.get("subtitle_auto_load", true) and not menu.rows.any(func(row): return row.get("key") == "subtitle_language")
		and setting_row(menu, "audio_language").value == "original", "Disabling subtitles leaves audio preferences visible")
	tap(menu, target(menu, "subtitle_auto_load", true))
	check(setting_row(menu, "subtitle_language").value == "zh", "Re-enabling subtitles keeps the language")
	saved_events = events.size()
	tap(menu, Library.BACK)
	check(menu.settings_page.is_empty() and menu.scroll <= menu._max_scroll() and is_instance_valid(menu._settings_scroll_hint) == (menu._max_scroll() > 0) and events.size() == saved_events,
		"Leaving the page clamps scrolling without changing preferences")
	menu.settings_provider = func(): return state.merged({"voice_manager": {"narration_clone_supported": true}})
	menu.refresh()
	check(menu.rows.any(func(row): return row.get("voice_manager", false)), "The voice manager is offered directly on Video")
	menu.settings_provider = func(): return state
	menu._set_scroll(0)
	tap(menu, target(menu, "seek_mode", "exact"))
	check(state.seek_mode == "exact" and events.back() == ["seek_mode", "exact"], "Radio selection chooses precision directly")
	var selected := 0
	for button in menu._buttons:
		if menu.choices.targets.has(button.target) and menu.choices.targets[button.target].get("key") == "seek_mode" and button.base_color == menu.SELECTED: selected += 1
	check(selected == 1, "Exactly one radio is visibly selected")
	menu._activate(Library.TAB_BASE + Library.BACKGROUND_TAB)
	menu.open_settings_page("alpha"); menu._activate(Library.TAB_BASE + Library.BACKGROUND_TAB)
	check(menu.settings_page.is_empty(), "Choosing a tab leaves an open page")
	var catalog := preload("res://scripts/background_library.gd").new(); root.add_child(catalog)
	var scenery := preload("res://scripts/scenery_menu.gd").new(); scenery.library=catalog
	var previews: Array = []
	var adjusted_modes: Array = []
	scenery.state_provider=func(_mode): return {"selected":str(state.get("background","belfast")),"choice":str(state.get("background","belfast")),"yaw":state.background_yaw,"brightness":1.0}
	scenery.command.connect(func(operation,value):
		if operation=="adjust":
			state[value.key]=value.value; events.append([value.key,value.value]); adjusted_modes.append(value.mode)
		elif operation=="preview_yaw": previews.append(value.value)
		elif operation=="select": state.background=value.id)
	root.add_child(scenery); scenery.open("global"); scenery.view="adjust"; scenery.refresh()
	var nudges: Array = scenery.choices.targets.keys().filter(func(id): return scenery.choices.targets[id].kind == "nudge")
	tap(scenery, nudges[0])
	check(state.background_yaw == 359, "Minus one degree wraps from zero to 359")
	tap(scenery, nudges[1])
	check(state.background_yaw == 0, "Plus one degree wraps from 359 to zero")
	var before := events.size()
	var rail: Dictionary = scenery.choices.sliders[target(scenery, "background_yaw", null, "slider")]
	point = rail.node.to_global(Vector3(rail.left, 0, 1))
	scenery.press_pointer("left_hand", point, -scenery.global_basis.z, true)
	point = rail.node.to_global(Vector3(rail.left + rail.width * 137.0 / 359.0, 0, 1))
	scenery.update_pointer("left_hand", point, -scenery.global_basis.z, true)
	scenery.release_pointer("right_hand", point, -scenery.global_basis.z, true)
	check(previews.size() == 2 and previews[0] == 0 and previews[1] == 137, "Dragging previews the touched degrees: %s" % str(previews))
	check(rail.label.text == "137°", "Dragging shows the current angle: " + rail.label.text)
	check(events.size() == before, "Another hand cannot commit the direction")
	scenery.release_pointer("left_hand", point, -scenery.global_basis.z, true)
	check(state.background_yaw == 137 and events.size() == before + 1, "Owning release commits the preview once")
	scenery.press_pointer("left_hand", point, -scenery.global_basis.z, true)
	scenery.open("model")
	scenery.release_pointer("left_hand", point, -scenery.global_basis.z, true)
	check(adjusted_modes.back() == "global" and events.size() == before + 2 and scenery.mode == "model", "Switching modes finishes the drag in its original scope")
	scenery.open("global")
	var card: int=scenery._cards.find_custom(func(item): return item.id=="dark")
	point=origin(scenery,scenery.CARD+card)
	scenery.press_pointer("left_hand",point,-scenery.global_basis.z,true)
	scenery.update_pointer("left_hand",Vector3.ZERO,Vector3.ZERO,false)
	scenery.release_pointer("left_hand",point,-scenery.global_basis.z,true)
	check(state.background=="belfast","Tracking loss cancels pending scene selection")
	scenery.free(); catalog.free()
	menu._activate(Library.TAB_BASE + Library.DISPLAY_TAB)
	check(not is_instance_valid(menu._settings_scroll_hint), "The Display tab fits without scrolling")
	tap(menu, page_target(menu, "interface"))
	menu._set_scroll(0.0)
	check(is_instance_valid(menu._settings_scroll_hint) and menu._settings_scroll_hint.visible,
			"A page longer than the panel shows a downward cue")
	for position in [0.0, 0.34, 0.66, menu._max_scroll()]:
		menu._set_scroll(position)
		var hint: MeshInstance3D = menu._settings_scroll_hint
		check(hint.visible == (position < menu._max_scroll()), "Down cue disappears exactly at the end")
		if not hint.visible:
			var stopped := hint.position.y
			menu._animate_settings_scroll_hint(1.0)
			check(hint.position.y == stopped and menu._settings_scroll_hint_time == 0, "At the end the hidden cue stops animating")
			continue
		var positions: Array[float] = []
		menu._settings_scroll_hint_time = 0.0
		for phase in 4:
			menu._animate_settings_scroll_hint(Library.SCROLL_HINT_PERIOD / 4)
			positions.append(hint.position.y)
			var top: float = hint.position.y + hint.mesh.size.y / 2
			var hint_bottom: float = hint.position.y - hint.mesh.size.y / 2
			for button in menu._buttons:
				if not button.node.visible: continue
				if menu._row_target(int(button.get("list_row", button.target))):
					var bottom: float = menu.to_local(button.node.global_position).y - button.rect.size.y / 2
					check(bottom - top >= Library.SCROLL_HINT_GAP - 0.0001, "Floating cue stays clear of every fractional last-row control")
				elif button.target in [Library.RESTART_APP, Library.QUIT_APP]:
					check(hint_bottom > button.rect.end.y, "Lowest animation position also clears the footer buttons")
		check(is_equal_approx(positions.max() - positions.min(), 0.005), "Floating is limited to 5 mm total travel")
		if position == 0:
			check(positions.min() > -0.43, "The cue stays closer to the settings than the previous -0.451 m position")
		var ray := hint.to_global(Vector3(0, 0, 1))
		var with_hint: Dictionary = menu.ray_hit(ray, -menu.global_basis.z)
		hint.visible = false
		check(menu.ray_hit(ray, -menu.global_basis.z).get("target", -1) == with_hint.get("target", -1), "Scroll cue never captures a ray")
		hint.visible = true
	menu._set_scroll(0)
	menu.close_settings_page()
	tap(menu, target(menu, "watch_color", "violet"))
	check(state.watch_color == "violet", "Top watch swatch remains operable")
	menu._set_scroll(0)
	point = origin(menu, target(menu, "watch_color", "blue"))
	before = events.size()
	menu.press_pointer("right_hand", point, -menu.global_basis.z, true)
	menu.release_pointer("left_hand", point, -menu.global_basis.z, true)
	check(events.size() == before, "Watch swatch waits for its owning hand to release")
	menu.cancel_pointer("right_hand")
	menu.release_pointer("right_hand", point, -menu.global_basis.z, true)
	check(events.size() == before, "Cancelled swatch leaves the watch unchanged")
	for option in Library.WatchPalette.OPTIONS:
		tap(menu, target(menu, "watch_color", option.value))
		check(events.back() == ["watch_color", option.value] and state.watch_color == option.value,
			"Ray selects watch color: " + option.value)
		var chosen := 0
		for button in menu._buttons:
			if menu.choices.targets.get(button.target, {}).get("key") != "watch_color": continue
			if button.base_color == Color.WHITE: chosen += 1
		check(chosen == 1, "Exactly one watch swatch is selected")
	menu._activate(Library.TAB_BASE + Library.BACKGROUND_TAB)
	check(menu._max_scroll() == 0 and not is_instance_valid(menu._settings_scroll_hint), "Short settings pages have no scrolling cue")
	menu._activate(Library.TAB_BASE + Library.VIDEO_TAB)
	menu._set_scroll(menu._max_scroll())
	tap(menu, page_target(menu, "alpha"))
	menu.dismiss()
	check(menu.choices.opened.is_empty() and menu.choices.capture.is_empty(), "Closing settings clears popup and capture")
	menu.toggle()
	check(menu.settings_page == "alpha" and menu.rows.any(func(row): return row.get("key") == "alpha_profile"), "Reopening settings returns to the page that was open")
	menu.queue_free()
	print("Choice field checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
