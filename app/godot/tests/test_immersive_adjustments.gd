extends SceneTree
const Video := preload("res://scripts/mpv_video_display.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Fixtures := preload("res://tests/test_file_mode_memory.gd")
const Controls := preload("res://scripts/immersive_adjustments.gd")
const Menu := preload("res://scripts/player_menu.gd")
const Library := preload("res://scripts/library_menu.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
var checks := 0
var failures: Array[String] = []

class Dispatch extends "res://scripts/main.gd":
	var seeks: Array = []
	func _begin_stick_seek(hand: String, input: String, step: int, _id: String = "") -> void:
		seeks.append([hand, input, step])

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: _run.call_deferred()

func values(video: Node) -> Vector4:
	return Vector4(video.view_horizontal, video.view_vertical, video.view_zoom, video.stereo_horizontal)

func centre(main: Node) -> void:
	main._process_stick_input(Vector2.ZERO, Vector2.ZERO, 1.0 / 72.0)

func hold(main: Node, hand: String) -> void:
	main.controller_bindings.press(hand, "grip_click")
	centre(main)

func release(main: Node, hand: String) -> void:
	main._on_controller_release("grip_click", hand)
	centre(main)

func check_size_stick(main: Node, video: Node, path: String) -> void:
	var bindings = main.controller_bindings
	video.set_stereo_alignment("stereo_horizontal", 0.25)
	video.commit_stereo_view()
	var sequence: int = video.mode_memory.sequence
	hold(main, "right_hand")
	for frame in 120: main._process_stick_input(Vector2.ZERO, Vector2.RIGHT, 1.0 / 120.0)
	check(video.stereo_size == 10 and video.stereo_horizontal == 0.25 and video.view_zoom == 0, "Right grip X accumulates size steps without changing calibration or zoom")
	check(video.mode_memory.sequence == sequence, "No file write per frame during a size adjustment")
	var sample: Dictionary = main._immersive_adjustment_sample().back()
	check(sample.key == "stereo_size" and sample.value == 10 and sample.span == Vector2(-50, 50), "Size gauge follows the applied integer")
	main._process_stick_input(Vector2.ZERO, Vector2(0, 1), .1)
	check(video.view_zoom == 0, "No axis switch until the size stick recentres")
	centre(main)
	main._process_stick_input(Vector2.ZERO, Vector2.LEFT, .1)
	release(main, "right_hand")
	var disk := Memory.new(path); disk.load_saved()
	check(video.stereo_size == 9 and disk.lookup(video.local_uri).get("stereo_size") == 9, "Grip release saves the smaller size for this movie")
	hold(main, "right_hand")
	main._on_controller_button("primary_click", "right_hand")
	check(video.stereo_size == 0 and video.stereo_horizontal == 0.25, "Default reset preserves horizontal calibration")
	main._on_controller_release("primary_click", "right_hand"); release(main, "right_hand")
	bindings.set_swapped("video_immersive/grip", true)
	hold(main, "left_hand")
	main._process_stick_input(Vector2.LEFT, Vector2.ZERO, .1)
	check(video.stereo_size == -1 and video.view_horizontal == 0, "Trading hands moves size to the left grip")
	bindings.grip_stereo_axis = "stereo_horizontal"
	main._process_stick_input(Vector2.LEFT, Vector2.ZERO, .1)
	check(video.stereo_size == -1 and video.stereo_horizontal == 0.25, "Changing the job waits for centre")
	centre(main)
	main._on_controller_button("primary_click", "left_hand")
	check(video.stereo_size == -1 and video.stereo_horizontal == 0, "Alignment reset leaves size untouched")
	main._on_controller_release("primary_click", "left_hand"); release(main, "left_hand")
	bindings.restore_all()
	check(bindings.place("stereo_size_up", bindings.bind("right_hand", "ax_button"), "video_immersive", true).ok, "Map size up to A")
	check(bindings.place("stereo_size_down", bindings.bind("right_hand", "stick_left", bindings.MODIFIERS), "video_immersive").ok, "Map size down to a stick chord")
	main._on_controller_button("ax_button", "right_hand")
	main._on_controller_release("ax_button", "right_hand")
	check(video.stereo_size == 0, "A single button press increases the size by one")
	for modifier in bindings.MODIFIERS: bindings.press("right_hand", modifier)
	centre(main)
	main._process_stick_input(Vector2.ZERO, Vector2.LEFT, .05)
	check(video.stereo_size == -1, "Grip and trigger route to the user's size chord exactly once")
	for modifier in bindings.MODIFIERS: bindings.release("right_hand", modifier)
	centre(main)
	bindings.restore_all()
	video.set_space_lock(true)
	hold(main, "right_hand")
	main._process_stick_input(Vector2.ZERO, Vector2.RIGHT, .1)
	check(video.stereo_size == -1 and not main._shortcut_allowed("stereo_size_up") and main._immersive_adjustment_sample().back().locked, "Space lock pauses stick and bound size steps")
	release(main, "right_hand")
	video.set_space_lock(false)
	video.set_viewing_eye(1)
	hold(main, "right_hand")
	main._process_stick_input(Vector2.ZERO, Vector2.RIGHT, .1)
	check(video.stereo_size == -1 and not main._shortcut_allowed("stereo_size_down"), "Single-eye viewing ignores stereo size")
	release(main, "right_hand")
	video.set_viewing_eye(0)
	video.geometry = 3
	hold(main, "right_hand")
	main._process_stick_input(Vector2.ZERO, Vector2.RIGHT, .1)
	check(video.stereo_size == -1 and video.stereo_horizontal == 0 and not main._shortcut_allowed("stereo_size_up"), "360 does not fall back to calibration")
	release(main, "right_hand")
	video.geometry = 2
	main._execute_shortcut("stereo_size_up")
	check(video.stereo_size == 0, "Fisheye accepts size actions")
	video.geometry = 1
	main.immersive_sticks.clear_feedback()
	centre(main)

func tap(menu: Node, target: int) -> void:
	var button: Dictionary = menu._buttons.filter(func(item): return item.target == target)[0]
	var origin: Vector3 = button.node.to_global(Vector3(0, 0, 1))
	var direction: Vector3 = -button.node.global_basis.z
	check(menu.press_pointer("right", origin, direction, true), "Ray selects VR control " + str(target))
	menu.release_pointer("right", origin, direction, true)

func slide(menu: Node, key: String, fraction: float, main: Node) -> void:
	var row: Dictionary = menu._adjust_rows.values().filter(func(item): return item.key == key)[0]
	var point: Vector3 = row.knob.position
	point.x = row.left + fraction * row.width; point.z += 1
	var origin: Vector3 = row.knob.get_parent().to_global(point)
	var direction: Vector3 = -row.knob.global_basis.z
	check(menu.press_pointer("right", origin, direction, true), "Capture real settings slider: " + key)
	var sequence: int = main.video.mode_memory.sequence
	centre(main)
	check(main.video.mode_memory.sequence == sequence, "Idle sticks cannot flush a captured slider each frame: " + key)
	menu.release_pointer("right", origin, direction, true)

func _run() -> void:
	Privacy.configure(Privacy.NONE); Privacy.configure_file_settings(Privacy.ALL)
	var path := ProjectSettings.globalize_path("res://../../build/output/immersive-adjustments/memory-" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(path)
	var video := Video.new(); root.add_child(video); video.set_process(false)
	video.platform = Fixtures.Host.new(); video.history_enabled = false
	video.mode_memory = Memory.new(path); video.recent_files.directory = path.path_join("recent")
	video.bookmark_store.directory = path.path_join("bookmarks")
	var head := Camera3D.new(); root.add_child(head); head.position = Vector3(2, 1.6, -1)
	video.view_camera = head
	var main := Dispatch.new(); main.video = video; main.display.preview = true
	main.immersive_adjustment_overlay = preload("res://scripts/immersive_adjustment_overlay.gd").new()
	main.immersive_adjustment_overlay.source = main._immersive_adjustment_sample
	root.add_child(main.immersive_adjustment_overlay); main.immersive_adjustment_overlay.set_process(false)
	main.settings_path = path.path_join("settings.cfg")
	check(main._menu_state().get("immersive_adjustment_gauges", false) and main._library_settings().get("immersive_adjustment_gauges", false),
		"Both menus default to visible gauges before opening a video")
	check(video.open_local("file:///fixed_180_LR.mp4", "fixed_180_LR.mp4"), "Open VR180 stereo video")
	check(video.geometry != 0 and video.stereo_sbs, "Fixture uses immersive projection")
	centre(main)
	check_size_stick(main, video, path)
	# The optional alignment role retains its original precision, shortcuts and limits.
	main.controller_bindings.grip_stereo_axis = "stereo_horizontal"
	# Unmodified sticks retain seek and the original zoom direction.
	main._process_stick_input(Vector2(.99, 0), Vector2.ZERO, .05)
	check(main.seeks.size() == 1 and main.seeks[0][2] == preload("res://scripts/seek_step.gd").milliseconds(main.settings), "Bare left stick retains forward seek")
	centre(main); main._process_stick_input(Vector2.ZERO, Vector2(0, 1), .05)
	check(video.view_zoom > 0, "Bare right stick retains original zoom direction")
	check(main._immersive_adjustment_sample()[0].key == "view_zoom", "Bare zoom shows its own gauge")
	var zoom_sequence: int = video.mode_memory.sequence
	for frame in 10: main._process_stick_input(Vector2.ZERO, Vector2(0, 1), .01)
	check(video.mode_memory.sequence == zoom_sequence, "Continuous bare zoom does not write settings each frame")
	centre(main)
	check(video.mode_memory.sequence > zoom_sequence, "Centring bare zoom saves its final value")
	video.reset_immersive_adjustments(main.controller_bindings.grip_stereo_axis)
	hold(main, "left_hand")
	var basis: Basis = video.panel.global_basis
	main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(video.view_horizontal > 0 and video.view_vertical == 0 and video.view_zoom == 0, "Left grip horizontal moves only X")
	check(main._immersive_adjustment_sample()[0].key == "view_horizontal", "Left horizontal adjustment is identified on screen")
	var x := video.view_horizontal
	main._process_stick_input(Vector2(0, 1), Vector2.ZERO, .1)
	check(video.view_vertical == 0, "Deflection cannot switch from X to Y before centring")
	centre(main); main._process_stick_input(Vector2(0, 1), Vector2.ZERO, .1)
	check(video.view_vertical > 0 and video.view_horizontal == x, "Left grip vertical moves only Y")
	check(video.panel.global_basis.is_equal_approx(basis), "Translation never rotates the sphere")
	check(video.panel.global_position.is_equal_approx(head.global_position + basis * Vector3(video.view_horizontal, video.view_vertical, -video.view_zoom) * video.SPHERE_RADIUS), "Offsets reach the shared projection sphere")
	release(main, "left_hand")
	hold(main, "right_hand")
	main._process_stick_input(Vector2.ZERO, Vector2(0, 1), .1)
	check(video.view_zoom > 0 and video.view_horizontal == x, "Right grip vertical changes only Z zoom")
	centre(main)
	var z := video.view_zoom
	for frame in 120: main._process_stick_input(Vector2.ZERO, Vector2(1, 0), 1.0 / 120.0)
	check(is_equal_approx(video.stereo_horizontal, 2.0) and video.view_zoom == z, "120 Hz alignment accumulates sub-step motion into 2 percent")
	check(main._immersive_adjustment_sample().back().value == video.stereo_horizontal, "Gauge shows the applied snapped horizontal value")
	for frame in 100: main._process_stick_input(Vector2.ZERO, Vector2(1, 0), .1)
	check(video.stereo_horizontal == 10 and main._immersive_adjustment_sample().back().value == 10, "Stick and gauge reach the positive expanded limit")
	centre(main)
	for frame in 120: main._process_stick_input(Vector2.ZERO, Vector2(-1, 0), .1)
	check(video.stereo_horizontal == -10 and main._immersive_adjustment_sample().back().value == -10, "Stick and gauge reach the negative expanded limit")
	check(main.seeks.size() == 1, "Grip horizontal never seeks")
	var saved := values(video)
	release(main, "right_hand")
	var fresh := Memory.new(path); fresh.load_saved()
	check(is_equal_approx(float(fresh.lookup(video.local_uri).get("view_horizontal", 0.0)), saved.x) and is_equal_approx(float(fresh.lookup(video.local_uri).get("stereo_horizontal", 0.0)), saved.w), "Grip release persists movie settings with history disabled")
	# A held stick must not jump when a grip starts, or keep adjusting after reset.
	main.controller_bindings.press("left_hand", "grip_click")
	main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(values(video).is_equal_approx(saved), "Grip while stick is deflected waits for centre")
	video.stereo_vertical = .7
	main._on_controller_button("primary_click", "left_hand")
	check(values(video) == Vector4.ZERO and video.geometry == 1 and video.stereo_vertical == .7, "Left grip-click resets four values without switching projection or vertical stereo calibration")
	main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(values(video) == Vector4.ZERO, "Reset cannot immediately reapply held stick")
	check(main._immersive_adjustment_sample().is_empty(), "Reset removes stale adjustment gauges")
	main._on_controller_release("primary_click", "left_hand")
	centre(main); main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(video.view_horizontal > 0, "Adjustment resumes after centre")
	release(main, "left_hand"); hold(main, "right_hand")
	main._on_controller_button("primary_click", "right_hand")
	check(values(video) == Vector4.ZERO, "Right grip-click has identical reset semantics")
	main._on_controller_release("primary_click", "right_hand"); release(main, "right_hand")
	hold(main, "left_hand"); hold(main, "right_hand")
	main._process_stick_input(Vector2(1, 0), Vector2(0, 1), .1)
	check(video.view_horizontal > 0 and video.view_zoom > 0, "Both grips can adjust separate axes together")
	check(main._immersive_adjustment_sample().size() == 2, "Two moving hands each retain a visible gauge")
	main.immersive_adjustment_overlay.refresh()
	check(main.immersive_adjustment_overlay.visible, "Real overlay displays current adjustments")
	main._on_player_setting("immersive_adjustment_gauges", false)
	check(not main.immersive_adjustment_overlay.visible and main.immersive_adjustment_overlay.rows.all(func(row): return not row.visible), "Disabling hides the actual overlay immediately")
	check(main._immersive_adjustment_sample().is_empty() and main.immersive_sticks.feedback.is_empty(), "Disabling discards current gauges immediately")
	var hidden_start := values(video)
	centre(main); main._process_stick_input(Vector2(1, 0), Vector2(0, 1), .1)
	centre(main); main._process_stick_input(Vector2(0, 1), Vector2(1, 0), .1)
	var hidden_end := values(video)
	check(hidden_end.x > hidden_start.x and hidden_end.y > hidden_start.y and hidden_end.z > hidden_start.z and hidden_end.w > hidden_start.w, "All four grip shortcuts still adjust with gauges disabled")
	check(main._immersive_adjustment_sample().is_empty() and main.immersive_sticks.feedback.is_empty(), "Hidden shortcuts do not queue stale gauges")
	var restarted := Dispatch.new(); restarted.video = video
	check(restarted.settings.load(main.settings_path) == OK and not restarted._menu_state().immersive_adjustment_gauges, "Fresh settings load preserves disabled preference")
	restarted._show_immersive_adjustment("view_zoom")
	check(restarted._immersive_adjustment_sample().is_empty(), "Reloaded preference suppresses gauges")
	restarted.free()
	main._on_player_setting("immersive_adjustment_gauges", true)
	check(main._immersive_adjustment_sample().is_empty(), "Reenabling does not resurrect old values")
	centre(main); main._process_stick_input(Vector2(1, 0), Vector2(0, 1), .1)
	check(main._immersive_adjustment_sample().size() == 2, "New movement shows gauges again")
	main._on_controller_button("primary_click", "left_hand")
	main._process_stick_input(Vector2(1, 0), Vector2(0, 1), .1)
	check(values(video) == Vector4.ZERO, "Either reset suspends both held sticks")
	main._on_controller_release("primary_click", "left_hand"); release(main, "left_hand"); release(main, "right_hand")
	# Issue 18: with the jobs traded, the left grip aligns and zooms, the right grip moves.
	video.reset_immersive_adjustments(main.controller_bindings.grip_stereo_axis)
	main.controller_bindings.set_swapped("video_immersive/grip", true)
	hold(main, "left_hand")
	main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(video.stereo_horizontal > 0 and video.view_horizontal == 0, "Swapped left grip horizontal aligns the eyes")
	centre(main); main._process_stick_input(Vector2(0, 1), Vector2.ZERO, .1)
	check(video.view_zoom > 0 and video.view_vertical == 0, "Swapped left grip vertical zooms")
	release(main, "left_hand"); hold(main, "right_hand")
	var aligned := video.stereo_horizontal
	main._process_stick_input(Vector2.ZERO, Vector2(1, 0), .1)
	check(video.view_horizontal > 0 and video.stereo_horizontal == aligned, "Swapped right grip horizontal moves the picture")
	centre(main); main._process_stick_input(Vector2.ZERO, Vector2(0, 1), .1)
	check(video.view_vertical > 0, "Swapped right grip vertical moves the picture")
	var held := values(video)
	main.controller_bindings.set_swapped("video_immersive/grip", false)
	main._process_stick_input(Vector2.ZERO, Vector2(0, 1), .1)
	check(values(video) == held, "Changing the split mid-push waits for a centred stick")
	centre(main); main._process_stick_input(Vector2.ZERO, Vector2(0, 1), .1)
	check(values(video).z > held.z and values(video).y == held.y, "After centring the right grip zooms again")
	release(main, "right_hand")
	video.reset_immersive_adjustments(main.controller_bindings.grip_stereo_axis); centre(main)
	# Input focus, menu capture and grip+trigger chords retain their boundaries.
	hold(main, "left_hand"); main.display.preview = false
	main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(values(video) == Vector4.ZERO, "Lost focus blocks fixed controls")
	main.display.preview = true
	main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(values(video) == Vector4.ZERO, "Focus regain waits for centre")
	release(main, "left_hand")
	main.controller_bindings.press("right_hand", "grip_click")
	main.controller_bindings.press("right_hand", "trigger_click")
	check(not main._process_immersive_sticks(Vector2.ZERO, Vector2(1, 0), .1), "Existing grip-trigger chords are not claimed")
	main.controller_bindings.release("right_hand", "trigger_click"); release(main, "right_hand")
	var menu := Menu.new(); root.add_child(menu); menu.set_process(false)
	menu.state_provider = main._menu_state
	menu.setting_requested.connect(main._on_player_setting)
	menu.adjustment_requested.connect(main._on_playback_adjustment)
	menu.adjustment_committed.connect(main._save_playback_adjustments)
	main.player_menu = menu; menu.visible = true; menu.section = 1; menu._adjustment = "screen"; menu.refresh()
	var gauge_switch: Dictionary = menu._buttons.filter(func(item): return item.target == Menu.VR_GAUGES_ON)[0]
	check(gauge_switch.base_color == menu.SELECTED and gauge_switch.rect.position.y > menu._adjust_rows[Menu.VR_HORIZONTAL].button.rect.position.y, "Enabled gauge switch sits above the VR sliders")
	for target in [Menu.VR_GAUGES_ON, Menu.VR_GAUGES_OFF, Menu.VR_HORIZONTAL, Menu.VR_VERTICAL, Menu.VR_ZOOM, Menu.VR_RESET, Menu.ALIGNMENT_HORIZONTAL, 452]:
		if target == Menu.ALIGNMENT_HORIZONTAL: tap(menu, Menu.VR_ORIENTATION_GROUP)
		menu._hover = {"right": target}; menu._update_tooltip()
		check(menu._tooltip != null and menu._tooltip.visible and not menu._tooltip.get_child(0).text.is_empty(), "Ray hover explains VR control " + str(target))
	menu._hover.clear(); menu._update_tooltip()
	main.controller_bindings.set_swapped("video_immersive/grip", true); menu.refresh()
	check(menu._tips[Menu.ALIGNMENT_HORIZONTAL] == preload("res://scripts/i18n.gd").t("Hold left Grip and move the left stick left / right to adjust stereo horizontal alignment. Available only for stereo video viewed with both eyes. Center the stick before changing axes."), "Alignment tip follows the traded hands")
	tap(menu, Menu.VR_VIEW_GROUP)
	check(menu._tips[Menu.VR_HORIZONTAL] == preload("res://scripts/i18n.gd").t("Hold right Grip and move the right stick left / right to adjust horizontal position. Center the stick before changing axes."), "Position tip follows the traded hands")
	main.controller_bindings.set_swapped("video_immersive/grip", false); menu.refresh()
	check(menu._tips[Menu.VR_ZOOM] == preload("res://scripts/i18n.gd").t("Hold right Grip and move the right stick up / down to adjust depth / zoom. Center the stick before changing axes."), "Menu tips return with the default split")
	var library := Library.new(); root.add_child(library); library.set_process(false)
	library.settings_provider = main._library_settings
	library.setting_changed.connect(main._on_setting_changed)
	main.recent_menu = library; library.visible = true; library.section = Library.Section.SETTINGS; library.tab = Library.DISPLAY_TAB; library.refresh()
	library._choose(library.rows.filter(func(row): return row.get("display_settings_group", "") == "overlays")[0])
	var guide_row := func() -> Dictionary: return library.rows.filter(func(row): return row.get("key") == "immersive_adjustment_gauges")[0]
	check(guide_row.call().value and guide_row.call().choices.map(func(option): return option.value) == [false, true], "Global Playback overlays has the enabled guide preference")
	tap(menu, Menu.VR_GAUGES_OFF)
	check(not guide_row.call().value and not menu._state.immersive_adjustment_gauges, "Playback switch also updates the open global settings")
	var on_target := -1
	for target in library.choices.targets:
		var option: Dictionary = library.choices.targets[target]
		if option.get("key") == "immersive_adjustment_gauges" and option.get("value") == true: on_target = target
	check(on_target >= 0 and library.choices.action(on_target), "Global row can turn adjustment guides back on")
	check(guide_row.call().value and menu._buttons.filter(func(item): return item.target == Menu.VR_GAUGES_ON)[0].base_color == menu.SELECTED,
		"Global choice also refreshes the open VR playback setting")
	main.recent_menu = null; library.free()
	var saved_settings := ConfigFile.new(); saved_settings.load(main.settings_path)
	check(saved_settings.get_value("ui", "immersive_adjustment_gauges", false), "Global choice saves the same preference independently of each video")
	video.set_viewing_eye(1); menu.refresh()
	tap(menu, Menu.VR_ORIENTATION_GROUP)
	var disabled_row: Dictionary = menu._adjust_rows[Menu.ALIGNMENT_HORIZONTAL]
	var disabled_origin: Vector3 = disabled_row.button.node.to_global(Vector3(disabled_row.width * .25, 0, 1))
	var disabled_ray: Vector3 = -disabled_row.button.node.global_basis.z
	menu.update_pointer("right", disabled_origin, disabled_ray, true)
	check(menu._tooltip.visible, "Real ray can inspect the unavailable alignment shortcut")
	var disabled_value: float = video.stereo_horizontal
	menu.press_pointer("right", disabled_origin, disabled_ray, true)
	check(not menu.has_pointer_capture() and video.stereo_horizontal == disabled_value, "Explaining an unavailable slider must not make it draggable")
	menu.release_pointer("right", disabled_origin, disabled_ray, true)
	video.set_viewing_eye(0); menu.refresh()
	hold(main, "left_hand"); main._process_stick_input(Vector2(1, 0), Vector2.ZERO, .1)
	check(values(video) == Vector4.ZERO, "Open VR settings own input instead of moving video")
	check(main._immersive_adjustment_sample().is_empty(), "Settings with their own sliders hide passive gauges")
	release(main, "left_hand")
	for prefix in ["file:///", "smb://server/share/", "cloud://account/", "medialib://server/"]:
		var uri: String = prefix + "per_movie_180_LR.mp4"
		video.open_local(uri, "per_movie_180_LR.mp4"); menu.refresh()
		tap(menu, Menu.VR_VIEW_GROUP)
		for key in Controls.KEYS: slide(menu, key, .65, main)
		tap(menu, Menu.VR_ORIENTATION_GROUP)
		slide(menu, "stereo_horizontal", .65, main)
		var expected := values(video)
		check(expected.x > 0 and expected.y > 0 and expected.z > 0 and expected.w > 0, "All four settings sliders apply")
		video.close_video(); fresh = Memory.new(path); fresh.load_saved(); video.mode_memory = fresh
		video.open_local(prefix + "other_180_LR.mp4", "other_180_LR.mp4")
		check(values(video) == Vector4.ZERO, "Another movie starts neutral: " + prefix)
		video.open_local(uri, "per_movie_180_LR.mp4")
		check(values(video).is_equal_approx(expected), "Fresh store restores four values after open/recenter: " + prefix)
		video._reopen_after_context_loss(uri, video.display_name, 0, true)
		check(values(video).is_equal_approx(expected), "Graphics recovery preserves placement: " + prefix)
	menu.refresh(); menu._activate_adjustment(Menu.VR_RESET)
	check(values(video) == Vector4.ZERO, "Settings reset matches grip-click")
	menu.visible = false
	# USB connection tokens change; restoration must wait for the stable identity.
	var identity := "usb://stable/" + "d".repeat(64) + "/per_movie.mp4"
	video.open_local("usb://connection-a/partition/per_movie.mp4", "per_movie_180_LR.mp4")
	video._restore_usb_mode(identity)
	video.set_immersive_adjustment("view_horizontal", .12); video.set_immersive_adjustment("view_vertical", -.08)
	video.set_immersive_adjustment("view_zoom", .21); video.set_stereo_alignment("stereo_horizontal", .75)
	var usb_expected := values(video)
	video.close_video(); fresh = Memory.new(path); fresh.load_saved(); video.mode_memory = fresh
	video.open_local("usb://connection-b/partition/per_movie.mp4", "per_movie_180_LR.mp4")
	check(values(video) == Vector4.ZERO, "USB waits for a stable file identity")
	video._restore_usb_mode(identity)
	check(values(video).is_equal_approx(usb_expected), "USB reconnect restores all four values")
	video.open_local("usb://connection-c/partition/per_movie.mp4", "per_movie_180_LR.mp4")
	video.set_immersive_adjustment("view_horizontal", .3); video._restore_usb_mode(identity)
	check(is_equal_approx(video.view_horizontal, .3), "Late USB restore cannot overwrite the user's new position")
	# Both composition paths use the same pose, and a later head turn must not retarget it.
	video.set_immersive_adjustment("view_horizontal", .2); video.set_immersive_adjustment("view_vertical", -.1)
	var before: Vector3 = video.panel.global_position - head.global_position
	head.rotate_y(.6); head.position += Vector3(.1, .2, -.3); video._center_on_view()
	check((video.panel.global_position - head.global_position).is_equal_approx(before), "Head movement retains the saved picture-relative offset")
	var origin := Node3D.new(); root.add_child(origin)
	var layer := preload("res://scripts/video_layer.gd").new(null)
	var packed: PackedFloat32Array = layer.layer_values(video, origin)
	check(Vector3(packed[2], packed[3], packed[4]).is_equal_approx(video.panel.global_position), "Compositor and eye-buffer sphere share translated pose")
	# Far zoom-out: past one radius the eyes are outside the sphere and the shaders learn where.
	video.set_immersive_adjustment("view_zoom", .9)
	check(video.material.get_shader_parameter("viewer_seat") == Vector3.ZERO, "Inside the sphere nothing is skipped")
	video.set_immersive_adjustment("view_zoom", 2.5)
	var seat: Vector3 = video.material.get_shader_parameter("viewer_seat")
	check(seat.is_equal_approx(-Vector3(video.view_horizontal, video.view_vertical, -2.5) * video.SPHERE_RADIUS), "Outside the sphere the shaders get the eyes in mesh space")
	check(video._hole_material.get_shader_parameter("viewer_seat") == seat, "Layer hole skips the same near side")
	video.set_immersive_adjustment("view_zoom", 9.0)
	check(is_equal_approx(video.view_zoom, Controls.ZOOM_LIMITS.y) and Controls.ZOOM_LIMITS.y >= 3.0, "Zoom-out reaches about 0.25x")
	check(Controls.zoom_rate(-.4) == 1.0 and Controls.zoom_rate(2.0) == 3.0, "Zoom speeds up only beyond the old range")
	video.set_immersive_adjustment("view_zoom", 0.0)
	video.commit_stereo_view(); var sequence: int = video.mode_memory.sequence
	Privacy.configure_file_settings(Privacy.NONE)
	video.set_immersive_adjustment("view_horizontal", .3); video.commit_stereo_view()
	check(video.mode_memory.sequence == sequence, "Disabled file memory cannot write adjustments")
	Privacy.configure_file_settings(Privacy.ALL)
	var valid := {"geometry": 1, "profile": "320x320", "stereo_sbs": true, "swap_eyes": false, "alpha_requested": false}
	for bad in [{"view_horizontal": NAN}, {"view_vertical": .51}, {"view_zoom": -.51}, {"view_zoom": "0"}]:
		var invalid := valid.duplicate(); invalid.merge(bad, true)
		check(not Memory.valid_mode(invalid), "Reject malformed saved offset")
		check(Memory.new()._recover_saved_value(invalid).geometry == 1, "Bad display offset does not erase valid projection")
	var controls_menu := Library.new()
	var guide := preload("res://scripts/controls_page.gd").new(controls_menu)
	guide.scene = 1; guide.layer = "grip"
	var sticks := [guide.slot("left_hand", "stick_left"), guide.slot("left_hand", "stick_up"), guide.slot("right_hand", "stick_up"), guide.slot("right_hand", "stick_left")]
	check(sticks.all(func(row): return row.get("roles", false) and not row.get("locked", false) and row.text != "—"), "Grip stick rows open the hand split instead of a lock")
	var fixed := [guide.slot("left_hand", "primary_click"), guide.slot("right_hand", "primary_click")]
	check(fixed.all(func(row): return row.get("locked", false) and row.text != "—") and guide.guide("video_immersive", "grip", "left_hand", "stick_right") == "Horizontal position"
		and guide.guide("video_immersive", "grip", "left_hand", "stick_down") == "Vertical position" and guide.guide("video_immersive", "grip", "right_hand", "stick_down") == "Depth / zoom"
		and guide.guide("video_immersive", "grip", "right_hand", "stick_right") == "Stereo size +" and guide.guide("video_immersive", "grip", "right_hand", "primary_click") == "Reset VR adjustments",
		"All five fixed operations are instructions, not editable bindings")
	check(guide.guide("video_immersive", "grip", "left_hand", "stick_right", true) == "Stereo size +" and guide.guide("video_immersive", "grip", "left_hand", "stick_up", true) == "Depth / zoom"
		and guide.guide("video_immersive", "grip", "right_hand", "stick_left", true) == "Horizontal position" and guide.guide("video_immersive", "grip", "right_hand", "stick_down", true) == "Vertical position"
		and guide.guide("video_immersive", "grip", "right_hand", "primary_click", true) == "Reset VR adjustments", "Swapped guide trades the two jobs and keeps reset")
	check(guide.roles_field("left_hand").value == "position" and guide.roles_field("right_hand").value == "size", "Picker starts on the default split")
	guide.choose_role("left_hand", "alignment")
	check(guide.bindings.alignment_hand() == "left_hand" and guide.roles_field("right_hand").value == "position", "Giving the left hand alignment moves position to the right hand")
	check(guide.slot("left_hand", "stick_left").text == preload("res://scripts/i18n.gd").t("Stereo horizontal alignment"), "Rows show the traded job")
	guide.choose_role("left_hand", "sideways")
	check(guide.bindings.alignment_hand() == "left_hand", "Unknown picker values change nothing")
	guide.choose_role("right_hand", "alignment")
	check(guide.bindings.alignment_hand() == "right_hand", "The right hand can take alignment back")
	var stored := preload("res://scripts/controller_bindings.gd").new()
	check(not stored.snapshot().hand_swaps.has("video_immersive/grip") and stored.alignment_hand() == "right_hand", "Default split keeps the stereo stick on the right hand")
	stored.set_swapped("video_immersive/grip", true); stored.set_swapped("roam/walk", true)
	check(stored.snapshot().hand_swaps == {"video_immersive/grip": true}, "Only known layers can be swapped")
	var reread := preload("res://scripts/controller_bindings.gd").new(); reread.restore(stored.snapshot())
	check(reread.alignment_hand() == "left_hand" and reread.grip_stereo_axis == "stereo_size", "Swapped split survives a save and reload")
	reread.restore({"version":1, "bindings":{}, "hand_swaps":{"video_immersive/grip":true}})
	check(reread.alignment_hand() == "left_hand" and reread.grip_stereo_axis == "stereo_size", "Legacy swap retains the user's hand")
	reread.restore({"version": 1, "bindings": {}, "move_scope": "all"})
	check(reread.alignment_hand() == "right_hand" and reread.move_scope == "all", "Files saved before the split keep the old hands")
	reread.restore({"version": 1, "bindings": {}, "hand_swaps": {"video_immersive/grip": "yes"}})
	check(reread.alignment_hand() == "right_hand", "Malformed swap values fall back to the default")
	reread.restore({"version": 1, "bindings": {}, "hand_swaps": [1]})
	check(reread.alignment_hand() == "right_hand", "A malformed swap map falls back to the default")
	stored.grip_stereo_axis = "stereo_horizontal"
	stored.restore_all()
	check(stored.alignment_hand() == "right_hand" and stored.grip_stereo_axis == "stereo_size", "Restore defaults puts size and zoom on the right hand")
	var feedback := Controls.new()
	feedback.show_feedback("view_horizontal", .12, "movie", 1000)
	check(feedback.feedback_snapshot("movie", 1000)[0].value == 12 and feedback.feedback_snapshot("movie", 1000)[0].span == Vector2(-50, 50), "Position gauge uses the settings percentage scale")
	feedback.show_feedback("view_vertical", -.08, "movie", 1000)
	check(feedback.feedback_snapshot("movie", 1000).size() == 1 and feedback.feedback_snapshot("movie", 1000)[0].key == "view_vertical", "Changing axis replaces the old gauge for that hand")
	feedback.show_feedback("stereo_horizontal", -7.75, "movie", 1000)
	check(feedback.feedback_snapshot("movie", 1000).back().span == Vector2(-10, 10), "Alignment gauge exposes the expanded range")
	check(feedback.feedback_snapshot("movie", 1850).size() == 2 and feedback.feedback_snapshot("movie", 1850)[0].alpha == 1, "Released gauges stay readable briefly")
	check(is_equal_approx(feedback.feedback_snapshot("movie", 2025)[0].alpha, .5), "Released gauges fade smoothly")
	check(feedback.feedback_snapshot("movie", 2200).is_empty(), "Released gauges disappear completely")
	feedback.show_feedback("view_zoom", .2, "movie", 3000)
	check(feedback.feedback_snapshot("other", 3000).is_empty(), "Changing movie discards old gauges")
	check(Controls.value_text("stereo_horizontal", -7.75) == "-7.75%" and Controls.value_text("view_horizontal", -.001) == "+0.0%", "Feedback keeps alignment precision and avoids negative zero")
	controls_menu.free()
	main.immersive_adjustment_overlay.free()
	video.close_video(); main.player_menu = null; menu.free(); main.free(); video.free(); head.free(); origin.free()
	Privacy.configure(Privacy.ALL)
	for failure in failures: push_error(failure)
	print("Immersive adjustments: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
