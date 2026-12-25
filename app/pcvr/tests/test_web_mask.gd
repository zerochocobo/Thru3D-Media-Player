extends SceneTree
## People cut out of a web page: with the model, place, input and rate chosen for films, and with the
## processor drawing first while the graphics card prepares. No browser runs, the page is a picture.
const Surface := preload("res://pcvr/web_surface.gd")
class Page extends RefCounted:
	var frame: Texture2D
	var frame_number := 1

class Cold extends RefCounted: # a graphics card that has been asked and says nothing yet
	var worker: RefCounted:
		get: return self
	var active := "matte"
	var depth_flags := 0
	var failed := false
	var force_cpu := false
	var cpu := false
	var verified := false
	var patient := false
	var scheduled := false
	var last := 1
	var next := 0
	var target: Node
	var submitted := Time.get_ticks_msec()-3000
	var stopped := false
	var backend := ""
	var fallback_shown := false
	var answer := {}
	func busy() -> bool: return true
	func poll() -> Dictionary: return answer
	func stop() -> void: stopped = true
	func cancel_sample() -> void: pass

var checks := 0
var failed := false
var surface: Node
var page := Page.new()

func check(value: bool, reason: String) -> void:
	checks += 1
	if value: return
	failed = true
	push_error("PCVR_TEST "+reason)

func _initialize() -> void: run.call_deferred()

func shown(cpu: bool, limit := 45000) -> bool:
	var end := Time.get_ticks_msec()+limit
	while Time.get_ticks_msec()<end:
		page.frame_number += 1
		if not surface._effect("mask",true,page,cpu): return false
		if surface._maps.has("mask"): return true
		await process_frame
	return false

func run() -> void:
	var picture := Image.create(640,360,false,Image.FORMAT_RGBA8)
	picture.fill(Color(0.2,0.5,0.8))
	picture.fill_rect(Rect2i(250,60,140,300),Color(0.85,0.65,0.5))
	page.frame = ImageTexture.create_from_image(picture)
	surface = Surface.new()
	root.add_child(surface)
	surface.set_process(false)
	for choice in [["matte",256],["matte",320],["rvm",256]]:
		Surface.mask = {"model":choice[0],"cpu":true,"size":choice[1],"interval":25}
		check(await shown(true),"Cuts out with "+str(choice))
		if failed: break
		var job: RefCounted = surface._jobs.mask
		check(job.worker.mode==choice[0] and job.worker.backend=="CPU","Runs the chosen model where it was chosen to run")
		check(Vector2i(surface._maps.mask.get_size())==Vector2i.ONE*int(choice[1]) and Vector2i(surface._packed_mask.get_size())==Vector2i(2*choice[1],choice[1]),"Uses the chosen input")
		check(surface.page.get_shader_parameter("matte")==true and surface.page.get_shader_parameter("pc_mask")==surface._maps.mask,"Reaches the page")
		var pid := int(job.worker.child.get("pid",0))
		surface._release_effect("mask")
		check(surface._maps.is_empty() and surface.page.get_shader_parameter("matte")==false,"Turned off")
		var end := Time.get_ticks_msec()+4000
		while OS.is_process_running(pid) and Time.get_ticks_msec()<end: await process_frame
		check(pid>0 and not OS.is_process_running(pid),"Leaves no process")
	# The card says nothing: the processor draws, and gives way once the card has answered.
	Surface.mask = {"model":"matte","cpu":false,"size":256,"interval":25}
	var cold := Cold.new()
	surface._jobs.mask = cold
	check(await shown(false),"Drawn on the processor while the card prepares")
	check(surface._jobs.mask==cold and surface._stand_ins.has("mask") and cold.patient,"The card is still waited for")
	cold.verified = true
	var end := Time.get_ticks_msec()+6000
	while surface._stand_ins.has("mask") and Time.get_ticks_msec()<end:
		surface._effect("mask",true,page,false)
		await process_frame
	check(surface._stand_ins.is_empty() and surface._maps.has("mask"),"Gives way without a gap")
	# The card gives up: what stood in stays as the only one.
	surface._release_effect("mask")
	check(cold.stopped,"Dropped with the effect")
	cold = Cold.new()
	surface._jobs.mask = cold
	check(await shown(false),"Drawn on the processor again")
	var aux: RefCounted = surface._stand_ins.get("mask")
	cold.answer = {"retry":true}
	surface._effect("mask",true,page,false)
	check(aux and surface._jobs.mask==aux and surface._stand_ins.is_empty(),"What stood in goes on alone")
	surface._clear_effects()
	surface.queue_free()
	await process_frame
	print("PCVR_TEST checks=%d failed=%s" % [checks,failed])
	quit(1 if failed else 0)
