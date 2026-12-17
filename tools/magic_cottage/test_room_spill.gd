extends SceneTree
## Exercise the production sampler, including a pending copy across a scene change.
const Workshop = preload("res://environments/magic_cottage/workshop.gd")
const Film = preload("res://environments/magic_cottage/film_screen.gd")
class Video extends Node:
	var media := {"state":"playing","last_pair":{"width":1920,"height":1080,"session_id":1,"pts_us":1000}}
	var _binding := {"layer":true}
	var platform := self
	var calls := 0
	var pins := 0
	var pending := false
	var blocked := false
	var dark := false
	func pin_mpv_pair(_id,_token) -> bool:
		pins += 1
		return false
	func request_mpv_layer_thumbnail(_id,_width,_height,_rotation,_crop,w,h,background) -> int:
		if blocked or not background or w!=16 or h!=9: return -1
		calls += 1
		return calls
	func get_mpv_layer_thumbnail_state(_id) -> String: return "pending" if pending else "ready"
	func take_mpv_layer_thumbnail(_id) -> PackedByteArray:
		var img := Image.create_empty(16,9,false,Image.FORMAT_RGBA8)
		if dark:
			img.fill(Color.BLACK)
			return img.get_data()
		img.fill(Color.GREEN)
		img.fill_rect(Rect2i(0,0,5,9),Color.RED)
		img.fill_rect(Rect2i(11,0,5,9),Color.BLUE)
		return img.get_data()

class EyeVideo extends Video:
	func request_mpv_eye_light(_session,_slot) -> int:
		calls += 1
		return 0 if blocked else calls
	func take_mpv_eye_light(_session,request) -> PackedByteArray:
		return take_mpv_layer_thumbnail(request)

var errors := 0
var checks := 0
func _initialize() -> void:
	run.call_deferred()
func verify(ok: bool, message: String) -> void:
	checks += 1
	if ok: return
	push_error(message)
	errors += 1
func run() -> void:
	var video := Video.new()
	var w := Workshop.new()
	w.archive.directory = ProjectSettings.globalize_path("res://../../build/room-spill/journal").simplify_path()
	root.add_child(video)
	root.add_child(w)
	for tier in ["modern","unknown","low"]:
		var fast: bool = tier=="modern"
		var tick := 1./90. if fast else .075
		w.high_quality = tier!="low"
		w.set_style("snow_cabin")
		w.set_film(true)
		var v := w.vista
		var size := Vector2(4.5,2.55)
		var n := video.calls
		video._binding.layer = false
		v.update_screen(tick,video,true,Film.HOME,size,fast)
		verify((not v.sampler or not v.sampler.enabled) and video.calls==n and video.pins==0,"no viewport when native sampling is unavailable")
		video._binding.layer = true
		var before := Time.get_ticks_msec()
		v.update_screen(tick,video,true,Film.HOME,size,fast)
		var interval: int = {"modern":33,"unknown":210,"low":330}[tier]
		verify(v.sampler._next_ms>=before+interval and v.sampler._next_ms<=Time.get_ticks_msec()+interval,"sample cadence for "+tier)
		await process_frame
		await process_frame
		v.sampler._next_ms = Time.get_ticks_msec()+1000
		v.update_screen(.2,video,true,Film.HOME,size,fast)
		verify(v.sampler.samples==1 and video.calls==n+1,"one copy")
		verify(v._spill.x.x>v._spill.x.z and v._spill.z.z>v._spill.z.x and v._spill.y.y>v._spill.y.z,"RGB zones")
		if fast:
			verify(v._spill.x.x>.15 and v._spill.x.x<.21,"no second fade on modern GPU")
		else:
			verify(v._spill.x.x>0. and v._spill.x.x<.15,"gradual, bounded response")
		var pose := Transform3D(Basis(Vector3.UP,.31),Vector3(.4,2.,-3.))
		v.sampler._next_ms = 0
		video.media.state = "paused"
		v.update_screen(tick,video,true,pose,size,fast)
		verify(video.calls==n+1,"paused frame only once")
		verify(v.receivers.size()>=4,"lit surfaces")
		for m in v.receivers:
			verify(m.get_shader_parameter("panel_origin")==pose.origin,"screen translation")
			verify(m.get_shader_parameter("panel_axis").is_equal_approx(pose.basis.x/2.25),"screen orientation")
		video.media.state = "playing"
		if fast:
			video.dark = true
			v.sampler._next_ms = 0
			v.update_screen(tick,video,true,pose,size,fast)
			await process_frame
			await process_frame
			v.sampler._next_ms = Time.get_ticks_msec()+1000
			v.update_screen(tick,video,true,pose,size,fast)
			verify(video.calls==n+2 and v.sampler.samples==2,"a layer keeps changing between position reports")
			verify(v._spill.x.x<.01 and v._spill.y.y<.01 and v._spill.z.z<.01,"black cut applied on receipt")
			video.dark = false
		var completed := v.sampler.samples
		video.blocked = true
		video.media.last_pair.pts_us += 1000
		v.sampler._next_ms = 0
		v.update_screen(tick,video,true,pose,size,fast)
		verify(v.sampler.failures==1 and v.sampler._next_ms>Time.get_ticks_msec()+2000,"failed copy backoff")
		verify(v.sampler._target[0]==Color.BLACK,"unsupported frame loses old colour")
		video.blocked = false
		v.update_screen(tick,video,false,pose,size,fast)
		verify(v._spill.x==Vector3.ZERO and not v.sampler.enabled,"pause")
		video.pending = true
		v.update_screen(tick,video,true,pose,size,fast)
		w.set_film(false)
		video.pending = false
		await process_frame
		await process_frame
		verify(v.sampler.samples==completed and v._spill.z==Vector3.ZERO,"stale reply")
		w.set_style("")
	await check_eye_buffer(w)
	w.free()
	video.free()
	print("ROOM SPILL failures ",errors," checks ",checks)
	quit(int(errors>0))

func check_eye_buffer(w: Workshop) -> void:
	var video := EyeVideo.new()
	root.add_child(video)
	video._binding.layer = false
	video.media.last_pair.slot_token = 19
	w.high_quality = true
	w.set_style("snow_cabin")
	w.set_film(true)
	var v := w.vista
	var size := Vector2(4.5,2.55)
	v.update_screen(.1,video,true,Film.HOME,size,true)
	await process_frame
	await process_frame
	v.update_screen(.1,video,true,Film.HOME,size,true)
	verify(video.calls==1 and video.pins==0 and v.sampler.path=="eye_async" and v._spill.x.x>.15,"async eye-buffer light without a viewport")
	video.media.last_pair.pts_us += 1000
	video.blocked = true
	for i in 3:
		v.sampler._next_ms = 0
		v.update_screen(.1,video,true,Film.HOME,size,true)
		if i < 2: verify(v.sampler.fast_eye_active(video) and v._spill.x.x>.15,"isolated failures retain the last sample")
	v.update_screen(.1,video,true,Film.HOME,size,true)
	verify(video.calls==4 and video.pins==0 and not v.sampler.enabled and v._spill.x==Vector3.ZERO,"unavailable eye-buffer light stays off for the session")
	video.media.last_pair.session_id += 1
	video.blocked = false
	v.update_screen(.1,video,true,Film.HOME,size,true)
	await process_frame
	await process_frame
	verify(video.calls==5 and video.pins==0 and v.sampler.samples==2,"new session retries asynchronous sampling")
	video.free()
