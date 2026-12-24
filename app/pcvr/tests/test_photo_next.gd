extends SceneTree
class Harness extends "res://pcvr/main.gd":
	func _is_desktop_preview() -> bool: return true
	func _input_focused() -> bool: return true

func _initialize() -> void: run.call_deferred()

var adjusted := false

func ready_at(photo: Node,at: int,prefetch: bool) -> bool:
	var deadline := Time.get_ticks_msec()+60000
	while Time.get_ticks_msec()<deadline:
		if photo.index==at and not photo.loading:
			if not prefetch and photo._texture: return true
			if prefetch and not adjusted and photo._pc_next.get("pending",false):
				var before: int = photo._pc_depth.pair.serial
				if before==0 or not photo.set_depth_strength(0.75 if photo.depth_strength!=0.75 else 0.9): return false
				await process_frame
				adjusted = photo._pc_depth.pair.serial>before
				print("PCVR_TEST foreground update ",adjusted)
				if not adjusted: return false
			if prefetch and photo._pc_next.has("raw"): return adjusted
		await process_frame
	print("PCVR_TEST prefetch timeout ",[photo.index,photo.loading,photo._prefetched.keys(),photo.auto_depth,photo.depth_enabled,photo._pc_next.keys(),photo._pc_id,photo._depth_busy,photo._presentation_pending,photo._cache_supported(),photo._pc_depth.worker.backend,photo._pc_depth.worker.busy(),photo._pc_depth.scheduled,photo.depth_error])
	return false

func run() -> void:
	if not OS.get_user_data_dir().contains("Thru3D-PCVR-Test"):
		quit(2)
		return
	var app := Harness.new()
	app.settings_path = "user://photo-neighbor.cfg"
	root.add_child(app)
	current_scene = app
	var photo: Node = app.photo
	var images := []
	for i in 2:
		var path := ProjectSettings.globalize_path("user://album-%s-%d.png"%[Time.get_ticks_usec(),i])
		var image := Image.create(320+i*24,180,false,Image.FORMAT_RGB8)
		image.fill(Color.BLUE if i==0 else Color.GREEN)
		image.fill_rect(Rect2i(110,57,80,120),Color.YELLOW)
		if image.save_png(path)!=OK:
			quit(2)
			return
		images.append({"title":path.get_file(),"uri":app.video.sources.video_uri(path),"kind":"image"})
	app.photo_active = true
	var fallback := OS.get_environment("THRU3D_PCVR_AI")=="cpu"
	photo.set_pc_cpu(not fallback)
	photo.set_depth_mode("fast")
	var ok: bool = photo.open_image(images[0].uri,images[0].title,images) and await ready_at(photo,0,false)
	if ok: ok = photo.set_depth_by_hand(true)
	if ok:
		var end := Time.get_ticks_msec()+30000
		while not photo.depth_enabled and Time.get_ticks_msec()<end: await process_frame
		ok = photo.depth_enabled and photo.slideshow.fading and photo.slideshow.effect=="sweep"
		print("PCVR_TEST first 3D sweeps in ",ok)
	if ok and fallback:
		var end := Time.get_ticks_msec()+30000
		while not photo.depth_enabled and Time.get_ticks_msec()<end: await process_frame
		ok = app._photo_menu_state().get("background_notice")=="Using CPU"
	if ok: ok = await ready_at(photo,0,true)
	if ok:
		var pid: int = photo._pc_depth.worker.child.get("pid",-1)
		ok = photo.navigate(1) and await ready_at(photo,1,false)
		if ok: ok = photo.depth_enabled and photo._pc_prefetch_hits==1 and pid>0 and photo._pc_depth.worker.child.get("pid")==pid
		print("PCVR_TEST photo hit ",photo._pc_prefetch_hits," ready=",photo.depth_enabled)
	photo.close_image()
	ok = ok and photo._pc_next.is_empty()
	app.queue_free()
	await process_frame
	print("PCVR_TEST checks=5 failed=",not ok)
	quit(0 if ok else 1)
