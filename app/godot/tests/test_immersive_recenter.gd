extends SceneTree
## Exercise the real settings controls, controller mapping and both ordinary recenter routes.
const Main := preload("res://scripts/main.gd")
const Video := preload("res://scripts/mpv_video_display.gd")
const Menu := preload("res://scripts/modern_ui/player.gd")
const Fixtures := preload("res://tests/test_file_mode_memory.gd")
const Memory := preload("res://scripts/file_mode_memory.gd")
const Privacy := preload("res://scripts/media_privacy.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func tap(menu: Node, target: int) -> void:
	for button in menu._buttons:
		if button.target != target: continue
		var eye: Vector3 = button.node.to_global(Vector3(0, 0, 0.3))
		var ray: Vector3 = -button.node.global_basis.z
		check(menu.press_pointer("right_hand", eye, ray, true), "Press control " + str(target))
		menu.release_pointer("right_hand", eye, ray, true)
		return
	check(false, "Missing control " + str(target))

func choose(menu: Node, with_head: bool) -> void:
	for id in menu.choices.targets:
		var item: Dictionary = menu.choices.targets[id]
		if item.get("key") == "recenter_with_head" and item.value == with_head:
			tap(menu, id)
			return
	check(false, "Missing recenter choice " + str(with_head))

func _run() -> void:
	Privacy.configure(Privacy.NONE)
	Privacy.configure_file_settings(Privacy.ALL)
	I18n.use("zh")
	var path := ProjectSettings.globalize_path("res://../../build/output/recenter/" + str(Time.get_ticks_usec()))
	DirAccess.make_dir_recursive_absolute(path)
	var head := Camera3D.new()
	root.add_child(head)
	head.position = Vector3(0.2, 1.6, -0.2)
	var video := Video.new()
	root.add_child(video)
	video.set_process(false)
	video.platform = Fixtures.Host.new()
	video.history_enabled = false
	video.mode_memory = Memory.new(path)
	video.recent_files.directory = path.path_join("recent")
	video.bookmark_store.directory = path.path_join("bookmarks")
	video.view_camera = head
	var main := Main.new()
	main.video = video
	main.display.preview = true
	main.settings_path = path.path_join("settings.cfg")
	var menu := Menu.new()
	var modern := OS.get_cmdline_user_args().has("modern")
	menu.ui_prefs.layout = "modern" if modern else "classic"
	root.add_child(menu)
	menu.set_process(false)
	main.player_menu = menu
	main.video_menu = menu
	menu.state_provider = main._menu_state
	menu.setting_requested.connect(main._on_player_setting)
	menu.action_requested.connect(main._on_menu_action)
	var side := Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, 0.24) * Basis(Vector3.FORWARD, PI / 2)
	var level := Basis(Vector3.UP, 0.7) * Basis(Vector3.RIGHT, 0.24)
	head.basis = side
	check(video.open_local("file:///fixed_180_LR.mp4", "fixed_180_LR.mp4"), "Open VR180")
	check(not video.recenter_with_head and video._view_basis.is_equal_approx(level), "Start level")
	menu.toggle()
	main._place_menu(menu, true)
	menu._activate(Menu.SCREEN_SETTINGS)
	tap(menu, Menu.VR_RECENTER_GROUP)
	check(menu._expanded_screen_group == Menu.VR_RECENTER_GROUP, "Open recenter settings")
	video.view_horizontal = 0.06
	video.view_vertical = -0.08
	video.view_zoom = 0.1
	video.stereo_horizontal = 0.7
	video.set_screen_rotation(5.0)
	choose(menu, true)
	check(video.recenter_with_head and menu._state.get("recenter_with_head", false), "Mode switches immediately")
	check(video._view_basis.is_equal_approx(side), "Sideways head sets the full view basis")
	check(video.subtitle_transform().basis.is_equal_approx(side), "Subtitles use the calibrated up axis")
	check(video.panel.global_basis.is_equal_approx(side * Basis(Vector3.FORWARD, deg_to_rad(5.0))), "File rotation remains separate")
	check(menu.global_basis.x.normalized().dot(side.x) > 0.9999, "Visible controls match head tilt")
	var previous_menu := menu.global_transform
	head.basis = side * Basis(Vector3.UP, -0.55)
	video._center_on_view()
	main._update_view_follow()
	check(video._view_basis.is_equal_approx(side) and previous_menu.is_equal_approx(menu.global_transform), "Turning afterwards looks around freely")
	check(not main.view_follow.enabled, "Does not engage continuous head follow")
	head.basis = Basis(Vector3.UP, 0.5) * Basis(Vector3.RIGHT, PI / 2) * Basis(Vector3.FORWARD, -0.7)
	main._on_system_recentered()
	check(video._view_basis.is_equal_approx(head.basis), "System recenter works at zenith")
	check(video.view_offset().is_equal_approx(Vector3(.06, -.08, -.1)) and video.stereo_horizontal == .7, "Head recenter keeps position, zoom and alignment")
	head.basis = level * Basis(Vector3.FORWARD, -PI / 2)
	menu._activate(108)
	check(video._view_basis.is_equal_approx(head.basis), "Playback bar handles the opposite side")
	check(video.open_local("file:///other_360_LR.mp4", "other_360_LR.mp4"), "Change video")
	check(video.recenter_with_head and video._view_basis.is_equal_approx(head.basis), "Mode survives a video change")
	check(not main.settings.has_section_key("video", "recenter_with_head"), "Session choice is never saved")
	var restarted := Video.new()
	check(not restarted.recenter_with_head and not restarted.centered_with_head, "Fresh player starts level")
	restarted.free()
	menu.section = 1
	menu._adjustment = "screen"
	menu._expanded_screen_group = Menu.VR_RECENTER_GROUP
	menu.refresh()
	choose(menu, false)
	check(not video.recenter_with_head and video._view_basis.is_equal_approx(level), "Explicit level mode removes roll immediately")
	menu.dismiss()
	var bindings := main.controller_bindings
	var page := preload("res://scripts/controls_page.gd").new(menu)
	for scene in [0, 1, 2]:
		page.scene = scene
		for layer in ["single", "chord"]:
			page.layer = layer
			var offered := page.options("right_hand", "ax_button").any(func(option): return option.value == "recenter_head")
			check(offered == (scene == 1), "Shortcut only offered for immersive video")
	check(bindings.bindings("recenter_head").is_empty(), "No existing key is reassigned")
	check(bindings.place("recenter_head", bindings.bind("right_hand", "ax_button"), "video_immersive").get("ok", false), "Can bind the independent action")
	check(main._route_controller_button("ax_button", "right_hand") == "routed.shortcut:recenter_head", "Controller executes one-shot action")
	check(not video.recenter_with_head and video._view_basis.is_equal_approx(head.basis), "Shortcut leaves level mode selected")
	var aligned := head.basis
	head.basis = side
	main._route_controller_button("ax_button", "right_hand")
	check(video._view_basis.is_equal_approx(aligned), "Holding a key cannot keep recentering")
	bindings.release("right_hand", "ax_button")
	video._reopen_at(0, false, "test", false)
	check(video.centered_with_head and video._view_basis.is_equal_approx(aligned), "Internal renderer restart preserves one-shot calibration")
	main._on_system_recentered()
	check(video._view_basis.is_equal_approx(level), "Next ordinary recenter still uses level mode")
	video.set_space_lock(true)
	head.position.x += .2
	main._execute_shortcut("recenter_head")
	check(video.space_locked_view() and video.space_lock.anchor.is_equal_approx(head.global_position), "One shot reanchors space lock")
	main.display.preview = false
	head.basis = Basis.IDENTITY
	main._execute_shortcut("recenter_head")
	check(video._view_basis.is_equal_approx(side), "No calibration without tracking")
	main.display.preview = true
	video.geometry = 0
	video._apply_geometry()
	menu.visible = true
	menu.section = 1
	menu._adjustment = "screen"
	menu.refresh()
	check(Menu.VR_RECENTER_GROUP not in menu._group_headers, "No immersive mode in flat settings")
	menu.visible = false
	check(not main._shortcut_allowed("recenter_head"), "No shortcut for flat video")
	video.close_video()
	check(not main._can_recenter_immersive(), "No shortcut after closing")
	main.player_menu = null
	main.video_menu = null
	menu.free()
	video.free()
	main.free()
	head.free()
	Privacy.configure(Privacy.ALL)
	for failure in failures: push_error(failure)
	print("Immersive recenter (modern=%s): %d checks, %d failures" % [modern, checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
