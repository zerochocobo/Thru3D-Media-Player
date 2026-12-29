extends SceneTree
## A graphics card that takes long to get its model ready: what the viewer sees meanwhile and afterwards.
const Inference := preload("res://pcvr/inference.gd")

class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

## The real process. Only its answers are held back, as by a card that is still compiling.
class Slow extends "res://pcvr/inference.gd":
	var held := true
	var give_up := 0
	var delay := 0
	func poll() -> Dictionary:
		if task and held:
			if give_up==0 or Time.get_ticks_msec()-submitted<give_up: return {}
			held = false
			_close()
			cpu = true
			return {"retry":true}
		if task and Time.get_ticks_msec()-submitted<delay: return {}
		return super.poll()

var errors := 0
var count := 0

func check(ok: bool, label: String) -> void:
	count += 1
	if not ok:
		push_error("PCVR_START " + label)
		errors += 1

func _initialize() -> void:
	run.call_deferred()

func wait_until(predicate: Callable, duration := 12000) -> bool:
	var end := Time.get_ticks_msec()+duration
	while not predicate.call() and Time.get_ticks_msec()<end: await process_frame
	return predicate.call()

func pause(ms: int) -> void: await wait_until(func(): return false,ms)

func alive(pid: int) -> bool: return pid>0 and OS.is_process_running(pid)

func slow(v: Node) -> Slow:
	v.vision.stop()
	var made := Slow.new()
	v.vision.worker = made
	return made

