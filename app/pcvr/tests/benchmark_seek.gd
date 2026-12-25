extends SceneTree
## Opt-in files via environment only. No XR, path reporting, sidecar scans or recent entries.
class BenchPlayer extends "res://pcvr/video.gd":
	func _record_history(_force: bool = false) -> void: pass
	func _read_captions(_path: String, _discover: bool) -> bool: return false

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var player := BenchPlayer.new()
	root.add_child(player)
	root.add_child(Camera3D.new())
	player.audio_muted = true
	var index := 0
	var failed := false
	while OS.has_environment("PCVR_CLIP_" + str(index)):
		var path := OS.get_environment("PCVR_CLIP_" + str(index))
		var start := Time.get_ticks_msec()
		if not player.open_local(path, "Benchmark"):
			quit(1)
			return
		while (player._opening or player._candidate) and Time.get_ticks_msec() - start < 15000: await process_frame
		if not player._desktop_texture:
			quit(2)
			return
		var first := Time.get_ticks_msec() - start
		var surface: Texture2D = player._desktop_texture
		for mark in [0.12, 0.68]:
			var pos := int(player.control.duration_ms * mark)
			var begin := Time.get_ticks_msec()
			if not player.seek_absolute(pos,"exact"):
				quit(3)
				return
			print("PCVR_REAL mode hw=",surface.get_meta("pcvr_d3d11",false)," direct=",surface.get_meta("pcvr_gpu",false),
				" fallback=",surface.get_meta("pcvr_gpu_fallback",""), " transfer=",surface.get_meta("pcvr_read_us",-1))
			var gaps: Array[int] = []
			var times: Array[int] = []
			var points := {}
			var last := 0
			var ready := 0
			var initial := 0
			var latest := 0
			while Time.get_ticks_msec() - begin < 18000:
				await RenderingServer.frame_post_draw
				var now := Time.get_ticks_msec()
				var pts := roundi(float(surface.get_meta("pcvr_pts_ms", -1)))
				if not ready and (player.control.in_flight or abs(pts - pos) > 500): continue
				if points.has(pts): continue
				if ready == 0:
					ready = now
					initial = pts
				else: gaps.append(now - last)
				points[pts] = true
				times.append(int(surface.get_meta("pcvr_present_us",0)))
				last = now
				latest = pts
				if now - ready >= 8000: break
			if points.size() < 2:
				print("PCVR_REAL fail index=", index, " target=", pos, " pts=", surface.get_meta("pcvr_pts_ms",-1),
					" request=", surface.get_meta("pcvr_request_id",-1), " shown=", surface.get_meta("pcvr_seek_id",-1),
					" state=", player.media.state, " clock=", player._desktop_clock_ms, " count=", points.size())
				failed = true
				break
			gaps.sort()
			times.sort()
			print("PCVR_REAL ", JSON.stringify({"index":index, "size":str(surface.get_size()),
				"first_ms":first, "seek_ms":ready - begin, "frames":points.size(), "wall_ms":last - ready,
				"pts_ms":latest - initial, "gpu":surface.get_meta("pcvr_gpu",false),
				"reuse_max_us":surface.get_meta("pcvr_reuse_max_us",-1),"busy":surface.get_meta("pcvr_busy",-1),
				"switches":surface.get_meta("pcvr_switches",-1),"drains":surface.get_meta("pcvr_drains",-1),
				"gap_p95_ms":gaps[floori(gaps.size()*0.95)], "present_p95_us":times[floori(times.size()*0.95)]}))
		player.close_video()
		await process_frame
		index += 1
	player.queue_free()
	await process_frame
	quit(0 if index > 0 and not failed else 5)
