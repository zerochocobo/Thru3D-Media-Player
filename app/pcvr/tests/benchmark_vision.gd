extends SceneTree
## Optional single-file 8K benchmark. Explicit opt-in, muted and offline.
## Report only timing and model data. The source path is never printed.
class Bench extends "res://pcvr/video.gd":
	func _record_history(_force: bool = false) -> void: pass
	func _read_captions(_path: String, _discover: bool) -> bool: return false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var path := OS.get_environment("PCVR_CLIP_0")
	if not path.is_absolute_path() or path.contains("://") or path.begins_with("//") or not FileAccess.file_exists(path):
		quit(1)
		return
	var player := Bench.new()
	root.add_child(player)
	root.add_child(Camera3D.new())
	player.audio_muted = true
	player.subtitle_auto_load = false
	player.history_enabled = false
	if not player.open_local(path,"Benchmark"):
		quit(1)
		return
	var start := Time.get_ticks_msec()
	while (player._opening or player._candidate) and Time.get_ticks_msec()-start<15000: await process_frame
	var surface: Texture2D = player._desktop_texture
	if surface==null:
		quit(2)
		return
	if surface.get_width()<7000:
		print("PCVR_REAL No 8K source")
		quit(2)
		return
	print("PCVR_REAL pixels=",surface.get_size()," hw=",surface.get_meta("pcvr_d3d11",false)," direct=",surface.get_meta("pcvr_gpu",false))
	var errors := 0
	for mode in ["plain","matte","rvm","depth"]:
		player.set_alpha(false)
		player.set_depth(false)
		player.set_projection(0)
		player.set_stereo_layout(0)
		if mode=="depth":
			if not player.set_depth(true): errors+=1
		elif mode!="plain":
			player.set_stereo_layout(1)
			player.set_projection(1)
			player.vision.matte_model = mode
			if not player.set_alpha(true): errors+=1
		var pos := int(player.control.duration_ms * 0.12)
		if not player.seek_absolute(pos,"exact"):
			errors+=1
			break
		var t0 := Time.get_ticks_msec()
		var ready := 0
		var first := 0
		var count := 0
		var processed := 0
		var prev := -1
		var last := 0
		var host := ""
		var gaps: Array[int] = []
		while Time.get_ticks_msec()-t0<24000:
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_msec()
			var pts := roundi(surface.get_meta("pcvr_pts_ms",-1.0))
			if player.control.in_flight or pts==prev: continue
			if first==0:
				if abs(pts-pos)>600: continue
				first=now
			if ready==0:
				if mode!="plain" and not (player.depth_ready() or player.alpha_ready()): continue
				ready = now
				processed=player.vision.completed
			elif last>0: gaps.append(now-last)
			prev=pts
			last=now
			count+=1
			host=player.vision.worker.backend
			if last-ready>=8000: break
		if gaps.is_empty() or last-ready<7900 or (mode!="plain" and player.vision.completed==processed):
			print("PCVR_REAL FAILED ",mode," count=",count," elapsed=",last-ready," completed=",player.vision.completed)
			errors+=1
			continue
		gaps.sort()
		print("PCVR_REAL ",JSON.stringify({"mode":mode,"backend":host,"warm_ms":ready-first,"frames":count,"ms":last-ready,"effects":player.vision.completed-processed,"p95":gaps[floori(gaps.size()*0.95)]}))
	player.close_video()
	player.queue_free()
	await process_frame
	await process_frame
	quit(1 if errors else 0)
