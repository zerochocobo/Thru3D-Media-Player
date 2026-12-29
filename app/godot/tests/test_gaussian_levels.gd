extends SceneTree
## Use the real slider and ray dispatch in both layouts.
const Bar := preload("res://scripts/model_viewer/model_viewer_bar.gd")
const Prefs := preload("res://scripts/modern_ui/preferences.gd")
const I18n := preload("res://scripts/i18n.gd")
const OUTPUT := "res://../../build/gaussian/levels"
var failures: Array[String] = []
var bar: Bar
var state := {"id": "a", "title": "IMG_4944 · PLY", "gaussian": true, "gaussian_ready": true,
	"size": [2.013, 2.619, 2.181], "scale": 1.6, "gaussian_limit": 0, "default_limit": 100000, "minimum": 100000, "available": 1173650, "point_limit": 100000,
	"splats": 1179648, "drawn": 941642, "fps": 24, "status": ""}
var events: Array[int] = []

func _initialize() -> void:
	_run.call_deferred()

func check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)

func drag(fraction: float, begin := true, finish := true, tracked := true) -> void:
	var slider: Dictionary = bar._choices.sliders[bar._limit_target]
	var point: Vector3 = slider.node.to_global(Vector3(slider.left + fraction * slider.width, 0, 1))
	var direction := -bar.global_basis.z
	if begin: check(bar.press_pointer("right_hand", point, direction, true), "drag start")
	else: bar.update_pointer("right_hand", point, direction, tracked)
	if finish: bar.release_pointer("right_hand", point, direction, tracked)

func tap(id: int, cancel := false) -> void:
	for b in bar._buttons:
		if b.target != id: continue
		var point: Vector3 = b.node.to_global(Vector3(0, 0, 1))
		var direction := -bar.global_basis.z
		check(bar.press_pointer("right_hand", point, direction, true), "press %s" % id)
		if cancel: bar.cancel_pointer("right_hand")
		bar.release_pointer("right_hand", point, direction, true)
		return
	check(false, "target missing %d" % id)

func shot(name: String) -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image != null and image.save_png(ProjectSettings.globalize_path(OUTPUT.path_join(name + ".png"))) == OK, name)

