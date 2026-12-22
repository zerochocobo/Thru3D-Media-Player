extends SceneTree
# A jump must not flash flat or drop the cutout before the new place is ready.
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

var checks := 0
var failures := 0
var v: Node
var samples := {"flat":0,"opaque":0,"frames":0}
var watch := ""

func check(ok: bool,label: String) -> void:
	checks += 1
	if ok: return
	failures += 1
	push_error("PCVR_SEEK "+label)

func _initialize() -> void:
	run.call_deferred()

func _process(_dt: float) -> bool:
	if watch.is_empty() or not v: return false
	samples.frames += 1
	if watch.contains("depth") and not (v.depth_enabled and (v._binding.warped or v.material.get_shader_parameter("depth_enabled"))): samples.flat += 1
	if watch.contains("alpha") and not (v.alpha_enabled and v.material.get_shader_parameter("alpha_enabled")): samples.opaque += 1
	return false

func until(rule: Callable,limit := 12000) -> int:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec()-start<limit:
		if rule.call(): return Time.get_ticks_msec()-start
		await process_frame
	return -1

func jumps(label: String) -> void:
	samples = {"flat":0,"opaque":0,"frames":0}
	watch = label
	var slowest := 0
	for target in [12000,3000,15000,500]:
		var old: int = v.vision.completed
		check(v.seek_absolute(target),label+" seek")
		var ready := await until(func(): return not v.control.in_flight and v.vision.completed>old and v.vision.get("held")!=true,6000)
		slowest = maxi(slowest,ready)
		check(ready>=0 and absi(v.vision.shown-v._drawn_pts)<600,label+" new inference after the jump")
		await create_timer(0.3).timeout
	watch = ""
	check(samples.flat==0 and samples.opaque==0,label+" stays on through jumps "+str(samples))
	print("PCVR_SEEK ",label," slowest_ms=",slowest," backend=",v.vision.worker.backend," ",samples)

func run() -> void:
	var app := Harness.new()
	app.settings_path = "user://pcvr-seek-depth.cfg"
	root.add_child(app)
	current_scene = app
	v = app.video
	v.audio_muted = true
	v.default_auto_depth = false
	v.subtitle_auto_load = false
	check(v.open_local("file://"+OS.get_cmdline_user_args()[0].replace("\\","/").uri_encode(),"Sample"),"Open fixture")
	check(await until(func(): return v._drawn_pts>=0)>=0,"Playback")
	check(v.set_depth(true) and await until(func(): return v.depth_ready())>=0,"Depth")
	await jumps("depth")
	# Paused: the still picture gets its own depth, too.
	v.toggle_play()
	await jumps("depth paused")
	v.toggle_play()
	v.vision.fill = true
	if await until(func(): return v._binding.warped,3000)>=0: await jumps("depth layered")
	else: check(false,"Layered depth")
	v.set_depth(false)
	check(v.set_alpha(true) and await until(func(): return v.alpha_ready())>=0,"Cutout")
	await jumps("alpha")
	# Without an answer the old picture may not stay for long.
	v.vision.worker.invalidate()
	v.vision.hold(v)
	v.vision.next = 1<<60
	var left := await until(func(): return not v.alpha_enabled,3000)
	check(left>=400 and left<1200,"A held cutout expires "+str(left))
	app.queue_free()
	await process_frame
	print("PCVR_SEEK checks=",checks," failures=",failures)
	quit(mini(1,failures))
