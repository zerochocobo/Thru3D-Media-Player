extends SceneTree
## Exercise placement and curvature without loading a furnished room or a media file.
const Screen := preload("res://scripts/environments/cinema_free_screen.gd")
const BASE := Vector2(16, 9)
const PANEL := {"position": [0.0, 1.0, 0.0], "width": 3.2, "height": 1.8, "yaw": 0.3}

var checks := 0
var failures := 0

func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func _initialize() -> void:
	var cfg := ConfigFile.new()
	var screen := Screen.new()
	screen.attach(Screen.BEACH, PANEL, cfg, BASE, 1.0, 0.0, 0.0)
	var orientation := screen.pose.basis
	var center := Vector3(1.0, 1.5, 2.0)
	screen.change(cfg, center, 1.5)
	screen.set_curve(cfg, 45.0)
	check(screen.pose.basis.is_equal_approx(orientation), "Moving keeps the orientation")
	check(screen.pose.origin.is_equal_approx(center), "The center moves independently")
	check(is_equal_approx(screen.page_screen(PANEL).width, 4.8), "The browser uses the same size")
	check(is_equal_approx(PANEL.width, 3.2), "The original panel is unchanged")
	screen.attach(Screen.VHS, PANEL, cfg, BASE, 1.0, 0.0, 0.0)
	check(is_zero_approx(screen.arc), "Curvature belongs to the room")
	screen.change(cfg, Vector3(9.0, -9.0, -9.0), 10.0)
	check(screen.pose.origin.is_equal_approx(Vector3(1.8, 0.08, Screen.OFFSET)), "The TV room limits movement")
	check(is_equal_approx(screen.factor, Screen.MAX_SIZE), "Scale is clamped")
	screen.attach(Screen.BEACH, PANEL, cfg, BASE, 1.0, 0.0, 0.0)
	check(screen.pose.origin.is_equal_approx(center), "Per-room position is restored")
	check(is_equal_approx(screen.factor, 1.5), "Per-room size is restored")
	check(is_equal_approx(screen.arc, 45.0), "Per-room curvature is restored")
	screen.change(cfg, Vector3(NAN, 0, 0), 1.0)
	check(screen.pose.origin.is_equal_approx(center), "An invalid center is ignored")
	screen.set_curve(cfg, -10.0)
	check(is_zero_approx(screen.arc), "Negative angles return to a flat screen")
	print("Free screen: %d checks, %d failures" % [checks, failures])
	quit(0 if failures == 0 else 1)