func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT))
	var camera := Camera3D.new()
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = 0.605
	root.add_child(camera)
	camera.position = Vector3(0, -0.112, 1.0)
	bar = Bar.new()
	Bar.layout_prefs = Prefs.new()
	root.add_child(bar)
	bar.visible = true
	bar.state_provider = func() -> Dictionary: return state.duplicate(true)
	bar.command.connect(func(key: String, value: Variant) -> void:
		check(key in ["gaussian_quality", "gaussian_preview"] and value.source_uri == state.id, "scoped slider")
		state.gaussian_limit = value.value
		state.point_limit = state.default_limit if not value.value else value.value
		if key == "gaussian_quality":
			events.append(value.value)
			bar.refresh())
	for layout in [Prefs.CLASSIC, Prefs.MODERN]:
		Bar.layout_prefs.layout = layout
		for language in I18n.ids():
			I18n.use(language)
			state.id = layout + "-" + language
			state.gaussian_limit = 0
			state.default_limit = 100000
			state.available = 1173650
			state.splats = 1179648
			state.point_limit = state.default_limit
			state.drawn = 100000
			state.fps = 35
			events.clear()
			bar.refresh()
			var plate := bar._fps_readout
			var first: Node = bar._buttons.front().node
			if language == "zh": await shot(layout + "-zh-smooth")
			drag(0, true, false)
			check(state.gaussian_limit == 100000 and events.is_empty(), "lower endpoint is 100k")
			drag(.65, false, false)
			check(state.gaussian_limit == 798000 and bar.has_pointer_capture(), "live total follows ray")
			bar.update_gaussian_measurements(1.6, state.gaussian_limit, 22, state.point_limit)
			check(plate.text == "22 FPS" and first == bar._buttons.front().node and
				bar._count_label(798000) in bar._splat_readout.text, "FPS and drawn count update during capture")
			check(bar._limit_label.text == bar._count_label(798000) and not "%" in bar._limit_label.text, "point units")
			if language == "zh": await shot(layout + "-zh-drag")
			drag(.65, false, true, false)
			check(state.gaussian_limit == 0 and events.is_empty(), "lost tracking restores default")
			drag(.50)
			check(events == [637000], "one commit")
			drag(.99, true, false)
			check(state.gaussian_limit == 1163000 and bar._showing_warning, "warn without interrupting at 99")
			bar.update_gaussian_measurements(1.6, state.gaussian_limit, 18, state.point_limit)
			check(not "…" in bar._detail_heading.text, "warning fits " + language)
			await shot(layout + "-" + language + "-warning")
			drag(1.0, false)
			check(events == [637000, 1173650] and bar.view == "bar" and bar._showing_warning, "exact upper endpoint")
			bar._warn_until = 0
			bar.update_gaussian_measurements(1.6, state.gaussian_limit, 18, state.point_limit)
			check(not bar._showing_warning, "hint disappears with the pointer still usable")
			await shot(layout + "-" + language + "-fine")
			drag(.95)
			check(not bar._showing_warning, "never repeat the prompt for this model")
			check(bar._choices.sliders[bar._limit_target].reset.enabled, "reset available after manual edit")
			tap(bar._choices.sliders[bar._limit_target].reset.target)
			check(events.back() == 0 and not bar._choices.sliders[bar._limit_target].reset.enabled, "standard reset")
			bar._choose("gaussian_quality", {"source_uri": "other", "value": 760000})
			check(events.back() == 0, "stale slider ignored")
			check(state.point_limit == 100000 and bar._limit_label.text == bar._count_label(100000), "reset to 100k")
			bar.reset_animation_input()
			state.id += "-fps"
			bar.refresh()
			var now := Time.get_ticks_msec()
			bar._observe_detail_fps(36, now)
			bar._observe_detail_fps(36, now + 1000)
			check(not bar._warning(now + 1000), "default does not warn on its own")
			drag(.45, true, false)
			now = Time.get_ticks_msec()
			bar._observe_detail_fps(40, now)
			bar._observe_detail_fps(41, now + 500)
			bar._observe_detail_fps(40, now + 600)
			check(not bar._warning(now + 600), "brief drop recovers")
			bar._observe_detail_fps(40, now + 1300)
			bar.update_gaussian_measurements(1.6, state.point_limit, 40, state.point_limit)
			check(bar._showing_warning and bar.has_pointer_capture() and bar._fps_readout.text == "40 FPS",
				"sustained 40 FPS warns mid-range during drag")
			check(bar._detail_heading.text == I18n.t("Low FPS. Try fewer points"), "measured FPS warning fits " + language)
			await shot(layout + "-" + language + "-fps")
			drag(.45, false)
			tap(bar._choices.sliders[bar._limit_target].reset.target)
			check(not bar._showing_warning and bar._watch_fps_until == 0, "reset dismisses warning")
			bar.reset_animation_input()
			state.id += "-released"
			bar.refresh()
			drag(.5)
			now = Time.get_ticks_msec()
			bar._observe_detail_fps(39, now)
			bar._observe_detail_fps(39, now + 710)
			check(bar._warning(now + 710), "cover FPS lag after release")
			bar.reset_animation_input()
			bar.refresh()
			drag(.30)
			now = Time.get_ticks_msec()
			bar._observe_detail_fps(20, now)
			bar._observe_detail_fps(20, now + 800)
			check(not bar._warning(now + 800), "no warning while lowering the point limit")
			drag(.4)
			now = Time.get_ticks_msec()
			bar._observe_detail_fps(0, now)
			bar._observe_detail_fps(20, now + 2400)
			bar._observe_detail_fps(20, now + 3300)
			check(not bar._warning(now + 3300), "missing or unrelated later samples cannot alert")
			bar.reset_animation_input()
			state.id += "-lowered"
			state.gaussian_limit = 0
			state.point_limit = 100000
			bar.refresh()
			bar.tell_lowered()
			check(bar._showing_warning and bar._detail_heading.text == I18n.t("Low FPS. Lowered to %s points") % bar._count_label(100000)
				and not "…" in bar._detail_heading.text, "lowered hint fits " + language)
			await shot(layout + "-" + language + "-lowered")
			drag(.95)
			check(bar._warned_id == state.id and bar._detail_heading.text == I18n.t("High point count may reduce FPS"),
				"raising it at once replaces the hint " + language)
			bar.reset_animation_input()
			state.id += "-boundary"
			state.gaussian_limit = 0
			state.point_limit = 100000
			state.available = 100000
			state.splats = 100000
			state.drawn = 100000
			bar.refresh()
			check(bar._limit_target >= 0 and is_instance_valid(bar._fps_readout), "exactly 100k keeps the row")
			var fixed: Dictionary = bar._choices.sliders[bar._limit_target]
			var origin: Vector3 = fixed.node.to_global(Vector3(0, 0, 1))
			var before := events.size()
			bar.press_pointer("right_hand", origin, -bar.global_basis.z, true)
			check(not bar.has_pointer_capture() and fixed.knob.position.is_finite() and not fixed.reset.enabled,
				"zero span is finite and disabled")
			bar.release_pointer("right_hand", origin, -bar.global_basis.z, true)
			check(events.size() == before, "fixed slider never commits")
			if language == "zh": await shot(layout + "-zh-100k")
			state.available = 100001
			state.splats = 100001
			bar.refresh()
			drag(0, true, false)
			drag(1, false)
			check(events.back() == 100001 and bar._limit_label.text == "100001", "one extra point reaches full")
			check(bar._choices.sliders[bar._limit_target].reset.enabled, "reset recognizes one point")
			tap(bar._choices.sliders[bar._limit_target].reset.target)
			check(state.point_limit == 100000, "single step resets")
			state.available = 99999
			state.splats = 99999
			state.drawn = 99999
			state.gaussian_limit = -1
			bar.refresh()
			check(bar._fps_readout == null and bar._limit_target < 0, "no levels")
	print("Gaussian levels: %d layouts, %d languages, %d failures" % [2, I18n.ids().size(), failures.size()])
	for failure in failures.slice(0, 8): push_error(failure)
	Bar.layout_prefs = null
	quit(1 if failures else 0)
