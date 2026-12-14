extends SceneTree
## Exercise the production sampler, including a pending copy across a scene change.
const Workshop = preload("res://environments/magic_cottage/workshop.gd")
const Film = preload("res://environments/magic_cottage/film_screen.gd")
class Video extends Node:
	var media := {"state":"playing","last_pair":{"width":1920,"height":1080,"session_id":1,"pts_us":1000}}
	var _binding := {"layer":true}
	var platform := self
	var calls := 0
	var pending := false
	var blocked := false
	func request_mpv_layer_thumbnail(_id,_width,_height,_rotation,_crop,w,h) -> int:
		if blocked or w!=16 or h!=9: return -1
		calls += 1
		return calls
	func get_mpv_layer_thumbnail_state(_id) -> String: return "pending" if pending else "ready"
	func take_mpv_layer_thumbnail(_id) -> PackedByteArray:
		var img := Image.create_empty(16,9,false,Image.FORMAT_RGBA8)
		img.fill(Color.GREEN)
		img.fill_rect(Rect2i(0,0,5,9),Color.RED)
		img.fill_rect(Rect2i(11,0,5,9),Color.BLUE)
		return img.get_data()

var errors := 0
func _initialize() -> void:
	run.call_deferred()
func verify(ok: bool, message: String) -> void:
	if ok: return
	push_error(message)
	errors += 1
func run() -> void:
	var video := Video.new()
	var w := Workshop.new()
	w.archive.directory = ProjectSettings.globalize_path("res://../../build/room-spill/journal").simplify_path()
	root.add_child(video)
	root.add_child(w)
	for quality in [true,false]:
		w.high_quality = quality
		w.set_style("snow_cabin")
		w.set_film(true)
		var v := w.vista
		var size := Vector2(4.5,2.55)
		var n := video.calls
		video._binding.layer = false
		v.update_screen(.3,video,true,Film.HOME,size)
		verify(not v.sampler and video.calls==n,"no eye-buffer capture")
		video._binding.layer = true
		v.update_screen(.3,video,true,Film.HOME,size)
		await process_frame
		await process_frame
		v.update_screen(.2,video,true,Film.HOME,size)
		verify(v.sampler.samples==1 and video.calls==n+1,"one copy")
		verify(v._spill.x.x>v._spill.x.z and v._spill.z.z>v._spill.z.x and v._spill.y.y>v._spill.y.z,"RGB zones")
		verify(v._spill.x.x>0. and v._spill.x.x<.15,"gradual, bounded response")
		var pose := Transform3D(Basis(Vector3.UP,.31),Vector3(.4,2.,-3.))
		v.sampler._next_ms = 0
		v.update_screen(.4,video,true,pose,size)
		verify(video.calls==n+1,"same frame")
		verify(v.receivers.size()>=4,"lit surfaces")
		for m in v.receivers:
			verify(m.get_shader_parameter("panel_origin")==pose.origin,"screen translation")
			verify(m.get_shader_parameter("panel_axis").is_equal_approx(pose.basis.x/2.25),"screen orientation")
		video.blocked = true
		video.media.last_pair.pts_us += 1000
		v.sampler._next_ms = 0
		v.update_screen(.4,video,true,pose,size)
		verify(v.sampler.failures==1 and v.sampler._next_ms>Time.get_ticks_msec()+2000,"failed copy backoff")
		verify(v.sampler._target[0]==Color.BLACK,"unsupported frame loses old colour")
		video.blocked = false
		v.update_screen(.4,video,false,pose,size)
		verify(v._spill.x==Vector3.ZERO and not v.sampler.enabled,"pause")
		video.pending = true
		v.update_screen(.4,video,true,pose,size)
		w.set_film(false)
		video.pending = false
		await process_frame
		await process_frame
		verify(v.sampler.samples==1 and v._spill.z==Vector3.ZERO,"stale reply")
		w.set_style("")
	w.free()
	video.free()
	print("ROOM SPILL failures ",errors)
	quit(int(errors>0))
