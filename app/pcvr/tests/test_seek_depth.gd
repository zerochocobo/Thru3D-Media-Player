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
		check(v.seek_absolute(target,"exact"),label+" seek")
		var ready := await until(func(): return not v.control.in_flight and v.vision.completed>old and v.vision.get("held")!=true,6000)
		slowest = maxi(slowest,ready)
		check(ready>=0 and absi(v.vision.shown-v._drawn_pts)<600,label+" new inference after the jump")
		await create_timer(0.3).timeout
	watch = ""
	check(samples.flat==0 and samples.opaque==0,label+" stays on through jumps "+str(samples))
	print("PCVR_SEEK ",label," slowest_ms=",slowest," backend=",v.vision.worker.backend," ",samples)

# The model starts before its picture is due, so what it made is not a tenth of a second late.
func follows(label: String) -> void:
	# The processor may be standing in while the graphics card gets ready. This is about what stays.
	check(await until(func(): return v.vision.worker.verified and v.vision.standin==null,30000)>=0,label+" model ready")
	await create_timer(1.5).timeout
	var ages: Array[int] = []
	var until_ms := Time.get_ticks_msec()+2500
	while Time.get_ticks_msec()<until_ms:
		await process_frame
		ages.append(v._drawn_pts-v.vision.shown)
	ages.sort()
	var middle := ages[ages.size()/2]
	check(middle>=-8 and middle<=50 and ages[ages.size()*9/10]<=110,label+" follows the picture "+str(middle))
	print("PCVR_SEEK ",label," age median=",middle," p90=",ages[ages.size()*9/10])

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
	await follows("depth")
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
	await follows("alpha")
	await jumps("alpha")
	# The 3D button and its strength work on a person who is cut out as on the whole picture.
	var menu: Dictionary = app._menu_state()
	check(not menu.depth_requested and not menu.portrait_requested and menu.flat_passthrough_requested,"3D is shown as it is")
	check(v.toggle_depth() and v.depth_requested and v.alpha_requested and app._menu_state().depth_requested,"3D on for a cutout")
	check(await until(func(): return v.depth_ready() and v.alpha_ready())>=0,"Cutout with depth")
	var shift: float = v.material.get_shader_parameter("depth_shift")
	var stronger: float = v.depth_strength+0.25
	check(v.set_depth_strength(stronger) and is_equal_approx(app._menu_state().depth_strength,stronger) and v.alpha_requested \
		and not is_equal_approx(v.material.get_shader_parameter("depth_shift"),shift),"Its strength")
	check(v.toggle_depth() and not v.depth_requested and v.alpha_requested and not app._menu_state().depth_requested,"And off again")
	check(await until(func(): return v.alpha_ready() and v.vision.active!="depth")>=0,"Cutout alone")
	# Another size of the model's picture, while playing and while paused.
	var rows: Array = app.recent_menu._alpha_size_row({}).choices
	check(rows.size()==4 and preload("res://pcvr/capabilities.gd").supports_row({"key":"alpha_profile"}),"Sizes offered")
	for step in [["512x512",false],["256x256",true],["320x320",false]]:
		if step[1]==v.requested_play: v.toggle_play()
		await create_timer(0.3).timeout
		app._on_setting_changed("alpha_profile",step[0])
		var side := int(step[0].get_slice("x",0))
		var took := await until(func(): return v.vision.preview and Vector2i(v.vision.preview.get_size())==Vector2i(side*2,side) and v.alpha_enabled,8000)
		check(took>=0,"A mask of "+step[0])
		print("PCVR_SEEK mask ",step[0]," paused=",step[1]," ms=",took)
	# The last picture stays on the screen, with one answer.
	v.seek_absolute(roundi(v._desktop_player.get_stream_length()*1000)-400,"exact")
	check(await until(func(): return v.media.state=="ended",8000)>=0,"To the end")
	await create_timer(0.6).timeout
	var asked: int = v.vision.completed
	await create_timer(1.5).timeout
	check(v.vision.completed-asked<=1 and v.alpha_enabled,"No work on a picture that stays %d"%(v.vision.completed-asked))
	v.seek_absolute(1000,"exact")
	check(await until(func(): return v.media.state=="playing" and v.alpha_enabled,8000)>=0,"And back")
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
