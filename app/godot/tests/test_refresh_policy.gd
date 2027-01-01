extends SceneTree
## Video refresh-rate choice: even repeats first, then the fastest panel, within the playback cap.
const Display := preload("res://scripts/xr_display.gd")
const Quality := preload("res://scripts/display_quality.gd")
const QiyuController := preload("res://scripts/qiyu_controller.gd")
const QUEST3 := [72.0, 80.0, 90.0, 120.0]
const QUEST2 := [60.0, 72.0, 80.0, 90.0, 120.0]
const PICO := [72.0, 90.0]
const NEO3_120 := [72.0, 90.0, 120.0]

class Headset extends RefCounted:
	var space_pro := false
	func is_space_pro() -> bool: return space_pro

var failures: Array[String] = []
var checks := 0
func _initialize() -> void:
	expect(24.0, QUEST3, 120, 72.0, "24 fps shows each frame 3 refreshes")
	expect(23.976, QUEST3, 120, 72.0, "23.976 fps stays on 72 Hz")
	expect(30.0, QUEST3, 120, 90.0, "30 fps uses 90 Hz")
	expect(29.97, QUEST3, 120, 90.0, "29.97 fps uses 90 Hz")
	expect(60.0, QUEST3, 120, 120.0, "60 fps uses 120 Hz")
	expect(59.94, QUEST3, 120, 120.0, "59.94 fps uses 120 Hz")
	expect(50.0, QUEST3, 120, 120.0, "Uneven 50 fps takes the fastest panel")
	expect(60.0, QUEST3, 90, 0.0, "A 90 Hz cap keeps the default rate for 60 fps")
	expect(30.0, QUEST3, 90, 90.0, "A 90 Hz cap still matches 30 fps")
	expect(50.0, QUEST3, 90, 0.0, "A 90 Hz cap keeps uneven rates at the default")
	expect(30.0, QUEST3, 72, 0.0, "Power saving keeps 30 fps at the default")
	expect(24.0, QUEST3, 72, 72.0, "Power saving still shows 24 fps evenly")
	expect(60.0, QUEST3, 72, 0.0, "Power saving keeps 60 fps at the default")
	# Quest 2 also lists 60 Hz, which flickers (issue 27): the listed rate must change nothing.
	for fps in [29.97, 30.0, 59.94, 60.0]:
		expect(fps, QUEST2, 72, 0.0, "Quest 2 power saving keeps %s fps at 72 Hz, not 60" % fps)
	expect(24.0, QUEST2, 72, 72.0, "Quest 2 power saving still shows 24 fps evenly")
	expect(29.97, QUEST2, 90, 90.0, "Quest 2 29.97 fps uses 90 Hz under a 90 Hz cap")
	expect(30.0, QUEST2, 90, 90.0, "Quest 2 30 fps uses 90 Hz under a 90 Hz cap")
	expect(59.94, QUEST2, 90, 0.0, "Quest 2 59.94 fps keeps the default under a 90 Hz cap")
	expect(60.0, QUEST2, 90, 0.0, "Quest 2 60 fps keeps the default under a 90 Hz cap")
	expect(20.0, QUEST2, 90, 80.0, "Quest 2 20 fps takes 80 Hz, not 60")
	for cap in [72, 90, 120]:
		for fps in [20.0, 23.976, 24.0, 25.0, 29.97, 30.0, 48.0, 50.0, 59.94, 60.0, 72.0, 90.0, 120.0]:
			setting(is_equal_approx(Display.video_refresh_rate(fps, QUEST2, cap), Display.video_refresh_rate(fps, QUEST3, cap)),
				"A listed 60 Hz mode changes nothing: %s fps, cap %d" % [fps, cap])
	expect(60.0, [60.0], 72, 0.0, "A panel that lists only 60 Hz is left alone")
	expect(30.0, PICO, 120, 90.0, "PICO 30 fps uses 90 Hz")
	expect(60.0, PICO, 120, 90.0, "Without 120 Hz uneven rates take the fastest panel")
	expect(59.94, PICO, 90, 90.0, "A 90 Hz cap at the panel's top rate gives 60 fps 90 Hz (Space Pro)")
	expect(23.976, PICO, 90, 72.0, "PICO keeps 24 fps on 72 Hz under a 90 Hz cap")
	expect(30.0, PICO, 90, 90.0, "PICO 30 fps still uses 90 Hz")
	expect(60.0, PICO, 72, 0.0, "PICO power saving keeps 60 fps at the default")
	expect(0.0, QUEST3, 120, 0.0, "Unknown frame rate keeps the default")
	expect(INF, QUEST3, 120, 0.0, "Invalid frame rate keeps the default")
	expect(240.0, QUEST3, 120, 0.0, "Above-panel frame rate keeps the default")
	expect(30.0, [], 120, 0.0, "No reported rates keep the default")
	checks += 1
	if not is_equal_approx(Display.menu_refresh_rate(QUEST3), 72.0): failures.append("Menus use 72 Hz on Quest 3")
	checks += 1
	if not is_equal_approx(Display.menu_refresh_rate(QUEST2), 72.0): failures.append("Menus use 72 Hz on Quest 2")
	checks += 1
	if not is_equal_approx(Display.menu_refresh_rate([60.0, 90.0]), 90.0): failures.append("Menus skip rates below 72 Hz")
	checks += 1
	if Display.menu_refresh_rate([]) != 0.0: failures.append("No reported rates leave the rate alone")
	setting(Display.refresh_unswitchable(72.0, [90.0]), "A shown rate missing from the runtime's list stops requests (iQIYI-A7-B)")
	setting(not Display.refresh_unswitchable(72.0, QUEST3) and not Display.refresh_unswitchable(90.0, PICO), "Quest and PICO rates stay switchable")
	setting(not Display.refresh_unswitchable(72.0000076293945, [72.0, 90.0]), "A slightly off reading still matches its listed rate")
	setting(not Display.refresh_unswitchable(0.0, [90.0]) and not Display.refresh_unswitchable(72.0, []), "An unknown rate or empty list keeps requesting")
	# The Neo 3 can report 120 Hz even on Adreno 650. The same GPU rule still applies to Quest 2.
	var settings := ConfigFile.new()
	setting(Quality.load_refresh_cap(settings, false) == 72, "Default cap is 72 Hz")
	setting(Quality.load_refresh_cap(settings, true) == 72, "Low-end GPUs also default to 72 Hz")
	setting(Quality.load_refresh_cap(settings, true, NEO3_120, true) == 72, "PICO 120 Hz stays opt-in")
	settings.set_value("video", "refresh_cap", 120)
	setting(Quality.load_refresh_cap(settings, false) == 120, "120 Hz is kept on capable GPUs")
	setting(Quality.load_refresh_cap(settings, true) == 90, "Low-end GPUs stop at 90 Hz")
	setting(Quality.refresh_choices(true, NEO3_120, false) == [90, 72] and Quality.load_refresh_cap(settings, true, NEO3_120, false) == 90,
		"A non-PICO Adreno 650 still stops at 90 even with a listed 120 Hz mode")
	for rates in [PICO, [72.0], [], [72.0, 90.0, 144.0]]:
		for low_end in [false, true]:
			setting(not Quality.refresh_choices(low_end, rates, true).has(120) and Quality.load_refresh_cap(settings, low_end, rates, true) <= 90,
				"PICO needs an explicit 120 Hz mode, even with a saved choice: %s" % [rates])
	for rates in [NEO3_120, [119.88, 72.0, 90.0]]:
		setting(Quality.refresh_choices(true, rates, true) == [120, 90, 72] and Quality.load_refresh_cap(settings, true, rates, true) == 120,
			"Neo 3 offers and restores the listed 120 Hz mode: %s" % [rates])
		expect(59.94, rates, Quality.load_refresh_cap(settings, true, rates, true), rates.max(), "Neo 3 selects the actual reported rate")
	settings.set_value("video", "refresh_cap", 90)
	setting(Quality.load_refresh_cap(settings, true, NEO3_120, true) == 90, "The PICO experimental mode preserves a 90 Hz preference")
	settings.set_value("video", "refresh_cap", 75)
	setting(Quality.load_refresh_cap(settings, false) == 72, "Unknown values fall back to the default")
	setting(Quality.refresh_choices(false) == [120, 90, 72] and Quality.refresh_choices(true) == [90, 72], "Low-end devices do not list 120 Hz")
	setting(Quality.REFRESH_NAMES.keys().all(func(cap): return Quality.REFRESH_HINTS.has(cap)), "Every choice explains its refresh rates")
	setting(Quality.refresh_choices(false, PICO) == [90, 72] and Quality.refresh_choices(false, QUEST3) == [120, 90, 72], "A panel without 120 Hz does not list it")
	setting(Quality.refresh_choices(false, [90.0]) == [90, 72] and Quality.refresh_choices(true, []) == [90, 72], "72 Hz is always listed; no rates keep the GPU rule")
	setting(Quality.refresh_hint(90, PICO) == Quality.REFRESH_TOP_90_HINT and Quality.refresh_hint(90, QUEST3) == Quality.REFRESH_HINTS[90], "The 90 Hz hint follows the panel's top rate")
	setting(Quality.shown_refresh_cap(120, [90, 72]) == 90 and Quality.shown_refresh_cap(72, [90, 72]) == 72 and Quality.shown_refresh_cap(120, [120, 90, 72]) == 120, "A hidden saved cap shows as the highest listed")
	# Cinema relief: high foveation only, restored when it ends. The eye buffers keep their size:
	# a live resize leaks GLES3 targets on Quest.
	var display = Display.new()
	display.foveation_level = 1; display.render_scale = 1.1
	display.set_scene_relief(true)
	setting(display.scene_relief and display.foveation_level == 1 and display.render_scale == 1.1, "Relief keeps the user's own foveation and scale")
	setting(display.wanted_foveation() == 3, "Relief uses high foveation without a platform plugin")
	setting(not display.has_method("request_layer_relief") and not ("relief_max_scale" in display), "Nothing resizes the eye buffers at runtime")
	display.set_scene_relief(false)
	setting(not display.scene_relief and display.wanted_foveation() == 1, "Leaving the scene restores the saved level")
	var headset := Headset.new()
	headset.space_pro = true
	var space := Display.new()
	space.configure_headset(headset)
	var saved := ConfigFile.new()
	setting(space.interpolation_refresh_rate(PICO, Quality.load_refresh_cap(saved, false, PICO, true)) == 72.0, "Space Pro defaults to power saving")
	saved.set_value("video", "refresh_cap", 90)
	var restarted := ConfigFile.new()
	restarted.parse(saved.encode_to_text())
	setting(space.interpolation_refresh_rate(PICO, Quality.load_refresh_cap(restarted, false, PICO, true)) == 90.0, "Space Pro honors a saved 90 Hz limit after reload")
	setting(space.interpolation_refresh_rate([72.0], 90) == 72.0, "Missing Space Pro mode falls back to 72 Hz")
	setting(space.interpolation_refresh_rate([], 90) == 0.0, "No rates available")
	setting(space.interpolation_refresh_rate([72.0, 89.98, 120.0], 120) == 89.98, "Use the listed mode up to 90 Hz even with a higher cap")
	space.set_scene_relief(true)
	setting(space.scene_foveation and space.scene_relief and space.wanted_foveation() == 3, "Space Pro also defaults to high foveation in eligible scenes")
	space.scene_foveation = false
	setting(not space.scene_relief and space.wanted_foveation() == 0 and space.dynamic_resolution, "Off drops scene foveation immediately and leaves dynamic resolution on")
	space.scene_foveation = true
	setting(space.wanted_foveation() == 3, "On restores the active scene request immediately")
	space.scene_foveation = false
	space.set_foveation(1)
	space.set_scene_relief(false); space.set_scene_relief(true)
	setting(space.wanted_foveation() == 1, "Off preserves the explicit baseline across scene changes")
	space.debug_relief_foveation = 3
	space.set_scene_relief(true)
	setting(space.wanted_foveation() == 3, "A debug comparison can still request high foveation")
	space.debug_relief_foveation = -1
	space.set_scene_relief(true)
	setting(space.wanted_foveation() == 1, "Ending a debug comparison returns to the saved choice")
	space.set_scene_relief(false)
	space.scene_foveation = true
	setting(space.wanted_foveation() == 1, "On outside an eligible scene does not force foveation")
	headset.space_pro = false
	for platform in [headset, RefCounted.new()]:
		display.configure_headset(platform)
		for cap in [72, 90, 120]:
			setting(display.interpolation_refresh_rate(QUEST3, cap) == 72.0 and display.interpolation_refresh_rate(PICO, cap) == 72.0,
				"Quest and other PICO headsets keep 72 Hz for interpolation")
		display.set_scene_relief(true)
		setting(display.wanted_foveation() == 3, "Other headsets and older plugins keep high scene foveation")
		display.scene_foveation = false
		setting(display.wanted_foveation() == 1 and not display.capabilities().scene_foveation, "All headsets respect Off and report it")
		display.set_scene_relief(false)
		display.scene_foveation = true
	# CPU/GPU levels: a seek's brief non-playing state must not drop sustained-high.
	display.request_performance_demand(true, 1000)
	setting(display.performance_demand, "Playback raises the levels at once")
	display.request_performance_demand(false, 2000)
	display.request_performance_demand(false, 2300)
	setting(display.performance_demand, "A seek reopen keeps the levels high")
	display.request_performance_demand(true, 2400)
	display.request_performance_demand(false, 4000)
	display.request_performance_demand(false, 4000 + Display.PERFORMANCE_SETTLE_MS - 1)
	setting(display.performance_demand, "Playing again restarts the settle time")
	display.request_performance_demand(false, 4000 + Display.PERFORMANCE_SETTLE_MS)
	setting(not display.performance_demand, "A lasting stop drops to sustained-low")
	display.request_performance_demand(false, 9000)
	setting(not display.performance_demand, "Low demand stays low")
	# PICO keeps its clocks while frames are missed: two short seconds raise the level a step.
	display.climb_enabled = true
	var clock := [10000000]
	var run := func(seconds: float, fps: float, steady: bool = true) -> void:
		for frame in int(seconds * fps):
			clock[0] += int(1000000.0 / fps)
			display.note_frame(clock[0], 72.0, steady)
	run.call(5.0, 72.0)
	setting(display.wanted_level() == "sustained_low", "Full frame rate never climbs")
	run.call(2.5, 50.0)
	setting(display.wanted_level() == "sustained_high", "Two short seconds climb one step")
	run.call(2.5, 50.0)
	setting(display.wanted_level() == "boost", "Still short: boost")
	run.call(5.0, 50.0)
	setting(display.wanted_level() == "boost", "Boost is the top")
	display.set_performance_demand(true)
	setting(display.wanted_level() == "sustained_high", "A demand change starts again from its own level")
	for i in 6: run.call(.6, 50.0); run.call(.6, 50.0, false)
	setting(display.wanted_level() == "sustained_high", "Compiles and unfocused frames are not counted")
	clock[0] += 3000000
	run.call(2.5, 50.0)
	setting(display.wanted_level() == "boost", "Short under demand climbs to boost")
	display.set_performance_demand(false)
	display.climb_enabled = false
	run.call(5.0, 30.0)
	setting(display.wanted_level() == "sustained_low" and display.render_fraction() < 1.0, "Non-PICO headsets scale by default without raising clocks")
	display.dynamic_resolution = false
	setting(display.render_fraction() == 1.0, "Switching off restores the full region immediately")
	run.call(5.0, 30.0)
	setting(display.render_fraction() == 1.0, "Non-PICO headsets respect Off")
	display.dynamic_resolution = true
	run.call(1.5, 30.0)
	setting(display.render_fraction() == 1.0, "Switching back on waits for fresh slow frames")
	run.call(1.0, 30.0)
	setting(is_equal_approx(display.render_fraction(), .9), "Two new slow seconds lower the region one step")
	display.set_scale_allowed(false)
	run.call(5.0, 30.0)
	setting(display.render_fraction() == 1.0, "Eye-buffer media stays full size on non-PICO headsets too")
	# HTC VIVE Wave: sustained-low left menus at 5-15 fps (issue 23); never below sustained-high.
	setting(Display.wave_runtime("VIVE WAVE", "WAVE:EYA") and Display.wave_runtime("", "wave:xyz"), "VIVE Wave is recognised by runtime or system name")
	setting(not Display.wave_runtime("Oculus", "Oculus Quest3") and not Display.wave_runtime("PICO", "PICO 4"), "Other runtimes are not Wave")
	var browser_layer := preload("res://scripts/web_browser_layer.gd")
	setting(browser_layer.upside_down_runtime("VIVE WAVE", "WAVE:EYA", false), "Wave pages leave the unflippable layer for the eye buffer")
	setting(not browser_layer.upside_down_runtime("VIVE WAVE", "WAVE:EYA", true), "Wave keeps its layers once it can flip them")
	setting(not browser_layer.upside_down_runtime("Oculus", "Oculus Quest3", true) and not browser_layer.upside_down_runtime("PICO", "PICO 4", false)
		and not browser_layer.upside_down_runtime("Lenovo VR700", "Lenovo VR700", false), "Quest, PICO and VR700 browser layers stay as they were")
	setting(not browser_layer.unflippable(), "No running session, no change")
	var vive := Display.new(); vive.wave = true
	setting(vive.wanted_level() == "sustained_high", "Wave without demand asks for sustained-high")
	vive.set_performance_demand(true); vive.set_performance_demand(false)
	setting(vive.wanted_level() == "sustained_high", "Dropping the demand keeps Wave at sustained-high")
	# YVR raised nothing under sustained-low: the same floor, and the same climb.
	var yvr := Display.new(); yvr.yvr = true; yvr.climb_enabled = true
	setting(yvr.wanted_level() == "sustained_high", "YVR without demand asks for sustained-high")
	var yvr_at := [10000000]
	for frame in 125:
		yvr_at[0] += 20000
		yvr.note_frame(yvr_at[0], 72.0, true)
	setting(yvr.wanted_level() == "boost" and yvr.render_fraction() == 1.0, "Missed frames raise YVR to boost before any scaling")
	# QIYU: plain levels, the climb, and a runtime that says 90 Hz over a 72 Hz picture.
	var qiyu_controller := preload("res://scripts/qiyu_controller.gd")
	var was_runtime: bool = qiyu_controller.runtime
	qiyu_controller.runtime = true
	var qiyu := Display.new(); qiyu.qiyu = true; qiyu.climb_enabled = true
	setting(qiyu.wanted_level() == "sustained_low", "QIYU without demand keeps the plain level")
	qiyu.set_performance_demand(true)
	var qiyu_at := [10000000]
	var qiyu_run := func(seconds: float, fps: float, refresh: float) -> void:
		for frame in int(seconds * fps):
			qiyu_at[0] += int(1000000.0 / fps)
			qiyu.note_frame(qiyu_at[0], refresh, true)
	qiyu_run.call(6.0, 72.0, 72.0)
	qiyu_run.call(6.0, 72.0, 90.0)
	setting(qiyu.wanted_level() == "sustained_high", "A steady 72 fps never climbs on QIYU, even reported as 90 Hz")
	qiyu_at[0] += 3000000 # A gap starts the one-second windows afresh.
	qiyu_run.call(1.1, 35.0, 72.0)
	qiyu_run.call(2.2, 72.0, 72.0)
	setting(qiyu.wanted_level() == "sustained_high", "One short second does not climb")
	qiyu_run.call(2.5, 35.0, 72.0)
	setting(qiyu.wanted_level() == "boost", "Missed frames in a row raise QIYU to boost")
	qiyu_run.call(12.0, 35.0, 72.0)
	setting(qiyu.wanted_level() == "boost" and qiyu.render_fraction() == 1.0, "Still short at boost: QIYU never renders smaller")
	qiyu.set_performance_demand(false)
	setting(qiyu.wanted_level() == "sustained_low", "Boost ends with the demand")
	qiyu_controller.runtime = was_runtime
	var capture := preload("res://scripts/menu_composition.gd")
	setting(capture.capture_scale(true) == capture.LOW_END_SCALE and capture.DENSITY * capture.LOW_END_SCALE >= 908.0 * 1.2 and capture.capture_scale(false) == 1.0,
		"Low-end headsets capture their menus clearly denser than their display")
	# At boost and still short, the eye buffer renders smaller: a step per two short seconds.
	var scaler := Display.new(); scaler.climb_enabled = true
	var at := [10000000]
	# A GPU-bound scene: each step down brings frames, as on the headsets that need it.
	var go := func(seconds: float, fps: float) -> void:
		var until: int = at[0] + int(seconds * 1000000.0)
		while at[0] < until:
			at[0] += int(1000000.0 / minf(fps * (1.0 + (1.0 - scaler.render_fraction()) * .7), 72.0))
			scaler.note_frame(at[0], 72.0, true)
	go.call(4.5, 50.0)
	setting(scaler.wanted_level() == "boost" and scaler.render_fraction() == 1.0, "Clocks climb before the scale drops")
	go.call(2.5, 50.0)
	setting(is_equal_approx(scaler.render_fraction(), .9), "Short at boost lowers the scale a step")
	go.call(12.0, 50.0)
	setting(is_equal_approx(scaler.render_fraction(), .7), "The scale stops at its floor")
	go.call(9.0, 72.0)
	setting(is_equal_approx(scaler.render_fraction(), .7), "The scale holds before trying higher")
	go.call(2.0, 72.0)
	setting(is_equal_approx(scaler.render_fraction(), .8), "After the hold at full rate it tries a step up")
	go.call(2.5, 50.0)
	setting(is_equal_approx(scaler.render_fraction(), .7) and scaler._scale_hold == Display.SCALE_HOLD_USEC * 2, "Falling short right after a raise doubles the hold")
	go.call(15.0, 72.0)
	setting(is_equal_approx(scaler.render_fraction(), .7), "The doubled hold keeps the scale")
	go.call(6.0, 72.0)
	setting(is_equal_approx(scaler.render_fraction(), .8), "The doubled hold ends with a step up")
	go.call(2.5, 50.0)
	setting(scaler._scale_hold == Display.SCALE_HOLD_USEC * 4, "A second failed try doubles again")
	scaler.set_menu_layers(true)
	setting(scaler._scale_hold == Display.SCALE_HOLD_USEC, "Opening the menus starts the hold short again")
	go.call(11.0, 72.0)
	setting(is_equal_approx(scaler.render_fraction(), .8), "and the next try comes after the short hold")
	scaler.set_scale_allowed(false)
	setting(scaler.render_fraction() == 1.0, "A video in the eye buffer restores full size")
	go.call(5.0, 50.0)
	setting(scaler.render_fraction() == 1.0, "and keeps it while short")
	scaler.set_scale_allowed(true)
	scaler.set_scene_key("beach"); scaler.set_scene_key("cinema")
	setting(scaler.render_fraction() == 1.0 and scaler._scale_hold == Display.SCALE_HOLD_USEC, "Another scene starts at full size")
	scaler.set_render_fraction(.75)
	setting(is_equal_approx(scaler.render_fraction(), .75), "The debug fraction wins")
	scaler.set_render_fraction(-1.0)
	setting(scaler.render_fraction() == 1.0, "A negative debug fraction returns to the policy")
	# QIYU sharp display hands SXR the whole swapchain image: a smaller region warped with the head.
	QiyuController.sharp = true
	go.call(8.0, 50.0)
	setting(scaler.render_fraction() == 1.0, "QIYU sharp display never lowers the scene scale")
	setting(not scaler.capabilities().dynamic_resolution, "and diagnostics report it off")
	QiyuController.sharp = false
	for flag in ["runtime", "vr700"]:
		QiyuController.runtime = flag == "runtime"; QiyuController.vr700 = flag == "vr700"
		go.call(8.0, 50.0)
		setting(scaler.render_fraction() == 1.0, "QIYU %s never lowers the scene scale without sharp display either" % flag)
	QiyuController.runtime = false; QiyuController.vr700 = false
	go.call(2.5, 50.0)
	setting(is_equal_approx(scaler.render_fraction(), .9), "Other headsets still lower it")
	scaler.set_scene_key("sharp-done")
	# Space Pro G8PZNGBV: 113 region steps in one log, most right after a press. Frames missed over a
	# menu that was just worked must not make the picture smaller, on any headset.
	for climbs in [false, true]:
		var name := "PICO" if climbs else "Quest"
		var worked := Display.new(); worked.climb_enabled = climbs
		var now := [10000000]
		var play := func(seconds: float, fps: float, press_every: float = 0.0) -> void:
			var since := press_every
			for frame in int(seconds * fps):
				now[0] += int(1000000.0 / fps); since += 1.0 / fps
				if press_every > 0.0 and since >= press_every: since = 0.0; worked.note_menu_input(now[0])
				worked.note_frame(now[0], 72.0, true)
		play.call(20.0, 50.0, 1.0)
		setting(worked.render_fraction() == 1.0, name + ": pressing menus every second never lowers the resolution")
		setting(worked.wanted_level() == ("boost" if climbs else "sustained_low"), name + ": the clock climb is unchanged by menu presses")
		worked.note_menu_input(now[0])
		play.call(2.5, 50.0)
		setting(worked.render_fraction() == 1.0, name + ": nor do the seconds right after the last press")
		play.call(4.0, 50.0)
		setting(is_equal_approx(worked.render_fraction(), .9), name + ": still short once the menu is left alone lowers it a step")
		worked.note_menu_input(now[0])
		play.call(2.5, 50.0)
		setting(is_equal_approx(worked.render_fraction(), .9), name + ": a press holds the next step down")
		play.call(20.0, 72.0, 1.0)
		setting(worked.render_fraction() == 1.0, name + ": menu presses do not hold back the way up")
		play.call(1.2, 72.0)
		worked.note_menu_input(now[0])
		play.call(1.5, 40.0); play.call(30.0, 72.0)
		setting(worked.render_fraction() == 1.0, name + ": one hitch after a press leaves the size alone")
	# A flat film short on the CPU (Quest 2, dense comments): a smaller picture brings nothing and softens the text.
	var flat := Display.new(); var beat := [10000000]
	var film := func(seconds: float, fps: float) -> Array:
		var until: int = beat[0] + int(seconds * 1000000.0); var small := 0; var frames := 0
		while beat[0] < until:
			beat[0] += int(1000000.0 / fps); flat.note_frame(beat[0], 72.0, true)
			frames += 1; small += int(flat.render_fraction() < 1.0)
		return [float(small) / frames, flat.render_fraction()]
	flat.set_scene_key("dark")
	var tried: Array = film.call(20.0, 61.0)
	setting(tried[0] > 0.0 and tried[1] == 1.0, "No frames gained: the full size comes back")
	flat.set_scale_allowed(false); flat.set_menu_layers(true); film.call(3.0, 61.0)
	flat.set_scale_allowed(true); flat.set_menu_layers(false)
	setting(film.call(30.0, 63.0) == [0.0, 1.0], "Opening and closing the bar does not start another try")
	setting(film.call(600.0, 61.0)[0] < .08, "Later tries stay rare")
	film.call(30.0, 72.0)
	tried = film.call(5.0, 45.0)
	setting(tried[1] < 1.0, "A clearly heavier load is tried at once")
	film.call(15.0, 45.0)
	flat.set_scene_key("beach")
	setting(film.call(4.0, 61.0)[1] < 1.0, "So is another scene")
	# Space Pro the film and controls are on layers. The user can keep
	# the scenery at full size without losing the clock boost.
	space.climb_enabled = true
	space.render_scale = 1.1
	space.set_video_layer(true)
	space.set_menu_layers(true)
	var tick := 10000000
	for hz in [72, 90]:
		space.set_scene_key("cabin" if hz == 72 else "beach")
		space.set_performance_demand(hz == 90)
		setting(space.dynamic_resolution and space.scale_allowed, "Space Pro also defaults to dynamic resolution")
		for frame in 900:
			tick += int(1000000.0 / (50.0 * (1.0 + (1.0 - space.render_fraction()) * .7)))
			space.set_scale_allowed(true)
			space.note_frame(tick, hz, true)
		setting(space.wanted_level() == "boost" and is_equal_approx(space.render_fraction(), .7) and space.render_scale == 1.1,
			"Space Pro can lower scene resolution after boost at %d Hz" % hz)
		space.dynamic_resolution = false
		setting(space.render_fraction() == 1.0 and not space.capabilities().dynamic_resolution, "Off restores and reports full size on Space Pro")
		space.set_menu_layers(false)
		space.set_scale_allowed(false)
		space.set_scale_allowed(true)
		space.set_performance_demand(hz != 90)
		for frame in 600:
			tick += 15625 # 64 fps
			space.note_frame(tick, hz, true)
		setting(space.wanted_level() == "boost" and space.render_fraction() == 1.0, "Off survives media changes and still permits boost")
		space.dynamic_resolution = true
	space.set_render_fraction(.75)
	setting(space.render_fraction() == .75, "An explicit debug comparison still works on Space Pro")
	space.set_render_fraction(-1.0)
	setting(space.render_fraction() == 1.0, "The full region returns after a debug comparison")
	go.call(4.5, 50.0)
	setting(scaler.render_fraction() < 1.0, "Other PICO devices still scale after a scene change")
	headset.space_pro = true
	scaler.configure_headset(headset)
	setting(scaler.render_fraction() < 1.0, "Identifying Space Pro does not override the resolution switch")
	# 120 Hz the headset cannot fill: 5 slow seconds in a row put the file on the slower rates.
	setting(Display.refresh_slow(72.0, 120.0) and Display.refresh_slow(95.0, 120.0), "Below 80% of 120 Hz is slow")
	setting(not Display.refresh_slow(108.0, 120.0), "Small misses keep 120 Hz")
	setting(not Display.refresh_slow(40.0, 90.0) and not Display.refresh_slow(40.0, 72.0), "90 Hz and below are never demoted")
	var bar = load("res://scripts/mpv_video_display.gd").new()
	bar.local_uri = "file:///b.mp4"; bar.requested_play = true; bar.media.state = "playing"
	for second in 5: bar.check_refresh_load(120.0, true, 1000 * (second + 1), 90.0)
	for second in 2: bar.check_refresh_load(120.0, false, 6000 + 1000 * second, 90.0)
	setting(not bar.refresh_overloaded, "A control bar that hides after its idle time does not demote the file, nor the second the counter lags")
	bar.check_refresh_load(120.0, false, 8000, 110.0)
	for second in 9: bar.check_refresh_load(120.0, true, 9000 + 1000 * second, 90.0)
	setting(not bar.refresh_overloaded, "Nine slow seconds in a menu are not enough")
	bar.check_refresh_load(120.0, true, 18000, 90.0)
	setting(bar.refresh_overloaded, "Ten slow seconds in a menu demote the file too")
	bar.free()
	var video = load("res://scripts/mpv_video_display.gd").new()
	video.local_uri = "file:///a.mp4"; video.requested_play = true; video.media.state = "playing"
	for second in 4: video.check_refresh_load(120.0, false, 1000 * (second + 1), 60.0)
	setting(not video.refresh_overloaded, "Four slow seconds are not enough")
	video.check_refresh_load(120.0, false, 5000, 119.0)
	for second in 4: video.check_refresh_load(120.0, false, 6000 + 1000 * second, 60.0)
	setting(not video.refresh_overloaded, "A good second restarts the count")
	video.check_refresh_load(120.0, false, 10000, 60.0)
	video.check_refresh_load(120.0, false, 10500, 60.0)
	setting(video.refresh_overloaded, "Five slow seconds in a row demote the file")
	video.check_refresh_load(72.0, false, 12000, 72.0)
	setting(video.refresh_overloaded, "The decision stays for the file")
	video.picture_quality = not video.picture_quality
	video.check_refresh_load(72.0, false, 13000, 72.0)
	setting(not video.refresh_overloaded, "Changing picture quality mode tries the fast panel again")
	video.media.state = "paused"
	for second in 8: video.check_refresh_load(120.0, false, 14000 + 1000 * second, 20.0)
	setting(not video.refresh_overloaded, "A paused file is not judged")
	video.free()
	if display is Node: display.free()
	print("Refresh policy: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: print("FAIL: " + failure)
	quit(1 if failures.size() else 0)
func expect(fps: float, rates: Array, cap: float, wanted: float, message: String) -> void:
	checks += 1
	var rate := Display.video_refresh_rate(fps, rates, cap)
	if not is_equal_approx(rate, wanted): failures.append("%s (got %s)" % [message, rate])
func setting(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)
