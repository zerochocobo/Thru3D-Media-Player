extends SceneTree
## The launch warm-up compiles the matting model for the GPU unless it knows the model runs on the CPU: every
## setting a preparation depends on must reach the plugin before the warm-up is asked for (main.gd). Set after
## it, PICO 4, Neo3 and the like spent their first launch compiling a model they never run.
const Main := preload("res://scripts/main.gd")
const Backend := preload("res://scripts/matte_backend.gd")
const Depth := preload("res://scripts/depth_backend.gd")
var checks := 0
var failures: Array[String] = []

class Plugin extends RefCounted:
	var space_pro := false
	var calls: Array = []
	func depth_gpu_default() -> bool: return space_pro
	func set_rvm_model(value: String) -> bool: calls.append(["model", value]); return true
	func set_rvm_fp32(value: bool) -> void: calls.append(["fp32", value])
	func set_depth_backend(cpu: bool) -> void: calls.append(["depth_cpu", cpu])
	func set_depth_model(own: bool) -> void: calls.append(["depth_own", own])
	func set_depth_steady(grow: bool) -> void: calls.append(["steady", grow])
	func set_matte_backend(cpu: bool) -> void: calls.append(["matte_cpu", cpu])
	func warm_depth() -> void: calls.append(["warm_depth"])

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)

func _initialize() -> void: call_deferred("_run")

func _apply(low_end: bool, space_pro := false, saved := {}) -> Array:
	var main := Main.new()
	main.low_end_gpu = low_end
	main.depth_gpu_default = space_pro; main._depth_gpu_default_read = true
	for key in saved: main.settings.set_value(key.get_slice("/", 0), key.get_slice("/", 1), saved[key])
	var plugin := Plugin.new(); plugin.space_pro = space_pro
	main._apply_model_settings(plugin)
	main.free()
	return plugin.calls

func _run() -> void:
	var old := _apply(true)
	check(["matte_cpu", true] in old and ["depth_cpu", true] in old and not ["warm_depth"] in old,
		"An older headset runs both models on the CPU and compiles neither: %s" % [old])
	var new := _apply(false)
	check(["matte_cpu", false] in new and ["depth_cpu", true] in new and not ["warm_depth"] in new,
		"A newer headset compiles the matting model only: %s" % [new])
	var pro := _apply(false, true)
	check(["depth_cpu", false] in pro and pro.back() == ["warm_depth"], "Space Pro asks for its depth compile, once it knows where the model runs: %s" % [pro])
	var chosen := _apply(true, false, {"alpha/" + Backend.KEY: Backend.GPU, "video/" + Depth.KEY: Depth.GPU, "alpha/matte_model": "fast"})
	check(["matte_cpu", false] in chosen and ["depth_cpu", false] in chosen and ["model", "fast"] in chosen and chosen.back() == ["warm_depth"],
		"The user's own choices win: %s" % [chosen])
	check(["depth_own", true] in old and ["depth_own", true] in pro and pro.find(["depth_own", true]) < pro.find(["warm_depth"]), "The project's own depth model by default, known before its compile")
	check(["depth_own", false] in _apply(false, true, {"video/depth_model": "zipdepth"}), "ZipDepth when it was chosen")
	check(["steady", true] in old and ["steady", false] in _apply(false, true, {"video/depth_steady": false}), "A test build starts with the new depth stability, or the old one when it was chosen")
	# The order in the launch itself: nothing asks for a model before the settings are applied, and nothing sets one later.
	var source: String = (Main as GDScript).source_code
	var ready := source.substr(source.find("func _ready()"))
	ready = ready.substr(0, ready.find("\nfunc ", 10))
	var applied := ready.find("_apply_model_settings(")
	check(applied > 0 and applied < ready.find("_create_video_display()") and applied < ready.find(".select_profile("),
		"The launch applies the model settings before the video display and its warm-up")
	for name in ["set_rvm_model", "set_rvm_fp32", "set_depth_backend", "set_depth_model", "set_matte_backend"]:
		check(ready.find("." + name + "(") < 0, name + " is not set again later in the launch")
	print("Model settings order checks=%d failures=%d" % [checks, failures.size()])
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