func run() -> void:
	var args := OS.get_cmdline_user_args()
	if not "Thru3D-PCVR-Test" in OS.get_user_data_dir():
		quit(2)
		return
	var I18n := preload("res://scripts/i18n.gd")
	var app := Harness.new()
	app.settings_path = "user://pcvr-start.cfg"
	root.add_child(app)
	current_scene = app
	var v: Node = app.video
	v.audio_muted = true
	v.default_auto_depth = false
	v.subtitle_auto_load = false
	if FileAccess.file_exists(v.vision.SEEN): DirAccess.remove_absolute(ProjectSettings.globalize_path(v.vision.SEEN))
	check(v.open_local("file://"+args[0].replace("\\","/").uri_encode(),"Sample"),"Open")
	check(await wait_until(func(): return v._drawn_pts>=0),"First picture")
	v.loop_enabled = true
	var play := func():
		if not v.requested_play or v.media.state=="ended": v.toggle_play()
	play.call()
	# The first time on this computer
	var card := slow(v)
	check(v.loading_caption().is_empty(),"Nothing to say yet")
	check(v.set_depth(true),"3D on")
	check(await wait_until(func(): return not v.loading_caption().is_empty(),2000),"It says what it waits for")
	check(v.loading_caption().begins_with(I18n.t("First use: preparing the model")) and v.hud_caption()==v.loading_caption(),"First use, also with the bar hidden: "+v.loading_caption())
	check(app._video_loading_caption().begins_with(I18n.t("First use: preparing the model")),"And on the bar")
	check(not v.depth_enabled and v.vision.standin==null,"Flat so far")
	var at := Time.get_ticks_msec()
	check(await wait_until(func(): play.call(); return v.depth_ready(),20000),"3D without the graphics card")
	print("PCVR_START stand-in after ms=",Time.get_ticks_msec()-at)
	check(v.vision.standin!=null and not v.vision.worker.verified and v.vision._live().backend=="CPU","From the processor")
	await process_frame
	await process_frame
	check(v.loading_caption().is_empty() and not v.vision.fallback_shown,"No caption, and no word of a change to the CPU")
	var helper := int(v.vision.standin.child.get("pid",0))
	var pid := int(card.child.get("pid",0))
	check(alive(helper) and alive(pid) and helper!=pid,"Two processes")
	var serial: int = v.vision.completed
	check(await wait_until(func(): play.call(); return v.vision.completed>serial+2 and v.depth_enabled,8000),"It goes on")
	card.held = false
	var dark := [false]
	check(await wait_until(func():
		if not v.depth_enabled: dark[0] = true
		return v.vision.standin==null and v.vision._live().backend=="DirectML",8000),"The graphics card takes over")
	check(await wait_until(func(): return v.depth_ready() and v.vision.worker.mode=="depth",4000),"3D goes on")
	check(not dark[0],"Without going flat in between")
	check(await wait_until(func(): return not alive(helper),2000) and alive(pid),"Only its own process is left")
	check(v.vision.seen("depth") and not v.vision.seen("matte"),"Remembered for this card and driver")
	# Off and on, and another film
	check(v.set_depth(false) and not v.depth_enabled and alive(pid),"The model stays loaded")
	await pause(300)
	at = Time.get_ticks_msec()
	check(v.set_depth(true),"On again")
	check(await wait_until(func(): play.call(); return v.depth_ready(),4000) and int(v.vision.worker.child.get("pid",0))==pid,"The same process")
	print("PCVR_START again after ms=",Time.get_ticks_msec()-at)
	check(Time.get_ticks_msec()-at<1500 and v.loading_caption().is_empty(),"At once")
	# The other depth model: its own process and its own compile, and back again
	app._on_setting_changed("depth_model","zipdepth")
	check(await wait_until(func(): play.call(); return v.vision.standin==null and v.depth_ready() and v.vision.worker._depth_model=="zipdepth" and v.vision.worker.verified,15000),"ZipDepth instead")
	check(not alive(pid) and v.vision._live().backend=="DirectML" and v.vision.seen("depth"),"Its own process, remembered by itself")
	check(v.vision.worker.keeps("depth"),"Nothing to change now")
	pid = int(v.vision.worker.child.get("pid",0))
	app._on_setting_changed("depth_model","thru3d")
	check(not v.vision.worker.keeps("depth") or v.vision.worker._depth_model=="thru3d","Not that one any more")
	check(await wait_until(func(): play.call(); return v.vision.standin==null and v.depth_ready() and v.vision.worker._depth_model=="thru3d" and not alive(pid),15000),"And the project's own again")
	pid = int(v.vision.worker.child.get("pid",0))
	v.set_depth(false)
	v.vision.rest(false)
	v.vision._rest_until = 1
	check(await wait_until(func(): return v.vision.worker.child.is_empty() and not alive(pid),2000),"Unused for a while: gone")
	# Mode and policy changes do not wait for the old one
	card = slow(v)
	check(v.set_alpha(true),"Cut-out on")
	check(await wait_until(func(): return v.loading_caption().begins_with(I18n.t("First use: preparing the model")),2500),"The cut-out says so too")
	pid = int(card.child.get("pid",0))
	v.set_alpha(false)
	check(v.set_depth(true),"3D instead")
	check(await wait_until(func(): return card.mode=="depth" and not alive(pid),2000),"The other model's process is gone at once")
	check(await wait_until(func(): return v.loading_caption().begins_with(I18n.t("Preparing the model")),2500),"Not the first time: "+v.loading_caption())
	# Never ready
	card.give_up = 7000
	check(await wait_until(func(): play.call(); return v.depth_ready(),20000) and v.vision.standin!=null,"Stand-in again")
	helper = int(v.vision.standin.child.get("pid",0))
	check(await wait_until(func(): play.call(); return v.vision.standin==null,12000),"The card is given up")
	check(v.vision.worker!=card and int(v.vision.worker.child.get("pid",0))==helper and v.depth_requested,"The processor keeps the film")
	check(await wait_until(func(): return v.vision.fallback_shown,4000) and v.loading_caption()==I18n.t("Using CPU"),"Now it says so")
	check(await wait_until(func(): play.call(); return v.vision.completed>serial+6 and v.depth_ready(),8000) and int(v.vision.worker.child.get("pid",0))==helper,"And goes on in the same process")
	# A processor that needs most of a second for each picture
	v.set_depth(false)
	card = slow(v)
	card.held = false
	card.delay = 750
	v.vision.depth_cpu = true
	check(v.set_depth(true),"A slow computer")
	check(await wait_until(func(): play.call(); return v.depth_ready(),12000),"Late relief is shown")
	dark[0] = false
	at = Time.get_ticks_msec()
	while Time.get_ticks_msec()-at<4000 and v.media.state=="playing":
		if not v.depth_enabled and not dark[0]:
			dark[0] = true
			print("PCVR_START flat at ",[v._drawn_pts,v.vision.shown,v.vision.held,v.vision._run,v.control.in_flight])
		await process_frame
	print("PCVR_START slow watched ms=",Time.get_ticks_msec()-at)
	check(not dark[0],"And stays")
	# The film closes while the model is still being prepared
	v.vision.depth_cpu = false
	v.set_depth(false)
	card = slow(v)
	v.set_depth(true)
	check(await wait_until(func(): return card.busy(),3000),"Preparing")
	pid = int(card.child.get("pid",0))
	v.close_video()
	await process_frame
	check(v.loading_caption().is_empty() and v._model_since==0,"Nothing to wait for")
	app.queue_free()
	await process_frame
	await process_frame
	check(await wait_until(func(): return not alive(pid),3000),"No process outlives the player")
	print("PCVR_TEST checks=",count," failed=",errors>0)
	quit(1 if errors else 0)
