extends SceneTree
## Video 3D strength rescale (100% = the former 50%): saved values keep their parallax, once;
## and the player bar's video 2D-to-3D view choice.
const DepthStrength := preload("res://scripts/depth_strength.gd")
var checks := 0
var failures: Array[String] = []

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok: failures.append(what)

func _initialize() -> void:
	var saved := ConfigFile.new()
	saved.set_value("video", "depth_strength", 0.23)
	saved.set_value("photo", "depth_strength", 1.5)
	check(DepthStrength.migrate_video_scale(saved), "Old-scale video strength is migrated")
	check(is_equal_approx(float(saved.get_value("video", "depth_strength")), 0.46), "Old 23% becomes new 46% (same parallax)")
	check(is_equal_approx(float(saved.get_value("photo", "depth_strength")), 1.5), "Photo strength is untouched")
	check(not DepthStrength.migrate_video_scale(saved) and is_equal_approx(float(saved.get_value("video", "depth_strength")), 0.46),
		"Migration runs only once")
	var strong := ConfigFile.new()
	strong.set_value("video", "depth_strength", 0.8)
	DepthStrength.migrate_video_scale(strong)
	check(is_equal_approx(float(strong.get_value("video", "depth_strength")), 1.0), "Old values above 50% stop at the new 100%")
	var fresh := ConfigFile.new()
	check(DepthStrength.migrate_video_scale(fresh) and not fresh.has_section_key("video", "depth_strength")
		and is_equal_approx(DepthStrength.load_preference(fresh, false), 0.5), "A new install starts at the new 50%")
	var boosted := ConfigFile.new()
	boosted.set_value("video", "depth_strength_scale", 2)
	boosted.set_value("video", "depth_strength", 1.8)
	boosted.set_value("photo", "depth_strength", 1.5)
	check(not DepthStrength.migrate_video_scale(boosted) and is_equal_approx(DepthStrength.load_preference(boosted, false), 1.8), "Boosted video strength survives restart without another migration")
	check(is_equal_approx(DepthStrength.load_preference(boosted, true), 1.5), "Photo preference remains independent of video boost")
	boosted.set_value("video", "depth_strength", 5.0)
	check(DepthStrength.load_preference(boosted, false) == 2.5, "Video preference clamps at 250%")
	# The player bar's Settings page offers the same global video choice, edge stretching by default.
	var menu: Node = load("res://scripts/player_menu.gd").new()
	menu._state = {"has_video": true}
	var choice: Dictionary = menu._setting_choices("depth_render")
	check("depth_render" in menu.OPERATIONS[1] and choice.get("key", "") == "depth_render" and choice.get("value", "") == "stretch"
		and choice.choices.map(func(o): return o.value) == ["fill", "stretch"], "Player settings offer the video 2D-to-3D view")
	check("depth_text_protection" not in menu.OPERATIONS[1] and menu._setting_choices("depth_text_protection").is_empty(), "Release hides 3D text protection")
	menu._state["depth_text_protection"] = true
	check(menu._setting_choices("depth_text_protection").is_empty(), "Legacy enabled preference cannot expose the release-held feature")
	# 4K full resolution: only for a source the 2560-wide eye makes smaller.
	menu._state = {"has_video": true, "media_format": {"width": 1920, "height": 1080}}
	check(menu._setting_choices("depth_full_size").is_empty() and not menu._enabled("depth_full_size"), "A 1080p video has no 4K full resolution row")
	menu._state = {"has_video": true, "media_format": {"width": 3840, "height": 2160}, "depth_full_size": true}
	var full_size: Dictionary = menu._setting_choices("depth_full_size")
	check("depth_full_size" in menu.DEPTH_GROUP_SETTINGS and menu._enabled("depth_full_size") and full_size.get("value", false) == true
		and menu._caption_text("depth_full_size") == "On", "A 4K video offers 4K full resolution, showing the saved choice")
	menu._state = {"has_video": true, "media_format": "bad"}
	check(menu._setting_choices("depth_full_size").is_empty(), "An unreadable size offers nothing")
	# Where the depth model runs: the same choice as the library's, showing what main.gd resolved.
	const DepthBackend := preload("res://scripts/depth_backend.gd")
	menu._state = {"has_video": true, "depth_backend": "cpu"}
	var backend: Dictionary = menu._setting_choices("depth_backend")
	check("depth_backend" in menu.DEPTH_GROUP_SETTINGS and "depth_backend" in menu.OPERATIONS[1] and menu._enabled("depth_backend")
		and backend.get("value", "") == "cpu" and backend.choices.map(func(o): return o.value) == ["gpu", "cpu"]
		and menu._caption_text("depth_backend") == DepthBackend.CPU_LABEL, "Player settings offer where the depth model runs")
	# Which model it is (depth_model.gd): the project's own until ZipDepth is chosen.
	const DepthModel := preload("res://scripts/depth_model.gd")
	var model: Dictionary = menu._setting_choices("depth_model")
	check("depth_model" in menu.DEPTH_GROUP_SETTINGS and "depth_model" in menu.OPERATIONS[1] and menu._enabled("depth_model")
		and model.get("value", "") == "thru3d" and model.choices.map(func(o): return o.value) == ["thru3d", "zipdepth"]
		and menu._caption_text("depth_model") == "Thru3D", "Player settings offer the depth models, the project's own first")
	var model_file := ConfigFile.new()
	check(DepthModel.load_value(model_file) == DepthModel.OWN and DepthModel.normalize(3) == DepthModel.OWN, "Nobody who chose nothing is left on the old model")
	model_file.set_value("video", DepthModel.KEY, DepthModel.ZIP)
	check(DepthModel.load_value(model_file) == DepthModel.ZIP, "ZipDepth stays once chosen")
	# How the maps are held from frame to frame (depth_steady.gd): only where main.gd offers it, and only with the own model.
	const DepthSteady := preload("res://scripts/depth_steady.gd")
	check(menu._setting_choices(DepthSteady.KEY).is_empty() and not menu._enabled(DepthSteady.KEY) and DepthSteady.KEY not in menu._depth_operations(),
		"No choice of the depth stability where none is offered (release builds, the PC)")
	menu._state[DepthSteady.KEY] = true
	var steady: Dictionary = menu._setting_choices(DepthSteady.KEY)
	check(DepthSteady.KEY in menu._depth_operations() and menu._enabled(DepthSteady.KEY) and steady.get("value") == true
		and steady.choices.map(func(o): return o.value) == [true, false] and menu._caption_text(DepthSteady.KEY) == "New", "A test build offers the new and the old depth stability")
	menu._state["depth_model"] = "zipdepth"
	check(DepthSteady.KEY not in menu._depth_operations() and menu._setting_choices(DepthSteady.KEY).is_empty(), "ZipDepth has no such choice")
	menu._state.erase("depth_model")
	check(menu.OPERATIONS[1].size() == menu.HEADINGS.size(), "Every setting has its heading")
	var backend_file := ConfigFile.new()
	check(DepthBackend.load_value(backend_file, false) == "cpu" and DepthBackend.load_value(backend_file, true) == "gpu",
		"Without a saved choice the model runs on the CPU; only the headset that keeps the GPU by default starts there")
	backend_file.set_value("video", DepthBackend.KEY, "gpu")
	check(DepthBackend.load_value(backend_file, false) == "gpu" and DepthBackend.normalize("npu", true) == "gpu" and DepthBackend.normalize(1, false) == "cpu",
		"A saved choice wins on any headset; anything else falls back to the headset's default")
	# Where the matting model of AI portrait passthrough runs: the same rule, stored with the Alpha settings.
	const MatteBackend := preload("res://scripts/matte_backend.gd")
	var matte_file := ConfigFile.new()
	check(MatteBackend.load_value(matte_file, true) == "cpu" and MatteBackend.load_value(matte_file, false) == "gpu",
		"Without a saved choice an XR2 Gen 1 class GPU leaves matting to the CPU, any other keeps it on the GPU")
	matte_file.set_value("alpha", MatteBackend.KEY, "gpu")
	check(MatteBackend.load_value(matte_file, true) == "gpu" and MatteBackend.normalize("npu", false) == "gpu" and MatteBackend.normalize(1, true) == "cpu",
		"A saved matting choice wins on any chip; anything else falls back to the chip's default")
	check(MatteBackend.choice("cpu").value == "cpu" and MatteBackend.choice("gpu").choices.map(func(o): return o.label) == ["GPU", "CPU"],
		"The matting choice offers GPU and CPU")
	# Which matting model: the standard one unless the new one was saved.
	const MatteModel := preload("res://scripts/matte_model.gd")
	check(MatteModel.load_value(matte_file) == "lite" and MatteModel.normalize("quality") == "lite" and MatteModel.normalize(1) == "lite"
		and MatteModel.normalize("fast") == "fast", "Without a saved choice, or with anything else saved, matting uses the new model")
	matte_file.set_value("alpha", MatteModel.KEY, "fast")
	check(MatteModel.load_value(matte_file) == "fast" and MatteModel.choice("fast").value == "fast"
		and MatteModel.choice("lite").choices.map(func(o): return o.value) == ["fast", "lite"], "A saved standard model is kept and offered beside the new one")
	# The first use of a model compiles it: the status line says so instead of the plain wait.
	menu._state = {"has_video": true, "depth_requested": true, "depth_enabled": false, "model_cold": true}
	menu.section = 0
	check(menu._status_text() == menu.I18n.t("First use: preparing the model"), "A first 2D to 3D start names the first-use wait")
	menu._state["model_cold"] = false
	check(menu._status_text() == menu.I18n.t("Preparing 3D"), "Later starts keep the plain wait")
	menu._state = {"has_video": true, "alpha_requested": true, "alpha_enabled": false, "model_cold": true}
	check(menu._status_text() == menu.I18n.t("First use: preparing the model"), "A first Alpha start names the first-use wait")
	menu._state = {"has_video": false}
	check(menu._setting_choices("depth_render").is_empty(), "Without a video the choice is not offered")
	menu.free()
	print("Depth strength scale checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
