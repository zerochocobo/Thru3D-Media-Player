extends SceneTree
const Menu := preload("res://scripts/library_menu.gd")
const Player := preload("res://scripts/ray_menu.gd")
const Platform := preload("res://tests/account_platform_fixture.gd")
class Host extends "res://scripts/main.gd":
	var tracked := true
	var head := Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	func _head_pose() -> Variant: return head if tracked else null
	func _ray(_hand: String) -> Variant: return [head.origin, -head.basis.z]
var checks := 0
var failures := 0
func check(value: bool, label: String) -> void:
	checks += 1
	if not value: failures += 1; push_error(label)
func _initialize() -> void: run.call_deferred()
func run() -> void:
	for modern in [false, true]: exercise_login(modern)
	print("Account modal controls: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)

func exercise_login(modern: bool) -> void:
	var main := Host.new()
	main.display.preview = false
	main.display.session_state = "session_focussed"
	main.ui_prefs.layout = "modern" if modern else "classic"
	var menu := main._create_library_menu(); var player := Player.new(); var platform := Platform.new()
	menu.ui_prefs = main.ui_prefs
	check(menu.ui_prefs.modern() == modern, "Exercise the requested layout")
	root.add_child(menu); root.add_child(player); menu.attach_platform(platform); menu.visible = true
	main.recent_menu = menu; main.player_menu = player
	var panel: RefCounted = menu.account_panel
	panel.start("cloud", "onedrive")
	var identity: int = panel.session
	var state: Dictionary = platform.account_sessions[identity]
	state.state = "web"; state.web = {"renderer":"gecko","width":440,"height":600,"navigation":4,"surface_id":"same-page"}
	panel.poll()
	var crop := Rect2(0.25, 0.25, 0.5, 0.5)
	panel.web_focus = crop
	main.settings.set_value("ui", "library_distance", 1.85)
	for i in 3:
		menu._on_android_lifecycle("pause")
		menu.hide()
		main.tracked = false
		menu._on_android_lifecycle("resume")
		main._sync_login_window()
		check(not menu.visible and panel.web_recall_pending, "Resume waits for tracking, even if app focus came back first")
		main.head = Transform3D(Basis(Vector3.UP, 1.9 * (i + 1)), Vector3(0.6 * i, 1.5, -0.3))
		main.tracked = true
		main._sync_login_window()
		var centre: Vector3 = menu.to_global(menu.panel_centre())
		check(menu.visible and not panel.web_recall_pending and centre.is_equal_approx(main.head * Vector3(0, 0, -1.85)), "Restore in front of the new head at the chosen library distance")
		check(is_equal_approx(menu.global_basis.x.length(), main.ui_prefs.size_factor(true)), "Reacquisition does not accumulate scaling")
		check(menu.ray_hit(main.head.origin, -main.head.basis.z).get("target") == panel.WEB, "Restored window receives the forward ray")
		check(panel.session == identity and panel.web_focus == crop and platform.web_calls.is_empty(), "No reload, navigation, clicks or loss of the selected verification region")
		var placed: Transform3D = menu.global_transform
		main.head.basis = main.head.basis.rotated(Vector3.UP, PI)
		main._sync_login_window()
		check(menu.global_transform.is_equal_approx(placed) and not main.view_follow.enabled, "One-shot recovery is independent of continuous follow")
		check(main._route_video_trigger("right_hand") == "routed.login_recall" and menu.to_global(menu.panel_centre()).is_equal_approx(main.head * Vector3(0, 0, -1.85)), "A missed trigger can recover a page behind a one-handed user")
		check(not main._recall_missing_login(menu), "A miss leaves a visible page in place")
	main.display.session_state = "session_visible"
	main._sync_login_window()
	main.head.origin += Vector3.RIGHT
	main.display.session_state = "session_focussed"
	main._sync_login_window()
	check(menu.to_global(menu.panel_centre()).is_equal_approx(main.head * Vector3(0, 0, -1.85)), "XR focus alone can restore the page")
	main.tracked = false
	main._sync_login_window()
	main.head.origin += Vector3.RIGHT
	main.tracked = true
	main._sync_login_window()
	check(menu.to_global(menu.panel_centre()).is_equal_approx(main.head * Vector3(0, 0, -1.85)), "Tracking alone can restore the page")
	for action in [main._toggle_player_menu, main._show_player_menu, main._show_recent_menu]:
		menu.hide()
		main.head.origin += Vector3.LEFT
		action.call()
		check(menu.to_global(menu.panel_centre()).is_equal_approx(main.head * Vector3(0, 0, -1.85)), "Requesting controls also recalls a hidden page")
		check(menu.visible and not player.visible, "Ordinary controls do not cover the authentication page")
		check(panel.session == identity and panel.view == "web" and not identity in platform.account_cancels, "Controls navigation preserves the same authentication workflow")
	panel.web_recall_pending = true
	menu._activate(menu.CLOSE)
	check(not main._sync_login_window() and not panel.web_recall_pending and not menu.visible, "Explicit cancellation also retires a pending recovery")
	main._show_player_menu()
	check(not panel.active() and identity in platform.account_cancels, "The explicit close button still cancels authentication")
	check(player.visible, "Ordinary controls are available again after explicit close")
	main.recent_menu = null; main.player_menu = null
	menu.free(); player.free(); platform.free(); main.free()
