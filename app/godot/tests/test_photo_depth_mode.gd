extends SceneTree
## Photo 3D conversion setting: menu row, persistence, and the progressive refinement handshake.
const Main := preload("res://scripts/main.gd")
const Photo := preload("res://scripts/photo_display.gd")
const Menu := preload("res://scripts/photo_menu.gd")
const I18n := preload("res://scripts/i18n.gd")
var checks := 0
var failures: Array[String] = []
func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

class FakePlatform extends Object:
	var modes: Array = []
	var refined: Array = []
	var accept := true
	func set_photo_depth_mode(mode: String) -> void: modes.append(mode)
	func refine_photo_3d(id: int, strength: float, convergence: float, rotation: int) -> bool:
		refined.append([id, strength, convergence, rotation]); return accept

## A Vulkan headset (Quest 2): the fast photo model only.
class FastOnlyPlatform extends FakePlatform:
	func photo_quality_depth_supported() -> bool: return false

func _initialize() -> void: call_deferred("run")
func run() -> void:
	var app := Main.new()
	var folder := "user://depth_mode_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(folder)
	app.settings_path = folder.path_join("settings.cfg")
	app.photo = Photo.new(); root.add_child(app.photo); app.photo.set_process(false)
	app.photo_menu = Menu.new(); app.photo_menu.state_provider = func(): return app.photo.snapshot()
	app.photo_menu.setting_requested.connect(app._on_photo_adjustment)
	root.add_child(app.photo_menu)
	app.photo_active = true; app.player_menu = app.photo_menu
	var menu: Node3D = app.photo_menu
	check(app.photo.depth_mode == "progressive", "New users default to fast-then-fine conversion")
	menu.toggle(); menu._activate(11)
	menu._activate(Menu.PHOTO_STEREO_GROUP)
	var targets := range(Menu.PHOTO_DEPTH_MODE_BASE, Menu.PHOTO_DEPTH_MODE_BASE + 3)
	var smart_target := Menu.PHOTO_DEPTH_MODE_BASE + 3
	for language in ["en", "zh", "zh_Hant", "ja"]:
		I18n.use(language); menu.refresh()
		var buttons: Array = menu._buttons.filter(func(b): return b.target in targets)
		check(menu._buttons.all(func(b): return b.target != smart_target), "Only Space Pro offers Smart: " + language)
		check(buttons.size() == 3 and buttons.all(func(b): return b.enabled), "Three direct mode buttons: " + language)
		check(buttons.filter(func(b): return b.base_color == menu.SELECTED).size() == 1, "Exactly one mode is selected: " + language)
		check(targets.all(func(t): return menu._tips.has(t) and not str(menu._tips[t]).is_empty()), "Every mode explains itself on hover: " + language)
		if language != "en":
			check(targets.all(func(t): return I18n.t(Menu.DEPTH_MODES[t - Menu.PHOTO_DEPTH_MODE_BASE][1]) != Menu.DEPTH_MODES[t - Menu.PHOTO_DEPTH_MODE_BASE][1]),
				"Mode captions are translated: " + language)
	I18n.use("en")
	var fast: Dictionary = menu._buttons.filter(func(b): return b.target == Menu.PHOTO_DEPTH_MODE_BASE + 2)[0]
	var origin: Vector3 = menu.to_global(Vector3(fast.rect.get_center().x, fast.rect.get_center().y, 1))
	menu.press_pointer("right_hand", origin, -menu.global_basis.z, true)
	menu.release_pointer("right_hand", origin, -menu.global_basis.z, true)
	check(app.photo.depth_mode == "fast" and app.photo.snapshot().depth_mode == "fast", "A ray and trigger selects the fast model")
	var saved := ConfigFile.new()
	check(saved.load(app.settings_path) == OK and saved.get_value("photo", "depth_mode", "") == "fast", "The mode is saved immediately")
	var restored := Photo.new(); restored.restore_view_settings(saved)
	check(restored.depth_mode == "fast", "Mode survives settings reload")
	check(not restored.set_depth_mode("turbo") and restored.depth_mode == "fast", "Unknown modes are rejected")
	saved.set_value("photo", "depth_mode", "turbo"); restored.restore_view_settings(saved)
	check(restored.depth_mode == "fast", "A damaged saved value leaves the mode alone")
	check(not restored.set_depth_mode("smart"), "Other headsets cannot select Smart")
	# The app restores settings before Android identifies the model in _ready.
	restored.restore_view_settings(ConfigFile.new())
	restored._space_pro = true
	check(restored.depth_mode == "smart", "Space Pro defaults to Smart after detection")
	for mode in ["progressive", "quality", "fast"]:
		saved.set_value("photo", "depth_mode", mode)
		restored.restore_view_settings(saved)
		check(restored.depth_mode == mode, "An explicit choice survives upgrade: " + mode)
	app.photo._space_pro = true
	for language in ["en", "zh", "zh_Hant", "ja"]:
		I18n.use(language); menu.refresh()
		var options: Array = menu._buttons.filter(func(b): return b.target in targets or b.target == smart_target)
		check(options.size() == 4 and options[0].target == smart_target and options[3].target == targets.back(), "Smart comes first on Space Pro: " + language)
		check(options.filter(func(b): return b.base_color == menu.SELECTED).size() == 1 and options[3].base_color == menu.SELECTED, "Existing fast selection is preserved: " + language)
		for i in range(1,options.size()):
			check(not options[i-1].rect.intersects(options[i].rect), "Mode buttons stay separate: " + language)
		if language != "en":
			check(I18n.t("Smart") != "Smart" and menu._tips[smart_target] != Menu.DEPTH_MODES[3][2], "Smart caption and tip are localized: " + language)
	I18n.use("en")
	menu._activate(smart_target)
	check(app.photo.snapshot().depth_mode == "smart" and saved.load(app.settings_path) == OK and saved.get_value("photo","depth_mode") == "smart", "Smart is selectable and persisted")
	restored._space_pro = false; restored.restore_view_settings(saved)
	check(restored.depth_mode == "progressive", "A transferred Smart preference does not change another headset")
	restored._space_pro = true
	check(restored.depth_mode == "smart", "Smart survives restore before platform detection")
	app.photo._space_pro = false
	restored.free()

	# Refinement handshake with a stand-in Android plugin.
	var photo := Photo.new(); root.add_child(photo); photo.set_process(false)
	var platform := FakePlatform.new()
	photo.platform = platform
	check(photo.set_depth_mode("progressive") and platform.modes.back() == "progressive", "The mode reaches the native runtime")
	photo._display_request = 5; photo.depth_requested = true; photo.depth_enabled = true; photo.depth_strength = 1.25
	photo._display_depth_data = {"model":"fast", "source_id":5}
	photo._pump_refine()
	check(platform.refined.is_empty(), "No refinement before the dwell")
	photo._refine_due.at = 0
	photo.defer_swipe_work()
	photo._pump_refine()
	check(platform.refined.is_empty(), "Pinching defers even a due refinement")
	photo._browse_until_ms = 0
	photo._pinch_until_ms = 0
	photo._prefetch_depth_request = 7
	photo._pump_refine()
	check(platform.refined.is_empty(), "The next picture gets its depth first")
	photo._prefetch_depth_request = 0
	photo._pump_refine()
	check(platform.refined.size() == 1 and platform.refined[0][0] == 5 and is_equal_approx(platform.refined[0][1], 1.25), "Dwell elapsed: one refinement with the shown strength")
	photo._pump_refine()
	check(platform.refined.size() == 1, "A picture is refined once")
	photo._display_depth_data = {}
	photo._commit_depth_data({"model":"fast", "rect":Vector4(0,0,1,1)})
	check(photo._refine_request == 0, "A new fast result (another strength) may be refined again")
	photo._refine_due.at = 0
	photo._pump_refine()
	check(platform.refined.size() == 2, "Re-refined after the fast result changed")
	photo._display_depth_data = {"model":"quality", "source_id":5}; photo._refine_request = 0
	photo._pump_refine()
	check(platform.refined.size() == 2, "Quality maps are never refined")
	photo._display_depth_data = {"model":"fast", "source_id":5}
	photo.set_depth_mode("fast"); photo._refine_due = {"id":0, "at":0}
	photo._pump_refine()
	check(platform.refined.size() == 2, "Fast mode never refines")
	photo.set_depth_mode("quality")
	photo.defer_swipe_work()
	photo._pump_refine()
	check(platform.refined.size() == 3, "Quality mode refines a fast picture at once")
	photo._display_request = 6
	photo._on_depth_refined(5, JSON.stringify({"state":"ready", "stereo_path":"x.rgba"}))
	check(photo._depth_queue.is_empty(), "A late refinement for an earlier picture is ignored")
	photo._display_request = 5; photo._refine_request = 5
	photo._on_depth_refined(5, JSON.stringify({"state":"ready", "stereo_path":"x.rgba"}))
	photo._on_depth_refined(5, JSON.stringify({"state":"ready", "stereo_path":"x.rgba"}))
	check(photo._depth_queue.size() == 1 and photo._depth_queue[0].get("refine", false), "The refined pair queues once for off-thread loading")
	photo._depth_queue.clear()
	photo._on_depth_refined(5, JSON.stringify({"state":"error"}))
	check(photo._depth_queue.is_empty(), "A failed refinement leaves the fast 3D in place")
	photo._finish_refined(5, {"model":"quality", "strength":2.0, "rect":Vector4(0,0,1,1)})
	check(str(photo._display_depth_data.get("model")) == "fast", "A refinement for another strength is not shown")
	photo._refine_request = 0
	photo._space_pro = true
	photo._browse_until_ms = 0; photo._pinch_until_ms = 0
	photo.set_depth_mode("progressive")
	var now := Time.get_ticks_msec()
	photo._note_manual_turn(now)
	photo._pump_refine()
	check(photo._browse_until_ms == 0 and photo._refine_due.at >= now + 800 and photo._refine_due.at <= Time.get_ticks_msec() + 800,
		"One Space Pro turn starts only the normal 800 ms dwell")
	photo._refine_due.at = 0
	photo.defer_swipe_work()
	photo._pump_refine()
	check(platform.refined.size() == 3 and photo._browse_until_ms == 0, "Holding a pinch pauses work without starting a burst")
	photo._pinch_until_ms = 0
	photo._note_manual_turn(now + 600)
	photo._note_manual_turn(now + 1100)
	photo._pump_refine()
	check(platform.refined.size() == 3 and photo._browse_until_ms == now + 1100 + Photo.QUICK_TURN_MS, "Quick turns renew one hold from the last turn")
	var deadline: int = photo._browse_until_ms
	photo._note_manual_turn(deadline + 200)
	check(photo._browse_until_ms <= deadline, "A slower turn does not renew an expired burst")
	photo._browse_until_ms = 0
	photo._prefetch_depth_request = 7
	photo._pump_refine()
	check(platform.refined.size() == 4, "Space Pro submits the due refinement even with a neighbour on the worker")
	photo._prefetch_depth_request = 0
	photo.auto_depth = true
	photo.set_depth_mode("smart")
	check(platform.modes.back() == "quality", "Smart opens ordinary stills in quality")
	photo._smart_fast_until_ms = Time.get_ticks_msec() + Photo.SMART_TURN_MS
	check(photo._conversion_mode() == "progressive" and photo.depth_mode == "smart", "A burst changes only the submitted model")
	photo._refine_request = 0
	photo._pump_refine()
	check(platform.refined.size() == 4, "No refinement during rapid turns")
	photo._smart_fast_until_ms = 0
	photo.defer_swipe_work(); photo._pump_refine()
	check(platform.refined.size() == 4, "Pinching holds a due Smart refinement")
	photo._pinch_until_ms = 0
	photo._pump_refine(); photo._pump_refine()
	check(platform.refined.size() == 5 and photo._conversion_mode() == "quality", "Smart refines once on stop without a second dwell")
	photo.archive_mode = true
	check(photo._conversion_mode() == "progressive", "Archives retain the old policy")
	photo.archive_mode = false
	photo.set_depth_mode("fast")
	check(photo._conversion_mode() == "fast", "An explicit selection overrides Smart")
	photo.platform = null; platform.free(); photo.queue_free()

	# Quest 2 (Vulkan): no quality model is packaged, so no choice and no refinement; the saved choice stays.
	var fast_only := FastOnlyPlatform.new()
	app.photo.platform = fast_only
	app.photo.set_depth_mode("progressive")
	check(fast_only.modes.back() == "fast", "Vulkan headsets run the fast model whatever was chosen")
	check(app.photo.depth_mode == "progressive" and app.photo.snapshot().depth_mode == "fast" and not app.photo.snapshot().depth_mode_choice,
		"The saved choice stays; the menu sees fast and no choice")
	menu.refresh()
	check(menu._buttons.filter(func(b): return b.target in targets).is_empty() and not targets.any(func(t): return menu._tips.has(t)),
		"No conversion row on Vulkan headsets")
	app.photo._display_request = 7; app.photo.depth_requested = true; app.photo.depth_enabled = true
	app.photo._display_depth_data = {"model":"fast", "source_id":7}; app.photo._refine_due = {"id":7, "at":0}
	app.photo._pump_refine()
	check(fast_only.refined.is_empty(), "Vulkan headsets never ask for a quality refinement")
	app.photo.platform = null; fast_only.free()
	menu.refresh()
	check(menu._buttons.filter(func(b): return b.target in targets).size() == 3, "The row returns where the quality model runs")
	menu.queue_free(); app.photo.queue_free(); app.free()
	await process_frame; await process_frame; await process_frame
	call_deferred("finish")

func finish() -> void:
	for failure in failures: push_error(failure)
	print("Photo depth mode: %d checks, %d failures" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)
