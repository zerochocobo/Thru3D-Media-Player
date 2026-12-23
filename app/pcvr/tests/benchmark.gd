extends SceneTree
## Count distinct decoded PTS after actual draw. No inference about eye-buffer FPS.
func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var args := OS.get_cmdline_user_args()
	var path := args[0]
	var expected := int(args[1]) if args.size() > 1 else 96
	var clips := 0
	var player := preload("res://pcvr/video.gd").new()
	root.add_child(player)
	player.audio_muted = true
	var camera := Camera3D.new()
	root.add_child(camera)
	var total := 0
	for name in DirAccess.get_files_at(path):
		if not name.ends_with(".mp4"): continue
		clips += 1
		var start := Time.get_ticks_msec()
		if not player.open_local(path.path_join(name), name): continue
		var frames := {}
		var first := -1
		var gaps: Array[int] = []
		var last := 0
		var skew: Array[float] = []
		var timings := {"decode":0, "read":0, "color":0, "present":0}
		var direct := 0
		while Time.get_ticks_msec() - start < 12000 and not player.playback_end_ready():
			await RenderingServer.frame_post_draw
			var now := Time.get_ticks_msec()
			if player._opening or player._candidate or not player._has_desktop_video(): continue
			var tex := player._desktop_texture
			var pts := roundi(float(tex.get_meta("pcvr_pts_ms", -1)))
			if pts < 0 or frames.has(pts): continue
			if first < 0: first = now
			elif last > 0: gaps.append(now - last)
			for step in timings:
				timings[step] += int(tex.get_meta("pcvr_" + step + "_us", 0))
			if tex.get_meta("pcvr_gpu", false): direct += 1
			frames[pts] = true
			last = now
			if tex.has_meta("pcvr_mixed_ms"): skew.append(absf(float(tex.get_meta("pcvr_mixed_ms")) - pts))
		skew.sort()
		gaps.sort()
		for step in timings: timings[step] = roundi(float(timings[step]) / maxi(frames.size(), 1))
		var surface := player._desktop_texture
		var record := {"clip":name, "frames":frames.size(), "expected":expected, "first_ms":first - start,
			"gpu_frames":direct, "mean_us":timings, "display_size":str(surface.get_size()) if surface else "",
			"fallback":str(surface.get_meta("pcvr_gpu_fallback", "")) if surface else "",
			"elapsed_ms":Time.get_ticks_msec() - start, "decoder":player.media.decoder,
			"draw_gap_p95_ms":gaps[floori(gaps.size() * 0.95)] if gaps else -1,
			"mix_delta_p95_ms":skew[floori(skew.size() * 0.95)] if skew else -1,
			"eof":player.playback_end_ready(), "renderer":RenderingServer.get_current_rendering_method(),
			"gpu":RenderingServer.get_video_adapter_name()}
		print("PCVR_BENCH ", JSON.stringify(record))
		if record.eof and frames.size() > 0: total += 1
		player.close_video()
		await process_frame
	player.queue_free()
	camera.queue_free()
	await process_frame
	await process_frame
	quit(0 if total == clips and (clips == 6 if args.size() == 1 else clips > 0) else 1)
