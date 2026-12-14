extends SceneTree
const Surface := preload("res://scripts/web_browser_surface.gd")
const Layer := preload("res://scripts/web_browser_layer.gd")
const BrowserWindow := preload("res://scripts/web_browser_window.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok and failures.size() < 20: failures.append(message)

func _initialize() -> void:
	var full := Rect2(0, 0, 1, 1)
	for target in ["pico", "quest"]:
		var older := Surface.effect_edge_limit(true, true, target)
		var newer := Surface.effect_edge_limit(false, true, target)
		check(older == 1536 and newer == 1920, target + " web 3D edge limits")
		check(Surface.effect_edge_limit(true, false, target) == 1024 and Surface.effect_edge_limit(false, false, target) == 1536,
			target + " matte alone retains its pixel budget")
		check(Layer.pair_pixels(Vector2i(1440, 900), full, older) == Vector2i(2880, 900), "Low clarity keeps the full page without enlarging")
		check(Layer.pair_pixels(Vector2i(1920, 1080), full, older) == Vector2i(3072, 864), "Older tier 16:9 pair")
		check(Layer.pair_pixels(Vector2i(1080, 1920), full, older) == Vector2i(1728, 1536), "Older tier 9:16 pair")
		check(Layer.pair_pixels(Vector2i(2400, 1500), full, newer) == Vector2i(3840, 1200), "Newer tier default page")
		check(Layer.pair_pixels(Vector2i(1500, 2400), full, newer) == Vector2i(2400, 1920), "Newer tier portrait page")
		check(Layer.pair_pixels(Vector2i(2400, 1500), Rect2(0.1, 0.1, 0.8, 0.72), newer) == Vector2i(3840, 1080), "Full HD focus crop")
		check(Layer.pair_pixels(Vector2i(1920, 1080), Rect2(0.25, 0.25, 0.5, 0.5), older) == Vector2i(1920, 540), "Crop before resize")
	check(Surface.effect_edge_limit(true, true, "openxr") == 1024 and Surface.effect_edge_limit(false, true, "openxr") == 1536,
		"Generic OpenXR retains its web 3D limits")
	check(Layer.pair_pixels(Vector2i(256, 256), Rect2(0, 0, 0.04, 0.04), 1920) == Vector2i(32, 16), "Minimum producer size")
	check(Layer.pair_pixels(Vector2i(4096, 4096), full, 4096) == Vector2i(3840, 1920), "Maximum stereo surface")
	check(Surface.logical_for(Vector2(1.44, 0.90)) == Vector2i(1440, 900), "Default CSS viewport is exactly 1440x900")
	check(Surface.pixels_for(Vector2(1.44, 0.90), false) == Surface.PIXELS, "Default normal Surface matches Gecko runtime screen override")
	check(Surface.pixels_for(Vector2(1.44, 0.90), true) == Surface.LOW_END_PIXELS, "Default low-end Surface matches Gecko runtime screen override")
	check(Surface.logical_for(Vector2(2.0, 0.9)).x > 1440, "Widening still reflows the page")
	check(Surface.logical_for(Vector2(1.44, 1.8)).x < 1440, "Making the page tall still reflows it")
	check(Surface.logical_for(Vector2(2.88, 1.8)) == Vector2i(1440, 900), "Uniform physical enlargement keeps the same layout")
	var portrait := Surface.logical_for(Vector2(1.44, 2.56))
	check(portrait.y > portrait.x and absf(float(portrait.x) / portrait.y - 9.0 / 16.0) < 0.005, "A 9:16 window gets a real portrait CSS viewport without landscape clamping")
	check(BrowserWindow.clamp_page_size(Vector2(1.44, 2.56)).is_equal_approx(Vector2(1.44, 2.56)), "Restoring a portrait window preserves its height")
	check(Surface.logical_for(Vector2(0.01, 100)) == Vector2i(720, 1800), "Extreme narrow geometry retains a usable 720-pixel short edge")
	var restored := BrowserWindow.clamp_page_size(Vector2(1.44, 1.8))
	check(restored.is_equal_approx(Vector2(1.44, 1.8)), "A tall window is restored without flattening it or changing width")
	check(Surface.logical_for(Vector2(100, 0.01)).y >= 720, "Invalid old flat geometry cannot shrink below the minimum height")
	restored = BrowserWindow.clamp_page_size(Vector2(2.88, 0.45))
	check(Surface.logical_for(restored).y == 720 and is_equal_approx(restored.x, 2.88), "Old flat window regains enough height while keeping its width")
	check(restored.is_equal_approx(BrowserWindow.clamp_page_size(restored)), "Restoring bounded dimensions twice does not drift")
	check(Surface.logical_for(Vector2(2.5, 1.0)) == Vector2i(1800, 720), "Widest permitted layout retains 720 CSS pixels within the area budget")
	for w in range(144, 289, 3):
		for h in range(45, 361, 3):
			var size := BrowserWindow.clamp_page_size(Vector2(w, h) / 100.0)
			var logical := Surface.logical_for(size)
			var normal := Surface.pixels_for(size, false)
			var low := Surface.pixels_for(size, true)
			# Integer app units, as used by Gecko, avoid hiding density-rounding bugs.
			check(normal * 36 == logical * 60 and low * 45 == logical * 60, "Both tiers use identical CSS geometry at " + str(size))
			check(logical.x >= 720, "All permitted shapes retain a usable CSS width including portrait")
			check(logical.y >= 720, "All permitted shapes retain the minimum desktop height")
			check(normal.x * normal.y <= 2560 * 1600 and low.x * low.y <= 1920 * 1200, "Both pixel budgets remain bounded")
			check(maxi(normal.x, normal.y) <= 4096 and maxi(low.x, low.y) <= 2560, "Existing Surface edge limits remain bounded")
			check(mini(normal.x, normal.y) >= 256 and mini(low.x, low.y) >= 256, "Native attachment accepts extreme aspect ratios")
			check(absf(float(logical.x) / logical.y - size.x / size.y) < 0.035, "Quantization preserves resized aspect ratio")
	print("Browser viewport: %d checks, %d failures" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
